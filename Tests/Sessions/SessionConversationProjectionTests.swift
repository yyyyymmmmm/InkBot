import Foundation
import Testing
@testable import InkBot

@Suite struct SessionConversationProjectionTests {
    private typealias Projection = SessionConversationProjection

    private func chat(_ id: String, _ seconds: Int, profile: String = "ivy", unread: Int = 0) -> SessionSummary {
        SessionSummary(id: id, profile: profile, title: id, preview: nil,
                       lastActive: Date(timeIntervalSince1970: Double(seconds)), source: "desktop",
                       unread: unread > 0, unreadMessageCount: unread, isRunning: false)
    }

    @Test func menuOrderAndPreferenceRoundTrip() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SessionDisplayMode.allCases == [.list, .tree, .split])
        #expect(SessionDisplayMode.load(from: defaults) == .list)
        for mode in SessionDisplayMode.allCases {
            mode.save(to: defaults)
            #expect(SessionDisplayMode.load(from: defaults) == mode)
        }
    }

    @Test func hiddenDatesAndWorkDoNotHideOrPromoteConversations() {
        var old = chat("old", 100)
        old.isRunning = true
        old.step = "Working"
        var child = chat("child", 1_900_000)
        child.parentSessionId = old.id
        let peer = chat("peer", 1_900_000, profile: "otto")
        var input = SessionListInput(live: [old, child, peer, child],
                                    collapsedGroups: ["recent-today", "recent-older", SessionListPipeline.triageWorkingId],
                                    now: Date(timeIntervalSince1970: 1_900_004))
        let groups = Projection.conversations(input)
        #expect(groups.count == 1)
        #expect(groups.first?.title == "")
        #expect(groups.flatMap(\.sessions) == [child, peer, old])
        input.live[0].lastActive = Date(timeIntervalSince1970: 1_900_010)
        #expect(Projection.conversations(input).first?.sessions.first?.id == old.id)
        input.botFilter = "otto"
        #expect(Projection.conversations(input).flatMap(\.sessions) == [peer])
    }

    @Test func pinnedRowsSurviveSavedFoldsAndPagination() {
        let pins = (1...10).map { index in
            var row = chat("pin-\(index)", index)
            row.pinned = true
            return row
        }
        let input = SessionListInput(live: pins + [chat("other", 11)], collapsedGroups: ["pinned"])
        let result = Projection.conversations(input)
        #expect(result.first?.sessions == Array(pins.reversed()))
        #expect(result.flatMap(\.sessions).count == 11)
        #expect(result.allSatisfy { $0.title.isEmpty })
    }

    @Test func agentTreeCountsHiddenUnreadAndExpandsIndependently() throws {
        let rows = (1...7).map { chat("chat-\($0)", $0, unread: $0 < 4 ? $0 : 0) }
            + [chat("chat-1", 1, profile: "otto", unread: 1)]
        let ivy = Projection.Agent(account: "one", profile: "ivy")
        let otto = Projection.Agent(account: "one", profile: "otto")
        var folds = Projection.Folds()
        let first = folds.groups(rows, account: "one")
        #expect(first.map(\.id) == [ivy.key, otto.key])
        #expect(first.map(\.unread) == [6, 1])
        #expect(first.map(\.total) == [7, 1])
        #expect(first.map(\.more) == [2, 0])
        #expect(first.map { $0.sessions.count } == [5, 0])
        folds.toggleMore(ivy)
        let opened = try #require(folds.groups(rows, account: "one").first)
        #expect(opened.expanded && opened.sessions.count == 7)
        folds.toggle(ivy)
        folds.toggle(otto)
        let changed = folds.groups(rows, account: "one")
        #expect(changed.map { $0.sessions.count } == [0, 1])
        #expect(changed.map(\.unread) == [6, 1])
        let other = folds.groups(rows, account: "two")
        #expect(other.first?.id != ivy.key)
        #expect(other.first?.sessions.count == 5)
    }

    @Test func searchRevealsMatchesWithoutChangingSavedFolds() {
        let rows = (1...8).map { chat("chat-\($0)", $0) }
        let agent = Projection.Agent(account: "one", profile: "ivy")
        var folds = Projection.Folds()
        _ = folds.groups(rows, account: "one")
        folds.toggle(agent)
        let matches = folds.groups(rows, account: "one", matching: "chat")
        #expect(matches.first?.sessions.count == 8)
        folds.toggle(agent)
        let closed = folds.groups(rows, account: "one", matching: "chat")
        #expect(closed.first?.collapsed == true)
        let next = folds.groups([rows[2]], account: "one", matching: "chat-3")
        #expect(next.first?.sessions == [rows[2]])
        let restored = folds.groups(rows, account: "one")
        #expect(restored.first?.collapsed == true)
    }
}
