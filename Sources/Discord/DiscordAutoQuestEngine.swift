import SwiftUI
import Foundation
import UIKit

// ==============================================================================
// MARK: - DISCORD AUTO QUEST ENGINE & UI (PORTED FROM AUTO-QUEST-DISCORD / QUESTFLOW)
// ==============================================================================

enum DiscordQuestTaskType: String, CaseIterable, Hashable, Sendable {
    case watchVideo = "WATCH_VIDEO"
    case watchVideoOnMobile = "WATCH_VIDEO_ON_MOBILE"
    case playOnDesktop = "PLAY_ON_DESKTOP"
    case streamOnDesktop = "STREAM_ON_DESKTOP"
    case playActivity = "PLAY_ACTIVITY"
    case playOnPlayStation = "PLAY_ON_PLAYSTATION"
    case playOnXbox = "PLAY_ON_XBOX"

    var displayName: String {
        switch self {
        case .watchVideo: return "Xem Video"
        case .watchVideoOnMobile: return "Xem Video Mobile"
        case .playOnDesktop: return "Chơi Game PC"
        case .streamOnDesktop: return "Stream PC"
        case .playActivity: return "Chơi Activity"
        case .playOnPlayStation: return "Chơi PlayStation"
        case .playOnXbox: return "Chơi Xbox"
        }
    }

    var symbolName: String {
        switch self {
        case .watchVideo, .watchVideoOnMobile: return "play.rectangle.fill"
        case .playOnDesktop: return "desktopcomputer"
        case .streamOnDesktop: return "video.fill"
        case .playActivity: return "sparkles"
        case .playOnPlayStation, .playOnXbox: return "gamecontroller.fill"
        }
    }

    var isAutoSupported: Bool {
        switch self {
        case .watchVideo, .watchVideoOnMobile, .playOnDesktop, .playActivity:
            return true
        case .streamOnDesktop, .playOnPlayStation, .playOnXbox:
            return false
        }
    }
}

enum DiscordQuestDateParser {
    private static let lock = NSLock()
    private static let fracFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ raw: String?) -> Date? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return fracFormatter.date(from: s) ?? plainFormatter.date(from: s)
    }
}

struct DiscordQuestItem: Identifiable, Equatable, Sendable {
    let id: String
    let questName: String
    let appId: String
    let appName: String
    let expiresAt: Date?
    let taskType: DiscordQuestTaskType?
    let taskTypeRaw: String?
    let taskAppId: String?
    let targetSeconds: Double
    var progressSeconds: Double
    let rewardLabel: String
    let orbQuantity: Int
    var enrolledAt: Date?
    var completedAt: Date?
    var claimedAt: Date?

    var isExpired: Bool {
        guard let exp = expiresAt else { return false }
        return Date() > exp
    }
    var isEnrolled: Bool { enrolledAt != nil }
    var isCompleted: Bool { completedAt != nil || (targetSeconds > 0 && progressSeconds >= targetSeconds) }
    var isClaimed: Bool { claimedAt != nil }
    var isClaimable: Bool { isCompleted && !isClaimed }

    var isSupported: Bool {
        guard let t = taskType else { return false }
        if let remoteSupported = RemoteFeatureVault.shared.autoQuestConfig()?.supported_tasks, !remoteSupported.isEmpty {
            return remoteSupported.contains(t.rawValue)
        }
        return t.isAutoSupported
    }

    func isPending(excludedIds: Set<String>) -> Bool {
        return !excludedIds.contains(id) && !isCompleted && !isExpired
    }

    var effectiveProgress: Double {
        if isCompleted { return targetSeconds }
        return min(targetSeconds, max(0, progressSeconds))
    }

    var progressFraction: Double {
        guard targetSeconds > 0 else { return isCompleted ? 1.0 : 0.0 }
        return min(1.0, max(0.0, effectiveProgress / targetSeconds))
    }

    var remainingSeconds: Double {
        return max(0, targetSeconds - effectiveProgress)
    }

    var effectiveAppId: String {
        if let tid = taskAppId, !tid.isEmpty { return tid }
        return appId
    }

    mutating func applyUserStatus(_ status: [String: Any]) {
        if let e = status["enrolled_at"] as? String, let d = DiscordQuestDateParser.parse(e) {
            enrolledAt = d
        }
        if let c = status["completed_at"] as? String, let d = DiscordQuestDateParser.parse(c) {
            completedAt = d
            progressSeconds = targetSeconds
        }
        if let cl = status["claimed_at"] as? String, let d = DiscordQuestDateParser.parse(cl) {
            claimedAt = d
        }
        if let key = taskTypeRaw,
           let progMap = status["progress"] as? [String: Any],
           let entry = progMap[key] as? [String: Any] {
            if let v = entry["value"] as? Double {
                progressSeconds = max(progressSeconds, v)
            } else if let n = entry["value"] as? NSNumber {
                progressSeconds = max(progressSeconds, n.doubleValue)
            }
            if let c = entry["completed_at"] as? String, let d = DiscordQuestDateParser.parse(c) {
                completedAt = completedAt ?? d
                progressSeconds = targetSeconds
            }
        }
    }

    static func parse(from raw: [String: Any], defaultTargetSec: Double = 900.0) -> DiscordQuestItem? {
        guard let id = raw["id"] as? String, !id.isEmpty,
              let cfg = raw["config"] as? [String: Any] else {
            return nil
        }

        let msgs = cfg["messages"] as? [String: Any]
        let appDict = cfg["application"] as? [String: Any]
        let appId = (appDict?["id"] as? String) ?? ""
        let appName = (appDict?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let qNameRaw = (msgs?["quest_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let questName = !qNameRaw.isEmpty ? qNameRaw : (!appName.isEmpty ? appName : id)
        let expiresAt = DiscordQuestDateParser.parse(cfg["expires_at"] as? String)

        // Task config (ưu tiên task_config_v2 -> fallback task_config)
        let tcV2 = cfg["task_config_v2"] as? [String: Any]
        let tcV1 = cfg["task_config"] as? [String: Any]
        let tasksDict = (tcV2?["tasks"] as? [String: Any]) ?? (tcV1?["tasks"] as? [String: Any]) ?? [:]

        let priorityOrder: [DiscordQuestTaskType] = [
            .watchVideo,
            .watchVideoOnMobile,
            .playOnDesktop,
            .streamOnDesktop,
            .playActivity,
            .playOnPlayStation,
            .playOnXbox
        ]

        var matchedType: DiscordQuestTaskType? = nil
        var matchedRawKey: String? = nil
        for candidate in priorityOrder {
            if tasksDict[candidate.rawValue] != nil {
                matchedType = candidate
                matchedRawKey = candidate.rawValue
                break
            }
        }
        if matchedRawKey == nil, let firstKey = tasksDict.keys.sorted().first {
            matchedRawKey = firstKey
            matchedType = DiscordQuestTaskType(rawValue: firstKey)
        }

        var targetSec = defaultTargetSec
        var taskAppId: String? = nil
        if let key = matchedRawKey, let taskObj = tasksDict[key] as? [String: Any] {
            if let d = taskObj["target"] as? Double, d > 0 {
                targetSec = d
            } else if let n = taskObj["target"] as? NSNumber, n.doubleValue > 0 {
                targetSec = n.doubleValue
            }
            if let apps = taskObj["applications"] as? [[String: Any]],
               let firstApp = apps.first,
               let tid = firstApp["id"] as? String, !tid.isEmpty {
                taskAppId = tid
            }
        }

        // Reward label & Orbs quantity
        var rewardLabel = "Phần thưởng Quest"
        var orbQty = 0
        if let rwCfg = cfg["rewards_config"] as? [String: Any],
           let rewards = rwCfg["rewards"] as? [[String: Any]],
           let firstReward = rewards.first {
            if let oq = firstReward["orb_quantity"] as? Int, oq > 0 {
                orbQty = oq
                rewardLabel = "\(oq) Orbs"
            } else if let oqn = firstReward["orb_quantity"] as? NSNumber, oqn.intValue > 0 {
                orbQty = oqn.intValue
                rewardLabel = "\(oqn.intValue) Orbs"
            } else if let rMsgs = firstReward["messages"] as? [String: Any],
                      let rName = rMsgs["name"] as? String,
                      !rName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                rewardLabel = rName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        var item = DiscordQuestItem(
            id: id,
            questName: questName,
            appId: appId,
            appName: appName,
            expiresAt: expiresAt,
            taskType: matchedType,
            taskTypeRaw: matchedRawKey,
            taskAppId: taskAppId,
            targetSeconds: targetSec,
            progressSeconds: 0,
            rewardLabel: rewardLabel,
            orbQuantity: orbQty,
            enrolledAt: nil,
            completedAt: nil,
            claimedAt: nil
        )

        if let us = raw["user_status"] as? [String: Any] {
            item.applyUserStatus(us)
        }
        return item
    }
}

struct DiscordQuestLogEntry: Identifiable {
    enum Level { case info, success, warning, error }
    let id = UUID()
    let timestamp: Date
    let message: String
    let level: Level

    private static let timeFormatterLock = NSLock()
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var timeString: String {
        Self.timeFormatterLock.lock()
        defer { Self.timeFormatterLock.unlock() }
        return Self.timeFormatter.string(from: timestamp)
    }
}

struct ActiveQuestProgressInfo: Identifiable, Equatable, Sendable {
    let key: String
    let tokenId: UUID
    let username: String
    let questId: String
    let questName: String
    let taskLabel: String
    var progressText: String
    var progressFraction: Double

    var id: String { key }
}

// ==============================================================================
// MARK: - DISCORD AUTO QUEST REST CLIENT (100% ROUTE TỪ CLOUDFLARE WORKER)
// ==============================================================================

final class DiscordAutoQuestAPI: @unchecked Sendable {
    private let token: String
    private let session: URLSession

    init(token: String) {
        let clean = sanitizeDiscordToken(token)
        self.token = clean
        self.session = DiscordTokenSessionPool.shared.session(for: clean)
    }

    private func requireURL(_ route: KeyPath<RemoteRoutesDTO, String?>, replacements: [String: String] = [:]) throws -> URL {
        guard SecurityGuard.shared.verifyExecutionPermit(),
              let url = RemoteFeatureVault.shared.makeURL(scope: .autoQuest, route: route, replacements: replacements) else {
            throw NSError(domain: "Security", code: 403, userInfo: [NSLocalizedDescriptionKey: "Chưa xác thực quyền Auto Quest từ máy chủ Cloudflare."])
        }
        return url
    }

    private func performJSONRequest(
        route: KeyPath<RemoteRoutesDTO, String?>,
        replacements: [String: String] = [:],
        method: String = "GET",
        body: [String: Any]? = nil
    ) async throws -> [String: Any] {
        let url = try requireURL(route, replacements: replacements)
        await DiscordTokenSessionPool.shared.ensureWarmedUp(for: token, scope: .autoQuest)

        let bodyData: Data? = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        var attempts = 0
        let maxAttempts = 8
        while attempts < maxAttempts {
            try Task.checkCancellation()
            attempts += 1
            let includeCT = (bodyData != nil || method == "POST")
            let headers = RemoteFeatureVault.shared.desktopHeaders(
                scope: .autoQuest,
                token: token,
                includeContentType: includeCT,
                includeOrigin: method != "GET"
            )
            guard !headers.isEmpty else {
                throw NSError(domain: "Security", code: 403, userInfo: [NSLocalizedDescriptionKey: "Thiếu phiên cấu hình Auto Quest từ Cloudflare."])
            }
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.timeoutInterval = 25
            req.assumesHTTP3Capable = false
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            DiscordTokenSessionPool.shared.applyCookies(to: &req, for: token)
            req.httpBody = bodyData

            let (data, resp) = try await session.data(for: req)
            DiscordTokenSessionPool.shared.ingestResponse(resp, for: token)

            guard let http = resp as? HTTPURLResponse else {
                throw NSError(domain: "QuestAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Không nhận được phản hồi HTTP."])
            }

            if http.statusCode == 429 && attempts < maxAttempts {
                var retrySec = 2.0
                if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let d = j["retry_after"] as? Double { retrySec = d }
                    else if let n = j["retry_after"] as? NSNumber { retrySec = n.doubleValue }
                }
                let jitter = Double.random(in: 0.35...0.85)
                let wait = min(max(retrySec, 0.5), 35.0) + jitter
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }

            guard (200...299).contains(http.statusCode) else {
                let rawText = String(data: data, encoding: .utf8) ?? ""
                var detail = String(rawText.prefix(180))
                if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let msg = j["message"] as? String, !msg.isEmpty {
                    detail = msg
                }
                throw NSError(
                    domain: "QuestAPI",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(detail)"]
                )
            }

            if data.isEmpty || http.statusCode == 204 {
                return [:]
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return obj
            }
            return [:]
        }

        throw NSError(domain: "QuestAPI", code: 429, userInfo: [NSLocalizedDescriptionKey: "Discord đang giới hạn tốc độ (429), vui lòng thử lại sau."])
    }

    func fetchQuests(defaultTargetSec: Double) async throws -> [DiscordQuestItem] {
        let json = try await performJSONRequest(route: \.quests_me, method: "GET")
        let arr = (json["quests"] as? [[String: Any]]) ?? []
        return arr.compactMap { DiscordQuestItem.parse(from: $0, defaultTargetSec: defaultTargetSec) }
    }

    func fetchOrbsBalance() async throws -> Int {
        let json = try await performJSONRequest(route: \.virtual_currency_balance, method: "GET")
        if let b = json["balance"] as? Int { return b }
        if let n = json["balance"] as? NSNumber { return n.intValue }
        return 0
    }

    func enrollQuest(questId: String, location: Int) async throws -> [String: Any] {
        let payload: [String: Any] = [
            "location": location,
            "is_targeted": false,
            "metadata_raw": NSNull()
        ]
        return try await performJSONRequest(
            route: \.quest_enroll,
            replacements: ["quest_id": questId],
            method: "POST",
            body: payload
        )
    }

    func sendVideoProgress(questId: String, timestamp: Double) async throws -> [String: Any] {
        return try await performJSONRequest(
            route: \.quest_video_progress,
            replacements: ["quest_id": questId],
            method: "POST",
            body: ["timestamp": timestamp]
        )
    }

    func sendHeartbeat(questId: String, applicationId: String?, streamKey: String?, terminal: Bool) async throws -> [String: Any] {
        var payload: [String: Any] = ["terminal": terminal]
        if let appId = applicationId, !appId.isEmpty {
            payload["application_id"] = appId
        } else if let sk = streamKey, !sk.isEmpty {
            payload["stream_key"] = sk
        }
        return try await performJSONRequest(
            route: \.quest_heartbeat,
            replacements: ["quest_id": questId],
            method: "POST",
            body: payload
        )
    }

    func claimReward(questId: String) async throws -> [String: Any] {
        return try await performJSONRequest(
            route: \.quest_claim_reward,
            replacements: ["quest_id": questId],
            method: "POST",
            body: [:]
        )
    }
}

// ==============================================================================
// MARK: - DISCORD AUTO QUEST MANAGER (SINGLE & MULTI-TOKEN + 24/7 BACKGROUND)
// ==============================================================================

@MainActor
final class DiscordAutoQuestManager: ObservableObject {
    static let shared = DiscordAutoQuestManager()

    @Published var multiTokenMode: Bool = false
    @Published var selectedToken: TokenInfo? = nil
    @Published var quests: [DiscordQuestItem] = []
    @Published var orbsBalance: Int? = nil
    @Published var orbsGainedSession: Int = 0
    @Published var isLoading: Bool = false
    @Published var isRunning: Bool = false
    @Published var activeRuns: [String: ActiveQuestProgressInfo] = [:]
    @Published var activeQuestTitle: String = ""
    @Published var activeAccountName: String = ""
    @Published var activeProgressText: String = ""
    @Published var completedInSession: Int = 0
    @Published var claimedInSession: Int = 0
    @Published var logs: [DiscordQuestLogEntry] = []
    @Published var lastError: String? = nil

    private var runTask: Task<Void, Never>? = nil
    private var displayedTokenId: UUID? = nil
    private var isCancelled: Bool = false
    private var isRenewingPermit: Bool = false
    private var lastNPUpdate: Date = .distantPast

    private init() {}

    var excludedQuestIds: Set<String> {
        if let remote = RemoteFeatureVault.shared.autoQuestConfig()?.excluded_quest_ids, !remote.isEmpty {
            return Set(remote)
        }
        return ["1412491570820812933"]
    }

    var visibleQuests: [DiscordQuestItem] {
        let excl = excludedQuestIds
        return quests.filter { !excl.contains($0.id) }
    }

    var pendingQuests: [DiscordQuestItem] {
        let excl = excludedQuestIds
        return quests.filter { $0.isPending(excludedIds: excl) }
    }

    var runnablePendingQuests: [DiscordQuestItem] {
        pendingQuests.filter { isQuestRunnable($0) }
    }

    var claimableQuests: [DiscordQuestItem] {
        visibleQuests.filter { $0.isClaimable }
    }

    var completedQuestsCount: Int {
        visibleQuests.filter { $0.isCompleted }.count
    }

    var activeRunList: [ActiveQuestProgressInfo] {
        activeRuns.values.sorted {
            if $0.username != $1.username { return $0.username < $1.username }
            return $0.questName < $1.questName
        }
    }

    var activeRunningCount: Int {
        activeRuns.count
    }

    func isQuestRunnable(_ quest: DiscordQuestItem) -> Bool {
        guard let taskType = quest.taskType, quest.isSupported else { return false }
        if taskType == .playOnDesktop && quest.effectiveAppId.isEmpty {
            return false
        }
        return true
    }

    func activeRunInfo(for questId: String) -> ActiveQuestProgressInfo? {
        if let tid = displayedTokenId {
            return activeRuns["\(tid.uuidString):\(questId)"]
        }
        return activeRuns.values.first { $0.questId == questId }
    }

    func isQuestRunning(_ questId: String) -> Bool {
        return isRunning && activeRunInfo(for: questId) != nil
    }

    func resolvePrimaryToken(from app: AppState) -> TokenInfo? {
        if let st = selectedToken,
           let fresh = app.tokens.first(where: { $0.id == st.id && $0.isValid }) {
            return fresh
        }
        if let active = app.activeToken, active.isValid {
            return active
        }
        if let sel = app.tokens.first(where: { app.selectedTokenIds.contains($0.id) && $0.isValid }) {
            return sel
        }
        return app.tokens.first(where: { $0.isValid })
    }

    func resolveTargetTokens(from app: AppState) -> [TokenInfo] {
        if multiTokenMode {
            let sel = app.tokens.filter { app.selectedTokenIds.contains($0.id) && $0.isValid }
            if !sel.isEmpty { return sel }
            return app.tokens.filter { $0.isValid }
        }
        if let one = resolvePrimaryToken(from: app) {
            return [one]
        }
        return []
    }

    func addLog(_ message: String, level: DiscordQuestLogEntry.Level = .info) {
        logs.insert(DiscordQuestLogEntry(timestamp: Date(), message: message, level: level), at: 0)
        if logs.count > 160 {
            logs.removeLast(logs.count - 160)
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    private func ensureAutoQuestPermitAlive() async -> Bool {
        if RemoteFeatureVault.shared.hasValidPermit(for: .autoQuest) { return true }
        if isRenewingPermit {
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if !isRenewingPermit { break }
            }
            if RemoteFeatureVault.shared.hasValidPermit(for: .autoQuest) { return true }
        }
        isRenewingPermit = true
        defer { isRenewingPermit = false }
        return await LicenseManager.shared.authorizeFeature(.autoQuest)
    }

    func refresh(app: AppState) async {
        guard LicenseManager.shared.isFeatureUnlocked(.autoQuest) else {
            lastError = "🔒 Chức năng Auto Quest chưa được mở khóa trên Key của bạn."
            return
        }
        guard let token = resolvePrimaryToken(from: app) else {
            lastError = "Chưa có Token Live nào. Hãy thêm & chọn Token ở tab Tokens."
            return
        }
        if selectedToken == nil || selectedToken?.id != token.id {
            selectedToken = token
        }

        isLoading = true
        lastError = nil
        defer { isLoading = false }

        let ok = await LicenseManager.shared.authorizeFeature(.autoQuest)
        guard ok else {
            lastError = LicenseManager.shared.lastFeatureLockMessage ?? "Xác thực quyền Auto Quest trên Cloudflare thất bại."
            return
        }

        let api = DiscordAutoQuestAPI(token: token.token)
        let defaultTarget = RemoteFeatureVault.shared.autoQuestConfig()?.default_target_sec ?? 900.0
        do {
            async let qFetch = api.fetchQuests(defaultTargetSec: defaultTarget)
            async let bFetch: Int? = try? await api.fetchOrbsBalance()
            let loadedQuests = try await qFetch
            let bal = await bFetch
            self.displayedTokenId = token.id
            self.quests = loadedQuests
            if let b = bal { self.orbsBalance = b }
            if !self.isRunning {
                self.activeAccountName = token.username
            }
            addLog("🔄 Đã tải \(visibleQuests.count) Quest cho \(token.username) (\(pendingQuests.count) đang chờ, \(claimableQuests.count) chờ nhận quà).", level: .info)
        } catch {
            let msg = error.localizedDescription
            lastError = msg
            addLog("❌ Lỗi tải danh sách Quest: \(msg)", level: .error)
        }
    }

    func claimSingleReward(questId: String, app: AppState) async {
        guard LicenseManager.shared.isFeatureUnlocked(.autoQuest),
              let token = resolvePrimaryToken(from: app) else { return }
        guard await ensureAutoQuestPermitAlive() else { return }

        let api = DiscordAutoQuestAPI(token: token.token)
        do {
            _ = try await api.claimReward(questId: questId)
            if let idx = quests.firstIndex(where: { $0.id == questId }) {
                quests[idx].claimedAt = Date()
                addLog("🎁 Đã nhận thưởng Quest \"\(quests[idx].questName)\" (\(quests[idx].rewardLabel))!", level: .success)
            }
            if let newBal = try? await api.fetchOrbsBalance() {
                if let oldBal = orbsBalance, newBal > oldBal {
                    orbsGainedSession += (newBal - oldBal)
                }
                orbsBalance = newBal
            }
        } catch {
            let msg = error.localizedDescription
            lastError = "Nhận quà thất bại: \(msg)"
            addLog("⚠️ Không thể tự claim Quest (Discord có thể yêu cầu xác nhận trong app Discord): \(msg)", level: .warning)
        }
    }

    func claimAllRewards(app: AppState) async {
        guard LicenseManager.shared.isFeatureUnlocked(.autoQuest),
              let token = resolvePrimaryToken(from: app) else { return }
        guard await ensureAutoQuestPermitAlive() else { return }
        let targets = claimableQuests
        guard !targets.isEmpty else {
            addLog("ℹ️ Không có Quest nào đang chờ nhận thưởng.", level: .info)
            return
        }

        let api = DiscordAutoQuestAPI(token: token.token)
        let beforeBal = (try? await api.fetchOrbsBalance()) ?? orbsBalance
        var okCount = 0
        for q in targets {
            do {
                _ = try await api.claimReward(questId: q.id)
                okCount += 1
                if let idx = quests.firstIndex(where: { $0.id == q.id }) {
                    quests[idx].claimedAt = Date()
                }
                addLog("🎁 Đã nhận quà: \(q.questName) (\(q.rewardLabel))", level: .success)
            } catch {
                addLog("⚠️ Chưa nhận được \(q.questName): \(error.localizedDescription)", level: .warning)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if let afterBal = try? await api.fetchOrbsBalance() {
            orbsBalance = afterBal
            if let b = beforeBal, afterBal > b {
                let gain = afterBal - b
                orbsGainedSession += gain
                addLog("🔮 Số dư Orbs hiện tại: \(afterBal) (+\(gain) Orbs)", level: .success)
            }
        }
        if okCount > 0 {
            claimedInSession += okCount
        }
    }

    func startAutoRun(app: AppState, singleQuestId: String? = nil) {
        guard LicenseManager.shared.isFeatureUnlocked(.autoQuest) else {
            lastError = "🔒 Chức năng Auto Quest chưa được mở khóa trên Key của bạn."
            return
        }
        let targetTokens = singleQuestId != nil
            ? (resolvePrimaryToken(from: app).map { [$0] } ?? [])
            : resolveTargetTokens(from: app)

        guard !targetTokens.isEmpty else {
            lastError = "Chưa có Token Live nào để chạy Auto Quest."
            return
        }

        guard MultiTaskCoordinator.shared.preflightStart(group: .autoQuest, displayLabel: "Auto Quest Orbs") else {
            return
        }

        stop()
        isRunning = true
        isCancelled = false
        lastError = nil
        completedInSession = 0
        claimedInSession = 0
        orbsGainedSession = 0
        activeRuns.removeAll()
        let primaryTok = resolvePrimaryToken(from: app) ?? targetTokens.first
        displayedTokenId = primaryTok?.id
        activeQuestTitle = singleQuestId != nil ? "Đang khởi động Quest..." : "Đang khởi động chạy song song..."
        activeAccountName = targetTokens.count > 1 ? "\(targetTokens.count) tài khoản" : (primaryTok?.username ?? "")
        activeProgressText = "Đang xác thực Cloudflare..."

        MultiTaskCoordinator.shared.registerActive(
            .autoQuest,
            label: "Auto Quest Orbs",
            requiredScopes: [.autoQuest],
            stopHandler: { [weak self] in self?.stop() }
        )
        BackgroundManager.shared.start(tag: "autoQuest")
        NowPlayingHelper.shared.registerSession(
            NowPlayingSessionState(
                feature: .autoQuest,
                title: "Auto Quest • \(activeAccountName)",
                detail: "Đang tải nhiệm vụ Discord...",
                controlsHint: "⏸ Dừng Auto Quest • Chạy nền 24/7",
                isPaused: false,
                elapsedTime: 0,
                duration: 0,
                isLiveStream: true,
                onPause: { [weak self] in self?.stop() },
                onStop: { [weak self] in self?.stop() }
            ),
            focus: true
        )

        let displayId = displayedTokenId
        runTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer {
                self.isRunning = false
                self.activeRuns.removeAll()
                self.activeQuestTitle = ""
                self.activeProgressText = ""
                BackgroundManager.shared.stop(tag: "autoQuest")
                NowPlayingHelper.shared.endSession(.autoQuest)
                MultiTaskCoordinator.shared.unregisterActive(.autoQuest)
            }

            let parallelOK = await MultiTaskCoordinator.shared.verifyParallelPermissionOnServer(
                group: .autoQuest,
                displayLabel: "Auto Quest Orbs"
            )
            guard parallelOK else {
                self.addLog("⛔ Cloudflare từ chối chạy song song cho Auto Quest.", level: .warning)
                return
            }

            let authOK = await LicenseManager.shared.authorizeFeature(.autoQuest)
            guard authOK else {
                let err = LicenseManager.shared.lastFeatureLockMessage ?? "Xác thực quyền Auto Quest trên Cloudflare thất bại."
                self.lastError = err
                self.addLog("❌ \(err)", level: .error)
                return
            }

            self.addLog("🚀 Bắt đầu chạy SONG SONG Auto Quest cho \(targetTokens.count) tài khoản...", level: .info)

            if targetTokens.count == 1, let singleTok = targetTokens.first {
                await self.processAccount(
                    token: singleTok,
                    singleQuestId: singleQuestId,
                    accountIndex: 1,
                    totalAccounts: 1,
                    syncToMainList: true
                )
            } else {
                // Chạy song song tối đa 6 tài khoản cùng lúc; trong mỗi tài khoản chạy song song toàn bộ Quest hợp lệ
                let maxConcurrentAccounts = 6
                await withTaskGroup(of: Void.self) { group in
                    var nextIndex = 0
                    let initialBatch = min(maxConcurrentAccounts, targetTokens.count)
                    while nextIndex < initialBatch {
                        let idx = nextIndex
                        let tok = targetTokens[idx]
                        let isDisplay = (tok.id == displayId)
                        nextIndex += 1
                        group.addTask { @MainActor [weak self] in
                            guard let self = self else { return }
                            if idx > 0 {
                                try? await Task.sleep(nanoseconds: UInt64(idx) * 350_000_000)
                            }
                            if self.isCancelled || Task.isCancelled { return }
                            await self.processAccount(
                                token: tok,
                                singleQuestId: singleQuestId,
                                accountIndex: idx + 1,
                                totalAccounts: targetTokens.count,
                                syncToMainList: isDisplay
                            )
                        }
                    }

                    while await group.next() != nil {
                        if self.isCancelled || Task.isCancelled { break }
                        if nextIndex < targetTokens.count {
                            let idx = nextIndex
                            let tok = targetTokens[idx]
                            let isDisplay = (tok.id == displayId)
                            nextIndex += 1
                            group.addTask { @MainActor [weak self] in
                                guard let self = self else { return }
                                if self.isCancelled || Task.isCancelled { return }
                                await self.processAccount(
                                    token: tok,
                                    singleQuestId: singleQuestId,
                                    accountIndex: idx + 1,
                                    totalAccounts: targetTokens.count,
                                    syncToMainList: isDisplay
                                )
                            }
                        }
                    }
                }
            }

            if self.isCancelled {
                self.addLog("⏹️ Đã dừng Auto Quest theo yêu cầu.", level: .warning)
            } else {
                self.addLog("✨ Hoàn tất phiên Auto Quest! Xong: \(self.completedInSession) Quest • Nhận: \(self.claimedInSession) quà • +\(self.orbsGainedSession) Orbs.", level: .success)
            }
        }
    }

    private func processAccount(
        token: TokenInfo,
        singleQuestId: String?,
        accountIndex: Int,
        totalAccounts: Int,
        syncToMainList: Bool
    ) async {
        let api = DiscordAutoQuestAPI(token: token.token)
        let cfg = RemoteFeatureVault.shared.autoQuestConfig()
        let defaultTarget = cfg?.default_target_sec ?? 900.0
        let excl = excludedQuestIds

        guard await ensureAutoQuestPermitAlive() else {
            addLog("❌ Hết hạn phiên xác thực Auto Quest.", level: .error)
            return
        }

        let startBalance = try? await api.fetchOrbsBalance()
        if let sb = startBalance, syncToMainList {
            orbsBalance = sb
        }

        let fetched: [DiscordQuestItem]
        do {
            fetched = try await api.fetchQuests(defaultTargetSec: defaultTarget)
        } catch {
            addLog("❌ [\(token.username)] Lỗi tải danh sách Quest: \(error.localizedDescription)", level: .error)
            if syncToMainList { lastError = error.localizedDescription }
            return
        }

        if syncToMainList {
            quests = fetched
        }
        let accountVisibleCount = fetched.filter { !excl.contains($0.id) }.count
        addLog("📋 [\(token.username)] (\(accountIndex)/\(totalAccounts)): \(accountVisibleCount) Quest • Orbs: \(startBalance.map(String.init) ?? "—")", level: .info)

        // Nhận trước các quà đã hoàn thành từ trước
        if singleQuestId == nil {
            let preClaimable = fetched.filter { !excl.contains($0.id) && $0.isClaimable }
            for cq in preClaimable {
                if isCancelled || Task.isCancelled { break }
                if (try? await api.claimReward(questId: cq.id)) != nil {
                    claimedInSession += 1
                    if syncToMainList { markQuestClaimed(cq.id) }
                    addLog("🎁 [\(token.username)] Đã nhận sẵn quà: \(cq.questName) (\(cq.rewardLabel))", level: .success)
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }

        let queue: [DiscordQuestItem]
        if let sid = singleQuestId {
            queue = fetched.filter { $0.id == sid }
        } else {
            queue = fetched.filter { $0.isPending(excludedIds: excl) }
        }

        var runnable: [DiscordQuestItem] = []
        for item in queue {
            guard let taskType = item.taskType else {
                addLog("⏭️ [\(token.username)] Bỏ qua \"\(item.questName)\": không xác định được loại nhiệm vụ.", level: .warning)
                continue
            }
            guard item.isSupported else {
                addLog("⏭️ [\(token.username)] Bỏ qua \"\(item.questName)\" (\(taskType.displayName)): cần thiết bị/stream thực tế.", level: .warning)
                continue
            }
            if taskType == .playOnDesktop && item.effectiveAppId.isEmpty {
                addLog("⏭️ [\(token.username)] Bỏ qua \"\(item.questName)\": thiếu Application ID từ Discord.", level: .warning)
                continue
            }
            runnable.append(item)
        }

        if runnable.isEmpty {
            addLog("✅ [\(token.username)] Không có Quest nào đang chờ có thể tự làm.", level: .info)
        } else if runnable.count == 1, let onlyQuest = runnable.first {
            addLog("⚡ [\(token.username)] Bắt đầu chạy 1 Quest: \"\(onlyQuest.questName)\"...", level: .info)
            await executeSingleQuest(onlyQuest, api: api, tokenId: token.id, username: token.username, syncToMainList: syncToMainList)
        } else {
            addLog("⚡ [\(token.username)] Khởi chạy SONG SONG \(runnable.count) Quest cùng 1 lúc!", level: .info)
            await withTaskGroup(of: Void.self) { group in
                for (qIdx, item) in runnable.enumerated() {
                    group.addTask { @MainActor [weak self] in
                        guard let self = self else { return }
                        // Giãn khởi động 350ms giữa các Quest cùng tài khoản để tránh burst 429 lúc mở đầu
                        if qIdx > 0 {
                            try? await Task.sleep(nanoseconds: UInt64(qIdx) * 350_000_000)
                        }
                        if self.isCancelled || Task.isCancelled { return }
                        await self.executeSingleQuest(
                            item,
                            api: api,
                            tokenId: token.id,
                            username: token.username,
                            syncToMainList: syncToMainList
                        )
                    }
                }
            }
        }

        if !isCancelled, let endBalance = try? await api.fetchOrbsBalance() {
            if syncToMainList { orbsBalance = endBalance }
            if let sb = startBalance, endBalance > sb {
                let gained = endBalance - sb
                orbsGainedSession += gained
                addLog("🔮 [\(token.username)] Orbs mới: \(endBalance) (+\(gained) Orbs)", level: .success)
            }
        }
    }

    private func executeSingleQuest(
        _ initialQuest: DiscordQuestItem,
        api: DiscordAutoQuestAPI,
        tokenId: UUID,
        username: String,
        syncToMainList: Bool
    ) async {
        var quest = initialQuest
        guard let taskType = quest.taskType, quest.isSupported else { return }
        if taskType == .playOnDesktop && quest.effectiveAppId.isEmpty { return }

        let runKey = "\(tokenId.uuidString):\(quest.id)"
        activeRuns[runKey] = ActiveQuestProgressInfo(
            key: runKey,
            tokenId: tokenId,
            username: username,
            questId: quest.id,
            questName: quest.questName,
            taskLabel: taskType.displayName,
            progressText: "Đang chuẩn bị...",
            progressFraction: quest.progressFraction
        )
        refreshAggregateStatus(forceNowPlaying: true)
        if syncToMainList { updateQuestInList(quest) }

        defer {
            activeRuns.removeValue(forKey: runKey)
            refreshAggregateStatus(forceNowPlaying: true)
        }

        let cfg = RemoteFeatureVault.shared.autoQuestConfig()
        let enrollLocation = cfg?.enroll_location ?? 11

        // 1. Tự động nhận nhiệm vụ (Enroll) nếu chưa nhận
        if !quest.isEnrolled {
            guard await ensureAutoQuestPermitAlive() else { return }
            updateRunProgress(key: runKey, text: "Đang nhận Quest...", fraction: quest.progressFraction, forceNowPlaying: true)
            do {
                let resp = try await api.enrollQuest(questId: quest.id, location: enrollLocation)
                let statusObj = (resp["user_status"] as? [String: Any]) ?? resp
                quest.applyUserStatus(statusObj)
                if quest.enrolledAt == nil { quest.enrolledAt = Date() }
                if syncToMainList { updateQuestInList(quest) }
                addLog("📌 [\(username)] Đã nhận Quest: \(quest.questName) (\(taskType.displayName))", level: .info)
            } catch {
                addLog("❌ [\(username)] Nhận Quest \"\(quest.questName)\" thất bại: \(error.localizedDescription)", level: .error)
                return
            }
        }

        // 2. Chạy tiến trình theo đúng loại nhiệm vụ (khớp 100% logic Auto-Quest-Discord.exe)
        switch taskType {
        case .watchVideo, .watchVideoOnMobile:
            await runWatchVideoQuest(&quest, api: api, runKey: runKey, username: username, syncToMainList: syncToMainList)

        case .playOnDesktop:
            await runHeartbeatQuest(&quest, api: api, runKey: runKey, username: username, appId: quest.effectiveAppId, streamKey: nil, syncToMainList: syncToMainList)

        case .playActivity:
            await runHeartbeatQuest(&quest, api: api, runKey: runKey, username: username, appId: nil, streamKey: "call:0:1", syncToMainList: syncToMainList)

        case .streamOnDesktop, .playOnPlayStation, .playOnXbox:
            return
        }

        if isCancelled || Task.isCancelled { return }

        // 3. Tự động nhận thưởng khi hoàn tất
        if quest.isCompleted {
            completedInSession += 1
            updateRunProgress(key: runKey, text: "Hoàn tất! Đang nhận thưởng...", fraction: 1.0, forceNowPlaying: true)
            addLog("✅ [\(username)] Hoàn tất \"\(quest.questName)\"! Đang nhận thưởng (\(quest.rewardLabel))...", level: .success)
            guard await ensureAutoQuestPermitAlive() else { return }
            do {
                _ = try await api.claimReward(questId: quest.id)
                quest.claimedAt = Date()
                claimedInSession += 1
                if syncToMainList { updateQuestInList(quest) }
                addLog("🎁 [\(username)] Đã nhận thành công: \(quest.rewardLabel)!", level: .success)
            } catch {
                addLog("⚠️ [\(username)] Đã xong Quest nhưng chưa tự claim được (\(error.localizedDescription)) — bạn có thể bấm Nhận Quà trong Discord hoặc thử lại.", level: .warning)
            }
        }
    }

    private func runWatchVideoQuest(
        _ quest: inout DiscordQuestItem,
        api: DiscordAutoQuestAPI,
        runKey: String,
        username: String,
        syncToMainList: Bool
    ) async {
        let cfg = RemoteFeatureVault.shared.autoQuestConfig()
        let stepSec = max(1.0, cfg?.video_step_sec ?? 7.0)
        let thresholdSec = max(1.0, cfg?.video_threshold_sec ?? 7.0)
        let maxFutureSec = max(1.0, cfg?.video_max_future_sec ?? 10.0)
        let pollNs = UInt64(max(500, cfg?.video_poll_ms ?? 1000)) * 1_000_000

        let enrolledDate = quest.enrolledAt ?? Date()
        var currentProgress = quest.progressSeconds
        let target = quest.targetSeconds

        addLog("🎬 [\(username)] Đang chạy Video Quest \"\(quest.questName)\" (\(Int(currentProgress))/\(Int(target))s)...", level: .info)

        while !isCancelled && !Task.isCancelled && quest.completedAt == nil {
            BackgroundManager.shared.ensureRunning()
            guard await ensureAutoQuestPermitAlive() else { return }

            let elapsedSinceEnroll = floor(Date().timeIntervalSince(enrolledDate))
            let maxAllowed = elapsedSinceEnroll + maxFutureSec
            let diff = maxAllowed - currentProgress
            let nextTs = currentProgress + stepSec

            if diff >= thresholdSec {
                let sendTs = min(target, nextTs + Double.random(in: 0.0..<0.99))
                do {
                    let resp = try await api.sendVideoProgress(questId: quest.id, timestamp: sendTs)
                    let statusObj = (resp["user_status"] as? [String: Any]) ?? resp
                    quest.applyUserStatus(statusObj)
                    currentProgress = max(quest.progressSeconds, min(target, nextTs))
                    quest.progressSeconds = currentProgress
                    if syncToMainList { updateQuestInList(quest) }
                    let pct = Int((quest.progressFraction * 100.0).rounded())
                    updateRunProgress(
                        key: runKey,
                        text: "Xem Video • \(Int(currentProgress))/\(Int(target))s (\(pct)%)",
                        fraction: quest.progressFraction
                    )
                    if nextTs >= target || quest.completedAt != nil { break }
                } catch {
                    addLog("⚠️ [\(username)] Lỗi gửi video-progress (\(quest.questName)): \(error.localizedDescription)", level: .warning)
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    continue
                }
            } else {
                let pct = Int((quest.progressFraction * 100.0).rounded())
                updateRunProgress(
                    key: runKey,
                    text: "Xem Video • \(Int(currentProgress))/\(Int(target))s (\(pct)%)",
                    fraction: quest.progressFraction
                )
            }

            do { try await Task.sleep(nanoseconds: pollNs) } catch { return }
        }

        if !isCancelled && !Task.isCancelled && quest.completedAt == nil {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !isCancelled && !Task.isCancelled else { return }
            guard await ensureAutoQuestPermitAlive() else { return }
            if let resp = try? await api.sendVideoProgress(questId: quest.id, timestamp: target) {
                let statusObj = (resp["user_status"] as? [String: Any]) ?? resp
                quest.applyUserStatus(statusObj)
                quest.progressSeconds = target
                if syncToMainList { updateQuestInList(quest) }
                updateRunProgress(key: runKey, text: "Xem Video • \(Int(target))/\(Int(target))s (100%)", fraction: 1.0)
            }
        }
    }

    private func runHeartbeatQuest(
        _ quest: inout DiscordQuestItem,
        api: DiscordAutoQuestAPI,
        runKey: String,
        username: String,
        appId: String?,
        streamKey: String?,
        syncToMainList: Bool
    ) async {
        let cfg = RemoteFeatureVault.shared.autoQuestConfig()
        let intervalMs = min(120_000, max(15_000, cfg?.heartbeat_interval_ms ?? 60_000))
        let intervalSec = max(15, intervalMs / 1000)
        let modeName = (appId != nil) ? "Chơi Game PC" : "Chơi Activity"

        addLog("🖥️ [\(username)] Đang chạy \(modeName) \"\(quest.questName)\" (\(Int(quest.progressSeconds))/\(Int(quest.targetSeconds))s, nhịp \(intervalSec)s)...", level: .info)

        var consecutiveErr = 0
        while !isCancelled && !Task.isCancelled && !quest.isCompleted {
            BackgroundManager.shared.ensureRunning()
            guard await ensureAutoQuestPermitAlive() else { return }

            do {
                let resp = try await api.sendHeartbeat(
                    questId: quest.id,
                    applicationId: appId,
                    streamKey: streamKey,
                    terminal: false
                )
                consecutiveErr = 0
                let statusObj = (resp["user_status"] as? [String: Any]) ?? resp
                quest.applyUserStatus(statusObj)
                if syncToMainList { updateQuestInList(quest) }

                let pct = Int((quest.progressFraction * 100.0).rounded())
                updateRunProgress(
                    key: runKey,
                    text: "\(modeName) • \(Self.formatDuration(quest.effectiveProgress))/\(Self.formatDuration(quest.targetSeconds)) (\(pct)%)",
                    fraction: quest.progressFraction,
                    forceNowPlaying: true
                )
            } catch {
                consecutiveErr += 1
                addLog("⚠️ [\(username)] Lỗi heartbeat \"\(quest.questName)\" (\(consecutiveErr)): \(error.localizedDescription)", level: .warning)
                if consecutiveErr >= 5 {
                    addLog("❌ [\(username)] Dừng Quest \"\(quest.questName)\" sau 5 lần lỗi liên tiếp.", level: .error)
                    return
                }
            }

            if quest.isCompleted { break }

            // Đếm ngược mỗi 1 giây để nút Dừng phản hồi tức thì & cập nhật UI mượt
            for remainingTick in stride(from: intervalSec, through: 1, by: -1) {
                if isCancelled || Task.isCancelled { break }
                let pct = Int((quest.progressFraction * 100.0).rounded())
                updateRunProgress(
                    key: runKey,
                    text: "\(modeName) • \(Self.formatDuration(quest.effectiveProgress))/\(Self.formatDuration(quest.targetSeconds)) (\(pct)%) • Nhịp sau \(remainingTick)s",
                    fraction: quest.progressFraction
                )
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }

        if !isCancelled && !Task.isCancelled {
            guard await ensureAutoQuestPermitAlive() else { return }
            if let resp = try? await api.sendHeartbeat(
                questId: quest.id,
                applicationId: appId,
                streamKey: streamKey,
                terminal: true
            ) {
                let statusObj = (resp["user_status"] as? [String: Any]) ?? resp
                quest.applyUserStatus(statusObj)
                if syncToMainList { updateQuestInList(quest) }
                updateRunProgress(key: runKey, text: "\(modeName) • Hoàn tất (100%)", fraction: 1.0, forceNowPlaying: true)
            }
        }
    }

    private func updateRunProgress(key: String, text: String, fraction: Double, forceNowPlaying: Bool = false) {
        if var info = activeRuns[key] {
            info.progressText = text
            info.progressFraction = min(1.0, max(0.0, fraction))
            activeRuns[key] = info
        }
        refreshAggregateStatus(forceNowPlaying: forceNowPlaying)
    }

    private func refreshAggregateStatus(forceNowPlaying: Bool = false) {
        let runs = activeRunList
        if runs.isEmpty {
            if isRunning {
                activeQuestTitle = "Đang đồng bộ nhiệm vụ..."
                activeProgressText = completedInSession > 0 ? "Đã xong \(completedInSession) Quest" : "Đang kiểm tra Quest..."
            }
        } else if runs.count == 1, let only = runs.first {
            activeQuestTitle = only.questName
            activeAccountName = only.username
            activeProgressText = only.progressText
        } else {
            let avgFrac = runs.reduce(0.0) { $0 + $1.progressFraction } / Double(runs.count)
            let avgPct = Int((avgFrac * 100.0).rounded())
            let uniqueUsers = Set(runs.map { $0.username }).count
            activeQuestTitle = "Song song \(runs.count) Quest cùng lúc"
            activeAccountName = uniqueUsers > 1 ? "\(uniqueUsers) tài khoản" : (runs.first?.username ?? activeAccountName)
            activeProgressText = "Đang chạy \(runs.count) Quest • TB \(avgPct)% • Xong \(completedInSession)"
        }
        updateNowPlaying(force: forceNowPlaying)
    }

    private func updateQuestInList(_ updated: DiscordQuestItem) {
        if let idx = quests.firstIndex(where: { $0.id == updated.id }) {
            quests[idx] = updated
        }
    }

    private func markQuestClaimed(_ id: String) {
        if let idx = quests.firstIndex(where: { $0.id == id }) {
            quests[idx].claimedAt = Date()
        }
    }

    private func updateNowPlaying(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastNPUpdate) >= 1.5 else { return }
        lastNPUpdate = now
        NowPlayingHelper.shared.updateSession(
            .autoQuest,
            title: "Auto Quest • \(activeQuestTitle)",
            detail: "\(activeAccountName) • \(activeProgressText)",
            isPaused: false
        )
    }

    func stop() {
        isCancelled = true
        runTask?.cancel()
        runTask = nil
        isRunning = false
        activeRuns.removeAll()
        activeQuestTitle = ""
        activeProgressText = ""
        BackgroundManager.shared.stop(tag: "autoQuest")
        NowPlayingHelper.shared.endSession(.autoQuest)
        MultiTaskCoordinator.shared.unregisterActive(.autoQuest)
    }

    static func formatDuration(_ sec: Double) -> String {
        let total = max(0, Int(sec.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}

// ==============================================================================
// MARK: - DISCORD AUTO QUEST VIEW (QUESTFLOW CONTROL STUDIO FOR iOS)
// ==============================================================================

struct DiscordAutoQuestView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var manager = DiscordAutoQuestManager.shared
    @ObservedObject private var license = LicenseManager.shared
    @State private var filter: QuestFilter = .all
    @State private var copiedLog = false

    enum QuestFilter: String, CaseIterable {
        case all = "Tất cả"
        case pending = "Đang chờ"
        case claimable = "Chờ nhận"
        case done = "Hoàn tất"
    }

    private let accent = Color(red: 0.54, green: 0.28, blue: 0.96)

    private var liveTokens: [TokenInfo] {
        app.tokens.filter { $0.isValid }
    }

    private var selectedLiveCount: Int {
        let sel = app.tokens.filter { app.selectedTokenIds.contains($0.id) && $0.isValid }
        return sel.isEmpty ? liveTokens.count : sel.count
    }

    private var filteredQuests: [DiscordQuestItem] {
        let all = manager.visibleQuests
        switch filter {
        case .all: return all
        case .pending: return manager.pendingQuests
        case .claimable: return manager.claimableQuests
        case .done: return all.filter { $0.isCompleted }
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                if !license.isFeatureUnlocked(.autoQuest) {
                    FeatureLockedOverlayView(
                        featureTitle: "Auto Quest Discord (Orbs)",
                        icon: "gift.fill",
                        color: .purple
                    )
                } else if liveTokens.isEmpty {
                    EmptyStateView(
                        title: "Chưa có Token Live",
                        systemImage: "person.crop.circle.badge.exclamationmark",
                        description: "Vào tab Tokens để thêm và chọn ít nhất 1 Token Live trước khi tải & chạy Discord Quest."
                    )
                } else {
                    tokenModeCard
                    statsGridCard
                    controlBarCard
                    if manager.isRunning {
                        activeRunnerBanner
                    }
                    questQueueCard
                    if !manager.logs.isEmpty {
                        activityLogCard
                    }
                }

                if let err = manager.lastError, !err.isEmpty {
                    Text(err)
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 110)
        }
        .refreshable {
            await manager.refresh(app: app)
        }
        .task {
            if license.isFeatureUnlocked(.autoQuest) && !liveTokens.isEmpty && manager.quests.isEmpty && !manager.isLoading {
                await manager.refresh(app: app)
            }
        }
    }

    private var tokenModeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("TÀI KHOẢN CHẠY QUEST")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(manager.multiTokenMode ? "CẢ DÀN (\(selectedLiveCount))" : "1 TOKEN")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundColor(.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.purple.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 8) {
                modeChip(title: "1 Tài khoản", icon: "person.fill", active: !manager.multiTokenMode) {
                    manager.multiTokenMode = false
                }
                modeChip(title: "Cả Dàn (\(selectedLiveCount) token)", icon: "person.3.fill", active: manager.multiTokenMode) {
                    manager.multiTokenMode = true
                }
            }

            if !manager.multiTokenMode {
                let current = manager.resolvePrimaryToken(from: app)
                Menu {
                    ForEach(liveTokens) { tok in
                        Button {
                            manager.selectedToken = tok
                            Task { await manager.refresh(app: app) }
                        } label: {
                            HStack {
                                Text(tok.username)
                                if current?.id == tok.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.purple)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(current?.username ?? "Chọn tài khoản")
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("Bấm để đổi tài khoản & tải lại danh sách Quest")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .studioCard()
    }

    private func modeChip(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { action() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.caption.bold())
                Text(title).font(.caption.bold()).lineLimit(1)
            }
            .foregroundColor(active ? .white : .primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                active
                    ? AnyShapeStyle(StudioPalette.autoQuestGradient)
                    : AnyShapeStyle(Color(UIColor.tertiarySystemGroupedBackground)),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var statsGridCard: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            questStatTile(
                icon: "sparkles",
                label: "SỐ DƯ ORBS",
                value: manager.orbsBalance.map { "\($0)" } ?? "—",
                sub: manager.orbsGainedSession > 0 ? "+\(manager.orbsGainedSession) phiên này" : "Hiện tại",
                color: .purple
            )
            questStatTile(
                icon: "checkmark.seal.fill",
                label: "ĐÃ HOÀN TẤT",
                value: "\(manager.completedQuestsCount)",
                sub: "\(manager.claimableQuests.count) chờ nhận quà",
                color: .blue
            )
            questStatTile(
                icon: "clock.fill",
                label: "ĐANG CHỜ",
                value: "\(manager.pendingQuests.count)",
                sub: "Cần xử lý",
                color: .orange
            )
            questStatTile(
                icon: "square.stack.3d.up.fill",
                label: "TỔNG QUEST",
                value: "\(manager.visibleQuests.count)",
                sub: "Đã tải từ Discord",
                color: .mint
            )
        }
    }

    private func questStatTile(icon: String, label: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.bold())
                    .foregroundColor(color)
                    .frame(width: 24, height: 24)
                    .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 22, weight: .black, design: .rounded))
                .foregroundStyle(.primary)
                .monospacedDigit()
            Text(sub)
                .font(.caption2)
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard(cornerRadius: 16, padding: 12)
    }

    private var controlBarCard: some View {
        VStack(spacing: 10) {
            if manager.isRunning {
                Button(role: .destructive) {
                    manager.stop()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "stop.fill")
                        Text("DỪNG AUTO QUEST")
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
            } else {
                Button {
                    manager.startAutoRun(app: app, singleQuestId: nil)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                        Text(
                            manager.multiTokenMode
                                ? "CHẠY SONG SONG CẢ DÀN (\(selectedLiveCount) token)"
                                : (manager.runnablePendingQuests.count > 0
                                    ? "CHẠY TẤT CẢ CÙNG LÚC (\(manager.runnablePendingQuests.count) Quest)"
                                    : "CHẠY TẤT CẢ QUEST CÙNG LÚC")
                        )
                            .font(.system(size: 14.5, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(StudioPalette.autoQuestGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .shadow(color: accent.opacity(0.32), radius: 10, y: 4)
                }
                .disabled(manager.isLoading)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await manager.refresh(app: app) }
                } label: {
                    HStack(spacing: 6) {
                        if manager.isLoading {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Làm mới")
                            .font(.caption.bold())
                    }
                    .foregroundColor(.purple)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(manager.isLoading)

                Button {
                    Task { await manager.claimAllRewards(app: app) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gift.fill")
                        Text("Nhận Quà (\(manager.claimableQuests.count))")
                            .font(.caption.bold())
                    }
                    .foregroundColor(manager.claimableQuests.isEmpty ? .secondary : .orange)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background((manager.claimableQuests.isEmpty ? Color.gray : Color.orange).opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(manager.claimableQuests.isEmpty || manager.isRunning)
            }

            Text("Tự động nhận & chạy SONG SONG toàn bộ nhiệm vụ hỗ trợ cùng 1 lúc (Xem Video PC/Mobile, Chơi Game PC 60s/nhịp, Activity) — chạy nền 24/7 kể cả khi tắt màn hình.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .studioCard()
    }

    private var activeRunnerBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.85).tint(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text(manager.activeQuestTitle.isEmpty ? "Đang xử lý Quest..." : manager.activeQuestTitle)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text("\(manager.activeAccountName) • \(manager.activeProgressText)")
                        .font(.caption)
                        .foregroundStyle(.purple)
                        .lineLimit(2)
                }
                Spacer()
                if manager.activeRunningCount > 1 {
                    Text("\(manager.activeRunningCount) LUỒNG")
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StudioPalette.autoQuestGradient, in: Capsule())
                }
            }

            if !manager.activeRunList.isEmpty {
                VStack(spacing: 7) {
                    ForEach(manager.activeRunList.prefix(10)) { run in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(run.questName)
                                    .font(.caption.bold())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if manager.multiTokenMode {
                                    Text("[\(run.username)]")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text("\(Int((run.progressFraction * 100.0).rounded()))%")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.purple)
                            }
                            Text(run.progressText)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.08))
                                        .frame(height: 4)
                                    Capsule()
                                        .fill(StudioPalette.autoQuestGradient)
                                        .frame(width: max(0, geo.size.width * CGFloat(run.progressFraction)), height: 4)
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(8)
                        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if manager.activeRunList.count > 10 {
                        Text("+ \(manager.activeRunList.count - 10) Quest khác đang chạy song song...")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
        .studioCard()
    }

    private var questQueueCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("DANH SÁCH QUEST")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(filteredQuests.count) mục")
                    .font(.caption2.bold())
                    .foregroundStyle(.purple)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(QuestFilter.allCases, id: \.self) { f in
                        let active = (filter == f)
                        Button {
                            filter = f
                        } label: {
                            Text(f.rawValue)
                                .font(.caption2.bold())
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(active ? Color.purple : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                .foregroundColor(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if filteredQuests.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(manager.isLoading ? "Đang tải danh sách Quest..." : "Không có Quest nào trong mục này.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredQuests) { q in
                        questRow(q)
                    }
                }
            }
        }
        .studioCard()
    }

    private func questRow(_ q: DiscordQuestItem) -> some View {
        let runInfo = manager.activeRunInfo(for: q.id)
        let isThisRunning = manager.isRunning && runInfo != nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isThisRunning ? StudioPalette.autoQuestGradient : LinearGradient(colors: [Color.purple.opacity(0.22), Color.orange.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 36, height: 36)
                    Image(systemName: q.taskType?.symbolName ?? "gift.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(isThisRunning ? .white : .purple)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(q.questName)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        if let t = q.taskType {
                            Text(t.displayName)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(q.isSupported ? .purple : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((q.isSupported ? Color.purple : Color.gray).opacity(0.14), in: Capsule())
                        }
                        Text("🎁 \(q.rewardLabel)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.orange)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)
                questStatusAction(q, isThisRunning: isThisRunning)
            }

            VStack(spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 6)
                        Capsule()
                            .fill(q.isCompleted ? AnyShapeStyle(Color.green) : AnyShapeStyle(StudioPalette.autoQuestGradient))
                            .frame(width: max(0, geo.size.width * CGFloat(q.progressFraction)), height: 6)
                    }
                }
                .frame(height: 6)

                HStack {
                    Text("\(DiscordAutoQuestManager.formatDuration(q.effectiveProgress)) / \(DiscordAutoQuestManager.formatDuration(q.targetSeconds))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((q.progressFraction * 100.0).rounded()))%")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(q.isCompleted ? .green : .purple)
                }

                if let live = runInfo, isThisRunning {
                    Text(live.progressText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.purple)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(11)
        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isThisRunning ? Color.purple.opacity(0.55) : Color.clear, lineWidth: 1.2)
        )
    }

    @ViewBuilder
    private func questStatusAction(_ q: DiscordQuestItem, isThisRunning: Bool) -> some View {
        if q.isClaimed {
            Text("★ Đã nhận")
                .font(.system(size: 10, weight: .heavy))
                .foregroundColor(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.15), in: Capsule())
        } else if q.isClaimable {
            Button {
                Task { await manager.claimSingleReward(questId: q.id, app: app) }
            } label: {
                Text("Nhận quà")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.orange, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(manager.isRunning)
        } else if isThisRunning {
            Text("ĐANG CHẠY")
                .font(.system(size: 10, weight: .heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(StudioPalette.autoQuestGradient, in: Capsule())
        } else if q.isExpired {
            Text("Hết hạn")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.15), in: Capsule())
        } else if q.isSupported {
            Button {
                manager.startAutoRun(app: app, singleQuestId: q.id)
            } label: {
                Label("Chạy", systemImage: "play.fill")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(StudioPalette.autoQuestGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(manager.isRunning)
        } else {
            Text("Cần PC/Stream")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.15), in: Capsule())
        }
    }

    private var activityLogCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NHẬT KÝ HOẠT ĐỘNG")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    let all = manager.logs.map { "[\($0.timeString)] \($0.message)" }.joined(separator: "\n")
                    UIPasteboard.general.string = all
                    copiedLog = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedLog = false }
                } label: {
                    Text(copiedLog ? "Đã copy" : "Copy")
                        .font(.caption2.bold())
                        .foregroundColor(.purple)
                }
                Button {
                    manager.clearLogs()
                } label: {
                    Text("Xóa")
                        .font(.caption2.bold())
                        .foregroundColor(.red)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(manager.logs.prefix(35)) { entry in
                    HStack(alignment: .top, spacing: 6) {
                        Text(entry.timeString)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(entry.message)
                            .font(.system(size: 11))
                            .foregroundStyle(logColor(entry.level))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .studioCard()
    }

    private func logColor(_ level: DiscordQuestLogEntry.Level) -> Color {
        switch level {
        case .info: return .primary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
