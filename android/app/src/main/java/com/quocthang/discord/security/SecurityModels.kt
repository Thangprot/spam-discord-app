package com.quocthang.discord.security

import com.google.gson.annotations.SerializedName

enum class FeatureScope(val raw: String, val labelVi: String) {
    TOKENS("tokens", "Quản Lý Token"),
    SPAM("spam", "Auto Spam"),
    VOICE("voice", "Treo Room & Cam"),
    MUSIC("music", "Xả Nhạc VIP"),
    LIVE_MIC("live_mic", "Mod Giọng & Mic"),
    FAKE_GAME("fake_game", "Fake Game RPC"),
    BOT_NUKE("bot_nuke", "Bot Nuke"),
    USER_NUKE("user_nuke", "User Nuke"),
    SUPPORT("support", "Hỗ Trợ & AI");

    companion object {
        fun fromRaw(raw: String): FeatureScope? = entries.firstOrNull { it.raw.equals(raw, ignoreCase = true) }
    }
}

data class RemoteAssetsDTO(
    val cdn_avatars: String? = null,
    val cdn_icons: String? = null,
    val cdn_app_icons: String? = null
)

data class RemoteRoutesDTO(
    val me: String? = null,
    val me_guilds: String? = null,
    val guild: String? = null,
    val guild_roles: String? = null,
    val guild_member: String? = null,
    val guild_members: String? = null,
    val guild_channels: String? = null,
    val channel: String? = null,
    val channel_messages: String? = null,
    val guild_ban: String? = null,
    val app_external_assets: String? = null
)

data class RemoteHeadersDTO(
    val auth: String? = null,
    val bot_prefix: String? = null,
    val content_type: String? = null,
    val json_mime: String? = null,
    val user_agent: String? = null,
    val super_props: String? = null,
    val locale_key: String? = null,
    val locale_val: String? = null,
    val tz_key: String? = null,
    val tz_val: String? = null,
    val debug_key: String? = null,
    val debug_val: String? = null,
    val accept_key: String? = null,
    val accept_val: String? = null,
    val accept_lang_key: String? = null,
    val accept_lang_val: String? = null,
    val sec_fetch_dest: String? = null,
    val sec_fetch_mode: String? = null,
    val sec_fetch_site: String? = null,
    val ctx_key: String? = null,
    val ctx_val: String? = null,
    val origin: String? = null,
    val referer: String? = null
)

data class RemoteVoiceDTO(
    val ws_scheme: String? = null,
    val ws_query: String? = null,
    val ip_lookup_url: String? = null,
    val aead_aes: String? = null,
    val aead_xchacha: String? = null,
    val gw_os: String? = null,
    val gw_browser: String? = null,
    val gw_device: String? = null,
    val gw_capabilities: Int? = null,
    val audio_codec: String? = null,
    val video_codec: String? = null,
    val audio_pt: Int? = null,
    val video_pt: Int? = null,
    val rtx_pt: Int? = null,
    val stream_rid: String? = null,
    val rpc_app_id: String? = null,
    val rpc_fallback_app_id: String? = null
)

data class RemoteAudioDspDTO(
    val opus_sample_rate: Int? = null,
    val opus_channels: Int? = null,
    val opus_bitrate: Int? = null,
    val frame_samples: Int? = null,
    val lookahead_samples: Int? = null,
    val limiter_ceiling: Float? = null,
    val mic_hp_hz: Float? = null,
    val music_hp_hz: Float? = null,
    val low_xo_hz: Float? = null,
    val high_xo_hz: Float? = null,
    val default_vocal_clarity: Float? = null,
    val max_volume_mult: Float? = null,
    val max_boost_mult: Float? = null,
    val max_mic_gain_mult: Float? = null,
    val default_mic_gain_db: Float? = null,
    val max_mic_gain_db: Float? = null,
    val default_boost_db: Float? = null,
    val max_boost_db: Float? = null,
    val mic_speech_norm_db: Float? = null,
    val robot_mod_hz1: Float? = null,
    val robot_mod_hz2: Float? = null,
    val robot_comb_samples: Int? = null,
    val echo_delay_l: Int? = null,
    val echo_delay_r: Int? = null
)

data class RemoteGamePresetDTO(
    val id: String = "",
    val name: String = "",
    val app_id: String? = null,
    val icon_hash: String? = null,
    val ext_icon: String? = null,
    val aliases: List<String>? = null,
    val details: String? = null,
    val state: String? = null,
    val symbol: String? = null,
    val c1: List<Double>? = null,
    val c2: List<Double>? = null
)

data class RemoteSupportEmojiPackDTO(
    val id: String = "",
    val title: String = "",
    val icon: String? = null,
    val emojis: List<String> = emptyList()
)

data class RemoteSupportUserRoutesDTO(
    val key_status: String? = null,
    val state: String? = null,
    val create_ticket: String? = null,
    val send_message: String? = null,
    val react_message: String? = null,
    val typing: String? = null,
    val upload_image: String? = null,
    val ai_chat: String? = null
)

data class RemoteSupportConfigDTO(
    val poll_active_ms: Int? = null,
    val poll_idle_ms: Int? = null,
    val typing_ttl_ms: Int? = null,
    val max_image_b64_len: Int? = null,
    val quick_reactions: List<String>? = null,
    val emoji_packs: List<RemoteSupportEmojiPackDTO>? = null,
    val user_routes: RemoteSupportUserRoutesDTO? = null,
    val ai_enabled: Boolean? = null,
    val ai_welcome: String? = null,
    val ai_quick_prompts: List<String>? = null
)

data class RemoteOtaManifestDTO(
    val enabled: Boolean? = null,
    val patch_revision: Int? = null,
    val native_build_number: Int? = null,
    val version_label: String? = null,
    val release_title: String? = null,
    val changelog: List<String>? = null,
    val force_update: Boolean? = null,
    val released_at: Double? = null,
    val announcement_banner: String? = null,
    val maintenance_features: List<String>? = null,
    val maintenance_message: String? = null,
    val min_spam_delay_ms: Int? = null,
    val check_route: String? = null,
    val apply_route: String? = null
)

data class RemoteUITabDTO(
    val index: Int = 0,
    val id: String = "",
    val title: String = "",
    val icon: String = "",
    val header_title: String? = null,
    val header_subtitle: String? = null,
    val locked_title: String? = null
)

data class RemoteUIBundleDTO(
    val bundle_version: Int? = null,
    val app_name: String? = null,
    val app_tagline: String? = null,
    val about_title: String? = null,
    val about_description: String? = null,
    val admin_section_title: String? = null,
    val admin_section_desc: String? = null,
    val admin_handle: String? = null,
    val support_title: String? = null,
    val support_subtitle: String? = null,
    val tabs: List<RemoteUITabDTO>? = null,
    val feature_labels: Map<String, String>? = null
)

data class RemoteConfigDTO(
    val api_base: String? = null,
    val gateway_url: String? = null,
    val cdn_avatars: String? = null,
    val cdn_icons: String? = null,
    val cdn_app_icons: String? = null,
    val user_agent_desktop: String? = null,
    val user_agent_mobile: String? = null,
    val user_agent_bot: String? = null,
    val super_properties_desktop: String? = null,
    val super_properties_mobile: String? = null,
    val origin: String? = null,
    val referer: String? = null,
    val everyone_allow: String? = null,
    val routes: RemoteRoutesDTO? = null,
    val headers: RemoteHeadersDTO? = null,
    val voice: RemoteVoiceDTO? = null,
    val audio_dsp: RemoteAudioDspDTO? = null,
    val game_presets: List<RemoteGamePresetDTO>? = null,
    val support: RemoteSupportConfigDTO? = null
)

data class ConfigResponse(
    val valid: Boolean? = null,
    @SerializedName("restricted_mode") val restrictedMode: Boolean? = null,
    @SerializedName("custom_die_message") val customDieMessage: String? = null,
    @SerializedName("created_at") val createdAt: Double? = null,
    @SerializedName("expires_at") val expiresAt: Double? = null,
    val assets: RemoteAssetsDTO? = null,
    val config: RemoteConfigDTO? = null,
    @SerializedName("session_token") val sessionToken: String? = null,
    @SerializedName("ephemeral_key") val ephemeralKey: String? = null,
    val error: String? = null,
    val cracked: Boolean? = null,
    val expired: Boolean? = null,
    @SerializedName("allowed_features") val allowedFeatures: List<String>? = null,
    @SerializedName("allowed_features_label") val allowedFeaturesLabel: String? = null,
    @SerializedName("key_locked") val keyLocked: Boolean? = null,
    @SerializedName("silent_kick") val silentKick: Boolean? = null,
    @SerializedName("ota_update") val otaUpdate: RemoteOtaManifestDTO? = null,
    @SerializedName("ui_bundle_route") val uiBundleRoute: String? = null,
    @SerializedName("decoy_key") val decoyKey: Boolean? = null,
    @SerializedName("decoy_notify_title") val decoyNotifyTitle: String? = null,
    @SerializedName("decoy_notify_body") val decoyNotifyBody: String? = null,
    @SerializedName("decoy_notify_count") val decoyNotifyCount: Int? = null
)

data class RemoteUIBundleResponseDTO(
    val valid: Boolean? = null,
    val ui_bundle: RemoteUIBundleDTO? = null,
    val allowed_features: List<String>? = null,
    val allowed_features_label: String? = null,
    val ota_update: RemoteOtaManifestDTO? = null,
    val error: String? = null,
    val cracked: Boolean? = null,
    val expired: Boolean? = null,
    val session_expired: Boolean? = null
)

data class FeatureAuthResponse(
    val valid: Boolean? = null,
    val feature: String? = null,
    @SerializedName("created_at") val createdAt: Double? = null,
    @SerializedName("expires_at") val expiresAt: Double? = null,
    @SerializedName("session_token") val sessionToken: String? = null,
    @SerializedName("ephemeral_key") val ephemeralKey: String? = null,
    @SerializedName("feature_token") val featureToken: String? = null,
    @SerializedName("feature_exp") val featureExp: Double? = null,
    val config: RemoteConfigDTO? = null,
    val error: String? = null,
    val cracked: Boolean? = null,
    val expired: Boolean? = null,
    @SerializedName("session_expired") val sessionExpired: Boolean? = null,
    @SerializedName("force_token_die") val forceTokenDie: Boolean? = null,
    @SerializedName("custom_die_message") val customDieMessage: String? = null,
    @SerializedName("allowed_features") val allowedFeatures: List<String>? = null,
    @SerializedName("feature_locked") val featureLocked: Boolean? = null,
    @SerializedName("key_locked") val keyLocked: Boolean? = null,
    @SerializedName("silent_kick") val silentKick: Boolean? = null,
    @SerializedName("silent_reject") val silentReject: Boolean? = null,
    val maintenance: Boolean? = null,
    val strikes: Int? = null,
    @SerializedName("max_strikes") val maxStrikes: Int? = null
)

data class RemoteOtaCheckResponseDTO(
    val valid: Boolean? = null,
    val ota_update: RemoteOtaManifestDTO? = null,
    val error: String? = null,
    val session_expired: Boolean? = null
)

data class RemoteOtaApplyResponseDTO(
    val valid: Boolean? = null,
    val applied_revision: Int? = null,
    val version_label: String? = null,
    val ota_update: RemoteOtaManifestDTO? = null,
    val ui_bundle: RemoteUIBundleDTO? = null,
    val game_presets: List<RemoteGamePresetDTO>? = null,
    val error: String? = null,
    val session_expired: Boolean? = null
)

data class InviteQuestStatusResponse(
    val valid: Boolean? = null,
    val enabled: Boolean? = null,
    val server_name: String? = null,
    val description: String? = null,
    val reward_hours_per_claim: Int? = null,
    val logged_in_mode: Boolean? = null,
    val invite_active: Boolean? = null,
    val invite_code: String? = null,
    val invite_url: String? = null,
    val invite_expires_at: Double? = null,
    val total_uses: Int? = null,
    val claimed_uses: Int? = null,
    val available_claims: Int? = null,
    val total_claimed_all_time: Int? = null,
    val daily_used: Int? = null,
    val daily_limit: Int? = null,
    val cooldown_left_sec: Int? = null,
    val needs_email_for_new_key: Boolean? = null,
    val has_issued_key: Boolean? = null,
    val issued_key_masked: String? = null,
    val email_masked: String? = null,
    val claim_ticket: String? = null,
    val claim_proof_key: String? = null,
    val warning: String? = null,
    val error: String? = null,
    val cracked: Boolean? = null
)

data class InviteQuestCreateResponse(
    val valid: Boolean? = null,
    val reused: Boolean? = null,
    val invite_code: String? = null,
    val invite_url: String? = null,
    val invite_expires_at: Double? = null,
    val server_name: String? = null,
    val error: String? = null,
    val cracked: Boolean? = null
)

data class InviteQuestClaimResponse(
    val valid: Boolean? = null,
    val mode: String? = null,
    val added_hours: Int? = null,
    val expires_at: Double? = null,
    val duration_ms: Double? = null,
    val key_masked: String? = null,
    val email_masked: String? = null,
    val remaining_claims: Int? = null,
    val message: String? = null,
    val error: String? = null,
    val cracked: Boolean? = null
)

data class WeeklyPrizeItemDTO(
    val rank: Int = 1,
    val label: String? = null,
    val duration_label: String? = null,
    val features_label: String? = null
)

data class WeeklyLeaderboardRowDTO(
    val rank: Int = 0,
    val display_name: String? = null,
    val valid_invites: Int? = null,
    val email_masked: String? = null,
    val is_me: Boolean? = null,
    val awarded: Boolean? = null
)

data class WeeklyLeaderboardResponse(
    val valid: Boolean? = null,
    val enabled: Boolean? = null,
    val week_key: String? = null,
    val week_label: String? = null,
    val week_end_ms: Double? = null,
    val min_invites_for_prize: Int? = null,
    val prizes: List<WeeklyPrizeItemDTO>? = null,
    val leaderboard: List<WeeklyLeaderboardRowDTO>? = null,
    val my_rank: Int? = null,
    val my_invites: Int? = null,
    val my_display_name: String? = null,
    val my_email_masked: String? = null,
    val has_prize_email: Boolean? = null,
    val profile_locked: Boolean? = null,
    val error: String? = null,
    val cracked: Boolean? = null
)

data class QuestSetProfileResponse(
    val valid: Boolean? = null,
    val profile_locked: Boolean? = null,
    val display_name: String? = null,
    val email_masked: String? = null,
    val message: String? = null,
    val error: String? = null
)

data class GiftcodeRedeemResponse(
    val valid: Boolean? = null,
    val mode: String? = null,
    val code: String? = null,
    val created_key: String? = null,
    val duration_label: String? = null,
    val expires_at: Double? = null,
    val allowed_features: List<String>? = null,
    val message: String? = null,
    val error: String? = null,
    val cracked: Boolean? = null
)
