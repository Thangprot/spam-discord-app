import SwiftUI
import UIKit

// ==============================================================================
// MARK: - INVITE QUEST, WEEKLY LEADERBOARD & GIFTCODE MANAGER
// Toàn bộ Bot Discord, Gmail, BXH Top 1-2-3 & Giftcode chạy 100% trên Cloudflare!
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

    // Weekly Leaderboard State
    @Published var isLoadingLeaderboard = false
    @Published var isSavingProfile = false
    @Published var weeklyEnabled = true
    @Published var weekLabel: String = ""
    @Published var minInvitesForPrize: Int = 1
    @Published var weeklyPrizes: [WeeklyPrizeItemDTO] = []
    @Published var leaderboardRows: [WeeklyLeaderboardRowDTO] = []
    @Published var myRank: Int = 0
    @Published var myWeeklyInvites: Int = 0
    @Published var myDisplayName: String = ""
    @Published var myEmailMasked: String = ""
    @Published var hasPrizeEmail: Bool = false
    @Published var profileLocked: Bool = false

    // Giftcode State
    @Published var isRedeemingGiftcode = false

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
            claimTicket = nil
            claimProofKey = nil

            if res.valid == true {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                successMessage = res.message ?? "🎉 Nhận thưởng +1 giờ thành công!"
                if isLoggedIn {
                    await LicenseManager.shared.refreshStatus(force: true)
                }
                await refreshStatus(isLoggedIn: isLoggedIn)
                await refreshLeaderboard()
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

    func refreshLeaderboard() async {
        isLoadingLeaderboard = true
        defer { isLoadingLeaderboard = false }

        let report = AppIntegrityAuditor.shared.collectReport()
        let body: [String: Any] = [
            "machine_id": MachineID.get(),
            "integrity": report.payload
        ]
        do {
            let res: WeeklyLeaderboardResponse = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: "/quest/leaderboard",
                bodyDict: body,
                requireLayer4Proof: false
            )
            if res.valid == true {
                weeklyEnabled = (res.enabled != false)
                weekLabel = res.week_label ?? (res.week_key ?? "")
                minInvitesForPrize = res.min_invites_for_prize ?? 1
                weeklyPrizes = res.prizes ?? []
                leaderboardRows = res.leaderboard ?? []
                myRank = res.my_rank ?? 0
                myWeeklyInvites = res.my_invites ?? 0
                myDisplayName = res.my_display_name ?? ""
                myEmailMasked = res.my_email_masked ?? ""
                hasPrizeEmail = (res.has_prize_email == true)
                profileLocked = (res.profile_locked == true)
            } else if let err = res.error {
                errorMessage = err
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveWeeklyProfile(displayName: String, gmail: String) async {
        if profileLocked {
            errorMessage = "Tên hiển thị và Gmail nhận giải chỉ được đặt duy nhất 1 lần và không thể đổi lại!"
            return
        }
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanGmail = gmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanName.count < 2 {
            errorMessage = "Vui lòng nhập Tên hiển thị (tối thiểu 2 ký tự)!"
            return
        }
        if !hasPrizeEmail {
            if !cleanGmail.hasSuffix("@gmail.com") && !cleanGmail.hasSuffix("@googlemail.com") {
                errorMessage = "Vui lòng nhập đầy đủ địa chỉ Gmail (@gmail.com) để khóa hồ sơ nhận giải Top!"
                return
            }
        }

        isSavingProfile = true
        defer { isSavingProfile = false }
        errorMessage = nil
        successMessage = nil

        let report = AppIntegrityAuditor.shared.collectReport()
        var body: [String: Any] = [
            "machine_id": MachineID.get(),
            "display_name": cleanName,
            "integrity": report.payload
        ]
        if !hasPrizeEmail {
            body["email"] = cleanGmail
        }
        do {
            let res: QuestSetProfileResponse = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: "/quest/set-profile",
                bodyDict: body,
                requireLayer4Proof: false
            )
            if res.valid == true {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                profileLocked = true
                if let dn = res.display_name, !dn.isEmpty { myDisplayName = dn }
                if let em = res.email_masked, !em.isEmpty {
                    myEmailMasked = em
                    hasPrizeEmail = true
                }
                successMessage = res.message ?? "✅ Đã khóa cố định Tên & Gmail nhận giải Top Tuần!"
                await refreshLeaderboard()
            } else {
                if res.profile_locked == true { profileLocked = true }
                errorMessage = res.error ?? "Không lưu được hồ sơ."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func redeemGiftcode(rawCode: String, isLoggedIn: Bool) async -> Bool {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else {
            errorMessage = "Vui lòng nhập mã Giftcode."
            return false
        }
        isRedeemingGiftcode = true
        defer { isRedeemingGiftcode = false }
        errorMessage = nil
        successMessage = nil

        let report = AppIntegrityAuditor.shared.collectReport()
        var body: [String: Any] = [
            "machine_id": MachineID.get(),
            "code": code,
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
            let res: GiftcodeRedeemResponse = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: "/giftcode/redeem",
                bodyDict: body,
                requireLayer4Proof: useLayer4
            )
            if res.valid == true {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                successMessage = res.message ?? "🎉 Nhập Giftcode thành công!"
                if res.mode == "created_key", let newKey = res.created_key, !newKey.isEmpty {
                    _ = await LicenseManager.shared.activate(key: newKey)
                } else if isLoggedIn {
                    await LicenseManager.shared.refreshStatus(force: true)
                }
                return true
            } else {
                errorMessage = res.error ?? "Mã Giftcode không hợp lệ."
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

// ==============================================================================
// MARK: - INVITE QUEST, WEEKLY TOP & GIFTCODE SHEET VIEW
// ==============================================================================
struct InviteQuestSheetView: View {
    let isLoggedIn: Bool
    var initialTab: Int = 0

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var quest = InviteQuestManager.shared
    @State private var activeTab: Int = 0
    @State private var gmailInput = ""
    @State private var profileNameInput = ""
    @State private var profileGmailInput = ""
    @State private var giftcodeInput = ""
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

                VStack(spacing: 0) {
                    // 3-Tab Switcher
                    HStack(spacing: 6) {
                        tabPill(idx: 0, title: "🎁 Mời Bạn (+1h)")
                        tabPill(idx: 1, title: "🏆 Top Tuần")
                        tabPill(idx: 2, title: "🎟️ Giftcode")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 16) {
                            if activeTab == 0 {
                                questTabContent
                            } else if activeTab == 1 {
                                weeklyLeaderboardTabContent
                            } else {
                                giftcodeTabContent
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

                            if activeTab == 0, let warnMsg = quest.warningMessage, !warnMsg.isEmpty {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
                                    Text(warnMsg).font(.caption.bold()).foregroundStyle(.orange)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.orange.opacity(0.35), lineWidth: 1))
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle(activeTab == 0 ? "Nhiệm Vụ Mời Bạn" : (activeTab == 1 ? "Top Mời Bạn Tuần" : "Nhập Giftcode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await quest.refreshStatus(isLoggedIn: isLoggedIn)
                            await quest.refreshLeaderboard()
                        }
                    } label: {
                        if quest.isLoading || quest.isLoadingLeaderboard {
                            ProgressView().tint(.cyan)
                        } else {
                            Image(systemName: "arrow.clockwise").foregroundStyle(.cyan)
                        }
                    }
                }
            }
            .task {
                activeTab = initialTab
                await quest.refreshStatus(isLoggedIn: isLoggedIn)
                await quest.refreshLeaderboard()
            }
        }
    }

    private func tabPill(idx: Int, title: String) -> some View {
        let sel = (activeTab == idx)
        return Button {
            quest.errorMessage = nil
            quest.successMessage = nil
            activeTab = idx
            if idx == 1 { Task { await quest.refreshLeaderboard() } }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .foregroundColor(sel ? .white : .white.opacity(0.62))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    sel
                        ? AnyShapeStyle(LinearGradient(colors: [.cyan, .purple], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.white.opacity(0.07)),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - TAB 0: INVITE QUEST
    @ViewBuilder
    private var questTabContent: some View {
        headerBannerCard
        if !quest.enabled && !quest.isLoading {
            disabledCard
        } else {
            inviteLinkCard
            progressStatsCard
            rewardClaimCard
        }
    }

    // MARK: - TAB 1: WEEKLY LEADERBOARD
    @ViewBuilder
    private var weeklyLeaderboardTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "trophy.fill").font(.title2).foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Đua Top Mời Bạn Tuần")
                        .font(.system(size: 16, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Tuần: \(quest.weekLabel.isEmpty ? "Hiện tại" : quest.weekLabel) • Tối thiểu \(quest.minInvitesForPrize) lượt mời")
                        .font(.caption.bold())
                        .foregroundStyle(.yellow)
                }
                Spacer()
            }
            Text("Top 1, Top 2, Top 3 mời nhiều bạn hợp lệ nhất mỗi tuần sẽ nhận Giftcode độc quyền gửi tự động về Gmail!")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))

            if !quest.weeklyPrizes.isEmpty {
                VStack(spacing: 8) {
                    ForEach(quest.weeklyPrizes) { p in
                        let medal = p.rank == 1 ? "🥇" : (p.rank == 2 ? "🥈" : "🥉")
                        let accent: Color = p.rank == 1 ? .yellow : (p.rank == 2 ? .cyan : .orange)
                        HStack(spacing: 10) {
                            Text(medal).font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Top \(p.rank): \(p.label ?? "Giftcode \(p.duration_label ?? "")")")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                Text("+\(p.duration_label ?? "") • \(p.features_label ?? "Full")")
                                    .font(.caption2)
                                    .foregroundStyle(accent)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(accent.opacity(0.32), lineWidth: 1))
                    }
                }
            }

            HStack {
                Text(quest.myRank > 0 ? "📍 Hạng tuần này: #\(quest.myRank)" : "📍 Bạn chưa lên bảng tuần này")
                    .font(.caption2.bold())
                    .foregroundStyle(.cyan)
                Spacer()
                Text("\(quest.myWeeklyInvites) lượt mời hợp lệ")
                    .font(.caption2.bold())
                    .foregroundStyle(.green)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.yellow.opacity(0.35), lineWidth: 1))

        // Chỉ hiện khung đặt Tên & Gmail ĐÚNG 1 LẦN — đặt xong khóa cứng và ẩn hoàn toàn!
        if !quest.profileLocked {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("📧 ĐĂNG KÝ TÊN & GMAIL NHẬN GIẢI (CHỈ 1 LẦN)")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(.cyan)
                    Spacer()
                }
                Text("⚠️ Tên hiển thị và Gmail chỉ được đặt duy nhất 1 lần, sau khi lưu sẽ khóa vĩnh viễn và không thể thay đổi!")
                    .font(.caption2.bold())
                    .foregroundStyle(.orange)

                TextField("Tên hiển thị trên BXH (VD: ThangVIP)", text: $profileNameInput)
                    .foregroundStyle(.white)
                    .padding(11)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if quest.hasPrizeEmail {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").foregroundStyle(.mint)
                        Text("Gmail đã cố định: \(quest.myEmailMasked)")
                            .font(.caption.bold())
                            .foregroundStyle(.mint)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    TextField("Gmail nhận Giftcode Top (@gmail.com)", text: $profileGmailInput)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(.white)
                        .padding(11)
                        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                let nameOk = profileNameInput.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
                let mailOk = quest.hasPrizeEmail || !profileGmailInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task {
                        await quest.saveWeeklyProfile(displayName: profileNameInput, gmail: profileGmailInput)
                        if quest.profileLocked {
                            profileNameInput = ""
                            profileGmailInput = ""
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if quest.isSavingProfile { ProgressView().tint(.white) }
                        Image(systemName: "lock.shield.fill")
                        Text("XÁC NHẬN & KHÓA TÊN + GMAIL (1 LẦN)")
                            .font(.system(size: 12.5, weight: .black, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.indigo, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .disabled(quest.isSavingProfile || !nameOk || !mailOk)
            }
            .padding(16)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.orange.opacity(0.35), lineWidth: 1))
        }

        // Top 10 List
        VStack(alignment: .leading, spacing: 10) {
            Text("🔥 BẢNG XẾP HẠNG TUẦN NÀY (TOP 10)")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.purple)

            if quest.leaderboardRows.isEmpty {
                Text("Chưa có ai lên bảng tuần này — hãy mời bạn đầu tiên để dẫn đầu Top 1!")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                ForEach(quest.leaderboardRows) { row in
                    let medal = row.rank == 1 ? "🥇" : (row.rank == 2 ? "🥈" : (row.rank == 3 ? "🥉" : "#\(row.rank)"))
                    HStack(spacing: 10) {
                        Text(medal)
                            .font(.system(size: 14, weight: .black))
                            .frame(width: 32)
                            .foregroundStyle(row.rank <= 3 ? .yellow : .white.opacity(0.6))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(row.display_name ?? "Người chơi")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                if row.is_me == true {
                                    Text("BẠN")
                                        .font(.system(size: 9, weight: .black))
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.cyan, in: Capsule())
                                }
                            }
                            if let em = row.email_masked, !em.isEmpty {
                                Text(em).font(.caption2).foregroundStyle(.white.opacity(0.5))
                            }
                        }
                        Spacer()
                        Text("\(row.valid_invites ?? 0) mời")
                            .font(.system(size: 13, weight: .black, design: .rounded))
                            .foregroundStyle(.green)
                    }
                    .padding(10)
                    .background(
                        row.is_me == true ? Color.cyan.opacity(0.14) : Color.black.opacity(0.28),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    // MARK: - TAB 2: GIFTCODE REDEEM
    @ViewBuilder
    private var giftcodeTabContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 44, height: 44)
                    Image(systemName: "ticket.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nhập Mã Giftcode Nhận Thưởng")
                        .font(.system(size: 16, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(isLoggedIn ? "Cộng thẳng thời gian vào Key hiện tại" : "Tự tạo Key mới & mở khóa App tức thì!")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }
                Spacer()
            }

            Text(isLoggedIn
                 ? "Nhập mã Giftcode giải Top Tuần (gửi qua Gmail) hoặc Giftcode sự kiện từ Admin để cộng trực tiếp thời gian sử dụng vào License Key đang đăng nhập."
                 : "Bạn thắng Top 1–2–3 tuần nhận Giftcode qua Gmail hoặc có Giftcode sự kiện? Nhập ngay bên dưới để hệ thống tự cấp Key và mở App tự động!")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))

            HStack(spacing: 8) {
                Image(systemName: "ticket.fill").foregroundStyle(.orange)
                TextField("VD: TOP1-XXXXX-XXXXX", text: $giftcodeInput)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced).bold())
                    .foregroundStyle(.white)
                Button {
                    if let s = UIPasteboard.general.string {
                        giftcodeInput = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    }
                } label: {
                    Text("Dán")
                        .font(.caption.bold())
                        .foregroundColor(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                }
            }
            .padding(13)
            .background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.orange.opacity(0.45), lineWidth: 1))

            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                Task {
                    let ok = await quest.redeemGiftcode(rawCode: giftcodeInput, isLoggedIn: isLoggedIn)
                    if ok {
                        giftcodeInput = ""
                        if !isLoggedIn {
                            try? await Task.sleep(nanoseconds: 600_000_000)
                            dismiss()
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if quest.isRedeemingGiftcode { ProgressView().tint(.white) }
                    Image(systemName: "sparkles")
                    Text(quest.isRedeemingGiftcode ? "ĐANG XÁC THỰC GIFTCODE..." : "NHẬP GIFTCODE & NHẬN THƯỞNG")
                        .font(.system(size: 13.5, weight: .black, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(colors: [.orange, .pink], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .disabled(quest.isRedeemingGiftcode || giftcodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.orange.opacity(0.35), lineWidth: 1))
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
            Text("🛡️ Tối đa +1 giờ / lần • Tính điểm đua Top 1–2–3 Tuần nhận Giftcode qua Gmail")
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
                Text("Gửi link mời ở Bước 1 cho bạn bè tham gia Server Discord. Ngay khi có ít nhất 1 người mới vào Server (và ở lại Server), bấm \"Kiểm tra lượt mời\" để mở khóa nút nhận thưởng +1 giờ!")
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
