package com.quocthang.discord.discord

import com.quocthang.discord.security.FeatureScope
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.RemoteFeatureVault
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

object DiscordApiClient {
    private class IsolatedTokenCookieJar : CookieJar {
        private val lock = Any()
        private val store = LinkedHashMap<String, Cookie>()

        override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
            synchronized(lock) {
                val now = System.currentTimeMillis()
                for (c in cookies) {
                    val key = "${c.domain}|${c.path}|${c.name}"
                    if (c.expiresAt <= now) {
                        store.remove(key)
                    } else {
                        store[key] = c
                    }
                }
            }
        }

        override fun loadForRequest(url: HttpUrl): List<Cookie> {
            synchronized(lock) {
                val now = System.currentTimeMillis()
                val it = store.entries.iterator()
                val matched = mutableListOf<Cookie>()
                while (it.hasNext()) {
                    val c = it.next().value
                    if (c.expiresAt <= now) {
                        it.remove()
                    } else if (c.matches(url)) {
                        matched.add(c)
                    }
                }
                return matched
            }
        }

        fun hasCookiesFor(urlStr: String): Boolean {
            val u = urlStr.toHttpUrlOrNull() ?: return false
            return loadForRequest(u).isNotEmpty()
        }
    }

    private data class TokenSessionEntry(
        val client: OkHttpClient,
        val jar: IsolatedTokenCookieJar,
        var warmedHost: String? = null
    )

    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()

    private val poolLock = Any()
    private val tokenPool = LinkedHashMap<String, TokenSessionEntry>(32, 0.75f, true)
    private const val MAX_POOL = 48

    private val jsonMedia = "application/json; charset=utf-8".toMediaType()

    private fun tokenKey(cleanTok: String): String {
        val dig = MessageDigest.getInstance("SHA-256").digest(cleanTok.toByteArray(Charsets.UTF_8))
        return dig.joinToString("") { "%02x".format(it) }
    }

    private fun sessionForToken(cleanTok: String): TokenSessionEntry {
        val k = tokenKey(cleanTok)
        synchronized(poolLock) {
            tokenPool[k]?.let { return it }
            val jar = IsolatedTokenCookieJar()
            val perTokenClient = client.newBuilder().cookieJar(jar).build()
            val entry = TokenSessionEntry(perTokenClient, jar, null)
            tokenPool[k] = entry
            if (tokenPool.size > MAX_POOL) {
                val eldestKey = tokenPool.keys.firstOrNull()
                if (eldestKey != null && eldestKey != k) tokenPool.remove(eldestKey)
            }
            return entry
        }
    }

    fun evictTokenSession(rawToken: String) {
        val clean = DiscordAccount.sanitizeToken(rawToken)
        if (clean.isEmpty()) return
        val k = tokenKey(clean)
        synchronized(poolLock) {
            tokenPool.remove(k)
        }
    }

    private fun ensureCookiesWarmedUp(entry: TokenSessionEntry, scope: FeatureScope) {
        val loginUrl = RemoteFeatureVault.warmupLoginURL(scope) ?: return
        val host = loginUrl.toHttpUrlOrNull()?.host ?: return
        if (entry.warmedHost == host && entry.jar.hasCookiesFor(loginUrl)) return
        val navHeaders = RemoteFeatureVault.warmupNavigationHeaders(scope)
        val req = Request.Builder().url(loginUrl).get().apply { applyHeaders(this, navHeaders) }.build()
        try {
            entry.client.newCall(req).execute().use { resp ->
                if (resp.code in 200..399) {
                    entry.warmedHost = host
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun applyHeaders(builder: Request.Builder, headers: Map<String, String>) {
        for ((k, v) in headers) {
            if (k.isNotEmpty() && v.isNotEmpty()) {
                builder.header(k, v)
            }
        }
    }

    private fun hasSafeBrowserHeaders(headers: Map<String, String>): Boolean {
        val hasUa = headers.keys.any { it.equals("User-Agent", ignoreCase = true) }
        val hasSp = headers.keys.any { it.equals("X-Super-Properties", ignoreCase = true) }
        return hasUa && hasSp
    }

    suspend fun verifyAccountResult(rawToken: String, scope: FeatureScope = FeatureScope.TOKENS): Result<DiscordAccount> = withContext(Dispatchers.IO) {
        val tok = DiscordAccount.sanitizeToken(rawToken)
        if (tok.isEmpty()) return@withContext Result.failure(IllegalArgumentException("Token trống"))
        if (!LicenseManager.authorizeFeature(scope)) {
            val msg = LicenseManager.state.value.errorMessage ?: "Chưa xác thực quyền Quản Lý Token từ máy chủ"
            return@withContext Result.failure(IllegalStateException(msg))
        }
        val url = RemoteFeatureVault.apiURL(scope, { it.me })
            ?: return@withContext Result.failure(IllegalStateException("Không nhận được cấu hình API từ máy chủ"))
        val headers = RemoteFeatureVault.mobileHeaders(scope, tok, includeContentType = false, includeOrigin = false)
        // Chặn tuyệt đối trường hợp gửi request trần bằng User-Agent mặc định của OkHttp làm Discord khóa Token!
        if (!hasSafeBrowserHeaders(headers)) {
            return@withContext Result.failure(IllegalStateException("Thiếu cấu hình bảo vệ trình duyệt từ Cloudflare — vui lòng thử lại sau giây lát"))
        }
        val sess = sessionForToken(tok)
        ensureCookiesWarmedUp(sess, scope)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        var attempts = 0
        while (attempts < 3) {
            attempts++
            try {
                val retryDelayMs: Long? = sess.client.newCall(req).execute().use { resp ->
                    val code = resp.code
                    val body = resp.body?.string() ?: ""
                    if (code == 429 && attempts < 3) {
                        val waitSec = try {
                            JSONObject(body).optDouble("retry_after", 1.5)
                        } catch (_: Exception) {
                            1.5
                        }
                        return@use ((waitSec.coerceIn(0.5, 12.0) + 0.35) * 1000.0).toLong()
                    }
                    if (code == 401) {
                        return@withContext Result.failure(IllegalStateException("Token không hợp lệ hoặc đã bị đăng xuất/khóa trên Discord (401)"))
                    }
                    if (!resp.isSuccessful) {
                        return@withContext Result.failure(IllegalStateException("Discord tạm thời từ chối hoặc nghẽn mạng (HTTP $code) — hãy thử lại sau vài giây"))
                    }
                    val obj = JSONObject(body)
                    val uid = obj.optString("id", "")
                    if (uid.isEmpty()) {
                        return@withContext Result.failure(IllegalStateException("Phản hồi tài khoản từ Discord không hợp lệ"))
                    }
                    val uname = obj.optString("global_name").takeIf { it.isNotEmpty() && it != "null" }
                        ?: obj.optString("username", "User")
                    val av = obj.optString("avatar").takeIf { it.isNotEmpty() && it != "null" }
                    val pt = obj.optInt("premium_type", 0)
                    return@withContext Result.success(
                        DiscordAccount(
                            token = tok,
                            userId = uid,
                            username = uname,
                            avatarHash = av,
                            premiumType = pt,
                            isValid = true
                        )
                    )
                }
                if (retryDelayMs != null) {
                    delay(retryDelayMs)
                    continue
                }
            } catch (e: Exception) {
                if (attempts >= 3) {
                    return@withContext Result.failure(IllegalStateException("Lỗi mạng khi kiểm tra Token (${e.message ?: "timeout"}) — vui lòng thử lại"))
                }
                delay(700L)
            }
        }
        Result.failure(IllegalStateException("Discord đang giới hạn tốc độ kiểm tra (429), vui lòng thử lại sau vài giây"))
    }

    suspend fun verifyAccount(rawToken: String, scope: FeatureScope = FeatureScope.TOKENS): DiscordAccount? =
        verifyAccountResult(rawToken, scope).getOrNull()

    suspend fun fetchGuilds(token: String, scope: FeatureScope = FeatureScope.TOKENS): List<GuildItem> = withContext(Dispatchers.IO) {
        val cleanTok = DiscordAccount.sanitizeToken(token)
        if (!LicenseManager.authorizeFeature(scope)) return@withContext emptyList()
        val url = RemoteFeatureVault.apiURL(scope, { it.me_guilds }) ?: return@withContext emptyList()
        val headers = RemoteFeatureVault.mobileHeaders(scope, cleanTok, includeContentType = false, includeOrigin = false)
        if (!hasSafeBrowserHeaders(headers)) return@withContext emptyList()
        val sess = sessionForToken(cleanTok)
        ensureCookiesWarmedUp(sess, scope)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            sess.client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext emptyList()
                val arr = JSONArray(resp.body?.string() ?: "[]")
                val out = mutableListOf<GuildItem>()
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val id = o.optString("id", "")
                    val name = o.optString("name", "Server")
                    val icon = o.optString("icon").takeIf { it.isNotEmpty() && it != "null" }
                    if (id.isNotEmpty()) out.add(GuildItem(id, name, icon))
                }
                out
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    suspend fun fetchChannels(token: String, guildId: String, scope: FeatureScope = FeatureScope.VOICE): List<ChannelItem> = withContext(Dispatchers.IO) {
        val cleanTok = DiscordAccount.sanitizeToken(token)
        if (!LicenseManager.authorizeFeature(scope)) return@withContext emptyList()
        val url = RemoteFeatureVault.apiURL(scope, { it.guild_channels }, mapOf("guild_id" to guildId))
            ?: return@withContext emptyList()
        val headers = RemoteFeatureVault.mobileHeaders(scope, cleanTok, includeContentType = false, includeOrigin = false)
        if (!hasSafeBrowserHeaders(headers)) return@withContext emptyList()
        val sess = sessionForToken(cleanTok)
        ensureCookiesWarmedUp(sess, scope)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            sess.client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext emptyList()
                val arr = JSONArray(resp.body?.string() ?: "[]")
                val out = mutableListOf<ChannelItem>()
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val id = o.optString("id", "")
                    val name = o.optString("name", "Channel")
                    val type = o.optInt("type", -1)
                    if (id.isNotEmpty()) out.add(ChannelItem(id, guildId, name, type))
                }
                out
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    suspend fun fetchChannelInfo(token: String, channelId: String, scope: FeatureScope = FeatureScope.VOICE): Pair<String?, String> = withContext(Dispatchers.IO) {
        val cleanTok = DiscordAccount.sanitizeToken(token)
        if (!LicenseManager.authorizeFeature(scope)) return@withContext Pair(null, "")
        val url = RemoteFeatureVault.apiURL(scope, { it.channel }, mapOf("channel_id" to channelId))
            ?: return@withContext Pair(null, "")
        val headers = RemoteFeatureVault.mobileHeaders(scope, cleanTok, includeContentType = false, includeOrigin = false)
        if (!hasSafeBrowserHeaders(headers)) return@withContext Pair(null, "")
        val sess = sessionForToken(cleanTok)
        ensureCookiesWarmedUp(sess, scope)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            sess.client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext Pair(null, "")
                val o = JSONObject(resp.body?.string() ?: "{}")
                val gid = o.optString("guild_id").takeIf { it.isNotEmpty() && it != "null" }
                val name = o.optString("name", "")
                Pair(gid, name)
            }
        } catch (_: Exception) {
            Pair(null, "")
        }
    }

    suspend fun resolveExternalAsset(token: String, appId: String, imageUrl: String, scope: FeatureScope = FeatureScope.FAKE_GAME): String? = withContext(Dispatchers.IO) {
        val cleanTok = DiscordAccount.sanitizeToken(token)
        if (!LicenseManager.authorizeFeature(scope)) return@withContext null
        val url = RemoteFeatureVault.apiURL(scope, { it.app_external_assets }, mapOf("app_id" to appId))
            ?: return@withContext null
        val headers = RemoteFeatureVault.mobileHeaders(scope, cleanTok, includeContentType = true, includeOrigin = true)
        if (!hasSafeBrowserHeaders(headers)) return@withContext null
        val sess = sessionForToken(cleanTok)
        ensureCookiesWarmedUp(sess, scope)
        val body = JSONObject().put("urls", JSONArray().put(imageUrl)).toString()
        val req = Request.Builder()
            .url(url)
            .post(body.toRequestBody(jsonMedia))
            .apply { applyHeaders(this, headers) }
            .build()
        try {
            sess.client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext null
                val arr = JSONArray(resp.body?.string() ?: "[]")
                val path = arr.optJSONObject(0)?.optString("external_asset_path")
                if (!path.isNullOrEmpty()) "mp:$path" else null
            }
        } catch (_: Exception) {
            null
        }
    }

    suspend fun fetchPublicIp(scope: FeatureScope): String? = withContext(Dispatchers.IO) {
        val url = RemoteFeatureVault.voiceConfig(scope)?.ip_lookup_url?.takeIf { it.isNotEmpty() } ?: return@withContext null
        try {
            client.newCall(Request.Builder().url(url).get().build()).execute().use { resp ->
                if (resp.isSuccessful) resp.body?.string()?.trim()?.takeIf { it.isNotEmpty() } else null
            }
        } catch (_: Exception) {
            null
        }
    }
}
