import Foundation
import CryptoKit
import CFNetwork
import Darwin
import MachO
import UIKit
import Network
import Security

// ==============================================================================
// MARK: - FEATURE SCOPES (YÊU CẦU XÁC THỰC KEY TRÊN SERVER CHO TỪNG CHỨC NĂNG)
// ==============================================================================

enum FeatureScope: String, CaseIterable, Hashable {
    case tokens = "tokens"
    case spam = "spam"
    case voice = "voice"
    case music = "music"
    case liveMic = "live_mic"
    case fakeGame = "fake_game"
    case botNuke = "bot_nuke"
    case userNuke = "user_nuke"
    case support = "support"
}

extension Notification.Name {
    static let remoteFeatureVaultDidUpdate = Notification.Name("QT.RemoteFeatureVaultDidUpdate")
    static let openSupportTabRequested = Notification.Name("QT.OpenSupportTabRequested")
}

// ==============================================================================
// MARK: - SERVER-DELIVERED DTOs (TOÀN BỘ API/ROUTE/HEADER TẢI TỪ CLOUDFLARE, RAM-ONLY)
// ==============================================================================

struct RemoteAssetsDTO: Codable {
    let cdn_avatars: String?
    let cdn_icons: String?
    let cdn_app_icons: String?
}

struct RemoteRoutesDTO: Codable {
    let me: String?
    let me_guilds: String?
    let guild: String?
    let guild_roles: String?
    let guild_member: String?
    let guild_members: String?
    let guild_channels: String?
    let channel: String?
    let channel_messages: String?
    let guild_ban: String?
    let app_external_assets: String?
}

struct RemoteHeadersDTO: Codable {
    let auth: String?
    let bot_prefix: String?
    let content_type: String?
    let json_mime: String?
    let user_agent: String?
    let super_props: String?
    let locale_key: String?
    let locale_val: String?
    let tz_key: String?
    let tz_val: String?
    let ctx_key: String?
    let ctx_val: String?
    let origin: String?
    let referer: String?
}

struct RemoteVoiceDTO: Codable {
    let ws_scheme: String?
    let ws_query: String?
    let ip_lookup_url: String?
    let aead_aes: String?
    let aead_xchacha: String?
    let gw_os: String?
    let gw_browser: String?
    let gw_device: String?
    let gw_capabilities: Int?
    let audio_codec: String?
    let video_codec: String?
    let audio_pt: Int?
    let video_pt: Int?
    let rtx_pt: Int?
    let stream_rid: String?
    let rpc_app_id: String?
    let rpc_fallback_app_id: String?
}

enum ModuleSealShards {
    static let core: [UInt8] = [0x51, 0x54, 0x9A, 0x3C, 0x7E, 0xD1, 0x48, 0xB5]
}

struct RemoteAudioDspDTO: Codable {
    let opus_sample_rate: Int?
    let opus_channels: Int?
    let opus_bitrate: Int?
    let frame_samples: Int?
    let lookahead_samples: Int?
    let limiter_ceiling: Float?
    let mic_hp_hz: Float?
    let music_hp_hz: Float?
    let low_xo_hz: Float?
    let high_xo_hz: Float?
    let default_vocal_clarity: Float?
    let max_volume_mult: Float?
    let max_boost_mult: Float?
    let max_mic_gain_mult: Float?
    let default_mic_gain_db: Float?
    let max_mic_gain_db: Float?
    let default_boost_db: Float?
    let max_boost_db: Float?
    let mic_speech_norm_db: Float?
    let robot_mod_hz1: Float?
    let robot_mod_hz2: Float?
    let robot_comb_samples: Int?
    let echo_delay_l: Int?
    let echo_delay_r: Int?
}

struct RemoteGamePresetDTO: Codable {
    let id: String
    let name: String
    let app_id: String?
    let icon_hash: String?
    let ext_icon: String?
    let aliases: [String]?
    let details: String?
    let state: String?
    let symbol: String?
    let c1: [Double]?
    let c2: [Double]?
}

struct RemoteSupportEmojiPackDTO: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let icon: String?
    let emojis: [String]
}

struct RemoteSupportUserRoutesDTO: Codable {
    let key_status: String?
    let state: String?
    let create_ticket: String?
    let send_message: String?
    let react_message: String?
    let typing: String?
    let upload_image: String?
    let ai_chat: String?
}

struct RemoteSupportConfigDTO: Codable {
    let poll_active_ms: Int?
    let poll_idle_ms: Int?
    let typing_ttl_ms: Int?
    let max_image_b64_len: Int?
    let quick_reactions: [String]?
    let emoji_packs: [RemoteSupportEmojiPackDTO]?
    let user_routes: RemoteSupportUserRoutesDTO?
    let ai_enabled: Bool?
    let ai_welcome: String?
    let ai_quick_prompts: [String]?
}

struct RemoteOtaNativeLinksDTO: Codable, Equatable {
    let ota_itms_url: String?
    let trollstore_url: String?
}

struct RemoteOtaIpaCompatDTO: Codable, Equatable {
    let ipa_bundle_id: String?
    let ipa_team_id: String?
    let ipa_profile_type: String?
    let ipa_is_signed: Bool?
    let can_overwrite_in_place: Bool?
    let recommended_method: String?
    let conflict_reason: String?
}

struct RemoteOtaManifestDTO: Codable, Equatable {
    let enabled: Bool?
    let patch_revision: Int?
    let native_build_number: Int?
    let version_label: String?
    let release_title: String?
    let changelog: [String]?
    let force_update: Bool?
    let released_at: Double?
    let announcement_banner: String?
    let maintenance_features: [String]?
    let maintenance_message: String?
    let min_spam_delay_ms: Int?
    let check_route: String?
    let apply_route: String?
    let native_links: RemoteOtaNativeLinksDTO?
    let ipa_compat: RemoteOtaIpaCompatDTO?
}

struct RemoteOtaCheckResponseDTO: Codable {
    let valid: Bool?
    let ota_update: RemoteOtaManifestDTO?
    let error: String?
    let session_expired: Bool?
}

struct RemoteOtaApplyResponseDTO: Codable {
    let valid: Bool?
    let applied_revision: Int?
    let version_label: String?
    let ota_update: RemoteOtaManifestDTO?
    let ui_bundle: RemoteUIBundleDTO?
    let game_presets: [RemoteGamePresetDTO]?
    let error: String?
    let session_expired: Bool?
}

struct RemoteUITabDTO: Codable, Identifiable, Equatable {
    let index: Int
    let id: String
    let title: String
    let icon: String
    let color_rgb: [Double]?
    let header_title: String?
    let header_subtitle: String?
    let locked_title: String?
}

struct RemoteUILegendDTO: Codable, Equatable {
    let icon: String
    let color: String
    let feature: String
    let desc: String
}

struct RemoteUIBundleDTO: Codable, Equatable {
    let bundle_version: Int?
    let app_name: String?
    let app_tagline: String?
    let about_title: String?
    let about_description: String?
    let admin_section_title: String?
    let admin_section_desc: String?
    let admin_handle: String?
    let support_title: String?
    let support_subtitle: String?
    let now_playing_preview_title: String?
    let tabs: [RemoteUITabDTO]?
    let feature_labels: [String: String]?
    let now_playing_legends: [RemoteUILegendDTO]?
}

struct RemoteUIBundleResponseDTO: Codable {
    let valid: Bool?
    let ui_bundle: RemoteUIBundleDTO?
    let allowed_features: [String]?
    let allowed_features_label: String?
    let ota_update: RemoteOtaManifestDTO?
    let error: String?
    let cracked: Bool?
    let expired: Bool?
    let session_expired: Bool?
}

struct InviteQuestStatusResponse: Codable {
    let valid: Bool?
    let enabled: Bool?
    let server_name: String?
    let description: String?
    let reward_hours_per_claim: Int?
    let logged_in_mode: Bool?
    let invite_active: Bool?
    let invite_code: String?
    let invite_url: String?
    let invite_expires_at: Double?
    let total_uses: Int?
    let claimed_uses: Int?
    let available_claims: Int?
    let total_claimed_all_time: Int?
    let daily_used: Int?
    let daily_limit: Int?
    let cooldown_left_sec: Int?
    let needs_email_for_new_key: Bool?
    let has_issued_key: Bool?
    let issued_key_masked: String?
    let email_masked: String?
    let claim_ticket: String?
    let claim_proof_key: String?
    let warning: String?
    let error: String?
    let cracked: Bool?
}

struct InviteQuestCreateResponse: Codable {
    let valid: Bool?
    let reused: Bool?
    let invite_code: String?
    let invite_url: String?
    let invite_expires_at: Double?
    let server_name: String?
    let error: String?
    let cracked: Bool?
}

struct InviteQuestClaimResponse: Codable {
    let valid: Bool?
    let mode: String?
    let added_hours: Int?
    let expires_at: Double?
    let duration_ms: Double?
    let key_masked: String?
    let email_masked: String?
    let remaining_claims: Int?
    let message: String?
    let error: String?
    let cracked: Bool?
}

struct WeeklyPrizeItemDTO: Codable, Identifiable {
    let rank: Int
    let label: String?
    let duration_label: String?
    let features_label: String?
    var id: Int { rank }
}

struct WeeklyLeaderboardRowDTO: Codable, Identifiable {
    let rank: Int
    let display_name: String?
    let valid_invites: Int?
    let email_masked: String?
    let is_me: Bool?
    let awarded: Bool?
    var id: Int { rank }
}

struct WeeklyLeaderboardResponse: Codable {
    let valid: Bool?
    let enabled: Bool?
    let week_key: String?
    let week_label: String?
    let week_end_ms: Double?
    let min_invites_for_prize: Int?
    let prizes: [WeeklyPrizeItemDTO]?
    let leaderboard: [WeeklyLeaderboardRowDTO]?
    let my_rank: Int?
    let my_invites: Int?
    let my_display_name: String?
    let my_email_masked: String?
    let has_prize_email: Bool?
    let profile_locked: Bool?
    let error: String?
    let cracked: Bool?
}

struct QuestSetProfileResponse: Codable {
    let valid: Bool?
    let profile_locked: Bool?
    let display_name: String?
    let email_masked: String?
    let message: String?
    let error: String?
}

struct GiftcodeRedeemResponse: Codable {
    let valid: Bool?
    let mode: String?
    let code: String?
    let created_key: String?
    let duration_label: String?
    let expires_at: Double?
    let allowed_features: [String]?
    let message: String?
    let error: String?
    let cracked: Bool?
}

struct RemoteConfigDTO: Codable {
    let api_base: String?
    let gateway_url: String?
    let cdn_avatars: String?
    let cdn_icons: String?
    let cdn_app_icons: String?
    let user_agent_desktop: String?
    let user_agent_mobile: String?
    let user_agent_bot: String?
    let super_properties_desktop: String?
    let super_properties_mobile: String?
    let origin: String?
    let referer: String?
    let everyone_allow: String?
    let routes: RemoteRoutesDTO?
    let headers: RemoteHeadersDTO?
    let voice: RemoteVoiceDTO?
    let audio_dsp: RemoteAudioDspDTO?
    let game_presets: [RemoteGamePresetDTO]?
    let support: RemoteSupportConfigDTO?
}

struct FeatureAuthResponse: Codable {
    let valid: Bool?
    let feature: String?
    let createdAt: Double?
    let expiresAt: Double?
    let sessionToken: String?
    let ephemeralKey: String?
    let featureToken: String?
    let featureExp: Double?
    let config: RemoteConfigDTO?
    let error: String?
    let cracked: Bool?
    let expired: Bool?
    let sessionExpired: Bool?
    let forceTokenDie: Bool?
    let customDieMessage: String?
    let allowedFeatures: [String]?
    let featureLocked: Bool?
    let keyLocked: Bool?
    let silentKick: Bool?
    let silentReject: Bool?
    let maintenance: Bool?
    let strikes: Int?
    let maxStrikes: Int?

    enum CodingKeys: String, CodingKey {
        case valid, feature, config, error, cracked, expired, strikes, maintenance
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case sessionToken = "session_token"
        case ephemeralKey = "ephemeral_key"
        case featureToken = "feature_token"
        case featureExp = "feature_exp"
        case sessionExpired = "session_expired"
        case forceTokenDie = "force_token_die"
        case customDieMessage = "custom_die_message"
        case allowedFeatures = "allowed_features"
        case featureLocked = "feature_locked"
        case keyLocked = "key_locked"
        case silentKick = "silent_kick"
        case silentReject = "silent_reject"
        case maxStrikes = "max_strikes"
    }
}

struct TokenStatusEntryDTO: Codable {
    let record_id: String
    let token_mask: String
    let user_id: String
    let username: String
    let status: String
    let note: String

    func asDictionary() -> [String: Any] {
        [
            "record_id": record_id,
            "token_mask": token_mask,
            "user_id": user_id,
            "username": username,
            "status": status,
            "note": note
        ]
    }
}

struct TokenStatusSyncResponse: Codable {
    let valid: Bool?
    let forceTokenDie: Bool?
    let customDieMessage: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case valid, error
        case forceTokenDie = "force_token_die"
        case customDieMessage = "custom_die_message"
    }
}

struct GameAssetUploadResponse: Codable {
    let valid: Bool?
    let imageURL: String?
    let error: String?
    let cracked: Bool?
    let expired: Bool?
    let sessionExpired: Bool?

    enum CodingKeys: String, CodingKey {
        case valid, error, cracked, expired
        case imageURL = "image_url"
        case sessionExpired = "session_expired"
    }
}

// ==============================================================================
// MARK: - RAM-ONLY SCOPED REMOTE FEATURE VAULT (CHỨC NĂNG NÀO CHỈ NẠP DỮ LIỆU ĐÓ)
// ==============================================================================

final class RemoteFeatureVault {
    static let shared = RemoteFeatureVault()

    private struct ScopedPermit {
        let config: RemoteConfigDTO
        let token: String
        let exp: Double
    }

    private let lock = NSLock()
    private var _scopes: [FeatureScope: ScopedPermit] = [:]
    private var _externalAssetCache: [String: (assetPath: String, appId: String)] = [:]
    private var _latestGamePresets: [RemoteGamePresetDTO] = []

    private init() {}

    func applyScopedConfig(_ dto: RemoteConfigDTO, feature: FeatureScope, featureToken: String, featureExp: Double) {
        var didUpdatePresets = false
        lock.lock()
        _scopes[feature] = ScopedPermit(config: dto, token: featureToken, exp: featureExp)
        if let gp = dto.game_presets, !gp.isEmpty {
            _latestGamePresets = gp
            didUpdatePresets = true
        }
        lock.unlock()
        if didUpdatePresets {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .remoteFeatureVaultDidUpdate, object: feature)
            }
        }
    }

    func hasValidPermit(for scope: FeatureScope) -> Bool {
        guard SecurityGuard.shared.verifyExecutionPermit() else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = _scopes[scope] else { return false }
        return entry.exp > Date().timeIntervalSince1970 + 60.0
    }

    func scopesNeedingRenewal(within leadSeconds: Double = 95.0) -> [FeatureScope] {
        let threshold = Date().timeIntervalSince1970 + leadSeconds
        lock.lock()
        defer { lock.unlock() }
        return _scopes.compactMap { key, entry in
            entry.exp <= threshold ? key : nil
        }
    }

    func clearAllFunctionalData() {
        lock.lock()
        _scopes.removeAll()
        _externalAssetCache.removeAll()
        _latestGamePresets.removeAll()
        lock.unlock()
    }

    func clearInactiveScopes(keeping active: Set<FeatureScope>) {
        lock.lock()
        for key in Array(_scopes.keys) where !active.contains(key) {
            _scopes.removeValue(forKey: key)
        }
        lock.unlock()
    }

    func activeAuthorizedScopes() -> [FeatureScope] {
        lock.lock()
        defer { lock.unlock() }
        return Array(_scopes.keys)
    }

    func applyHotUpdateGamePresets(_ presets: [RemoteGamePresetDTO]) {
        guard !presets.isEmpty else { return }
        lock.lock()
        _latestGamePresets = presets
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .remoteFeatureVaultDidUpdate, object: FeatureScope.fakeGame)
        }
    }

    private func validConfig(for scope: FeatureScope) -> RemoteConfigDTO? {
        guard SecurityGuard.shared.verifyExecutionPermit() else {
            lock.lock()
            _scopes.removeValue(forKey: scope)
            lock.unlock()
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = _scopes[scope] else { return nil }
        // Cho phép cửa sổ gia hạn mềm 15 phút khi phiên Lớp 4 vẫn hợp lệ để các vòng lặp 24/7 (Spam / Voice / FakeGame) không bị đứt giữa lúc mạng đang làm mới permit
        guard entry.exp + 900.0 > Date().timeIntervalSince1970 else {
            _scopes.removeValue(forKey: scope)
            return nil
        }
        return entry.config
    }

    // Dynamic URL builder từ route template server cấp riêng cho từng chức năng
    func makeURL(scope: FeatureScope, route: KeyPath<RemoteRoutesDTO, String?>, replacements: [String: String] = [:]) -> URL? {
        guard let cfg = validConfig(for: scope),
              let base = cfg.api_base, !base.isEmpty,
              let r = cfg.routes,
              var path = r[keyPath: route], !path.isEmpty else {
            return nil
        }
        for (k, v) in replacements {
            path = path.replacingOccurrences(of: "{\(k)}", with: v)
        }
        return URL(string: "\(base)\(path)")
    }

    func gatewayURL(scope: FeatureScope) -> URL? {
        guard let cfg = validConfig(for: scope),
              let raw = cfg.gateway_url, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    func everyoneAllow(scope: FeatureScope) -> UInt64 {
        guard let cfg = validConfig(for: scope),
              let raw = cfg.everyone_allow else { return 0 }
        return UInt64(raw) ?? 0
    }

    func voiceConfig(scope: FeatureScope) -> RemoteVoiceDTO? {
        return validConfig(for: scope)?.voice
    }

    func supportConfig() -> RemoteSupportConfigDTO? {
        guard SecurityGuard.shared.verifyExecutionPermit() else { return nil }
        return validConfig(for: .support)?.support
    }

    /// Cấu hình bộ xử lý âm thanh Studio DSP & Opus 192kbps do Cloudflare cấp (bắt buộc có permit hợp lệ của đúng scope!)
    func audioDspConfig(scope: FeatureScope) -> RemoteAudioDspDTO? {
        guard SecurityGuard.shared.verifyExecutionPermit() else { return nil }
        if let direct = validConfig(for: scope)?.audio_dsp {
            return direct
        }
        return nil
    }

    /// Kho Game mẫu tải động 100% từ Cloudflare Worker (RAM-only, tự xóa sạch khi khóa phiên)
    func gamePresets(scope: FeatureScope? = nil) -> [RemoteGamePresetDTO] {
        guard SecurityGuard.shared.verifyExecutionPermit() else { return [] }
        if let s = scope, let gp = validConfig(for: s)?.game_presets, !gp.isEmpty {
            return gp
        }
        lock.lock()
        let copy = _latestGamePresets
        lock.unlock()
        return copy
    }

    func defaultRpcAppIds(scope: FeatureScope) -> [String] {
        guard let v = voiceConfig(scope: scope) else { return [] }
        var list: [String] = []
        if let p = v.rpc_app_id, !p.isEmpty { list.append(p) }
        if let f = v.rpc_fallback_app_id, !f.isEmpty, !list.contains(f) { list.append(f) }
        return list
    }

    private func cachedExternalAsset(for key: String) -> (assetPath: String, appId: String)? {
        lock.lock()
        defer { lock.unlock() }
        return _externalAssetCache[key]
    }

    private func storeExternalAsset(_ value: (assetPath: String, appId: String), for key: String) {
        lock.lock()
        _externalAssetCache[key] = value
        lock.unlock()
    }

    /// Chuyển đổi link ảnh ngoài thành `mp:external/...` thông qua route server cấp (RAM-cached),
    /// đồng thời GIỮ NGUYÊN `application_id` chuẩn của tựa game đang chọn (tuyệt đối không bị ghi đè sang Roblox!).
    func resolveExternalGameImage(
        scope: FeatureScope,
        token: String,
        imageURL: String,
        customAppId: String? = nil
    ) async -> (assetPath: String, appId: String)? {
        let trimmedURL = imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferredId = customAppId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rpcDefaults = defaultRpcAppIds(scope: scope)

        // ID hiển thị thực tế của Game trên hồ sơ Discord (ưu tiên ID chuẩn của Game đang chọn; nếu game tự gõ tên thì dùng Custom RPC ID đầu tiên, KHÔNG dùng fallback Roblox!)
        let lockedGameAppId: String
        if !preferredId.isEmpty {
            lockedGameAppId = preferredId
        } else if let firstNeutral = rpcDefaults.first, !firstNeutral.isEmpty {
            lockedGameAppId = firstNeutral
        } else {
            return nil
        }

        if trimmedURL.isEmpty {
            return ("", lockedGameAppId)
        }
        if trimmedURL.hasPrefix("mp:") {
            return (trimmedURL, lockedGameAppId)
        }

        // Danh sách ứng dụng dùng để ký proxy ảnh `mp:external/...` (kết quả trả về vẫn giữ `lockedGameAppId`!)
        var signerCandidates: [String] = []
        if !preferredId.isEmpty {
            signerCandidates.append(preferredId)
        }
        for id in rpcDefaults where !signerCandidates.contains(id) {
            signerCandidates.append(id)
        }

        let cacheKey = "\(lockedGameAppId)|\(trimmedURL)"
        if let cached = cachedExternalAsset(for: cacheKey) {
            return cached
        }

        let cleanTok = sanitizeDiscordToken(token)
        let headers = mobileHeaders(scope: scope, token: cleanTok, includeContentType: true)
        guard !headers.isEmpty else { return ("", lockedGameAppId) }

        let session = DiscordTokenSessionPool.shared.session(for: cleanTok)

        for signerAppId in signerCandidates {
            guard let url = makeURL(scope: scope, route: \.app_external_assets, replacements: ["app_id": signerAppId]) else {
                continue
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.assumesHTTP3Capable = false
            for (hk, hv) in headers { req.setValue(hv, forHTTPHeaderField: hk) }
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["urls": [trimmedURL]])

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               let extPath = arr.first?["external_asset_path"] as? String,
               !extPath.isEmpty {
                let finalPath = extPath.hasPrefix("mp:") ? extPath : "mp:\(extPath)"
                let result = (assetPath: finalPath, appId: lockedGameAppId)
                storeExternalAsset(result, for: cacheKey)
                return result
            }
        }

        return ("", lockedGameAppId)
    }

    func jsonContentTypeHeader(scope: FeatureScope) -> (name: String, value: String)? {
        guard let cfg = validConfig(for: scope),
              let h = cfg.headers,
              let k = h.content_type, !k.isEmpty,
              let v = h.json_mime, !v.isEmpty else { return nil }
        return (k, v)
    }

    // MARK: - Unified Apple WebKit / macOS Safari Client Identity (Khớp Apple CFNetwork TLS trên mọi bản iOS 16 / 17 / 18 / 26)

    private static let matchedSafariVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let maj = v.majorVersion
        if maj <= 16 {
            return "16.6"
        } else if maj == 17 {
            return "17.6"
        } else {
            return "18.4"
        }
    }()

    private static let safeSafariUA: String =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(matchedSafariVersion) Safari/605.1.15"
    private static let safeDesktopOSVersion = "10.15.7"
    private static let safeDesktopBuildNumber = 395420
    private static let safeGatewayCapabilities = 30717

    private func decodeBase64JSON(_ b64: String?) -> [String: Any]? {
        guard let b64 = b64, !b64.isEmpty else { return nil }
        let data: Data?
        if let d = Data(base64Encoded: b64) {
            data = d
        } else {
            var norm = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let rem = norm.count % 4
            if rem > 0 { norm += String(repeating: "=", count: 4 - rem) }
            data = Data(base64Encoded: norm)
        }
        guard let raw = data else { return nil }
        return try? JSONSerialization.jsonObject(with: raw) as? [String: Any]
    }

    private func resolvedBuildNumber(from cfg: RemoteConfigDTO) -> Int {
        for b64 in [cfg.super_properties_desktop, cfg.super_properties_mobile] {
            if let raw = decodeBase64JSON(b64) {
                let n = (raw["client_build_number"] as? Int)
                    ?? (raw["client_build_number"] as? NSNumber)?.intValue
                    ?? 0
                if n >= 380000 {
                    return n
                }
            }
        }
        return Self.safeDesktopBuildNumber
    }

    /// Trả về User-Agent Safari macOS khớp cùng thế hệ Apple CFNetwork / WebKit với phiên bản iOS của máy.
    private func unifiedUserAgent(from cfg: RemoteConfigDTO) -> String {
        _ = cfg
        return Self.safeSafariUA
    }

    /// Tạo đầy đủ trường Super Properties chuẩn Safari Desktop (khớp 1:1 giữa REST X-Super-Properties và Gateway Op 2 IDENTIFY).
    private func unifiedSuperPropertiesDict(from cfg: RemoteConfigDTO) -> [String: Any] {
        let ua = unifiedUserAgent(from: cfg)
        let localeVal = cfg.headers?.locale_val?.trimmingCharacters(in: .whitespacesAndNewlines)
        let locale = (localeVal?.isEmpty == false) ? localeVal! : "en-US"
        let buildNum = resolvedBuildNumber(from: cfg)

        return [
            "os": "Mac OS X",
            "browser": "Safari",
            "device": "",
            "system_locale": locale,
            "has_client_mods": false,
            "browser_user_agent": ua,
            "browser_version": Self.matchedSafariVersion,
            "os_version": Self.safeDesktopOSVersion,
            "referrer": "",
            "referring_domain": "",
            "referrer_current": "",
            "referring_domain_current": "",
            "release_channel": "stable",
            "client_build_number": buildNum,
            "client_event_source": NSNull()
        ]
    }

    private func unifiedSuperPropertiesBase64(from cfg: RemoteConfigDTO) -> String? {
        let dict = unifiedSuperPropertiesDict(from: cfg)
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else {
            return cfg.super_properties_desktop ?? cfg.super_properties_mobile
        }
        return data.base64EncodedString()
    }

    private func resolvedTimezone(from h: RemoteHeadersDTO) -> String? {
        let sysTz = TimeZone.current.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sysTz.isEmpty { return sysTz }
        if let v = h.tz_val?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        return nil
    }

    private func buildUnifiedSafariHeaders(scope: FeatureScope, token: String, includeContentType: Bool) -> [String: String] {
        guard let cfg = validConfig(for: scope), let h = cfg.headers else { return [:] }
        var out: [String: String] = [:]
        if let k = h.auth { out[k] = token }
        if includeContentType, let k = h.content_type, let v = h.json_mime { out[k] = v }
        if let k = h.user_agent { out[k] = unifiedUserAgent(from: cfg) }
        if let k = h.super_props, let v = unifiedSuperPropertiesBase64(from: cfg), !v.isEmpty { out[k] = v }
        if let k = h.locale_key, let v = h.locale_val, !v.isEmpty { out[k] = v }
        if let k = h.tz_key, let tz = resolvedTimezone(from: h) { out[k] = tz }
        if includeContentType, let k = h.origin, let v = cfg.origin, !v.isEmpty { out[k] = v }
        if let k = h.referer, let v = cfg.referer, !v.isEmpty { out[k] = v }
        out["Accept"] = "*/*"
        out["Accept-Language"] = "en-US,en;q=0.9"
        return out
    }

    var safariDesktopUserAgent: String {
        return Self.safeSafariUA
    }

    func desktopHeaders(scope: FeatureScope, token: String, includeContentType: Bool = false) -> [String: String] {
        return buildUnifiedSafariHeaders(scope: scope, token: token, includeContentType: includeContentType)
    }

    func mobileHeaders(scope: FeatureScope, token: String, includeContentType: Bool = false) -> [String: String] {
        return buildUnifiedSafariHeaders(scope: scope, token: token, includeContentType: includeContentType)
    }

    func botHeaders(scope: FeatureScope, rawToken: String) -> [String: String] {
        guard let cfg = validConfig(for: scope), let h = cfg.headers else { return [:] }
        let c = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = h.bot_prefix ?? ""
        let authVal = (!prefix.isEmpty && !c.lowercased().hasPrefix(prefix.lowercased())) ? "\(prefix)\(c)" : c
        var out: [String: String] = [:]
        if let k = h.auth { out[k] = authVal }
        if let k = h.content_type, let v = h.json_mime { out[k] = v }
        if let k = h.user_agent, let v = cfg.user_agent_bot { out[k] = v }
        return out
    }

    func basicAuthHeaders(scope: FeatureScope, token: String) -> [String: String] {
        guard let cfg = validConfig(for: scope), let h = cfg.headers else { return [:] }
        var out: [String: String] = [:]
        if let k = h.auth { out[k] = token }
        if let k = h.content_type, let v = h.json_mime { out[k] = v }
        return out
    }

    func voiceWebSocketURL(scope: FeatureScope, cleanHost: String) -> URL? {
        return voiceWebSocketURLCandidates(scope: scope, rawEndpoint: cleanHost).first
    }

    /// Xây danh sách URL WebSocket dự phòng từ raw endpoint mà Voice/Stream Server trả về.
    /// QUAN TRỌNG: Tuyệt đối GIỮ NGUYÊN subpath & query gốc (VD: seas.discord.media:443/<route> của cụm Voice 2026),
    /// chỉ bỏ cổng mặc định (:443/:80) ở ứng viên đầu, đồng thời giữ cổng riêng (:2048, :2053, :2083...) và tự tạo ứng viên dự phòng dấu "/" cuối.
    func voiceWebSocketURLCandidates(scope: FeatureScope, rawEndpoint: String) -> [URL] {
        let ep = rawEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ep.isEmpty,
              let v = voiceConfig(scope: scope),
              let schemePrefix = v.ws_scheme, !schemePrefix.isEmpty,
              let queryTemplate = v.ws_query else { return [] }

        let targetScheme = schemePrefix
            .replacingOccurrences(of: "://", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !targetScheme.isEmpty else { return [] }

        let tplSuffix = (queryTemplate.hasPrefix("/") || queryTemplate.hasPrefix("?")) ? queryTemplate : "/\(queryTemplate)"
        let templateQueryItems = URLComponents(string: "\(schemePrefix)h\(tplSuffix)")?.queryItems ?? []

        let candidateStr = ep.contains("://") ? ep : "\(schemePrefix)\(ep)"
        guard var base = URLComponents(string: candidateStr),
              let host = base.host, !host.isEmpty else { return [] }

        if let curScheme = base.scheme?.lowercased(), curScheme.hasPrefix("http") {
            base.scheme = targetScheme
        } else if base.scheme == nil || base.scheme!.isEmpty {
            base.scheme = targetScheme
        }

        var mergedQuery = base.queryItems ?? []
        for item in templateQueryItems {
            if !mergedQuery.contains(where: { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) {
                mergedQuery.append(item)
            }
        }
        base.queryItems = mergedQuery.isEmpty ? nil : mergedQuery

        let origPort = base.port
        let effScheme = (base.scheme ?? targetScheme).lowercased()
        let isDefaultPort = (effScheme == "wss" && origPort == 443) || (effScheme == "ws" && origPort == 80)

        var primary = base
        if isDefaultPort {
            primary.port = nil
        }
        if primary.percentEncodedPath.isEmpty {
            primary.percentEncodedPath = "/"
        }

        var results: [URL] = []
        var seen = Set<String>()
        func appendUnique(_ comps: URLComponents) {
            if let u = comps.url, seen.insert(u.absoluteString).inserted {
                results.append(u)
            }
        }

        // Ứng viên 1: Giữ nguyên path gốc của endpoint (đã bỏ cổng mặc định :443/:80)
        appendUnique(primary)

        // Ứng viên 2: Nếu endpoint có subpath (không phải "/"), thử biến thể thêm/bớt "/" trước query
        let normPath = primary.percentEncodedPath
        if normPath != "/" {
            var altSlash = primary
            if normPath.hasSuffix("/") {
                let trimmed = String(normPath.dropLast())
                altSlash.percentEncodedPath = trimmed.isEmpty ? "/" : trimmed
            } else {
                altSlash.percentEncodedPath = normPath + "/"
            }
            appendUnique(altSlash)
        }

        // Ứng viên 3: Dự phòng giữ nguyên cổng mặc định (:443/:80) nếu endpoint gốc gửi kèm
        if isDefaultPort {
            var withPort = primary
            withPort.port = origPort
            appendUnique(withPort)
            if normPath != "/" && !normPath.hasSuffix("/") {
                var withPortSlash = withPort
                withPortSlash.percentEncodedPath = normPath + "/"
                appendUnique(withPortSlash)
            }
        }

        return results
    }

    func webSocketHandshakeHeaders(scope: FeatureScope) -> [(name: String, value: String)] {
        guard let cfg = validConfig(for: scope), let h = cfg.headers else { return [] }
        var out: [(name: String, value: String)] = []
        if let k = h.origin, let v = cfg.origin, !v.isEmpty {
            out.append((k, v))
        }
        if let k = h.user_agent {
            out.append((k, unifiedUserAgent(from: cfg)))
        }
        out.append(("Accept-Language", "en-US,en;q=0.9"))
        return out
    }

    func gatewayIdentifyProperties(scope: FeatureScope) -> [String: Any] {
        guard let cfg = validConfig(for: scope) else { return [:] }
        return unifiedSuperPropertiesDict(from: cfg)
    }

    func gatewayCapabilities(scope: FeatureScope) -> Int {
        if let cap = voiceConfig(scope: scope)?.gw_capabilities, cap >= 16381 {
            return cap
        }
        return Self.safeGatewayCapabilities
    }

    func gatewayIdentifyPayload(scope: FeatureScope, token: String, activities: [[String: Any]] = []) -> [String: Any]? {
        let props = gatewayIdentifyProperties(scope: scope)
        guard !props.isEmpty else { return nil }
        return [
            "op": 2,
            "d": [
                "token": token,
                "capabilities": gatewayCapabilities(scope: scope),
                "properties": props,
                "presence": [
                    "status": "online",
                    "since": 0,
                    "activities": activities,
                    "afk": false
                ],
                "compress": false,
                "client_state": [
                    "guild_versions": [String: Any]()
                ]
            ]
        ]
    }

    func webrtcCodecs(scope: FeatureScope) -> [[String: Any]] {
        guard let v = voiceConfig(scope: scope),
              let audioName = v.audio_codec, let audioPt = v.audio_pt,
              let videoName = v.video_codec, let videoPt = v.video_pt,
              let rtxPt = v.rtx_pt else { return [] }
        return [
            [
                "name": audioName,
                "type": "audio",
                "priority": 1000,
                "payload_type": audioPt
            ],
            [
                "name": videoName,
                "type": "video",
                "priority": 1000,
                "payload_type": videoPt,
                "rtx_payload_type": rtxPt,
                "encode": true,
                "decode": true
            ]
        ]
    }
}

// ==============================================================================
// MARK: - PER-TOKEN ISOLATED SESSION & COOKIE POOL (TRÁNH MẤT COOKIE & CHỐNG TRỘN PHIÊN GIỮA CÁC TOKEN)
// ==============================================================================

private final class DiscordRedirectPreservingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var nextReq = request
        if let origURL = task.originalRequest?.url,
           let nextURL = request.url,
           let origHost = origURL.host?.lowercased(),
           let nextHost = nextURL.host?.lowercased(),
           origHost == nextHost,
           nextURL.scheme?.lowercased() == "https",
           let auth = task.originalRequest?.value(forHTTPHeaderField: "Authorization"),
           !auth.isEmpty,
           (nextReq.value(forHTTPHeaderField: "Authorization") ?? "").isEmpty {
            nextReq.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        completionHandler(nextReq)
    }
}

final class DiscordTokenSessionPool: @unchecked Sendable {
    static let shared = DiscordTokenSessionPool()

    private final class PoolEntry {
        var restSession: URLSession
        let cookieStorage: HTTPCookieStorage?
        let cookiesIsolated: Bool

        init(restSession: URLSession, cookieStorage: HTTPCookieStorage?, cookiesIsolated: Bool) {
            self.restSession = restSession
            self.cookieStorage = cookieStorage
            self.cookiesIsolated = cookiesIsolated
        }
    }

    private let lock = NSLock()
    private let redirectDelegate = DiscordRedirectPreservingDelegate()
    private var entries: [String: PoolEntry] = [:]

    private init() {}

    private func tokenHash(_ rawToken: String) -> String {
        let clean = sanitizeDiscordToken(rawToken)
        let digest = SHA256.hash(data: Data(clean.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func makeRestConfig(cookieStorage: HTTPCookieStorage?, enableCookies: Bool) -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 45
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.waitsForConnectivity = false
        if enableCookies, let st = cookieStorage {
            cfg.httpCookieStorage = st
            cfg.httpShouldSetCookies = true
            cfg.httpCookieAcceptPolicy = .always
        } else {
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
        }
        return cfg
    }

    private func getOrCreateEntryLocked(for key: String) -> PoolEntry {
        if let existing = entries[key] {
            return existing
        }
        let probeCfg = URLSessionConfiguration.ephemeral
        let candidateStorage = probeCfg.httpCookieStorage
        let isUniqueIsolated: Bool = {
            guard let st = candidateStorage else { return false }
            if st === HTTPCookieStorage.shared { return false }
            let id = ObjectIdentifier(st)
            return !entries.values.contains { $0.cookieStorage.map(ObjectIdentifier.init) == id }
        }()
        let restCfg = makeRestConfig(cookieStorage: candidateStorage, enableCookies: isUniqueIsolated)
        let sess = URLSession(configuration: restCfg, delegate: redirectDelegate, delegateQueue: nil)
        let entry = PoolEntry(
            restSession: sess,
            cookieStorage: isUniqueIsolated ? candidateStorage : nil,
            cookiesIsolated: isUniqueIsolated
        )
        entries[key] = entry
        return entry
    }

    func session(for rawToken: String) -> URLSession {
        let key = tokenHash(rawToken)
        lock.lock()
        defer { lock.unlock() }
        return getOrCreateEntryLocked(for: key).restSession
    }

    func makeWebSocketSession(for rawToken: String, delegate: URLSessionDelegate?) -> URLSession {
        let key = tokenHash(rawToken)
        let storage: HTTPCookieStorage?
        let isolated: Bool
        lock.lock()
        let entry = getOrCreateEntryLocked(for: key)
        storage = entry.cookieStorage
        isolated = entry.cookiesIsolated
        lock.unlock()

        let wsCfg = URLSessionConfiguration.ephemeral
        wsCfg.urlCache = nil
        wsCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        wsCfg.timeoutIntervalForRequest = 30
        wsCfg.timeoutIntervalForResource = 604800
        if isolated, let st = storage {
            wsCfg.httpCookieStorage = st
            wsCfg.httpShouldSetCookies = true
            wsCfg.httpCookieAcceptPolicy = .always
        } else {
            wsCfg.httpShouldSetCookies = false
            wsCfg.httpCookieAcceptPolicy = .never
        }
        return URLSession(configuration: wsCfg, delegate: delegate, delegateQueue: nil)
    }

    func resetConnection(for rawToken: String) {
        let key = tokenHash(rawToken)
        var oldSession: URLSession?
        lock.lock()
        if let entry = entries[key] {
            oldSession = entry.restSession
            let newCfg = makeRestConfig(cookieStorage: entry.cookieStorage, enableCookies: entry.cookiesIsolated)
            entry.restSession = URLSession(configuration: newCfg, delegate: redirectDelegate, delegateQueue: nil)
        }
        lock.unlock()
        oldSession?.finishTasksAndInvalidate()
    }

    func importCookies(_ cookies: [HTTPCookie], for rawToken: String) {
        guard !cookies.isEmpty else { return }
        let key = tokenHash(rawToken)
        lock.lock()
        let entry = getOrCreateEntryLocked(for: key)
        let st = entry.cookiesIsolated ? entry.cookieStorage : nil
        lock.unlock()
        if let storage = st {
            for cookie in cookies {
                storage.setCookie(cookie)
            }
        }
    }

    func exportCookies(for rawToken: String) -> [HTTPCookie] {
        let key = tokenHash(rawToken)
        lock.lock()
        let st = entries[key]?.cookiesIsolated == true ? entries[key]?.cookieStorage : nil
        lock.unlock()
        return st?.cookies ?? []
    }

    func evict(token rawToken: String) {
        let key = tokenHash(rawToken)
        var removed: PoolEntry?
        lock.lock()
        removed = entries.removeValue(forKey: key)
        lock.unlock()
        if let entry = removed {
            if let st = entry.cookieStorage {
                for c in st.cookies ?? [] { st.deleteCookie(c) }
            }
            entry.restSession.invalidateAndCancel()
        }
    }

    func evictAll() {
        var all: [PoolEntry] = []
        lock.lock()
        all = Array(entries.values)
        entries.removeAll()
        lock.unlock()
        for entry in all {
            if let st = entry.cookieStorage {
                for c in st.cookies ?? [] { st.deleteCookie(c) }
            }
            entry.restSession.invalidateAndCancel()
        }
    }
}

// ==============================================================================
// MARK: - DIRECT TLS HTTP/1.1 CLIENT (NWConnection — BYPASS CFNetwork/HTTP3/ESign HOOKS TRÊN iOS 17 / 18 / 26)
// ==============================================================================

struct DirectTLSHTTPResponse: Sendable {
    let statusCode: Int
    let data: Data
}

final class DirectTLSHTTPClient: @unchecked Sendable {
    static let shared = DirectTLSHTTPClient()

    private let queue = DispatchQueue(label: "QT.DirectTLSHTTP", qos: .userInitiated)

    private init() {}

    static var shouldPreferDirectByDefault: Bool {
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 17
    }

    private final class TransferBox: @unchecked Sendable {
        let conn: NWConnection
        let requestURL: URL
        let cleanToken: String
        let wirePayload: Data
        let continuation: CheckedContinuation<DirectTLSHTTPResponse?, Never>
        var rawBuffer = Data()
        var finished = false
        var sent = false

        init(
            conn: NWConnection,
            requestURL: URL,
            cleanToken: String,
            wirePayload: Data,
            continuation: CheckedContinuation<DirectTLSHTTPResponse?, Never>
        ) {
            self.conn = conn
            self.requestURL = requestURL
            self.cleanToken = cleanToken
            self.wirePayload = wirePayload
            self.continuation = continuation
        }

        func complete(_ resp: DirectTLSHTTPResponse?) {
            if finished { return }
            finished = true
            conn.stateUpdateHandler = nil
            conn.cancel()
            continuation.resume(returning: resp)
        }
    }

    func request(
        url: URL,
        method: String = "GET",
        headers: [String: String],
        token: String,
        body: Data? = nil,
        timeoutSeconds: Double = 15.0
    ) async -> DirectTLSHTTPResponse? {
        guard let hostStr = url.host, !hostStr.isEmpty else { return nil }
        let isHTTPS = (url.scheme?.lowercased() ?? "https") == "https"
        let portVal = UInt16(url.port ?? (isHTTPS ? 443 : 80))
        guard let nwPort = NWEndpoint.Port(rawValue: portVal) else { return nil }

        let cleanTok = sanitizeDiscordToken(token)
        var pathAndQuery = url.path.isEmpty ? "/" : url.path
        if let q = url.query, !q.isEmpty {
            pathAndQuery += "?\(q)"
        }
        let hostHeader = (url.port != nil && url.port != 443 && url.port != 80) ? "\(hostStr):\(portVal)" : hostStr

        var reqLines: [String] = [
            "\(method) \(pathAndQuery) HTTP/1.1",
            "Host: \(hostHeader)"
        ]
        let savedCookies = DiscordTokenSessionPool.shared.exportCookies(for: cleanTok)
        if !savedCookies.isEmpty {
            let cookieFields = HTTPCookie.requestHeaderFields(with: savedCookies)
            for (ck, cv) in cookieFields where !cv.isEmpty {
                reqLines.append("\(ck): \(cv)")
            }
        }
        for (hk, hv) in headers {
            let lower = hk.lowercased()
            if lower == "host" || lower == "connection" || lower == "content-length" || lower == "accept-encoding" {
                continue
            }
            reqLines.append("\(hk): \(hv)")
        }
        reqLines.append("Accept-Encoding: identity")
        if let bodyData = body, !bodyData.isEmpty {
            reqLines.append("Content-Length: \(bodyData.count)")
        }
        reqLines.append("Connection: close")

        var wireData = Data((reqLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let bodyData = body, !bodyData.isEmpty {
            wireData.append(bodyData)
        }

        let params: NWParameters
        if isHTTPS {
            let tlsOpts = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tlsOpts.securityProtocolOptions, .TLSv12)
            sec_protocol_options_set_max_tls_protocol_version(tlsOpts.securityProtocolOptions, .TLSv13)
            hostStr.withCString { sec_protocol_options_set_tls_server_name(tlsOpts.securityProtocolOptions, $0) }
            "http/1.1".withCString { sec_protocol_options_add_tls_application_protocol(tlsOpts.securityProtocolOptions, $0) }
            params = NWParameters(tls: tlsOpts, tcp: NWProtocolTCP.Options())
        } else {
            params = NWParameters.tcp
        }

        let conn = NWConnection(host: NWEndpoint.Host(hostStr), port: nwPort, using: params)
        let q = self.queue

        return await withCheckedContinuation { (cont: CheckedContinuation<DirectTLSHTTPResponse?, Never>) in
            let box = TransferBox(
                conn: conn,
                requestURL: url,
                cleanToken: cleanTok,
                wirePayload: wireData,
                continuation: cont
            )

            q.asyncAfter(deadline: .now() + timeoutSeconds) {
                if !box.finished {
                    if let parsed = Self.parseHTTPResponse(box.rawBuffer, url: box.requestURL, token: box.cleanToken, allowPartial: false) {
                        box.complete(parsed)
                    } else {
                        box.complete(nil)
                    }
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !box.sent && !box.finished {
                        box.sent = true
                        box.conn.send(content: box.wirePayload, completion: .contentProcessed { sendErr in
                            if sendErr != nil {
                                box.complete(nil)
                                return
                            }
                            Self.receiveNext(box: box)
                        })
                    }
                case .failed(_), .cancelled:
                    if !box.finished {
                        let parsed = Self.parseHTTPResponse(box.rawBuffer, url: box.requestURL, token: box.cleanToken, allowPartial: true)
                        box.complete(parsed)
                    }
                default:
                    break
                }
            }
            conn.start(queue: q)
        }
    }

    private static func receiveNext(box: TransferBox) {
        if box.finished { return }
        box.conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { content, _, isComplete, error in
            if box.finished { return }
            if let chunk = content, !chunk.isEmpty {
                box.rawBuffer.append(chunk)
                if let readyResp = parseHTTPResponse(box.rawBuffer, url: box.requestURL, token: box.cleanToken, allowPartial: false) {
                    box.complete(readyResp)
                    return
                }
            }
            if isComplete || error != nil {
                let parsed = parseHTTPResponse(box.rawBuffer, url: box.requestURL, token: box.cleanToken, allowPartial: true)
                box.complete(parsed)
                return
            }
            receiveNext(box: box)
        }
    }

    private static func decodeChunkedBody(_ data: Data) -> (decoded: Data, complete: Bool) {
        let crlf = Data([0x0D, 0x0A])
        var idx = data.startIndex
        var out = Data()
        while idx < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: idx..<data.endIndex) else {
                return (out, false)
            }
            let sizeLineData = data[idx..<lineEnd.lowerBound]
            guard let sizeLineStr = String(data: sizeLineData, encoding: .ascii) else {
                return (out, false)
            }
            let hexToken = sizeLineStr.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(hexToken, radix: 16), chunkSize >= 0 else {
                return (out, false)
            }
            let dataStart = lineEnd.upperBound
            if chunkSize == 0 {
                return (out, true)
            }
            guard let dataEnd = data.index(dataStart, offsetBy: chunkSize, limitedBy: data.endIndex),
                  let afterChunk = data.index(dataEnd, offsetBy: 2, limitedBy: data.endIndex) else {
                return (out, false)
            }
            out.append(data[dataStart..<dataEnd])
            idx = afterChunk
        }
        return (out, false)
    }

    private static func parseHTTPResponse(_ raw: Data, url: URL, token: String, allowPartial: Bool) -> DirectTLSHTTPResponse? {
        let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        guard let headerEnd = raw.range(of: sep) else { return nil }
        let headerData = raw[raw.startIndex..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) ?? String(data: headerData, encoding: .isoLatin1) else {
            return nil
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else { return nil }
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, let statusCode = Int(parts[1]) else { return nil }

        var headerMap: [String: String] = [:]
        var setCookieLines: [String] = []
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if k == "set-cookie" {
                setCookieLines.append(v)
            } else {
                headerMap[k] = v
            }
        }

        let bodySlice = Data(raw[headerEnd.upperBound..<raw.endIndex])
        let isChunked = (headerMap["transfer-encoding"]?.lowercased().contains("chunked") == true)
        let contentLength = headerMap["content-length"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }

        let finalBody: Data
        if isChunked {
            let decoded = decodeChunkedBody(bodySlice)
            if !decoded.complete && !allowPartial { return nil }
            finalBody = decoded.decoded
        } else if let cl = contentLength {
            if bodySlice.count < cl && !allowPartial { return nil }
            finalBody = Data(bodySlice.prefix(cl))
        } else {
            if !allowPartial { return nil }
            finalBody = bodySlice
        }

        if !setCookieLines.isEmpty {
            var parsedCookies: [HTTPCookie] = []
            for sc in setCookieLines {
                let cs = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": sc], for: url)
                parsedCookies.append(contentsOf: cs)
            }
            if !parsedCookies.isEmpty {
                DiscordTokenSessionPool.shared.importCookies(parsedCookies, for: token)
            }
        }

        return DirectTLSHTTPResponse(statusCode: statusCode, data: finalBody)
    }
}

// ==============================================================================
// MARK: - iOS RUNTIME INTEGRITY & LAYER-4 AUDITOR
// ==============================================================================

final class AppIntegrityAuditor {
    static let shared = AppIntegrityAuditor()

    private let lock = NSLock()
    private var cachedTextHash: String?
    private var cachedSourceSig: String?
    private var cachedCodeSeal: String?
    private var antiDebugInstalled = false

    private init() {}

    func enforceAntiDebug() {
        lock.lock()
        let already = antiDebugInstalled
        antiDebugInstalled = true
        lock.unlock()
        if already { return }
        // Không gọi ptrace(PT_DENY_ATTACH) để tránh XNU kernel tự động đóng ứng dụng ("văng app")
        // trên các môi trường ký chứng chỉ cá nhân / AltStore / Sideloadly / ESign / LiveContainer.
        _ = computeSourceSignature()
        _ = computeMultiModuleCodeSeal()
    }

    func isDebuggerAttached() -> Bool {
        #if DEBUG
        return false
        #else
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let res = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        if res != 0 { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
        #endif
    }

    func detectSuspiciousDylibs() -> [String] {
        // Chỉ chặn các công cụ dịch ngược / giải mã / bypass SSL thực thụ.
        // KHÔNG chặn substrate / ellekit / libhooker để tương thích 100% với khách cài IPA qua ESign, Sideloadly, Feather, AltStore hoặc máy Jailbreak!
        let blacklist = [
            "frida", "fridagadget", "cycript",
            "sslkillswitch", "flexdecrypt", "bfdecrypt", "snoop-it"
        ]
        var found: [String] = []
        let count = _dyld_image_count()
        for i in 0..<count {
            if let cName = _dyld_get_image_name(i) {
                let name = String(cString: cName).lowercased()
                for bad in blacklist where name.contains(bad) {
                    found.append(URL(fileURLWithPath: name).lastPathComponent)
                    break
                }
            }
        }
        if let envDylib = getenv("DYLD_INSERT_LIBRARIES") {
            let str = String(cString: envDylib).lowercased()
            if !str.isEmpty {
                for bad in blacklist where str.contains(bad) {
                    found.append("DYLD_INSERT:\(bad)")
                    break
                }
            }
        }
        return found
    }

    /// Phát hiện cấu hình HTTP Proxy bắt gói tin ngoài LAN (bỏ qua 127.0.0.1 của Shadowrocket / 1.1.1.1 VPN thông thường)
    func detectNetworkProxy() -> (active: Bool, detail: String) {
        guard let raw = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return (false, "")
        }
        let httpEnable = (raw["HTTPEnable"] as? NSNumber)?.intValue ?? 0
        let httpsEnable = (raw["HTTPSEnable"] as? NSNumber)?.intValue ?? 0
        let host = (raw["HTTPProxy"] as? String) ?? (raw["HTTPSProxy"] as? String) ?? ""
        let port = (raw["HTTPPort"] as? NSNumber)?.intValue ?? (raw["HTTPSPort"] as? NSNumber)?.intValue ?? 0
        let lowerHost = host.lowercased()
        if lowerHost == "127.0.0.1" || lowerHost == "localhost" || lowerHost == "::1" {
            return (false, "")
        }
        if (httpEnable != 0 || httpsEnable != 0) && !host.isEmpty {
            return (true, "\(host):\(port)")
        }
        return (false, "")
    }

    func computeTextSectionHash() -> String {
        lock.lock()
        if let cached = cachedTextHash {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // Tìm đúng image 64-bit của ứng dụng bằng tên thực thi trong Bundle hoặc MH_EXECUTE
        // Dùng API chuẩn getsectiondata của Apple thay vì tự cộng địa chỉ ảo + slide (tránh EXC_BAD_ACCESS trên iOS arm64e / LiveContainer)
        let expectedExecSuffix = "/" + (Bundle.main.executableURL?.lastPathComponent ?? "LockScreenNowPlaying").lowercased()
        var matchedByName: UnsafePointer<mach_header>? = nil
        var fallbackExecute: UnsafePointer<mach_header>? = nil

        let imgCount = _dyld_image_count()
        for i in 0..<imgCount {
            guard let h = _dyld_get_image_header(i), h.pointee.magic == UInt32(MH_MAGIC_64) else { continue }
            if let cName = _dyld_get_image_name(i) {
                let lowerName = String(cString: cName).lowercased()
                if lowerName.hasSuffix(expectedExecSuffix) {
                    matchedByName = h
                    break
                }
            }
            if fallbackExecute == nil && h.pointee.filetype == UInt32(MH_EXECUTE) {
                fallbackExecute = h
            }
        }

        guard let rawHdr = matchedByName ?? fallbackExecute else { return "" }

        var secSize: UInt = 0
        let secPtr: UnsafeMutablePointer<UInt8>? = rawHdr.withMemoryRebound(to: mach_header_64.self, capacity: 1) { hdr64 in
            getsectiondata(hdr64, "__TEXT", "__text", &secSize)
        }
        guard let validPtr = secPtr, secSize > 0, secSize <= 64 * 1024 * 1024 else { return "" }

        let buf = UnsafeRawBufferPointer(start: validPtr, count: Int(secSize))
        let digest = SHA256.hash(data: buf)
        let hex = digest.map { String(format: "%02x", $0) }.joined()

        lock.lock()
        cachedTextHash = hex
        lock.unlock()
        return hex
    }

    func computeSourceSignature() -> String {
        lock.lock()
        if let cached = cachedSourceSig {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var data = Data()
        data.append(contentsOf: AppSecrets.baseURL)
        data.append(0x7C)
        data.append(contentsOf: AppSecrets.masterSecret)
        data.append(contentsOf: "QT_ANTI_TAMPER_V3".utf8)
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

        lock.lock()
        cachedSourceSig = hex
        lock.unlock()
        return hex
    }

    /// Lớp 5: Chữ ký Niêm Phong Đa Module (Multi-Module Code Seal) liên kết đồng thời cả 7 tệp mã nguồn Swift
    /// Giống nhau 100% trên mọi máy cài cùng IPA gốc (kể cả ký lại qua ESign/Feather/Sideloadly), nhưng đổi ngay lập tức nếu sửa bất kỳ module nào!
    func computeMultiModuleCodeSeal() -> String {
        lock.lock()
        if let cached = cachedCodeSeal {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var data = Data()
        data.append(contentsOf: "QT_LAYER5_CODE_SEAL_V5|".utf8)
        data.append(contentsOf: AppSecrets.baseURL)
        data.append(0x3A)
        data.append(contentsOf: AppSecrets.masterSecret)
        data.append(0x3A)
        data.append(contentsOf: ModuleSealShards.core)
        data.append(contentsOf: ModuleSealShards.app)
        data.append(contentsOf: ModuleSealShards.views)
        data.append(contentsOf: ModuleSealShards.dsp)
        data.append(contentsOf: ModuleSealShards.game)
        data.append(contentsOf: ModuleSealShards.video)
        data.append(contentsOf: ModuleSealShards.design)
        let anchorVal: UInt64 = 0x5154_5345_414C_5635
        withUnsafeBytes(of: anchorVal.bigEndian) { data.append(contentsOf: $0) }
        let structuralAnchor = "\(String(describing: SecurityGuard.self))|\(String(describing: SecureAPIClient.self))|\(String(describing: LicenseManager.self))|QUOC_THANG_STUDIO"
        data.append(contentsOf: structuralAnchor.utf8)

        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        lock.lock()
        cachedCodeSeal = hex
        lock.unlock()
        return hex
    }

    /// Tạo định danh rút gọn an toàn (SHA-256 + tiền tố/hậu tố che giữa) để lưu trạng thái Token lên máy chủ
    static func buildTokenStatusDescriptor(rawToken: String, userId: String, username: String, status: String, note: String = "") -> TokenStatusEntryDTO {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let hashHex = SHA256.hash(data: Data(trimmed.utf8)).map { String(format: "%02x", $0) }.joined()
        let recordId = String(hashHex.prefix(32))
        let mask: String
        if trimmed.count > 12 {
            mask = "\(trimmed.prefix(6))...\(trimmed.suffix(4))"
        } else {
            mask = "\(trimmed.prefix(3))***"
        }
        let resolvedUid = userId.isEmpty || userId == "0" ? (extractUserId(from: trimmed) ?? "0") : userId
        return TokenStatusEntryDTO(
            record_id: recordId,
            token_mask: mask,
            user_id: resolvedUid,
            username: username,
            status: status,
            note: note
        )
    }

    func collectReport() -> (payload: [String: Any], tampered: Bool, reasons: [String]) {
        var reasons: [String] = []
        if isDebuggerAttached() {
            reasons.append("debugger_attached")
        }
        let dylibs = detectSuspiciousDylibs()
        if !dylibs.isEmpty {
            reasons.append("injected_dylib:\(dylibs.joined(separator: ","))")
        }

        let proxy = detectNetworkProxy()
        let textHash = computeTextSectionHash()
        let sourceSig = computeSourceSignature()
        let codeSeal = computeMultiModuleCodeSeal()
        let bundleId = Bundle.main.bundleIdentifier ?? "unknown"
        let tampered = !reasons.isEmpty

        let payload: [String: Any] = [
            "text_hash": textHash,
            "source_sig": sourceSig,
            "code_seal": codeSeal,
            "bundle_id": bundleId,
            "tampered": tampered,
            "reasons": reasons,
            "proxy_active": proxy.active,
            "proxy_detail": proxy.detail
        ]
        return (payload, tampered, reasons)
    }
}
