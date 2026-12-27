import Foundation

/// Resolved semantic colors, shared across gateways and both layouts.
nonisolated struct InkBotTonePalette: Sendable, Hashable {
    let seeds: SkinSeeds
    let onAccent, line, green, orange, search: RGBA
    let drawer, group, card, settingsField, settingsHint, pressed: RGBA
    let navIcon, settingsIcon, settingsChevron, settingsHair, toggleOn: RGBA
    let toggleOff = RGBA(hex: 0x777C85)

    static let day = InkBotTonePalette(dark: false)
    static let night = InkBotTonePalette(dark: true)
    static func mode(dark: Bool, skinID: String = SkinCatalog.defaultID) -> Self {
        guard let theme = InkBotTheme.byID[skinID] else { return dark ? night : day }
        return dark ? theme.dark : theme.light
    }

    private init(dark: Bool) {
        func pick(_ day: UInt32, _ night: UInt32) -> RGBA { RGBA(hex: dark ? night : day) }
        let background = pick(0xFCFCFB, 0x151618)
        let sidebar = pick(0xFFFFFF, 0x1D1F22)
        let text = pick(0x1C1D21, 0xECEDEF)
        let muted = pick(0x606773, 0xB3B7BF)
        let mine = pick(0xE5EDFC, 0x263550)
        let reply = pick(0xF0F1F3, 0x222427)
        let send = pick(0x305BCB, 0x9CB9FF)
        let link = pick(0x214EB8, 0xABC5FF)
        let red = pick(0xB22936, 0xFF959A)
        onAccent = pick(0xFFFFFF, 0x101F3F)
        green = pick(0x0E704F, 0x77D9AE)
        orange = pick(0x865000, 0xFFCA80)
        line = pick(0xDDDEE2, 0x35373B)
        search = pick(0xEBECEE, 0x282A2E)
        drawer = pick(0xFAFAFA, 0x191A1C)
        group = pick(0xF1F1F3, 0x131416)
        card = pick(0xFFFFFF, 0x232427)
        settingsField = pick(0xE5E5E9, 0x292B30)
        settingsHint = pick(0x5C626F, 0xB5B9C1)
        pressed = pick(0xE7E8EB, 0x34363B)
        navIcon = pick(0x41464E, 0xD0D2D7)
        settingsIcon = pick(0x565C65, 0xB3B7BF)
        settingsChevron = pick(0x787B84, 0x9C9EA6)
        settingsHair = pick(0xDADCE0, 0x3B3D43)
        toggleOn = pick(0x305BCB, 0x426CF1)
        seeds = SkinSeeds(background: background, foreground: text, card: reply, muted: sidebar,
                          mutedForeground: muted, popover: card, primary: send, secondary: mine,
                          accent: link.alpha(0.12).over(background), border: line, input: search,
                          ring: link, midground: link, composerRing: link, destructive: red,
                          sidebarBackground: sidebar, sidebarBorder: line, userBubble: mine, userBubbleBorder: line)
    }
}

nonisolated extension SkinCatalog {
    static let inkBotThemes = [
        Skin(id: defaultID, label: "InkBot", description: "", sansFamily: nil,
             light: InkBotTonePalette.day.seeds, dark: InkBotTonePalette.night.seeds)
    ] + InkBotTheme.all.map {
        Skin(id: $0.id, label: $0.name, description: "", sansFamily: nil, light: $0.light.seeds, dark: $0.dark.seeds)
    }
}

nonisolated extension InkBotTonePalette {
    /// Six sRGB swatches per appearance. Keep expressive fills separate from readable action text.
    init(_ canvas: UInt32, _ text: UInt32, _ incoming: UInt32, _ outgoing: UInt32, _ surface: UInt32, _ action: UInt32) {
        let page = RGBA(hex: canvas), ink = RGBA(hex: text), reply = RGBA(hex: incoming), mine = RGBA(hex: outgoing)
        let dark = page.luminance < ink.luminance
        let base = dark ? Self.night : Self.day
        let solid: RGBA = dark ? .white : .black
        card = RGBA(hex: surface)
        drawer = card.mix(45, page)
        group = dark ? page : ink.mix(4, card.labL < page.labL ? card : page)
        search = ink.mix(7, page)
        settingsField = ink.mix(8, card)
        pressed = ink.mix(10, page)
        line = ink.mix(15, page)
        settingsHair = ink.mix(16, card)
        let grounds = [page, drawer, group, card, search, settingsField, pressed, mine, reply]
        func readable(_ source: RGBA, ratio: Double = 4.7) -> RGBA {
            ThemeMath.readable(source, text: solid, on: grounds, ratio: ratio)
        }
        let send = ThemeMath.readable(RGBA(hex: action), text: solid, on: [page, card, search], ratio: 3.3)
        onAccent = send.contrast(with: .white) >= send.contrast(with: .black) ? .white : .black
        let link = readable(send, ratio: 5)
        let muted = readable(ink.mix(66, page))
        settingsHint = muted
        navIcon = readable(ink.mix(82, page))
        settingsIcon = muted
        settingsChevron = readable(ink.mix(50, page), ratio: 3.3)
        toggleOn = ThemeMath.readable(send, text: .black, on: .white, ratio: 3.1)
        green = readable(base.green)
        orange = readable(base.orange)
        seeds = SkinSeeds(background: page, foreground: ink, card: reply, muted: card,
                          mutedForeground: muted, popover: card, primary: send, secondary: mine,
                          accent: link.alpha(0.12).over(page), border: line, input: search,
                          ring: link, midground: link, composerRing: link, destructive: readable(base.seeds.destructive),
                          sidebarBackground: card, sidebarBorder: line, userBubble: mine, userBubbleBorder: line)
    }
}
