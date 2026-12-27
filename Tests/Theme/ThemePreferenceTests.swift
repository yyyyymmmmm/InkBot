import Foundation
import Testing
@testable import InkBot

@Suite struct ThemePreferenceTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "hqn.theme.tests.\(UUID().uuidString)")!
    }

    @Test func retiringOldPreferencesIsReadOnlyUntilReset() {
        let suite = defaults()
        let store = ThemeStore(defaults: suite)
        suite.set("notion", forKey: ThemeStore.Key.skin)
        store.migrate()
        #expect(ThemeStore(defaults: suite).load().skinID == SkinCatalog.defaultID)
        #expect(suite.string(forKey: ThemeStore.Key.skin) == "notion")
        store.reset()
        #expect(store.load().skinID == SkinCatalog.defaultID)
        #expect(suite.object(forKey: ThemeStore.Key.skin) == nil)
    }

    @Test func lookPreviewsMatchTheSwitchWithoutChangingSelection() {
        let store = ThemeStore(defaults: defaults())
        for skin in SkinCatalog.all {
            store.pick(skin: skin.id)
            let native = store.load()
            let look = ThemeStore.previewLook(true, from: native, skinBeforeLook: nil)
            #expect(store.load() == native)
            store.setDesktopLook(true)
            #expect(look == store.load(), "\(skin.id) look")
            let previous = store.defaults.string(forKey: ThemeStore.Key.skinBeforeLook)
            #expect(ThemeStore.previewLook(false, from: look, skinBeforeLook: previous) == native)
            #expect(store.load() == look)
            store.setDesktopLook(false)
            #expect(store.load() == native, "\(skin.id) native")
        }
    }

    @Test func aLegacyDesktopHandOffCannotChangeThePaletteOrChatPreferences() {
        let suite = defaults()
        let store = ThemeStore(defaults: suite)
        #expect(!store.loadAppearance().plainReplies)
        store.setPlainReplies(true)
        store.setBubbleStyle(.glass)
        store.setMessageColour(.custom(0x237FFF))
        store.setBubbleCorners(7)
        store.migrate()
        store.pick(skin: "ios")
        store.pick(skin: "vscode")
        suite.set("ios", forKey: ThemeStore.Key.skinBeforeLook)
        store.setDesktopLook(true)
        #expect(store.load().skinID == SkinCatalog.defaultID)
        store.pick(skin: "paper")
        store.setDesktopLook(false)
        #expect(store.load().skinID == SkinCatalog.defaultID)
        #expect(!store.loadAppearance().appliedPlainReplies)
        #expect(store.load().messageColour == .custom(0x237FFF))
        #expect(store.load().bubbleStyle == .glass && store.load().bubbleCorners == 7)
    }

    @Test func appearanceSearchDoesNotIndexRetiredThemes() throws {
        let index = SettingsSearch.index()
        let mode = try #require(index.first { $0.id == "app:appearance" })
        #expect(!index.contains { $0.id == "app:theme" })
        #expect(!mode.keywords.isEmpty)
        for query in ["nous portal", "hermes portal", "nous", "Feather Blue", "gateway theme sync", "vscode"] {
            #expect(SettingsSearch.results(query, in: [mode]).isEmpty, "\(query)")
        }
        for query in ["白天", "夜间", "跟随系统"] {
            #expect(SettingsSearch.results(query, in: index).contains { $0.id == mode.id })
        }
    }
}
