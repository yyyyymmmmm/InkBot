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
    /// Whether this skin uses the system monospace typeface (`SF Mono`) for UI text in both looks.
    var usesMonospacedUI: Bool { sansFamily == Self.monospacedFamily }

    /// A single palette draws the same in Light and Dark.
    var hasOneLook: Bool { dark == nil }
    /// The theme card's tag for a one-palette skin: "Dark Only" / "Light Only" (stress test 2026-10-28 #88), nil otherwise.
    var onlyModeTag: String? { hasOneLook ? (light.rendersDark ? String(localized: "Dark Only") : String(localized: "Light Only")) : nil }

    func seeds(dark wantsDark: Bool) -> SkinSeeds { wantsDark ? (dark ?? light) : light }

    func description(in state: ThemeState) -> String { description }
    /// Underline links if the accent is close to the foreground.
    var accentReadsAsText: Bool {
        [light, dark].compactMap { $0 }.contains { $0.brand.labDistance(to: $0.foreground) < 15 }
    }
}

nonisolated enum SkinCatalog {
    static let iosID = "ios"
    static let defaultID = "featherBlue"
    static let desktopDefaultID = defaultID
    static let oldDefaultID = "nous"

    static func usesNativeBase(_ id: String) -> Bool { skin(id)?.id == iosID }

    static let all = inkBotThemes
    static let lookShortName = "Hermes"
    static var lookName: String { String(localized: "\(lookShortName) Look") }
    static func offered(in state: ThemeState) -> [Skin] { all }
    static func skin(_ id: String) -> Skin? { all.first { $0.id == id } }

    // Read retired identifiers as the current palette without overwriting stored preferences.
    static func resolved(_ id: String?) -> Skin { id.flatMap { skin($0) } ?? all[0] }
}
