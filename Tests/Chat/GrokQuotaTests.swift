import Foundation
import Testing
@testable import InkBot

@MainActor @Suite struct GrokQuotaTests {
    private let catalog = ModelOptions(json: [
        "provider": "other", "model": "m", "providers": [
            ["slug": "other", "models": ["m"]],
            ["slug": "xai-oauth", "authenticated": true, "models": ["g"]]
        ]
    ])
    private let answer: JSONValue = [
        "status": "ok", "accounts": [
            ["id": "first", "state": "ready", "windows": [
                ["label": "Weekly", "used_percent": 26, "resets_at": "2099-01-01T01:00:00.000Z"]
            ]]
        ]
    ]

    @Test func singletonOnlyOnItsAuthenticatedProvider() throws {
        let supplement = try #require(GrokQuotaReading(answer))
        let merged = supplement.applying(to: catalog)
        #expect(merged.providers[1].usage?.windows.first?.usedPercent == 26)
        #expect(merged.providers[0] == catalog.providers[0])
        #expect(merged.model == "m")
        #expect(merged.provider == "other")
        #expect(merged.providers[1].usage?.accounts == nil)
        #expect(catalog.providers[1].usage == nil)
        for status: Bool? in [false, nil] {
            var other = catalog
            other.providers[1].authenticated = status
            #expect(supplement.applying(to: other) == other)
        }
        var keyOnly = catalog
        keyOnly.providers[1].slug = "xai"
        #expect(supplement.applying(to: keyOnly) == keyOnly)
        var native = catalog
        native.providers[1].usage = ProviderUsage(json: ["windows": [["label": "Weekly", "used_percent": 74]]])
        #expect(supplement.applying(to: native) == native)
    }

    @Test func poolMatchesOnlyOpaqueIdentitiesAndPreservesNames() throws {
        let supplement = try #require(GrokQuotaReading(answer))
        var pooled = catalog
        pooled.providers[1].usage = ProviderUsage(json: ["accounts": [
            ["id": "second", "label": "first", "state": "ready"],
            ["id": "first", "label": "Office", "state": "unknown"]
        ]])
        let enriched = supplement.applying(to: pooled)
        let accounts = try #require(enriched.providers[1].usage?.accounts)
        #expect(accounts[0].windows.isEmpty)
        #expect(accounts[1].label == "Office")
        #expect(accounts[1].windows.first?.usedPercent == 26)
        #expect(enriched.providers[1].usage?.windows.isEmpty == true)
        pooled.providers[1].usage?.accounts?[0].id = "first"
        #expect(supplement.applying(to: pooled) == pooled)
    }

    @Test func ambiguousExpiredOrIncompleteNumbersStayUnknown() throws {
        let account = try #require(answer["accounts"]?[0])
        #expect(GrokQuotaReading(["status": "ok", "accounts": [account, account]]) == nil)
        #expect(GrokQuotaReading(["status": "signin", "accounts": [account]]) == nil)
        let multiple = try #require(GrokQuotaReading(["status": "warming", "accounts": [account, ["id": "other", "state": "unknown"]]]))
        #expect(multiple.applying(to: catalog) == catalog)
        let reset = try #require(GrokQuotaReading(answer))
        let after = reset.applying(to: catalog, now: .distantFuture)
        #expect(after.providers[1].usage?.windows.first == nil)
        let invalid = try #require(GrokQuotaReading(["status": "ok", "accounts": [
            ["id": "first", "state": "ready", "windows": [
                ["label": "Weekly", "used_percent": -1, "resets_at": "2099-01-01T00:00:00Z"],
                ["label": "Weekly", "used_percent": 0, "resets_at": "bad"],
                ["label": "Weekly", "used_percent": 9, "scope": "model", "resets_at": "2099-01-01T00:00:00Z"],
                ["label": "Weekly", "used_percent": 101, "resets_at": "2099-01-01T00:00:00Z"]
            ]]
        ]]))
        #expect(invalid.applying(to: catalog) == catalog)
    }

    @Test func warmPollsAreBoundedAndManualReadsAreCoalesced() async throws {
        let client = FakeGatewayClient()
        let reader = GrokQuotaReader(client: client, profile: "Otto")
        let now = Date()
        reader.reconcile(catalog)
        client.onCall { _, _ in ["status": "warming", "accounts": []] }
        reader.request(refresh: false, now: now, sleep: { _ in }) {}
        reader.request(refresh: true, now: now) {}
        await reader.work?.value
        let polling = client.calls(ChatCoreMethod.subscriptionGrokUsage)
        #expect(polling.count == 4)
        #expect(polling.first?.params == ["profile": "Otto"])
        let reply = answer
        client.onCall { _, _ in reply }
        reader.request(refresh: true, now: now.addingTimeInterval(59)) {}
        reader.request(refresh: false, now: now.addingTimeInterval(61)) {}
        #expect(reader.work == nil)
        reader.request(refresh: true, now: now.addingTimeInterval(61)) {}
        await reader.work?.value
        #expect(client.calls.count == 5)
        #expect(client.calls.last?.params == ["profile": "Otto", "refresh": true])
        #expect(reader.applying(to: catalog).providers[1].usage?.windows.first?.usedPercent == 26)
        reader.invalidate()
        #expect(reader.applying(to: catalog) == catalog)
    }

    @Test func sharedCatalogKeepsRawRowsAndIsolatesGatewaysAndProfiles() async throws {
        let cache = ModelCatalogCache()
        let client = FakeGatewayClient()
        let target = ModelCatalogCache.Key(account: client.account.id, profile: "", scope: "global")
        let sibling = ModelCatalogCache.Key(account: client.account.id, profile: "default", scope: "chat")
        let another = ModelCatalogCache.Key(account: client.account.id, profile: "Ivy", scope: "global")
        let reply = answer
        client.onRest { _, _ in
            Data(#"{"providers":[{"slug":"xai-oauth","authenticated":true,"models":["g"]}]}"#.utf8)
        }
        client.onCall { _, _ in reply }
        let first = try await cache.fetchSettingsCatalog(client: client, profile: nil, refreshQuota: false, query: [])
        #expect(first.providers.first?.usage == nil)
        await cache.waitForGrokRead(target)
        #expect(client.calls.first?.params == ["profile": "default"])
        #expect(cache.raw(target)?.providers.first?.usage == nil)
        #expect(cache.cached(target)?.providers.first?.usage?.windows.first?.usedPercent == 26)
        cache.store(first, for: sibling)
        cache.store(first, for: another)
        #expect(cache.cached(sibling)?.providers.first?.usage?.windows.first?.usedPercent == 26)
        #expect(cache.cached(another)?.providers.first?.usage == nil)
        let replacement = FakeGatewayClient(account: client.account)
        replacement.onCall { _, _ in throw CancellationError() }
        cache.requestGrokQuota(client: replacement, profile: nil)
        await cache.waitForGrokRead(target)
        #expect(cache.cached(target)?.providers.first?.usage == nil)
        cache.forget(account: client.account.id)
        #expect(cache.cached(target) == nil)
    }

    @Test func changingIdentityWhileReadingDiscardsOldReply() async {
        let client = FakeGatewayClient()
        let reader = GrokQuotaReader(client: client, profile: "")
        let reply = answer
        client.onCall { _, _ in reply }
        var changed = false
        reader.reconcile(catalog)
        reader.request(refresh: false) { changed = true }
        let pending = reader.work
        var other = catalog
        other.providers[1].usage = ProviderUsage(json: ["accounts": [["id": "different"]]])
        reader.reconcile(other)
        await pending?.value
        #expect(!changed)
        #expect(reader.applying(to: catalog) == catalog)
    }
}
