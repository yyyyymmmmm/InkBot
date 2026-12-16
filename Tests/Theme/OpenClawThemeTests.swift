// Hermes and OpenClaw have independent selections in the same local palette catalog.

import Foundation
import Testing
@testable import HermesHQNative

private func defaults() -> UserDefaults {
    let name = "hqn.theme.openclaw.tests.\(UUID().uuidString)"
    let suite = UserDefaults(suiteName: name)!
    suite.removePersistentDomain(forName: name)
    return suite
}

@Suite struct OpenClawThemeTests {
    private let ids = ["featherBlue", "pineMist", "ios", "notion", "github", "codex", "claude", "vscode", "deepseek", "paper"]

    @Test func bothGatewaysOfferOnlyInkBotPalettes() {
        for side in ThemeSide.allCases {
            #expect(SkinCatalog.defaultID(for: side) == "featherBlue")
            #expect(SkinCatalog.list(for: side).map(\.id) == ids)
            #expect(SkinCatalog.offered(in: ThemeState(side: side)).map(\.id) == ids)
            for skin in side.skins {
                #expect(SkinCatalog.skin(skin.id, on: side) == skin)
                #expect(!skin.label.isEmpty)
                #expect(!skin.light.rendersDark && skin.dark?.rendersDark == true)
                for seeds in [skin.light, skin.dark].compactMap({ $0 }) {
                    #expect(seeds.foreground.contrast(with: seeds.background) >= 4.5, "\(skin.id) text reads")
                }
            }
        }
    }

    @Test func eachSideKeepsItsOwnPick() {
        let suite = defaults()
        let store = ThemeStore(defaults: suite)
        store.migrate()
        #expect(store.load().skinID == "featherBlue")
        store.pick(skin: "notion")
        store.setSide(.openClaw)
        #expect(store.load().skinID == "featherBlue")
        store.pick(skin: "deepseek")
        #expect(suite.string(forKey: ThemeStore.Key.openClawSkin) == "deepseek")
        #expect(suite.string(forKey: ThemeStore.Key.skin) == "notion")
        let restored = ThemeStore(defaults: suite)
        #expect(restored.load().skinID == "deepseek" && restored.load().side == .openClaw)
        restored.setSide(.hermes)
        #expect(restored.load().skinID == "notion")
        #expect(suite.object(forKey: ThemeStore.Key.side) == nil)
        restored.setSide(.openClaw)
        #expect(restored.load().skinID == "deepseek")
        restored.reset()
        #expect(restored.load().side == .openClaw && restored.load().skinID == "featherBlue")
        restored.setSide(.hermes)
        #expect(restored.load().skinID == "featherBlue")
    }

    @Test func legacyIdsAreMappedOnReadOnly() {
        let suite = defaults()
        let store = ThemeStore(defaults: suite)
        for side in ThemeSide.allCases {
            store.setSide(side)
            let key = ThemeStore.skinKey(for: side)
            store.pick(skin: "github")
            for retired in ["oc-claw", "oc-tide", "midnight", "inkbot", "invalid"] {
                store.pick(skin: retired)
                #expect(suite.string(forKey: key) == "github")
                #expect(SkinCatalog.skin(retired, on: side) == nil)
            }
            for (old, current) in [("oc-tide", side == .openClaw ? "github" : "featherBlue"),
                                   ("oc-phosphor", side == .openClaw ? "vscode" : "featherBlue"),
                                   ("inkbot", "featherBlue"), ("retired", "featherBlue"), ("midnight", "github")] {
                suite.set(old, forKey: key)
                let state = store.loadAppearance()
                #expect(state.skinID == current)
                #expect(state.skin.id == current)
                #expect(suite.string(forKey: key) == old)
            }
        }
    }

    @Test func lookPreviewsMatchTheSwitchWithoutChangingEitherSelection() {
        let store = ThemeStore(defaults: defaults())
        for side in ThemeSide.allCases {
            store.setSide(side)
            for skin in side.skins {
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
        store.setSide(.openClaw)
        store.pick(skin: "vscode")
        suite.set("ios", forKey: ThemeStore.Key.skinBeforeLook)
        store.setDesktopLook(true)
        #expect(store.load().skinID == "vscode")
        store.setSide(.hermes)
        #expect(store.load().skinID == "ios")
        store.pick(skin: "paper")
        store.setDesktopLook(false)
        #expect(store.load().skinID == "paper")
        store.setSide(.openClaw)
        #expect(store.load().skinID == "vscode")
        #expect(!store.loadAppearance().appliedPlainReplies)
        #expect(store.load().messageColour == .custom(0x237FFF))
        #expect(store.load().bubbleStyle == .glass && store.load().bubbleCorners == 7)
    }

    @Test func theLookIsNamedForTheSide() {
        #expect(ThemeSide.hermes.lookName == "Hermes Look" && ThemeSide.hermes.lookShortName == "Hermes")
        #expect(ThemeSide.openClaw.lookName == "OpenClaw Look" && ThemeSide.openClaw.lookShortName == "OpenClaw")
        #expect(ThemeSide(openClaw: true) == .openClaw && ThemeSide(openClaw: false) == .hermes)

        let hermes = SettingsSearch.appRows(for: .hermes)
        let openClaw = SettingsSearch.appRows(for: .openClaw)
        if ThemeFeature.desktopLook {
            #expect(hermes.first { $0.id == "app:desktop-look" }?.label == "Hermes Look")
            #expect(openClaw.first { $0.id == "app:desktop-look" }?.label == "OpenClaw Look")
            #expect(SettingsSearch.results("openclaw look", in: openClaw).map(\.id).contains("app:high-contrast"))
        }
        let themeWords = openClaw.first { $0.id == "app:theme" }?.keywords ?? []
        #expect(themeWords == SettingsSearch.themeKeywords)
        #expect(hermes.first { $0.id == "app:theme" }?.keywords == SettingsSearch.themeKeywords)
        #expect(openClaw.allSatisfy { !$0.keywords.contains("hermes look") })
    }

    /// [portal] A search on an OpenClaw gateway is run on that side's rows whatever side was saved last, so the Hermes
    /// side's theme names never find Theme there: "nous portal" matched it once Hermes Portal joined Nous in the list.
    @Test func aSearchIndexBuiltForOpenClawCarriesNoHermesThemeNames() throws {
        let index = SettingsSearch.index(side: .openClaw).filter(SettingsSearch.isAvailableOnOpenClaw)
        let theme = try #require(index.first { $0.id == "app:theme" })
        #expect(theme.keywords == SettingsSearch.openClawThemeKeywords)
        #expect(!theme.keywords.contains("nous") && !theme.keywords.contains("hermes portal"))
        for query in ["nous portal", "hermes portal", "nous"] {
            #expect(SettingsSearch.results(query, in: [theme]).isEmpty, "\(query)")
        }
        #expect(SettingsSearch.results("nous portal", in: index).isEmpty)
        #expect(SettingsSearch.results("theme", in: index).contains { $0.id == "app:theme" })
        #expect(!SettingsSearch.results("gateway theme sync", in: index).contains { $0.id == "app:theme" })
        let lookIndex = SettingsSearch.openClawIndex(connected: false, openClawLook: true)
        #expect(SettingsSearch.results("contour lines", in: lookIndex).map(\.id) == ["app:chat-background"])
        // Both sides use the same local palette catalog.
        let hermes = SettingsSearch.index(side: .hermes)
        for skin in SkinCatalog.inkBotThemes {
            for entries in [hermes, index] {
                #expect(SettingsSearch.results(skin.label, in: entries).contains { $0.id == "app:theme" })
            }
        }
        #expect(!SettingsSearch.results("gateway theme sync", in: hermes).contains { $0.id == "app:theme" })
    }
}
