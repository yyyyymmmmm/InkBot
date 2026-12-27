import Foundation
import Testing
@testable import InkBot

@Suite struct SubscriptionQuotaTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func accounts(_ rows: [JSONValue], provider: String = "openai-codex", selected: [String: String] = [:],
                          ids: [String: Set<String>] = [:]) -> [SubscriptionAccount] {
        let options = ModelOptions(json: ["providers": .array(rows)])
        return SubscriptionAccount.build(options, provider: provider, selected: selected, now: now, subscriptionIDs: ids)
    }

    @Test func currentPoolIdentityWinsWithoutAveraging() throws {
        let pool: JSONValue = ["slug": "openai-codex", "aliases": ["chatgpt"], "usage": ["accounts": [
            ["id": "one", "label": "Personal", "state": "ready", "windows": [["label": "Session", "used_percent": 12]]],
            ["id": "two", "label": "Work", "state": "ready", "windows": [
                ["label": "Session", "used_percent": 28], ["label": "Weekly", "used_percent": 90]
            ]]
        ]]]
        let result = accounts([pool], provider: "chatgpt", selected: ["openai-codex": "two"])
        let active = try #require(result.first)
        #expect(active.title == "ChatGPT")
        #expect(active.isCurrent)
        #expect(active.accountID == "two")
        #expect(active.subtitle == "Work")
        #expect(active.tightest?.left == 0.1)
        #expect(result.last?.tightest?.left == 0.88)
        #expect(result.last?.isCurrent == false)
        #expect(accounts([pool]).allSatisfy { !$0.isCurrent })
        #expect(accounts([pool], selected: ["openai-codex": "removed"]).allSatisfy { !$0.isCurrent })
    }

    @Test func modelSpecificCapsAreVisibleButDoNotLimitAnAccount() throws {
        let claude: JSONValue = ["slug": "anthropic", "usage": ["windows": [
            ["label": "Current week", "used_percent": 40, "scope": "account"],
            ["label": "Opus week", "used_percent": 100, "scope": "model"]
        ]]]
        let plan: JSONValue = ["slug": "nous", "plan_usage": ["kind": "usage_window", "plan": "Pro", "gauges": [
            ["label": "week", "left_fraction": 0.31, "scope": "all"],
            ["label": "extra", "left_fraction": 0, "scope": "top_tier"]
        ]], "usage": ["windows": [["label": "Week", "used_percent": 1]]]]
        let rows = accounts([plan, claude], provider: "anthropic")
        #expect(rows.count == 2)
        #expect(rows.first?.gauges.count == 2)
        #expect(rows.first?.tightest?.left == 0.6)
        #expect(rows.last?.tightest?.left == 0.31)
        #expect(rows.last?.subtitle == "Pro")
        #expect(rows.allSatisfy { $0.canSelect })
    }

    @Test func noGuessAfterResetOrOnUnknownUsage() throws {
        let expired: JSONValue = ["slug": "openai-codex", "usage": ["windows": [
            ["label": "Weekly", "used_percent": 100, "resets_at": "2026-01-01T12:00:00Z"]
        ]]]
        let unreported: JSONValue = ["slug": "xai-oauth", "authenticated": true, "models": ["grok"]]
        let rows = accounts([expired, unreported])
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.gauges.isEmpty && $0.tightest == nil })
        #expect(rows.first?.canSelect == false)
        #expect(rows.last?.title == "Grok")
        #expect(rows.last?.canSelect == true)
    }

    @Test func noAPIOrSignedOutOrDeadRows() {
        let rows = accounts([
            ["slug": "openai", "authenticated": true, "models": ["gpt"]],
            ["slug": "openrouter", "usage": ["windows": [["label": "API key quota", "used_percent": 7]]]],
            ["slug": "anthropic", "usage": ["accounts": [["id": "api", "state": "unknown", "label": "anthropic_api_key"]]]],
            ["slug": "openai-codex", "authenticated": false, "usage": ["windows": [["label": "Weekly", "used_percent": 9]]]],
            ["slug": "xai-oauth", "usage": ["accounts": [["id": "gone", "state": "unavailable"]]]]
        ])
        #expect(rows.isEmpty)
    }

    @Test func mixedPoolUsesVerifiedIdentitiesAndNeverEchoesLogins() {
        let pool: JSONValue = ["slug": "anthropic", "usage": ["accounts": [
            ["id": "key", "state": "unknown"],
            ["id": "one", "label": "demo@example.com", "state": "unknown"],
            ["id": "two", "label": "https://example.com/demo", "state": "limited"],
            ["id": "three", "label": "Work", "state": "unknown"],
            ["id": "four", "label": "Work", "state": "unknown"]
        ]]]
        let rows = accounts([pool], provider: "anthropic", ids: ["anthropic": ["one", "two", "three", "four"]])
        #expect(rows.compactMap(\.accountID) == ["one", "two", "three", "four"])
        #expect(Set(rows.map(\.subtitle)).count == 4)
        #expect(rows.allSatisfy { !$0.subtitle.contains("example.com") })
        #expect(rows.map(\.canSelect) == [true, false, true, true])
        #expect(rows.allSatisfy { !$0.isCurrent })
    }

    @Test func featuredPicksCurrentThenADifferentMeasuredProvider() {
        let rows = accounts([
            ["slug": "openai-codex", "usage": ["accounts": [
                ["id": "first", "state": "ready", "windows": [["label": "Weekly", "used_percent": 43]]],
                ["id": "second", "state": "ready", "windows": [["label": "Weekly", "used_percent": 60]]]
            ]]],
            ["slug": "xai-oauth", "authenticated": true],
            ["slug": "anthropic", "usage": ["windows": [["label": "Weekly", "used_percent": 11]]]]
        ], selected: ["openai-codex": "second"])
        let pair = SubscriptionAccount.featured(rows)
        #expect(pair.map(\.provider) == ["openai-codex", "anthropic"])
        #expect(pair.first?.accountID == "second")
        #expect(rows.count - pair.count == 2)
    }

    @Test func rateLimitsAndAmbiguousIDsFailClosed() {
        let rows = accounts([
            ["slug": "openai-codex", "usage": ["accounts": [
                ["id": "duplicate", "state": "ready"], ["id": "duplicate", "state": "ready"]
            ]]],
            ["slug": "anthropic", "usage": ["windows": [["label": "Weekly", "used_percent": 100]]]],
            ["slug": "xai-oauth", "authenticated": true, "limit": ["scope": "account"]]
        ], selected: ["openai-codex": "duplicate"])
        #expect(rows.count == 3)
        #expect(rows.allSatisfy { !$0.canSelect && !$0.isCurrent })
        #expect(rows.first(where: { $0.provider == "anthropic" })?.tightest?.left == 0)
    }
}
