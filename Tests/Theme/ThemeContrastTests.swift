import Foundation
import Testing
import UIKit
@testable import InkBot

/// UX study 2026-10-19 #95: iOS Increase Contrast turns the Desktop Look's High Contrast on; a picked skin says it keeps
/// its own colours; with the setting off nothing changes.
@Suite struct ThemeContrastTests {
    private func state(look: Bool, contrast: Bool = false, skin: String = "github") -> ThemeState {
        ThemeState(skinID: skin, desktopLook: look, highContrast: contrast, uiScalePercent: 100)
    }

    @Test func theLookCarriesItsHighContrastMixesForIncreaseContrast() {
        let off = ThemeResolver.resolve(state(look: true))
        let on = ThemeResolver.resolve(state(look: true, contrast: true))
        for dark in [false, true] {
            #expect(off.tokens(dark: dark, increaseContrast: true) == on.tokens(dark: dark))
            // Increase Contrast off: the owner-tuned colours, unchanged.
            #expect(off.tokens(dark: dark, increaseContrast: false) == off.tokens(dark: dark))
        }
        // The switch on already draws them; the iOS look carries none (the standard look has its own values).
        #expect(on.systemContrastLight == nil && on.systemContrastDark == nil)
        let ios = ThemeResolver.resolve(state(look: false))
        #expect(ios.systemContrastLight == nil && ios.tokens(dark: false, increaseContrast: true) == ios.tokens(dark: false))
    }

    @Test func theSwitchShowsWhyItIsOn() {
        let look = state(look: true)
        #expect(!ThemeContrast.switchOn(look, increaseContrast: false))
        #expect(ThemeContrast.switchOn(look, increaseContrast: true))
        #expect(ThemeContrast.switchNote(look, increaseContrast: true) == ThemeContrast.systemNote)
        #expect(ThemeContrast.switchNote(look, increaseContrast: false) == nil)
        #expect(ThemeContrast.switchNote(state(look: true, contrast: true), increaseContrast: true) == nil)
    }

    @Test func aPickedSkinSaysItKeepsItsColours() {
        #expect(ThemeContrast.skinGridNote(state(look: false), increaseContrast: true) == ThemeContrast.skinNote)
        #expect(ThemeContrast.skinGridNote(state(look: false), increaseContrast: false) == nil)
        #expect(ThemeContrast.skinGridNote(state(look: false, skin: SkinCatalog.defaultID), increaseContrast: true) == nil)
        #expect(ThemeContrast.skinGridNote(state(look: true), increaseContrast: true) == nil)
    }

    /// Check the resolved colours on the surfaces where they appear, including selected rows and the attachment menu.
    /// Only the iOS theme keeps the system's grouped page; every other current theme paints its own.
    @Test func detailsAndGlyphsReadAcrossBothThemeCatalogs() {
        for side in ThemeSide.allCases {
            for skin in side.skins {
                for (look, strong) in [(false, false), (true, false), (true, true)] {
                    let state = ThemeState(skinID: skin.id, desktopLook: look, highContrast: strong, side: side)
                    let set = ThemeResolver.resolve(state)
                    for dark in [false, true] {
                        let t = set.tokens(dark: dark)
                        let tag = "\(skin.id) dark=\(dark) look=\(look) highContrast=\(strong)"
                        let page = t.page.over(.white), grouped = t.grouped.over(.white)
                        #expect(Self.reads(t.meTime, on: t.meBubble.over(page)) >= 4.5, "\(tag) attachment details")
                        #expect(set.groupedPageIsSystem == (!look && skin.id == SkinCatalog.iosID), Comment(rawValue: tag))
                        let surfaces = [page, grouped, t.groupedCard.over(grouped), t.cellPressed.over(page), t.elevated.over(page), t.editor.over(page),
                                        t.botBubble.over(page), t.promptCard.over(page), t.decisionCard.over(page), t.sidebar.over(page)]
                        func check(_ role: String, _ ink: RGBA, on grounds: [RGBA], minimum: Double = 4.5) {
                            let weakest = grounds.map { Self.reads(ink, on: $0) }.min() ?? 0
                            #expect(weakest >= minimum, "\(tag) \(role) at \(weakest)")
                        }
                        check("label", t.label, on: surfaces)
                        let detailGrounds = [page, grouped, t.groupedCard.over(grouped), t.botBubble.over(page),
                                             t.promptCard.over(page), t.decisionCard.over(page), t.sidebar.over(page)]
                        check("detail", t.label2, on: look ? [page, grouped, t.groupedCard.over(grouped), t.botBubble.over(page), t.sidebar.over(page)] : detailGrounds)
                        if look {
                            check("detail on desktop surfaces", t.label2,
                                  on: [t.cellPressed.over(page), t.elevated.over(page), t.editor.over(page), t.promptCard.over(page), t.decisionCard.over(page)],
                                  minimum: 3)
                        }
                        check("glyph", t.label3, on: surfaces, minimum: strong ? 4.0 : 3)
                        if look {
                            check("muted", t.muted, on: [page], minimum: 2)
                        } else {
                            check("muted", t.muted, on: detailGrounds)
                        }
                        check("link", t.tintText, on: surfaces.filter { $0 != t.cellPressed.over(page) })
                        check("link on pressed", t.tintText, on: [t.cellPressed.over(page)], minimum: 4)
                        let semanticGrounds = look ? [grouped, t.groupedCard.over(grouped), t.cellPressed.over(page), t.elevated.over(page),
                                                      t.editor.over(page), t.promptCard.over(page), t.decisionCard.over(page), t.sidebar.over(page)]
                                                   : detailGrounds
                        check("red", t.red, on: semanticGrounds)
                        check("orange", t.orange, on: semanticGrounds)
                        check("green", t.green, on: semanticGrounds)
                        if look {
                            check("red on page and reply", t.red, on: [page, t.botBubble.over(page)], minimum: 4.3)
                            check("orange on page and reply", t.orange, on: [page, t.botBubble.over(page)], minimum: 4.3)
                            check("green on page and reply", t.green, on: [page, t.botBubble.over(page)], minimum: 4.3)
                        }
                    }
                }
            }
        }
    }

    // MARK: Desktop Look contrast across the current themes

    /// Every current theme in the Desktop Look, light and dark, with High Contrast off and on.
    private static let desktopLooks: [(name: String, tokens: ThemeTokens, dark: Bool, strong: Bool)] = SkinCatalog.all.flatMap { skin in
        [false, true].flatMap { strong in
            let set = ThemeResolver.resolve(ThemeState(skinID: skin.id, desktopLook: true, highContrast: strong, uiScalePercent: 100))
            return [false, true].map { dark in
                ("\(skin.id) \(dark ? "dark" : "light")\(strong ? " high contrast" : "")", set.tokens(dark: dark), dark, strong)
            }
        }
    }

    private static func reads(_ ink: RGBA, on ground: RGBA) -> Double { ink.over(ground).contrast(with: ground) }

    /// The surfaces words are written on, each as it shows (a card on its own page).
    private static func surfaces(_ t: ThemeTokens) -> [(name: String, colour: RGBA)] {
        let page = t.page.over(.white), grouped = t.grouped.over(.white)
        return [("the page", page), ("a page", grouped), ("a page's card", t.groupedCard.over(grouped)),
                ("a chat card", t.promptCard.over(page)), ("an ask card", t.decisionCard.over(page)), ("a boxed reply", t.botBubble.over(page)),
                ("the message bar", t.editor.over(page)), ("a menu", t.elevated.over(page)), ("the sidebar", t.sidebar.over(page))]
    }

    @Test func desktopWordsReadOnEverySurfaceTheyAreWrittenOn() {
        #expect(Self.desktopLooks.count == SkinCatalog.all.count * 4)
        for look in Self.desktopLooks {
            let t = look.tokens, page = t.page.over(.white)
            for surface in Self.surfaces(t) {
                for (name, ink) in [("label", t.label), ("tintText", t.tintText), ("statusWorking", t.statusWorking)] {
                    let ratio = Self.reads(ink, on: surface.colour)
                    #expect(ratio >= 4.5, "\(look.name): \(name) on \(surface.name) is \(ratio)")
                }
                #expect(Self.reads(t.label3, on: surface.colour) >= (look.strong ? 4.0 : 3.0),
                        "\(look.name): label3 on \(surface.name)")
            }
            for surface in Self.surfaces(t) where ["the page", "a page", "a page's card", "a boxed reply", "the sidebar"].contains(surface.name) {
                #expect(Self.reads(t.label2, on: surface.colour) >= 4.5, "\(look.name): label2 on \(surface.name)")
            }
            for surface in Self.surfaces(t) where ["a chat card", "an ask card", "the message bar", "a menu"].contains(surface.name) {
                #expect(Self.reads(t.label2, on: surface.colour) >= 3, "\(look.name): label2 on \(surface.name)")
            }
            #expect(Self.reads(t.muted, on: page) >= 2, "\(look.name): muted on the page")
            for surface in Self.surfaces(t) where !["the page", "a boxed reply"].contains(surface.name) {
                for (name, ink) in [("red", t.red), ("orange", t.orange), ("green", t.green)] {
                    #expect(Self.reads(ink, on: surface.colour) >= 4.5, "\(look.name): \(name) on \(surface.name)")
                }
            }
            // Your message's words and its time, on its box; a chosen row's title and its lines.
            let box = t.meBubble.over(page), pressed = t.cellPressed.over(page)
            for (name, ink) in [("label", t.label), ("label2", t.label2), ("tintText", t.tintText)] {
                #expect(Self.reads(ink, on: box) >= 4.5, "\(look.name): \(name) on your message")
            }
            #expect(Self.reads(t.label3, on: box) >= 3 && Self.reads(t.muted, on: box) >= 2, "\(look.name): details on your message")
            #expect(Self.reads(t.meText, on: box) >= 4.5 && Self.reads(t.meTime, on: box) >= 4.5, "\(look.name): your message")
            #expect(Self.reads(t.label, on: pressed) >= 4.5 && Self.reads(t.label2, on: pressed) >= 4.5,
                    "\(look.name): words on a chosen row")
            #expect(Self.reads(t.label3, on: pressed) >= (look.strong ? 4.0 : 3.0), "\(look.name): glyphs on a chosen row")
            // Plain code on its card, the Recommended tag on its chip, the ink on a filled control.
            let code = t.codeFillOnBubble.over(t.botBubble.over(page))
            #expect(Self.reads(t.codeText, on: code) >= 4.5 && Self.reads(t.codeText, on: t.codeFill.over(page)) >= 4.5, "\(look.name): code")
            let chip = t.decisionTagBg.over(t.decisionCard.over(page))
            #expect(Self.reads(t.decisionTagFg, on: chip) >= 4.5, "\(look.name): the tag on its chip")
            #expect(Self.reads(t.onTint, on: t.tint.over(page)) >= 4.5, "\(look.name): the ink on the tint")
            #expect(Self.reads(t.onTintFill, on: t.tintFill.over(page)) >= 4.5, "\(look.name): the ink on a filled control")
        }
    }

    /// Glyphs and tabs keep their floors, and the typing line is never fainter than the resting line.
    @Test func desktopGlyphsTabsAndLinesKeepTheirFloors() {
        for look in Self.desktopLooks {
            let t = look.tokens, page = t.page.over(.white), bar = t.editor.over(page)
            #expect(Self.reads(t.composerGlyph, on: bar) >= 3, "\(look.name): the bar's glyphs")
            #expect(Self.reads(t.caret, on: bar) >= 3, "\(look.name): the caret")
            for ground in [t.sidebar.over(page), t.elevated.over(page), page] {
                #expect(Self.reads(t.tabIdle, on: ground) >= 3, "\(look.name): idle tab")
                #expect(Self.reads(t.tabSelected, on: ground) >= 3.2, "\(look.name): picked tab")
                #expect(t.tabSelected.over(ground).labDistance(to: t.tabIdle.over(ground)) >= 12,
                        "\(look.name): the picked tab stands out")
            }
            let rest = t.composerRestLine
            #expect(rest == t.strokeSecondary, "\(look.name): the resting line is the secondary stroke")
            #expect(Self.reads(t.composerBorder, on: bar) >= Self.reads(rest, on: bar), "\(look.name): typing is never fainter than rest")
            #expect(Self.reads(t.composerBorder, on: page) >= Self.reads(rest, on: page), "\(look.name): nor against the page")
            if look.strong {
                #expect(Self.reads(t.meBorder, on: page) >= 1.5, "\(look.name): your message's rim")
                #expect(Self.reads(rest, on: bar) >= 1.2 && Self.reads(t.composerBorder, on: bar) >= 2.5,
                        "\(look.name): the bar's lines")
                #expect(Self.reads(t.composerBorder, on: bar) > Self.reads(t.strokePrimary, on: bar),
                        "\(look.name): typing leads every line")
            }
        }
    }

    /// Code uses the shared GitHub colours, adjusted only until each kind reads at 4.5:1 on the code card.
    @MainActor @Test func desktopCodeColoursReadOnTheCodeCard() {
        let colours: [(name: String, colour: UIColor)] = [
            ("comment", SyntaxPalette.comment), ("keyword", SyntaxPalette.keyword),
            ("string", SyntaxPalette.string), ("constant", SyntaxPalette.constant),
            ("entity", SyntaxPalette.entity), ("function", SyntaxPalette.function),
            ("tag", SyntaxPalette.tag), ("invalid", SyntaxPalette.invalid),
        ]
        #expect(SyntaxPalette.command == SyntaxPalette.function)
        func rgba(_ colour: UIColor, _ traits: UITraitCollection) -> RGBA {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            colour.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            return RGBA(unit: Double(r), Double(g), Double(b), Double(a))
        }
        for skin in SkinCatalog.all {
            for strong in [false, true] {
                let set = ThemeResolver.resolve(ThemeState(skinID: skin.id, desktopLook: true, highContrast: strong, uiScalePercent: 100))
                ThemeTable.$testSet.withValue(set) {
                    for dark in [false, true] {
                        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
                        let t = set.tokens(dark: dark)
                        let card = t.codeFillOnBubble.over(t.botBubble.over(t.page.over(.white)))
                        for kind in colours {
                            let got = rgba(kind.colour, traits)
                            let name = "\(skin.id) \(dark ? "dark" : "light")\(strong ? " high contrast" : "") \(kind.name)"
                            #expect(got.contrast(with: card) >= 4.5 - 0.01, "\(name) is \(got.contrast(with: card)) on the code card")
                        }
                    }
                }
            }
        }
    }

    #if targetEnvironment(macCatalyst)
    /// On the Mac, only the iOS theme keeps the neutral shell. Feather Blue and picked themes
    /// take their frame, reply frost and canvas seam from their own palette.
    @MainActor @Test func theMacShellFollowsTheCurrentTheme() {
        func rgba(_ colour: UIColor, _ traits: UITraitCollection) -> RGBA {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            colour.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            return RGBA(unit: Double(r), Double(g), Double(b), Double(a))
        }
        func same(_ a: RGBA, _ b: RGBA) -> Bool {
            abs(a.r - b.r) < 0.5 / 255 && abs(a.g - b.g) < 0.5 / 255 && abs(a.b - b.b) < 0.5 / 255 && abs(a.a - b.a) < 0.002
        }
        func grey(_ level: Double, _ alpha: Double) -> RGBA { RGBA(level, level, level, alpha) }
        let lightTraits = UITraitCollection(userInterfaceStyle: .light), darkTraits = UITraitCollection(userInterfaceStyle: .dark)

        ThemeTable.$testSet.withValue(ThemeResolver.resolve(ThemeState(skinID: SkinCatalog.iosID))) {
            #expect(same(rgba(MacGlassShell.fallbackShellColor, lightTraits), grey(245, 1)))
            #expect(same(rgba(MacGlassShell.fallbackShellColor, darkTraits), grey(14, 1)))
            #expect(same(rgba(MacGlassShell.glassVeilColor, lightTraits), grey(245, 0.92)))
            #expect(same(rgba(MacGlassShell.glassVeilColor, darkTraits), grey(14, 0.8)))
            #expect(same(rgba(MacGlassShell.replyFrostColor, lightTraits), grey(247, 0.92)))
            #expect(same(rgba(MacGlassShell.replyFrostColor, darkTraits), grey(27, 0.80)))
            #expect(rgba(MacGlassShell.replyFrostEdge, lightTraits).a == 0)
            #expect(rgba(MacGlassShell.replyFrostEdge, darkTraits).a == 0)
            #expect(same(rgba(MacGlassShell.canvasBaseColor, lightTraits), grey(255, 1)))
            #expect(same(rgba(MacGlassShell.canvasBaseColor, darkTraits), grey(22, 1)))
            #expect(same(rgba(MacGlassShell.canvasBorderColor, lightTraits), RGBA(28, 28, 28, 0.10)))
            #expect(same(rgba(MacGlassShell.canvasBorderColor, darkTraits), RGBA(245, 245, 245, 0.08)))
        }

        let feather = ThemeResolver.resolve(.default)
        ThemeTable.$testSet.withValue(feather) {
            #expect(same(rgba(MacGlassShell.fallbackShellColor, lightTraits), grey(240.975, 1)))
            #expect(same(rgba(MacGlassShell.fallbackShellColor, darkTraits), RGBA(9.8, 12.8, 18.8, 1)))
            #expect(same(rgba(MacGlassShell.glassVeilColor, lightTraits), grey(255, 0.56)))
            #expect(same(rgba(MacGlassShell.glassVeilColor, darkTraits), RGBA(14.9, 17.9, 23.9, 0.56)))
            #expect(same(rgba(MacGlassShell.canvasBaseColor, lightTraits), feather.light.page))
            #expect(same(rgba(MacGlassShell.canvasBaseColor, darkTraits), RGBA(22.55, 25.55, 31.55, 1)))
            for (traits, share) in [(lightTraits, 0.92), (darkTraits, 0.80)] {
                let tokens = feather.tokens(dark: traits.userInterfaceStyle == .dark)
                #expect(same(rgba(MacGlassShell.replyFrostColor, traits), tokens.botBubble.alpha(share)))
                #expect(same(rgba(MacGlassShell.replyFrostEdge, traits), tokens.strokeTertiary))
                #expect(same(rgba(MacGlassShell.canvasBorderColor, traits), tokens.strokeSecondary))
            }
            #expect(!MacGlassShell.clearCanvas(lightTraits) && !MacGlassShell.clearCanvas(darkTraits))
        }

        let github = ThemeResolver.resolve(ThemeState(skinID: "github", desktopLook: false, highContrast: false, uiScalePercent: 100))
        ThemeTable.$testSet.withValue(github) {
            for (traits, share) in [(lightTraits, 0.92), (darkTraits, 0.80)] {
                let tokens = github.tokens(dark: traits.userInterfaceStyle == .dark)
                #expect(same(rgba(MacGlassShell.replyFrostColor, traits), tokens.botBubble.alpha(share)), "a picked skin's reply frost")
                #expect(same(rgba(MacGlassShell.replyFrostEdge, traits), tokens.strokeTertiary), "its whisper hairline")
                #expect(same(rgba(MacGlassShell.canvasBorderColor, traits), tokens.strokeSecondary), "its card's seam")
            }
            #expect(same(rgba(MacGlassShell.canvasBaseColor, lightTraits), github.light.page))
            #expect(same(rgba(MacGlassShell.canvasBaseColor, darkTraits), RGBA(15.55, 19.55, 25.55, 1)))
            #expect(!MacGlassShell.clearCanvas(lightTraits) && !MacGlassShell.clearCanvas(darkTraits))
        }
    }

    @Test func macGlassShellClearsWindowAppearanceInSystemMode() {
        #expect(MacGlassShell.nsAppearanceName(for: .unspecified) == nil)
        #expect(MacGlassShell.nsAppearanceName(for: .light) == "NSAppearanceNameAqua")
        #expect(MacGlassShell.nsAppearanceName(for: .dark) == "NSAppearanceNameDarkAqua")
    }

    @MainActor @Test func macNavigationBarPinFollowsAppearanceChanges() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let root = UIViewController()
        let nav = UINavigationController(rootViewController: root)
        window.rootViewController = nav
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        window.updateTraitsIfNeeded()
        nav.view.layoutIfNeeded()
        nav.navigationBar.inkBotPinOwnStyle()
        #expect(nav.navigationBar.overrideUserInterfaceStyle == .dark)

        window.overrideUserInterfaceStyle = .light
        window.updateTraitsIfNeeded()
        UINavigationBar.inkBotSyncPinnedStyles(in: window)
        #expect(nav.navigationBar.overrideUserInterfaceStyle == .light)

        window.overrideUserInterfaceStyle = .dark
        window.updateTraitsIfNeeded()
        UINavigationBar.inkBotSyncPinnedStyles(in: window)
        #expect(nav.navigationBar.overrideUserInterfaceStyle == .dark)
    }
    #endif
}
