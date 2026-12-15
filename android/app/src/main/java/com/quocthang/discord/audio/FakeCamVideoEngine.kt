package com.quocthang.discord.audio

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import com.quocthang.discord.discord.FakeCamSourceType
import com.quocthang.discord.nativebridge.DaveNative
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Hardware H.264 Annex-B Low-Latency Video Encoder for Discord Fake Cam / Virtual Camera.
 * Supports: Static Image (zero-lag loop), MP4 Video File loop, and Live Camera2 Surface capture.
 */
class FakeCamVideoEngine(
    private val context: Context,
    private val onH264Frame: (annexB: ByteArray, frametimeMs: Double) -> Unit,
    private val onLog: (String) -> Unit
) {
    private val running = AtomicBoolean(false)
    private val keyFrameRequested = AtomicBoolean(false)
    private var workerThread: Thread? = null
    private var cameraThread: HandlerThread? = null
    private var cameraDevice: CameraDevice? = null
    private var cameraSession: CameraCaptureSession? = null

    fun requestKeyFrame() {
        keyFrameRequested.set(true)
    }

    fun start(type: FakeCamSourceType, mediaUriStr: String?, width: Int = 640, height: Int = 360, fps: Int = 15) {
        stop()
        if (type == FakeCamSourceType.OFF) return
        running.set(true)
        workerThread = Thread({
            when (type) {
                FakeCamSourceType.STATIC_IMAGE -> runStaticImageLoop(mediaUriStr, width, height, fps)
                FakeCamSourceType.VIDEO_LOOP -> runVideoFileLoop(mediaUriStr, width, height, fps)
                FakeCamSourceType.LIVE_CAMERA -> runLiveCameraLoop(width, height, fps)
                FakeCamSourceType.OFF -> {}
            }
        }, "QT-FakeCam-H264").apply { start() }
    }

    fun stop() {
        running.set(false)
        try { cameraSession?.close() } catch (_: Exception) {}
        try { cameraDevice?.close() } catch (_: Exception) {}
        cameraSession = null
        cameraDevice = null
        try { cameraThread?.quitSafely() } catch (_: Exception) {}
        cameraThread = null
        try { workerThread?.join(500) } catch (_: Exception) {}
        workerThread = null
    }

    private fun createH264Encoder(width: Int, height: Int, fps: Int, bitrate: Int): Pair<MediaCodec, Surface>? {
        return try {
            val fmt = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
                setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline)
                setInteger(MediaFormat.KEY_LEVEL, MediaCodecInfo.CodecProfileLevel.AVCLevel31)
            }
            val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            codec.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val surface = codec.createInputSurface()
            codec.start()
            Pair(codec, surface)
        } catch (e: Exception) {
            onLog("Lỗi khởi tạo H.264 encoder: ${e.message}")
            null
        }
    }

    private fun drainEncoder(codec: MediaCodec, cachedConfig: Array<ByteArray?>, frameTimeMs: Double) {
        if (keyFrameRequested.compareAndSet(true, false)) {
            try {
                val b = Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) }
                codec.setParameters(b)
            } catch (_: Exception) {}
        }

        val info = MediaCodec.BufferInfo()
        while (running.get()) {
            val idx = codec.dequeueOutputBuffer(info, 2_000)
            if (idx < 0) break
            val buf = codec.getOutputBuffer(idx)
            if (buf != null && info.size > 0) {
                val raw = ByteArray(info.size)
                buf.position(info.offset)
                buf.get(raw)
                val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                val isKey = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                if (isConfig) {
                    cachedConfig[0] = rewriteSpsInAnnexB(raw)
                } else {
                    val payload = if (isKey && cachedConfig[0] != null) {
                        val baos = ByteArrayOutputStream(cachedConfig[0]!!.size + raw.size)
                        baos.write(cachedConfig[0]!!)
                        baos.write(raw)
                        baos.toByteArray()
                    } else raw
                    onH264Frame(payload, frameTimeMs)
                }
            }
            codec.releaseOutputBuffer(idx, false)
        }
    }

    private fun rewriteSpsInAnnexB(annexB: ByteArray): ByteArray {
        if (!DaveNative.isLoaded) return annexB
        // Split NAL units and run DaveNative.h264RewriteSpsVui on SPS (NAL type 7) for zero-reorder instant playback
        val nalus = splitAnnexBNalus(annexB)
        if (nalus.isEmpty()) return annexB
        val out = ByteArrayOutputStream()
        for (nal in nalus) {
            if (nal.isEmpty()) continue
            val nalType = nal[0].toInt() and 0x1F
            val finalNal = if (nalType == 7) {
                DaveNative.h264RewriteSpsVui(nal) ?: nal
            } else nal
            out.write(byteArrayOf(0, 0, 0, 1))
            out.write(finalNal)
        }
        return out.toByteArray()
    }

    private fun splitAnnexBNalus(data: ByteArray): List<ByteArray> {
        val starts = mutableListOf<Int>()
        var i = 0
        while (i + 3 < data.size) {
            if (data[i] == 0.toByte() && data[i + 1] == 0.toByte()) {
                if (data[i + 2] == 1.toByte()) {
                    starts.add(i + 3)
                    i += 3
                    continue
                } else if (i + 3 < data.size && data[i + 2] == 0.toByte() && data[i + 3] == 1.toByte()) {
                    starts.add(i + 4)
                    i += 4
                    continue
                }
            }
            i++
        }
        val out = mutableListOf<ByteArray>()
        for (idx in starts.indices) {
            val s = starts[idx]
            val e = if (idx + 1 < starts.size) {
                var back = starts[idx + 1] - 3
                if (back > s && data[back - 1] == 0.toByte()) back--
                back
            } else data.size
            if (e > s) out.add(data.copyOfRange(s, e))
        }
        return out
    }

    private fun loadScaledBitmap(uriStr: String?, width: Int, height: Int): Bitmap {
        val src = if (!uriStr.isNullOrEmpty()) {
            try {
                context.contentResolver.openInputStream(Uri.parse(uriStr))?.use { BitmapFactory.decodeStream(it) }
            } catch (_: Exception) { null }
        } else null

        val canvasBmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val c = Canvas(canvasBmp)
        c.drawColor(Color.rgb(12, 18, 32))
        if (src != null) {
            val scale = kotlin.math.min(width.toFloat() / src.width, height.toFloat() / src.height)
            val dx = (width - src.width * scale) * 0.5f
            val dy = (height - src.height * scale) * 0.5f
            val m = Matrix().apply {
                postScale(scale, scale)
                postTranslate(dx, dy)
            }
            c.drawBitmap(src, m, Paint(Paint.FILTER_BITMAP_FLAG))
            src.recycle()
        } else {
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.rgb(56, 189, 248)
                textSize = 42f
                textAlign = Paint.Align.CENTER
            }
            c.drawText("QT STUDIO CAM", width / 2f, height / 2f, p)
        }
        return canvasBmp
    }

    private fun runStaticImageLoop(uriStr: String?, width: Int, height: Int, fps: Int) {
        val pair = createH264Encoder(width, height, fps, 900_000) ?: return
        val (codec, surface) = pair
        val bmp = loadScaledBitmap(uriStr, width, height)
        val cachedConfig = arrayOfNulls<ByteArray>(1)
        val frameMs = 1000.0 / fps
        onLog("📷 Fake Cam Ảnh Tĩnh đang phát (${width}x${height} @ ${fps}fps)")
        try {
            while (running.get()) {
                val t0 = System.nanoTime()
                val canvas = surface.lockCanvas(null)
                try {
                    canvas.drawBitmap(bmp, 0f, 0f, null)
                } finally {
                    surface.unlockCanvasAndPost(canvas)
                }
                drainEncoder(codec, cachedConfig, frameMs)
                val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
                val sleep = (frameMs.toLong() - elapsedMs).coerceAtLeast(5L)
                try { Thread.sleep(sleep) } catch (_: InterruptedException) { break }
            }
        } catch (e: Exception) {
            onLog("Lỗi Fake Cam Ảnh: ${e.message}")
        } finally {
            bmp.recycle()
            try { surface.release() } catch (_: Exception) {}
            try { codec.stop() } catch (_: Exception) {}
            try { codec.release() } catch (_: Exception) {}
        }
    }

    private fun runVideoFileLoop(uriStr: String?, width: Int, height: Int, fps: Int) {
        if (uriStr.isNullOrEmpty()) {
            runStaticImageLoop(null, width, height, fps)
            return
        }
        val pair = createH264Encoder(width, height, fps, 1_400_000) ?: return
        val (encoder, encSurface) = pair
        val cachedConfig = arrayOfNulls<ByteArray>(1)
        val frameMs = 1000.0 / fps
        val uri = Uri.parse(uriStr)
        onLog("🎬 Fake Cam Video MP4 đang phát lặp (${width}x${height} @ ${fps}fps)")
        try {
            while (running.get()) {
                val extractor = MediaExtractor()
                var decoder: MediaCodec? = null
                try {
                    extractor.setDataSource(context, uri, null)
                    var vTrack = -1
                    var vFmt: MediaFormat? = null
                    for (i in 0 until extractor.trackCount) {
                        val f = extractor.getTrackFormat(i)
                        if (f.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) {
                            vTrack = i; vFmt = f; break
                        }
                    }
                    if (vTrack < 0 || vFmt == null) break
                    extractor.selectTrack(vTrack)
                    decoder = MediaCodec.createDecoderByType(vFmt.getString(MediaFormat.KEY_MIME)!!)
                    decoder.configure(vFmt, encSurface, null, 0)
                    decoder.start()

                    val info = MediaCodec.BufferInfo()
                    var inEos = false
                    var outEos = false
                    var startWallMs = System.currentTimeMillis()
                    var firstPtsUs = -1L

                    while (running.get() && !outEos) {
                        if (!inEos) {
                            val inIdx = decoder.dequeueInputBuffer(5_000)
                            if (inIdx >= 0) {
                                val buf = decoder.getInputBuffer(inIdx)
                                val sz = if (buf != null) extractor.readSampleData(buf, 0) else -1
                                if (sz < 0) {
                                    decoder.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                    inEos = true
                                } else {
                                    decoder.queueInputBuffer(inIdx, 0, sz, extractor.sampleTime, 0)
                                    extractor.advance()
                                }
                            }
                        }
                        val outIdx = decoder.dequeueOutputBuffer(info, 5_000)
                        if (outIdx >= 0) {
                            if (firstPtsUs < 0) {
                                firstPtsUs = info.presentationTimeUs
                                startWallMs = System.currentTimeMillis()
                            }
                            val targetWall = startWallMs + (info.presentationTimeUs - firstPtsUs) / 1000L
                            val delay = targetWall - System.currentTimeMillis()
                            if (delay in 1..200) {
                                try { Thread.sleep(delay) } catch (_: InterruptedException) { break }
                            }
                            decoder.releaseOutputBuffer(outIdx, true)
                            drainEncoder(encoder, cachedConfig, frameMs)
                            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outEos = true
                        }
                    }
                } finally {
                    try { decoder?.stop() } catch (_: Exception) {}
                    try { decoder?.release() } catch (_: Exception) {}
                    try { extractor.release() } catch (_: Exception) {}
                }
            }
        } catch (e: Exception) {
            onLog("Lỗi Fake Cam Video: ${e.message}")
        } finally {
            try { encSurface.release() } catch (_: Exception) {}
            try { encoder.stop() } catch (_: Exception) {}
            try { encoder.release() } catch (_: Exception) {}
        }
    }

    @SuppressLint("MissingPermission")
    private fun runLiveCameraLoop(width: Int, height: Int, fps: Int) {
        val pair = createH264Encoder(width, height, fps, 1_200_000) ?: return
        val (encoder, encSurface) = pair
        val cachedConfig = arrayOfNulls<ByteArray>(1)
        val frameMs = 1000.0 / fps

        val cm = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return
        val camId = cm.cameraIdList.firstOrNull { id ->
            val facing = cm.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING)
            facing == CameraCharacteristics.LENS_FACING_FRONT
        } ?: cm.cameraIdList.firstOrNull() ?: return

        val ht = HandlerThread("QT-Cam2").apply { start() }
        cameraThread = ht
        val handler = Handler(ht.looper)

        try {
            cm.openCamera(camId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    cameraDevice = camera
                    try {
                        val req = camera.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                            addTarget(encSurface)
                        }
                        @Suppress("DEPRECATION")
                        camera.createCaptureSession(listOf(encSurface), object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                cameraSession = session
                                try {
                                    session.setRepeatingRequest(req.build(), null, handler)
                                    onLog("📸 Camera Thật đã bật (${width}x${height} @ ${fps}fps)")
                                } catch (_: Exception) {}
                            }
                            override fun onConfigureFailed(session: CameraCaptureSession) {
                                onLog("❌ Không mở được phiên Camera2")
                            }
                        }, handler)
                    } catch (e: Exception) {
                        onLog("Lỗi Camera2: ${e.message}")
                    }
                }
                override fun onDisconnected(camera: CameraDevice) { camera.close() }
                override fun onError(camera: CameraDevice, error: Int) { camera.close() }
            }, handler)

            while (running.get()) {
                drainEncoder(encoder, cachedConfig, frameMs)
                try { Thread.sleep(10) } catch (_: InterruptedException) { break }
            }
        } catch (e: Exception) {
            onLog("Lỗi Camera Thật: ${e.message}")
        } finally {
            try { cameraSession?.close() } catch (_: Exception) {}
            try { cameraDevice?.close() } catch (_: Exception) {}
            try { encSurface.release() } catch (_: Exception) {}
            try { encoder.stop() } catch (_: Exception) {}
            try { encoder.release() } catch (_: Exception) {}
            try { ht.quitSafely() } catch (_: Exception) {}
        }
    }
}
