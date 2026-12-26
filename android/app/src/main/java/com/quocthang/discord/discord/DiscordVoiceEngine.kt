package com.quocthang.discord.discord

import com.quocthang.discord.nativebridge.DaveE2EESession
import com.quocthang.discord.nativebridge.DaveNative
import com.quocthang.discord.nativebridge.DiscordWebRtcClient
import com.quocthang.discord.security.FeatureScope
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.RemoteFeatureVault
import com.quocthang.discord.security.SecurityGuard
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONArray
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.locks.ReentrantLock
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.concurrent.withLock
import kotlin.random.Random

/**
 * Full Discord Gateway + Voice Gateway v8 + DAVE E2EE + UDP/WebRTC session for Android.
 * Also passively detects when the user joins any voice channel inside the official Discord Play Store app!
 */
class DiscordVoiceSession(
    val account: DiscordAccount,
    val scope: FeatureScope = FeatureScope.VOICE,
    private val onLog: (String) -> Unit,
    private val onStatusChange: (connected: Boolean, udpReady: Boolean, videoReady: Boolean) -> Unit = { _, _, _ -> },
    private val onDetectedOwnVoiceRoom: (DetectedVoiceRoom?) -> Unit = {},
    private val onRequestVideoKeyFrame: () -> Unit = {}
) {
    private val coroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val wsClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.SECONDS) // Persistent WebSockets
        .pingInterval(25, TimeUnit.SECONDS)
        .build()

    @Volatile private var mainWs: WebSocket? = null
    @Volatile private var voiceWs: WebSocket? = null
    @Volatile private var mainHbJob: Job? = null
    @Volatile private var voiceHbJob: Job? = null
    @Volatile private var udpKeepAliveJob: Job? = null
    @Volatile private var webrtcMonitorJob: Job? = null

    @Volatile private var isStopped = false
    @Volatile private var gatewaySeq: Int? = null
    @Volatile private var gatewaySessionId: String? = null
    @Volatile private var voiceSeq: Int = -1
    @Volatile private var userId: String = account.userId.ifEmpty { DiscordAccount.extractUserId(account.token) ?: "" }

    @Volatile private var targetGuildId: String? = null
    @Volatile private var targetChannelId: String? = null
    @Volatile private var selfMute: Boolean = false
    @Volatile private var selfDeaf: Boolean = false
    @Volatile private var selfVideo: Boolean = false
    @Volatile private var enableWebRtcVideo: Boolean = false
    @Volatile private var watchOnlyMode: Boolean = false
    @Volatile private var lastDetectedChannelId: String? = null

    @Volatile private var voiceSessionId: String? = null
    @Volatile private var voiceToken: String? = null
    @Volatile private var voiceEndpoint: String? = null
    @Volatile private var activeVoiceToken: String? = null
    @Volatile private var activeVoiceSessionId: String? = null

    @Volatile private var ssrc: Int = 0
    @Volatile private var videoSsrc: Int = 0
    @Volatile private var rtxSsrc: Int = 0
    @Volatile private var secretKey: ByteArray? = null
    @Volatile private var encryptionMode: String = ""
    @Volatile private var useXChaCha20: Boolean = false
    @Volatile private var customActivityJson: JSONObject? = null

    @Volatile var isGatewayConnected: Boolean = false
        private set
    @Volatile var isVoiceReady: Boolean = false
        private set
    @Volatile var isWebRtcVideoReady: Boolean = false
        private set

    private val isSpeaking = AtomicBoolean(false)
    private val hasSentVoiceIdentify = AtomicBoolean(false)
    private val hasSentSelectProtocol = AtomicBoolean(false)

    private var daveSession: DaveE2EESession? = null
    private var pendingExternalSender: ByteArray? = null
    private var webrtcClient: DiscordWebRtcClient? = null

    private val udpLock = ReentrantLock()
    private var udpSocket: DatagramSocket? = null
    private var udpRemoteAddr: InetAddress? = null
    private var udpRemotePort: Int = 0
    private val transportNonce = AtomicInteger(1)
    private var rtpSeq: Int = Random.nextInt(0, 65535)
    private var rtpTimestamp: Long = Random.nextLong(0, 4_000_000L)

    private fun log(msg: String) {
        onLog("[${account.username}] $msg")
    }

    /** Connect Gateway passively to detect when the user enters a Voice Room in the official Play Store Discord app! */
    fun startPassiveWatcher() {
        isStopped = false
        watchOnlyMode = true
        connectMainGateway()
    }

    fun joinVoiceChannel(
        guildId: String,
        channelId: String,
        mute: Boolean,
        deaf: Boolean,
        video: Boolean,
        enableVideoTransport: Boolean
    ) {
        isStopped = false
        watchOnlyMode = false
        targetGuildId = guildId
        targetChannelId = channelId
        selfMute = mute
        selfDeaf = deaf
        selfVideo = video
        enableWebRtcVideo = enableVideoTransport
        voiceSessionId = null
        voiceToken = null
        voiceEndpoint = null
        activeVoiceToken = null
        activeVoiceSessionId = null
        hasSentVoiceIdentify.set(false)
        hasSentSelectProtocol.set(false)

        if (isGatewayConnected && mainWs != null) {
            sendVoiceStateUpdate()
        } else {
            connectMainGateway()
        }
    }

    fun leaveVoiceKeepWatcher() {
        val gid = targetGuildId
        targetChannelId = null
        watchOnlyMode = true
        closeVoiceMedia()
        if (gid != null) {
            sendJson(mainWs, JSONObject().put("op", 4).put("d", JSONObject()
                .put("guild_id", gid)
                .put("channel_id", JSONObject.NULL)
                .put("self_mute", false)
                .put("self_deaf", false)
                .put("self_video", false)
            ))
        }
        onStatusChange(isGatewayConnected, false, false)
    }

    fun updateVoiceToggles(mute: Boolean, deaf: Boolean, video: Boolean) {
        selfMute = mute
        selfDeaf = deaf
        selfVideo = video
        if (!watchOnlyMode) sendVoiceStateUpdate()
    }

    fun setCustomGameActivity(activity: JSONObject?) {
        customActivityJson = activity
        sendPresenceUpdate()
    }

    fun setSpeaking(speaking: Boolean) {
        isSpeaking.set(speaking)
        if (isVoiceReady) {
            sendSpeakingFlag(speaking)
        }
    }

    fun disconnectAll() {
        isStopped = true
        closeVoiceMedia()
        mainHbJob?.cancel()
        mainWs?.close(1000, "Stopped")
        mainWs = null
        isGatewayConnected = false
        onStatusChange(false, false, false)
    }

    private fun closeVoiceMedia() {
        isVoiceReady = false
        isWebRtcVideoReady = false
        voiceHbJob?.cancel()
        udpKeepAliveJob?.cancel()
        webrtcMonitorJob?.cancel()
        voiceWs?.close(1000, "VoiceReset")
        voiceWs = null
        udpLock.withLock {
            try { udpSocket?.close() } catch (_: Exception) {}
            udpSocket = null
        }
        webrtcClient?.close()
        webrtcClient = null
        daveSession?.destroy()
        daveSession = null
        pendingExternalSender = null
    }

    private fun connectMainGateway() {
        coroutineScope.launch {
            if (!RemoteFeatureVault.hasValidPermit(scope)) {
                LicenseManager.authorizeFeature(scope)
            }
            if (!SecurityGuard.verifyExecutionPermit()) {
                log("❌ Chưa có quyền thực thi hợp lệ từ Cloudflare.")
                return@launch
            }
            val gwUrl = RemoteFeatureVault.gatewayURL(scope) ?: run {
                log("❌ Không lấy được URL Gateway từ Cloudflare.")
                return@launch
            }

            mainWs?.close(1000, "Reconnect")
            mainHbJob?.cancel()

            val reqBuilder = Request.Builder().url(gwUrl)
            for ((k, v) in RemoteFeatureVault.webSocketHandshakeHeaders(scope)) {
                reqBuilder.header(k, v)
            }
            mainWs = wsClient.newWebSocket(reqBuilder.build(), object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    if (isStopped || webSocket !== mainWs) return
                    handleMainGatewayMessage(text)
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    if (isStopped || webSocket !== mainWs) return
                    isGatewayConnected = false
                    onStatusChange(false, false, false)
                    val waitMs = Random.nextLong(3500L, 5800L)
                    log("Gateway ngắt (${t.message}) — tự nối lại an toàn...")
                    coroutineScope.launch {
                        delay(waitMs)
                        if (!isStopped) connectMainGateway()
                    }
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    if (isStopped || webSocket !== mainWs) return
                    isGatewayConnected = false
                    onStatusChange(false, false, false)
                    if (code == 4004 || code in 4010..4014) {
                        isStopped = true
                        gatewaySessionId = null
                        gatewaySeq = null
                        mainHbJob?.cancel()
                        log("❌ Gateway từ chối xác thực (Mã $code) — đã dừng tự nối lại để bảo vệ Token & IP.")
                        return
                    }
                    val waitMs = Random.nextLong(3200L, 5500L)
                    coroutineScope.launch {
                        delay(waitMs)
                        if (!isStopped) connectMainGateway()
                    }
                }
            })
        }
    }

    private fun handleMainGatewayMessage(text: String) {
        val json = try { JSONObject(text) } catch (_: Exception) { return }
        val op = json.optInt("op", -1)
        if (!json.isNull("s")) gatewaySeq = json.optInt("s")

        when (op) {
            10 -> {
                val interval = json.optJSONObject("d")?.optLong("heartbeat_interval", 41250L) ?: 41250L
                startMainHeartbeat(interval)
                val sid = gatewaySessionId
                val seq = gatewaySeq
                if (!sid.isNullOrEmpty() && seq != null) {
                    sendMainResume(sid, seq)
                } else {
                    sendMainIdentify()
                }
            }
            0 -> {
                val ev = json.optString("t", "")
                val d = json.optJSONObject("d") ?: return
                when (ev) {
                    "READY" -> {
                        val sid = d.optString("session_id", "")
                        if (sid.isNotEmpty()) gatewaySessionId = sid
                        val u = d.optJSONObject("user")
                        val uid = u?.optString("id", "") ?: ""
                        if (uid.isNotEmpty()) userId = uid
                        isGatewayConnected = true
                        onStatusChange(true, isVoiceReady, isWebRtcVideoReady)
                        if (!watchOnlyMode && !targetGuildId.isNullOrEmpty() && !targetChannelId.isNullOrEmpty()) {
                            log("Đã kết nối Gateway! Đang vào phòng Voice...")
                            sendVoiceStateUpdate()
                        } else {
                            log("🟢 Đã bật theo dõi phòng Voice trên Discord gốc!")
                        }
                        if (customActivityJson != null) sendPresenceUpdate()
                    }
                    "RESUMED" -> {
                        isGatewayConnected = true
                        onStatusChange(true, isVoiceReady, isWebRtcVideoReady)
                        if (!watchOnlyMode && !isVoiceReady && !targetGuildId.isNullOrEmpty() && !targetChannelId.isNullOrEmpty()) {
                            sendVoiceStateUpdate()
                        }
                        if (customActivityJson != null) sendPresenceUpdate()
                    }
                    "VOICE_STATE_UPDATE" -> {
                        val uid = d.optString("user_id", "")
                        if (userId.isEmpty() && uid.isNotEmpty()) userId = uid
                        if (uid == userId) {
                            val cid = if (d.isNull("channel_id")) null else d.optString("channel_id", "")
                            val gid = if (d.isNull("guild_id")) null else d.optString("guild_id", "")
                            if (!cid.isNullOrEmpty() && !gid.isNullOrEmpty()) {
                                // Notify Floating Overlay immediately of the exact Voice Room user entered in Discord!
                                lastDetectedChannelId = cid
                                onDetectedOwnVoiceRoom(DetectedVoiceRoom(gid, cid, ""))
                                coroutineScope.launch {
                                    val (_, chName) = DiscordApiClient.fetchChannelInfo(account.token, cid, scope)
                                    if (lastDetectedChannelId == cid && chName.isNotEmpty()) {
                                        onDetectedOwnVoiceRoom(DetectedVoiceRoom(gid, cid, chName))
                                    }
                                }
                                if (!watchOnlyMode && cid == targetChannelId) {
                                    val sid = d.optString("session_id", "")
                                    if (sid.isNotEmpty()) {
                                        voiceSessionId = sid
                                        log("Đã vào phòng Voice (Session: ${sid.take(8)}...)!")
                                        tryConnectVoiceGateway()
                                    }
                                }
                            } else {
                                lastDetectedChannelId = null
                                onDetectedOwnVoiceRoom(null)
                                if (!watchOnlyMode) {
                                    voiceSessionId = null
                                    isVoiceReady = false
                                    onStatusChange(isGatewayConnected, false, false)
                                }
                            }
                        }
                    }
                    "VOICE_SERVER_UPDATE" -> {
                        if (watchOnlyMode) return
                        val tok = d.optString("token", "")
                        val ep = d.optString("endpoint", "")
                        val gid = d.optString("guild_id", "")
                        if (tok.isEmpty() || ep.isEmpty()) return
                        if (!targetGuildId.isNullOrEmpty() && gid.isNotEmpty() && gid != targetGuildId) return
                        voiceToken = tok
                        voiceEndpoint = ep
                        if (gid.isNotEmpty()) targetGuildId = gid
                        log("Đã nhận Voice Server: $ep")
                        tryConnectVoiceGateway()
                    }
                }
            }
            7 -> {
                if (!isStopped) {
                    log("Gateway chuyển node (Op 7) — tự khôi phục phiên...")
                    coroutineScope.launch {
                        delay(2000L)
                        if (!isStopped) connectMainGateway()
                    }
                }
            }
            9 -> {
                val resumable = json.optBoolean("d", false)
                if (!resumable) {
                    gatewaySessionId = null
                    gatewaySeq = null
                }
                if (!isStopped) {
                    val waitMs = Random.nextLong(3200L, 5500L)
                    log("Gateway làm mới phiên (Op 9) — chờ ${waitMs / 1000}s an toàn...")
                    coroutineScope.launch {
                        delay(waitMs)
                        if (!isStopped) connectMainGateway()
                    }
                }
            }
        }
    }

    private fun startMainHeartbeat(intervalMs: Long) {
        mainHbJob?.cancel()
        val safeInterval = intervalMs.coerceAtLeast(5000L)
        mainHbJob = coroutineScope.launch {
            val initialJitter = (safeInterval * Random.nextDouble(0.25, 0.85)).toLong()
            delay(initialJitter)
            while (isActive && !isStopped) {
                val payload = JSONObject().put("op", 1).put("d", gatewaySeq ?: JSONObject.NULL)
                sendJson(mainWs, payload)
                delay(safeInterval)
            }
        }
    }

    private fun sendMainResume(sessionId: String, seq: Int) {
        val payload = JSONObject()
            .put("op", 6)
            .put("d", JSONObject()
                .put("token", DiscordAccount.sanitizeToken(account.token))
                .put("session_id", sessionId)
                .put("seq", seq)
            )
        sendJson(mainWs, payload)
    }

    private fun sendMainIdentify() {
        val cleanTok = DiscordAccount.sanitizeToken(account.token)
        val payload = RemoteFeatureVault.gatewayIdentifyPayload(scope, cleanTok, customActivityJson) ?: return
        sendJson(mainWs, payload)
    }

    private fun sendPresenceUpdate() {
        val acts = JSONArray().apply { customActivityJson?.let { put(it) } }
        val payload = JSONObject()
            .put("op", 3)
            .put("d", JSONObject()
                .put("since", 0)
                .put("activities", acts)
                .put("status", "online")
                .put("afk", false)
            )
        sendJson(mainWs, payload)
    }

    private fun sendVoiceStateUpdate() {
        val gid = targetGuildId ?: return
        val cid: Any = targetChannelId ?: JSONObject.NULL
        val payload = JSONObject()
            .put("op", 4)
            .put("d", JSONObject()
                .put("guild_id", gid)
                .put("channel_id", cid)
                .put("self_mute", selfMute)
                .put("self_deaf", selfDeaf)
                .put("self_video", selfVideo)
            )
        sendJson(mainWs, payload)
    }

    private fun tryConnectVoiceGateway() {
        val sid = voiceSessionId?.takeIf { it.isNotEmpty() } ?: return
        val vtok = voiceToken?.takeIf { it.isNotEmpty() } ?: return
        val ep = voiceEndpoint?.takeIf { it.isNotEmpty() } ?: return
        val gid = targetGuildId?.takeIf { it.isNotEmpty() } ?: return

        if (activeVoiceToken == vtok && activeVoiceSessionId == sid && voiceWs != null) return
        activeVoiceToken = vtok
        activeVoiceSessionId = sid
        voiceSeq = -1
        transportNonce.set(1)
        hasSentVoiceIdentify.set(false)
        hasSentSelectProtocol.set(false)
        closeVoiceMedia()

        val candidates = RemoteFeatureVault.voiceWebSocketURLCandidates(scope, ep)
        if (candidates.isEmpty()) {
            log("❌ Voice Endpoint không hợp lệ: $ep")
            return
        }
        connectVoiceCandidate(candidates, 0, gid, sid, vtok, ep)
    }

    private fun connectVoiceCandidate(
        candidates: List<String>,
        idx: Int,
        gid: String,
        sid: String,
        vtok: String,
        rawEp: String
    ) {
        if (isStopped || idx >= candidates.size) return
        val url = candidates[idx]
        log("Đang bắt tay Voice Gateway v8 (DAVE E2EE): $url")

        val reqBuilder = Request.Builder().url(url)
        for ((k, v) in RemoteFeatureVault.webSocketHandshakeHeaders(scope)) {
            reqBuilder.header(k, v)
        }
        val receivedAny = AtomicBoolean(false)
        val ws = wsClient.newWebSocket(reqBuilder.build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                if (isStopped || webSocket !== voiceWs) return
                receivedAny.set(true)
                handleVoiceTextMessage(text, gid, sid, vtok)
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                if (isStopped || webSocket !== voiceWs) return
                receivedAny.set(true)
                handleVoiceBinaryMessage(bytes.toByteArray())
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (isStopped || webSocket !== voiceWs) return
                val code = response?.code
                if (!receivedAny.get() && idx + 1 < candidates.size) {
                    log("🔄 Thử tuyến dự phòng Voice WS (HTTP ${code ?: "?"})...")
                    connectVoiceCandidate(candidates, idx + 1, gid, sid, vtok, rawEp)
                    return
                }
                isVoiceReady = false
                isWebRtcVideoReady = false
                onStatusChange(isGatewayConnected, false, false)
                log("Voice WS ngắt (HTTP ${code ?: "-"}: ${t.message} | ep=$rawEp) — tự vào lại...")
                scheduleVoiceRejoin()
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (isStopped || webSocket !== voiceWs) return
                isVoiceReady = false
                isWebRtcVideoReady = false
                onStatusChange(isGatewayConnected, false, false)
                log("Voice WS đóng [Mã $code]: $reason — tự nối lại...")
                scheduleVoiceRejoin()
            }
        })
        voiceWs = ws
    }

    private fun scheduleVoiceRejoin() {
        if (isStopped || watchOnlyMode) return
        coroutineScope.launch {
            delay(1200)
            if (isStopped || watchOnlyMode) return@launch
            activeVoiceToken = null
            activeVoiceSessionId = null
            voiceToken = null
            voiceEndpoint = null
            val gid = targetGuildId ?: return@launch
            sendJson(mainWs, JSONObject().put("op", 4).put("d", JSONObject()
                .put("guild_id", gid).put("channel_id", JSONObject.NULL)
                .put("self_mute", false).put("self_deaf", false).put("self_video", false)
            ))
            delay(350)
            if (!isStopped && !watchOnlyMode) sendVoiceStateUpdate()
        }
    }

    private fun handleVoiceTextMessage(text: String, guildId: String, sessionId: String, vToken: String) {
        val json = try { JSONObject(text) } catch (_: Exception) { return }
        val op = json.optInt("op", -1)
        if (json.has("seq") && !json.isNull("seq")) voiceSeq = json.optInt("seq")
        val d = json.optJSONObject("d")

        when (op) {
            8 -> { // Hello
                val hbMs = d?.optDouble("heartbeat_interval", 13750.0)?.toLong() ?: 13750L
                startVoiceHeartbeat(hbMs)
                if (hasSentVoiceIdentify.compareAndSet(false, true)) {
                    sendVoiceIdentify(guildId, sessionId, vToken)
                }
            }
            2 -> { // Ready
                if (d == null) return
                ssrc = d.optInt("ssrc", 0)
                if (enableWebRtcVideo) {
                    val streams = d.optJSONArray("streams")
                    val first = streams?.optJSONObject(0)
                    videoSsrc = first?.optInt("ssrc", ssrc + 1) ?: (ssrc + 1)
                    rtxSsrc = first?.optInt("rtx_ssrc", ssrc + 2) ?: (ssrc + 2)
                    sendJson(voiceWs, JSONObject().put("op", 12).put("d", JSONObject()
                        .put("audio_ssrc", ssrc)
                        .put("video_ssrc", videoSsrc)
                        .put("rtx_ssrc", rtxSsrc)
                        .put("streams", JSONArray().put(JSONObject()
                            .put("type", "video")
                            .put("rid", RemoteFeatureVault.voiceConfig(scope)?.stream_rid ?: "100")
                            .put("ssrc", videoSsrc)
                            .put("rtx_ssrc", rtxSsrc)
                            .put("active", true)
                            .put("quality", 100)
                            .put("max_bitrate", 2500000)
                            .put("max_framerate", 30)
                        ))
                    ))
                    startWebRtcOffer()
                } else {
                    val ip = d.optString("ip", "")
                    val port = d.optInt("port", 0)
                    val modes = mutableListOf<String>()
                    val mArr = d.optJSONArray("modes")
                    if (mArr != null) {
                        for (i in 0 until mArr.length()) modes.add(mArr.optString(i))
                    }
                    val vCfg = RemoteFeatureVault.voiceConfig(scope)
                    val aesName = vCfg?.aead_aes ?: ""
                    val xchachaName = vCfg?.aead_xchacha ?: ""
                    if (aesName.isNotEmpty() && modes.contains(aesName)) {
                        encryptionMode = aesName
                        useXChaCha20 = false
                    } else if (xchachaName.isNotEmpty() && modes.contains(xchachaName)) {
                        encryptionMode = xchachaName
                        useXChaCha20 = true
                    } else {
                        encryptionMode = modes.firstOrNull() ?: aesName
                        useXChaCha20 = encryptionMode.contains("xchacha", ignoreCase = true)
                    }
                    log("Voice Ready! SSRC=$ssrc UDP=$ip:$port Mode=$encryptionMode")
                    startUdpTransport(ip, port)
                }
            }
            4 -> { // Session Description
                if (d == null) return
                val daveVer = d.optInt("dave_protocol_version", 0)
                val uid64 = userId.toLongOrNull() ?: 0L
                val cid64 = targetChannelId?.toLongOrNull() ?: 0L
                daveSession?.destroy()
                if (uid64 != 0L && cid64 != 0L) {
                    val ds = DaveE2EESession(daveVer, uid64, cid64)
                    pendingExternalSender?.let {
                        ds.setExternalSender(it)
                        pendingExternalSender = null
                    }
                    daveSession = ds
                    ds.reinit()?.let { kp ->
                        sendVoiceBinary(26, kp)
                        log("🔐 DAVE E2EE v$daveVer: Đã gửi MLS KeyPackage (${kp.size}B)")
                    }
                }

                if (enableWebRtcVideo) {
                    val answerSdp = d.optString("sdp", "")
                    if (answerSdp.isNotEmpty() && webrtcClient?.setDiscordAnswer(answerSdp) == true) {
                        log("🌐 Nhận WebRTC Answer -> Đang bắt tay ICE + DTLS-SRTP...")
                        startWebRtcMonitor()
                    }
                } else {
                    val mode = d.optString("mode", encryptionMode)
                    encryptionMode = mode
                    useXChaCha20 = mode.contains("xchacha", ignoreCase = true)
                    val kArr = d.optJSONArray("secret_key")
                    if (kArr != null && kArr.length() == 32) {
                        secretKey = ByteArray(32) { kArr.optInt(it).toByte() }
                    }
                    isVoiceReady = true
                    onStatusChange(isGatewayConnected, true, false)
                    log("✅ Kênh Voice UDP sẵn sàng ($mode | DAVE v$daveVer)!")
                    sendSpeakingFlag(true)
                }
            }
            15 -> onRequestVideoKeyFrame()
            21 -> { // DAVE Prepare Transition
                val tid = d?.optInt("transition_id", 0) ?: 0
                val ver = d?.optInt("protocol_version", 0) ?: 0
                if (daveSession?.prepareTransition(tid, ver) == true) {
                    sendJson(voiceWs, JSONObject().put("op", 23).put("d", JSONObject().put("transition_id", tid)))
                }
            }
            22 -> { // DAVE Execute Transition
                val tid = d?.optInt("transition_id", 0) ?: 0
                if (daveSession?.executeTransition(tid) == true) {
                    if (daveSession?.canEncrypt == true) {
                        log("🔐 DAVE E2EE kích hoạt hoàn tất (Transition #$tid)!")
                        sendSpeakingFlag(true)
                    }
                    onRequestVideoKeyFrame()
                }
            }
            24 -> { // DAVE Prepare Epoch
                val epoch = d?.optInt("epoch", 0) ?: 0
                val ver = d?.optInt("protocol_version", 0) ?: 0
                if (epoch == 1) {
                    if (daveSession == null && ver > 0) {
                        val uid64 = userId.toLongOrNull() ?: 0L
                        val cid64 = targetChannelId?.toLongOrNull() ?: 0L
                        if (uid64 != 0L && cid64 != 0L) {
                            daveSession = DaveE2EESession(ver, uid64, cid64)
                        }
                    }
                    pendingExternalSender?.let {
                        daveSession?.setExternalSender(it)
                        pendingExternalSender = null
                    }
                    daveSession?.reinit(ver)?.let { kp ->
                        sendVoiceBinary(26, kp)
                        log("🔐 DAVE Epoch 1 (v$ver): Đã gửi KeyPackage mới")
                    }
                }
            }
        }
    }

    private fun handleVoiceBinaryMessage(raw: ByteArray) {
        if (raw.size < 3) return
        voiceSeq = ((raw[0].toInt() and 0xFF) shl 8) or (raw[1].toInt() and 0xFF)
        val op = raw[2].toInt() and 0xFF
        val payload = raw.copyOfRange(3, raw.size)

        if (op == 25 && daveSession == null) {
            pendingExternalSender = payload
            return
        }
        val dave = daveSession ?: return
        when (op) {
            25 -> {
                if (dave.setExternalSender(payload)) pendingExternalSender = null
            }
            27 -> {
                val (ok, cw) = dave.processProposals(payload)
                if (ok && cw != null) sendVoiceBinary(28, cw)
            }
            29 -> {
                val (res, tid) = dave.processCommit(payload)
                if (res == 1) {
                    if (tid != 0) sendJson(voiceWs, JSONObject().put("op", 23).put("d", JSONObject().put("transition_id", tid)))
                    else if (dave.canEncrypt) {
                        log("🔐 DAVE E2EE sẵn sàng (Commit #0)!")
                        sendSpeakingFlag(true)
                    }
                } else if (res == -1) {
                    sendJson(voiceWs, JSONObject().put("op", 31).put("d", JSONObject().put("transition_id", tid)))
                    dave.reinit()?.let { sendVoiceBinary(26, it) }
                }
            }
            30 -> {
                val (ok, tid) = dave.processWelcome(payload)
                if (ok) {
                    if (tid != 0) sendJson(voiceWs, JSONObject().put("op", 23).put("d", JSONObject().put("transition_id", tid)))
                    else if (dave.canEncrypt) {
                        log("🔐 DAVE E2EE sẵn sàng (Welcome #0)!")
                        sendSpeakingFlag(true)
                    }
                } else {
                    sendJson(voiceWs, JSONObject().put("op", 31).put("d", JSONObject().put("transition_id", tid)))
                    dave.reinit()?.let { sendVoiceBinary(26, it) }
                }
            }
        }
    }

    private fun startVoiceHeartbeat(intervalMs: Long) {
        voiceHbJob?.cancel()
        voiceHbJob = coroutineScope.launch {
            while (isActive && !isStopped && voiceWs != null) {
                delay(intervalMs.coerceAtLeast(1000L))
                val hb = JSONObject().put("op", 3).put("d", JSONObject()
                    .put("t", System.currentTimeMillis())
                    .put("seq_ack", voiceSeq)
                )
                sendJson(voiceWs, hb)
            }
        }
    }

    private fun sendVoiceIdentify(guildId: String, sessionId: String, vToken: String) {
        val d = JSONObject()
            .put("server_id", guildId)
            .put("user_id", userId)
            .put("session_id", sessionId)
            .put("token", vToken)
            .put("max_dave_protocol_version", DaveE2EESession.maxProtocolVersion)
        if (enableWebRtcVideo) {
            val rid = RemoteFeatureVault.voiceConfig(scope)?.stream_rid ?: "100"
            d.put("video", true)
            d.put("streams", JSONArray().put(JSONObject().put("type", "video").put("rid", rid).put("quality", 100)))
        }
        sendJson(voiceWs, JSONObject().put("op", 0).put("d", d))
    }

    private fun startWebRtcOffer() {
        webrtcClient?.close()
        val rtc = DiscordWebRtcClient(ssrc, videoSsrc, rtxSsrc)
        webrtcClient = rtc
        val offerSdp = rtc.getOfferSdp() ?: run {
            log("❌ Không tạo được WebRTC Offer SDP")
            return
        }
        if (hasSentSelectProtocol.compareAndSet(false, true)) {
            val vCfg = RemoteFeatureVault.voiceConfig(scope)
            val codecs = JSONArray()
                .put(JSONObject().put("name", vCfg?.audio_codec ?: "opus").put("type", "audio").put("priority", 1000).put("payload_type", vCfg?.audio_pt ?: 120))
                .put(JSONObject().put("name", vCfg?.video_codec ?: "H264").put("type", "video").put("priority", 1000).put("payload_type", vCfg?.video_pt ?: 101).put("rtx_payload_type", vCfg?.rtx_pt ?: 102))
            sendJson(voiceWs, JSONObject().put("op", 1).put("d", JSONObject()
                .put("protocol", "webrtc")
                .put("data", offerSdp)
                .put("sdp", offerSdp)
                .put("codecs", codecs)
            ))
        }
    }

    private fun startWebRtcMonitor() {
        webrtcMonitorJob?.cancel()
        webrtcMonitorJob = coroutineScope.launch {
            while (isActive && !isStopped) {
                val rtc = webrtcClient ?: break
                if (rtc.isConnected) {
                    if (!isVoiceReady) {
                        isVoiceReady = true
                        isWebRtcVideoReady = true
                        onStatusChange(isGatewayConnected, true, true)
                        log("✅ Kênh WebRTC (Voice + Fake Cam) đã kết nối!")
                        sendSpeakingFlag(true)
                        onRequestVideoKeyFrame()
                    }
                    if (rtc.takeKeyframeRequest()) {
                        onRequestVideoKeyFrame()
                    }
                }
                delay(150)
            }
        }
    }

    private fun startUdpTransport(ip: String, port: Int) {
        coroutineScope.launch {
            try {
                val addr = InetAddress.getByName(ip)
                val sock = DatagramSocket().apply { soTimeout = 2500 }
                udpLock.withLock {
                    try { udpSocket?.close() } catch (_: Exception) {}
                    udpSocket = sock
                    udpRemoteAddr = addr
                    udpRemotePort = port
                }

                // IP Discovery packet (74 bytes)
                val disc = ByteBuffer.allocate(74)
                disc.putShort(1)
                disc.putShort(70)
                disc.putInt(ssrc)
                val sendPkt = DatagramPacket(disc.array(), 74, addr, port)
                sock.send(sendPkt)

                var extIp = ""
                var extPort = port
                try {
                    val recvBuf = ByteArray(128)
                    val recvPkt = DatagramPacket(recvBuf, recvBuf.size)
                    sock.receive(recvPkt)
                    if (recvPkt.length >= 74) {
                        var end = 8
                        while (end < 72 && recvBuf[end] != 0.toByte()) end++
                        extIp = String(recvBuf, 8, end - 8, Charsets.US_ASCII)
                        extPort = ((recvBuf[72].toInt() and 0xFF) shl 8) or (recvBuf[73].toInt() and 0xFF)
                        log("UDP IP Discovery: $extIp:$extPort")
                    }
                } catch (_: Exception) {
                    extIp = DiscordApiClient.fetchPublicIp(scope) ?: ip
                }

                startUdpKeepAlive()
                if (hasSentSelectProtocol.compareAndSet(false, true)) {
                    sendJson(voiceWs, JSONObject().put("op", 1).put("d", JSONObject()
                        .put("protocol", "udp")
                        .put("data", JSONObject()
                            .put("address", extIp)
                            .put("port", extPort)
                            .put("mode", encryptionMode)
                        )
                    ))
                }
            } catch (e: Exception) {
                log("❌ Lỗi mở UDP Voice: ${e.message}")
            }
        }
    }

    private fun startUdpKeepAlive() {
        udpKeepAliveJob?.cancel()
        var counter = 0
        udpKeepAliveJob = coroutineScope.launch {
            while (isActive && !isStopped) {
                val buf = ByteBuffer.allocate(8).putInt(counter++).array()
                sendRawUdp(buf)
                delay(5000)
            }
        }
    }

    private fun sendRawUdp(data: ByteArray) {
        udpLock.withLock {
            val s = udpSocket ?: return
            val addr = udpRemoteAddr ?: return
            try {
                s.send(DatagramPacket(data, data.size, addr, udpRemotePort))
            } catch (_: Exception) {}
        }
    }

    fun sendOpusFrame(opusFrame: ByteArray) {
        if (!isVoiceReady) return
        val dave = daveSession
        val mediaPayload = if (dave != null) {
            dave.encryptOpus(opusFrame) ?: return
        } else {
            opusFrame
        }

        if (enableWebRtcVideo) {
            webrtcClient?.sendOpus(mediaPayload)
            return
        }

        val key = secretKey ?: return
        val seq = rtpSeq and 0xFFFF
        rtpSeq = (rtpSeq + 1) and 0xFFFF
        val ts = rtpTimestamp
        rtpTimestamp = (rtpTimestamp + 960L) and 0xFFFFFFFFL

        val header = ByteBuffer.allocate(12)
            .put(0x80.toByte())
            .put(0x78.toByte())
            .putShort(seq.toShort())
            .putInt(ts.toInt())
            .putInt(ssrc)
            .array()

        val nonceVal = transportNonce.getAndIncrement()
        val nonce4 = ByteBuffer.allocate(4).putInt(nonceVal).array()

        val ciphertext = if (useXChaCha20) {
            val nonce24 = ByteArray(24)
            System.arraycopy(nonce4, 0, nonce24, 0, 4)
            DaveNative.xchacha20Poly1305Encrypt(key, nonce24, header, mediaPayload) ?: return
        } else {
            try {
                val nonce12 = ByteArray(12)
                System.arraycopy(nonce4, 0, nonce12, 0, 4)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce12))
                cipher.updateAAD(header)
                cipher.doFinal(mediaPayload)
            } catch (_: Exception) {
                return
            }
        }

        val packet = ByteArray(header.size + ciphertext.size + 4)
        System.arraycopy(header, 0, packet, 0, header.size)
        System.arraycopy(ciphertext, 0, packet, header.size, ciphertext.size)
        System.arraycopy(nonce4, 0, packet, header.size + ciphertext.size, 4)
        sendRawUdp(packet)
    }

    fun sendVideoH264Frame(annexB: ByteArray, frametimeMs: Double) {
        if (!isWebRtcVideoReady) return
        val dave = daveSession
        val payload = if (dave != null) {
            dave.encryptVideoH264(annexB) ?: return
        } else annexB
        webrtcClient?.sendH264(payload, frametimeMs)
    }

    private fun sendSpeakingFlag(speaking: Boolean) {
        sendJson(voiceWs, JSONObject().put("op", 5).put("d", JSONObject()
            .put("speaking", if (speaking) 1 else 0)
            .put("delay", 0)
            .put("ssrc", ssrc)
        ))
    }

    private fun sendJson(ws: WebSocket?, obj: JSONObject) {
        try { ws?.send(obj.toString()) } catch (_: Exception) {}
    }

    private fun sendVoiceBinary(op: Int, payload: ByteArray) {
        val frame = ByteArray(1 + payload.size)
        frame[0] = op.toByte()
        System.arraycopy(payload, 0, frame, 1, payload.size)
        try { voiceWs?.send(frame.toByteString()) } catch (_: Exception) {}
    }
}
