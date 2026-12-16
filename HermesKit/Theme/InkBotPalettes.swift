import Foundation

nonisolated extension SkinCatalog {
    /// The same seven swatches drive the theme picker, native chat and desktop.
    /// The send button and links have distinct roles, notably in Codex and GitHub.
    private static func colors(page: UInt32, sidebar: UInt32, text: UInt32,
                               mine: UInt32, send: UInt32, reply: UInt32, link: UInt32) -> SkinSeeds {
        let background = RGBA(hex: page), ink = RGBA(hex: text), panel = RGBA(hex: sidebar)
        let action = RGBA(hex: send), card = RGBA(hex: reply), linkInk = RGBA(hex: link)
        let edge = ink.alpha(0.14).over(background)
        return SkinSeeds(background: background, foreground: ink, card: card, muted: panel,
                         mutedForeground: ink.mix(68, background), popover: card, primary: action,
                         secondary: RGBA(hex: mine), accent: linkInk.alpha(0.12).over(background),
                         border: edge, input: card, ring: linkInk, midground: linkInk, composerRing: linkInk,
                         destructive: RGBA(hex: background.labL < 50 ? 0xFF8985 : 0xBC3131),
                         sidebarBackground: panel, sidebarBorder: edge,
                         userBubble: RGBA(hex: mine), userBubbleBorder: edge)
    }

    static let inkBotThemes: [Skin] = [
        Skin(id: defaultID, label: String(localized: "Feather Blue"), description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF4F7FC, text: 0x1C2430,
                           mine: 0xE6EFFF, send: 0x245DE5, reply: 0xF4F5F8, link: 0x245DE5),
             dark: colors(page: 0x14171D, sidebar: 0x1A1E25, text: 0xE8ECF3,
                          mine: 0x2A3D5D, send: 0x91B5FF, reply: 0x232830, link: 0x91B5FF)),
        Skin(id: "pineMist", label: String(localized: "Pine Mist"), description: "", sansFamily: nil,
             light: colors(page: 0xF5F6F0, sidebar: 0xE8EDE5, text: 0x293833,
                           mine: 0xD6ECE1, send: 0x006D5B, reply: 0xFDFEF9, link: 0x006D5B),
             dark: colors(page: 0x141F1D, sidebar: 0x263631, text: 0xD7E3DD,
                          mine: 0x20463C, send: 0x6DD7B7, reply: 0x202E2A, link: 0x6DD7B7)),
        Skin(id: "ios", label: "iOS", description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF2F2F7, text: 0x19191C,
                           mine: 0xE9E9EE, send: 0x005AC8, reply: 0xF5F5F7, link: 0x004DBE),
             dark: colors(page: 0x000000, sidebar: 0x1C1C1E, text: 0xF5F5F7,
                           mine: 0x303034, send: 0x70B6FF, reply: 0x1C1C1E, link: 0x70B6FF)),
        Skin(id: "notion", label: "Notion", description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF7F6F3, text: 0x37352F,
                           mine: 0xEFEDE9, send: 0x37352F, reply: 0xF7F6F3, link: 0x195FA0),
             dark: colors(page: 0x191919, sidebar: 0x111110, text: 0xE7E6E3,
                           mine: 0x30302D, send: 0xE7E6E3, reply: 0x242422, link: 0x83BFFF)),
        Skin(id: "github", label: "GitHub", description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF6F8FA, text: 0x1F2328,
                           mine: 0xE6EDF3, send: 0x1A7338, reply: 0xF6F8FA, link: 0x0969DA),
             dark: colors(page: 0x0D1117, sidebar: 0x06090E, text: 0xE6EDF3,
                           mine: 0x1E2936, send: 0x62C788, reply: 0x161B22, link: 0x75B6FF)),
        Skin(id: "codex", label: "Codex", description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF5F5F6, text: 0x0D0D0D,
                           mine: 0xF1F1F2, send: 0x0D0D0D, reply: 0xF8F8F8, link: 0x0061B8),
             dark: colors(page: 0x181818, sidebar: 0x101010, text: 0xF8F8F8,
                           mine: 0x303030, send: 0xF8F8F8, reply: 0x232323, link: 0x64B5FF)),
        Skin(id: "claude", label: "Claude", description: "", sansFamily: nil,
             light: colors(page: 0xFAF9F5, sidebar: 0xEFEDE6, text: 0x282621,
                           mine: 0xF2E5DB, send: 0xA34428, reply: 0xF1EFE7, link: 0x9C4329),
             dark: colors(page: 0x1C1B19, sidebar: 0x11110F, text: 0xF5F1E9,
                           mine: 0x3A2E27, send: 0xF39D7C, reply: 0x292723, link: 0xF39D7C)),
        Skin(id: "vscode", label: "VS Code", description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF8F8F8, text: 0x3B3B3B,
                           mine: 0xE4EDF5, send: 0x005FB8, reply: 0xF5F6F8, link: 0x005FB8),
             dark: colors(page: 0x1F1F1F, sidebar: 0x181818, text: 0xDCDCDC,
                           mine: 0x303841, send: 0x76BFFF, reply: 0x292929, link: 0x76BFFF)),
        Skin(id: "deepseek", label: "DeepSeek", description: "", sansFamily: nil,
             light: colors(page: 0xFFFFFF, sidebar: 0xF4F6FC, text: 0x20232A,
                           mine: 0xEAF0FF, send: 0x4057D4, reply: 0xF5F6F9, link: 0x374FC8),
             dark: colors(page: 0x25262B, sidebar: 0x191A1F, text: 0xEDEEF4,
                           mine: 0x323D5A, send: 0x9CAFFF, reply: 0x303136, link: 0x9CAFFF)),
        Skin(id: "paper", label: String(localized: "Paper"), description: "", sansFamily: nil,
             light: colors(page: 0xFFFCF0, sidebar: 0xF2F0E5, text: 0x25231F,
                           mine: 0xE6EEE6, send: 0x146963, reply: 0xF3F0E4, link: 0x146963),
             dark: colors(page: 0x191817, sidebar: 0x100F0F, text: 0xF2F0E5,
                           mine: 0x253B37, send: 0x69C9BA, reply: 0x282623, link: 0x69C9BA)),
    ]
}
