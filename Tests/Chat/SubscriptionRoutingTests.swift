import Foundation
import Testing
@testable import InkBot

@MainActor @Suite struct SubscriptionRoutingTests {
    @Test func refusesRepliesForOtherProvidersAndUnacknowledgedChanges() {
        for response: JSONValue in [
            ["provider":"claude", "account_id":"two", "status":"ok"],
            ["provider":"codex", "account_id":"two", "status":"busy"],
            ["provider":"codex", "account_id":"two", "status":"limited"]
        ] {
            let route = SubscriptionRoute(response, expected: "codex")
            #expect(!route.accepted)
            #expect(route.selected == nil)
            #expect(route.choices.isEmpty)
        }
    }

    @Test func switchTargetsOneSessionAndOneOpaqueIdentity() async throws {
        let client = FakeGatewayClient()
        client.onCall { _, _ in
            ["provider":"openai-codex", "account_id":"two", "switchable_ids":["one","two"], "pending":true, "status":"ok"]
        }
        let route = try await client.subscriptionRoute(session:"demo", profile:"Otto", provider:"openai-codex", selecting:"two")
        #expect(route.pending)
        #expect(route.selected == "two")
        #expect(route.choices == ["one","two"])
        #expect(client.calls.count == 1)
        let call = try #require(client.calls.first)
        #expect(call.method == ChatCoreMethod.subscriptionSelect)
        #expect(call.params == ["session_id":"demo","profile":"Otto","provider":"openai-codex","account_id":"two"])
    }

    @Test func rollbackDoesNotOverwriteALaterAccountOrUnknownIdentity() {
        func route(_ id: String, allowOriginal: Bool = true) -> SubscriptionRoute {
            let choices: JSONValue = allowOriginal ? ["one", "two", "three"] : ["two", "three"]
            let reply: JSONValue = ["provider":"demo", "account_id":.string(id), "status":"ok", "switchable_ids":choices]
            return SubscriptionRoute(reply, expected: "demo")
        }
        #expect(SubscriptionStore.rollbackRoute(prior: route("one"), selected: "two", latest: route("two")) == "one")
        #expect(SubscriptionStore.rollbackRoute(prior: nil, selected: "two", latest: route("two")) == nil)
        #expect(SubscriptionStore.rollbackRoute(prior: route("one"), selected: "two", latest: route("three")) == nil)
        #expect(SubscriptionStore.rollbackRoute(prior: route("one"), selected: "two", latest: route("two", allowOriginal: false)) == nil)
        #expect(SubscriptionStore.rollbackRoute(prior: route("two"), selected: "two", latest: route("two")) == nil)
    }

    @Test func catalogScopeAndNoContextLeaks() async throws {
        let client = FakeGatewayClient()
        client.onRest { _, _ in Data(#"{"providers":[{"slug":"openai-codex","models":["test"]}]}"#.utf8) }
        let results = try await SubscriptionStore.catalog(client: client, profile: "Otto")
        #expect(results.providers.first?.slug == "openai-codex")
        let request = try #require(client.restLog.first)
        #expect(request.query.contains(URLQueryItem(name: "profile", value: "Otto")))
        #expect(client.calls.isEmpty)
        let cache = ModelCatalogCache()
        cache.store(results, for: .init(account:"demo", profile:"Otto", scope:"global"))
        #expect(cache.quotaSnapshot(account: "demo", profile: "Otto") != nil)
        #expect(cache.quotaSnapshot(account: "demo", profile: "Ivy") == nil)
        #expect(cache.quotaSnapshot(account: "other", profile: "Otto") == nil)
    }
}
