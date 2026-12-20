/// A projection of one account's list, not a second source of sessions or visibility rules.
nonisolated enum SessionTree {
    /// Keep folders and their pagination controls in place. Ordinary date buckets and pins
    /// form one forest: a child often has a newer date than its parent.
    static func project(_ groups: inout [SessionGroup], accountID: String, preserveSections: Bool,
                        collapsed: Set<ID>, revealingMatches: Bool) -> [String: [String: Row]] {
        if !preserveSections {
            let join = groups.indices.filter { index in
                let group = groups[index]
                return !group.sessions.isEmpty && !group.collapsed && group.more == 0 && !group.expanded
                    && group.source == nil && !SessionListPipeline.isCard(group.id)
            }
            if let first = join.first {
                let sessions = join.flatMap { groups[$0].sessions }
                for index in join.dropFirst().reversed() { groups.remove(at: index) }
                groups[first] = SessionGroup(id: "tree", title: "", sessions: sessions)
            }
        }
        var metadata: [String: [String: Row]] = [:]
        for index in groups.indices where !groups[index].sessions.isEmpty {
            let rows = rows(accountID: accountID, ordered: groups[index].sessions,
                            collapsed: collapsed, revealingMatches: revealingMatches)
            groups[index].sessions = rows.map(\.session)
            metadata[groups[index].id] = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
        }
        return metadata
    }

    struct ID: Hashable, Sendable {
        let accountID: String
        let profile: String
        let sessionID: String
    }

    struct Row: Identifiable, Hashable, Sendable {
        let id: ID
        let session: SessionSummary
        /// Effective parent after filtering and cycle repair, not necessarily the wire parent.
        let parentID: ID?
        let depth: Int
        let childCount: Int
        let isExpanded: Bool

        var hasChildren: Bool { childCount > 0 }
        /// The existing single-account collection snapshot and row actions use this key.
        var key: String { SessionListPipeline.key(session) }
    }

    /// Pass the ordered, scoped rows from one store before applying tree folds. For search pass
    /// `searchResults(in:scope:)` as-is (including server-only hits), not a second title search.
    /// `revealingMatches` temporarily opens branches during search or a narrowing filter.
    /// Missing or excluded parents never pull another session into the result.
    static func rows(accountID: String, ordered: [SessionSummary], collapsed: Set<ID> = [],
                     revealingMatches: Bool = false, include: (SessionSummary) -> Bool = { _ in true }) -> [Row] {
        var sessions: [SessionSummary] = []
        var ids: [ID] = []
        var index: [ID: Int] = [:]
        for session in ordered where include(session) {
            let id = ID(accountID: accountID, profile: session.profile, sessionID: session.id)
            guard index[id] == nil else { continue }
            index[id] = sessions.count
            ids.append(id)
            sessions.append(session)
        }

        // Despite its name, SessionStore.summary copies SidebarSessionRow.parentSessionId here
        // on Hermes too. OpenClaw also records explicit local forks. Never infer from lineage,
        // titles, projects or folders, and never look up a bare session ID across profiles.
        var parents = sessions.map { session -> Int? in
            guard let parent = session.openClawParentId, !parent.isEmpty else { return nil }
            return index[ID(accountID: accountID, profile: session.profile, sessionID: parent)]
        }
        breakCycles(&parents)

        var children = Array(repeating: [Int](), count: sessions.count)
        var roots: [Int] = []
        for i in sessions.indices {
            if let parent = parents[i] { children[parent].append(i) }
            else { roots.append(i) }
        }

        // Push in reverse so roots and siblings retain the list's ranking, including manual order.
        var stack = roots.reversed().map { ($0, 0) }
        var result: [Row] = []
        while let (i, depth) = stack.popLast() {
            let expanded = !children[i].isEmpty && (revealingMatches || !collapsed.contains(ids[i]))
            result.append(Row(id: ids[i], session: sessions[i], parentID: parents[i].map { ids[$0] },
                              depth: depth, childCount: children[i].count, isExpanded: expanded))
            if expanded {
                for child in children[i].reversed() { stack.append((child, depth + 1)) }
            }
        }
        return result
    }

    /// Each node has at most one parent. A walk meeting its own mark found a cycle; promote
    /// its earliest listed member, preserving every other edge. Iterative, linear even on long chains.
    private static func breakCycles(_ parents: inout [Int?]) {
        var markedBy = Array<Int?>(repeating: nil, count: parents.count)
        for start in parents.indices where markedBy[start] == nil {
            var cursor: Int? = start
            while let i = cursor, markedBy[i] == nil {
                markedBy[i] = start
                cursor = parents[i]
            }
            guard let entry = cursor, markedBy[entry] == start else { continue }
            var root = entry
            cursor = parents[entry]
            while let i = cursor, i != entry {
                root = min(root, i)
                cursor = parents[i]
            }
            parents[root] = nil
        }
    }
}
