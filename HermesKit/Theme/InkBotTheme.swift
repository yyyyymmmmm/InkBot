import Foundation

nonisolated enum InkBotThemeGroup: String, CaseIterable, Sendable {
    case nature, paper, play

    static func category(of id: String) -> Self { InkBotTheme.byID[id]?.group ?? .nature }

    // Gallery order is independent of the persisted catalogue and includes the original only once.
    static let gallery = allCases.flatMap { group in
        SkinCatalog.inkBotThemes.filter { category(of: $0.id) == group }
    }

    var title: String {
        switch self {
        case .nature: String(localized: "Nature")
        case .paper: String(localized: "Paper & Ink")
        case .play: String(localized: "Inspiration")
        }
    }
}

/// Artwork, typography and both appearances travel together under a stable preference key.
nonisolated struct InkBotTheme: Identifiable, Sendable {
    enum Heading: Sendable { case standard, serif, rounded, bold }

    let id: String
    let name: String
    let group: InkBotThemeGroup
    let heading: Heading
    let corners: Int
    let light, dark: InkBotTonePalette

    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static let all: [Self] = [
        .init(id: "native", name: String(localized: "Native Light"), group: .nature, heading: .standard, corners: 26,
              light: .init(0xF6F6F4, 0x111113, 0xFFFFFF, 0xFEF0D1, 0xFFFFFF, 0xB4791F),
              dark: .init(0x0B0B0D, 0xF5F5F7, 0x212125, 0x403321, 0x212125, 0xF3CB84)),
        .init(id: "butter-hatch", name: String(localized: "Butter Hatch"), group: .paper, heading: .serif, corners: 12,
              light: .init(0xF0EAD8, 0x222322, 0xFDFCF7, 0xF8E098, 0xF7F5EC, 0x222322),
              dark: .init(0x221F16, 0xF8F2DC, 0x302C21, 0x524223, 0x343025, 0xF8E098)),
        .init(id: "ivory-tide", name: String(localized: "Ivory Tide"), group: .nature, heading: .serif, corners: 6,
              light: .init(0xFAF8F3, 0x1F1E1B, 0xFFFFFF, 0xDCE7F2, 0xFFFFFF, 0x365C88),
              dark: .init(0x17161A, 0xF2EEE6, 0x2A2928, 0x28394F, 0x2A2928, 0xBFD3EA)),
        .init(id: "iris-keepsake", name: String(localized: "Iris Keepsake"), group: .nature, heading: .standard, corners: 20,
              light: .init(0xF2F0F5, 0x111114, 0xFFFFFF, 0xDFD9FA, 0xFFFFFF, 0x5E55D6),
              dark: .init(0x0E0D12, 0xF4F3F7, 0x1C1B22, 0x312C48, 0x1C1B22, 0x9C94FF)),
        .init(id: "stompbox-gig", name: String(localized: "Stompbox Gig"), group: .play, heading: .bold, corners: 6,
              light: .init(0xF4F0E4, 0x111111, 0xFFFFFF, 0xFFD21F, 0xFFFFFF, 0x2743E8),
              dark: .init(0x11121A, 0xFFF8E8, 0x22232B, 0x243880, 0x22232B, 0xFFD21F)),
        .init(id: "daybreak-collage", name: String(localized: "Daybreak Collage"), group: .play, heading: .standard, corners: 16,
              light: .init(0xFFFEFC, 0x131316, 0xF3F3F5, 0xFFE4CF, 0xFFFFFF, 0xBF522A),
              dark: .init(0x121214, 0xF5F5F3, 0x1F1F23, 0x4A2C20, 0x1F1F23, 0xED9555)),
        .init(id: "poster-slate", name: String(localized: "Poster Slate"), group: .paper, heading: .standard, corners: 6,
              light: .init(0xF4F5F6, 0x14181C, 0xFFFFFF, 0xE1E8EE, 0xFFFFFF, 0x00843A),
              dark: .init(0x181B20, 0xFFFFFF, 0x242A31, 0x2C3440, 0x242A31, 0x00D45A)),
        .init(id: "tuft-tally", name: String(localized: "Tuft Tally"), group: .play, heading: .bold, corners: 22,
              light: .init(0xF8EBE2, 0x5E1A1E, 0xFFFDFA, 0xFCD7CC, 0xFFFDFA, 0xF9531B),
              dark: .init(0x241214, 0xFBE9E1, 0x321A1C, 0x43242A, 0x321A1C, 0xFF6A36)),
        .init(id: "moulted-vane", name: String(localized: "Moulted Vane"), group: .nature, heading: .serif, corners: 24,
              light: .init(0xDFEBEE, 0x13212A, 0xFFFFFF, 0xC3DCF2, 0xFFFFFF, 0x1754C2),
              dark: .init(0x102127, 0xECF7F7, 0x1C3036, 0x1D3E5D, 0x20353A, 0x96BDFF)),
        .init(id: "aubergine-mobile", name: String(localized: "Aubergine Mobile"), group: .nature, heading: .rounded, corners: 26,
              light: .init(0xE9E8F4, 0x3A1838, 0xFFFFFF, 0xC6CCF6, 0xFFFFFF, 0x3A1838),
              dark: .init(0x221524, 0xF9EDFA, 0x332036, 0x43355B, 0x332036, 0xFFA68F)),
        .init(id: "gummed-prattle", name: String(localized: "Gummed Prattle"), group: .play, heading: .rounded, corners: 14,
              light: .init(0xE8EFF4, 0x16234A, 0x93C8F2, 0xFFCB42, 0xFFFFFF, 0x16234A),
              dark: .init(0x101A32, 0xFFF8F0, 0x203D60, 0x513A17, 0x1B2A47, 0xFFCB42)),
        .init(id: "feedsack-ninepatch", name: String(localized: "Feedsack Ninepatch"), group: .play, heading: .bold, corners: 6,
              light: .init(0xF8DEDD, 0x1C2355, 0xFDF0EE, 0xFFF7EA, 0xFDF0EE, 0xC21F2E),
              dark: .init(0x171931, 0xFFF7EA, 0x262947, 0x51232E, 0x262947, 0xFF998F)),
        .init(id: "lilac-windowseat", name: String(localized: "Lilac Windowseat"), group: .nature, heading: .bold, corners: 26,
              light: .init(0xEBE8F1, 0x2C1A40, 0xF8F7FB, 0xD6D1E0, 0xF8F7FB, 0x573F77),
              dark: .init(0x20172E, 0xF6F1FC, 0x302540, 0x453558, 0x302540, 0xFFB92E)),
        .init(id: "porcelain-squall", name: String(localized: "Porcelain Squall"), group: .nature, heading: .standard, corners: 26,
              light: .init(0xF1F5F7, 0x13212E, 0xFFFFFF, 0xD9E1FA, 0xFFFFFF, 0x2A50EA),
              dark: .init(0x0E172C, 0xEAF0FF, 0x192840, 0x213B6A, 0x192840, 0x8FABFF)),
        .init(id: "photofinish-lanes", name: String(localized: "Photofinish Lanes"), group: .play, heading: .bold, corners: 6,
              light: .init(0xF5F7F9, 0x121826, 0xFFFFFF, 0xE6EBF0, 0xFFFFFF, 0xE5341F),
              dark: .init(0x111621, 0xF5F7F9, 0x212838, 0x45272D, 0x212838, 0xFF715A)),
        .init(id: "porcelain-deck", name: String(localized: "Porcelain Deck"), group: .paper, heading: .serif, corners: 26,
              light: .init(0xF7F5F0, 0x111111, 0xECEAE5, 0xFFFFFF, 0xFFFFFF, 0x111111),
              dark: .init(0x161513, 0xF4F2ED, 0x2B2926, 0x3A332B, 0x211F1C, 0xF4F2ED)),
        .init(id: "linen-cobalt", name: String(localized: "Linen Cobalt"), group: .paper, heading: .standard, corners: 16,
              light: .init(0xFBF4EC, 0x1E1C19, 0xF1E7DE, 0xE9DFD5, 0xF1E7DE, 0x2E5AD8),
              dark: .init(0x1A1815, 0xF3EDE4, 0x26231F, 0x312D28, 0x26231F, 0x759AFF)),
        .init(id: "buckram-headband", name: String(localized: "Buckram Headband"), group: .paper, heading: .bold, corners: 6,
              light: .init(0xC9D8E6, 0x18202B, 0xFFFFFF, 0xFFF7EC, 0xFFFFFF, 0xB43520),
              dark: .init(0x141E2A, 0xFFF7EC, 0x202F40, 0x493129, 0x202F40, 0xFF9278)),
        .init(id: "glassplate-nova", name: String(localized: "Glassplate Nova"), group: .paper, heading: .standard, corners: 26,
              light: .init(0xECEEEE, 0x131618, 0xF9FAFA, 0xDBDEDE, 0xF9FAFA, 0x1B37CC),
              dark: .init(0x10131D, 0xECEEEE, 0x1D2232, 0x22335A, 0x1D2232, 0x94ABFF)),
        .init(id: "spruce-strata", name: String(localized: "Spruce Strata"), group: .play, heading: .bold, corners: 18,
              light: .init(0xF7F9FA, 0x141A21, 0xE9EEF1, 0x9CC7EE, 0xFFFFFF, 0x0E4A3F),
              dark: .init(0x0F211F, 0xE9F6F3, 0x1D3330, 0x26435C, 0x1D3330, 0x81D8BB)),
        .init(id: "enamel-foldout", name: String(localized: "Enamel Foldout"), group: .play, heading: .standard, corners: 20,
              light: .init(0xFFFFFF, 0x1A2130, 0xEFF1F5, 0x8EC5F4, 0xEFF1F5, 0x1A2130),
              dark: .init(0x111B2A, 0xEFF1F5, 0x1D2B41, 0x24456A, 0x1D2B41, 0x8EC5F4)),
        .init(id: "bushing-cloth", name: String(localized: "Bushing Cloth"), group: .paper, heading: .standard, corners: 14,
              light: .init(0xF9FAFC, 0x15181F, 0xFFFFFF, 0xB5CDE8, 0xFFFFFF, 0xB4203A),
              dark: .init(0x18171E, 0xF9FAFC, 0x272530, 0x293C55, 0x272530, 0xFF8699)),
        .init(id: "icemint-contour", name: String(localized: "Icemint Contour"), group: .play, heading: .standard, corners: 8,
              light: .init(0xF5F8FA, 0x1F2326, 0xFFFFFF, 0xD8EFEC, 0xFFFFFF, 0x19989B),
              dark: .init(0x12181B, 0xE6F9F8, 0x1B2428, 0x173B39, 0x1B2428, 0x3CC6C9)),
        .init(id: "clerestory-glow", name: String(localized: "Clerestory Glow"), group: .nature, heading: .bold, corners: 14,
              light: .init(0xEFF4F6, 0x11222C, 0xFFFFFF, 0xFFDFCD, 0xFFFFFF, 0xAA492B),
              dark: .init(0x11222C, 0xF3F7F8, 0x1B313D, 0x213B48, 0x1B313D, 0xFFB994)),
        .init(id: "bilge-cutaway", name: String(localized: "Bilge Cutaway"), group: .nature, heading: .standard, corners: 14,
              light: .init(0xF1F5F5, 0x0D292E, 0xFFFFFF, 0xDBE8E8, 0xFFFFFF, 0xCC3824),
              dark: .init(0x0B2024, 0xF1F5F5, 0x163038, 0x184347, 0x163038, 0xFF8069)),
        .init(id: "irongall-envoi", name: String(localized: "Irongall Envoi"), group: .paper, heading: .serif, corners: 6,
              light: .init(0xFCFCFD, 0x1C2A44, 0xF0F2F7, 0xE0EEE9, 0xFFFFFF, 0x0B6B4F),
              dark: .init(0x121C2F, 0xF3F5FC, 0x1F2B41, 0x1B3E39, 0x1F2B41, 0x81D8AE)),
        .init(id: "bisque-drip", name: String(localized: "Bisque Drip"), group: .play, heading: .serif, corners: 24,
              light: .init(0xE7DCCB, 0x2A211B, 0xF4EDE1, 0xD3C3AC, 0xF4EDE1, 0xA54C20),
              dark: .init(0x1F1915, 0xF2EADC, 0x2A231D, 0x433023, 0x2A231D, 0xF59F68)),
        .init(id: "stub-club", name: String(localized: "Stub Club"), group: .paper, heading: .serif, corners: 14,
              light: .init(0xF3ECDD, 0x1D1A16, 0xFFFFFF, 0xF2B632, 0xFFFFFF, 0xBD3C24),
              dark: .init(0x201B16, 0xFFF9EF, 0x30281F, 0x54371C, 0x30281F, 0xF2B632)),
    ]
}
