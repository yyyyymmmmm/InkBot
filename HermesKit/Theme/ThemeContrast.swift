// [a11y] The native iOS palette uses ThemedColor.increased. The default InkBot palette
// and Desktop Look resolve stronger variants. Other selected phone skins keep their colours.

import Foundation

nonisolated enum ThemeContrast {
    /// An explicitly enabled contrast setting already resolved the stronger palette.
    static func followsSystem(_ state: ThemeState) -> Bool {
        !state.highContrast && (state.desktopLook || state.skin.id == SkinCatalog.defaultID)
    }

    /// The Theme page's High Contrast switch reads on when it is, or when iOS Increase Contrast turns it on.
    static func switchOn(_ state: ThemeState, increaseContrast: Bool) -> Bool { state.highContrast || increaseContrast }

    #if targetEnvironment(macCatalyst)
    static let systemNote = String(localized: "On while Increase Contrast is on in System Settings › Accessibility › Display.")   // [mac]
    #else
    static let systemNote = String(localized: "On while Increase Contrast is on in iOS Settings › Accessibility › Display & Text Size.")
    #endif

    /// What the High Contrast switch's note adds: why it is on, when iOS turned it on.
    static func switchNote(_ state: ThemeState, increaseContrast: Bool) -> String? {
        increaseContrast && !state.highContrast ? systemNote : nil
    }
}
