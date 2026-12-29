import Foundation

/// Phone/tablet conversations are an alternative projection of the same scoped pool.
/// Do not project the *drawn* sections: saved date folds and pagination have already dropped rows there.
nonisolated enum SessionConversationProjection {
    static let previewCount = 5

    struct Agent: Hashable, Sendable {
        let account: String
        let profile: String
        var key: String { "\u{1F}agent\u{1F}\(account.utf8.count):\(account)\(profile)" }
    }

    struct Folds {
        private var opened = Set<Agent>()
        private var initialized = Set<String>()
        private var all = Set<Agent>()
        private var closedMatches = Set<Agent>()
        private var scope: String?

        mutating func toggle(_ agent: Agent) {
            if scope != nil {
                if !closedMatches.insert(agent).inserted { closedMatches.remove(agent) }
            } else if !opened.insert(agent).inserted { opened.remove(agent) }
        }

        mutating func toggleMore(_ agent: Agent) {
            if !all.insert(agent).inserted { all.remove(agent) }
        }

        mutating func groups(_ rows: [SessionSummary], account: String, matching: String? = nil) -> [SessionGroup] {
            if scope != matching { closedMatches.removeAll(); scope = matching }
            let counts = SessionConversationProjection.unreadByProfile(rows)
            let ordered = SessionConversationProjection.ordered(rows)
            let byProfile = Dictionary(grouping: ordered, by: \.profile)
            var seen = Set<String>()
            var groups: [SessionGroup] = []
            for row in ordered where seen.insert(row.profile).inserted {
                let agent = Agent(account: account, profile: row.profile)
                if matching == nil, initialized.insert(account).inserted { opened.insert(agent) }
                let open = matching == nil ? opened.contains(agent) : !closedMatches.contains(agent)
                let children = byProfile[row.profile] ?? []
                let capped = matching == nil && children.count > previewCount
                let full = !capped || all.contains(agent)
                let count = open ? (full ? children.count : previewCount) : 0
                // Count the whole branch, not just the first page. Never count work or approvals as unread.
                let unread = counts[row.profile] ?? 0
                groups.append(SessionGroup(id: agent.key, title: "", sessions: Array(children.prefix(count)),
                                           collapsed: !open, total: children.count,
                                           more: open && !full ? children.count - count : 0,
                                           expanded: open && capped && full, unread: unread,
                                           newest: row.lastActive, profiles: [row.profile]))
            }
            return groups
        }
    }

    /// A gateway hit and a local row can represent the same chat. Only their larger unread count contributes.
    static func unreadByProfile(_ rows: [SessionSummary]) -> [String: Int] {
        var counts: [String: Int] = [:]
        var seen: [String: Int] = [:]
        for row in rows where row.unread {
            let key = SessionListPipeline.key(row)
            let amount = max(1, row.unreadMessageCount ?? 1)
            let previous = seen[key] ?? 0
            guard amount > previous else { continue }
            seen[key] = amount
            let total = counts[row.profile] ?? 0
            counts[row.profile] = total + min(Int.max - total, amount - previous)
        }
        return counts
    }

    static func ordered(_ rows: [SessionSummary]) -> [SessionSummary] {
        var seen = Set<String>()
        return SessionListPipeline.sort(rows.filter { seen.insert(SessionListPipeline.key($0)).inserted }, by: .updated)
    }

    static func conversations(_ source: SessionListInput) -> [SessionGroup] {
        var input = source
        input.prefs.groupBy = .date
        input.prefs.sortBy = .updated
        input.prefs.showProjects = false
        input.collapsedGroups = []
        input.openGroups = [SessionListPipeline.recentOlderId]
        input.expandedGroups = ["pinned"]
        let scoped = SessionListPipeline.groups(input)
        let visible = Set(scoped.flatMap(\.sessions).map(SessionListPipeline.key))
        // Restore pool order before the stable sort: triage must not break ties for a running chat.
        let pool = input.live + input.archived + input.outside
        return list(pool.filter { visible.contains(SessionListPipeline.key($0)) })
            + scoped.filter { $0.id == SessionListPipeline.otherAppsId }
    }

    static func list(_ rows: [SessionSummary]) -> [SessionGroup] {
        let sorted = ordered(rows)
        let pins = sorted.filter(\.pinned)
        let rest = sorted.filter { !$0.pinned }
        var groups: [SessionGroup] = []
        if !pins.isEmpty {
            groups.append(SessionGroup(id: "pinned", title: "", sessions: pins, total: pins.count))
        }
        if !rest.isEmpty {
            groups.append(SessionGroup(id: SessionListPipeline.recentId, title: "", sessions: rest, total: rest.count))
        }
        return groups
    }
}
