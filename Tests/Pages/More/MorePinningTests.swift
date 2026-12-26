import Testing
import UIKit
@testable import InkBot

@MainActor @Suite struct MorePinningTests {
    private func plan(_ id: String, saved: [TabChoice] = TabOrder.defaultTabs, workspace: String = "kanban",
                      account: String = "one", openClaw: Bool = false, dimmed: Bool = false,
                      card: Bool = false) -> MorePinning.Plan? {
        let gateway = GatewayAccount(id: account, baseURL: URL(string: "https://example.com")!,
                                     kind: openClaw ? .openclaw : .password, username: nil, label: "Studio")
        var row = MoreRow(id: id, title: id, symbol: nil, image: nil, tile: .clear, make: { nil })
        row.dimmed = dimmed
        if card { row.card = { UIListContentConfiguration.cell() } }
        return MorePinning.Plan(row: row, account: gateway, workspace: workspace, saved: saved)
    }

    @Test func filesKeepsItsTagAndRequiresAChoiceOnAFullBar() throws {
        let pin = try #require(plan("files"))
        #expect(pin.target.tag == 100)
        #expect(pin.adding() == nil)
        let next = try #require(pin.adding(replacing: .main(.jobs)))
        #expect(next == [.main(.sessions), .main(.bots), .page("files"), .main(.workspace)])
        #expect(plan("files", saved: next) == nil)
        #expect(pin.adding(replacing: .main(.more)) == nil)
        #expect(pin.adding(replacing: .page("terminal")) == nil)
    }

    #if !targetEnvironment(macCatalyst)
    @Test func oldTaskRowsNoLongerOfferStandaloneTabs() {
        #expect(plan("tasks", saved: [.main(.sessions)]) == nil)
        #expect(TabChoice(key: "page.kanban") == .main(.jobs))
    }
    #endif

    @Test func hiddenMainTabsRegainTheirOriginalSlots() {
        let saved: [TabChoice] = [.main(.sessions)]
        #expect(plan("jobs", saved: saved)?.adding() == saved + [.main(.jobs)])
        #expect(plan("bots", saved: saved)?.adding() == saved + [.main(.bots)])
        #if targetEnvironment(macCatalyst)
        #expect(plan("kanban", saved: saved)?.adding() == saved + [.main(.workspace)])
        #expect(plan("kanban", saved: saved, workspace: "artifacts")?.adding() == saved + [.page("kanban")])
        #else
        #expect(plan("kanban", saved: saved, workspace: "artifacts") == nil)
        #endif
        #expect(plan("artifacts", saved: saved)?.adding() == saved + [.page("artifacts")])
        #expect(plan("artifacts", saved: saved, workspace: "artifacts")?.adding() == saved + [.main(.workspace)])
    }

    @Test func temporaryAbsenceDoesNotEvictAPinOrTheLastChatList() throws {
        let saved: [TabChoice] = [.main(.sessions), .page("terminal"), .page("files"), .main(.workspace)]
        let pin = try #require(plan("jobs", saved: saved))
        #expect(pin.adding() == nil)
        #expect(pin.adding(replacing: .main(.sessions)) == nil)
        #expect(pin.adding(replacing: .page("files")) == [.main(.sessions), .page("terminal"), .main(.jobs), .main(.workspace)])
    }

    @Test func onlyLiveEligibleRowsCanBePinned() {
        #expect(plan("files", dimmed: true) == nil)
        #expect(plan("settings", card: true) == nil)
        for id in ["discord-invite", "gateway", "more", "favorites", "unregistered", "jobs", "kanban", "bots"] {
            #expect(plan(id) == nil)
        }
    }

    @Test func openClawUsesItsVisibleBarAndLeavesSetupInSettings() {
        // Native OpenClaw bots and capability pages keep their saved slots, including a full bar.
        #expect(plan("openclaw-workboard", openClaw: true)?.adding() == nil)
        #expect(plan("openclaw-workboard", openClaw: true)?.adding(replacing: .main(.workspace))
                == [.main(.sessions), .main(.bots), .main(.jobs), .page("openclaw-workboard")])
        #expect(plan("openclaw-config", openClaw: true) == nil)
        #expect(plan("bots", openClaw: true) == nil)
        #expect(plan("artifacts", openClaw: true) == nil)
        #expect(plan("kanban", openClaw: true) == nil)
    }

    @Test func openClawKeepsItsOnlyChatAndReservesUnavailablePins() throws {
        let saved: [TabChoice] = [.main(.bots), .page("terminal"), .main(.jobs), .page("openclaw-skills")]
        let pin = try #require(plan("openclaw-workboard", saved: saved, openClaw: true))
        #expect(pin.adding() == nil)
        #expect(pin.adding(replacing: .main(.sessions)) == nil)
        #expect(pin.adding(replacing: .main(.bots)) == nil)
        #expect(pin.adding(replacing: .main(.jobs)) ==
            [.main(.bots), .page("terminal"), .page("openclaw-workboard"), .page("openclaw-skills")])
    }

    @Test func undoRestoresTheOriginalGatewayOnlyWhileThePinIsCurrent() throws {
        let suite = "MorePinningTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved: [TabChoice] = [.main(.workspace), .main(.jobs), .main(.bots)]
        TabOrder.set(saved, for: "one", in: defaults)
        let pin = try #require(plan("openclaw-workboard", saved: TabOrder.tabs(for: "one", in: defaults), openClaw: true))
        let next = try #require(pin.adding())
        TabOrder.set(next, for: pin.accountID, in: defaults)
        let current = TabOrder.tabs(for: "one", in: defaults)
        #expect(current == saved + [.page("openclaw-workboard")])
        #expect(!pin.canUndo(next, on: "two", current: current))
        #expect(!pin.canUndo(next, on: "one", current: current + [.page("files")]))
        #expect(pin.canUndo(next, on: "one", current: current))
        TabOrder.set(pin.original, for: pin.accountID, in: defaults)
        #expect(TabOrder.tabs(for: "one", in: defaults) == saved)
        #expect(TabOrder.tabs(for: "two", in: defaults) == TabOrder.defaultTabs)
    }

    @Test func failureIsLocalAndReservesListSpaceUntilCleared() throws {
        let page = UIViewController()
        page.view.frame = CGRect(x: 0, y: 0, width: 375, height: 600)
        let list = UIScrollView(frame: page.view.bounds)
        page.view.addSubview(list)
        let failure = PageActionFailure()
        failure.show("Couldn’t pin", in: page, identifier: "first") { Issue.record("Unexpected retry") }
        failure.show("Couldn’t prepare files", in: page, identifier: "second")
        page.view.layoutIfNeeded()
        failure.layout(list: list, above: 60)
        #expect(failure.isShowing)
        #expect(!page.view.subviews.contains { $0.accessibilityIdentifier == "first" })
        let current = try #require(page.view.subviews.first { $0.accessibilityIdentifier == "second" })
        #expect(current.frame.height > 0)
        #expect(current.frame.maxY <= page.view.bounds.maxY - 60)
        #expect(list.contentInset.bottom >= 60 + current.frame.height)
        failure.clear()
        failure.layout(list: list, above: 60)
        #expect(!failure.isShowing)
        #expect(current.superview == nil)
        #expect(list.contentInset.bottom == 60)
    }

    @Test func aChangedGatewayLayoutOrWorkspaceInvalidatesThePicker() throws {
        let pin = try #require(plan("files"))
        #expect(plan("files", account: "two") != pin)
        #expect(plan("files", saved: [.main(.sessions), .page("terminal")]) != pin)
        #expect(plan("files", workspace: "artifacts") != pin)
        #expect(plan("files") == pin)
    }
}
