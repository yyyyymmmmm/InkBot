import Foundation

/// The four InkBot plugins and their names in the person's language: 手机互联 / 浏览器 / 主动提醒 / 屏幕共享
/// in Chinese, Mobile Link / Browser / Proactive / Screen Sharing in English. Every surface that
/// names a plugin (deployment page, update sheets, plugin lists, dashboard pages) reads them here, so the
/// name follows the app locale everywhere. The ids sent to the gateway never change.
nonisolated enum InkBotPluginNames {
    static let ids = ["inkbot-bridge", "inkbot-browser", "inkbot-proactive", "inkbot-screen"]

    static func title(_ id: String) -> String? {
        switch id {
        case "inkbot-bridge": String(localized: "Mobile Link")
        case "inkbot-browser": String(localized: "Browser")
        case "inkbot-proactive": String(localized: "Proactive")
        case "inkbot-screen": String(localized: "Screen Sharing")
        default: nil
        }
    }

    /// What the plugin is for, one line, in the person's language.
    static func purpose(_ id: String) -> String? {
        switch id {
        case "inkbot-bridge": String(localized: "Tasks, device collaboration and extension management")
        case "inkbot-browser": String(localized: "Watch and take over the browser")
        case "inkbot-proactive": String(localized: "Proactive reminders and briefs")
        case "inkbot-screen": String(localized: "Screen sharing; the Mac helper needs separate authorization")
        default: nil
        }
    }

    /// The locale deployment requests carry, so gateway-drawn catalog text comes back in the same language.
    static var localeParameter: String {
        Bundle.main.preferredLocalizations.first ?? Locale.current.identifier
    }
}

// Keep old identifiers readable for stored preferences (history: the pre-InkBot plugin names). InkBot ships
// no bundled gateway add-ons and does not install or update these through its catalog.
extension PluginCatalogEntry {
    nonisolated static let gbrainPluginName = "hermes-hq-gbrain"
    nonisolated static let gbrainRowID = "plugin-page." + gbrainPluginName
    private nonisolated static let retiredAddOns: Set<String> = [
        "hermes-hq-push", "dispatch-push", "hermes-hq-browser", "dispatch-browser",
        "hermes-hq-theme", "hermes-hq-screen", "dispatch-screen", "hermes-hq-proactive", gbrainPluginName
    ]

    nonisolated static func isRetired(_ name: String) -> Bool {
        retiredAddOns.contains(name.lowercased())
    }
}
