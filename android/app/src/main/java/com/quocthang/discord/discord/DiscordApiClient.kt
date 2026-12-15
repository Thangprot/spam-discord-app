package com.quocthang.discord.discord

import com.quocthang.discord.security.FeatureScope
import com.quocthang.discord.security.LicenseManager
import com.quocthang.discord.security.RemoteFeatureVault
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

object DiscordApiClient {
    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()

    private val jsonMedia = "application/json; charset=utf-8".toMediaType()

    private fun applyHeaders(builder: Request.Builder, headers: Map<String, String>) {
        for ((k, v) in headers) {
            if (k.isNotEmpty() && v.isNotEmpty()) {
                builder.header(k, v)
            }
        }
    }

    suspend fun verifyAccount(rawToken: String, scope: FeatureScope = FeatureScope.TOKENS): DiscordAccount? = withContext(Dispatchers.IO) {
        val tok = rawToken.trim()
        if (tok.isEmpty()) return@withContext null
        if (!LicenseManager.authorizeFeature(scope)) return@withContext null
        val url = RemoteFeatureVault.apiURL(scope, { it.me }) ?: return@withContext null
        val headers = RemoteFeatureVault.mobileHeaders(scope, tok)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext null
                val body = resp.body?.string() ?: return@withContext null
                val obj = JSONObject(body)
                val uid = obj.optString("id", "")
                if (uid.isEmpty()) return@withContext null
                val uname = obj.optString("global_name").takeIf { it.isNotEmpty() && it != "null" }
                    ?: obj.optString("username", "User")
                val av = obj.optString("avatar").takeIf { it.isNotEmpty() && it != "null" }
                val pt = obj.optInt("premium_type", 0)
                DiscordAccount(
                    token = tok,
                    userId = uid,
                    username = uname,
                    avatarHash = av,
                    premiumType = pt,
                    isValid = true
                )
            }
        } catch (_: Exception) {
            null
        }
    }

    suspend fun fetchGuilds(token: String, scope: FeatureScope = FeatureScope.TOKENS): List<GuildItem> = withContext(Dispatchers.IO) {
        if (!LicenseManager.authorizeFeature(scope)) return@withContext emptyList()
        val url = RemoteFeatureVault.apiURL(scope, { it.me_guilds }) ?: return@withContext emptyList()
        val headers = RemoteFeatureVault.mobileHeaders(scope, token)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            client.newCall(req).execute().use { resp ->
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
        if (!LicenseManager.authorizeFeature(scope)) return@withContext emptyList()
        val url = RemoteFeatureVault.apiURL(scope, { it.guild_channels }, mapOf("guild_id" to guildId))
            ?: return@withContext emptyList()
        val headers = RemoteFeatureVault.mobileHeaders(scope, token)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            client.newCall(req).execute().use { resp ->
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
        if (!LicenseManager.authorizeFeature(scope)) return@withContext Pair(null, "")
        val url = RemoteFeatureVault.apiURL(scope, { it.channel }, mapOf("channel_id" to channelId))
            ?: return@withContext Pair(null, "")
        val headers = RemoteFeatureVault.mobileHeaders(scope, token)
        val req = Request.Builder().url(url).get().apply { applyHeaders(this, headers) }.build()
        try {
            client.newCall(req).execute().use { resp ->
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
        if (!LicenseManager.authorizeFeature(scope)) return@withContext null
        val url = RemoteFeatureVault.apiURL(scope, { it.app_external_assets }, mapOf("app_id" to appId))
            ?: return@withContext null
        val headers = RemoteFeatureVault.mobileHeaders(scope, token)
        val body = JSONObject().put("urls", JSONArray().put(imageUrl)).toString()
        val req = Request.Builder()
            .url(url)
            .post(body.toRequestBody(jsonMedia))
            .apply { applyHeaders(this, headers) }
            .build()
        try {
            client.newCall(req).execute().use { resp ->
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
