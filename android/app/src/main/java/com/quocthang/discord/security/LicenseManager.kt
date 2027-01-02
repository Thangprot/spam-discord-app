package com.quocthang.discord.security

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

data class DecoyNotificationPayload(
    val id: Long,
    val title: String,
    val body: String,
    val count: Int
)

data class LicenseUiState(
    val isActivated: Boolean = false,
    val isValidating: Boolean = false,
    val isLoadingUIBundle: Boolean = false,
    val licenseKey: String = "",
    val createdAtMs: Long? = null,
    val expiresAtMs: Long? = null,
    val allowedFeatures: Set<String> = emptySet(),
    val allowedFeaturesLabel: String = "",
    val uiBundle: RemoteUIBundleDTO? = null,
    val otaManifest: RemoteOtaManifestDTO? = null,
    val appliedOtaRevision: Int = 0,
    val statusMessage: String = "",
    val errorMessage: String? = null,
    val isRestrictedMode: Boolean = false,
    val pendingDecoyNotification: DecoyNotificationPayload? = null
) {
    fun hasFeature(scope: FeatureScope): Boolean {
        if (!isActivated) return false
        if (scope == FeatureScope.SUPPORT) return true
        if (allowedFeatures.contains("all")) return true
        if (scope == FeatureScope.TOKENS) {
            val tokenScopes = setOf("tokens", "spam", "treo_ngon", "fake_typing", "voice", "music", "live_mic", "fake_game", "auto_quest", "user_nuke")
            return allowedFeatures.any { it in tokenScopes }
        }
        return allowedFeatures.contains(scope.raw)
    }

    fun isFeatureInMaintenance(scope: FeatureScope): Boolean {
        return otaManifest?.maintenance_features?.contains(scope.raw) == true
    }
}

object LicenseManager {
    private const val PREF_SAVED_KEY = "QT_SavedLicenseKey_v3"
    private const val PREF_OTA_REV = "QT_AppliedOtaRev_v1"

    private val _state = MutableStateFlow(LicenseUiState())
    val state: StateFlow<LicenseUiState> = _state.asStateFlow()

    private val authMutex = Mutex()

    fun savedKey(): String = PersistentStorage.readString(PREF_SAVED_KEY) ?: ""

    suspend fun bootstrapIfSaved() {
        val k = savedKey()
        val rev = PersistentStorage.readString(PREF_OTA_REV)?.toIntOrNull() ?: 0
        _state.value = _state.value.copy(appliedOtaRevision = rev, licenseKey = k)
        if (k.isNotEmpty()) {
            activateKey(k, isAutoRestore = true)
        }
    }

    suspend fun activateKey(rawKey: String, isAutoRestore: Boolean = false): Boolean = authMutex.withLock {
        val key = rawKey.trim().uppercase()
        if (key.isEmpty()) {
            _state.value = _state.value.copy(errorMessage = "Vui lòng nhập License Key.")
            return false
        }

        _state.value = _state.value.copy(isValidating = true, errorMessage = null, statusMessage = "Đang xác thực Key với Cloudflare...")
        return try {
            val report = AppIntegrityAuditor.collectReport()
            val endpoint = if (isAutoRestore) "/config" else "/activate"
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = endpoint,
                bodyMap = mapOf(
                    "license_key" to key,
                    "machine_id" to MachineID.get(),
                    "integrity" to report.payload
                ),
                clazz = ConfigResponse::class.java,
                requireLayer4Proof = false
            )

            if (resp.decoyKey == true) {
                val nTitle = resp.decoyNotifyTitle?.takeIf { it.isNotBlank() } ?: "⚠️ Cảnh Báo Key Giả Mạo!"
                val nBody = resp.decoyNotifyBody?.takeIf { it.isNotBlank() }
                    ?: (resp.error ?: "Key bạn vừa nhập là Key FAKE và không thể sử dụng bất kỳ chức năng nào!")
                val nCount = (resp.decoyNotifyCount ?: 1).coerceIn(1, 5)
                SecurityGuard.clearSession()
                PersistentStorage.delete(PREF_SAVED_KEY)
                _state.value = LicenseUiState(
                    isActivated = false,
                    isValidating = false,
                    isLoadingUIBundle = false,
                    errorMessage = nBody,
                    pendingDecoyNotification = DecoyNotificationPayload(
                        id = System.currentTimeMillis(),
                        title = nTitle,
                        body = nBody,
                        count = nCount
                    )
                )
                return false
            }

            if (resp.silentKick == true || resp.keyLocked == true || resp.cracked == true) {
                forceLogout(if (resp.silentKick == true) null else (resp.error ?: "Key đã bị khóa hoặc phát hiện vi phạm."))
                return false
            }

            if (resp.valid != true) {
                val msg = resp.error ?: if (resp.expired == true) "License Key đã hết hạn!" else "Xác thực Key thất bại."
                if (isAutoRestore) {
                    forceLogout(msg)
                } else {
                    _state.value = _state.value.copy(isValidating = false, errorMessage = msg, statusMessage = "")
                }
                return false
            }

            val sTok = resp.sessionToken ?: ""
            val eph = resp.ephemeralKey ?: ""
            if (sTok.isEmpty() || !SecurityGuard.updateSessionToken(sTok, eph)) {
                _state.value = _state.value.copy(isValidating = false, errorMessage = "Chứng chỉ phiên máy chủ không hợp lệ.", statusMessage = "")
                return false
            }

            RemoteFeatureVault.applyAssets(resp.assets)
            PersistentStorage.saveString(key, PREF_SAVED_KEY)

            val feats = (resp.allowedFeatures ?: listOf("all")).map { it.lowercase() }.toSet()
            _state.value = _state.value.copy(
                isActivated = true,
                isValidating = false,
                isLoadingUIBundle = true,
                licenseKey = key,
                createdAtMs = resp.createdAt?.toLong(),
                expiresAtMs = resp.expiresAt?.toLong(),
                allowedFeatures = feats,
                allowedFeaturesLabel = resp.allowedFeaturesLabel ?: if (feats.contains("all")) "Full Tất Cả Chức Năng" else feats.joinToString(", "),
                otaManifest = resp.otaUpdate,
                isRestrictedMode = resp.restrictedMode == true,
                statusMessage = "Đang tải giao diện & cấu hình từ máy chủ...",
                errorMessage = null
            )

            // Zero-preload: fetch UI bundle immediately after auth
            val uiRoute = resp.uiBundleRoute?.takeIf { it.startsWith("/") } ?: "/ui-bundle"
            fetchUiBundleLocked(key, uiRoute)
            true
        } catch (e: ApiRejectionException) {
            if (isAutoRestore && e.isLicenseRejected) {
                forceLogout(e.message)
            } else {
                _state.value = _state.value.copy(isValidating = false, isLoadingUIBundle = false, errorMessage = e.message, statusMessage = "")
            }
            false
        } catch (e: Exception) {
            _state.value = _state.value.copy(
                isValidating = false,
                isLoadingUIBundle = false,
                errorMessage = "Lỗi kết nối máy chủ: ${e.message ?: "Không xác định"}",
                statusMessage = ""
            )
            false
        }
    }

    private suspend fun fetchUiBundleLocked(key: String, route: String) {
        try {
            val report = AppIntegrityAuditor.collectReport()
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = route,
                bodyMap = mapOf(
                    "license_key" to key,
                    "machine_id" to MachineID.get(),
                    "integrity" to report.payload
                ),
                clazz = RemoteUIBundleResponseDTO::class.java,
                requireLayer4Proof = true
            )
            if (resp.valid == true && resp.ui_bundle != null) {
                val feats = resp.allowed_features?.map { it.lowercase() }?.toSet() ?: _state.value.allowedFeatures
                _state.value = _state.value.copy(
                    isLoadingUIBundle = false,
                    uiBundle = resp.ui_bundle,
                    allowedFeatures = feats,
                    allowedFeaturesLabel = resp.allowed_features_label ?: _state.value.allowedFeaturesLabel,
                    otaManifest = resp.ota_update ?: _state.value.otaManifest,
                    statusMessage = "Đã kích hoạt thành công!"
                )
            } else {
                _state.value = _state.value.copy(isLoadingUIBundle = false, statusMessage = "Đã kích hoạt!")
            }
        } catch (_: Exception) {
            _state.value = _state.value.copy(isLoadingUIBundle = false, statusMessage = "Đã kích hoạt!")
        }
    }

    suspend fun authorizeFeature(scope: FeatureScope): Boolean {
        val cur = _state.value
        if (!cur.isActivated || cur.licenseKey.isEmpty()) return false
        if (!cur.hasFeature(scope)) {
            _state.value = cur.copy(errorMessage = "Key của bạn không bao gồm chức năng: ${scope.labelVi}")
            return false
        }
        if (RemoteFeatureVault.hasValidPermit(scope)) return true

        return try {
            val report = AppIntegrityAuditor.collectReport()
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = "/feature-auth",
                bodyMap = mapOf(
                    "license_key" to cur.licenseKey,
                    "machine_id" to MachineID.get(),
                    "feature" to scope.raw,
                    "integrity" to report.payload
                ),
                clazz = FeatureAuthResponse::class.java,
                requireLayer4Proof = true
            )

            if (resp.silentKick == true || resp.keyLocked == true || resp.cracked == true) {
                forceLogout(if (resp.silentKick == true) null else resp.error)
                return false
            }

            if (resp.sessionExpired == true) {
                // Re-authenticate session once automatically
                if (activateKey(cur.licenseKey, isAutoRestore = true)) {
                    return authorizeFeature(scope)
                }
                return false
            }

            if (resp.valid == true && resp.config != null) {
                if (!resp.sessionToken.isNullOrEmpty()) {
                    SecurityGuard.updateSessionToken(resp.sessionToken, resp.ephemeralKey)
                }
                val expRaw = resp.featureExp ?: ((System.currentTimeMillis() / 1000.0) + 1800.0)
                val expSec = if (expRaw > 100_000_000_000.0) expRaw / 1000.0 else expRaw
                RemoteFeatureVault.applyScopedConfig(resp.config, scope, resp.featureToken ?: "", expSec)
                resp.allowedFeatures?.let { af ->
                    _state.value = _state.value.copy(allowedFeatures = af.map { it.lowercase() }.toSet())
                }
                return true
            }

            if (resp.silentReject != true && !resp.error.isNullOrEmpty()) {
                _state.value = _state.value.copy(errorMessage = resp.error)
            }
            false
        } catch (e: Exception) {
            _state.value = _state.value.copy(errorMessage = "Lỗi xác thực chức năng ${scope.labelVi}: ${e.message}")
            false
        }
    }

    suspend fun checkOtaUpdate(): RemoteOtaManifestDTO? {
        val cur = _state.value
        if (!cur.isActivated || cur.licenseKey.isEmpty()) return null
        return try {
            val report = AppIntegrityAuditor.collectReport()
            val route = cur.otaManifest?.check_route?.takeIf { it.startsWith("/") } ?: "/app-update/check"
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = route,
                bodyMap = mapOf(
                    "license_key" to cur.licenseKey,
                    "machine_id" to MachineID.get(),
                    "current_revision" to cur.appliedOtaRevision,
                    "integrity" to report.payload
                ),
                clazz = RemoteOtaCheckResponseDTO::class.java,
                requireLayer4Proof = true
            )
            if (resp.valid == true && resp.ota_update != null) {
                _state.value = _state.value.copy(otaManifest = resp.ota_update)
                resp.ota_update
            } else null
        } catch (_: Exception) {
            null
        }
    }

    suspend fun applyOtaHotfix(): String {
        val cur = _state.value
        if (!cur.isActivated || cur.licenseKey.isEmpty()) return "Chưa kích hoạt Key."
        return try {
            val report = AppIntegrityAuditor.collectReport()
            val route = cur.otaManifest?.apply_route?.takeIf { it.startsWith("/") } ?: "/app-update/apply"
            val resp = SecureAPIClient.sendEncryptedRequest(
                endpoint = route,
                bodyMap = mapOf(
                    "license_key" to cur.licenseKey,
                    "machine_id" to MachineID.get(),
                    "current_revision" to cur.appliedOtaRevision,
                    "integrity" to report.payload
                ),
                clazz = RemoteOtaApplyResponseDTO::class.java,
                requireLayer4Proof = true
            )
            if (resp.valid == true) {
                val rev = resp.applied_revision ?: cur.otaManifest?.patch_revision ?: cur.appliedOtaRevision
                PersistentStorage.saveString(rev.toString(), PREF_OTA_REV)
                RemoteFeatureVault.clearAllFunctionalData()
                _state.value = _state.value.copy(
                    appliedOtaRevision = rev,
                    otaManifest = resp.ota_update ?: cur.otaManifest,
                    uiBundle = resp.ui_bundle ?: cur.uiBundle
                )
                "Đã cập nhật nóng bản vá #$rev (${resp.version_label ?: ""}) thành công!"
            } else {
                resp.error ?: "Cập nhật thất bại."
            }
        } catch (e: Exception) {
            "Lỗi cập nhật OTA: ${e.message}"
        }
    }

    fun forceLogout(reason: String? = null) {
        SecurityGuard.clearSession()
        PersistentStorage.delete(PREF_SAVED_KEY)
        _state.value = LicenseUiState(
            isActivated = false,
            errorMessage = reason
        )
    }

    fun clearError() {
        _state.value = _state.value.copy(errorMessage = null)
    }

    fun clearPendingDecoyNotification() {
        _state.value = _state.value.copy(pendingDecoyNotification = null)
    }
}
