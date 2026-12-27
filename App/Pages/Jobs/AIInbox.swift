import CryptoKit
import Foundation
import Observation
import ObjectiveC

/// Only local presentation flags are stored. Never persist prompts, results or session identifiers.
@MainActor @Observable
final class AIInbox {
    struct Item: Identifiable, Equatable {
        let id: String
        let profile: String
        let date: Date?
        let preview: String
        let run: CronInboxItem?
        let storedSessionId: String?
        var unread: Bool
        var archived = false
        var needsAction = false
    }

    private static var association: UInt8 = 0
    static func shared(for services: any PagesServices) -> AIInbox? {
        guard let client = services.gateway, services.account?.id == client.account.id else { return nil }
        if let current = objc_getAssociatedObject(services, &association) as? AIInbox,
           current.client === client, current.isCurrent { return current }
        #if DEBUG && targetEnvironment(simulator)
        let ephemeral = UserDefaults.standard.bool(forKey: "InkBotDemoInbox") &&
            UserDefaults.standard.bool(forKey: "InkBotDemoAllGateways")
        let inbox = AIInbox(client: client, defaults: ephemeral ? nil : .standard)
        #else
        let inbox = AIInbox(client: client)
        #endif
        inbox.services = services
        inbox.bound = true
        objc_setAssociatedObject(services, &association, inbox, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        inbox.syncApprovals()
        return inbox
    }

    @ObservationIgnored private(set) weak var services: (any PagesServices)?
    @ObservationIgnored private var bound = false
    private let client: any GatewayClient
    private let accountID: String
    private let defaults: UserDefaults?
    private let key: String
    private var flags: [String: Int]
    private var stores: [String: CronInboxStore] = [:]
    private var approvals: [Item] = []
    private(set) var failedReads: [String: Bool] = [:]
    @ObservationIgnored private var writes: [String: UUID] = [:]
    private enum Flag {
        static let archived = 1, action = 2, read = 4
    }

    init(client: any GatewayClient, defaults: UserDefaults? = .standard) {
        self.client = client
        self.defaults = defaults
        accountID = client.account.id
        let storageKey = "ai-inbox.v1." + Self.digest([client.account.id])
        key = storageKey
        flags = defaults?.dictionary(forKey: storageKey) as? [String: Int] ?? [:]
    }

    convenience init(store: CronInboxStore, profile: String?) {
        self.init(client: store.client)
        stores[Self.owner(profile)] = store
    }

    private static func digest(_ parts: [String]) -> String {
        let framed = parts.map { "\($0.utf8.count):\($0)" }.joined()
        return Data(SHA256.hash(data: Data(framed.utf8))).base64EncodedString()
    }

    static func owner(_ profile: String?) -> String {
        guard let profile, !profile.isEmpty, profile != PagesScope.all else { return "default" }
        return profile
    }

    var isCurrent: Bool {
        !bound || (services?.gateway === client && services?.account?.id == accountID)
    }

    private var profiles: Set<String> {
        let names = services?.bots.map { Self.owner($0.id) } ?? Array(stores.keys)
        return names.isEmpty ? ["default"] : Set(names)
    }

    func name(for profile: String) -> String {
        services?.bots.first { $0.id == profile }?.name ?? profile
    }

    func store(profile: String?) -> CronInboxStore {
        let owner = Self.owner(profile)
        if let existing = stores[owner] { return existing }
        let store = CronInboxStore(client: client)
        stores[owner] = store
        return store
    }

    func hasSnapshot(profile: String?) -> Bool {
        let sources = selected(profile)
        return !sources.isEmpty && sources.allSatisfy { $0.supported || $0.loadError != nil }
    }

    func loading(profile: String?) -> Bool { selected(profile).contains { $0.loading } }
    func failed(profile: String?) -> Bool { selected(profile).contains { $0.loadError != nil } }
    private func selected(_ profile: String?) -> [CronInboxStore] {
        let owners = profile.map { Set([Self.owner($0)]) } ?? profiles
        return owners.compactMap { stores[$0] }
    }

    func refresh(profile: String? = nil, passive: Bool = false) async {
        guard isCurrent else { return }
        syncApprovals()
        let owners = profile.map { Set([Self.owner($0)]) } ?? profiles
        await withChildTasks(of: Void.self) { group in
            // Keep RPC slots available for the current conversation, even with
            // many profiles. Local approvals remain independent of these reads.
            var active = 0
            for owner in owners.sorted() {
                if active == 2 {
                    _ = await group.next()
                    active -= 1
                }
                guard isCurrent, !Task.isCancelled else { break }
                let source = store(profile: owner)
                active += 1
                group.addTask { await source.refresh(profile: owner, passive: passive) }
            }
        }
        syncApprovals()
    }

    /// Read the existing request center; never claim its callbacks or send an answer.
    func syncApprovals() {
        let center = isCurrent ? (services as? AppModel)?.serverRequests : nil
        updateApprovals(from: center)
    }

    func updateApprovals(from center: ServerRequestCenter?) {
        guard let center else {
            if !approvals.isEmpty { approvals = [] }
            return
        }
        let next = center.allOpenPrompts().compactMap { prompt -> Item? in
            guard let approval = prompt.approval, let entry = center.entry(prompt.id),
                  entry.state == .open, entry.unconfirmedSince == nil, !entry.late else { return nil }
            // Never assign an unowned prompt to the default bot or route a runtime id as a stored id.
            let profile = prompt.profile ?? ""
            let session = prompt.storedSessionId ?? prompt.sessionId
            let id = Self.digest([profile, "approval", session, entry.queueRequestId ?? entry.id])
            let summary = approval.showsDescription ? approval.description : ""
            return Item(id: id, profile: profile, date: entry.firstSeen, preview: summary,
                        run: nil, storedSessionId: profile.isEmpty ? nil : prompt.storedSessionId,
                        unread: true, needsAction: true)
        }
        if next != approvals { approvals = next }
    }

    var items: [Item] {
        guard isCurrent else { return [] }
        var rows = approvals
        let owners = profiles
        for (profile, store) in stores where owners.contains(profile) {
            for run in store.items where run.profile == profile {
                rows.append(Item(id: Self.digest([profile, "cron", run.sessionId]), profile: profile,
                                 date: run.deliveredAt > 0 ? run.deliveredDate : nil,
                                 preview: ReasoningTags.strip(run.preview).trimmingCharacters(in: .whitespacesAndNewlines),
                                 run: run, storedSessionId: run.sessionId, unread: run.unread))
            }
        }
        var seen = Set<String>()
        return rows.sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
        }.compactMap { row in
            guard seen.insert(row.id).inserted else { return nil }
            var item = row
            let bits = flags[row.id] ?? 0
            item.archived = bits & Flag.archived != 0
            item.needsAction = row.run == nil || bits & Flag.action != 0
            if row.run == nil { item.unread = bits & Flag.read == 0 }
            return item
        }
    }

    var unreadCount: Int { unreadCount(profile: nil) }
    var needsActionCount: Int { items.count { !$0.archived && $0.needsAction } }

    func unreadCount(profile: String?) -> Int {
        guard isCurrent else { return 0 }
        let visible = items.count { !$0.archived && $0.unread && (profile == nil || $0.profile == profile) }
        // The gateway can report unread deliveries beyond the fetched page.
        return selected(profile).reduce(visible) { count, store in
            count + max(0, store.unreadCount - store.items.count(where: \.unread))
        }
    }

    @discardableResult
    private func updateFlag(_ bit: Int, id: String, to desired: Bool? = nil) -> Bool {
        guard isCurrent, items.contains(where: { $0.id == id }) else { return false }
        var next = defaults?.dictionary(forKey: key) as? [String: Int] ?? flags
        let old = next[id] ?? 0
        if let desired, desired == (old & bit != 0) {
            if flags != next { flags = next }
            return false
        }
        let value = old ^ bit
        next[id] = value == 0 ? nil : value
        defaults?.set(next, forKey: key)
        flags = next
        return true
    }

    /// Undo targets the original account and message, never a row index or a newer toggle.
    @discardableResult
    func setArchived(_ archived: Bool, id: String) -> Bool {
        updateFlag(Flag.archived, id: id, to: archived)
    }

    func toggleArchive(_ item: Item) { updateFlag(Flag.archived, id: item.id) }
    func toggleAction(_ item: Item) {
        if item.run != nil { updateFlag(Flag.action, id: item.id) }
    }

    func setRead(_ item: Item, read: Bool) async {
        guard let current = items.first(where: { $0.id == item.id }) else { return }
        failedReads[item.id] = nil
        guard current.unread == read else { return }
        guard let run = current.run else {
            updateFlag(Flag.read, id: current.id)
            return
        }
        let token = UUID()
        writes[item.id] = token
        let ok = await store(profile: run.profile).setRead(sessionId: run.sessionId, read: read, profile: run.profile)
        guard writes[item.id] == token else { return }
        writes[item.id] = nil
        if !ok { failedReads[item.id] = read }
    }

    func retryReads() async {
        for (id, read) in failedReads {
            if let row = items.first(where: { $0.id == id }) { await setRead(row, read: read) }
            else { failedReads[id] = nil }
        }
    }

    /// The original turn only. Later user questions and their answers are not the delivery.
    func result(for run: CronInboxItem) async throws -> String? {
        guard isCurrent, !run.running else { return nil }
        var request = HistoryRequest(storedSessionId: run.sessionId, profile: run.profile, limit: 200,
                                     order: "oldest", inlineImages: false)
        var sawUser = false
        var answer: String?
        while true {
            try Task.checkCancellation()
            let (page, _) = try await HistoryAPI.fetch(client: client, request: request, features: nil)
            guard isCurrent, page.sessionId == nil || page.sessionId == run.sessionId,
                  page.profile == nil || page.profile == run.profile,
                  page.pagination?.order != "latest" else { return nil }
            for row in page.rows {
                let role = row["role"]?.string
                let kind = row["display_kind"]?.string ?? row["kind"]?.string
                guard role == "assistant" || role == "user", row["hidden"]?.bool != true,
                      !MessagePresentation.isInternal(kind) else { continue }
                let content = row["content"]
                let text = content?.string ?? content?.array?.compactMap { block in
                    block["type"]?.string == "text" ? block["text"]?.string : nil
                }.joined(separator: "\n") ?? ""
                if role == "user" {
                    // Synthetic wakeups are stored as user turns by older gateways. They do not start a follow-up.
                    guard text.isEmpty || MessagePresentation.preview(text, role: role, kind: kind, metadata: row) != nil else { continue }
                    if sawUser || answer != nil { return answer }
                    sawUser = true
                    continue
                }
                guard row["tool_calls"]?.array?.isEmpty != false, row["finish_reason"]?.string != "tool_calls",
                      content?.array?.contains(where: { $0["type"]?.string == "tool_use" }) != true else { continue }
                let clean = ReasoningTags.strip(text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty, let visible = MessagePresentation.preview(clean, role: role, kind: kind, metadata: row) {
                    answer = visible
                }
            }
            guard page.possiblyTruncated, !page.rows.isEmpty else { return answer }
            let next = page.nextOffset
            guard next > request.offset, next < 10_000 else { return nil }
            request.offset = next
        }
    }
}
