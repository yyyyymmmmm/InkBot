// A chat and its messages as text (spec 1x §4.4, §9.2): the transcript for ⋯ › Share (`transcriptText`,
// S:fe-convo-r1.ts:347-357), Copy's Markdown (`messageText`, S:ui-chat/run.ts:55-61), Share and Select Text's readable
// text (`readableText`, S:ui-chat/message-actions.ts:11-21), the hold menu's title (`messageMenuTitle`,
// S:ui-chat/message-menu.ts:40-44), and the whole-chat read (`getAllSessionMessages`, V:api/sessions.ts:653-700).

import Foundation

nonisolated enum ChatTranscript {
    // MARK: Replies

    // Hermes has no reply-to field. Preserve this attribution in model context, including edits and branches.
    static let ownReplyHeader = "> My earlier message:\n"
    static let ownSelectionHeader = "> Selected from my earlier message:\n"
    static let replyExcerptLimit = 160

    /// Match only the bounded, leading quotation produced by ChatMenus.replyQuote. Never search the body:
    /// pasted logs, code blocks and ordinary Markdown quotations are part of the person's message.
    private static func ownReplyExcerpt(_ text: String) -> Substring? {
        guard text.hasPrefix(ownReplyHeader) else { return nil }
        let quote = text.dropFirst(ownReplyHeader.count)
        var remaining = quote
        var room = replyExcerptLimit
        for _ in 0..<2 {
            guard room > 0, remaining.hasPrefix("> ") else { return nil }
            let line = remaining.dropFirst(2).prefix(room + 3).prefix { !$0.isNewline }
            guard let first = line.first, !first.isWhitespace, line.last?.isWhitespace == false else { return nil }
            room -= line.count
            // The composer may append "…" for a truncated line, or " …" for more lines.
            guard room >= 0 || (room == -1 && line.hasSuffix("…")) || (room == -2 && line.hasSuffix(" …")) else { return nil }
            remaining = remaining[line.endIndex...]
            if remaining.isEmpty || remaining.hasPrefix("\n\n") { return quote[..<line.endIndex] }
            guard remaining.first == "\n" else { return nil }
            remaining = remaining.dropFirst()
        }
        return nil
    }

    /// An explicit selection can contain paragraphs and code. Only recognize a leading,
    /// canonical Markdown block, never an embedded marker or unquoted pasted content.
    private static func selectionExcerpt(_ text: String) -> Substring? {
        guard text.hasPrefix(ownSelectionHeader) else { return nil }
        let body = text.dropFirst(ownSelectionHeader.count)
        let block = body[..<(body.range(of: "\n\n")?.lowerBound ?? body.endIndex)]
        guard block.hasPrefix("> "), block.last?.isWhitespace == false else { return nil }
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.last != ">", lines.allSatisfy({ $0 == ">" || ($0.hasPrefix("> ") && $0.count > 2) })
        else { return nil }
        return block
    }

    /// Display the standard Markdown quote, leaving stored messages and outgoing prompts untouched.
    static func visibleUserQuote(_ text: String) -> String {
        if selectionExcerpt(text) != nil { return String(text.dropFirst(ownSelectionHeader.count)) }
        guard ownReplyExcerpt(text) != nil else { return text }
        return String(text.dropFirst(ownReplyHeader.count))
    }

    /// Project only a memo's typed caption. Its transcript is dictated content, even if it mentions the marker.
    static func visibleUserMemo(_ text: String) -> VoiceMemo? {
        guard var memo = VoiceMemo.parse(text) else { return nil }
        memo.rest = visibleUserQuote(memo.rest)
        return memo
    }

    /// Reattach the attribution only if the original excerpt survived editing, never to replacement text.
    static func editedUserQuote(_ edited: String, original: String) -> String {
        guard let excerpt = ownReplyExcerpt(original) ?? selectionExcerpt(original),
              edited.hasPrefix(excerpt) else { return edited }
        let rest = edited.dropFirst(excerpt.count)
        guard rest.isEmpty || rest.hasPrefix("\n\n") else { return edited }
        return String(original[..<excerpt.startIndex]) + edited
    }

    // MARK: Transcript

    /// The message's text blocks as the web joins them (`joinTextParts`): consecutive text parts run together, a tool
    /// call ends a block, reasoning is skipped; blocks trimmed and joined by a blank line.
    static func blocks(_ message: ChatMessage) -> String {
        var blocks: [String] = []
        var current: String?
        for part in message.parts {
            switch part {
            case .text(let t): current = (current ?? "") + t
            case .reasoning: continue
            case .tool:
                if let c = current { blocks.append(c); current = nil }
            }
        }
        if let current { blocks.append(current) }
        return blocks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static let manyNewlines = try! NSRegularExpression(pattern: #"\n{3,}"#)

    /// The chat as plain text for Messages or Notes: the title, a blank line, then "You:" / "<Bot>:" on its own line
    /// over each message. System notices, slash output and tool rows are left out. `userLine` rewrites your message
    /// (a voice memo's transcript line) when it returns non-nil.
    static func text(title: String?, botName: String, messages: [ChatMessage], userLine: (@Sendable (String) -> String?)? = nil) -> String {
        var lines: [String] = []
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { lines += [title, ""] }
        let bot = botName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Export can start from a legacy offline tail, before the chat view resolves it.
        for message in TimelineNotes.resolve(messages) where message.role == .user || message.role == .assistant {
            var text = Rx.replace(manyNewlines, in: blocks(message), with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if message.role == .user { text = userLine?(text) ?? visibleUserQuote(text) }
            if message.role == .assistant { text = ReasoningTags.strip(text).trimmingCharacters(in: .whitespacesAndNewlines) }   // hidden thinking
            guard !text.isEmpty else { continue }
            lines += [message.role == .user ? "You:" : "\(bot.isEmpty ? "Hermes" : bot):", text, ""]
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    // MARK: Copy and readable text

    /// Raw Markdown for edits and replay. Display and copy apply the role-specific projection separately.
    static func messageText(_ message: ChatMessage) -> String {
        message.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined(separator: "\n")
    }

    private static let fence = try! NSRegularExpression(pattern: #"^\s*(```|~~~)"#)
    private static let listMarker = try! NSRegularExpression(pattern: #"^(\s*)[-*+]\s+(\[[ xX]\]\s+)?"#)
    private static let heading = try! NSRegularExpression(pattern: #"^\s*#{1,6}\s+"#)
    private static let quote = try! NSRegularExpression(pattern: #"^\s*>\s?"#)
    private static let image = try! NSRegularExpression(pattern: #"!\[([^\]]*)\]\([^)]*\)"#)
    private static let link = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)[^)]*\)"#)
    private static let strong = try! NSRegularExpression(pattern: #"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let starEm = try! NSRegularExpression(pattern: #"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#)
    private static let underscoreEm = try! NSRegularExpression(pattern: #"(?<![\w])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w])"#)
    private static let strike = try! NSRegularExpression(pattern: #"~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let inlineCode = try! NSRegularExpression(pattern: "`([^`\\n]+)`")

    /// A reply as it reads on screen, for Share and Select Text: no `**`, `_` or backtick markers, "•" bullets, a
    /// heading's words, a link's words then its address; code blocks keep their text, only the fences go.
    static func readableText(_ markdown: String) -> String { readableText(markdown, linkAddresses: true) }

    /// `linkAddresses: false`: a link reads as its words alone, as the bubble draws it (Find searches what is drawn).
    static func readableText(_ markdown: String, linkAddresses: Bool) -> String {
        var fenced = false
        var out: [String] = []
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // A table reads as its cells, a tab between them (it pastes into a spreadsheet as columns); the |---| row goes.
        let tables = SpeechText.tables(lines)
        for (index, raw) in lines.enumerated() {
            if Rx.matches(fence, raw) { fenced.toggle(); continue }
            if fenced { out.append(raw); continue }
            if tables.delimiters.contains(index) { continue }
            var line = tables.rows[index].map { $0.map { $0.replacingOccurrences(of: "\\|", with: "|") }.joined(separator: "\t") } ?? raw
            line = Rx.replace(listMarker, in: line, with: "$1• ")
            line = Rx.replace(heading, in: line, with: "")
            line = Rx.replace(quote, in: line, with: "")
            line = Rx.replace(image, in: line, with: "$1")
            line = Rx.replace(link, in: line) { _, groups in
                groups[1] == groups[2] || !linkAddresses ? groups[1] : "\(groups[1]) (\(groups[2]))"
            }
            line = Rx.replace(strong, in: line, with: "$2")
            line = Rx.replace(starEm, in: line, with: "$1")
            line = Rx.replace(underscoreEm, in: line, with: "$1")
            line = Rx.replace(strike, in: line, with: "$1")
            line = Rx.replace(inlineCode, in: line, with: "$1")
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    // MARK: Hold menu title

    /// "9:14 AM" today, "Yesterday 9:14 PM", "Sep 26, 9:14 PM" (the year added when it isn't this year) (`messageWhen`).
    static func when(_ date: Date?, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        guard let date else { return "" }
        let clock = DateFormatter()
        clock.locale = locale
        clock.calendar = calendar
        clock.timeZone = calendar.timeZone
        clock.setLocalizedDateFormatFromTemplate("jmm")
        let time = clock.string(from: date)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return time }
        if days == 1 { return String(localized: "Yesterday \(time)") }
        let day = DateFormatter()
        day.locale = locale
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.setLocalizedDateFormatFromTemplate(calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "MMMd" : "yMMMd")
        return "\(day.string(from: date)), \(time)"
    }

    /// "<sender> · <when>" (`messageMenuTitle`); the sender alone without a time.
    static func menuTitle(sender: String, date: Date?, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent,
                          locale: Locale = .autoupdatingCurrent) -> String {
        [sender, when(date, now: now, calendar: calendar, locale: locale)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Whole chat (spec 1x §3.9)

    static let pageLimit = 500
    /// The web stops when the JSON passes this many characters (`getAllSessionMessages`).
    static let characterCap = 32_000_000
    static var tooLong: String { String(localized: "This chat is too long to share from \(DeviceWord.subject).") }

    /// Every stored row, oldest first: `order=oldest&limit=500&offset=n` until a page is short, has no pagination, or
    /// is empty; an error past 32,000,000 characters. Folded like history (spec 03 §6).
    @concurrent
    static func fetchAll(client: any GatewayClient, storedSessionId: String, profile: String?) async throws -> [ChatMessage] {
        let rows = try await fetchAllRows(client: client, storedSessionId: storedSessionId, profile: profile)
        return InlineMediaStore.$accountId.withValue(client.account.id) { Hydration.fold(rows).messages }
    }

    /// Every stored row as the gateway sent it, oldest first (Export JSON writes them as they are).
    @concurrent
    static func fetchAllRows(client: any GatewayClient, storedSessionId: String, profile: String?) async throws -> [JSONValue] {
        var rows: [JSONValue] = []
        var offset = 0
        var characters = 0
        while true {
            try Task.checkCancellation()
            let request = HistoryRequest(storedSessionId: storedSessionId, profile: profile, limit: pageLimit, offset: offset, order: "oldest")
            let path = request.core().path
            // The web's query, offset 0 included (`getAllSessionMessages`).
            var query: [URLQueryItem] = []
            if let profile { query.append(URLQueryItem(name: "profile", value: profile)) }
            query += [URLQueryItem(name: "limit", value: String(pageLimit)), URLQueryItem(name: "offset", value: String(offset)),
                      URLQueryItem(name: "order", value: "oldest"), URLQueryItem(name: "include_compacted", value: "true")]
            let data = try await client.rest("GET", path, query: query, body: nil)
            characters += data.count
            if characters > characterCap { throw MenusError(tooLong) }
            let page = try HistoryAPI.decodePage(data, request: request)
            rows += page.rows
            if page.rows.isEmpty || page.pagination == nil || page.rows.count < pageLimit { break }
            offset += page.rows.count
        }
        return rows
    }

    /// `text(...)` off the main actor.
    @concurrent
    static func formatText(title: String?, botName: String, messages: [ChatMessage],
                           userLine: (@Sendable (String) -> String?)?) async -> String {
        text(title: title, botName: botName, messages: messages, userLine: userLine)
    }

    /// Every page (`fetchAll`), folded and formatted as the shared transcript, all off the main actor.
    @concurrent
    static func fetchAllText(client: any GatewayClient, storedSessionId: String, profile: String?, title: String?,
                             botName: String, userLine: (@Sendable (String) -> String?)?) async throws -> String {
        let messages = try await fetchAll(client: client, storedSessionId: storedSessionId, profile: profile)
        try Task.checkCancellation()
        return text(title: title, botName: botName, messages: messages, userLine: userLine)
    }
}
