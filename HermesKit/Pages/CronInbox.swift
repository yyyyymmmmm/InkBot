// [v0.23.6] Cron Inbox (`inbox.list` / `inbox.read`): scheduled job runs filed by `deliver=inbox`.
// Mirrors upstream `apps/desktop/src/store/inbox.ts`:
// - Hidden until the backend answers `inbox.list` (older gateways returning `-32601` stay unsupported with no error).
// - Optimistic mark-read/unread stays pinned across stale list pages and rolls back cleanly if `inbox.read` fails.
// - Still-running items (`running == true`) open view-only until finished, then unlock in place for continuation.

import Foundation
import Observation

nonisolated struct CronInboxItem: Identifiable, Hashable, Sendable, Codable {
    var sessionId: String
    var jobId: String
    var jobName: String
    var deliveredAt: Double
    var preview: String
    var unread: Bool
    var running: Bool
    /// Owning bot profile that answered `inbox.list` (empty/default when single-profile).
    var profile: String

    var id: String { sessionId }

    var deliveredDate: Date { Date(timeIntervalSince1970: deliveredAt) }

    init(sessionId: String, jobId: String, jobName: String, deliveredAt: Double, preview: String,
         unread: Bool, running: Bool, profile: String = "default") {
        self.sessionId = sessionId
        self.jobId = jobId
        self.jobName = jobName
        self.deliveredAt = deliveredAt
        self.preview = preview
        self.unread = unread
        self.running = running
        self.profile = profile
    }

    init?(json: JSONValue, profile: String = "default") {
        guard let sessionId = json["session_id"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sessionId.isEmpty else { return nil }
        self.sessionId = sessionId
        self.jobId = json["job_id"]?.string ?? ""
        let rawName = json["job_name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.jobName = rawName.isEmpty ? (jobId.isEmpty ? String(localized: "Scheduled Run") : jobId) : rawName
        self.deliveredAt = json["delivered_at"]?.double ?? 0
        // A real scheduled run can have a stale internal preview. Keep the run and its read state.
        self.preview = MessagePresentation.preview(json["preview"]?.string ?? "", role: "assistant",
                                                   kind: json["preview_kind"]?.string, metadata: json) ?? ""
        self.unread = json["unread"]?.bool ?? false
        self.running = json["running"]?.bool ?? false
        let cleanProfile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        self.profile = cleanProfile.isEmpty || cleanProfile == "all" ? "default" : cleanProfile
    }
}

nonisolated struct CronInboxPage: Equatable, Sendable {
    var items: [CronInboxItem]
    var unreadCount: Int
}

nonisolated struct CronInboxReadResult: Equatable, Sendable {
    var sessionId: String
    var unread: Bool
}

nonisolated enum CronInboxAPI {
    static let defaultLimit = 200
    static let sessionSource = "cron_inbox"

    enum ListOutcome: Equatable, Sendable {
        case page(CronInboxPage)
        /// Gateway predates v0.23.6 (`-32601` Method not found).
        case unsupported
    }

    static func list(client: any GatewayClient, profile: String? = nil, limit: Int = defaultLimit) async throws -> ListOutcome {
        var params: [String: JSONValue] = ["limit": .number(Double(max(1, limit)))]
        let trimmed = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveProfile = (trimmed.isEmpty || trimmed == "all") ? nil : trimmed
        if let effectiveProfile { params["profile"] = .string(effectiveProfile) }
        do {
            let result = try await client.inboxList(.object(params), timeout: .seconds(10))
            let owner = effectiveProfile ?? "default"
            guard let values = result["items"]?.array else { throw URLError(.cannotParseResponse) }
            var hiddenUnread = 0
            let visible = values.filter { row in
                let kind = row["display_kind"]?.string ?? row["kind"]?.string
                guard row["hidden"]?.bool == true || MessagePresentation.isInternal(kind) else { return true }
                if row["unread"]?.bool == true { hiddenUnread += 1 }
                return false
            }
            let items = visible.compactMap { CronInboxItem(json: $0, profile: owner) }
            guard visible.isEmpty || !items.isEmpty else { throw URLError(.cannotParseResponse) }
            let reportedUnread = result["unread_count"]?.int.map { max(0, $0 - hiddenUnread) }
            let computedUnread = items.count(where: \.unread)
            return .page(CronInboxPage(items: items, unreadCount: reportedUnread ?? computedUnread))
        } catch let error as RPCError where error.code == -32601 {
            return .unsupported
        }
    }

    static func setRead(client: any GatewayClient, sessionId: String, read: Bool = true, profile: String? = nil) async throws -> CronInboxReadResult {
        var params: [String: JSONValue] = [
            "session_id": .string(sessionId),
            "read": .bool(read),
        ]
        let trimmed = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty && trimmed != "all" { params["profile"] = .string(trimmed) }
        let result = try await client.inboxRead(.object(params), timeout: .seconds(10))
        return CronInboxReadResult(
            sessionId: result["session_id"]?.string ?? sessionId,
            unread: result["unread"]?.bool ?? !read
        )
    }

    /// Build a `SessionSummary` to open an Inbox run in Chat (carrying `source = "cron_inbox"` and `isRunning`).
    static func sessionSummary(for item: CronInboxItem) -> SessionSummary {
        SessionSummary(
            id: item.sessionId,
            profile: item.profile,
            title: item.jobName,
            preview: item.preview.isEmpty ? nil : item.preview,
            lastActive: item.deliveredAt > 0 ? item.deliveredDate : nil,
            source: sessionSource,
            unread: false,
            isRunning: item.running
        )
    }

    /// Running Inbox items open view-only; once finished (`isRunning == false`), the chat unlocks for in-place replies.
    static func viewOnlyReason(source: String?, isRunning: Bool) -> String? {
        guard source == sessionSource && isRunning else { return nil }
        return String(localized: "Scheduled job is still running — you can reply here once it finishes.")
    }
}

@MainActor @Observable
final class CronInboxStore {
    let client: any GatewayClient
    private(set) var items: [CronInboxItem] = []
    private(set) var unreadCount: Int = 0
    /// False until the backend answers `inbox.list`; resets to false on `-32601` (hide UI without error).
    private(set) var supported: Bool = false
    private(set) var loading: Bool = false
    private(set) var loadError: String?

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var listGeneration = 0
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var lastRequest: (profile: String?, limit: Int)?
    @ObservationIgnored private var lastSuccess: ContinuousClock.Instant?
    @ObservationIgnored private var completedDuringList: [String: Bool] = [:]
    @ObservationIgnored private var pendingReads: [String: (unread: Bool, token: Int)] = [:]
    @ObservationIgnored private var nextReadToken = 0

    init(client: any GatewayClient) {
        self.client = client
    }

    /// The drawer, schedules and inbox all observe this same per-owner in-memory
    /// snapshot. Joining a slow read does not restart it or cancel another reader.
    func refresh(profile: String? = nil, limit: Int = CronInboxAPI.defaultLimit, passive: Bool = false) async {
        if let lastRequest, lastRequest.profile == profile, lastRequest.limit == limit {
            if let listTask {
                await listTask.value
                return
            }
            if passive, loadError == nil, let lastSuccess, lastSuccess.duration(to: .now) < .seconds(15) { return }
        }
        listTask?.cancel()
        listGeneration += 1
        let gen = listGeneration
        if let old = lastRequest, old.profile != profile {
            items = []
            supported = false
            unreadCount = 0
            pendingReads = [:]
            loadError = nil
        }
        lastRequest = (profile, limit)
        lastSuccess = nil
        completedDuringList = [:]
        let task = Task { [weak self] in
            guard let self, gen == self.listGeneration else { return }
            await self.fetch(profile: profile, limit: limit, generation: gen)
        }
        listTask = task
        await task.value
    }

    private func fetch(profile: String?, limit: Int, generation gen: Int) async {
        loading = true
        onChange?()
        defer {
            if gen == listGeneration {
                listTask = nil
                completedDuringList = [:]
                loading = false
                onChange?()
            }
        }
        do {
            let outcome = try await CronInboxAPI.list(client: client, profile: profile, limit: limit)
            guard gen == listGeneration else { return }
            lastSuccess = .now
            switch outcome {
            case .unsupported:
                supported = false
                items = []
                unreadCount = 0
                loadError = nil
            case .page(let page):
                supported = true
                loadError = nil
                applyPage(page)
            }
        } catch {
            guard gen == listGeneration else { return }
            loadError = error.localizedDescription
        }
    }

    /// Optimistically update unread state, write `inbox.read`, and roll back if the RPC fails.
    @discardableResult
    func setRead(sessionId: String, read: Bool, profile: String? = nil) async -> Bool {
        let targetUnread = !read
        let prior = items.first(where: { $0.sessionId == sessionId })?.unread
        nextReadToken += 1
        let token = nextReadToken
        pendingReads[sessionId] = (unread: targetUnread, token: token)
        applyLocalUnread(sessionId: sessionId, unread: targetUnread)
        onChange?()

        do {
            let resolvedProfile = profile ?? items.first(where: { $0.sessionId == sessionId })?.profile
            let answer = try await CronInboxAPI.setRead(client: client, sessionId: sessionId, read: read, profile: resolvedProfile)
            if pendingReads[sessionId]?.token == token {
                pendingReads.removeValue(forKey: sessionId)
                if loading { completedDuringList[answer.sessionId] = answer.unread }
                applyLocalUnread(sessionId: answer.sessionId, unread: answer.unread)
                onChange?()
            }
            return true
        } catch {
            if pendingReads[sessionId]?.token == token {
                pendingReads.removeValue(forKey: sessionId)
                if let prior {
                    applyLocalUnread(sessionId: sessionId, unread: prior)
                }
                onChange?()
            }
            return false
        }
    }

    private func applyPage(_ page: CronInboxPage) {
        // Keep any in-flight optimistic mark-read state intact across stale list responses.
        var merged = page.items
        var delta = 0
        for idx in merged.indices {
            let id = merged[idx].sessionId
            if let unread = pendingReads[id]?.unread ?? completedDuringList[id], merged[idx].unread != unread {
                delta += unread ? 1 : -1
                merged[idx].unread = unread
            }
        }
        items = merged
        unreadCount = max(0, page.unreadCount + delta)
    }

    private func applyLocalUnread(sessionId: String, unread: Bool) {
        guard let idx = items.firstIndex(where: { $0.sessionId == sessionId }) else { return }
        let old = items[idx].unread
        guard old != unread else { return }
        items[idx].unread = unread
        unreadCount = max(0, unreadCount + (unread ? 1 : -1))
    }
}
