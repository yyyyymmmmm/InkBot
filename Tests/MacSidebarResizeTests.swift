#if DEBUG && targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import InkBot

@MainActor
struct MacSidebarResizeTests {
    @Test func paneFramesKeepOnlyLatestTravelAndDiscardPendingPreviewOnFinish() {
        var frames = MacPaneFrames()
        frames.change(3)
        frames.change(-9)
        #expect(frames.take() == -9)
        #expect(frames.take() == nil)
        frames.change(20)
        #expect(frames.finish(25) == 25)
        #expect(frames.take() == nil)
        frames.change(45)
        #expect(frames.finish(nil) == nil)
        #expect(frames.take() == nil)
        #expect(frames.finish(-60) == -60)
    }

    @Test func settingsColumnsKeepADesktopReadingWidth() {
        let wide = MacSettingsColumns(available: 1400)
        #expect(wide.sidebar == 212)
        #expect(wide.width - wide.sidebar == 664)
        for available: CGFloat in [280, 480, 720, 810, 876, 1200] {
            let layout = MacSettingsColumns(available: available)
            #expect(layout.width <= available)
            #expect(layout.sidebar <= layout.width * 0.4)
            #expect(layout.width - layout.sidebar <= 664)
        }
        if MacIdiom.on { #expect(MacCanvas.sidebarRowHeight == 32) }
    }

    @Test func windowRestorationIgnoresTransientGeometryAndStopsRetrying() {
        let target = CGRect(x: -100, y: 20, width: 900, height: 700)
        let system = target.offsetBy(dx: 50, dy: 50)
        var state = MainWindowPlacement(opening: target)
        #expect(state.change(target, fullScreen: false) == .ignore)
        #expect(state.change(system, fullScreen: true) == .ignore)
        #expect(state.change(system, fullScreen: false) == .restore(target))
        for _ in 0..<5 { _ = state.change(system, fullScreen: false) }
        #expect(state.change(system, fullScreen: false) == .ignore)
        state.opening = nil
        #expect(state.change(system, fullScreen: false) == .save)
        #expect(state.change(.zero, fullScreen: false) == .ignore)
        #expect(state.change(target, fullScreen: true) == .ignore)
        #expect(state.change(CGRect(x: CGFloat.infinity, y: 0, width: 900, height: 700), fullScreen: false) == .ignore)
    }

    @Test func railPreviewIsTransientAndReleaseUsesFinalTravel() {
        let rail = SidebarRailSnap(compact: 100, named: 140)
        #expect(rail.names(width: 130, saved: false))
        #expect(!rail.names(width: nil, saved: false))
        #expect(rail.names(width: nil, saved: true))
        #expect(!rail.names(width: 120, saved: true))
    }

    @Test func doubleClickMustStayOnOneChatAndGateway() {
        var clicks = SidebarChatClicks()
        let first = NSObject(), other = NSObject()
        #expect(clicks.record(count: 1, key: "a", owner: nil, store: first) == false)
        #expect(clicks.record(count: 2, key: "b", owner: nil, store: first) == false)
        #expect(clicks.record(count: 1, key: "a", owner: nil, store: first) == false)
        #expect(clicks.record(count: 2, key: "a", owner: nil, store: other) == false)
        #expect(clicks.record(count: 1, key: "a", owner: "one", store: first) == false)
        #expect(clicks.record(count: 2, key: "a", owner: "two", store: first) == false)
        #expect(clicks.record(count: 1, key: "a", owner: nil, store: first) == false)
        #expect(clicks.record(count: 2, key: "a", owner: nil, store: first) == true)
        #expect(clicks.record(count: 3, key: "a", owner: nil, store: first) == false)
    }

    @Test func renameUsesTheExistingChatCommandWithoutStealingRefreshOrMemo() {
        let commands = KeyCommands.tableCommands().map(\.command)
        let rename = commands.filter { $0.input == "r" && $0.modifierFlags == [.command, .alternate] }
        #expect(rename.count == 1)
        let command = ChatMenuBar.renameItem(dictation: nil) as? UIKeyCommand
        #expect(command?.action == ChatMenuBar.chatRow)
        #expect(command?.propertyList as? String == ChatMenuItemID.rename.rawValue)
        #expect(command?.input == "r" && command?.modifierFlags == [.command, .alternate])
        let custom = DictationShortcut(input: "r", modifiers: [.command, .alternate])
        #expect(!(ChatMenuBar.renameItem(dictation: custom) is UIKeyCommand))
        #expect(commands.contains { $0.input == "r" && $0.modifierFlags == .command && $0.action == KeyCommands.refresh })
        #expect(commands.contains { $0.input == "r" && $0.modifierFlags == [.command, .shift] && $0.action == ChatMenuBar.memo })
    }

    @Test func releaseKeepsTheFittedWidthAndCancellationRestoresIt() {
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        let previousWindow = MacSidebar.windowWidth
        let previousWidth = MacSidebar.savedOpenWidth
        let defaults = UserDefaults.standard
        let previousSetting = defaults.object(forKey: MacSidebar.openWidthKey)
        defer {
            _ = MacSidebar.windowWidthChanged(previousWindow)
            MacSidebar.savedOpenWidth = previousWidth
            defaults.set(previousSetting, forKey: MacSidebar.openWidthKey)
        }

        let start = MacSidebar.narrowestOpen + 20
        let limit = start + 80
        _ = MacSidebar.windowWidthChanged(PaneLayout.minWidth + limit)
        MacSidebar.savedOpenWidth = start / MacSidebar.uiScale

        sidebar.openDragged(.began, moved: 0)
        sidebar.openDragged(.changed, moved: 40)
        #expect(MacSidebar.openWidth == start + 40)
        sidebar.openDragged(.ended, moved: 45)
        #expect(MacSidebar.openDragWidth == nil)
        #expect(MacSidebar.openWidth == start + 45)
        #expect(defaults.double(forKey: MacSidebar.openWidthKey) == Double((start + 45) / MacSidebar.uiScale))

        // A quick drag can end without a separate change event. Only save what fits.
        sidebar.openDragged(.began, moved: 0)
        sidebar.openDragged(.ended, moved: 120)
        _ = MacSidebar.windowWidthChanged(PaneLayout.minWidth + MacSidebar.widestOpen)
        #expect(MacSidebar.openWidth == limit)

        sidebar.openDragged(.began, moved: 0)
        sidebar.openDragged(.changed, moved: -30)
        #expect(MacSidebar.openWidth == limit - 30)
        sidebar.openDragged(.cancelled, moved: -30)
        #expect(MacSidebar.openDragWidth == nil)
        #expect(MacSidebar.openWidth == limit)
    }
}
#endif
