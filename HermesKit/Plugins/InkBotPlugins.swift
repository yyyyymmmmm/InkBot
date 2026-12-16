import Foundation

// Keep old identifiers readable for stored preferences. InkBot ships no bundled
// gateway add-ons and does not install or update these through its catalog.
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
