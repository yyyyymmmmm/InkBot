// desktoplook: tests added after the m9 review. Each one runs in its own theme through `ThemeTable.$testSet`, so the
// table the other suites read is never changed.

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import InkBot

private func look(_ scale: Int = 100, skin: String = "github") -> ThemeSet {
    ThemeResolver.resolve(ThemeState(skinID: skin, desktopLook: true, highContrast: false, uiScalePercent: scale))
}

@Suite struct ThemeReviewTests {
    @Test func nativeChatCachesPreserveLayoutWithLegacySkinsOnBothSides() {
        let cache = ChatStyleCache()
        for side in ThemeSide.allCases {
            for id in ["featherBlue", "vscode", "claude", "deepseek", "github", "paper", "featherBlue"] {
                let state = ThemeState(skinID: id, side: side)
                ThemeTable.$testSet.withValue(ThemeResolver.resolve(state)) {
                    #expect(ThemeTable.current.state.skinID == SkinCatalog.defaultID)
                    #expect(ThemeTable.current.state.side == side)
                    let body = cache.style(for: .large).body
                    #expect(body.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == state.skin.usesMonospacedUI, "\(id)")
                }
            }
        }

        func tag(_ state: ThemeState) -> String {
            ThemeTable.$testSet.withValue(ThemeResolver.resolve(state)) { ThemeTable.layoutTag }
        }
        #expect(tag(.default).isEmpty)
        #expect(tag(ThemeState(skinID: "github")) == tag(.default), "palette-only changes share layouts")
        for skin in SkinCatalog.all {
            let state = ThemeState(skinID: skin.id)
            if state.skin.usesMonospacedUI != ThemeState.default.skin.usesMonospacedUI { continue }
            let sameLinks = state.skin.accentReadsAsText == ThemeState.default.skin.accentReadsAsText
            #expect((tag(state) == tag(.default)) == sameLinks, "Cache follows link decoration in \(skin.id)")
        }
        #expect(tag(ThemeState(skinID: "paper")) == tag(.default), "paper links keep the palette-only layout")
        #expect(tag(ThemeState(plainReplies: true)) != tag(.default), "plain replies use the full width")
    }

    /// UI Scale is applied once: a size read back from a themed font is not multiplied again.
    @Test func uiScaleIsAppliedOnce() {
        func ratios(_ scale: Int) -> [CGFloat] {
            ThemeTable.$testSet.withValue(look(scale)) {
                let style = ChatStyle.make(category: .large)
                let body = style.body.pointSize
                return [style.headings[0].pointSize / body, style.headings[2].pointSize / body, style.code.pointSize / body,
                        style.inlineCode.pointSize / body, style.table.pointSize / body, style.tableBold.pointSize / body,
                        style.time.pointSize / body, style.timeBold.pointSize / body, style.toolMeta.pointSize / body,
                        style.day.pointSize / body, style.caption.pointSize / body]
            }
        }
        let plain = ratios(100)
        for scale in [90, 110, 125, 150] {
            for (a, b) in zip(plain, ratios(scale)) {
                #expect(abs(a - b) < 0.06, "at \(scale)% a derived size keeps its proportion to the body (\(a) vs \(b))")
            }
        }
        ThemeTable.$testSet.withValue(look(150)) {
            let style = ChatStyle.make(category: .large)
            #expect(style.body.pointSize == 22.5, "15 pt x 150%")
            #expect(style.code.pointSize == InkBotFont.preferred(.footnote).pointSize)
            // The tabular time is built from the final size, not the unscaled one.
            #expect(style.time.pointSize == style.timeBold.pointSize)
            let headline = InkBotFont.preferred(.headline).pointSize
            #expect(InkBotFont.face(ofSize: headline, weight: .semibold).pointSize == headline, "the chat title is not scaled twice")
            #expect(InkBotFont.monoFace(ofSize: 10).pointSize == 10 && InkBotFont.monoDigitFace(ofSize: 10).pointSize == 10)
            #expect(InkBotFont.system(ofSize: 10).pointSize == 15 && InkBotFont.mono(ofSize: 10).pointSize == 15, "literal sizes follow the scale")
        }
    }

    @Test func faceHelpersAreTheSystemFontWithTheLookOff() {
        ThemeTable.$testSet.withValue(ThemeResolver.resolve(.default)) {
            #expect(InkBotFont.face(ofSize: 13, weight: .medium) == UIFont.systemFont(ofSize: 13, weight: .medium))
            #expect(InkBotFont.monoFace(ofSize: 12) == UIFont.monospacedSystemFont(ofSize: 12, weight: .regular))
            #expect(InkBotFont.monoDigitFace(ofSize: 12, weight: .semibold) == UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold))
            #expect(!InkBotShape.showsTime(mine: true) && !InkBotShape.showsTime(mine: false))
        }
    }

    /// Neither your messages nor replies carry inline times or reserve room for one in any look.
    @Test func bubblesKeepNoRoomForATime() throws {
        let message = ChatMessage(id: "m1", role: .user, parts: [.text("Hello there")], timestamp: Date(timeIntervalSince1970: 1_760_000_000), rowId: 1)
        let reply = ChatMessage(id: "m2", role: .assistant, parts: [.text("Hi")], timestamp: Date(timeIntervalSince1970: 1_760_000_900), rowId: 2)
        let input = ChatRowBuilder.Input(messages: [message, reply], isRunning: false, botName: "Ivy", expanded: [], scope: "test|ivy|look")
        func bubbles(_ set: ThemeSet) throws -> (mine: BubbleLayout, reply: BubbleLayout, style: ChatStyle) {
            try ThemeTable.$testSet.withValue(set) {
                let style = ChatStyle.make(category: .large)
                let rows = ChatRowBuilder.build(input).filter(\.isBubble)
                try #require(rows.count == 2)
                guard case .bubble(let mine) = TextLayout.make(rows[0], width: 402, style: style).content,
                      case .bubble(let reply) = TextLayout.make(rows[1], width: 402, style: style).content else {
                    throw CancellationError()
                }
                return (mine, reply, style)
            }
        }
        for set in [look(), ThemeResolver.resolve(.default)] {
            let res = try bubbles(set)
            #expect(res.mine.timeText == nil, "no time on your own message")
            #expect(res.reply.timeText == nil, "no time on replies")
            let words = try #require(res.mine.blocks.first?.frame)
            #expect(abs(res.mine.frame.height - (words.height + 2 * ChatMetrics.bubblePadV)) <= 1, "one line of text plus padding, no extra row")
            #expect(abs(res.mine.frame.width - (words.width + 2 * ChatMetrics.bubblePadH)) <= 1, "no gap kept for a time on the right")
            let text = ceil(("Hello there" as NSString).size(withAttributes: [.font: res.style.body]).width)
            #expect(abs(res.mine.frame.width - (text + 2 * ChatMetrics.bubblePadH)) <= 2, "the bubble is as wide as its words")
        }
    }

    /// Fresh installations and old native skin settings use the same adaptive palette.
    @MainActor @Test func freshThemeAndRetiredIOSUsePaletteTint() {
        let suite = UserDefaults(suiteName: "hqn.theme.tests.tint")!
        suite.removePersistentDomain(forName: "hqn.theme.tests.tint")
        let fresh = ThemeStore(defaults: suite).load()
        #expect(fresh.skinID == SkinCatalog.defaultID)
        #expect(!Theme.isStandard(fresh))
        #expect(!Theme.isStandard(ThemeState(skinID: SkinCatalog.iosID)))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        Theme.shared.adopt(window)
        let traits = window.traitCollection
        let tint = window.tintColor.resolvedColor(with: traits)
        #expect(tint == InkBotPalette.tintText.resolvedColor(with: traits))
        var picked = ThemeState.default
        picked.skinID = "github"
        #expect(!Theme.isStandard(picked))
        var lookOn = ThemeState.default
        lookOn.desktopLook = true
        #expect(!Theme.isStandard(lookOn))
    }

    /// One Color per token while the theme stays the same, so a body run hands SwiftUI equal colours.
    @MainActor @Test func themedColoursAreEqualWithinAGeneration() {
        #expect(Color.inkBotPage == Color.inkBotPage)
        #expect(Color.inkBotLabel2 == Color.inkBotLabel2)
        #expect(Color.inkBotPage != Color.inkBotLabel)
    }

    /// A glass panel goes solid with 4 pt corners in the look and gets its own glass and corners back after it.
    @MainActor @Test func aGlassPanelComesBackExactly() {
        let window = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let panel = UIVisualEffectView(effect: UIGlassEffect())
        panel.frame = CGRect(x: 10, y: 10, width: 200, height: 44)
        panel.cornerConfiguration = .capsule()
        panel.layer.cornerRadius = 22
        let before = String(describing: panel.cornerConfiguration)
        window.addSubview(panel)
        ThemeTable.$testSet.withValue(look()) {
            ThemeChrome.solidify(panel)
            #expect(panel.effect == nil, "no glass in the look")
            #expect(panel.layer.cornerRadius == 4 && panel.layer.borderWidth == 1)
            #expect(String(describing: panel.cornerConfiguration) != before)
            // The owner gives it glass again while the look is on: still solid after the next pass.
            panel.effect = UIGlassEffect()
            ThemeChrome.solidify(panel)
            #expect(panel.effect == nil)
        }
        ThemeTable.$testSet.withValue(ThemeResolver.resolve(.default)) {
            ThemeChrome.solidify(panel)
            #expect(panel.effect is UIGlassEffect, "the glass is back")
            #expect(panel.layer.cornerRadius == 22 && panel.layer.borderWidth == 0)
            #expect(String(describing: panel.cornerConfiguration) == before, "and its own corners")
            ThemeChrome.solidify(panel)
            #expect(panel.effect is UIGlassEffect, "a second pass with the look off changes nothing")
        }
    }

    /// Only lists the app made are rebuilt on a theme change.
    @MainActor @Test func onlyTheAppsOwnListsAreReloaded() {
        let layout = UICollectionViewFlowLayout()
        let foreign = UICollectionView(frame: .zero, collectionViewLayout: layout)
        #expect(!ThemeChrome.isAppList(foreign, dataSource: nil, delegate: nil))
        #expect(!ThemeChrome.isAppList(foreign, dataSource: NSObject(), delegate: NSObject()), "SwiftUI's and the system's lists")
        let owner = ThemeSettingsController(services: nil)          // any object of the app's own
        #expect(ThemeChrome.isAppList(foreign, dataSource: nil, delegate: owner))
        #expect(ThemeChrome.isAppList(foreign, dataSource: owner, delegate: nil))
    }

    /// Where the Desktop Look is not offered a stored switch reads as off and cannot be turned on.
    @Test func theLookCanBeWithheld() {
        let name = "hqn.theme.tests.gate"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        ThemeStore(defaults: suite).pick(skin: "github")
        ThemeStore(defaults: suite).setDesktopLook(true)
        ThemeStore(defaults: suite).setUIScale(150)
        #expect(ThemeStore(defaults: suite).load().desktopLook)
        let withheld = ThemeStore(defaults: suite, lookAllowed: false)
        #expect(!withheld.load().desktopLook)
        // [density] UI Scale is not the look's alone any more: it stays, in the iOS look.
        #expect(withheld.load().scale == 1.5 && withheld.load().skinID == SkinCatalog.defaultID, "scale survives migration")
        withheld.setDesktopLook(false)
        withheld.setDesktopLook(true)
        #expect(!ThemeStore(defaults: suite).load().desktopLook, "it cannot be turned on")
    }

    /// Dynamic `UIColor` providers used by SwiftUI (`Theme.inkSwitch`, `InkBotPalette`, `TaskPanel`, `MacDash`, etc.)
    /// must be `@Sendable` so SwiftUI's off-main rendering never traps under Swift 6's MainActor default isolation.
    @MainActor @Test func dynamicThemeColorsResolveOffMainThread() async throws {
        var colors: [UIColor] = [
            InkBotPalette.page, InkBotPalette.panePage, InkBotPalette.paneGroupedPage,
            InkBotPalette.drawer, InkBotPalette.navIcon, InkBotPalette.settingsField,
            InkBotPalette.settingsIcon, InkBotPalette.settingsChevron, InkBotPalette.settingsHint,
            InkBotPalette.settingsHair, InkBotPalette.toggleOn, InkBotPalette.toggleOff,
            InkBotPalette.groupedPage, InkBotPalette.card, InkBotPalette.plainPage,
            InkBotPalette.sheetPage, InkBotPalette.sheetCard, InkBotPalette.glassPane,
            InkBotPalette.solidSheetCard, InkBotPalette.glassInk2, InkBotPalette.glassCard,
            InkBotPalette.cardEdge, InkBotPalette.glassEdge, InkBotPalette.sheetCode,
            InkBotPalette.glassCode, InkBotPalette.cardNote,
            TaskPanel.fill, TaskPanel.band, TaskPanel.card,
            TodoInk.ready, DesktopFrost.whisperLine, DesktopFrost.tint(InkBotPalette.page),
            DesktopTabBar.selectionFill, DesktopTabBar.paperSelection, DesktopTabBar.hoverFill,
            MacDash.edge, MarketplaceHero.edge,
            DockFill.answers, DockFill.panel,
            PullRequestInk.text(.open), PullRequestInk.text(.merged),
        ]
        #if targetEnvironment(macCatalyst)
        colors.append(contentsOf: [
            MacSelection.sidebarSelected, MacSelection.sidebarUnfocused, MacSelection.sidebarPressed,
            MacSelection.accent, MacSelection.grey, MacSelection.unemphasized,
            MacHover.rowFill, MacHover.buttonFill, MacBotsRail.tileFill,
        ])
        #endif
        for skin in SkinCatalog.all {
            for desktop in [false, true] {
                let state = ThemeState(skinID: skin.id, desktopLook: desktop)
                ThemeTable.$testSet.withValue(ThemeResolver.resolve(state)) {
                    if let c = Theme.inkSwitch {
                        // Cached dynamic color: repeated reads within a generation return equal colors.
                        #expect(Theme.inkSwitch == c, "Theme.inkSwitch should stay stable for \(skin.id) desktop=\(desktop)")
                        colors.append(c)
                    }
                }
            }
        }
        #expect(colors.count > SkinCatalog.all.count)
        let batch = colors
        let resolved: Int = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let modes = [
                    UITraitCollection { $0.userInterfaceStyle = .light; $0.accessibilityContrast = .normal },
                    UITraitCollection { $0.userInterfaceStyle = .dark; $0.accessibilityContrast = .normal },
                    UITraitCollection { $0.userInterfaceStyle = .dark; $0.accessibilityContrast = .high },
                ]
                var count = 0
                for color in batch {
                    for traits in modes {
                        _ = color.resolvedColor(with: traits)
                    }
                    count += 1
                }
                cont.resume(returning: count)
            }
        }
        #expect(resolved == batch.count)
    }

    /// Live theme switching with `ThemeSettingsController`, `UIScaleRow`, and switches using
    /// `.inkBotInkSwitches()` + `MacSwitch` across all skins and both looks completes without crashing.
    @MainActor @Test func liveThemeSwitchWithTogglesAndThemePageDoesNotCrash() async throws {
        struct ToggleProbe: View {
            @State var on = true
            var body: some View {
                List {
                    Toggle("Test", isOn: $on)
                    MacSwitch(isOn: $on)
                }
                .inkBotGroupedPage()
                .listStyle(.insetGrouped)
            }
        }
        let window1 = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let nav = UINavigationController(rootViewController: ThemeSettingsController(services: nil))
        window1.rootViewController = nav
        window1.makeKeyAndVisible()

        let window2 = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window2.rootViewController = UIHostingController(rootView: InkBotScaledRoot(ToggleProbe()))
        window2.makeKeyAndVisible()

        let window3 = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window3.rootViewController = UIHostingController(rootView: InkBotScaledRoot(List { UIScaleRow(state: Theme.shared.state, symbol: "textformat.size") }))
        window3.makeKeyAndVisible()

        let saved = Theme.shared.state
        defer {
            window1.isHidden = true; window1.rootViewController = nil
            window2.isHidden = true; window2.rootViewController = nil
            window3.isHidden = true; window3.rootViewController = nil
            Theme.shared.setDesktopLook(saved.desktopLook)
        }
        let windows = [window1, window2, window3]
        for _ in 0..<2 {
            try await Task.sleep(for: .milliseconds(40))
            windows.forEach { $0.layoutIfNeeded() }
        }
        for desktop in [false, true] {
            Theme.shared.setDesktopLook(desktop)
            for style in [UIUserInterfaceStyle.light, .dark, .unspecified] {
                for window in windows {
                    window.overrideUserInterfaceStyle = style
                    window.updateTraitsIfNeeded()
                    window.layoutIfNeeded()
                }
                try await Task.sleep(for: .milliseconds(25))
                for window in windows where style != .unspecified {
                    let traits = window.traitCollection
                    let expected = ThemeTable.current.tokens(dark: style == .dark)
                    #expect(InkBotPalette.toggleOn.resolvedColor(with: traits) == expected.toggleOn.uiColor)
                    #expect(InkBotPalette.groupedPage.resolvedColor(with: traits) == expected.grouped.uiColor)
                }
            }
        }
        Theme.shared.setDesktopLook(false)
        try await Task.sleep(for: .milliseconds(40))
        windows.forEach { $0.layoutIfNeeded() }
    }
}
