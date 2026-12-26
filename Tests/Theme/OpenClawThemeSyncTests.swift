// Retired wire names still round trip. No OpenClaw palette can replace the app’s two modes.
import Foundation
import Testing
@testable import InkBot

@MainActor @Suite struct OpenClawThemeSyncTests {
    private var openClaw: ThemeSet { ThemeResolver.resolve(ThemeState(side: .openClaw)) }

    @Test func localThemesUseStableWireNamesAndReadAllOlderAliases() throws {
        let mapping = ["ios": "claw", "notion": "knot", "github": "tide", "codex": "beacon",
                       "claude": "absolutely", "vscode": "phosphor", "deepseek": "miami", "paper": "manuscript"]
        #expect(Set(mapping.keys).isDisjoint(with: SkinCatalog.list(for: .openClaw).map(\.id)))
        for (local, wire) in mapping {
            #expect(OpenClawThemeSync.gatewayThemeId(fromLocalSkinId: local) == wire)
            #expect(OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: wire) == local)
        }
        let all = mapping.map { ($0.value, $0.key) } + [("dash", "paper"), ("rose", "claude"), ("crt", "vscode")]
        for (wire, local) in all {
            let old = "oc-" + wire
            #expect(OpenClawThemeSync.gatewayThemeId(fromLocalSkinId: old) == wire)
            #expect(OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: old) == local)
            #expect(OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: wire.uppercased()) == local)
            #expect(OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: "user/" + wire) == nil)
            #expect(SkinCatalog.resolved(stored: old, on: .openClaw).id == SkinCatalog.defaultID)
            #expect(SkinCatalog.skin(old, on: .openClaw) == nil)
        }
        #expect(OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: "Rosé") == "claude")
        #expect(OpenClawThemeSync.gatewayThemeId(fromLocalSkinId: "nous") == nil)
        #expect(OpenClawThemeSync.gatewayThemeId(fromLocalSkinId: "oc-unknown") == nil)
        #expect(OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: "unknown") == nil)
    }

    @Test func userThemeWithABuiltInNameIsNeverAppliedLocally() {
        let catalog = OpenClawThemeCatalog(response: [
            "current": ["id": "tide"],
            "themes": [["id": "tide", "name": "My Theme", "source": "user"]]
        ])
        #expect(catalog.localSkin == nil && catalog.currentName == "My Theme")
    }

    @Test func saveOnlyImportPreservesSelectionAndSinglePaletteImportLetsTheGatewayChoose() async throws {
        let fake = FakeOpenClawNativeClient()
        let definition: JSONValue = .object(["light": .object([:])])
        for apply in [false, true] {
            _ = try await OpenClawThemeSync.importTheme(
                client: fake, localId: "  Example_1 ", definition: definition, apply: apply, mode: apply ? "dark" : "light"
            )
            let call = try #require(fake.recordedCalls.last)
            #expect(call.method == "themes.import")
            #expect(call.params["id"]?.string == "example_1")
            #expect(call.params["apply"]?.bool == apply)
            #expect(call.params["mode"] == nil)
        }
        _ = try await OpenClawThemeSync.importTheme(client: fake, localId: "example", definition: definition, mode: "light")
        #expect(fake.recordedCalls.last?.params["mode"]?.string == "light")
    }

    @Test func importedDescriptorIsSeparateFromTheActiveSelection() {
        let original = OpenClawThemeCatalog(response: .object([
            "current": .object(["id": .string("rose"), "mode": .string("system")]),
            "themes": .array([.object(["id": .string("rose"), "name": .string("Rosé")])])
        ]))
        let saved: JSONValue = .object([
            "current": .object(["id": .string("rose"), "mode": .string("system")]),
            "theme": .object(["id": .string("user/rose"), "name": .string("Dawn")])
        ])
        let imported = OpenClawThemeCatalog(response: saved, updating: original)
        #expect(imported.currentName == "Rosé")
        #expect(imported.localSkin == nil)
        #expect(imported.themes.map(\.id) == ["rose", "user/rose"])
        #expect(OpenClawThemeCatalog(response: saved, updating: imported) == imported)
    }

    @Test func failedPullAndGatewayOnlyThemeNeverApplyAPreviousSelection() async {
        let fake = FakeOpenClawNativeClient()
        var applied: [String] = []
        let model = OpenClawThemeSyncViewModel(gateway: { fake }) { id, mode in
            applied.append("\(id)/\(mode?.rawValue ?? "")")
        }
        await ThemeTable.$testSet.withValue(openClaw) {
            fake.on("themes.list") { _, _ in
                .object(["current": .object(["id": .string("tide"), "mode": .string("dark")])])
            }
            await model.perform(.refresh)
            #expect(applied.isEmpty)
            await model.perform(.pull)
            #expect(applied.isEmpty)
            fake.on("themes.list") { _, _ in throw RPCError(code: -1, message: "Offline", data: nil) }
            await model.perform(.pull)
            #expect(model.errorMessage == "Offline")
            #expect(model.noticeMessage == nil)
            fake.on("themes.list") { _, _ in
                .object(["current": .object(["id": .string("user/tide"), "mode": .string("light")])])
            }
            await model.perform(.pull)
            #expect(model.errorMessage == nil)
            #expect(model.noticeMessage?.contains("only in the Control UI") == true)
            #expect(applied.isEmpty)
        }
    }

    @Test func onlyExplicitRemoteSelectionWritesAndHonorsTheReturnedMode() async throws {
        let fake = FakeOpenClawNativeClient()
        let model = OpenClawThemeSyncViewModel(gateway: { fake }) { _, _ in Issue.record("A save changed InkBot") }
        fake.on("themes.list") { _, _ in
            ["current": ["id": "claw", "mode": "light", "scope": "profile"],
             "themes": [["id": "user/example", "name": "Example"]]]
        }
        fake.on("themes.set") { params, _ in
            ["current": ["id": params["id"] ?? .null, "mode": "dark", "scope": "profile"]]
        }
        try await ThemeTable.$testSet.withValue(openClaw) {
            await model.perform(.refresh)
            #expect(model.canSave && model.canImport)
            await model.perform(.push)
            #expect(fake.recordedCalls.map(\.method) == ["themes.list"])
            let remote = try #require(model.catalog?.themes.first)
            await model.perform(.select(remote))
            #expect(fake.recordedCalls.map(\.method) == ["themes.list", "themes.set"])
            #expect(fake.recordedCalls.last?.params["id"]?.string == "user/example")
            #expect(fake.recordedCalls.last?.params["mode"] == nil)
            #expect(model.catalog?.currentMode == "dark")
            #expect(model.catalog?.localSkin == nil)
            #expect(model.catalog?.themes.first?.id == "user/example")
        }
    }

    @Test func responseFromAnOldConnectionIsIgnored() async {
        let first = FakeOpenClawNativeClient()
        let second = FakeOpenClawNativeClient()
        var gateway = first
        let model = OpenClawThemeSyncViewModel(gateway: { gateway }) { _, _ in Issue.record("Applied a stale theme") }
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        first.on("themes.list") { _, _ in
            started.continuation.finish()
            for await _ in resume.stream {}
            return .object(["current": .object(["id": .string("tide")])])
        }
        await ThemeTable.$testSet.withValue(openClaw) {
            let pending = Task { await model.perform(.pull) }
            for await _ in started.stream {}
            #expect(model.busy)
            await model.perform(.pull)
            gateway = second
            resume.continuation.finish()
            await pending.value
            #expect(first.recordedCalls.count == 1)
            #expect(model.catalog == nil)
            #expect(!model.busy)
        }
    }

    @Test func hermesAndReadOnlyOrUnsupportedConnectionsNeverWrite() async {
        let fake = FakeOpenClawNativeClient()
        let model = OpenClawThemeSyncViewModel(gateway: { fake }) { _, _ in Issue.record("Unexpected apply") }
        await ThemeTable.$testSet.withValue(ThemeResolver.resolve(.default)) {
            await model.observe()
            await model.perform(.push)
            #expect(model.connectionID == nil)
            #expect(fake.recordedCalls.isEmpty)
        }
        await ThemeTable.$testSet.withValue(openClaw) {
            fake.on("themes.list") { _, _ in
                .object(["current": .object(["id": .string("claw"), "scope": .string("gateway")])])
            }
            await model.perform(.refresh)
            #expect(!model.canSave && !model.canImport)
            await model.perform(.push)
            await model.perform(.importTheme)
            #expect(fake.recordedCalls.map(\.method) == ["themes.list"])
            fake.on("themes.list") { _, _ in throw RPCError(code: -32601, message: "Unknown method: themes.list", data: nil) }
            await model.observe()
            #expect(model.unavailable)
        }
    }

    @Test func followPicksUpAChangeDuringASaveWithoutWritingItBack() async throws {
        let fake = FakeOpenClawNativeClient()
        var applied: [String] = []
        let model = OpenClawThemeSyncViewModel(gateway: { fake }, follow: true) { id, _ in applied.append(id) }
        let finishSave = AsyncStream<Void>.makeStream()
        fake.on("themes.list") { _, _ in ["current": ["id": "claw"], "themes": [["id": "beacon"]]] }
        fake.on("themes.set") { _, _ in
            for await _ in finishSave.stream {}
            return ["current": ["id": "beacon"]]
        }
        try await ThemeTable.$testSet.withValue(openClaw) {
            let observer = Task { await model.observe() }
            defer { observer.cancel(); finishSave.continuation.finish() }
            try #require(await waitUntil { model.catalog?.currentId == "claw" && !model.busy })
            #expect(applied.isEmpty)
            let remote = try #require(model.catalog?.themes.first)
            let saving = Task { await model.perform(.select(remote)) }
            try #require(await waitUntil { fake.recordedCalls.last?.method == "themes.set" })
            fake.on("themes.list") { _, _ in ["current": ["id": "tide"]] }
            fake.emitOpenClawEvent(name: "users.prefs.changed", payload: ["keys": ["ui.theme"]])
            await Task.yield()
            finishSave.continuation.finish()
            await saving.value
            #expect(await waitUntil { model.catalog?.currentId == "tide" })
            #expect(applied.isEmpty)
            #expect(fake.recordedCalls.map(\.method) == ["themes.list", "themes.set", "themes.list"])
        }
    }

    @Test func preferenceEventsIgnoreUnrelatedChanges() {
        func affectsTheme(_ key: String) -> Bool {
            OpenClawThemeSync.affectsTheme(OpenClawServerEvent(
                name: "users.prefs.changed", payload: .object(["keys": .array([.string(key)])]), seq: nil, receivedAt: Date()
            ))
        }
        #expect(affectsTheme("ui.theme"))
        #expect(affectsTheme("ui.themeMode"))
        #expect(affectsTheme("ui.themeDefinition.example"))
        #expect(!affectsTheme("ui.language"))
    }
}
