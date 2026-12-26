import Foundation

/// One shared pair for every gateway. The historical default ID remains a storage key only.
nonisolated struct InkBotTonePalette: Sendable, Hashable {
    let seeds: SkinSeeds
    let onAccent, line, green, orange, search: RGBA
    let drawer, group, card, settingsField, settingsHint, pressed: RGBA
    let navIcon, settingsIcon, settingsChevron, settingsHair, toggleOn: RGBA
    let toggleOff = RGBA(hex: 0x777C85)

    static let day = InkBotTonePalette(dark: false)
    static let night = InkBotTonePalette(dark: true)
    static func mode(dark: Bool) -> Self { dark ? night : day }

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
    ]
}
