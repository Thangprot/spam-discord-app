package com.quocthang.discord.support

import com.quocthang.discord.security.AppIntegrityAuditor
import com.quocthang.discord.security.FeatureScope
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.MachineID
import com.quocthang.discord.security.RemoteFeatureVault
import com.quocthang.discord.security.SecureAPIClient
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class SupportKeyInfoDTO(
    val found: Boolean? = null,
    val key: String? = null,
    val status_code: String? = null,
    val status_label: String? = null,
    val remaining_ms: Double? = null,
    val max_devices: Int? = null,
    val used_devices: Int? = null,
    val allowed_features_label: String? = null
)

data class SupportTicketDTO(
    val ticket_id: String = "",
    val subject: String? = null,
    val status: String = "waiting",
    val assigned_agent_name: String? = null
)

data class SupportMessageDTO(
    val msg_id: String = "",
    val sender_role: String = "",
    val sender_name: String? = null,
    val content: String? = null,
    val created_at: Double? = null
)

data class AiChatEntry(
    val id: String,
    val isUser: Boolean,
    val text: String
)

private data class UserSupportStateResp(
    val valid: Boolean? = null,
    val ticket: SupportTicketDTO? = null,
    val messages: List<SupportMessageDTO>? = null,
    val key_info: SupportKeyInfoDTO? = null,
    val error: String? = null
)

private data class UserSupportAiResp(
    val valid: Boolean? = null,
    val reply: String? = null,
    val key_info: SupportKeyInfoDTO? = null,
    val error: String? = null
)

data class SupportUiState(
    val keyInfo: SupportKeyInfoDTO? = null,
    val ticket: SupportTicketDTO? = null,
    val messages: List<SupportMessageDTO> = emptyList(),
    val aiMessages: List<AiChatEntry> = listOf(
        AiChatEntry("welcome", false, "Xin chào! Mình là Trợ Lý AI QT Studio (Gemini 3.5 Lite). Bạn cần hỗ trợ kiểm tra Key hay cách dùng Menu Nổi / Mod Giọng trên Discord?")
    ),
    val isSending: Boolean = false,
    val error: String? = null
)

object SupportChatManager {
    private val _state = MutableStateFlow(SupportUiState())
    val state: StateFlow<SupportUiState> = _state.asStateFlow()

    private suspend fun ensureSupportScope(): Boolean =
        LicenseManager.authorizeFeature(FeatureScope.SUPPORT)

    suspend fun refreshSupportState() {
        if (!ensureSupportScope()) return
        val key = LicenseManager.state.value.licenseKey
        val route = RemoteFeatureVault.supportConfig()?.user_routes?.state ?: "/support/user/state"
        try {
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = route,
                bodyMap = mapOf(
                    "license_key" to key,
                    "machine_id" to MachineID.get(),
                    "integrity" to AppIntegrityAuditor.collectReport().payload
                ),
                clazz = UserSupportStateResp::class.java,
                requireLayer4Proof = true
            )
            if (resp.valid == true) {
                _state.value = _state.value.copy(
                    keyInfo = resp.key_info ?: _state.value.keyInfo,
                    ticket = resp.ticket,
                    messages = resp.messages ?: emptyList(),
                    error = null
                )
            }
        } catch (e: Exception) {
            _state.value = _state.value.copy(error = e.message)
        }
    }

    suspend fun createOrSendStaffMessage(text: String) {
        val clean = text.trim()
        if (clean.isEmpty()) return
        if (!ensureSupportScope()) return
        val key = LicenseManager.state.value.licenseKey
        val routes = RemoteFeatureVault.supportConfig()?.user_routes
        val curTicket = _state.value.ticket
        _state.value = _state.value.copy(isSending = true, error = null)
        try {
            val isNew = curTicket == null || curTicket.status == "closed"
            val endpoint = if (isNew) (routes?.create_ticket ?: "/support/user/create") else (routes?.send_message ?: "/support/user/send")
            val body = mutableMapOf<String, Any>(
                "license_key" to key,
                "machine_id" to MachineID.get(),
                "content" to clean,
                "integrity" to AppIntegrityAuditor.collectReport().payload
            )
            if (isNew) {
                body["subject"] = "Hỗ trợ App Android"
                body["message"] = clean
            } else {
                body["ticket_id"] = curTicket!!.ticket_id
            }
            SecureAPIClient.sendEncryptedRequest(
                endpoint = endpoint,
                bodyMap = body,
                clazz = UserSupportStateResp::class.java,
                requireLayer4Proof = true
            )
            refreshSupportState()
        } catch (e: Exception) {
            _state.value = _state.value.copy(error = e.message)
        } finally {
            _state.value = _state.value.copy(isSending = false)
        }
    }

    suspend fun sendAiPrompt(prompt: String) {
        val clean = prompt.trim()
        if (clean.isEmpty()) return
        if (!ensureSupportScope()) return
        val key = LicenseManager.state.value.licenseKey
        val route = RemoteFeatureVault.supportConfig()?.user_routes?.ai_chat ?: "/support/user/ai-chat"

        val userEntry = AiChatEntry("u-${System.currentTimeMillis()}", true, clean)
        _state.value = _state.value.copy(
            aiMessages = _state.value.aiMessages + userEntry,
            isSending = true,
            error = null
        )
        try {
            val history = _state.value.aiMessages.takeLast(8).map {
                mapOf("role" to if (it.isUser) "user" else "model", "text" to it.text)
            }
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = route,
                bodyMap = mapOf(
                    "license_key" to key,
                    "machine_id" to MachineID.get(),
                    "message" to clean,
                    "history" to history,
                    "integrity" to AppIntegrityAuditor.collectReport().payload
                ),
                clazz = UserSupportAiResp::class.java,
                requireLayer4Proof = true
            )
            val replyText = resp.reply?.takeIf { it.isNotEmpty() } ?: resp.error ?: "AI tạm bận, thử lại sau ít giây."
            _state.value = _state.value.copy(
                keyInfo = resp.key_info ?: _state.value.keyInfo,
                aiMessages = _state.value.aiMessages + AiChatEntry("a-${System.currentTimeMillis()}", false, replyText)
            )
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                aiMessages = _state.value.aiMessages + AiChatEntry("e-${System.currentTimeMillis()}", false, "⚠️ Lỗi AI: ${e.message}")
            )
        } finally {
            _state.value = _state.value.copy(isSending = false)
        }
    }
}
