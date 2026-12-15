package com.quocthang.discord.overlay

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.quocthang.discord.MainActivity
import com.quocthang.discord.discord.AudioSourceMode
import com.quocthang.discord.discord.FakeCamSourceType
import com.quocthang.discord.discord.StereoEarMode
import com.quocthang.discord.discord.StudioController
import com.quocthang.discord.discord.StudioUiState
import com.quocthang.discord.discord.VoiceChangerPreset
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.RemoteFeatureVault
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * Floating Overlay Menu Service over official Play Store Discord (no root, no modded Discord APK).
 * - Draggable glowing bubble ("QT") snapped to screen edges.
 * - Tap bubble -> expands into sleek dark-glass real-time Voice Changer / Music / Fake Cam / Fake Game panel.
 */
class DiscordOverlayService : Service() {

    companion object {
        const val ACTION_START = "com.quocthang.discord.overlay.START"
        const val ACTION_STOP = "com.quocthang.discord.overlay.STOP"
        private const val CHANNEL_ID = "qt_overlay_channel"
        private const val NOTIF_ID = 9021

        fun start(context: Context) {
            if (!Settings.canDrawOverlays(context)) return
            val i = Intent(context, DiscordOverlayService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(i)
            } else {
                context.startService(i)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, DiscordOverlayService::class.java))
        }
    }

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var windowManager: WindowManager

    private var bubbleView: View? = null
    private var bubbleParams: WindowManager.LayoutParams? = null
    private var bubbleBadgeText: TextView? = null
    private var bubbleBg: GradientDrawable? = null

    private var panelView: View? = null
    private var panelParams: WindowManager.LayoutParams? = null
    private var isExpanded = false

    // Live references inside expanded panel
    private var tvRoomStatus: TextView? = null
    private var btnStartStop: TextView? = null
    private var tvAccMode: TextView? = null
    private var tvMicGainVal: TextView? = null
    private var tvReverbVal: TextView? = null
    private var sbGain: SeekBar? = null
    private var sbRev: SeekBar? = null
    private var tvLogTail: TextView? = null
    private var presetChips = mutableMapOf<VoiceChangerPreset, TextView>()
    private var sourceChips = mutableMapOf<AudioSourceMode, TextView>()
    private var camChips = mutableMapOf<FakeCamSourceType, TextView>()
    private var stereoChips = mutableMapOf<StereoEarMode, TextView>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        startForegroundSafe()
        StudioController.setOverlayRunning(true)
        StudioController.ensurePassiveVoiceWatcher()

        if (Settings.canDrawOverlays(this)) {
            createBubbleView()
            createPanelView()
            showBubble()
        }

        serviceScope.launch {
            StudioController.state.collectLatest { st ->
                renderState(st)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            StudioController.stopVoiceStudio()
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onDestroy() {
        super.onDestroy()
        serviceScope.cancel()
        removeViews()
        StudioController.setOverlayRunning(false)
    }

    private fun startForegroundSafe() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            val ch = NotificationChannel(
                CHANNEL_ID,
                "QT Studio Menu Nổi",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Menu nổi điều khiển Mod Giọng, Xả Nhạc & Fake Cam trên Discord"
            }
            nm.createNotificationChannel(ch)
        }

        val openAppIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stopIntent = PendingIntent.getService(
            this, 1,
            Intent(this, DiscordOverlayService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val notif: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("QT Studio • Menu Nổi đang bật")
            .setContentText("Bấm bong bóng QT trên màn hình Discord để chỉnh Mod Giọng, Nhạc, Cam")
            .setOngoing(true)
            .setContentIntent(openAppIntent)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Tắt Menu", stopIntent)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK or ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            startForeground(NOTIF_ID, notif, type)
        } else {
            startForeground(NOTIF_ID, notif)
        }
    }

    private fun dp(v: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    private fun overlayWindowType(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

    @SuppressLint("ClickableViewAccessibility")
    private fun createBubbleView() {
        val size = dp(56)
        val container = FrameLayout(this)
        val bg = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.parseColor("#E60F172A"))
            setStroke(dp(2), Color.parseColor("#38BDF8"))
        }
        bubbleBg = bg
        container.background = bg
        container.elevation = dp(8).toFloat()

        val tv = TextView(this).apply {
            text = "QT"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        }
        bubbleBadgeText = tv
        container.addView(tv, FrameLayout.LayoutParams(size, size))

        val params = WindowManager.LayoutParams(
            size, size,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = dp(12)
            y = dp(220)
        }

        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false

        container.setOnTouchListener { _, ev ->
            when (ev.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.rawX
                    downY = ev.rawY
                    startX = params.x
                    startY = params.y
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (ev.rawX - downX).toInt()
                    val dy = (ev.rawY - downY).toInt()
                    if (abs(dx) > 10 || abs(dy) > 10) moved = true
                    params.x = startX + dx
                    params.y = startY + dy
                    try { windowManager.updateViewLayout(container, params) } catch (_: Exception) {}
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!moved) {
                        toggleExpand()
                    } else {
                        // Snap to nearest horizontal edge
                        val screenW = resources.displayMetrics.widthPixels
                        params.x = if (params.x + size / 2 < screenW / 2) dp(8) else screenW - size - dp(8)
                        try { windowManager.updateViewLayout(container, params) } catch (_: Exception) {}
                    }
                    true
                }
                else -> false
            }
        }

        bubbleView = container
        bubbleParams = params
    }

    private fun createPanelView() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(12), dp(12), dp(12))
            background = GradientDrawable().apply {
                cornerRadius = dp(18).toFloat()
                setColor(Color.parseColor("#F20B1120"))
                setStroke(dp(1), Color.parseColor("#8838BDF8"))
            }
            elevation = dp(12).toFloat()
        }

        // Header bar
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val title = TextView(this).apply {
            text = "⚡ QT MENU NỔI"
            setTextColor(Color.parseColor("#38BDF8"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = Typeface.DEFAULT_BOLD
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val btnMin = makeSmallPill("— Thu nhỏ", "#334155") { toggleExpand() }
        val btnExit = makeSmallPill("✕ Tắt", "#7F1D1D") {
            StudioController.stopVoiceStudio()
            stopSelf()
        }
        header.addView(title)
        header.addView(btnMin)
        header.addView(spaceH(6))
        header.addView(btnExit)
        root.addView(header)

        // Room status pill
        tvRoomStatus = TextView(this).apply {
            text = "⏳ Đang chờ vào phòng Voice Discord..."
            setTextColor(Color.parseColor("#E2E8F0"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            background = roundedBg("#1E293B", 10)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = dp(8) }
        }
        root.addView(tvRoomStatus)

        // Scrollable controls body
        val scroll = ScrollView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(360)
            ).apply { topMargin = dp(8) }
        }
        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }

        // Main Start/Stop Button + Account Switch
        val topBtnRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        btnStartStop = TextView(this).apply {
            text = "🔥 BẮT ĐẦU MOD VOICE"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = roundedBg("#059669", 12)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            setOnClickListener {
                if (StudioController.state.value.isVoiceActive) {
                    StudioController.stopVoiceStudio()
                } else {
                    StudioController.startVoiceStudio(this@DiscordOverlayService)
                }
            }
        }
        tvAccMode = makeSmallPill("👤 Chính Acc", "#1D4ED8") {
            val cur = StudioController.state.value.usePrimaryAccountForVoice
            StudioController.setUsePrimaryForVoice(!cur)
        }
        topBtnRow.addView(btnStartStop)
        topBtnRow.addView(spaceH(6))
        topBtnRow.addView(tvAccMode)
        body.addView(topBtnRow)

        // Source mode row (Mod Giọng / Xả Nhạc / Nhạc + Mic)
        body.addView(sectionLabel("CHẾ ĐỘ ÂM THANH"))
        val srcRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        AudioSourceMode.entries.forEach { mode ->
            val chip = makeChip(mode.labelVi) {
                StudioController.updateSettings { it.copy(sourceMode = mode) }
            }
            sourceChips[mode] = chip
            srcRow.addView(chip, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(4)
            })
        }
        body.addView(srcRow)

        // Voice Changer 10 presets (2 rows x 5 chips)
        body.addView(sectionLabel("🎙️ MOD GIỌNG TRỰC TIẾP (10 HIỆU ỨNG)"))
        val presets = VoiceChangerPreset.entries
        for (rowIdx in 0..1) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = dp(4) }
            }
            for (col in 0 until 5) {
                val p = presets[rowIdx * 5 + col]
                val chip = makeChip(p.shortLabel) { StudioController.selectPreset(p) }
                presetChips[p] = chip
                row.addView(chip, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = if (col < 4) dp(4) else 0
                })
            }
            body.addView(row)
        }

        // Mic Gain Slider (0..+1000 dB)
        tvMicGainVal = sectionLabel("🔊 Độ lớn Mic: +18 dB")
        body.addView(tvMicGainVal)
        val gainBar = SeekBar(this).apply {
            max = 1000
            progress = 18
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(s: SeekBar?, p: Int, fromUser: Boolean) {
                    if (fromUser) StudioController.updateSettings { it.copy(micGainDb = p.toFloat()) }
                }
                override fun onStartTrackingTouch(s: SeekBar?) {}
                override fun onStopTrackingTouch(s: SeekBar?) {}
            })
        }
        sbGain = gainBar
        body.addView(gainBar)

        // Reverb Slider (0..200%)
        tvReverbVal = sectionLabel("🌪️ Vang / Hang Động: 25%")
        body.addView(tvReverbVal)
        val revBar = SeekBar(this).apply {
            max = 200
            progress = 25
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(s: SeekBar?, p: Int, fromUser: Boolean) {
                    if (fromUser) StudioController.updateSettings { it.copy(reverbAmount = p / 100f) }
                }
                override fun onStartTrackingTouch(s: SeekBar?) {}
                override fun onStopTrackingTouch(s: SeekBar?) {}
            })
        }
        sbRev = revBar
        body.addView(revBar)

        // Stereo Mode Row
        body.addView(sectionLabel("🎧 HƯỚNG ÂM THANH (8D / TAI TRÁI-PHẢI)"))
        val stRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        StereoEarMode.entries.forEach { sm ->
            val chip = makeChip(sm.labelVi) { StudioController.updateSettings { it.copy(stereoMode = sm) } }
            stereoChips[sm] = chip
            stRow.addView(chip, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(4)
            })
        }
        body.addView(stRow)

        // Fake Cam Row
        body.addView(sectionLabel("📷 FAKE CAM / VIDEO TRONG PHÒNG VOICE"))
        val camRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        FakeCamSourceType.entries.forEach { cm ->
            val chip = makeChip(cm.labelVi) {
                StudioController.updateSettings { it.copy(fakeCamType = cm) }
            }
            camChips[cm] = chip
            camRow.addView(chip, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(4)
            })
        }
        body.addView(camRow)

        // Quick Fake Game Horizontal Scroll
        body.addView(sectionLabel("🎮 FAKE GAME NHANH"))
        val gameScroll = HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false }
        val gameRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        gameRow.addView(makeSmallPill("Tắt Game", "#475569") { StudioController.applyFakeGamePreset(null) })
        val presetsList = RemoteFeatureVault.latestGamePresets.take(8)
        for (gp in presetsList) {
            gameRow.addView(spaceH(4))
            gameRow.addView(makeSmallPill(gp.name.take(14), "#1E3A8A") { StudioController.applyFakeGamePreset(gp) })
        }
        gameScroll.addView(gameRow)
        body.addView(gameScroll)

        // Status log tail
        tvLogTail = TextView(this).apply {
            text = "Sẵn sàng kết nối Voice DAVE E2EE..."
            setTextColor(Color.parseColor("#94A3B8"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
            setPadding(dp(8), dp(6), dp(8), dp(6))
            background = roundedBg("#020617", 8)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = dp(8) }
        }
        body.addView(tvLogTail)

        scroll.addView(body)
        root.addView(scroll)

        // Bottom bar: Open Full App
        val footer = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = dp(8) }
        }
        val btnOpenApp = makeSmallPill("📱 Mở App Chọn Nhạc / Video / Hỗ Trợ", "#0284C7") {
            toggleExpand()
            startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.apply {
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            gravity = Gravity.CENTER
        }
        footer.addView(btnOpenApp)
        root.addView(footer)

        val params = WindowManager.LayoutParams(
            dp(328),
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.CENTER
        }

        panelView = root
        panelParams = params
    }

    private fun renderState(st: StudioUiState) {
        if (!LicenseManager.state.value.isActivated) {
            stopSelf()
            return
        }

        // Update bubble ring color
        val ringColor = when {
            st.isFakeCamStreaming -> "#A855F7"
            st.isVoiceUdpReady -> "#10B981"
            st.isVoiceActive -> "#F59E0B"
            st.detectedRoom != null -> "#38BDF8"
            else -> "#64748B"
        }
        bubbleBg?.setStroke(dp(2), Color.parseColor(ringColor))
        bubbleBadgeText?.text = when {
            st.isFakeCamStreaming -> "CAM"
            st.isVoiceUdpReady -> "ON"
            st.detectedRoom != null -> "QT•"
            else -> "QT"
        }

        val room = st.detectedRoom
        val targetCh = st.effectiveTargetChannelId
        tvRoomStatus?.text = when {
            st.isVoiceUdpReady -> "🟢 ĐANG PHÁT TRONG PHÒNG [$targetCh] • ${st.settings.voicePreset.labelVi}"
            st.isVoiceActive -> "🟡 Đang kết nối Voice DAVE E2EE [$targetCh]..."
            room != null -> "🎯 Phát hiện bạn ở phòng Discord: ${room.channelName.ifEmpty { room.channelId }} — Bấm Bắt Đầu!"
            targetCh.isNotEmpty() -> "📌 Phòng đã chọn: $targetCh"
            else -> "ℹ️ Vào 1 phòng Voice trên Discord gốc hoặc chọn kênh trong App"
        }

        btnStartStop?.text = if (st.isVoiceActive) "⏹ DỪNG VOICE / CAM" else "🔥 BẮT ĐẦU MOD VOICE"
        btnStartStop?.background = roundedBg(if (st.isVoiceActive) "#DC2626" else "#059669", 12)
        tvAccMode?.text = if (st.usePrimaryAccountForVoice) "👤 Chính Acc" else "👥 Dàn Token"

        tvMicGainVal?.text = "🔊 Độ lớn Mic: +${st.settings.micGainDb.toInt()} dB"
        tvReverbVal?.text = "🌪️ Vang / Hang Động: ${(st.settings.reverbAmount * 100).toInt()}%"
        sbGain?.let { bar ->
            val target = st.settings.micGainDb.toInt().coerceIn(0, 1000)
            if (!bar.isPressed && bar.progress != target) bar.progress = target
        }
        sbRev?.let { bar ->
            val target = (st.settings.reverbAmount * 100).toInt().coerceIn(0, 200)
            if (!bar.isPressed && bar.progress != target) bar.progress = target
        }

        sourceChips.forEach { (k, tv) ->
            tv.background = roundedBg(if (k == st.settings.sourceMode) "#0284C7" else "#1E293B", 8)
        }
        presetChips.forEach { (k, tv) ->
            tv.background = roundedBg(if (k == st.settings.voicePreset) "#7C3AED" else "#1E293B", 8)
        }
        camChips.forEach { (k, tv) ->
            tv.background = roundedBg(if (k == st.settings.fakeCamType) "#DB2777" else "#1E293B", 8)
        }
        stereoChips.forEach { (k, tv) ->
            tv.background = roundedBg(if (k == st.settings.stereoMode) "#0D9488" else "#1E293B", 8)
        }

        tvLogTail?.text = st.logs.takeLast(2).joinToString("\n").ifEmpty { "Sẵn sàng!" }
    }

    private fun toggleExpand() {
        isExpanded = !isExpanded
        if (isExpanded) {
            hideBubble()
            showPanel()
        } else {
            hidePanel()
            showBubble()
        }
    }

    private fun showBubble() {
        val v = bubbleView ?: return
        val p = bubbleParams ?: return
        if (v.parent == null) {
            try { windowManager.addView(v, p) } catch (_: Exception) {}
        }
    }

    private fun hideBubble() {
        val v = bubbleView ?: return
        if (v.parent != null) {
            try { windowManager.removeView(v) } catch (_: Exception) {}
        }
    }

    private fun showPanel() {
        val v = panelView ?: return
        val p = panelParams ?: return
        if (v.parent == null) {
            try { windowManager.addView(v, p) } catch (_: Exception) {}
        }
    }

    private fun hidePanel() {
        val v = panelView ?: return
        if (v.parent != null) {
            try { windowManager.removeView(v) } catch (_: Exception) {}
        }
    }

    private fun removeViews() {
        hideBubble()
        hidePanel()
    }

    private fun roundedBg(hex: String, radiusDp: Int): GradientDrawable = GradientDrawable().apply {
        cornerRadius = dp(radiusDp).toFloat()
        setColor(Color.parseColor(hex))
    }

    private fun sectionLabel(txt: String): TextView = TextView(this).apply {
        text = txt
        setTextColor(Color.parseColor("#94A3B8"))
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
        typeface = Typeface.DEFAULT_BOLD
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(8)
            bottomMargin = dp(4)
        }
    }

    private fun makeSmallPill(txt: String, hex: String, onClick: () -> Unit): TextView = TextView(this).apply {
        text = txt
        setTextColor(Color.WHITE)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
        typeface = Typeface.DEFAULT_BOLD
        setPadding(dp(10), dp(6), dp(10), dp(6))
        background = roundedBg(hex, 10)
        setOnClickListener { onClick() }
    }

    private fun makeChip(txt: String, onClick: () -> Unit): TextView = TextView(this).apply {
        text = txt
        setTextColor(Color.WHITE)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
        gravity = Gravity.CENTER
        setPadding(dp(4), dp(7), dp(4), dp(7))
        background = roundedBg("#1E293B", 8)
        setOnClickListener { onClick() }
    }

    private fun spaceH(widthDp: Int): View = View(this).apply {
        layoutParams = LinearLayout.LayoutParams(dp(widthDp), 1)
    }
}
