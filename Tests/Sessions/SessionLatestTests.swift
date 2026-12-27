import Foundation
import Testing
@testable import InkBot

/// The Sessions row's second line is the chat's newest message, not the sidebar's first-message preview.
@Suite(.serialized) struct SessionLatestTests {
    nonisolated private static func row(_ id: String, lastActive: Double) -> JSONValue {
        ["id": .string(id), "profile": "ivy", "title": "Chat", "preview": "first thing I asked", "last_active": .number(lastActive),
         "started_at": .number(lastActive - 60), "message_count": 4, "source": "desktop", "is_active": false]
    }

    nonisolated private static func sidebar(_ lastActive: Double) -> Data {
        let root: JSONValue = ["recents": ["sessions": [row("s1", lastActive: lastActive)]], "cron": ["sessions": []],
                               "messaging": ["sessions": []]]
        return try! root.encoded()
    }

    @Test func receiptsCannotReplaceTheNewestMessageOrItsSender() throws {
        let worker = MessageEnvelope.notice + "[IMPORTANT: Background process proc_demo exited (exit code 0).]"
        let combined = worker + "\n\n" + MessageEnvelope.footer + "\n\n" + MessageEnvelope.human + "Pick a fabric"
        let rows: [JSONValue] = [
            ["id": 1, "role": "user", "content": .string(combined)],
            ["id": 2, "role": "user", "display_kind": "process_complete", "content": "internal worker details"],
            ["id": 3, "role": "assistant", "display_kind": "failed_turn", "content": "technical failure"],
        ]
        let latest = try #require(SessionLatestRules.latestMessage(rows))
        #expect(latest.text == "Pick a fabric")
        #expect(latest.role == "user")
        #expect(rows.first?["content"]?.string == combined)

        let cached = worker.replacingOccurrences(of: "\n", with: " ")
        let data = try (["at": 1, "role": "user", "text": .string(cached), "projectionVersion": 1] as JSONValue).encoded()
        let old = try JSONDecoder().decode(SessionLatestMessage.self, from: data)
        #expect(old.text.isEmpty && old.codingResult == nil)
        #expect(old.projectionVersion == 1)
        #expect(RosterPreview.rowPreview(cached).isEmpty)
        #expect(!BotSaidRules.isOwnWords(cached))
        let task = ChatMessage(id: "mixed", role: .user, parts: [.text(combined)], timestamp: nil, rowId: 1)
        #expect(TodoSheetModel.glimpseText(task, hasPhoto: false) == "Pick a fabric")
        let titled = SidebarSessionRow(id: "sample", profile: "ivy", title: "Fabric", preview: cached)
        #expect(SessionRules.title(titled) == "Fabric")
        #expect(SessionRules.preview(titled) == nil)
    }

    @Test func searchProjectsBeforeRankingWithoutDroppingGenuineText() throws {
        let marked = "[Internal >>>notification<<<, not user input] [IMPORTANT: Background process proc_demo exited"
        let data = try (["results": [
            ["session_id": "same", "snippet": .string(marked)],
            ["session_id": "same", "snippet": "A >>>notification<<< about fabric", "preview": .string(marked.replacingOccurrences(of: ">>>", with: "").replacingOccurrences(of: "<<<", with: ""))],
            ["session_id": "empty", "title": "Fabric"],
            ["session_id": "typed", "role": "user", "snippet": "Your request was not processed."],
            ["session_id": "worker", "display_kind": "process_complete", "snippet": "private job details"],
        ]] as JSONValue).encoded()
        let hits = try SessionSearchHit.decode(data, profile: "ivy")
        #expect(hits.map(\.sessionId) == ["same", "empty", "typed"])
        #expect(hits.first?.snippet == "A >>>notification<<< about fabric")
        #expect(hits.first?.preview == nil)
    }

    @Test func newestMessageRules() {
        let rows: [JSONValue] = [
            ["id": 1, "role": "user", "content": "first"],
            ["id": 2, "role": "assistant", "content": "the  real\nanswer"],
            ["id": 3, "role": "tool", "content": "{}"],
            ["id": 4, "role": "assistant", "content": " [SILENT] "],
            ["id": 5, "role": "assistant", "content": ""],
        ]
        #expect(SessionLatestRules.latest(rows) == "the real answer")
        #expect(SessionLatestRules.latest([["id": 9, "role": "user", "content": [["type": "text", "text": "parts"]]]]) == "parts")
        #expect(SessionLatestRules.latest([["id": 10, "role": "user", "content": [
            ["type": "text", "text": "Check this receipt"],
            ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAAA"]],
            ["type": "text", "text": "<memory-context>\n- tea\n</memory-context>\n\n[Proactivity]\nIf one obvious read-only check..."],
        ]]]) == "Check this receipt")
        #expect(SessionLatestRules.latest([]) == nil)
    }

    @Test func photoPreviewHidesDefaultCaptionAndTurnContext() {
        let memory = "<memory-context>\n[System note: recalled memory, NOT new user input]\n- demo preference\n</memory-context>"
        let notes = [
            "(InkBot: if you use your browser and meet a sign-in, sign in yourself: browser_vault fill a saved login. Enter codes securely.)",
            "(InkBot: for websites use your own browser tools, which the user can watch in Watch Browser. Sign in yourself.)",
        ]
        for note in notes {
            let context = memory + "\n\n" + note + "\n\n[Proactivity]\nTask: Demo task · abc123"
            for caption in [AttachmentSender.defaultQuestion, "Look at this"] {
                let expected = caption == AttachmentSender.defaultQuestion ? "Photo" : caption
                let flattened = caption + "\n\n[Image attached at: /tmp/a.jpg]\n[screenshot]\n" + context
                let array: JSONValue = .array([
                    ["type": "text", "text": .string(caption)],
                    ["type": "image_url", "image_url": ["url": "/tmp/a.jpg"]],
                    ["type": "text", "text": .string(context)],
                ])
                for content in [JSONValue.string(flattened), array] {
                    #expect(SessionLatestRules.latest([["id": 1, "role": "user", "content": content]]) == expected)
                }
            }
        }
        #expect(SessionLatestRules.latest([["id": 1, "role": "user", "content": "Text-only control",
                                           "api_content": .string(memory)]]) == "Text-only control")
        #expect(SessionLatestRules.latest([["id": 1, "role": "user", "content": .string(AttachmentSender.defaultQuestion)]])
                == AttachmentSender.defaultQuestion, "the same words without a photo are genuinely typed")
    }

    @Test func taskGlimpseHidesPhotoScaffolding() {
        let context = "\n<memory-context>\nDemo memory\n</memory-context>\n"
            + "(InkBot: for websites use your own browser tools. Sign in yourself.)\n[Proactivity]\nTask: Demo task · abc123"
        for caption in ["", AttachmentSender.defaultQuestion, "Look at this"] {
            let message = ChatMessage(id: "photo", role: .user, parts: [.text(caption + context)], timestamp: nil, rowId: nil)
            #expect(TodoSheetModel.glimpseText(message, hasPhoto: true) == (caption == "Look at this" ? caption : "Photo"))
        }
        let typed = ChatMessage(id: "text", role: .user, parts: [.text(AttachmentSender.defaultQuestion)], timestamp: nil, rowId: nil)
        #expect(TodoSheetModel.glimpseText(typed, hasPhoto: false) == AttachmentSender.defaultQuestion)
    }

    @Test func oldPhotoPreviewCacheIsReadAgain() async throws {
        let client = BotsFakeGatewayClient()
        client.onREST { _, path, _, _ in
            if path.hasSuffix("/messages") {
                return try JSONValue.object(["messages": [["id": 1, "role": "user",
                    "content": "What do you see in this image?\n[Image attached at: /tmp/a.jpg]\n[screenshot]"]]]).encoded()
            }
            return Self.sidebar(1_791_000_000)
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "Photo" })
        let reads = client.restCalls.filter { $0.path.hasSuffix("/messages") }.count
        let legacy = Data(#"{"at":1791000000,"text":"What do you see in this image?","role":"user","count":4}"#.utf8)
        let cached = try JSONDecoder().decode(SessionLatestMessage.self, from: legacy)
        #expect(cached.projectionVersion == nil)
        store.device.latest[SessionStore.writeKey(id: "s1", profile: "ivy")] = cached
        store.refreshLatest()
        #expect(await BotsTest.waitUntil { client.restCalls.filter { $0.path.hasSuffix("/messages") }.count > reads })
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "Photo" })
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func phonePreviewSurvivesSyncAndEmptyHistoryUntilTheReplyArrives() async throws {
        let client = BotsFakeGatewayClient()
        let active = LockedBox(1_791_000_000.0)
        let answered = LockedBox(false)
        client.onREST { _, path, _, _ in
            if path.hasSuffix("/messages") {
                let page: JSONValue = answered.value
                    ? ["messages": [["id": 8, "role": "assistant", "content": "updated answer"]]]
                    : ["messages": []]
                return try page.encoded()
            }
            return Self.sidebar(active.value)
        }
        let dir = BotsTest.tempDirectory()
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: dir, timing: timing)
        #expect(await BotsTest.waitUntil { store.sessions.first?.id == "s1" })
        store.noteLatest(profile: "ivy", sessionId: "s1", text: "Chat", role: "user")
        for turn in 0..<3 {
            active.value += 30
            store.adoptSynced(["recentPreview": false], merge: turn == 0 ? .firstContact : .replace, base: nil)
            await store.refresh()
            #expect(SessionsViewController.phoneListPreferences(store.view).shownDetail.contains(.preview))
            #expect(!store.view.recentPreview)
            #expect(store.sessions.first?.preview == "Chat")
            #expect(store.sessions.first?.previewFromUser == true)
        }
        answered.value = true
        active.value += 30
        await store.refresh()
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "updated answer" })
        #expect(store.sessions.first?.previewFromUser == false)
        store.stop()
        RosterDiskWriter.shared.flush()
        let again = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: dir, timing: timing, autoStart: false)
        #expect(!again.view.recentPreview)
        #expect(SessionsViewController.phoneListPreferences(again.view).shownDetail.contains(.preview))
        #expect(again.sessions.first?.preview == "updated answer")
        again.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func rowShowsNewestMessageAndRereadsWhenActivityMoves() async throws {
        let client = BotsFakeGatewayClient()
        let active = LockedBox(1_791_000_000.0)
        let reply = LockedBox("latest reply")
        client.onREST { _, path, _, _ in
            if path.hasSuffix("/messages") {
                let rows: JSONValue = ["messages": [["id": 1, "role": "user", "content": "first thing I asked"],
                                                    ["id": 7, "role": "assistant", "content": .string(reply.value)]]]
                return try rows.encoded()
            }
            return Self.sidebar(active.value)
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "latest reply" })
        #expect(store.sessions.first?.title == "Chat")
        let reads = client.restCalls.filter { $0.path.hasSuffix("/messages") }.count
        #expect(reads == 1)

        // Unchanged activity: no second read. Moved activity: read again.
        await store.refresh()
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 1)
        reply.value = "newer reply"
        active.value += 30
        await store.refresh()
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "newer reply" })

        // A chat just left updates its row at once.
        #expect(store.sessions.first?.previewFromUser == false)
        store.noteLatest(profile: "ivy", sessionId: "s1", text: "seen just now", role: "user")
        #expect(store.sessions.first?.preview == "seen just now")
        #expect(store.sessions.first?.previewFromUser == true)
        store.noteLatest(profile: "ivy", sessionId: "s1", text: "new answer", role: "assistant")
        #expect(store.sessions.first?.preview == "new answer")
        #expect(store.sessions.first?.previewFromUser == false)
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    /// Show › Archived lists archived chats beside live ones: theirs show the newest message too, not the first.
    @Test func archivedRowsShowTheirNewestMessage() async throws {
        let client = BotsFakeGatewayClient()
        client.onREST { _, path, query, _ in
            if path.hasSuffix("/messages") {
                let rows: JSONValue = ["messages": [["id": 1, "role": "user", "content": "first thing I asked"],
                                                    ["id": 7, "role": "assistant", "content": "archived answer"]]]
                return try rows.encoded()
            }
            if query.contains(URLQueryItem(name: "archived", value: "only")) {
                let old: JSONValue = ["id": "old", "profile": "ivy", "title": "Old", "preview": "first thing I asked",
                                      "last_active": 1_790_000_000, "started_at": 1_789_999_000, "message_count": 4,
                                      "source": "desktop", "is_active": false, "archived": true]
                let root: JSONValue = ["sessions": [old]]
                return try root.encoded()
            }
            let root: JSONValue = ["recents": ["sessions": []], "cron": ["sessions": []], "messaging": ["sessions": []]]
            return try root.encoded()
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        #expect(await BotsTest.waitUntil { store.loadState == .ready })
        store.setView { $0.showArchived = true }
        #expect(await BotsTest.waitUntil { store.archivedSessions.first?.preview == "archived answer" })
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 1)
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func replyStoredAfterHeartbeatMovesMessageCountAndRereads() async throws {
        let client = BotsFakeGatewayClient()
        let count = LockedBox(4)
        let reply = LockedBox("before reply")
        client.onREST { _, path, query, _ in
            if path.hasSuffix("/messages") {
                #expect(query.contains(URLQueryItem(name: "inline_images", value: "false")))
                let rows: JSONValue = ["messages": [["id": 1, "role": "user", "content": "first thing I asked"],
                                                    ["id": 2, "role": "assistant", "content": .string(reply.value)]]]
                return try rows.encoded()
            }
            let row: JSONValue = ["id": "s1", "profile": "ivy", "title": "Chat", "preview": "first thing I asked",
                                  "last_active": 1_791_000_000, "started_at": 1_790_999_940, "message_count": .number(Double(count.value)),
                                  "source": "desktop", "is_active": false]
            let root: JSONValue = ["recents": ["sessions": [row]], "cron": ["sessions": []], "messaging": ["sessions": []]]
            return try root.encoded()
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "before reply" })
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 1)

        // Reply lands without moving `last_active` (same heartbeat), only incrementing `message_count`.
        reply.value = "after heartbeat reply"
        count.value = 5
        await store.refresh()
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "after heartbeat reply" })
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 2)
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func runningToIdleImmediatelyRereadsLatest() async throws {
        let client = BotsFakeGatewayClient()
        let reply = LockedBox("old reply")
        client.onREST { _, path, _, _ in
            if path.hasSuffix("/messages") {
                let rows: JSONValue = ["messages": [["id": 1, "role": "assistant", "content": .string(reply.value)]]]
                return try rows.encoded()
            }
            return Self.sidebar(1_791_000_000)
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "old reply" })
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 1)

        // Working -> idle triggers an immediate tail re-read without waiting for a sidebar refresh.
        store.setRunning(["s1"])
        reply.value = "finished reply"
        store.setRunning([])
        #expect(await BotsTest.waitUntil { store.sessions.first?.preview == "finished reply" })
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 2)

        // When on screen, working -> idle skips the redundant tail read.
        store.setSessionOnScreen("s1")
        store.setRunning(["s1"])
        store.setRunning([])
        try await Task.sleep(for: .milliseconds(80))
        #expect(client.restCalls.filter { $0.path.hasSuffix("/messages") }.count == 2)
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func fastLatestReadFlushesWithoutWaitingForSlowSibling() async throws {
        let client = BotsFakeGatewayClient()
        let holdSlow = LockedBox(true)
        client.onREST { _, path, _, _ in
            if path.contains("slow-s") {
                while holdSlow.value { try await Task.sleep(for: .milliseconds(10)) }
                let rows: JSONValue = ["messages": [["id": 1, "role": "assistant", "content": "slow answer"]]]
                return try rows.encoded()
            }
            if path.contains("fast-s") {
                let rows: JSONValue = ["messages": [["id": 1, "role": "assistant", "content": "fast answer"]]]
                return try rows.encoded()
            }
            let root: JSONValue = [
                "recents": ["sessions": [Self.row("fast-s", lastActive: 1_791_000_100),
                                         Self.row("slow-s", lastActive: 1_791_000_050)]],
                "cron": ["sessions": []], "messaging": ["sessions": []],
            ]
            return try root.encoded()
        }
        var timing = SessionStoreTiming.fast
        timing.readsLatest = true
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        #expect(await BotsTest.waitUntil(.seconds(1)) { store.sessions.first { $0.id == "fast-s" }?.preview == "fast answer" })
        #expect(store.sessions.first { $0.id == "slow-s" }?.preview != "slow answer")
        holdSlow.value = false
        #expect(await BotsTest.waitUntil { store.sessions.first { $0.id == "slow-s" }?.preview == "slow answer" })
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func appModelLatestSessionPreviewSkipsNoise() {
        let messages: [ChatMessage] = [
            ChatMessage(id: "1", role: .user, parts: [.text("hello there")]),
            ChatMessage(id: "2", role: .assistant, parts: [.text("Here is the  final\nanswer.")]),
            ChatMessage(id: "3", role: .assistant, parts: [.text(" [SILENT] ")]),
            ChatMessage(id: "4", role: .assistant, parts: [.text("")], isStreaming: true),
            ChatMessage(id: "5", role: .system, parts: [.text("compacted")]),
        ]
        let picked = AppModel.latestSessionPreview(in: messages)
        #expect(picked?.text == "Here is the final answer.")
        #expect(picked?.role == "assistant")
    }
}

nonisolated private final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
