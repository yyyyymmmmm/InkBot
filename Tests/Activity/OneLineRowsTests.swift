// Tool Call Style › One Line and a reply's words as one bubble: how a busy bot thread is drawn quieter. Drawing only:
// the messages are the ones Hermes sent.

import Foundation
import Testing
@testable import InkBot

@Suite("Activity · one line")
struct OneLineRowsTests {
    func call(_ id: String, _ name: String, _ args: String = "{}", state: ToolCall.State = .done, seconds: Double? = nil) -> ToolCall {
        ToolCall(id: id, name: name, title: name, argsText: args, summary: nil, state: state, durationSeconds: seconds)
    }

    func input(_ messages: [ChatMessage], running: Bool = false,
               _ configure: (inout ActivityRowsInput) -> Void = { _ in }) -> ChatRowBuilder.Input {
        var a = ActivityRowsInput()
        configure(&a)
        return ChatRowBuilder.Input(messages: messages, isRunning: running, botName: "Hermes", expanded: [], scope: "t", activity: a)
    }

    func reply(_ parts: [ChatPart], streaming: Bool = false) -> [ChatMessage] {
        var a = ChatMessage(id: "a", role: .assistant, parts: parts, timestamp: Date(), rowId: 2)
        a.isStreaming = streaming
        return [ChatMessage(id: "u", role: .user, parts: [.text("go")], timestamp: Date(), rowId: 1), a]
    }

    /// Text, steps, more text: a reply the way Hermes sends a busy one.
    var split: [ChatPart] {
        [.reasoning("plan"), .text("Checking."), .tool(call("t1", "terminal", #"{"command":"npm test"}"#, seconds: 40.6)),
         .tool(call("t2", "read_file", #"{"path":"/a/README.md"}"#, seconds: 1.2)), .text("All good.")]
    }

    func line(_ rows: [ChatRow]) -> (ToolRunRow, OneLineRow)? {
        for row in rows { if case .toolRun(let t) = row.kind, let l = t.line { return (t, l) } }
        return nil
    }

    func bubbles(_ rows: [ChatRow]) -> [String] {
        rows.compactMap { if case .bubble(let b) = $0.kind, !b.mine { return b.text } else { return nil } }
    }

    @Test func oneLineSeparatesThePublicUpdateFromItsAnswer() {
        let rows = ChatRowBuilder.build(input(reply(split)) { $0.style = .line })
        guard let (run, l) = line(rows) else { Issue.record("no line"); return }
        #expect(l.title == "Work process")
        #expect(l.glyph == .note)
        #expect(l.thought == "plan")
        #expect(run.tools.map(\.id) == ["t1", "t2"])
        #expect(!run.live)
        #expect(bubbles(rows) == ["Checking.", "All good."])
        #expect(rows.filter { $0.messageId == "a" }.map(\.id) == ["a|b1", "a|line", "a|b4"])
        // The line sits above the final reply.
        let lineAt = rows.firstIndex { $0.id == "a|line" }, bubbleAt = rows.firstIndex { $0.id == "a|b4" }
        #expect(lineAt != nil && bubbleAt != nil && lineAt! < bubbleAt!)
        #expect(!rows.contains { if case .thought = $0.kind { return true } else { return false } })
    }

    /// Helper work has one request disclosure; the unrelated terminal step keeps the selected work-line style.
    @Test func helpersFoldIntoTheLine() {
        func delegate(_ state: ToolCall.State, _ results: [DelegateResult]?) -> ChatPart {
            var c = call("d1", "delegate_task", #"{"tasks":[{"goal":"A"},{"goal":"B"}]}"#, state: state, seconds: 30)
            // A running call has no card yet (its rows read as running).
            if let results { c.card = .delegate(goals: ["A", "B"], results: results, dispatchedGoals: nil) }
            return .tool(c)
        }
        let done: [ChatPart] = [.tool(call("t1", "terminal", seconds: 10)), delegate(.done, [DelegateResult(status: "completed"), DelegateResult(status: "completed")]),
                                .text("Both done.")]
        let rows = ChatRowBuilder.build(input(reply(done)) { $0.style = .line })
        #expect(line(rows)?.1.title == "Work process")
        #expect(line(rows)?.0.tools.map(\.id) == ["t1"])
        func helpers(_ rows: [ChatRow]) -> [BackgroundResultRow] {
            rows.compactMap { if case .backgroundResult(let b) = $0.kind, b.helperRequestID != nil { return b } else { return nil } }
        }
        #expect(helpers(rows).map(\.title) == ["2 helpers done"])
        #expect(!rows.contains { if case .activity(.delegate) = $0.kind { return true } else { return false } })
        let live = ChatRowBuilder.build(input(reply([delegate(.running, nil)], streaming: true), running: true) { $0.style = .line })
        #expect(line(live) == nil)
        #expect(waits(live).isEmpty)
        #expect(helpers(live).map(\.title) == ["2 helpers working"])
        #expect(helpers(live).first?.helpersWorking == true)
        // Every style uses the same request-scoped helper disclosure.
        let header = ChatRowBuilder.build(input(reply(done)) { $0.style = .header })
        #expect(helpers(header).map(\.title) == ["2 helpers done"])
        #expect(!header.contains { if case .activity(.delegate) = $0.kind { return true } else { return false } })
    }

    @Test func deviceTimingDoesNotReplaceTheProcessDisclosure() {
        let parts: [ChatPart] = [.tool(call("t1", "terminal", #"{"command":"npm test"}"#)), .text("ok")]
        let rows = ChatRowBuilder.build(input(reply(parts)) { $0.style = .line })
        #expect(line(rows)?.1.title == "Work process")
        // Local timing must not change the disclosure.
        var timed = input(reply(parts)) { $0.style = .line }
        timed.turnSeconds = ["a": 75]
        #expect(line(ChatRowBuilder.build(timed))?.1.title == "Work process")
    }

    func waits(_ rows: [ChatRow]) -> [WaitingRow] {
        rows.compactMap { if case .waiting(let w) = $0.kind { return w }; return nil }
    }

    @Test func oneDisclosureTracksEachPhaseFromThinkingToTheAnswer() throws {
        let start = Date(timeIntervalSince1970: 12345)
        let step = call("t1", "read_file", #"{"path":"/a/README.md"}"#, state: .running)
        var screen = input([reply([])[0]], running: true) { $0.style = .line }
        screen.now = start
        screen.scope = "clock-continuity"
        let initial = waits(ChatRowBuilder.build(screen))
        #expect(initial.count == 1 && initial[0].workLine && initial[0].since == start)
        #expect(initial.first?.label == "Thinking")
        screen.messages = reply([.reasoning("plan")], streaming: true)
        screen.now = start.addingTimeInterval(3)
        let planning = ChatRowBuilder.build(screen)
        #expect(waits(planning).isEmpty)
        #expect(line(planning)?.1.processTitle == "Thinking")
        #expect(line(planning)?.1.since == nil)

        screen.messages = reply([.reasoning("plan"), .tool(step)], streaming: true)
        let folded = try #require(line(ChatRowBuilder.build(screen)))
        #expect(folded.1.processTitle == "Reading README.md")
        #expect(folded.1.since == nil)
        screen.expanded.insert("a|line")
        let active = ChatRowBuilder.build(screen)
        let (run, status) = try #require(line(active))
        #expect(run.live && run.expanded)
        #expect(run.group == nil)
        #expect(status.processTitle == "Working")
        #expect(run.tools.map { ToolNow.workTitle($0) } == ["Reading README.md"])
        #expect(status.since == nil)
        #expect(waits(active).isEmpty)
        #expect(active.filter { $0.id == "a|line" }.count == 1)

        screen.messages = reply([.tool(call("t1", "read_file"))], streaming: true)
        #expect(line(ChatRowBuilder.build(screen))?.1.processTitle == "Working")
        screen.messages = reply(split, streaming: true)
        let writing = ChatRowBuilder.build(screen)
        #expect(line(writing)?.0.live == false)
        #expect(line(writing)?.1.processTitle == "Work process")
        #expect(line(writing)?.1.since == nil && line(writing)?.1.processTime == nil)
        #expect(waits(writing).isEmpty)

        screen.messages = reply(split)
        screen.isRunning = false
        screen.expanded = []
        screen.turnSeconds = ["a": 18]
        let finished = ChatRowBuilder.build(screen)
        let (history, summary) = try #require(line(finished))
        #expect(!history.live && !history.expanded)
        #expect(history.group == nil)
        #expect(summary.since == nil)
        #expect(summary.processTitle == "Work process")
        #expect(summary.processTime == nil)
        #expect(waits(finished).isEmpty)
    }

    @Test func planFollowsItsRequestFromWaitingToToolsAndLeavesOnCompletion() throws {
        var screen = input([reply([])[0]], running: true) { $0.style = .line }
        let start = Date(timeIntervalSince1970: 23456)
        screen.scope = "plan-transition"
        screen.now = start
        #expect(line(ChatRowBuilder.build(screen)) == nil)
        screen.activity.turnPlan = "Read the notes"
        let before = ChatRowBuilder.build(screen)
        let (waiting, status) = try #require(line(before))
        let key = try #require(status.plan?.key)
        #expect(waits(before).isEmpty && waiting.live && !waiting.expanded)
        #expect(status.processTitle == "Plan for this turn" && status.since == start)
        screen.expanded.insert(key)
        let opened = try #require(line(ChatRowBuilder.build(screen)))
        #expect(opened.0.expanded && opened.1.plan?.text == "Read the notes")
        screen.activity.showReasoning = false
        screen.activity.turnPlan = "Write the draft"
        screen.messages = reply([.reasoning("hidden"), .tool(call("s", "read_file", state: .running))], streaming: true)
        let working = try #require(line(ChatRowBuilder.build(screen)))
        #expect(working.0.expanded && working.0.tools.count == 1)
        #expect(working.1.plan?.text == "Write the draft" && working.1.thought == nil)
        #expect(working.1.since == nil)
        screen.messages = reply([.tool(call("s", "read_file")), .text("Done")])
        screen.isRunning = false
        let done = try #require(line(ChatRowBuilder.build(screen)))
        #expect(!done.0.expanded && done.1.plan == nil && !done.0.live)
        screen.isRunning = true
        screen.messages.append(ChatMessage(id: "next", role: .user, parts: [.text("again")], timestamp: start, rowId: nil))
        let next = ChatRowBuilder.build(screen)
        #expect(!next.contains { $0.id == key })
        screen.activity.toolProgressOff = true
        #expect(waits(ChatRowBuilder.build(screen)).isEmpty)
        screen.activity.turnPlan = nil
        #expect(waits(ChatRowBuilder.build(screen)).count == 1)
    }

    @Test func liveDisclosureSurvivesLatePlanAndAnEmptyChecklist() throws {
        let part = ChatPart.tool(call("tool", "read_file", state: .running))
        var screen = input(reply([part], streaming: true), running: true) { $0.style = .line }
        screen.expanded.insert("a|line")
        screen.activity.turnPlan = "Review the draft"
        let late = try #require(line(ChatRowBuilder.build(screen)))
        #expect(late.0.expanded && !late.0.opensSingleStep)
        let key = try #require(late.1.plan?.key)
        screen.expanded = [key]
        screen.activity.turnPlan = nil
        let finishedTasks = try #require(line(ChatRowBuilder.build(screen)))
        #expect(finishedTasks.1.plan == nil)
        #expect(finishedTasks.0.expanded && !finishedTasks.0.opensSingleStep)
        screen.expanded.removeAll()
        let closed = try #require(line(ChatRowBuilder.build(screen)))
        #expect(!closed.0.expanded && closed.0.opensSingleStep)
        screen.expanded.insert(key)
        screen.messages = [ChatMessage(id: "u2", role: .user, parts: [.text("another")], timestamp: nil, rowId: nil),
                           ChatMessage(id: "a2", role: .assistant, parts: [part], timestamp: nil, rowId: nil, isStreaming: true)]
        screen.activity.turnPlan = "Review the draft"
        let next = try #require(line(ChatRowBuilder.build(screen)))
        #expect(!next.0.expanded && next.1.plan?.key != key)
    }

    @Test func planSummarySkipsFinishedTasksAndBoundsLongLists() throws {
        let done = TodoItem(id: "d", content: "Finished", status: .completed)
        let cancelled = TodoItem(id: "c", content: "Cancelled", status: .cancelled)
        #expect(TurnPlan.summary([done, cancelled]) == nil)
        let task = TodoItem(id: "t", content: "  Read\n the notes  ", status: .inProgress)
        #expect(TurnPlan.summary([done, task]) == "Read the notes")
        let many = (1...8).map { TodoItem(id: String($0), content: "Step \($0)", status: .pending) }
        let text = try #require(TurnPlan.summary(many))
        #expect(text.contains("Step 3") && !text.contains("Step 4") && text.contains("5 more"))
    }

    @Test func generatedImageKeepsItsCardWithoutAnExtraWaitingRow() {
        let image = call("im", "image_generate", state: .running)
        let rows = ChatRowBuilder.build(input(reply([.tool(image)], streaming: true), running: true) { $0.style = .line })
        let renders = rows.filter {
            guard case .bubble(let bubble) = $0.kind else { return false }
            return bubble.media.contains { $0.rendering && $0.generated != nil }
        }
        #expect(renders.count == 1)
        #expect(line(rows) == nil)
        #expect(waits(rows).isEmpty)
    }

    @Test func anUnfinishedStoredCallIsNotPresentedAsSuccessful() throws {
        let rows = ChatRowBuilder.build(input(reply([.tool(call("t1", "write_file", state: .running))])) {
            $0.style = .line
            $0.hideSteps = true
        })
        let (run, summary) = try #require(line(rows))
        #expect(!run.live)
        #expect(summary.processTitle == "Result unconfirmed")
    }

    @Test func timerShowsMeasuredWholeSecondsAndFormatsLongTurns() {
        #expect(OneLineRow.elapsed(0.99) == nil)
        #expect(OneLineRow.elapsed(1.75) == "1 second")
        #expect(OneLineRow.elapsed(3.25) == "3 seconds")
        #expect(OneLineRow.elapsed(.infinity) == nil)
        #expect(OneLineRow.elapsed(10) == "10 seconds")
        #expect(OneLineRow.elapsed(75) == "1:15")
    }

    @Test func streamingTextWithoutStepsStandsAlone() {
        let screen = input(reply([.text("Direct answer")], streaming: true), running: true) { $0.style = .line }
        let rows = ChatRowBuilder.build(screen)
        #expect(bubbles(rows) == ["Direct answer"])
        #expect(line(rows) == nil && waits(rows).isEmpty)
    }

    @Test func aNewStepTakesOverAfterTheLatestUpdateWithoutRepeatingIt() throws {
        var m: [ChatPart] = [.reasoning("Check the file"), .text("I found the draft.")]
        var screen = input(reply(m, streaming: true), running: true) { $0.style = .line }
        screen.scope = "phase-timing"
        screen.activity.reasoningSeconds = ["a": [0: 3]]
        let first = try #require(line(ChatRowBuilder.build(screen)))
        #expect(!first.0.live && first.1.since == nil)
        #expect(first.1.processTitle == "Work process" && first.1.processTime == nil)
        var tool = call("rd", "read_file", #"{"path":"draft.md"}"#, state: .running)
        m.append(.tool(tool))
        screen.messages = reply(m, streaming: true)
        let reading = ChatRowBuilder.build(screen)
        #expect(reading.filter { $0.messageId == "a" }.map(\.id) == ["a|b1", "a|line"])
        #expect(line(reading)?.0.live == true)
        #expect(line(reading)?.1.processTitle == "Reading draft.md")
        #expect(line(reading)?.1.since == nil)
        screen.now = screen.now.addingTimeInterval(9)
        screen.messages = reply(m + [.text("Preview")], streaming: true)
        #expect(line(ChatRowBuilder.build(screen))?.1.processTitle == "Reading draft.md")
        tool.state = .done
        tool.durationSeconds = 9
        m[2] = .tool(tool)
        m.append(.reasoning("Compare the counts"))
        screen.messages = reply(m, streaming: true)
        let resumed = try #require(line(ChatRowBuilder.build(screen)))
        #expect(resumed.1.processTitle == "Thinking" && resumed.1.since == nil)
        m.append(.text("Final answer"))
        screen.messages = reply(m, streaming: true)
        let partial = try #require(line(ChatRowBuilder.build(screen)))
        #expect(partial.1.processTitle == "Work process" && partial.1.processTime == nil)
        screen.activity.reasoningSeconds = ["a": [0: 3, 3: 2]]
        let writing = ChatRowBuilder.build(screen)
        #expect(writing.filter { $0.messageId == "a" }.map(\.id) == ["a|b1", "a|line", "a|b4"])
        #expect(waits(writing).isEmpty && line(writing)?.0.live == false)
        #expect(line(writing)?.1.processTime == nil)
        screen.messages = reply(m)
        screen.isRunning = false
        screen.turnSeconds = ["a": 18]
        let done = ChatRowBuilder.build(screen)
        #expect(done.map(\.id) == writing.map(\.id))
        #expect(line(done)?.1.processTitle == "Work process" && line(done)?.1.processTime == nil)
        #expect(line(done)?.0.tools.map(\.id) == ["rd"])
        #expect(bubbles(done) == ["I found the draft.", "Final answer"])
    }

    @Test func anIntermediateFailureAndAFollowingSuccessNeverDeclareTheTurnFinished() throws {
        let bad = call("try", "read_file", state: .failed, seconds: 2)
        let good = call("retry", "read_file", seconds: 3)
        var screen = input(reply([.tool(bad)], streaming: true), running: true) { $0.style = .line }
        for parts in [[ChatPart.tool(bad)], [.tool(bad), .tool(good)]] {
            screen.messages = reply(parts, streaming: true)
            let rows = ChatRowBuilder.build(screen)
            let (work, status) = try #require(line(rows))
            #expect(work.live && !status.failed && status.processTime == nil)
            #expect(status.processTitle == "Working" && waits(rows).isEmpty)
        }
        screen.messages = reply([.tool(bad), .tool(good), .text("Found it")])
        screen.isRunning = false
        let (work, status) = try #require(line(ChatRowBuilder.build(screen)))
        #expect(work.tools.map(\.state) == [.failed, .done])
        #expect(!work.live && !status.failed && status.processTitle == "Work process")
    }

    @Test func aWholeTurnTimeIsNeverReportedAsThinking() {
        var screen = input(reply([.reasoning("Review"), .text("Answer")])) { $0.style = .line }
        screen.turnSeconds = ["a": 75]
        for timings in [[:], [0: Double.nan], [0: .infinity], [0: -1], [0: 0.5]] as [[Int: Double]] {
            screen.activity.reasoningSeconds = ["a": timings]
            let summary = line(ChatRowBuilder.build(screen))?.1
            #expect(summary?.processTitle == "Work process" && summary?.processTime == nil)
        }
    }

    @Test func waitingForInputStopsTheSpinnerAndKeepsHistoryVisible() throws {
        var screen = input(reply([.tool(call("t1", "read_file"))]), running: true) { $0.style = .line; $0.hideSteps = true }
        let approval = ApprovalCardRow(id: "r1", stackExpired: false, command: "echo ok", description: "",
                                       showsDescription: false, position: 1, total: 1, allowSession: false, allowAlways: false,
                                       expired: false, answering: nil, leaving: false, clockKey: "r1", firstSeen: Date())
        screen.prompts = PromptRowsInput(approval: approval, clarifyNote: nil)
        let paused = ChatRowBuilder.build(screen)
        let (run, status) = try #require(line(paused))
        #expect(!run.live && status.awaitingInput && status.since == nil)
        #expect(status.processTitle == "Waiting for confirmation")
        #expect(waits(paused).isEmpty)
        #expect(paused.contains { if case .prompt = $0.kind { return true }; return false })
        screen.isRunning = false
        screen.prompts = PromptRowsInput(approval: nil, clarifyNote: .asked(count: 1, first: "Which file?"))
        let asked = try #require(line(ChatRowBuilder.build(screen)))
        #expect(asked.1.processTitle == "Waiting for your reply")
        #expect(asked.1.awaitingInput)
    }

    @Test func failedAndStoppedWorkCannotDisappearWithTheSummarySetting() throws {
        let failed = call("f", "read_file", state: .failed)
        var screen = input(reply([.tool(failed), .text("Could not open it.")])) { $0.style = .line; $0.hideSteps = true }
        let (run, status) = try #require(line(ChatRowBuilder.build(screen)))
        #expect(run.group == nil && !status.failed && !run.live)
        #expect(status.processTitle == "Work process" && run.tools.first?.state == .failed)
        screen.messages = reply([.tool(call("r", "read_file")), .text("Partial answer.")])
        screen.messages[1].interrupted = true
        let stopped = ChatRowBuilder.build(screen)
        let history = try #require(line(stopped))
        #expect(history.1.stopped && history.1.processTitle == String(localized: "Work process"))
        #expect(!stopped.contains { $0.id == "a|stopped" })
        screen.messages[1].interrupted = false
        screen.messages[1].error = "Failed."
        let error = ChatRowBuilder.build(screen)
        #expect(line(error)?.1.failed == true)
        #expect(error.contains { if case .error = $0.kind { return true }; return false })
    }

    @Test func hiddenContentNeverLeaksIntoThePlaceholderOrDisclosure() throws {
        var screen = input(reply([.reasoning("hidden")], streaming: true), running: true) {
            $0.style = .line; $0.showReasoning = false; $0.toolProgressOff = true
        }
        let planning = ChatRowBuilder.build(screen)
        #expect(line(planning) == nil && waits(planning).first?.label == "Thinking")
        screen.messages = reply([.tool(call("r", "read_file", #"{"path":"private.md"}"#, state: .running))], streaming: true)
        let reading = ChatRowBuilder.build(screen)
        let wait = try #require(waits(reading).first)
        #expect(wait.label == "Thinking" && !wait.opensSteps)
        screen.activity.toolProgressOff = false
        screen.activity.providerWait = "Retrying soon"
        screen.messages = reply([.reasoning("hidden"), .tool(call("r", "read_file"))], streaming: true)
        let visible = ChatRowBuilder.build(screen)
        #expect(waits(visible).isEmpty)
        let step = try #require(line(visible))
        #expect(step.1.thought == nil && step.1.processTitle == "Retrying soon")
    }

    @Test func initialDotsAndPublicNotesYieldToRealWork() {
        var screen = input([reply([])[0]], running: true) { $0.style = .line; $0.initialDots = true }
        #expect(waits(ChatRowBuilder.build(screen)).first?.initialDots == true)
        screen.activity.initialDots = false
        screen.activity.generatingTool = "read_file"
        screen.messages = reply([.text("Checking.")], streaming: true)
        #expect(waits(ChatRowBuilder.build(screen)).isEmpty)
        screen.activity.interimPending = true
        let rows = ChatRowBuilder.build(screen)
        #expect(bubbles(rows) == ["Checking."])
        #expect(waits(rows).map(\.label) == ["Preparing to read a file…"])
        screen.activity.toolProgressOff = true
        #expect(waits(ChatRowBuilder.build(screen)).isEmpty)
    }

    @Test func liveGatewayEventsHavePriorityOverGenericWaits() throws {
        var screen = input([reply([])[0]], running: true) { $0.style = .line; $0.compacting = true }
        #expect(waits(ChatRowBuilder.build(screen)).first?.label == "Organizing context…")
        screen.activity.generatingTool = "read_file"
        #expect(waits(ChatRowBuilder.build(screen)).first?.label == "Preparing to read a file…")
        screen.activity.providerWait = "Retrying soon"
        var step = call("op", "read_file", #"{"path":"example.md"}"#, state: .running)
        step.progress = ToolProgress(.object(["percent": .number(25)]))
        screen.messages = reply([.tool(step)], streaming: true)
        let active = try #require(line(ChatRowBuilder.build(screen))?.1)
        #expect(active.processTitle == "Reading example.md · 25%")
        step.state = .done
        screen.messages = reply([.tool(step), .text("Ready")], streaming: true)
        #expect(line(ChatRowBuilder.build(screen))?.1.processTitle == "Work process")
    }

    @Test func independentTaskSurvivesHiddenTools() throws {
        var screen = input([reply([])[0]], running: true) {
            $0.style = .line
            $0.turnPlan = "Check example"
            $0.planFocus = "Check example"
            $0.toolProgressOff = true
            $0.generatingTool = "terminal"
        }
        #expect(line(ChatRowBuilder.build(screen))?.1.processTitle == "Check example")
        screen.messages = reply([.reasoning("Overview")], streaming: true)
        let live = try #require(line(ChatRowBuilder.build(screen))?.1)
        #expect(live.plan?.text == "Check example" && live.thought == "Overview")
    }

    @Test func hideClearsTheLineOnceDone() {
        let rows = ChatRowBuilder.build(input(reply(split)) { $0.style = .line; $0.hideSteps = true })
        #expect(line(rows) == nil)
        #expect(bubbles(rows) == ["Checking.", "All good."])
    }

    @Test func rowsStillShowStepsBetweenTheWords() {
        let rows = ChatRowBuilder.build(input(reply(split)))
        #expect(bubbles(rows) == ["Checking.", "All good."])
        #expect(line(rows) == nil)
    }

    @Test func wordsWithNothingBetweenThemAreOneBubble() {
        let parts: [ChatPart] = [.text("One."), .tool(call("s", "todo")), .text("Two.")]
        #expect(ChatRunSummary.isSilent("todo"))
        #expect(bubbles(ChatRowBuilder.build(input(reply(parts)))) == ["One.\n\nTwo."])
        // A visible reasoning block marks a new phase in the compact timeline.
        let thought: [ChatPart] = [.text("One."), .tool(call("s", "todo")), .reasoning("hmm"), .text("Two.")]
        let compact = ChatRowBuilder.build(input(reply(thought)) { $0.style = .line })
        #expect(compact.filter { $0.messageId == "a" }.map(\.id) == ["a|b0", "a|line", "a|b3"])
        for style in [ToolCallStyle.bottom, .header] {
            #expect(bubbles(ChatRowBuilder.build(input(reply(thought)) { $0.style = style })) == ["One.\n\nTwo."], "\(style)")
        }
    }

    /// A tester (2026-11-14, build 980): a long turn's progress notes, each written before the bot
    /// went back to work, drew as one long bubble under the steps line. Each note is its own message, as on Telegram,
    /// stacked tight under the line: one gap, the name once, the tail and time on the last.
    @Test func progressNotesBetweenStepsAreTheirOwnBubbles() {
        let parts: [ChatPart] = [
            .text("First the key."), .tool(call("t1", "write_file", #"{"path":"/a/key.py"}"#)),
            .text("The secrets check says the key is there."), .tool(call("t2", "terminal", #"{"command":"pytest"}"#)),
            .tool(call("t3", "read_file", #"{"path":"/a/b.py"}"#)),
            .text("An important finding."), .tool(call("s", "todo")), .text("The first batch is 220 requests."),
        ]
        let notes = ["First the key.", "The secrets check says the key is there.",
                     "An important finding.\n\nThe first batch is 220 requests."]
        // Styles that draw each step where it ran, and After Reply › Hide, keep every note in place.
        for style in [ToolCallStyle.header, .rows, .bubbles] {
            #expect(bubbles(ChatRowBuilder.build(input(reply(parts)) { $0.style = style })) == notes, "\(style)")
        }
        #expect(bubbles(ChatRowBuilder.build(input(reply(parts)) { $0.style = .line; $0.hideSteps = true })) == notes)
        let legacy = ChatRowBuilder.build(input(reply(parts)) { $0.style = .bottom })
        #expect(bubbles(legacy) == [notes[2]])
        #expect(line(legacy)?.1.thought == "First the key.\n\nThe secrets check says the key is there.")
        let settled = ChatRowBuilder.build(input(reply(parts)) { $0.style = .line })
        #expect(bubbles(settled) == notes)
        #expect(line(settled)?.1.thought == nil)
        let rows = ChatRowBuilder.build(input(reply(parts, streaming: true), running: true) { $0.style = .line })
        let drawn = rows.compactMap { row -> (ChatRow, BubbleRow)? in
            if case .bubble(let b) = row.kind, !b.mine { return (row, b) } else { return nil }
        }
        #expect(bubbles(rows) == notes)
        #expect(drawn.map(\.1.joinsAbove) == [false, true, false])
        #expect(drawn.map(\.1.joinsBelow) == [true, false, false])
        #expect(drawn.map(\.1.tail) == [false, false, true])
        #expect(drawn.allSatisfy { $0.1.time == nil })
        #expect(drawn.map { $0.1.spokenTime != nil } == [false, false, true])
        #expect(drawn[1].0.gapAbove == ChatMetrics.runGap)
        #expect(drawn[2].0.gapAbove == 0)
        #expect(rows.filter { $0.messageId == "a" }.map(\.id) == ["a|b0", "a|b2", "a|line", "a|b5"])
        #expect(rows.map(\.id) == settled.map(\.id))
        #expect(line(rows)?.0.tools.map(\.id) == ["t1", "t2", "t3"])
    }

    @Test func centeredTimestampsMarkDateChangesAndThirtyMinuteGapsWithNoBubbleTimes() {
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date().addingTimeInterval(-86_400 * 2))!
        func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
        let messages = [
            ChatMessage(id: "u1", role: .user, parts: [.text("one")], timestamp: at(0), rowId: 1),
            ChatMessage(id: "a1", role: .assistant, parts: [.text("ok")], timestamp: at(1), rowId: 2),
            ChatMessage(id: "u2", role: .user, parts: [.text("two")], timestamp: at(45), rowId: 3),
            ChatMessage(id: "a2", role: .assistant, parts: [.text("ok")], timestamp: at(46), rowId: 4),
            ChatMessage(id: "u3", role: .user, parts: [.text("next day")], timestamp: at(24 * 60), rowId: 5),
        ]
        let built = ChatRowBuilder.build(input(messages))
        let days = built.compactMap { row -> (String, Bool)? in
            if case .day(_, _, _, let sameDay) = row.kind { return (row.messageId, sameDay) } else { return nil }
        }
        #expect(days.map(\.0) == ["u1", "u2", "u3"])
        #expect(days.map(\.1) == [false, true, false])
        // No chat bubble draws an inline time; VoiceOver still reads each run's time via spokenTime.
        let drawn = built.compactMap { row -> BubbleRow? in
            if case .bubble(let b) = row.kind { return b } else { return nil }
        }
        #expect(drawn.allSatisfy { $0.time == nil })
        #expect(drawn.map(\.spokenTime) == [at(0), at(1), at(45), at(46), at(24 * 60)])
    }

    @Test func aLongRunKeepsStepCountsOutOfTheTitle() {
        let three = [call("t1", "terminal", #"{"command":"npm test"}"#), call("t2", "read_file", #"{"path":"/a/README.md"}"#),
                     call("t3", "terminal", #"{"command":"ls"}"#, state: .running)]
        // The latest active step appears where the summary will settle.
        let working = line(ChatRowBuilder.build(input(reply(three.map { .tool($0) }, streaming: true), running: true) { $0.style = .line }))
        #expect(working?.1.processTitle == ToolNow.workTitle(three[2]))
        #expect(working?.1.processTime == nil)
        // History with no time known: the summary stays the title (it may be cut short); the count still shows.
        let done = three.map { var c = $0; c.state = .done; return c }
        let history = line(ChatRowBuilder.build(input(reply(done.map { .tool($0) } + [.text("ok")])) { $0.style = .line }))
        #expect(history?.1.title == "Work process")
        #expect(history?.1.meta == nil)
        #expect(history?.1.processTitle == "Work process")
        // Timed runs and single steps use the same disclosure.
        #expect(line(ChatRowBuilder.build(input(reply(split)) { $0.style = .line }))?.1.meta == nil)
        let one = [ChatPart.tool(call("t1", "terminal", #"{"command":"npm test"}"#)), .text("ok")]
        #expect(line(ChatRowBuilder.build(input(reply(one)) { $0.style = .line }))?.1.meta == nil)
    }

    @Test func legacyStylesRemainDecodableForFixtures() {
        #expect(ToolCallStyle.allCases.map(\.title) == ["Rows", "One Line", "At the Bottom", "Bubbles", "In Header"])
    }

    /// At the Bottom (owner, 2026-10-28): no line above the running reply, the thinking row names the step; once the turn
    /// is done the reply's line is One Line's.
    @Test func atTheBottomHoldsTheLineWhileTheTurnRuns() {
        let steps: [ChatPart] = [.tool(call("t1", "terminal", #"{"command":"npm test"}"#)),
                                 .tool(call("t2", "read_file", #"{"path":"/a/README.md"}"#, state: .running))]
        let running = ChatRowBuilder.build(input(reply(steps, streaming: true), running: true) { $0.style = .bottom })
        #expect(line(running) == nil)
        let waiting = running.compactMap { row -> WaitingRow? in if case .waiting(let w) = row.kind { return w } else { return nil } }
        #expect(waiting.count == 1 && waiting[0].label == "Hermes is reading README.md…")
        // Words between steps: still no line above them while the turn runs.
        let writing = ChatRowBuilder.build(input(reply(steps + [.text("Checking.")], streaming: true), running: true) { $0.style = .bottom })
        #expect(line(writing) == nil)
        // Done: the line comes, as One Line draws it.
        let done = steps.map { part -> ChatPart in if case .tool(var c) = part { c.state = .done; return .tool(c) } else { return part } }
        let finished = line(ChatRowBuilder.build(input(reply(done + [.text("All good.")])) { $0.style = .bottom }))
        let oneLine = line(ChatRowBuilder.build(input(reply(done + [.text("All good.")])) { $0.style = .line }))
        #expect(finished?.0.tools.map(\.id) == oneLine?.0.tools.map(\.id) && oneLine?.1.title == "Work process")
        // One Line keeps its live line.
        #expect(line(ChatRowBuilder.build(input(reply(steps, streaming: true), running: true) { $0.style = .line })) != nil)
    }

    @Test func legacyLayoutValuesDoNotOverrideTheUnifiedPresentation() {
        let d = UserDefaults.standard
        let saved = d.object(forKey: ToolCallSettings.styleKey)
        defer { if let saved { d.set(saved, forKey: ToolCallSettings.styleKey) } else { d.removeObject(forKey: ToolCallSettings.styleKey) } }
        d.removeObject(forKey: ToolCallSettings.styleKey)
        #expect(ToolCallSettings.style == .bottom)          // At the Bottom since 2026-10-28
        // Rows and One Line are remembered once chosen.
        ToolCallSettings.style = .rows
        #expect(ToolCallSettings.style == .rows)
        #expect(ToolCallSettings.presentationStyle == .line)
        ToolCallSettings.style = .line
        #expect(ToolCallSettings.style == .line)
        ToolCallSettings.style = .bottom
        #expect(d.object(forKey: ToolCallSettings.styleKey) == nil)
    }
}
