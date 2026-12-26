package com.quocthang.discord.security

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.os.Debug
import android.provider.Settings
import android.util.Base64
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.google.gson.Gson
import com.google.gson.JsonParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.concurrent.withLock

object PersistentStorage {
    private const val PREF_NAME = "qt_secure_store_v3"
    private lateinit var prefs: SharedPreferences

    fun init(context: Context) {
        prefs = try {
            val masterKey = MasterKey.Builder(context)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            EncryptedSharedPreferences.create(
                context,
                PREF_NAME,
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
            )
        } catch (_: Exception) {
            context.getSharedPreferences(PREF_NAME + "_fb", Context.MODE_PRIVATE)
        }
    }

    fun saveString(value: String, key: String) {
        if (::prefs.isInitialized) {
            prefs.edit().putString(key, value).apply()
        }
    }

    fun readString(key: String): String? {
        if (!::prefs.isInitialized) return null
        return prefs.getString(key, null)?.takeIf { it.isNotEmpty() }
    }

    fun delete(key: String) {
        if (::prefs.isInitialized) {
            prefs.edit().remove(key).apply()
        }
    }
}

object MachineID {
    private const val KEY = "QT_MachineID_v3"
    private var appContext: Context? = null

    fun init(ctx: Context) {
        appContext = ctx.applicationContext
    }

    fun get(): String {
        PersistentStorage.readString(KEY)?.let { return it }
        val androidId = try {
            appContext?.let { Settings.Secure.getString(it.contentResolver, Settings.Secure.ANDROID_ID) }
        } catch (_: Exception) {
            null
        } ?: UUID.randomUUID().toString()
        val raw = "$androidId-${Build.MODEL}-QTApp"
        val newId = CryptoHelpers.sha256Hex(raw.toByteArray(Charsets.UTF_8))
        PersistentStorage.saveString(newId, KEY)
        return newId
    }
}

object CryptoHelpers {
    private val rng = SecureRandom()

    fun sha256(data: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").digest(data)

    fun sha256Hex(data: ByteArray): String =
        sha256(data).joinToString("") { "%02x".format(it) }

    fun hmacHex(message: String, secret: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        return mac.doFinal(message.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    }

    fun aesGcmSealCombined(plaintext: ByteArray, key32: ByteArray): ByteArray {
        val iv = ByteArray(12).also { rng.nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key32, "AES"), GCMParameterSpec(128, iv))
        val ctAndTag = cipher.doFinal(plaintext)
        val combined = ByteArray(12 + ctAndTag.size)
        System.arraycopy(iv, 0, combined, 0, 12)
        System.arraycopy(ctAndTag, 0, combined, 12, ctAndTag.size)
        return combined
    }

    fun aesGcmOpenCombined(combined: ByteArray, key32: ByteArray): ByteArray {
        require(combined.size > 28) { "Invalid GCM payload" }
        val iv = combined.copyOfRange(0, 12)
        val ctAndTag = combined.copyOfRange(12, combined.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key32, "AES"), GCMParameterSpec(128, iv))
        return cipher.doFinal(ctAndTag)
    }

    fun decodeBase64Flexible(str: String): ByteArray? {
        return try {
            Base64.decode(str, Base64.DEFAULT)
        } catch (_: Exception) {
            try {
                var norm = str.replace('-', '+').replace('_', '/')
                val rem = norm.length % 4
                if (rem > 0) norm += "=".repeat(4 - rem)
                Base64.decode(norm, Base64.DEFAULT)
            } catch (_: Exception) {
                null
            }
        }
    }
}

data class IntegrityReport(
    val payload: Map<String, Any>,
    val tampered: Boolean,
    val reasons: List<String>
)

object AppIntegrityAuditor {
    private var appContext: Context? = null
    private val lock = ReentrantLock()
    private var cachedTextHash: String? = null
    private var cachedSourceSig: String? = null
    private var cachedCodeSeal: String? = null

    fun init(ctx: Context) {
        appContext = ctx.applicationContext
        MachineID.init(ctx)
        computeSourceSignature()
        computeMultiModuleCodeSeal()
    }

    fun isDebuggerAttached(): Boolean {
        return try {
            Debug.isDebuggerConnected() || Debug.waitingForDebugger()
        } catch (_: Exception) {
            false
        }
    }

    fun detectSuspiciousInjections(): List<String> {
        val blacklist = listOf("frida", "fridagadget", "cycript", "sslkillswitch", "justtrustme", "objection")
        val found = mutableSetOf<String>()
        try {
            val maps = File("/proc/self/maps")
            if (maps.canRead()) {
                maps.useLines { seq ->
                    seq.forEach { line ->
                        val lower = line.lowercase()
                        for (bad in blacklist) {
                            if (lower.contains(bad)) {
                                found.add(bad)
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        return found.toList()
    }

    fun detectNetworkProxy(): Pair<Boolean, String> {
        val host = (System.getProperty("https.proxyHost") ?: System.getProperty("http.proxyHost") ?: "").trim()
        val port = (System.getProperty("https.proxyPort") ?: System.getProperty("http.proxyPort") ?: "").trim()
        val lower = host.lowercase()
        if (host.isEmpty() || lower == "127.0.0.1" || lower == "localhost" || lower == "::1") {
            return Pair(false, "")
        }
        return Pair(true, if (port.isNotEmpty()) "$host:$port" else host)
    }

    fun computeApkCertHash(): String = lock.withLock {
        cachedTextHash?.let { return it }
        val ctx = appContext ?: return ""
        val hex = try {
            val pm = ctx.packageManager
            val sigBytes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val pi = pm.getPackageInfo(ctx.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val info = pi.signingInfo
                val sigs = if (info?.hasMultipleSigners() == true) info.apkContentsSigners else info?.signingCertificateHistory
                sigs?.firstOrNull()?.toByteArray()
            } else {
                @Suppress("DEPRECATION")
                val pi = pm.getPackageInfo(ctx.packageName, PackageManager.GET_SIGNATURES)
                @Suppress("DEPRECATION")
                pi.signatures?.firstOrNull()?.toByteArray()
            }
            if (sigBytes != null && sigBytes.isNotEmpty()) CryptoHelpers.sha256Hex(sigBytes) else ""
        } catch (_: Exception) {
            ""
        }
        cachedTextHash = hex
        hex
    }

    /** Exact SHA-256 parity with iOS computeSourceSignature() */
    fun computeSourceSignature(): String = lock.withLock {
        cachedSourceSig?.let { return it }
        val baos = ByteArrayOutputStream()
        baos.write(AppSecrets.baseURL)
        baos.write(0x7C)
        baos.write(AppSecrets.masterSecret)
        baos.write("QT_ANTI_TAMPER_V3".toByteArray(Charsets.UTF_8))
        val hex = CryptoHelpers.sha256Hex(baos.toByteArray())
        cachedSourceSig = hex
        hex
    }

    /** Exact Layer-5 Code Seal SHA-256 parity with iOS computeMultiModuleCodeSeal() */
    fun computeMultiModuleCodeSeal(): String = lock.withLock {
        cachedCodeSeal?.let { return it }
        val baos = ByteArrayOutputStream()
        baos.write("QT_LAYER5_CODE_SEAL_V5|".toByteArray(Charsets.UTF_8))
        baos.write(AppSecrets.baseURL)
        baos.write(0x3A)
        baos.write(AppSecrets.masterSecret)
        baos.write(0x3A)
        baos.write(ModuleSealShards.core)
        baos.write(ModuleSealShards.app)
        baos.write(ModuleSealShards.views)
        baos.write(ModuleSealShards.dsp)
        baos.write(ModuleSealShards.game)
        baos.write(ModuleSealShards.video)
        baos.write(ModuleSealShards.design)
        val anchorBytes = ByteBuffer.allocate(8).putLong(0x5154_5345_414C_5635L).array()
        baos.write(anchorBytes)
        baos.write("SecurityGuard|SecureAPIClient|LicenseManager|QUOC_THANG_STUDIO".toByteArray(Charsets.UTF_8))
        val hex = CryptoHelpers.sha256Hex(baos.toByteArray())
        cachedCodeSeal = hex
        hex
    }

    fun collectReport(): IntegrityReport {
        val reasons = mutableListOf<String>()
        if (isDebuggerAttached()) {
            reasons.add("debugger_attached")
        }
        val libs = detectSuspiciousInjections()
        if (libs.isNotEmpty()) {
            reasons.add("injected_dylib:${libs.joinToString(",")}")
        }
        val (proxyActive, proxyDetail) = detectNetworkProxy()
        val bundleId = appContext?.packageName ?: "com.quocthang.discord"
        val tampered = reasons.isNotEmpty()
        val payload = mapOf<String, Any>(
            "text_hash" to computeApkCertHash(),
            "source_sig" to computeSourceSignature(),
            "code_seal" to computeMultiModuleCodeSeal(),
            "bundle_id" to bundleId,
            "platform" to "android",
            "tampered" to tampered,
            "reasons" to reasons,
            "proxy_active" to proxyActive,
            "proxy_detail" to proxyDetail
        )
        return IntegrityReport(payload, tampered, reasons)
    }
}

object SecurityGuard {
    private val lock = ReentrantLock()
    @Volatile var isCompromised: Boolean = false
        private set
    private var sessionToken: String? = null
    private var ephemeralKey: String? = null
    private var sessionExpSec: Double = 0.0

    val currentSessionToken: String?
        get() = lock.withLock {
            if (sessionExpSec > System.currentTimeMillis() / 1000.0) sessionToken else null
        }

    val currentEphemeralKey: String?
        get() = lock.withLock {
            if (sessionExpSec > System.currentTimeMillis() / 1000.0) ephemeralKey else null
        }

    fun markCompromised() {
        lock.withLock {
            isCompromised = true
            sessionToken = null
            ephemeralKey = null
            sessionExpSec = 0.0
        }
        RemoteFeatureVault.clearAllFunctionalData()
    }

    fun clearSession() {
        lock.withLock {
            sessionToken = null
            ephemeralKey = null
            sessionExpSec = 0.0
            isCompromised = false
        }
        RemoteFeatureVault.clearAllFunctionalData()
    }

    fun updateSessionToken(token: String, newEph: String? = null): Boolean {
        val parts = token.split(".")
        if (parts.size != 2) return false
        val payloadData = CryptoHelpers.decodeBase64Flexible(parts[0]) ?: return false
        val obj = try {
            JSONObject(String(payloadData, Charsets.UTF_8))
        } catch (_: Exception) {
            return false
        }
        val mid = obj.optString("mid", "")
        val expRaw = obj.optDouble("exp", 0.0)
        if (mid.isEmpty() || expRaw <= 0.0) return false

        val secret = Obfuscator.reveal(AppSecrets.masterSecret)
        val expectedSig = CryptoHelpers.hmacHex(parts[0], secret)
        if (!parts[1].equals(expectedSig, ignoreCase = true)) return false
        if (mid != MachineID.get()) return false

        val expSec = if (expRaw > 100_000_000_000.0) expRaw / 1000.0 else expRaw
        if (expSec <= System.currentTimeMillis() / 1000.0) return false

        lock.withLock {
            sessionToken = token
            if (!newEph.isNullOrEmpty()) ephemeralKey = newEph
            sessionExpSec = expSec
            isCompromised = false
        }
        return true
    }

    fun verifyExecutionPermit(): Boolean {
        if (AppIntegrityAuditor.isDebuggerAttached()) {
            markCompromised()
            return false
        }
        return lock.withLock {
            if (isCompromised) return false
            val tok = sessionToken ?: return false
            sessionExpSec > System.currentTimeMillis() / 1000.0 && tok.contains(".")
        }
    }
}

class ApiRejectionException(val statusCode: Int, message: String, val isLicenseRejected: Boolean = false) : Exception(message)

object SecureAPIClient {
    val gson = Gson()
    private val jsonMedia = "application/json; charset=utf-8".toMediaType()
    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(18, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()

    val baseURL: String get() = Obfuscator.reveal(AppSecrets.baseURL)
    private val secret: String get() = Obfuscator.reveal(AppSecrets.masterSecret)

    private fun toJsonValue(value: Any?): Any? = when (value) {
        null -> JSONObject.NULL
        is Map<*, *> -> JSONObject().apply {
            for ((k, v) in value) {
                if (k != null) put(k.toString(), toJsonValue(v))
            }
        }
        is Collection<*> -> JSONArray().apply {
            for (v in value) put(toJsonValue(v))
        }
        is Array<*> -> JSONArray().apply {
            for (v in value) put(toJsonValue(v))
        }
        else -> value
    }

    suspend fun <T> sendEncryptedRequest(
        endpoint: String,
        bodyMap: Map<String, Any>,
        clazz: Class<T>,
        requireLayer4Proof: Boolean = false,
        extraHeadersBuilder: ((nonce: String, ts: String) -> Map<String, String>)? = null
    ): T = withContext(Dispatchers.IO) {
        val ts = (System.currentTimeMillis() / 1000L).toString()
        val nonce = UUID.randomUUID().toString().replace("-", "").lowercase()

        val finalMap = LinkedHashMap<String, Any>(bodyMap)
        var layer4Proof: String? = null
        if (requireLayer4Proof) {
            val sTok = SecurityGuard.currentSessionToken ?: ""
            val eph = SecurityGuard.currentEphemeralKey ?: ""
            finalMap["session_token"] = sTok
            if (eph.isNotEmpty()) {
                layer4Proof = CryptoHelpers.hmacHex("$endpoint:$nonce:$ts:${MachineID.get()}", eph)
            }
        }

        val jsonStr = (toJsonValue(finalMap) as JSONObject).toString()
        val clientKey = CryptoHelpers.sha256("$secret:$nonce:$ts".toByteArray(Charsets.UTF_8))
        val combined = CryptoHelpers.aesGcmSealCombined(jsonStr.toByteArray(Charsets.UTF_8), clientKey)
        val payloadB64 = Base64.encodeToString(combined, Base64.NO_WRAP)
        val sig = CryptoHelpers.hmacHex("$payloadB64:$nonce:$ts", secret)

        val envelope = JSONObject().apply {
            put("payload", payloadB64)
            put("nonce", nonce)
            put("ts", ts)
            put("sig", sig)
        }.toString()

        val reqBuilder = Request.Builder()
            .url("$baseURL$endpoint")
            .post(envelope.toRequestBody(jsonMedia))
            .header("Content-Type", "application/json")
        if (layer4Proof != null) {
            reqBuilder.header("X-QT-Proof", layer4Proof)
        }
        if (extraHeadersBuilder != null) {
            for ((hk, hv) in extraHeadersBuilder(nonce, ts)) {
                reqBuilder.header(hk, hv)
            }
        }

        client.newCall(reqBuilder.build()).execute().use { resp ->
            val code = resp.code
            val rawBody = resp.body?.string() ?: ""

            // Try decrypting AES-GCM envelope even on HTTP 4xx
            try {
                val root = JsonParser.parseString(rawBody).asJsonObject
                if (root.has("payload") && root.has("sig")) {
                    val respPayload = root.get("payload").asString
                    val respSig = root.get("sig").asString
                    val expectedRespSig = CryptoHelpers.hmacHex("$respPayload:$nonce", secret)
                    if (!respSig.equals(expectedRespSig, ignoreCase = true)) {
                        throw ApiRejectionException(403, "Chữ ký bảo mật không khớp. Gói tin bị can thiệp.")
                    }
                    val respKey = CryptoHelpers.sha256("$secret:resp:$nonce:$ts".toByteArray(Charsets.UTF_8))
                    val respCombined = Base64.decode(respPayload, Base64.DEFAULT)
                    val decryptedStr = String(CryptoHelpers.aesGcmOpenCombined(respCombined, respKey), Charsets.UTF_8)
                    val decoded = gson.fromJson(decryptedStr, clazz)
                    if (decoded != null) return@withContext decoded
                }
            } catch (e: ApiRejectionException) {
                throw e
            } catch (_: Exception) {
            }

            if (code in 200..299) {
                val plain = try { gson.fromJson(rawBody, clazz) } catch (_: Exception) { null }
                if (plain != null) return@withContext plain
            }
            if (code in 400..499) {
                val errMsg = try {
                    val o = JSONObject(rawBody)
                    if (o.optBoolean("cracked") || o.optBoolean("expired")) {
                        val plain = gson.fromJson(rawBody, clazz)
                        if (plain != null) return@withContext plain
                    }
                    o.optString("error").ifEmpty { o.optString("message") }
                } catch (_: Exception) {
                    ""
                }.ifEmpty { "Key không tồn tại hoặc đã bị từ chối (HTTP $code)." }
                throw ApiRejectionException(code, errMsg, isLicenseRejected = true)
            }
            throw ApiRejectionException(code, rawBody.ifEmpty { "HTTP Error $code" })
        }
    }
}

/**
 * RAM-only Scoped Remote Feature Vault (identical anti-crack architecture to iOS).
 * Zero Discord URLs/routes/headers are hardcoded in APK!
 */
object RemoteFeatureVault {
    private data class ScopedPermit(
        val config: RemoteConfigDTO,
        val token: String,
        val expSec: Double
    )

    private val lock = ReentrantLock()
    private val scopes = mutableMapOf<FeatureScope, ScopedPermit>()
    @Volatile var cdnAvatars: String = ""
        private set
    @Volatile var cdnIcons: String = ""
        private set
    @Volatile var cdnAppIcons: String = ""
        private set
    @Volatile var latestGamePresets: List<RemoteGamePresetDTO> = emptyList()
        private set
    @Volatile var latestAudioDsp: RemoteAudioDspDTO? = null
        private set

    fun applyAssets(assets: RemoteAssetsDTO?) {
        if (assets == null) return
        assets.cdn_avatars?.takeIf { it.isNotEmpty() }?.let { cdnAvatars = it }
        assets.cdn_icons?.takeIf { it.isNotEmpty() }?.let { cdnIcons = it }
        assets.cdn_app_icons?.takeIf { it.isNotEmpty() }?.let { cdnAppIcons = it }
    }

    fun applyScopedConfig(dto: RemoteConfigDTO, scope: FeatureScope, token: String, expSec: Double) {
        lock.withLock {
            scopes[scope] = ScopedPermit(dto, token, expSec)
            dto.cdn_avatars?.takeIf { it.isNotEmpty() }?.let { cdnAvatars = it }
            dto.cdn_icons?.takeIf { it.isNotEmpty() }?.let { cdnIcons = it }
            dto.cdn_app_icons?.takeIf { it.isNotEmpty() }?.let { cdnAppIcons = it }
            dto.game_presets?.takeIf { it.isNotEmpty() }?.let { latestGamePresets = it }
            dto.audio_dsp?.let { latestAudioDsp = it }
        }
    }

    fun hasValidPermit(scope: FeatureScope): Boolean = lock.withLock {
        if (!SecurityGuard.verifyExecutionPermit()) return false
        val entry = scopes[scope] ?: return false
        entry.expSec > (System.currentTimeMillis() / 1000.0) + 60.0
    }

    fun validConfig(scope: FeatureScope): RemoteConfigDTO? = lock.withLock {
        if (!SecurityGuard.verifyExecutionPermit()) return null
        val entry = scopes[scope] ?: return null
        if (entry.expSec <= System.currentTimeMillis() / 1000.0) {
            scopes.remove(scope)
            return null
        }
        entry.config
    }

    fun clearAllFunctionalData() {
        lock.withLock {
            scopes.clear()
            cdnAvatars = ""
            cdnIcons = ""
            cdnAppIcons = ""
            latestGamePresets = emptyList()
            latestAudioDsp = null
        }
    }

    fun gatewayURL(scope: FeatureScope): String? {
        val raw = validConfig(scope)?.gateway_url?.takeIf { it.isNotEmpty() } ?: return null
        return if (scope != FeatureScope.BOT_NUKE && raw.contains("?v=10&")) {
            raw.replace("?v=10&", "?v=9&")
        } else {
            raw
        }
    }

    fun voiceConfig(scope: FeatureScope): RemoteVoiceDTO? =
        validConfig(scope)?.voice

    fun supportConfig(): RemoteSupportConfigDTO? =
        validConfig(FeatureScope.SUPPORT)?.support

    fun apiURL(scope: FeatureScope, routeSelector: (RemoteRoutesDTO) -> String?, params: Map<String, String> = emptyMap()): String? {
        val cfg = validConfig(scope) ?: return null
        var base = cfg.api_base?.takeIf { it.isNotEmpty() } ?: return null
        if (scope != FeatureScope.BOT_NUKE && base.endsWith("/v10")) {
            base = base.dropLast(4) + "/v9"
        }
        val routes = cfg.routes ?: return null
        var path = routeSelector(routes)?.takeIf { it.isNotEmpty() } ?: return null
        for ((k, v) in params) {
            path = path.replace("{$k}", v)
        }
        return "$base$path"
    }

    fun warmupLoginURL(scope: FeatureScope): String? {
        val rawOrigin = validConfig(scope)?.origin?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val trimmed = rawOrigin.trimEnd('/')
        return "$trimmed/login"
    }

    fun preferredBrowserUserAgent(scope: FeatureScope): String? {
        val cfg = validConfig(scope) ?: return null
        return (cfg.user_agent_desktop ?: cfg.user_agent_mobile)?.takeIf { it.isNotEmpty() }
    }

    fun warmupNavigationHeaders(scope: FeatureScope): Map<String, String> {
        val cfg = validConfig(scope) ?: return emptyMap()
        val h = cfg.headers ?: return emptyMap()
        val out = LinkedHashMap<String, String>()
        val ua = (cfg.user_agent_desktop ?: cfg.user_agent_mobile)?.takeIf { it.isNotEmpty() }
        if (h.user_agent != null && ua != null) out[h.user_agent] = ua
        out[h.accept_key ?: "Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        out[h.accept_lang_key ?: "Accept-Language"] = h.accept_lang_val ?: "vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7"
        out[h.sec_fetch_dest ?: "Sec-Fetch-Dest"] = "document"
        out[h.sec_fetch_mode ?: "Sec-Fetch-Mode"] = "navigate"
        out[h.sec_fetch_site ?: "Sec-Fetch-Site"] = "none"
        return out
    }

    private fun extractVersionToken(prefix: String, text: String): String? {
        val idx = text.indexOf(prefix)
        if (idx < 0) return null
        val sb = StringBuilder()
        for (i in (idx + prefix.length) until text.length) {
            val ch = text[i]
            when {
                ch.isDigit() || ch == '.' -> sb.append(ch)
                ch == '_' -> sb.append('.')
                else -> break
            }
        }
        return sb.toString().takeIf { it.isNotEmpty() }
    }

    private fun normalizedSuperPropertiesObject(rawBase64: String?, userAgent: String): JSONObject {
        val obj = try {
            val raw = if (!rawBase64.isNullOrEmpty()) CryptoHelpers.decodeBase64Flexible(rawBase64) else null
            if (raw != null) JSONObject(String(raw, Charsets.UTF_8)) else JSONObject()
        } catch (_: Exception) {
            JSONObject()
        }
        val curUa = obj.optString("browser_user_agent", "")
        val curBuild = obj.optInt("client_build_number", 0)
        val curBrowser = obj.optString("browser", "")
        val uaIsIOS = userAgent.contains("iPhone") || userAgent.contains("iPad") || userAgent.contains("CPU iPhone OS")
        val uaIsChrome = userAgent.contains("Chrome/")
        val osMismatch = (uaIsIOS && curBrowser != "Safari") || (uaIsChrome && curBrowser != "Chrome")

        if (obj.length() > 0 && curUa == userAgent && curBuild >= 380000 && !osMismatch) {
            return obj
        }

        if (userAgent.isNotEmpty()) obj.put("browser_user_agent", userAgent)
        obj.put("has_client_mods", false)
        if (!obj.has("system_locale")) obj.put("system_locale", "vi")
        if (!obj.has("release_channel")) obj.put("release_channel", "stable")
        if (!obj.has("referrer")) obj.put("referrer", "")
        if (!obj.has("referring_domain")) obj.put("referring_domain", "")
        if (!obj.has("referrer_current")) obj.put("referrer_current", "")
        if (!obj.has("referring_domain_current")) obj.put("referring_domain_current", "")
        if (!obj.has("client_event_source")) obj.put("client_event_source", JSONObject.NULL)

        if (uaIsIOS) {
            val osVer = extractVersionToken("OS ", userAgent) ?: "18.3"
            val safVer = extractVersionToken("Version/", userAgent) ?: osVer
            obj.put("os", "iOS")
            obj.put("browser", "Safari")
            obj.put("device", if (userAgent.contains("iPad")) "iPad" else "iPhone")
            obj.put("os_version", osVer)
            obj.put("browser_version", safVer)
        } else if (uaIsChrome) {
            val cVer = extractVersionToken("Chrome/", userAgent) ?: "134.0.0.0"
            obj.put("os", "Mac OS X")
            obj.put("browser", "Chrome")
            obj.put("device", "")
            obj.put("os_version", "10.15.7")
            obj.put("browser_version", cVer)
        }
        if (curBuild < 380000) obj.put("client_build_number", 495000)
        return obj
    }

    private fun buildUserHeaders(
        scope: FeatureScope,
        token: String,
        includeContentType: Boolean,
        includeOrigin: Boolean
    ): Map<String, String> {
        val cfg = validConfig(scope) ?: return emptyMap()
        val h = cfg.headers ?: return emptyMap()
        val out = LinkedHashMap<String, String>()
        h.auth?.let { out[it] = token }
        if (includeContentType && h.content_type != null && h.json_mime != null) out[h.content_type] = h.json_mime
        // Android OkHttp dùng BoringSSL/Conscrypt -> dùng Chrome desktop/mobile nhất quán kèm Sec-Ch-Ua đầy đủ
        val ua = (cfg.user_agent_desktop ?: cfg.user_agent_mobile)?.takeIf { it.isNotEmpty() }
        val rawSp = (cfg.super_properties_desktop ?: cfg.super_properties_mobile)?.takeIf { it.isNotEmpty() }
        if (h.user_agent != null && ua != null) {
            out[h.user_agent] = ua
            if (h.super_props != null) {
                val spObj = normalizedSuperPropertiesObject(rawSp, ua)
                if (spObj.length() > 0) {
                    out[h.super_props] = Base64.encodeToString(spObj.toString().toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
                }
            }
            val chromeVer = extractVersionToken("Chrome/", ua)
            val major = chromeVer?.substringBefore('.')
            if (!major.isNullOrEmpty()) {
                out["Sec-Ch-Ua"] = "\"Chromium\";v=\"$major\", \"Google Chrome\";v=\"$major\", \"Not-A.Brand\";v=\"99\""
                out["Sec-Ch-Ua-Mobile"] = "?0"
                out["Sec-Ch-Ua-Platform"] = if (ua.contains("Windows")) "\"Windows\"" else "\"macOS\""
            }
        } else if (h.super_props != null && rawSp != null) {
            out[h.super_props] = rawSp
        }
        if (h.locale_key != null && !h.locale_val.isNullOrEmpty()) out[h.locale_key] = h.locale_val
        if (h.tz_key != null && !h.tz_val.isNullOrEmpty()) out[h.tz_key] = h.tz_val
        out[h.debug_key ?: "X-Debug-Options"] = h.debug_val ?: "bugReporterEnabled"
        out[h.accept_key ?: "Accept"] = h.accept_val ?: "*/*"
        out[h.accept_lang_key ?: "Accept-Language"] = h.accept_lang_val ?: "vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7"
        out[h.sec_fetch_dest ?: "Sec-Fetch-Dest"] = "empty"
        out[h.sec_fetch_mode ?: "Sec-Fetch-Mode"] = "cors"
        out[h.sec_fetch_site ?: "Sec-Fetch-Site"] = "same-origin"
        if (includeOrigin && h.origin != null && !cfg.origin.isNullOrEmpty()) out[h.origin] = cfg.origin
        if (h.referer != null && !cfg.referer.isNullOrEmpty()) out[h.referer] = cfg.referer
        return out
    }

    fun userHeaders(scope: FeatureScope, token: String, includeContentType: Boolean = false, includeOrigin: Boolean = false): Map<String, String> =
        buildUserHeaders(scope, token, includeContentType, includeOrigin)

    fun mobileHeaders(scope: FeatureScope, token: String, includeContentType: Boolean = false, includeOrigin: Boolean = false): Map<String, String> =
        buildUserHeaders(scope, token, includeContentType, includeOrigin)

    fun botHeaders(scope: FeatureScope, rawToken: String): Map<String, String> {
        val cfg = validConfig(scope) ?: return emptyMap()
        val h = cfg.headers ?: return emptyMap()
        val clean = rawToken.trim()
        val prefix = h.bot_prefix ?: ""
        val authVal = if (prefix.isNotEmpty() && !clean.startsWith(prefix, ignoreCase = true)) "$prefix$clean" else clean
        val out = LinkedHashMap<String, String>()
        h.auth?.let { out[it] = authVal }
        if (h.content_type != null && h.json_mime != null) out[h.content_type] = h.json_mime
        if (h.user_agent != null && cfg.user_agent_bot != null) out[h.user_agent] = cfg.user_agent_bot
        return out
    }

    fun webSocketHandshakeHeaders(scope: FeatureScope): List<Pair<String, String>> {
        val cfg = validConfig(scope) ?: return emptyList()
        val h = cfg.headers ?: return emptyList()
        val out = mutableListOf<Pair<String, String>>()
        if (!h.origin.isNullOrEmpty() && !cfg.origin.isNullOrEmpty()) out.add(h.origin to cfg.origin)
        val ua = cfg.user_agent_desktop ?: cfg.user_agent_mobile
        if (!h.user_agent.isNullOrEmpty() && !ua.isNullOrEmpty()) out.add(h.user_agent to ua)
        return out
    }

    fun gatewayIdentifyPropertiesObject(scope: FeatureScope): JSONObject {
        val cfg = validConfig(scope)
        val v = cfg?.voice
        val preferredUA = (cfg?.user_agent_desktop ?: cfg?.user_agent_mobile) ?: ""
        val propsObj = normalizedSuperPropertiesObject(
            cfg?.super_properties_desktop ?: cfg?.super_properties_mobile,
            preferredUA
        )
        if (!propsObj.has("os")) v?.gw_os?.takeIf { it.isNotEmpty() }?.let { propsObj.put("os", it) }
        if (!propsObj.has("browser")) v?.gw_browser?.takeIf { it.isNotEmpty() }?.let { propsObj.put("browser", it) }
        if (!propsObj.has("device")) v?.gw_device?.let { propsObj.put("device", it) }
        if (!propsObj.has("browser_user_agent") && preferredUA.isNotEmpty()) {
            propsObj.put("browser_user_agent", preferredUA)
        }
        return propsObj
    }

    fun gatewayIdentifyPayload(scope: FeatureScope, token: String, customActivity: JSONObject? = null): JSONObject? {
        val propsObj = gatewayIdentifyPropertiesObject(scope)
        if (propsObj.length() == 0) return null
        val cap = voiceConfig(scope)?.gw_capabilities?.takeIf { it > 0 } ?: 30717
        val acts = JSONArray().apply { customActivity?.let { put(it) } }
        return JSONObject()
            .put("op", 2)
            .put("d", JSONObject()
                .put("token", token)
                .put("capabilities", cap)
                .put("properties", propsObj)
                .put("compress", false)
                .put("client_state", JSONObject().put("guild_versions", JSONObject()))
                .put("presence", JSONObject()
                    .put("status", "online")
                    .put("since", 0)
                    .put("activities", acts)
                    .put("afk", false)
                )
            )
    }

    /**
     * Preserves subpath & query (e.g. seas.discord.media:443/<route>) and generates slash/port failover candidates!
     */
    fun voiceWebSocketURLCandidates(scope: FeatureScope, rawEndpoint: String): List<String> {
        var ep = rawEndpoint.trim()
        if (ep.isEmpty()) return emptyList()
        val v = voiceConfig(scope) ?: return emptyList()
        val schemePrefix = v.ws_scheme?.takeIf { it.isNotEmpty() } ?: return emptyList()
        val queryTemplate = v.ws_query ?: return emptyList()

        val targetScheme = schemePrefix.replace("://", "").trim().lowercase()
        if (targetScheme.isEmpty()) return emptyList()

        // Strip scheme prefixes so we rebuild cleanly
        for (p in listOf("wss://", "ws://", "https://", "http://")) {
            if (ep.startsWith(p, ignoreCase = true)) {
                ep = ep.substring(p.length).trim()
                break
            }
        }
        val uri = try { URI("$schemePrefix$ep") } catch (_: Exception) { return emptyList() }
        val host = uri.host?.takeIf { it.isNotEmpty() } ?: return emptyList()
        val origPort = uri.port // -1 if unspecified
        val isDefaultPort = (targetScheme == "wss" && origPort == 443) || (targetScheme == "ws" && origPort == 80)

        // Parse template query params dynamically (zero hardcoded query strings!)
        val tplSuffix = if (queryTemplate.startsWith("/") || queryTemplate.startsWith("?")) queryTemplate else "/$queryTemplate"
        val tplQueryStr = try { URI("${schemePrefix}h$tplSuffix").rawQuery ?: "" } catch (_: Exception) { "" }
        val existingParams = LinkedHashMap<String, String>()
        fun parsePairs(qs: String?) {
            if (qs.isNullOrEmpty()) return
            for (part in qs.split("&")) {
                if (part.isEmpty()) continue
                val idx = part.indexOf('=')
                val k = if (idx >= 0) part.substring(0, idx) else part
                val valStr = if (idx >= 0) part.substring(idx + 1) else ""
                if (existingParams.keys.none { it.equals(k, ignoreCase = true) }) {
                    existingParams[k] = valStr
                }
            }
        }
        parsePairs(uri.rawQuery)
        parsePairs(tplQueryStr)
        val mergedQuery = existingParams.entries.joinToString("&") { (k, vl) -> if (vl.isEmpty()) k else "$k=$vl" }

        val normPath = uri.rawPath.orEmpty().ifEmpty { "/" }
        val primaryPort = if (isDefaultPort) -1 else origPort

        val results = LinkedHashSet<String>()
        fun addUrl(path: String, port: Int) {
            val hostPart = if (host.contains(":")) "[$host]" else host
            val authority = if (port > 0) "$hostPart:$port" else hostPart
            val qPart = if (mergedQuery.isNotEmpty()) "?$mergedQuery" else ""
            results.add("$targetScheme://$authority$path$qPart")
        }

        addUrl(normPath, primaryPort)
        if (normPath != "/") {
            val alt = if (normPath.endsWith("/")) normPath.dropLast(1).ifEmpty { "/" } else "$normPath/"
            addUrl(alt, primaryPort)
        }
        if (isDefaultPort) {
            addUrl(normPath, origPort)
            if (normPath != "/" && !normPath.endsWith("/")) {
                addUrl("$normPath/", origPort)
            }
        }
        return results.toList()
    }
}
