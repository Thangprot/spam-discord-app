package com.quocthang.discord.audio

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaRecorder
import android.net.Uri
import android.os.Process
import com.quocthang.discord.discord.AudioSourceMode
import com.quocthang.discord.discord.VoiceStudioSettings
import com.quocthang.discord.nativebridge.OpusEncoder256
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlin.math.min

/**
 * Decoded 48kHz stereo track held in RAM for glitch-free looping & seeking.
 */
data class DecodedAudioTrack(
    val title: String,
    val left: FloatArray,
    val right: FloatArray,
    val durationSec: Double
)

object AudioFileDecoder {
    fun decodeUriTo48kStereo(context: Context, uri: Uri, displayName: String): DecodedAudioTrack? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        return try {
            extractor.setDataSource(context, uri, null)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) return null
            extractor.selectTrack(trackIndex)

            val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
            var srcSampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var srcChannels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            val leftList = FloatListBuilder()
            val rightList = FloatListBuilder()
            val info = MediaCodec.BufferInfo()
            var inputEos = false
            var outputEos = false
            val maxSamplesPerChannel = 48000 * 60 * 15 // Cap at 15 min in RAM to keep memory safe

            while (!outputEos && leftList.size < maxSamplesPerChannel) {
                if (!inputEos) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)
                        val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEos = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, sampleSize, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = codec.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            srcSampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            srcChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0) {
                            outBuf.position(info.offset)
                            outBuf.limit(info.offset + info.size)
                            val shortBuf = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                            val totalShorts = shortBuf.remaining()
                            val frameCount = totalShorts / srcChannels
                            for (fIdx in 0 until frameCount) {
                                val sL = shortBuf.get(fIdx * srcChannels) / 32768f
                                val sR = if (srcChannels >= 2) shortBuf.get(fIdx * srcChannels + 1) / 32768f else sL
                                leftList.add(sL)
                                rightList.add(sR)
                            }
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputEos = true
                        }
                    }
                }
            }

            val rawL = leftList.toFloatArray()
            val rawR = rightList.toFloatArray()
            if (rawL.isEmpty()) return null

            val (resL, resR) = if (srcSampleRate != 48000 && srcSampleRate > 0) {
                resampleLinear(rawL, rawR, srcSampleRate, 48000)
            } else {
                Pair(rawL, rawR)
            }
            DecodedAudioTrack(displayName, resL, resR, resL.size / 48000.0)
        } catch (_: Exception) {
            null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }

    private fun resampleLinear(lIn: FloatArray, rIn: FloatArray, srcRate: Int, dstRate: Int): Pair<FloatArray, FloatArray> {
        val ratio = srcRate.toDouble() / dstRate.toDouble()
        val outLen = ((lIn.size / ratio).toInt()).coerceAtLeast(1)
        val outL = FloatArray(outLen)
        val outR = FloatArray(outLen)
        val last = lIn.size - 1
        for (i in 0 until outLen) {
            val pos = i * ratio
            val idx = pos.toInt().coerceIn(0, last)
            val next = (idx + 1).coerceAtMost(last)
            val frac = (pos - idx).toFloat()
            outL[i] = lIn[idx] * (1f - frac) + lIn[next] * frac
            outR[i] = rIn[idx] * (1f - frac) + rIn[next] * frac
        }
        return Pair(outL, outR)
    }

    private class FloatListBuilder(initialCap: Int = 65536) {
        private var buf = FloatArray(initialCap)
        var size: Int = 0
            private set

        fun add(v: Float) {
            if (size >= buf.size) {
                buf = buf.copyOf(buf.size * 2)
            }
            buf[size++] = v
        }

        fun toFloatArray(): FloatArray = buf.copyOf(size)
    }
}

/**
 * High-priority 20ms Audio Streaming & Live Mic Capture Engine.
 */
class AudioStreamEngine(
    private val onOpusFrame: (ByteArray) -> Unit,
    private val onLevelUpdate: (Float) -> Unit = {}
) {
    private val running = AtomicBoolean(false)
    private val paused = AtomicBoolean(false)
    private val lock = ReentrantLock()

    @Volatile private var currentSettings = VoiceStudioSettings()
    private var track: DecodedAudioTrack? = null
    private var playCursor = 0

    private var workerThread: Thread? = null
    private var micThread: Thread? = null
    private var audioRecord: AudioRecord? = null
    private var previewTrack: AudioTrack? = null

    // Lock-free-ish circular buffer for Mic PCM mono float samples
    private val micRing = FloatArray(16384)
    private val micMask = 16383
    @Volatile private var micWritePos = 0
    @Volatile private var micReadPos = 0

    fun updateSettings(settings: VoiceStudioSettings) {
        currentSettings = settings
    }

    fun setTrack(decoded: DecodedAudioTrack?) = lock.withLock {
        track = decoded
        playCursor = 0
    }

    fun setPaused(isPaused: Boolean) {
        paused.set(isPaused)
    }

    fun start() {
        if (!running.compareAndSet(false, true)) return
        paused.set(false)
        micWritePos = 0
        micReadPos = 0

        startMicCaptureIfNeeded()
        workerThread = Thread({ runAudioLoop() }, "QT-AudioEngine-48k").apply {
            priority = Thread.MAX_PRIORITY
            start()
        }
    }

    fun stop() {
        running.set(false)
        try { audioRecord?.stop() } catch (_: Exception) {}
        try { audioRecord?.release() } catch (_: Exception) {}
        audioRecord = null
        try { previewTrack?.stop() } catch (_: Exception) {}
        try { previewTrack?.release() } catch (_: Exception) {}
        previewTrack = null
        try { micThread?.join(300) } catch (_: Exception) {}
        try { workerThread?.join(400) } catch (_: Exception) {}
        micThread = null
        workerThread = null
    }

    @SuppressLint("MissingPermission")
    private fun startMicCaptureIfNeeded() {
        micThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
            val minBuf = AudioRecord.getMinBufferSize(
                48000,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(4800)

            var rec: AudioRecord? = null
            val sources = listOf(MediaRecorder.AudioSource.VOICE_COMMUNICATION, MediaRecorder.AudioSource.MIC)
            for (src in sources) {
                try {
                    val candidate = AudioRecord(
                        src,
                        48000,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        minBuf * 2
                    )
                    if (candidate.state == AudioRecord.STATE_INITIALIZED) {
                        rec = candidate
                        break
                    } else {
                        candidate.release()
                    }
                } catch (_: Exception) {
                }
            }
            audioRecord = rec ?: return@Thread
            try {
                rec.startRecording()
            } catch (_: Exception) {
                return@Thread
            }

            val shortBuf = ShortArray(480) // 10ms chunks
            while (running.get()) {
                val read = try { rec.read(shortBuf, 0, shortBuf.size) } catch (_: Exception) { -1 }
                if (read > 0) {
                    var wp = micWritePos
                    for (i in 0 until read) {
                        micRing[wp and micMask] = shortBuf[i] / 32768f
                        wp++
                    }
                    micWritePos = wp
                } else {
                    try { Thread.sleep(5) } catch (_: InterruptedException) { break }
                }
            }
        }, "QT-MicCapture").apply { start() }
    }

    private fun ensurePreviewTrack(enabled: Boolean) {
        if (enabled && previewTrack == null) {
            try {
                val minBuf = AudioTrack.getMinBufferSize(
                    48000,
                    AudioFormat.CHANNEL_OUT_STEREO,
                    AudioFormat.ENCODING_PCM_FLOAT
                ).coerceAtLeast(VoiceDspProcessor.FRAME_SIZE * 8)
                val trk = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                            .setSampleRate(48000)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                            .build()
                    )
                    .setBufferSizeInBytes(minBuf)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()
                trk.play()
                previewTrack = trk
            } catch (_: Exception) {
            }
        } else if (!enabled && previewTrack != null) {
            try { previewTrack?.stop() } catch (_: Exception) {}
            try { previewTrack?.release() } catch (_: Exception) {}
            previewTrack = null
        }
    }

    private fun runAudioLoop() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val dsp = VoiceDspProcessor()
        val encoder = OpusEncoder256(48000, 2, 256000)

        val micMono = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val micOutL = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val micOutR = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val musicL = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val musicR = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val mixL = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val mixR = FloatArray(VoiceDspProcessor.FRAME_SIZE)
        val interleaved = FloatArray(VoiceDspProcessor.FRAME_SIZE * 2)

        val frameNs = 20_000_000L
        var nextDeadline = System.nanoTime()
        var frameCounter = 0

        try {
            while (running.get()) {
                val now = System.nanoTime()
                val sleepNs = nextDeadline - now
                if (sleepNs > 1_000_000L) {
                    try { Thread.sleep(sleepNs / 1_000_000L, (sleepNs % 1_000_000L).toInt()) } catch (_: InterruptedException) { break }
                }
                nextDeadline += frameNs
                if (System.nanoTime() - nextDeadline > 100_000_000L) {
                    nextDeadline = System.nanoTime() + frameNs
                }

                if (paused.get()) continue

                val cfg = currentSettings
                val useMic = (cfg.sourceMode == AudioSourceMode.LIVE_MIC_ONLY || cfg.sourceMode == AudioSourceMode.MUSIC_AND_MIC)
                val useMusic = (cfg.sourceMode == AudioSourceMode.MUSIC_ONLY || cfg.sourceMode == AudioSourceMode.MUSIC_AND_MIC)

                // 1. Read mic frame
                var hasMic = false
                if (useMic) {
                    val avail = micWritePos - micReadPos
                    if (avail > 8192) {
                        micReadPos = micWritePos - VoiceDspProcessor.FRAME_SIZE
                    }
                    if (micWritePos - micReadPos >= VoiceDspProcessor.FRAME_SIZE) {
                        var rp = micReadPos
                        for (i in 0 until VoiceDspProcessor.FRAME_SIZE) {
                            micMono[i] = micRing[rp and micMask]
                            rp++
                        }
                        micReadPos = rp
                        dsp.processMicFrame(micMono, micOutL, micOutR, cfg)
                        hasMic = true
                    } else {
                        micOutL.fill(0f)
                        micOutR.fill(0f)
                    }
                }

                // 2. Read music frame
                var hasMusic = false
                if (useMusic) {
                    val curTrack = lock.withLock { track }
                    if (curTrack != null && curTrack.left.isNotEmpty()) {
                        val len = curTrack.left.size
                        var c = playCursor
                        for (i in 0 until VoiceDspProcessor.FRAME_SIZE) {
                            musicL[i] = curTrack.left[c]
                            musicR[i] = curTrack.right[c]
                            c++
                            if (c >= len) c = 0
                        }
                        playCursor = c
                        hasMusic = true
                    }
                }

                // 3. Mix & limit
                dsp.processMusicAndMix(
                    musicL = if (hasMusic) musicL else null,
                    musicR = if (hasMusic) musicR else null,
                    micL = if (hasMic) micOutL else null,
                    micR = if (hasMic) micOutR else null,
                    outL = mixL,
                    outR = mixR,
                    settings = cfg
                )

                // 4. Optional local preview monitor
                ensurePreviewTrack(cfg.playLocalPreview)
                previewTrack?.let { trk ->
                    for (i in 0 until VoiceDspProcessor.FRAME_SIZE) {
                        interleaved[i * 2] = mixL[i]
                        interleaved[i * 2 + 1] = mixR[i]
                    }
                    try { trk.write(interleaved, 0, interleaved.size, AudioTrack.WRITE_NON_BLOCKING) } catch (_: Exception) {}
                }

                // 5. Encode to 256kbps Opus via Rust ropus
                val opus = encoder.encode(mixL, mixR)
                if (opus != null && opus.isNotEmpty()) {
                    onOpusFrame(opus)
                }

                // 6. Periodic VU level callback (~10Hz)
                if ((++frameCounter % 5) == 0) {
                    var peak = 0f
                    for (i in 0 until VoiceDspProcessor.FRAME_SIZE step 4) {
                        val v = kotlin.math.abs(mixL[i])
                        if (v > peak) peak = v
                    }
                    onLevelUpdate(min(1f, peak))
                }
            }
        } finally {
            encoder.close()
            ensurePreviewTrack(false)
        }
    }
}
