import SwiftUI
import Foundation
import Security
import AVFoundation
import UIKit
import CryptoKit
import CFNetwork
import UserNotifications
import BackgroundTasks
import PhotosUI
import CoreImage
import Vision
import Darwin
import MachO

// ==============================================================================
// MARK: - QT SUPPORT CORE SECURITY (LỚP 1–6 MAX HARDENING)
// (ZERO PLAINTEXT STORAGE • DEVICE-BOUND AES KEYCHAIN • L5 CODE SEAL + X-QT-SEAL)
// ==============================================================================

enum SupportSealShards {
    static let core: [UInt8] = [0x51, 0x54, 0x53, 0x55, 0x50, 0xA9, 0x3E, 0xC7]
}

final class SupportKeychain {
    static let shared = SupportKeychain()
    private init() {}

    private var serviceName: String {
        Bundle.main.bundleIdentifier ?? "com.quocthang.support"
    }

    private func rawSave(_ data: Data, forKey key: String) {
        let del: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: key
        ]
        SecItemDelete(del as CFDictionary)
        let add: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: key,
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(add as CFDictionary, nil)
    }

    private func rawRead(forKey key: String) -> Data? {
        let q: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: key,
            kSecReturnData: true
        ]
        var res: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &res) == errSecSuccess,
           let d = res as? Data, !d.isEmpty {
            return d
        }
        return nil
    }

    func save(_ value: String, forKey key: String) {
        UserDefaults.standard.removeObject(forKey: key)
        guard let data = value.data(using: .utf8) else { return }
        rawSave(data, forKey: key)
    }

    func read(forKey key: String) -> String? {
        if let d = rawRead(forKey: key), let str = String(data: d, encoding: .utf8), !str.isEmpty {
            if UserDefaults.standard.object(forKey: key) != nil {
                UserDefaults.standard.removeObject(forKey: key)
            }
            return str
        }
        // Di chuyển 1 lần từ UserDefaults bản cũ sang Keychain ThisDeviceOnly rồi xóa ngay lập tức
        if let legacy = UserDefaults.standard.string(forKey: key), !legacy.isEmpty {
            save(legacy, forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
            return legacy
        }
        return nil
    }

    private func deriveStorageKey(salt: String) -> SymmetricKey {
        let secret = SupportObfuscator.reveal(SupportSecrets.masterSecret)
        let hwid = SupportDeviceID.get()
        let seed = "\(secret)|\(hwid)|\(salt)|QT_SUP_KC_ENC_V2"
        return SymmetricKey(data: SHA256.hash(data: Data(seed.utf8)))
    }

    /// Lưu chuỗi nhạy cảm (Support Key) đã mã hóa AES-256-GCM gắn chặt phần cứng máy vào Keychain ThisDeviceOnly
    func saveEncrypted(_ value: String, forKey key: String) {
        UserDefaults.standard.removeObject(forKey: key)
        guard let plain = value.data(using: .utf8) else { return }
        let symKey = deriveStorageKey(salt: key)
        if let sealed = try? AES.GCM.seal(plain, using: symKey),
           let combined = sealed.combined {
            let envelope = "QTE2:" + combined.base64EncodedString()
            if let envData = envelope.data(using: .utf8) {
                rawSave(envData, forKey: key)
                return
            }
        }
        rawSave(plain, forKey: key)
    }

    func readEncrypted(forKey key: String) -> String? {
        let symKey = deriveStorageKey(salt: key)
        if let d = rawRead(forKey: key), let rawStr = String(data: d, encoding: .utf8), !rawStr.isEmpty {
            if UserDefaults.standard.object(forKey: key) != nil {
                UserDefaults.standard.removeObject(forKey: key)
            }
            if rawStr.hasPrefix("QTE2:") {
                let b64 = String(rawStr.dropFirst(5))
                if let cipher = Data(base64Encoded: b64),
                   let box = try? AES.GCM.SealedBox(combined: cipher),
                   let plain = try? AES.GCM.open(box, using: symKey),
                   let decoded = String(data: plain, encoding: .utf8), !decoded.isEmpty {
                    return decoded
                }
                return nil
            }
            // Keychain bản cũ chưa mã hóa AES -> tự nâng cấp mã hóa ngay
            saveEncrypted(rawStr, forKey: key)
            return rawStr
        }
        // Di chuyển 1 lần từ UserDefaults bản cũ sang Keychain AES-GCM và xóa sạch plaintext
        if let legacy = UserDefaults.standard.string(forKey: key), !legacy.isEmpty {
            saveEncrypted(legacy, forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
            return legacy
        }
        return nil
    }

    func delete(forKey key: String) {
        UserDefaults.standard.removeObject(forKey: key)
        let del: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: key
        ]
        SecItemDelete(del as CFDictionary)
    }
}

enum SupportDeviceID {
    private static let storeKey = "QT_SUP_MACHINE_HWID_V1"

    static func get() -> String {
        if let existing = SupportKeychain.shared.read(forKey: storeKey), !existing.isEmpty {
            return existing
        }
        let vendor = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        let digest = SHA256.hash(data: Data("QT_SUP_HWID|\(vendor)".utf8))
        let id = digest.map { String(format: "%02x", $0) }.joined().prefix(32).lowercased()
        SupportKeychain.shared.save(String(id), forKey: storeKey)
        return String(id)
    }
}

enum SupportObfuscator {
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

enum SupportSecrets {
    // Cùng kho khóa gốc đã mã hóa XOR của hệ thống Cloudflare Worker
    static let baseURL: [UInt8] = [0x32, 0xf8, 0x4b, 0x6e, 0xe8, 0x48, 0x62, 0x4e, 0x31, 0xe9, 0x46, 0x30, 0xf5, 0x03, 0x39, 0x00, 0x3c, 0xea, 0x0f, 0x2f, 0xb5, 0x05, 0x22, 0x13, 0x31, 0xe9, 0x4d, 0x6d, 0xb5, 0x16, 0x28, 0x17]
    static let masterSecret: [UInt8] = [0x0b, 0xd8, 0x60, 0x68, 0xa9, 0x2d, 0x1e, 0x24, 0x19, 0xd3, 0x06, 0x7c, 0xa3, 0x14, 0x7f, 0x00, 0x6e, 0xef, 0x08, 0x7b, 0xaa, 0x16, 0x78, 0x00, 0x62, 0xee, 0x0c, 0x7d, 0xad, 0x17, 0x74, 0x07, 0x68, 0xed, 0x0b, 0x7a, 0xac, 0x10, 0x7c, 0x04, 0x62, 0xea]
    // Bootstrap handshake path XOR-encoded ("/support-agent/activate")
    static let bootstrapPath: [UInt8] = [0x75, 0xff, 0x4a, 0x6e, 0xeb, 0x1d, 0x3f, 0x15, 0x77, 0xed, 0x58, 0x7b, 0xf5, 0x06, 0x62, 0x00, 0x39, 0xf8, 0x56, 0x68, 0xfa, 0x06, 0x28]
}

final class SupportIntegrityAuditor {
    static let shared = SupportIntegrityAuditor()
    private let lock = NSLock()
    private var cachedTextHash: String?
    private var cachedSourceSig: String?
    private var cachedCodeSeal: String?
    private var anchoredServerSec: Double = 0
    private var anchoredMonotonicSec: Double = 0

    private init() {
        _ = computeSourceSignature()
        _ = computeSupportCodeSeal()
    }

    private static func continuousClockSec() -> Double {
        var info = mach_timebase_info_data_t(numer: 0, denom: 0)
        mach_timebase_info(&info)
        guard info.denom > 0 else { return ProcessInfo.processInfo.systemUptime }
        let ticks = mach_continuous_time()
        let nanos = (Double(ticks) * Double(info.numer)) / Double(info.denom)
        return nanos / 1_000_000_000.0
    }

    func anchorServerClock(_ serverTsMs: Double?) {
        guard let raw = serverTsMs, raw.isFinite, raw > 1_600_000_000 else { return }
        let sec = raw > 100_000_000_000 ? (raw / 1000.0) : raw
        lock.lock()
        anchoredServerSec = sec
        anchoredMonotonicSec = Self.continuousClockSec()
        lock.unlock()
    }

    func trustedNowSec() -> Double {
        lock.lock()
        let srv = anchoredServerSec
        let mono = anchoredMonotonicSec
        lock.unlock()
        let wall = Date().timeIntervalSince1970
        if srv > 0 {
            let delta = max(0, Self.continuousClockSec() - mono)
            // Luôn lấy giá trị lớn hơn giữa giờ máy và giờ Cloudflare neo theo mach_continuous_time (không bị dừng khi tắt màn hình!)
            return max(wall, srv + delta)
        }
        return wall
    }

    func detectClockTamper() -> Bool {
        // Chỉ phát hiện trường hợp cố tình TUA NGƯỢC đồng hồ máy về quá khứ > 10 phút so với giờ Cloudflare đã neo
        lock.lock()
        let srv = anchoredServerSec
        let mono = anchoredMonotonicSec
        lock.unlock()
        guard srv > 0 else { return false }
        let expected = srv + max(0, Self.continuousClockSec() - mono)
        return Date().timeIntervalSince1970 < (expected - 600.0)
    }

    func isDebuggerAttached() -> Bool {
        #if DEBUG
        return false
        #else
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        if sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) != 0 { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
        #endif
    }

    func detectSuspiciousDylibs() -> [String] {
        // Sideload-safe: Bỏ qua toàn bộ framework hệ thống chính chủ của Apple (/System/Library/, /usr/lib/)
        // (tránh nhầm Apple PrivateFramework như RevealCore.framework) và KHÔNG chặn substrate/ellekit/libhooker/livecontainer/altstore!
        let blacklist = [
            "frida", "fridagadget", "cycript",
            "sslkillswitch", "flexdecrypt", "bfdecrypt",
            "snoop-it", "objection", "revealserver", "libreveal"
        ]
        var found: [String] = []
        let count = _dyld_image_count()
        for i in 0..<count {
            if let cName = _dyld_get_image_name(i) {
                let lower = String(cString: cName).lowercased()
                if lower.hasPrefix("/system/library/") || lower.hasPrefix("/usr/lib/") {
                    continue
                }
                for bad in blacklist where lower.contains(bad) {
                    found.append(URL(fileURLWithPath: lower).lastPathComponent)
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

    /// Phát hiện HTTP Proxy MITM ngoài LAN (bỏ qua 127.0.0.1 / localhost của VPN thông thường)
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

        let expectedExecSuffix = "/" + (Bundle.main.executableURL?.lastPathComponent ?? "QTSupport").lowercased()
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
        let hex = SHA256.hash(data: buf).map { String(format: "%02x", $0) }.joined()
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
        data.append(contentsOf: SupportSecrets.baseURL)
        data.append(0x7C)
        data.append(contentsOf: SupportSecrets.masterSecret)
        data.append(0x7C)
        data.append(contentsOf: SupportSecrets.bootstrapPath)
        data.append(contentsOf: "QT_SUP_ANTI_TAMPER_V5".utf8)
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        lock.lock()
        cachedSourceSig = hex
        lock.unlock()
        return hex
    }

    /// Lớp 5: Chữ ký Niêm Phong Đa Module cho QTSupport (liên kết đồng thời Core + Views + Secrets)
    func computeSupportCodeSeal() -> String {
        lock.lock()
        if let cached = cachedCodeSeal {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var data = Data()
        data.append(contentsOf: "QT_SUP_L5_SEAL|".utf8)
        data.append(contentsOf: SupportSecrets.baseURL)
        data.append(0x3A)
        data.append(contentsOf: SupportSecrets.masterSecret)
        data.append(0x3A)
        data.append(contentsOf: SupportSecrets.bootstrapPath)
        data.append(0x3A)
        data.append(contentsOf: SupportSealShards.core)
        data.append(contentsOf: SupportSealShards.views)
        let anchorVal: UInt64 = 0x5154_5355_5035_5632
        withUnsafeBytes(of: anchorVal.bigEndian) { data.append(contentsOf: $0) }
        let structuralAnchor = "\(String(describing: SupportSessionGuard.self))|\(String(describing: SupportEncryptedClient.self))|\(String(describing: SupportAgentStore.self))|QT_SUPPORT_MAX"
        data.append(contentsOf: structuralAnchor.utf8)

        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        lock.lock()
        cachedCodeSeal = hex
        lock.unlock()
        return hex
    }

    func collectReport() -> (payload: [String: Any], tampered: Bool, reasons: [String]) {
        var reasons: [String] = []
        if isDebuggerAttached() { reasons.append("debugger_attached") }
        let dylibs = detectSuspiciousDylibs()
        if !dylibs.isEmpty {
            reasons.append("injected_dylib:\(dylibs.joined(separator: ","))")
        }
        if detectClockTamper() {
            reasons.append("clock_tamper")
        }
        let proxy = detectNetworkProxy()
        let textHash = computeTextSectionHash()
        let sourceSig = computeSourceSignature()
        let codeSeal = computeSupportCodeSeal()
        let bundleId = Bundle.main.bundleIdentifier ?? "com.quocthang.support"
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

enum SupportIntegrity {
    static func isDebuggerAttached() -> Bool {
        SupportIntegrityAuditor.shared.isDebuggerAttached()
    }

    static func collectPayload() -> [String: Any] {
        SupportIntegrityAuditor.shared.collectReport().payload
    }
}

final class SupportSessionGuard {
    static let shared = SupportSessionGuard()
    private let lock = NSLock()
    private var sessionToken: String? = nil
    private var ephemeralKey: String? = nil
    private var sessionExp: Double = 0
    private init() {}

    var currentSessionToken: String? {
        lock.lock()
        defer { lock.unlock() }
        return sessionExp > SupportIntegrityAuditor.shared.trustedNowSec() ? sessionToken : nil
    }

    var currentEphemeralKey: String? {
        lock.lock()
        defer { lock.unlock() }
        return sessionExp > SupportIntegrityAuditor.shared.trustedNowSec() ? ephemeralKey : nil
    }

    var hasValidSession: Bool {
        if SupportIntegrityAuditor.shared.isDebuggerAttached() { return false }
        if !SupportIntegrityAuditor.shared.detectSuspiciousDylibs().isEmpty { return false }
        if SupportIntegrityAuditor.shared.detectClockTamper() { return false }
        lock.lock()
        defer { lock.unlock() }
        return sessionToken != nil && ephemeralKey != nil && sessionExp > SupportIntegrityAuditor.shared.trustedNowSec()
    }

    func clear() {
        lock.lock()
        sessionToken = nil
        ephemeralKey = nil
        sessionExp = 0
        lock.unlock()
    }

    func apply(sessionToken token: String, ephemeralKey eph: String) -> Bool {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 2 else { return false }
        var b64 = parts[0].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let mid = obj["mid"] as? String,
              let role = obj["role"] as? String, role == "support",
              let expRaw = (obj["exp"] as? NSNumber)?.doubleValue else {
            return false
        }
        let secret = SupportObfuscator.reveal(SupportSecrets.masterSecret)
        let expectedSig = SupportEncryptedClient.hmacHex(parts[0], secret: secret)
        guard parts[1].lowercased() == expectedSig.lowercased(), mid == SupportDeviceID.get() else {
            return false
        }
        let expSec = expRaw > 100_000_000_000 ? (expRaw / 1000.0) : expRaw
        guard expSec > SupportIntegrityAuditor.shared.trustedNowSec() else { return false }

        lock.lock()
        sessionToken = token
        ephemeralKey = eph
        sessionExp = expSec
        lock.unlock()
        return true
    }
}

private struct EncryptedEnvelopeDTO: Codable {
    let payload: String?
    let sig: String?
    let error: String?
}

final class SupportEncryptedClient {
    static let shared = SupportEncryptedClient()
    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 20
        session = URLSession(configuration: cfg)
    }

    static func hmacHex(_ str: String, secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(str.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private func deriveKey(seed: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data(seed.utf8)))
    }

    func send<T: Decodable>(endpoint: String, body: [String: Any], requireLayer4: Bool) async throws -> T {
        let audit = SupportIntegrityAuditor.shared.collectReport()
        if audit.tampered {
            SupportSessionGuard.shared.clear()
            throw NSError(domain: "SupportSecurity", code: 403, userInfo: [NSLocalizedDescriptionKey: "Phát hiện can thiệp môi trường thực thi trên thiết bị!"])
        }

        let base = SupportObfuscator.reveal(SupportSecrets.baseURL)
        let secret = SupportObfuscator.reveal(SupportSecrets.masterSecret)
        guard let url = URL(string: "\(base)\(endpoint)") else {
            throw NSError(domain: "SupportNet", code: -1, userInfo: [NSLocalizedDescriptionKey: "Cấu hình máy chủ không hợp lệ."])
        }

        let ts = String(Int(SupportIntegrityAuditor.shared.trustedNowSec()))
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var finalBody = body
        finalBody["integrity"] = audit.payload
        var proofHeader: String? = nil
        var sealHeader: String? = nil

        if requireLayer4 {
            let sTok = SupportSessionGuard.shared.currentSessionToken ?? ""
            let eph = SupportSessionGuard.shared.currentEphemeralKey ?? ""
            finalBody["session_token"] = sTok
            if !eph.isEmpty {
                proofHeader = Self.hmacHex("\(endpoint):\(nonce):\(ts):\(SupportDeviceID.get())", secret: eph)
                let codeSeal = SupportIntegrityAuditor.shared.computeSupportCodeSeal().lowercased()
                let sourceSig = SupportIntegrityAuditor.shared.computeSourceSignature().lowercased()
                sealHeader = Self.hmacHex("\(codeSeal):\(sourceSig):\(nonce):\(ts)", secret: eph)
            }
        }

        guard JSONSerialization.isValidJSONObject(finalBody) else {
            throw NSError(domain: "SupportNet", code: 400, userInfo: [NSLocalizedDescriptionKey: "Dữ liệu yêu cầu không hợp lệ."])
        }
        let reqJson = try JSONSerialization.data(withJSONObject: finalBody)
        let encKey = deriveKey(seed: "\(secret):\(nonce):\(ts)")
        let sealed = try AES.GCM.seal(reqJson, using: encKey)
        guard let combined = sealed.combined else {
            throw NSError(domain: "SupportNet", code: -2, userInfo: [NSLocalizedDescriptionKey: "Lỗi mã hóa gói tin."])
        }
        let b64Payload = combined.base64EncodedString()
        let reqSig = Self.hmacHex("\(b64Payload):\(nonce):\(ts)", secret: secret)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "X-QT-Support-App")
        if let p = proofHeader {
            req.setValue(p, forHTTPHeaderField: "X-QT-Proof")
        }
        if let s = sealHeader {
            req.setValue(s, forHTTPHeaderField: "X-QT-Seal")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "payload": b64Payload,
            "nonce": nonce,
            "ts": ts,
            "sig": reqSig
        ])

        let (respData, httpResp) = try await session.data(for: req)
        let env = try JSONDecoder().decode(EncryptedEnvelopeDTO.self, from: respData)
        guard let respPayload = env.payload, let respSig = env.sig else {
            let code = (httpResp as? HTTPURLResponse)?.statusCode ?? 403
            throw NSError(domain: "SupportRejected", code: code, userInfo: [NSLocalizedDescriptionKey: env.error ?? "Máy chủ từ chối yêu cầu."])
        }

        let expectedRespSig = Self.hmacHex("\(respPayload):\(nonce)", secret: secret)
        guard respSig.lowercased() == expectedRespSig.lowercased(),
              let rawCipher = Data(base64Encoded: respPayload), rawCipher.count > 28 else {
            throw NSError(domain: "SupportNet", code: -3, userInfo: [NSLocalizedDescriptionKey: "Chữ ký phản hồi từ máy chủ không hợp lệ."])
        }

        let respKey = deriveKey(seed: "\(secret):resp:\(nonce):\(ts)")
        let box = try AES.GCM.SealedBox(combined: rawCipher)
        let plain = try AES.GCM.open(box, using: respKey)
        return try JSONDecoder().decode(T.self, from: plain)
    }
}

// ==============================================================================
// MARK: - SERVER-DELIVERED MODELS FOR QT SUPPORT APP
// ==============================================================================

struct AgentEmojiPackDTO: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let icon: String?
    let emojis: [String]
}

struct SupportFeatureCatalogItemDTO: Codable, Identifiable, Equatable {
    let id: String
    let label: String
    let short_label: String?
    let icon: String?
}

struct SupportAgentPermissionsDTO: Codable, Equatable {
    let can_unlock_features: Bool?
    let can_create_keys: Bool?
    let can_manage_keys: Bool?

    var canUnlockFeatures: Bool { can_unlock_features == true }
    var canCreateKeys: Bool { can_create_keys == true }
    var canManageKeys: Bool { can_manage_keys == true }
}

struct AgentRemoteRoutesDTO: Codable {
    let config: String?
    let poll_alerts: String?
    let list_tickets: String?
    let ticket_detail: String?
    let join_ticket: String?
    let close_ticket: String?
    let send_message: String?
    let react_message: String?
    let typing: String?
    let upload_image: String?
    let check_user_key: String?
    let register_push: String?
    let update_user_features: String?
    let create_user_key: String?
    let reset_user_hwid: String?
    let my_keys: String?
    let manage_my_key: String?
}

struct AgentRemoteConfigDTO: Codable {
    let poll_active_ms: Int?
    let poll_idle_ms: Int?
    let bg_poll_ms: Int?
    let typing_ttl_ms: Int?
    let max_image_b64_len: Int?
    let quick_reactions: [String]?
    let emoji_packs: [AgentEmojiPackDTO]?
    let feature_catalog: [SupportFeatureCatalogItemDTO]?
    let agent_routes: AgentRemoteRoutesDTO?
}

struct AgentActivateResponseDTO: Codable {
    let valid: Bool?
    let server_ts: Double?
    let security_level: String?
    let support_key: String?
    let agent_name: String?
    let created_at: Double?
    let expires_at: Double?
    let used_ms: Double?
    let remaining_ms: Double?
    let max_created_keys: Int?
    let created_keys_used: Int?
    let remaining_creatable_keys: Int?
    let max_key_duration_hours: Double?
    let max_key_duration_unit: String?
    let max_key_duration_label: String?
    let max_creatable_days: Int?
    let max_creatable_hours: Int?
    let max_creatable_ms: Double?
    let max_creatable_label: String?
    let session_token: String?
    let ephemeral_key: String?
    let permissions: SupportAgentPermissionsDTO?
    let support_config: AgentRemoteConfigDTO?
    let error: String?
    let expired: Bool?
    let cracked: Bool?
    let silent_kick: Bool?
    let key_locked: Bool?
}

struct AgentAlertItemDTO: Codable, Identifiable, Equatable {
    let alert_id: String
    let ts: Double
    let kind: String
    let ticket_id: String?
    let title: String?
    let body: String?

    var id: String { alert_id }
}

struct AgentPollAlertsRespDTO: Codable {
    let valid: Bool?
    let server_ts: Double?
    let security_level: String?
    let waiting_count: Int?
    let unread_tickets_count: Int?
    let alerts: [AgentAlertItemDTO]?
    let permissions: SupportAgentPermissionsDTO?
    let max_created_keys: Int?
    let created_keys_used: Int?
    let remaining_creatable_keys: Int?
    let max_key_duration_hours: Double?
    let max_key_duration_unit: String?
    let max_key_duration_label: String?
    let max_creatable_days: Int?
    let max_creatable_hours: Int?
    let max_creatable_ms: Double?
    let max_creatable_label: String?
    let session_expired: Bool?
    let cracked: Bool?
    let silent_kick: Bool?
    let key_locked: Bool?
    let error: String?
}

struct AgentTicketSummaryDTO: Codable, Identifiable, Equatable {
    let ticket_id: String
    let user_key: String?
    let user_label: String?
    let subject: String?
    let status: String
    let assigned_agent_key: String?
    let assigned_agent_name: String?
    let closed_by_name: String?
    let closed_at: Double?
    let created_at: Double?
    let updated_at: Double?
    let last_msg_preview: String?
    let unread_agent: Int?

    var id: String { ticket_id }
}

struct AgentMessageDTO: Codable, Identifiable, Equatable {
    let msg_id: String
    let ticket_id: String?
    let seq: Int?
    let sender_role: String
    let sender_name: String?
    let msg_type: String
    let content: String?
    let image_url: String?
    let reply_to_id: String?
    let reply_sender: String?
    let reply_preview: String?
    let reactions: [String: [String]]?
    let created_at: Double?

    var id: String { msg_id }
}

struct CustomerRelatedTicketDTO: Codable, Identifiable, Equatable {
    let ticket_id: String
    let subject: String?
    let status: String?
    let assigned_agent_name: String?
    let closed_by_name: String?
    let created_at: Double?
    let updated_at: Double?

    var id: String { ticket_id }
}

struct CustomerKeyDiagnosticDTO: Codable, Equatable {
    let found: Bool?
    let key: String?
    let status_code: String?
    let status_label: String?
    let disabled: Bool?
    let waiting_activation: Bool?
    let expired: Bool?
    let created_at: Double?
    let activated_at: Double?
    let expires_at: Double?
    let duration_ms: Double?
    let used_ms: Double?
    let remaining_ms: Double?
    let max_devices: Int?
    let used_devices: Int?
    let note: String?
    let live_tokens: Int?
    let die_tokens: Int?
    let cracked_tokens: Int?
    let allowed_features: [String]?
    let allowed_features_label: String?
    let violation_strikes: Int?
    let lock_reason: String?
    let recent_tickets: [CustomerRelatedTicketDTO]?
    let error: String?

    var stableId: String { key ?? "unknown_\(created_at ?? 0)" }
}

struct AgentTicketsListRespDTO: Codable {
    let valid: Bool?
    let agent_name: String?
    let waiting_count: Int?
    let active_count: Int?
    let tickets: [AgentTicketSummaryDTO]?
    let session_expired: Bool?
    let error: String?
}

struct AgentTicketDetailRespDTO: Codable {
    let valid: Bool?
    let ticket: AgentTicketSummaryDTO?
    let messages: [AgentMessageDTO]?
    let customer_key_info: CustomerKeyDiagnosticDTO?
    let peer_typing: Bool?
    let peer_typing_name: String?
    let session_expired: Bool?
    let error: String?
}

struct AgentCheckKeyRespDTO: Codable {
    let valid: Bool?
    let found: Bool?
    let key_info: CustomerKeyDiagnosticDTO?
    let session_expired: Bool?
    let error: String?
}

struct AgentUploadRespDTO: Codable {
    let valid: Bool?
    let image_url: String?
    let session_expired: Bool?
    let error: String?
}

struct AgentPushRegRespDTO: Codable {
    let valid: Bool?
    let push_url: String?
    let error: String?
}

struct AgentUpdateFeaturesRespDTO: Codable {
    let valid: Bool?
    let key_info: CustomerKeyDiagnosticDTO?
    let allowed_features: [String]?
    let allowed_features_label: String?
    let messages: [AgentMessageDTO]?
    let silent_kick: Bool?
    let key_locked: Bool?
    let cracked: Bool?
    let error: String?
}

struct AgentCreateKeyRespDTO: Codable {
    let valid: Bool?
    let keys: [String]?
    let quantity: Int?
    let duration_label: String?
    let max_devices: Int?
    let allowed_features: [String]?
    let allowed_features_label: String?
    let created_by: String?
    let max_created_keys: Int?
    let created_keys_used: Int?
    let remaining_creatable_keys: Int?
    let max_key_duration_hours: Double?
    let max_key_duration_unit: String?
    let max_key_duration_label: String?
    let max_creatable_days: Int?
    let max_creatable_hours: Int?
    let max_creatable_ms: Double?
    let max_creatable_label: String?
    let silent_kick: Bool?
    let key_locked: Bool?
    let cracked: Bool?
    let error: String?
}

struct AgentMyKeysListRespDTO: Codable {
    let valid: Bool?
    let keys: [CustomerKeyDiagnosticDTO]?
    let count: Int?
    let max_created_keys: Int?
    let created_keys_used: Int?
    let remaining_creatable_keys: Int?
    let max_key_duration_hours: Double?
    let max_key_duration_unit: String?
    let max_key_duration_label: String?
    let max_creatable_days: Int?
    let max_creatable_hours: Int?
    let max_creatable_ms: Double?
    let max_creatable_label: String?
    let silent_kick: Bool?
    let key_locked: Bool?
    let cracked: Bool?
    let error: String?
}

struct AgentManageMyKeyRespDTO: Codable {
    let valid: Bool?
    let deleted: Bool?
    let target_key: String?
    let key_info: CustomerKeyDiagnosticDTO?
    let max_created_keys: Int?
    let created_keys_used: Int?
    let remaining_creatable_keys: Int?
    let silent_kick: Bool?
    let key_locked: Bool?
    let cracked: Bool?
    let error: String?
}

// ==============================================================================
// MARK: - 24/7 BACKGROUND KEEP-ALIVE & NOTIFICATION SENTINEL (BÁO KỂ CẢ KHI ĐÓNG MÀN HÌNH / THOÁT APP!)
// ==============================================================================

final class SupportBackgroundSentinel: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SupportBackgroundSentinel()
    static let bgTaskIdentifier = "com.quocthang.support.refresh"

    var onTapNotificationTicketId: ((String) -> Void)?

    private var silentPlayer: AVAudioPlayer?
    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var watchdogTimer: Timer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var isActiveSentinel = false

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        installLifecycleObservers()
    }

    func registerBackgroundTaskScheduler() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgTaskIdentifier, using: nil) { task in
            guard let appRefresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.scheduleNextBGAppRefresh()
            let pollJob = Task { @MainActor in
                await SupportAgentStore.shared.pollAlertsOnce()
                appRefresh.setTaskCompleted(success: true)
            }
            appRefresh.expirationHandler = {
                pollJob.cancel()
                appRefresh.setTaskCompleted(success: false)
            }
        }
    }

    func scheduleNextBGAppRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: Self.bgTaskIdentifier)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    func requestNotificationPermissions() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted {
                DispatchQueue.main.async {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }
    }

    func fireImmediatePhoneAlert(id: String, title: String, body: String, ticketId: String?, badge: Int?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .timeSensitive
        }
        if let tid = ticketId, !tid.isEmpty {
            content.userInfo = ["ticket_id": tid]
        }
        if let b = badge {
            content.badge = NSNumber(value: max(0, b))
        }
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    // Cho phép nổ banner + âm thanh ngay cả khi đang mở app ở màn hình khác!
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let tid = response.notification.request.content.userInfo["ticket_id"] as? String, !tid.isEmpty {
            DispatchQueue.main.async {
                self.onTapNotificationTicketId?(tid)
            }
        }
        completionHandler()
    }

    private static func makeSilentWav1Sec() -> Data {
        let sr: UInt32 = 22050
        let dataSize = sr * 2
        var d = Data(capacity: 44 + Int(dataSize))
        func w16(_ v: UInt16) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func w32(_ v: UInt32) {
            d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
        }
        d.append(contentsOf: [0x52, 0x49, 0x46, 0x46]); w32(36 + dataSize)
        d.append(contentsOf: [0x57, 0x41, 0x56, 0x45])
        d.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]); w32(16); w16(1); w16(1)
        w32(sr); w32(sr * 2); w16(2); w16(16)
        d.append(contentsOf: [0x64, 0x61, 0x74, 0x61]); w32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }

    private func installLifecycleObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.isActiveSentinel else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.ensureAudioAlive() }
        }
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.isActiveSentinel else { return }
            self.silentPlayer = nil
            self.audioEngine = nil
            self.sourceNode = nil
            self.ensureAudioAlive()
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.isActiveSentinel else { return }
            self.scheduleNextBGAppRefresh()
            self.beginBridgeTask()
            self.ensureAudioAlive()
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.endBridgeTask()
            if self.isActiveSentinel { self.ensureAudioAlive() }
        }
    }

    private func beginBridgeTask() {
        endBridgeTask()
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "QTSupport24x7AlertBridge") { [weak self] in
            guard let self = self else { return }
            self.endBridgeTask()
            if self.isActiveSentinel { self.ensureAudioAlive() }
        }
    }

    private func endBridgeTask() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    func setSentinelEnabled(_ enabled: Bool) {
        isActiveSentinel = enabled
        if enabled {
            ensureAudioAlive()
            if watchdogTimer == nil {
                watchdogTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
                    guard let self = self, self.isActiveSentinel else { return }
                    if self.silentPlayer?.isPlaying != true || self.audioEngine?.isRunning != true {
                        self.ensureAudioAlive()
                    }
                }
            }
        } else {
            watchdogTimer?.invalidate()
            watchdogTimer = nil
            silentPlayer?.stop()
            silentPlayer = nil
            audioEngine?.stop()
            audioEngine = nil
            sourceNode = nil
            endBridgeTask()
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    func ensureAudioAlive() {
        guard isActiveSentinel else { return }
        let sess = AVAudioSession.sharedInstance()
        // Luôn dùng .mixWithOthers để KHÔNG BAO GIỜ làm tắt nhạc Spotify/YouTube/TikTok của nhân viên Support!
        try? sess.setCategory(.playback, mode: .default, options: [.mixWithOthers, .allowAirPlay, .allowBluetoothA2DP])
        try? sess.setActive(true, options: [])

        if silentPlayer == nil {
            if let p = try? AVAudioPlayer(data: Self.makeSilentWav1Sec()) {
                p.numberOfLoops = -1
                p.volume = 0.0002
                p.prepareToPlay()
                silentPlayer = p
            }
        }
        if silentPlayer?.isPlaying != true {
            silentPlayer?.play()
        }

        if audioEngine == nil {
            let eng = AVAudioEngine()
            if let fmt = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1) {
                let node = AVAudioSourceNode { _, _, frames, ablPtr -> OSStatus in
                    let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
                    for b in abl {
                        if let ptr = b.mData {
                            memset(ptr, 0, Int(frames) * MemoryLayout<Float>.size)
                        }
                    }
                    return noErr
                }
                eng.attach(node)
                eng.connect(node, to: eng.mainMixerNode, format: fmt)
                eng.mainMixerNode.outputVolume = 0.0002
                audioEngine = eng
                sourceNode = node
            }
        }
        if let eng = audioEngine, !eng.isRunning {
            try? eng.start()
        }
    }
}

final class SupportAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        SupportBackgroundSentinel.shared.registerBackgroundTaskScheduler()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in
            await SupportAgentStore.shared.registerApnsTokenOnServer(hex)
        }
    }
}

// ==============================================================================
// MARK: - CENTRAL STATE STORE FOR SUPPORT TEAM APP (QT SUPPORT)
// ==============================================================================

@MainActor
final class SupportAgentStore: ObservableObject {
    static let shared = SupportAgentStore()

    enum AuthState: Equatable {
        case checking
        case locked(reason: String?)
        case authenticated
    }

    @Published var authState: AuthState = .checking
    @Published var supportKey: String = ""
    @Published var agentName: String = ""
    @Published var customDisplayName: String = ""
    @Published var keyExpiresAt: Double? = nil
    @Published var keyUsedMs: Double = 0
    @Published var keyRemainingMs: Double = 0
    @Published var isAuthenticating: Bool = false

    // Cấu hình tải động từ Cloudflare (RAM-only)
    @Published private(set) var remoteConfig: AgentRemoteConfigDTO? = nil
    @Published var permissions: SupportAgentPermissionsDTO = SupportAgentPermissionsDTO(
        can_unlock_features: true,
        can_create_keys: false,
        can_manage_keys: false
    )
    @Published var isUpdatingFeatures: Bool = false
    @Published var featureActionMessage: String? = nil
    @Published var isCreatingKeys: Bool = false
    @Published var createKeyError: String? = nil
    @Published var lastCreatedKeysResult: AgentCreateKeyRespDTO? = nil
    @Published var maxCreatedKeys: Int = 0
    @Published var createdKeysUsed: Int = 0
    @Published var remainingCreatableKeys: Int = -1
    @Published var maxKeyDurationHours: Double = 0
    @Published var maxKeyDurationUnit: String = "days"
    @Published var maxKeyDurationLabel: String = "Theo hạn Key Support"
    @Published var maxCreatableDays: Int = 0
    @Published var maxCreatableHours: Int = 0
    @Published var maxCreatableMs: Double = 0
    @Published var maxCreatableLabelText: String = ""
    @Published var securityLevelBadge: String = "L5-MAX"
    @Published var myCreatedKeys: [CustomerKeyDiagnosticDTO] = []
    @Published var isLoadingMyKeys: Bool = false
    @Published var myKeysToast: String? = nil

    // 24/7 Background Sentinel
    @Published var backgroundSentinelOn: Bool = true {
        didSet {
            UserDefaults.standard.set(backgroundSentinelOn, forKey: "QT_SUP_BG_247")
            if authState == .authenticated {
                SupportBackgroundSentinel.shared.setSentinelEnabled(backgroundSentinelOn)
            }
        }
    }
    @Published var personalPushUrl: String = ""

    // Danh sách Đơn hỗ trợ & Phòng Chat đang mở
    @Published var tickets: [AgentTicketSummaryDTO] = []
    @Published var statusFilter: String = "all"
    @Published var waitingCount: Int = 0
    @Published var unreadTicketsCount: Int = 0
    @Published var isLoadingTickets: Bool = false

    @Published var selectedTicket: AgentTicketSummaryDTO? = nil
    @Published var activeMessages: [AgentMessageDTO] = []
    @Published var activeTicketCustomerKeyInfo: CustomerKeyDiagnosticDTO? = nil
    @Published var peerTyping: Bool = false
    @Published var peerTypingName: String = ""
    @Published var isSendingMsg: Bool = false
    @Published var isUploadingPhoto: Bool = false
    @Published var chatError: String? = nil

    // Tra cứu Key khách hàng độc lập (Tab 2)
    @Published var inspectedCustomerKey: CustomerKeyDiagnosticDTO? = nil
    @Published var isInspectingKey: Bool = false
    @Published var inspectKeyError: String? = nil

    private let savedKeySlot = "QT_SAVED_SUPPORT_KEY_V1"
    private let savedDisplaySlot = "QT_SAVED_AGENT_DISPLAY_V1"
    private var alertPollTask: Task<Void, Never>? = nil
    private var roomPollTask: Task<Void, Never>? = nil
    private var lastAlertCursorTs: Double = 0
    private var notifiedAlertIds: Set<String> = []
    private var lastTypingPing: Date = .distantPast
    private var lastForegroundVerifyAt: Date = .distantPast

    private init() {
        if UserDefaults.standard.object(forKey: "QT_SUP_BG_247") != nil {
            backgroundSentinelOn = UserDefaults.standard.bool(forKey: "QT_SUP_BG_247")
        }
        customDisplayName = UserDefaults.standard.string(forKey: savedDisplaySlot) ?? ""

        SupportBackgroundSentinel.shared.onTapNotificationTicketId = { [weak self] tid in
            Task { @MainActor [weak self] in
                await self?.openTicketById(tid)
            }
        }

        if let saved = SupportKeychain.shared.readEncrypted(forKey: savedKeySlot), !saved.isEmpty {
            supportKey = saved
            Task { await validateOrActivate(key: saved, isSilentBoot: true) }
        } else {
            authState = .locked(reason: nil)
        }
    }

    var effectiveAgentName: String {
        let c = customDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? (agentName.isEmpty ? "Support" : agentName) : c
    }

    func saveCustomDisplayName(_ name: String) {
        customDisplayName = name
        UserDefaults.standard.set(name, forKey: savedDisplaySlot)
    }

    var emojiPacks: [AgentEmojiPackDTO] {
        remoteConfig?.emoji_packs ?? []
    }

    var quickReactions: [String] {
        remoteConfig?.quick_reactions ?? []
    }

    var featureCatalog: [SupportFeatureCatalogItemDTO] {
        remoteConfig?.feature_catalog ?? []
    }

    var hasKeyCountQuota: Bool {
        maxCreatedKeys > 0
    }

    var isQuotaExhausted: Bool {
        maxCreatedKeys > 0 && remainingCreatableKeys <= 0
    }

    var quotaProgressRatio: Double {
        guard maxCreatedKeys > 0 else { return 0 }
        let ratio = Double(createdKeysUsed) / Double(maxCreatedKeys)
        return min(1.0, max(0.0, ratio.isFinite ? ratio : 0.0))
    }

    private func applyQuotaFields(
        maxKeys: Int?,
        used: Int?,
        remaining: Int?,
        maxDurHours: Double?,
        maxDurUnit: String?,
        maxDurLabel: String?,
        maxDays: Int?,
        maxHours: Int?,
        maxMs: Double?,
        maxLabel: String?,
        secLevel: String? = nil
    ) {
        if let mk = maxKeys { maxCreatedKeys = mk }
        if let u = used { createdKeysUsed = u }
        if let r = remaining { remainingCreatableKeys = r }
        if let h = maxDurHours { maxKeyDurationHours = h }
        if let un = maxDurUnit, !un.isEmpty { maxKeyDurationUnit = un }
        if let dl = maxDurLabel, !dl.isEmpty { maxKeyDurationLabel = dl }
        if let md = maxDays { maxCreatableDays = md }
        if let mh = maxHours { maxCreatableHours = mh }
        if let mm = maxMs { maxCreatableMs = mm }
        if let ml = maxLabel, !ml.isEmpty { maxCreatableLabelText = ml }
        if let sl = secLevel, !sl.isEmpty { securityLevelBadge = sl }
    }

    /// Xóa sạch toàn bộ RAM, Keychain mã hóa & phiên Support (dùng cho Silent Auto-Ban hoặc phát hiện Crack/Tamper!)
    func silentKickAndWipe(reason: String? = nil, silent: Bool = true) {
        alertPollTask?.cancel(); alertPollTask = nil
        roomPollTask?.cancel(); roomPollTask = nil
        SupportBackgroundSentinel.shared.setSentinelEnabled(false)
        SupportSessionGuard.shared.clear()
        SupportKeychain.shared.delete(forKey: savedKeySlot)
        supportKey = ""
        agentName = ""
        remoteConfig = nil
        selectedTicket = nil
        tickets = []
        activeMessages = []
        activeTicketCustomerKeyInfo = nil
        inspectedCustomerKey = nil
        myCreatedKeys = []
        lastCreatedKeysResult = nil
        waitingCount = 0
        unreadTicketsCount = 0
        maxCreatedKeys = 0
        createdKeysUsed = 0
        remainingCreatableKeys = -1
        maxCreatableDays = 0
        maxCreatableHours = 0
        maxCreatableMs = 0
        maxCreatableLabelText = ""
        UIApplication.shared.applicationIconBadgeNumber = 0
        authState = .locked(reason: silent ? nil : reason)
    }

    /// Bắt buộc kiểm tra lại toàn vẹn runtime & xác thực Cloudflare khi mở lại ứng dụng từ nền
    func verifyOnForegroundResume() {
        guard authState == .authenticated else { return }
        let audit = SupportIntegrityAuditor.shared.collectReport()
        if audit.tampered {
            silentKickAndWipe(reason: "Phát hiện can thiệp bảo mật trên thiết bị!", silent: false)
            return
        }
        let now = Date()
        if now.timeIntervalSince(lastForegroundVerifyAt) < 2.5 { return }
        lastForegroundVerifyAt = now
        Task {
            await pollAlertsOnce()
        }
    }

    func validateOrActivate(key rawKey: String, isSilentBoot: Bool = false) async {
        let cleanKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanKey.isEmpty else {
            authState = .locked(reason: "Vui lòng nhập Key Support tạo từ trang Admin.")
            return
        }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let bootstrapEndpoint = SupportObfuscator.reveal(SupportSecrets.bootstrapPath)
        do {
            let resp: AgentActivateResponseDTO = try await SupportEncryptedClient.shared.send(
                endpoint: bootstrapEndpoint,
                body: [
                    "support_key": cleanKey,
                    "machine_id": SupportDeviceID.get(),
                    "integrity": SupportIntegrity.collectPayload()
                ],
                requireLayer4: false
            )

            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return
            }

            if let srvTs = resp.server_ts {
                SupportIntegrityAuditor.shared.anchorServerClock(srvTs)
            }

            guard resp.valid == true,
                  let sTok = resp.session_token,
                  let eph = resp.ephemeral_key,
                  let cfg = resp.support_config,
                  SupportSessionGuard.shared.apply(sessionToken: sTok, ephemeralKey: eph) else {
                if resp.cracked == true || resp.key_locked == true {
                    silentKickAndWipe(reason: resp.error, silent: false)
                } else {
                    SupportSessionGuard.shared.clear()
                    authState = .locked(reason: resp.error ?? "Key Support không hợp lệ hoặc đã hết hạn.")
                }
                return
            }

            supportKey = cleanKey
            SupportKeychain.shared.saveEncrypted(cleanKey, forKey: savedKeySlot)
            agentName = resp.agent_name ?? "Support"
            keyExpiresAt = resp.expires_at
            keyUsedMs = resp.used_ms ?? 0
            keyRemainingMs = resp.remaining_ms ?? 0
            applyQuotaFields(
                maxKeys: resp.max_created_keys,
                used: resp.created_keys_used,
                remaining: resp.remaining_creatable_keys,
                maxDurHours: resp.max_key_duration_hours,
                maxDurUnit: resp.max_key_duration_unit,
                maxDurLabel: resp.max_key_duration_label,
                maxDays: resp.max_creatable_days,
                maxHours: resp.max_creatable_hours,
                maxMs: resp.max_creatable_ms,
                maxLabel: resp.max_creatable_label,
                secLevel: resp.security_level
            )
            remoteConfig = cfg
            if let perms = resp.permissions {
                permissions = perms
            }
            if lastAlertCursorTs == 0 {
                lastAlertCursorTs = Date().timeIntervalSince1970 * 1000.0 - 2000.0
            }

            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            try? await Task.sleep(nanoseconds: 50_000_000)

            authState = .authenticated
            SupportBackgroundSentinel.shared.requestNotificationPermissions()
            SupportBackgroundSentinel.shared.setSentinelEnabled(backgroundSentinelOn)
            startAlertWatcherLoop()
            await loadTickets(showLoading: true)
        } catch {
            if isSilentBoot && authState == .authenticated { return }
            SupportSessionGuard.shared.clear()
            authState = .locked(reason: error.localizedDescription)
        }
    }

    func logout() {
        silentKickAndWipe(reason: nil, silent: true)
    }

    private func callAgentRoute<T: Decodable>(
        _ picker: (AgentRemoteRoutesDTO) -> String?,
        body: [String: Any]
    ) async throws -> T {
        if !SupportSessionGuard.shared.hasValidSession || remoteConfig == nil {
            await validateOrActivate(key: supportKey, isSilentBoot: true)
        }
        guard let routes = remoteConfig?.agent_routes,
              let path = picker(routes), !path.isEmpty else {
            throw NSError(domain: "SupportApp", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa nạp cấu hình tuyến từ Cloudflare."])
        }
        var payload = body
        payload["support_key"] = supportKey
        payload["machine_id"] = SupportDeviceID.get()
        payload["integrity"] = SupportIntegrity.collectPayload()
        return try await SupportEncryptedClient.shared.send(endpoint: path, body: payload, requireLayer4: true)
    }

    // MARK: - VÒNG LẶP CANH ĐƠN 24/7 (CHẠY CẢ TRONG NỀN & KHI KHÓA MÀN HÌNH!)
    private func startAlertWatcherLoop() {
        alertPollTask?.cancel()
        alertPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self, self.authState == .authenticated else { break }
                await self.pollAlertsOnce()
                let bgMs = self.remoteConfig?.bg_poll_ms ?? 3800
                try? await Task.sleep(nanoseconds: UInt64(max(2500, bgMs)) * 1_000_000)
            }
        }
    }

    func pollAlertsOnce() async {
        guard authState == .authenticated else { return }
        do {
            let resp: AgentPollAlertsRespDTO = try await callAgentRoute(
                { $0.poll_alerts },
                body: ["since_ts": Int(lastAlertCursorTs)]
            )
            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return
            }
            if resp.cracked == true || resp.key_locked == true {
                silentKickAndWipe(reason: resp.error, silent: false)
                return
            }
            if resp.session_expired == true {
                await validateOrActivate(key: supportKey, isSilentBoot: true)
                return
            }
            guard resp.valid == true else { return }
            if let srvTs = resp.server_ts {
                SupportIntegrityAuditor.shared.anchorServerClock(srvTs)
            }
            if let perms = resp.permissions {
                self.permissions = perms
            }
            applyQuotaFields(
                maxKeys: resp.max_created_keys,
                used: resp.created_keys_used,
                remaining: resp.remaining_creatable_keys,
                maxDurHours: resp.max_key_duration_hours,
                maxDurUnit: resp.max_key_duration_unit,
                maxDurLabel: resp.max_key_duration_label,
                maxDays: resp.max_creatable_days,
                maxHours: resp.max_creatable_hours,
                maxMs: resp.max_creatable_ms,
                maxLabel: resp.max_creatable_label,
                secLevel: resp.security_level
            )

            let wCount = resp.waiting_count ?? 0
            let uCount = resp.unread_tickets_count ?? 0
            self.waitingCount = wCount
            self.unreadTicketsCount = uCount
            let totalBadge = wCount + uCount
            UIApplication.shared.applicationIconBadgeNumber = totalBadge

            var needReloadTickets = false
            if let alerts = resp.alerts, !alerts.isEmpty {
                for al in alerts.reversed() {
                    if al.ts > lastAlertCursorTs {
                        lastAlertCursorTs = al.ts
                    }
                    guard !notifiedAlertIds.contains(al.alert_id) else { continue }
                    notifiedAlertIds.insert(al.alert_id)
                    if notifiedAlertIds.count > 300 {
                        notifiedAlertIds.removeAll()
                        notifiedAlertIds.insert(al.alert_id)
                    }
                    needReloadTickets = true

                    // Nếu đang mở sẵn đúng phòng chat của đơn này trên màn hình thì không cần nổ banner trùng
                    let isViewingSameRoom = (UIApplication.shared.applicationState == .active && selectedTicket?.ticket_id == al.ticket_id)
                    if !isViewingSameRoom {
                        SupportBackgroundSentinel.shared.fireImmediatePhoneAlert(
                            id: al.alert_id,
                            title: al.title ?? "🆘 Thông báo Hỗ Trợ mới!",
                            body: al.body ?? "Có khách hàng đang chờ bạn vào hỗ trợ.",
                            ticketId: al.ticket_id,
                            badge: totalBadge
                        )
                    }
                }
            } else if let srvTs = resp.server_ts, srvTs > lastAlertCursorTs {
                lastAlertCursorTs = srvTs
            }

            if needReloadTickets && UIApplication.shared.applicationState == .active {
                await loadTickets(showLoading: false)
            }
        } catch {}
    }

    // MARK: - QUẢN LÝ ĐƠN HỖ TRỢ, NHẬN ĐƠN, CHAT & ĐÓNG CHAT
    func loadTickets(showLoading: Bool = false) async {
        if showLoading { isLoadingTickets = true }
        defer { if showLoading { isLoadingTickets = false } }
        do {
            let resp: AgentTicketsListRespDTO = try await callAgentRoute(
                { $0.list_tickets },
                body: ["status": statusFilter]
            )
            if resp.session_expired == true {
                await validateOrActivate(key: supportKey, isSilentBoot: true)
                return
            }
            if resp.valid == true {
                self.tickets = resp.tickets ?? []
                if let wc = resp.waiting_count { self.waitingCount = wc }
            }
        } catch {}
    }

    func openTicketById(_ ticketId: String) async {
        do {
            let resp: AgentTicketDetailRespDTO = try await callAgentRoute(
                { $0.ticket_detail },
                body: ["ticket_id": ticketId]
            )
            if resp.valid == true, let tk = resp.ticket {
                self.selectedTicket = tk
                self.activeMessages = resp.messages ?? []
                self.activeTicketCustomerKeyInfo = resp.customer_key_info
                self.peerTyping = resp.peer_typing ?? false
                self.peerTypingName = resp.peer_typing_name ?? "Khách hàng"
                startRoomPolling(ticketId: tidOrCurrent(tk))
            }
        } catch {}
    }

    private func tidOrCurrent(_ tk: AgentTicketSummaryDTO) -> String { tk.ticket_id }

    func joinAndOpenTicket(_ ticket: AgentTicketSummaryDTO) async {
        chatError = nil
        do {
            let resp: AgentTicketDetailRespDTO = try await callAgentRoute(
                { $0.join_ticket },
                body: [
                    "ticket_id": ticket.ticket_id,
                    "agent_display_name": effectiveAgentName
                ]
            )
            guard resp.valid == true, let tk = resp.ticket else {
                chatError = resp.error ?? "Không thể tham gia phòng hỗ trợ."
                return
            }
            self.selectedTicket = tk
            self.activeMessages = resp.messages ?? []
            self.activeTicketCustomerKeyInfo = resp.customer_key_info
            startRoomPolling(ticketId: tk.ticket_id)
            await loadTickets(showLoading: false)
        } catch {
            chatError = error.localizedDescription
        }
    }

    func closeActiveTicket(reason: String = "") async -> Bool {
        guard let tk = selectedTicket else { return false }
        do {
            let resp: AgentTicketDetailRespDTO = try await callAgentRoute(
                { $0.close_ticket },
                body: [
                    "ticket_id": tk.ticket_id,
                    "reason": reason,
                    "agent_display_name": effectiveAgentName
                ]
            )
            guard resp.valid == true else {
                chatError = resp.error ?? "Lỗi đóng phiên hỗ trợ."
                return false
            }
            if let updated = resp.ticket { self.selectedTicket = updated }
            if let msgs = resp.messages { self.activeMessages = msgs }
            await loadTickets(showLoading: false)
            return true
        } catch {
            chatError = error.localizedDescription
            return false
        }
    }

    func exitRoomView() {
        roomPollTask?.cancel()
        roomPollTask = nil
        selectedTicket = nil
        activeMessages = []
        peerTyping = false
        Task { await loadTickets(showLoading: false) }
    }

    private func startRoomPolling(ticketId: String) {
        roomPollTask?.cancel()
        roomPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self, self.selectedTicket?.ticket_id == ticketId else { break }
                let ms = self.remoteConfig?.poll_active_ms ?? 2000
                try? await Task.sleep(nanoseconds: UInt64(max(1500, ms)) * 1_000_000)
                if Task.isCancelled || self.selectedTicket?.ticket_id != ticketId { break }
                do {
                    let resp: AgentTicketDetailRespDTO = try await self.callAgentRoute(
                        { $0.ticket_detail },
                        body: ["ticket_id": ticketId]
                    )
                    if resp.valid == true {
                        if let tk = resp.ticket { self.selectedTicket = tk }
                        if let msgs = resp.messages { self.activeMessages = msgs }
                        if let ki = resp.customer_key_info { self.activeTicketCustomerKeyInfo = ki }
                        self.peerTyping = resp.peer_typing ?? false
                        self.peerTypingName = resp.peer_typing_name ?? "Khách hàng"
                    }
                } catch {}
            }
        }
    }

    func uploadPhoto(_ image: UIImage) async -> String? {
        isUploadingPhoto = true
        defer { isUploadingPhoto = false }
        let maxLen = remoteConfig?.max_image_b64_len ?? 560_000
        guard let b64 = Self.compressImage(image, maxB64: maxLen) else {
            chatError = "Không thể nén ảnh."
            return nil
        }
        do {
            let resp: AgentUploadRespDTO = try await callAgentRoute({ $0.upload_image }, body: ["image_b64": b64])
            if resp.valid == true, let u = resp.image_url, !u.isEmpty { return u }
            chatError = resp.error ?? "Tải ảnh thất bại."
            return nil
        } catch {
            chatError = error.localizedDescription
            return nil
        }
    }

    func sendAgentMessage(content: String, image: UIImage?, replyTo: AgentMessageDTO?) async -> Bool {
        guard let tk = selectedTicket, tk.status != "closed", !isSendingMsg else { return false }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && image == nil { return false }

        isSendingMsg = true
        defer { isSendingMsg = false }
        chatError = nil

        var imgUrl = ""
        if let img = image {
            guard let u = await uploadPhoto(img) else { return false }
            imgUrl = u
        }

        do {
            let resp: AgentTicketDetailRespDTO = try await callAgentRoute(
                { $0.send_message },
                body: [
                    "ticket_id": tk.ticket_id,
                    "content": trimmed,
                    "image_url": imgUrl,
                    "reply_to_id": replyTo?.msg_id ?? "",
                    "agent_display_name": effectiveAgentName
                ]
            )
            guard resp.valid == true else {
                chatError = resp.error ?? "Không gửi được tin nhắn."
                return false
            }
            if let updated = resp.ticket { self.selectedTicket = updated }
            if let msgs = resp.messages { self.activeMessages = msgs }
            lastTypingPing = .distantPast
            return true
        } catch {
            chatError = error.localizedDescription
            return false
        }
    }

    func toggleReaction(msgId: String, emoji: String) async {
        guard let tk = selectedTicket else { return }
        do {
            let resp: AgentTicketDetailRespDTO = try await callAgentRoute(
                { $0.react_message },
                body: [
                    "ticket_id": tk.ticket_id,
                    "msg_id": msgId,
                    "emoji": emoji
                ]
            )
            if resp.valid == true, let msgs = resp.messages {
                self.activeMessages = msgs
            }
        } catch {}
    }

    func notifyTyping(isTyping: Bool) {
        guard let tk = selectedTicket, tk.status != "closed" else { return }
        let now = Date()
        if isTyping && now.timeIntervalSince(lastTypingPing) < 2.4 { return }
        lastTypingPing = isTyping ? now : .distantPast
        Task {
            let _: AgentTicketDetailRespDTO? = try? await callAgentRoute(
                { $0.typing },
                body: [
                    "ticket_id": tk.ticket_id,
                    "is_typing": isTyping,
                    "agent_display_name": effectiveAgentName
                ]
            )
        }
    }

    // MARK: - CÔNG CỤ TRA CỨU KEY KHÁCH HÀNG (THỜI GIAN DÙNG & TRẠNG THÁI KEY)
    func inspectUserKey(_ rawKey: String) async {
        let clean = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else {
            inspectKeyError = "Vui lòng nhập hoặc quét mã Key của người dùng."
            return
        }
        isInspectingKey = true
        inspectKeyError = nil
        defer { isInspectingKey = false }
        do {
            let resp: AgentCheckKeyRespDTO = try await callAgentRoute(
                { $0.check_user_key },
                body: ["target_key": clean]
            )
            if resp.found == true, let info = resp.key_info {
                self.inspectedCustomerKey = info
            } else {
                self.inspectedCustomerKey = nil
                self.inspectKeyError = resp.error ?? "Không tìm thấy License Key này trên hệ thống."
            }
        } catch {
            self.inspectKeyError = error.localizedDescription
        }
    }

    // MARK: - MỞ KHÓA CHỨC NĂNG KEY KHÁCH & TẠO KEY KHÁCH (YÊU CẦU KEY SUPPORT ĐỦ QUYỀN)
    func updateCustomerKeyFeatures(
        targetKey: String,
        allowedFeatures: [String],
        ticketId: String? = nil,
        unlockIfDisabled: Bool = false
    ) async -> Bool {
        guard permissions.canUnlockFeatures else {
            featureActionMessage = "Key Support của bạn chưa được Admin cấp quyền Mở Khóa Chức Năng."
            return false
        }
        let clean = targetKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else { return false }
        isUpdatingFeatures = true
        featureActionMessage = nil
        defer { isUpdatingFeatures = false }

        do {
            var payload: [String: Any] = [
                "target_key": clean,
                "allowed_features": allowedFeatures,
                "mode": "set",
                "unlock_if_disabled": unlockIfDisabled
            ]
            if let tid = ticketId, !tid.isEmpty {
                payload["ticket_id"] = tid
            }
            let resp: AgentUpdateFeaturesRespDTO = try await callAgentRoute(
                { $0.update_user_features },
                body: payload
            )
            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return false
            }
            guard resp.valid == true else {
                featureActionMessage = resp.error ?? "Không thể cập nhật chức năng cho Key."
                return false
            }
            if let info = resp.key_info {
                if self.inspectedCustomerKey?.key == clean { self.inspectedCustomerKey = info }
                if self.activeTicketCustomerKeyInfo?.key == clean { self.activeTicketCustomerKeyInfo = info }
            }
            if let msgs = resp.messages, ticketId == self.selectedTicket?.ticket_id {
                self.activeMessages = msgs
            }
            featureActionMessage = "✅ Đã cập nhật chức năng: \(resp.allowed_features_label ?? "Thành công")"
            return true
        } catch {
            featureActionMessage = error.localizedDescription
            return false
        }
    }

    func resetOrUnlockCustomerKey(targetKey: String, resetHwid: Bool, unlockKey: Bool) async -> Bool {
        guard permissions.canManageKeys else {
            featureActionMessage = "Key Support chưa có quyền Mở Khóa / Reset HWID Key khách."
            return false
        }
        let clean = targetKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        isUpdatingFeatures = true
        featureActionMessage = nil
        defer { isUpdatingFeatures = false }
        do {
            let resp: AgentUpdateFeaturesRespDTO = try await callAgentRoute(
                { $0.reset_user_hwid },
                body: [
                    "target_key": clean,
                    "reset_hwid": resetHwid,
                    "unlock_key": unlockKey
                ]
            )
            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return false
            }
            guard resp.valid == true else {
                featureActionMessage = resp.error ?? "Thao tác thất bại."
                return false
            }
            if let info = resp.key_info {
                if self.inspectedCustomerKey?.key == clean { self.inspectedCustomerKey = info }
                if self.activeTicketCustomerKeyInfo?.key == clean { self.activeTicketCustomerKeyInfo = info }
            }
            featureActionMessage = resetHwid ? "✅ Đã Reset thiết bị HWID cho \(clean)!" : "✅ Đã mở khóa Key \(clean)!"
            return true
        } catch {
            featureActionMessage = error.localizedDescription
            return false
        }
    }

    func createCustomerKeys(
        days: Int,
        hours: Int,
        minutes: Int,
        quantity: Int,
        maxDevices: Int,
        prefix: String,
        note: String,
        startOnActivate: Bool,
        allowedFeatures: [String]
    ) async -> Bool {
        guard permissions.canCreateKeys else {
            createKeyError = "Key Support của bạn chưa đủ quyền Tạo Key Khách! Hãy nhờ Admin bật quyền trên trang quản trị."
            return false
        }
        isCreatingKeys = true
        createKeyError = nil
        defer { isCreatingKeys = false }
        do {
            let resp: AgentCreateKeyRespDTO = try await callAgentRoute(
                { $0.create_user_key },
                body: [
                    "days": days,
                    "hours": hours,
                    "minutes": minutes,
                    "quantity": quantity,
                    "max_devices": maxDevices,
                    "prefix": prefix,
                    "note": note,
                    "start_on_activate": startOnActivate,
                    "allowed_features": allowedFeatures
                ]
            )
            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return false
            }
            applyQuotaFields(
                maxKeys: resp.max_created_keys,
                used: resp.created_keys_used,
                remaining: resp.remaining_creatable_keys,
                maxDurHours: resp.max_key_duration_hours,
                maxDurUnit: resp.max_key_duration_unit,
                maxDurLabel: resp.max_key_duration_label,
                maxDays: resp.max_creatable_days,
                maxHours: resp.max_creatable_hours,
                maxMs: resp.max_creatable_ms,
                maxLabel: resp.max_creatable_label
            )
            guard resp.valid == true, let list = resp.keys, !list.isEmpty else {
                createKeyError = resp.error ?? "Không thể tạo Key mới."
                return false
            }
            self.lastCreatedKeysResult = resp
            await loadMyCreatedKeys(showLoading: false)
            return true
        } catch {
            createKeyError = error.localizedDescription
            return false
        }
    }

    var maxCreatableLabel: String {
        if !maxCreatableLabelText.isEmpty { return maxCreatableLabelText }
        if maxCreatableDays > 0 { return "\(maxCreatableDays) ngày" }
        if maxCreatableHours > 0 { return "\(maxCreatableHours) giờ" }
        return "0 giờ"
    }

    func loadMyCreatedKeys(showLoading: Bool = false) async {
        if showLoading { isLoadingMyKeys = true }
        defer { if showLoading { isLoadingMyKeys = false } }
        do {
            let resp: AgentMyKeysListRespDTO = try await callAgentRoute({ $0.my_keys }, body: [:])
            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return
            }
            if resp.valid == true {
                self.myCreatedKeys = resp.keys ?? []
                applyQuotaFields(
                    maxKeys: resp.max_created_keys,
                    used: resp.created_keys_used,
                    remaining: resp.remaining_creatable_keys,
                    maxDurHours: resp.max_key_duration_hours,
                    maxDurUnit: resp.max_key_duration_unit,
                    maxDurLabel: resp.max_key_duration_label,
                    maxDays: resp.max_creatable_days,
                    maxHours: resp.max_creatable_hours,
                    maxMs: resp.max_creatable_ms,
                    maxLabel: resp.max_creatable_label
                )
            }
        } catch {}
    }

    func manageMyCreatedKey(
        targetKey: String,
        action: String,
        allowedFeatures: [String]? = nil,
        extendHours: Double? = nil
    ) async -> Bool {
        myKeysToast = nil
        var payload: [String: Any] = [
            "target_key": targetKey,
            "action": action
        ]
        if let af = allowedFeatures { payload["allowed_features"] = af }
        if let h = extendHours { payload["hours"] = h }
        do {
            let resp: AgentManageMyKeyRespDTO = try await callAgentRoute({ $0.manage_my_key }, body: payload)
            if resp.silent_kick == true {
                silentKickAndWipe(silent: true)
                return false
            }
            applyQuotaFields(
                maxKeys: resp.max_created_keys,
                used: resp.created_keys_used,
                remaining: resp.remaining_creatable_keys,
                maxDurHours: nil,
                maxDurUnit: nil,
                maxDurLabel: nil,
                maxDays: nil,
                maxHours: nil,
                maxMs: nil,
                maxLabel: nil
            )
            guard resp.valid == true else {
                myKeysToast = "⚠️ \(resp.error ?? "Thao tác thất bại.")"
                return false
            }
            if resp.deleted == true {
                myCreatedKeys.removeAll { $0.key == targetKey }
                myKeysToast = "🗑️ Đã xóa Key \(targetKey)"
            } else if let updated = resp.key_info {
                if let idx = myCreatedKeys.firstIndex(where: { $0.key == targetKey }) {
                    myCreatedKeys[idx] = updated
                } else {
                    await loadMyCreatedKeys(showLoading: false)
                }
                myKeysToast = "✅ Đã cập nhật Key \(targetKey)!"
            }
            return true
        } catch {
            myKeysToast = "⚠️ \(error.localizedDescription)"
            return false
        }
    }

    static func generateQRImage(from text: String) -> UIImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let ciImg = filter.outputImage else { return nil }
        let scaled = ciImg.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    func registerApnsTokenOnServer(_ hexToken: String) async {
        guard authState == .authenticated else { return }
        let _: AgentPushRegRespDTO? = try? await callAgentRoute(
            { $0.register_push },
            body: ["apns_token": hexToken]
        )
    }

    func savePersonalPushUrlToServer(_ urlStr: String) async -> Bool {
        do {
            let resp: AgentPushRegRespDTO = try await callAgentRoute(
                { $0.register_push },
                body: ["push_url": urlStr.trimmingCharacters(in: .whitespacesAndNewlines)]
            )
            if resp.valid == true {
                personalPushUrl = resp.push_url ?? ""
                return true
            }
            return false
        } catch {
            return false
        }
    }

    static func compressImage(_ image: UIImage, maxB64: Int) -> String? {
        let maxDim: CGFloat = 1080
        let s = image.size
        let r = min(1.0, maxDim / max(s.width, s.height, 1))
        let target = CGSize(width: max(2, round(s.width * r)), height: max(2, round(s.height * r)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        let out = UIGraphicsImageRenderer(size: target, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        var q: CGFloat = 0.72
        while q >= 0.22 {
            if let d = out.jpegData(compressionQuality: q) {
                let b64 = d.base64EncodedString()
                if b64.count <= maxB64 { return b64 }
            }
            q -= 0.12
        }
        return nil
    }

    static func fmtDuration(_ ms: Double?) -> String {
        guard let raw = ms, raw.isFinite, raw > 0 else { return "0 phút" }
        let sec = Int(raw / 1000.0)
        let d = sec / 86400
        let h = (sec % 86400) / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        if d > 0 { return "\(d) ngày \(h) giờ \(m) phút" }
        if h > 0 { return "\(h) giờ \(m) phút \(s) giây" }
        if m > 0 { return "\(m) phút \(s) giây" }
        return "\(max(1, s)) giây"
    }

    static func fmtDate(_ ms: Double?) -> String {
        guard let raw = ms, raw > 0 else { return "Chưa kích hoạt" }
        let sec = raw > 100_000_000_000 ? (raw / 1000.0) : raw
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss • dd/MM/yyyy"
        df.locale = Locale(identifier: "vi_VN")
        return df.string(from: Date(timeIntervalSince1970: sec))
    }

    static func fmtTimeShort(_ ms: Double?) -> String {
        guard let raw = ms, raw > 0 else { return "" }
        let sec = raw > 100_000_000_000 ? (raw / 1000.0) : raw
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: Date(timeIntervalSince1970: sec))
    }
}
