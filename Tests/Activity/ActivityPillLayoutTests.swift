import Testing
import UIKit
@testable import InkBot

@MainActor @Suite("Minimal activity layout", .serialized)
struct ActivityPillLayoutTests {
    private func makeShelf() -> ActivityShelfView {
        let shelf = ActivityShelfView()
        shelf.summary = ActivityPill(entries: ShelfPieceKind.allCases.map {
            .init(kind: $0, words: $0 == .tasks ? "Tasks 2/5" : "Category \($0.rawValue)", isRunning: $0 == .background)
        })
        for entry in shelf.summary.entries {
            let body = UIView()
            body.heightAnchor.constraint(equalToConstant: 400).isActive = true
            let piece = shelf.piece(entry.kind) { ShelfPieceView(kind: entry.kind, body: body) }
            piece.header.set(words: entry.words, spinner: nil)
            piece.setPresent(true, animated: false)
        }
        return shelf
    }

    private func layout(_ shelf: ActivityShelfView, width: CGFloat = 386) {
        shelf.frame = CGRect(x: 0, y: 0, width: width, height: shelf.height(for: width))
        shelf.setNeedsLayout()
        shelf.layoutIfNeeded()
        shelf.pieces.values.forEach { $0.layoutIfNeeded() }
    }

    @Test func workMarksRenderDistinctFramesAtChatSizes() {
        for side: CGFloat in [16, 20, 24] {
            let size = CGSize(width: side, height: side)
            let renderer = UIGraphicsImageRenderer(size: size)
            let glyph = GlyphSpinner()
            glyph.frame = CGRect(origin: .zero, size: size)
            glyph.frozen = true
            var images = Set<Data>()
            for mark: WorkMark in [.breath, .robot, .ring(done: 2, total: 5)] {
                glyph.mark = mark
                glyph.layoutIfNeeded()
                images.insert(renderer.pngData { glyph.layer.render(in: $0.cgContext) })
                let frames = [0.0, 1.43].map { phase in
                    renderer.pngData { _ in mark.draw(in: glyph.bounds, time: CGFloat(phase)) }
                }
                #expect(frames[0] != frames[1])
            }
            #expect(images.count == 3)
        }
    }

    @Test func foldedWorkFollowsLiveCategoryAndRealProgress() {
        let shelf = makeShelf()
        shelf.summary = ActivityPill(entries: [.init(kind: .subagents, words: "Helpers", isRunning: true)])
        layout(shelf)
        #expect(shelf.summaryHeader.spinner?.mark == .robot)
        let tasks = shelf.pieces[.tasks]?.header
        tasks?.set(words: "Tasks", spinner: .label)
        tasks?.spinner?.mark = .ring(done: 2, total: 5)
        shelf.summary.entries.append(.init(kind: .tasks, words: "Tasks", isRunning: true))
        layout(shelf)
        #expect(shelf.summaryHeader.spinner?.mark == .ring(done: 2, total: 5))
        shelf.summary = ActivityPill(entries: [.init(kind: .background, words: "Work", isRunning: true)])
        shelf.allowsBackgroundSheet = false
        layout(shelf)
        #expect(shelf.summaryHeader.spinner?.mark == .breath)
        shelf.summary.entries[0].isRunning = false
        layout(shelf)
        #expect(shelf.summaryHeader.spinner == nil)
    }

    @Test func independentBackgroundUsesCenteredWorkCapsuleAndYieldsToCalls() {
        let shelf = makeShelf()
        shelf.allowsBackgroundSheet = true
        shelf.work.update(items: [], helpers: [], background: .running(1, "Preparing a report"))
        shelf.summary = ActivityPill(entries: [.init(kind: .background, words: "Preparing a report", isRunning: true)])
        layout(shelf, width: 310)
        let header = shelf.summaryHeader
        #expect(shelf.opensBackgroundSheet && shelf.showsWorkCapsule)
        #expect(shelf.collapsedWidth(for: 310) < 310)
        #expect(abs(header.frame.midX - 155) <= 0.5 && header.bounds.height >= 44)
        #expect(header.label.isHidden && header.valueLabel.isHidden && header.leadingIcon.isHidden)
        #expect(shelf.work.progress.text == "Preparing a report")
        #expect(header.spinner == nil)
        #expect(shelf.point(inside: CGPoint(x: 155, y: 22), with: nil))
        shelf.summary.entries.append(.init(kind: .phone, words: "Call", needsAttention: true))
        shelf.summaryIcon = ("phone.fill", .systemGreen)
        layout(shelf, width: 310)
        #expect(shelf.showsCallNotice && !shelf.opensBackgroundSheet)
        #expect(header.valueLabel.isHidden)
        shelf.summaryIcon = nil
        shelf.summary.entries.removeLast()
        shelf.expanded = true
        layout(shelf, width: 310)
        #expect(!shelf.opensBackgroundSheet && header.leadingIcon.isHidden)
    }

    @Test func backgroundPurposeAndInlineIdentityNeverUseShellArgumentsAsIDs() {
        let job = BackgroundProcess(id: "job-1", command: "# Preparing a report\nswift test", status: "running",
                                    uptimeSeconds: 5, exitCode: nil, tail: "not a title")
        #expect(job.activityPurpose == "Preparing a report")
        var other = job
        other.command = "unrecognized-tool --argument=job-1"
        #expect(!other.activityPurpose.contains("job-1"))
        var call = ToolCall(id: "call", name: "process_manage", title: "Waiting",
                            argsText: #"{"session_id":"job-1","action":"wait"}"#, summary: nil, state: .running)
        #expect(BackgroundProcess.inlineID(call) == job.id)
        call.state = .done
        #expect(BackgroundProcess.inlineID(call) == nil)
        call.state = .running
        call.name = "other"
        #expect(BackgroundProcess.inlineID(call) == nil)
        call.name = "terminal"
        call.summary = "job-1"
        #expect(BackgroundProcess.inlineID(call) == nil)
        call.summary = #"{"process_id":"job-1"}"#
        #expect(BackgroundProcess.inlineID(call) == job.id)
    }

    @Test func outsideClickShieldOnlyCoversTheChatOutsideAnExpandedShelf() {
        let chat = UIView(frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        let shelf = makeShelf()
        chat.addSubview(shelf)
        layout(shelf)
        let shield = ActivityShelfDismissView(shelf: shelf)
        shield.sync()
        #expect(shield.superview == nil)
        shelf.expanded = true
        layout(shelf)
        shield.sync()
        #expect(chat.hitTest(CGPoint(x: 720, y: 730), with: nil) === shield)
        #expect(!shield.point(inside: CGPoint(x: 193, y: 22), with: nil))
        var closes = 0
        shelf.onCollapseAll = { closes += 1; shelf.expanded = false }
        shield.dismiss()
        shield.dismiss()
        shield.sync()
        #expect(closes == 1)
        #expect(shield.superview == nil)
        #expect(!shelf.summary.entries.isEmpty)
    }

    @Test func outsideClickTracksVisibilityAndDoesNotBlockTranscriptDrags() {
        let chat = UIView(frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        let transcript = UITableView(frame: chat.bounds)
        chat.addSubview(transcript)
        let shelf = makeShelf()
        chat.addSubview(shelf)
        shelf.expanded = true
        layout(shelf)
        let shield = ActivityShelfDismissView(shelf: shelf, transcript: transcript)
        let originalCount = transcript.gestureRecognizers?.count ?? 0
        shield.sync()
        shield.sync()
        let outside = CGPoint(x: 720, y: 730)
        #expect(chat.hitTest(outside, with: nil)?.isDescendant(of: transcript) == true)
        #expect(transcript.gestureRecognizers?.count == originalCount + 1)
        let button = UIButton(frame: CGRect(x: 700, y: 700, width: 80, height: 80))
        chat.insertSubview(button, belowSubview: shield)
        #expect(chat.hitTest(outside, with: nil) === shield)
        var closes = 0
        shelf.onCollapseAll = { closes += 1; shelf.expanded = false }
        shelf.isHidden = true
        shield.dismiss()
        #expect(closes == 0)
        shield.sync()
        #expect(shield.superview == nil)
        #expect(transcript.gestureRecognizers?.count == originalCount)
        #expect(chat.hitTest(outside, with: nil) === button)
    }

    #if targetEnvironment(macCatalyst)
    #if DEBUG
    private final class ShelfSession: FakeChatSession, ChatActivityProviding {
        var activity = ChatActivity()
        var onActivityChange: (() -> Void)?
        let liveStep: ToolLine? = nil
        let statusIsWorking = false
        let providerWait: String? = nil
        let displayFlags = DisplayFlags()
        let activityStore: ActivityStore? = nil
        let activityRuntimeId: String? = nil
        let hiddenTurnAnchor: String? = nil
        var revealedSteps: Set<String> = []
        var stopCalls = 0
        override func stop() { stopCalls += 1 }
        func sendHidden(_ text: String, display: String?) {}
        func reasoningSeconds(messageId: String) -> [Int: Double] { [:] }
        func setActivityVisible(_ visible: Bool, openSubagent: String?) {}
    }

    @Test func escapeFoldsPreviousTasksOnceWithoutStoppingOrClearingComposer() throws {
        let session = ShelfSession(count: 0)
        session.activity.retainedTodos = [TodoItem(id: "a", content: "Review", status: .completed),
                                          TodoItem(id: "b", content: "Verify", status: .pending)]
        let chat = ChatViewController(session: session)
        chat.loadViewIfNeeded()
        chat.view.frame = CGRect(x: 0, y: 0, width: 840, height: 720)
        chat.view.layoutIfNeeded()
        chat.composer.textView.text = "Unsent"
        let activity = chat.activity
        activity.updateShelf(animated: false)
        let piece = try #require(activity.shelf.pieces[.previousTasks])
        activity.shelf.onToggle?()
        #expect(piece.isOpen)
        #expect(activity.hasExpandedActivityShelf)
        #expect(activity.dismissActivityShelfIfNeeded())
        #expect(!activity.dismissActivityShelfIfNeeded())
        #expect(!piece.isOpen)
        #expect(!chat.view.subviews.contains { $0 is ActivityShelfDismissView })
        #expect(chat.composer.textView.text == "Unsent")
        #expect(session.stopCalls == 0)
        activity.shelf.onToggle?()
        #expect(piece.isOpen)
        let shield = try #require(chat.view.subviews.compactMap { $0 as? ActivityShelfDismissView }.first)
        shield.dismiss()
        #expect(!activity.hasExpandedActivityShelf)
        #expect(!piece.isOpen)
        #expect(session.stopCalls == 0)
    }
    #endif

    @Test func helperEditingEndRetainsDraftWithoutSendingOrStopping() throws {
        let body = SubagentsBody(panel: true)
        let helper = SubagentProgress(id: "child", goal: "Check", status: .running, taskCount: 1, taskIndex: 0,
                                      startedAt: 1, updatedAt: 1, stream: [])
        var drafts: [String: String] = [:]
        body.onDraftChange = { drafts[$0] = $1 }
        body.onSteer = { _, _ in Issue.record("Dismissing must not send") }
        body.onStop = { _ in Issue.record("Dismissing must not stop") }
        func select(_ id: String?) {
            body.update(children: [helper], selected: id, tail: nil, draft: drafts[helper.id] ?? "", feedback: nil,
                        busy: false, wide: false, width: 400, now: 2)
        }
        func field(in view: UIView) -> UITextField? {
            if let field = view as? UITextField { return field }
            return view.subviews.compactMap { field(in: $0) }.first
        }
        select(helper.id)
        let editor = try #require(field(in: body))
        editor.text = "  Unsent note  "
        editor.sendActions(for: .editingDidEnd)
        select(nil)
        select(helper.id)
        #expect(drafts[helper.id] == "  Unsent note  ")
        #expect(field(in: body)?.text == drafts[helper.id])
    }

    @Test func singlePreviousTasksUsesOneHeaderAndKeepsCompletionCount() throws {
        let shelf = makeShelf()
        let previous = try #require(shelf.pieces[.previousTasks])
        shelf.summary = ActivityPill(entries: [.init(kind: .previousTasks, words: "Prior")])
        shelf.expanded = true
        #expect(shelf.directDetailKind == .previousTasks)
        previous.setOpen(true, animated: false)
        layout(shelf)
        #expect(shelf.summaryHeader.isHidden)
        #expect(shelf.collapseAll.isHidden)
        #expect(previous.frame.minY == 0)
        #expect(!previous.header.isHidden)
        #expect(ActivityShelfView.taskProgress(done: 7, total: 9) == String(localized: "Completed") + " 7/9")
        shelf.summary.entries.append(.init(kind: .tasks, words: "Current"))
        layout(shelf)
        #expect(!shelf.summaryHeader.isHidden)
        #expect(!shelf.collapseAll.isHidden)
        #expect(shelf.directDetailKind == nil)
    }

    @Test func helperAndOperationPopoverConsumesOutsideClick() throws {
        let host = UIViewController()
        let page = UIViewController()
        let panel = ChatActivityController.detailPopover(page, title: "Details", from: host, anchor: nil)
        let popover = try #require(panel.popoverPresentationController)
        #expect(panel.modalPresentationStyle == .popover)
        #expect(panel.topViewController === page)
        #expect(popover.sourceView != nil || popover.sourceItem != nil)
        #expect(popover.passthroughViews?.isEmpty == true)
    }
    #endif

    @Test func completionFoldsOnceAndAllowsReview() {
        let shelf = makeShelf()
        shelf.expanded = true
        let finished = ActivityPill(entries: [.init(kind: .previousTasks, words: "Tasks 2/2", isHistorical: true)])
        #expect(shelf.shouldFoldOnCompletion(next: finished))
        #expect(shelf.keepsReviewEntry(next: finished))
        #expect(!shelf.shouldFoldOnCompletion(next: shelf.summary))
        shelf.summary = finished
        #expect(!shelf.shouldFoldOnCompletion(next: finished))
        shelf.expanded = false
        #expect(shelf.keepsReviewEntry(next: finished))
        #expect(!shelf.keepsReviewEntry(next: ActivityPill(entries: [])))
        shelf.summary = ActivityPill(entries: [])
        #expect(!shelf.keepsReviewEntry(next: finished))
    }

    @Test func panelReservesCommandsAndExactTimingForStepDetails() {
        let call = ToolCall(id: "step", name: "terminal", title: "terminal", argsText: #"{"command":"echo private-preview"}"#,
                            summary: nil, state: .done, durationSeconds: 42)
        let cell = StepPanelCell(style: .default, reuseIdentifier: nil)
        cell.configure(call)
        #expect(cell.accessibilityLabel == String(localized: "Ran a command"))
        #expect(StepDetailViewController.duration(call) != nil)
    }

    @Test func collapsedHugsContentAndOnlyThePillTakesTouches() {
        let shelf = makeShelf()
        layout(shelf)
        #expect(shelf.bounds.height == 44)
        #expect(shelf.summaryHeader.bounds.height == 44)
        #expect(shelf.summaryHeader.bounds.width < shelf.bounds.width)
        let glass = shelf.subviews.compactMap { $0 as? UIVisualEffectView }.first
        #expect(glass?.bounds.height == 34)
        #expect(shelf.pieces.values.allSatisfy { $0.isHidden })
        #expect(shelf.pieces.values.allSatisfy { $0.accessibilityElementsHidden }, "folded categories are not exposed through their explicit accessibility containers")
        #expect(shelf.pieces.values.allSatisfy { $0.accessibilityElements?.isEmpty == true })
        #expect(!shelf.point(inside: CGPoint(x: 0, y: 22), with: nil))
        #expect(shelf.point(inside: CGPoint(x: 193, y: 1), with: nil), "invisible top margin is tappable")
        #expect(shelf.summaryHeader.accessibilityLabel == shelf.summary.accessibilityLabel)
    }

    @Test func pointerFollowsThePaintedShelfWithoutShrinkingTheTapTarget() throws {
        let shelf = makeShelf(), header = shelf.summaryHeader
        layout(shelf)
        let glass = try #require(shelf.subviews.compactMap { $0 as? UIVisualEffectView }.first)
        let folded = try #require(PointerEffects.drawnOutline(of: header))
        #expect(folded.rect == glass.convert(glass.bounds, to: header))
        #expect(folded.rect.height == 34 && header.bounds.height == 44)
        #expect(folded.radius == (Theme.isDesktop ? DesktopRows.radius : 17))
        #expect(shelf.point(inside: CGPoint(x: header.center.x, y: 1), with: nil))
        #expect(!PointerEffects.path(folded).contains(CGPoint(x: header.bounds.midX, y: 1)))

        shelf.expanded = true
        layout(shelf)
        let opened = try #require(PointerEffects.drawnOutline(of: header))
        #expect(opened.rect == header.bounds)
        #expect(opened.corners == [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        #expect(!opened.strong)

        shelf.expanded = false
        shelf.summaryIcon = ("phone.fill", .systemGreen)
        layout(shelf)
        let call = try #require(PointerEffects.drawnOutline(of: header))
        #expect(call.rect == header.bounds && call.rect.height >= 48)
        #expect(call.radius == InkBotShape.radius(18, .toolCard))
        shelf.pieces.values.forEach { $0.setPresent(false, animated: false) }
        layout(shelf)
        #expect(PointerEffects.drawnOutline(of: header) == nil)
    }

    @Test func overviewHasEveryCategoryAndExactlyOneDetailScroller() throws {
        let shelf = makeShelf()
        shelf.expanded = true
        shelf.maxHeight = 220
        layout(shelf)
        #expect(shelf.bounds.height == 220)
        #expect(shelf.targetFrames(width: 386).count == ShelfPieceKind.allCases.count)
        #expect(shelf.pieces.values.allSatisfy { !$0.isOpen && !$0.isHidden })
        #expect(shelf.pieces.values.allSatisfy { !$0.accessibilityElementsHidden }, "opening restores the category controls")
        #expect(shelf.pieces.values.allSatisfy { $0.accessibilityElements?.count == 1 }, "overview exposes headers, not hidden actions or bodies")
        for kind in ShelfPieceKind.allCases where kind != .browser && kind != .phone {
            for piece in shelf.pieces.values { piece.setOpen(piece.kind == kind, animated: false) }
            layout(shelf)
            let selected = try #require(shelf.pieces[kind])
            #expect(shelf.targetFrames(width: 386).count == 1)
            #expect(shelf.pieces.values.filter { !$0.isHidden }.map(\.kind) == [kind])
            #expect(shelf.pieces.values.filter { !$0.accessibilityElementsHidden }.map(\.kind) == [kind])
            #expect(selected.scroll.frame.height > 0)
            #expect(selected.scroll.isHidden == false)
            #expect((selected.accessibilityElements?.last as? UIView) === selected.scroll)
            selected.header.showsMore = true
            #expect(selected.accessibilityElements?.count == 3, "visible actions join the open detail")
            selected.header.showsMore = false
            #expect(selected.accessibilityElements?.count == 2, "hidden actions leave the accessibility container immediately")
            var parent = selected.scroll.superview
            while let view = parent {
                #expect(!(view is UIScrollView), "the body scroller has no scrolling ancestor")
                parent = view.superview
            }
            #expect(shelf.summaryHeader.accessibilityLabel == "All activity")
        }
    }

    @Test func arrivingAndRemovedCategoriesFollowAccessibilityVisibility() {
        let shelf = ActivityShelfView()
        layout(shelf)
        let piece = shelf.piece(.tasks) { ShelfPieceView(kind: .tasks, body: UIView()) }
        piece.setPresent(true, animated: false)
        layout(shelf)
        #expect(piece.accessibilityElementsHidden)
        shelf.expanded = true
        piece.setOpen(true, animated: false)
        layout(shelf)
        #expect(!piece.accessibilityElementsHidden)
        #expect(!piece.scroll.accessibilityElementsHidden)
        piece.setOpen(false, animated: false)
        layout(shelf)
        #expect(piece.scroll.accessibilityElementsHidden)
        piece.setPresent(false, animated: false)
        layout(shelf)
        #expect(shelf.accessibilityElementsHidden)
        piece.setPresent(true, animated: false)
        layout(shelf)
        #expect(!shelf.accessibilityElementsHidden)
    }

    @Test func countRefreshDoesNotOpenOrResizeTheOverview() {
        let shelf = makeShelf()
        layout(shelf)
        shelf.summary.entries[1].words = "Tasks 3/5"
        layout(shelf)
        #expect(!shelf.expanded)
        #expect(shelf.bounds.height == 44)
        shelf.expanded = true
        layout(shelf)
        let size = shelf.bounds.size
        shelf.summary.entries[1].words = "Tasks 4/5"
        layout(shelf)
        #expect(shelf.bounds.size == size)
        #expect(shelf.pieces.values.allSatisfy { !$0.isOpen })
    }

    @Test func attentionAndLargeTextGrowWithoutClippingTheAction() {
        let shelf = makeShelf()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 280, height: 500))
        window.addSubview(shelf)
        defer { shelf.removeFromSuperview(); window.isHidden = true }
        shelf.summary = ActivityPill(entries: [.init(kind: .browser, words: "Browser needs you", needsAttention: true)])
        layout(shelf, width: 180)
        #expect(shelf.bounds.height == 44, "ordinary text keeps the approved one-line touch target even when urgent")
        #expect(shelf.summaryHeader.label.numberOfLines == 1)
        #expect(shelf.summaryHeader.label.frame.minY >= 0)
        #expect(shelf.summaryHeader.label.frame.maxY <= shelf.summaryHeader.bounds.height)
        shelf.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        shelf.updateTraitsIfNeeded()
        shelf.summaryHeader.updateTraitsIfNeeded()
        layout(shelf, width: 180)
        #expect(shelf.summaryHeader.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        #expect(shelf.bounds.height > 44, "accessibility text grows beyond the ordinary touch row")
        #expect(shelf.summaryHeader.label.numberOfLines == 2)
        #expect(shelf.summaryHeader.label.frame.height > shelf.summaryHeader.label.font.lineHeight, "the narrow accessibility pill actually wraps")
        #expect(shelf.summaryHeader.label.frame.minY >= 0)
        #expect(shelf.summaryHeader.label.frame.maxY <= shelf.summaryHeader.bounds.height)
        shelf.expanded = true
        layout(shelf, width: 280)
        #expect(shelf.targetFrames(width: 280)[.browser]?.width == 280)
    }

    @Test func newAttentionStaysVisibleWhileAnotherDetailIsOpen() {
        let shelf = makeShelf()
        shelf.expanded = true
        shelf.pieces[.tasks]?.setOpen(true, animated: false)
        shelf.summary.entries.removeAll { $0.kind == .browser }
        shelf.summary.entries.append(.init(kind: .browser, words: "Browser needs you", needsAttention: true))
        layout(shelf)
        #expect(shelf.summaryHeader.label.text?.hasPrefix("Browser needs you") == true)
        #expect(shelf.summaryHeader.accessibilityValue == "detail")
        #expect(shelf.pieces[.tasks]?.isHidden == false, "a refresh does not switch the selected detail")
    }

    @Test func aRunningParentAloneDrawsNoPill() {
        let shelf = ActivityShelfView()
        shelf.summary = ActivityPill(entries: [], parentIsRunning: true)
        layout(shelf)
        #expect(shelf.bounds.height == 0)
        #expect(shelf.summaryHeader.isHidden)
    }

    /// The owner-approved mock: "Tasks 2/5 · 1 background ⌄" collapsed; "Activity ⌃" over rows of
    /// "Title ··· value ›" with hairlines; "‹ Activity" over one detail. The step stays in the transcript.
    @Test func matchesTheApprovedMock() throws {
        let shelf = ActivityShelfView()
        shelf.summary = ActivityPill(entries: [
            .init(kind: .tasks, words: "Tasks 2/5"),
            .init(kind: .background, words: "1 background", isRunning: true)], parentIsRunning: true)
        for (kind, title, value) in [(ShelfPieceKind.tasks, "Tasks", "2/5"), (.background, "Background", "1 running")] {
            let piece = shelf.piece(kind) { ShelfPieceView(kind: kind, body: UIView()) }
            piece.header.set(words: title, value: value, spinner: nil)
            piece.setPresent(true, animated: false)
        }
        layout(shelf, width: 386)
        let header = shelf.summaryHeader
        #expect(header.label.text == "Tasks 2/5 · 1 background", "every current category is named, no \"+N more\"")
        #expect(header.chevronStyle == .expand)
        #expect(header.chevron.transform == .identity, "⌄ while collapsed")
        #expect(header.chevron.frame.minX > header.label.frame.maxX, "the chevron follows the words")

        shelf.expanded = true
        layout(shelf, width: 386)
        #expect(header.label.text == "Activity", "the expanded header is neither the pill again nor the transcript's step")
        // [collapse-all] The ⌃ left the words for the trailing edge, where it folds the whole shelf.
        #expect(header.chevronStyle == .hidden)
        #expect(header.chevron.isHidden, "no arrow beside \"Activity\"")
        #expect(!shelf.collapseAll.isHidden)
        #expect(abs(shelf.collapseAll.frame.maxX - (header.frame.maxX - 10)) < 1, "⌃ at the trailing edge, in line with the rows' ›")
        #expect(header.label.frame.maxX <= shelf.collapseAll.frame.minX - header.frame.minX)
        let tasks = try #require(shelf.pieces[.tasks])
        tasks.layoutIfNeeded()
        tasks.header.layoutIfNeeded()
        #expect(tasks.header.label.text == "Tasks")
        #expect(tasks.header.valueLabel.text == "2/5")
        #expect(abs(tasks.header.chevron.frame.maxX - (tasks.header.bounds.width - 10)) < 1, "› at the row's trailing edge")
        #expect(abs(tasks.header.valueLabel.frame.maxX - (tasks.header.chevron.frame.minX - 6)) < 1, "the value right-aligned before ›")
        #expect(tasks.header.valueLabel.frame.minX > tasks.header.label.frame.maxX)
        func all(_ view: UIView) -> [UIView] { view.subviews + view.subviews.flatMap(all) }
        let rules = all(shelf).filter { $0.backgroundColor == ChatPalette.separator && !$0.isHidden }
        #expect(rules.count == 2, "a hairline under the header and one between the two rows")

        tasks.setOpen(true, animated: false)
        layout(shelf, width: 386)
        #expect(header.chevronStyle == .back)
        #expect(header.label.text == "Activity")
        #expect(header.chevron.frame.maxX <= header.label.frame.minX, "‹ before the words")
        #expect(!header.chevron.isHidden)
        #expect(!shelf.collapseAll.isHidden, "a detail keeps the trailing collapse-all")
        #expect(header.accessibilityLabel == "All activity")

        shelf.expanded = false
        layout(shelf, width: 386)
        #expect(shelf.collapseAll.isHidden, "the folded pill has no collapse-all")
        #expect(header.chevronStyle == .expand && !header.chevron.isHidden)
    }

    @Test func aNarrowPillDropsOnlyWhatDoesNotFit() {
        let shelf = ActivityShelfView()
        shelf.summary = ActivityPill(entries: [
            .init(kind: .tasks, words: "Tasks 2/5"),
            .init(kind: .subagents, words: "1 helper", isRunning: true),
            .init(kind: .background, words: "1 background", isRunning: true),
            .init(kind: .goal, words: "Goal done", isHistorical: true)])
        for entry in shelf.summary.entries {
            let piece = shelf.piece(entry.kind) { ShelfPieceView(kind: entry.kind, body: UIView()) }
            piece.setPresent(true, animated: false)
        }
        layout(shelf, width: 386)
        #expect(shelf.summaryHeader.label.text == "Tasks 2/5 · 1 helper · 1 background")
        layout(shelf, width: 200)
        let words = shelf.summaryHeader.label.text ?? ""
        #expect(words.hasPrefix("Tasks 2/5"))
        #expect(words.hasSuffix("more"))
        #expect(!words.contains("+3 more"), "finished history never counts as more")
        #expect(shelf.summaryHeader.fittingWidth <= 200 || words == "Tasks 2/5 · +2 more")
    }

    @Test func aLargeGoalHeaderMeasuresTheSpaceItsControlsActuallyLeave() {
        let header = ShelfHeader()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.addSubview(header)
        defer { header.removeFromSuperview(); window.isHidden = true }
        header.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        header.updateTraitsIfNeeded()
        #expect(header.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        header.label.font = .systemFont(ofSize: 22)
        header.showsLeadingDot = true
        header.showsMore = true
        header.setOpen(true, animated: false)
        header.set(words: "Goal blocked · Turn 12345/99999 · 23h", spinner: nil)
        for width: CGFloat in [180, 220, 280, 300] {
            header.frame = CGRect(x: 0, y: 0, width: width, height: header.height(width: width))
            header.setNeedsLayout()
            header.layoutIfNeeded()
            #expect(header.label.frame.minY >= 0)
            #expect(header.label.frame.maxY <= header.bounds.height)
        }
    }
}
