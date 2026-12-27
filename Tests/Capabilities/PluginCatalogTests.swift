// [find-plugins] The Hermes plugin catalog as the docs site publishes it (/docs/api/plugins.json): reading, the words
// a row and a page show, search, and the install call.

import Foundation
import Testing
@testable import InkBot

@Suite struct PluginCatalogTests {
    private let sample = """
    [
      {"name": "mem0", "description": "Mem0 memory provider — server-side LLM fact extraction with semantic search. Maintained by Mem0. Disclosure — conversation turns go to api.mem0.ai in platform mode.",
       "repo": "https://github.com/mem0ai/mem0", "sha": "43849c6e9d4d773b83a8144b6373aedc67241a5d", "tier": "community", "category": "memory",
       "maintainer": "mem0ai", "subdir": "integrations/hermes-plugin-mem0", "requiresHermes": ">=0.22.3", "platforms": [],
       "capabilities": {"providesTools": [], "requiresEnv": ["MEM0_API_KEY"]}, "docsUrl": "https://github.com/mem0ai/mem0#readme",
       "version": "1.3.0", "image": "", "stars": 68262, "addedAt": "2026-10-06T04:17:19-07:00", "updatedAt": "2026-10-06T04:17:19-07:00"},
      {"name": "spotify", "description": "Spotify: play, queue and search music, e.g. by mood. Official.", "repo": "https://github.com/NousResearch/hermes-spotify",
       "sha": "1111111111111111111111111111111111111111", "tier": "official", "category": "tools", "maintainer": "NousResearch",
       "platforms": ["macos", "linux"], "capabilities": {"providesTools": ["spotify_play", "spotify_queue"]}, "stars": 1799},
      {"name": "panes", "description": "A pane for the desktop.", "repo": "https://github.com/acme/panes", "sha": "2222222222222222222222222222222222222222",
       "category": "desktop", "maintainer": "acme", "stars": "many"},
      {"name": "odd", "description": "Unknown shelf.", "repo": "https://github.com/acme/odd", "sha": "3333333333333333333333333333333333333333", "category": "nonsense", "maintainer": "acme"},
      {"name": "bad-repo", "description": "Not https.", "repo": "git@github.com:acme/x", "sha": "4444444444444444444444444444444444444444"},
      {"description": "no name"}
    ]
    """

    private func entries() throws -> [PluginCatalogEntry] { try PluginCatalogEntry.decode(Data(sample.utf8)) }

    @Test func readsThePublishedList() throws {
        let list = try entries()
        #expect(list.map(\.name) == ["mem0", "spotify", "panes", "odd"], "no name or a repo that isn't https is skipped; order kept")
        let mem0 = list[0]
        #expect(mem0.category == .memory)
        #expect(mem0.stars == 68262)
        #expect(mem0.requiresEnv == ["MEM0_API_KEY"])
        #expect(mem0.image == nil, "an empty image is none")
        #expect(mem0.addedAt != nil)
        #expect(mem0.installIdentifier == "https://github.com/mem0ai/mem0#integrations/hermes-plugin-mem0")
        #expect(list[1].installIdentifier == "https://github.com/NousResearch/hermes-spotify")
        #expect(list[2].stars == nil, "a field of the wrong type is missing, not a failed list")
        #expect(list[2].tier == "community", "no tier is community")
        #expect(list[3].category == .general, "an unknown shelf is General")
    }

    @Test func wordsForRowsAndPages() throws {
        let list = try entries()
        let mem0 = list[0], spotify = list[1]
        #expect(mem0.about == "Mem0 memory provider — server-side LLM fact extraction with semantic search. Maintained by Mem0.")
        #expect(mem0.disclosure == "Conversation turns go to api.mem0.ai in platform mode.")
        #expect(mem0.summary == "Mem0 memory provider — server-side LLM fact extraction with semantic search.")
        #expect(spotify.summary == "Play, queue and search music, e.g. by mood.", "the name it starts with is dropped; 'e.g.' doesn't end it")
        #expect(spotify.disclosure == nil)
        #expect(spotify.tierWord == String(localized: "Official"))
        #expect(mem0.tierWord == nil)
        #expect(spotify.platformWords == "macOS and Linux")
        #expect(mem0.platformWords == nil)
        #expect(mem0.hermesWords == String(localized: "\("0.22.3") or newer"))
        #expect(mem0.pageURL?.absoluteString == "https://hermes-agent.nousresearch.com/marketplace/mem0")
        #expect(PluginCatalogEntry.firstSentence(String(repeating: "word ", count: 60)).hasSuffix("…"))
        #expect(68262.starWords == "68k")
        #expect(1799.starWords == "1.8k")
        #expect(2000.starWords == "2k")
        #expect(412.starWords == "412")
    }

    @Test func inkBotGatewayPluginsUseStableIDsAndBrandedTitles() throws {
        for (id, title) in [("inkbot-bridge", "Mobile Link"), ("inkbot-browser", "Browser"),
                            ("inkbot-proactive", "Proactive"), ("inkbot-screen", "Screen Sharing")] {
            let info = try #require(PluginInfo.read(["name": .string(id), "version": "1"]))
            #expect(info.name == id)
            #expect(info.title == title)
            #expect(!PluginCatalogEntry.isRetired(id))
        }
        #expect(DisplayName.title("example-tools") == "Example Tools")
    }

    @Test func catalogDropsRetiredAddOnsAndKeepsCurrentGatewayPlugins() throws {
        for name in ["push", "browser", "theme", "screen", "proactive", "gbrain"] {
            #expect(PluginCatalogEntry.isRetired("hermes-hq-" + name))
        }
        #expect(!PluginCatalogEntry.isRetired("web-clipper"))
        let payload = Data(#"""
        [
          {"name":"hermes-hq-browser","repo":"https://example.com/legacy"},
          {"name":"inkbot-browser","repo":"https://example.com/demo"},
          {"name":"dispatch-browser","repo":"https://example.com/old"},
          {"name":"web-clipper","repo":"https://example.com/tools"}
        ]
        """#.utf8)
        #expect(try PluginCatalogEntry.decode(payload).map(\.name) == ["inkbot-browser", "web-clipper"])
    }

    @Test func searchRanksNamesFirstAndNeedsEveryWord() throws {
        let list = try entries()
        #expect(PluginCatalogEntry.search(list, "spot").map(\.name) == ["spotify"])
        #expect(PluginCatalogEntry.search(list, "memory").first?.name == "mem0", "the shelf and the words find it")
        #expect(PluginCatalogEntry.search(list, "music mood").map(\.name) == ["spotify"])
        #expect(PluginCatalogEntry.search(list, "music nothing-like-this").isEmpty, "every word has to be somewhere")
        #expect(PluginCatalogEntry.search(list, "acme").map(\.name) == ["panes", "odd"], "the maker finds theirs, list order kept")
        #expect(PluginCatalogEntry.search(list, "  ").count == list.count)
    }

    @MainActor @Test func installedPluginSearchUsesTheDisplayedNameAndKeepsTheOriginalRows() throws {
        let services = CapabilitiesFakeServices(CapabilitiesStore(client: BotsFakeGatewayClient()))
        let model = CapabilitiesModel(services: services, profile: "ivy", tab: .plugins)
        let clipper = try #require(PluginInfo.read(["name": "web-clipper", "key": "catalog:web-clipper",
                                                   "description": "Save café menus.", "catalog_name": "page-saver"]))
        let notes = try #require(PluginInfo.read(["name": "notes", "description": "Save notes.", "status": "enabled"]))
        model.plugins = [clipper, notes]

        for query in ["Web Clipper", "web-clipper", "  CAFE   clip  ", "page-saver"] {
            model.query = query
            #expect(model.shownPlugins == [clipper], "\(query)")
        }
        model.query = "clip notes"
        #expect(model.shownPlugins.isEmpty)
        for query in ["save", " \n ", ""] {
            model.query = query
            #expect(model.shownPlugins == [clipper, notes])
        }
    }

    @MainActor @Test func discoveryWaitsForKnownEmptyAndKeepsAnExplicitChoice() throws {
        let model = CapabilitiesModel(services: CapabilitiesFakeServices(CapabilitiesStore(client: BotsFakeGatewayClient())),
                                      profile: "ivy", tab: .plugins)
        #expect(model.showInstalledPlugins)
        model.pluginPreview = []
        #expect(!model.showInstalledPlugins)
        model.plugins = [try #require(PluginInfo.read(["name": "notes"]))]
        #expect(model.showInstalledPlugins)
        model.showInstalledPlugins = true
        model.plugins = []
        #expect(model.showInstalledPlugins, "a later empty reply should not move the user")
        model.showInstalledPlugins = false
        model.plugins = [try #require(PluginInfo.read(["name": "notes"]))]
        #expect(!model.showInstalledPlugins)
    }

    @MainActor @Test func previewIsScopedToTheProfileAndNeverExposesControls() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { PagesCache.flush(); try? FileManager.default.removeItem(at: root) }
        let store = CapabilitiesStore(client: BotsFakeGatewayClient())
        store.pluginLists = PluginListCache(root: root)
        let services = CapabilitiesFakeServices(store)
        let clipper = try #require(PluginInfo.read(["name": "web-clipper", "version": "1", "key": "catalog:web-clipper"]))
        let retired = try #require(PluginInfo.read(["name": "hermes-hq-push"]))
        let bridge = try #require(PluginInfo.read(["name": "inkbot-bridge"]))
        store.pluginLists.store([clipper, retired, bridge], account: store.client.account, profile: "ivy")
        let ivy = CapabilitiesModel(services: services, profile: "ivy", tab: .plugins)
        ivy.seedPluginList()
        #expect(ivy.plugins == nil)
        #expect(ivy.shownPluginPreview.map(\.name) == ["web-clipper", "inkbot-bridge"])
        ivy.query = "web clipper"
        #expect(ivy.shownPluginPreview.count == 1)
        ivy.query = "notes"
        #expect(ivy.shownPluginPreview.isEmpty)
        let otto = CapabilitiesModel(services: services, profile: "otto", tab: .plugins)
        otto.seedPluginList()
        #expect(otto.pluginPreview == nil)
        store.recentPluginLists["ivy"] = (Date(), [clipper, retired, bridge])
        ivy.seedPluginList()
        #expect(ivy.pluginPreview == nil)
        #expect(ivy.plugins == [clipper, bridge])
        #expect(!ivy.fresh("plugins"), "a warm first frame cannot suppress revalidation")
    }

    @MainActor @Test func discoveryHidesInstalledAliasesAndChecksInstallEligibility() throws {
        let store = CapabilitiesStore(client: BotsFakeGatewayClient())
        let services = CapabilitiesFakeServices(store)
        let model = CapabilitiesModel(services: services, profile: "ivy", tab: .plugins)
        let catalog = try entries()
        let page = PluginCatalogEntryModel(parent: model, entry: catalog[0])
        #expect(!page.canInstall, "catalog metadata may arrive before the installed list")
        model.plugins = []
        #expect(page.canInstall)
        store.readOnlyGateway = true
        #expect(!page.canInstall)
        store.readOnlyGateway = false
        model.plugins = [try #require(PluginInfo.read(["name": "memory-plugin", "catalog_name": "mem0"]))]
        #expect(!page.canInstall)
        #expect(model.pluginDiscoveries(in: catalog).map(\.name) == ["spotify", "panes", "odd"])
        model.query = "mem0"
        #expect(model.shownPlugins.count == 1)
        #expect(model.pluginDiscoveries(in: catalog).isEmpty, "the installed row owns this result")
        model.query = "music mood"
        #expect(model.pluginDiscoveries(in: catalog).map(\.name) == ["spotify"])
    }

    @Test func picksSpreadAcrossKinds() throws {
        let list = try entries()
        let memories = (0..<4).map { i in var e = list[0]; e.name = "memory-\(i)"; return e }
        let picks = PluginCatalogEntry.picks(memories + list.dropFirst(), count: 4)
        #expect(picks.map(\.name) == ["memory-0", "memory-1", "spotify", "panes"], "two of a kind, then the next kinds in order")
    }

    @MainActor @Test func discoveryFindsLocalizedPurposesAndSkipsInstalledAliases() throws {
        let services = CapabilitiesFakeServices(CapabilitiesStore(client: BotsFakeGatewayClient()))
        let model = CapabilitiesModel(services: services, profile: "ivy", tab: .plugins)
        var catalog = try entries()
        catalog[0].description = "Memory provider."
        let words = try #require(catalog[0].shortPurpose)
        model.query = words
        model.plugins = []
        #expect(model.pluginDiscoveries(in: catalog).map(\.name) == ["mem0"])
        model.plugins = [try #require(PluginInfo.read(["name": "notes", "catalog_name": "mem0", "description": .string(words)]))]
        #expect(model.pluginDiscoveries(in: catalog).isEmpty)
    }

    @MainActor @Test func oldDetailAndInstallDraftAreInertAfterChangingAccount() throws {
        let services = CapabilitiesFakeServices(CapabilitiesStore(client: BotsFakeGatewayClient()))
        let model = CapabilitiesModel(services: services, profile: "ivy", tab: .plugins)
        let plugin = try #require(PluginInfo.read(["name": "notes", "key": "git:notes", "source": "git"]))
        model.plugins = [plugin]
        let details = PluginPageModel(parent: model, plugin: plugin)
        let draft = PluginInstallState(model: model)
        draft.repo = "acme/notes"
        let listing = PluginCatalogEntryModel(parent: model, entry: try entries()[0])
        #expect(details.canEdit)
        #expect(draft.canInstall)
        #expect(listing.canInstall)
        services.account = nil
        #expect(details.plugin == nil)
        #expect(!details.canEdit)
        #expect(!draft.canInstall)
        #expect(!listing.canInstall)
    }

    @Test func installsByCatalogName() {
        #expect(PluginAction.installCatalog(name: "mem0", enable: true).params(profile: "ivy")
                == ["profile": "ivy", "action": "install", "catalog_name": "mem0", "enable": true])
        #expect(PluginAction.installCatalog(name: "mem0", enable: true).timeout == .seconds(120))
        #expect(PluginCatalogEntryModel.predatesCatalogName(RPCError(code: 4019, message: "plugins.install requires 'identifier' or 'repo'")))
        #expect(!PluginCatalogEntryModel.predatesCatalogName(RPCError(code: 5026, message: "install failed")))
    }

    @Test func installedRowsCarryTheirCatalogName() throws {
        let row = try JSONValue.parse(Data(#"{"name": "mem0-plugin", "catalog_name": "mem0", "source": "catalog", "status": "enabled"}"#.utf8))
        #expect(PluginInfo.read(row)?.catalogName == "mem0")
    }

    @Test func settingsSearchFindsPlugins() {
        #expect(SettingsSearch.results("plugins", in: SettingsSearch.rootPages).first?.label == String(localized: "Plugins"))
        #expect(SettingsSearch.results("add-ons", in: SettingsSearch.rootPages).contains { $0.label == String(localized: "Plugins") })
    }
}

@Suite struct InkBotInstallReviewTests {
    @Test func reviewOnlyForKnownSourceAndCautionVerdict() {
        let id = "inkbot-bridge"
        let source = InkBotPluginDeployment.source(id)
        let report = "Security scan blocked plugin install: Requires confirmation (caution verdict, 79 findings)\n\nScan: inkbot-bridge (" + source + "/community)  Verdict: CAUTION\n  HIGH network"
        #expect(InkBotPluginDeployment.caution(report, id: id))
        #expect(!InkBotPluginDeployment.caution(report, id: "inkbot-screen"))
        #expect(!InkBotPluginDeployment.caution(report.replacingOccurrences(of: source, with: "example.com"), id: id))
        #expect(!InkBotPluginDeployment.caution(report.replacingOccurrences(of: "CAUTION", with: "DANGEROUS"), id: id))
        #expect(!InkBotPluginDeployment.caution("download failed: " + report, id: id))
        #expect(!InkBotPluginDeployment.caution("Requires confirmation", id: id))
    }
    @Test func higherVersionsNeverAutoDowngradeAndUnknownVersionsHaveNoOffer() {
        for installed in ["0.1.0", "0.1.1", "0.2.0", "0.9.94", "3.13.1", "0.8.0-beta.1", "", "unknown", "12345678", "0.0.1+"] {
            #expect(!InkBotPluginDeployment.shouldUpdate(id: "inkbot-bridge", from: installed, to: "0.1.0"))
        }
        #expect(InkBotPluginDeployment.shouldUpdate(id: "inkbot-bridge", from: "0.1.0-beta.2", to: "0.1.0"))
        #expect(InkBotPluginDeployment.shouldUpdate(id: "inkbot-bridge", from: "0.1.9", to: "0.1.10"))
        #expect(!InkBotPluginDeployment.shouldUpdate(id: "other", from: "0.1.1", to: "0.1.2"))
    }

    @Test func requiresMatchingUnpinnedGatewayTarget() throws {
        let sha = String(repeating: "a", count: 40)
        var info = try #require(PluginInfo.read(["name": "inkbot-bridge", "source": "git", "version": "0.1.0",
                                                  "update_available": true, "update_target": .string(sha)]))
        #expect(InkBotPluginDeployment.canUpdate(info, target: "0.1.1", commit: sha))
        #expect(!InkBotPluginDeployment.canUpdate(info, target: "0.1.1", commit: String(repeating: "b", count: 40)))
        info.source = "user"
        #expect(!InkBotPluginDeployment.canUpdate(info, target: "0.1.1", commit: sha))
        info.catalogName = "inkbot-bridge"
        info.catalogVersion = "0.1.1"
        info.catalogSha = sha
        #expect(InkBotPluginDeployment.canUpdate(info, target: "0.1.1", commit: sha))
        info.updateAvailable = false
        #expect(!InkBotPluginDeployment.canUpdate(info, target: "0.1.1", commit: sha))
    }
}

@Suite struct InkBotDeploymentInspectionTests {
    @Test func unsupportedInspectActionsBecomePlainCopy() {
        #expect(InkBotPluginDeployment.isUnsupportedAction(RPCError(code: 4017, message: "unknown action: inspect", data: nil)))
        #expect(InkBotPluginDeployment.isUnsupportedAction(RPCError(code: -32601, message: "method not found", data: nil)))
        // 4000 is invalid params (not "this gateway predates inspect"); 5026 is the security scan refusal.
        #expect(!InkBotPluginDeployment.isUnsupportedAction(RPCError(code: 4000, message: "invalid params", data: nil)))
        #expect(!InkBotPluginDeployment.isUnsupportedAction(RPCError(code: 5026, message: "scan blocked", data: nil)))
    }

    @Test func standalonePluginIdentityDoesNotNeedAgentFields() {
        let standalone: JSONValue = ["ok": true, "name": "inkbot-bridge",
                                     "sha": "0123456789abcdef0123456789abcdef01234567"]
        #expect(InkBotPluginDeployment.inspectedIdentity(standalone) == "inkbot-bridge")
        #expect(InkBotPluginDeployment.inspectedIdentity(["plugin_name": "inkbot-browser"]) == "inkbot-browser")
        #expect(InkBotPluginDeployment.inspectedIdentity(["agent_name": "acme"]) == "acme")
        #expect(InkBotPluginDeployment.inspectedIdentity(["agent": true]) == nil)
    }

    @Test @MainActor func inspectErrorNeverReachesTheViewAsRawRPC() async throws {
        let client = BotsFakeGatewayClient()
        client.on("plugins.manage") { params in
            guard params["action"]?.string == "list" else {
                throw RPCError(code: 4017, message: "unknown action: inspect", data: nil)
            }
            return ["plugins": []]
        }
        let deployment = InkBotPluginDeployment(client: client, profile: "otto", releaseFeed: { _ in
            .init(versions: ["inkbot-bridge": "0.1.1"], commit: String(repeating: "a", count: 40), tag: "v1")
        })
        let items = try await deployment.check()
        let bridge = try #require(items.first { $0.id == "inkbot-bridge" })
        do {
            _ = try await deployment.prepare(bridge)
            Issue.record("prepare should fail when the gateway cannot inspect")
        } catch {
            #expect(!(error is RPCError))
            #expect((error as? LocalizedError)?.errorDescription == String(localized: "This version of Hermes doesn’t support pre-install checks. Update Hermes and try again."))
        }
    }

    @Test @MainActor func standaloneInspectWithNameAndCommitPrepares() async throws {
        let client = BotsFakeGatewayClient()
        let sha = String(repeating: "a", count: 40)
        client.on("plugins.manage") { params in
            switch params["action"]?.string {
            case "list":
                return ["plugins": []]
            case "inspect":
                return ["ok": true, "name": "inkbot-bridge", "sha": .string(sha),
                        "capabilities": ["declared": ["network.http"], "hash": "cap-hash-1"]]
            default:
                throw RPCError(code: 4000, message: "invalid action", data: nil)
            }
        }
        let deployment = InkBotPluginDeployment(client: client, profile: "otto", releaseFeed: { _ in
            .init(versions: ["inkbot-bridge": "0.1.1"], commit: String(repeating: "a", count: 40), tag: "v1")
        })
        let items = try await deployment.check()
        let bridge = try #require(items.first { $0.id == "inkbot-bridge" })
        let ready = try await deployment.prepare(bridge)
        #expect(client.calls("plugins.manage").last?.params["ref"]?.string == sha)
        #expect(ready.summary.contains(sha))
        #expect(ready.summary.contains(InkBotPluginDeployment.source("inkbot-bridge")))
    }

    @Test @MainActor func checkSeparatesCopiedPinnedAndHealthyPlugins() async throws {
        let client = BotsFakeGatewayClient()
        let sha = String(repeating: "a", count: 40)
        client.on("plugins.manage") { _ in
            ["plugins": [
                ["name": "inkbot-bridge", "source": "user", "status": "enabled", "version": "0.1.0"],
                ["name": "inkbot-browser", "source": "git", "status": "enabled", "version": "0.1.0",
                 "update_available": true, "pinned_sha": .string(sha), "update_target": .string(sha)],
                ["name": "inkbot-proactive", "source": "user", "status": "enabled", "version": "0.1.1"],
                ["name": "inkbot-screen", "source": "user", "status": "enabled", "version": "0.1.1"]
            ]]
        }
        client.onREST { _, path, _, _ in
            guard path == "/api/plugins/inkbot-proactive/status" else { throw URLError(.timedOut) }
            return Data(#"{"plugin":"inkbot-proactive","version":"0.1.1","enabled":false}"#.utf8)
        }
        let deployment = InkBotPluginDeployment(client: client, profile: "otto", releaseFeed: { _ in
            .init(versions: Dictionary(uniqueKeysWithValues: InkBotPluginNames.ids.map { ($0, "0.1.1") }), commit: sha, tag: "v1")
        })
        let items = try await deployment.check()
        #expect(items.map(\.state) == ["update", "update", "current", "unavailable"])
        #expect(items.filter(\.requiresManualUpdate).map(\.id) == ["inkbot-bridge", "inkbot-browser"])
        for item in items where item.requiresManualUpdate {
            do {
                _ = try await deployment.prepare(item)
                Issue.record("A manual update must not initiate a mutation")
            } catch { #expect(InkBotPluginDeployment.isDefiniteFailure(error)) }
        }
        #expect(client.calls("plugins.manage").count == 1)
    }

    @Test @MainActor func releaseLookupFailureDoesNotHideHealthyServicesOrSuggestRestart() async throws {
        let client = BotsFakeGatewayClient()
        client.on("plugins.manage") { _ in
            ["plugins": [
                ["name": "inkbot-bridge", "source": "user", "status": "enabled", "version": "0.1.1"],
                ["name": "inkbot-browser", "source": "user", "status": "enabled", "version": "0.1.1"],
                ["name": "inkbot-screen", "source": "user", "status": "enabled", "version": "0.1.1"]
            ]]
        }
        client.onREST { _, path, _, _ in
            switch path {
            case "/api/plugins/inkbot-bridge/status":
                return Data(#"{"plugin":"inkbot-bridge","pluginVersion":"0.1.0","version":6}"#.utf8)
            case "/api/plugins/inkbot-browser/health":
                return Data(#"{"ok":true,"installed":true,"version":"0.1.1"}"#.utf8)
            case "/api/plugins/inkbot-screen/health":
                return Data(#"{"plugin":"inkbot-screen","ok":true,"installed":true,"enabled":false}"#.utf8)
            default: throw URLError(.badURL)
            }
        }
        let deployment = InkBotPluginDeployment(client: client, profile: "otto", releaseFeed: { _ in nil })
        let items = try await deployment.check()
        #expect(items.map(\.state) == ["restart", "current", "missing", "current"])
        #expect(items.allSatisfy { !$0.releaseKnown && $0.action == nil })
    }

    @Test @MainActor func noReleaseOrMismatchedInspectionCannotInstall() async throws {
        let client = BotsFakeGatewayClient()
        client.on("plugins.manage") { params in
            if params["action"]?.string == "list" { return ["plugins": []] }
            return ["ok": true, "name": "inkbot-bridge", "sha": .string(String(repeating: "b", count: 40))]
        }
        var deployment = InkBotPluginDeployment(client: client, profile: "otto", releaseFeed: { _ in nil })
        let unavailable = try await deployment.check()
        #expect(unavailable.allSatisfy { !$0.releaseKnown && $0.action == nil })
        deployment.releaseFeed = { _ in
            .init(versions: ["inkbot-bridge": "0.1.1"], commit: String(repeating: "a", count: 40), tag: "v1")
        }
        let items = try await deployment.check()
        let bridge = try #require(items.first { $0.id == "inkbot-bridge" })
        do {
            _ = try await deployment.prepare(bridge)
            Issue.record("A mismatched commit must not be installed")
        } catch { #expect(InkBotPluginDeployment.isDefiniteFailure(error)) }
        #expect(!client.calls("plugins.manage").contains { $0.params["action"]?.string == "install" })
    }
}
