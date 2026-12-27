import Foundation
import Testing
@testable import InkBot

@Suite struct MessagePresentationTests {
    private let start = MessageEnvelope.human
    private let receipt = MessageEnvelope.notice
        + "[IMPORTANT: Background process proc_sample exited (exit code 9).\nCommand: sample\nOutput: result\n\n"
        + MessageEnvelope.human + "sample output\n]\n\n" + MessageEnvelope.footer

    @Test func preservesOnlySubmittedTextInBothOrders() {
        let body = "第一行\n  第二行\n\n[User message]\n原文"
        let metadata: JSONValue = ["submission_ids": ["one"]]
        for raw in [receipt + "\n\n" + start + body, start + body + "\n\n" + receipt] {
            #expect(MessagePresentation.userText(raw, metadata: metadata) == body)
            #expect(MessagePresentation.preview(raw, role: "user", metadata: metadata) == body)
        }
        let batch = [receipt, start + "A", receipt, start + "B"].joined(separator: "\n\n")
        #expect(MessageEnvelope.projected(batch, humanCount: 2) == "A\n\nB")
        #expect(MessageEnvelope.projected(batch, humanCount: 3) == nil)
    }

    @Test func copyOfReceiptIsValidHumanInput() throws {
        let pasted: JSONValue = ["typed_ask": .string(receipt)]
        let byID: JSONValue = ["submission_id": "sample"]
        for metadata in [pasted, byID] {
            #expect(MessagePresentation.userText(receipt, metadata: metadata) == receipt)
            #expect(MessagePresentation.preview(receipt, role: "user", metadata: metadata) == receipt)
        }
        let row = ChatMessage(id: "one", role: .user, parts: [.text(receipt)], authoredByUser: true)
        let entry = TranscriptEntry(messages: [row], meta: [:], savedAt: Date(timeIntervalSince1970: 100))
        let stored = try TranscriptEntry.decode(entry.encoded())
        #expect(stored.messages == [row])
    }

    @Test func filtersReceiptsAndCachedFragments() {
        #expect(MessagePresentation.userText(receipt) == "")
        #expect(MessagePresentation.preview(receipt) == nil)
        #expect(MessagePresentation.preview("sample", kind: "hidden") == nil)
        let fragment = "[Internal notification, not user input] [IMPORTANT: Backgrou…"
        #expect(MessageEnvelope.preview(fragment) == nil)
        #expect(MessageEnvelope.preview("[User message] Hello " + fragment) == "Hello")
        let legacy = MessageEnvelope.notice + "[IMPORTANT: Background process proc_sample exited.]\n\n" + start + "OK"
        #expect(MessagePresentation.userText(legacy) == legacy)
        #expect(MessagePresentation.userText(legacy, metadata: ["mixed_batch": true]) == "OK")
    }

    @Test func legacyShareNeverExportsTheReceiptAsHumanOrAssistant() {
        let raw = receipt + "\n\n" + start + "Question"
        let row = ChatMessage(id: "legacy", role: .user, parts: [.text(raw)])
        let export = ChatTranscript.text(title: nil, botName: "Assistant", messages: [row])
        #expect(export == "You:\nQuestion\n")
        #expect(ChatTranscript.blocks(row) == raw)
        #expect(MessagePresentation.preview(raw, role: "assistant") == nil)
    }

    @Test func plainHumanWordsAreNotControlMessages() {
        for text in ["[SILENT]", "Your request was not processed.", "Command: sample", start + "hello",
                     MessageEnvelope.notice + "hello", "Here is a receipt\n" + receipt] {
            #expect(MessagePresentation.preview(text, role: "user") == text)
            #expect(MessagePresentation.userText(text) == text)
        }
    }
}
