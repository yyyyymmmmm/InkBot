import Testing
import UIKit
@testable import InkBot

@MainActor
@Suite struct SessionPhoneRailDetailTests {
    private func bot(_ id: String) -> Bot {
        Bot(id: id, name: id.capitalized, role: nil, preview: nil, lastActive: nil, isWorking: false,
            unread: false, pinned: false, pinOrder: nil, sectionName: nil, hidden: false,
            canonicalSessionId: nil, head: nil)
    }

    private func chat(_ id: String, _ count: Int?, profile: String = "ivy") -> SessionSummary {
        SessionSummary(id: id, profile: profile, title: "Garden notes", preview: nil, lastActive: nil,
                       source: nil, unread: true, unreadMessageCount: count, isRunning: false)
    }

    @Test func aggregateUsesExactCountsAndDeduplicatesWithinProfile() {
        var read = chat("read", 10)
        read.unread = false
        let pool = [chat("a", 2), chat("b", nil), chat("c", 3), chat("a", 1),
                    chat("b", 0), chat("a", 1, profile: "otto"), read]
        #expect(SessionConversationProjection.unreadByProfile(pool) == ["ivy": 6, "otto": 1])
        #expect(SessionConversationProjection.unreadByProfile([chat("a", 100), chat("a", 100)]) == ["ivy": 100])
        #expect(SessionConversationProjection.unreadByProfile([read]).isEmpty)
    }

    @Test func badgeChangesDoNotLoseWorkOrSelection() throws {
        let rail = SessionAgentRail()
        var ivy = bot("ivy")
        ivy.isWorking = true
        rail.configure(bots: [ivy], picked: "ivy", accountId: nil, unreadByProfile: ["ivy": 100])
        let row = try #require(rail.buttons.last)
        let badge = try #require(row.subviews.compactMap { $0 as? UILabel }.first { $0.text == "99+" })
        #expect(!badge.isHidden)
        #expect(row.accessibilityValue?.contains("100") == true)
        #expect(row.accessibilityValue?.contains(ListWork.running.label) == true)
        rail.configure(bots: [ivy], picked: "ivy", accountId: nil, unreadByProfile: ["ivy": 99])
        #expect(badge.text == "99")
        rail.configure(bots: [ivy], picked: "ivy", accountId: nil)
        #expect(badge.isHidden)
        #expect(row.accessibilityValue == ListWork.running.label)
        #expect(rail.buttons.last === row && row.isSelected)
    }

    @Test func accessibleMovePersistsPerAccountAndKeepsAllFirst() throws {
        let suite = "SessionPhoneRailDetailTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let roster = [bot("ivy"), bot("otto"), bot("wren")]
        let rail = SessionAgentRail()
        rail.orderDefaults = defaults
        var picks = 0
        rail.onPick = { _ in picks += 1 }
        rail.configure(bots: roster, picked: "ivy", accountId: "demo", unreadByProfile: ["ivy": 7])
        let ivy = rail.buttons[1]
        #expect(rail.buttons[0].accessibilityCustomActions?.isEmpty != false)
        let down = try #require(ivy.accessibilityCustomActions?.first)
        let moved = down.actionHandler?(down)
        #expect(moved == true)
        #expect(rail.buttons[2] === ivy && ivy.isSelected)
        #expect(ivy.accessibilityValue?.contains("7") == true)
        #expect(picks == 0)
        let restored = SessionAgentRail()
        restored.orderDefaults = defaults
        restored.configure(bots: roster, picked: "ivy", accountId: "demo")
        #expect(restored.buttons.dropFirst().compactMap(\.accessibilityLabel) == ["Otto", "Ivy", "Wren"])
        #expect(restored.buttons[2].isSelected)
        restored.configure(bots: roster, picked: nil, accountId: "other")
        #expect(restored.buttons[0].isSelected)
        #expect(restored.buttons[1].accessibilityLabel == "Ivy")
    }

    @Test func clockRespectsHigherPriorityStatesAndDoesNotClearUnread() {
        var row = SessionRowView(session: chat("a", 2), ownerName: "Ivy", ownerHead: nil,
                                 time: "09:30", fresh: .recent, faces: false, phoneList: true, splitRow: true)
        #expect(!row.showsRunClock)
        row.session.isRunning = true
        #expect(row.showsRunClock)
        #expect(row.session.unreadMessageCount == 2)
        row.session.status = .needsInput
        #expect(!row.showsRunClock)
        row.session.status = .working
        row.turnFailure = "Unavailable"
        #expect(!row.showsRunClock)
        row.turnFailure = nil
        row.busy = true
        #expect(!row.showsRunClock)
    }

    @Test func stripsOnlyRecognizedRunStampAndNeverRewritesSource() {
        var session = chat("a", nil)
        let title = "Garden notes · Sep 27 17:00"
        session.title = title
        #expect(SessionRowView.phoneTitle(session) == title)
        session.source = "cron"
        #expect(SessionRowView.phoneTitle(session) == "Garden notes")
        #expect(SessionRowView.title(session) == title)
        session.title = "Garden notes 17:00"
        #expect(SessionRowView.phoneTitle(session) == session.title)
        session.preview = title
        session.title = ""
        #expect(SessionRowView.phoneTitle(session) == title)
    }
}
