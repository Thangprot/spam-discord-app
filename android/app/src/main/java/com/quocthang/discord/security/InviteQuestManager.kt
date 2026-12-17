package com.quocthang.discord.security

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class InviteQuestUiState(
    val isLoading: Boolean = false,
    val isCreatingInvite: Boolean = false,
    val isClaiming: Boolean = false,
    val isLoadingLeaderboard: Boolean = false,
    val isSavingProfile: Boolean = false,
    val isRedeemingGiftcode: Boolean = false,
    val enabled: Boolean = false,
    val serverName: String = "Discord Server",
    val description: String = "Mời bạn bè vào Server Discord để nhận +1 giờ dùng App cho mỗi người.",
    val inviteActive: Boolean = false,
    val inviteCode: String = "",
    val inviteUrl: String = "",
    val totalUses: Int = 0,
    val claimedUses: Int = 0,
    val availableClaims: Int = 0,
    val dailyUsed: Int = 0,
    val dailyLimit: Int = 12,
    val cooldownLeftSec: Int = 0,
    val needsEmailForNewKey: Boolean = true,
    val hasIssuedKey: Boolean = false,
    val issuedKeyMasked: String = "",
    val emailMasked: String = "",
    val weeklyEnabled: Boolean = true,
    val weekLabel: String = "",
    val minInvitesForPrize: Int = 1,
    val weeklyPrizes: List<WeeklyPrizeItemDTO> = emptyList(),
    val leaderboardRows: List<WeeklyLeaderboardRowDTO> = emptyList(),
    val myRank: Int? = null,
    val myWeeklyInvites: Int = 0,
    val myDisplayName: String = "",
    val myEmailMasked: String = "",
    val hasPrizeEmail: Boolean = false,
    val profileLocked: Boolean = false,
    val warningMessage: String? = null,
    val errorMessage: String? = null,
    val successMessage: String? = null
)

object InviteQuestManager {
    private val _state = MutableStateFlow(InviteQuestUiState())
    val state: StateFlow<InviteQuestUiState> = _state.asStateFlow()

    @Volatile private var claimTicket: String? = null
    @Volatile private var claimProofKey: String? = null

    suspend fun refreshStatus(isLoggedIn: Boolean) {
        _state.value = _state.value.copy(isLoading = true, errorMessage = null)
        try {
            val report = AppIntegrityAuditor.collectReport()
            val body = LinkedHashMap<String, Any>()
            body["machine_id"] = MachineID.get()
            body["integrity"] = report.payload
            val licKey = LicenseManager.state.value.licenseKey
            val useLayer4 = isLoggedIn && licKey.isNotEmpty()
            if (useLayer4) body["license_key"] = licKey

            val res = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/quest/status",
                bodyMap = body,
                clazz = InviteQuestStatusResponse::class.java,
                requireLayer4Proof = useLayer4
            )
            if (res.valid == false) {
                _state.value = _state.value.copy(
                    isLoading = false,
                    errorMessage = res.error ?: "Không thể tải trạng thái nhiệm vụ."
                )
                return
            }
            val enabled = (res.enabled == true)
            claimTicket = res.claim_ticket
            claimProofKey = res.claim_proof_key
            _state.value = _state.value.copy(
                isLoading = false,
                enabled = enabled,
                serverName = res.server_name?.takeIf { it.isNotEmpty() } ?: "Discord Server",
                description = res.description?.takeIf { it.isNotEmpty() } ?: _state.value.description,
                inviteActive = res.invite_active == true,
                inviteCode = res.invite_code ?: "",
                inviteUrl = res.invite_url ?: "",
                totalUses = res.total_uses ?: 0,
                claimedUses = res.claimed_uses ?: 0,
                availableClaims = res.available_claims ?: 0,
                dailyUsed = res.daily_used ?: 0,
                dailyLimit = res.daily_limit ?: 12,
                cooldownLeftSec = res.cooldown_left_sec ?: 0,
                needsEmailForNewKey = res.needs_email_for_new_key == true,
                hasIssuedKey = res.has_issued_key == true,
                issuedKeyMasked = res.issued_key_masked ?: "",
                emailMasked = res.email_masked ?: "",
                warningMessage = res.warning,
                errorMessage = if (!enabled) (res.error ?: "Chức năng Nhiệm Vụ hiện đang tạm tắt.") else null
            )
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                isLoading = false,
                errorMessage = e.message ?: "Lỗi kết nối máy chủ."
            )
        }
    }

    suspend fun createInviteLink(isLoggedIn: Boolean): String? {
        _state.value = _state.value.copy(isCreatingInvite = true, errorMessage = null, successMessage = null)
        return try {
            val report = AppIntegrityAuditor.collectReport()
            val body = LinkedHashMap<String, Any>()
            body["machine_id"] = MachineID.get()
            body["integrity"] = report.payload
            val licKey = LicenseManager.state.value.licenseKey
            val useLayer4 = isLoggedIn && licKey.isNotEmpty()
            if (useLayer4) body["license_key"] = licKey

            val res = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/quest/create-invite",
                bodyMap = body,
                clazz = InviteQuestCreateResponse::class.java,
                requireLayer4Proof = useLayer4
            )
            if (res.valid == true && !res.invite_url.isNullOrEmpty()) {
                _state.value = _state.value.copy(
                    isCreatingInvite = false,
                    inviteActive = true,
                    inviteCode = res.invite_code ?: "",
                    inviteUrl = res.invite_url,
                    successMessage = if (res.reused == true) "✅ Đã tải lại link mời đang hoạt động!" else "✅ Đã tạo link mời Discord thành công!"
                )
                refreshStatus(isLoggedIn)
                res.invite_url
            } else {
                _state.value = _state.value.copy(
                    isCreatingInvite = false,
                    errorMessage = res.error ?: "Không tạo được link mời Discord."
                )
                null
            }
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                isCreatingInvite = false,
                errorMessage = e.message ?: "Lỗi tạo link mời."
            )
            null
        }
    }

    suspend fun claimOneHourReward(isLoggedIn: Boolean, gmailInput: String) {
        _state.value = _state.value.copy(isClaiming = true, errorMessage = null, successMessage = null)
        try {
            if (claimTicket.isNullOrEmpty() || claimProofKey.isNullOrEmpty() || _state.value.inviteCode.isEmpty()) {
                refreshStatus(isLoggedIn)
            }
            val ticket = claimTicket
            val proofKey = claimProofKey
            val codeForProof = _state.value.inviteCode
            if (ticket.isNullOrEmpty() || proofKey.isNullOrEmpty() || codeForProof.isEmpty()) {
                val wait = _state.value.cooldownLeftSec
                _state.value = _state.value.copy(
                    isClaiming = false,
                    errorMessage = if (wait > 0) "Vui lòng chờ $wait giây rồi bấm Kiểm tra lại." else "Chưa có lượt mời mới hợp lệ để nhận +1 giờ."
                )
                return
            }

            val cleanGmail = gmailInput.trim().lowercase()
            if (!isLoggedIn && _state.value.needsEmailForNewKey) {
                if (!cleanGmail.endsWith("@gmail.com") && !cleanGmail.endsWith("@googlemail.com")) {
                    _state.value = _state.value.copy(
                        isClaiming = false,
                        errorMessage = "Vui lòng nhập địa chỉ Gmail hợp lệ (@gmail.com) để nhận Key!"
                    )
                    return
                }
            }

            val report = AppIntegrityAuditor.collectReport()
            val mid = MachineID.get()
            val body = LinkedHashMap<String, Any>()
            body["machine_id"] = mid
            body["claim_ticket"] = ticket
            body["integrity"] = report.payload
            if (!isLoggedIn && _state.value.needsEmailForNewKey) {
                body["email"] = cleanGmail
            }
            val licKey = LicenseManager.state.value.licenseKey
            val useLayer4 = isLoggedIn && licKey.isNotEmpty()
            if (useLayer4) body["license_key"] = licKey

            val res = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/quest/claim",
                bodyMap = body,
                clazz = InviteQuestClaimResponse::class.java,
                requireLayer4Proof = useLayer4,
                extraHeadersBuilder = { nonce, ts ->
                    val proof = CryptoHelpers.hmacHex("/quest/claim:$nonce:$ts:$mid:$codeForProof", proofKey)
                    mapOf("X-QT-Quest-Proof" to proof)
                }
            )
            claimTicket = null
            claimProofKey = null

            if (res.valid == true) {
                _state.value = _state.value.copy(
                    isClaiming = false,
                    successMessage = res.message ?: "🎉 Nhận thưởng +1 giờ thành công!"
                )
                if (useLayer4) {
                    LicenseManager.activateKey(licKey, isAutoRestore = true)
                }
                refreshStatus(isLoggedIn)
                refreshLeaderboard()
            } else {
                _state.value = _state.value.copy(
                    isClaiming = false,
                    errorMessage = res.error ?: "Nhận thưởng thất bại."
                )
                refreshStatus(isLoggedIn)
            }
        } catch (e: Exception) {
            claimTicket = null
            claimProofKey = null
            _state.value = _state.value.copy(
                isClaiming = false,
                errorMessage = e.message ?: "Lỗi nhận thưởng."
            )
        }
    }

    fun clearBanners() {
        _state.value = _state.value.copy(errorMessage = null, successMessage = null)
    }

    suspend fun refreshLeaderboard() {
        _state.value = _state.value.copy(isLoadingLeaderboard = true)
        try {
            val report = AppIntegrityAuditor.collectReport()
            val body = LinkedHashMap<String, Any>()
            body["machine_id"] = MachineID.get()
            body["integrity"] = report.payload

            val res = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/quest/leaderboard",
                bodyMap = body,
                clazz = WeeklyLeaderboardResponse::class.java,
                requireLayer4Proof = false
            )
            if (res.valid == true) {
                _state.value = _state.value.copy(
                    isLoadingLeaderboard = false,
                    weeklyEnabled = res.enabled ?: true,
                    weekLabel = res.week_label ?: "",
                    minInvitesForPrize = res.min_invites_for_prize ?: 1,
                    weeklyPrizes = res.prizes ?: emptyList(),
                    leaderboardRows = res.leaderboard ?: emptyList(),
                    myRank = res.my_rank,
                    myWeeklyInvites = res.my_invites ?: 0,
                    myDisplayName = res.my_display_name ?: _state.value.myDisplayName,
                    myEmailMasked = res.my_email_masked ?: "",
                    hasPrizeEmail = res.has_prize_email == true,
                    profileLocked = res.profile_locked == true
                )
            } else {
                _state.value = _state.value.copy(
                    isLoadingLeaderboard = false,
                    errorMessage = res.error ?: "Không tải được bảng xếp hạng tuần."
                )
            }
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                isLoadingLeaderboard = false,
                errorMessage = e.message ?: "Lỗi kết nối bảng xếp hạng tuần."
            )
        }
    }

    suspend fun saveWeeklyProfile(displayName: String, gmailInput: String): Boolean {
        val cur = _state.value
        if (cur.profileLocked) {
            _state.value = cur.copy(
                errorMessage = "Tên hiển thị và Gmail nhận giải chỉ được đặt duy nhất 1 lần và không thể đổi lại!"
            )
            return false
        }
        val cleanName = displayName.trim()
        val cleanEmail = gmailInput.trim().lowercase()
        if (cleanName.length < 2) {
            _state.value = cur.copy(errorMessage = "Vui lòng nhập Tên hiển thị (tối thiểu 2 ký tự)!")
            return false
        }
        if (!cur.hasPrizeEmail) {
            if (!cleanEmail.endsWith("@gmail.com") && !cleanEmail.endsWith("@googlemail.com")) {
                _state.value = cur.copy(
                    errorMessage = "Vui lòng nhập đầy đủ địa chỉ Gmail (@gmail.com) để khóa hồ sơ nhận giải Top!"
                )
                return false
            }
        }

        _state.value = _state.value.copy(isSavingProfile = true, errorMessage = null, successMessage = null)
        return try {
            val report = AppIntegrityAuditor.collectReport()
            val body = LinkedHashMap<String, Any>()
            body["machine_id"] = MachineID.get()
            body["integrity"] = report.payload
            body["display_name"] = cleanName
            if (!cur.hasPrizeEmail) body["email"] = cleanEmail

            val res = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/quest/set-profile",
                bodyMap = body,
                clazz = QuestSetProfileResponse::class.java,
                requireLayer4Proof = false
            )
            if (res.valid == true) {
                val masked = res.email_masked ?: _state.value.myEmailMasked
                _state.value = _state.value.copy(
                    isSavingProfile = false,
                    profileLocked = true,
                    myDisplayName = res.display_name ?: cleanName,
                    myEmailMasked = masked,
                    hasPrizeEmail = masked.isNotEmpty(),
                    successMessage = res.message ?: "✅ Đã khóa cố định Tên & Gmail nhận giải Top Tuần!"
                )
                refreshLeaderboard()
                true
            } else {
                _state.value = _state.value.copy(
                    isSavingProfile = false,
                    profileLocked = if (res.profile_locked == true) true else _state.value.profileLocked,
                    errorMessage = res.error ?: "Không lưu được hồ sơ Top Tuần."
                )
                false
            }
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                isSavingProfile = false,
                errorMessage = e.message ?: "Lỗi lưu hồ sơ Top Tuần."
            )
            false
        }
    }

    /** Trả về true nếu Guest đổi Giftcode thành công và đã tự động kích hoạt App luôn (nên đóng Dialog). */
    suspend fun redeemGiftcode(rawCode: String, isLoggedIn: Boolean): Boolean {
        val code = rawCode.trim().uppercase()
        if (code.length < 4) {
            _state.value = _state.value.copy(errorMessage = "Vui lòng nhập mã Giftcode hợp lệ.")
            return false
        }
        _state.value = _state.value.copy(isRedeemingGiftcode = true, errorMessage = null, successMessage = null)
        return try {
            val report = AppIntegrityAuditor.collectReport()
            val body = LinkedHashMap<String, Any>()
            body["machine_id"] = MachineID.get()
            body["code"] = code
            body["integrity"] = report.payload

            val licKey = LicenseManager.state.value.licenseKey
            val useLayer4 = isLoggedIn && licKey.isNotEmpty()
            if (useLayer4) body["license_key"] = licKey

            val res = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/giftcode/redeem",
                bodyMap = body,
                clazz = GiftcodeRedeemResponse::class.java,
                requireLayer4Proof = useLayer4
            )
            if (res.valid == true) {
                val newKey = res.created_key
                if (res.mode == "created_key" && !newKey.isNullOrEmpty()) {
                    _state.value = _state.value.copy(
                        isRedeemingGiftcode = false,
                        successMessage = res.message ?: "🎉 Đổi Giftcode thành công! Đang tự động kích hoạt App..."
                    )
                    LicenseManager.activateKey(newKey, isAutoRestore = false)
                    true
                } else {
                    _state.value = _state.value.copy(
                        isRedeemingGiftcode = false,
                        successMessage = res.message ?: "🎉 Đổi Giftcode thành công! Đã cộng thời gian vào Key hiện tại."
                    )
                    if (useLayer4) {
                        LicenseManager.activateKey(licKey, isAutoRestore = true)
                    }
                    false
                }
            } else {
                _state.value = _state.value.copy(
                    isRedeemingGiftcode = false,
                    errorMessage = res.error ?: "Mã Giftcode không hợp lệ hoặc đã hết lượt."
                )
                false
            }
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                isRedeemingGiftcode = false,
                errorMessage = e.message ?: "Lỗi đổi Giftcode."
            )
            false
        }
    }
}
