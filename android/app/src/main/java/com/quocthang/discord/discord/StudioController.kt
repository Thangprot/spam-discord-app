package com.quocthang.discord.discord

import android.content.Context
import android.net.Uri
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import com.quocthang.discord.audio.AudioFileDecoder
import com.quocthang.discord.audio.AudioStreamEngine
import com.quocthang.discord.audio.DecodedAudioTrack
import com.quocthang.discord.audio.FakeCamVideoEngine
import com.quocthang.discord.security.FeatureScope
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.PersistentStorage
import com.quocthang.discord.security.RemoteFeatureVault
import com.quocthang.discord.security.RemoteGamePresetDTO
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

data class StudioUiState(
    val accounts: List<DiscordAccount> = emptyList(),
    val primaryAccountId: String? = null,
    val selectedVoiceAccountIds: Set<String> = emptySet(),
    val usePrimaryAccountForVoice: Boolean = true,
    val guilds: List<GuildItem> = emptyList(),
    val channels: List<ChannelItem> = emptyList(),
    val selectedGuildId: String = "",
    val selectedChannelId: String = "",
    val manualChannelId: String = "",
    val detectedRoom: DetectedVoiceRoom? = null,
    val settings: VoiceStudioSettings = VoiceStudioSettings(),
    val isOverlayRunning: Boolean = false,
    val isDiscordForeground: Boolean = false,
    val isVoiceActive: Boolean = false,
    val isVoiceUdpReady: Boolean = false,
    val isFakeCamStreaming: Boolean = false,
    val activeGamePresetId: String? = null,
    val micLevel: Float = 0f,
    val logs: List<String> = emptyList()
) {
    val primaryAccount: DiscordAccount?
        get() = accounts.firstOrNull { it.id == primaryAccountId } ?: accounts.firstOrNull()

    val effectiveTargetGuildId: String
        get() = detectedRoom?.guildId?.takeIf { it.isNotEmpty() && settings.autoFollowDiscordVoice }
            ?: selectedGuildId

    val effectiveTargetChannelId: String
        get() = manualChannelId.trim().takeIf { it.isNotEmpty() }
            ?: detectedRoom?.channelId?.takeIf { it.isNotEmpty() && settings.autoFollowDiscordVoice }
            ?: selectedChannelId
}

/**
 * Shared singleton controller synced instantaneously between MainActivity and DiscordOverlayService.
 */
object StudioController {
    private const val PREF_ACCOUNTS = "QT_SavedDiscordAccounts_v1"
    private val gson = Gson()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val timeFmt = SimpleDateFormat("HH:mm:ss", Locale.getDefault())

    private val _state = MutableStateFlow(StudioUiState())
    val state: StateFlow<StudioUiState> = _state.asStateFlow()

    private var passiveWatcher: DiscordVoiceSession? = null
    private val activeVoiceSessions = mutableListOf<DiscordVoiceSession>()
    private var audioEngine: AudioStreamEngine? = null
    private var fakeCamEngine: FakeCamVideoEngine? = null
    @Volatile private var decodedTrack: DecodedAudioTrack? = null

    fun initAccounts() {
        val raw = PersistentStorage.readString(PREF_ACCOUNTS) ?: return
        try {
            val type = object : TypeToken<List<DiscordAccount>>() {}.type
            val list: List<DiscordAccount> = gson.fromJson(raw, type) ?: emptyList()
            _state.value = _state.value.copy(
                accounts = list,
                primaryAccountId = list.firstOrNull()?.id
            )
        } catch (_: Exception) {
        }
    }

    private fun persistAccounts(list: List<DiscordAccount>) {
        try {
            PersistentStorage.saveString(gson.toJson(list), PREF_ACCOUNTS)
        } catch (_: Exception) {
        }
    }

    fun addLog(msg: String) {
        val line = "${timeFmt.format(Date())} $msg"
        val cur = _state.value.logs
        val updated = (cur + line).takeLast(60)
        _state.value = _state.value.copy(logs = updated)
    }

    fun clearLogs() {
        _state.value = _state.value.copy(logs = emptyList())
    }

    fun setOverlayRunning(running: Boolean) {
        _state.value = _state.value.copy(isOverlayRunning = running)
    }

    fun setDiscordForeground(inDiscord: Boolean) {
        _state.value = _state.value.copy(isDiscordForeground = inDiscord)
    }

    suspend fun addAndVerifyToken(rawToken: String): Result<DiscordAccount> {
        val clean = DiscordAccount.sanitizeToken(rawToken)
        if (clean.isEmpty()) return Result.failure(IllegalArgumentException("Token trống"))
        val verifyRes = DiscordApiClient.verifyAccountResult(clean, FeatureScope.TOKENS)
        val verified = verifyRes.getOrElse { err ->
            return Result.failure(err)
        }

        val existing = _state.value.accounts.filterNot { it.token == clean || it.userId == verified.userId }
        val next = listOf(verified) + existing
        persistAccounts(next)
        _state.value = _state.value.copy(
            accounts = next,
            primaryAccountId = _state.value.primaryAccountId ?: verified.id
        )
        addLog("✅ Đã thêm tài khoản: ${verified.username}")
        // Giãn nhịp giữa bước kiểm tra Token, tải danh sách Server và mở kết nối Gateway để Discord không đánh dấu bất thường
        delay(1200L)
        refreshGuilds()
        scope.launch {
            delay(1800L)
            if (!_state.value.isVoiceActive) {
                ensurePassiveVoiceWatcher()
            }
        }
        return Result.success(verified)
    }

    fun removeAccount(id: String) {
        val removed = _state.value.accounts.firstOrNull { it.id == id }
        if (removed != null) {
            DiscordApiClient.evictTokenSession(removed.token)
        }
        val next = _state.value.accounts.filterNot { it.id == id }
        persistAccounts(next)
        _state.value = _state.value.copy(
            accounts = next,
            primaryAccountId = if (_state.value.primaryAccountId == id) next.firstOrNull()?.id else _state.value.primaryAccountId,
            selectedVoiceAccountIds = _state.value.selectedVoiceAccountIds - id
        )
    }

    fun setPrimaryAccount(id: String) {
        _state.value = _state.value.copy(primaryAccountId = id)
        restartPassiveVoiceWatcher()
        scope.launch { refreshGuilds() }
    }

    fun toggleVoiceAccountSelection(id: String) {
        val cur = _state.value.selectedVoiceAccountIds
        val next = if (cur.contains(id)) cur - id else cur + id
        _state.value = _state.value.copy(selectedVoiceAccountIds = next)
    }

    fun setUsePrimaryForVoice(usePrimary: Boolean) {
        _state.value = _state.value.copy(usePrimaryAccountForVoice = usePrimary)
    }

    fun updateSettings(transform: (VoiceStudioSettings) -> VoiceStudioSettings) {
        val next = transform(_state.value.settings)
        _state.value = _state.value.copy(settings = next)
        audioEngine?.updateSettings(next)
        synchronized(activeVoiceSessions) {
            for (s in activeVoiceSessions) {
                s.updateVoiceToggles(next.selfMute, next.selfDeaf, next.fakeCamType != FakeCamSourceType.OFF)
            }
        }
    }

    fun selectPreset(preset: VoiceChangerPreset) {
        updateSettings { it.copy(voicePreset = preset, pitchSemitones = preset.defaultPitchSemitones) }
        addLog("🎙️ Mod Giọng: ${preset.labelVi}")
    }

    fun setManualChannelId(cid: String) {
        _state.value = _state.value.copy(manualChannelId = cid)
    }

    fun handleSharedDiscordLink(text: String) {
        val regex = Regex("""channels/(\d+)/(\d+)""")
        val m = regex.find(text) ?: return
        val gid = m.groupValues[1]
        val cid = m.groupValues[2]
        _state.value = _state.value.copy(
            selectedGuildId = gid,
            selectedChannelId = cid,
            manualChannelId = cid,
            detectedRoom = DetectedVoiceRoom(gid, cid, "Kênh từ Link chia sẻ")
        )
        addLog("🔗 Đã nhận phòng từ link Discord: Guild=$gid • Channel=$cid")
    }

    suspend fun refreshGuilds() {
        val acc = _state.value.primaryAccount ?: return
        val list = DiscordApiClient.fetchGuilds(acc.token, FeatureScope.TOKENS)
        _state.value = _state.value.copy(guilds = list)
        if (_state.value.selectedGuildId.isEmpty() && list.isNotEmpty()) {
            selectGuild(list.first().id)
        }
    }

    suspend fun selectGuild(guildId: String) {
        val acc = _state.value.primaryAccount ?: return
        _state.value = _state.value.copy(selectedGuildId = guildId, channels = emptyList())
        val chs = DiscordApiClient.fetchChannels(acc.token, guildId, FeatureScope.VOICE)
        val voiceChs = chs.filter { it.isVoice }
        _state.value = _state.value.copy(
            channels = voiceChs,
            selectedChannelId = voiceChs.firstOrNull()?.id ?: ""
        )
    }

    fun selectChannel(channelId: String) {
        _state.value = _state.value.copy(selectedChannelId = channelId, manualChannelId = "")
    }

    fun loadMusicFromUri(context: Context, uri: Uri, displayName: String) {
        addLog("🎵 Đang giải mã nhạc: $displayName...")
        scope.launch {
            val track = AudioFileDecoder.decodeUriTo48kStereo(context, uri, displayName)
            if (track != null) {
                decodedTrack = track
                audioEngine?.setTrack(track)
                updateSettings { it.copy(musicFileUri = uri.toString(), musicFileName = displayName) }
                addLog("✅ Đã nạp nhạc: $displayName (${track.durationSec.toInt()}s)")
            } else {
                addLog("❌ Không giải mã được file âm thanh: $displayName")
            }
        }
    }

    fun setFakeCamMedia(uri: Uri, displayName: String, type: FakeCamSourceType) {
        updateSettings {
            it.copy(
                fakeCamType = type,
                fakeCamMediaUri = uri.toString(),
                fakeCamMediaName = displayName
            )
        }
        addLog("📷 Đã chọn nguồn Cam (${type.labelVi}): $displayName")
    }

    /**
     * Passive Gateway listener on the user's primary Discord account.
     * Automatically detects whenever the user joins a Voice Room in the official Play Store Discord app!
     */
    fun ensurePassiveVoiceWatcher() {
        val acc = _state.value.primaryAccount ?: return
        if (passiveWatcher != null && passiveWatcher?.account?.id == acc.id) return
        restartPassiveVoiceWatcher()
    }

    fun restartPassiveVoiceWatcher() {
        passiveWatcher?.disconnectAll()
        passiveWatcher = null
        val acc = _state.value.primaryAccount ?: return
        if (!LicenseManager.state.value.isActivated) return

        val watcher = DiscordVoiceSession(
            account = acc,
            scope = FeatureScope.VOICE,
            onLog = { addLog(it) },
            onDetectedOwnVoiceRoom = { room ->
                _state.value = _state.value.copy(detectedRoom = room)
                if (room != null) {
                    addLog("🎯 Tự phát hiện bạn vừa vào phòng Voice: ${room.channelName.ifEmpty { room.channelId }}")
                }
            }
        )
        passiveWatcher = watcher
        watcher.startPassiveWatcher()
    }

    fun startVoiceStudio(context: Context) {
        scope.launch {
            val cur = _state.value
            val cfg = cur.settings
            val needMic = cfg.sourceMode == AudioSourceMode.LIVE_MIC_ONLY || cfg.sourceMode == AudioSourceMode.MUSIC_AND_MIC
            val needMusic = cfg.sourceMode == AudioSourceMode.MUSIC_ONLY || cfg.sourceMode == AudioSourceMode.MUSIC_AND_MIC
            val needCam = cfg.fakeCamType != FakeCamSourceType.OFF
            val primaryScope = when {
                needCam -> FeatureScope.VOICE
                needMusic -> FeatureScope.MUSIC
                else -> FeatureScope.LIVE_MIC
            }

            if (!LicenseManager.authorizeFeature(primaryScope)) {
                addLog("❌ Key chưa mở quyền ${primaryScope.labelVi}")
                return@launch
            }
            if (needMic && primaryScope != FeatureScope.LIVE_MIC && !LicenseManager.authorizeFeature(FeatureScope.LIVE_MIC)) {
                addLog("❌ Key chưa mở quyền Mod Giọng & Mic")
                return@launch
            }

            val accountsToRun: List<DiscordAccount> = if (cur.usePrimaryAccountForVoice) {
                listOfNotNull(cur.primaryAccount)
            } else {
                val chosen = cur.accounts.filter { cur.selectedVoiceAccountIds.contains(it.id) }
                chosen.ifEmpty { listOfNotNull(cur.primaryAccount) }
            }
            if (accountsToRun.isEmpty()) {
                addLog("❌ Chưa có tài khoản Discord nào. Hãy đăng nhập hoặc thêm Token!")
                return@launch
            }

            var channelId = cur.effectiveTargetChannelId
            var guildId = cur.effectiveTargetGuildId
            if (channelId.isEmpty()) {
                addLog("❌ Chưa chọn phòng Voice (hãy vào 1 phòng trong Discord hoặc chọn kênh bên dưới)")
                return@launch
            }
            if (guildId.isEmpty()) {
                val (resolvedGid, _) = DiscordApiClient.fetchChannelInfo(accountsToRun.first().token, channelId, primaryScope)
                guildId = resolvedGid ?: ""
            }
            if (guildId.isEmpty()) {
                addLog("❌ Không tìm thấy Server cho phòng $channelId")
                return@launch
            }

            stopVoiceStudio(keepLogs = true, resumePassiveWatcher = false)
            // Tạm ngắt passiveWatcher nếu tài khoản chính cũng tham gia phiên Voice Studio để KHÔNG mở 2 kết nối Gateway trùng nhau trên cùng 1 Token!
            val primaryId = cur.primaryAccount?.id
            if (primaryId != null && accountsToRun.any { it.id == primaryId }) {
                passiveWatcher?.disconnectAll()
                passiveWatcher = null
            }

            _state.value = _state.value.copy(isVoiceActive = true)
            addLog("🚀 Kết nối ${accountsToRun.size} acc vào phòng [$channelId] (${cfg.sourceMode.labelVi} • ${cfg.voicePreset.labelVi})...")

            val created = mutableListOf<DiscordVoiceSession>()
            for ((idx, acc) in accountsToRun.withIndex()) {
                val isPrimaryAcc = (acc.id == primaryId)
                val sess = DiscordVoiceSession(
                    account = acc,
                    scope = primaryScope,
                    onLog = { addLog(it) },
                    onStatusChange = { _, udpReady, videoReady ->
                        val anyUdp = synchronized(activeVoiceSessions) { activeVoiceSessions.any { it.isVoiceReady } }
                        val anyVid = synchronized(activeVoiceSessions) { activeVoiceSessions.any { it.isWebRtcVideoReady } }
                        _state.value = _state.value.copy(
                            isVoiceUdpReady = anyUdp || udpReady,
                            isFakeCamStreaming = anyVid || videoReady
                        )
                    },
                    onDetectedOwnVoiceRoom = { room ->
                        if (isPrimaryAcc) {
                            _state.value = _state.value.copy(detectedRoom = room)
                        }
                    },
                    onRequestVideoKeyFrame = {
                        fakeCamEngine?.requestKeyFrame()
                    }
                )
                sess.setSpeaking(true)
                sess.joinVoiceChannel(
                    guildId = guildId,
                    channelId = channelId,
                    mute = cfg.selfMute,
                    deaf = cfg.selfDeaf,
                    video = needCam,
                    enableVideoTransport = needCam
                )
                created.add(sess)
                if (idx + 1 < accountsToRun.size) {
                    delay(450L)
                }
            }
            synchronized(activeVoiceSessions) {
                activeVoiceSessions.clear()
                activeVoiceSessions.addAll(created)
            }

            // Start 48kHz DSP + 256kbps Opus Audio Engine
            val ae = AudioStreamEngine(
                onOpusFrame = { opus ->
                    synchronized(activeVoiceSessions) {
                        for (s in activeVoiceSessions) s.sendOpusFrame(opus)
                    }
                },
                onLevelUpdate = { lvl ->
                    _state.value = _state.value.copy(micLevel = lvl)
                }
            )
            ae.updateSettings(cfg)
            ae.setTrack(decodedTrack)
            audioEngine = ae
            ae.start()

            // Start Fake Cam H.264 encoder if enabled
            if (needCam) {
                val cam = FakeCamVideoEngine(
                    context = context.applicationContext,
                    onH264Frame = { annexB, ftMs ->
                        synchronized(activeVoiceSessions) {
                            for (s in activeVoiceSessions) s.sendVideoH264Frame(annexB, ftMs)
                        }
                    },
                    onLog = { addLog(it) }
                )
                fakeCamEngine = cam
                cam.start(cfg.fakeCamType, cfg.fakeCamMediaUri)
            }
        }
    }

    fun stopVoiceStudio(keepLogs: Boolean = false, resumePassiveWatcher: Boolean = true) {
        audioEngine?.stop()
        audioEngine = null
        fakeCamEngine?.stop()
        fakeCamEngine = null
        synchronized(activeVoiceSessions) {
            for (s in activeVoiceSessions) s.disconnectAll()
            activeVoiceSessions.clear()
        }
        _state.value = _state.value.copy(
            isVoiceActive = false,
            isVoiceUdpReady = false,
            isFakeCamStreaming = false,
            micLevel = 0f
        )
        if (!keepLogs) addLog("⏹ Đã ngắt Voice Studio.")
        if (resumePassiveWatcher && _state.value.primaryAccount != null) {
            scope.launch {
                delay(1200L)
                if (!_state.value.isVoiceActive) {
                    ensurePassiveVoiceWatcher()
                }
            }
        }
    }

    fun applyFakeGamePreset(preset: RemoteGamePresetDTO?) {
        scope.launch {
            if (preset == null) {
                passiveWatcher?.setCustomGameActivity(null)
                synchronized(activeVoiceSessions) { activeVoiceSessions.forEach { it.setCustomGameActivity(null) } }
                _state.value = _state.value.copy(activeGamePresetId = null)
                addLog("🎮 Đã tắt trạng thái Fake Game.")
                return@launch
            }
            if (!LicenseManager.authorizeFeature(FeatureScope.FAKE_GAME)) {
                addLog("❌ Key chưa mở quyền Fake Game RPC")
                return@launch
            }
            val acc = _state.value.primaryAccount ?: return@launch
            val vCfg = RemoteFeatureVault.voiceConfig(FeatureScope.FAKE_GAME)
            val appId = preset.app_id?.takeIf { it.isNotEmpty() }
                ?: vCfg?.rpc_app_id?.takeIf { it.isNotEmpty() }
                ?: vCfg?.rpc_fallback_app_id
                ?: ""
            val largeImage = when {
                !preset.icon_hash.isNullOrEmpty() -> preset.icon_hash
                !preset.ext_icon.isNullOrEmpty() -> DiscordApiClient.resolveExternalAsset(acc.token, appId, preset.ext_icon, FeatureScope.FAKE_GAME)
                else -> null
            }

            val act = JSONObject()
                .put("name", preset.name)
                .put("type", 0)
                .put("application_id", appId)
                .put("timestamps", JSONObject().put("start", System.currentTimeMillis()))
            preset.details?.takeIf { it.isNotEmpty() }?.let { act.put("details", it) }
            preset.state?.takeIf { it.isNotEmpty() }?.let { act.put("state", it) }
            if (!largeImage.isNullOrEmpty()) {
                act.put("assets", JSONObject().put("large_image", largeImage).put("large_text", preset.name))
            }

            ensurePassiveVoiceWatcher()
            passiveWatcher?.setCustomGameActivity(act)
            synchronized(activeVoiceSessions) { activeVoiceSessions.forEach { it.setCustomGameActivity(act) } }
            _state.value = _state.value.copy(activeGamePresetId = preset.id)
            addLog("🎮 Đang hiển thị chơi: ${preset.name}")
        }
    }
}
