// [voice picker] GPT-Live's and Grok Live's voices: the lists, what is saved where, the bundled samples and the chat
// menu's Voice ▸. [bot voices] A bot's own voice: what counts as one, and the question before a pick for all bots.

import Foundation
import Testing
@testable import InkBot

@Suite("Live voices")
@MainActor
struct LiveVoicesTests {
    @Test func automaticRoutingKeepsTheSelectedProviderSeparateFromGPT() {
        let grok = LiveVoiceStatus(json: ["ok": true, "mode": "grok-live", "available": true,
                                         "engines": ["gpt-live": ["available": false]]])
        #expect(grok?.mode == .grokLive)
        #expect(grok?.available == false)
        let standard = LiveVoiceStatus(json: ["ok": true, "mode": "chained", "available": false])
        #expect(standard?.mode == .standard)
        for raw in ["gemini-live", "elevenlabs-live", "auto", "unknown"] {
            let status = LiveVoiceStatus(json: ["ok": true, "mode": .string(raw), "available": true])
            #expect(status?.mode == nil)
            #expect(status?.available == false)
        }
        #expect(LiveVoiceStatus(json: ["ok": true])?.mode == nil)
    }

    @Test func aDiscardedVoiceIsNotAValidMatch() {
        let config = TalkConfig(config: ["voice": ["gpt_live": ["voice": "Marin"]]])
        let status = LiveVoiceStatus(mode: .gptLive, available: true, model: "gpt-live-1.1-codex", voice: "")
        #expect(!status.matchesVoice(config.configuredGPTVoice))
        #expect(status.matchesVoice(nil))
        let valid = LiveVoiceStatus(mode: .gptLive, available: true, model: "gpt-live-1.1-codex", voice: "cove")
        #expect(valid.matchesVoice("cove"))
        #expect(!valid.matchesVoice("vale"))
    }

    @Test func personalChoiceSurvivesMatchingTheOldDefault() {
        let bot = BotVoice(id: "ivy", name: "Ivy", voice: "cove", independent: true)
        #expect(LiveVoices.ownVoices(shared: "cove", picking: "vale", bots: [bot]) == [bot])
    }

    @Test func subscriptionRefusesIncompatibleVoiceBeforeWriting() async {
        let client = FakeGatewayClient()
        client.onRest { _, _ in Data(#"{"ok":true,"available":true,"model":"gpt-live-1.1-codex","voice":""}"#.utf8) }
        do {
            try await LiveVoiceSaver.save(.gptLive, voice: "marin", client: client, profile: "ivy")
            Issue.record("An API voice must not be saved for a subscription")
        } catch {}
        #expect(client.restLog.map(\.path) == [LiveVoiceWire.statusPath])
    }

    @Test func saveChecksEffectiveVoiceAndProfile() async throws {
        let client = FakeGatewayClient()
        client.onRest { path, _ in
            if path == LiveVoiceWire.statusPath {
                return Data(#"{"ok":true,"available":true,"model":"gpt-live-1.1-codex","voice":"cove"}"#.utf8)
            }
            return Data(#"{"ok":true,"voice":{"gpt_live":{"voice":"cove"}}}"#.utf8)
        }
        try await LiveVoiceSaver.save(.gptLive, voice: "cove", client: client, profile: "ivy", independent: false)
        #expect(client.restLog.count == 4)
        #expect(client.restLog.allSatisfy { $0.query.first?.value == "ivy" })
        do {
            try await LiveVoiceSaver.save(.gptLive, voice: "vale", client: client, profile: "ivy")
            Issue.record("A write acknowledgment without an effective voice change must fail")
        } catch {}
    }

    @Test func subscriptionUsesItsOwnCatalogEvenWhenAnotherServiceIsDefault() {
        let status = LiveVoiceStatus(json: ["ok": true, "mode": "gemini-live", "available": false,
            "engines": ["gpt-live": ["model": "gpt-live-1.1-codex", "available": true, "voice": ""]]])
        let voices = LiveVoices.voices(.gptLive, status: status)
        #expect(voices.map(\.id) == ["sol", "arbor", "breeze", "cove", "ember", "juniper", "maple", "spruce", "vale"])
        #expect(status?.voice == "")
        #expect(Set(voices.map(\.id)).isDisjoint(with: LiveVoices.voices(.gptLive).map(\.id)))
    }

    @Test func sourceAlsoIdentifiesSubscriptionAndNeverInventsMarin() {
        let status = LiveVoiceStatus(json: ["ok": true, "available": true, "source": "ChatGPT subscription"])
        #expect(status?.usesChatGPT == true)
        #expect(status?.voice == "")
        #expect(LiveVoices.voices(.gptLive, status: status).contains { $0.id == "cove" })
    }

    @Test func unavailableOrUnknownDoesNotOfferAPIVoices() {
        #expect(LiveVoices.voices(.gptLive, status: nil).isEmpty)
        let unavailable = LiveVoiceStatus(json: ["ok": true, "available": true, "engines": ["gpt-live": ["available": false]]])
        #expect(LiveVoices.voices(.gptLive, status: unavailable).isEmpty)
        let legacy = LiveVoiceStatus(json: ["ok": true, "available": true, "voice": "cedar"])
        #expect(LiveVoices.voices(.gptLive, status: legacy) == LiveVoices.voices(.gptLive))
        #expect(LiveVoices.voices(.grokLive, status: nil) == LiveVoices.voices(.grokLive))
    }

    @Test func everyVoiceHasItsSampleInTheApp() {
        for engine in [TalkEngine.gptLive, .grokLive] {
            #expect(!LiveVoices.voices(engine).isEmpty)
            for voice in LiveVoices.voices(engine) {
                #expect(LiveVoices.sampleURL(engine, voice.id) != nil, "no sample for \(engine.rawValue) \(voice.id)")
                #expect(voice.id == voice.id.lowercased())
            }
        }
        #expect(LiveVoices.voices(.standard).isEmpty)
    }

    @Test func theListsMatchWhatTheVendorsTake() {
        // Hermes's GPT_LIVE_VOICES (tools/voice_live.py) and xAI's five.
        #expect(Set(LiveVoices.voices(.gptLive).map(\.id)) == ["marin", "cedar", "quartz", "ripple", "vesper", "willow", "stone", "gleam",
                                                              "meridian", "bossa", "tempo", "beacon", "delta", "cinder"])
        #expect(Set(LiveVoices.voices(.grokLive).map(\.id)) == ["ara", "eve", "leo", "rex", "sal"])
        #expect(LiveVoices.voices(.gptLive).contains { $0.id == LiveVoices.defaultVoice(.gptLive) })
        #expect(LiveVoices.voices(.grokLive).contains { $0.id == LiveVoices.defaultVoice(.grokLive) })
    }

    @Test func aBotsVoiceIsReadFromItsConfig() {
        let config: JSONValue = ["voice": ["gpt_live": ["voice": " Cedar "], "grok_live": ["model": "grok-voice-latest"]]]
        #expect(LiveVoices.current(.gptLive, config: config) == "cedar")
        // Not set: the engine's default.
        #expect(LiveVoices.current(.grokLive, config: config) == "eve")
        #expect(LiveVoices.current(.gptLive, config: nil) == "marin")
        // A voice written by hand is kept and named as written.
        #expect(LiveVoices.current(.grokLive, config: ["voice": ["grok_live": ["voice": "custom1"]]]) == "custom1")
        #expect(LiveVoices.name("custom1", .grokLive) == "Custom1")
        #expect(LiveVoices.name("rex", .grokLive) == "Rex")
    }

    @Test func aPickChangesOnlyTheOneVoice() {
        #expect(LiveVoices.patch(.gptLive, voice: "quartz") == ["voice": ["gpt_live": ["voice": "quartz"]]])
        #expect(LiveVoices.patch(.grokLive, voice: "rex") == ["voice": ["grok_live": ["voice": "rex"]]])
        #expect(LiveVoices.patch(.standard, voice: "x") == nil)
        #expect(LiveVoices.key(.gptLive) == "voice.gpt_live.voice")
        #expect(LiveVoices.key(.grokLive) == "voice.grok_live.voice")
    }

    // MARK: [bot voices] Each bot's own voice

    @Test func aVoiceNobodyPickedIsNotWritten() {
        let config: JSONValue = ["voice": ["gpt_live": ["voice": " Cedar "], "grok_live": ["model": "grok-voice-latest"]]]
        #expect(LiveVoices.written(.gptLive, config: config) == "cedar")
        // The engine's default by silence is not a voice of the bot's own.
        #expect(LiveVoices.written(.grokLive, config: config) == nil)
        #expect(LiveVoices.written(.gptLive, config: ["voice": ["gpt_live": ["voice": "  "]]]) == nil)
        #expect(LiveVoices.written(.gptLive, config: nil) == nil)
        #expect(LiveVoices.written(.standard, config: config) == nil)
    }

    @Test func theEngineIsThisDevicesChoiceElseTheBotsMode() {
        let live: JSONValue = ["voice": ["voice_chat_mode": "gpt_live"]]
        #expect(LiveVoices.engine(chosen: nil, config: live) == .gptLive)
        #expect(LiveVoices.engine(chosen: nil, config: ["voice": ["voice_chat_mode": "chained"]]) == .standard)
        #expect(LiveVoices.engine(chosen: nil, config: nil) == .standard)
        #expect(LiveVoices.engine(chosen: .grokLive, config: live) == .grokLive)
        #expect(LiveVoices.engine(chosen: .standard, config: live) == .standard)
    }

    @Test func aPickForAllBotsNamesTheVoicesItWouldTakeAway() {
        let bots = [BotVoice(id: "ivy", name: "Ivy", voice: "quartz"),      // its own
                    BotVoice(id: "sam", name: "Sam", voice: "cedar"),       // the shared one
                    BotVoice(id: "ada", name: "Ada", voice: nil),           // none written
                    BotVoice(id: "max", name: "Max", voice: "delta")]       // already the one picked
        #expect(LiveVoices.ownVoices(shared: "cedar", picking: "delta", bots: bots).map(\.id) == ["ivy"])
        // Nothing to lose: no question.
        #expect(LiveVoices.ownVoices(shared: "cedar", picking: "quartz", bots: Array(bots.prefix(3))).isEmpty)
        #expect(LiveVoices.ownVoices(shared: "cedar", picking: "delta", bots: []).isEmpty)
    }

    @Test func theQuestionSaysWhoHasTheirOwnVoice() {
        let ivy = BotVoice(id: "ivy", name: "Ivy", voice: "quartz"), sam = BotVoice(id: "sam", name: "Sam", voice: "stone")
        #expect(LiveVoices.ownVoicesMessage([ivy], .gptLive) == "Ivy (Quartz) has a voice of its own.")
        #expect(LiveVoices.ownVoicesMessage([ivy, sam], .gptLive) == "Ivy (Quartz) and Sam (Stone) have voices of their own.")
        let five = [ivy, sam] + ["Ada", "Max", "Zed"].map { BotVoice(id: $0.lowercased(), name: $0, voice: "delta") }
        #expect(LiveVoices.ownVoicesMessage(five, .gptLive) == "Ivy (Quartz), Sam (Stone), Ada (Delta), and 2 more have voices of their own.")
        #expect(LiveVoices.keepOwnTitle(1) == "Keep Its Own Voice")
        #expect(LiveVoices.keepOwnTitle(2) == "Keep Their Own Voices")
        // The footers say where a bot's own voice is picked, and that it is this bot's alone.
        #expect(LiveVoices.sharedFooter.contains("Bot Info › Settings › Voice"))
        #expect(LiveVoices.botFooter("Ivy") == "Heard the next time you talk with Ivy. Your other bots keep their voices.")
    }

    @Test func theChatMenuShowsVoiceUnderStart() {
        var voice = BotMenuNode(title: "Voice", kind: .submenu([]))
        voice.identifier = "voice.options.voice"
        let nodes = TalkMenus.optionNodes(readsAloud: false, dictation: .on, voice: voice) { _ in }
        #expect(nodes.count == 3)
        guard case .inline(let top) = nodes[0].kind else { Issue.record("first group not inline"); return }
        #expect(top.map(\.identifier) == ["voice.options.start", "voice.options.voice"])
    }
}
