import Foundation

// [narration] A long turn narrates its work: "Checking their trees.", "Gates are running; waiting on both.", "Unit suite
// still going. Checking back shortly." Each note was a bubble of its own (a tester, 2026-11-14: one long bubble of them
// read badly), so a ship turn drew eight bubbles for one answer (owner, 2026-11-18: "sessions on InkBot are including a
// lot of internal chatter"). While the turn works they still show as it writes them, so you can follow along; once it
// has settled they join its line ("Worked for 4m · 14 steps"), which opens on them with the steps, and only its last
// words stay a bubble (owner's pick, 2026-11-18: "Live while working, then fold into the Worked line when done").
//
// A note folds only when the reply went back to a step drawn on its line after it and then wrote again: the last words
// are the answer, however many steps ran before them. A note before a message to another bot, a picture, a draft, a
// product card or a question stays: what follows it is a row of its own, not the line. Words that carry a picture or
// a file, and long ones (a findings summary written midway), keep their bubble: they are something to read, not a note
// on progress. One Line keeps all public text in chat; the index below only feeds its detail sheet.

nonisolated enum ProgressNotes {
    /// Longer than this is a message, not a note (the same bar as `UpdateGroups.answerLength`).
    static let longest = 600

    /// Steps drawn as rows of their own in every style, never on the reply's line.
    private static let ownRows: Set<String> = [BotDMs.tool, "image_generate", DraftCards.tool, "clarify", AskCards.tool, ProactiveDeckCards.tool]   // [asks] [proactive-deck]

    /// Extract public updates for the menu. This is not a transcript visibility filter.
    private static func historyNotes(_ m: ChatMessage, at index: Int, input: ChatRowBuilder.Input) -> Set<Int> {
        guard input.room == nil, m.sender == nil, m.job == nil, !m.silentNote,
              !m.interrupted, m.error == nil, m.pluginCard == nil else { return [] }
        let messages = input.messages
        let marked = input.activity.transcriptMeta[m.id]?.publicUpdates ?? [:]
        guard !marked.isEmpty || input.activity.interimPending || m.parts.contains(where: {
            if case .text = $0 { return false }; return true
        }) else { return [] }
        let latest = ActivityRows.latestReplyIndex(messages)
        if index == latest, ActivityRows.waitingForInput(input) { return [] }
        let live = m.isStreaming || ((input.isRunning || input.externalWorking) && m.id != input.activity.turnAnchor
            && (index == latest || !messages.dropFirst(index + 1).contains {
                $0.role == .user || $0.job != nil || $0.id == input.activity.turnAnchor
            }))
        var result: Set<Int> = []
        var candidate: Set<Int> = []
        var explicit: Set<Int> = []
        var afterStep = false
        var answer = false
        var work = false
        for (i, part) in m.parts.enumerated() {
            switch part {
            case .text(let text):
                guard !ReasoningTags.isBlank(text), !Hydration.isStopRecord(text) else { continue }
                let markedUpdate = marked[i] == text || (live && index == latest && input.activity.interimPending && i == m.parts.count - 1)
                if !markedUpdate {
                    if work { answer = true }
                    if afterStep { result.formUnion(candidate); candidate.removeAll(); afterStep = false }
                    result.formUnion(explicit)
                    explicit.removeAll()
                }
                guard (markedUpdate || (i + 1 < m.parts.count && isNote(text))), !MediaTags.hasMediaTag(text), !text.contains("]("),
                      !MediaTags.hasBareImagePath(text), MessageAlertCards.extractPlainTextBatch(text) == nil else { continue }
                if markedUpdate { explicit.insert(i) } else { candidate.insert(i) }
            case .tool(let call):
                // Silent plan bookkeeping isn't evidence that the preceding text was narration.
                if ChatRunSummary.isSilent(call.name) { continue }
                if ownRows.contains(call.name) || ShoppingCards.tools.contains(call.name) || TravelCards.tools.contains(call.name)
                    || MessageAlertCards.tools.contains(call.name) {
                    candidate.removeAll()
                    afterStep = false
                    continue
                }
                work = true
                answer = false
                afterStep = true
            case .reasoning:
                work = true
            }
        }
        guard work || !explicit.isEmpty else { return result }
        // History can split a single reply at a tool result. Never consume another
        // request, a hidden continuation or another speaker's answer as our own.
        if !answer, m.id != input.activity.turnAnchor {
            for other in messages.dropFirst(index + 1) {
                if other.role == .system && other.job == nil { continue }
                guard other.role == .assistant, other.sender == nil, other.job == nil,
                      !other.interrupted, other.error == nil, !other.silentNote else { break }
                answer = other.parts.contains {
                    guard case .text(let text) = $0 else { return false }
                    return !ReasoningTags.isBlank(text) && !Hydration.isStopRecord(text)
                }
                if answer || other.id == input.activity.turnAnchor { break }
            }
        }
        if live || answer {
            if afterStep { result.formUnion(candidate) }
            result.formUnion(explicit)
        }
        return result
    }

    /// The indexes of `m`'s text parts (at `index` in the chat) that fold into its line; empty while its turn works.
    static func folded(_ m: ChatMessage, at index: Int, input: ChatRowBuilder.Input) -> Set<Int> {
        if input.activity.style == .line { return historyNotes(m, at: index, input: input) }
        guard !m.isStreaming, m.error == nil, m.sender == nil,
              !working(at: index, input: input) else { return [] }
        var out: Set<Int> = []
        var pending: [Int] = []      // notes waiting for a step after them
        var stepped: [Int] = []      // notes with a step after them, waiting for words after that
        for (i, part) in m.parts.enumerated() {
            switch part {
            case .text(let t):
                if ReasoningTags.isBlank(t) { continue }
                // Words after a step: every note before that step is a progress note.
                out.formUnion(stepped)
                stepped = []
                // Words with no step between them draw as one bubble: they fold together or not at all.
                if isNote(t) { pending.append(i) } else { pending = [] }
            case .tool(let call):
                if ChatRunSummary.isSilent(call.name) && call.state != .failed { continue }
                if ownRows.contains(call.name) || ShoppingCards.tools.contains(call.name) || TravelCards.tools.contains(call.name)
                    || MessageAlertCards.tools.contains(call.name) {
                    // A row of its own follows the words: they stay with it.
                    pending = []
                    stepped = []
                    continue
                }
                stepped += pending
                pending = []
            case .reasoning:
                continue
            }
        }
        return out
    }

    /// The turn at `index` is still going: the chat runs and nothing you wrote comes after it (its helpers and
    /// background tasks can still be at work after the reply itself has ended).
    private static func working(at index: Int, input: ChatRowBuilder.Input) -> Bool {
        let external = input.externalWorking && index == input.messages.count - 1   // [external-turn]
        guard input.isRunning || external else { return false }
        guard index + 1 < input.messages.count else { return true }
        return !input.messages[(index + 1)...].contains { $0.role == .user && $0.sender == nil && $0.job == nil }
    }

    /// Words that read as a note on progress: short, and no picture or file in them.
    static func isNote(_ text: String) -> Bool {
        let t = ChatText.trimmed(text)
        guard !t.isEmpty, t.count <= longest else { return false }
        if t.contains("MEDIA:") || t.contains("![") { return false }
        return true
    }
}
