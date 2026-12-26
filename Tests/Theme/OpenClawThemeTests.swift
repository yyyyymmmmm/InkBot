// Both gateways use the same palette, including on devices with older per-gateway preferences.

import Foundation
import Testing
@testable import InkBot

private func defaults() -> UserDefaults {
    let name = "hqn.theme.openclaw.tests.\(UUID().uuidString)"
    let suite = UserDefaults(suiteName: name)!
    suite.removePersistentDomain(forName: name)
    return suite
}

@Suite struct OpenClawThemeTests {
    private let ids = ["featherBlue"]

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

    @Test func switchingGatewaysDoesNotReapplyOrRewriteOldSelections() {
        let suite = defaults()
        let store = ThemeStore(defaults: suite)
        suite.set("notion", forKey: ThemeStore.Key.skin)
        suite.set("deepseek", forKey: ThemeStore.Key.openClawSkin)
        store.migrate()
        for side in [ThemeSide.hermes, .openClaw, .hermes, .openClaw] {
            store.setSide(side)
            let restored = ThemeStore(defaults: suite).load()
            #expect(restored.side == side && restored.skinID == SkinCatalog.defaultID)
            #expect(suite.string(forKey: ThemeStore.Key.openClawSkin) == "deepseek")
            #expect(suite.string(forKey: ThemeStore.Key.skin) == "notion")
            if side == .hermes { #expect(suite.object(forKey: ThemeStore.Key.side) == nil) }
        }
        store.reset()
        #expect(store.load().side == .openClaw && store.load().skinID == SkinCatalog.defaultID)
        #expect(suite.object(forKey: ThemeStore.Key.openClawSkin) == nil)
        #expect(suite.object(forKey: ThemeStore.Key.skin) == nil)
    }

    @Test func legacyIdsAreMappedOnReadOnly() {
        let suite = defaults()
        let store = ThemeStore(defaults: suite)
        for side in ThemeSide.allCases {
            store.setSide(side)
            let key = ThemeStore.skinKey(for: side)
            for retired in ["oc-claw", "oc-tide", "oc-phosphor", "midnight", "inkbot", "invalid"] {
                suite.set(retired, forKey: key)
                let state = store.loadAppearance()
                #expect(state.skinID == SkinCatalog.defaultID && state.skin.id == SkinCatalog.defaultID)
                #expect(suite.string(forKey: key) == retired)
                store.pick(skin: SkinCatalog.defaultID)
                store.pick(skin: retired)
                #expect(suite.string(forKey: key) == SkinCatalog.defaultID)
                #expect(SkinCatalog.skin(retired, on: side) == nil)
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
        #expect(store.load().skinID == SkinCatalog.defaultID)
        store.setSide(.hermes)
        #expect(store.load().skinID == SkinCatalog.defaultID)
        store.pick(skin: "paper")
        store.setDesktopLook(false)
        #expect(store.load().skinID == SkinCatalog.defaultID)
        store.setSide(.openClaw)
        #expect(store.load().skinID == SkinCatalog.defaultID)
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
        let modeWords = openClaw.first { $0.id == "app:appearance" }?.keywords ?? []
        #expect(!modeWords.isEmpty)
        #expect(hermes.first { $0.id == "app:appearance" }?.keywords == modeWords)
        #expect(openClaw.allSatisfy { !$0.keywords.contains("hermes look") })
    }

    @Test func neitherGatewayIndexesRetiredThemes() throws {
        let claw = SettingsSearch.index(side: .openClaw).filter(SettingsSearch.isAvailableOnOpenClaw)
        for index in [SettingsSearch.index(side: .hermes), claw] {
            let mode = try #require(index.first { $0.id == "app:appearance" })
            #expect(!index.contains { $0.id == "app:theme" })
            for query in ["nous portal", "hermes portal", "nous", "Feather Blue", "gateway theme sync", "vscode"] {
                #expect(SettingsSearch.results(query, in: [mode]).isEmpty, "\(query)")
            }
            for query in ["白天", "夜间", "跟随系统"] {
                #expect(SettingsSearch.results(query, in: index).contains { $0.id == mode.id })
            }
        }
        #expect(SettingsSearch.results("nous portal", in: claw).isEmpty)
        let lookIndex = SettingsSearch.openClawIndex(connected: false, openClawLook: true)
        #expect(SettingsSearch.results("contour lines", in: lookIndex).map(\.id) == ["app:chat-background"])
    }
}
