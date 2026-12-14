import SwiftUI
import UIKit
import UserNotifications

// ==============================================================================
// MARK: - CLOUDFLARE LIVE SUPPORT MODELS (100% SERVER-DRIVEN, ZERO HARDCODED API)
// ==============================================================================

struct SupportKeyInspectionDTO: Codable, Equatable {
    let found: Bool?
    let key: String?
    let status_code: String?
    let status_label: String?
    let disabled: Bool?
    let waiting_activation: Bool?
    let expired: Bool?
    let created_at: Double?
    let activated_at: Double?
    let expires_at: Double?
    let duration_ms: Double?
    let used_ms: Double?
    let remaining_ms: Double?
    let max_devices: Int?
    let used_devices: Int?
    let note: String?
    let allowed_features: [String]?
    let allowed_features_label: String?
    let violation_strikes: Int?
    let lock_reason: String?
    let error: String?
}

struct SupportTicketDTO: Codable, Identifiable, Equatable {
    let ticket_id: String
    let user_key: String?
    let user_label: String?
    let subject: String?
    let status: String // "waiting" | "active" | "closed"
    let assigned_agent_key: String?
    let assigned_agent_name: String?
    let closed_by_name: String?
    let closed_at: Double?
    let created_at: Double?
    let updated_at: Double?
    let last_msg_preview: String?
    let unread_agent: Int?
    let unread_user: Int?

    var id: String { ticket_id }
}

struct SupportChatMessageDTO: Codable, Identifiable, Equatable {
    let msg_id: String
    let ticket_id: String?
    let seq: Int?
    let sender_role: String // "user" | "agent" | "system"
    let sender_name: String?
    let msg_type: String // "text" | "image" | "event_join" | "event_close" | "system_info"
    let content: String?
    let image_url: String?
    let reply_to_id: String?
    let reply_sender: String?
    let reply_preview: String?
    let reactions: [String: [String]]?
    let created_at: Double?

    var id: String { msg_id }
}

private struct UserSupportKeyStatusResp: Codable {
    let valid: Bool?
    let key_info: SupportKeyInspectionDTO?
    let error: String?
    let session_expired: Bool?
}

private struct UserSupportStateResp: Codable {
    let valid: Bool?
    let ticket: SupportTicketDTO?
    let messages: [SupportChatMessageDTO]?
    let peer_typing: Bool?
    let peer_typing_name: String?
    let key_info: SupportKeyInspectionDTO?
    let error: String?
    let session_expired: Bool?
}

private struct UserSupportUploadResp: Codable {
    let valid: Bool?
    let image_url: String?
    let error: String?
    let session_expired: Bool?
}

struct SupportAiMessageItem: Identifiable, Equatable {
    let id: String
    let isUser: Bool
    let text: String
    let createdAtMs: Double
}

private struct UserSupportAiChatResp: Codable {
    let valid: Bool?
    let reply: String?
    let key_info: SupportKeyInspectionDTO?
    let error: String?
    let session_expired: Bool?
}

// ==============================================================================
// MARK: - USER SUPPORT ENGINE (QUẢN LÝ TRẠNG THÁI KEY & PHÒNG CHAT HỖ TRỢ)
// ==============================================================================

@MainActor
final class UserSupportManager: ObservableObject {
    static let shared = UserSupportManager()

    @Published var keyInfo: SupportKeyInspectionDTO? = nil
    @Published var isCheckingKey: Bool = false

    @Published var currentTicket: SupportTicketDTO? = nil
    @Published var messages: [SupportChatMessageDTO] = []
    @Published var peerTyping: Bool = false
    @Published var peerTypingName: String = ""

    @Published var isLoadingState: Bool = false
    @Published var isSending: Bool = false
    @Published var isUploadingImage: Bool = false
    @Published var errorMessage: String? = nil
    @Published var joinBannerText: String? = nil
    @Published var unreadBadgeCount: Int = 0
    @Published var startNewFormEvenIfClosedExists: Bool = false

    // Trợ Lý AI Support State (100% xử lý phía Cloudflare, chỉ check Key & hướng dẫn app)
    @Published var aiMessages: [SupportAiMessageItem] = []
    @Published var isAiThinking: Bool = false
    @Published var aiErrorMessage: String? = nil

    private var pollTask: Task<Void, Never>? = nil
    private var isTabVisible: Bool = false
    private var lastKnownAgentName: String = ""
    private var lastKnownStatus: String = ""
    private var lastSeenMsgId: String = ""
    private var lastTypingSentAt: Date = .distantPast
    private var notifPermissionRequested = false

    private init() {}

    var hasActiveOpenTicket: Bool {
        guard let st = currentTicket?.status else { return false }
        return st == "waiting" || st == "active"
    }

    var emojiPacks: [RemoteSupportEmojiPackDTO] {
        RemoteFeatureVault.shared.supportConfig()?.emoji_packs ?? []
    }

    var quickReactions: [String] {
        RemoteFeatureVault.shared.supportConfig()?.quick_reactions ?? ["❤️", "👍", "😂", "😮", "😢", "🔥"]
    }

    var isAiEnabled: Bool {
        guard let cfg = RemoteFeatureVault.shared.supportConfig() else { return true }
        return cfg.ai_enabled ?? true
    }

    var aiQuickPrompts: [String] {
        RemoteFeatureVault.shared.supportConfig()?.ai_quick_prompts ?? []
    }

    private var aiWelcomeText: String {
        if let w = RemoteFeatureVault.shared.supportConfig()?.ai_welcome, !w.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return w
        }
        return "Đang kết nối Trợ Lý AI từ máy chủ..."
    }

    func ensureAiWelcomeSeeded() {
        let targetWelcome = aiWelcomeText
        if aiMessages.isEmpty {
            aiMessages = [
                SupportAiMessageItem(
                    id: "ai_welcome_0",
                    isUser: false,
                    text: targetWelcome,
                    createdAtMs: Date().timeIntervalSince1970 * 1000.0
                )
            ]
        } else if aiMessages.count == 1, aiMessages[0].id == "ai_welcome_0", aiMessages[0].text != targetWelcome {
            aiMessages[0] = SupportAiMessageItem(
                id: "ai_welcome_0",
                isUser: false,
                text: targetWelcome,
                createdAtMs: aiMessages[0].createdAtMs
            )
        }
    }

    func resetAiConversation() {
        aiErrorMessage = nil
        aiMessages = [
            SupportAiMessageItem(
                id: "ai_welcome_\(UUID().uuidString.prefix(6))",
                isUser: false,
                text: aiWelcomeText,
                createdAtMs: Date().timeIntervalSince1970 * 1000.0
            )
        ]
    }

    func sendAiQuestion(_ rawText: String) async {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAiThinking else { return }

        ensureAiWelcomeSeeded()
        aiErrorMessage = nil

        // Tạo lịch sử hội thoại (không gồm câu chào hệ thống ban đầu) trước khi append câu hỏi mới
        let historyPayload: [[String: String]] = aiMessages
            .filter { !$0.id.hasPrefix("ai_welcome_") }
            .suffix(8)
            .map { item in
                [
                    "role": item.isUser ? "user" : "model",
                    "text": String(item.text.prefix(1000))
                ]
            }

        let userMsg = SupportAiMessageItem(
            id: "ai_u_\(UUID().uuidString.prefix(8))",
            isUser: true,
            text: trimmed,
            createdAtMs: Date().timeIntervalSince1970 * 1000.0
        )
        aiMessages.append(userMsg)
        isAiThinking = true
        defer { isAiThinking = false }

        do {
            var resp: UserSupportAiChatResp = try await callUserRoute(
                { $0.ai_chat },
                body: [
                    "message": trimmed,
                    "history": historyPayload
                ]
            )
            if resp.session_expired == true {
                _ = await LicenseManager.shared.authorizeFeature(.support)
                resp = try await callUserRoute(
                    { $0.ai_chat },
                    body: [
                        "message": trimmed,
                        "history": historyPayload
                    ]
                )
            }
            if let kInfo = resp.key_info {
                self.keyInfo = kInfo
                if let af = kInfo.allowed_features {
                    LicenseManager.shared.applyAllowedFeatures(af, label: kInfo.allowed_features_label)
                }
            }
            if resp.valid == true, let reply = resp.reply, !reply.isEmpty {
                aiMessages.append(
                    SupportAiMessageItem(
                        id: "ai_m_\(UUID().uuidString.prefix(8))",
                        isUser: false,
                        text: reply,
                        createdAtMs: Date().timeIntervalSince1970 * 1000.0
                    )
                )
            } else {
                aiErrorMessage = resp.error ?? "Trợ Lý AI tạm thời không phản hồi. Hãy thử lại hoặc nhắn Nhân Viên Support!"
            }
        } catch {
            aiErrorMessage = error.localizedDescription
        }
    }

    func requestLocalNotificationPermissionIfNeeded() {
        guard !notifPermissionRequested else { return }
        notifPermissionRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func fireLocalAlert(title: String, body: String) {
        guard UIApplication.shared.applicationState != .active || !isTabVisible else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: "qt_sup_user_\(UUID().uuidString.prefix(8))", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func ensureAuthorizedConfig() async -> RemoteSupportConfigDTO? {
        if let cfg = RemoteFeatureVault.shared.supportConfig(), RemoteFeatureVault.shared.hasValidPermit(for: .support) {
            return cfg
        }
        let ok = await LicenseManager.shared.authorizeFeature(.support)
        guard ok else { return nil }
        return RemoteFeatureVault.shared.supportConfig()
    }

    private func callUserRoute<T: Decodable>(
        _ routePicker: (RemoteSupportUserRoutesDTO) -> String?,
        body: [String: Any]
    ) async throws -> T {
        guard let supCfg = await ensureAuthorizedConfig(),
              let routes = supCfg.user_routes,
              let endpoint = routePicker(routes), !endpoint.isEmpty else {
            throw NSError(domain: "Support", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực cấu hình Hỗ Trợ từ Cloudflare."])
        }
        var payload = body
        payload["license_key"] = LicenseManager.shared.licenseKey ?? ""
        payload["machine_id"] = MachineID.get()
        payload["integrity"] = AppIntegrityAuditor.shared.collectReport().payload
        return try await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: endpoint,
            bodyDict: payload,
            requireLayer4Proof: true
        )
    }

    func onTabAppear() {
        isTabVisible = true
        unreadBadgeCount = 0
        requestLocalNotificationPermissionIfNeeded()
        Task {
            await checkMyKeyStatus()
            ensureAiWelcomeSeeded()
            await refreshSupportState(showSpinner: currentTicket == nil)
            startPollingLoop()
        }
    }

    func onTabDisappear() {
        isTabVisible = false
        if !hasActiveOpenTicket {
            stopPollingLoop()
        }
    }

    func stopPollingLoop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func startPollingLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self else { break }
                let supCfg = RemoteFeatureVault.shared.supportConfig()
                let ms: Int
                if self.isTabVisible && self.hasActiveOpenTicket {
                    ms = supCfg?.poll_active_ms ?? 2000
                } else {
                    ms = supCfg?.poll_idle_ms ?? 4500
                }
                try? await Task.sleep(nanoseconds: UInt64(max(1500, ms)) * 1_000_000)
                if Task.isCancelled { break }
                if !self.isTabVisible && !self.hasActiveOpenTicket { break }
                await self.refreshSupportState(showSpinner: false)
            }
        }
    }

    func checkMyKeyStatus() async {
        guard !isCheckingKey else { return }
        isCheckingKey = true
        defer { isCheckingKey = false }
        do {
            let resp: UserSupportKeyStatusResp = try await callUserRoute({ $0.key_status }, body: [:])
            if resp.session_expired == true {
                _ = await LicenseManager.shared.authorizeFeature(.support)
                let retry: UserSupportKeyStatusResp = try await callUserRoute({ $0.key_status }, body: [:])
                if let info = retry.key_info { self.keyInfo = info }
                return
            }
            if let info = resp.key_info {
                self.keyInfo = info
                self.errorMessage = nil
                if let af = info.allowed_features {
                    LicenseManager.shared.applyAllowedFeatures(af, label: info.allowed_features_label)
                }
            } else if let err = resp.error {
                self.errorMessage = err
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    func refreshSupportState(showSpinner: Bool = false) async {
        if showSpinner { isLoadingState = true }
        defer { if showSpinner { isLoadingState = false } }
        do {
            let resp: UserSupportStateResp = try await callUserRoute({ $0.state }, body: [:])
            if resp.session_expired == true {
                _ = await LicenseManager.shared.authorizeFeature(.support)
                return
            }
            guard resp.valid == true else {
                if let err = resp.error, showSpinner { self.errorMessage = err }
                return
            }
            if let kInfo = resp.key_info {
                self.keyInfo = kInfo
                if let af = kInfo.allowed_features {
                    LicenseManager.shared.applyAllowedFeatures(af, label: kInfo.allowed_features_label)
                }
            }

            let prevTicketId = self.currentTicket?.ticket_id
            let newTicket = resp.ticket
            let newMsgs = resp.messages ?? []

            // Phát hiện sự kiện nhân viên Support vừa vào phòng hoặc đóng phòng!
            if let tk = newTicket {
                let newAgent = tk.assigned_agent_name ?? ""
                if prevTicketId == tk.ticket_id {
                    if lastKnownAgentName.isEmpty && !newAgent.isEmpty {
                        showTransientJoinBanner("🛎️ Nhân viên hỗ trợ \(newAgent) đã tham gia phòng hỗ trợ!")
                        fireLocalAlert(title: "🎧 Support đã vào hỗ trợ!", body: "Nhân viên \(newAgent) vừa vào phòng chat hỗ trợ của bạn.")
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                    if lastKnownStatus != "closed" && tk.status == "closed" {
                        let closer = tk.closed_by_name ?? (newAgent.isEmpty ? "Support" : newAgent)
                        showTransientJoinBanner("🔒 Phiên hỗ trợ đã được đóng bởi \(closer).")
                        fireLocalAlert(title: "🔒 Đã đóng phiên hỗ trợ", body: "Nhân viên \(closer) đã đóng đoạn chat hỗ trợ.")
                    }
                }
                lastKnownAgentName = newAgent
                lastKnownStatus = tk.status

                if let latest = newMsgs.last, latest.msg_id != lastSeenMsgId {
                    if !lastSeenMsgId.isEmpty && latest.sender_role == "agent" {
                        if !isTabVisible { unreadBadgeCount += 1 }
                        let sName = latest.sender_name ?? "Support"
                        let bodyPreview = (latest.content?.isEmpty == false) ? latest.content! : "📷 Đã gửi một hình ảnh"
                        fireLocalAlert(title: "💬 \(sName) vừa trả lời", body: bodyPreview)
                    }
                    lastSeenMsgId = latest.msg_id
                }
            }

            self.currentTicket = newTicket
            self.messages = newMsgs
            self.peerTyping = resp.peer_typing ?? false
            self.peerTypingName = resp.peer_typing_name ?? "Support"
            if newTicket?.status == "waiting" || newTicket?.status == "active" {
                self.startNewFormEvenIfClosedExists = false
            }
        } catch {
            if showSpinner { self.errorMessage = error.localizedDescription }
        }
    }

    private func showTransientJoinBanner(_ text: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            self.joinBannerText = text
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self?.joinBannerText == text {
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.joinBannerText = nil
                }
            }
        }
    }

    func uploadChatPhoto(_ image: UIImage) async -> String? {
        isUploadingImage = true
        defer { isUploadingImage = false }
        guard let b64 = Self.compressImageToBase64(image, maxB64Length: RemoteFeatureVault.shared.supportConfig()?.max_image_b64_len ?? 560_000) else {
            errorMessage = "Không thể nén ảnh đính kèm."
            return nil
        }
        do {
            let resp: UserSupportUploadResp = try await callUserRoute({ $0.upload_image }, body: ["image_b64": b64])
            if resp.valid == true, let url = resp.image_url, !url.isEmpty {
                return url
            }
            errorMessage = resp.error ?? "Lỗi tải ảnh lên máy chủ."
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func createSupportTicket(userName: String, subject: String, message: String, attachedImage: UIImage?) async -> Bool {
        guard !isSending else { return false }
        isSending = true
        defer { isSending = false }
        errorMessage = nil

        var uploadedUrl = ""
        if let img = attachedImage {
            guard let u = await uploadChatPhoto(img) else { return false }
            uploadedUrl = u
        }

        do {
            let resp: UserSupportStateResp = try await callUserRoute(
                { $0.create_ticket },
                body: [
                    "user_name": userName,
                    "subject": subject,
                    "message": message,
                    "image_url": uploadedUrl
                ]
            )
            guard resp.valid == true, let tk = resp.ticket else {
                errorMessage = resp.error ?? "Không thể tạo yêu cầu hỗ trợ."
                return false
            }
            self.currentTicket = tk
            self.messages = resp.messages ?? []
            self.lastKnownStatus = tk.status
            self.lastKnownAgentName = tk.assigned_agent_name ?? ""
            self.lastSeenMsgId = self.messages.last?.msg_id ?? ""
            self.startNewFormEvenIfClosedExists = false
            startPollingLoop()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func sendChatMessage(content: String, attachedImage: UIImage?, replyTo: SupportChatMessageDTO?, senderName: String) async -> Bool {
        guard let tk = currentTicket, tk.status != "closed", !isSending else { return false }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && attachedImage == nil { return false }

        isSending = true
        defer { isSending = false }
        errorMessage = nil

        var uploadedUrl = ""
        if let img = attachedImage {
            guard let u = await uploadChatPhoto(img) else { return false }
            uploadedUrl = u
        }

        do {
            let resp: UserSupportStateResp = try await callUserRoute(
                { $0.send_message },
                body: [
                    "ticket_id": tk.ticket_id,
                    "content": trimmed,
                    "image_url": uploadedUrl,
                    "reply_to_id": replyTo?.msg_id ?? "",
                    "sender_name": senderName
                ]
            )
            guard resp.valid == true else {
                errorMessage = resp.error ?? "Gửi tin nhắn thất bại."
                return false
            }
            if let updatedTk = resp.ticket { self.currentTicket = updatedTk }
            if let msgs = resp.messages {
                self.messages = msgs
                self.lastSeenMsgId = msgs.last?.msg_id ?? self.lastSeenMsgId
            }
            lastTypingSentAt = .distantPast
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func toggleReaction(msgId: String, emoji: String) async {
        guard let tk = currentTicket else { return }
        do {
            let resp: UserSupportStateResp = try await callUserRoute(
                { $0.react_message },
                body: [
                    "ticket_id": tk.ticket_id,
                    "msg_id": msgId,
                    "emoji": emoji
                ]
            )
            if resp.valid == true, let msgs = resp.messages {
                self.messages = msgs
            }
        } catch {}
    }

    func notifyTyping(isTyping: Bool, senderName: String) {
        guard let tk = currentTicket, tk.status != "closed" else { return }
        let now = Date()
        if isTyping && now.timeIntervalSince(lastTypingSentAt) < 2.4 { return }
        lastTypingSentAt = isTyping ? now : .distantPast

        Task {
            let _: UserSupportStateResp? = try? await callUserRoute(
                { $0.typing },
                body: [
                    "ticket_id": tk.ticket_id,
                    "is_typing": isTyping,
                    "sender_name": senderName
                ]
            )
        }
    }

    static func compressImageToBase64(_ image: UIImage, maxB64Length: Int = 560_000) -> String? {
        let maxDim: CGFloat = 1080
        let size = image.size
        let ratio = min(1.0, maxDim / max(size.width, size.height, 1))
        let targetSize = CGSize(width: max(2, round(size.width * ratio)), height: max(2, round(size.height * ratio)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        let resized = UIGraphicsImageRenderer(size: targetSize, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        var quality: CGFloat = 0.72
        while quality >= 0.22 {
            if let data = resized.jpegData(compressionQuality: quality) {
                let b64 = data.base64EncodedString()
                if b64.count <= maxB64Length { return b64 }
            }
            quality -= 0.12
        }
        return nil
    }

    static func formatDurationMs(_ ms: Double?) -> String {
        guard let raw = ms, raw.isFinite, raw > 0 else { return "0 phút" }
        let totalSec = Int(raw / 1000.0)
        let d = totalSec / 86400
        let h = (totalSec % 86400) / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        if d > 0 { return "\(d) ngày \(h) giờ \(m) phút" }
        if h > 0 { return "\(h) giờ \(m) phút \(s) giây" }
        if m > 0 { return "\(m) phút \(s) giây" }
        return "\(max(1, s)) giây"
    }

    static func formatEpochMs(_ ms: Double?) -> String {
        guard let raw = ms, raw > 0 else { return "Chưa kích hoạt" }
        let sec = raw > 100_000_000_000 ? (raw / 1000.0) : raw
        let df = DateFormatter()
        df.dateFormat = "HH:mm • dd/MM/yyyy"
        df.locale = Locale(identifier: "vi_VN")
        return df.string(from: Date(timeIntervalSince1970: sec))
    }

    static func formatChatTime(_ ms: Double?) -> String {
        guard let raw = ms, raw > 0 else { return "" }
        let sec = raw > 100_000_000_000 ? (raw / 1000.0) : raw
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: Date(timeIntervalSince1970: sec))
    }
}

// ==============================================================================
// MARK: - USER SUPPORT TAB VIEW (KIỂM TRA KEY + TẠO ĐƠN + CHAT TRỰC TIẾP)
// ==============================================================================

struct UserSupportTabView: View {
    @ObservedObject private var support = UserSupportManager.shared
    @ObservedObject private var kb = KeyboardVisibilityMonitor.shared
    @ObservedObject private var nowPlaying = NowPlayingHelper.shared
    @EnvironmentObject private var license: LicenseManager

    private enum SupportSheetItem: Identifiable {
        case pickNewTicketPhoto
        case pickChatPhoto
        case previewImage(String)

        var id: String {
            switch self {
            case .pickNewTicketPhoto: return "pickNew"
            case .pickChatPhoto: return "pickChat"
            case .previewImage(let u): return "prev_\(u)"
            }
        }
    }

    private enum SupportMode: String {
        case ai
        case human
    }

    @State private var activeSheet: SupportSheetItem? = nil
    @State private var showKeyDetailCard: Bool = false
    @State private var supportMode: SupportMode = .ai
    @State private var didPickInitialMode: Bool = false
    @State private var aiDraftMessage: String = ""

    // New Ticket Form State
    @AppStorage("QT_SupportUserNickname") private var userNickname: String = ""
    @State private var subjectInput: String = "Cần hỗ trợ kỹ thuật"
    @State private var firstMessageInput: String = ""
    @State private var newTicketPhoto: UIImage? = nil

    // Chat Composer State
    @State private var draftMessage: String = ""
    @State private var pendingChatPhoto: UIImage? = nil
    @State private var replyingTo: SupportChatMessageDTO? = nil
    @State private var reactingMessageId: String? = nil
    @State private var showEmojiDrawer: Bool = false
    @State private var selectedEmojiPackId: String = "smileys"

    private let accentColors: [Color] = [Color(red: 0.08, green: 0.68, blue: 0.92), Color(red: 0.36, green: 0.34, blue: 0.96)]

    var body: some View {
        GeometryReader { geo in
            let kbOverlap = kb.bottomOverlap(for: geo.frame(in: .global).maxY)
            let idleTabClearance: CGFloat = nowPlaying.currentSession != nil ? 114 : 60
            let composerBottomPadding: CGFloat = kb.isKeyboardVisible ? (kbOverlap + 4) : idleTabClearance

            VStack(spacing: 0) {
                StudioTopHeaderBar(
                    icon: RemoteUIBundleVault.shared.tab(index: 5)?.icon ?? "headphones.circle.fill",
                    title: RemoteUIBundleVault.shared.supportTitle.isEmpty ? "Hỗ Trợ" : RemoteUIBundleVault.shared.supportTitle,
                    subtitle: headerSubtitleText,
                    isLive: support.currentTicket?.status == "active",
                    liveText: "ĐANG HỖ TRỢ • \(support.currentTicket?.assigned_agent_name ?? "SUPPORT")",
                    colors: accentColors
                ) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showKeyDetailCard.toggle()
                        }
                        Task { await support.checkMyKeyStatus() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "key.viewfinder")
                            Text("Check Key")
                        }
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            LinearGradient(colors: accentColors, startPoint: .leading, endPoint: .trailing),
                            in: Capsule()
                        )
                    }
                }

                if support.isAiEnabled {
                    supportModeSwitcher
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }

                if let banner = support.joinBannerText {
                    HStack(spacing: 8) {
                        Text(banner)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        LinearGradient(colors: [.green, .teal], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if supportMode == .ai && support.isAiEnabled {
                    aiChatContainer(bottomPadding: composerBottomPadding)
                } else if let tk = support.currentTicket, !support.startNewFormEvenIfClosedExists {
                    activeChatContainer(ticket: tk, bottomPadding: composerBottomPadding)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 14) {
                            keyDiagnosticCard
                            createTicketFormCard
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, kb.isKeyboardVisible ? (kbOverlap + 28) : (nowPlaying.currentSession != nil ? 140 : 98))
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background {
            StudioAmbientBackdrop(
                topColor: Color(red: 0.08, green: 0.68, blue: 0.92),
                secondColor: Color(red: 0.36, green: 0.34, blue: 0.96)
            )
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onAppear {
            support.onTabAppear()
            if !didPickInitialMode {
                didPickInitialMode = true
                if !support.isAiEnabled || support.hasActiveOpenTicket {
                    supportMode = .human
                }
            }
        }
        .onChange(of: support.hasActiveOpenTicket) { hasOpen in
            if hasOpen && support.currentTicket?.status == "active" && !support.isAiEnabled {
                supportMode = .human
            }
        }
        .onChange(of: kb.isKeyboardVisible) { visible in
            if visible && showEmojiDrawer {
                showEmojiDrawer = false
            }
        }
        .onDisappear { support.onTabDisappear() }
        .sheet(item: $activeSheet) { item in
            switch item {
            case .pickNewTicketPhoto:
                PhotoLibraryPicker(filterMode: .imagesOnly) { url, _ in
                    if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                        newTicketPhoto = img
                    }
                }
            case .pickChatPhoto:
                PhotoLibraryPicker(filterMode: .imagesOnly) { url, _ in
                    if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                        pendingChatPhoto = img
                    }
                }
            case .previewImage(let urlStr):
                SupportFullscreenImageSheet(imageURL: urlStr)
            }
        }
    }

    private var headerSubtitleText: String {
        if supportMode == .ai && support.isAiEnabled {
            return "Trợ Lý AI 24/7 • Check Key & Hướng dẫn chức năng"
        }
        if let tk = support.currentTicket {
            if tk.status == "waiting" { return "Đang chờ đội ngũ Support vào nhận đơn..." }
            if tk.status == "active" { return "Nhân viên: \(tk.assigned_agent_name ?? "Support")" }
            if tk.status == "closed" { return "Đã đóng bởi: \(tk.closed_by_name ?? "Support")" }
        }
        return "Kiểm tra trạng thái Key & Chat trực tiếp với Đội Support"
    }

    private var supportModeSwitcher: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    supportMode = .ai
                }
                support.ensureAiWelcomeSeeded()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .bold))
                    Text("Trợ Lý AI")
                        .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                }
                .foregroundColor(supportMode == .ai ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    supportMode == .ai
                        ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.44, green: 0.30, blue: 0.96), Color(red: 0.08, green: 0.68, blue: 0.92)], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.clear),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    supportMode = .human
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "headphones")
                        .font(.system(size: 12, weight: .bold))
                    Text("Nhân Viên Support")
                        .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                    if support.hasActiveOpenTicket {
                        Circle()
                            .fill(support.currentTicket?.status == "active" ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .foregroundColor(supportMode == .human ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    supportMode == .human
                        ? AnyShapeStyle(LinearGradient(colors: accentColors, startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.clear),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - 0. PHÒNG CHAT TRỢ LÝ AI SUPPORT (CHỈ CHECK KEY & HƯỚNG DẪN APP)
    private func aiChatContainer(bottomPadding: CGFloat) -> some View {
        VStack(spacing: 0) {
            if showKeyDetailCard {
                keyDiagnosticCard
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            if !kb.isKeyboardVisible {
                aiScopeNoticeBanner
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(support.aiMessages) { msg in
                            SupportAiMessageRow(msg: msg)
                                .id(msg.id)
                        }

                        if support.isAiThinking {
                            SupportTypingIndicatorRow(name: "Trợ Lý AI")
                                .id("ai_thinking_row")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: support.aiMessages.count) { _ in
                    if let lastId = support.aiMessages.last?.id {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: support.isAiThinking) { thinking in
                    if thinking {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("ai_thinking_row", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: kb.isKeyboardVisible) { visible in
                    if visible, let lastId = support.aiMessages.last?.id {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }
            }

            if !kb.isKeyboardVisible {
                aiQuickPromptsStrip
                    .padding(.bottom, 4)
            }

            aiComposerSection
                .padding(.bottom, bottomPadding)
        }
    }

    private var aiScopeNoticeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.purple)

            Text("AI chỉ kiểm tra Key của bạn & hướng dẫn app.")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 4)

            Button {
                KeyboardVisibilityMonitor.dismiss()
                withAnimation(.easeInOut(duration: 0.2)) {
                    supportMode = .human
                }
            } label: {
                Text("Gặp Support")
                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        LinearGradient(colors: accentColors, startPoint: .leading, endPoint: .trailing),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.purple.opacity(0.22), lineWidth: 1)
        )
    }

    private var aiQuickPromptsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(support.aiQuickPrompts, id: \.self) { prompt in
                    Button {
                        guard !support.isAiThinking else { return }
                        KeyboardVisibilityMonitor.dismiss()
                        Task { await support.sendAiQuestion(prompt) }
                    } label: {
                        Text(prompt)
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                            .overlay(Capsule().stroke(Color.purple.opacity(0.28), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(support.isAiThinking)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
        }
    }

    private var aiComposerSection: some View {
        VStack(spacing: 6) {
            if let err = support.aiErrorMessage {
                Text("⚠️ \(err)")
                    .font(.caption2.bold())
                    .foregroundColor(.red)
                    .padding(.horizontal, 14)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        support.resetAiConversation()
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.purple)
                        .frame(width: 38, height: 38)
                        .background(Color.purple.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(support.isAiThinking)

                TextField("Hỏi AI kiểm tra Key hoặc cách dùng app...", text: $aiDraftMessage, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                let canSendAi = !aiDraftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !support.isAiThinking
                Button {
                    let question = aiDraftMessage
                    aiDraftMessage = ""
                    KeyboardVisibilityMonitor.dismiss()
                    Task { await support.sendAiQuestion(question) }
                } label: {
                    ZStack {
                        Circle()
                            .fill(canSendAi
                                  ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.44, green: 0.30, blue: 0.96), Color(red: 0.08, green: 0.68, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                  : AnyShapeStyle(Color.gray.opacity(0.35)))
                            .frame(width: 38, height: 38)
                        if support.isAiThinking {
                            ProgressView().scaleEffect(0.75).tint(.white)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                }
                .disabled(!canSendAi)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(UIColor.secondarySystemGroupedBackground))
        }
    }

    // MARK: - 1. THẺ KIỂM TRA TRẠNG THÁI & THỜI GIAN SỬ DỤNG KEY
    private var keyDiagnosticCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Trạng Thái & Thời Gian Key Của Bạn", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.cyan)
                Spacer()
                Button {
                    Task { await support.checkMyKeyStatus() }
                } label: {
                    HStack(spacing: 4) {
                        if support.isCheckingKey {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Làm mới")
                    }
                    .font(.caption2.bold())
                    .foregroundColor(.cyan)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.cyan.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if let info = support.keyInfo {
                let isOk = (info.status_code == "active")
                HStack {
                    Text(info.key ?? (license.licenseKey ?? "---"))
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(info.status_label ?? "Đang hoạt động")
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .foregroundColor(isOk ? .green : .orange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background((isOk ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                }

                HStack(spacing: 10) {
                    keyMetricBox(
                        title: "ĐÃ SỬ DỤNG",
                        value: UserSupportManager.formatDurationMs(info.used_ms),
                        color: .indigo
                    )
                    keyMetricBox(
                        title: "THỜI GIAN CÒN LẠI",
                        value: UserSupportManager.formatDurationMs(info.remaining_ms),
                        color: .green
                    )
                }

                HStack {
                    Text("Kích hoạt: \(UserSupportManager.formatEpochMs(info.activated_at))")
                    Spacer()
                    Text("Máy: \(info.used_devices ?? 1)/\(info.max_devices ?? 1)")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

                Text("Hết hạn: \(UserSupportManager.formatEpochMs(info.expires_at))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.cyan)
                    Text("Chức năng đang mở: \(info.allowed_features_label ?? license.allowedFeaturesLabel)")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundColor(.cyan)
                        .lineLimit(2)
                }
                .padding(.top, 2)
            } else {
                Text("Bấm \"Làm mới\" để kiểm tra trực tiếp thời gian đã dùng & hạn Key từ máy chủ Cloudflare.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .studioCard()
    }

    private func keyMetricBox(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - 2. BIỂU MẪU YÊU CẦU HỖ TRỢ MỚI (GỬI THÔNG BÁO VỀ ĐT ĐỘI SUPPORT)
    private var createTicketFormCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Yêu Cầu Hỗ Trợ Trực Tiếp", systemImage: "paperplane.circle.fill")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                if let oldTk = support.currentTicket, oldTk.status == "closed" {
                    Button("Xem chat cũ") {
                        support.startNewFormEvenIfClosedExists = false
                    }
                    .font(.caption.bold())
                    .foregroundColor(.indigo)
                }
            }

            Text("Khi gửi yêu cầu mới, hệ thống sẽ báo chuông ngay về điện thoại của Đội Support để nhân viên vào phòng hỗ trợ bạn.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 5) {
                Text("TÊN HIỂN THỊ CỦA BẠN")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                TextField("VD: Anh Tuấn, Khách VIP...", text: $userNickname)
                    .font(.subheadline)
                    .padding(11)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("CHỦ ĐỀ CẦN HỖ TRỢ")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["Cần hỗ trợ kỹ thuật", "Lỗi Key / Thiết bị", "Voice & Xả Nhạc", "Gia hạn / Mua thêm"], id: \.self) { topic in
                            let sel = (subjectInput == topic)
                            Button {
                                subjectInput = topic
                            } label: {
                                Text(topic)
                                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(sel ? Color.indigo : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                    .foregroundColor(sel ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                TextField("Nhập tiêu đề ngắn...", text: $subjectInput)
                    .font(.subheadline)
                    .padding(11)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("NỘI DUNG CẦN HỖ TRỢ")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        activeSheet = .pickNewTicketPhoto
                    } label: {
                        Label(newTicketPhoto == nil ? "Đính kèm ảnh" : "Đổi ảnh", systemImage: "photo.badge.plus")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)
                    }
                }

                TextField("Mô tả chi tiết vấn đề bạn đang gặp...", text: $firstMessageInput, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.subheadline)
                    .padding(11)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if let img = newTicketPhoto {
                    HStack(spacing: 10) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text("Đã đính kèm 1 ảnh chụp màn hình")
                            .font(.caption.bold())
                        Spacer()
                        Button { newTicketPhoto = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }

            if let err = support.errorMessage {
                Text("⚠️ \(err)")
                    .font(.caption.bold())
                    .foregroundColor(.red)
            }

            Button {
                KeyboardVisibilityMonitor.dismiss()
                Task {
                    let ok = await support.createSupportTicket(
                        userName: userNickname,
                        subject: subjectInput,
                        message: firstMessageInput,
                        attachedImage: newTicketPhoto
                    )
                    if ok {
                        firstMessageInput = ""
                        newTicketPhoto = nil
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if support.isSending || support.isUploadingImage {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "bell.and.waves.left.and.right.fill")
                    }
                    Text(support.isSending ? "ĐANG GỬI YÊU CẦU..." : "GỬI YÊU CẦU & BÁO ĐỘI SUPPORT")
                        .font(.system(size: 14.5, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    LinearGradient(colors: accentColors, startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
                .shadow(color: Color.cyan.opacity(0.32), radius: 10, y: 4)
            }
            .disabled(support.isSending || support.isUploadingImage)
        }
        .studioCard()
    }

    // MARK: - 3. PHÒNG CHAT HỖ TRỢ TRỰC TIẾP (GỬI ẢNH, THẢ CẢM XÚC, REPLY, TYPING, EMOJI)
    private func activeChatContainer(ticket: SupportTicketDTO, bottomPadding: CGFloat) -> some View {
        VStack(spacing: 0) {
            if showKeyDetailCard {
                keyDiagnosticCard
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            ticketStatusBanner(ticket: ticket)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(support.messages) { msg in
                            SupportChatMessageRow(
                                msg: msg,
                                isMe: msg.sender_role == "user",
                                quickReactions: support.quickReactions,
                                isReactionPickerOpen: reactingMessageId == msg.msg_id,
                                onToggleReactionBar: {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        reactingMessageId = (reactingMessageId == msg.msg_id) ? nil : msg.msg_id
                                    }
                                },
                                onSelectReaction: { emoji in
                                    reactingMessageId = nil
                                    Task { await support.toggleReaction(msgId: msg.msg_id, emoji: emoji) }
                                },
                                onReply: {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        replyingTo = msg
                                    }
                                },
                                onTapImage: { urlStr in
                                    activeSheet = .previewImage(urlStr)
                                }
                            )
                            .id(msg.msg_id)
                        }

                        if support.peerTyping {
                            SupportTypingIndicatorRow(name: support.peerTypingName)
                                .id("typing_indicator_row")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: support.messages.count) { _ in
                    if let lastId = support.messages.last?.msg_id {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: support.peerTyping) { typing in
                    if typing {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("typing_indicator_row", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: kb.isKeyboardVisible) { visible in
                    if visible, let lastId = support.messages.last?.msg_id {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }
            }

            if ticket.status == "closed" {
                closedTicketFooter(ticket: ticket)
                    .padding(.horizontal, 14)
                    .padding(.bottom, bottomPadding + 4)
            } else {
                chatComposerSection
                    .padding(.bottom, bottomPadding)
            }
        }
    }

    private func ticketStatusBanner(ticket: SupportTicketDTO) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(ticket.status == "active" ? Color.green : (ticket.status == "waiting" ? Color.orange : Color.red))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                if ticket.status == "active" {
                    Text("🎧 Đang hỗ trợ: \(ticket.assigned_agent_name ?? "Support")")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.green)
                } else if ticket.status == "waiting" {
                    Text("⏳ Đang chờ Đội Support vào phòng (\(ticket.ticket_id))")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundColor(.orange)
                } else {
                    Text("🔒 Đã đóng bởi: \(ticket.closed_by_name ?? "Support")")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundColor(.red)
                }

                Text(ticket.status == "closed"
                     ? "Phiên hỗ trợ đã kết thúc • Bấm bên dưới nếu cần tạo yêu cầu mới"
                     : "Chủ đề: \(ticket.subject ?? "Hỗ trợ") • Chỉ nhân viên Support mới đóng được chat")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func closedTicketFooter(ticket: SupportTicketDTO) -> some View {
        VStack(spacing: 8) {
            Text("Đoạn chat này đã được đóng bởi \(ticket.closed_by_name ?? "Đội Support").")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    support.startNewFormEvenIfClosedExists = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.bubble.fill")
                    Text("Tạo Yêu Cầu Hỗ Trợ Mới")
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    LinearGradient(colors: accentColors, startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var chatComposerSection: some View {
        VStack(spacing: 6) {
            if let rep = replyingTo {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(Color.cyan)
                        .frame(width: 3, height: 28)
                        .clipShape(Capsule())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Đang trả lời \(rep.sender_name ?? "Tin nhắn")")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.cyan)
                        Text((rep.content?.isEmpty == false) ? rep.content! : "📷 Hình ảnh")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { replyingTo = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 12)
            }

            if let img = pendingChatPhoto {
                HStack(spacing: 10) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("Ảnh sẵn sàng gửi")
                        .font(.caption.bold())
                    Spacer()
                    Button { pendingChatPhoto = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 12)
            }

            if let err = support.errorMessage {
                Text("⚠️ \(err)")
                    .font(.caption2.bold())
                    .foregroundColor(.red)
                    .padding(.horizontal, 14)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    activeSheet = .pickChatPhoto
                } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.cyan)
                        .frame(width: 38, height: 38)
                        .background(Color.cyan.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    if !showEmojiDrawer && kb.isKeyboardVisible {
                        KeyboardVisibilityMonitor.dismiss(haptic: false)
                    }
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showEmojiDrawer.toggle()
                    }
                } label: {
                    Image(systemName: showEmojiDrawer ? "keyboard" : "face.smiling.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.orange)
                        .frame(width: 38, height: 38)
                        .background(Color.orange.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)

                TextField("Nhập tin nhắn hỗ trợ...", text: $draftMessage, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onChange(of: draftMessage) { newVal in
                        let hasText = !newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        support.notifyTyping(isTyping: hasText, senderName: userNickname)
                    }

                let canSend = (!draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pendingChatPhoto != nil) && !support.isSending
                Button {
                    let msgToSend = draftMessage
                    let imgToSend = pendingChatPhoto
                    let replyRef = replyingTo
                    draftMessage = ""
                    pendingChatPhoto = nil
                    replyingTo = nil
                    Task {
                        let ok = await support.sendChatMessage(
                            content: msgToSend,
                            attachedImage: imgToSend,
                            replyTo: replyRef,
                            senderName: userNickname
                        )
                        if !ok && draftMessage.isEmpty {
                            draftMessage = msgToSend
                            pendingChatPhoto = imgToSend
                        }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(canSend
                                  ? AnyShapeStyle(LinearGradient(colors: accentColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                  : AnyShapeStyle(Color.gray.opacity(0.35)))
                            .frame(width: 38, height: 38)
                        if support.isSending || support.isUploadingImage {
                            ProgressView().scaleEffect(0.75).tint(.white)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                }
                .disabled(!canSend)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(UIColor.secondarySystemGroupedBackground))

            if showEmojiDrawer {
                SupportEmojiPickerDrawer(
                    packs: support.emojiPacks,
                    selectedPackId: $selectedEmojiPackId,
                    onPickEmoji: { em in
                        draftMessage += em
                        support.notifyTyping(isTyping: true, senderName: userNickname)
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

// ==============================================================================
// MARK: - REUSABLE CHAT BUBBLES, AI BUBBLES, REACTIONS, TYPING & EMOJI DRAWER
// ==============================================================================

struct SupportAiMessageRow: View {
    let msg: SupportAiMessageItem

    private var formattedText: AttributedString {
        if let md = try? AttributedString(
            markdown: msg.text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return md
        }
        return AttributedString(msg.text)
    }

    var body: some View {
        VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 5) {
                if !msg.isUser {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.purple)
                }
                Text(msg.isUser ? "Bạn" : "Trợ Lý AI Support")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(UserSupportManager.formatChatTime(msg.createdAtMs))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.75))
            }

            HStack(alignment: .bottom, spacing: 6) {
                if msg.isUser { Spacer(minLength: 36) }

                Text(formattedText)
                    .font(.system(size: 14))
                    .foregroundColor(msg.isUser ? .white : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(
                        msg.isUser
                            ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.44, green: 0.30, blue: 0.96), Color(red: 0.08, green: 0.68, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Color(UIColor.secondarySystemGroupedBackground)),
                        in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .stroke(msg.isUser ? Color.clear : Color.purple.opacity(0.18), lineWidth: 1)
                    )
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = msg.text
                        } label: {
                            Label("Sao chép nội dung", systemImage: "doc.on.doc")
                        }
                    }

                if !msg.isUser { Spacer(minLength: 28) }
            }
        }
    }
}

struct SupportChatMessageRow: View {
    let msg: SupportChatMessageDTO
    let isMe: Bool
    let quickReactions: [String]
    let isReactionPickerOpen: Bool
    let onToggleReactionBar: () -> Void
    let onSelectReaction: (String) -> Void
    let onReply: () -> Void
    let onTapImage: (String) -> Void

    var body: some View {
        if msg.sender_role == "system" {
            systemEventRow
        } else {
            userOrAgentBubbleRow
        }
    }

    private var systemEventRow: some View {
        let isJoin = (msg.msg_type == "event_join")
        let isClose = (msg.msg_type == "event_close")
        let tint: Color = isJoin ? .green : (isClose ? .orange : .indigo)

        return HStack {
            Spacer(minLength: 12)
            Text(msg.content ?? "")
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundColor(tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(tint.opacity(0.13), in: Capsule())
            Spacer(minLength: 12)
        }
        .padding(.vertical, 2)
    }

    private var userOrAgentBubbleRow: some View {
        VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 5) {
                if !isMe {
                    Image(systemName: msg.sender_role == "agent" ? "headphones" : "person.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.cyan)
                }
                Text(msg.sender_name ?? (isMe ? "Bạn" : "Support"))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(UserSupportManager.formatChatTime(msg.created_at))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.75))
            }

            if isReactionPickerOpen {
                HStack(spacing: 6) {
                    ForEach(quickReactions, id: \.self) { em in
                        Button {
                            onSelectReaction(em)
                        } label: {
                            Text(em).font(.system(size: 20))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }

            HStack(alignment: .bottom, spacing: 6) {
                if isMe {
                    Spacer(minLength: 36)
                    bubbleActionButtons
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let repPreview = msg.reply_preview, !repPreview.isEmpty {
                        HStack(spacing: 6) {
                            Rectangle()
                                .fill(isMe ? Color.white.opacity(0.8) : Color.cyan)
                                .frame(width: 2.5, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(msg.reply_sender ?? "Trả lời")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(isMe ? .white.opacity(0.92) : .cyan)
                                Text(repPreview)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(isMe ? .white.opacity(0.82) : .secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(7)
                        .background((isMe ? Color.black.opacity(0.16) : Color.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }

                    if let imgUrl = msg.image_url, !imgUrl.isEmpty, let url = URL(string: imgUrl) {
                        Button {
                            onTapImage(imgUrl)
                        } label: {
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: 220, maxHeight: 220)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                case .failure:
                                    Label("Không tải được ảnh", systemImage: "photo")
                                        .font(.caption)
                                        .padding(10)
                                default:
                                    ProgressView()
                                        .frame(width: 140, height: 100)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if let text = msg.content, !text.isEmpty {
                        Text(text)
                            .font(.system(size: 14.5))
                            .foregroundColor(isMe ? .white : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(
                    isMe
                        ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.12, green: 0.58, blue: 0.96), Color(red: 0.38, green: 0.34, blue: 0.96)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Color(UIColor.secondarySystemGroupedBackground)),
                    in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .stroke(isMe ? Color.clear : Color.primary.opacity(0.07), lineWidth: 1)
                )
                .contextMenu {
                    Button { onReply() } label: { Label("Trả lời tin nhắn", systemImage: "arrowshape.turn.up.left") }
                    Button { onToggleReactionBar() } label: { Label("Thả cảm xúc", systemImage: "face.smiling") }
                    if let t = msg.content, !t.isEmpty {
                        Button { UIPasteboard.general.string = t } label: { Label("Sao chép nội dung", systemImage: "doc.on.doc") }
                    }
                }

                if !isMe {
                    bubbleActionButtons
                    Spacer(minLength: 36)
                }
            }

            if let reactions = msg.reactions, !reactions.isEmpty {
                HStack(spacing: 5) {
                    ForEach(reactions.keys.sorted(), id: \.self) { em in
                        let actors = reactions[em] ?? []
                        if !actors.isEmpty {
                            Button {
                                onSelectReaction(em)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(em).font(.system(size: 12))
                                    Text("\(actors.count)")
                                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                                .overlay(Capsule().stroke(Color.cyan.opacity(0.35), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var bubbleActionButtons: some View {
        HStack(spacing: 4) {
            Button(action: onReply) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)

            Button(action: onToggleReactionBar) {
                Image(systemName: "face.smiling")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct SupportTypingIndicatorRow: View {
    let name: String
    @State private var phase: Int = 0
    private let timer = Timer.publish(every: 0.38, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { idx in
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 6, height: 6)
                        .scaleEffect(phase == idx ? 1.25 : 0.72)
                        .opacity(phase == idx ? 1.0 : 0.45)
                        .animation(.easeInOut(duration: 0.3), value: phase)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())

            Text("\(name) đang nhập tin nhắn...")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .onReceive(timer) { _ in
            phase = (phase + 1) % 3
        }
    }
}

struct SupportEmojiPickerDrawer: View {
    let packs: [RemoteSupportEmojiPackDTO]
    @Binding var selectedPackId: String
    let onPickEmoji: (String) -> Void

    private var fallbackPacks: [RemoteSupportEmojiPackDTO] {
        [
            RemoteSupportEmojiPackDTO(
                id: "smileys",
                title: "Cảm xúc",
                icon: "face.smiling.fill",
                emojis: ["😀","😃","😄","😁","😂","🤣","😊","😍","🥰","😎","🤩","🥳","😢","😭","😡","🤔","👍","👎","❤️","🔥","🎉","✅","🙏","💯"]
            )
        ]
    }

    private var displayPacks: [RemoteSupportEmojiPackDTO] {
        packs.isEmpty ? fallbackPacks : packs
    }

    private var activePack: RemoteSupportEmojiPackDTO {
        displayPacks.first(where: { $0.id == selectedPackId }) ?? displayPacks[0]
    }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(displayPacks) { p in
                        let sel = (activePack.id == p.id)
                        Button {
                            selectedPackId = p.id
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: p.icon ?? "face.smiling")
                                    .font(.system(size: 11, weight: .bold))
                                Text(p.title)
                                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(sel ? Color.orange : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                            .foregroundColor(sel ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }

            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 8) {
                    ForEach(activePack.emojis, id: \.self) { em in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPickEmoji(em)
                        } label: {
                            Text(em)
                                .font(.system(size: 24))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 156)
        }
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemGroupedBackground))
    }
}

struct SupportFullscreenImageSheet: View {
    let imageURL: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let url = URL(string: imageURL) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable()
                                .scaledToFit()
                                .padding(8)
                        case .failure:
                            Text("Không thể tải ảnh").foregroundColor(.white)
                        default:
                            ProgressView().tint(.white)
                        }
                    }
                }
            }
            .navigationTitle("Xem Ảnh Đính Kèm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}
