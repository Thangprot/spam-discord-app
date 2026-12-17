package com.quocthang.discord.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.quocthang.discord.security.InviteQuestManager
import com.quocthang.discord.security.InviteQuestUiState
import kotlinx.coroutines.launch

@Composable
fun InviteQuestDialog(
    isLoggedIn: Boolean,
    initialTab: Int = 0,
    onDismiss: () -> Unit
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val q by InviteQuestManager.state.collectAsState()
    var activeTab by remember(initialTab) { mutableIntStateOf(initialTab.coerceIn(0, 2)) }
    var gmailInput by remember { mutableStateOf("") }
    var profileNameInput by remember { mutableStateOf("") }
    var profileEmailInput by remember { mutableStateOf("") }
    var giftcodeInput by remember { mutableStateOf("") }

    LaunchedEffect(isLoggedIn) {
        InviteQuestManager.clearBanners()
        InviteQuestManager.refreshStatus(isLoggedIn)
        InviteQuestManager.refreshLeaderboard()
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xFF090D16))
                .imePadding()
        ) {
            // Top Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF0F172A))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    val titleTxt = when (activeTab) {
                        1 -> "🏆 Đua Top Mời Bạn Tuần"
                        2 -> "🎟️ Nhập Giftcode Nhận Key"
                        else -> "🎁 Nhiệm Vụ Mời Bạn (+1 Giờ)"
                    }
                    val subTxt = when (activeTab) {
                        1 -> "Top 1-2-3 nhận Giftcode thưởng trực tiếp qua Gmail"
                        2 -> if (isLoggedIn) "Cộng thời gian & mở khóa chức năng vào Key đang dùng" else "Chưa có Key • Tạo & tự kích hoạt Key ngay lập tức"
                        else -> if (isLoggedIn) "Cộng trực tiếp +1 giờ vào Key đang dùng" else "Chưa có Key • Nhận Key 1 giờ qua Gmail"
                    }
                    Text(
                        titleTxt,
                        color = Color.White,
                        fontWeight = FontWeight.ExtraBold,
                        fontSize = 15.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        subTxt,
                        color = Color(0xFF38BDF8),
                        fontSize = 11.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Spacer(Modifier.width(8.dp))
                OutlinedButton(
                    onClick = onDismiss,
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                ) {
                    Text("Đóng", color = Color.White, fontSize = 12.sp)
                }
            }

            // 3-Tab Switcher
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF0B1120))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                val tabs = listOf(
                    Triple(0, "🎁 Mời (+1h)", Color(0xFF0284C7)),
                    Triple(1, "🏆 Top Tuần", Color(0xFFD97706)),
                    Triple(2, "🎟️ Giftcode", Color(0xFF9333EA))
                )
                tabs.forEach { (idx, label, activeColor) ->
                    val selected = activeTab == idx
                    Button(
                        onClick = {
                            activeTab = idx
                            InviteQuestManager.clearBanners()
                            if (idx == 1) scope.launch { InviteQuestManager.refreshLeaderboard() }
                            if (idx == 0) scope.launch { InviteQuestManager.refreshStatus(isLoggedIn) }
                        },
                        modifier = Modifier.weight(1f).height(38.dp),
                        shape = RoundedCornerShape(10.dp),
                        contentPadding = PaddingValues(horizontal = 6.dp, vertical = 4.dp),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (selected) activeColor else Color(0xFF1E293B)
                        )
                    ) {
                        Text(
                            label,
                            color = if (selected) Color.White else Color(0xFFCBD5E1),
                            fontWeight = if (selected) FontWeight.ExtraBold else FontWeight.SemiBold,
                            fontSize = 11.5.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }

            // Scrollable Body
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                when (activeTab) {
                    0 -> QuestInviteTabBody(
                        ctx = ctx,
                        q = q,
                        isLoggedIn = isLoggedIn,
                        gmailInput = gmailInput,
                        onGmailChange = { gmailInput = it },
                        onCreateInvite = {
                            scope.launch {
                                val url = InviteQuestManager.createInviteLink(isLoggedIn)
                                if (!url.isNullOrEmpty()) {
                                    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                    cm?.setPrimaryClip(ClipData.newPlainText("invite", url))
                                    Toast.makeText(ctx, "✅ Đã tạo & copy link mời!", Toast.LENGTH_SHORT).show()
                                }
                            }
                        },
                        onRefresh = { scope.launch { InviteQuestManager.refreshStatus(isLoggedIn) } },
                        onClaim = { scope.launch { InviteQuestManager.claimOneHourReward(isLoggedIn, gmailInput) } }
                    )
                    1 -> WeeklyTopTabBody(
                        q = q,
                        profileNameInput = profileNameInput,
                        onProfileNameChange = { profileNameInput = it },
                        profileEmailInput = profileEmailInput,
                        onProfileEmailChange = { profileEmailInput = it },
                        onRefreshLeaderboard = { scope.launch { InviteQuestManager.refreshLeaderboard() } },
                        onSaveProfile = {
                            scope.launch {
                                val ok = InviteQuestManager.saveWeeklyProfile(profileNameInput, profileEmailInput)
                                if (ok) {
                                    profileNameInput = ""
                                    profileEmailInput = ""
                                }
                            }
                        }
                    )
                    2 -> GiftcodeTabBody(
                        ctx = ctx,
                        q = q,
                        isLoggedIn = isLoggedIn,
                        giftcodeInput = giftcodeInput,
                        onGiftcodeChange = { giftcodeInput = it.uppercase() },
                        onRedeem = {
                            scope.launch {
                                val autoActivated = InviteQuestManager.redeemGiftcode(giftcodeInput, isLoggedIn)
                                if (autoActivated) {
                                    Toast.makeText(ctx, "🎉 Đã kích hoạt Key từ Giftcode!", Toast.LENGTH_LONG).show()
                                    onDismiss()
                                }
                            }
                        }
                    )
                }

                // Shared status banners
                if (!q.successMessage.isNullOrEmpty()) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color(0xFF052E16)),
                        border = BorderStroke(1.dp, Color(0xFF10B981)),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            q.successMessage ?: "",
                            color = Color(0xFF6EE7B7),
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.padding(12.dp)
                        )
                    }
                }
                if (!q.errorMessage.isNullOrEmpty()) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color(0xFF2B0B11)),
                        border = BorderStroke(1.dp, Color(0xFFEF4444)),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            "⚠️ ${q.errorMessage}",
                            color = Color(0xFFFCA5A5),
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.padding(12.dp)
                        )
                    }
                }
                if (activeTab == 0 && !q.warningMessage.isNullOrEmpty()) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color(0xFF271A06)),
                        border = BorderStroke(1.dp, Color(0xFFF59E0B)),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            q.warningMessage ?: "",
                            color = Color(0xFFFCD34D),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.padding(12.dp)
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun QuestInviteTabBody(
    ctx: Context,
    q: InviteQuestUiState,
    isLoggedIn: Boolean,
    gmailInput: String,
    onGmailChange: (String) -> Unit,
    onCreateInvite: () -> Unit,
    onRefresh: () -> Unit,
    onClaim: () -> Unit
) {
    // Banner card
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, Color(0xFF38BDF8).copy(alpha = 0.35f)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("🌟 Server: ${q.serverName}", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            Text(q.description, color = Color(0xFFCBD5E1), fontSize = 12.sp, lineHeight = 17.sp)
            Text(
                "🛡️ Tối đa +1 giờ / lần nhận • Xác thực trực tiếp qua Bot Discord trên Cloudflare",
                color = Color(0xFF34D399),
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold
            )
        }
    }

    if (!q.enabled && !q.isLoading) {
        Card(
            colors = CardDefaults.cardColors(containerColor = Color(0xFF1F1218)),
            border = BorderStroke(1.dp, Color(0xFFF59E0B).copy(alpha = 0.5f)),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp)) {
                Text("⏸ Nhiệm vụ đang tạm đóng", color = Color(0xFFF59E0B), fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(4.dp))
                Text(q.errorMessage ?: "Admin chưa bật chức năng nhiệm vụ mời bạn.", color = Color(0xFFCBD5E1), fontSize = 12.sp)
            }
        }
        return
    }

    // Step 1: Invite Link
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, Color(0xFF1F2937)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("BƯỚC 1 • LINK MỜI DISCORD RIÊNG", color = Color(0xFF38BDF8), fontWeight = FontWeight.Bold, fontSize = 12.sp)
            if (q.inviteActive && q.inviteUrl.isNotEmpty()) {
                Text(
                    q.inviteUrl,
                    color = Color(0xFF34D399),
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.Bold,
                    fontSize = 13.5.sp
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    Button(
                        onClick = {
                            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                            cm?.setPrimaryClip(ClipData.newPlainText("invite", q.inviteUrl))
                            Toast.makeText(ctx, "✅ Đã copy link mời Discord!", Toast.LENGTH_SHORT).show()
                        },
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF4F46E5))
                    ) {
                        Text("📋 Copy Link", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                    }
                    Button(
                        onClick = {
                            val share = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, "Tham gia Server Discord ${q.serverName}: ${q.inviteUrl}")
                            }
                            ctx.startActivity(Intent.createChooser(share, "Chia sẻ link mời"))
                        },
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF9333EA))
                    ) {
                        Text("📤 Chia Sẻ", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                    }
                }
            } else {
                Text(
                    "Bấm nút bên dưới để Bot Discord tạo đường link mời riêng gắn với thiết bị của bạn.",
                    color = Color(0xFF94A3B8),
                    fontSize = 12.sp
                )
                Button(
                    onClick = onCreateInvite,
                    enabled = !q.isCreatingInvite,
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0284C7))
                ) {
                    if (q.isCreatingInvite) {
                        CircularProgressIndicator(color = Color.White, modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text("🔗 TẠO LINK MỜI DISCORD NGAY", color = Color.White, fontWeight = FontWeight.Bold)
                }
            }
        }
    }

    // Step 2: Progress stats
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, Color(0xFF1F2937)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("BƯỚC 2 • TIẾN ĐỘ MỜI BẠN", color = Color(0xFFA855F7), fontWeight = FontWeight.Bold, fontSize = 12.sp)
                OutlinedButton(
                    onClick = onRefresh,
                    enabled = !q.isLoading
                ) {
                    Text(if (q.isLoading) "Đang kiểm tra..." else "🔄 Kiểm tra lượt mời", color = Color(0xFF38BDF8), fontSize = 11.5.sp)
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                QuestStatBox("Đã mời", "${q.totalUses}", Color(0xFF38BDF8), Modifier.weight(1f))
                QuestStatBox("Đã nhận", "${q.claimedUses}h", Color(0xFF10B981), Modifier.weight(1f))
                QuestStatBox("Chờ nhận", "${q.availableClaims}", Color(0xFFF59E0B), Modifier.weight(1f))
                QuestStatBox("Hôm nay", "${q.dailyUsed}/${q.dailyLimit}", Color(0xFFA855F7), Modifier.weight(1f))
            }

            if (!isLoggedIn && q.hasIssuedKey && q.issuedKeyMasked.isNotEmpty()) {
                Text(
                    "📧 Key nhiệm vụ (${q.issuedKeyMasked}) đã gửi về Gmail ${q.emailMasked}. Hãy mở Gmail lấy Key nhập vào App!",
                    color = Color(0xFF34D399),
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold
                )
            }
        }
    }

    // Step 3: Claim +1h
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, if (q.availableClaims >= 1) Color(0xFF10B981) else Color(0xFF1F2937)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("BƯỚC 3 • NHẬN THƯỞNG (+1 GIỜ / LẦN)", color = Color(0xFF10B981), fontWeight = FontWeight.Bold, fontSize = 12.sp)
            if (q.availableClaims >= 1) {
                if (!isLoggedIn && q.needsEmailForNewKey) {
                    Text(
                        "🎉 Bạn đã mời được người đầu tiên! Nhập Gmail của bạn để hệ thống tự động tạo Key 1 giờ và gửi về Gmail:",
                        color = Color.White,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                    OutlinedTextField(
                        value = gmailInput,
                        onValueChange = onGmailChange,
                        label = { Text("Nhập địa chỉ Gmail (@gmail.com)", color = Color(0xFF94A3B8)) },
                        singleLine = true,
                        colors = questFieldColors(),
                        modifier = Modifier.fillMaxWidth()
                    )
                } else {
                    Text(
                        if (isLoggedIn) "🎉 Bạn có ${q.availableClaims} lượt mời hợp lệ! Bấm bên dưới để cộng thẳng +1 giờ vào Key hiện tại."
                        else "🎉 Bạn có ${q.availableClaims} lượt mời mới! Bấm bên dưới để cộng thêm +1 giờ vào Key đã gửi qua Gmail.",
                        color = Color.White,
                        fontSize = 12.5.sp
                    )
                }

                if (q.cooldownLeftSec > 0) {
                    Text("⏳ Chờ ${q.cooldownLeftSec} giây rồi bấm Kiểm tra lại để nhận lượt tiếp theo.", color = Color(0xFFF59E0B), fontSize = 11.5.sp)
                }

                Button(
                    onClick = onClaim,
                    enabled = !q.isClaiming && q.cooldownLeftSec == 0,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF059669))
                ) {
                    if (q.isClaiming) {
                        CircularProgressIndicator(color = Color.White, modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(
                        if (!isLoggedIn && q.needsEmailForNewKey) "📧 NHẬN KEY 1 GIỜ QUA GMAIL NGAY" else "⚡ CỘNG +1 GIỜ VÀO KEY NGAY",
                        color = Color.White,
                        fontWeight = FontWeight.ExtraBold
                    )
                }
            } else {
                Text(
                    "Chia sẻ link mời ở Bước 1 cho bạn bè vào Server Discord. Khi có ít nhất 1 người vào Server, bấm 'Kiểm tra lượt mời' để nhận +1 giờ!",
                    color = Color(0xFF94A3B8),
                    fontSize = 12.sp
                )
            }
        }
    }
}

@Composable
private fun WeeklyTopTabBody(
    q: InviteQuestUiState,
    profileNameInput: String,
    onProfileNameChange: (String) -> Unit,
    profileEmailInput: String,
    onProfileEmailChange: (String) -> Unit,
    onRefreshLeaderboard: () -> Unit,
    onSaveProfile: () -> Unit
) {
    // Prize Banner Card
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, Color(0xFFF59E0B).copy(alpha = 0.55f)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("🏆 ĐUA TOP MỜI BẠN TUẦN", color = Color(0xFFFBBF24), fontWeight = FontWeight.ExtraBold, fontSize = 14.sp)
                    if (q.weekLabel.isNotEmpty()) {
                        Text("📅 ${q.weekLabel}", color = Color(0xFF94A3B8), fontSize = 11.5.sp)
                    }
                }
                OutlinedButton(
                    onClick = onRefreshLeaderboard,
                    enabled = !q.isLoadingLeaderboard,
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                ) {
                    Text(if (q.isLoadingLeaderboard) "Đang tải..." else "🔄 Làm mới", color = Color(0xFF38BDF8), fontSize = 11.sp)
                }
            }

            if (q.weeklyPrizes.isNotEmpty()) {
                q.weeklyPrizes.forEach { p ->
                    val medal = when (p.rank) {
                        1 -> "🥇"
                        2 -> "🥈"
                        else -> "🥉"
                    }
                    val accent = when (p.rank) {
                        1 -> Color(0xFFFBBF24)
                        2 -> Color(0xFFCBD5E1)
                        else -> Color(0xFFFB923C)
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(Color(0xFF020617), RoundedCornerShape(10.dp))
                            .padding(horizontal = 10.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                "$medal ${p.label ?: "Top ${p.rank}"}",
                                color = accent,
                                fontWeight = FontWeight.Bold,
                                fontSize = 12.5.sp
                            )
                            Text(
                                p.features_label ?: "Full Tính Năng",
                                color = Color(0xFF94A3B8),
                                fontSize = 10.5.sp
                            )
                        }
                        Text(
                            p.duration_label ?: "",
                            color = Color(0xFF34D399),
                            fontWeight = FontWeight.ExtraBold,
                            fontSize = 12.5.sp
                        )
                    }
                }
            } else {
                Text("Đang tải cơ cấu giải thưởng Top 1 - 2 - 3 từ Admin...", color = Color(0xFF94A3B8), fontSize = 12.sp)
            }

            Text(
                "📌 Tối thiểu ${q.minInvitesForPrize} lượt mời hợp lệ/tuần để đủ điều kiện nhận Giftcode qua Gmail.",
                color = Color(0xFF38BDF8),
                fontSize = 11.sp
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                val myRankVal = q.myRank
                Text(
                    if (myRankVal != null && myRankVal > 0) "📍 Hạng tuần này: #$myRankVal" else "📍 Bạn chưa lên bảng tuần này",
                    color = Color(0xFF38BDF8),
                    fontWeight = FontWeight.Bold,
                    fontSize = 11.5.sp
                )
                Text(
                    "${q.myWeeklyInvites} lượt mời hợp lệ",
                    color = Color(0xFF34D399),
                    fontWeight = FontWeight.Bold,
                    fontSize = 11.5.sp
                )
            }
        }
    }

    // Chỉ hiện khung đăng ký Tên & Gmail ĐÚNG 1 LẦN — lưu xong khóa cứng và ẩn hoàn toàn!
    if (!q.profileLocked) {
        Card(
            colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
            border = BorderStroke(1.dp, Color(0xFFF59E0B).copy(alpha = 0.45f)),
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    "📧 ĐĂNG KÝ TÊN & GMAIL NHẬN GIẢI (CHỈ 1 LẦN)",
                    color = Color(0xFF38BDF8),
                    fontWeight = FontWeight.ExtraBold,
                    fontSize = 12.sp
                )
                Text(
                    "⚠️ Tên hiển thị và Gmail chỉ được đặt duy nhất 1 lần, sau khi lưu sẽ khóa vĩnh viễn và ẩn mục này!",
                    color = Color(0xFFFBBF24),
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold
                )

                OutlinedTextField(
                    value = profileNameInput,
                    onValueChange = onProfileNameChange,
                    label = { Text("Tên hiển thị trên BXH (VD: ThangPro)", color = Color(0xFF94A3B8)) },
                    singleLine = true,
                    colors = questFieldColors(),
                    modifier = Modifier.fillMaxWidth()
                )
                if (q.hasPrizeEmail) {
                    Text(
                        "🔒 Gmail đã cố định: ${q.myEmailMasked}",
                        color = Color(0xFF34D399),
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Bold
                    )
                } else {
                    OutlinedTextField(
                        value = profileEmailInput,
                        onValueChange = onProfileEmailChange,
                        label = { Text("Gmail nhận Giftcode Top (@gmail.com)", color = Color(0xFF94A3B8)) },
                        singleLine = true,
                        colors = questFieldColors(),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
                val canLockProfile = profileNameInput.trim().length >= 2 &&
                    (q.hasPrizeEmail || profileEmailInput.trim().isNotEmpty())
                Button(
                    onClick = onSaveProfile,
                    enabled = !q.isSavingProfile && canLockProfile,
                    modifier = Modifier.fillMaxWidth().height(44.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0284C7))
                ) {
                    if (q.isSavingProfile) {
                        CircularProgressIndicator(color = Color.White, modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text("🔒 XÁC NHẬN & KHÓA TÊN + GMAIL (1 LẦN)", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                }
            }
        }
    }

    // Leaderboard Top 10 List
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, Color(0xFF1F2937)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("📊 BẢNG XẾP HẠNG TUẦN NÀY", color = Color(0xFF38BDF8), fontWeight = FontWeight.Bold, fontSize = 12.sp)
            if (q.leaderboardRows.isEmpty()) {
                Text(
                    "Chưa có ai lên bảng xếp hạng tuần này. Hãy là người đầu tiên mời bạn để chiếm Top 1!",
                    color = Color(0xFF94A3B8),
                    fontSize = 12.sp
                )
            } else {
                q.leaderboardRows.forEach { row ->
                    val isMe = row.is_me == true
                    val badge = when (row.rank) {
                        1 -> "🥇"
                        2 -> "🥈"
                        3 -> "🥉"
                        else -> "#${row.rank}"
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(
                                if (isMe) Color(0xFF0C2D48) else Color(0xFF020617),
                                RoundedCornerShape(10.dp)
                            )
                            .padding(horizontal = 10.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.weight(1f)
                        ) {
                            Text(
                                badge,
                                color = Color(0xFFFBBF24),
                                fontWeight = FontWeight.ExtraBold,
                                fontSize = 14.sp,
                                modifier = Modifier.width(34.dp)
                            )
                            Column {
                                val nameTxt = (row.display_name?.takeIf { it.isNotEmpty() } ?: "Người chơi #${row.rank}") +
                                    if (isMe) " (Bạn)" else ""
                                Text(
                                    nameTxt,
                                    color = if (isMe) Color(0xFF38BDF8) else Color.White,
                                    fontWeight = if (isMe || row.rank <= 3) FontWeight.Bold else FontWeight.Medium,
                                    fontSize = 12.5.sp
                                )
                                if (row.awarded == true) {
                                    Text("🎁 Đã trao Giftcode qua Gmail", color = Color(0xFF34D399), fontSize = 10.sp)
                                }
                            }
                        }
                        Text(
                            "${row.valid_invites ?: 0} mời",
                            color = Color(0xFF34D399),
                            fontWeight = FontWeight.ExtraBold,
                            fontSize = 13.sp
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun GiftcodeTabBody(
    ctx: Context,
    q: InviteQuestUiState,
    isLoggedIn: Boolean,
    giftcodeInput: String,
    onGiftcodeChange: (String) -> Unit,
    onRedeem: () -> Unit
) {
    Card(
        colors = CardDefaults.cardColors(containerColor = Color(0xFF111827)),
        border = BorderStroke(1.dp, Color(0xFFA855F7).copy(alpha = 0.55f)),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("🎟️ ĐỔI MÃ GIFTCODE QUỐC THẮNG STUDIO", color = Color(0xFFC084FC), fontWeight = FontWeight.ExtraBold, fontSize = 14.sp)
            Text(
                if (isLoggedIn)
                    "Nhập mã Giftcode thưởng Top Tuần (gửi qua Gmail) hoặc Giftcode sự kiện từ Admin. Hệ thống sẽ cộng trực tiếp thời gian & mở thêm chức năng vào Key đang dùng!"
                else
                    "Nhập mã Giftcode thưởng Top Tuần (gửi qua Gmail) hoặc Giftcode sự kiện từ Admin. Hệ thống sẽ tự động cấp Key mới và KÍCH HOẠT APP ngay lập tức!",
                color = Color(0xFFCBD5E1),
                fontSize = 12.sp,
                lineHeight = 17.sp
            )

            OutlinedTextField(
                value = giftcodeInput,
                onValueChange = onGiftcodeChange,
                label = { Text("Nhập mã Giftcode (VD: TOP1-XXXX-XXXX)", color = Color(0xFF94A3B8)) },
                singleLine = true,
                colors = questFieldColors(),
                modifier = Modifier.fillMaxWidth()
            )

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(
                    onClick = {
                        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                        val clip = cm?.primaryClip?.getItemAt(0)?.text?.toString()?.trim()
                        if (!clip.isNullOrEmpty()) {
                            onGiftcodeChange(clip.uppercase())
                            Toast.makeText(ctx, "📋 Đã dán mã Giftcode!", Toast.LENGTH_SHORT).show()
                        }
                    },
                    modifier = Modifier.weight(1f),
                    border = BorderStroke(1.dp, Color(0xFFA855F7).copy(alpha = 0.6f))
                ) {
                    Text("📋 Dán Mã", color = Color(0xFFC084FC), fontWeight = FontWeight.Bold, fontSize = 12.sp)
                }
                Button(
                    onClick = onRedeem,
                    enabled = !q.isRedeemingGiftcode && giftcodeInput.trim().length >= 4,
                    modifier = Modifier.weight(1.7f),
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF9333EA))
                ) {
                    if (q.isRedeemingGiftcode) {
                        CircularProgressIndicator(color = Color.White, modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(
                        if (isLoggedIn) "⚡ CỘNG VÀO KEY" else "🔓 ĐỔI & MỞ APP",
                        color = Color.White,
                        fontWeight = FontWeight.ExtraBold,
                        fontSize = 12.5.sp
                    )
                }
            }

            Text(
                "🛡️ Bảo mật Cloudflare: Giftcode giải Top Tuần khóa cứng theo thiết bị trúng giải; nhập sai quá 5 lần sẽ tự khóa 15 phút chống dò mã.",
                color = Color(0xFF94A3B8),
                fontSize = 11.sp,
                lineHeight = 15.sp
            )
        }
    }
}

@Composable
private fun questFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = Color.White,
    unfocusedTextColor = Color.White,
    focusedBorderColor = Color(0xFF38BDF8),
    unfocusedBorderColor = Color(0xFF334155),
    cursorColor = Color(0xFF38BDF8)
)

@Composable
private fun QuestStatBox(label: String, value: String, color: Color, modifier: Modifier) {
    Column(
        modifier = modifier
            .background(Color(0xFF020617), RoundedCornerShape(10.dp))
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(value, color = color, fontWeight = FontWeight.ExtraBold, fontSize = 13.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(label, color = Color(0xFF94A3B8), fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
