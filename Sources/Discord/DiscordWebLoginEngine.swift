import Foundation
import SwiftUI
import UIKit
import WebKit
import CryptoKit

// ==============================================================================
// MARK: - REAL DISCORD APP WEB LOGIN & VERIFICATION ENGINE (WKWebView)
// ==============================================================================
// Khởi chạy chính ứng dụng web Discord thật (https://discord.com/channels/@me hoặc /login)
// bên trong WKWebView hiển thị trực tiếp (foreground, KHÔNG ẩn 2x2 offscreen, KHÔNG giả UA):
// - 100% TLS/JA4, HTTP/2, HTTP/3, Cloudflare clearance, X-Super-Properties (client_build_number live),
//   Gateway WebSocket và cookie (__dcfduid/__sdcfduid/_cfuvid) là của trình duyệt Safari/WebKit thật
//   trên đúng phiên bản iOS 16 / 17 / 18 / 26 / 27 (ESign / KSign / TrollStore Lite).
// - Trên iOS 17+, mỗi Token có WKWebsiteDataStore(forIdentifier:) riêng biệt lưu bền vững trong sandbox app
//   (không cần Keychain/AppGroup entitlement -> chạy mượt 100% trên ESign & KSign).
// - Đọc trực tiếp User + Danh sách Server từ chính bộ nhớ client Discord đang chạy (KHÔNG spam gọi lẻ /users/@me).

enum DiscordWebLoginMode: Equatable {
    case tokenLogin(rawToken: String)
    case manualLogin

    var isTokenLogin: Bool {
        if case .tokenLogin = self { return true }
        return false
    }
}

struct DiscordWebLoginResult {
    let token: String
    let user: DiscordUser
    let guilds: [Guild]
    let cookies: [HTTPCookie]
    let userAgent: String
    let superPropsBase64: String?
    let gatewayCapabilities: Int?
}

enum DiscordWebLoginOutcome {
    case success(DiscordWebLoginResult)
    case tokenRejected(statusCode: Int, message: String)
    case failed(message: String)
}

@MainActor
private final class DiscordPersistentWebStoreRegistry {
    static let shared = DiscordPersistentWebStoreRegistry()
    private var cache: [UUID: WKWebsiteDataStore] = [:]

    private init() {}

    @available(iOS 17.0, *)
    func store(for identifier: UUID) -> WKWebsiteDataStore {
        if let existing = cache[identifier] {
            return existing
        }
        let created = WKWebsiteDataStore(forIdentifier: identifier)
        cache[identifier] = created
        return created
    }

    @available(iOS 17.0, *)
    func remove(for identifier: UUID) {
        cache.removeValue(forKey: identifier)
        WKWebsiteDataStore.remove(forIdentifier: identifier) { _ in }
    }
}

enum DiscordWebStoreCleanup {
    static func removePersistentStore(for rawToken: String) {
        let clean = sanitizeDiscordToken(rawToken)
        guard !clean.isEmpty else { return }
        if #available(iOS 17.0, *) {
            let uuid = DiscordTokenSessionPool.shared.persistentWebStoreUUID(for: clean)
            Task { @MainActor in
                DiscordPersistentWebStoreRegistry.shared.remove(for: uuid)
            }
        }
    }
}

private final class WeakWKScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

private final class OnceAsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var entered = false
    func tryEnter() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if entered { return false }
        entered = true
        return true
    }
}

// ==============================================================================
// MARK: - LIVE DISCORD WKWEBVIEW REPRESENTABLE
// ==============================================================================

struct DiscordRealWebView: UIViewRepresentable {
    let mode: DiscordWebLoginMode
    let targetURL: URL
    let reloadNonce: Int
    let onStatusChange: (String) -> Void
    let onOutcome: (DiscordWebLoginOutcome) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(mode: mode, targetURL: targetURL, onStatusChange: onStatusChange, onOutcome: onOutcome)
    }

    func makeUIView(context: Context) -> WKWebView {
        let coord = context.coordinator
        let cfg = WKWebViewConfiguration()

        let dataStore: WKWebsiteDataStore
        switch mode {
        case .tokenLogin(let rawTok):
            let clean = sanitizeDiscordToken(rawTok)
            if #available(iOS 17.0, *) {
                let uuid = DiscordTokenSessionPool.shared.persistentWebStoreUUID(for: clean)
                dataStore = DiscordPersistentWebStoreRegistry.shared.store(for: uuid)
            } else {
                dataStore = WKWebsiteDataStore.nonPersistent()
            }
        case .manualLogin:
            dataStore = WKWebsiteDataStore.nonPersistent()
        }
        cfg.websiteDataStore = dataStore
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let ucc = WKUserContentController()
        let proxy = WeakWKScriptMessageHandler(coord)
        ucc.add(proxy, name: Coordinator.bridgeName)

        let scriptSource = Coordinator.buildBridgeUserScript(mode: mode)
        let userScript = WKUserScript(source: scriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        ucc.addUserScript(userScript)
        cfg.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = coord
        webView.uiDelegate = coord
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = true
        webView.backgroundColor = UIColor(red: 0.19, green: 0.20, blue: 0.22, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic

        coord.attach(webView: webView, dataStore: dataStore)
        coord.startLoad(url: targetURL)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadNonce != reloadNonce {
            context.coordinator.lastReloadNonce = reloadNonce
            context.coordinator.resetAndReload(url: targetURL)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.teardown()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.bridgeName)
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        static let bridgeName = "qtDiscordBridge"

        let mode: DiscordWebLoginMode
        let targetURL: URL
        let onStatusChange: (String) -> Void
        let onOutcome: (DiscordWebLoginOutcome) -> Void

        weak var webView: WKWebView?
        var dataStore: WKWebsiteDataStore?
        var lastReloadNonce: Int = 0

        private var didFinishOutcome = false
        private var timeoutTask: Task<Void, Never>?
        private var latestSuperProps: String? = nil
        private var latestSuperPropsFromHttp: Bool = false
        private var latestGatewayCaps: Int? = nil
        private var latestUserAgent: String = ""
        private var latestOrigin: String? = nil
        private var latestHref: String? = nil
        private var latestLocale: String? = nil
        private var latestTimezone: String? = nil

        init(
            mode: DiscordWebLoginMode,
            targetURL: URL,
            onStatusChange: @escaping (String) -> Void,
            onOutcome: @escaping (DiscordWebLoginOutcome) -> Void
        ) {
            self.mode = mode
            self.targetURL = targetURL
            self.onStatusChange = onStatusChange
            self.onOutcome = onOutcome
            super.init()
        }

        func attach(webView: WKWebView, dataStore: WKWebsiteDataStore) {
            self.webView = webView
            self.dataStore = dataStore
        }

        func teardown() {
            timeoutTask?.cancel()
            timeoutTask = nil
            didFinishOutcome = true
        }

        func startLoad(url: URL) {
            didFinishOutcome = false
            onStatusChange(mode.isTokenLogin
                ? "Đang khởi chạy ứng dụng Discord & đăng nhập Token..."
                : "Đang mở trang đăng nhập Discord chính chủ..."
            )
            startTimeoutIfNeeded()

            // Nếu đã có cookie từ phiên trước mà WKHTTPCookieStore chưa có __dcfduid/__sdcfduid, nạp sẵn trước khi mở trang
            if case .tokenLogin(let rawTok) = mode {
                let saved = DiscordTokenSessionPool.shared.exportCookies(for: rawTok)
                if !saved.isEmpty, let store = dataStore?.httpCookieStore {
                    Task { @MainActor [weak self] in
                        guard let self = self, !self.didFinishOutcome else { return }
                        let existing = await self.readAllCookies(from: store)
                        let hasFreshSession = existing.contains { $0.name == "__dcfduid" || $0.name == "__sdcfduid" }
                        if !hasFreshSession {
                            await self.seedCookies(saved, into: store)
                        }
                        guard !self.didFinishOutcome else { return }
                        var req = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
                        req.httpMethod = "GET"
                        self.webView?.load(req)
                    }
                    return
                }
            }

            var req = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
            req.httpMethod = "GET"
            webView?.load(req)
        }

        func resetAndReload(url: URL) {
            didFinishOutcome = false
            timeoutTask?.cancel()
            webView?.stopLoading()
            // Xóa cờ sessionStorage để lần Tải lại nạp lại Token nếu trước đó bị lỗi mạng giữa chừng
            let clearJs = "try{window.sessionStorage.removeItem('__qt_tok_injected_v1__');window.sessionStorage.removeItem('__qt_tok_retry_v1__');}catch(_){}"
            if let wv = webView {
                wv.evaluateJavaScript(clearJs) { [weak self] _, _ in
                    Task { @MainActor in
                        self?.startLoad(url: url)
                    }
                }
            } else {
                startLoad(url: url)
            }
        }

        private func startTimeoutIfNeeded() {
            timeoutTask?.cancel()
            guard mode.isTokenLogin else { return }
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                guard let self = self, !Task.isCancelled, !self.didFinishOutcome else { return }
                self.finish(with: .failed(message: "Hết thời gian chờ Discord phản hồi (45s). Kiểm tra mạng hoặc bấm Tải lại."))
            }
        }

        private func finish(with outcome: DiscordWebLoginOutcome) {
            guard !didFinishOutcome else { return }
            didFinishOutcome = true
            timeoutTask?.cancel()
            timeoutTask = nil
            onOutcome(outcome)
        }

        private func seedCookies(_ cookies: [HTTPCookie], into store: WKHTTPCookieStore) async {
            for cookie in cookies {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    let gate = OnceAsyncGate()
                    store.setCookie(cookie) {
                        if gate.tryEnter() { cont.resume() }
                    }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        if gate.tryEnter() { cont.resume() }
                    }
                }
            }
        }

        private func readAllCookies(from store: WKHTTPCookieStore) async -> [HTTPCookie] {
            await withCheckedContinuation { (cont: CheckedContinuation<[HTTPCookie], Never>) in
                let gate = OnceAsyncGate()
                store.getAllCookies { cookies in
                    if gate.tryEnter() { cont.resume(returning: cookies) }
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if gate.tryEnter() { cont.resume(returning: []) }
                }
            }
        }

        // MARK: - WKNavigationDelegate

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased() {
                // Chặn mở app ngoài (discord://, itms-apps://) để luôn giữ phiên đăng nhập ngay bên trong ứng dụng
                if scheme != "https" && scheme != "http" && scheme != "about" && scheme != "blob" && scheme != "data" {
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            guard !didFinishOutcome else { return }
            if let path = webView.url?.path, path.hasPrefix("/channels") {
                onStatusChange("Đang tải phiên Discord & xác thực tài khoản...")
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
            if mode.isTokenLogin {
                onStatusChange("Kết nối tạm gián đoạn (\(ns.code)) — đang chờ Discord...")
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
            if mode.isTokenLogin {
                finish(with: .failed(message: "Không thể tải trang Discord (mã \(ns.code)): \(ns.localizedDescription)"))
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if !didFinishOutcome && mode.isTokenLogin {
                finish(with: .failed(message: "Tiến trình trình duyệt WebKit vừa khởi động lại — vui lòng thử lại."))
            }
        }

        // MARK: - WKUIDelegate

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                let scheme = url.scheme?.lowercased() ?? ""
                if scheme == "https" || scheme == "http" {
                    webView.load(navigationAction.request)
                }
            }
            return nil
        }

        // MARK: - WKScriptMessageHandler

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !didFinishOutcome,
                  message.name == Self.bridgeName,
                  let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }

            if let ua = dict["userAgent"] as? String, !ua.isEmpty {
                latestUserAgent = ua
            }
            let spFromHttp = (dict["superPropsFromHttp"] as? Bool) ?? ((dict["superPropsFromHttp"] as? NSNumber)?.boolValue ?? false)
            if let sp = dict["superProps"] as? String, !sp.isEmpty {
                if spFromHttp || !latestSuperPropsFromHttp {
                    latestSuperProps = sp
                    if spFromHttp { latestSuperPropsFromHttp = true }
                }
            }
            if let cap = (dict["gatewayCapabilities"] as? Int) ?? (dict["gatewayCapabilities"] as? NSNumber)?.intValue, cap >= 16381 {
                latestGatewayCaps = cap
            }
            if let orig = dict["origin"] as? String, !orig.isEmpty {
                latestOrigin = orig
            }
            if let href = dict["href"] as? String, !href.isEmpty {
                latestHref = href
            }
            if let loc = dict["locale"] as? String, !loc.isEmpty {
                latestLocale = loc
            }
            if let tz = dict["timezone"] as? String, !tz.isEmpty {
                latestTimezone = tz
            }

            switch type {
            case "status":
                if let text = dict["text"] as? String, !text.isEmpty {
                    onStatusChange(text)
                }

            case "meta":
                if let sp = latestSuperProps, !latestUserAgent.isEmpty {
                    RemoteFeatureVault.shared.recordCapturedWebProfile(
                        userAgent: latestUserAgent,
                        superPropsBase64: sp,
                        gatewayCapabilities: latestGatewayCaps,
                        origin: latestOrigin,
                        referer: latestHref,
                        locale: latestLocale,
                        timezone: latestTimezone,
                        fromHttpHeader: latestSuperPropsFromHttp
                    )
                }

            case "auth_rejected":
                guard mode.isTokenLogin else { return }
                let status = (dict["status"] as? Int) ?? (dict["status"] as? NSNumber)?.intValue ?? 401
                let reason = (dict["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let msg = (reason?.isEmpty == false)
                    ? reason!
                    : (status == 403
                        ? "Tài khoản yêu cầu xác minh trên Discord (HTTP 403)"
                        : "Token đã hết hạn hoặc bị Discord thu hồi (HTTP 401)")
                finish(with: .tokenRejected(statusCode: status, message: msg))

            case "logged_in":
                let rawTok: String
                if case .tokenLogin(let injected) = mode {
                    rawTok = sanitizeDiscordToken(injected)
                } else {
                    rawTok = sanitizeDiscordToken((dict["token"] as? String) ?? "")
                }
                guard !rawTok.isEmpty,
                      let userDict = dict["user"] as? [String: Any],
                      let uid = userDict["id"] as? String, !uid.isEmpty,
                      let uname = userDict["username"] as? String, !uname.isEmpty else {
                    return
                }
                let globalName = (userDict["global_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedGlobal = (globalName?.isEmpty == false) ? globalName : nil
                let avatar = (userDict["avatar"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedAvatar = (avatar?.isEmpty == false) ? avatar : nil
                let user = DiscordUser(id: uid, username: uname, globalName: resolvedGlobal, avatar: resolvedAvatar)

                var parsedGuilds: [Guild] = []
                if let rawGuilds = dict["guilds"] as? [[String: Any]] {
                    var seenIds = Set<String>()
                    for g in rawGuilds {
                        guard let gid = g["id"] as? String, !gid.isEmpty,
                              let gname = g["name"] as? String, !gname.isEmpty,
                              seenIds.insert(gid).inserted else { continue }
                        let gicon = (g["icon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        parsedGuilds.append(Guild(id: gid, name: gname, icon: (gicon?.isEmpty == false) ? gicon : nil))
                    }
                    parsedGuilds.sort { $0.name < $1.name }
                }

                onStatusChange("Đã đăng nhập \(resolvedGlobal ?? uname) — đang đồng bộ phiên & cookie...")
                let capturedUA = latestUserAgent
                let capturedSP = latestSuperProps
                let capturedSPHttp = latestSuperPropsFromHttp
                let capturedCaps = latestGatewayCaps
                let capturedOrig = latestOrigin
                let capturedRef = latestHref
                let capturedLoc = latestLocale
                let capturedTz = latestTimezone
                let cookieStore = dataStore?.httpCookieStore

                Task { @MainActor [weak self] in
                    guard let self = self, !self.didFinishOutcome else { return }
                    let cookies: [HTTPCookie]
                    if let st = cookieStore {
                        cookies = await self.readAllCookies(from: st)
                    } else {
                        cookies = []
                    }

                    // Đồng bộ cookie thật từ WKHTTPCookieStore vào DiscordTokenSessionPool (cho các tab tiếp theo)
                    if !cookies.isEmpty {
                        DiscordTokenSessionPool.shared.importCookies(cookies, for: rawTok)
                        // Nếu đăng nhập thủ công trên iOS 17+, đồng bộ cookie sang kho WKWebsiteDataStore riêng của token này luôn
                        if case .manualLogin = self.mode {
                            if #available(iOS 17.0, *) {
                                let uuid = DiscordTokenSessionPool.shared.persistentWebStoreUUID(for: rawTok)
                                let persistentStore = DiscordPersistentWebStoreRegistry.shared.store(for: uuid).httpCookieStore
                                await self.seedCookies(cookies, into: persistentStore)
                            }
                        }
                    }

                    if !parsedGuilds.isEmpty {
                        DiscordTokenSessionPool.shared.storeCachedGuilds(parsedGuilds, for: rawTok)
                    }

                    if let sp = capturedSP, !capturedUA.isEmpty {
                        RemoteFeatureVault.shared.recordCapturedWebProfile(
                            userAgent: capturedUA,
                            superPropsBase64: sp,
                            gatewayCapabilities: capturedCaps,
                            origin: capturedOrig,
                            referer: capturedRef,
                            locale: capturedLoc,
                            timezone: capturedTz,
                            fromHttpHeader: capturedSPHttp
                        )
                    }

                    let res = DiscordWebLoginResult(
                        token: rawTok,
                        user: user,
                        guilds: parsedGuilds,
                        cookies: cookies,
                        userAgent: capturedUA,
                        superPropsBase64: capturedSP,
                        gatewayCapabilities: capturedCaps
                    )
                    self.finish(with: .success(res))
                }

            default:
                break
            }
        }

        // MARK: - Passive .atDocumentStart JS Bridge (100% Real Discord Client Flow)

        static func buildBridgeUserScript(mode: DiscordWebLoginMode) -> String {
            let modeStr: String
            let tokenLiteral: String
            switch mode {
            case .tokenLogin(let rawTok):
                modeStr = "token"
                let clean = sanitizeDiscordToken(rawTok)
                if let d = try? JSONSerialization.data(withJSONObject: [clean]),
                   let arrStr = String(data: d, encoding: .utf8),
                   arrStr.count >= 2 {
                    tokenLiteral = String(arrStr.dropFirst().dropLast())
                } else {
                    tokenLiteral = "null"
                }
            case .manualLogin:
                modeStr = "manual"
                tokenLiteral = "null"
            }

            return """
            (function() {
              const GUARD_KEY = Symbol.for("__qt_dwb_v2__");
              if (window[GUARD_KEY]) return;
              window[GUARD_KEY] = true;

              const MODE = "\(modeStr)";
              const INJECTED_TOKEN = \(tokenLiteral);
              let activeToken = (MODE === "token" && typeof INJECTED_TOKEN === "string") ? INJECTED_TOKEN : null;
              let capturedSuperProps = null;
              let capturedSuperPropsFromHttp = false;
              let capturedGatewayCaps = null;
              let capturedLocale = null;
              let capturedTimezone = null;
              let capturedUser = null;
              let capturedGuilds = [];
              let reportedFinal = false;
              let loggedInScheduled = false;
              let channelsEnteredAt = 0;
              let loginStaySince = 0;
              let sawAuthActivity = false;
              let fallbackFetched = false;
              let cachedWpRequire = null;
              const xhrMeta = new WeakMap();

              function post(obj) {
                try {
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.qtDiscordBridge) {
                    obj.userAgent = navigator.userAgent || "";
                    obj.superProps = capturedSuperProps || "";
                    obj.superPropsFromHttp = capturedSuperPropsFromHttp;
                    obj.gatewayCapabilities = capturedGatewayCaps || 0;
                    obj.origin = location.origin || "";
                    obj.href = location.href || "";
                    obj.locale = capturedLocale || "";
                    obj.timezone = capturedTimezone || "";
                    window.webkit.messageHandlers.qtDiscordBridge.postMessage(obj);
                  }
                } catch (_) {}
              }

              function readStorageTokenSafe() {
                try {
                  if (window.localStorage && typeof window.localStorage.getItem === "function") {
                    return window.localStorage.getItem("token");
                  }
                } catch (_) {}
                try {
                  if (document.body) {
                    const f = document.createElement("iframe");
                    f.style.display = "none";
                    document.body.appendChild(f);
                    const val = f.contentWindow && f.contentWindow.localStorage ? f.contentWindow.localStorage.getItem("token") : null;
                    f.remove();
                    return val;
                  }
                } catch (_) {}
                return null;
              }

              function writeStorageTokenSafe(tok) {
                const encoded = JSON.stringify(tok);
                try {
                  if (window.localStorage && typeof window.localStorage.setItem === "function") {
                    if (window.localStorage.getItem("token") !== encoded) {
                      window.localStorage.setItem("token", encoded);
                    }
                    return true;
                  }
                } catch (_) {}
                try {
                  if (document.body) {
                    const f = document.createElement("iframe");
                    f.style.display = "none";
                    document.body.appendChild(f);
                    if (f.contentWindow && f.contentWindow.localStorage) {
                      if (f.contentWindow.localStorage.getItem("token") !== encoded) {
                        f.contentWindow.localStorage.setItem("token", encoded);
                      }
                      f.remove();
                      return true;
                    }
                    f.remove();
                  }
                } catch (_) {}
                return false;
              }

              // 1. Nạp token vào localStorage TRƯỚC khi JS của Discord chạy (chỉ ghi khi chưa trùng khớp, tránh ghi lặp vô hạn)
              try {
                if (MODE === "token" && activeToken && activeToken.length > 20) {
                  if (!window.sessionStorage.getItem("__qt_tok_injected_v1__")) {
                    window.sessionStorage.setItem("__qt_tok_injected_v1__", "1");
                    const desired = JSON.stringify(activeToken);
                    if (window.localStorage.getItem("token") !== desired) {
                      window.localStorage.setItem("token", desired);
                    }
                  }
                } else if (MODE === "manual") {
                  if (!window.sessionStorage.getItem("__qt_manual_clean_v1__")) {
                    window.sessionStorage.setItem("__qt_manual_clean_v1__", "1");
                    window.localStorage.removeItem("token");
                    window.localStorage.removeItem("tokens");
                  }
                }
              } catch (_) {}

              function recordToken(val) {
                if (typeof val !== "string") return;
                const clean = val.trim().replace(/^["']|["']$/g, "");
                if (clean.length > 40 && clean.indexOf(".") !== -1 &&
                    !/^(bot|bearer)\\s/i.test(clean) && clean !== "undefined" && clean !== "null") {
                  if (!activeToken || MODE === "manual") {
                    activeToken = clean;
                  }
                }
              }

              function recordSuperProps(val, fromHttp) {
                if (typeof val === "string" && val.length > 40) {
                  if (!fromHttp && capturedSuperPropsFromHttp) return;
                  const changed = (capturedSuperProps !== val) || (fromHttp && !capturedSuperPropsFromHttp);
                  capturedSuperProps = val;
                  if (fromHttp) capturedSuperPropsFromHttp = true;
                  if (changed) post({ type: "meta" });
                }
              }

              function inspectHeader(urlStr, name, value) {
                const low = String(name || "").toLowerCase();
                if (low === "authorization") {
                  if (urlStr && urlStr.indexOf("/auth/") === -1 && urlStr.indexOf("/oauth2/") === -1) {
                    sawAuthActivity = true;
                    recordToken(String(value || ""));
                  }
                  return true;
                } else if (low === "x-super-properties") {
                  recordSuperProps(String(value || ""), true);
                } else if (low === "x-discord-locale") {
                  const v = String(value || "").trim();
                  if (v) capturedLocale = v;
                } else if (low === "x-discord-timezone") {
                  const v = String(value || "").trim();
                  if (v) capturedTimezone = v;
                }
                return false;
              }

              function normalizeUser(u) {
                if (!u || !u.id || !u.username) return null;
                return {
                  id: String(u.id),
                  username: String(u.username),
                  global_name: u.globalName ? String(u.globalName) : (u.global_name ? String(u.global_name) : null),
                  avatar: u.avatar ? String(u.avatar) : null
                };
              }

              function normalizeGuilds(list) {
                if (!list || typeof list !== "object") return [];
                const arr = Array.isArray(list) ? list : Object.values(list);
                const out = [];
                const seen = new Set();
                for (let i = 0; i < arr.length; i++) {
                  const g = arr[i];
                  if (!g || !g.id) continue;
                  const gid = String(g.id);
                  if (seen.has(gid)) continue;
                  const gname = g.name ? String(g.name) : (g.properties && g.properties.name ? String(g.properties.name) : "");
                  if (!gname) continue;
                  seen.add(gid);
                  const gicon = g.icon ? String(g.icon) : (g.properties && g.properties.icon ? String(g.properties.icon) : null);
                  out.push({ id: gid, name: gname, icon: gicon });
                }
                return out;
              }

              function checkAuthErrorBody(status, text) {
                if (MODE !== "token" || reportedFinal) return;
                const lower = String(text || "").toLowerCase();
                if (lower.indexOf("<html") !== -1 || lower.indexOf("<!doctype") !== -1 || lower.indexOf("just a moment") !== -1) {
                  return;
                }
                if (status === 401) {
                  if (!lower || lower.indexOf("unauthorized") !== -1 || lower.indexOf('"code":0') !== -1 || lower.indexOf('"code": 0') !== -1) {
                    reportedFinal = true;
                    post({ type: "auth_rejected", status: 401, reason: "Token đã hết hạn hoặc bị Discord thu hồi (HTTP 401)" });
                  }
                } else if (status === 403) {
                  if (lower.indexOf("40002") !== -1 || lower.indexOf("20011") !== -1 || lower.indexOf("verify your account") !== -1) {
                    reportedFinal = true;
                    post({ type: "auth_rejected", status: 403, reason: "Tài khoản yêu cầu xác minh trên Discord (HTTP 403 / 40002)" });
                  }
                }
              }

              // 2. Quan sát thụ động XMLHttpRequest của chính app Discord (tuyệt đối không sửa request)
              try {
                const origOpen = XMLHttpRequest.prototype.open;
                const origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
                const origSend = XMLHttpRequest.prototype.send;

                XMLHttpRequest.prototype.open = function(method, url) {
                  try {
                    xhrMeta.set(this, { url: (typeof url === "string") ? url : String(url || ""), hadAuth: false });
                  } catch (_) {}
                  return origOpen.apply(this, arguments);
                };

                XMLHttpRequest.prototype.setRequestHeader = function(name, value) {
                  try {
                    const meta = xhrMeta.get(this) || { url: "", hadAuth: false };
                    if (inspectHeader(meta.url, name, value)) {
                      meta.hadAuth = true;
                      xhrMeta.set(this, meta);
                    }
                  } catch (_) {}
                  return origSetHeader.apply(this, arguments);
                };

                XMLHttpRequest.prototype.send = function() {
                  try {
                    this.addEventListener("load", function() {
                      try {
                        const meta = xhrMeta.get(this);
                        const u = (meta && meta.url) ? meta.url : "";
                        if (u.indexOf("/api/v") === -1) return;
                        const st = this.status || 0;
                        const hadAuth = !!(meta && meta.hadAuth);
                        if (hadAuth && u.indexOf("/auth/") === -1 && u.indexOf("/oauth2/") === -1 && (st === 401 || st === 403)) {
                          const txt = (this.responseType === "" || this.responseType === "text") ? this.responseText : "";
                          checkAuthErrorBody(st, txt);
                        } else if (st >= 200 && st < 300 && (this.responseType === "" || this.responseType === "text")) {
                          const txt = this.responseText || "";
                          if (u.indexOf("/users/@me") !== -1 && u.indexOf("/users/@me/") === -1 && txt.length > 10 && txt.length < 20000) {
                            const j = JSON.parse(txt);
                            const nu = normalizeUser(j);
                            if (nu) {
                              capturedUser = nu;
                              scheduleSuccessEmit();
                            }
                          } else if (u.indexOf("/users/@me/guilds") !== -1 && txt.length > 2) {
                            const j = JSON.parse(txt);
                            const gs = normalizeGuilds(j);
                            if (gs.length > 0) capturedGuilds = gs;
                          } else if (MODE === "manual" && u.indexOf("/auth/") !== -1 && txt.indexOf('"token"') !== -1) {
                            const j = JSON.parse(txt);
                            if (j && j.token) recordToken(j.token);
                          }
                        }
                      } catch (_) {}
                    });
                  } catch (_) {}
                  return origSend.apply(this, arguments);
                };
              } catch (_) {}

              // 3. Quan sát thụ động window.fetch của chính app Discord
              try {
                const origFetch = window.fetch;
                if (typeof origFetch === "function") {
                  window.fetch = function(input, init) {
                    let urlStr = "";
                    let hadAuth = false;
                    try {
                      urlStr = (typeof input === "string") ? input : ((input && input.url) ? String(input.url) : "");
                      const hdrs = (init && init.headers) ? init.headers : (input && input.headers ? input.headers : null);
                      if (hdrs) {
                        if (typeof hdrs.forEach === "function") {
                          hdrs.forEach(function(v, k) {
                            if (inspectHeader(urlStr, k, v)) hadAuth = true;
                          });
                        } else if (Array.isArray(hdrs)) {
                          for (let i = 0; i < hdrs.length; i++) {
                            if (inspectHeader(urlStr, hdrs[i][0], hdrs[i][1])) hadAuth = true;
                          }
                        } else if (typeof hdrs === "object") {
                          for (const k of Object.keys(hdrs)) {
                            if (inspectHeader(urlStr, k, hdrs[k])) hadAuth = true;
                          }
                        }
                      }
                    } catch (_) {}

                    const p = origFetch.apply(this, arguments);
                    try {
                      if (urlStr.indexOf("/api/v") !== -1) {
                        p.then(function(resp) {
                          try {
                            if (hadAuth && urlStr.indexOf("/auth/") === -1 && urlStr.indexOf("/oauth2/") === -1 && (resp.status === 401 || resp.status === 403)) {
                              resp.clone().text().then(function(t) { checkAuthErrorBody(resp.status, t); }).catch(function(){});
                            } else if (resp.ok && urlStr.indexOf("/users/@me") !== -1 && urlStr.indexOf("/users/@me/") === -1) {
                              resp.clone().json().then(function(j) {
                                const nu = normalizeUser(j);
                                if (nu) {
                                  capturedUser = nu;
                                  scheduleSuccessEmit();
                                }
                              }).catch(function(){});
                            } else if (resp.ok && urlStr.indexOf("/users/@me/guilds") !== -1) {
                              resp.clone().json().then(function(j) {
                                const gs = normalizeGuilds(j);
                                if (gs.length > 0) capturedGuilds = gs;
                              }).catch(function(){});
                            } else if (MODE === "manual" && resp.ok && urlStr.indexOf("/auth/") !== -1) {
                              resp.clone().json().then(function(j) {
                                if (j && j.token) recordToken(j.token);
                              }).catch(function(){});
                            }
                          } catch (_) {}
                        }).catch(function(){});
                      }
                    } catch (_) {}
                    return p;
                  };
                }
              } catch (_) {}

              // 4. Quan sát thụ động Gateway WebSocket của chính app Discord (bắt Op 2 IDENTIFY & mã đóng 4004)
              try {
                const NativeWS = window.WebSocket;
                if (typeof NativeWS === "function") {
                  const WrappedWS = function(url, protocols) {
                    const ws = (arguments.length > 1 && protocols !== undefined && protocols !== null)
                      ? new NativeWS(url, protocols)
                      : new NativeWS(url);
                    const urlStr = String(url || "");
                    if (urlStr.indexOf("gateway.discord") !== -1) {
                      try {
                        const origWsSend = ws.send.bind(ws);
                        ws.send = function(data) {
                          try {
                            if (typeof data === "string" && data.indexOf('"op":2') !== -1) {
                              const parsed = JSON.parse(data);
                              if (parsed && parsed.op === 2 && parsed.d) {
                                sawAuthActivity = true;
                                if (parsed.d.token) recordToken(parsed.d.token);
                                if (typeof parsed.d.capabilities === "number" && parsed.d.capabilities >= 16381) {
                                  capturedGatewayCaps = parsed.d.capabilities;
                                }
                                if (parsed.d.properties && typeof parsed.d.properties === "object" && !capturedSuperProps) {
                                  try {
                                    const b64 = btoa(unescape(encodeURIComponent(JSON.stringify(parsed.d.properties))));
                                    recordSuperProps(b64, false);
                                  } catch (_) {}
                                }
                                post({ type: "status", text: "Discord đang bắt tay Gateway & tải danh sách Server..." });
                              }
                            }
                          } catch (_) {}
                          return origWsSend(data);
                        };
                        ws.addEventListener("close", function(ev) {
                          try {
                            if (MODE === "token" && !reportedFinal && ev.code === 4004) {
                              reportedFinal = true;
                              post({ type: "auth_rejected", status: 401, reason: "Discord Gateway từ chối xác thực (Mã 4004 — Token đã hết hạn hoặc bị thu hồi)" });
                            }
                          } catch (_) {}
                        });
                        ws.addEventListener("message", function(ev) {
                          try {
                            if (typeof ev.data === "string" && ev.data.indexOf('"t":"READY"') !== -1) {
                              const parsed = JSON.parse(ev.data);
                              if (parsed && parsed.t === "READY" && parsed.d) {
                                const nu = normalizeUser(parsed.d.user);
                                if (nu) capturedUser = nu;
                                const gs = normalizeGuilds(parsed.d.guilds);
                                if (gs.length > 0) capturedGuilds = gs;
                                if (capturedUser) scheduleSuccessEmit();
                              }
                            }
                          } catch (_) {}
                        });
                      } catch (_) {}
                    }
                    return ws;
                  };
                  WrappedWS.prototype = NativeWS.prototype;
                  Object.setPrototypeOf(WrappedWS, NativeWS);
                  WrappedWS.CONNECTING = NativeWS.CONNECTING;
                  WrappedWS.OPEN = NativeWS.OPEN;
                  WrappedWS.CLOSING = NativeWS.CLOSING;
                  WrappedWS.CLOSED = NativeWS.CLOSED;
                  window.WebSocket = WrappedWS;
                }
              } catch (_) {}

              // 5. Đọc trực tiếp UserStore & GuildStore từ bộ nhớ Webpack (cache wpRequire 1 lần, 0 request phụ!)
              function getWebpackRequireOnce() {
                if (cachedWpRequire && cachedWpRequire.c) return cachedWpRequire;
                try {
                  const chunk = window.webpackChunkdiscord_app;
                  if (!Array.isArray(chunk) || chunk.length === 0) return null;
                  let reqRef = null;
                  const id = Math.floor(Math.random() * 1e9) + 10000;
                  chunk.push([[id], {}, function(req) { reqRef = req; }]);
                  chunk.pop();
                  if (reqRef && reqRef.c) {
                    cachedWpRequire = reqRef;
                    return cachedWpRequire;
                  }
                } catch (_) {}
                return null;
              }

              function probeDiscordWebpackStores() {
                try {
                  const wpRequire = getWebpackRequireOnce();
                  if (!wpRequire || !wpRequire.c) return false;
                  const mods = Object.values(wpRequire.c);
                  for (let i = 0; i < mods.length; i++) {
                    const exp = mods[i] && mods[i].exports;
                    if (!exp || (typeof exp !== "object" && typeof exp !== "function")) continue;
                    const targets = [exp];
                    try {
                      if (exp.default) targets.push(exp.default);
                      const vals = Object.values(exp);
                      for (let j = 0; j < vals.length && j < 8; j++) {
                        if (vals[j] && typeof vals[j] === "object") targets.push(vals[j]);
                      }
                    } catch (_) {}

                    for (let t = 0; t < targets.length; t++) {
                      const obj = targets[t];
                      if (!obj) continue;
                      if (!capturedUser && typeof obj.getCurrentUser === "function") {
                        try {
                          const u = obj.getCurrentUser();
                          const nu = normalizeUser(u);
                          if (nu) capturedUser = nu;
                        } catch (_) {}
                      }
                      if (capturedGuilds.length === 0 && typeof obj.getGuild === "function") {
                        try {
                          let raw = null;
                          if (typeof obj.getGuildsArray === "function") {
                            raw = obj.getGuildsArray();
                          } else if (typeof obj.getGuilds === "function") {
                            raw = obj.getGuilds();
                          }
                          const gs = normalizeGuilds(raw);
                          if (gs.length > 0) capturedGuilds = gs;
                        } catch (_) {}
                      }
                    }
                    if (capturedUser && capturedGuilds.length > 0) break;
                  }
                  return !!capturedUser;
                } catch (_) {
                  return false;
                }
              }

              function emitLoggedInNow() {
                if (reportedFinal) return;
                probeDiscordWebpackStores();
                reportedFinal = true;
                post({
                  type: "logged_in",
                  token: activeToken,
                  user: capturedUser,
                  guilds: capturedGuilds
                });
              }

              function scheduleSuccessEmit() {
                if (reportedFinal || loggedInScheduled) return;
                if (!capturedUser || !activeToken) return;
                loggedInScheduled = true;
                post({ type: "status", text: "Đã vào tài khoản " + (capturedUser.global_name || capturedUser.username) + " — đang đồng bộ phiên & cookie..." });
                // Chờ 1050ms-1750ms để Discord hoàn tất ghi cookie phiên (__dcfduid/__sdcfduid), X-Super-Properties và GuildStore
                setTimeout(function() {
                  if (reportedFinal) return;
                  probeDiscordWebpackStores();
                  if (capturedSuperPropsFromHttp && capturedGuilds.length > 0) {
                    emitLoggedInNow();
                  } else {
                    setTimeout(emitLoggedInNow, 700);
                  }
                }, 1050);
              }

              // 6. Vòng lặp kiểm tra nhẹ trạng thái điều hướng & Flux Store (không phát sinh request phụ)
              setInterval(function() {
                if (reportedFinal) return;
                const path = (location.pathname || "").toLowerCase();

                if (path.indexOf("/channels") === 0) {
                  loginStaySince = 0;
                  if (channelsEnteredAt === 0) channelsEnteredAt = Date.now();
                  probeDiscordWebpackStores();
                  if (capturedUser && activeToken) {
                    scheduleSuccessEmit();
                    return;
                  }
                  // Dự phòng cuối cùng: nếu Discord đã vào /channels/* > 8.5s mà Webpack thay đổi cấu trúc không đọc được UserStore
                  if (!fallbackFetched && activeToken && (Date.now() - channelsEnteredAt) > 8500) {
                    fallbackFetched = true;
                    try {
                      const hdrs = { "Authorization": activeToken };
                      if (capturedSuperProps) hdrs["X-Super-Properties"] = capturedSuperProps;
                      if (capturedLocale) hdrs["X-Discord-Locale"] = capturedLocale;
                      if (capturedTimezone) hdrs["X-Discord-Timezone"] = capturedTimezone;
                      hdrs["X-Debug-Options"] = "bugReporterEnabled";
                      window.fetch("/api/v9/users/@me", { method: "GET", credentials: "include", headers: hdrs })
                        .then(function(r) {
                          if (r.status === 401 || r.status === 403) {
                            r.text().then(function(t) { checkAuthErrorBody(r.status, t); }).catch(function(){});
                            return null;
                          }
                          return r.ok ? r.json() : null;
                        })
                        .then(function(j) {
                          const nu = normalizeUser(j);
                          if (nu) {
                            capturedUser = nu;
                            scheduleSuccessEmit();
                          }
                        }).catch(function(){});
                    } catch (_) {}
                  }
                } else if (MODE === "token" && path.indexOf("/login") === 0) {
                  if (loginStaySince === 0) {
                    loginStaySince = Date.now();
                  } else {
                    const stayedMs = Date.now() - loginStaySince;
                    // Nếu Discord chưa từng gửi xác thực và bị điều hướng sớm về /login -> thử nạp lại đúng 1 lần duy nhất
                    if (!sawAuthActivity && stayedMs > 2200 && activeToken && !window.sessionStorage.getItem("__qt_tok_retry_v1__")) {
                      try {
                        window.sessionStorage.setItem("__qt_tok_retry_v1__", "1");
                        writeStorageTokenSafe(activeToken);
                        loginStaySince = 0;
                        location.replace("/channels/@me");
                        return;
                      } catch (_) {}
                    }
                    // Chỉ kết luận Token không hợp lệ khi đã ở /login > 5.5s sau khi Discord đã kiểm tra hoặc tự xóa token khỏi localStorage
                    if (stayedMs > 5500) {
                      const stored = readStorageTokenSafe();
                      if (sawAuthActivity || !stored) {
                        reportedFinal = true;
                        post({ type: "auth_rejected", status: 401, reason: "Token đã hết hạn hoặc bị Discord thu hồi (HTTP 401)" });
                      }
                    }
                  }
                }
              }, 600);
            })();
            """
        }
    }
}

// ==============================================================================
// MARK: - GATEWAY-FIRST ACCOUNT VERIFIER (Op 2 IDENTIFY -> READY, KHÔNG GỌI LẺ /users/@me)
// ==============================================================================

struct DiscordGatewayVerifiedAccount {
    let user: DiscordUser
    let guilds: [Guild]
}

final class DiscordGatewayAccountVerifier: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private static let discoveryLock = NSLock()
    private static var cachedDiscoveredGatewayURL: URL? = nil

    private let token: String
    private let scope: FeatureScope
    private let lock = NSLock()
    private var closeCodeValue: Int = 0

    init(token: String, scope: FeatureScope) {
        self.token = sanitizeDiscordToken(token)
        self.scope = scope
        super.init()
    }

    private static func readCachedGateway() -> URL? {
        discoveryLock.lock()
        defer { discoveryLock.unlock() }
        return cachedDiscoveredGatewayURL
    }

    private static func storeCachedGateway(_ url: URL) {
        discoveryLock.lock()
        cachedDiscoveredGatewayURL = url
        discoveryLock.unlock()
    }

    private func resolveGatewayURL() async -> URL? {
        if let u = RemoteFeatureVault.shared.anyAvailableGatewayURL(preferred: scope) {
            return u
        }
        if let cached = Self.readCachedGateway() {
            return cached
        }
        guard let discURL = RemoteFeatureVault.shared.gatewayDiscoveryURL(scope: scope) else {
            return nil
        }
        let sess = DiscordTokenSessionPool.shared.session(for: token)
        var req = URLRequest(url: discURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        req.assumesHTTP3Capable = false
        for (hk, hv) in RemoteFeatureVault.shared.warmupHeaders(scope: scope, token: token) {
            req.setValue(hv, forHTTPHeaderField: hk)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &req, for: token)
        if let (data, resp) = try? await sess.data(for: req) {
            DiscordTokenSessionPool.shared.ingestResponse(resp, for: token)
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let raw = j["url"] as? String, !raw.isEmpty {
                let clean = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
                if let u = URL(string: "\(clean)/?v=9&encoding=json") {
                    Self.storeCachedGateway(u)
                    return u
                }
            }
        }
        return nil
    }

    private func recordCloseCode(_ code: Int) {
        lock.lock()
        if closeCodeValue == 0 { closeCodeValue = code }
        lock.unlock()
    }

    private func readCloseCode() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return closeCodeValue
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        recordCloseCode(closeCode.rawValue)
    }

    /// Xác thực tài khoản theo đúng quy trình khởi chạy của app Discord: mở Gateway -> nhận HELLO -> gửi Op 2 IDENTIFY -> đọc READY (User + Guilds) -> đóng êm (1000).
    func verify() async throws -> DiscordGatewayVerifiedAccount {
        guard !token.isEmpty else {
            throw NSError(domain: "Remote", code: 401, userInfo: [NSLocalizedDescriptionKey: "Token trống hoặc không hợp lệ."])
        }
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let gwURL = await resolveGatewayURL(),
              let identifyPayload = RemoteFeatureVault.shared.gatewayIdentifyPayload(scope: scope, token: token),
              let idData = try? JSONSerialization.data(withJSONObject: identifyPayload),
              let idStr = String(data: idData, encoding: .utf8) else {
            throw NSError(domain: "Security", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực chức năng từ máy chủ."])
        }

        let wsSession = DiscordTokenSessionPool.shared.makeWebSocketSession(for: token, delegate: self)
        var gwReq = URLRequest(url: gwURL)
        gwReq.timeoutInterval = 18
        gwReq.assumesHTTP3Capable = false
        for (k, v) in RemoteFeatureVault.shared.webSocketHandshakeHeaders(scope: scope) {
            gwReq.setValue(v, forHTTPHeaderField: k)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &gwReq, for: token)

        let ws = wsSession.webSocketTask(with: gwReq)
        ws.maximumMessageSize = 64 * 1024 * 1024
        ws.resume()

        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            wsSession.invalidateAndCancel()
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: 16_000_000_000)
            if !Task.isCancelled {
                ws.cancel(with: .goingAway, reason: nil)
            }
        }
        defer { timeoutTask.cancel() }

        var sentIdentify = false
        var frames = 0
        do {
            while frames < 40 {
                frames += 1
                let msg = try await ws.receive()
                let text: String
                switch msg {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8) ?? ""
                @unknown default: continue
                }
                guard let data = text.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let op = json["op"] as? Int ?? -1

                if op == 10 && !sentIdentify {
                    sentIdentify = true
                    try await ws.send(.string(idStr))
                    continue
                }
                if op == 0, (json["t"] as? String) == "READY",
                   let dObj = json["d"] as? [String: Any],
                   let uObj = dObj["user"] as? [String: Any],
                   let uid = uObj["id"] as? String, !uid.isEmpty,
                   let uname = uObj["username"] as? String, !uname.isEmpty {
                    let gName = (uObj["global_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let av = (uObj["avatar"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let user = DiscordUser(
                        id: uid,
                        username: uname,
                        globalName: (gName?.isEmpty == false) ? gName : nil,
                        avatar: (av?.isEmpty == false) ? av : nil
                    )
                    var guilds: [Guild] = []
                    if let gArr = dObj["guilds"] as? [[String: Any]] {
                        var seen = Set<String>()
                        for g in gArr {
                            guard let gid = g["id"] as? String, !gid.isEmpty, seen.insert(gid).inserted else { continue }
                            let props = g["properties"] as? [String: Any]
                            let name = (g["name"] as? String) ?? (props?["name"] as? String) ?? ""
                            guard !name.isEmpty else { continue }
                            let icon = (g["icon"] as? String) ?? (props?["icon"] as? String)
                            guilds.append(Guild(id: gid, name: name, icon: icon))
                        }
                        guilds.sort { $0.name < $1.name }
                    }
                    if !guilds.isEmpty {
                        DiscordTokenSessionPool.shared.storeCachedGuilds(guilds, for: token)
                    }
                    // Giữ phiên ấm ngắn (~0.9s) trước khi đóng sạch (code 1000) để Discord không xem là kết nối lỗi đột ngột
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    return DiscordGatewayVerifiedAccount(user: user, guilds: guilds)
                }
                if op == 9 {
                    throw NSError(domain: "Remote", code: 503, userInfo: [NSLocalizedDescriptionKey: "Discord Gateway trả về Invalid Session, vui lòng thử lại."])
                }
            }
        } catch {
            let code = max(readCloseCode(), ws.closeCode.rawValue)
            if code == 4004 {
                throw NSError(
                    domain: "Remote",
                    code: 401,
                    userInfo: [NSLocalizedDescriptionKey: "{\"message\": \"401: Unauthorized\", \"code\": 0}"]
                )
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            let postCode = max(readCloseCode(), ws.closeCode.rawValue)
            if postCode == 4004 {
                throw NSError(
                    domain: "Remote",
                    code: 401,
                    userInfo: [NSLocalizedDescriptionKey: "{\"message\": \"401: Unauthorized\", \"code\": 0}"]
                )
            }
            throw error
        }

        throw NSError(domain: "Remote", code: -1001, userInfo: [NSLocalizedDescriptionKey: "Hết thời gian chờ READY từ Discord Gateway."])
    }
}

// ==============================================================================
// MARK: - RECHECK SHEET QUA ỨNG DỤNG DISCORD THẬT (CHECK LIVE KHÔNG BAO GIỜ DIE TOKEN OAN)
// ==============================================================================

struct DiscordWebRecheckSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss

    @State private var targetIds: [UUID] = []
    @State private var currentIndex: Int = 0
    @State private var activeURL: URL? = nil
    @State private var activeTokenRaw: String = ""
    @State private var activeDisplayName: String = ""
    @State private var statusText: String = "Đang chuẩn bị phiên Discord thật..."
    @State private var reloadNonce: Int = 0
    @State private var isPreparing: Bool = true
    @State private var isFinished: Bool = false
    @State private var summaryMessage: String? = nil
    @State private var updatedEntries: [TokenStatusEntryDTO] = []
    @State private var liveCountResult: Int = 0
    @State private var dieCountResult: Int = 0
    @State private var skippedCountResult: Int = 0
    @State private var isHandlingOutcome: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Header tiến độ kiểm tra
                HStack(spacing: 10) {
                    if !isFinished {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.green)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(targetIds.isEmpty
                            ? "Check Live qua Discord thật"
                            : "Kiểm tra Token \(min(currentIndex + 1, targetIds.count))/\(targetIds.count)\(activeDisplayName.isEmpty ? "" : " • \(activeDisplayName)")"
                        )
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        Text(statusText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(UIColor.secondarySystemGroupedBackground))

                Divider()

                if let msg = summaryMessage {
                    VStack(spacing: 14) {
                        Image(systemName: dieCountResult == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(dieCountResult == 0 ? .green : .orange)
                        Text(msg)
                            .font(.subheadline.bold())
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        Button {
                            dismiss()
                        } label: {
                            Text("Hoàn tất")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 11)
                                .background(StudioPalette.tokenGradient, in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(UIColor.systemGroupedBackground))
                } else if !isPreparing, let url = activeURL, !activeTokenRaw.isEmpty {
                    DiscordRealWebView(
                        mode: .tokenLogin(rawToken: activeTokenRaw),
                        targetURL: url,
                        reloadNonce: reloadNonce,
                        onStatusChange: { txt in
                            statusText = txt
                        },
                        onOutcome: { outcome in
                            handleCurrentOutcome(outcome)
                        }
                    )
                    .id("\(currentIndex)_\(activeTokenRaw.hashValue)")
                } else {
                    VStack(spacing: 12) {
                        ProgressView().scaleEffect(1.2)
                        Text(statusText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Check Live (Discord thật)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        app.isCheckingToken = false
                        dismiss()
                    }
                }
                if !isPreparing && !isFinished && activeURL != nil {
                    ToolbarItemGroup(placement: .confirmationAction) {
                        Button("Bỏ qua") {
                            handleCurrentOutcome(.failed(message: "Người dùng bỏ qua"))
                        }
                        Button("Tải lại") { reloadNonce += 1 }
                    }
                }
            }
            .onDisappear {
                app.isCheckingToken = false
            }
            .task {
                await beginSession()
            }
        }
    }

    @MainActor
    private func beginSession() async {
        guard !app.tokens.isEmpty else {
            summaryMessage = "Chưa có Token nào để kiểm tra."
            isFinished = true
            return
        }
        app.isCheckingToken = true
        let prepared = await app.prepareTokenFeatureAuthForWebSession()
        if let err = prepared.error {
            app.isCheckingToken = false
            summaryMessage = err
            isFinished = true
            return
        }
        guard let appUrl = prepared.appURL else {
            app.isCheckingToken = false
            summaryMessage = "Không lấy được đường dẫn Discord từ máy chủ."
            isFinished = true
            return
        }

        activeURL = appUrl
        targetIds = app.tokens.map { $0.id }
        currentIndex = 0
        updatedEntries = []
        liveCountResult = 0
        dieCountResult = 0
        skippedCountResult = 0
        isPreparing = false
        loadCurrentToken()
    }

    @MainActor
    private func loadCurrentToken() {
        isHandlingOutcome = false
        while currentIndex < targetIds.count {
            let tid = targetIds[currentIndex]
            if let t = app.tokens.first(where: { $0.id == tid }) {
                let clean = sanitizeDiscordToken(t.token)
                if clean.isEmpty {
                    if let entry = app.applyWebRecheckTokenRejection(id: tid, statusCode: 401, note: "Token trống hoặc sai định dạng") {
                        updatedEntries.append(entry)
                    }
                    dieCountResult += 1
                    currentIndex += 1
                    continue
                }
                activeTokenRaw = clean
                activeDisplayName = t.username
                statusText = "Đang mở phiên Discord thật cho \(t.username)..."
                return
            }
            currentIndex += 1
        }
        finishAll()
    }

    @MainActor
    private func handleCurrentOutcome(_ outcome: DiscordWebLoginOutcome) {
        guard currentIndex < targetIds.count, !isFinished, !isHandlingOutcome else { return }
        isHandlingOutcome = true
        let tid = targetIds[currentIndex]
        switch outcome {
        case .success(let res):
            if let entry = app.applyWebRecheckTokenSuccess(id: tid, result: res) {
                updatedEntries.append(entry)
            }
            liveCountResult += 1
        case .tokenRejected(let code, let msg):
            if let entry = app.applyWebRecheckTokenRejection(id: tid, statusCode: code, note: msg) {
                updatedEntries.append(entry)
            }
            dieCountResult += 1
        case .failed(_):
            // Lỗi mạng tạm thời -> GIỮ NGUYÊN trạng thái cũ của Token, tuyệt đối không báo DIE oan!
            skippedCountResult += 1
        }

        currentIndex += 1
        if currentIndex < targetIds.count {
            statusText = "Chuẩn bị chuyển sang Token tiếp theo..."
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 550_000_000)
                loadCurrentToken()
            }
        } else {
            finishAll()
        }
    }

    @MainActor
    private func finishAll() {
        isFinished = true
        let entriesToSync = updatedEntries
        let skipped = skippedCountResult
        Task { @MainActor in
            await app.finalizeWebRecheck(entries: entriesToSync, skippedCount: skipped)
            app.isCheckingToken = false
            if skipped == 0 && dieCountResult == 0 {
                summaryMessage = "Hoàn tất! \(liveCountResult) Token đang LIVE ổn định qua phiên Discord thật."
                try? await Task.sleep(nanoseconds: 800_000_000)
                dismiss()
            } else {
                var parts: [String] = []
                if liveCountResult > 0 { parts.append("\(liveCountResult) LIVE") }
                if dieCountResult > 0 { parts.append("\(dieCountResult) DIE") }
                if skipped > 0 { parts.append("\(skipped) giữ nguyên do lỗi mạng") }
                summaryMessage = "Kết quả kiểm tra: " + parts.joined(separator: " • ")
            }
        }
    }
}

// ==============================================================================
// MARK: - BATCH IMPORT SHEET TỪ FILE .TXT QUA ỨNG DỤNG DISCORD THẬT (WKWEBVIEW)
// ==============================================================================

struct DiscordWebBatchImportSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss

    let rawTokens: [String]

    @State private var queueTokens: [String] = []
    @State private var currentIndex: Int = 0
    @State private var activeURL: URL? = nil
    @State private var activeTokenRaw: String = ""
    @State private var statusText: String = "Đang chuẩn bị phiên Discord thật..."
    @State private var reloadNonce: Int = 0
    @State private var isPreparing: Bool = true
    @State private var isFinished: Bool = false
    @State private var summaryMessage: String? = nil
    @State private var liveCountResult: Int = 0
    @State private var dieCountResult: Int = 0
    @State private var skippedCountResult: Int = 0
    @State private var isHandlingOutcome: Bool = false

    private func maskedTokenLabel(_ raw: String) -> String {
        if raw.count > 12 {
            return "\(raw.prefix(6))...\(raw.suffix(4))"
        }
        return "Token"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if !isFinished {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.green)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(queueTokens.isEmpty
                            ? "Nhập Token qua Discord thật"
                            : "Nhập Token \(min(currentIndex + 1, queueTokens.count))/\(queueTokens.count) • \(maskedTokenLabel(activeTokenRaw))"
                        )
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        Text(statusText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if liveCountResult > 0 || dieCountResult > 0 {
                        HStack(spacing: 6) {
                            if liveCountResult > 0 {
                                Text("\(liveCountResult) LIVE")
                                    .font(.system(size: 10, weight: .black, design: .rounded))
                                    .foregroundColor(.green)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                            }
                            if dieCountResult > 0 {
                                Text("\(dieCountResult) DIE")
                                    .font(.system(size: 10, weight: .black, design: .rounded))
                                    .foregroundColor(.red)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.red.opacity(0.14), in: Capsule())
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(UIColor.secondarySystemGroupedBackground))

                Divider()

                if let msg = summaryMessage {
                    VStack(spacing: 14) {
                        Image(systemName: dieCountResult == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(dieCountResult == 0 ? .green : .orange)
                        Text(msg)
                            .font(.subheadline.bold())
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        Button {
                            dismiss()
                        } label: {
                            Text("Hoàn tất")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 11)
                                .background(StudioPalette.tokenGradient, in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(UIColor.systemGroupedBackground))
                } else if !isPreparing, let url = activeURL, !activeTokenRaw.isEmpty {
                    DiscordRealWebView(
                        mode: .tokenLogin(rawToken: activeTokenRaw),
                        targetURL: url,
                        reloadNonce: reloadNonce,
                        onStatusChange: { txt in
                            statusText = txt
                        },
                        onOutcome: { outcome in
                            handleCurrentOutcome(outcome)
                        }
                    )
                    .id("batch_\(currentIndex)_\(activeTokenRaw.hashValue)")
                } else {
                    VStack(spacing: 12) {
                        ProgressView().scaleEffect(1.2)
                        Text(statusText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Nhập File (Discord thật)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isFinished ? "Đóng" : "Dừng") {
                        app.isCheckingToken = false
                        dismiss()
                    }
                }
                if !isPreparing && !isFinished && activeURL != nil {
                    ToolbarItemGroup(placement: .confirmationAction) {
                        Button("Bỏ qua") {
                            handleCurrentOutcome(.failed(message: "Người dùng bỏ qua"))
                        }
                        Button("Tải lại") { reloadNonce += 1 }
                    }
                }
            }
            .onDisappear {
                app.isCheckingToken = false
            }
            .task {
                await beginBatch()
            }
        }
    }

    @MainActor
    private func beginBatch() async {
        let existing = Set(app.tokens.map { sanitizeDiscordToken($0.token) })
        var seen = Set<String>()
        let filtered = rawTokens
            .map { sanitizeDiscordToken($0) }
            .filter { !$0.isEmpty && !existing.contains($0) && seen.insert($0).inserted }

        guard !filtered.isEmpty else {
            summaryMessage = "Tất cả Token trong file đã có sẵn trong danh sách hoặc file không có Token hợp lệ."
            isFinished = true
            return
        }

        app.isCheckingToken = true
        let prepared = await app.prepareTokenFeatureAuthForWebSession()
        if let err = prepared.error {
            app.isCheckingToken = false
            summaryMessage = err
            isFinished = true
            return
        }
        guard let appUrl = prepared.appURL else {
            app.isCheckingToken = false
            summaryMessage = "Không lấy được đường dẫn Discord từ máy chủ."
            isFinished = true
            return
        }

        activeURL = appUrl
        queueTokens = filtered
        currentIndex = 0
        liveCountResult = 0
        dieCountResult = 0
        skippedCountResult = 0
        isPreparing = false
        loadCurrentToken()
    }

    @MainActor
    private func loadCurrentToken() {
        isHandlingOutcome = false
        guard currentIndex < queueTokens.count else {
            finishBatch()
            return
        }
        let tok = queueTokens[currentIndex]
        activeTokenRaw = tok
        statusText = "Đang mở phiên Discord thật cho \(maskedTokenLabel(tok))..."
    }

    @MainActor
    private func handleCurrentOutcome(_ outcome: DiscordWebLoginOutcome) {
        guard currentIndex < queueTokens.count, !isFinished, !isHandlingOutcome else { return }
        isHandlingOutcome = true
        let tok = queueTokens[currentIndex]
        Task { @MainActor in
            switch outcome {
            case .success(let res):
                if let err = await app.completeWebLoggedInToken(res) {
                    isFinished = true
                    app.isCheckingToken = false
                    summaryMessage = err
                    return
                }
                liveCountResult += 1
            case .tokenRejected(let code, let msg):
                await app.recordWebRejectedToken(tok, statusCode: code, note: msg)
                dieCountResult += 1
            case .failed(_):
                skippedCountResult += 1
            }

            currentIndex += 1
            if currentIndex < queueTokens.count {
                statusText = "Chuẩn bị chuyển sang Token tiếp theo..."
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !isFinished {
                    loadCurrentToken()
                }
            } else {
                finishBatch()
            }
        }
    }

    @MainActor
    private func finishBatch() {
        isFinished = true
        app.isCheckingToken = false
        if skippedCountResult == 0 && dieCountResult == 0 {
            summaryMessage = "Đã nhập thành công \(liveCountResult) Token LIVE qua phiên Discord thật!"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                dismiss()
            }
        } else {
            var parts: [String] = []
            if liveCountResult > 0 { parts.append("\(liveCountResult) LIVE") }
            if dieCountResult > 0 { parts.append("\(dieCountResult) DIE") }
            if skippedCountResult > 0 { parts.append("\(skippedCountResult) bỏ qua do lỗi mạng") }
            summaryMessage = "Kết quả nhập file: " + parts.joined(separator: " • ")
        }
    }
}
