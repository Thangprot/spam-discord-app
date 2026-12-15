package com.quocthang.discord.ui

import android.annotation.SuppressLint
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

/**
 * In-app WebView login helper that loads the remote-delivered login origin from Cloudflare Vault
 * so the user can sign in once to bind their own account seamlessly without leaving the app.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun DiscordWebLoginDialog(
    loginUrl: String,
    authHeaderName: String,
    onTokenCaptured: (String) -> Unit,
    onDismiss: () -> Unit
) {
    var capturedOnce by remember { mutableStateOf(false) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xFF090D16))
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF0F172A))
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        "Đăng Nhập Tài Khoản",
                        color = Color.White,
                        fontWeight = FontWeight.Bold,
                        fontSize = 15.sp
                    )
                    Text(
                        "Đăng nhập 1 lần để tự động đồng bộ Menu Nổi với phòng Voice",
                        color = Color(0xFF94A3B8),
                        fontSize = 11.sp
                    )
                }
                Button(
                    onClick = onDismiss,
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF334155))
                ) {
                    Text("Đóng", color = Color.White)
                }
            }

            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    WebView(ctx).apply {
                        settings.javaScriptEnabled = true
                        settings.domStorageEnabled = true
                        settings.databaseEnabled = true
                        webViewClient = object : WebViewClient() {
                            override fun shouldInterceptRequest(
                                view: WebView?,
                                request: WebResourceRequest?
                            ): WebResourceResponse? {
                                if (!capturedOnce && request != null) {
                                    val hdrs = request.requestHeaders
                                    val tok = hdrs[authHeaderName]
                                        ?: hdrs[authHeaderName.lowercase()]
                                        ?: hdrs.entries.firstOrNull { it.key.equals(authHeaderName, ignoreCase = true) }?.value
                                    if (!tok.isNullOrBlank() && tok.length > 35 && !tok.startsWith("Bot ", ignoreCase = true)) {
                                        capturedOnce = true
                                        post { onTokenCaptured(tok.trim()) }
                                    }
                                }
                                return super.shouldInterceptRequest(view, request)
                            }
                        }
                        loadUrl(loginUrl)
                    }
                }
            )
        }
    }
}
