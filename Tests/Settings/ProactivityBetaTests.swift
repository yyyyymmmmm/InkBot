import Testing
@testable import HermesHQNative

@MainActor @Suite("Retired add-ons in Settings")
struct ProactivityBetaTests {
    @Test func oldLinksDoNotRestoreInstallers() {
        let retired = ["proactivity-beta", "proactivity-beta:morning", "proactivity-beta:advanced",
                       "proactivity-beta:history", "more:" + PluginCatalogEntry.gbrainRowID]
        for key in retired {
            #expect(SettingsDirectory.retiredTool(key))
            #expect(SettingsDestination(storageKey: key) == nil)
            #expect(SettingsDestination.section(forRootID: key) == nil)
        }
        for openClaw in [true, false] {
            let directory = SettingsDirectory(openClaw: openClaw, connected: true, hasConfig: true,
                                              moreIDs: [PluginCatalogEntry.gbrainRowID, "profiles"])
            #expect(!directory.contains(.more(PluginCatalogEntry.gbrainRowID)))
            #expect(directory.contains(.more("profiles")))
            #expect(directory.contains(.appearance))
        }
    }

    @Test func searchExcludesRetiredSettingsAndKeepsGeneralPluginTools() {
        let entries = SettingsSearch.index(schema: [:])
        for entry in entries {
            guard case .root(let id) = entry.target else { continue }
            #expect(!SettingsDirectory.retiredTool(id))
        }
        #expect(entries.contains { $0.target == .root("plugins") })
    }
}
