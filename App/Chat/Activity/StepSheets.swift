import UIKit

// The step sheet, made complete (docs/spec/1x-activity.md §12): "Terminal" or the step's title, a subtitle, a coloured
// diff, sections paged 20,000 characters at a time, server-side output paged through the performance plugin, Copy; and
// Turn History, whose rows push the step inside the same sheet. Both are system
// sheets in `ChatSheet.wrap` (spec 06 §8.8).

/// Reads a tool row's full output through the performance plugin (spec 03 §2.4). Off the main actor: Copy's whole
/// output can be up to 8 MiB of JSON to parse.
nonisolated struct StepOutputSource: Sendable {
    var client: any GatewayClient
    var routeName: String
    var ref: JSONValue

    private var base: String? {
        guard let sid = ref["session_id"]?.string, let row = ref["row_id"]?.int else { return nil }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let s = sid.addingPercentEncoding(withAllowedCharacters: allowed) ?? sid
        return AppPagesPath.pluginMessageContent(route: routeName, encodedSession: s, row: row)
    }

    private var profileQuery: [URLQueryItem] {
        ref["profile"]?.string.map { [URLQueryItem(name: "profile", value: $0)] } ?? []
    }

    enum Failure: Error, Equatable {
        /// The row or its session is gone (a 404 the plugin answered).
        case gone
        /// No plugin route (FastAPI's own `{"detail":"Not Found"}`) or no compatible adapter (503).
        case unavailable
        case failed
        case tooLarge
        /// The plugin refused this output with its own words (422, e.g. binary control data).
        case refused(String)
    }

    struct Page: Sendable { var text: String; var offset: Int; var total: Int?; var nextOffset: Int? }

    /// The plugin's answer for a failed read (`plugin_api.py`: 404 "Tool content not found", 413, 422, 503).
    static func failure(_ error: HTTPError) -> Failure {
        let detail = error.body.flatMap { ChatJSON.parse(string: $0) }?["detail"]
        switch error.status {
        case 503: return .unavailable
        case 404: return detail?.string == "Not Found" ? .unavailable : .gone
        case 413: return .tooLarge
        case 422:
            let words = detail?["message"]?.string ?? detail?.string
            return words.map { .refused($0) } ?? .failed
        default: return .failed
        }
    }

    @concurrent func page(offset: Int) async throws -> Page {
        guard let base else { throw Failure.unavailable }
        do {
            let data = try await client.rest("GET", base + "/preview", query: profileQuery + [
                URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "max_chars", value: "20000"),
            ], body: nil)
            let json = try JSONValue.parse(data)
            guard json["schema"]?.string == "tool.preview.v1", let content = json["content"]?.string else { throw Failure.failed }
            return Page(text: content, offset: json["offset"]?.int ?? offset, total: json["total_chars"]?.int,
                        nextOffset: json["next_offset"]?.int)
        } catch let error as HTTPError {
            throw Self.failure(error)
        }
    }

    /// The whole output for Copy (≤ 8 MiB; 413 → too large). Rows stored as JSON come back decoded (an object or a
    /// list, `parseToolContent`): those are copied as pretty JSON.
    @concurrent func full() async throws -> String {
        guard let base else { throw Failure.unavailable }
        do {
            let data = try await client.rest("GET", base, query: profileQuery, body: nil)
            guard case .object(let row) = try JSONValue.parse(data), let content = row["content"] else { throw Failure.failed }
            switch content {
            case .string(let text): return text
            case .null: return ""
            default: return ChatJSON.stringifyPretty(content)
            }
        } catch let error as HTTPError {
            throw Self.failure(error)
        }
    }
}

// MARK: - Step detail

final class StepDetailViewController: UIViewController {
    private var call: ToolCall
    var callProvider: (() -> ToolCall?)?
    private var detail: ToolDetail?
    private let source: StepOutputSource?
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let progressLabel = ShelfText.label(InkBotFont.preferred(.subheadline), color: InkBotPalette.glassInk2)
    private var serverBlock: PagedTextBlock?
    private var serverPages: [Int] = [0]        // offsets of the pages seen (Previous goes back)
    private var serverPageIndex = 0
    private var serverNext: Int?
    private var serverTotal: Int?
    private var serverText: String?
    private var requestedOffset: Int?

    /// `detail` updates in place when the fresh detail arrives (a cached head first, §12 item 7).
    var detailProvider: (() -> ToolDetail?)?
    /// [screen] What a computer_use / browser step's screenshot loads with (docs/spec/3x-screen.md §5.3).
    var screenshotContext: StepScreenshotBlock.Context?
    private var screenshotExpired = false

    init(call: ToolCall, detail: ToolDetail?, source: StepOutputSource?) {
        self.call = call
        self.detail = detail
        self.source = source
        super.init(nibName: nil, bundle: nil)
        title = Self.title(call)
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func isTerminal(_ call: ToolCall) -> Bool { call.name == "terminal" || call.name == "execute_code" }

    /// `tool_describe`: the tools the bot read about, one per line in words ("google docs drive createFolder"), in
    /// the Input's place; its JSON said nothing a person reads (tester 2026-11-07). Nil for any other call.
    static func describedTools(_ call: ToolCall, args: [String: JSONValue]) -> String? {
        guard call.name.trimmingCharacters(in: .whitespaces) == "tool_describe" else { return nil }
        let raw = args["names"] ?? args["name"] ?? args["tool"] ?? args["tools"] ?? args["tool_name"]
        let names = (raw?.array?.compactMap(\.string) ?? raw?.string.map { [$0] } ?? [])
            .map(ToolWords.toolWords).filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.joined(separator: "\n")
    }

    /// "Terminal" for a command; else the step's own title ("Edited app.ts", "Ran 1 command").
    static func title(_ call: ToolCall) -> String {
        isTerminal(call) ? String(localized: "Terminal") : ChatRunSummary.summarize([call], live: call.state == .running)
    }

    static func duration(_ call: ToolCall) -> String? {
        guard let seconds = call.durationSeconds, seconds.isFinite, seconds >= 0 else { return nil }
        return ToolCards.formatDurationSeconds(seconds)
    }

    static func meta(_ call: ToolCall, detail: ToolDetail?) -> String? {
        if isTerminal(call), let code = detail?.exitCode, code != 0 { return String(localized: "Exit \(code)") }
        if call.state == .failed { return String(localized: "Failed") }
        return nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.sheetPage
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = dp(8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        // [mac] The sheet's safe area holds the Mac's sheet edges (`MacSheetEdges`): the cards sat 12 px from the sides
        // while Done sat 20 px in. The iPhone and iPad keep the scroll view's frame.
        #if targetEnvironment(macCatalyst)
        let sides: UILayoutGuide = view.safeAreaLayoutGuide
        #else
        let sides: UILayoutGuide = scroll.frameLayoutGuide
        #endif
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: dp(8)),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -dp(24)),
            stack.leadingAnchor.constraint(equalTo: sides.leadingAnchor, constant: dp(16)),
            stack.trailingAnchor.constraint(equalTo: sides.trailingAnchor, constant: -dp(16)),
        ])
        build()
    }

    /// The fresh detail arrived: redraw in place.
    func refresh() {
        let nextCall = callProvider?() ?? call
        let fresh = detailProvider?() ?? detail
        guard nextCall != call || fresh != detail else { return }
        // Progress can arrive many times per second. Preserve the scroll position and any selected output.
        if call.state == .running, fresh == detail {
            var updated = call
            updated.progress = nextCall.progress
            if updated == nextCall {
                call = nextCall
                if isViewLoaded { updateProgress() }
                return
            }
        }
        call = nextCall
        detail = fresh
        title = Self.title(call)
        if isViewLoaded { build() }
    }

    private func updateProgress() {
        let progress = call.progress
        let text = [progress?.percent.map { "\($0)%" }, progress?.message].compactMap { $0 }.joined(separator: " · ")
        progressLabel.text = text
        progressLabel.isHidden = text.isEmpty
    }

    private func build() {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        // The bar holds the title ("Terminal" or the step's own words); a command's step names itself under it.
        let args = ChatRunSummary.args(call)
        let stepTitle = ChatRunSummary.summarize([call], live: call.state == .running)
        if Self.isTerminal(call) {
            let heading = ShelfText.label(InkBotFont.preferred(.headline))
            heading.accessibilityTraits.insert(.header)
            heading.text = stepTitle
            stack.addArrangedSubview(heading)
        }
        // Subtitle: a file edit's full path when it differs from the title, then the meta.
        var subtitle: [String] = []
        if ChatRunSummary.isFileEdit(call.name) {
            let path = ChatRunSummary.firstString(args, ["path", "file", "filepath"])
            if !path.isEmpty, path != stepTitle { subtitle.append(path) }
        }
        if let meta = Self.meta(call, detail: detail) { subtitle.append(meta) }
        else if call.state == .running { subtitle.append(String(localized: "Running")) }
        if let duration = Self.duration(call) { subtitle.append(duration) }
        if !subtitle.isEmpty {
            let color = call.state == .failed ? ChatPalette.red : call.state == .running ? ChatPalette.tintText : InkBotPalette.glassInk2
            let sub = ShelfText.label(InkBotFont.preferred(.footnote), color: color)
            sub.text = subtitle.joined(separator: " · ")
            sub.accessibilityIdentifier = "step.subtitle"
            stack.addArrangedSubview(sub)
        }
        if call.state == .running {
            progressLabel.accessibilityIdentifier = "step.progress"
            updateProgress()
            stack.addArrangedSubview(progressLabel)
        } else if DeviceWord.isMac, let note = call.note, note != call.summary {
            addSection(String(localized: "Details"), NotificationText.redact(note), mono: false)
        }
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(dp(16), after: last) }
        // [screen] The step's screenshot, or the note that the gateway no longer has it.
        if let shot = detail?.screenshot, let screenshotContext {
            let block = StepScreenshotBlock(shot: shot, toolCallId: call.id, context: screenshotContext,
                                            expired: screenshotExpired) { [weak self] in
                guard let self, !screenshotExpired else { return }
                screenshotExpired = true
                build()
            }
            stack.addArrangedSubview(block)
            stack.setCustomSpacing(dp(20), after: block)
        }
        let gone = screenshotExpired || detail?.screenshot?.expired == true      // [screen] the Output starts with the note

        // The diff first (a file edit, ≤ 20,000 characters).
        let diff = detail?.inlineDiff.map(StepRules.stripChrome) ?? ""
        let isEdit = ChatRunSummary.isFileEdit(call.name)
        if !diff.isEmpty, diff.count <= StepRules.pageSize {
            addLabel(String(localized: "Changes"))
            stack.addArrangedSubview(DiffPanel(lines: StepRules.diffLines(diff)))
            stack.setCustomSpacing(dp(20), after: stack.arrangedSubviews.last!)
        } else if !diff.isEmpty {
            addSection(String(localized: "Changes"), diff)
        }
        // Command or Input.
        if Self.isTerminal(call) {
            addSection(String(localized: "Command"), detail?.command ?? ChatRunSummary.firstString(args, ["command", "code"]))
        } else if let tools = Self.describedTools(call, args: args) {
            addSection(String(localized: "Tools"), tools)
        } else if !isEdit {
            addSection(String(localized: "Input"), detail?.input ?? call.argsText)
        }
        // Output: the server's pages, else the detail's sections.
        if detail?.payloadRef != nil, source != nil {
            addLabel(call.state == .failed ? String(localized: "Error") : String(localized: "Output"))
            // Keep the current page, loading indicator and retry target through live metadata refreshes.
            let block = serverBlock ?? PagedTextBlock(text: String(localized: "Loading output…"), mono: false)
            if serverBlock == nil {
                block.onPrevious = { [weak self] in self?.serverPrevious() }
                block.onNext = { [weak self] in self?.serverNextPage() }
                block.onRetry = { [weak self] in
                    guard let self, let offset = self.requestedOffset else { return }
                    self.loadServerPage(offset: offset)
                }
                serverBlock = block
                updateServerPager()
                loadServerPage(offset: 0)
            }
            stack.addArrangedSubview(block)
            stack.setCustomSpacing(dp(20), after: block)
        } else if let detail {
            if detail.stdout != nil || detail.stderr != nil {
                addSection(String(localized: "Output"), detail.stdout)
                addSection(String(localized: "Error Output"), detail.stderr)
                if call.state == .failed, detail.errorText != detail.stderr, detail.errorText != detail.stdout {
                    addSection(String(localized: "Error"), detail.errorText)
                }
            } else if call.state == .failed || !(isEdit && !diff.isEmpty) {
                let text = detail.errorText ?? detail.detail ?? call.summary
                addSection(call.state == .failed ? String(localized: "Error") : String(localized: "Output"), gone ? ToolScreenshots.expiredOutput(text) : text)   // [screen]
            }
            if Self.isTerminal(call), let code = detail.exitCode, code != 0 { addSection(String(localized: "Exit Code"), String(code), mono: false) }
        } else {
            addSection(call.state == .failed ? String(localized: "Error") : String(localized: "Output"), call.summary)
        }
        if call.state != .running, !stack.arrangedSubviews.contains(where: { $0 is PagedTextBlock || $0 is DiffPanel }) {
            addSection(String(localized: "Details"), String(localized: "No details for this step."), mono: false)
        }
        if detail?.isCacheCopy == true {
            let note = ShelfText.label(InkBotFont.preferred(.footnote), color: ChatPalette.label2)
            note.text = String(localized: "Showing the start. The rest loads when the chat finishes opening.")
            stack.addArrangedSubview(note)
        }
        guard stack.arrangedSubviews.contains(where: { $0 is PagedTextBlock || $0 is DiffPanel }) else { return }
        // Copy.
        var config = UIButton.Configuration.inkBotSheetAction()   // [glass-design] solid like the cards, not glass on the glass
        config.title = String(localized: "Copy")
        config.image = UIImage(systemName: "doc.on.doc")
        config.imagePadding = 6
        // [macpass 2026-11-14] The Mac's push button sets no symbol size, so the glyph drew twice the word's height.
        if DeviceWord.isMac {
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: InkBotFont.preferred(.body), scale: .small)
        }
        let copy = UIButton(configuration: config, primaryAction: UIAction { [weak self] action in self?.copyAll(action.sender as? UIButton) }).inkBotPad()
        copy.accessibilityIdentifier = "sheet.copy"
        let row = UIStackView(arrangedSubviews: [copy, UIView()])
        stack.addArrangedSubview(row)
    }

    private func addLabel(_ text: String) {
        let label = ShelfText.label(InkBotFont.style(.footnote, weight: .medium), color: InkBotPalette.glassInk2)
        label.text = text
        label.accessibilityTraits.insert(.header)
        stack.addArrangedSubview(label)
        stack.setCustomSpacing(dp(6), after: label)
    }

    private func addSection(_ name: String, _ value: String?, mono: Bool = true) {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let bare = value.filter { !$0.isWhitespace }
        if bare == "{}" || bare == "[]" { return }
        addLabel(name)
        let block = PagedTextBlock(text: value, mono: mono)
        stack.addArrangedSubview(block)
        stack.setCustomSpacing(dp(20), after: block)
    }

    // MARK: Server output

    private func loadServerPage(offset: Int) {
        guard let source else { return }
        requestedOffset = offset
        serverBlock?.setBusy(true)
        Task { [weak self] in
            do {
                let page = try await source.page(offset: offset)
                guard let self else { return }
                self.requestedOffset = nil
                self.serverText = page.text
                self.serverNext = page.nextOffset
                self.serverTotal = page.total
                if let i = self.serverPages.firstIndex(of: offset) { self.serverPageIndex = i } else {
                    self.serverPages.append(offset)
                    self.serverPageIndex = self.serverPages.count - 1
                }
                self.serverBlock?.setText(page.text, mono: true)
                self.updateServerPager()
            } catch let failure as StepOutputSource.Failure {
                guard let self else { return }
                self.serverBlock?.setBusy(false)
                switch failure {
                case .gone: self.serverBlock?.setText(String(localized: "This output is no longer available."), mono: false)
                case .unavailable: self.serverBlock?.setText(String(localized: "This version of Hermes can’t page the output. Copy gets all of it."), mono: false)
                case .refused(let words): self.serverBlock?.setText(words, mono: false)
                default: self.showPageRetry()
                }
            } catch {
                self?.showPageRetry()
            }
        }
    }

    private func showPageRetry() {
        serverBlock?.showRetry(String(localized: "Couldn’t load this page. \(DeviceWord.Tap) to retry."), keepPage: serverText != nil)
    }

    private func updateServerPager() {
        guard let total = serverTotal, total > StepRules.pageSize else { serverBlock?.setPager(nil); return }
        let pages = Int((Double(total) / Double(StepRules.pageSize)).rounded(.up))
        let current = min(pages, (serverPages[serverPageIndex] / StepRules.pageSize) + 1)
        serverBlock?.setPager((current: current, count: pages, previous: serverPageIndex > 0, next: serverNext != nil))
    }

    private func serverPrevious() {
        guard serverPageIndex > 0 else { return }
        loadServerPage(offset: serverPages[serverPageIndex - 1])
    }

    private func serverNextPage() {
        guard let next = serverNext else { return }
        loadServerPage(offset: next)
    }

    // MARK: Copy

    private func copyAll(_ button: UIButton?) {
        var parts: [String] = []
        if let diff = detail?.inlineDiff.map(StepRules.stripChrome), !diff.isEmpty { parts.append(diff) }
        for case let block as PagedTextBlock in stack.arrangedSubviews where block !== serverBlock { parts.append(block.fullText) }
        if let duration = Self.duration(call) { parts.append(duration) }
        func finish(_ extra: String?, note: String?) {
            var all = parts
            if let extra { all.append(extra) }
            UIPasteboard.general.string = all.joined(separator: "\n\n")
            Haptics.play(.success)
            InkBotToast.copied(note ?? String(localized: "Copied"), over: button ?? view)   // [toast] the one "Copied" (with what it held back)
        }
        guard detail?.payloadRef != nil, let source else { finish(nil, note: nil); return }
        Task {
            do {
                finish(try await source.full(), note: nil)
            } catch StepOutputSource.Failure.tooLarge {
                finish(serverText, note: String(localized: "Output too large to copy in full"))
            } catch {
                // The complete output wouldn't come: say that only the shown page went to the pasteboard.
                finish(serverText, note: String(localized: "Copied what is shown"))
            }
        }
    }
}

/// A labelled monospace block that pages text over 20,000 characters (Previous · N of M · Next, 44 pt buttons).
final class PagedTextBlock: UIView {
    private let body = UITextView()
    private let pager = UIStackView()
    private let previousButton = UIButton(type: .system).inkBotPad()
    private let nextButton = UIButton(type: .system).inkBotPad()
    private let position = UILabel()
    private let retry = UIButton(type: .system).inkBotPad()
    private(set) var fullText: String
    private var page = 0
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onRetry: (() -> Void)?
    private var external = false

    init(text: String, mono: Bool) {
        fullText = text
        super.init(frame: .zero)
        backgroundColor = InkBotPalette.sheetCard   // [glass] frosted on a glass sheet, solid off it
        layer.cornerRadius = InkBotShape.radius(14, .card)
        layer.cornerCurve = .continuous
        inkBotGlassEdge()   // [glass-design] its thin edge on the glass
        body.isEditable = false
        body.isScrollEnabled = false
        body.backgroundColor = .clear
        body.textContainerInset = UIEdgeInsets(top: dp(12), left: dp(12), bottom: dp(12), right: dp(12))
        body.textContainer.lineFragmentPadding = 0
        body.adjustsFontForContentSizeCategory = true
        body.textColor = ChatPalette.label
        previousButton.setTitle(String(localized: "Previous"), for: .normal)
        nextButton.setTitle(String(localized: "Next"), for: .normal)
        for button in [previousButton, nextButton] {
            button.titleLabel?.font = InkBotFont.preferred(.subheadline)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.titleLabel?.numberOfLines = 0
        }
        position.adjustsFontForContentSizeCategory = true
        position.font = InkBotFont.preferred(.footnote)
        position.textColor = ChatPalette.label2
        position.textAlignment = .center
        previousButton.addAction(UIAction { [weak self] _ in self?.go(-1) }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in self?.go(1) }, for: .touchUpInside)
        for b in [previousButton, nextButton] {
            let minimum = b.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44))
            minimum.priority = .defaultHigh
            minimum.isActive = true
        }
        pager.addArrangedSubview(previousButton)
        pager.addArrangedSubview(position)
        pager.addArrangedSubview(nextButton)
        pager.distribution = .equalSpacing
        pager.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (block: PagedTextBlock, _) in
            block.pager.axis = block.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        }
        pager.isLayoutMarginsRelativeArrangement = true
        pager.layoutMargins = UIEdgeInsets(top: 0, left: dp(12), bottom: dp(4), right: dp(12))
        retry.isHidden = true
        retry.titleLabel?.numberOfLines = 0
        retry.titleLabel?.textAlignment = .center
        let retryHeight = retry.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44))
        retryHeight.priority = .defaultHigh
        retryHeight.isActive = true
        retry.addAction(UIAction { [weak self] _ in self?.onRetry?() }, for: .touchUpInside)
        let column = UIStackView(arrangedSubviews: [body, retry, pager])
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        setText(text, mono: mono)
        external = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setText(_ text: String, mono: Bool) {
        fullText = text
        body.isHidden = false
        retry.isHidden = true
        body.font = mono ? UIFontMetrics(forTextStyle: .footnote).scaledFont(for: InkBotFont.mono(ofSize: 13, weight: .regular))
            : InkBotFont.preferred(.footnote)
        page = 0
        render()
    }

    func setBusy(_ busy: Bool) {
        body.alpha = busy ? 0.65 : 1
        pager.isUserInteractionEnabled = !busy
        retry.isEnabled = !busy
    }

    func showRetry(_ text: String, keepPage: Bool) {
        setBusy(false)
        body.isHidden = !keepPage
        retry.setTitle(text, for: .normal)
        retry.isHidden = false
    }

    /// Server-driven paging (the block shows one page the server gave).
    func setPager(_ state: (current: Int, count: Int, previous: Bool, next: Bool)?) {
        external = true
        setBusy(false)
        guard let state else { pager.isHidden = true; return }
        pager.isHidden = false
        position.text = String(localized: "\(state.current) of \(state.count)")
        previousButton.isEnabled = state.previous
        nextButton.isEnabled = state.next
    }

    private func render() {
        let pages = StepRules.pages(fullText)
        body.text = pages > 1 ? StepRules.page(fullText, page) : fullText
        pager.isHidden = pages <= 1
        position.text = String(localized: "\(page + 1) of \(pages)")
        previousButton.isEnabled = page > 0
        nextButton.isEnabled = page < pages - 1
    }

    private func go(_ delta: Int) {
        if external { delta < 0 ? onPrevious?() : onNext?(); return }
        page = max(0, min(StepRules.pages(fullText) - 1, page + delta))
        render()
    }
}

/// The coloured diff (§12 item 3): added lines on green 12 %, removed on red 12 %, monospace footnote, radius 14 on
/// the elevated cell colour. Owner 2026-11-11 ("I don't want to scroll left and right to read it"): a long line wraps
/// inside the panel, and its later rows hang a step in from where the line's own code starts, so the indentation
/// still reads down the page.
final class DiffPanel: UIView {
    private let column = UIStackView()

    init(lines: [StepRules.DiffLine]) {
        super.init(frame: .zero)
        backgroundColor = InkBotPalette.sheetCard   // [glass] frosted on a glass sheet, solid off it
        layer.cornerRadius = InkBotShape.radius(14, .card)
        layer.cornerCurve = .continuous
        inkBotGlassEdge()   // [glass-design] its thin edge on the glass
        clipsToBounds = true
        accessibilityIdentifier = "step.diff"
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        let font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: InkBotFont.mono(ofSize: 13, weight: .regular))
        let step = ("  " as NSString).size(withAttributes: [.font: font]).width
        for line in lines {
            let label = PaddedLabel()
            label.numberOfLines = 0
            label.attributedText = Self.wrapping(line.text.isEmpty ? " " : line.text, font: font, step: step)
            switch line.kind {
            case .added:
                label.backgroundColor = ChatPalette.green.withAlphaComponent(0.12)
                label.accessibilityLabel = String(localized: "Added: \(line.text)")
            case .removed:
                label.backgroundColor = ChatPalette.red.withAlphaComponent(0.12)
                label.accessibilityLabel = String(localized: "Removed: \(line.text)")
            case .context:
                label.backgroundColor = .clear
            }
            column.addArrangedSubview(label)
        }
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: dp(8)),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -dp(8)),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// One line of code that may wrap: the rows after the first start a step past the line's own indentation (never
    /// more than 120 pt in, so a deeply nested line keeps room for its words).
    static func wrapping(_ text: String, font: UIFont, step: CGFloat) -> NSAttributedString {
        let lead = String(text.prefix { $0 == " " || $0 == "\t" })
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.headIndent = min(120, (lead as NSString).size(withAttributes: [.font: font]).width + step)
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ChatPalette.label, .paragraphStyle: style])
    }
}

/// A label with padding around its text: lines break at the padded width and are drawn inside it (a wrapping label
/// that only inset its drawing broke lines 24 pt too wide and clipped their ends).
final class PaddedLabel: UILabel {
    var padding = UIEdgeInsets(top: 1, left: dp(12), bottom: 1, right: dp(12)) { didSet { invalidateIntrinsicContentSize() } }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let inner = super.textRect(forBounds: bounds.inset(by: padding), limitedToNumberOfLines: numberOfLines)
        return inner.inset(by: UIEdgeInsets(top: -padding.top, left: -padding.left, bottom: -padding.bottom, right: -padding.right))
    }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: padding)) }
}

// MARK: - Turn history

/// A single timeline for the latest turn or a selected reply. Details push inside the same sheet.
final class StepsListViewController: UITableViewController {
    struct Step { var messageId: String; var call: ToolCall }
    private var steps: [Step]
    private var live: Bool
    var openStep: ((Step) -> UIViewController)?
    /// [mac-layout] The Mac inspector's narrow panel: smaller words, so a file path isn't four lines (sweep 2026-11-03).
    /// [inspector] Owner 2026-11-09: there the steps are the panel's flat rows (`StepPanelCell`) under a grey summary
    /// line.
    var compact = false { didSet { if isViewLoaded { dressForPanel(); updateInspectorSummary(); refreshThought(); updateEmptyLine(); tableView.reloadData() } } }
    private var copyItem: UIBarButtonItem?
    /// These fields have already passed the session's visibility checks. A plan never replaces the summary.
    private var visiblePlan: String?
    private var planItems: [TodoItem] = []
    private var showsPlan: Bool
    private var planButton: UIButton?
    private let planBody = TasksBody()
    private lazy var planHeight = planScroll.heightAnchor.constraint(equalToConstant: 0)
    private lazy var planScroll: UIScrollView = {
        let scroll = UIScrollView()
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.accessibilityIdentifier = "steps.plan.scroll"
        planBody.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(planBody)
        NSLayoutConstraint.activate([
            planBody.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            planBody.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            planBody.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            planBody.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            planBody.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        planBody.onResize = { [weak self] in self?.fitThought(force: true) }
        return scroll
    }()
    var onPlanDisclosure: ((Bool) -> Void)?
    private var visibleThought: String?
    private var thoughtButton: UIButton?
    private var planView: UIStackView?
    private let planText = ShelfText.label(InkBotFont.preferred(.subheadline), color: InkBotPalette.glassInk2)
    private var prefersExpandedThought: Bool?
    private var thoughtHeader: UIStackView?
    private var thoughtBlock: PagedTextBlock?
    private var thoughtPage = 0
    private var thoughtPages = 0
    private var fittedWidth: CGFloat = 0
    private let thoughtPageSize = 480

    init(steps: [Step], live: Bool, showsPlan: Bool = false) {
        self.steps = steps
        self.live = live
        self.showsPlan = showsPlan
        super.init(style: .plain)
        title = String(localized: "Work process")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = InkBotPalette.sheetPage
        tableView.register(StepLineCell.self, forCellReuseIdentifier: "step")
        tableView.register(StepPanelCell.self, forCellReuseIdentifier: "panel")
        tableView.accessibilityIdentifier = "steps.list"
        #if targetEnvironment(macCatalyst)
        MacHover.rows(tableView)
        #endif
        // The rail joins consecutive rows. Leave room for the optional thought header.
        tableView.separatorStyle = .none
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionHeaderHeight = 0
        tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: dp(4)))
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: dp(12)))
        dressForPanel()
        updateInspectorSummary()
        let copy = UIBarButtonItem(title: String(localized: "Copy"), image: nil, primaryAction: UIAction { [weak self] _ in self?.copyAll() })
        copy.accessibilityIdentifier = "steps.copy"
        copyItem = copy
        updateCopyButton()
        refreshThought()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: StepsListViewController, _) in
            page.fitThought(force: true)
        }
        updateEmptyLine()
    }

    private func updateCopyButton() {
        guard let copyItem else { return }
        // Keep the sheet close item in place on Catalyst. Copy is deliberately limited to tool calls.
        var items = (navigationItem.rightBarButtonItems ?? []).filter { $0 !== copyItem }
        if !steps.isEmpty { items.append(copyItem) }
        navigationItem.rightBarButtonItems = items.isEmpty ? nil : items
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitThought()
    }

    private func fitThought(force: Bool = false) {
        guard let header = thoughtHeader, !compact else { return }
        let width = tableView.bounds.width
        guard width > 0, force || abs(fittedWidth - width) > 0.5 else { return }
        fittedWidth = width
        if showsPlan, !planItems.isEmpty, planView != nil {
            let column = max(1, width - dp(32))
            let height = planBody.systemLayoutSizeFitting(CGSize(width: column, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            planHeight.constant = min(dp(260), ceil(height))
            planHeight.isActive = true
        }
        let size = header.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        let frame = CGRect(x: 0, y: 0, width: width, height: ceil(size.height))
        guard tableView.tableHeaderView !== header || header.frame != frame else { return }
        header.frame = frame
        tableView.tableHeaderView = header
    }

    func apply(_ record: ChatActivityController.TurnHistory) {
        let planChanged = visiblePlan != record.plan || planItems != record.planItems
        let summary = record.summary
        let headerChanged = planChanged || visibleThought != summary
        let hadHeader = thoughtHeader != nil
        live = record.running
        visiblePlan = record.plan
        planItems = record.planItems
        visibleThought = summary
        if headerChanged, isViewLoaded { refreshThought(planChanged: planChanged) }
        update(record.steps)
        guard isViewLoaded else { return }
        if steps.isEmpty, hadHeader != (thoughtHeader != nil) { tableView.reloadData() }
    }

    func finishFollowing() {
        live = false
    }

    private func updatePlanDisclosure() {
        guard let button = planButton else { return }
        let count = planItems.isEmpty ? "" : " · " + TurnPlan.count(planItems)
        button.configuration?.title = String(localized: "Plan for this turn") + count
        button.configuration?.image = UIImage(systemName: showsPlan ? "chevron.down" : "chevron.forward")
        button.accessibilityValue = showsPlan ? String(localized: "Expanded") : String(localized: "Collapsed")
        // A live TasksBody owns spinner views and fixed margins. Remove it from the hierarchy when collapsed.
        let body: UIView = planItems.isEmpty ? planText : planScroll
        if !showsPlan || body !== planScroll { planScroll.removeFromSuperview() }
        if !showsPlan || body !== planText { planText.removeFromSuperview() }
        if showsPlan, body.superview == nil { planView?.addArrangedSubview(body) }
    }

    private func refreshThought(planChanged: Bool = true) {
        guard !compact, visiblePlan != nil || visibleThought != nil else {
            if thoughtHeader != nil, !compact { tableView.tableHeaderView = nil }
            thoughtHeader = nil
            planView = nil
            planButton = nil
            thoughtButton = nil
            thoughtBlock = nil
            thoughtPage = 0
            return
        }
        if !planChanged, thoughtHeader != nil, (planView != nil) == (visiblePlan != nil),
           thoughtButton != nil, visibleThought != nil {
            // A new summary token in a collapsed section doesn't change any measured content.
            if thoughtBlock != nil { renderThought() }
            return
        }
        let header = thoughtHeader ?? UIStackView()
        if thoughtHeader == nil {
            header.axis = .vertical
            header.isLayoutMarginsRelativeArrangement = true
            header.directionalLayoutMargins = .init(top: dp(6), leading: dp(16), bottom: dp(6), trailing: dp(16))
            thoughtHeader = header
        }
        if let plan = visiblePlan {
            if planView == nil {
                var config = UIButton.Configuration.plain()
                config.imagePlacement = .trailing
                config.imagePadding = dp(8)
                config.preferredSymbolConfigurationForImage = .init(textStyle: .caption1)
                config.baseForegroundColor = ChatPalette.label
                config.contentInsets = .zero
                let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                    guard let self else { return }
                    showsPlan.toggle()
                    updatePlanDisclosure()
                    fitThought(force: true)
                    onPlanDisclosure?(showsPlan)
                    Haptics.play(.selection)
                })
                button.contentHorizontalAlignment = .leading
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)).isActive = true
                button.accessibilityIdentifier = "steps.plan.title"
                planButton = button
                planText.accessibilityIdentifier = "steps.plan"
                let group = UIStackView(arrangedSubviews: [button])
                group.axis = .vertical
                group.spacing = 0
                group.isLayoutMarginsRelativeArrangement = true
                group.directionalLayoutMargins = .init(top: dp(6), leading: 0, bottom: dp(8), trailing: 0)
                header.insertArrangedSubview(group, at: 0)
                planView = group
            }
            if planItems.isEmpty {
                planText.text = plan
            } else {
                let current = planItems.first { $0.status == .inProgress } ?? planItems.first { $0.status == .pending }
                planBody.update(planItems, historical: !live, currentPlanItem: current?.id)
            }
            updatePlanDisclosure()
        } else {
            planView?.removeFromSuperview()
            planView = nil
            planButton = nil
            planText.text = nil
        }
        if visibleThought == nil {
            thoughtButton?.removeFromSuperview()
            thoughtButton = nil
            thoughtBlock?.removeFromSuperview()
            thoughtBlock = nil
            thoughtPage = 0
        } else if thoughtButton == nil {
            var config = UIButton.Configuration.plain()
            config.title = String(localized: "Summary")
            config.imagePlacement = .trailing
            config.imagePadding = dp(8)
            config.preferredSymbolConfigurationForImage = .init(textStyle: .caption1)
            config.baseForegroundColor = ChatPalette.label
            config.contentInsets = .zero
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                prefersExpandedThought = thoughtBlock == nil
                setThoughtExpanded(thoughtBlock == nil)
                Haptics.play(.selection)
            })
            button.contentHorizontalAlignment = .leading
            button.accessibilityIdentifier = "steps.thought"
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)).isActive = true
            header.addArrangedSubview(button)
            thoughtButton = button
            setThoughtExpanded(prefersExpandedThought ?? (visiblePlan == nil && steps.isEmpty))
        }
        if thoughtBlock != nil { renderThought() }
        fitThought(force: true)
    }

    private func setThoughtExpanded(_ expanded: Bool) {
        guard let header = thoughtHeader, let button = thoughtButton else { return }
        thoughtPage = 0
        if expanded {
            let block = PagedTextBlock(text: "", mono: false)
            block.onPrevious = { [weak self] in self?.renderThought(delta: -1) }
            block.onNext = { [weak self] in self?.renderThought(delta: 1) }
            header.addArrangedSubview(block)
            thoughtBlock = block
            renderThought()
        } else {
            thoughtBlock?.removeFromSuperview()
            thoughtBlock = nil
        }
        button.configuration?.image = UIImage(systemName: expanded ? "chevron.down" : "chevron.forward")
        button.accessibilityValue = expanded ? String(localized: "Expanded") : String(localized: "Collapsed")
        fitThought(force: true)
    }

    private func renderThought(delta: Int = 0) {
        guard let text = visibleThought, let block = thoughtBlock else { return }
        // Bound the measured text even if a provider sent a long explanation.
        let pages = max(1, (text.count + thoughtPageSize - 1) / thoughtPageSize)
        thoughtPage = max(0, min(thoughtPage + delta, pages - 1))
        let snippet = String(text.dropFirst(thoughtPage * thoughtPageSize).prefix(thoughtPageSize))
        guard delta != 0 || pages != thoughtPages || block.fullText != snippet else { return }
        thoughtPages = pages
        if block.fullText != snippet { block.setText(snippet, mono: false) }
        block.setPager(pages > 1 ? (thoughtPage + 1, pages, thoughtPage > 0, thoughtPage < pages - 1) : nil)
        fitThought(force: true)
        if delta != 0 {
            tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: !InkBotMotion.reduced)
            UIAccessibility.post(notification: .layoutChanged, argument: block)
        }
    }

    /// [mac-layout] Mac polish #61: in the inspector the empty line stands where its other tabs' do (the panel's middle,
    /// 40 pt up, as `MacInspector`'s own and Helpers'), in the same grey, not under the tabs in the glass's ink.
    private func updateEmptyLine() {
        guard compact, steps.isEmpty else {
            if tableView.backgroundView != nil { tableView.backgroundView = nil }
            return
        }
        // [mac-ui-issues] The glyph, title and line every empty tab of the inspector has (`InspectorEmptyView`).
        let label = live
            // [macpass-chat] By design the panel follows the latest reply only (`turnSteps(endingAt: nil)`): a chat whose
            // earlier reply had a failed step still said "No Steps Yet", as if nothing had ever run. The words say whose
            // steps these are and where the earlier ones are.
            ? InspectorEmptyView(symbol: "checklist", title: String(localized: "No Steps in the Latest Reply"),
                                 hint: String(localized: "The tools a bot runs for its latest reply are listed here as it works. An earlier reply’s steps stay with that reply in the chat."))
            : InspectorEmptyView(symbol: "checklist", title: String(localized: "No Steps"), hint: String(localized: "This reply ran no tools."))
        label.translatesAutoresizingMaskIntoConstraints = false
        let host = UIView()
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.titleCentre.constraint(equalTo: host.centerYAnchor, constant: -MacInset.emptyLift),   // [Mac AAA 2026-11-16]
            label.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: host.leadingAnchor, constant: dp(24)),
            label.trailingAnchor.constraint(lessThanOrEqualTo: host.trailingAnchor, constant: -dp(24)),
        ])
        tableView.backgroundView = host
    }

    /// The Mac inspector has its own header. In the sheet, state belongs to each tool row.
    private func updateInspectorSummary() {
        guard compact, isViewLoaded else { return }
        guard !steps.isEmpty else { tableView.tableHeaderView = nil; return }
        let calls = steps.map(\.call)
        var parts = [calls.count == 1 ? String(localized: "1 step") : String(localized: "\(calls.count) steps")]
        let running = calls.filter { $0.state == .running }.count
        let failed = calls.filter { $0.state == .failed }.count
        if running > 0 { parts.append(String(localized: "\(running) running")) }
        if failed > 0 { parts.append(String(localized: "\(failed) failed")) }
        tableView.tableHeaderView = InspectorLook.summary(parts.joined(separator: " · "))
    }

    private func dressForPanel() {
        guard compact else { return }
        InspectorLook.dress(tableView)
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: dp(12)))
    }

    /// The live list moved on.
    func update(_ next: [Step]) {
        let stable = next.count == steps.count && steps.indices.allSatisfy {
            next[$0].messageId == steps[$0].messageId && next[$0].call.id == steps[$0].call.id
        }
        let changed = stable ? steps.indices.filter { next[$0].call != steps[$0].call } : []
        guard !stable || !changed.isEmpty else { return }
        // Following the run: the reader hasn't scrolled, or the newest row is in sight, so the running one stays in
        // sight as rows arrive. A reader who scrolled back (to the top, too) keeps their place.
        let follow = live && thoughtBlock == nil && (visiblePlan == nil || !showsPlan)
            && isViewLoaded && !tableView.isDragging && !tableView.isDecelerating &&
            !InkBotAccessibility.voiceOver && (steps.isEmpty || !userScrolled || lastRowVisible)
        let grew = next.count > steps.count
        steps = next
        guard isViewLoaded else { return }
        if steps.isEmpty || grew { updateCopyButton() }
        updateInspectorSummary()
        if stable {
            UIView.performWithoutAnimation {
                tableView.reconfigureRows(at: changed.map { IndexPath(row: $0, section: 0) })
            }
        } else {
            updateEmptyLine()
            tableView.reloadData()
        }
        guard follow, grew, let row = steps.lastIndex(where: { $0.call.state == .running }) ?? steps.indices.last else { return }
        tableView.layoutIfNeeded()
        tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .bottom, animated: !InkBotMotion.reduced)
    }

    /// The reader dragged the list; cleared when the newest row comes back into view.
    private var userScrolled = false

    private var lastRowVisible: Bool {
        !steps.isEmpty && tableView.indexPathsForVisibleRows?.contains(IndexPath(row: steps.count - 1, section: 0)) == true
    }

    override func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { userScrolled = true }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if userScrolled, !scrollView.isDragging, lastRowVisible { userScrolled = false }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { steps.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if compact {
            let cell = tableView.dequeueReusableCell(withIdentifier: "panel", for: indexPath) as! StepPanelCell
            cell.configure(steps[indexPath.row].call)
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "step", for: indexPath) as! StepLineCell
        cell.accessibilityIdentifier = "steps.step.\(indexPath.row)"
        cell.configure(steps[indexPath.row].call, first: indexPath.row == 0, last: indexPath.row == steps.count - 1)
        return cell
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard steps.isEmpty, !compact, thoughtHeader == nil else { return nil }   // the inspector's: `updateEmptyLine`
        // [glass-design] On the glass itself: the primary label there (label 2 measured 3.2:1 over the blurred chat).
        let label = ShelfText.label(InkBotFont.preferred(.subheadline), color: InkBotPalette.glassInk2)
        // An empty visible timeline can also mean the gateway hid its tools.
        label.text = String(localized: "No activity in this turn yet.")
        label.textAlignment = .center
        let host = UIView()
        label.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: host.topAnchor, constant: dp(16)),
            label.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: dp(16)),
            label.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -dp(16)),
            label.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -dp(16)),
        ])
        return host
    }

    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        steps.isEmpty && !compact && thoughtHeader == nil ? UITableView.automaticDimension : .leastNonzeroMagnitude
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: !InkBotMotion.reduced)
        guard steps.indices.contains(indexPath.row), let page = openStep?(steps[indexPath.row]) else { return }
        Haptics.play(.selection)
        navigationController?.pushViewController(page, animated: !InkBotMotion.reduced)
    }

    private func copyAll() {
        guard !steps.isEmpty else { return }
        UIPasteboard.general.string = steps.map { ToolLines.line($0.call).copyText }.joined(separator: "\n")
        Haptics.play(.success)
        InkBotToast.copied(in: self)   // [toast] the one "Copied"
    }
}

/// Use the call's identity, not a localized verb, to keep symbols consistent across languages.
nonisolated extension ChatGlyph {
    static func step(_ call: ToolCall) -> ChatGlyph {
        if call.state == .failed { return .error }
        let name = call.name.hasPrefix("functions.") ? String(call.name.dropFirst("functions.".count)) : call.name
        switch name {
        case "message_agent": return .message
        case "cronjob_manage": return .clock
        case "read_file", "skill_view", "tool_describe": return .file
        case "hermes_tool_search", "session_search": return .explore
        default: break
        }
        switch ChatRunSummary.category(name) {
        case .edit, .read: return .file
        case .explore, .search, .browse, .analyze: return .explore
        case .run: return .terminal
        case .delegate: return .subagent
        case .interact, .other: return .other
        }
    }
}

/// History is quiet even when tools run concurrently. Only the chat's main status animates.
final class TurnStepGlyph: UIView {
    var glyph = ChatGlyph.other { didSet { if oldValue != glyph { setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(glyph.lineWidth)
        context.setStrokeColor(tintColor.cgColor)
        context.addPath(glyph.path(size: min(bounds.width, bounds.height)))
        context.strokePath()
    }
}

/// A step reads as one item in a continuous timeline. The full command and output open on tap.
final class StepLineCell: UITableViewCell {
    private let mark = TurnStepGlyph()
    private let railUp = UIView()
    private let railDown = UIView()
    private let text = UILabel()
    private let meta = UILabel()
    private let code = UILabel()
    private let note = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .button
        let pressed = UIView()
        #if targetEnvironment(macCatalyst)
        pressed.backgroundColor = MacSelection.fill(selected: true, pressed: false, in: .list) ?? InkBotPalette.cellPressed
        #else
        pressed.backgroundColor = InkBotPalette.cellPressed
        #endif
        selectedBackgroundView = pressed
        for rail in [railUp, railDown] { rail.backgroundColor = ChatPalette.separator }

        text.font = InkBotFont.scaled(15, like: .subheadline)
        text.textColor = ChatPalette.label
        text.lineBreakMode = .byTruncatingTail
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        meta.font = InkBotFont.digits(13, like: .footnote)
        meta.setContentHuggingPriority(.required, for: .horizontal)
        code.font = InkBotFont.mono(13, like: .footnote)
        code.lineBreakMode = .byTruncatingMiddle
        code.textColor = InkBotPalette.glassInk2
        note.font = InkBotFont.scaled(13, like: .footnote)
        note.textColor = InkBotPalette.glassInk2
        for label in [text, meta, code, note] { label.adjustsFontForContentSizeCategory = true }

        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward",
            withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small)))
        chevron.tintColor = InkBotPalette.glassInk2
        chevron.contentMode = .center
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let words = UIStackView(arrangedSubviews: [text, meta])
        // Give the spare column width to the space after the disclosure. The
        // title, duration and arrow read as one unit even above a long preview.
        let space = UIView()
        space.isUserInteractionEnabled = false
        space.heightAnchor.constraint(equalToConstant: dp(1)).isActive = true
        space.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        let head = UIStackView(arrangedSubviews: [words, chevron, space])
        head.spacing = dp(4)
        head.setCustomSpacing(0, after: chevron)
        head.alignment = .center
        let column = UIStackView(arrangedSubviews: [head, code, note])
        column.axis = .vertical
        column.spacing = dp(4)
        let fit = { [words, text, meta, note] (category: UIContentSizeCategory) in
            let large = category.isAccessibilityCategory
            words.axis = large ? .vertical : .horizontal
            words.spacing = dp(4)
            words.alignment = large ? .leading : .firstBaseline
            text.numberOfLines = large ? 0 : 2
            meta.numberOfLines = large ? 0 : 1
            meta.setContentCompressionResistancePriority(large ? .defaultHigh : .required, for: .horizontal)
            note.numberOfLines = large ? 0 : 2
        }
        fit(traitCollection.preferredContentSizeCategory)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: StepLineCell, _) in
            fit(cell.traitCollection.preferredContentSizeCategory)
        }
        for view in [mark, railUp, railDown, column] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }

        let side = InkBotFont.symbolSize(18, like: .subheadline, cap: 24)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: side),
            mark.heightAnchor.constraint(equalTo: mark.widthAnchor),
            mark.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            mark.centerYAnchor.constraint(equalTo: text.firstBaselineAnchor, constant: -text.font.capHeight / 2),
            railUp.widthAnchor.constraint(equalToConstant: dp(1)),
            railUp.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            railUp.topAnchor.constraint(equalTo: contentView.topAnchor),
            railUp.bottomAnchor.constraint(equalTo: mark.topAnchor, constant: -dp(4)),
            railDown.widthAnchor.constraint(equalToConstant: dp(1)),
            railDown.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            railDown.topAnchor.constraint(equalTo: mark.bottomAnchor, constant: dp(4)),
            railDown.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: dp(10)),
            column.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            column.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: dp(10)),
            column.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -dp(10)),
            column.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func codePreview(_ line: ToolLine) -> String? {
        guard let code = line.code, let first = code.split(maxSplits: 1, whereSeparator: { $0.isNewline }).first else { return nil }
        let preview = String(first).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: "    ")
        return NotificationText.redact(preview)
    }

    nonisolated static func words(_ call: ToolCall, line: ToolLine) -> String {
        if call.state == .done, let plain = ToolWords.plainLabel(name: call.name, args: ChatRunSummary.args(call), preview: call.title) { return plain }
        if call.name == "terminal" {
            return call.state == .running ? String(localized: "Running a command") : String(localized: "Ran a command")
        }
        return call.state == .done ? ToolLines.done(line.text) : line.text
    }

    /// Use only catalog verbs in the Mac overview. Tool lines can embed paths, commands or provider text.
    static func summaryWords(_ call: ToolCall) -> String {
        let name = call.name.hasPrefix("functions.") ? String(call.name.dropFirst("functions.".count)) : call.name
        if name == "terminal" {
            return call.state == .running ? String(localized: "Running a command") : String(localized: "Ran a command")
        }
        guard let verb = ToolLines.verb[name] else { return String(localized: "Activity") }
        return call.state == .done ? ToolLines.done(verb) : verb
    }

    static func summaryStatus(_ call: ToolCall) -> String? {
        call.state == .done ? nil : status(call)
    }

    static func status(_ call: ToolCall) -> String? {
        switch call.state {
        case .failed: return String(localized: "Failed")
        case .running:
            if let percent = call.progress?.percent { return "\(percent)%" }
            return String(localized: "Running")
        case .done: return StepDetailViewController.duration(call)
        }
    }

    static func tint(_ state: ToolCall.State, normal: UIColor) -> UIColor {
        switch state {
        case .failed: return ChatPalette.red
        case .running: return ChatPalette.tintText
        case .done: return normal
        }
    }

    func configure(_ call: ToolCall, first: Bool, last: Bool) {
        let line = ToolLines.line(call)
        mark.glyph = .step(call)
        mark.tintColor = Self.tint(call.state, normal: InkBotPalette.glassInk2)
        railUp.isHidden = first
        railDown.isHidden = last
        let summary = DeviceWord.isMac
        text.text = summary ? Self.summaryWords(call) : Self.words(call, line: line)
        meta.text = summary ? Self.summaryStatus(call) : Self.status(call)
        meta.textColor = mark.tintColor
        meta.isHidden = meta.text?.isEmpty != false
        code.text = summary ? nil : Self.codePreview(line)
        code.isHidden = code.text?.isEmpty != false
        let detail = call.state == .running ? call.progress?.message : call.note
        note.text = summary ? nil : detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        note.isHidden = note.text?.isEmpty != false || note.text == code.text || note.text == text.text
        accessibilityLabel = [text.text, code.text, meta.text, note.isHidden ? nil : note.text].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Goal details (§6.3)

final class GoalDetailsViewController: UIViewController {
    private let goal: GoalSnapshot

    init(goal: GoalSnapshot) {
        self.goal = goal
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func formatDate(_ seconds: Double) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: seconds))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let sections = ControlRules.detailSections(goal, formatDate: Self.formatDate)
        let body = ChatBlocksViewController(heading: nil, blocks: sections.map { .init(label: $0.label, text: $0.text, mono: $0.mono) })
        addChild(body)
        body.view.frame = view.bounds
        body.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(body.view)
        body.didMove(toParent: self)
    }
}
