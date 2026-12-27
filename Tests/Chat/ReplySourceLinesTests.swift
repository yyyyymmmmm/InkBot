import Foundation
import Testing
import UIKit
@testable import InkBot

@MainActor
struct ReplySourceLinesTests {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func you(_ id: String, _ text: String, _ s: Double) -> ChatMessage {
        ChatMessage(id: id, role: .user, parts: [.text(text)], timestamp: t0 + s, rowId: 1)
    }

    private func bot(_ id: String, _ text: String, _ s: Double) -> ChatMessage {
        ChatMessage(id: id, role: .assistant, parts: [.text(text)], timestamp: t0 + s, rowId: 2)
    }

    private func input(_ messages: [ChatMessage]) -> ChatRowBuilder.Input {
        ChatRowBuilder.Input(messages: messages, isRunning: false, botName: "otto", expanded: [], scope: "t")
    }

    @Test func ordinaryMessagesStayInOrderWithoutSourceLabels() {
        let chat = [you("u1", "Is the release ready?", 0), you("u2", "And the Mac download?", 5),
                    bot("a1", "Almost.", 10), bot("a2", "After the images.", 20)]
        let rows = ChatRowBuilder.build(input(chat))
        #expect(rows.filter(\.isBubble).map(\.id) == ["u1|b0", "u2|b0", "a1|b0", "a2|b0"])
        #expect(!rows.contains { $0.id.hasSuffix("|re") || $0.id.hasSuffix("|src") })
    }

    private func call(_ id: String, _ name: String, state: ToolCall.State = .done, seconds: Double? = 1) -> ToolCall {
        ToolCall(id: id, name: name, title: name, argsText: "{}", summary: nil, state: state, durationSeconds: seconds)
    }

    private func worked(_ steps: [ToolCall], seconds: Double? = 42) -> String? {
        let reply = ChatMessage(id: "a", role: .assistant, parts: steps.map { ChatPart.tool($0) } + [.text("Done.")],
                                timestamp: t0 + 60, rowId: 2)
        var made = input([you("u", "go", 0), reply])
        made.activity.style = .line
        if let seconds { made.turnSeconds = ["a": seconds] }
        for row in ChatRowBuilder.build(made) {
            if case .toolRun(let t) = row.kind, let line = t.line { return line.title }
        }
        return nil
    }

    @Test func workLineKeepsItsNeutralTitle() {
        let steps = [call("1", "exec"), call("2", "read")]
        #expect(worked(steps) == String(localized: "Work process"))
        #expect(worked([call("1", "read", seconds: nil)], seconds: nil) == String(localized: "Work process"))
    }
}
