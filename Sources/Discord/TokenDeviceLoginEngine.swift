import Foundation
import CryptoKit
import Combine

// ==============================================================================
// MARK: - iPHONE 18 PRO MAX AUTO DEVICE LOGIN ENGINE (GATEWAY IDENTIFY + KEEP ONLINE)
// ==============================================================================

enum DeviceLoginPhase: String, Codable, Equatable {
    case idle
    case loggingIn
    case loggedIn
    case online
    case failed
}

struct DeviceLoginSessionState: Equatable {
    var phase: DeviceLoginPhase = .idle
    var deviceLabel: String = "iPhone 18 Pro Max"
    var sessionId: String? = nil
    var lastLoginAt: Date? = nil
    var detail: String = ""
    var isFatalAuth: Bool = false
}

struct DeviceLoginResult {
    let success: Bool
    let deviceLabel: String
    let sessionId: String?
    let isKeepingOnline: Bool
    let isFatalAuth: Bool
    let errorMessage: String?
    var user: DiscordUser? = nil
}

enum DeviceLoginPresenceMode: String, CaseIterable, Identifiable {
    case online = "online"
    case idle = "idle"
    case dnd = "dnd"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .online: return "Trực tuyến"
        case .idle: return "Chờ"
        case .dnd: return "Không làm phiền"
        }
    }
}

/// Phiên Gateway Discord nhẹ dành riêng cho cơ chế tự động Login Token bằng thiết bị iPhone 18 Pro Max.
/// - Chế độ mặc định (keepOnline == false): Kết nối Gateway -> nhận Op 10 HELLO -> gửi Op 2 IDENTIFY
///   (os: iOS, browser: Discord iOS, device: iPhone 18 Pro Max, device_model: iPhone19,3) -> đợi READY
///   -> giữ nhẹ warmupHoldSec (~2.2s) để Discord ghi nhận phiên thiết bị -> đóng kết nối sạch.
/// - Chế độ giữ Online (keepOnline == true): Duy trì kết nối WebSocket + Heartbeat + Op 6 RESUME
///   hiển thị trạng thái Mobile Online (Discord iOS) cho đến khi người dùng tắt hoặc xoá Token.
/// - An toàn tuyệt đối với mã đóng 4004 / 4010...4014: dừng ngay lập tức, KHÔNG spam nối lại.
final class DeviceLoginGatewaySession: NSObject, URLSessionWebSocketDelegate {
    let tokenKey: String
    let token: String
    let scope: FeatureScope
    let deviceLabel: String

    private let stateLock = NSLock()
    private var urlSession: URLSession?
    private var wsTask: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var warmupCloseTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    private var gatewaySeq: Int? = nil
    private var gatewaySessionId: String? = nil
    private var isStopped: Bool = false
    private var isKeepingOnline: Bool = false
    private var presenceStatus: String = "online"
    private var hasReceivedReady: Bool = false
    private var readyContinuation: CheckedContinuation<DeviceLoginResult, Never>?

    var onStateChanged: ((DeviceLoginSessionState) -> Void)?
    var onSessionEnded: (() -> Void)?

    init(tokenKey: String, rawToken: String, scope: FeatureScope, deviceLabel: String) {
        self.tokenKey = tokenKey
        self.token = sanitizeDiscordToken(rawToken)
        self.scope = scope
        self.deviceLabel = deviceLabel
        super.init()
    }

    deinit {
        stop(silent: true)
    }

    var isActiveOnline: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !isStopped && isKeepingOnline
    }

    func connectAndLogin(
        gatewayURL: URL,
        keepOnline: Bool,
        status: String,
        identifyTimeoutSec: Double,
        warmupHoldSec: Double,
        waitForWarmupClose: Bool
    ) async -> DeviceLoginResult {
        withStateLock {
            isStopped = false
            isKeepingOnline = keepOnline
            presenceStatus = status
            hasReceivedReady = false
            gatewaySeq = nil
            gatewaySessionId = nil
        }

        emitState(DeviceLoginSessionState(
            phase: .loggingIn,
            deviceLabel: deviceLabel,
            sessionId: nil,
            lastLoginAt: nil,
            detail: "Đang xác lập phiên \(deviceLabel)...",
            isFatalAuth: false
        ))

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<DeviceLoginResult, Never>) in
            withStateLock {
                readyContinuation = continuation
            }

            timeoutTask?.cancel()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(6.0, identifyTimeoutSec) * 1_000_000_000))
                guard let self = self, !Task.isCancelled else { return }
                let didReady = self.readFlag { self.hasReceivedReady }
                if !didReady {
                    self.failAndStop(
                        message: "Hết thời gian chờ phản hồi Gateway (\(Int(identifyTimeoutSec))s).",
                        isFatalAuth: false
                    )
                }
            }

            openSocket(gatewayURL: gatewayURL, warmupHoldSec: warmupHoldSec)
        }

        if result.success && !keepOnline && waitForWarmupClose {
            let holdNs = UInt64(min(max(warmupHoldSec, 0.8), 4.0) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: holdNs)
            gracefulWarmupClose(sessionId: result.sessionId)
        }

        return result
    }

    func updatePresence(status: String) {
        stateLock.lock()
        presenceStatus = status
        let ws = wsTask
        let active = !isStopped && isKeepingOnline && hasReceivedReady
        stateLock.unlock()
        guard active, let ws = ws else { return }
        let safeStatus = ["online", "idle", "dnd", "invisible"].contains(status) ? status : "online"
        let payload: [String: Any] = [
            "op": 3,
            "d": [
                "since": 0,
                "activities": [],
                "status": safeStatus,
                "afk": false
            ]
        ]
        sendJSON(payload, on: ws)
    }

    func stop(silent: Bool = false) {
        let pendingCont: CheckedContinuation<DeviceLoginResult, Never>?
        stateLock.lock()
        let wasAlreadyStopped = isStopped
        isStopped = true
        isKeepingOnline = false
        pendingCont = readyContinuation
        readyContinuation = nil
        let curWs = wsTask
        let curSess = urlSession
        wsTask = nil
        urlSession = nil
        let hb = heartbeatTask
        let ls = listenTask
        let to = timeoutTask
        let wc = warmupCloseTask
        let rc = reconnectTask
        heartbeatTask = nil
        listenTask = nil
        timeoutTask = nil
        warmupCloseTask = nil
        reconnectTask = nil
        stateLock.unlock()

        hb?.cancel()
        ls?.cancel()
        to?.cancel()
        wc?.cancel()
        rc?.cancel()
        curWs?.cancel(with: .normalClosure, reason: nil)
        curSess?.invalidateAndCancel()

        if let cont = pendingCont {
            cont.resume(returning: DeviceLoginResult(
                success: false,
                deviceLabel: deviceLabel,
                sessionId: nil,
                isKeepingOnline: false,
                isFatalAuth: false,
                errorMessage: "Đã huỷ phiên đăng nhập."
            ))
        }
        if !silent && !wasAlreadyStopped {
            onSessionEnded?()
        }
    }

    private func openSocket(gatewayURL: URL, warmupHoldSec: Double) {
        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            return
        }
        let oldWs = wsTask
        let oldSess = urlSession
        let oldHb = heartbeatTask
        let oldLs = listenTask
        wsTask = nil
        urlSession = nil
        heartbeatTask = nil
        listenTask = nil
        stateLock.unlock()

        oldHb?.cancel()
        oldLs?.cancel()
        oldWs?.cancel(with: .goingAway, reason: nil)
        oldSess?.invalidateAndCancel()

        // Dùng đúng cấu hình URLSession chuẩn giống hệt VoiceGatewaySession & FakeGameGatewaySession (không gắn Authorization vào HTTP Upgrade)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 604800

        let sess = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        var req = URLRequest(url: gatewayURL)
        req.timeoutInterval = 30
        for (hk, hv) in RemoteFeatureVault.shared.deviceLoginWebSocketHeaders(scope: scope) {
            req.setValue(hv, forHTTPHeaderField: hk)
        }
        let ws = sess.webSocketTask(with: req)
        ws.maximumMessageSize = 64 * 1024 * 1024

        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            ws.cancel(with: .normalClosure, reason: nil)
            sess.invalidateAndCancel()
            return
        }
        urlSession = sess
        wsTask = ws
        stateLock.unlock()

        ws.resume()

        let task = Task { [weak self] in
            guard let self = self else { return }
            do {
                while !Task.isCancelled {
                    if self.readFlag({ self.isStopped }) { break }
                    let msg = try await ws.receive()
                    switch msg {
                    case .string(let s):
                        await self.handleMessage(s, on: ws, gatewayURL: gatewayURL, warmupHoldSec: warmupHoldSec)
                    case .data(let d):
                        if let s = String(data: d, encoding: .utf8) {
                            await self.handleMessage(s, on: ws, gatewayURL: gatewayURL, warmupHoldSec: warmupHoldSec)
                        }
                    @unknown default:
                        break
                    }
                }
            } catch {
                let code = ws.closeCode.rawValue
                if code == 4004 || (4010...4014).contains(code) {
                    self.failAndStop(
                        message: "Discord từ chối xác thực Gateway (Mã \(code)).",
                        isFatalAuth: true
                    )
                    return
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
                let postCode = ws.closeCode.rawValue
                if postCode == 4004 || (4010...4014).contains(postCode) {
                    self.failAndStop(
                        message: "Discord từ chối xác thực Gateway (Mã \(postCode)).",
                        isFatalAuth: true
                    )
                    return
                }

                let snapshot = self.readSocketSnapshot(matching: ws)
                if snapshot.isStopped || !snapshot.isCurrentSocket || Task.isCancelled {
                    return
                }

                if !snapshot.hasReady {
                    self.failAndStop(
                        message: "Không thể hoàn tất đăng nhập Gateway (\(error.localizedDescription)).",
                        isFatalAuth: false
                    )
                } else if snapshot.keepOnline {
                    self.scheduleReconnect(delaySec: Double.random(in: 4.2...6.8), gatewayURL: gatewayURL, warmupHoldSec: warmupHoldSec)
                }
            }
        }

        stateLock.lock()
        listenTask = task
        stateLock.unlock()
    }

    private func handleMessage(_ text: String, on ws: URLSessionWebSocketTask, gatewayURL: URL, warmupHoldSec: Double) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = json["op"] as? Int else { return }

        if let s = json["s"] as? Int {
            withStateLock {
                gatewaySeq = s
            }
        }

        switch op {
        case 10: // HELLO
            if let dd = json["d"] as? [String: Any],
               let hb = (dd["heartbeat_interval"] as? Int) ?? (dd["heartbeat_interval"] as? NSNumber)?.intValue {
                startHeartbeat(intervalMs: hb, on: ws)
                let resumeInfo = readResumeInfo()
                if let sid = resumeInfo.sessionId, !sid.isEmpty, let seq = resumeInfo.seq {
                    sendResume(sessionId: sid, seq: seq, on: ws)
                } else {
                    sendIdentify(on: ws)
                }
            }

        case 1: // Immediate heartbeat requested by Discord
            let seqStr = readResumeInfo().seq.map { String($0) } ?? "null"
            try? await ws.send(.string("{\"op\":1,\"d\":\(seqStr)}"))

        case 0: // DISPATCH
            let eventName = json["t"] as? String
            if eventName == "READY" {
                let dd = json["d"] as? [String: Any]
                let sid = dd?["session_id"] as? String
                var readyUser: DiscordUser? = nil
                if let uDict = dd?["user"] as? [String: Any],
                   let uid = uDict["id"] as? String, !uid.isEmpty,
                   let uname = uDict["username"] as? String {
                    let gName = uDict["global_name"] as? String
                    let av = uDict["avatar"] as? String
                    readyUser = DiscordUser(id: uid, username: uname, globalName: gName, avatar: av)
                }
                let now = Date()

                let readySnap: (keepOnline: Bool, cont: CheckedContinuation<DeviceLoginResult, Never>?, timeout: Task<Void, Never>?) = withStateLock {
                    hasReceivedReady = true
                    if let sid = sid, !sid.isEmpty { gatewaySessionId = sid }
                    let keepOnline = isKeepingOnline
                    let cont = readyContinuation
                    readyContinuation = nil
                    let to = timeoutTask
                    timeoutTask = nil
                    return (keepOnline, cont, to)
                }

                let keepOnline = readySnap.keepOnline
                readySnap.timeout?.cancel()

                let nextState = DeviceLoginSessionState(
                    phase: keepOnline ? .online : .loggedIn,
                    deviceLabel: deviceLabel,
                    sessionId: sid,
                    lastLoginAt: now,
                    detail: keepOnline
                        ? "Đang Online Mobile (\(deviceLabel))"
                        : "Đã xác lập phiên \(deviceLabel)",
                    isFatalAuth: false
                )
                emitState(nextState)

                if let cont = readySnap.cont {
                    cont.resume(returning: DeviceLoginResult(
                        success: true,
                        deviceLabel: deviceLabel,
                        sessionId: sid,
                        isKeepingOnline: keepOnline,
                        isFatalAuth: false,
                        errorMessage: nil,
                        user: readyUser
                    ))
                }

                if !keepOnline {
                    scheduleWarmupGracefulClose(holdSec: warmupHoldSec, sessionId: sid)
                }
            } else if eventName == "RESUMED" {
                let keepOnline = readFlag { self.isKeepingOnline }
                if keepOnline {
                    emitState(DeviceLoginSessionState(
                        phase: .online,
                        deviceLabel: deviceLabel,
                        sessionId: readResumeInfo().sessionId,
                        lastLoginAt: Date(),
                        detail: "Đã khôi phục Online (\(deviceLabel))",
                        isFatalAuth: false
                    ))
                }
            }

        case 11: // HEARTBEAT ACK
            let snap = readSocketSnapshot(matching: ws)
            if snap.hasReady && !snap.keepOnline && !snap.isStopped {
                let sid = readResumeInfo().sessionId
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    self?.gracefulWarmupClose(sessionId: sid)
                }
            }

        case 7: // RECONNECT
            if readFlag({ !self.isStopped && self.isKeepingOnline }) {
                scheduleReconnect(delaySec: 2.2, gatewayURL: gatewayURL, warmupHoldSec: warmupHoldSec)
            }

        case 9: // INVALID SESSION
            let resumable = (json["d"] as? Bool) ?? false
            if !resumable {
                withStateLock {
                    gatewaySessionId = nil
                    gatewaySeq = nil
                }
            }
            let snap = readSocketSnapshot(matching: ws)
            if snap.isStopped { return }
            if !snap.hasReady {
                failAndStop(message: "Gateway từ chối phiên (Op 9).", isFatalAuth: false)
            } else if snap.keepOnline {
                scheduleReconnect(delaySec: Double.random(in: 3.5...5.5), gatewayURL: gatewayURL, warmupHoldSec: warmupHoldSec)
            }

        default:
            break
        }
    }

    private func startHeartbeat(intervalMs: Int, on ws: URLSessionWebSocketTask) {
        let intervalSec = max(5.0, Double(intervalMs) / 1000.0)
        stateLock.lock()
        let oldHb = heartbeatTask
        stateLock.unlock()
        oldHb?.cancel()

        let task = Task { [weak self] in
            let initialJitter = intervalSec * Double.random(in: 0.25...0.75)
            try? await Task.sleep(nanoseconds: UInt64(initialJitter * 1_000_000_000))
            while !Task.isCancelled {
                guard let self = self else { break }
                let snap = self.readSocketSnapshot(matching: ws)
                if snap.isStopped || !snap.isCurrentSocket { break }
                let seqStr = self.readResumeInfo().seq.map { String($0) } ?? "null"
                try? await ws.send(.string("{\"op\":1,\"d\":\(seqStr)}"))
                try? await Task.sleep(nanoseconds: UInt64(intervalSec * 1_000_000_000))
            }
        }

        stateLock.lock()
        heartbeatTask = task
        stateLock.unlock()
    }

    private func sendIdentify(on ws: URLSessionWebSocketTask) {
        stateLock.lock()
        let status = presenceStatus
        stateLock.unlock()
        let payload = RemoteFeatureVault.shared.deviceLoginIdentifyPayload(
            scope: scope,
            token: token,
            status: status
        )
        sendJSON(payload, on: ws)
    }

    private func sendResume(sessionId: String, seq: Int, on ws: URLSessionWebSocketTask) {
        let payload: [String: Any] = [
            "op": 6,
            "d": [
                "token": token,
                "session_id": sessionId,
                "seq": seq
            ]
        ]
        sendJSON(payload, on: ws)
    }

    private func sendJSON(_ payload: [String: Any], on ws: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let str = String(data: data, encoding: .utf8) else { return }
        Task { try? await ws.send(.string(str)) }
    }

    private func scheduleWarmupGracefulClose(holdSec: Double, sessionId: String?) {
        let safeHold = min(max(holdSec, 15.0), 45.0)
        stateLock.lock()
        if warmupCloseTask != nil {
            stateLock.unlock()
            return
        }
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(safeHold * 1_000_000_000))
            guard let self = self, !Task.isCancelled else { return }
            self.gracefulWarmupClose(sessionId: sessionId)
        }
        warmupCloseTask = task
        stateLock.unlock()
    }

    private func gracefulWarmupClose(sessionId: String?) {
        stateLock.lock()
        if isStopped || isKeepingOnline {
            stateLock.unlock()
            return
        }
        isStopped = true
        let curWs = wsTask
        let curSess = urlSession
        wsTask = nil
        urlSession = nil
        let hb = heartbeatTask
        let ls = listenTask
        let to = timeoutTask
        let wc = warmupCloseTask
        heartbeatTask = nil
        listenTask = nil
        timeoutTask = nil
        warmupCloseTask = nil
        stateLock.unlock()

        hb?.cancel()
        ls?.cancel()
        to?.cancel()
        wc?.cancel()
        curWs?.cancel(with: .normalClosure, reason: nil)
        curSess?.invalidateAndCancel()

        emitState(DeviceLoginSessionState(
            phase: .loggedIn,
            deviceLabel: deviceLabel,
            sessionId: sessionId,
            lastLoginAt: Date(),
            detail: "Đã login thiết bị \(deviceLabel)",
            isFatalAuth: false
        ))
        onSessionEnded?()
    }

    private func scheduleReconnect(delaySec: Double, gatewayURL: URL, warmupHoldSec: Double) {
        stateLock.lock()
        if isStopped || !isKeepingOnline {
            stateLock.unlock()
            return
        }
        reconnectTask?.cancel()
        let task = Task { [weak self] in
            guard let self = self else { return }
            self.emitState(DeviceLoginSessionState(
                phase: .loggingIn,
                deviceLabel: self.deviceLabel,
                sessionId: self.readResumeInfo().sessionId,
                lastLoginAt: nil,
                detail: "Đang khôi phục phiên \(self.deviceLabel)...",
                isFatalAuth: false
            ))
            try? await Task.sleep(nanoseconds: UInt64(max(1.5, delaySec) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self.readFlag({ !self.isStopped && self.isKeepingOnline }) {
                let freshURL = RemoteFeatureVault.shared.deviceLoginGatewayURL(scope: self.scope) ?? gatewayURL
                guard SecurityGuard.shared.verifyExecutionPermit() else {
                    self.stop(silent: false)
                    return
                }
                self.openSocket(gatewayURL: freshURL, warmupHoldSec: warmupHoldSec)
            }
        }
        reconnectTask = task
        stateLock.unlock()
    }

    private func failAndStop(message: String, isFatalAuth: Bool) {
        let pendingCont: CheckedContinuation<DeviceLoginResult, Never>?
        stateLock.lock()
        let alreadyStopped = isStopped
        isStopped = true
        isKeepingOnline = false
        gatewaySessionId = nil
        gatewaySeq = nil
        pendingCont = readyContinuation
        readyContinuation = nil
        let curWs = wsTask
        let curSess = urlSession
        wsTask = nil
        urlSession = nil
        let hb = heartbeatTask
        let ls = listenTask
        let to = timeoutTask
        let wc = warmupCloseTask
        let rc = reconnectTask
        heartbeatTask = nil
        listenTask = nil
        timeoutTask = nil
        warmupCloseTask = nil
        reconnectTask = nil
        stateLock.unlock()

        hb?.cancel()
        ls?.cancel()
        to?.cancel()
        wc?.cancel()
        rc?.cancel()
        curWs?.cancel(with: .goingAway, reason: nil)
        curSess?.invalidateAndCancel()

        if !alreadyStopped || pendingCont != nil {
            emitState(DeviceLoginSessionState(
                phase: .failed,
                deviceLabel: deviceLabel,
                sessionId: nil,
                lastLoginAt: nil,
                detail: message,
                isFatalAuth: isFatalAuth
            ))
        }

        if let cont = pendingCont {
            cont.resume(returning: DeviceLoginResult(
                success: false,
                deviceLabel: deviceLabel,
                sessionId: nil,
                isKeepingOnline: false,
                isFatalAuth: isFatalAuth,
                errorMessage: message
            ))
        }
        if !alreadyStopped {
            onSessionEnded?()
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let code = closeCode.rawValue
        if code == 4004 || (4010...4014).contains(code) {
            failAndStop(
                message: "Discord từ chối xác thực Gateway (Mã \(code)).",
                isFatalAuth: true
            )
        }
    }

    private func emitState(_ st: DeviceLoginSessionState) {
        onStateChanged?(st)
    }

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    private func readFlag(_ getter: () -> Bool) -> Bool {
        return withStateLock(getter)
    }

    private func readResumeInfo() -> (sessionId: String?, seq: Int?) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (gatewaySessionId, gatewaySeq)
    }

    private func readSocketSnapshot(matching ws: URLSessionWebSocketTask) -> (isStopped: Bool, isCurrentSocket: Bool, hasReady: Bool, keepOnline: Bool) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (isStopped, wsTask === ws, hasReceivedReady, isKeepingOnline)
    }
}

// ==============================================================================
// MARK: - TOKEN DEVICE LOGIN MANAGER (SINGLETON CHO TAB TOKENS & USER NUKE)
// ==============================================================================

/// Bộ lưu cờ đồng bộ không gắn @MainActor để DiscordClient / UserNukeClient đọc an toàn từ mọi luồng
private final class DeviceLoginSyncStore: @unchecked Sendable {
    static let shared = DeviceLoginSyncStore()
    static let autoLoginKey = "QT_AutoDeviceLogin_iPhone18ProMax_Enabled"

    private let lock = NSLock()
    private var _autoLoginEnabled: Bool

    private init() {
        if UserDefaults.standard.object(forKey: Self.autoLoginKey) == nil {
            _autoLoginEnabled = true
        } else {
            _autoLoginEnabled = UserDefaults.standard.bool(forKey: Self.autoLoginKey)
        }
    }

    var autoLoginEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _autoLoginEnabled
    }

    func setAutoLoginEnabled(_ value: Bool) {
        lock.lock()
        _autoLoginEnabled = value
        lock.unlock()
    }
}

@MainActor
final class TokenDeviceLoginManager: ObservableObject {
    static let shared = TokenDeviceLoginManager()

    private enum DefaultsKey {
        static let autoLogin = DeviceLoginSyncStore.autoLoginKey
        static let keepOnline = "QT_AutoDeviceLogin_KeepOnline_Enabled"
        static let presence = "QT_AutoDeviceLogin_PresenceStatus"
    }

    nonisolated static var isAutoLoginEnabledSync: Bool {
        DeviceLoginSyncStore.shared.autoLoginEnabled
    }

    @Published var autoLoginEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoLoginEnabled, forKey: DefaultsKey.autoLogin)
            DeviceLoginSyncStore.shared.setAutoLoginEnabled(autoLoginEnabled)
        }
    }

    @Published var keepOnlineEnabled: Bool {
        didSet {
            UserDefaults.standard.set(keepOnlineEnabled, forKey: DefaultsKey.keepOnline)
            if !keepOnlineEnabled {
                stopAllKeepOnlineSessions(keepBadges: true)
            }
        }
    }

    @Published var presenceMode: DeviceLoginPresenceMode {
        didSet {
            UserDefaults.standard.set(presenceMode.rawValue, forKey: DefaultsKey.presence)
            for session in activeSessions.values where session.isActiveOnline {
                session.updatePresence(status: presenceMode.rawValue)
            }
        }
    }

    @Published private(set) var sessionStates: [String: DeviceLoginSessionState] = [:]
    @Published var isBatchLoggingIn: Bool = false
    @Published var batchProgressText: String = ""

    private var activeSessions: [String: DeviceLoginGatewaySession] = [:]

    private init() {
        let initialAuto: Bool
        if UserDefaults.standard.object(forKey: DefaultsKey.autoLogin) == nil {
            initialAuto = true
            UserDefaults.standard.set(true, forKey: DefaultsKey.autoLogin)
        } else {
            initialAuto = UserDefaults.standard.bool(forKey: DefaultsKey.autoLogin)
        }
        let initialKeep = UserDefaults.standard.bool(forKey: DefaultsKey.keepOnline)
        let savedPres = UserDefaults.standard.string(forKey: DefaultsKey.presence) ?? "online"

        self.autoLoginEnabled = initialAuto
        self.keepOnlineEnabled = initialKeep
        self.presenceMode = DeviceLoginPresenceMode(rawValue: savedPres) ?? .online
        DeviceLoginSyncStore.shared.setAutoLoginEnabled(initialAuto)
    }

    var deviceDisplayName: String {
        RemoteFeatureVault.shared.deviceLoginLabel(scope: .tokens)
    }

    var activeOnlineCount: Int {
        activeSessions.values.filter { $0.isActiveOnline }.count
    }

    var hasActiveOnlineSessions: Bool {
        activeOnlineCount > 0
    }

    nonisolated static func tokenKey(for rawToken: String) -> String {
        let clean = sanitizeDiscordToken(rawToken)
        let digest = SHA256.hash(data: Data(clean.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func state(for rawToken: String) -> DeviceLoginSessionState {
        let key = Self.tokenKey(for: rawToken)
        return sessionStates[key] ?? DeviceLoginSessionState(deviceLabel: deviceDisplayName)
    }

    func isOnline(rawToken: String) -> Bool {
        state(for: rawToken).phase == .online
    }

    func isLoggingIn(rawToken: String) -> Bool {
        state(for: rawToken).phase == .loggingIn
    }

    /// Đảm bảo đã có `gateway_url` hợp lệ từ Cloudflare Worker trước khi mở phiên đăng nhập thiết bị
    private func resolveGatewayURL(scope: FeatureScope) async -> URL? {
        if let existing = RemoteFeatureVault.shared.deviceLoginGatewayURL(scope: scope) {
            return existing
        }
        _ = await LicenseManager.shared.authorizeFeature(scope)
        if let afterPrimary = RemoteFeatureVault.shared.deviceLoginGatewayURL(scope: scope) {
            return afterPrimary
        }
        // Fallback an toàn nếu server Worker chưa kịp deploy trường gateway_url trong scope tokens:
        // mượn gateway_url từ một scope Gateway hợp lệ mà License đang được mở khoá (tuyệt đối không hardcode URL).
        let lic = LicenseManager.shared
        let candidates: [FeatureScope] = [.userNuke, .voice, .fakeGame, .music, .liveMic]
        for candidate in candidates where candidate != scope && lic.isFeatureUnlocked(candidate) {
            if await lic.authorizeFeature(candidate),
               let url = RemoteFeatureVault.shared.deviceLoginGatewayURL(scope: scope) {
                return url
            }
        }
        return nil
    }

    /// Tự động mở phiên đăng nhập Discord Gateway dưới danh tính thiết bị iPhone 18 Pro Max
    func loginToken(
        _ rawToken: String,
        scope: FeatureScope,
        forceKeepOnline: Bool? = nil,
        waitForWarmupClose: Bool = false
    ) async -> DeviceLoginResult {
        let clean = sanitizeDiscordToken(rawToken)
        let devLabel = RemoteFeatureVault.shared.deviceLoginLabel(scope: scope)
        guard !clean.isEmpty else {
            return DeviceLoginResult(
                success: false,
                deviceLabel: devLabel,
                sessionId: nil,
                isKeepingOnline: false,
                isFatalAuth: true,
                errorMessage: "Token trống."
            )
        }

        guard SecurityGuard.shared.verifyExecutionPermit() else {
            return DeviceLoginResult(
                success: false,
                deviceLabel: devLabel,
                sessionId: nil,
                isKeepingOnline: false,
                isFatalAuth: false,
                errorMessage: "Phiên xác thực máy chủ chưa sẵn sàng."
            )
        }

        let key = Self.tokenKey(for: clean)
        let shouldKeepOnline = forceKeepOnline ?? keepOnlineEnabled

        // Nếu token này đang giữ Online sẵn và người dùng vẫn muốn giữ Online -> chỉ cập nhật presence
        if shouldKeepOnline, let existing = activeSessions[key], existing.isActiveOnline {
            existing.updatePresence(status: presenceMode.rawValue)
            return DeviceLoginResult(
                success: true,
                deviceLabel: existing.deviceLabel,
                sessionId: sessionStates[key]?.sessionId,
                isKeepingOnline: true,
                isFatalAuth: false,
                errorMessage: nil
            )
        }

        guard let gatewayURL = await resolveGatewayURL(scope: scope) else {
            let msg = "Chưa lấy được cấu hình Gateway từ máy chủ (hãy cập nhật Cloudflare Worker hoặc thử lại)."
            sessionStates[key] = DeviceLoginSessionState(
                phase: .failed,
                deviceLabel: devLabel,
                sessionId: nil,
                lastLoginAt: nil,
                detail: msg,
                isFatalAuth: false
            )
            return DeviceLoginResult(
                success: false,
                deviceLabel: devLabel,
                sessionId: nil,
                isKeepingOnline: false,
                isFatalAuth: false,
                errorMessage: msg
            )
        }

        let resolvedLabel = RemoteFeatureVault.shared.deviceLoginLabel(scope: scope)
        let timings = RemoteFeatureVault.shared.deviceLoginTimings(scope: scope)

        // Dừng sạch phiên cũ (nếu có) trước khi mở phiên mới cho cùng token
        if let prev = activeSessions.removeValue(forKey: key) {
            prev.stop(silent: true)
        }

        let session = DeviceLoginGatewaySession(
            tokenKey: key,
            rawToken: clean,
            scope: scope,
            deviceLabel: resolvedLabel
        )
        session.onStateChanged = { [weak self] newState in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.sessionStates[key] = newState
                self.syncBackgroundKeepAlive()
            }
        }
        session.onSessionEnded = { [weak self, weak session] in
            Task { @MainActor [weak self, weak session] in
                guard let self = self else { return }
                if let s = session, self.activeSessions[key] === s {
                    self.activeSessions.removeValue(forKey: key)
                }
                self.syncBackgroundKeepAlive()
            }
        }
        activeSessions[key] = session

        let result = await session.connectAndLogin(
            gatewayURL: gatewayURL,
            keepOnline: shouldKeepOnline,
            status: presenceMode.rawValue,
            identifyTimeoutSec: timings.identifyTimeoutSec,
            warmupHoldSec: timings.warmupHoldSec,
            waitForWarmupClose: waitForWarmupClose
        )

        if !result.success {
            if activeSessions[key] === session {
                activeSessions.removeValue(forKey: key)
            }
        }
        syncBackgroundKeepAlive()
        return result
    }

    /// Chạy login hàng loạt toàn bộ Token LIVE bằng thiết bị iPhone 18 Pro Max (có giãn nhịp an toàn)
    func loginAllValidTokens(
        _ tokens: [TokenInfo],
        scope: FeatureScope,
        onTokenLoggedIn: (@MainActor (UUID, String, Date) -> Void)? = nil
    ) async {
        let validTokens = tokens.filter { $0.isValid }
        guard !validTokens.isEmpty, !isBatchLoggingIn else { return }
        isBatchLoggingIn = true
        defer {
            isBatchLoggingIn = false
            batchProgressText = ""
        }

        var doneCount = 0
        for (idx, t) in validTokens.enumerated() {
            batchProgressText = "Đang login \(idx + 1)/\(validTokens.count) (\(deviceDisplayName))..."
            let res = await loginToken(t.token, scope: scope, waitForWarmupClose: false)
            if res.success {
                doneCount += 1
                onTokenLoggedIn?(t.id, res.deviceLabel, Date())
            }
            if idx + 1 < validTokens.count {
                let jitterNs = UInt64(Double.random(in: 2.20...3.40) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: jitterNs)
            }
        }
        batchProgressText = "Hoàn tất \(doneCount)/\(validTokens.count) token"
    }

    func stopSession(forRawToken rawToken: String, keepBadge: Bool = true) {
        let key = Self.tokenKey(for: rawToken)
        if let sess = activeSessions.removeValue(forKey: key) {
            sess.stop(silent: true)
        }
        if keepBadge, var st = sessionStates[key], st.phase == .online {
            st.phase = .loggedIn
            st.detail = "Đã ngắt treo Online • \(st.deviceLabel)"
            sessionStates[key] = st
        } else if !keepBadge {
            sessionStates.removeValue(forKey: key)
        }
        syncBackgroundKeepAlive()
    }

    func stopAllKeepOnlineSessions(keepBadges: Bool = true) {
        let keys = Array(activeSessions.keys)
        for key in keys {
            if let sess = activeSessions.removeValue(forKey: key) {
                sess.stop(silent: true)
            }
            if keepBadges, var st = sessionStates[key], st.phase == .online || st.phase == .loggingIn {
                st.phase = st.lastLoginAt != nil ? .loggedIn : .idle
                st.detail = st.lastLoginAt != nil ? "Đã login thiết bị \(st.deviceLabel)" : ""
                sessionStates[key] = st
            } else if !keepBadges {
                sessionStates.removeValue(forKey: key)
            }
        }
        syncBackgroundKeepAlive()
    }

    func clearState(forRawToken rawToken: String) {
        stopSession(forRawToken: rawToken, keepBadge: false)
    }

    private func syncBackgroundKeepAlive() {
        if hasActiveOnlineSessions {
            BackgroundManager.shared.start(tag: "deviceLogin")
        } else {
            BackgroundManager.shared.stop(tag: "deviceLogin")
        }
    }
}
