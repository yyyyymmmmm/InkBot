import Foundation
import Testing
@testable import InkBot

@Suite struct SessionTreeTests {
    private func chat(_ id: String, parent: String? = nil, profile: String = "a") -> SessionSummary {
        SessionSummary(id: id, profile: profile, title: id, preview: nil, lastActive: nil,
                       source: "desktop", unread: false, isRunning: false, openClawParentId: parent)
    }

    @Test func displayModeDefaultsAndRestoresOnlyRecognizedValues() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SessionDisplayMode.load(from: defaults) == .list)
        for mode in SessionDisplayMode.allCases {
            defaults.set(mode.rawValue, forKey: SessionDisplayMode.preference)
            #expect(SessionDisplayMode.load(from: defaults) == mode)
        }
        defaults.set("unknown", forKey: SessionDisplayMode.preference)
        #expect(SessionDisplayMode.load(from: defaults) == .list)
    }

    @Test func displayProjectionJoinsVisibleDatesButKeepsInlineProjectsAndSearchScope() throws {
        let child = chat("child", parent: "root"), root = chat("root")
        let dates = [SessionGroup(id: "recent-today", title: "Today", sessions: [child]),
                     SessionGroup(id: "recent-yesterday", title: "Yesterday", sessions: [root])]
        var groups = dates
        let rows = SessionTree.project(&groups, accountID: "a", preserveSections: false, collapsed: [], revealingMatches: false)
        #expect(groups.flatMap(\.sessions).map(\.id) == ["root", "child"])
        let branch = try #require(rows["tree"]?[SessionListPipeline.key(root)])
        #expect(branch.childCount == 1)
        groups = dates
        _ = SessionTree.project(&groups, accountID: "a", preserveSections: false, collapsed: [branch.id], revealingMatches: false)
        #expect(groups.flatMap(\.sessions) == [root])
        var folder = SessionGroup(id: SessionListPipeline.projectPrefix + "garden", title: "Garden", sessions: [child, root])
        folder.more = 3
        groups = [folder, SessionGroup(id: "project-matches", title: "", sessions: [])]
        _ = SessionTree.project(&groups, accountID: "a", preserveSections: true, collapsed: [branch.id], revealingMatches: true)
        #expect(groups.map(\.id) == [folder.id, "project-matches"])
        #expect(groups.first?.more == 3)
        #expect(groups.first?.sessions == [root, child])
        groups = [SessionGroup(id: "results", title: "", sessions: [child])]
        let hits = SessionTree.project(&groups, accountID: "a", preserveSections: true, collapsed: [branch.id], revealingMatches: true)
        #expect(hits["results"]?[SessionListPipeline.key(child)]?.depth == 0)
    }

    @Test func preorderKeepsRootAndSiblingOrderEvenWhenChildrenArriveFirst() {
        let rows = SessionTree.rows(accountID: "one", ordered: [
            chat("z", parent: "p"), chat("other"), chat("g", parent: "z"), chat("p"), chat("a", parent: "p")
        ])
        #expect(rows.map(\.session.id) == ["other", "p", "z", "g", "a"])
        #expect(rows.map(\.depth) == [0, 0, 1, 2, 1])
        #expect(rows.map(\.childCount) == [0, 2, 1, 0, 0])
        #expect(rows.map(\.isExpanded) == [false, true, true, false, false])
        #expect(rows[3].parentID == rows[2].id)
        #expect(rows[1].key == SessionListPipeline.key(rows[1].session))
    }

    @Test func nestedFoldsSurviveSearchWithoutHidingHits() {
        let pool = [chat("p"), chat("c", parent: "p"), chat("g", parent: "c")]
        let full = SessionTree.rows(accountID: "one", ordered: pool)
        let folded: Set<SessionTree.ID> = [full[0].id, full[1].id]
        let closed = SessionTree.rows(accountID: "one", ordered: pool, collapsed: folded)
        #expect(closed.map(\.session.id) == ["p"])
        #expect(closed.first?.hasChildren == true)
        #expect(closed.first?.isExpanded == false)
        let hits = SessionTree.rows(accountID: "one", ordered: pool, collapsed: folded, revealingMatches: true)
        #expect(hits == full)
        let reopened = SessionTree.rows(accountID: "one", ordered: pool, collapsed: [full[1].id])
        #expect(reopened.map(\.session.id) == ["p", "c"])
        #expect(reopened.last?.isExpanded == false)
    }

    @Test func filteredParentsAreNotRestoredOrBridged() {
        let pool = [chat("p"), chat("c", parent: "p"), chat("g", parent: "c"), chat("x", parent: "missing")]
        let rows = SessionTree.rows(accountID: "one", ordered: pool) { $0.id != "c" }
        #expect(rows.map(\.session.id) == ["p", "g", "x"])
        #expect(rows.allSatisfy { $0.depth == 0 && $0.parentID == nil && !$0.hasChildren })
        let hits = SessionTree.rows(accountID: "one", ordered: pool, revealingMatches: true) {
            SessionSearch.matches($0, query: "g", cwd: $0.cwd)
        }
        #expect(hits.map(\.session.id) == ["g"])
        #expect(hits.first?.depth == 0)
        #expect(SessionTree.rows(accountID: "one", ordered: pool, include: { _ in false }).isEmpty)
    }

    @Test func cyclesBreakAtFirstCycleMemberNotAtIncomingDescendant() {
        let rows = SessionTree.rows(accountID: "one", ordered: [
            chat("leaf", parent: "b"), chat("a", parent: "b"), chat("b", parent: "c"),
            chat("c", parent: "a"), chat("self", parent: "self")
        ])
        #expect(rows.map(\.session.id) == ["a", "c", "b", "leaf", "self"])
        #expect(rows.map(\.depth) == [0, 1, 2, 3, 0])
        #expect(rows.first?.parentID == nil)
        #expect(rows.last?.parentID == nil)
    }

    @Test func accountAndProfileScopeBothEdgesAndFolds() {
        let pool = [chat("p"), chat("c", parent: "p"), chat("c", parent: "p", profile: "b")]
        let first = SessionTree.rows(accountID: "one", ordered: pool)
        let second = SessionTree.rows(accountID: "two", ordered: pool, collapsed: [first[0].id])
        #expect(second.map(\.depth) == [0, 1, 0])
        #expect(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
        #expect(Set(second.map(\.id)).count == pool.count)
        let orphan = SessionTree.rows(accountID: "two", ordered: [pool[1]])
        #expect(orphan.first?.parentID == nil)
    }

    @Test func firstCopyWinsAndSharedProjectOrTitleDoesNotCreateEdges() {
        var first = chat("c")
        first.projectId = "p_demo"
        var other = chat("p")
        other.projectId = first.projectId
        other.title = first.title
        let rows = SessionTree.rows(accountID: "one", ordered: [first, other, chat("c", parent: "p")])
        #expect(rows.map(\.session) == [first, other])
        #expect(rows.allSatisfy { $0.depth == 0 && !$0.hasChildren })
    }

    @Test func deepChainDoesNotRequireRecursiveTraversal() {
        let pool: [SessionSummary] = (0..<10000).reversed().map { (index: Int) in
            let parent: String? = index == 0 ? nil : String(index - 1)
            return chat(String(index), parent: parent)
        }
        let rows = SessionTree.rows(accountID: "one", ordered: pool)
        #expect(rows.count == pool.count)
        #expect(rows.last?.depth == pool.count - 1)
    }
}
