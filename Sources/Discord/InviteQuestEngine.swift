import SwiftUI
import UIKit

// ==============================================================================
// MARK: - INVITE QUEST MANAGER (NHIỆM VỤ MỜI BẠN VÀO SERVER DISCORD -> +1 GIỜ / NGƯỜI)
// Toàn bộ Bot Discord, Gmail, logic tạo Key / cộng tối đa 1h/lần nằm 100% trên Cloudflare!
// ==============================================================================
@MainActor
final class InviteQuestManager: ObservableObject {
    static let shared = InviteQuestManager()

    @Published var isLoading = false
    @Published var isCreatingInvite = false
    @Published var isClaiming = false

    @Published var enabled = false
    @Published var serverName = "Discord Server"
    @Published var questDescription = "Mời bạn bè vào Server Discord bằng link riêng của bạn để nhận +1 giờ dùng App cho mỗi người."
    @Published var inviteActive = false
    @Published var inviteCode: String = ""
    @Published var inviteUrl: String = ""
    @Published var inviteExpiresAt: Date? = nil
    @Published var totalUses = 0
    @Published var claimedUses = 0
    @Published var availableClaims = 0
    @Published var totalClaimedAllTime = 0
    @Published var dailyUsed = 0
    @Published var dailyLimit = 12
    @Published var cooldownLeftSec = 0
    @Published var needsEmailForNewKey = true
    @Published var hasIssuedKey = false
    @Published var issuedKeyMasked: String = ""
    @Published var emailMasked: String = ""

    @Published var warningMessage: String? = nil
    @Published var errorMessage: String? = nil
    @Published var successMessage: String? = nil

    private var claimTicket: String? = nil
    private var claimProofKey: String? = nil

    private init() {}

    func refreshStatus(isLoggedIn: Bool) async {
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        let report = AppIntegrityAuditor.shared.collectReport()
        var body: [String: Any] = [
            "machine_id": MachineID.get(),
            "integrity": report.payload
        ]
        let useLayer4: Bool
        if isLoggedIn, let key = LicenseManager.shared.licenseKey, !key.isEmpty {
            body["license_key"] = key
            useLayer4 = true
        } else {
            useLayer4 = false
        }

        do {
            let res: InviteQuestStatusResponse = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: "/quest/status",
                bodyDict: body,
                requireLayer4Proof: useLayer4
            )
            if res.valid == false {
                errorMessage = res.error ?? "Không thể tải trạng thái nhiệm vụ."
                return
            }
            enabled = (res.enabled == true)
            if !enabled {
                errorMessage = res.error ?? "Chức năng Nhiệm Vụ Mời Bạn hiện đang tạm tắt."
                return
            }
            serverName = (res.server_name?.isEmpty == false) ? res.server_name! : "Discord Server"
            if let d = res.description, !d.isEmpty { questDescription = d }
            inviteActive = (res.invite_active == true)
            inviteCode = res.invite_code ?? ""
            inviteUrl = res.invite_url ?? ""
            if let expMs = res.invite_expires_at, expMs > 0 {
                inviteExpiresAt = Date(timeIntervalSince1970: expMs > 100_000_000_000 ? expMs / 1000.0 : expMs)
            } else {
                inviteExpiresAt = nil
            }
            totalUses = res.total_uses ?? 0
            claimedUses = res.claimed_uses ?? 0
            availableClaims = res.available_claims ?? 0
            totalClaimedAllTime = res.total_claimed_all_time ?? 0
            dailyUsed = res.daily_used ?? 0
            dailyLimit = res.daily_limit ?? 12
            cooldownLeftSec = res.cooldown_left_sec ?? 0
            needsEmailForNewKey = (res.needs_email_for_new_key == true)
            hasIssuedKey = (res.has_issued_key == true)
            issuedKeyMasked = res.issued_key_masked ?? ""
            emailMasked = res.email_masked ?? ""
            claimTicket = res.claim_ticket
            claimProofKey = res.claim_proof_key
            warningMessage = res.warning
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createInviteLink(isLoggedIn: Bool) async {
        isCreatingInvite = true
        defer { isCreatingInvite = false }
        errorMessage = nil
        successMessage = nil

        let report = AppIntegrityAuditor.shared.collectReport()
        var body: [String: Any] = [
            "machine_id": MachineID.get(),
            "integrity": report.payload
        ]
        let useLayer4: Bool
        if isLoggedIn, let key = LicenseManager.shared.licenseKey, !key.isEmpty {
            body["license_key"] = key
            useLayer4 = true
        } else {
            useLayer4 = false
        }

        do {
            let res: InviteQuestCreateResponse = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: "/quest/create-invite",
                bodyDict: body,
                requireLayer4Proof: useLayer4
            )
            if res.valid == true, let url = res.invite_url, !url.isEmpty {
                inviteUrl = url
                inviteCode = res.invite_code ?? ""
                inviteActive = true
                UIPasteboard.general.string = url
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                successMessage = res.reused == true
                    ? "✅ Đã copy lại link mời đang hoạt động của bạn!"
                    : "✅ Đã tạo link mời mới và tự động copy vào bộ nhớ tạm!"
                await refreshStatus(isLoggedIn: isLoggedIn)
            } else {
                errorMessage = res.error ?? "Không tạo được link mời Discord."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func claimOneHourReward(isLoggedIn: Bool, gmailInput: String) async {
        isClaiming = true
        defer { isClaiming = false }
        errorMessage = nil
        successMessage = nil

        // Đảm bảo có claim_ticket mới nhất (ký bởi khóa bí mật chỉ nằm trên Cloudflare)
        if claimTicket == nil || claimProofKey == nil || inviteCode.isEmpty {
            await refreshStatus(isLoggedIn: isLoggedIn)
        }
        guard let ticket = claimTicket, !ticket.isEmpty,
              let proofKey = claimProofKey, !proofKey.isEmpty,
              !inviteCode.isEmpty else {
            if errorMessage == nil {
                errorMessage = cooldownLeftSec > 0
                    ? "Vui lòng chờ \(cooldownLeftSec) giây rồi bấm Kiểm tra lại."
                    : "Chưa có lượt mời mới hợp lệ để nhận +1 giờ."
            }
            return
        }

        let cleanGmail = gmailInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !isLoggedIn && needsEmailForNewKey {
            if !cleanGmail.hasSuffix("@gmail.com") && !cleanGmail.hasSuffix("@googlemail.com") {
                errorMessage = "Vui lòng nhập địa chỉ Gmail hợp lệ (@gmail.com) để nhận Key tự động!"
                return
            }
        }

        let report = AppIntegrityAuditor.shared.collectReport()
        let mid = MachineID.get()
        let codeForProof = inviteCode
        var body: [String: Any] = [
            "machine_id": mid,
            "claim_ticket": ticket,
            "integrity": report.payload
        ]
        if !isLoggedIn && needsEmailForNewKey {
            body["email"] = cleanGmail
        }
        let useLayer4: Bool
        if isLoggedIn, let key = LicenseManager.shared.licenseKey, !key.isEmpty {
            body["license_key"] = key
            useLayer4 = true
        } else {
            useLayer4 = false
        }

        do {
            let res: InviteQuestClaimResponse = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: "/quest/claim",
                bodyDict: body,
                requireLayer4Proof: useLayer4,
                extraHeadersBuilder: { nonce, ts in
                    let proof = SecureAPIClient.hmacHex("/quest/claim:\(nonce):\(ts):\(mid):\(codeForProof)", secret: proofKey)
                    return ["X-QT-Quest-Proof": proof]
                }
            )
            // Luôn tiêu hủy ticket 1 lần ngay sau khi dùng
            claimTicket = nil
            claimProofKey = nil

            if res.valid == true {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                successMessage = res.message ?? "🎉 Nhận thưởng +1 giờ thành công!"
                if isLoggedIn {
                    await LicenseManager.shared.refreshStatus(force: true)
                }
                await refreshStatus(isLoggedIn: isLoggedIn)
            } else {
                errorMessage = res.error ?? "Nhận thưởng thất bại."
                await refreshStatus(isLoggedIn: isLoggedIn)
            }
        } catch {
            claimTicket = nil
            claimProofKey = nil
            errorMessage = error.localizedDescription
        }
    }
}

// ==============================================================================
// MARK: - INVITE QUEST SHEET VIEW (DÙNG CHUNG NGOÀI MÀN HÌNH KHÓA & TRONG APP)
// ==============================================================================
struct InviteQuestSheetView: View {
    let isLoggedIn: Bool

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var quest = InviteQuestManager.shared
    @State private var gmailInput = ""
    @State private var copiedLink = false

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.06, green: 0.08, blue: 0.17), Color(red: 0.03, green: 0.04, blue: 0.09)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        headerBannerCard

                        if !quest.enabled && !quest.isLoading {
                            disabledCard
                        } else {
                            inviteLinkCard
                            progressStatsCard
                            rewardClaimCard
                        }

                        if let okMsg = quest.successMessage, !okMsg.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                                Text(okMsg).font(.caption.bold()).foregroundStyle(.green)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.green.opacity(0.35), lineWidth: 1))
                        }

                        if let errMsg = quest.errorMessage, !errMsg.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                                Text(errMsg).font(.caption.bold()).foregroundStyle(.red)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.red.opacity(0.35), lineWidth: 1))
                        }

                        if let warnMsg = quest.warningMessage, !warnMsg.isEmpty {
                            Text("⚠️ \(warnMsg)")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Nhiệm Vụ Nhận Giờ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await quest.refreshStatus(isLoggedIn: isLoggedIn) }
                    } label: {
                        if quest.isLoading {
                            ProgressView().tint(.cyan)
                        } else {
                            Image(systemName: "arrow.clockwise").foregroundStyle(.cyan)
                        }
                    }
                }
            }
            .task {
                await quest.refreshStatus(isLoggedIn: isLoggedIn)
            }
        }
    }

    private var headerBannerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.cyan, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 44, height: 44)
                    Image(systemName: "gift.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mời Bạn Vào \(quest.serverName)")
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text(isLoggedIn ? "Cộng trực tiếp +1 giờ vào Key hiện tại" : "Chưa có Key • Nhận Key 1 giờ tự động qua Gmail")
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                }
                Spacer()
            }
            Text(quest.questDescription)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            Text("🛡️ Tối đa +1 giờ / mỗi lần nhận • Xác thực tự động qua Bot Discord trên Cloudflare")
                .font(.caption2.bold())
                .foregroundStyle(.mint)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.cyan.opacity(0.32), lineWidth: 1))
    }

    private var disabledCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 32))
                .foregroundStyle(.orange)
            Text("Nhiệm vụ tạm thời đang đóng")
                .font(.headline)
                .foregroundStyle(.white)
            Text(quest.errorMessage ?? "Admin chưa bật chức năng Nhiệm Vụ Mời Bạn. Vui lòng quay lại sau!")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var inviteLinkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BƯỚC 1 • LINK MỜI DISCORD RIÊNG CỦA BẠN")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.cyan)

            if quest.inviteActive && !quest.inviteUrl.isEmpty {
                HStack(spacing: 8) {
                    Text(quest.inviteUrl)
                        .font(.system(.callout, design: .monospaced).bold())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(12)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.green.opacity(0.35), lineWidth: 1))

                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = quest.inviteUrl
                        copiedLink = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedLink = false }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copiedLink ? "checkmark" : "doc.on.doc.fill")
                            Text(copiedLink ? "Đã Copy!" : "Copy Link Mời")
                        }
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.indigo, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    if let shareURL = URL(string: quest.inviteUrl) {
                        ShareLink(item: shareURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Chia Sẻ")
                            }
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color.purple, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                }
            } else {
                Text("Bấm nút bên dưới để Bot Discord tạo 1 đường link mời riêng gắn với máy của bạn.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))

                Button {
                    Task { await quest.createInviteLink(isLoggedIn: isLoggedIn) }
                } label: {
                    HStack(spacing: 8) {
                        if quest.isCreatingInvite { ProgressView().tint(.white) }
                        Image(systemName: "link.badge.plus")
                        Text(quest.isCreatingInvite ? "ĐANG TẠO LINK MỜI..." : "TẠO LINK MỜI DISCORD NGAY")
                            .font(.system(size: 13.5, weight: .black, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        LinearGradient(colors: [.cyan, .indigo], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                }
                .disabled(quest.isCreatingInvite)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    private var progressStatsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("BƯỚC 2 • TIẾN ĐỘ MỜI BẠN")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.purple)
                Spacer()
                Button {
                    Task { await quest.refreshStatus(isLoggedIn: isLoggedIn) }
                } label: {
                    HStack(spacing: 4) {
                        if quest.isLoading { ProgressView().scaleEffect(0.75).tint(.cyan) }
                        else { Image(systemName: "arrow.clockwise") }
                        Text("Kiểm tra lượt mời")
                    }
                    .font(.caption2.bold())
                    .foregroundColor(.cyan)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.cyan.opacity(0.16), in: Capsule())
                }
                .disabled(quest.isLoading)
            }

            HStack(spacing: 8) {
                miniStatTile(title: "Đã mời", value: "\(quest.totalUses)", color: .cyan)
                miniStatTile(title: "Đã nhận", value: "\(quest.claimedUses)h", color: .green)
                miniStatTile(title: "Chờ nhận", value: "\(quest.availableClaims) lượt", color: .orange)
                miniStatTile(title: "Hôm nay", value: "\(quest.dailyUsed)/\(quest.dailyLimit)", color: .purple)
            }

            if !isLoggedIn && quest.hasIssuedKey && !quest.issuedKeyMasked.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "envelope.badge.fill").foregroundStyle(.mint)
                    Text("Key nhiệm vụ (\(quest.issuedKeyMasked)) đã được gửi về Gmail \(quest.emailMasked). Hãy mở Gmail để copy Key nhập vào App!")
                        .font(.caption2.bold())
                        .foregroundStyle(.mint)
                }
                .padding(10)
                .background(Color.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    private var rewardClaimCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BƯỚC 3 • NHẬN THƯỞNG (+1 GIỜ / LẦN)")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.green)

            if quest.availableClaims >= 1 {
                if !isLoggedIn && quest.needsEmailForNewKey {
                    Text("🎉 Bạn đã mời được người đầu tiên! Nhập địa chỉ Gmail của bạn để hệ thống tự động tạo Key 1 giờ và gửi về Gmail:")
                        .font(.caption.bold())
                        .foregroundStyle(.white)

                    HStack(spacing: 8) {
                        Image(systemName: "envelope.fill").foregroundStyle(.cyan)
                        TextField("nhapgmailcuaban@gmail.com", text: $gmailInput)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundStyle(.white)
                    }
                    .padding(12)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cyan.opacity(0.45), lineWidth: 1))
                } else {
                    Text(isLoggedIn
                        ? "🎉 Bạn có \(quest.availableClaims) lượt mời hợp lệ! Bấm bên dưới để cộng ngay +1 giờ trực tiếp vào Key đang sử dụng."
                        : "🎉 Bạn có \(quest.availableClaims) lượt mời mới! Bấm bên dưới để cộng thêm +1 giờ vào Key đã gửi qua Gmail của bạn.")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                }

                if quest.cooldownLeftSec > 0 {
                    Text("⏳ Vui lòng đợi \(quest.cooldownLeftSec) giây rồi bấm Kiểm tra lượt mời để nhận lượt tiếp theo.")
                        .font(.caption2.bold())
                        .foregroundStyle(.orange)
                }

                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task { await quest.claimOneHourReward(isLoggedIn: isLoggedIn, gmailInput: gmailInput) }
                } label: {
                    HStack(spacing: 8) {
                        if quest.isClaiming { ProgressView().tint(.white) }
                        Image(systemName: (!isLoggedIn && quest.needsEmailForNewKey) ? "paperplane.fill" : "bolt.fill")
                        Text(quest.isClaiming
                             ? "ĐANG XÁC THỰC & TRAO THƯỞNG..."
                             : ((!isLoggedIn && quest.needsEmailForNewKey) ? "NHẬN KEY 1 GIỜ QUA GMAIL NGAY" : "CỘNG +1 GIỜ VÀO KEY NGAY"))
                            .font(.system(size: 13.5, weight: .black, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        LinearGradient(colors: [.green, .teal], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                }
                .disabled(quest.isClaiming || quest.cooldownLeftSec > 0)
            } else {
                Text("Gửi link mời ở Bước 1 cho bạn bè tham gia Server Discord. Ngay khi có ít nhất 1 người vào Server, bấm \"Kiểm tra lượt mời\" để mở khóa nút nhận thưởng +1 giờ!")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.green.opacity(quest.availableClaims >= 1 ? 0.45 : 0.12), lineWidth: 1))
    }

    private func miniStatTile(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 14, weight: .black, design: .rounded))
                .foregroundStyle(color)
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
