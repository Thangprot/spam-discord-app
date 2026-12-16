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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.quocthang.discord.security.InviteQuestManager
import kotlinx.coroutines.launch

@Composable
fun InviteQuestDialog(
    isLoggedIn: Boolean,
    onDismiss: () -> Unit
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val q by InviteQuestManager.state.collectAsState()
    var gmailInput by remember { mutableStateOf("") }

    LaunchedEffect(isLoggedIn) {
        InviteQuestManager.refreshStatus(isLoggedIn)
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
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF0F172A))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        "🎁 Nhiệm Vụ Mời Bạn (+1 Giờ)",
                        color = Color.White,
                        fontWeight = FontWeight.ExtraBold,
                        fontSize = 16.sp
                    )
                    Text(
                        if (isLoggedIn) "Cộng trực tiếp +1 giờ vào Key đang dùng" else "Chưa có Key • Nhận Key 1 giờ qua Gmail",
                        color = Color(0xFF38BDF8),
                        fontSize = 11.5.sp
                    )
                }
                OutlinedButton(onClick = onDismiss) {
                    Text("Đóng", color = Color.White, fontSize = 12.sp)
                }
            }

            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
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
                } else {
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
                                    onClick = {
                                        scope.launch {
                                            val url = InviteQuestManager.createInviteLink(isLoggedIn)
                                            if (!url.isNullOrEmpty()) {
                                                val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                                cm?.setPrimaryClip(ClipData.newPlainText("invite", url))
                                                Toast.makeText(ctx, "✅ Đã tạo & copy link mời!", Toast.LENGTH_SHORT).show()
                                            }
                                        }
                                    },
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
                                    onClick = { scope.launch { InviteQuestManager.refreshStatus(isLoggedIn) } },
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
                                        onValueChange = { gmailInput = it },
                                        label = { Text("Nhập địa chỉ Gmail (@gmail.com)", color = Color(0xFF94A3B8)) },
                                        singleLine = true,
                                        colors = OutlinedTextFieldDefaults.colors(
                                            focusedTextColor = Color.White,
                                            unfocusedTextColor = Color.White,
                                            focusedBorderColor = Color(0xFF38BDF8),
                                            unfocusedBorderColor = Color(0xFF334155)
                                        ),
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
                                    onClick = { scope.launch { InviteQuestManager.claimOneHourReward(isLoggedIn, gmailInput) } },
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

                if (!q.successMessage.isNullOrEmpty()) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color(0xFF052E16)),
                        border = BorderStroke(1.dp, Color(0xFF10B981)),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(q.successMessage ?: "", color = Color(0xFF6EE7B7), fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(12.dp))
                    }
                }
                if (!q.errorMessage.isNullOrEmpty()) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color(0xFF2B0B11)),
                        border = BorderStroke(1.dp, Color(0xFFEF4444)),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("⚠️ ${q.errorMessage}", color = Color(0xFFFCA5A5), fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(12.dp))
                    }
                }
                if (!q.warningMessage.isNullOrEmpty()) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color(0xFF271A06)),
                        border = BorderStroke(1.dp, Color(0xFFF59E0B)),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(q.warningMessage ?: "", color = Color(0xFFFCD34D), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(12.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun QuestStatBox(label: String, value: String, color: Color, modifier: Modifier) {
    Column(
        modifier = modifier
            .background(Color(0xFF020617), RoundedCornerShape(10.dp))
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(value, color = color, fontWeight = FontWeight.ExtraBold, fontSize = 14.sp)
        Text(label, color = Color(0xFF94A3B8), fontSize = 10.sp)
    }
}
