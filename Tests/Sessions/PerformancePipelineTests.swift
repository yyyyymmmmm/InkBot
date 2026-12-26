import Foundation
import Synchronization
import Testing
@testable import InkBot

@MainActor @Suite(.serialized) struct PerformancePipelineTests {
    @Test func launchSeedOwnsDecodedProfilesAndPhotoIndexIncludingMisses() async throws {
        let client = BotsFakeGatewayClient()
        let account = client.account
        let directory = BotsTest.tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let missing = await LaunchStoreSnapshot.load(account: account, directory: directory)
        let roster = RosterDisk.url(directory, RosterDisk.rosterKind, account)
        let rows: [JSONValue] = [BotsTest.row("ivy", display: "Ivy"), .null, BotsTest.row("ivy", display: "Wren")]
        try JSONEncoder().encode(RosterCacheFile(at: 1000, profiles: rows)).write(to: roster)
        let folder = BotPhotoStore.folder(directory, account)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(BotPhotoStore.indexName)
        let file = BotPhotoIndexFile(order: ["ivy"], assets: true)
        try JSONEncoder().encode(file).write(to: url)
        let seed = await LaunchStoreSnapshot.load(account: account, directory: directory)
        #expect(seed.profiles.map(\.name) == ["ivy"])
        #expect(seed.profiles.first?.displayName == "Ivy")
        let cold = BotStore(client: client, account: account, cacheDirectory: directory, autoStart: false, snapshot: missing)
        defer { cold.stop() }
        #expect(cold.profiles.isEmpty)
        #expect(cold.photos.order.isEmpty)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.removeItem(at: roster)
        let warm = BotStore(client: client, account: account, cacheDirectory: directory, autoStart: false, snapshot: seed)
        defer { warm.stop() }
        #expect(warm.photos.order == ["ivy"])
        #expect(warm.photos.supportsAssets)
        #expect(warm.profiles == seed.profiles)
        var other = account
        other.id = "https://example.com|wren"
        let isolated = BotStore(client: BotsFakeGatewayClient(account: other), account: other, cacheDirectory: directory,
                                autoStart: false, snapshot: seed)
        defer { isolated.stop() }
        #expect(isolated.profiles.isEmpty)
        #expect(isolated.photos.order.isEmpty)
        #expect(!isolated.photos.supportsAssets)
        #expect(client.restCalls.isEmpty)
    }

    @Test func archiveSearchReusesAccountSnapshotAndSharesOneRead() async throws {
        let client = BotsFakeGatewayClient()
        let directory = BotsTest.tempDirectory()
        client.onREST { _, _, _, _ in
            try await Task.sleep(for: .milliseconds(30))
            return Data(#"{"sessions":[{"id":"done","profile":"ivy","source":"desktop","archived":true,"title":"Demo","message_count":2},{"id":"live","profile":"ivy","archived":false,"pinned":true}]}"#.utf8)
        }
        let store = SessionStore(client: client, account: client.account, cacheDirectory: directory,
                                 timing: .fast, autoStart: false)
        let first = Task { await store.loadArchived() }
        let second = Task { await store.loadArchived() }
        _ = await first.value
        _ = await second.value
        #expect(client.restCalls.count == 1)
        #expect(store.archivedSessions.map(\.id) == ["done"])
        store.stop()
        RosterDiskWriter.shared.flush()

        let seed = await LaunchStoreSnapshot.load(account: client.account, directory: directory)
        let warm = SessionStore(client: client, account: client.account, cacheDirectory: directory,
                                timing: .fast, autoStart: false, snapshot: seed)
        defer { warm.stop() }
        #expect(warm.archivedLoadState == .idle)
        let row = try #require(warm.archivedSessions.first)
        #expect(warm.matchesLocalSearch(row, query: "demo"))
        #expect(client.restCalls.count == 1)
        var other = client.account
        other.id = "https://example.com|wren"
        other.baseURL = URL(string: "https://example.com")!
        other.username = "wren"
        let isolated = SessionStore(client: BotsFakeGatewayClient(account: other), account: other,
                                    cacheDirectory: directory, timing: .fast, autoStart: false, snapshot: seed)
        defer { isolated.stop() }
        #expect(isolated.archivedSessions.isEmpty)
        client.onREST { _, _, _, _ in Data("{}".utf8) }
        let kept = await warm.loadArchived()
        #expect(kept && warm.archivedSessions.map(\.id) == ["done"])
        warm.forget(id: "done", profile: "ivy", deleting: true)
        RosterDiskWriter.shared.flush()
        let afterDelete = SessionStore(client: client, account: client.account, cacheDirectory: directory,
                                       timing: .fast, autoStart: false)
        defer { afterDelete.stop() }
        #expect(afterDelete.archivedSessions.isEmpty)
    }

    @Test func localSearchKeepsSameIDInOtherProfilesSeparate() throws {
        let client = BotsFakeGatewayClient()
        let store = SessionStore(client: client, account: client.account, cacheDirectory: BotsTest.tempDirectory(),
                                 timing: .fast, autoStart: false)
        defer { store.stop() }
        store.recents = ["ivy", "wren"].map { SidebarSessionRow(id: "same", profile: $0, source: "desktop", messageCount: 2) }
        store.recents[0].cwd = "/demo/alpha"
        store.recents[1].lineageRootId = "original"
        store.rebuild()
        let ivy = try #require(store.sessions.first { $0.profile == "ivy" })
        let wren = try #require(store.sessions.first { $0.profile == "wren" })
        #expect(store.matchesLocalSearch(ivy, query: "alpha"))
        #expect(!store.matchesLocalSearch(wren, query: "alpha"))
        #expect(store.matchesLocalSearch(wren, query: "original"))
        #expect(!store.matchesLocalSearch(ivy, query: "original"))
    }

    @Test func concurrentBotChecksShareAnRPCWithoutCachingAbsence() async throws {
        let client = BotsFakeGatewayClient()
        client.on("session.list") { _ in
            try await Task.sleep(for: .milliseconds(30))
            return ["sessions": []]
        }
        let store = BotStore(client: client, account: client.account, cacheDirectory: BotsTest.tempDirectory(),
                             timing: .fast, autoStart: false)
        defer { store.stop() }
        let first = Task { try await store.registryLookup(name: "ivy", displayName: "Ivy") }
        let second = Task { try await store.registryLookup(name: "ivy", displayName: "Ivy") }
        _ = try await first.value
        _ = try await second.value
        #expect(client.calls("session.list").count == 1)
        client.on("session.list") { _ in ["sessions": [["title": "Bot Chat", "id": "new", "preview": "Hello"]]] }
        let fresh = try await store.registryLookup(name: "ivy", displayName: "Ivy")
        #expect(fresh?.id == "new")
        #expect(client.calls("session.list").count == 2)
    }

    @Test func snapshotSurvivesRemovalAndSlimReadPublishesOnce() async throws {
        let client = BotsFakeGatewayClient()
        let directory = BotsTest.tempDirectory()
        let account = client.account
        let rows = [BotsTest.row("ivy")]
        let url = RosterDisk.url(directory, RosterDisk.rosterKind, account)
        try JSONEncoder().encode(RosterCacheFile(at: 1000, profiles: rows)).write(to: url)
        let seed = await LaunchStoreSnapshot.load(account: account, directory: directory)
        try FileManager.default.removeItem(at: url)
        let store = BotStore(client: client, account: account, cacheDirectory: directory,
                             timing: .fast, autoStart: false, snapshot: seed)
        defer { store.stop() }
        #expect(store.phase == .cache)
        #expect(store.bots.first?.id == "ivy")
        #expect(!seed.matches(account, BotsTest.tempDirectory()))
        var slim = 0
        store.onSlimReady = { slim += 1 }
        client.on("profiles.list") { _ in BotsTest.profilesResult(rows) }
        store.start()
        #expect(await BotsTest.waitUntil { store.phase == .full })
        #expect(slim == 1)
    }

    @Test func previewWindowPausesAndCachesValidEmptyTails() async throws {
        let client = BotsFakeGatewayClient()
        let activity = Mutex((current: 0, high: 0))
        client.onREST { _, path, _, _ in
            guard path.hasSuffix("/messages") else { throw CancellationError() }
            activity.withLock { state in
                state.current += 1
                state.high = max(state.current, state.high)
            }
            defer { activity.withLock { $0.current -= 1 } }
            try await Task.sleep(for: .milliseconds(3))
            return Data(#"{"messages":[]}"#.utf8)
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: client.account, cacheDirectory: BotsTest.tempDirectory(),
                                 timing: timing, autoStart: false)
        defer { store.stop() }
        store.recents = (0..<500).map { SidebarSessionRow(id: "chat-\($0)", profile: "ivy", source: "desktop",
                                                          lastActive: Double(500 - $0), messageCount: 2) }
        store.rebuild()
        store.setListVisible(false)
        store.refreshLatest()
        #expect(store.latestReads.isEmpty && store.latestQueue.isEmpty)
        store.setListVisible(true)
        #expect(store.latestReads.count + store.latestQueue.count <= SessionLatestRules.window)
        #expect(await BotsTest.waitUntil { store.latestReads.isEmpty && store.latestQueue.isEmpty })
        #expect(activity.withLock { $0.high } <= SessionLatestRules.parallel)
        let before = client.restCalls.count
        #expect(before == SessionLatestRules.window)
        for _ in 0..<10 { store.refreshLatest() }
        #expect(store.latestQueue.isEmpty && store.latestReads.isEmpty)
        store.recents[0].messageCount = 3
        store.rebuild()
        store.refreshLatest()
        #expect(await BotsTest.waitUntil { client.restCalls.count > before && store.latestReads.isEmpty })
        #expect(client.restCalls.count == before + 1)
        store.appDidEnterBackground()
        store.latestMisses.removeAll()
        store.refreshLatest()
        #expect(store.latestQueue.isEmpty && store.latestReads.isEmpty)
    }

    @Test func projectResolutionInvalidatesWhenLinksOrFoldersChange() {
        let client = BotsFakeGatewayClient()
        let store = SessionStore(client: client, account: client.account, cacheDirectory: BotsTest.tempDirectory(),
                                 timing: .fast, autoStart: false)
        defer { store.stop() }
        let directory = "/demo/project/src"
        func key() -> String { store.projectKeyFor(cwd: directory, profile: "ivy") }
        #expect(key() == SessionProjects.homeKey)
        let project = SessionProject(id: "sample", label: "Sample", root: "/demo/project", paths: ["/demo/project"])
        store.projectsByProfile = ["otto": [project]]
        let expected = SessionProjects.keyAcrossProfiles(cwd: directory, profile: "ivy", projectsByProfile: store.projectsByProfile)
        #expect(expected != SessionProjects.homeKey)
        for _ in 0..<1000 { #expect(key() == expected) }
        store.projectsByProfile.removeAll()
        #expect(key() == SessionProjects.homeKey)
        store.prRepos = [SessionPRRepo(["project": "sample", "path": "/demo/project"])!]
        #expect(key() == "sample")
        store.prRepos = nil
        #expect(key() == SessionProjects.homeKey)
    }

    @Test func boundedRemoteSearchPublishesAndMaintainsRanking() async {
        let client = BotsFakeGatewayClient()
        let activity = Mutex((current: 0, high: 0))
        client.onREST { _, _, query, _ in
            activity.withLock { state in
                state.current += 1
                state.high = max(state.current, state.high)
            }
            defer { activity.withLock { $0.current -= 1 } }
            try await Task.sleep(for: .milliseconds(6))
            let profile = query.first { $0.name == "profile" }?.value ?? "none"
            let page: JSONValue = ["results": [["session_id": .string(profile), "snippet": "hello"]]]
            return try page.encoded()
        }
        let store = SessionStore(client: client, account: client.account, cacheDirectory: BotsTest.tempDirectory(),
                                 timing: .fast, autoStart: false)
        defer { store.stop() }
        let profiles = (0..<64).map { "demo-\($0)" }
        var publications: [Int] = []
        let result = await store.searchReporting("hello", profiles: profiles + profiles) { publications.append($0.count) }
        #expect(publications.first == 1)
        #expect(!result.failed && result.hits.count == profiles.count)
        #expect(Set(result.hits.map(\.profile)) == Set(profiles))
        #expect(client.restCalls.count == profiles.count)
        let peak = activity.withLock { $0.high }
        #expect(peak > 0 && peak <= 4)
    }

    @Test func fastLedgerDoesNotWaitForBackgroundRosterOrRestartIt() async throws {
        let client = BotsFakeGatewayClient()
        client.onREST { _, _, _, _ in Data(#"{"sessions":[{"id":"busy","profile":"ivy"}]}"#.utf8) }
        let ready = Mutex(false)
        client.on("subagent.roster") { _ in
            while !ready.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
            return [:]
        }
        let watch = WorkingLedgerWatch(client: client)
        watch.profiles = { ["ivy", "otto", "herald", "wren"] }
        watch.setWanted(true)
        defer { ready.withLock { $0 = true }; watch.stop() }
        #expect(await BotsTest.waitUntil { watch.storedIds.contains("busy") && client.calls("subagent.roster").count == 2 })
        for _ in 0..<1000 { watch.poke() }
        #expect(client.calls("subagent.roster").count == 2)
        ready.withLock { $0 = true }
        #expect(await BotsTest.waitUntil { client.calls("subagent.roster").count == 4 })
    }

    @Test func retryOnlyOnSchemaRejection() {
        #expect(OpenClawGatewayClient.shouldRetryList(RPCError(code: -32602, message: "invalid params", data: nil)))
        for code in [401, 403, 429, 500, -32601] {
            #expect(!OpenClawGatewayClient.shouldRetryList(RPCError(code: code, message: "unavailable", data: nil)))
        }
    }

    @Test func sidebarFastDecodeMatchesTypedMapAcrossScalars() async throws {
        let data = Data(#"{"recents":{"sessions":[{"id":"s","title":"🌱","profile":"ivy","message_count":7,"unread":true,"pinned":false,"last_active":10.5,"preview":null}]},"messaging":{"sessions":[]},"cron":{"sessions":[]}}"#.utf8)
        let before = try SidebarPayload.decode(JSONValue.parse(data))
        let after = try await SidebarPayload.decode(data: data)
        #expect(before == after)
        await #expect(throws: (any Error).self) { try await SidebarPayload.decode(data: Data("[bad".utf8)) }
    }
}
