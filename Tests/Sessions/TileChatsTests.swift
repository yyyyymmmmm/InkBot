import Foundation
import Testing
@testable import HermesHQNative

@Suite(.serialized) struct TileChatsTests {
    @Test func ordinaryChatsAreNot() {
        for preview in [nil, "", "   ", "hello", "Make me a dashboard for revenue", "Can you change my tile?",
                        "What's on my Hermes HQ Dashboard tile?", "Reply with exactly OK"] {
            #expect(!TileChats.isTileChat(preview: preview), "\(preview ?? "nil")")
        }
        #expect(TileChats.isTileChat(preview: "  Make me a live tile for my Hermes HQ Dashboard showing: x"), "spaces before")
    }

    @Test func noListShowsATileChat() {
        let tile = SidebarSessionRow(id: "t1", profile: "otto", title: "Weekly revenue dashboard",
                                     preview: "Make me a live tile for my Hermes HQ Dashboard showing: Rev...")
        let change = SidebarSessionRow(id: "t2", profile: "otto", title: "Add weekly tcv total",
                                       preview: "Change my Hermes HQ Dashboard tile /home/h/tcv.html: add the...")
        let plain = SidebarSessionRow(id: "c1", profile: "otto", title: "Revenue question", preview: "How was revenue this week?")
        #expect(SessionRules.isBotChat(tile) && SessionRules.isBotChat(change))
        #expect(!SessionRules.isBotChat(plain))
        // Bot Info's recent chats keep the same rule.
        #expect(BotStore.recentRows([tile, change, plain], profile: "otto", exclude: [], limit: 10).map(\.id) == ["c1"])
    }

    @Test func searchLeavesTileChatsOut() throws {
        // The gateway's search answers hidden chats too: a hit with a tile's first message (its row's preview) or the
        // gateway's hidden flag is left out; an ordinary hit stays.
        let data = try JSONValue.object(["results": .array([
            ["session_id": "t1", "title": "Weekly revenue", "snippet": "revenue", "preview": "Make me a live tile for my Hermes HQ Dashboard showing: Rev..."],
            ["session_id": "t2", "snippet": "revenue", "first_message": "Change my Hermes HQ Dashboard tile /home/h/rev.html: bars"],
            ["session_id": "h1", "snippet": "revenue", "hidden": true],
            ["session_id": "c1", "title": "Revenue question", "snippet": "revenue", "preview": "How was revenue this week?"],
        ])]).encoded()
        let hits = try SessionSearchHit.decode(data, profile: "otto")
        #expect(hits.count == 4)
        #expect(hits.filter { !SessionSearch.isHidden($0) }.map(\.sessionId) == ["c1"])
    }

    // MARK: The Sessions store

    nonisolated private static func srow(_ id: String, preview: String, lastActive: Double, hidden: Bool = false) -> JSONValue {
        ["id": .string(id), "profile": "otto", "title": .string("Chat \(id)"), "preview": .string(preview),
         "last_active": .number(lastActive), "started_at": .number(lastActive - 60), "message_count": 4, "source": "desktop",
         "pinned": false, "unread": false, "hidden": .bool(hidden)]
    }

    nonisolated private static func answer(_ rows: [JSONValue]) -> Data {
        let root: JSONValue = ["recents": ["sessions": .array(rows)], "cron": ["sessions": []], "messaging": ["sessions": []]]
        return try! root.encoded()
    }

    nonisolated private static let rows: [JSONValue] = [
        srow("c1", preview: "How was revenue this week?", lastActive: 1_791_000_300),
        srow("t1", preview: "Make me a live tile for my Hermes HQ Dashboard showing: Revenue", lastActive: 1_791_000_200),
        srow("t2", preview: "Change my Hermes HQ Dashboard tile /home/h/rev.html: bars", lastActive: 1_791_000_100),
    ]

    private func writesSessions(_ client: BotsFakeGatewayClient) -> Bool {
        client.restCalls.contains { $0.method != "GET" && $0.path.hasPrefix("/api/sessions/") }
    }

    @Test func legacyChatsStayHiddenLocallyWithoutMutatingTheGateway() async {
        let client = BotsFakeGatewayClient()
        client.onREST { _, _, _, _ in Self.answer(Self.rows) }
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: .fast)
        #expect(await BotsTest.waitUntil { store.loadState == .ready })
        #expect(store.sessions.map(\.id) == ["c1"], "the tile chats are in no list")
        await store.refresh()
        #expect(store.sessions.map(\.id) == ["c1"])
        #expect(!writesSessions(client))
        store.stop()
    }

    @Test func aReadOnlyGatewayIsNotWrittenTo() async throws {
        let client = BotsFakeGatewayClient()
        client.onREST { _, _, _, _ in Self.answer(Self.rows) }
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: .fast)
        store.readOnlyGateway = true
        #expect(await BotsTest.waitUntil { store.loadState == .ready })
        #expect(store.sessions.map(\.id) == ["c1"], "still left out of the list")
        try await Task.sleep(for: .milliseconds(150))
        #expect(!writesSessions(client))
        store.stop()
    }
}
