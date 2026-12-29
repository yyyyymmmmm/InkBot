import Foundation
import Testing
import UIKit
@testable import InkBot

/// [updates] Row-level groups (docs/briefs/chat-extras-v2.md): the small rows between the real ones fold into one
/// centred line, wherever they come from (a reply's work line, another bot's message, a note), and open as a sheet
/// (UpdatesSheet.swift; its members come from `UpdateGroups.opened`, they are no longer rows of the chat).
@MainActor
struct UpdateGroupRowsTests {
    private static let roster = [
        DeliveryMessages.Seat(profile: "default", name: "Hermes", head: ["v": 6, "theme": "shape", "color": "butter", "form": "round"]),
        DeliveryMessages.Seat(profile: "inbox", name: "Inbox", head: FakeChatSession.inboxHead),
    ]

    /// The chat as the screen sees it: deliveries, Hermes's replies and notes resolved, the default tool style.
    private func input(_ raw: [ChatMessage], expanded: Set<String> = [], style: ToolCallStyle = .bottom,
                       running: Bool = false) -> ChatRowBuilder.Input {
        var messages = DeliveryMessages.resolve(raw, roster: Self.roster).messages
        messages = BotDMs.resolve(messages, roster: Self.roster).messages
        messages = TimelineNotes.resolve(messages)
        var input = ChatRowBuilder.Input(messages: messages, isRunning: running, botName: "Inbox", expanded: expanded, scope: "t")
        input.bots = Self.roster
        input.activity.style = style
        return input
    }

    private var talk: [ChatMessage] { FakeChatSession.botTalkThread(now: Date(timeIntervalSince1970: 1_790_000_000)) }

    private func lines(_ rows: [ChatRow]) -> [(id: String, row: BackgroundResultRow)] {
        rows.compactMap { if case .backgroundResult(let b) = $0.kind { return ($0.id, b) } else { return nil } }
    }

    /// What the sheet of the line `id` shows: the line is found in the chat's rows, as a tap on it does.
    private func members(_ input: ChatRowBuilder.Input, line id: String) -> [UpdateMemberRow] {
        guard let line = ChatRowBuilder.build(input).first(where: { $0.id == id }) else { return [] }
        return UpdateGroups.opened(line: line.id, messageId: line.messageId, input: input)?.members ?? []
    }

    private func shape(_ rows: [ChatRow]) -> [String] {
        rows.filter { !$0.id.hasSuffix("|day") }.map { row in
            switch row.kind {
            case .bubble: return "bubble"
            case .backgroundResult(let b): return "line \(b.group?.count ?? 0)"
            case .toolRun(let t) where t.line != nil: return "work"
            default: return "\(row.kind)".components(separatedBy: "(")[0]
            }
        }
    }

    /// The owner's screenshots (2026-10-28, Inbox's chat): never two small rows stacked. [exchange] Since 2026-10-29
    /// Inbox's update between Hermes's messages folds in with them (it talked with Hermes after your message, and wrote
    /// again after): "With Hermes · 6 messages", Inbox's last words, then "From Hermes · 2 messages".
    @Test func screenshotSequenceFolds() throws {
        let rows = ChatRowBuilder.build(input(talk))
        let found = lines(rows).filter { $0.row.group != nil }
        #expect(found.map(\.id) == ["bt-d1|grp", "bt-r2|grp"])
        #expect(found.map(\.row.group?.count) == [8, 2])
        #expect(found.map(\.row.title) == ["With Hermes", "From Hermes"])
        // The talk counts its messages (Inbox's words, Hermes's three, Inbox's two to it); the last two are both from
        // Hermes: "From Hermes · 2 messages", not "· 1 more" (review 2026-10-28).
        #expect(found.map(\.row.group?.tail) == ["6 messages", "2 messages"])
        // The work line keeps the One Line row's own words ("Worked for 8s"); the bot DMs say who they went to.
        let titles = found[0].row.group?.titles ?? []
        #expect(titles.count == 8 && titles[0] == "From Hermes" && titles[2...] == ["To Hermes", "To Hermes", "Inbox", "From Hermes",
                                                                                     "Helper finished", "To Hermes"])
        // Hermes's face leads every line, once however many of its rows the run has; the helper's glyph and the work
        // line's follow. Inbox's own face isn't a mark.
        for line in found { #expect(line.row.group?.marks.first.map { if case .face(let f) = $0 { f.name == "Hermes" } else { false } } == true) }
        #expect(found.map { $0.row.group?.marks.count } == [3, 1])
        let order = shape(rows)
        #expect(order == ["bubble", "bubble", "line 8", "bubble", "line 2"])
        #expect(!rows.contains { if case .toolRun(let t) = $0.kind { t.line != nil } else { false } }, "the work lines are in the groups")
        #expect(!shape(rows).contains("notice"))
    }

    /// At the largest text sizes a group line keeps its count: it shows fewer marks first, then " · +3", in both looks
    /// (review 2026-10-28: the iOS look at XL read "From Hermes" alone, as if one message).
    @Test func countSurvivesLargeText() throws {
        let rows = ChatRowBuilder.build(input(talk))
        for desktop in [false, true] {
            var state = ThemeTable.current.state
            state.desktopLook = desktop
            state.highContrast = false
            try ThemeTable.$testSet.withValue(ThemeResolver.resolve(state)) {
                for category in [UIContentSizeCategory.large, .accessibilityExtraLarge] {
                    let style = ChatStyle.make(category: category)
                    for row in rows {
                        guard case .backgroundResult(let b) = row.kind, let group = b.group, group.count > 1,
                              case .tool(let t) = TextLayout.layout(row, width: 402, style: style).content else { continue }
                        let fit = ChatToolCell.fitGroup(group, title: t.title, width: t.rowFrame.width, style: style)
                        let words = fit.text.string
                        #expect(words.hasPrefix(t.title), "\(row.id): the words are never cut")
                        #expect(words.hasSuffix(" · " + (group.tail ?? "")) || words.hasSuffix(" · +\(group.count - 1)"),
                                "\(row.id) at \(category.rawValue), desktop \(desktop): \(words)")
                        #expect(ceil(fit.text.size().width) <= fit.room)
                        #expect(!fit.shown.isEmpty)
                        // Normal text keeps every mark and the whole count.
                        if category == .large { #expect(fit.shown.count == min(3, group.marks.count) && words.hasSuffix(group.tail ?? "")) }
                    }
                }
            }
        }
    }

    /// Opened: a member per update in the sheet, in the chat's order, each owned by its own message; the chat's rows
    /// stay as they were, the last bubble right under the line.
    @Test func openedMembersKeepTheirOrderAndMessages() throws {
        let closed = ChatRowBuilder.build(input(talk))
        let line = try #require(lines(closed).first { ($0.row.group?.count ?? 0) == 8 })
        let rows = ChatRowBuilder.build(input(talk, expanded: [line.id]))
        let found = members(input(talk), line: line.id)
        #expect(found.map(\.messageId) == ["bt-d1", "bt-a2", "bt-a2", "bt-a2", "bt-a2", "bt-r1", "bt-n1", "bt-a3"])
        #expect(found.map(\.id) == ["bt-d1|dl|in", "bt-a2|line|in", "bt-a2|dm3|in", "bt-a2|dm5|in", "bt-a2|b6|in", "bt-r1|dl|in",
                                    "bt-n1|bg|in", "bt-a3|dm0|in"])
        // (The members' first/last corner flags went with the in-chat card: it is a sheet now, UpdatesSheet.swift.)
        #expect(found.map(\.title)[4...] == ["Inbox", "From Hermes", "Helper finished", "To Hermes"])
        #expect(found[5].preview.hasPrefix("Inbox found something worth attention"))
        #expect(found[4].preview.hasPrefix("The fresh iCloud check found a new operational warning"))
        // The bubble after the run is still there, right after the line: no member is a row of the chat.
        let at = try #require(rows.firstIndex { $0.id == line.id })
        #expect(rows[at + 1].messageId == "bt-a3")
        if case .bubble = rows[at + 1].kind {} else { Issue.record("expected the reply's bubble after the line") }
        #expect(shape(rows) == shape(closed))

        // A member holds its whole formatted text (it needs no second tap: the sheet shows it).
        let helper = try #require(found.first { $0.id == "bt-n1|bg|in" })
        #expect(helper.full.contains("Gmail overview"))
        // (The opened member's in-chat layout, `UpdateMemberLayout`, is gone: the card is a sheet, UpdatesSheet.swift.)

        // The reply's work line, a member of the first run, holds its steps.
        let first = members(input(talk), line: "bt-d1|grp")
        let work = try #require(first.first { $0.id == "bt-a2|line|in" })
        #expect(work.steps.count > 1)
        // Its title is its time alone; what it did and its helpers are the preview (review 2026-10-28: "Worked for 8s ·
        // 3 steps · 1 helper" pushed its time under it and disagreed with the four steps listed).
        #expect(work.title.hasPrefix("Worked ") && !work.title.contains(" · "))
        #expect(work.preview == UpdateGroups.counted(ChatRunSummary.summarize(work.steps, live: false) + " · 1 helper"))
        // A count never breaks from its noun ("1 task").
        #expect(work.preview.contains("1\u{00A0}helper") && !work.preview.contains("1 "))
        // (Where each member's time sat in the in-chat card, and how it shortened at accessibility sizes, went with
        // `UpdateMemberLayout`: the sheet's card sets its time in a label beside the title, UpdatesSheet.swift.)
        // Every member says its time: the clock alone for a run within one day.
        #expect(first.count == 8)
        for member in first {
            let clock = try #require(member.time.map { ChatRowBuilder.clock($0) })
            #expect(member.day == nil && UpdateTimes.words(member) == clock)
        }
        #expect(UpdateTimes.shortClock("11:23\u{202F}PM") == "11:23" && UpdateTimes.shortClock("23:05") == "23:05")
    }

    /// One Line: live work stays out of the group; finished work must not reappear in its count.
    @Test func liveLineDoesNotFold() {
        var messages = Array(talk.prefix(4))   // through bt-a2, the reply still running: write_file is its newest step
        messages[3].parts = Array(messages[3].parts.prefix(5)).map { part in
            guard case .tool(var call) = part, call.id == "bt-t5" else { return part }
            call.state = .running
            return .tool(call)
        }
        messages[3].isStreaming = true
        let live = ChatRowBuilder.build(input(messages, style: .line, running: true))
        #expect(live.contains { if case .toolRun(let t) = $0.kind { t.line != nil && t.live && t.group == nil } else { false } }, "the live line")
        // The rows on either side of it are lines of their own, not one group across it.
        #expect(lines(live).map(\.id) == ["bt-d1|dl", "bt-a2|dm3"])
        #expect(lines(live).map { $0.row.group?.count } == [1, 1])
        // After completion the exchange still opens, minus the transient work row.
        let replay = input(Array(talk.prefix(4)), style: .line)
        let settled = members(replay, line: "bt-d1|grp")
        let legacy = members(input(Array(talk.prefix(4)), style: .bottom), line: "bt-d1|grp")
        #expect(legacy.contains { $0.id == "bt-a2|line|in" })
        #expect(settled.map(\.id) == legacy.map(\.id).filter { $0 != "bt-a2|line|in" })
        #expect(!ChatRowBuilder.build(replay).contains { $0.id == "bt-a2|line" })
    }

    /// Tool Call Style › Rows draws every step: none of them fold.
    @Test func rowsStyleKeepsToolRowsReal() {
        let rows = ChatRowBuilder.build(input(talk, style: .rows))
        #expect(rows.contains { if case .toolRun(let t) = $0.kind { t.line == nil } else { false } })
        let grouped = lines(rows).filter { ($0.row.group?.count ?? 0) > 1 }
        #expect(!grouped.isEmpty)
        for line in grouped {
            let found = members(input(talk, style: .rows), line: line.id)
            #expect(!found.isEmpty && !found.contains { $0.id.hasSuffix("|line|in") }, "\(line.id)")
        }
    }

    /// The model's rebuilds draw what a full build draws, from any message onward and for any one message.
    @Test func incrementalEqualsFull() {
        func ids(_ rows: [ChatRow]) -> [String] { rows.map { "\($0.id)#\($0.fingerprint)#\($0.variant)#\($0.gapAbove)" } }
        let opened: Set<String> = ["bt-r2|grp", "bt-d1|grp", "bt-n1|bg|in", "bt-a2|b6|in"]
        for style in [ToolCallStyle.bottom, .line, .rows, .header] {
            for open in [Set<String>(), opened] {
                let full = input(talk, expanded: open, style: style)
                let want = ids(ChatRowBuilder.build(full))
                // Messages arriving: the first k were drawn, the rest land.
                for k in 0..<talk.count {
                    var model = ChatRowModel()
                    model.rebuildAll(input(Array(talk.prefix(k)), expanded: open, style: style), syncMessages: 100, oldestShown: nil)
                    model.rebuildNewest(full, fromMessage: k)
                    #expect(ids(model.allRows.reversed()) == want, "\(style) rebuildNewest from \(k)")
                }
                // One message changed (its words): rebuilding it alone redraws its run's line too.
                for k in 0..<talk.count {
                    var before = talk
                    before[k].parts = before[k].parts.map { if case .text(let t) = $0 { return .text(t + " (draft)") } else { return $0 } }
                    var model = ChatRowModel()
                    model.rebuildAll(input(before, expanded: open, style: style), syncMessages: 100, oldestShown: nil)
                    model.rebuildMessages(full, k...k)
                    #expect(ids(model.allRows.reversed()) == want, "\(style) rebuildMessages \(k)")
                }
            }
            // The opened keys of the old in-chat card (a line's id, a member's) change nothing now: the line opens a
            // sheet (UpdatesSheet.swift). A rebuild of the line's own message with them set still draws a full build.
            var open = Set<String>()
            var model = ChatRowModel()
            model.rebuildAll(input(talk, style: style), syncMessages: 100, oldestShown: nil)
            for id in ["bt-r2|grp", "bt-d1|grp", "bt-n1|bg|in", "bt-a2|b6|in"] {
                open.insert(id)
                let full = input(talk, expanded: open, style: style)
                guard let row = model.allRows.first(where: { $0.id == id }),
                      let k = talk.firstIndex(where: { $0.id == row.messageId }) else { continue }
                model.rebuildMessages(full, k...k)
                #expect(ids(model.allRows.reversed()) == ids(ChatRowBuilder.build(full)), "\(style) toggling \(id)")
            }
        }
    }

    /// One reply that heads two runs ("To Hermes" twice, its words, "To Hermes" twice, its words). [exchange] Its first
    /// words came after it wrote to Hermes and it wrote again after them: they fold in, one line, then its last words.
    /// Two runs in one reply still get two ids: words before the first message to Hermes stand between a work line and
    /// the messages.
    @Test func oneMessageHeadingTwoRunsGivesTwoIds() throws {
        func dm(_ id: String, _ words: String) -> ChatPart {
            .tool(ToolCall(id: id, name: "message_agent", title: "message_agent",
                           argsText: #"{"target":"hermes","message":"\#(words)"}"#, summary: "Sent", state: .done, durationSeconds: 1))
        }
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        let thread = [
            ChatMessage(id: "u", role: .user, parts: [.text("Ask Hermes twice")], timestamp: at, rowId: nil),
            ChatMessage(id: "a", role: .assistant, parts: [dm("c1", "One"), dm("c2", "Two"), .text("Asked."),
                                                          dm("c3", "Three"), dm("c4", "Four"), .text("Asked again.")],
                        timestamp: at.addingTimeInterval(5), rowId: nil),
        ]
        for style in [ToolCallStyle.bottom, .line, .header] {
            let rows = ChatRowBuilder.build(input(thread, style: style))
            #expect(Set(rows.map(\.id)).count == rows.count, "\(style) \(rows.map(\.id))")
            let grouped = lines(rows).filter { ($0.row.group?.count ?? 0) > 1 }
            #expect(grouped.map(\.id) == ["a|grp"] && grouped.first?.row.group?.count == 5, "\(style) \(rows.map(\.id))")
            #expect(rows.filter(\.isBubble).map(\.id) == ["u|b0", "a|b5"])
        }
        // Removing a settled work row must not hide the words or either of the two messages.
        let terminal = ToolCall(id: "c0", name: "terminal", title: "terminal", argsText: #"{"command":"date"}"#, summary: "Thu",
                                state: .done, durationSeconds: 1)
        let split = [
            thread[0],
            ChatMessage(id: "a", role: .assistant, parts: [.tool(terminal), .text("Checked."), dm("c1", "One"), dm("c2", "Two")],
                        timestamp: at.addingTimeInterval(5), rowId: nil),
            ChatMessage(id: "b", role: .assistant, parts: [.tool(terminal), .tool(terminal)], timestamp: at.addingTimeInterval(9), rowId: nil),
        ]
        for style in [ToolCallStyle.bottom, .line] {
            let rows = ChatRowBuilder.build(input(split, style: style))
            #expect(Set(rows.map(\.id)).count == rows.count, "\(style) \(rows.map(\.id))")
            let found = lines(rows).filter { $0.row.group != nil } .map(\.id) + rows.compactMap { row in
                if case .toolRun(let t) = row.kind, t.group != nil { return row.id } else { return nil }
            }
            if style == .line {
                let replay = input(split, style: style)
                #expect(found == ["a|grp"])
                #expect(rows.filter(\.isBubble).map(\.id) == ["u|b0", "a|b1"])
                #expect(!rows.contains { $0.id.hasSuffix("|line") })
                #expect(members(replay, line: "a|grp").map(\.id) == ["a|dm2|in", "a|dm3|in"])
                let history = ChatActivityController.history(in: replay.messages[1...], flags: DisplayFlags(), input: replay)
                #expect(history.steps.filter { $0.call.id == "c0" }.map(\.messageId) == ["a", "b", "b"])
            } else {
                #expect(found.count == 2 && Set(found).count == 2, "\(style) \(rows.map(\.id))")
                #expect(found.contains("a|dm2|grp"), "\(style) \(found)")
                let opened = members(input(split, style: style), line: "a|dm2|grp")
                #expect(opened.map(\.id) == ["a|dm2|in", "a|dm3|in", "b|line|in"], "\(style) \(rows.map(\.id))")
                #expect(Set(opened.map(\.id)).count == opened.count)
            }
        }
    }

    /// Older messages paged in under an opened group whose members are later messages: the rows match a full build.
    @Test func olderMessagesUnderAnOpenedGroup() {
        func ids(_ rows: [ChatRow]) -> [String] { rows.map { "\($0.id)#\($0.fingerprint)#\($0.variant)#\($0.gapAbove)" } }
        let all = talk
        for split in 1..<all.count {
            for open in [Set(["bt-d1|grp", "bt-r2|grp", "bt-n1|bg|in"]), Set(["bt-r2|grp"])] {
                let newer = Array(all[split...])
                // The group's line as the newer part draws it alone (its head may be the first newer message).
                let heads = Set(lines(ChatRowBuilder.build(input(newer))).map(\.id))
                var model = ChatRowModel()
                model.rebuildAll(input(newer, expanded: open.union(heads)), syncMessages: 100, oldestShown: nil)
                model.reveal(model.allRows.count)
                let full = input(all, expanded: open.union(heads))
                model.rebuildOldest(full, added: split)
                while let chunk = model.nextChunk(size: 50) {
                    model.appendBuilt(ChatRowBuilder.build(full, range: chunk), range: chunk, generation: model.generation, measured: true)
                }
                #expect(ids(model.allRows.reversed()) == ids(ChatRowBuilder.build(full)), "split at \(split)")
            }
        }
    }

    /// A /btw answer opens as it lands, even with updates beside it; folded, it joins them.
    @Test func openedAsideStandsAlone() {
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        let aside = SideTaskRow.message(kind: .btw, taskId: "t1", asked: "what's the port?", text: "It listens on 8080.",
                                        at: at.addingTimeInterval(30))
        var thread = Array(talk.prefix(3))      // …, the delivery from Hermes
        thread.append(aside)
        thread.append(talk[3])                  // a reply whose work line and "To Hermes" rows lead it
        let id = "\(aside.id)|bg"
        let open = ChatRowBuilder.build(input(thread, expanded: [id]))
        let line = lines(open).first { $0.id == id }
        #expect(line?.row.expanded == true && line?.row.group?.count == 1, "\(open.map(\.id))")
        let folded = ChatRowBuilder.build(input(thread))
        #expect(!lines(folded).contains { $0.id == id })
        #expect(lines(folded).contains { $0.row.group?.titles.contains("By the way") == true })
        // Opening and folding it by rebuilding its own message draws what a full build draws.
        var model = ChatRowModel()
        model.rebuildAll(input(thread), syncMessages: 100, oldestShown: nil)
        model.rebuildMessages(input(thread, expanded: [id]), 3...3)
        #expect(model.allRows.reversed().map(\.id) == open.map(\.id))
        model.rebuildMessages(input(thread), 3...3)
        #expect(model.allRows.reversed().map(\.id) == folded.map(\.id))
    }

    /// Previews read as words: no echoed shell prompt, a goal set off from its report.
    @Test func previewsReadAsWords() {
        #expect(UpdateGroups.preview("> npm test\n128 passing (41s)", process: true) == "128 passing (41s)")
        #expect(UpdateGroups.preview("Check the flaky upload test\n\nThe upload test waits on a real timer.")
                == "Check the flaky upload test — The upload test waits on a real timer.")
        #expect(UpdateGroups.preview("Done.\nNext one.") == "Done. Next one.")
        #expect(BackgroundResults.botName("inbox") == "Inbox" && BackgroundResults.botName("iPhone bot") == "iPhone bot")
    }

    @Test func fromToAndHelperWords() {
        #expect(BackgroundResults.plainTitle("Background agents finished") == "Helpers finished")
        #expect(BackgroundResults.plainTitle("2 background agents finished") == "2 helpers finished")
        #expect(BackgroundResults.plainTitle("1 background agent finished") == "1 helper finished")
        #expect(BackgroundResults.plainTitle("background agent work finished") == "Helpers finished")
        #expect(BackgroundResults.plainTitle("Subagent Task Completed: Index") == "Helper finished: Index")
        // A message_agent call is "To Hermes"; one that failed sent nothing and draws no line. It ranks under Hermes's own
        // words.
        let call = ToolCall(id: "c", name: "message_agent", title: "message_agent", argsText: #"{"target":"hermes","message":"Hi"}"#,
                            summary: nil, state: .done, durationSeconds: 1)
        let m = ChatMessage(id: "a", role: .assistant, parts: [.tool(call)], timestamp: nil, rowId: nil)
        let sent = BotDMRows.sent(m, call: call, part: 0, input: input([]))
        var failed = call
        failed.state = .failed
        #expect(BotDMRows.sent(m, call: failed, part: 0, input: input([])) == nil)
        guard case .backgroundResult(let a)? = sent?.kind else { Issue.record("expected a line"); return }
        #expect(a.title == "To Hermes: Hi")
        #expect(a.group == nil, "folded by the build, not here")
        #expect(UpdateGroups.rank(sent!) == 4)
    }
}
