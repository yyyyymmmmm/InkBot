import Testing
import UIKit
@testable import InkBot

@MainActor struct InkBotNavigationUnitTests {
    @Test func stableTabTagsHideLegacyMenuAndPreserveStacks() throws {
        let app = TabRecordingServices()
        app.account = GatewayAccount(id: UUID().uuidString, baseURL: URL(string: "https://example.com")!,
                                     kind: .password, username: nil, label: "Demo")
        let tabs = MainTabController(services: app) { _ in UIViewController() }
        let lists = tabs.builtTabs
        let tools = [2, 3, 4].map { tag in
            let nav = UINavigationController(rootViewController: UIViewController())
            nav.tabBarItem = UITabBarItem(title: String(tag), image: nil, tag: tag)
            return nav
        }
        tabs.setViewControllers(lists + tools, animated: false)
        #if !targetEnvironment(macCatalyst)
        #expect(tabs.viewControllers?.map { $0.tabBarItem.tag } == [1, 0, 2, 3])
        #expect(tabs.controller(for: .more) == nil)
        #endif
        let sessions = try #require(tabs.listStack(.sessions))
        let bots = try #require(tabs.listStack(.bots))
        #expect(sessions !== bots)
        #expect(sessions.viewControllers.first === tabs.sessionsViewController)
        #expect(bots.viewControllers.first === tabs.botsViewController)
        for tag in [1, 0, 2, 3, 0, 1] {
            let target = try #require(tabs.placedTab(tagged: tag))
            tabs.show(target)
            #expect(tabs.selectedViewController === target)
        }
        #expect(tabs.listStack(.sessions) === sessions)
        #expect(tabs.listStack(.bots) === bots)
    }

    @Test func retiredBackgroundRemainsStoredButCannotRecolorAPage() throws {
        let suite = "appearance-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ThemeStore(defaults: defaults)
        let colors = AppearanceColors(paper: .soft)
        store.setColors(colors)
        var state = store.load()
        #expect(state.colors == colors)
        let set = ThemeResolver.resolve(state)
        let standard = ThemeResolver.resolve(.default)
        #expect(set.light == standard.light && set.dark == standard.dark)
        #expect(!set.groupedPageIsSystem)
        for palette in [set.light, set.dark] {
            #expect(palette.label.contrast(with: palette.botBubble.over(palette.page)) >= 4.5)
            #expect(palette.meText.contrast(with: palette.meBubble.over(palette.page)) >= 4.5)
        }
        state.desktopLook = true
        let desktop = ThemeResolver.resolve(state)
        state.colors = AppearanceColors()
        #expect(desktop.light == ThemeResolver.resolve(state).light)
        store.reset()
        #expect(store.load().colors == AppearanceColors())
    }

    @Test func themeControlsFollowThePaletteOnBothSides() {
        let ids = ["featherBlue"]
        for side in ThemeSide.allCases {
            let choices = SkinCatalog.offered(in: ThemeState(side: side))
            #expect(choices.map(\.id) == ids)
            for skin in choices {
                let set = ThemeResolver.resolve(ThemeState(skinID: skin.id, side: side))
                for (mode, colors) in [("light", set.light), ("dark", set.dark)] {
                    let tag = "\(side) \(skin.id) \(mode)"
                    let page = colors.page.over(.white)
                    let card = colors.groupedCard.over(colors.grouped.over(page))
                    let button = colors.tintFill.over(page)
                    #expect(colors.tabSelected.over(page).contrast(with: page) >= 3, "\(tag) tab")
                    #expect(colors.onTintFill.over(button).contrast(with: button) >= 4.5, "\(tag) send")
                    #expect(colors.label.over(card).contrast(with: card) >= 4.5, "\(tag) card")
                    #expect(colors.tintText.over(page).contrast(with: page) >= 4.5, "\(tag) link")
                }
            }
        }
    }

    @Test func themeChangesKeepReplyBubblesOnAndIgnoreRetiredOverrides() throws {
        let suite = "appearance-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ThemeStore(defaults: defaults)
        #expect(store.loadAppearance().skinID == "featherBlue")
        #expect(!store.loadAppearance().plainReplies)
        store.setMessageColour(.custom(0x175696))
        store.setColors(AppearanceColors(paper: .soft))
        for side in ThemeSide.allCases {
            store.setSide(side)
            for plain in [true, false] {
                store.setPlainReplies(plain)
                for skin in SkinCatalog.inkBotThemes {
                    store.pick(skin: skin.id)
                    let current = ThemeStore(defaults: defaults).loadAppearance()
                    #expect(current.skinID == skin.id && current.side == side)
                    #expect(!current.plainReplies && !current.appliedPlainReplies)
                    #expect(store.load().plainReplies == plain)
                    #expect(current.messageColour == .theme && current.colors.paper == .theme)
                    let expected = ThemeResolver.resolve(ThemeState(skinID: skin.id, side: side))
                    let actual = ThemeResolver.resolve(current)
                    #expect(actual.light.meBubble == expected.light.meBubble)
                    #expect(actual.dark.meBubble == expected.dark.meBubble)
                    #expect(actual.light.botBubble == expected.light.botBubble)
                    #expect(actual.dark.botBubble == expected.dark.botBubble)
                }
            }
        }
        #expect(store.load().messageColour == .custom(0x175696))
        #expect(store.load().colors.paper == .soft)
    }

    @Test func customMessageColorOnlyChangesTheOutgoingBubble() {
        var state = ThemeState()
        let standard = ThemeResolver.resolve(state)
        state.messageColour = .face(0x175696)
        let custom = ThemeResolver.resolve(state)
        #expect(custom.light.meBubble == RGBA(hex: 0x175696))
        #expect(custom.light.botBubble == standard.light.botBubble)
        #expect(custom.dark.botBubble == standard.dark.botBubble)
        state.messageColour = .theme
        #expect(ThemeResolver.resolve(state).light.meBubble == standard.light.meBubble)
    }
}
