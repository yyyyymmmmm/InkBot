// desktoplook: one resolved colour set per mode, and the resolver that makes it from the theme state
// (spec 3x-desktoplook §4.3, §5.1, §5.5, §6). Pure and nonisolated; unit tested.

import Foundation

nonisolated struct ThemeTokens: Sendable, Hashable {
    var page: RGBA
    var label: RGBA
    var label2: RGBA
    var label3: RGBA
    var tint: RGBA
    var tintText: RGBA
    var onTint: RGBA
    var separator: RGBA
    var fill1: RGBA
    var fill2: RGBA
    var fill2OnPage: RGBA
    var fill3: RGBA
    var fill4: RGBA
    var cellPressed: RGBA
    var groupedCard: RGBA
    var lifted: RGBA
    var searchFill: RGBA
    var orange: RGBA
    var red: RGBA
    var alertRed: RGBA
    var green: RGBA
    var muted: RGBA
    var botBubble: RGBA
    /// [cards] A standalone card in the chat (a draft, approval, ask, question, order, product, offer, error, expanded
    /// tool or phone card): always lifted off `page` with a crisp border (`promptEdge`) so it stands out as its own
    /// actionable entity in every skin, look and mode.
    var promptCard: RGBA
    var promptEdge: RGBA
    /// [asks] Elevated decision-card surface (ask cards and draft cards): crisp white + soft shadow in light mode,
    /// distinct deep elevated tone in dark mode, with a fine hairline edge and a WCAG-checked `Recommended` badge pair.
    var decisionCard: RGBA
    var decisionEdge: RGBA
    var decisionTagBg: RGBA
    var decisionTagFg: RGBA
    var meBubble: RGBA
    var meText: RGBA
    var meTime: RGBA
    var codeFill: RGBA
    var codeFillOnBubble: RGBA
    var codeText: RGBA
    var grouped: RGBA
    var statusWorking: RGBA
    // Only drawn in the Desktop Look (the iOS look gives them sensible values so nothing reads an unset colour).
    /// Cards, the message bar, code: the desktop's editor surface.
    var editor: RGBA
    /// Floating panels and the docked tab bar in dark.
    var elevated: RGBA
    /// Sheets' page and the docked tab bar in light.
    var sidebar: RGBA
    var strokePrimary: RGBA
    var strokeSecondary: RGBA
    var strokeTertiary: RGBA
    /// Outline of your message box.
    var meBorder: RGBA
    /// Outline of the message bar (the Desktop Look's, while you type; at rest it takes strokeSecondary, or
    /// `composerRest` where a look names its own resting line).
    var composerBorder: RGBA
    /// The message bar's ☰, + and mic glyphs: label-2, the desktop's tertiary text in the Desktop Look.
    var composerGlyph: RGBA
    /// The message field's caret: the tint, the text colour in the Desktop Look (a desktop textarea's own caret).
    var caret: RGBA
    /// The active tab's icon and label colour (bottom tab bar): vivid accent at 3:1+ non-text contrast, guaranteed distinct from `tabIdle`.
    var tabSelected: RGBA
    /// A tab that is not picked.
    var tabIdle: RGBA
    /// A skin's own code colours, readable on its code card (nil: the GitHub colours, `SyntaxPalette`).
    var syntax: SyntaxColours? = nil
    /// A skin's own iOS look (`SkinOwnLook`), nil for the general rules and in the Desktop Look.
    var ownLook: SkinOwnLook? = nil
    /// [paper-icons] A row icon's tile in a skin that draws its icons in ink (`SkinOwnLook.iconTile`); clear otherwise.
    var iconTile: RGBA { ownLook?.iconTile ?? RGBA(unit: 0, 0, 0, 0) }
    /// [message-colour] The colour of the Mac's chosen row while a message colour is picked (owner 2026-11-11: the
    /// chosen row follows it); nil: the tint, as ever.
    var rowAccent: RGBA? = nil

    /// [message-colour] What the Mac's chosen row is tinted with (`MacSelection.accent`).
    var chosenRow: RGBA { rowAccent ?? tint }

    /// On near-white chat pages, lift asks and their receipts with neutral ink without changing draft cards,
    /// notification cards or the dividers inside an ask.
    struct AskSurface: Sendable, Hashable {
        let fill, edge, detail: RGBA
    }
    private(set) var lightAsk: AskSurface?
    var ask: AskSurface { lightAsk ?? AskSurface(fill: decisionCard, edge: decisionEdge, detail: label2) }

    /// Most skins can keep the question dock's ring. System tertiary labels can disappear on the card.
    var askMark: RGBA {
        ThemeMath.readable(label3, text: label, on: [ask.fill.over(page.over(.white))], ratio: 3)
    }

    mutating func resolveAskSurface(increasedContrast: Bool = false) {
        let ground = page.over(.white)
        guard ground.labL > 96, decisionCard.over(ground).labDistance(to: ground) < 5 else { return }
        let fill = label.alpha(0.08).over(ground)
        let edge = ThemeMath.readable(strokePrimary, text: label, on: [fill, ground], ratio: increasedContrast ? 4.5 : 3)
        lightAsk = AskSurface(fill: fill, edge: edge, detail: ThemeMath.readable(label2, text: label, on: [fill]))
        decisionTagFg = ThemeMath.readable(decisionTagFg, text: label, on: [decisionTagBg.over(fill), fill])
    }

    /// What a filled control is painted with (a switch that is on, a primary button, a picked segment, Send, a
    /// selection's ring and tick), and the ink on it. Words and glyphs on the page keep `tint` / `tintText`.
    var tintFill: RGBA { tint }
    var onTintFill: RGBA { onTint }
    /// A picked card's ring (a theme, a look, a background): the readable accent.
    var selectionRing: RGBA { tintText }
    /// The message bar's outline at rest.
    var composerRestLine: RGBA { strokeSecondary }

    /// A row's line under its title, and a section's name: the secondary ink.
    var detail: RGBA { label2 }
    var section: RGBA { label2 }

    /// A table card: Fill 4, with its header row Fill 4 again over it, unless High Contrast shades the header alone.
    var desktopTableHead: RGBA? = nil
    var tableBody: RGBA { ownLook == nil ? fill4 : RGBA(unit: 0, 0, 0, 0) }
    var tableHead: RGBA { ownLook?.tableHead ?? desktopTableHead ?? fill4 }
    /// The line round a reply's bubble in the iOS look: none unless a skin draws one.
    var replyEdge: RGBA { ownLook?.replyEdge ?? RGBA(unit: 0, 0, 0, 0) }

    // MARK: Interactive control & semantic wash tokens

    /// Resting surface of a secondary/neutral control (consistent across every skin and look).
    var control: RGBA { fill3 }
    /// Hovered control surface (a subtle lift over `control`, used on pointer-capable devices).
    var controlHover: RGBA { fill2 }
    /// Pressed/active control surface.
    var controlActive: RGBA { cellPressed }
    /// Soft tinted washes for semantic badges, banners, and status pills.
    var accentSoft: RGBA { tint.alpha(page.labL < 50 ? 0.18 : 0.12) }
    var successSoft: RGBA { green.alpha(page.labL < 50 ? 0.18 : 0.12) }
    var warningSoft: RGBA { orange.alpha(page.labL < 50 ? 0.18 : 0.12) }
    var dangerSoft: RGBA { red.alpha(page.labL < 50 ? 0.18 : 0.12) }
}

/// Light and dark tokens plus what is not colour.
nonisolated struct ThemeSet: Sendable, Hashable {
    var state: ThemeState
    var light: ThemeTokens
    var dark: ThemeTokens
    /// The skin has one look, drawn in both modes; `forcedDark` says which iOS appearance matches it.
    var forcedDark: Bool?
    /// [a11y] The Desktop Look's High Contrast mixes, for iOS Increase Contrast while the switch is off (nil otherwise:
    /// the switch already draws them, or the look is off).
    var systemContrastLight: ThemeTokens?
    var systemContrastDark: ThemeTokens?

    func tokens(dark wantsDark: Bool) -> ThemeTokens { wantsDark ? dark : light }

    /// Haze pairs a darker window frame with a lavender selection in both looks.
    /// Other skins keep the Mac's standard frame shading and selection rules.
    func macSidebarPalette(dark: Bool) -> (frame: RGBA, selection: RGBA)? {
        guard state.skinID == "factory-dark" else { return nil }
        let palette = state.skin.seeds(dark: dark)
        return (palette.sidebarBackground ?? palette.background, palette.accent)
    }

    /// The tokens to draw with: iOS Increase Contrast turns the Desktop Look's High Contrast on.
    func tokens(dark wantsDark: Bool, increaseContrast: Bool) -> ThemeTokens {
        guard increaseContrast, let strong = wantsDark ? systemContrastDark : systemContrastLight else { return tokens(dark: wantsDark) }
        return strong
    }

    /// The page behind grouped lists (More, Settings, forms, sheets) is iOS's own grouped grey: true for the app's
    /// standard look and the iOS System skin, which are exactly iOS there. Any other skin, and the Desktop Look,
    /// paint it themselves (`ThemeTokens.grouped`; the web's --ios-bg-grouped, phone-ios-tokens.css:18).
    /// The app's standard look: no skin picked and the Desktop Look off (the values of `ThemeResolver.base`).
    var isStandardLook: Bool { !state.desktopLook && SkinCatalog.usesNativeBase(state.skinID) }

    var groupedPageIsSystem: Bool {
        !state.desktopLook && state.colors.paper == .theme && SkinCatalog.usesNativeBase(state.skinID)
    }

    /// True when the user is on the iOS skin, so MacGlassShell keeps consistent outer-shell vibrancy and
    /// canvas tones across both looks.
    var isDefaultSkin: Bool {
        SkinCatalog.usesNativeBase(state.skinID)
    }

    /// The default skin's own literals are drawn (the neutral greys and whites kept at the call sites that have them).
    var usesDefaultNeutrals: Bool { isDefaultSkin }
}

nonisolated enum ThemeResolver {
    /// [mac-polish-1209] Owner, choice A (Mac only): on the iOS skin, the Desktop Look's lines
    /// and neutral fills are built from plain grey ink, as the iOS look's `base` does, instead of mixing in the accent;
    /// your message box loses its accent outline; the Desktop bar takes the page colour and a neutral hairline,
    /// still see-through (`InkBotPalette.barSurface`, `ListBarAppearance`; owner after 1630: keep the frost). Named skins keep their tint.
    /// It changes the Desktop Look's tokens (`desktop(...)`) only; the iOS look draws from `base`, which it leaves alone.
    #if targetEnvironment(macCatalyst)
    static let neutralStrokes = true
    #else
    static let neutralStrokes = false
    #endif

    static func resolve(_ state: ThemeState) -> ThemeSet {
        let skin = state.skin
        func tokens(_ dark: Bool, contrast: Bool) -> ThemeTokens {
            let seeds = skin.seeds(dark: dark)
            var t = state.desktopLook
                ? desktop(seeds, dark: dark, contrast: contrast, skinID: skin.id)
                : base(dark: dark)
            applyInkPalette(seeds, to: &t, dark: dark, desktop: state.desktopLook, contrast: contrast)
            paintMessage(&t, state.appliedMessageColour, dark: dark)
            if !state.desktopLook {
                applyPaper(state.colors.paper, to: &t, dark: dark)
                if !dark { t.resolveAskSurface() }
            }
            if let own = skin.syntax?.pick(dark) { t.syntax = syntax(own, on: t.codeFillOnBubble.over(t.botBubble.over(t.page.over(.white))), dark: dark) }
            return t
        }
        let forced: Bool? = skin.hasOneLook ? skin.light.rendersDark : nil
        var set = ThemeSet(state: state, light: tokens(false, contrast: state.highContrast), dark: tokens(true, contrast: state.highContrast),
                           forcedDark: forced)
        if ThemeContrast.followsSystem(state) {
            set.systemContrastLight = tokens(false, contrast: true)
            set.systemContrastDark = tokens(true, contrast: true)
        }
        return set
    }

    private static func applyPaper(_ paper: AppearanceColors.Paper, to t: inout ThemeTokens, dark: Bool) {
        switch paper {
        case .theme: return
        case .white: t.page = RGBA(hex: dark ? 0x101010 : 0xFFFFFF)
        case .soft: t.page = RGBA(hex: dark ? 0x191816 : 0xFBF9F4)
        case .gray: t.page = RGBA(hex: dark ? 0x212225 : 0xF1F2F5)
        }
        t.grouped = t.page
        t.tintText = ThemeMath.readable(t.tintText, text: t.label, on: [t.page, t.groupedCard])
        t.tabSelected = t.tintText
    }

    // MARK: The iOS look

    /// The default neutral palette (Sand-inspired 4-step achromatic surface ladder and 4-tier ink/hairline ramp).
    static func base(dark: Bool) -> ThemeTokens {
        func pick(_ light: RGBA, _ darkValue: RGBA) -> RGBA { dark ? darkValue : light }
        // Pure neutral base ink (#1C1C1C light, #F5F5F5 dark — never harsh #000/#FFF or cool blue-grey).
        let ink = pick(RGBA(hex: 0x1C1C1C), RGBA(hex: 0xF5F5F5))
        // 4-step pure neutral surface ladder:
        //   Light: sidebar #F5F5F5 -> pane #FFFFFF -> elevated #FFFFFF (hairline-separated)
        //   Dark:  sidebar #0E0E0E -> chrome #121212 -> pane #161616 -> elevated #1F1F1F
        let page = pick(RGBA(hex: 0xFFFFFF), RGBA(hex: 0x161616))
        let sidebar = pick(RGBA(hex: 0xF5F5F5), RGBA(hex: 0x0E0E0E))
        let elevated = pick(RGBA(hex: 0xF4F4F4), RGBA(hex: 0x1F1F1F))
        let groupedCard = pick(RGBA(hex: 0xF5F5F5), RGBA(hex: 0x1F1F1F))
        // 3-tier translucent hairline border ramp (Light 24/12/8%, Dark 22/10/6%).
        let strokePrimary = ink.alpha(dark ? 0.22 : 0.24)
        let strokeSecondary = ink.alpha(dark ? 0.10 : 0.12)
        let strokeTertiary = ink.alpha(dark ? 0.06 : 0.08)
        let separator = strokeSecondary
        // Calibrated blue accent family (Sand blue/2 light #126FD4: 5.0:1 white contrast; dark #4D9BFF).
        let tint = pick(RGBA(hex: 0x126FD4), RGBA(hex: 0x4D9BFF))
        let tintText = pick(RGBA(hex: 0x0B6DD3), RGBA(hex: 0x4D9BFF))
        let decisionCard = pick(RGBA(hex: 0xFFFFFF), RGBA(hex: 0x1F1F1F))
        let decisionEdge = strokeSecondary
        let decisionTagBg = tint.alpha(dark ? 0.16 : 0.10)
        let decisionGround = decisionCard.over(page)
        let decisionTagFg = ThemeMath.readable(tintText,
                                               text: dark ? .white : .black,
                                               on: [decisionTagBg.over(decisionGround), decisionGround], ratio: 4.5)
        let fill1 = ink.alpha(dark ? 0.16 : 0.14)
        let fill2 = ink.alpha(dark ? 0.12 : 0.10)
        let fill3 = ink.alpha(dark ? 0.08 : 0.07)
        let fill4 = ink.alpha(0.04)
        let botBubble = pick(RGBA(hex: 0xF2F2F2), RGBA(hex: 0x1F1F1F))
        let codeFill = pick(ink.alpha(0.04), RGBA(hex: 0x1A1A1A))
        return ThemeTokens(
            page: page, label: ink, label2: ink.alpha(dark ? 0.66 : 0.68), label3: ink.alpha(dark ? 0.48 : 0.50),
            tint: tint, tintText: tintText, onTint: .white,
            separator: separator,
            fill1: fill1,
            fill2: fill2,
            fill2OnPage: fill2.over(page),
            fill3: fill3,
            fill4: fill4,
            cellPressed: pick(RGBA(hex: 0xE5E5E5), RGBA(hex: 0x292929)),
            groupedCard: groupedCard, lifted: pick(RGBA(hex: 0xFFFFFF), RGBA(hex: 0x1F1F1F)),
            searchFill: ink.alpha(0.06),
            orange: pick(RGBA(hex: 0xAA6300), RGBA(hex: 0xE28600)), red: pick(RGBA(hex: 0xCD2834), RGBA(hex: 0xFF6463)),
            alertRed: pick(RGBA(hex: 0xE72E3B), RGBA(hex: 0xFF6463)),
            green: pick(RGBA(hex: 0x00854A), RGBA(hex: 0x00BA69)), muted: pick(RGBA(hex: 0x7A7A7A), RGBA(hex: 0x8C8C8C)),
            botBubble: botBubble,
            promptCard: botBubble,
            promptEdge: strokeSecondary,
            decisionCard: decisionCard,
            decisionEdge: decisionEdge,
            decisionTagBg: decisionTagBg,
            decisionTagFg: decisionTagFg,
            meBubble: pick(RGBA(hex: 0x126FD4), RGBA(hex: 0x116DD2)), meText: .white,
            meTime: pick(RGBA.white.alpha(0.85), RGBA.white.alpha(0.88)),
            codeFill: codeFill,
            codeFillOnBubble: dark ? codeFill : codeFill.over(botBubble),
            codeText: pick(RGBA(hex: 0x1C1C1C), RGBA(hex: 0xC8C8C8)),
            grouped: sidebar,
            statusWorking: pick(tintText, ink),
            editor: elevated, elevated: elevated, sidebar: sidebar,
            strokePrimary: strokePrimary, strokeSecondary: strokeSecondary, strokeTertiary: strokeTertiary,
            meBorder: RGBA(unit: 0, 0, 0, 0), composerBorder: strokePrimary, composerGlyph: ink.alpha(dark ? 0.64 : 0.66), caret: tint,
            tabSelected: tint, tabIdle: ink.alpha(dark ? 0.54 : 0.56))
    }

    /// Derive chrome, lists and controls from the same swatches as the conversation.
    private static func applyInkPalette(_ colors: SkinSeeds, to t: inout ThemeTokens, dark: Bool,
                                        desktop: Bool, contrast: Bool) {
        let page = colors.background
        let accent = colors.primary
        let ink = dark ? RGBA.white : RGBA.black
        let card = dark ? colors.card : page.mix(30, .white)
        let sidebar = colors.sidebarBackground ?? colors.muted
        let grouped = dark ? page : sidebar
        t.page = page
        t.sidebar = sidebar
        t.botBubble = colors.card
        t.meBubble = colors.userBubble ?? colors.secondary
        t.meText = colors.foreground
        t.meTime = ThemeMath.readable(colors.mutedForeground, text: ink, on: [t.meBubble])
        t.label = colors.foreground
        t.tint = accent
        t.onTint = bestOnTint(for: accent, page: page)
        t.tintText = colors.brand
        t.caret = t.tintText
        t.statusWorking = t.tintText
        let grounds = [page, card, grouped, sidebar, colors.card, t.meBubble]
        t.tabSelected = ThemeMath.readable(accent, text: ink, on: grounds)
        t.label2 = ThemeMath.readable(colors.mutedForeground, text: ink, on: grounds, ratio: desktop && contrast ? 7 : 4.5)
        t.tabIdle = t.label2
        t.green = ThemeMath.readable(RGBA(hex: dark ? 0x66D8AB : 0x10714C), text: ink, on: grounds)
        t.orange = ThemeMath.readable(RGBA(hex: dark ? 0xFFC477 : 0x905100), text: ink, on: grounds)
        t.red = ThemeMath.readable(colors.destructive, text: ink, on: grounds)
        // Retain the desktop's window, input and table materials.
        if desktop { return }
        t.grouped = grouped
        t.groupedCard = card
        t.editor = card
        t.lifted = card
        t.elevated = card
        t.promptCard = colors.card
        t.label3 = t.label.alpha(0.48)
        t.muted = t.label2
        let line = t.label.mix(70, accent)
        t.strokePrimary = line.alpha(dark ? 0.25 : 0.19)
        t.strokeSecondary = line.alpha(dark ? 0.17 : 0.12)
        t.strokeTertiary = line.alpha(0.08)
        t.separator = t.strokeSecondary.over(page)
        t.fill1 = line.alpha(0.18)
        t.fill2 = line.alpha(0.12)
        t.fill2OnPage = t.fill2.over(page)
        t.fill3 = line.alpha(0.08)
        t.fill4 = line.alpha(0.045)
        t.searchFill = t.fill3
        t.codeFill = t.fill4
        t.codeFillOnBubble = t.codeFill.over(t.botBubble)
        t.codeText = t.label
        t.composerBorder = t.strokePrimary
        t.composerGlyph = t.label2
        t.caret = t.tintText
        t.promptEdge = t.strokeSecondary
        t.decisionCard = card
        t.decisionEdge = t.strokeSecondary
        t.decisionTagBg = accent.alpha(dark ? 0.18 : 0.1)
        t.decisionTagFg = ThemeMath.readable(t.tintText, text: ink, on: [card, t.decisionTagBg.over(card)])
    }

    /// The desktop's chat surface (`--ui-bg-chrome`): the skin's background pulled toward a neutral
    /// (styles.css:297-301, context.tsx:210-216).
    static func chrome(_ seeds: SkinSeeds, dark: Bool) -> RGBA {
        seeds.background.mix(dark ? 74 : 92, dark ? RGBA(hex: 0x0D0D0E) : RGBA(hex: 0xF3F3F3))
    }

    /// Best black/white ink for controls filled with `tint`, preserving white-on-blue where requested.
    private static func bestOnTint(for tint: RGBA, page: RGBA, keepWhite: Bool = false) -> RGBA {
        if keepWhite { return .white }
        let ground = tint.over(page.over(.white))
        return RGBA.white.contrast(with: ground) >= RGBA.black.contrast(with: ground) ? .white : .black
    }

    /// [bubble-ink] How far a picked or bot colour is deepened for its white words: a little past 4.5:1, so a mid colour
    /// (sky, green, slate, orange, measured 4.52 on screen) is not on the line once drawn, and Glass and Tinted, which let
    /// some of the picture through, start with room (owner 2026-11-17: "The bot colors and text colors must always work
    /// well to be legible", then "Yes" to darkening them a touch).
    static let messageInk = 4.7

    /// [message-colour] Your messages in the colour picked on Chat Bubbles, over what the skin gave them. A named
    /// colour has its own light and dark shade; any other goes through the rule a skin's accent does (`ios`: brightened
    /// then deepened in dark). Either is deepened until white reads on it (`messageInk`), however light it starts.
    /// Graphite is the page's own grey with the page's text: a quiet pill, a step from the
    /// reply's bubble.
    static func paintMessage(_ t: inout ThemeTokens, _ colour: MessageColour, dark: Bool) {
        let start: RGBA
        switch colour {
        case .theme, .botFace:
            return
        case .face(let hex):
            // [face-colour] Exactly the face, light and dark, with white words (every face colour reads white at
            // 4.5:1). A colour that somehow doesn't (a face colour from a newer build's palette) goes through the
            // custom rule below instead, so the words always read.
            let face = RGBA(hex: hex)
            guard RGBA.white.contrast(with: face) >= 4.5 else {
                paintMessage(&t, .custom(hex), dark: dark)
                return
            }
            t.meBubble = face
            t.meText = .white
            t.meTime = RGBA.white.alpha(dark ? 0.88 : 0.85)
            t.rowAccent = face
            return
        case .custom(let hex):
            let seed = RGBA(hex: hex)
            if dark, seed.labL < 10 {
                // [bot-colour] Black (an ink face's chat) in dark: a deep charcoal in the skin's own hue  rather than neutral #5C5C5C, which read warm and washed out against cool dark surfaces
                // and voice memo cards (the owner, 2026-11-26).
                start = darkInkBubble(t)
                t.rowAccent = start.raisingL(to: 57)
            } else {
                start = dark ? seed.raisingL(to: 57).mix(75, .black) : seed
                t.rowAccent = dark ? seed.raisingL(to: 57) : seed
            }
        case .preset(let preset):
            guard let seed = preset.seed(dark: dark) else {
                // On a skin whose text is soft, the text goes toward plain black or white until it reads (as the
                // Desktop Look's box does).
                let ground = t.label.over(t.page).mix(dark ? 22 : 17, t.page)
                let strongest: RGBA = RGBA.white.contrast(with: ground) >= RGBA.black.contrast(with: ground) ? .white : .black
                var ink = t.label
                for keep in stride(from: 90.0, through: 0, by: -10) where ink.over(ground).contrast(with: ground) < 4.5 {
                    ink = t.label.mixOklab(keep, strongest)
                }
                t.meBubble = ground
                t.meText = ink
                t.meTime = ThemeMath.readable(t.label2, text: ink, on: ground, ratio: 3)
                // The chosen row is drawn see-through: a share of the text's colour comes out as the same soft grey.
                t.rowAccent = t.label.over(t.page).mix(38, t.page)
                return
            }
            start = seed
            // As a skin's accent in dark: the light shade brightened (the row is drawn see-through over the sidebar).
            // Blue is the app's own tint, so its row is exactly the row as it was.
            if preset == .blue {
                t.rowAccent = base(dark: dark).tint
            } else if let light = preset.seed(dark: false) {
                t.rowAccent = dark ? light.raisingL(to: 57) : light
            }
        }
        // [white-text] White words on every colour (owner 2026-11-17, picking from three drawn ways: "White text on every
        // face"): a light one (butter, rose, mint, a light custom pick) is deepened as far as white needs, where it used
        // to keep its colour with black words.
        var bubble = start
        var keep = 100.0
        while keep > 0, RGBA.white.contrast(with: bubble) < messageInk {
            keep -= 1
            bubble = start.mix(keep, .black)
        }
        t.meBubble = bubble
        t.meText = .white
        t.meTime = RGBA.white.alpha(dark ? 0.88 : 0.85)
    }

    /// [bot-colour] A near-black message colour (an ink face) in dark mode: `#3E3E3E` pure neutral charcoal on default
    /// dark (matching Sand's 18% ink over `#161616`), and a hue-matched step above the reply bubble on every other skin.
    static func darkInkBubble(_ t: ThemeTokens) -> RGBA {
        if t.page == RGBA(hex: 0x161616), t.botBubble == RGBA(hex: 0x1F1F1F) {
            return RGBA(hex: 0x3E3E3E)
        }
        let page = t.page.over(.white)
        let reply = t.botBubble.over(page)
        let ink = t.label.over(page)
        let base = reply.luminance > page.luminance ? reply : page.mix(90, ink)
        var keep = 88.0
        var bubble = base.mix(keep, ink)
        while keep > 50, bubble.labDistance(to: reply) < 8 {
            keep -= 2
            let next = base.mix(keep, ink)
            if RGBA.white.contrast(with: next) < messageInk { break }
            bubble = next
        }
        return bubble
    }

    /// A skin's code colours, each taken toward black (light) or white (dark) until it reads at 4.5:1 on the code card:
    /// Rosé Pine Dawn's gold is 1.9:1 there as published.
    static func syntax(_ colours: SyntaxColours, on ground: RGBA, dark: Bool) -> SyntaxColours {
        colours.map { ThemeMath.readable($0, text: dark ? .white : .black, on: ground) }
    }

    // MARK: The Desktop Look

    /// The desktop's own mixes mapped to the app's tokens, then High Contrast on top.
    static func desktop(_ seeds: SkinSeeds, dark: Bool, contrast: Bool, skinID: String = "") -> ThemeTokens {
        var t = base(dark: dark)
        let ink = seeds.foreground, accent = seeds.brand
        let neutralCard = dark ? RGBA(hex: 0x161618) : RGBA(hex: 0xFCFCFC)
        let page = chrome(seeds, dark: dark)
        let pageGround = page.over(.white)
        let lightTintTarget = seeds.sidebarBorder ?? seeds.border
        let darkLiftTarget = seeds.card.over(pageGround).labL > pageGround.labL ? seeds.card.mix(65, ink) : ink.mix(86, accent)
        let sidebar = steppedDesktopSidebar(seeds: seeds, page: page, ink: ink, dark: dark, skinID: skinID, minDelta: 3.2)
        var editor = seeds.card.mix(dark ? 38 : 22, neutralCard)
        if !contrast, editor.over(pageGround).labDistance(to: pageGround) < 2.8
            || (dark && editor.over(pageGround).labL <= pageGround.labL) {
            editor = steppedMenuSurface(candidate: editor, page: page, ink: ink, dark: dark, minDelta: 3.2,
                                        tintTarget: dark ? darkLiftTarget : lightTintTarget)
        }
        let rawElevated = seeds.popover.mix(dark ? 46 : 28, neutralCard)
        let elevated = steppedMenuSurface(candidate: rawElevated, page: page, ink: ink, dark: dark, minDelta: 4.0,
                                          tintTarget: dark ? darkLiftTarget : lightTintTarget)
        let textPrimary = ink.alpha(0.94), textSecondary = ink.alpha(0.74), textTertiary = ink.alpha(0.54)
        let textQuaternary = ink.alpha(0.36)
        func tinted(_ accentShare: Double, _ inkShare: Double) -> RGBA { accent.mix(accentShare, ink.faded(inkShare)) }
        // [mac-polish-1209] Choice A (Mac, `neutralStrokes`): the default skins' lines and neutral fills in plain
        // grey ink (`base`'s ramp), so no navy or periwinkle cast sits on the grey page. High Contrast keeps its own.
        let neutralGrey = neutralStrokes && !contrast
            && (SkinCatalog.usesNativeBase(skinID))
        let neutralInk = dark ? RGBA(hex: 0xF5F5F5) : RGBA(hex: 0x1C1C1C)
        func neutral(_ darkAlpha: Double, _ lightAlpha: Double) -> RGBA { neutralInk.alpha(dark ? darkAlpha : lightAlpha) }
        // [mac-polish-1209] Choice A's code cards, message box and reply cards (`editor`): grey ink over the chat's own
        // neutral canvas (22 dark, white light), opaque so a folded code card's fade still covers its last line, not the
        // skin's navy card (25,28,34 on that 22 in dark).
        if neutralGrey { editor = neutral(0.06, 0.04).over(dark ? RGBA(hex: 0x161616) : .white) }
        var strokePrimary = tinted(24, 10), strokeSecondary = tinted(16, 7), strokeTertiary = tinted(10, 5)
        if neutralGrey {
            strokePrimary = neutral(0.22, 0.24); strokeSecondary = neutral(0.10, 0.12); strokeTertiary = neutral(0.06, 0.08)
        }
        if !contrast, strokeSecondary.over(pageGround).contrast(with: pageGround) < 1.24 {
            strokeSecondary = boostStroke(strokeSecondary, on: pageGround, targetContrast: 1.26)
            if strokePrimary.over(pageGround).contrast(with: pageGround) < 1.38 {
                strokePrimary = boostStroke(strokePrimary, on: pageGround, targetContrast: 1.40)
            }
        }
        let bgTertiary = neutralGrey ? neutral(0.08, 0.07) : tinted(8, 5)
        let bgQuaternary = neutralGrey ? neutral(0.05, 0.05) : tinted(5, 4)
        var bgCard = neutralGrey ? neutral(0.04, 0.04) : tinted(4, 4)
        var rowActive = neutralGrey ? neutral(0.08, 0.07) : tinted(8, 5)
        var meBubble = dark ? (seeds.userBubble ?? seeds.popover).mix(46, neutralCard) : (seeds.userBubble ?? seeds.popover)
        var meBorder = seeds.userBubbleBorder ?? seeds.border
        // On default Dark Hermes Look, give user messages a subtle tinted fill matching Hermes Light's visual weight
        // instead of a hollow near-black box.
        if dark, !contrast, (SkinCatalog.usesNativeBase(skinID)) {
            meBubble = accent.mixOklab(16, page)
            meBorder = accent.mixOklab(46, page)
        }
        // Repair skins (such as Everforest) whose seed border equals the page background so the message box keeps an edge.
        let bubbleGround = meBubble.over(pageGround)
        if meBorder.over(pageGround).contrast(with: pageGround) < 1.15 &&
           meBorder.over(bubbleGround).contrast(with: bubbleGround) < 1.15 {
            meBorder = strokePrimary
        }
        // [mac-polish-1209] Choice A: your messages are fill only (no accent outline: they read as buttons).
        // In dark the fill is the filled blue bubble the iOS look draws (`base`), with white words, not the 16 % accent
        // tint, which without its outline read as a dim navy slab on the grey page. Light keeps its pale blue.
        if neutralGrey {
            meBorder = RGBA(unit: 0, 0, 0, 0)
            if dark { meBubble = RGBA(hex: 0x116DD2) }
        }
        var separator = strokeSecondary
        var fill1 = bgQuaternary
        var composerBorder = strokePrimary
        var desktopTableHead: RGBA? = nil
        var primaryLabel = textPrimary
        let label2Seed = textSecondary
        var label3 = textTertiary
        var tabIdle = textTertiary
        if contrast {
            strokePrimary = textPrimary.faded(18); strokeSecondary = textPrimary.faded(13); strokeTertiary = textPrimary.faded(10)
            separator = strokeTertiary
            let solidInk = textPrimary.over(page)
            editor = solidInk.mixOklab(dark ? 10 : 5, page)
            bgCard = editor
            // Keep High Contrast table headers distinct from reply bubbles (`editor`).
            desktopTableHead = solidInk.mixOklab(dark ? 18 : 11, page)
            fill1 = solidInk.mixOklab(12, page)
            rowActive = accent.mixOklab(dark ? 22 : 14, page)
            meBubble = accent.mixOklab(dark ? 28 : 13, page)
            meBorder = accent.mixOklab(dark ? 75 : 65, page)
            composerBorder = textPrimary.faded(50)
        }
        let editorGround = editor.over(pageGround)
        let elevatedGround = elevated.over(pageGround)
        let sidebarGround = sidebar.over(pageGround)
        // [sharp-hermes] Light grouped pages use the softly tinted `sidebar` canvas with crisp bright white/lifted
        // panes (`groupedCard`), reversing the dull grey-on-white look. Dark grouped pages keep `page` with lifted
        // skin-true `editor` panes.
        let grouped = dark ? page : sidebar
        let groupedGround = grouped.over(.white)
        let groupedCard: RGBA = dark
            ? editor
            : (pageGround.labL > 96.5 ? .white : RGBA.white.mix(78, pageGround))
        let groupedCardGround = groupedCard.over(groupedGround)
        let pressedGround = rowActive.over(pageGround)
        let anchor: RGBA = dark ? .white : .black
        primaryLabel = ThemeMath.readable(primaryLabel, text: anchor,
                                          on: [pageGround, groupedGround, groupedCardGround, editorGround, pressedGround], ratio: 4.5)
        let promptCard = liftedCard(page: page, ink: ink, label: primaryLabel, dark: dark, contrast: contrast)
        let promptGround = promptCard.over(pageGround)
        // Legible colours (desktop-look.ts:64-128): check against page, grouped, cards/replies, prompt cards, and tab bars.
        let surfaces = [pageGround, groupedGround, groupedCardGround, editorGround, promptGround, elevatedGround, sidebarGround, pressedGround]
        let accentText = ThemeMath.readable(ThemeMath.legible(source: accent, text: primaryLabel, page: page),
                                            text: primaryLabel, on: surfaces)
        var label2 = ThemeMath.legible(source: label2Seed, text: primaryLabel, page: page)
        if contrast {
            label2 = label2.mixOklab(65, primaryLabel)
            label3 = textTertiary.mixOklab(70, primaryLabel)
        }
        label2 = ThemeMath.readable(label2, text: primaryLabel, on: surfaces)
        label3 = ThemeMath.readable(label3, text: primaryLabel, on: surfaces, ratio: contrast ? 4.5 : 3)
        if contrast { tabIdle = label2 }
        t.page = page
        t.label = primaryLabel; t.label2 = label2; t.label3 = label3
        t.tint = accentText; t.tintText = accentText
        t.onTint = bestOnTint(for: accentText, page: page, keepWhite: SkinCatalog.usesNativeBase(skinID) && dark)
        t.separator = separator
        t.fill1 = fill1; t.fill2 = bgTertiary; t.fill3 = bgTertiary; t.fill4 = bgCard
        t.desktopTableHead = desktopTableHead
        t.fill2OnPage = bgTertiary.over(page)
        t.cellPressed = pressedGround
        t.groupedCard = groupedCard; t.lifted = editor
        t.searchFill = bgTertiary
        t.muted = ThemeMath.readable(textQuaternary.over(page), text: primaryLabel.over(page), on: surfaces)
        t.botBubble = editor
        t.promptCard = promptCard
        t.promptEdge = contrast ? strokePrimary : strokeSecondary
        t.decisionCard = editor
        t.decisionEdge = contrast ? strokePrimary : strokeSecondary
        t.decisionTagBg = accentText.alpha(dark ? 0.18 : 0.12)
        t.decisionTagFg = ThemeMath.readable(accentText, text: anchor, on: [t.decisionTagBg.over(editorGround), editorGround], ratio: 4.5)
        // Your message is text on a box. Where a skin's box is too close to its text, the text goes toward plain
        // black or white until it reads (the web leaves it; Solarized dark is 4.4:1 there).
        let meGround = meBubble.over(pageGround)
        let strongest: RGBA = RGBA.white.contrast(with: meGround) >= RGBA.black.contrast(with: meGround) ? .white : .black
        var meInk = primaryLabel
        for keep in stride(from: 100.0, through: 0, by: -10) {
            meInk = primaryLabel.mixOklab(keep, strongest)
            if meInk.over(meGround).contrast(with: meGround) >= 4.5 { break }
        }
        t.meBubble = meBubble; t.meText = meInk
        // The same ink appears on timestamps and attachment details. The box can be much darker than the page.
        t.meTime = ThemeMath.readable(textTertiary, text: meInk, on: [meGround])
        t.codeFill = editor; t.codeFillOnBubble = editor
        t.codeText = ThemeMath.readable(ink.alpha(0.86).over(editor), text: anchor, on: [editorGround], ratio: 4.5)
        t.grouped = grouped
        t.statusWorking = dark ? primaryLabel : accentText
        t.editor = editor; t.elevated = elevated; t.sidebar = sidebar
        t.strokePrimary = strokePrimary; t.strokeSecondary = strokeSecondary; t.strokeTertiary = strokeTertiary
        t.meBorder = meBorder; t.composerBorder = composerBorder
        t.tabIdle = ThemeMath.readable(tabIdle, text: primaryLabel, on: [sidebarGround, elevatedGround, groupedCardGround], ratio: 3.0)
        let barGround = dark ? elevatedGround : groupedCardGround
        let tabSeed = dark ? accent.raisingL(to: 57) : accent
        t.tabSelected = resolveTabSelected(accent: tabSeed, label: contrast ? anchor : primaryLabel,
                                           idle: t.tabIdle, grounds: [barGround, sidebarGround, pageGround], dark: dark)
        t.composerGlyph = label3    // editorGround is included in surfaces
        t.caret = primaryLabel
        // Status colours keep iOS's own (a Failed job, an error), in the shade that reads on page, cards and bubbles.
        t.red = ThemeMath.readable(t.red, text: anchor, on: surfaces)
        t.orange = ThemeMath.readable(t.orange, text: anchor, on: surfaces)
        t.green = ThemeMath.readable(t.green, text: anchor, on: surfaces)
        return t
    }

    /// [theme-refine] Deepens a dark grouped canvas away from `page` when the seed sidebar equals or sits within
    /// `minDelta` of `page`, so Settings, More, and sheets stay visually distinct from the chat canvas.
    static func steppedGroupedDark(page: RGBA, ink: RGBA, minDelta: Double) -> RGBA {
        let ground = page.over(.white)
        // If page is already near-black, lift slightly toward ink; otherwise recess gently toward black.
        if ground.labL < 6 {
            var keep = 96.0
            var candidate = ground.mix(keep, ink)
            while keep > 82, candidate.labDistance(to: ground) < minDelta {
                keep -= 1
                candidate = ground.mix(keep, ink)
            }
            return candidate
        }
        var keep = 92.0
        var candidate = ground.mix(keep, .black)
        while keep > 40, candidate.labDistance(to: ground) < minDelta {
            keep -= 4
            candidate = ground.mix(keep, .black)
        }
        if candidate.labDistance(to: ground) >= minDelta { return candidate }
        // Page is too close to black to recess further: lift gently toward ink instead.
        var liftKeep = 96.0
        var lifted = ground.mix(liftKeep, ink)
        while liftKeep > 82, lifted.labDistance(to: ground) < minDelta {
            liftKeep -= 1
            lifted = ground.mix(liftKeep, ink)
        }
        return lifted
    }

    /// [theme-refine] Ensures floating menus, popovers, and elevated panels cleanly separate from `page` while
    /// preserving each skin's hue (`tintTarget`) instead of desaturating toward flat charcoal grey.
    static func steppedMenuSurface(candidate: RGBA, page: RGBA, ink: RGBA, dark: Bool, minDelta: Double, tintTarget: RGBA? = nil) -> RGBA {
        let ground = page.over(.white)
        let resolved = candidate.over(ground)
        let stepTarget = (tintTarget ?? ink).over(ground)
        if dark {
            if resolved.labL > ground.labL && resolved.labDistance(to: ground) >= minDelta { return resolved }
            let target = stepTarget.labL > ground.labL ? stepTarget : ink.over(ground)
            var keep = 94.0
            var lifted = ground.mix(keep, target)
            while keep > 64, lifted.labDistance(to: ground) < minDelta {
                keep -= 1
                lifted = ground.mix(keep, target)
            }
            if lifted.labDistance(to: ground) >= minDelta { return lifted }
            keep = 94.0
            lifted = ground.mix(keep, ink)
            while keep > 76, lifted.labDistance(to: ground) < minDelta {
                keep -= 1
                lifted = ground.mix(keep, ink)
            }
            return lifted
        }
        if resolved.labDistance(to: ground) >= minDelta { return resolved }
        if ground.labL < 96.5 {
            let light = RGBA.white.mix(88, ground)
            if light.labDistance(to: ground) >= minDelta { return light }
        }
        // Step along the skin's own cool/warm border tint first so light surfaces keep their native hue.
        if stepTarget.labDistance(to: ground) >= minDelta {
            var keep = 90.0
            var stepped = ground.mix(keep, stepTarget)
            while keep > 40, stepped.labDistance(to: ground) < minDelta {
                keep -= 3
                stepped = ground.mix(keep, stepTarget)
            }
            if stepped.labDistance(to: ground) >= minDelta { return stepped }
        }
        var keep = 96.0
        var stepped = ground.mix(keep, ink)
        while keep > 84, stepped.labDistance(to: ground) < minDelta {
            keep -= 1
            stepped = ground.mix(keep, ink)
        }
        return stepped
    }

    /// [theme-refine] Ensures the Desktop Look sidebar and light grouped canvas visibly separate from `page`
    /// while preserving each skin's native tint (never greying cool/warm skins toward neutral charcoal).
    static func steppedDesktopSidebar(seeds: SkinSeeds, page: RGBA, ink: RGBA, dark: Bool, skinID: String, minDelta: Double) -> RGBA {
        let ground = page.over(.white)
        let seedSidebar: RGBA
        if let explicit = seeds.sidebarBackground, explicit != seeds.background {
            seedSidebar = explicit
        } else {
            seedSidebar = dark ? ground.mix(76, .black) : ground.mix(93, seeds.mutedForeground)
        }
        let resolved = seedSidebar.over(ground)
        if resolved.labDistance(to: ground) >= minDelta { return resolved }
        if dark {
            return steppedGroupedDark(page: ground, ink: ink, minDelta: minDelta)
        }
        // Preserve the skin's cool/warm sidebar hue by deepening `resolved` toward `sidebarBorder` / `border` first.
        let borderTarget = (seeds.sidebarBorder ?? seeds.border).over(ground)
        if borderTarget.labDistance(to: ground) >= minDelta {
            var keep = 92.0
            var stepped = resolved.mix(keep, borderTarget)
            while keep > 40, stepped.labDistance(to: ground) < minDelta {
                keep -= 3
                stepped = resolved.mix(keep, borderTarget)
            }
            if stepped.labDistance(to: ground) >= minDelta { return stepped }
        }
        var keep = 94.0
        var stepped = resolved.mix(keep, seeds.mutedForeground)
        while keep > 76, stepped.labDistance(to: ground) < minDelta {
            keep -= 2
            stepped = resolved.mix(keep, seeds.mutedForeground)
        }
        if stepped.labDistance(to: ground) < minDelta {
            keep = 95.0
            stepped = resolved.mix(keep, ink)
            while keep > 84, stepped.labDistance(to: ground) < minDelta {
                keep -= 1
                stepped = resolved.mix(keep, ink)
            }
        }
        return stepped
    }

    /// [theme-refine] Raises a faint translucent border's alpha in place until it reaches `targetContrast` on `ground`.
    private static func boostStroke(_ stroke: RGBA, on ground: RGBA, targetContrast: Double) -> RGBA {
        var alpha = stroke.a
        var result = stroke
        while alpha < 0.30, result.over(ground).contrast(with: ground) < targetContrast {
            alpha = min(0.30, alpha + 0.02)
            result = stroke.alpha(alpha)
        }
        return result
    }

    /// [theme-refine] Idle tab icon/label colour: legible (>= 3.0:1) yet quiet (capped around ~4.6:1 when possible)
    /// so the active tab always reads clearly ahead of inactive tabs.
    static func resolveTabIdle(seed: RGBA, label: RGBA, on ground: RGBA) -> RGBA {
        let readable = ThemeMath.readable(seed, text: label, on: [ground], ratio: 3.1)
        let solid = readable.over(ground)
        if solid.contrast(with: ground) <= 5.2 { return solid }
        // Pull overly bright idle seeds gently toward the background without dropping below 3.5:1.
        var current = solid
        for keep in stride(from: 95.0, through: 40.0, by: -5.0) {
            let softer = solid.mixOklab(keep, ground)
            if softer.contrast(with: ground) < 3.6 { break }
            current = softer
            if current.contrast(with: ground) <= 4.6 { break }
        }
        return current
    }

    /// [theme-refine] Active tab icon/label colour: starts from the skin's vivid brand accent at 3.2:1 non-text
    /// contrast (preserving hue instead of desaturating to 4.5:1 body-text rules), and guarantees perceptual
    /// separation from `idle` (promoting to strong ink on achromatic/ink skins like Paper and Mono).
    static func resolveTabSelected(accent: RGBA, label: RGBA, idle: RGBA, grounds: [RGBA], dark: Bool) -> RGBA {
        let solidGrounds = grounds.map { $0.over(.white) }
        guard let bar = solidGrounds.first else { return accent }
        let idleOnBar = idle.over(bar)
        let candidate = ThemeMath.readable(accent, text: label, on: solidGrounds, ratio: 3.2).over(bar)
        let chroma = (max(candidate.r, max(candidate.g, candidate.b)) - min(candidate.r, min(candidate.g, candidate.b))) * 100.0
        let delta = candidate.labDistance(to: idleOnBar)
        let lumRatio = candidate.contrast(with: idleOnBar)
        // Vivid accents clearly separated from idle keep their exact hue.
        if delta >= 24 && (chroma >= 20 || lumRatio >= 1.65) { return candidate }
        // Muted accents (e.g. Rosé Pine Dawn iris) whose lightness sits right on top of idle: deepen/brighten
        // toward pure black/white while keeping hue before falling back to full label.
        if chroma >= 12 {
            let pole: RGBA = dark ? .white : .black
            for keep in stride(from: 90.0, through: 55.0, by: -5.0) {
                let shifted = candidate.mixOklab(keep, pole)
                let passesGrounds = solidGrounds.allSatisfy { shifted.over($0).contrast(with: $0) >= 3.2 }
                if passesGrounds, shifted.labDistance(to: idleOnBar) >= 24, shifted.contrast(with: idleOnBar) >= 1.55 {
                    return shifted
                }
            }
        }
        // Achromatic or ink-accent skins (Paper, Mono): use full primary ink/anchor so active clearly outshines idle.
        let anchor: RGBA = dark ? .white : .black
        let strongLabel = label.over(bar)
        if strongLabel.labDistance(to: idleOnBar) >= 24 && strongLabel.contrast(with: idleOnBar) >= 1.65 {
            return strongLabel
        }
        return anchor
    }

    /// [cards] A standalone chat card's surface: clearly separated from `page` in the skin's own hue while keeping
    /// `label` at 4.5:1 or better. On tinted light pages, lifts toward white (increasing contrast); on near-white
    /// light pages and all dark pages, steps toward `ink` without crossing below 4.5:1.
    static func liftedCard(page: RGBA, ink: RGBA, label: RGBA, dark: Bool, contrast: Bool) -> RGBA {
        let ground = page.over(.white)
        if dark {
            var keep = contrast ? 89.0 : 92.0
            var card = ground.mix(keep, ink)
            while keep < 98, label.over(card).contrast(with: card) < 4.5 {
                keep += 1
                card = ground.mix(keep, ink)
            }
            return card
        }
        if ground.labL < 97.5 {
            let light = RGBA.white.mix(85, ground)
            if light.labDistance(to: ground) >= 2.2 { return light }
        }
        var keep = contrast ? 93.0 : 95.0
        var card = ground.mix(keep, ink)
        while keep < 99, label.over(card).contrast(with: card) < 4.5 {
            keep += 1
            card = ground.mix(keep, ink)
        }
        return card
    }
}
