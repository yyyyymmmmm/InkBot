import Foundation
import Testing
@testable import InkBot

/// Compact mode keeps the public updates in the request's history, not in reasoning.
@MainActor
struct ProgressNotesTests {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private var n = 0

    private static func run(_ id: String) -> ChatPart {
        .tool(ToolCall(id: id, name: "terminal", title: "terminal", argsText: #"{"command":"make \#(id)"}"#,
                       summary: "ok", state: .done, durationSeconds: 2))
    }

    private func turn(_ parts: [ChatPart], streaming: Bool = false) -> [ChatMessage] {
        var reply = ChatMessage(id: "a1", role: .assistant, parts: parts, timestamp: now, rowId: nil)
        reply.isStreaming = streaming
        return [ChatMessage(id: "u1", role: .user, parts: [.text("Ship")], timestamp: now.addingTimeInterval(-60), rowId: nil), reply]
    }

    private func rows(_ messages: [ChatMessage], style: ToolCallStyle = .bottom, running: Bool = false) -> [ChatRow] {
        var input = ChatRowBuilder.Input(messages: messages, isRunning: running, botName: "App", expanded: [], scope: "t")
        input.activity.style = style
        return ChatRowBuilder.build(input)
    }

    private func bubbleTexts(_ rows: [ChatRow]) -> [String] {
        rows.compactMap { if case .bubble(let b) = $0.kind, !b.mine { return b.text } else { return nil } }
    }

    private func line(_ rows: [ChatRow]) -> OneLineRow? {
        for r in rows { if case .toolRun(let t) = r.kind, let l = t.line { return l } }
        return nil
    }

    private var ship: [ChatPart] {
        [.text("Checking their trees."), Self.run("t1"), Self.run("t2"),
         .text("Gates are running; waiting on both."), Self.run("t3"),
         .text("Unit suite still going. Checking back shortly."), Self.run("t4"),
         .text("Build 1106 is uploaded and in the internal group.")]
    }

    @Test func settledNotesJoinTheLegacyLine() throws {
        let built = rows(turn(ship))
        #expect(bubbleTexts(built) == ["Build 1106 is uploaded and in the internal group."])
        let l = try #require(line(built))
        #expect(l.title.hasPrefix("Worked"))
        #expect(l.thought == "Checking their trees.\n\nGates are running; waiting on both.\n\nUnit suite still going. Checking back shortly.")
    }

    @Test func compactProgressLosesOnlyTheLiveRowOnCompletion() throws {
        let working = rows(turn(Array(ship.dropLast()), streaming: true), style: .line, running: true)
        #expect(working.filter { $0.messageId == "a1" }.map(\.id) == ["a1|b0", "a1|b3", "a1|b5", "a1|line"])
        let active = rows(turn(ship, streaming: true), style: .line, running: true)
        let settled = rows(turn(ship), style: .line)
        let words = ship.compactMap { if case .text(let text) = $0 { return text }; return nil }
        #expect(bubbleTexts(active) == words)
        #expect(bubbleTexts(settled) == words)
        #expect(line(active) != nil && line(settled) == nil)
        #expect(active.filter { $0.id != "a1|line" }.map(\.id) == settled.map(\.id))
    }

    @Test func compactProtectsAttachmentsAndIncompleteReplies() {
        let parts: [ChatPart] = [.text("[Report](sandbox:/report.pdf)"), Self.run("a"),
                                 .text("MEDIA:/tmp/image.png"), Self.run("b"), .text("Result")]
        #expect(bubbleTexts(rows(turn(parts), style: .line)).count == 3)
        for stopped in [false, true] {
            var messages = turn(ship)
            messages[1].interrupted = stopped
            if !stopped { messages[1].error = "Unavailable" }
            let built = rows(messages, style: .line)
            #expect(bubbleTexts(built).count == 4)
            #expect(stopped ? line(built) == nil : line(built)?.failed == true)
        }
        let unfinished = rows(turn([.text("Only words"), Self.run("last")]), style: .line)
        #expect(bubbleTexts(unfinished) == ["Only words"])
        #expect(line(unfinished) == nil)
    }

    @Test func approvalKeepsContextAndItsOwnControl() {
        var input = ChatRowBuilder.Input(messages: turn([Self.run("a"), .text("Review this change")]),
                                         isRunning: true, botName: "", expanded: [])
        input.activity.style = .line
        input.activity.hideSteps = true
        let approval = ApprovalCardRow(id: "request", stackExpired: false, command: "echo sample", description: "",
                                       showsDescription: false, position: 1, total: 1, allowSession: false, allowAlways: false,
                                       expired: false, answering: nil, leaving: false, clockKey: "request", firstSeen: now)
        input.prompts = PromptRowsInput(approval: approval, clarifyNote: nil)
        let built = ChatRowBuilder.build(input)
        #expect(bubbleTexts(built) == ["Review this change"])
        #expect(line(built)?.awaitingInput == true)
        #expect(built.contains { if case .prompt = $0.kind { return true }; return false })
    }

    @Test func livePublicUpdatesStayInSeparateBubblesOnReplay() {
        let messages = turn([.text("First"), .text("Second")], streaming: true)
        var input = ChatRowBuilder.Input(messages: messages, isRunning: true, botName: "", expanded: [])
        input.activity.style = .line
        input.activity.interimPending = true
        var meta = MessageMeta()
        meta.publicUpdates = [0: "First", 1: "Second"]
        input.activity.transcriptMeta = ["a1": meta]
        let built = ChatRowBuilder.build(input)
        #expect(bubbleTexts(built) == ["First", "Second"])
        #expect(built.filter { $0.messageId == "a1" }.map(\.id) == ["a1|b0", "a1|b1", "a1|line"])
        #expect(line(built)?.title != "Second")
        input.messages[1].isStreaming = false
        input.isRunning = false
        input.activity.interimPending = false
        let reopened = ChatRowBuilder.build(input)
        #expect(line(reopened) == nil)
        #expect(bubbleTexts(reopened) == ["First", "Second"])
    }

    @Test func replayedCommentarySurvivesCacheAndNeverConsumesOrdinaryText() throws {
        let messages = turn([.text("One"), .text("Two"), .text("Three")])
        var meta = MessageMeta()
        meta.publicUpdates = [0: "One", 1: "Stale"]
        let stored = TranscriptEntry(messages: messages, meta: ["a1": meta], savedAt: now)
        let restored = try TranscriptEntry.decode(stored.encoded())
        var input = ChatRowBuilder.Input(messages: restored.messages, isRunning: false, botName: "", expanded: [])
        input.activity.style = .line
        input.activity.transcriptMeta = restored.meta
        #expect(bubbleTexts(ChatRowBuilder.build(input)) == ["One", "Two\n\nThree"])
        let record = ChatActivityController.history(in: restored.messages[...], flags: DisplayFlags(), input: input)
        #expect(record.updates == ["One"])
        #expect(!record.isEmpty)
        let graft = TranscriptMerge.graft(fresh: restored.messages, freshMeta: [:], onto: messages,
                                          previousMeta: ["a1": meta], aliases: [:], replaceAll: true)
        #expect(graft.meta["a1"]?.publicUpdates == [0: "One"])
    }

    @Test func incrementalSplitReplyMatchesReopenedHistory() {
        var messages = turn([.text("First"), Self.run("a")])
        messages.append(ChatMessage(id: "middle", role: .assistant, parts: [Self.run("b")], timestamp: now, rowId: nil))
        var input = ChatRowBuilder.Input(messages: messages, isRunning: true, botName: "", expanded: [])
        input.activity.style = .line
        var model = ChatRowModel()
        model.rebuildAll(input, syncMessages: 20, oldestShown: nil)
        #expect(model.allRows.filter { $0.id.hasSuffix("|line") }.map(\.id) == ["middle|line"])
        input.messages.append(ChatMessage(id: "answer", role: .assistant, parts: [.text("Result")], timestamp: now, rowId: nil))
        input.isRunning = false
        model.rebuildNewest(input, fromMessage: 3)
        #expect(model.allRows.map(\.id) == ChatRowBuilder.build(input).reversed().map(\.id))
        #expect(bubbleTexts(Array(model.allRows.reversed())) == ["First", "Result"])
        #expect(line(model.allRows) == nil)
    }

    @Test func interruptedTurnWithFollowUpDoesNotLeaveAProcessRow() {
        var messages = turn([.text("Checking the map."), Self.run("lookup")])
        messages[1].interrupted = true
        messages.append(ChatMessage(id: "u2", role: .user, parts: [.text("Which path?")], timestamp: now, rowId: nil))
        messages.append(ChatMessage(id: "a2", role: .assistant, parts: [.text("I found a trail."), Self.run("map"), .text("East.")], timestamp: now, rowId: nil))
        let replay = rows(messages, style: .line)
        #expect(bubbleTexts(replay) == ["Checking the map.", "I found a trail.", "East."])
        #expect(!replay.contains { $0.id.hasSuffix("|line") })
    }

    @Test func liveNotesStay() {
        let built = rows(turn(Array(ship.dropLast()), streaming: true), running: true)
        #expect(bubbleTexts(built).count == 3, "\(built.map(\.id))")
    }

    /// A reply that ended on a step: its last note is its last word.
    @Test func lastNoteStaysWhenNoWordsFollow() {
        let built = rows(turn(Array(ship.dropLast())))
        #expect(bubbleTexts(built) == ["Unit suite still going. Checking back shortly."], "\(built.map(\.id))")
    }

    /// Words with a picture in them, or a long write-up midway, keep their bubble.
    @Test func picturesAndLongWordsStay() {
        let long = String(repeating: "A finding worth reading. ", count: 30)
        let parts: [ChatPart] = [.text("Here is the comparison:\n\nMEDIA:/tmp/compare.png"), Self.run("t1"),
                                 .text(long), Self.run("t2"), .text("Short note."), Self.run("t3"), .text("Done.")]
        let texts = bubbleTexts(rows(turn(parts)))
        #expect(texts.count == 3 && texts.last == "Done." && !texts.contains("Short note."), "\(texts)")
    }

    /// Styles that draw each step where it ran keep every note in place.
    @Test func otherStylesUnchanged() {
        for style in [ToolCallStyle.header, .rows, .bubbles] {
            #expect(bubbleTexts(rows(turn(ship), style: style)).count == 4, "\(style)")
        }
    }

    /// A one-message reply is untouched.
    @Test func plainReplyUnchanged() {
        #expect(bubbleTexts(rows(turn([.text("Hello.")]))) == ["Hello."])
    }
}
