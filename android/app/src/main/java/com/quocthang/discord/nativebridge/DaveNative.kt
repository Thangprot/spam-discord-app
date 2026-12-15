package com.quocthang.discord.nativebridge

import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

object DaveNative {
    @Volatile
    var isLoaded: Boolean = false
        private set

    init {
        try {
            System.loadLibrary("dave_jni")
            isLoaded = true
        } catch (_: UnsatisfiedLinkError) {
            isLoaded = false
        }
    }

    @JvmStatic external fun maxProtocolVersion(): Int
    @JvmStatic external fun sessionNew(protocolVersion: Int, userId: Long, channelId: Long): Long
    @JvmStatic external fun sessionFree(handle: Long)
    @JvmStatic external fun sessionReinit(handle: Long, protocolVersion: Int, userId: Long, channelId: Long): Boolean
    @JvmStatic external fun sessionReset(handle: Long): Boolean
    @JvmStatic external fun sessionIsReady(handle: Long): Boolean
    @JvmStatic external fun sessionCanEncrypt(handle: Long): Boolean
    @JvmStatic external fun sessionCreateKeyPackage(handle: Long): ByteArray?
    @JvmStatic external fun sessionSetExternalSender(handle: Long, data: ByteArray): Boolean
    @JvmStatic external fun sessionProcessProposals(handle: Long, opType: Int, proposals: ByteArray, expectedUserIds: LongArray): ByteArray?
    @JvmStatic external fun sessionProcessCommit(handle: Long, commit: ByteArray): Int
    @JvmStatic external fun sessionProcessWelcome(handle: Long, welcome: ByteArray, recognizedUserIds: LongArray): Boolean
    @JvmStatic external fun sessionPrepareTransition(handle: Long, transitionId: Int, protocolVersion: Int): Boolean
    @JvmStatic external fun sessionExecuteTransition(handle: Long, transitionId: Int): Int
    @JvmStatic external fun sessionSetPassthroughMode(handle: Long, passthrough: Boolean, transitionExpiry: Int)
    @JvmStatic external fun sessionEncryptOpus(handle: Long, opusData: ByteArray): ByteArray?
    @JvmStatic external fun sessionEncryptVideoH264(handle: Long, annexbData: ByteArray): ByteArray?
    @JvmStatic external fun h264RewriteSpsVui(spsNalu: ByteArray): ByteArray?
    @JvmStatic external fun xchacha20Poly1305Encrypt(key: ByteArray, nonce24: ByteArray, aad: ByteArray, plaintext: ByteArray): ByteArray?

    @JvmStatic external fun opusEncoderNew(sampleRate: Int, channels: Int, bitrate: Int): Long
    @JvmStatic external fun opusEncoderFree(handle: Long)
    @JvmStatic external fun opusEncoderEncodeFloat(handle: Long, left: FloatArray, right: FloatArray): ByteArray?

    @JvmStatic external fun webrtcNew(audioSsrc: Int, videoSsrc: Int, rtxSsrc: Int): Long
    @JvmStatic external fun webrtcFree(handle: Long)
    @JvmStatic external fun webrtcGetOfferSdp(handle: Long): String?
    @JvmStatic external fun webrtcSetDiscordAnswer(handle: Long, sdp: String): Boolean
    @JvmStatic external fun webrtcIsConnected(handle: Long): Boolean
    @JvmStatic external fun webrtcTakeKeyframeRequest(handle: Long): Boolean
    @JvmStatic external fun webrtcTxVideoPackets(handle: Long): Long
    @JvmStatic external fun webrtcSendOpus(handle: Long, opusData: ByteArray): Boolean
    @JvmStatic external fun webrtcSendH264(handle: Long, annexbData: ByteArray, frametimeMs: Double): Boolean
}

/**
 * Thread-safe DAVE E2EE MLS session wrapper matching iOS DaveE2EESession semantics.
 */
class DaveE2EESession(
    initialProtocolVersion: Int,
    private val userId: Long,
    private val channelId: Long
) {
    companion object {
        val maxProtocolVersion: Int
            get() = if (DaveNative.isLoaded) DaveNative.maxProtocolVersion().coerceAtLeast(1) else 1
    }

    private val lock = ReentrantLock()
    private var handle: Long = 0L
    private var protocolVersion: Int = initialProtocolVersion
    private val pendingTransitions = mutableMapOf<Int, Int>()
    private var downgraded: Boolean = (initialProtocolVersion == 0)

    init {
        if (DaveNative.isLoaded && initialProtocolVersion > 0) {
            handle = DaveNative.sessionNew(initialProtocolVersion, userId, channelId)
        }
    }

    val isReady: Boolean
        get() = lock.withLock { handle != 0L && DaveNative.sessionIsReady(handle) }

    val canEncrypt: Boolean
        get() = lock.withLock { !downgraded && handle != 0L && DaveNative.sessionCanEncrypt(handle) }

    fun reinit(newVersion: Int? = null): ByteArray? = lock.withLock {
        val ver = newVersion ?: protocolVersion
        protocolVersion = ver
        if (ver <= 0) {
            downgraded = true
            return null
        }
        downgraded = false
        if (!DaveNative.isLoaded) return null
        if (handle == 0L) {
            handle = DaveNative.sessionNew(ver, userId, channelId)
        } else {
            DaveNative.sessionReinit(handle, ver, userId, channelId)
        }
        if (handle == 0L) return null
        DaveNative.sessionCreateKeyPackage(handle)
    }

    fun setExternalSender(data: ByteArray): Boolean = lock.withLock {
        if (handle == 0L || data.isEmpty()) return false
        DaveNative.sessionSetExternalSender(handle, data)
    }

    fun processProposals(payload: ByteArray, recognizedUserIds: LongArray = LongArray(0)): Pair<Boolean, ByteArray?> = lock.withLock {
        if (handle == 0L || payload.isEmpty()) return Pair(false, null)
        val opType = payload[0].toInt() and 0xFF
        val body = if (payload.size > 1) payload.copyOfRange(1, payload.size) else ByteArray(0)
        val out = DaveNative.sessionProcessProposals(handle, opType, body, recognizedUserIds)
        Pair(out != null, out)
    }

    fun processCommit(payload: ByteArray): Pair<Int, Int> = lock.withLock {
        if (handle == 0L || payload.size < 3) return Pair(-1, 0)
        val tid = ((payload[0].toInt() and 0xFF) shl 8) or (payload[1].toInt() and 0xFF)
        val body = payload.copyOfRange(2, payload.size)
        val res = DaveNative.sessionProcessCommit(handle, body)
        if (res == 1 && tid == 0) {
            downgraded = false
        }
        Pair(res, tid)
    }

    fun processWelcome(payload: ByteArray, recognizedUserIds: LongArray = LongArray(0)): Pair<Boolean, Int> = lock.withLock {
        if (handle == 0L || payload.size < 3) return Pair(false, 0)
        val tid = ((payload[0].toInt() and 0xFF) shl 8) or (payload[1].toInt() and 0xFF)
        val body = payload.copyOfRange(2, payload.size)
        val ok = DaveNative.sessionProcessWelcome(handle, body, recognizedUserIds)
        if (ok && tid == 0) {
            downgraded = false
        }
        Pair(ok, tid)
    }

    fun prepareTransition(transitionId: Int, newProtocolVersion: Int): Boolean = lock.withLock {
        if (handle == 0L) return false
        pendingTransitions[transitionId] = newProtocolVersion
        if (transitionId == 0) {
            if (newProtocolVersion == 0) {
                downgraded = true
                DaveNative.sessionReset(handle)
                DaveNative.sessionSetPassthroughMode(handle, true, 10)
            } else {
                downgraded = false
            }
            return false
        }
        if (newProtocolVersion == 0) {
            DaveNative.sessionSetPassthroughMode(handle, true, 24)
        }
        DaveNative.sessionPrepareTransition(handle, transitionId, newProtocolVersion)
    }

    fun executeTransition(transitionId: Int): Boolean = lock.withLock {
        if (handle == 0L) return false
        val targetVer = pendingTransitions.remove(transitionId)
        val res = DaveNative.sessionExecuteTransition(handle, transitionId)
        if (targetVer != null) {
            protocolVersion = targetVer
            if (targetVer == 0) {
                downgraded = true
                DaveNative.sessionReset(handle)
                DaveNative.sessionSetPassthroughMode(handle, true, 10)
            } else {
                downgraded = false
            }
        }
        res == 1
    }

    fun encryptOpus(opusFrame: ByteArray): ByteArray? = lock.withLock {
        if (downgraded || handle == 0L) return opusFrame
        if (!DaveNative.sessionCanEncrypt(handle)) return null
        DaveNative.sessionEncryptOpus(handle, opusFrame)
    }

    fun encryptVideoH264(annexB: ByteArray): ByteArray? = lock.withLock {
        if (downgraded || handle == 0L) return annexB
        if (!DaveNative.sessionCanEncrypt(handle)) return null
        DaveNative.sessionEncryptVideoH264(handle, annexB)
    }

    fun destroy() = lock.withLock {
        if (handle != 0L) {
            DaveNative.sessionFree(handle)
            handle = 0L
        }
        pendingTransitions.clear()
    }
}

class OpusEncoder256(
    sampleRate: Int = 48000,
    channels: Int = 2,
    bitrate: Int = 256000
) {
    private val lock = ReentrantLock()
    private var handle: Long = if (DaveNative.isLoaded) {
        DaveNative.opusEncoderNew(sampleRate, channels, bitrate)
    } else 0L

    fun encode(left: FloatArray, right: FloatArray): ByteArray? = lock.withLock {
        if (handle == 0L) return null
        DaveNative.opusEncoderEncodeFloat(handle, left, right)
    }

    fun close() = lock.withLock {
        if (handle != 0L) {
            DaveNative.opusEncoderFree(handle)
            handle = 0L
        }
    }
}

class DiscordWebRtcClient(
    audioSsrc: Int,
    videoSsrc: Int,
    rtxSsrc: Int
) {
    private val lock = ReentrantLock()
    private var handle: Long = if (DaveNative.isLoaded) {
        DaveNative.webrtcNew(audioSsrc, videoSsrc, rtxSsrc)
    } else 0L

    fun getOfferSdp(): String? = lock.withLock {
        if (handle == 0L) return null
        DaveNative.webrtcGetOfferSdp(handle)
    }

    fun setDiscordAnswer(sdp: String): Boolean = lock.withLock {
        if (handle == 0L) return false
        DaveNative.webrtcSetDiscordAnswer(handle, sdp)
    }

    val isConnected: Boolean
        get() = lock.withLock { handle != 0L && DaveNative.webrtcIsConnected(handle) }

    fun takeKeyframeRequest(): Boolean = lock.withLock {
        if (handle == 0L) return false
        DaveNative.webrtcTakeKeyframeRequest(handle)
    }

    val txVideoPackets: Long
        get() = lock.withLock { if (handle == 0L) 0L else DaveNative.webrtcTxVideoPackets(handle) }

    fun sendOpus(opus: ByteArray): Boolean = lock.withLock {
        if (handle == 0L) return false
        DaveNative.webrtcSendOpus(handle, opus)
    }

    fun sendH264(annexB: ByteArray, frametimeMs: Double): Boolean = lock.withLock {
        if (handle == 0L) return false
        DaveNative.webrtcSendH264(handle, annexB, frametimeMs)
    }

    fun close() = lock.withLock {
        if (handle != 0L) {
            DaveNative.webrtcFree(handle)
            handle = 0L
        }
    }
}
