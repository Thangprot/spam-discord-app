import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Foundation

// ==============================================================================
// MARK: - PHOTO LIBRARY PICKER (CHỌN VIDEO HOẶC ẢNH TỪ APP ẢNH iPHONE — iOS 16+)
// ==============================================================================

enum PhotoLibraryFilterMode {
    case imagesAndVideos
    case imagesOnly
    case videosOnly
}

struct PhotoLibraryPicker: UIViewControllerRepresentable {
    let filterMode: PhotoLibraryFilterMode
    let onPickMediaURL: (URL, Bool) -> Void // (localURL, isImage)
    var onCancel: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        switch filterMode {
        case .imagesAndVideos:
            config.filter = .any(of: [.images, .videos])
        case .imagesOnly:
            config.filter = .images
        case .videosOnly:
            config.filter = .videos
        }
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoLibraryPicker

        init(_ parent: PhotoLibraryPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let first = results.first else {
                parent.onCancel?()
                return
            }
            let provider = first.itemProvider
            let fm = FileManager.default
            let cacheDir = (fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
                .appendingPathComponent("TreoMedia", isDirectory: true)
            try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

            // 1. Ưu tiên kiểm tra Video trước
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { tempURL, _ in
                    guard let src = tempURL else { return }
                    let ext = src.pathExtension.isEmpty ? "mp4" : src.pathExtension
                    let safeName = "photo_vid_\(UUID().uuidString.prefix(8)).\(ext)"
                    let dest = cacheDir.appendingPathComponent(safeName)
                    try? fm.removeItem(at: dest)
                    do {
                        try fm.copyItem(at: src, to: dest)
                        DispatchQueue.main.async {
                            self.parent.onPickMediaURL(dest, false)
                        }
                    } catch {
                        // Fallback đọc data nếu copyItem bị giới hạn sandbox
                        if let d = try? Data(contentsOf: src), (try? d.write(to: dest)) != nil {
                            DispatchQueue.main.async {
                                self.parent.onPickMediaURL(dest, false)
                            }
                        }
                    }
                }
                return
            }

            // 2. Xử lý Ảnh tĩnh (HEIC / PNG / JPG / Live Photo frame) -> chuẩn hóa chiều đứng EXIF
            if provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadObject(ofClass: UIImage.self) { obj, _ in
                    guard let img = obj as? UIImage else { return }
                    let maxDim: CGFloat = 1920
                    let scale = min(maxDim / max(img.size.width, 1), maxDim / max(img.size.height, 1), 1.0)
                    let targetSize = CGSize(
                        width: max(2, round(img.size.width * scale)),
                        height: max(2, round(img.size.height * scale))
                    )
                    let fmt = UIGraphicsImageRendererFormat()
                    fmt.scale = 1.0
                    let normalized = UIGraphicsImageRenderer(size: targetSize, format: fmt).image { _ in
                        img.draw(in: CGRect(origin: .zero, size: targetSize))
                    }
                    guard let jpg = normalized.jpegData(compressionQuality: 0.88) else { return }
                    let dest = cacheDir.appendingPathComponent("photo_img_\(UUID().uuidString.prefix(8)).jpg")
                    if (try? jpg.write(to: dest, options: .atomic)) != nil {
                        DispatchQueue.main.async {
                            self.parent.onPickMediaURL(dest, true)
                        }
                    }
                }
            }
        }
    }
}

// ==============================================================================
// MARK: - FAKE GAME MODELS & PRESETS (CÓ SẴN ID CHUẨN DISCORD + ẢNH GỐC CHÍNH CHỦ)
// ==============================================================================

extension ModuleSealShards {
    static let game: [UInt8] = [0x8D, 0x37, 0xA2, 0x65, 0xE1, 0x0C, 0x94, 0x5F]
}

struct FakeGamePreset: Identifiable, Equatable {
    let id: String
    let name: String
    let discordAppId: String      // ID chuẩn trong kho Detectable Games của Discord ("" = Custom RPC trung lập, không mở nhầm Roblox)
    let discordIconHash: String   // Mã icon gốc trên CDN Discord (mp:app-icons/{id}/{hash}.png)
    let externalIconURL: String   // Ảnh gốc 512x512 HD cho các tựa game Mobile (Liên Quân, Tốc Chiến, Free Fire...)
    let aliases: [String]
    let details: String
    let state: String
    let symbol: String
    let c1: UIColor
    let c2: UIColor

    /// Đường dẫn tài nguyên nội bộ `mp:app-icons/...` chuẩn của Discord (hiển thị tức thì 0ms, nét căng 512px)
    var nativeDiscordAssetPath: String {
        guard !discordAppId.isEmpty, !discordIconHash.isEmpty else { return "" }
        return "mp:app-icons/\(discordAppId)/\(discordIconHash).png"
    }

    /// URL ảnh đại diện có sẵn để hiển thị trực tiếp ngay trong giao diện App iOS
    var previewArtworkURL: URL? {
        if !discordAppId.isEmpty, !discordIconHash.isEmpty, !AppEndpoints.cdnAppIcons.isEmpty {
            return URL(string: "\(AppEndpoints.cdnAppIcons)/\(discordAppId)/\(discordIconHash).png?size=512")
        }
        if !externalIconURL.isEmpty {
            return URL(string: externalIconURL)
        }
        return nil
    }

    func matchesName(_ raw: String) -> Bool {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return false }
        if name.lowercased() == q { return true }
        return aliases.contains { $0.lowercased() == q }
    }

    static let defaultPlaceholder = FakeGamePreset(
        id: "lqmb",
        name: "Arena of Valor",
        discordAppId: "",
        discordIconHash: "",
        externalIconURL: "",
        aliases: ["lqmb", "aov", "lien quan", "liên quân"],
        details: "Đấu Xếp Hạng • Chiến Tướng",
        state: "Trong trận (5v5)",
        symbol: "shield.lefthalf.filled",
        c1: UIColor(red: 0.90, green: 0.56, blue: 0.10, alpha: 1),
        c2: UIColor(red: 0.72, green: 0.16, blue: 0.18, alpha: 1)
    )

    static func fromRemote(_ dto: RemoteGamePresetDTO) -> FakeGamePreset {
        let r1 = dto.c1 ?? [0.22, 0.58, 0.96]
        let r2 = dto.c2 ?? [0.14, 0.24, 0.64]
        let col1 = UIColor(
            red: CGFloat(r1.count > 0 ? r1[0] : 0.22),
            green: CGFloat(r1.count > 1 ? r1[1] : 0.58),
            blue: CGFloat(r1.count > 2 ? r1[2] : 0.96),
            alpha: 1.0
        )
        let col2 = UIColor(
            red: CGFloat(r2.count > 0 ? r2[0] : 0.14),
            green: CGFloat(r2.count > 1 ? r2[1] : 0.24),
            blue: CGFloat(r2.count > 2 ? r2[2] : 0.64),
            alpha: 1.0
        )
        return FakeGamePreset(
            id: dto.id,
            name: dto.name,
            discordAppId: dto.app_id ?? "",
            discordIconHash: dto.icon_hash ?? "",
            externalIconURL: dto.ext_icon ?? "",
            aliases: dto.aliases ?? [],
            details: dto.details ?? "",
            state: dto.state ?? "",
            symbol: (dto.symbol?.isEmpty == false) ? dto.symbol! : "gamecontroller.fill",
            c1: col1,
            c2: col2
        )
    }

    /// Danh sách Game tải động 100% từ Cloudflare Worker (không hardcode ID/URL trong mã nhị phân iOS)
    static var all: [FakeGamePreset] {
        let remote = RemoteFeatureVault.shared.gamePresets().map(FakeGamePreset.fromRemote)
        return remote.isEmpty ? [defaultPlaceholder] : remote
    }

    func renderCoverJPEG() -> (UIImage, Data)? {
        let size = CGSize(width: 512, height: 512)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [c1.cgColor, c2.cgColor, UIColor(red: 0.05, green: 0.06, blue: 0.11, alpha: 1).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 0.65, 1.0]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 512, y: 512), options: [])
            }
            UIColor.white.withAlphaComponent(0.14).setFill()
            UIBezierPath(roundedRect: CGRect(x: 76, y: 76, width: 360, height: 360), cornerRadius: 84).fill()

            let symCfg = UIImage.SymbolConfiguration(pointSize: 168, weight: .bold)
            if let s = UIImage(systemName: symbol, withConfiguration: symCfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                s.draw(at: CGPoint(x: (512 - s.size.width) / 2, y: (512 - s.size.height) / 2 - 18))
            }

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            let titleRect = CGRect(x: 36, y: 372, width: 440, height: 44)
            (name.uppercased() as NSString).draw(in: titleRect, withAttributes: attrs)
        }
        guard let jpg = img.jpegData(compressionQuality: 0.85) else { return nil }
        return (img, jpg)
    }
}

/// Hiển thị ảnh gốc chính chủ của Game có sẵn (kèm nền gradient dự phòng mượt mà khi đang tải)
struct PresetArtworkView: View {
    let preset: FakeGamePreset
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [Color(uiColor: preset.c1), Color(uiColor: preset.c2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)

            Image(systemName: preset.symbol)
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundColor(.white.opacity(0.92))

            if let url = preset.previewArtworkURL {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// ==============================================================================
// MARK: - LIGHTWEIGHT GATEWAY SESSION FOR STANDALONE FAKE GAME 24/7
// ==============================================================================

final class FakeGameGatewaySession: NSObject, Identifiable, ObservableObject, URLSessionWebSocketDelegate {
    let id: UUID
    let token: String
    let username: String
    let avatarURL: URL?

    @Published var isConnected = false
    @Published var lastStatus = "Đang kết nối..."

    private var urlSession: URLSession?
    private var wsTask: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var gatewaySeq: Int?
    private var gatewaySessionId: String?
    private var currentActivity: [String: Any]?
    private var isStopped = false
    var onLog: ((String) -> Void)?

    init(tokenInfo: TokenInfo) {
        self.id = tokenInfo.id
        self.token = tokenInfo.token
        self.username = tokenInfo.username
        self.avatarURL = tokenInfo.avatarURL
        super.init()
    }

    private func log(_ msg: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lastStatus = msg
            self.onLog?("[\(self.username)] \(msg)")
        }
    }

    func start(activity: [String: Any]) {
        self.currentActivity = activity
        self.isStopped = false
        connect()
    }

    func updateActivity(_ activity: [String: Any]?) {
        self.currentActivity = activity
        sendPresenceUpdate()
    }

    func stop() {
        isStopped = true
        if let ws = wsTask {
            let clearPayload: [String: Any] = [
                "op": 3,
                "d": ["since": 0, "activities": [], "status": "online", "afk": false]
            ]
            if let d = try? JSONSerialization.data(withJSONObject: clearPayload),
               let s = String(data: d, encoding: .utf8) {
                ws.send(.string(s)) { _ in }
            }
        }
        heartbeatTask?.cancel()
        heartbeatTask = nil
        listenTask?.cancel()
        listenTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        DispatchQueue.main.async {
            self.isConnected = false
            self.lastStatus = "Đã dừng"
        }
    }

    private func connect() {
        guard !isStopped else { return }
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.gatewayURL(scope: .fakeGame) else {
            log("Đang làm mới xác thực Gateway Fake Game...")
            Task { [weak self] in
                guard let self = self, !self.isStopped else { return }
                let ok = await LicenseManager.shared.authorizeFeature(.fakeGame)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !self.isStopped else { return }
                if ok {
                    self.connect()
                }
            }
            return
        }

        heartbeatTask?.cancel()
        listenTask?.cancel()
        wsTask?.cancel(with: .goingAway, reason: nil)
        urlSession?.invalidateAndCancel()

        // Dùng URLSession tách riêng theo từng token nhưng dùng chung cookie jar nội bộ của chính token đó
        let sess = DiscordTokenSessionPool.shared.makeWebSocketSession(for: token, delegate: self)
        self.urlSession = sess

        var gwReq = URLRequest(url: url)
        gwReq.timeoutInterval = 30
        gwReq.assumesHTTP3Capable = false
        for (k, v) in RemoteFeatureVault.shared.webSocketHandshakeHeaders(scope: .fakeGame) {
            gwReq.setValue(v, forHTTPHeaderField: k)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &gwReq, for: token)
        let ws = sess.webSocketTask(with: gwReq)
        ws.maximumMessageSize = 64 * 1024 * 1024
        self.wsTask = ws
        ws.resume()

        listenTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                while !Task.isCancelled && !self.isStopped {
                    let msg = try await ws.receive()
                    switch msg {
                    case .string(let s):
                        await self.handleMessage(s)
                    case .data(let d):
                        if let s = String(data: d, encoding: .utf8) {
                            await self.handleMessage(s)
                        }
                    @unknown default:
                        break
                    }
                }
            } catch {
                let closeCode = ws.closeCode.rawValue
                if closeCode == 4004 || (4010...4014).contains(closeCode) {
                    self.stopFatalAuth(code: closeCode)
                    return
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
                let postCode = ws.closeCode.rawValue
                if postCode == 4004 || (4010...4014).contains(postCode) {
                    self.stopFatalAuth(code: postCode)
                    return
                }
                if !Task.isCancelled && !self.isStopped && self.wsTask === ws {
                    DispatchQueue.main.async { self.isConnected = false }
                    let waitNs = UInt64(Double.random(in: 3.5...6.0) * 1_000_000_000)
                    self.log("Mất kết nối — tự nối lại an toàn...")
                    try? await Task.sleep(nanoseconds: waitNs)
                    if !self.isStopped { self.connect() }
                }
            }
        }
    }

    private func handleMessage(_ text: String) async {
        guard let d = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let op = json["op"] as? Int else { return }

        if let s = json["s"] as? Int { gatewaySeq = s }

        switch op {
        case 10:
            if let dd = json["d"] as? [String: Any],
               let hb = (dd["heartbeat_interval"] as? Int) ?? (dd["heartbeat_interval"] as? NSNumber)?.intValue {
                startHeartbeat(ms: hb)
                if let sid = gatewaySessionId, !sid.isEmpty, let seq = gatewaySeq {
                    sendResume(sessionId: sid, seq: seq)
                } else {
                    sendIdentify()
                }
            }
        case 0:
            let ev = json["t"] as? String
            if ev == "READY" {
                if let dd = json["d"] as? [String: Any],
                   let sid = dd["session_id"] as? String, !sid.isEmpty {
                    gatewaySessionId = sid
                }
                DispatchQueue.main.async { self.isConnected = true }
                // Op 2 IDENTIFY đã mang sẵn presence.activities, không cần bắn lặp Op 3 ở 0ms ngay sau READY
                let gName = (currentActivity?["name"] as? String) ?? "Game"
                log("🎮 Đang hiển thị chơi: \(gName)")
            } else if ev == "RESUMED" {
                DispatchQueue.main.async { self.isConnected = true }
                sendPresenceUpdate()
            }
        case 7:
            if !isStopped {
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                if !isStopped { connect() }
            }
        case 9:
            let resumable = (json["d"] as? Bool) ?? false
            if !resumable {
                gatewaySessionId = nil
                gatewaySeq = nil
            }
            if !isStopped {
                let waitNs = UInt64(Double.random(in: 3.2...5.5) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: waitNs)
                if !isStopped { connect() }
            }
        default:
            break
        }
    }

    private func startHeartbeat(ms: Int) {
        heartbeatTask?.cancel()
        let sec = max(5.0, Double(ms) / 1000.0)
        heartbeatTask = Task { [weak self] in
            let initialJitter = sec * Double.random(in: 0.25...0.85)
            try? await Task.sleep(nanoseconds: UInt64(initialJitter * 1_000_000_000))
            while !Task.isCancelled {
                guard let self = self, !self.isStopped, let ws = self.wsTask else { break }
                let seqStr = self.gatewaySeq.map { String($0) } ?? "null"
                try? await ws.send(.string("{\"op\":1,\"d\":\(seqStr)}"))
                try? await Task.sleep(nanoseconds: UInt64(sec * 1_000_000_000))
            }
        }
    }

    private func sendResume(sessionId: String, seq: Int) {
        guard let ws = wsTask else { return }
        let payload: [String: Any] = [
            "op": 6,
            "d": [
                "token": token,
                "session_id": sessionId,
                "seq": seq
            ]
        ]
        if let d = try? JSONSerialization.data(withJSONObject: payload),
           let s = String(data: d, encoding: .utf8) {
            Task { try? await ws.send(.string(s)) }
        }
    }

    private func sendIdentify() {
        guard let ws = wsTask else { return }
        let acts: [[String: Any]] = currentActivity.map { [$0] } ?? []
        guard let payload = RemoteFeatureVault.shared.gatewayIdentifyPayload(scope: .fakeGame, token: token, activities: acts) else { return }
        if let d = try? JSONSerialization.data(withJSONObject: payload),
           let s = String(data: d, encoding: .utf8) {
            Task { try? await ws.send(.string(s)) }
        }
    }

    private func stopFatalAuth(code: Int) {
        let already = isStopped
        isStopped = true
        gatewaySessionId = nil
        gatewaySeq = nil
        listenTask?.cancel(); listenTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        wsTask = nil
        DiscordTokenSessionPool.shared.evict(token: token)
        DispatchQueue.main.async { self.isConnected = false }
        if !already {
            log("❌ Gateway từ chối xác thực (Mã \(code)) — đã dừng kết nối.")
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let code = closeCode.rawValue
        if code == 4004 || (4010...4014).contains(code) {
            stopFatalAuth(code: code)
        }
    }

    private func sendPresenceUpdate() {
        guard let ws = wsTask else { return }
        let acts: [[String: Any]] = currentActivity.map { [$0] } ?? []
        let payload: [String: Any] = [
            "op": 3,
            "d": [
                "since": 0,
                "activities": acts,
                "status": "online",
                "afk": false
            ]
        ]
        if let d = try? JSONSerialization.data(withJSONObject: payload),
           let s = String(data: d, encoding: .utf8) {
            Task { try? await ws.send(.string(s)) }
        }
    }
}

// ==============================================================================
// MARK: - FAKE GAME MANAGER (CHẠY ĐỘC LẬP 24/7 + ĐỒNG BỘ SONG SONG VỚI VOICE & NHẠC)
// ==============================================================================

@MainActor
final class FakeGameManager: ObservableObject {
    static let shared = FakeGameManager()

    enum ImageMode: String, CaseIterable, Identifiable {
        case photoApp = "Từ App Ảnh"
        case preset = "Kho Game"
        case customURL = "Dán Link"
        var id: String { rawValue }
    }

    @Published var presets: [FakeGamePreset] = FakeGamePreset.all
    @Published var gameName: String = "Arena of Valor" { didSet { saveSettings() } }
    @Published var detailsText: String = "Đấu Xếp Hạng • Chiến Tướng" { didSet { saveSettings() } }
    @Published var stateText: String = "Trong trận (5v5)" { didSet { saveSettings() } }
    @Published var imageMode: ImageMode = .preset { didSet { saveSettings() } }
    @Published var selectedPreset: FakeGamePreset = FakeGamePreset.defaultPlaceholder { didSet { saveSettings() } }
    @Published var customImageURL: String = "" { didSet { saveSettings() } }
    @Published var customAppId: String = "" { didSet { saveSettings() } }
    @Published var prePlayedMinutes: Int = 0 { didSet { saveSettings() } }
    @Published var onlineStatus: String = "online" // online, idle, dnd

    @Published var pickedImagePreview: UIImage? = nil
    @Published var uploadedPhotoWorkerURL: String? = nil
    @Published var isUploadingImage: Bool = false
    @Published var uploadError: String? = nil

    // Chế độ chạy độc lập ở tab Fake Game riêng
    @Published var multiTokenMode: Bool = true
    @Published var selectedToken: TokenInfo? = nil
    @Published var isRunningStandalone: Bool = false
    @Published var isPausedStandalone: Bool = false
    @Published var standaloneSessions: [FakeGameGatewaySession] = []
    @Published var elapsedSeconds: Int = 0
    @Published var logs: [VoiceLogEntry] = []

    // Công tắc chạy SONG SONG trực tiếp bên trong Treo Room & Xả Nhạc
    @Published var enabledInTreoRoom: Bool = false
    @Published var enabledInMusicStream: Bool = false

    private var timer: Timer?
    private var startEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    private var isRestoringSettings = false
    private let storePrefix = "QT_FakeGame_"

    private init() {
        loadSettings()
        NotificationCenter.default.addObserver(forName: .remoteFeatureVaultDidUpdate, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncRemotePresets()
            }
        }
    }

    func syncRemotePresets() {
        let updated = FakeGamePreset.all
        self.presets = updated
        let savedId = UserDefaults.standard.string(forKey: storePrefix + "preset_id") ?? selectedPreset.id
        isRestoringSettings = true
        if let byId = updated.first(where: { $0.id == savedId }) {
            selectedPreset = byId
        } else if let byName = updated.first(where: { $0.matchesName(gameName) }) {
            selectedPreset = byName
        } else if let first = updated.first {
            selectedPreset = first
        }
        isRestoringSettings = false
    }

    func ensureRemoteCatalogLoaded() async {
        if RemoteFeatureVault.shared.gamePresets().isEmpty {
            _ = await LicenseManager.shared.authorizeFeature(.fakeGame)
        }
        syncRemotePresets()
    }

    /// Tự động nhận diện tựa game chính thức khớp với tên game hiện tại (kể cả khi khách gõ tay hoặc đang chọn Preset)
    var matchedPresetForCurrentName: FakeGamePreset? {
        if selectedPreset.matchesName(gameName) {
            return selectedPreset
        }
        return presets.first { $0.matchesName(gameName) }
    }

    /// Preset dùng để lấy ảnh gốc mặc định trên giao diện khi đang ở chế độ `.preset`
    var activeArtworkPreset: FakeGamePreset {
        return matchedPresetForCurrentName ?? selectedPreset
    }

    /// Xác định `application_id` chuẩn cho Discord (Game nào ra đúng trang Tổng quan Game đó — TUYỆT ĐỐI không dính Roblox!)
    var resolvedOfficialAppId: String {
        let manual = customAppId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { return manual }
        if let matched = matchedPresetForCurrentName, !matched.discordAppId.isEmpty {
            return matched.discordAppId
        }
        return ""
    }

    private func saveSettings() {
        guard !isRestoringSettings else { return }
        let ud = UserDefaults.standard
        ud.set(gameName, forKey: storePrefix + "name")
        ud.set(detailsText, forKey: storePrefix + "details")
        ud.set(stateText, forKey: storePrefix + "state")
        ud.set(customImageURL, forKey: storePrefix + "url")
        ud.set(customAppId, forKey: storePrefix + "appid")
        ud.set(prePlayedMinutes, forKey: storePrefix + "mins")
        ud.set(selectedPreset.id, forKey: storePrefix + "preset_id")
        ud.set(imageMode.rawValue, forKey: storePrefix + "img_mode")
        if let up = uploadedPhotoWorkerURL {
            ud.set(up, forKey: storePrefix + "worker_img")
        }
    }

    private func loadSettings() {
        isRestoringSettings = true
        defer { isRestoringSettings = false }
        let ud = UserDefaults.standard
        if let pid = ud.string(forKey: storePrefix + "preset_id"),
           let found = FakeGamePreset.all.first(where: { $0.id == pid }) {
            selectedPreset = found
        }
        if let n = ud.string(forKey: storePrefix + "name"), !n.isEmpty { gameName = n }
        if let d = ud.string(forKey: storePrefix + "details") { detailsText = d }
        if let s = ud.string(forKey: storePrefix + "state") { stateText = s }
        if let u = ud.string(forKey: storePrefix + "url") { customImageURL = u }
        if let a = ud.string(forKey: storePrefix + "appid") { customAppId = a }
        prePlayedMinutes = ud.integer(forKey: storePrefix + "mins")
        if let up = ud.string(forKey: storePrefix + "worker_img"), !up.isEmpty {
            uploadedPhotoWorkerURL = up
        }
        let savedPath = localAvatarCacheURL()
        if let data = try? Data(contentsOf: savedPath), let ui = UIImage(data: data) {
            pickedImagePreview = ui
        }
        if let rawMode = ud.string(forKey: storePrefix + "img_mode"),
           let mode = ImageMode(rawValue: rawMode) {
            if mode == .photoApp && pickedImagePreview == nil {
                imageMode = .preset
            } else if mode == .customURL && customImageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                imageMode = .preset
            } else {
                imageMode = mode
            }
        }
    }

    private func localAvatarCacheURL() -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("fake_game_picked_icon.jpg")
    }

    func addLog(_ message: String) {
        logs.append(VoiceLogEntry(timestamp: Date(), message: message))
        if logs.count > 120 {
            logs.removeFirst(logs.count - 120)
        }
    }

    func applyPreset(_ preset: FakeGamePreset) {
        selectedPreset = preset
        imageMode = .preset
        gameName = preset.name
        detailsText = preset.details
        stateText = preset.state
        uploadError = nil
        Task { await refreshAllActivePresences() }
    }

    /// Khôi phục lại ảnh gốc có sẵn của tựa game đang chọn (sau khi người dùng đã thử thay ảnh riêng)
    func restoreBuiltInPresetArtwork() {
        imageMode = .preset
        uploadError = nil
        Task { await refreshAllActivePresences() }
    }

    /// Xử lý ảnh người dùng chọn từ App Ảnh -> cắt vuông 512x512 sắc nét & tải lên CDN Cloudflare Worker
    func handlePickedPhoto(from url: URL) {
        guard let rawImg = UIImage(contentsOfFile: url.path) else {
            uploadError = "Không đọc được ảnh đã chọn."
            return
        }

        let side: CGFloat = 512
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let squareImg = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { _ in
            let iw = rawImg.size.width
            let ih = rawImg.size.height
            let scale = max(side / max(iw, 1), side / max(ih, 1))
            let dw = iw * scale
            let dh = ih * scale
            rawImg.draw(in: CGRect(x: (side - dw) / 2, y: (side - dh) / 2, width: dw, height: dh))
        }

        guard let jpgData = squareImg.jpegData(compressionQuality: 0.82) else {
            uploadError = "Không thể nén ảnh đại diện game."
            return
        }

        try? jpgData.write(to: localAvatarCacheURL(), options: .atomic)
        pickedImagePreview = squareImg
        imageMode = .photoApp
        uploadError = nil

        Task {
            await uploadImageDataToWorker(jpgData)
            await refreshAllActivePresences()
        }
    }

    private func uploadImageDataToWorker(_ jpgData: Data) async {
        guard let key = LicenseManager.shared.licenseKey, !key.isEmpty else {
            uploadError = "Chưa kích hoạt License Key."
            return
        }
        isUploadingImage = true
        defer { isUploadingImage = false }

        // Đảm bảo đã có khóa phiên Lớp 4 trước khi upload
        if SecurityGuard.shared.currentEphemeralKey == nil {
            await LicenseManager.shared.refreshStatus(force: true)
        }

        do {
            let b64 = jpgData.base64EncodedString()
            var res = try await ConfigAPIClient.shared.uploadGameAsset(key: key, imageBase64: b64)
            if res.sessionExpired == true {
                await LicenseManager.shared.refreshStatus(force: true)
                res = try await ConfigAPIClient.shared.uploadGameAsset(key: key, imageBase64: b64)
            }
            if res.valid == true, let remoteURL = res.imageURL, !remoteURL.isEmpty {
                uploadedPhotoWorkerURL = remoteURL
                saveSettings()
                uploadError = nil
                addLog("✅ Đã tải ảnh Game lên CDN thành công!")
            } else {
                uploadError = res.error ?? "Không tải được ảnh lên máy chủ."
                addLog("⚠️ Lỗi tải ảnh Game: \(uploadError ?? "")")
            }
        } catch {
            uploadError = error.localizedDescription
            addLog("⚠️ Lỗi kết nối tải ảnh Game: \(error.localizedDescription)")
        }
    }

    /// Giải quyết ảnh đại diện Game: ưu tiên ảnh gốc có sẵn chuẩn Discord (`mp:app-icons/...` / HD App Store),
    /// đồng thời cho phép người dùng tự do thay thế bằng Ảnh từ Thư viện iPhone hoặc Link ngoài!
    private func resolveActiveImageURL() async -> String {
        switch imageMode {
        case .customURL:
            return customImageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        case .photoApp:
            if let existing = uploadedPhotoWorkerURL, !existing.isEmpty {
                return existing
            }
            if let ui = pickedImagePreview, let jpg = ui.jpegData(compressionQuality: 0.82) {
                await uploadImageDataToWorker(jpg)
                return uploadedPhotoWorkerURL ?? ""
            }
            return ""
        case .preset:
            let preset = activeArtworkPreset
            // 1. Có sẵn icon chính chủ trên kho Discord -> dùng thẳng `mp:app-icons/...` tức thì (0ms, nét căng 512px)
            if !preset.nativeDiscordAssetPath.isEmpty {
                return preset.nativeDiscordAssetPath
            }
            // 2. Có sẵn icon HD chính thức trên App Store (Liên Quân, Tốc Chiến, Free Fire, MLBB...)
            if !preset.externalIconURL.isEmpty {
                return preset.externalIconURL
            }
            // 3. Dự phòng render poster nếu game không có URL ảnh ngoài
            let presetKey = "\(storePrefix)preset_url_\(preset.id)"
            if let cachedURL = UserDefaults.standard.string(forKey: presetKey), !cachedURL.isEmpty {
                return cachedURL
            }
            if let (_, jpg) = preset.renderCoverJPEG(),
               let key = LicenseManager.shared.licenseKey, !key.isEmpty {
                if SecurityGuard.shared.currentEphemeralKey == nil {
                    await LicenseManager.shared.refreshStatus(force: true)
                }
                if let res = try? await ConfigAPIClient.shared.uploadGameAsset(key: key, imageBase64: jpg.base64EncodedString()),
                   res.valid == true, let u = res.imageURL, !u.isEmpty {
                    UserDefaults.standard.set(u, forKey: presetKey)
                    return u
                }
            }
            return ""
        }
    }

    /// Tạo gói dữ liệu Activity Discord chuẩn cho từng Game (đúng `application_id` chính chủ, KHÔNG dính Roblox!)
    func buildActivityPayload(scope: FeatureScope, token: String, resetStartTime: Bool = false) async -> [String: Any] {
        if resetStartTime {
            startEpochMs = Int64((Date().timeIntervalSince1970 - Double(prePlayedMinutes * 60)) * 1000.0)
        }
        // Nếu người dùng tự gõ đúng tên hoặc tên viết tắt (VD: "lol", "valorant", "cs2", "dtcl"), chuẩn hóa về tên chuẩn của Game trên Discord
        let matched = matchedPresetForCurrentName
        let rawInputName = gameName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName: String
        if let m = matched, m.name.lowercased() != rawInputName.lowercased(), m.aliases.contains(where: { $0.lowercased() == rawInputName.lowercased() }) {
            cleanName = m.name
        } else {
            cleanName = rawInputName.isEmpty ? "Playing a Game" : rawInputName
        }

        let targetAppId = resolvedOfficialAppId
        let rawImgURL = await resolveActiveImageURL()
        let resolved = await RemoteFeatureVault.shared.resolveExternalGameImage(
            scope: scope,
            token: token,
            imageURL: rawImgURL,
            customAppId: targetAppId
        )

        var activity: [String: Any] = [
            "name": cleanName,
            "type": 0,
            "timestamps": ["start": startEpochMs]
        ]
        let det = detailsText.trimmingCharacters(in: .whitespacesAndNewlines)
        let st = stateText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !det.isEmpty { activity["details"] = det }
        if !st.isEmpty { activity["state"] = st }

        if let res = resolved {
            if !res.appId.isEmpty {
                activity["application_id"] = res.appId
            }
            if !res.assetPath.isEmpty {
                activity["assets"] = [
                    "large_image": res.assetPath,
                    "large_text": cleanName
                ]
            }
        } else if !targetAppId.isEmpty {
            activity["application_id"] = targetAppId
        }
        return activity
    }

    // MARK: - ĐỒNG BỘ SONG SONG VỚI TREO ROOM & XẢ NHẠC
    func setEnabledInTreoRoom(_ enabled: Bool) {
        enabledInTreoRoom = enabled
        Task {
            await syncWithVoiceRoom(VoiceRoomManager.shared)
        }
    }

    func setEnabledInMusicStream(_ enabled: Bool) {
        enabledInMusicStream = enabled
        Task {
            await syncWithMusicStream(MusicStreamManager.shared)
        }
    }

    func syncWithVoiceRoom(_ voiceRoom: VoiceRoomManager) async {
        guard voiceRoom.isRunning, !voiceRoom.sessions.isEmpty else { return }
        if enabledInTreoRoom {
            guard await LicenseManager.shared.authorizeFeature(.voice) else { return }
            startEpochMs = Int64((Date().timeIntervalSince1970 - Double(prePlayedMinutes * 60)) * 1000.0)
            for s in voiceRoom.sessions {
                let act = await buildActivityPayload(scope: .voice, token: s.token)
                s.setCustomGameActivity(act)
            }
            voiceRoom.addLog("🎮 Đã BẬT Fake Chơi Game song song: \(gameName)")
        } else {
            for s in voiceRoom.sessions {
                s.setCustomGameActivity(nil)
            }
            voiceRoom.addLog("⏹ Đã TẮT Fake Chơi Game trong Treo Room")
        }
    }

    func syncWithMusicStream(_ music: MusicStreamManager) async {
        guard music.isPlaying, !music.activeSessions.isEmpty else { return }
        if enabledInMusicStream {
            guard await LicenseManager.shared.authorizeFeature(.music) else { return }
            startEpochMs = Int64((Date().timeIntervalSince1970 - Double(prePlayedMinutes * 60)) * 1000.0)
            for s in music.activeSessions {
                let act = await buildActivityPayload(scope: .music, token: s.token)
                s.setCustomGameActivity(act)
            }
            music.addLog("🎮 Đã BẬT Fake Chơi Game song song khi Xả Nhạc: \(gameName)")
        } else {
            for s in music.activeSessions {
                s.setCustomGameActivity(nil)
            }
            music.addLog("⏹ Đã TẮT Fake Chơi Game trong Xả Nhạc")
        }
    }

    func refreshAllActivePresences() async {
        if isRunningStandalone && !isPausedStandalone {
            for s in standaloneSessions {
                let act = await buildActivityPayload(scope: .fakeGame, token: s.token)
                s.updateActivity(act)
            }
            syncStandaloneNowPlaying()
        }
        if enabledInTreoRoom && VoiceRoomManager.shared.isRunning {
            await syncWithVoiceRoom(VoiceRoomManager.shared)
        }
        if enabledInMusicStream && MusicStreamManager.shared.isPlaying {
            await syncWithMusicStream(MusicStreamManager.shared)
        }
    }

    // MARK: - CHẠY ĐỘC LẬP 24/7 Ở TAB FAKE GAME RIÊNG
    func startStandalone(app: AppState) {
        let validTokens: [TokenInfo]
        if multiTokenMode {
            let sel = app.tokens.filter { app.selectedTokenIds.contains($0.id) && $0.isValid }
            validTokens = sel.isEmpty ? app.tokens.filter { $0.isValid } : sel
        } else {
            if let st = selectedToken, st.isValid {
                validTokens = [st]
            } else if let at = app.activeToken, at.isValid {
                validTokens = [at]
            } else if let first = app.tokens.first(where: { $0.isValid }) {
                validTokens = [first]
            } else {
                validTokens = []
            }
        }

        guard !validTokens.isEmpty else {
            addLog("❌ Chưa có Token hợp lệ nào để chạy Fake Game!")
            return
        }

        guard MultiTaskCoordinator.shared.preflightStart(group: .fakeGame, displayLabel: "Fake Game 24/7") else {
            addLog("⛔ Không thể chạy Fake Game do xung đột hoặc Key chưa mở Chạy Song Song!")
            return
        }

        stopStandalone()
        isRunningStandalone = true
        isPausedStandalone = false
        elapsedSeconds = prePlayedMinutes * 60
        startEpochMs = Int64((Date().timeIntervalSince1970 - Double(elapsedSeconds)) * 1000.0)
        logs.removeAll()
        addLog("🚀 Đang xác thực quyền Fake Game trên Cloudflare cho \(validTokens.count) tài khoản...")

        MultiTaskCoordinator.shared.registerActive(
            .fakeGame,
            label: "Fake Game 24/7",
            requiredScopes: [.fakeGame],
            stopHandler: { [weak self] in self?.stopStandalone() }
        )
        BackgroundManager.shared.start(tag: "fakeGame")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .fakeGame,
                title: "Đang chơi • \(gameName)",
                detail: "\(validTokens.count) tài khoản • Chạy nền 24/7",
                controlsHint: "⏸ Ẩn/Hiện Game • ◀◀/▶▶ Đổi Game mẫu",
                isPaused: false,
                elapsedTime: Double(elapsedSeconds),
                duration: 0,
                isLiveStream: true,
                onPlay: { [weak self] in self?.resumeStandalone() },
                onPause: { [weak self] in self?.pauseStandalone() },
                onStop: { [weak self] in self?.stopStandalone() },
                onNext: { [weak self] in self?.cyclePreset(step: 1) },
                onPrevious: { [weak self] in self?.cyclePreset(step: -1) }
            ),
            focus: true
        )

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let parallelOK = await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(
                group: .fakeGame,
                displayLabel: "Fake Game 24/7"
            )
            guard parallelOK else {
                self.addLog("⛔ Cloudflare từ chối chạy song song cho Fake Game!")
                self.stopStandalone()
                return
            }
            let ok = await LicenseManager.shared.authorizeFeature(.fakeGame)
            guard ok else {
                self.addLog("❌ Server từ chối xác thực chức năng Fake Game!")
                self.stopStandalone()
                return
            }

            var created: [FakeGameGatewaySession] = []
            for tok in validTokens {
                if !self.isRunningStandalone { break }
                let act = await self.buildActivityPayload(scope: .fakeGame, token: tok.token)
                let sess = FakeGameGatewaySession(tokenInfo: tok)
                sess.onLog = { [weak self] m in self?.addLog(m) }
                sess.start(activity: act)
                created.append(sess)
                let jitterNs = UInt64(Double.random(in: 0.55...0.85) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: jitterNs)
            }
            self.standaloneSessions = created
            self.syncStandaloneNowPlaying()
        }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRunningStandalone else { return }
                if !self.isPausedStandalone {
                    self.elapsedSeconds += 1
                }
                if self.elapsedSeconds % 3 == 0 {
                    self.syncStandaloneNowPlaying()
                }
            }
        }
    }

    func pauseStandalone() {
        guard isRunningStandalone else { return }
        isPausedStandalone = true
        for s in standaloneSessions { s.updateActivity(nil) }
        addLog("⏸ Đã tạm ẩn trạng thái chơi game.")
        syncStandaloneNowPlaying()
    }

    func resumeStandalone() {
        guard isRunningStandalone else { return }
        isPausedStandalone = false
        Task {
            for s in standaloneSessions {
                let act = await buildActivityPayload(scope: .fakeGame, token: s.token)
                s.updateActivity(act)
            }
            addLog("▶️ Tiếp tục hiển thị chơi: \(gameName)")
            syncStandaloneNowPlaying()
        }
    }

    func cyclePreset(step: Int) {
        let all = presets
        guard !all.isEmpty else { return }
        let idx = all.firstIndex(of: selectedPreset) ?? 0
        let nextIdx = (idx + step + all.count) % all.count
        applyPreset(all[nextIdx])
    }

    func stopStandalone() {
        isRunningStandalone = false
        isPausedStandalone = false
        timer?.invalidate()
        timer = nil
        for s in standaloneSessions { s.stop() }
        standaloneSessions.removeAll()
        BackgroundManager.shared.stop(tag: "fakeGame")
        NowPlayingHelper.shared.endSession(.fakeGame)
        MultiTaskCoordinator.shared.unregisterActive(.fakeGame)
    }

    private func syncStandaloneNowPlaying() {
        guard isRunningStandalone else { return }
        let onlineCount = standaloneSessions.filter { $0.isConnected }.count
        NowPlayingHelper.shared.updateSession(
            .fakeGame,
            title: isPausedStandalone ? "Tạm ẩn • \(gameName)" : "Đang chơi • \(gameName)",
            detail: "\(onlineCount)/\(standaloneSessions.count) token • \(formatElapsed(elapsedSeconds))",
            isPaused: isPausedStandalone,
            elapsedTime: Double(elapsedSeconds),
            isLiveStream: true
        )
    }

    func formatElapsed(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// ==============================================================================
// MARK: - COMPACT PARALLEL FAKE GAME CARD (NHÚNG TRỰC TIẾP VÀO TREO ROOM & XẢ NHẠC)
// ==============================================================================

struct ParallelFakeGameDeckCard: View {
    let isForMusic: Bool
    @ObservedObject var fakeGame = FakeGameManager.shared
    @State private var showPhotoPicker = false
    @State private var showQuickEdit = false

    private var isEnabled: Bool {
        isForMusic ? fakeGame.enabledInMusicStream : fakeGame.enabledInTreoRoom
    }

    private var accent: Color {
        Color(red: 0.08, green: 0.74, blue: 0.54)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(StudioPalette.fakeGameGradient)
                        .frame(width: 38, height: 38)
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Fake Chơi Game")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Text(isEnabled ? "● SONG SONG" : "SONG SONG")
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(isEnabled ? accent : accent.opacity(0.14))
                            .foregroundColor(isEnabled ? .white : accent)
                            .clipShape(Capsule())
                    }
                    Text(isForMusic ? "Hiển thị đang chơi game cùng lúc khi Xả Nhạc" : "Hiển thị đang chơi game cùng lúc với Treo Voice / Stream")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { isEnabled },
                    set: { val in
                        if isForMusic {
                            fakeGame.setEnabledInMusicStream(val)
                        } else {
                            fakeGame.setEnabledInTreoRoom(val)
                        }
                    }
                ))
                .labelsHidden()
                .tint(accent)
            }

            // Preview dòng trạng thái Game hiện tại + Nút đổi nhanh Tên & Ảnh
            HStack(spacing: 10) {
                gameThumbnailView(size: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Playing \(fakeGame.gameName)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(fakeGame.detailsText.isEmpty ? "Chạm Đổi Game để chỉnh tên & ảnh" : fakeGame.detailsText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    showPhotoPicker = true
                } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(accent)
                        .frame(width: 32, height: 32)
                        .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showQuickEdit.toggle() }
                    if showQuickEdit {
                        Task { await fakeGame.ensureRemoteCatalogLoaded() }
                    }
                } label: {
                    Text(showQuickEdit ? "Thu gọn" : "Đổi Game")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(StudioPalette.fakeGameGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if showQuickEdit {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(fakeGame.presets) { p in
                                let sel = (fakeGame.selectedPreset.id == p.id && p.matchesName(fakeGame.gameName))
                                Button {
                                    fakeGame.applyPreset(p)
                                } label: {
                                    HStack(spacing: 5) {
                                        PresetArtworkView(preset: p, size: 18, cornerRadius: 5)
                                        Text(p.name)
                                            .font(.system(size: 11, weight: .bold, design: .rounded))
                                    }
                                    .padding(.leading, 5)
                                    .padding(.trailing, 10)
                                    .padding(.vertical, 5)
                                    .background(sel ? accent : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                    .foregroundColor(sel ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if fakeGame.imageMode != .preset {
                        Button {
                            fakeGame.restoreBuiltInPresetArtwork()
                        } label: {
                            Label("Dùng lại ảnh gốc có sẵn của \(fakeGame.activeArtworkPreset.name)", systemImage: "arrow.counterclockwise.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(accent)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        TextField("Nhập tên game tùy ý...", text: $fakeGame.gameName)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            Task { await fakeGame.refreshAllActivePresences() }
                        } label: {
                            Text("Áp dụng")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(isEnabled ? accent.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: isEnabled ? 1.5 : 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 10, y: 4)
        .sheet(isPresented: $showPhotoPicker) {
            PhotoLibraryPicker(filterMode: .imagesOnly) { url, _ in
                fakeGame.handlePickedPhoto(from: url)
            }
        }
    }

    @ViewBuilder
    private func gameThumbnailView(size: CGFloat) -> some View {
        if fakeGame.imageMode == .photoApp, let ui = fakeGame.pickedImagePreview {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if fakeGame.imageMode == .customURL, let url = URL(string: fakeGame.customImageURL), !fakeGame.customImageURL.isEmpty {
            AsyncImage(url: url) { img in img.resizable().scaledToFill() }
            placeholder: { RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.2)) }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            PresetArtworkView(preset: fakeGame.activeArtworkPreset, size: size, cornerRadius: 10)
        }
    }
}

// ==============================================================================
// MARK: - STANDALONE FAKE GAME STUDIO TAB VIEW (MỤC RIÊNG FAKE GAME 24/7)
// ==============================================================================

struct FakeGameTabView: View {
    enum GameTabMode { case fakeGame, autoQuest }

    @EnvironmentObject var app: AppState
    @ObservedObject var fakeGame = FakeGameManager.shared
    @ObservedObject var autoQuest = DiscordAutoQuestManager.shared
    @ObservedObject private var license = LicenseManager.shared
    @State private var tabMode: GameTabMode = .fakeGame
    @State private var showPhotoPicker = false
    @State private var showImageFilePicker = false
    @State private var copiedLog = false

    private let accent = Color(red: 0.08, green: 0.74, blue: 0.54)

    private var activeTokensCount: Int {
        if !app.selectedTokenIds.isEmpty {
            return app.tokens.filter { app.selectedTokenIds.contains($0.id) && $0.isValid }.count
        }
        return app.tokens.filter { $0.isValid }.count
    }

    private var headerColors: [Color] {
        tabMode == .fakeGame
            ? [Color(red: 0.08, green: 0.74, blue: 0.54), Color(red: 0.12, green: 0.62, blue: 0.96)]
            : [Color(red: 0.54, green: 0.28, blue: 0.96), Color(red: 0.96, green: 0.56, blue: 0.14)]
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                StudioAmbientBackdrop(
                    topColor: headerColors[0],
                    secondColor: headerColors[1]
                )

                VStack(spacing: 0) {
                    StudioTopHeaderBar(
                        icon: tabMode == .fakeGame
                            ? (RemoteUIBundleVault.shared.tab(index: 3)?.icon ?? "gamecontroller.fill")
                            : "gift.fill",
                        title: tabMode == .fakeGame
                            ? (RemoteUIBundleVault.shared.tab(index: 3)?.header_title ?? "Fake Game")
                            : "Auto Quest Discord",
                        subtitle: tabMode == .fakeGame
                            ? (RemoteUIBundleVault.shared.tab(index: 3)?.header_subtitle ?? "")
                            : "Tự nhận & hoàn thành Quest Video / PC / Activity • Farm Orbs 24/7",
                        isLive: tabMode == .fakeGame ? fakeGame.isRunningStandalone : autoQuest.isRunning,
                        liveText: tabMode == .fakeGame
                            ? "ĐANG CHƠI • \(fakeGame.formatElapsed(fakeGame.elapsedSeconds))"
                            : (autoQuest.activeProgressText.isEmpty ? "ĐANG CHẠY QUEST" : autoQuest.activeProgressText),
                        colors: headerColors
                    ) {
                        Text(tabMode == .fakeGame ? "RPC PRO" : "ORBS PRO")
                            .font(.system(size: 10, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                tabMode == .fakeGame
                                    ? AnyShapeStyle(StudioPalette.fakeGameGradient)
                                    : AnyShapeStyle(StudioPalette.autoQuestGradient),
                                in: Capsule()
                            )
                    }

                    // Floating Capsule Mode Switcher: Fake Game | Auto Quest
                    HStack(spacing: 6) {
                        gameModeButton(
                            target: .fakeGame,
                            title: "Fake Game",
                            icon: "gamecontroller.fill",
                            isLive: fakeGame.isRunningStandalone,
                            colors: [Color(red: 0.08, green: 0.74, blue: 0.54), Color(red: 0.12, green: 0.62, blue: 0.96)]
                        )
                        gameModeButton(
                            target: .autoQuest,
                            title: "Auto Quest",
                            icon: "gift.fill",
                            isLive: autoQuest.isRunning,
                            colors: [Color(red: 0.54, green: 0.28, blue: 0.96), Color(red: 0.96, green: 0.56, blue: 0.14)]
                        )
                    }
                    .padding(4)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)

                    if tabMode == .fakeGame {
                        if license.isFeatureUnlocked(.fakeGame) {
                            ScrollView(showsIndicators: false) {
                                VStack(spacing: 16) {
                                    discordLivePreviewCard
                                    tokenModeCard
                                    gameIdentityCard
                                    gameImagePickerCard
                                    timeSpoofCard
                                    actionButtonCard
                                    if !fakeGame.standaloneSessions.isEmpty {
                                        sessionsListCard
                                    }
                                    if !fakeGame.logs.isEmpty {
                                        logsCard
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 4)
                                .padding(.bottom, 110)
                            }
                            .scrollDismissesKeyboard(.interactively)
                        } else {
                            FeatureLockedOverlayView(
                                featureTitle: "Fake Game 24/7",
                                icon: "gamecontroller.fill",
                                color: .green
                            )
                        }
                    } else {
                        DiscordAutoQuestView()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { syncAllowedGameModes() }
            .onChange(of: license.allowedFeatures) { _ in syncAllowedGameModes() }
            .task {
                if license.isFeatureUnlocked(.fakeGame) {
                    await fakeGame.ensureRemoteCatalogLoaded()
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoLibraryPicker(filterMode: .imagesOnly) { url, _ in
                    fakeGame.handlePickedPhoto(from: url)
                }
            }
            .sheet(isPresented: $showImageFilePicker) {
                DocumentPicker(contentTypes: [.image], allowsMultipleSelection: false) { url in
                    let got = url.startAccessingSecurityScopedResource()
                    defer { if got { url.stopAccessingSecurityScopedResource() } }
                    let dest = FileManager.default.temporaryDirectory.appendingPathComponent("file_game_\(UUID().uuidString.prefix(6)).jpg")
                    try? FileManager.default.removeItem(at: dest)
                    if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                        fakeGame.handlePickedPhoto(from: dest)
                    }
                }
            }
        }
    }

    private func syncAllowedGameModes() {
        let fgUnlocked = license.isFeatureUnlocked(.fakeGame)
        let aqUnlocked = license.isFeatureUnlocked(.autoQuest)
        if tabMode == .fakeGame && !fgUnlocked && aqUnlocked {
            tabMode = .autoQuest
        } else if tabMode == .autoQuest && !aqUnlocked && fgUnlocked {
            tabMode = .fakeGame
        }
    }

    private func gameModeButton(target: GameTabMode, title: String, icon: String, isLive: Bool, colors: [Color]) -> some View {
        let selected = (tabMode == target)
        let locked = (target == .fakeGame && !license.isFeatureUnlocked(.fakeGame)) ||
                     (target == .autoQuest && !license.isFeatureUnlocked(.autoQuest))
        return Button {
            if locked {
                LiveUpdateManager.shared.showMaintenanceToast("🔒 Chức năng \(title) chưa được mở khóa trên Key của bạn. Vào tab Support để mở khóa!")
                return
            }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                tabMode = target
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: locked ? "lock.fill" : icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(locked ? .orange : (selected ? .white : .secondary))
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                if isLive && !locked {
                    Circle()
                        .fill(selected ? Color.white : Color.green)
                        .frame(width: 7, height: 7)
                }
            }
            .foregroundColor(locked ? .secondary.opacity(0.45) : (selected ? .white : .secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                (selected && !locked)
                    ? AnyShapeStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.clear),
                in: Capsule()
            )
            .opacity(locked ? 0.58 : 1.0)
        }
        .buttonStyle(.plain)
    }

    // 1. Discord Rich Presence Live Preview Card
    private var discordLivePreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("XEM TRƯỚC HIỂN THỊ TRÊN HỒ SƠ")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundColor(.white.opacity(0.6))
                    .tracking(0.6)
                Spacer()
                if fakeGame.isUploadingImage {
                    HStack(spacing: 5) {
                        ProgressView().scaleEffect(0.65).tint(.white)
                        Text("Đang đồng bộ ảnh CDN...")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.green)
                    }
                } else if !fakeGame.resolvedOfficialAppId.isEmpty {
                    Text("✓ CHUẨN ID GAME DISCORD")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundColor(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.16), in: Capsule())
                } else {
                    Text("✦ CUSTOM RPC (KHÔNG DÍNH ROBLOX)")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundColor(.cyan)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.cyan.opacity(0.16), in: Capsule())
                }
            }

            HStack(alignment: .top, spacing: 14) {
                largeArtworkPreview

                VStack(alignment: .leading, spacing: 3) {
                    Text(fakeGame.gameName.isEmpty ? "Tên Game" : fakeGame.gameName)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    if !fakeGame.detailsText.isEmpty {
                        Text(fakeGame.detailsText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.82))
                            .lineLimit(1)
                    }

                    if !fakeGame.stateText.isEmpty {
                        Text(fakeGame.stateText)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.68))
                            .lineLimit(1)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(fakeGame.isRunningStandalone
                             ? fakeGame.formatElapsed(fakeGame.elapsedSeconds)
                             : fakeGame.formatElapsed(fakeGame.prePlayedMinutes * 60))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(Color(red: 0.25, green: 0.92, blue: 0.62))
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [Color(red: 0.11, green: 0.12, blue: 0.18), Color(red: 0.07, green: 0.08, blue: 0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(accent.opacity(0.38), lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 5)
    }

    @ViewBuilder
    private var largeArtworkPreview: some View {
        if fakeGame.imageMode == .photoApp, let ui = fakeGame.pickedImagePreview {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if fakeGame.imageMode == .customURL, let u = URL(string: fakeGame.customImageURL), !fakeGame.customImageURL.isEmpty {
            AsyncImage(url: u) { img in img.resizable().scaledToFill() }
            placeholder: { RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.25)) }
            .frame(width: 68, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            PresetArtworkView(preset: fakeGame.activeArtworkPreset, size: 68, cornerRadius: 14)
        }
    }

    // 2. Token Selection Card
    private var tokenModeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Tài Khoản Chạy Fake Game", systemImage: "person.2.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Text("\(activeTokensCount) token sẵn sàng")
                    .font(.caption.bold())
                    .foregroundColor(accent)
            }

            HStack(spacing: 8) {
                Button {
                    fakeGame.multiTokenMode = true
                } label: {
                    Label("Cả Dàn (\(activeTokensCount))", systemImage: "person.3.fill")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(fakeGame.multiTokenMode ? accent.opacity(0.18) : Color(UIColor.tertiarySystemGroupedBackground))
                        .foregroundColor(fakeGame.multiTokenMode ? accent : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    fakeGame.multiTokenMode = false
                } label: {
                    Label("1 Token Lẻ", systemImage: "person.fill")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(!fakeGame.multiTokenMode ? accent.opacity(0.18) : Color(UIColor.tertiarySystemGroupedBackground))
                        .foregroundColor(!fakeGame.multiTokenMode ? accent : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if !fakeGame.multiTokenMode {
                Menu {
                    ForEach(app.tokens.filter { $0.isValid }) { t in
                        Button(t.username) { fakeGame.selectedToken = t }
                    }
                } label: {
                    HStack {
                        Text("Token: \((fakeGame.selectedToken ?? app.activeToken ?? app.tokens.first)?.username ?? "Chưa có")")
                            .font(.caption.bold())
                            .foregroundColor(.primary)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .studioCard()
    }

    // 3. Game Name & Details Card
    private var gameIdentityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Tên Game & Trạng Thái Hiển Thị", systemImage: "pencil.and.outline")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                if fakeGame.isRunningStandalone || fakeGame.enabledInTreoRoom || fakeGame.enabledInMusicStream {
                    Button {
                        Task { await fakeGame.refreshAllActivePresences() }
                    } label: {
                        Text("Cập nhật Live")
                            .font(.caption2.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(accent, in: Capsule())
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(fakeGame.presets) { preset in
                        let sel = (fakeGame.selectedPreset.id == preset.id && preset.matchesName(fakeGame.gameName))
                        Button {
                            fakeGame.applyPreset(preset)
                        } label: {
                            HStack(spacing: 7) {
                                PresetArtworkView(preset: preset, size: 24, cornerRadius: 6)
                                Text(preset.name).font(.system(size: 12, weight: .bold, design: .rounded))
                            }
                            .padding(.leading, 6)
                            .padding(.trailing, 12)
                            .padding(.vertical, 6)
                            .background(sel ? AnyShapeStyle(StudioPalette.fakeGameGradient) : AnyShapeStyle(Color(UIColor.tertiarySystemGroupedBackground)), in: Capsule())
                            .foregroundColor(sel ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("TÊN GAME (HIỆN SAU CHỮ PLAYING)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                TextField("VD: Liên Quân Mobile, GTA VI, Học bài...", text: $fakeGame.gameName)
                    .font(.system(size: 14, weight: .semibold))
                    .padding(11)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("DÒNG MÔ TẢ 1 (DETAILS — TÙY CHỌN)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                TextField("VD: Đấu Xếp Hạng • Thách Đấu", text: $fakeGame.detailsText)
                    .font(.system(size: 13))
                    .padding(11)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("DÒNG MÔ TẢ 2 (STATE — TÙY CHỌN)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                TextField("VD: Trong trận (5v5)", text: $fakeGame.stateText)
                    .font(.system(size: 13))
                    .padding(11)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .studioCard()
    }

    // 4. Game Image Picker Card (Có sẵn ảnh gốc theo Game + vẫn cho phép thay ảnh từ App Ảnh / Tệp / Link!)
    private var gameImagePickerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Ảnh Đại Diện Game", systemImage: "photo.fill.on.rectangle.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                if fakeGame.imageMode != .preset {
                    Button {
                        fakeGame.restoreBuiltInPresetArtwork()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                            Text("Dùng Ảnh Gốc Game")
                        }
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(accent.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: fakeGame.imageMode == .preset ? "checkmark.seal.fill" : "sparkles")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(accent)
                Text(fakeGame.imageMode == .preset
                     ? "Đang dùng sẵn ảnh gốc chính thức của \(fakeGame.activeArtworkPreset.name). Bạn vẫn có thể chọn ảnh khác bên dưới để thay thế!"
                     : "Đang dùng ảnh riêng của bạn (vẫn giữ chuẩn ID Game \(fakeGame.matchedPresetForCurrentName?.name ?? "Custom")).")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            HStack(spacing: 8) {
                Button {
                    showPhotoPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text("Chọn Từ App Ảnh")
                    }
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(StudioPalette.fakeGameGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    showImageFilePicker = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.badge.plus")
                        Text("Chọn Tệp")
                    }
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("HOẶC DÁN LINK ẢNH / GIF TRỰC TIẾP (HTTPS)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("https://.../icon.png hoặc .gif", text: $fakeGame.customImageURL)
                        .font(.system(size: 12, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: fakeGame.customImageURL) { val in
                            if !val.trimmingCharacters(in: .whitespaces).isEmpty {
                                fakeGame.imageMode = .customURL
                            }
                        }
                    if !fakeGame.customImageURL.isEmpty {
                        Button {
                            fakeGame.customImageURL = ""
                            fakeGame.imageMode = .preset
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            if let err = fakeGame.uploadError {
                Text("⚠️ \(err)")
                    .font(.caption2.bold())
                    .foregroundColor(.red)
            }
        }
        .studioCard()
    }

    // 5. Elapsed Time Spoof Card
    private var timeSpoofCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Thời Gian Đã Chơi (Bộ Đếm Giờ)", systemImage: "clock.badge.checkmark.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Text(fakeGame.prePlayedMinutes == 0 ? "Đếm từ 00:00" : "+\(fakeGame.prePlayedMinutes / 60)h \(fakeGame.prePlayedMinutes % 60)p")
                    .font(.caption.bold())
                    .foregroundColor(accent)
            }

            HStack(spacing: 6) {
                ForEach([(0, "00:00"), (60, "1 Giờ"), (180, "3 Giờ"), (720, "12 Giờ"), (1440, "24 Giờ")], id: \.0) { mins, label in
                    let sel = (fakeGame.prePlayedMinutes == mins)
                    Button {
                        fakeGame.prePlayedMinutes = mins
                        Task { await fakeGame.refreshAllActivePresences() }
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(sel ? accent : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                            .foregroundColor(sel ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .studioCard()
    }

    // 6. Primary Start / Stop CTA
    private var actionButtonCard: some View {
        Group {
            if fakeGame.isRunningStandalone {
                Button {
                    fakeGame.stopStandalone()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "stop.circle.fill").font(.system(size: 20, weight: .bold))
                        Text("DỪNG FAKE GAME 24/7")
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: Color.red.opacity(0.35), radius: 10, y: 5)
                }
            } else {
                let canRun = activeTokensCount > 0
                Button {
                    fakeGame.startStandalone(app: app)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "gamecontroller.fill").font(.system(size: 18, weight: .bold))
                        Text("BẮT ĐẦU CHẠY FAKE GAME 24/7")
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        canRun ? AnyShapeStyle(StudioPalette.fakeGameGradient) : AnyShapeStyle(Color.gray.opacity(0.5)),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .shadow(color: canRun ? accent.opacity(0.38) : .clear, radius: 12, y: 6)
                }
                .disabled(!canRun)
            }
        }
    }

    private var sessionsListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tài Khoản Đang Chạy Game")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Text("\(fakeGame.standaloneSessions.filter { $0.isConnected }.count)/\(fakeGame.standaloneSessions.count) ONLINE")
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.14), in: Capsule())
            }

            ForEach(fakeGame.standaloneSessions) { s in
                HStack(spacing: 10) {
                    Circle()
                        .fill(s.isConnected ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    Text(s.username)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Spacer()
                    Text(s.lastStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(10)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .studioCard()
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Nhật Ký Fake Game")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                Button {
                    fakeGame.logs.removeAll()
                } label: {
                    Image(systemName: "trash").font(.caption.bold()).foregroundColor(.red)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(fakeGame.logs) { entry in
                        Text(entry.message)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.88))
                    }
                }
                .padding(10)
            }
            .frame(height: 110)
            .background(Color(red: 0.08, green: 0.09, blue: 0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .studioCard()
    }
}
