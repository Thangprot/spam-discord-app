package com.quocthang.discord.discord

import android.util.Base64
import java.util.UUID

data class DiscordAccount(
    val id: String = UUID.randomUUID().toString(),
    val token: String,
    val userId: String = "",
    val username: String = "Discord User",
    val avatarHash: String? = null,
    val premiumType: Int = 0,
    val isValid: Boolean = true
) {
    val avatarUrl: String?
        get() {
            val base = com.quocthang.discord.security.RemoteFeatureVault.cdnAvatars
            return if (base.isNotEmpty() && userId.isNotEmpty() && !avatarHash.isNullOrEmpty()) {
                "$base/$userId/$avatarHash.png"
            } else null
        }

    companion object {
        fun sanitizeToken(raw: String): String {
            var s = raw
                .replace("\uFEFF", "")
                .replace("\u200B", "")
                .replace("\u200C", "")
                .replace("\u200D", "")
                .trim()
            while ((s.startsWith("\"") && s.endsWith("\"")) || (s.startsWith("'") && s.endsWith("'"))) {
                s = s.substring(1, s.length - 1).trim()
            }
            if (s.startsWith("authorization:", ignoreCase = true)) {
                s = s.substring("authorization:".length).trim()
            }
            if (s.startsWith("bearer ", ignoreCase = true)) {
                s = s.substring("bearer ".length).trim()
            }
            while ((s.startsWith("\"") && s.endsWith("\"")) || (s.startsWith("'") && s.endsWith("'"))) {
                s = s.substring(1, s.length - 1).trim()
            }
            return s.trim()
        }

        fun extractUserId(token: String): String? {
            val first = sanitizeToken(token).split(".").firstOrNull() ?: return null
            if (first.isEmpty()) return null
            return try {
                var b64 = first.replace('-', '+').replace('_', '/')
                while (b64.length % 4 != 0) b64 += "="
                val decoded = String(Base64.decode(b64, Base64.DEFAULT), Charsets.UTF_8)
                decoded.takeIf { it.isNotEmpty() && it.all(Char::isDigit) }
            } catch (_: Exception) {
                null
            }
        }
    }
}

data class GuildItem(
    val id: String,
    val name: String,
    val iconHash: String? = null
)

data class ChannelItem(
    val id: String,
    val guildId: String,
    val name: String,
    val type: Int // 0 = text, 2 = voice, 13 = stage
) {
    val isVoice: Boolean get() = type == 2 || type == 13
}

data class DetectedVoiceRoom(
    val guildId: String,
    val channelId: String,
    val channelName: String = "",
    val detectedAtMs: Long = System.currentTimeMillis()
)

enum class AudioSourceMode(val labelVi: String) {
    LIVE_MIC_ONLY("Mod Giọng Mic"),
    MUSIC_ONLY("Xả Nhạc VIP"),
    MUSIC_AND_MIC("Nhạc + Mic")
}

enum class VoiceChangerPreset(
    val labelVi: String,
    val shortLabel: String,
    val defaultPitchSemitones: Float
) {
    NORMAL("Giọng Gốc", "Gốc", 0f),
    DEEP("Giọng Trầm", "Trầm", -4.5f),
    SUPER_DEEP("Trầm Nặng (Boss)", "Boss", -7.5f),
    FEMALE("Giọng Nữ / Cao", "Nữ", 4.5f),
    CHIPMUNK("Chipmunk", "Sóc", 8.0f),
    ROBOT("Robot Máy Móc", "Robot", 0f),
    DEMON("Ác Quỷ (Demon)", "Demon", -5.5f),
    MEGAPHONE("Loa Phóng Thanh", "Loa", 0f),
    ECHO_KARAOKE("Vang Phòng Thu", "Studio", 0f),
    CAVERN_ROAR("Vang Hút (Hang Động)", "Hang Động", 0f)
}

enum class StereoEarMode(val labelVi: String) {
    CENTER("Ở Giữa"),
    LEFT("Tai Trái"),
    RIGHT("Tai Phải"),
    AUTO_8D("Đảo 8D")
}

enum class FakeCamSourceType(val labelVi: String) {
    OFF("Tắt Cam"),
    STATIC_IMAGE("Ảnh Tĩnh"),
    VIDEO_LOOP("Video MP4"),
    LIVE_CAMERA("Camera Thật")
}

data class VoiceStudioSettings(
    val sourceMode: AudioSourceMode = AudioSourceMode.LIVE_MIC_ONLY,
    val voicePreset: VoiceChangerPreset = VoiceChangerPreset.NORMAL,
    val pitchSemitones: Float = 0f,
    val micGainDb: Float = 18f,
    val musicBoostDb: Float = 12f,
    val reverbAmount: Float = 0.25f, // 0f..2.0f
    val bassBoost: Float = 0.2f,
    val vocalClarity: Float = 1.35f,
    val stereoMode: StereoEarMode = StereoEarMode.CENTER,
    val selfMute: Boolean = false,
    val selfDeaf: Boolean = false,
    val fakeCamType: FakeCamSourceType = FakeCamSourceType.OFF,
    val fakeCamMediaUri: String? = null,
    val fakeCamMediaName: String = "",
    val musicFileUri: String? = null,
    val musicFileName: String = "",
    val playLocalPreview: Boolean = false,
    val autoFollowDiscordVoice: Boolean = true
)
