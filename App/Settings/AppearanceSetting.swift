// Settings › Appearance (spec 1x-settings §3.5): System (default), Light or Dark for the whole app, on this device.
// Applied to every window before the first frame and at once on change.

import UIKit

enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "hqn.appearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: String(localized: "Follow System")
        case .light: String(localized: "Daytime")
        case .dark: String(localized: "Nighttime")
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    static var current: AppearanceSetting {
        get { UserDefaults.standard.string(forKey: key).flatMap(AppearanceSetting.init(rawValue:)) ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            applyEverywhere()
        }
    }

    /// Kept for callers inspecting legacy settings. The current palette always supports both modes.
    static var forcedBySkin: AppearanceSetting? { forced(by: ThemeTable.current.forcedDark) }

    static func forced(by forcedDark: Bool?) -> AppearanceSetting? {
        guard let forcedDark else { return nil }
        return forcedDark ? .dark : .light
    }

    static var shown: AppearanceSetting { current }

    static func apply(to window: UIWindow?) {
        guard let window else { return }
        window.overrideUserInterfaceStyle = Theme.shared.style(for: current.style)
        #if targetEnvironment(macCatalyst)
        if window.rootViewController is RootSplitController { MacGlassShell.apply(to: window) }
        window.updateTraitsIfNeeded()
        UINavigationBar.inkBotSyncPinnedStyles(in: window)
        #endif
    }

    static func applyEverywhere() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows { apply(to: window) }
        }
    }
}
