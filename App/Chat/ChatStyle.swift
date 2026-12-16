import UIKit

/// Fonts and text metrics for one Dynamic Type size. Built once per content size category (on any thread) and handed
/// to the off-main layout code; UIFont and UIColor are thread-safe.
nonisolated struct ChatStyle: @unchecked Sendable {
    let category: UIContentSizeCategory
    let isAccessibilitySize: Bool
    /// [a11y] Bold Text: the transcript is drawn by the app, so its weights step up here (InkBotFont.drawn), but only
    /// when the system has not already handed out heavier fonts (`InkBotAccessibility.stepsDrawnWeights`): on a real
    /// phone with Bold Text on, `systemFont` and `preferredFont` are already heavier and a second step would double up.
    let bold: Bool

    /// The message text: your and the bot's bubbles and the Markdown inside replies, and the message box's words.
    /// [type-body] × `ThemeState.chatText` (1 now: the app around it is 15 pt too).
    let body: UIFont
    /// [type-body] The app's own body size around the chat (13 pt on the Mac's screen, the same as `body` on the
    /// iPhone and iPad), for cards and controls in the transcript that are sized from the body but aren't message
    /// text (the Tasks offer and Added cards, the delegate card, the Try Again capsule).
    let chromeBody: CGFloat
    let bodyBold: UIFont
    let bodyItalic: UIFont
    let bodyBoldItalic: UIFont
    /// Body line height (line-height 1.3).
    let bodyLineHeight: CGFloat
    /// "Stopped before <Bot> replied" (13 pt at the default size).
    let stoppedLine: UIFont
    let inlineCode: UIFont
    let code: UIFont
    let codeLineHeight: CGFloat
    let codeLabel: UIFont
    let table: UIFont
    let tableBold: UIFont
    let tableLineHeight: CGFloat
    let headings: [UIFont]          // h1, h2, h3 (h4–h6 reuse h3's size)
    let time: UIFont
    /// "Show More" under a clamped message: the time's size, semibold.
    let timeBold: UIFont
    let timeLineHeight: CGFloat
    let day: UIFont
    let tool: UIFont
    let toolMeta: UIFont
    let notice: UIFont
    let caption: UIFont
    let errorTitle: UIFont
    let errorBody: UIFont
    let paragraphGap: CGFloat
    let listIndent: CGFloat
    /// The tool row's glyph and chevron: 18 / 14 pt at the default size, growing with the row's text (spec 06 §10).
    let toolGlyph: CGFloat
    let toolChevron: CGFloat

    /// [type] The same face at another weight: the system font by weight (a system descriptor's name pins its weight),
    /// a skin's family by its weight trait; italic kept.
    static func weighted(_ f: UIFont, _ weight: UIFont.Weight) -> UIFont {
        let italic = f.fontDescriptor.symbolicTraits.contains(.traitItalic)
        var made: UIFont
        if f.familyName.hasPrefix(".") {   // a system face: monospaced in a mono skin, else SF
            let mono = f.fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
            made = InkBotFont.face(size: f.pointSize, weight: weight, family: mono ? Skin.monospacedFamily : nil)
        } else {
            made = UIFont(descriptor: UIFontDescriptor(fontAttributes: [
                .family: f.familyName, .traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue]]), size: f.pointSize)
        }
        if italic, let d = made.fontDescriptor.withSymbolicTraits(made.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            made = UIFont(descriptor: d, size: f.pointSize)
        }
        return made
    }

    static func make(category: UIContentSizeCategory, bold: Bool = InkBotAccessibility.stepsDrawnWeights) -> ChatStyle {
        ChatStyle(category: category, bold: bold)
    }

    private init(category: UIContentSizeCategory, bold: Bool) {
        self.category = category
        self.bold = bold
        let sansBold = bold
        // `w`: code (the system monospace in every look). `ws`: the look's own text.
        func w(_ weight: UIFont.Weight) -> UIFont.Weight { InkBotFont.drawn(weight, bold: bold) }
        func ws(_ weight: UIFont.Weight) -> UIFont.Weight { InkBotFont.drawn(weight, bold: sansBold) }
        isAccessibilitySize = category.isAccessibilityCategory
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        func font(_ style: UIFont.TextStyle) -> UIFont {
            let preferred = InkBotFont.preferred(style, compatibleWith: traits)
            guard sansBold else { return preferred }
            let heavy = style == .headline ? UIFont.Weight.bold : .semibold
            return InkBotFont.face(ofSize: preferred.pointSize, weight: heavy)
        }
        func capped(_ style: UIFont.TextStyle, _ cap: CGFloat, weight: UIFont.Weight = .regular, tabular: Bool = false) -> UIFont {
            let size = min(font(style).pointSize, cap)
            var f = InkBotFont.face(ofSize: size, weight: ws(weight))
            if tabular {
                let d = f.fontDescriptor.addingAttributes([.featureSettings: [[
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]]])
                f = UIFont(descriptor: d, size: f.pointSize)
            }
            return f
        }
        func withTraits(_ f: UIFont, _ t: UIFontDescriptor.SymbolicTraits) -> UIFont {
            guard let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(t)) else { return f }
            return UIFont(descriptor: d, size: f.pointSize)
        }
        // [type-body] The chat's one factor (`ThemeState.chatText`, 15 / 13 on the Mac, 1 elsewhere): the message
        // text and everything in the reply that keeps its relation to it (bold, italic, inline code, code blocks and
        // their label, tables, headings, line heights, paragraph gaps, list indents). Times, the day line, tool
        // rows, notices and error cards stay the app's size.
        let chat = CGFloat(ThemeState.chatText)
        func chatFont(_ f: UIFont, weight: UIFont.Weight = .regular) -> UIFont {
            guard chat != 1 else { return f }
            let size = MacTypeSteps.whole((f.pointSize * chat * 2).rounded() / 2)
            return f.withSize(size)
        }
        let uiBody = font(.body)
        chromeBody = uiBody.pointSize
        let nativeChat = !ThemeTable.desktopLook
        let body = chatFont(uiBody)
        self.body = body
        // [type] Emphasis is semibold everywhere so bold words stand out cleanly without harsh bloom in dark mode;
        // Bold Text (`sansBold`) keeps heavy.
        let emphasisWeight: UIFont.Weight = .semibold
        bodyBold = sansBold ? InkBotFont.face(ofSize: body.pointSize, weight: .heavy) : Self.weighted(body, emphasisWeight)
        bodyItalic = withTraits(body, .traitItalic)
        bodyBoldItalic = sansBold ? withTraits(bodyBold, .traitItalic) : Self.weighted(bodyItalic, emphasisWeight)
        // [mac] Grok Bot's 22 pt lines for 15 pt text: the Mac reads at arm's length, with room to spare.
        // [calm-chat] Slightly roomier 1.36× pitch on iOS/iPad so long structured briefings breathe cleanly.
        bodyLineHeight = (body.pointSize * (DeviceWord.isMac ? 1.45 : 1.36)).rounded(.up)
        inlineCode = InkBotFont.monoFace(ofSize: (body.pointSize * 0.9).rounded(), weight: w(.regular))
        let footnote = font(.footnote)
        let chatFootnote = chatFont(footnote)
        let codeSize = chatFootnote.pointSize
        code = InkBotFont.monoFace(ofSize: codeSize, weight: w(.regular))
        codeLineHeight = (codeSize * 1.5).rounded(.up)
        codeLabel = chatFont(capped(.caption1, 20, weight: .medium), weight: .medium)
        // [tables] Figures of one width (owner 2026-12-07, "it just needs to be better"): a column of numbers lines up
        // digit under digit.
        let cellSize = chatFootnote.pointSize
        let headSize = chatFootnote.pointSize
        table = InkBotFont.monoDigitFace(ofSize: cellSize, weight: ws(.regular))
        // [mac-polish-1209] Header cells semibold on the Mac too (medium barely stood out from the cells under them).
        tableBold = InkBotFont.monoDigitFace(ofSize: headSize, weight: ws(.semibold))
        tableLineHeight = (cellSize * 1.4).rounded(.up)
        // Native Look keeps clear semibold heading steps (1.25× / 1.125× / 1.0625×) over regular prose;
        // Desktop Look keeps its flatter semibold steps.
        let headingScales: [CGFloat] = nativeChat ? [1.25, 1.125, 1.0625] : [1.18, 1.08, 1.0]
        headings = headingScales.map { InkBotFont.face(ofSize: (body.pointSize * $0).rounded(), weight: ws(.semibold)) }
        let timestamp: UIFont.TextStyle = nativeChat && !DeviceWord.isMac ? .footnote : .caption2
        time = capped(timestamp, 20, tabular: true)
        timeBold = capped(timestamp, 20, weight: .semibold)
        timeLineHeight = (time.pointSize * 1.15).rounded(.up)
        day = capped(.caption1, 22, tabular: true)
        tool = font(.subheadline)
        toolGlyph = max(18, min(36, (tool.pointSize * 1.2).rounded()))
        toolChevron = max(14, min(26, (tool.pointSize * 0.93).rounded()))
        toolMeta = InkBotFont.monoDigitFace(ofSize: footnote.pointSize, weight: ws(.regular))
        notice = font(.footnote)
        stoppedLine = font(.footnote)
        caption = capped(.caption1, 22)
        errorTitle = font(.headline)
        errorBody = font(.subheadline)
        let proseGap: CGFloat = nativeChat && !DeviceWord.isMac ? InkBotSpacing.controlGap : 11.2
        paragraphGap = (proseGap * body.pointSize / 17).rounded()
        // [type] 1.25 em (21 pt at Large, 19 on the Mac): keeps list items compact while markers tuck neatly beside text.
        listIndent = (1.25 * body.pointSize).rounded()
    }

    /// Footnote-scaled copy for Markdown inside an extension slash command's output row (spec 1x §8.4): prose, bold,
    /// italic, inline code, headings and lists stay at the row's Footnote size instead of jumping to bubble body size.
    func forSlashMarkdown() -> ChatStyle {
        let base = notice
        let sansBold = bold
        func w(_ weight: UIFont.Weight) -> UIFont.Weight { InkBotFont.drawn(weight, bold: bold) }
        func withTraits(_ f: UIFont, _ t: UIFontDescriptor.SymbolicTraits) -> UIFont {
            guard let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(t)) else { return f }
            return UIFont(descriptor: d, size: f.pointSize)
        }
        let boldFont = sansBold ? InkBotFont.face(ofSize: base.pointSize, weight: .heavy) : withTraits(base, .traitBold)
        let italicFont = withTraits(base, .traitItalic)
        let boldItalicFont = withTraits(boldFont, .traitItalic)
        let lineHeight = (base.pointSize * (DeviceWord.isMac ? 1.4 : 1.35)).rounded(.up)
        let monoInline = InkBotFont.monoFace(ofSize: (base.pointSize * 0.92).rounded(), weight: w(.regular))
        let headingFonts = [1.15, 1.08, 1.0].map { InkBotFont.face(ofSize: (base.pointSize * $0).rounded(), weight: InkBotFont.drawn(.semibold, bold: sansBold)) }
        let gap = (7 * base.pointSize / 13).rounded()
        let indent = min((1.5 * base.pointSize).rounded(), (24 * base.pointSize / 13).rounded())
        return ChatStyle(category: category, isAccessibilitySize: isAccessibilitySize, bold: bold,
                         body: base, chromeBody: chromeBody, bodyBold: boldFont, bodyItalic: italicFont,
                         bodyBoldItalic: boldItalicFont, bodyLineHeight: lineHeight, stoppedLine: stoppedLine,
                         inlineCode: monoInline, code: code, codeLineHeight: codeLineHeight, codeLabel: codeLabel,
                         table: table, tableBold: tableBold, tableLineHeight: tableLineHeight, headings: headingFonts,
                         time: time, timeBold: timeBold, timeLineHeight: timeLineHeight, day: day, tool: tool,
                         toolMeta: toolMeta, notice: notice, caption: caption, errorTitle: errorTitle,
                         errorBody: errorBody, paragraphGap: gap, listIndent: indent, toolGlyph: toolGlyph,
                         toolChevron: toolChevron)
    }

    private init(category: UIContentSizeCategory, isAccessibilitySize: Bool, bold: Bool, body: UIFont, chromeBody: CGFloat,
                 bodyBold: UIFont, bodyItalic: UIFont, bodyBoldItalic: UIFont, bodyLineHeight: CGFloat, stoppedLine: UIFont,
                 inlineCode: UIFont, code: UIFont, codeLineHeight: CGFloat, codeLabel: UIFont, table: UIFont,
                 tableBold: UIFont, tableLineHeight: CGFloat, headings: [UIFont], time: UIFont, timeBold: UIFont,
                 timeLineHeight: CGFloat, day: UIFont, tool: UIFont, toolMeta: UIFont, notice: UIFont, caption: UIFont,
                 errorTitle: UIFont, errorBody: UIFont, paragraphGap: CGFloat, listIndent: CGFloat, toolGlyph: CGFloat,
                 toolChevron: CGFloat) {
        self.category = category; self.isAccessibilitySize = isAccessibilitySize; self.bold = bold
        self.body = body; self.chromeBody = chromeBody; self.bodyBold = bodyBold; self.bodyItalic = bodyItalic
        self.bodyBoldItalic = bodyBoldItalic; self.bodyLineHeight = bodyLineHeight; self.stoppedLine = stoppedLine
        self.inlineCode = inlineCode; self.code = code; self.codeLineHeight = codeLineHeight; self.codeLabel = codeLabel
        self.table = table; self.tableBold = tableBold; self.tableLineHeight = tableLineHeight; self.headings = headings
        self.time = time; self.timeBold = timeBold; self.timeLineHeight = timeLineHeight; self.day = day
        self.tool = tool; self.toolMeta = toolMeta; self.notice = notice; self.caption = caption
        self.errorTitle = errorTitle; self.errorBody = errorBody; self.paragraphGap = paragraphGap
        self.listIndent = listIndent; self.toolGlyph = toolGlyph; self.toolChevron = toolChevron
    }
}

/// Process-wide cache of styles per Dynamic Type size (thread-safe).
nonisolated final class ChatStyleCache: @unchecked Sendable {
    static let shared = ChatStyleCache()
    private let lock = NSLock()
    private var styles: [String: ChatStyle] = [:]

    func style(for category: UIContentSizeCategory) -> ChatStyle {
        lock.lock(); defer { lock.unlock() }
        // [desktoplook] One style per size and theme layout (the look, UI Scale, the typeface drawn: `layoutSignature`
        // hashes `effectiveSansFamily`).
        // [a11y] Bold Text is part of the key: bold text is wider, so it is a different style. The system's own
        // bolding changes every font too, so it is part of the key as well.
        let bold = InkBotAccessibility.stepsDrawnWeights
        let key = category.rawValue + ThemeTable.layoutTag + (bold ? "|bold" : "") + (InkBotAccessibility.systemBoldsFonts ? "|system-bold" : "")
        if let s = styles[key] { return s }
        let s = ChatStyle.make(category: category, bold: bold)
        styles[key] = s
        return s
    }
}
