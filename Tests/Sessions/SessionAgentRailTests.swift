import Testing
import UIKit
@testable import InkBot

@MainActor
@Suite struct SessionAgentRailTests {
    private func bot(_ id: String, working: Bool = false, hidden: Bool = false) -> Bot {
        Bot(id: id, name: id.capitalized, role: nil, preview: nil, lastActive: nil, isWorking: working,
            unread: false, pinned: false, pinOrder: nil, sectionName: nil, hidden: hidden,
            canonicalSessionId: nil, head: nil)
    }

    @Test func filtersLikeTheHeaderAndDoesNotEmitDuringRefresh() throws {
        let rail = SessionAgentRail()
        var picks: [String?] = []
        rail.onPick = { picks.append($0) }
        let roster = [bot("ivy"), bot("otto", hidden: true)]
        rail.configure(bots: roster, picked: nil, accountId: "demo")
        let all = try #require(rail.buttons.first)
        let ivy = try #require(rail.buttons.last)
        #expect(rail.buttons.count == 2)
        #expect(all.accessibilityLabel == String(localized: "All Bots"))
        #expect(all.accessibilityTraits.contains(.selected))
        #expect(ivy.accessibilityLabel == "Ivy")
        ivy.sendActions(for: .primaryActionTriggered)
        rail.configure(bots: roster, picked: "ivy", accountId: "demo")
        #expect(ivy.accessibilityTraits.contains(.selected))
        #expect(!all.isSelected)
        ivy.sendActions(for: .primaryActionTriggered)
        all.sendActions(for: .primaryActionTriggered)
        #expect(picks == ["ivy", nil, nil])
        rail.configure(bots: [], picked: "ivy", accountId: "demo")
        #expect(rail.buttons.count == 1)
        #expect(rail.buttons.first?.isSelected == true)
        #expect(picks.count == 3)
    }

    @Test func workingFollowsRosterWithoutReplacingTheFocusedButton() throws {
        let rail = SessionAgentRail()
        rail.configure(bots: [bot("ivy", working: true)], picked: nil, accountId: "demo")
        let ivy = try #require(rail.buttons.last)
        let face = try #require(ivy.subviews.compactMap { $0 as? HeadView }.first)
        #expect(!face.working, "The orb is the only moving mark")
        let indicator = try #require(ivy.subviews.flatMap { $0.subviews }.compactMap { $0 as? WorkProgressOrb }.first)
        #expect(ivy.accessibilityValue == String(localized: "Working"))
        var waiting = bot("ivy", working: true)
        waiting.needsInput = .approval
        rail.configure(bots: [waiting], picked: nil, accountId: "demo")
        #expect(rail.buttons.last === ivy)
        #expect(indicator.superview == nil)
        #expect(ivy.accessibilityValue == String(localized: "Awaiting confirmation"))
        rail.configure(bots: [bot("ivy")], picked: nil, accountId: "demo")
        #expect(rail.buttons.last === ivy)
        #expect(!face.working)
        #expect(ivy.accessibilityValue == nil)
    }

    @Test func scrollsVerticallyAndKeepsTheAvatarFixedAtLargeType() throws {
        let rail = SessionAgentRail(frame: CGRect(x: 0, y: 0, width: 72, height: 220))
        rail.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        rail.configure(bots: [bot("ivy"), bot("otto"), bot("wren")], picked: "wren", accountId: "demo")
        rail.layoutIfNeeded()
        #expect(rail.intrinsicContentSize.width == 72)
        #expect(rail.contentSize.width == 72)
        #expect(rail.contentSize.height > rail.bounds.height)
        let last = try #require(rail.buttons.last)
        #expect(rail.bounds.contains(last.frame))
        let face = try #require(last.subviews.compactMap { $0 as? HeadView }.first)
        #expect(face.bounds.size == CGSize(width: 44, height: 44))
        #expect(last.showsLargeContentViewer)
        rail.contentOffset = .zero
        rail.configure(bots: [bot("ivy", working: true), bot("otto"), bot("wren")], picked: "wren", accountId: "demo")
        rail.layoutIfNeeded()
        #expect(rail.contentOffset.y == 0)
    }
}
