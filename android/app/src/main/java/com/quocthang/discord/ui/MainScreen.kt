package com.quocthang.discord.ui

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import com.quocthang.discord.BuildConfig
import com.quocthang.discord.discord.AudioSourceMode
import com.quocthang.discord.discord.FakeCamSourceType
import com.quocthang.discord.discord.StereoEarMode
import com.quocthang.discord.discord.StudioController
import com.quocthang.discord.discord.StudioUiState
import com.quocthang.discord.discord.VoiceChangerPreset
import com.quocthang.discord.overlay.DiscordOverlayService
import com.quocthang.discord.security.DecoyNotificationPayload
import com.quocthang.discord.security.FeatureScope
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.LicenseUiState
import com.quocthang.discord.security.RemoteFeatureVault
import com.quocthang.discord.support.SupportChatManager
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private val BgDark = Color(0xFF090D16)
private val CardDark = Color(0xFF111827)
private val CardBorder = Color(0xFF1F2937)
private val AccentCyan = Color(0xFF38BDF8)
private val AccentPurple = Color(0xFFA855F7)
private val AccentGreen = Color(0xFF10B981)
private val AccentRed = Color(0xFFEF4444)
private val AccentAmber = Color(0xFFF59E0B)
private val TextMuted = Color(0xFF94A3B8)

@Composable
fun QTStudioRootApp() {
    val licState by LicenseManager.state.collectAsState()
    val studioState by StudioController.state.collectAsState()

    LaunchedEffect(Unit) {
        StudioController.initAccounts()
        LicenseManager.bootstrapIfSaved()
    }

    LaunchedEffect(licState.isActivated) {
        if (licState.isActivated) {
            StudioController.ensurePassiveVoiceWatcher()
        }
    }

    if (!licState.isActivated) {
        ActivationGateScreen(licState)
    } else if (licState.isLoadingUIBundle) {
        Box(
            modifier = Modifier.fillMaxSize().background(BgDark),
            contentAlignment = Alignment.Center
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                CircularProgressIndicator(color = AccentCyan)
                Spacer(Modifier.height(14.dp))
                Text(
                    licState.statusMessage.ifEmpty { "Đang tải giao diện từ Cloudflare..." },
                    color = Color.White,
                    fontSize = 14.sp
                )
            }
        }
    } else {
        MainAuthenticatedScaffold(licState, studioState)
    }
}

@Composable
private fun ActivationGateScreen(licState: LicenseUiState) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var keyInput by remember(licState.licenseKey) { mutableStateOf(licState.licenseKey) }
    var questDialogTab by remember { mutableStateOf<Int?>(null) }
    var queuedDecoyNotif by remember { mutableStateOf<DecoyNotificationPayload?>(null) }

    val decoyNotifPermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        val pending = queuedDecoyNotif
        queuedDecoyNotif = null
        if (granted && pending != null) {
            postDecoySystemNotifications(ctx, pending)
        }
    }

    LaunchedEffect(licState.pendingDecoyNotification?.id) {
        val payload = licState.pendingDecoyNotification ?: return@LaunchedEffect
        LicenseManager.clearPendingDecoyNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val hasPerm = ContextCompat.checkSelfPermission(
                ctx,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!hasPerm) {
                queuedDecoyNotif = payload
                decoyNotifPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
            } else {
                postDecoySystemNotifications(ctx, payload)
            }
        } else {
            postDecoySystemNotifications(ctx, payload)
        }
    }

    val openTab = questDialogTab
    if (openTab != null) {
        InviteQuestDialog(
            isLoggedIn = false,
            initialTab = openTab,
            onDismiss = { questDialogTab = null }
        )
    }

    val qrPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            val decoded = QrImageDecoder.decodeQrFromUri(ctx, uri)
            if (!decoded.isNullOrBlank()) {
                keyInput = decoded.trim().uppercase()
                Toast.makeText(ctx, "Đã quét mã Key từ ảnh QR!", Toast.LENGTH_SHORT).show()
                scope.launch { LicenseManager.activateKey(keyInput) }
            } else {
                Toast.makeText(ctx, "Không tìm thấy mã QR hợp lệ trong ảnh!", Toast.LENGTH_SHORT).show()
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Brush.verticalGradient(listOf(Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF090D16))))
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(22.dp),
        contentAlignment = Alignment.Center
    ) {
        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, Color(0xFF38BDF8).copy(alpha = 0.35f)),
            shape = RoundedCornerShape(22.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(
                modifier = Modifier.padding(22.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Box(
                    modifier = Modifier
                        .size(64.dp)
                        .clip(CircleShape)
                        .background(Brush.linearGradient(listOf(AccentCyan, AccentPurple))),
                    contentAlignment = Alignment.Center
                ) {
                    Text("QT", color = Color.White, fontWeight = FontWeight.Black, fontSize = 24.sp)
                }
                Spacer(Modifier.height(14.dp))
                Text("QUOC THANG STUDIO", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp)
                Text(
                    "Android Client • Dùng chung License Key với iOS",
                    color = TextMuted,
                    fontSize = 12.sp
                )
                Spacer(Modifier.height(20.dp))

                OutlinedTextField(
                    value = keyInput,
                    onValueChange = { keyInput = it.uppercase() },
                    label = { Text("Nhập License Key (QT-...)", color = TextMuted) },
                    singleLine = true,
                    colors = darkFieldColors(),
                    modifier = Modifier.fillMaxWidth()
                )
                Spacer(Modifier.height(10.dp))

                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = { qrPicker.launch("image/*") },
                        modifier = Modifier.weight(1f),
                        border = BorderStroke(1.dp, AccentCyan.copy(alpha = 0.5f))
                    ) {
                        Text("📷 Chọn Ảnh QR", color = AccentCyan, fontSize = 12.sp)
                    }
                    OutlinedButton(
                        onClick = {
                            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                            val clip = cm?.primaryClip?.getItemAt(0)?.text?.toString()?.trim()
                            if (!clip.isNullOrEmpty()) keyInput = clip.uppercase()
                        },
                        modifier = Modifier.weight(1f),
                        border = BorderStroke(1.dp, AccentPurple.copy(alpha = 0.5f))
                    ) {
                        Text("📋 Dán Key", color = AccentPurple, fontSize = 12.sp)
                    }
                }

                if (!licState.errorMessage.isNullOrEmpty()) {
                    Spacer(Modifier.height(10.dp))
                    Text(
                        "⚠️ ${licState.errorMessage}",
                        color = AccentRed,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }

                Spacer(Modifier.height(16.dp))
                Button(
                    onClick = { scope.launch { LicenseManager.activateKey(keyInput) } },
                    enabled = !licState.isValidating && keyInput.isNotBlank(),
                    modifier = Modifier.fillMaxWidth().height(50.dp),
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0284C7))
                ) {
                    if (licState.isValidating) {
                        CircularProgressIndicator(color = Color.White, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                        Text("Đang xác thực...", color = Color.White, fontWeight = FontWeight.Bold)
                    } else {
                        Text("🔐 KÍCH HOẠT & MỞ APP", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                    }
                }

                Spacer(Modifier.height(12.dp))
                OutlinedButton(
                    onClick = { questDialogTab = 0 },
                    modifier = Modifier.fillMaxWidth().height(44.dp),
                    shape = RoundedCornerShape(13.dp),
                    border = BorderStroke(1.dp, AccentGreen.copy(alpha = 0.65f))
                ) {
                    Text("🎁 Chưa có Key? Làm nhiệm vụ nhận Key 1h (Gmail)", color = AccentGreen, fontWeight = FontWeight.Bold, fontSize = 11.8.sp)
                }

                Spacer(Modifier.height(8.dp))
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = { questDialogTab = 1 },
                        modifier = Modifier.weight(1f).height(42.dp),
                        shape = RoundedCornerShape(12.dp),
                        border = BorderStroke(1.dp, AccentAmber.copy(alpha = 0.65f))
                    ) {
                        Text("🏆 Top Mời Tuần", color = AccentAmber, fontWeight = FontWeight.Bold, fontSize = 11.5.sp, maxLines = 1)
                    }
                    OutlinedButton(
                        onClick = { questDialogTab = 2 },
                        modifier = Modifier.weight(1f).height(42.dp),
                        shape = RoundedCornerShape(12.dp),
                        border = BorderStroke(1.dp, AccentPurple.copy(alpha = 0.65f))
                    ) {
                        Text("🎟️ Nhập Giftcode", color = AccentPurple, fontWeight = FontWeight.Bold, fontSize = 11.5.sp, maxLines = 1)
                    }
                }
            }
        }
    }
}

@Composable
private fun MainAuthenticatedScaffold(licState: LicenseUiState, studioState: StudioUiState) {
    var selectedTab by remember { mutableIntStateOf(0) }
    val tabs = listOf(
        Triple(0, "Menu Nổi", "⚡"),
        Triple(1, "Tài Khoản", "👤"),
        Triple(2, "Voice/Cam", "🎙️"),
        Triple(3, "Game", "🎮"),
        Triple(4, "Hỗ Trợ", "🎧"),
        Triple(5, "Info", "⚙️")
    )

    Scaffold(
        containerColor = BgDark,
        bottomBar = {
            NavigationBar(containerColor = Color(0xFF0D1322)) {
                tabs.forEach { (idx, label, emoji) ->
                    NavigationBarItem(
                        selected = selectedTab == idx,
                        onClick = { selectedTab = idx },
                        icon = { Text(emoji, fontSize = 17.sp) },
                        label = { Text(label, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        colors = NavigationBarItemDefaults.colors(
                            selectedTextColor = AccentCyan,
                            unselectedTextColor = TextMuted,
                            indicatorColor = AccentCyan.copy(alpha = 0.16f)
                        )
                    )
                }
            }
        }
    ) { pad ->
        Box(modifier = Modifier.fillMaxSize().padding(pad)) {
            when (selectedTab) {
                0 -> OverlayHomeTab(licState, studioState)
                1 -> AccountsTab(licState, studioState)
                2 -> VoiceCamTab(licState, studioState)
                3 -> FakeGameTab(licState, studioState)
                4 -> SupportTab(licState)
                5 -> InfoOtaTab(licState)
            }
        }
    }
}

@Composable
private fun OverlayHomeTab(licState: LicenseUiState, st: StudioUiState) {
    val ctx = LocalContext.current
    var permRefreshTick by remember { mutableIntStateOf(0) }

    val lifecycleOwner = ctx as? LifecycleOwner
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                permRefreshTick++
            }
        }
        lifecycleOwner?.lifecycle?.addObserver(observer)
        onDispose { lifecycleOwner?.lifecycle?.removeObserver(observer) }
    }

    val runtimePermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { permRefreshTick++ }

    val canOverlay = remember(permRefreshTick) { Settings.canDrawOverlays(ctx) }
    val hasMic = remember(permRefreshTick) {
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    }
    val hasCam = remember(permRefreshTick) {
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        val appTitle = licState.uiBundle?.app_name ?: "Quoc Thang Studio"
        Text("⚡ $appTitle • Menu Nổi", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp)
        Text(
            "Hiển thị bong bóng Menu Nổi trực tiếp đè lên app Discord gốc từ CH Play (không cần Root, không cần mod APK Discord).",
            color = TextMuted,
            fontSize = 12.5.sp
        )

        // Live status card
        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, if (st.isOverlayRunning) AccentGreen else CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    if (st.isOverlayRunning) "🟢 Menu Nổi ĐANG BẬT trên màn hình" else "⚪ Menu Nổi đang tắt",
                    color = if (st.isOverlayRunning) AccentGreen else Color.White,
                    fontWeight = FontWeight.Bold,
                    fontSize = 14.sp
                )
                val primaryAcc = st.primaryAccount
                val detectedRoom = st.detectedRoom
                Text(
                    text = when {
                        primaryAcc == null -> "⚠️ Chưa có tài khoản Discord — sang tab Tài Khoản để đăng nhập hoặc dán Token."
                        detectedRoom != null -> "🎯 Đã tự phát hiện phòng Voice: ${detectedRoom.channelName.ifEmpty { detectedRoom.channelId }}"
                        else -> "👤 Acc đang gắn: ${primaryAcc.username} • Vào bất kỳ phòng Voice nào trên Discord gốc, Menu Nổi sẽ tự nhận phòng!"
                    },
                    color = Color(0xFFCBD5E1),
                    fontSize = 12.sp
                )

                Button(
                    onClick = {
                        if (!Settings.canDrawOverlays(ctx)) {
                            val i = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${ctx.packageName}"))
                            ctx.startActivity(i)
                            Toast.makeText(ctx, "Hãy bật 'Hiển thị trên các ứng dụng khác' cho QT Studio!", Toast.LENGTH_LONG).show()
                        } else {
                            DiscordOverlayService.start(ctx)
                            val launchDiscord = ctx.packageManager.getLaunchIntentForPackage("com.discord")
                            if (launchDiscord != null) {
                                ctx.startActivity(launchDiscord)
                            } else {
                                Toast.makeText(ctx, "Đã bật Menu Nổi! Hãy mở app Discord từ CH Play.", Toast.LENGTH_LONG).show()
                            }
                        }
                    },
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0284C7))
                ) {
                    Text("🚀 BẬT MENU NỔI & MỞ DISCORD GỐC", color = Color.White, fontWeight = FontWeight.Bold)
                }

                if (st.isOverlayRunning) {
                    OutlinedButton(
                        onClick = {
                            StudioController.stopVoiceStudio()
                            DiscordOverlayService.stop(ctx)
                        },
                        modifier = Modifier.fillMaxWidth(),
                        border = BorderStroke(1.dp, AccentRed.copy(alpha = 0.6f))
                    ) {
                        Text("⏹ Tắt Menu Nổi", color = AccentRed)
                    }
                }
            }
        }

        // Permission checklist card
        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("🔐 Quyền Android cần cấp", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                PermRow("Vẽ đè lên ứng dụng (Menu Nổi)", canOverlay) {
                    ctx.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                }
                PermRow("Quyền Microphone (Mod Giọng Live)", hasMic) {
                    val perms = mutableListOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.CAMERA)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) perms.add(Manifest.permission.POST_NOTIFICATIONS)
                    runtimePermLauncher.launch(perms.toTypedArray())
                }
                PermRow("Quyền Camera (Fake Cam / Camera thật)", hasCam) {
                    runtimePermLauncher.launch(arrayOf(Manifest.permission.CAMERA))
                }
            }
        }

        // How it works card
        Card(
            colors = CardDefaults.cardColors(containerColor = Color(0xFF0F172A)),
            border = BorderStroke(1.dp, AccentCyan.copy(alpha = 0.25f)),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("💡 Cách dùng siêu mượt trong phòng Voice", color = AccentCyan, fontWeight = FontWeight.Bold, fontSize = 13.5.sp)
                Text(
                    "1. Vào tab Tài Khoản → đăng nhập 1 lần (hoặc dán Token).\n" +
                    "2. Bấm 'BẬT MENU NỔI & MỞ DISCORD GỐC' → bong bóng QT hiện nổi trên góc app Discord.\n" +
                    "3. Bấm vào bất kỳ phòng Voice nào trên Discord gốc → Menu Nổi tự bắt đúng phòng Voice đó.\n" +
                    "4. Chạm bong bóng QT → bật Mod Giọng (10 hiệu ứng + Vang Hút Hang Động), Xả Nhạc, Fake Cam Ảnh/MP4 hoặc Fake Game ngay lập tức!",
                    color = Color(0xFFCBD5E1),
                    fontSize = 12.sp,
                    lineHeight = 18.sp
                )
            }
        }
    }
}

@Composable
private fun PermRow(title: String, granted: Boolean, onRequest: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Text(
            (if (granted) "✅ " else "⚠️ ") + title,
            color = if (granted) AccentGreen else AccentAmber,
            fontSize = 12.5.sp,
            modifier = Modifier.weight(1f)
        )
        if (!granted) {
            OutlinedButton(onClick = onRequest) {
                Text("Cấp quyền", color = AccentCyan, fontSize = 11.5.sp)
            }
        }
    }
}

@Composable
private fun AccountsTab(licState: LicenseUiState, st: StudioUiState) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var tokenInput by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var showWebLogin by remember { mutableStateOf(false) }
    var webLoginUrl by remember { mutableStateOf("") }
    var webLoginUa by remember { mutableStateOf<String?>(null) }
    var authHdrName by remember { mutableStateOf("Authorization") }

    if (showWebLogin && webLoginUrl.isNotEmpty()) {
        DiscordWebLoginDialog(
            loginUrl = webLoginUrl,
            authHeaderName = authHdrName,
            customUserAgent = webLoginUa,
            onTokenCaptured = { tok ->
                showWebLogin = false
                scope.launch {
                    busy = true
                    val res = StudioController.addAndVerifyToken(tok)
                    busy = false
                    Toast.makeText(
                        ctx,
                        res.fold({ "✅ Đã liên kết tài khoản: ${it.username}" }, { "❌ ${it.message}" }),
                        Toast.LENGTH_LONG
                    ).show()
                }
            },
            onDismiss = { showWebLogin = false }
        )
    }

    Column(
        modifier = Modifier.fillMaxSize().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("👤 Tài Khoản Discord (${st.accounts.size})", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp)

        if (!licState.hasFeature(FeatureScope.TOKENS)) {
            LockedFeatureBanner("Quản Lý Tài Khoản / Token")
            return
        }

        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(
                    onClick = {
                        scope.launch {
                            busy = true
                            val ok = LicenseManager.authorizeFeature(FeatureScope.TOKENS)
                            busy = false
                            val cfg = RemoteFeatureVault.validConfig(FeatureScope.TOKENS)
                            val origin = cfg?.origin
                            if (ok && !origin.isNullOrEmpty()) {
                                webLoginUrl = "$origin/login"
                                webLoginUa = RemoteFeatureVault.preferredBrowserUserAgent(FeatureScope.TOKENS)
                                authHdrName = cfg.headers?.auth ?: "Authorization"
                                showWebLogin = true
                            } else {
                                Toast.makeText(ctx, "Không lấy được cấu hình đăng nhập từ Cloudflare!", Toast.LENGTH_SHORT).show()
                            }
                        }
                    },
                    enabled = !busy,
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF5865F2))
                ) {
                    Text("🔑 Đăng Nhập Tài Khoản Discord (Tự Lấy Token)", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                }

                OutlinedTextField(
                    value = tokenInput,
                    onValueChange = { tokenInput = it },
                    label = { Text("Hoặc dán Token thủ công (mỗi dòng 1 Token)", color = TextMuted) },
                    colors = darkFieldColors(),
                    maxLines = 3,
                    modifier = Modifier.fillMaxWidth()
                )
                Button(
                    onClick = {
                        val lines = tokenInput.lines().map { it.trim() }.filter { it.isNotEmpty() }
                        if (lines.isEmpty()) return@Button
                        scope.launch {
                            busy = true
                            var okCount = 0
                            var lastErr: String? = null
                            for ((idx, ln) in lines.withIndex()) {
                                val r = StudioController.addAndVerifyToken(ln)
                                if (r.isSuccess) {
                                    okCount++
                                } else {
                                    lastErr = r.exceptionOrNull()?.message
                                }
                                if (idx + 1 < lines.size) {
                                    kotlinx.coroutines.delay(450L)
                                }
                            }
                            busy = false
                            if (okCount > 0) tokenInput = ""
                            val toastMsg = if (okCount == lines.size) {
                                "✅ Đã xác thực thành công $okCount/${lines.size} tài khoản!"
                            } else {
                                "Đã thêm $okCount/${lines.size} tài khoản${if (!lastErr.isNullOrEmpty()) " • $lastErr" else ""}"
                            }
                            Toast.makeText(ctx, toastMsg, Toast.LENGTH_LONG).show()
                        }
                    },
                    enabled = !busy && tokenInput.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = AccentGreen)
                ) {
                    Text(if (busy) "Đang kiểm tra..." else "➕ Thêm & Kiểm Tra Live", color = Color.White, fontWeight = FontWeight.Bold)
                }
            }
        }

        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.weight(1f)) {
            items(st.accounts, key = { it.id }) { acc ->
                val isPrimary = acc.id == st.primaryAccount?.id
                val isSelectedVoice = st.selectedVoiceAccountIds.contains(acc.id)
                Card(
                    colors = CardDefaults.cardColors(containerColor = CardDark),
                    border = BorderStroke(1.dp, if (isPrimary) AccentCyan else CardBorder),
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier.padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                (if (isPrimary) "⭐ " else "👤 ") + acc.username,
                                color = Color.White,
                                fontWeight = FontWeight.Bold,
                                fontSize = 14.sp
                            )
                            Text("ID: ${acc.userId}", color = TextMuted, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 6.dp)) {
                                if (!isPrimary) {
                                    OutlinedButton(onClick = { StudioController.setPrimaryAccount(acc.id) }) {
                                        Text("Đặt Acc Chính", fontSize = 11.sp, color = AccentCyan)
                                    }
                                }
                                OutlinedButton(onClick = { StudioController.toggleVoiceAccountSelection(acc.id) }) {
                                    Text(
                                        if (isSelectedVoice) "✅ Vào Voice" else "+ Dàn Voice",
                                        fontSize = 11.sp,
                                        color = if (isSelectedVoice) AccentGreen else TextMuted
                                    )
                                }
                                OutlinedButton(onClick = { StudioController.removeAccount(acc.id) }) {
                                    Text("Xóa", fontSize = 11.sp, color = AccentRed)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun VoiceCamTab(licState: LicenseUiState, st: StudioUiState) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val cfg = st.settings

    val canUseVoice = licState.hasFeature(FeatureScope.VOICE) || licState.hasFeature(FeatureScope.LIVE_MIC) || licState.hasFeature(FeatureScope.MUSIC)
    if (!canUseVoice) {
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            LockedFeatureBanner("Voice Studio / Mod Giọng / Xả Nhạc / Fake Cam")
        }
        return
    }

    val audioPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            val name = queryDisplayName(ctx, uri) ?: "music_track.mp3"
            StudioController.loadMusicFromUri(ctx, uri, name)
        }
    }
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            val name = queryDisplayName(ctx, uri) ?: "image.jpg"
            StudioController.setFakeCamMedia(uri, name, FakeCamSourceType.STATIC_IMAGE)
        }
    }
    val videoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            val name = queryDisplayName(ctx, uri) ?: "video.mp4"
            StudioController.setFakeCamMedia(uri, name, FakeCamSourceType.VIDEO_LOOP)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("🎙️ Voice Studio • Mod Giọng & Fake Cam", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 19.sp)

        // Room selector card
        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, if (st.detectedRoom != null) AccentCyan else CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    Text("🎯 Tự bắt phòng Voice khi vào Discord gốc", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    Switch(
                        checked = cfg.autoFollowDiscordVoice,
                        onCheckedChange = { checked -> StudioController.updateSettings { it.copy(autoFollowDiscordVoice = checked) } }
                    )
                }
                if (st.detectedRoom != null) {
                    Text(
                        "🟢 Đang ở phòng: ${st.detectedRoom.channelName.ifEmpty { st.detectedRoom.channelId }}",
                        color = AccentGreen,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Bold
                    )
                }
                if (st.guilds.isNotEmpty()) {
                    Text("Chọn Server:", color = TextMuted, fontSize = 11.5.sp)
                    Row(modifier = Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        st.guilds.forEach { g ->
                            FilterChip(
                                selected = st.selectedGuildId == g.id,
                                onClick = { scope.launch { StudioController.selectGuild(g.id) } },
                                label = { Text(g.name, maxLines = 1) },
                                colors = chipColors()
                            )
                        }
                    }
                }
                if (st.channels.isNotEmpty()) {
                    Text("Chọn Phòng Voice:", color = TextMuted, fontSize = 11.5.sp)
                    Row(modifier = Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        st.channels.forEach { ch ->
                            FilterChip(
                                selected = st.selectedChannelId == ch.id,
                                onClick = { StudioController.selectChannel(ch.id) },
                                label = { Text("🔊 ${ch.name}", maxLines = 1) },
                                colors = chipColors()
                            )
                        }
                    }
                }
                OutlinedTextField(
                    value = st.manualChannelId,
                    onValueChange = { StudioController.setManualChannelId(it) },
                    label = { Text("Hoặc nhập Channel ID trực tiếp (để trống nếu tự bắt)", color = TextMuted) },
                    singleLine = true,
                    colors = darkFieldColors(),
                    modifier = Modifier.fillMaxWidth()
                )
            }
        }

        // Audio source & Music picker
        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("🔊 Chế Độ Âm Thanh & Mod Giọng", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                    AudioSourceMode.entries.forEach { m ->
                        FilterChip(
                            selected = cfg.sourceMode == m,
                            onClick = { StudioController.updateSettings { it.copy(sourceMode = m) } },
                            label = { Text(m.labelVi, fontSize = 11.sp) },
                            colors = chipColors(),
                            modifier = Modifier.weight(1f)
                        )
                    }
                }

                if (cfg.sourceMode != AudioSourceMode.LIVE_MIC_ONLY) {
                    OutlinedButton(
                        onClick = { audioPicker.launch("audio/*") },
                        modifier = Modifier.fillMaxWidth(),
                        border = BorderStroke(1.dp, AccentCyan.copy(alpha = 0.5f))
                    ) {
                        Text(
                            if (cfg.musicFileName.isNotEmpty()) "🎵 Nhạc: ${cfg.musicFileName}" else "📂 Chọn File Nhạc (MP3 / M4A / WAV)",
                            color = AccentCyan
                        )
                    }
                }

                Text("10 Hiệu Ứng Mod Giọng (đổi trực tiếp khi đang nói):", color = TextMuted, fontSize = 11.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    VoiceChangerPreset.entries.forEach { p ->
                        FilterChip(
                            selected = cfg.voicePreset == p,
                            onClick = { StudioController.selectPreset(p) },
                            label = { Text(p.labelVi, fontSize = 11.5.sp) },
                            colors = chipColors(AccentPurple)
                        )
                    }
                }

                Text("Độ lớn Mic: +${cfg.micGainDb.toInt()} dB", color = Color.White, fontSize = 12.sp)
                Slider(
                    value = cfg.micGainDb,
                    onValueChange = { v -> StudioController.updateSettings { it.copy(micGainDb = v) } },
                    valueRange = 0f..1000f,
                    colors = SliderDefaults.colors(thumbColor = AccentCyan, activeTrackColor = AccentCyan)
                )

                Text("Độ Vang / Hang Động: ${(cfg.reverbAmount * 100).toInt()}%", color = Color.White, fontSize = 12.sp)
                Slider(
                    value = cfg.reverbAmount,
                    onValueChange = { v -> StudioController.updateSettings { it.copy(reverbAmount = v) } },
                    valueRange = 0f..2f,
                    colors = SliderDefaults.colors(thumbColor = AccentPurple, activeTrackColor = AccentPurple)
                )

                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    StereoEarMode.entries.forEach { sm ->
                        FilterChip(
                            selected = cfg.stereoMode == sm,
                            onClick = { StudioController.updateSettings { it.copy(stereoMode = sm) } },
                            label = { Text(sm.labelVi, fontSize = 11.sp) },
                            colors = chipColors(AccentGreen)
                        )
                    }
                }
            }
        }

        // Fake Cam card
        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("📷 Fake Cam / Video Stream (WebRTC + DAVE E2EE)", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    FakeCamSourceType.entries.forEach { ct ->
                        FilterChip(
                            selected = cfg.fakeCamType == ct,
                            onClick = { StudioController.updateSettings { it.copy(fakeCamType = ct) } },
                            label = { Text(ct.labelVi, fontSize = 11.5.sp) },
                            colors = chipColors(Color(0xFFEC4899))
                        )
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(onClick = { imagePicker.launch("image/*") }, modifier = Modifier.weight(1f)) {
                        Text("🖼️ Chọn Ảnh", fontSize = 12.sp, color = AccentCyan)
                    }
                    OutlinedButton(onClick = { videoPicker.launch("video/*") }, modifier = Modifier.weight(1f)) {
                        Text("🎬 Chọn Video MP4", fontSize = 12.sp, color = AccentPurple)
                    }
                }
                if (cfg.fakeCamMediaName.isNotEmpty()) {
                    Text("Nguồn đã chọn: ${cfg.fakeCamMediaName}", color = AccentGreen, fontSize = 11.5.sp)
                }
            }
        }

        // Start/Stop CTA + Mic meter
        if (st.isVoiceActive) {
            LinearProgressIndicator(
                progress = { st.micLevel.coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(4.dp)),
                color = AccentGreen,
                trackColor = Color(0xFF1E293B)
            )
        }
        Button(
            onClick = {
                if (st.isVoiceActive) StudioController.stopVoiceStudio()
                else StudioController.startVoiceStudio(ctx)
            },
            modifier = Modifier.fillMaxWidth().height(52.dp),
            shape = RoundedCornerShape(14.dp),
            colors = ButtonDefaults.buttonColors(containerColor = if (st.isVoiceActive) AccentRed else Color(0xFF059669))
        ) {
            Text(
                if (st.isVoiceActive) "⏹ NGẮT VOICE STUDIO & FAKE CAM" else "🔥 BẮT ĐẦU PHÁT VÀO PHÒNG VOICE",
                color = Color.White,
                fontWeight = FontWeight.ExtraBold,
                fontSize = 14.sp
            )
        }

        // Live logs card
        Card(
            colors = CardDefaults.cardColors(containerColor = Color(0xFF020617)),
            border = BorderStroke(1.dp, CardBorder),
            shape = RoundedCornerShape(14.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(12.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Text("📟 Nhật Ký Voice (${st.logs.size})", color = TextMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Copy", color = AccentCyan, fontSize = 12.sp, modifier = Modifier.clickable {
                            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                            cm?.setPrimaryClip(ClipData.newPlainText("logs", st.logs.joinToString("\n")))
                            Toast.makeText(ctx, "Đã copy nhật ký!", Toast.LENGTH_SHORT).show()
                        })
                        Text("Xóa", color = AccentRed, fontSize = 12.sp, modifier = Modifier.clickable {
                            StudioController.clearLogs()
                        })
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(
                    st.logs.takeLast(12).joinToString("\n").ifEmpty { "Chưa có nhật ký." },
                    color = Color(0xFFCBD5E1),
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace
                )
            }
        }
    }
}

@Composable
private fun FakeGameTab(licState: LicenseUiState, st: StudioUiState) {
    val scope = rememberCoroutineScope()
    var presets by remember { mutableStateOf(RemoteFeatureVault.latestGamePresets) }

    LaunchedEffect(Unit) {
        if (licState.hasFeature(FeatureScope.FAKE_GAME)) {
            LicenseManager.authorizeFeature(FeatureScope.FAKE_GAME)
            presets = RemoteFeatureVault.latestGamePresets
        }
    }

    Column(modifier = Modifier.fillMaxSize().imePadding().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("🎮 Fake Chơi Game (Rich Presence)", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp)
        if (!licState.hasFeature(FeatureScope.FAKE_GAME)) {
            LockedFeatureBanner("Fake Chơi Game")
            return
        }
        if (st.activeGamePresetId != null) {
            Button(
                onClick = { StudioController.applyFakeGamePreset(null) },
                colors = ButtonDefaults.buttonColors(containerColor = AccentRed),
                modifier = Modifier.fillMaxWidth()
            ) {
                Text("⏹ Tắt Trạng Thái Fake Game", color = Color.White, fontWeight = FontWeight.Bold)
            }
        }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.weight(1f)) {
            items(presets, key = { it.id }) { gp ->
                val active = st.activeGamePresetId == gp.id
                Card(
                    colors = CardDefaults.cardColors(containerColor = CardDark),
                    border = BorderStroke(1.dp, if (active) AccentGreen else CardBorder),
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.fillMaxWidth().clickable { StudioController.applyFakeGamePreset(gp) }
                ) {
                    Row(
                        modifier = Modifier.padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(gp.name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                            Text("${gp.details ?: ""} • ${gp.state ?: ""}", color = TextMuted, fontSize = 11.5.sp)
                        }
                        Text(
                            if (active) "🟢 ĐANG BẬT" else "Bật",
                            color = if (active) AccentGreen else AccentCyan,
                            fontWeight = FontWeight.Bold,
                            fontSize = 12.sp
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SupportTab(licState: LicenseUiState) {
    val supState by SupportChatManager.state.collectAsState()
    val scope = rememberCoroutineScope()
    var aiMode by remember { mutableStateOf(true) }
    var input by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        if (licState.hasFeature(FeatureScope.SUPPORT)) {
            SupportChatManager.refreshSupportState()
        }
    }

    Column(modifier = Modifier.fillMaxSize().imePadding().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("🎧 Hỗ Trợ Trực Tuyến & AI", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            FilterChip(
                selected = aiMode,
                onClick = { aiMode = true },
                label = { Text("🤖 Trợ Lý AI (Gemini 3.5 Lite)") },
                colors = chipColors(AccentPurple),
                modifier = Modifier.weight(1f)
            )
            FilterChip(
                selected = !aiMode,
                onClick = {
                    aiMode = false
                    scope.launch { SupportChatManager.refreshSupportState() }
                },
                label = { Text("👨‍💻 Nhân Viên Support") },
                colors = chipColors(AccentCyan),
                modifier = Modifier.weight(1f)
            )
        }

        LazyColumn(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (aiMode) {
                items(supState.aiMessages, key = { it.id }) { m ->
                    ChatBubble(isUser = m.isUser, sender = if (m.isUser) "Bạn" else "🤖 AI Support", text = m.text)
                }
            } else {
                items(supState.messages, key = { it.msg_id }) { m ->
                    ChatBubble(
                        isUser = m.sender_role == "user",
                        sender = m.sender_name ?: m.sender_role,
                        text = m.content ?: ""
                    )
                }
            }
        }

        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = input,
                onValueChange = { input = it },
                placeholder = { Text(if (aiMode) "Hỏi AI về Key hoặc cách dùng..." else "Nhắn cho Nhân Viên Support...", color = TextMuted) },
                colors = darkFieldColors(),
                modifier = Modifier.weight(1f),
                singleLine = true
            )
            Button(
                onClick = {
                    val txt = input
                    input = ""
                    scope.launch {
                        if (aiMode) SupportChatManager.sendAiPrompt(txt)
                        else SupportChatManager.createOrSendStaffMessage(txt)
                    }
                },
                enabled = !supState.isSending && input.isNotBlank(),
                colors = ButtonDefaults.buttonColors(containerColor = AccentCyan)
            ) {
                Text("Gửi", color = Color.Black, fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
private fun ChatBubble(isUser: Boolean, sender: String, text: String) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = if (isUser) Alignment.End else Alignment.Start
    ) {
        Text(sender, color = TextMuted, fontSize = 10.5.sp, modifier = Modifier.padding(horizontal = 4.dp))
        Card(
            colors = CardDefaults.cardColors(containerColor = if (isUser) Color(0xFF1D4ED8) else Color(0xFF1E293B)),
            shape = RoundedCornerShape(14.dp)
        ) {
            Text(text, color = Color.White, fontSize = 13.sp, modifier = Modifier.padding(10.dp))
        }
    }
}

@Composable
private fun InfoOtaTab(licState: LicenseUiState) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var otaMsg by remember { mutableStateOf("") }
    var questDialogTab by remember { mutableStateOf<Int?>(null) }
    val dateFmt = remember { SimpleDateFormat("dd/MM/yyyy HH:mm", Locale.getDefault()) }

    val openTab = questDialogTab
    if (openTab != null) {
        InviteQuestDialog(
            isLoggedIn = true,
            initialTab = openTab,
            onDismiss = { questDialogTab = null }
        )
    }

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("⚙️ Thông Tin Key & Cập Nhật OTA", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp)

        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, CardBorder),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("🔑 Key: ${licState.licenseKey}", color = AccentCyan, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                Text("🧩 Gói chức năng: ${licState.allowedFeaturesLabel}", color = Color.White, fontSize = 13.sp)
                val expTxt = licState.expiresAtMs?.let { dateFmt.format(Date(it)) } ?: "Không giới hạn"
                Text("⏳ Hết hạn: $expTxt", color = AccentAmber, fontSize = 13.sp)
                Text("📱 Bản Android: v${BuildConfig.VERSION_NAME} (Build #${BuildConfig.VERSION_CODE}) • Bản vá OTA #${licState.appliedOtaRevision}", color = TextMuted, fontSize = 12.sp)
            }
        }

        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, AccentCyan.copy(alpha = 0.45f)),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("🎁 Nhiệm Vụ Mời Bạn • Top Tuần • Giftcode", color = AccentCyan, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                Text("Mời bạn nhận +1 giờ/người, đua Top 1-2-3 tuần nhận Giftcode qua Gmail hoặc nhập Giftcode cộng thẳng vào Key hiện tại.", color = TextMuted, fontSize = 12.sp)
                Button(
                    onClick = { questDialogTab = 0 },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0284C7))
                ) {
                    Text("🔗 Tạo Link Mời & Nhận +1 Giờ Ngay", color = Color.White, fontWeight = FontWeight.Bold)
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = { questDialogTab = 1 },
                        modifier = Modifier.weight(1f),
                        border = BorderStroke(1.dp, AccentAmber.copy(alpha = 0.65f))
                    ) {
                        Text("🏆 Top Mời Tuần", color = AccentAmber, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                    }
                    OutlinedButton(
                        onClick = { questDialogTab = 2 },
                        modifier = Modifier.weight(1f),
                        border = BorderStroke(1.dp, AccentPurple.copy(alpha = 0.65f))
                    ) {
                        Text("🎟️ Nhập Giftcode", color = AccentPurple, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                    }
                }
            }
        }

        Card(
            colors = CardDefaults.cardColors(containerColor = CardDark),
            border = BorderStroke(1.dp, AccentGreen.copy(alpha = 0.4f)),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("🚀 Cập Nhật Nóng (Live OTA)", color = AccentGreen, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                Text("Tự cập nhật cấu hình Voice, DSP, danh sách Game & bản vá lỗi trực tiếp từ Cloudflare mà không cần xóa App.", color = TextMuted, fontSize = 12.sp)
                Button(
                    onClick = {
                        scope.launch {
                            otaMsg = "Đang kiểm tra bản vá..."
                            LicenseManager.checkOtaUpdate()
                            otaMsg = LicenseManager.applyOtaHotfix()
                            Toast.makeText(ctx, otaMsg, Toast.LENGTH_LONG).show()
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = AccentGreen)
                ) {
                    Text("⚡ Kiểm Tra & Cập Nhật Ngay", color = Color.White, fontWeight = FontWeight.Bold)
                }
                if (otaMsg.isNotEmpty()) {
                    Text(otaMsg, color = AccentCyan, fontSize = 12.sp)
                }
            }
        }

        OutlinedButton(
            onClick = {
                StudioController.stopVoiceStudio()
                DiscordOverlayService.stop(ctx)
                LicenseManager.forceLogout("Đã đăng xuất License Key.")
            },
            modifier = Modifier.fillMaxWidth(),
            border = BorderStroke(1.dp, AccentRed.copy(alpha = 0.7f))
        ) {
            Text("🚪 Đăng Xuất License Key", color = AccentRed, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun LockedFeatureBanner(name: String) {
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF1F1218)),
        border = BorderStroke(1.dp, AccentRed.copy(alpha = 0.5f)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Text("🔒 Chức năng đang bị khóa: $name", color = AccentRed, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            Spacer(Modifier.height(4.dp))
            Text("Key của bạn chưa mở gói chức năng này. Hãy liên hệ Support hoặc nâng cấp Key để mở khóa tức thì.", color = TextMuted, fontSize = 12.sp)
        }
    }
}

@Composable
private fun darkFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = Color.White,
    unfocusedTextColor = Color.White,
    focusedBorderColor = AccentCyan,
    unfocusedBorderColor = CardBorder,
    cursorColor = AccentCyan
)

@Composable
private fun chipColors(selectedColor: Color = AccentCyan) = FilterChipDefaults.filterChipColors(
    selectedContainerColor = selectedColor.copy(alpha = 0.25f),
    selectedLabelColor = Color.White,
    containerColor = Color(0xFF1E293B),
    labelColor = TextMuted
)

private fun postDecoySystemNotifications(context: Context, payload: DecoyNotificationPayload) {
    try {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val channelId = "qt_decoy_alert_v1"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                channelId,
                "Cảnh Báo Hệ Thống",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Thông báo cảnh báo từ quản trị viên"
                enableVibration(true)
            }
            nm.createNotificationChannel(ch)
        }
        val count = payload.count.coerceIn(1, 5)
        val baseId = (System.currentTimeMillis() % 100000L).toInt() + 7000
        for (i in 0 until count) {
            val notif = NotificationCompat.Builder(context, channelId)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentTitle(payload.title)
                .setContentText(payload.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(payload.body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setAutoCancel(true)
                .build()
            nm.notify(baseId + i, notif)
        }
    } catch (_: Exception) {
    }
}

private fun queryDisplayName(context: Context, uri: Uri): String? {
    return try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    } catch (_: Exception) {
        uri.lastPathSegment
    }
}
