// InkBot client themes. See InkBotPalettes.swift for the light and dark colors.

import Foundation

/// One palette of a skin: the slots of `ThemePresetColors` the phone uses.
nonisolated struct SkinSeeds: Sendable, Hashable {
    var background: RGBA
    var foreground: RGBA
    var card: RGBA
    var muted: RGBA
    var mutedForeground: RGBA
    var popover: RGBA
    var primary: RGBA
    var secondary: RGBA
    var accent: RGBA
    var border: RGBA
    var input: RGBA
    var ring: RGBA
    var midground: RGBA?
    var composerRing: RGBA?
    var destructive: RGBA
    var sidebarBackground: RGBA?
    var sidebarBorder: RGBA?
    var userBubble: RGBA?
    var userBubbleBorder: RGBA?

    /// The brand accent (`c.midground ?? c.ring`, context.tsx).
    var brand: RGBA { midground ?? ring }
    /// What the desktop paints for this palette whatever mode was asked (`renderedModeFor`, context.tsx:185-201).
    var rendersDark: Bool { 0.2126 * background.r + 0.7152 * background.g + 0.0722 * background.b <= 0.5 }
}

nonisolated struct Skin: Sendable, Hashable, Identifiable {
    var id: String
    var label: String
    var description: String
    /// The skin's own typeface (`monospacedFamily` for Cyberpunk), or nil for the system font. What text is drawn in
    /// is `ThemeState.effectiveSansFamily`.
    var sansFamily: String?
    var light: SkinSeeds
    var dark: SkinSeeds?
    /// Its own iOS look and code colours (SkinOwnLooks.swift), nil for the general rules.
    var ownLook: SkinOwnLook.Pair? = nil
    var syntax: SyntaxColours.Pair? = nil

    /// Sentinel family name requesting the system monospace typeface (`SF Mono`) instead of a named font family.
    static let monospacedFamily = "SF Mono"
    /// [portal] The redesigned desktop app's UI face, bundled as MonaSans.ttf (`--portal-font-body`,
    /// app/redesign/tokens/type.css:27). No skin names it: Portal draws in it (`ThemeState.effectiveSansFamily`).
    static let portalSansFamily = "Mona Sans"

    /// Whether this skin uses the system monospace typeface (`SF Mono`) for UI text in both looks.
    var usesMonospacedUI: Bool { sansFamily == Self.monospacedFamily }

    /// A single palette draws the same in Light and Dark.
    var hasOneLook: Bool { dark == nil }
    /// The theme card's tag for a one-palette skin: "Dark Only" / "Light Only" (stress test 2026-10-28 #88), nil otherwise.
    var onlyModeTag: String? { hasOneLook ? (light.rendersDark ? String(localized: "Dark Only") : String(localized: "Light Only")) : nil }

    func seeds(dark wantsDark: Bool) -> SkinSeeds { wantsDark ? (dark ?? light) : light }

    func description(in state: ThemeState) -> String { description }
    static let portalLookLine = String(localized: "The Hermes desktop app’s look: navy, soft white, electric blue")
    static let portalTwinLine = String(localized: "The same as Nous in the Hermes Look. A navy theme of its own in the Native Look")

    /// Underline links if the accent is close to the foreground.
    var accentReadsAsText: Bool {
        [light, dark].compactMap { $0 }.contains { $0.brand.labDistance(to: $0.foreground) < 15 }
    }
}

nonisolated enum SkinCatalog {
    static let iosID = "ios"
    static let defaultID = "featherBlue"
    static let openClawDefaultID = defaultID
    static let desktopDefaultID = defaultID
    static let oldDefaultID = "nous"
    static let portalID = "portal"

    static func usesNativeBase(_ id: String) -> Bool { id == iosID }

    // Each gateway has independent preferences, with one shared client catalog.
    static let all = inkBotThemes
    static func list(for side: ThemeSide) -> [Skin] { all }
    static func offered(in state: ThemeState) -> [Skin] { all }
    static func defaultID(for side: ThemeSide) -> String { defaultID }
    static func skin(_ id: String) -> Skin? { all.first { $0.id == id } }
    static func skin(_ id: String, on side: ThemeSide) -> Skin? { skin(id) }
    static func side(of id: String) -> ThemeSide? { skin(id) == nil ? nil : .hermes }

    // Legacy identifiers are accepted only on read. No implicit write-back to
    // shared preferences, so another device can keep using its installed version.
    private static func migrated(_ id: String, side: ThemeSide) -> String {
        switch id {
        case "layeredWhite", "olive", "everforest", "pineInk", "mintWhite": return "paper"
        case "linenBlue", "terracotta", "wheat", "amberPaper", "burgundy", "ebony", "ember", "lobster": return "claude"
        case "mauve", "rose-pine": return "notion"
        case "midnightIndigo", "midnight", "night-owl", "portal": return "github"
        case "silver", "slate", "solarized", "cyberpunk": return "vscode"
        case "messageBlue", "lagoon", "plumInk", "catppuccin", "factory-dark": return "deepseek"
        case "graphite", "mono", "vercel": return "codex"
        default:
            if side == .openClaw, id.hasPrefix("oc-"),
               let local = OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: id) { return local }
            return id
        }
    }

    static func resolved(_ id: String?, side: ThemeSide = .hermes) -> Skin {
        resolved(stored: id, on: side)
    }
    static func resolved(stored id: String?, on side: ThemeSide) -> Skin {
        guard let id, let match = skin(migrated(id, side: side)) else { return all[0] }
        return match
    }

    // The server can keep its own theme names, but both clients share the same choices.
    static let openClaw = inkBotThemes
}

/// [openclaw-themes] Which app the themes and the look's name follow: Hermes, or OpenClaw while the active account is
/// an OpenClaw gateway (owner 2026-12-07: "even, like, the toggle between the native and the other type of theming is
/// gonna need different names"). The Desktop Look keeps its internal name on both.
nonisolated enum ThemeSide: String, Sendable, Hashable, CaseIterable {
    case hermes, openClaw

    init(openClaw: Bool) { self = openClaw ? .openClaw : .hermes }

    /// The look's short name: the Look switch's card and the Text Box segment.
    var lookShortName: String { self == .openClaw ? "OpenClaw" : "Hermes" }
    /// The look's name in sentences, search and labels.
    var lookName: String { String(localized: "\(lookShortName) Look") }
    var skins: [Skin] { SkinCatalog.list(for: self) }

    /// The side saved last (the active account's), for code off the main actor. Views read `Theme.shared.state.side`.
    static var current: ThemeSide { ThemeStore().side }
}
