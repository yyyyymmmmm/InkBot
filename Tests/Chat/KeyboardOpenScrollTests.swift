import Foundation
import Testing
import UIKit
@testable import InkBot

@MainActor
private final class KeyboardScrollTestSession: ChatSessionModel, ChatActivityProviding {
    let title = "Otto"
    let profile = "otto"
    let head: JSONValue? = nil
    var messages: [ChatMessage]
    var isRunning = false
    var hasOlder = false
    var isLoadingOlder = false
    var connection: ConnectionState = .ready
    var statusText: String? = nil
    var onChange: ((ChatChange) -> Void)?
    var activity = ChatActivity()
    var onActivityChange: (() -> Void)?
    var liveStep: ToolLine? { nil }
    var statusIsWorking: Bool { false }
    var providerWait: String? { nil }
    var displayFlags: DisplayFlags { DisplayFlags() }
    var activityStore: ActivityStore? = nil
    var activityRuntimeId: String? { nil }
    var hiddenTurnAnchor: String? { nil }
    var revealedSteps: Set<String> = []

    init(messages: [ChatMessage]) {
        self.messages = messages
    }

    func start() {}
    func stopObserving() {}
    func loadOlder() {}
    func stop() { isRunning = false; onChange?(.state) }
    func sendHidden(_ text: String, display: String?) {}
    func reasoningSeconds(messageId: String) -> [Int: Double] { [:] }
    func setActivityVisible(_ visible: Bool, openSubagent: String?) {}

    func send(_ text: String) {
        let id = "user-\(messages.count)"
        messages.append(ChatMessage(id: id, role: .user, parts: [.text(text)], timestamp: Date(), rowId: messages.count + 1))
        isRunning = true
        onChange?(.appended(ids: [id]))
        onChange?(.state)
    }

    func deliverReply(_ text: String, finish: Bool = true) {
        let id = "assistant-\(messages.count)"
        messages.append(ChatMessage(id: id, role: .assistant, parts: [.text(text)], timestamp: Date(), rowId: messages.count + 1))
        if finish { isRunning = false }
        onChange?(.appended(ids: [id]))
        onChange?(.state)
    }
}

@MainActor @Suite(.serialized) struct KeyboardOpenScrollTests {
    private func settle(_ chat: ChatViewController, seconds: TimeInterval = 0.25, until done: (() -> Bool)? = nil) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            chat.view.layoutIfNeeded()
            if let done, done() { break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        chat.view.layoutIfNeeded()
    }

    private func makeHistory(count: Int) -> [ChatMessage] {
        (0..<count).map { i in
            ChatMessage(id: "hist-\(i)", role: i % 2 == 0 ? .user : .assistant,
                        parts: [.text(String(repeating: "Sample conversation line \(i). ", count: 6))],
                        timestamp: Date(timeIntervalSince1970: 1_790_000_000 + Double(i) * 60), rowId: i + 1)
        }
    }

    private func open(_ session: any ChatSessionModel) async throws -> (ChatViewController, UIWindow, NSLayoutConstraint) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let chat = ChatViewController(session: session)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UINavigationController(rootViewController: chat)
        window.makeKeyAndVisible()
        chat.view.layoutIfNeeded()
        await settle(chat, seconds: 1.5) { chat.isAtBottomForTests }
        // Drives the composer's real Auto Layout constraints up as an iPhone software keyboard does (336 pt tall).
        let keyboardLift = chat.composer.bottomAnchor.constraint(lessThanOrEqualTo: chat.view.bottomAnchor,
                                                                 constant: -(336 + ChatMetrics.composerBottomUp))
        return (chat, window, keyboardLift)
    }

    private func raiseKeyboard(_ chat: ChatViewController, lift: NSLayoutConstraint, focusComposer: Bool = true) async {
        if focusComposer { chat.focusComposer() }
        lift.isActive = true
        chat.view.setNeedsLayout()
        chat.view.layoutIfNeeded()
        await settle(chat, seconds: 0.15)
    }

    private func lowerKeyboard(_ chat: ChatViewController, lift: NSLayoutConstraint) async {
        chat.view.endEditing(true)
        lift.isActive = false
        chat.view.setNeedsLayout()
        chat.view.layoutIfNeeded()
        await settle(chat, seconds: 0.15)
    }

    @Test func inlineSelectionStaysInTheBubbleAndKeepsDraft() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 2))
        let (chat, window, _) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }
        await settle(chat, seconds: 1) { chat.didAppear && chat.tableView.visibleCells.count >= 2 }
        chat.composer.text = "draft"
        let cells = chat.tableView.visibleCells.compactMap { $0 as? ChatBubbleCell }
        let mine = try #require(cells.first { $0.rowId.hasPrefix("hist-0|") })
        let answer = try #require(cells.first { $0.rowId.hasPrefix("hist-1|") })
        #expect(chat.selectMessageText(messageId: "hist-0", source: mine))
        let first = try #require(mine.blockViewsOnShow.flatMap(\.subviews).compactMap { $0 as? UITextView }.first)
        #expect(first.selectedRange.length > 0 && !first.isEditable && first.isSelectable)
        #expect(chat.selectMessageText(messageId: "hist-1", source: answer))
        #expect(first.superview == nil)
        #expect(!chat.selectMessageText(messageId: "unknown", source: answer))
        #expect(chat.composer.text == "draft")
        #expect(chat.presentedViewController == nil)
    }

    #if !targetEnvironment(macCatalyst)
    @Test func selectingAFragmentQuotesOnlyThoseWordsInLiveComposer() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let client = FakeGatewayClient()
        let session = LiveChatSession(client: client, account: client.account, profile: "default",
                                      storedSessionId: nil, title: "Example", head: nil, cache: makeTempCache(),
                                      resolveSessionId: nil, startsNew: true, frameMode: .manual)
        session.opensOnFirstSend = true
        session.connection = .ready
        session.messages = makeHistory(count: 2)
        let (chat, window, _) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil; session.stopObserving() }
        ChatMenus.install(on: chat, account: client.account, info: {})
        await settle(chat, seconds: 1) { chat.didAppear && chat.tableView.visibleCells.count >= 2 }
        chat.composer.text = "draft"
        let cells = chat.tableView.visibleCells.compactMap { $0 as? ChatBubbleCell }
        let answer = try #require(cells.first { $0.rowId.hasPrefix("hist-1|") })
        #expect(chat.selectMessageText(messageId: "hist-1", source: answer))
        let field = try #require(answer.blockViewsOnShow.flatMap(\.subviews).compactMap { $0 as? UITextView }.first)
        field.selectedRange = (field.text as NSString).range(of: "conversation")
        let delegate = try #require(field.delegate as? PhoneBubbleSelection)
        let menu = delegate.textView(field, editMenuForTextInRanges: [NSValue(range: field.selectedRange)], suggestedActions: [])
        let actions = menu?.children.compactMap { $0 as? UIAction } ?? []
        let quote = try #require(actions.first { $0.title == String(localized: "Quote") })
        UIButton(primaryAction: quote).sendActions(for: .primaryActionTriggered)
        #expect(field.superview == nil)
        #expect(chat.replyQuote == "> conversation")
        #expect(chat.composer.text == "draft")
        let banner = try #require(chat.composer.replyBanner)
        banner.onCancel?()
        #expect(chat.replyQuote == nil && chat.composer.replyBanner == nil)
        #expect(chat.composer.text == "draft")
        #expect(client.calls("prompt.submit").isEmpty)
    }
    #endif

    @Test func phoneCapsuleKeepsNativeEdgeBeforeHistoryAndAfterReturning() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        for fromAgent in [false, true] {
            let session = KeyboardScrollTestSession(messages: [])
            let chat = ChatViewController(session: session)
            chat.inkSpaceUsesAgentName = fromAgent
            chat.onInkAgentSpace = {}
            navigation.pushViewController(chat, animated: false)
            window.layoutIfNeeded()
            let host = try #require(chat.contentScrollView(for: .top))
            let table = chat.tableViewForTests
            #expect(host !== table)
            #expect(table.isDescendant(of: host))
            #expect(table.topEdgeEffect.isHidden)
            // The navigation bar can still be transitioning from hidden. A registration
            // on an empty spacer alone leaves the first transcript frames unprotected.
            let capsule = try #require(chat.inkSpaceSourceView)
            let registration = try #require(capsule.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first)
            #expect(registration.edge == .top)
            #expect(registration.scrollView === host)
            #expect(host.topEdgeEffect.style == .soft)
            #expect(!host.topEdgeEffect.isHidden)
            #expect(chat.navigationItem.standardAppearance?.backgroundEffect == nil)
            #expect(chat.navigationItem.scrollEdgeAppearance?.backgroundEffect == nil)

            session.messages = makeHistory(count: 24)
            session.onChange?(.reset)
            await settle(chat, seconds: 2) { table.contentSize.height > table.bounds.height }
            #expect(table.contentSize.height > table.bounds.height)
            #expect(!host.topEdgeEffect.isHidden)
            navigation.pushViewController(UIViewController(), animated: false)
            window.layoutIfNeeded()
            host.topEdgeEffect.isHidden = true
            navigation.popViewController(animated: false)
            window.layoutIfNeeded()
            await settle(chat)
            #expect(chat.contentScrollView(for: .top) === host)
            #expect(!host.topEdgeEffect.isHidden)
            let bindings = chat.view.subviews.flatMap { $0.interactions }
                .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
                .filter { $0.edge == .top && $0.scrollView === host }
            #expect(bindings.count == 1)
            let titleEdges = capsule.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
            #expect(titleEdges.count == 1)
            #expect(titleEdges.first === registration)
            #expect(registration.scrollView === host)
            navigation.popViewController(animated: false)
            window.layoutIfNeeded()
        }
    }

    @Test func detailReturnAppliesHiddenMessagesOnceAndKeepsDraftAndReadingLine() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 24))
        let (chat, window, _) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }
        let navigation = try #require(chat.navigationController)
        await settle(chat, seconds: 1) { chat.didAppear }
        chat.composer.text = "Unsent question"
        chat.debugScroll(by: 440)
        await settle(chat)
        let table = chat.tableViewForTests
        let path = try #require(table.indexPathForRow(at: CGPoint(x: table.bounds.midX, y: table.bounds.midY)))
        let row = chat.rows[path.row].id
        let offset = table.rectForRow(at: path).maxY - table.contentOffset.y
        var visibility: [Bool] = []
        chat.activity.onAttachedChange = { visibility.append($0) }
        defer { chat.activity.onAttachedChange = nil }

        navigation.pushViewController(UIViewController(), animated: false)
        window.layoutIfNeeded()
        await settle(chat, seconds: 1) { visibility.last == false }
        #expect(visibility == [false])
        session.send("Check a detail")
        session.deliverReply("Additional information")
        let reply = try #require(session.messages.last?.id)
        #expect(!chat.rows.contains { $0.messageId == reply })
        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        await settle(chat, seconds: 1.5) { chat.rows.contains { $0.messageId == reply } }

        #expect(visibility == [false, true])
        #expect(chat.composer.text == "Unsent question")
        #expect(chat.rows.contains { $0.messageId == reply })
        #expect(!chat.followingForTests)
        let current = try #require(chat.rows.firstIndex { $0.id == row })
        let restored = table.rectForRow(at: IndexPath(row: current, section: 0)).maxY - table.contentOffset.y
        #expect(abs(restored - offset) < 2)
    }

    /// Reproduces the everyday iPhone case: sending with the keyboard up leaves ~284 pt of room above the composer,
    /// so a medium reply (~380 pt) engages the top hold (`following = false`). Closing the keyboard lets the whole
    /// reply fit on screen at the bottom; reopening the keyboard must then move the chat to the bottom rather than
    /// staying frozen behind the keys.
    @Test func reopeningKeyboardAfterMediumReplySentWithKeyboardUpMovesToBottom() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 24))
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        await raiseKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests && chat.followingForTests)

        chat.composer.text = "Summarize the status."
        chat.debugSendComposer()
        await settle(chat, seconds: 0.5)

        // Overflows both compact (~335 pt) and classic (~284 pt) keyboard-up viewports; fits comfortably keyboard-down.
        let mediumReply = (1...14).map { "Line \($0): concise status update." }.joined(separator: "\n")
        session.deliverReply(mediumReply)
        await settle(chat, seconds: 1.0) { chat.holdingAnchorForTests }
        #expect(chat.holdingAnchorForTests, "the medium reply engages the top hold while the keyboard is up")
        #expect(!chat.followingForTests)
        #expect(!chat.isAtBottomForTests)

        // Dismiss the keyboard to read: the reply now fits and the chat clamps back to the newest end.
        await lowerKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests, "closing the keyboard reveals the full reply at the bottom")
        #expect(chat.followingForTests, "returning to the bottom resumes following")
        #expect(!chat.holdingAnchorForTests, "the top hold clears once the reply fits at the bottom")

        // Tap the composer to open the keyboard again: the chat must rise to stay at the bottom.
        await raiseKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests, "reopening the keyboard keeps the newest message above the composer")
        #expect(chat.followingForTests)
    }

    /// After a short reply (`anchorMessageId` set, hold never engaged), drifting slightly off bottom (for example
    /// stopping with only the 44 pt actions row below the fold) must not freeze the chat behind a rising keyboard.
    @Test func openingKeyboardAfterShortReplyAndNearBottomDriftMovesToBottom() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 24))
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.composer.text = "Quick check"
        chat.debugSendComposer()
        await settle(chat, seconds: 0.4)
        session.deliverReply("All good on this end.")
        await settle(chat, seconds: 0.5) { chat.debugVisibleRowIds.contains { $0.hasPrefix("assistant-25") } }
        #expect(chat.debugVisibleRowIds.contains { $0.hasPrefix("assistant-25") })
        #expect(!chat.holdingAnchorForTests)

        // Stop 44 pt short of the bottom (the actions row's height).
        chat.debugScroll(by: 44)
        #expect(!chat.followingForTests && !chat.isAtBottomForTests)

        await raiseKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests, "opening the keyboard near the bottom snaps cleanly to the newest end")
        #expect(chat.followingForTests)
    }

    /// Manually scrolling away from a held long reply clears the hold: stopping near the bottom lets the rising
    /// keyboard snap to the end, and scrolling further up still shifts the visible messages up with the keyboard.
    @Test func manualScrollAwayFromHeldLongReplyUnblocksKeyboardMovement() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 24))
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.composer.text = "Give me the full breakdown."
        chat.debugSendComposer()
        await settle(chat, seconds: 0.4)
        let longReply = (1...45).map { "Section \($0): detailed notes covering item \($0) in full." }.joined(separator: "\n")
        session.deliverReply(longReply)
        await settle(chat, seconds: 1.0) { chat.holdingAnchorForTests }
        #expect(chat.holdingAnchorForTests && !chat.followingForTests)

        // Simulate the reader manually dragging to read earlier history (400 pt above bottom).
        let table = chat.tableViewForTests
        chat.scrollViewWillBeginDragging(table)
        #expect(!chat.holdingAnchorForTests, "dragging away from a held reply releases the hold")
        chat.debugScroll(by: 400 - chat.distanceFromBottomForTests)
        chat.scrollViewDidEndDragging(table, willDecelerate: false)

        await raiseKeyboard(chat, lift: lift)
        #expect(abs(chat.distanceFromBottomForTests - 400) < 4,
                "messages above the composer lift with the keyboard instead of getting covered behind it (\(chat.distanceFromBottomForTests))")

        // Now lower, scroll down to 40 pt from bottom (last text visible, actions row below fold), and reopen keyboard.
        await lowerKeyboard(chat, lift: lift)
        chat.scrollViewWillBeginDragging(table)
        chat.debugScroll(by: 40 - chat.distanceFromBottomForTests)
        chat.scrollViewDidEndDragging(table, willDecelerate: false)

        await raiseKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests && chat.followingForTests,
                "opening the keyboard after reading down to the end of a long reply moves cleanly to the bottom")
    }

    /// Opening a chat from a notification sets a 12-second reply-landing window. Tapping the composer within that
    /// window must end the landing hold instead of letting `landOnReplyIfAsked` yank the chat upward when the keyboard
    /// reduces the viewport height.
    @Test func openingKeyboardDuringNotificationLandingWindowStaysAtBottom() async throws {
        var history = makeHistory(count: 16)
        let mediumReply = (1...11).map { "Reply line \($0): short line." }.joined(separator: "\n")
        history.append(ChatMessage(id: "latest-reply", role: .assistant, parts: [.text(mediumReply)], timestamp: Date(), rowId: 99))
        let session = KeyboardScrollTestSession(messages: history)
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.landOnNewestReply()
        await settle(chat, seconds: 0.2)
        #expect(chat.isAtBottomForTests && chat.followingForTests, "reply fits on screen before keyboard opens")

        await raiseKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests, "opening the keyboard within the landing window stays at the bottom")
        #expect(chat.followingForTests)
        #expect(!chat.holdingAnchorForTests)
    }

    /// On a short-to-medium chat that fits with the keyboard down but scrolls with the keyboard up, scrolling up while
    /// the keyboard is up and then dismissing the keyboard must clamp cleanly to the bottom and resume following.
    @Test func closingKeyboardOnShortChatClampsAndResumesFollowing() async throws {
        let shortMessages = (0..<6).map { i in
            ChatMessage(id: "short-\(i)", role: i % 2 == 0 ? .user : .assistant,
                        parts: [.text("Short exchange message \(i) with a couple of words.")],
                        timestamp: Date(timeIntervalSince1970: 1_790_000_000 + Double(i) * 60), rowId: i + 1)
        }
        let session = KeyboardScrollTestSession(messages: shortMessages)
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        await raiseKeyboard(chat, lift: lift)
        chat.debugScroll(by: 120)
        #expect(!chat.followingForTests)

        await lowerKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests, "closing the keyboard on a short chat clamps cleanly to the bottom")
        #expect(chat.followingForTests, "following resumes once the entire chat is back at the bottom")

        await raiseKeyboard(chat, lift: lift)
        #expect(chat.isAtBottomForTests && chat.followingForTests)
    }

    /// Spec 06 §4.3 / §5.3: while a genuinely tall reply is actively held at the top bar and the reader has not
    /// scrolled, opening the keyboard keeps the held reply's top in place under the bar.
    @Test func openingKeyboardKeepsActivelyHeldTallReplyPinnedAtBar() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 20))
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.composer.text = "Write a long report."
        chat.debugSendComposer()
        await settle(chat, seconds: 0.4)
        let tallReply = (1...45).map { "Paragraph \($0): keeping this reply taller than the full screen." }.joined(separator: "\n")
        session.deliverReply(tallReply)
        await settle(chat, seconds: 1.0) { chat.holdingAnchorForTests }
        #expect(chat.holdingAnchorForTests && !chat.followingForTests)

        let topBefore = try #require(chat.debugAnchorRowTop)
        await raiseKeyboard(chat, lift: lift)
        let topAfter = try #require(chat.debugAnchorRowTop)
        #expect(abs(topAfter - topBefore) < 2, "an actively held tall reply stays pinned at the bar (\(topBefore) -> \(topAfter))")
        #expect(chat.holdingAnchorForTests)
    }

    /// Even when a newly arrived reply overflows the viewport by less than the 80 pt near-bottom snap distance, an
    /// active top hold (`holdingAnchor == true`) keeps the reply's top pinned under the bar when opening the keyboard.
    @Test func openingKeyboardKeepsBarelyOverflowingHeldReplyPinnedAtBar() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 20))
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.composer.text = "Give me a medium-long list."
        chat.debugSendComposer()
        await settle(chat, seconds: 0.4)
        // Overflows the compact (~635 pt) keyboard-down viewport by < 80 pt.
        let barelyTallReply = (1...27).map { "Item \($0): short status line." }.joined(separator: "\n")
        session.deliverReply(barelyTallReply)
        await settle(chat, seconds: 1.0) { chat.holdingAnchorForTests }
        #expect(chat.holdingAnchorForTests && !chat.followingForTests)
        #expect(chat.distanceFromBottomForTests < 80, "verify this exercises the <80 pt overflow edge case (\(chat.distanceFromBottomForTests))")

        let topBefore = try #require(chat.debugAnchorRowTop)
        await raiseKeyboard(chat, lift: lift)
        let topAfter = try #require(chat.debugAnchorRowTop)
        #expect(abs(topAfter - topBefore) < 2, "a barely-overflowing held reply stays pinned at the bar (\(topBefore) -> \(topAfter))")
        #expect(chat.holdingAnchorForTests)
    }

    /// When an expanded activity shelf card shrinks its max height as the keyboard rises, `activity.layoutChanged()`
    /// must not swallow the keyboard's inset increase via `shelfChanging`.
    @Test func openingKeyboardWithExpandedActivityShelfMovesToBottom() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 24))
        let now = Date().timeIntervalSince1970
        session.activity.subagents = (1...6).map { i in
            SubagentProgress(id: "helper-\(i)", goal: "Run sample check \(i)", status: .running,
                             taskCount: 6, taskIndex: i - 1, startedAt: now - 10, updatedAt: now)
        }
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.activity.shelf.onToggle?()
        chat.activity.shelf.pieces[.subagents]?.onToggle?()
        await settle(chat, seconds: 0.25)
        let shelfBefore = chat.activity.shelf.bounds.height
        #expect(shelfBefore > 100, "expanded activity card is tall enough to shrink when the keyboard opens")

        // Slightly off bottom (40 pt) with an expanded shelf card that will shrink on keyboard rise.
        chat.debugScroll(by: 40)
        #expect(!chat.followingForTests && !chat.isAtBottomForTests)

        await raiseKeyboard(chat, lift: lift)
        #expect(chat.activity.shelf.bounds.height < shelfBefore, "shelf card shrinks to fit above the keyboard")
        #expect(chat.isAtBottomForTests && chat.followingForTests,
                "keyboard rise still moves the chat to the bottom instead of being swallowed by shelfChanging")
    }

    /// Opening Find raises the keyboard for searching, not for replying at the bottom, so it must not snap a scrolled
    /// reader to the bottom.
    @Test func openingFindBarDoesNotSnapNearBottomReaderToBottom() async throws {
        let session = KeyboardScrollTestSession(messages: makeHistory(count: 24))
        let (chat, window, lift) = try await open(session)
        defer { window.isHidden = true; window.rootViewController = nil }

        chat.debugScroll(by: 44)
        #expect(!chat.followingForTests && !chat.isAtBottomForTests)

        chat.showFind()
        await settle(chat, seconds: 0.2)
        await raiseKeyboard(chat, lift: lift, focusComposer: false)
        #expect(!chat.followingForTests, "Find taking the keyboard does not force following")
        #expect(chat.distanceFromBottomForTests > 30, "Find keeps the reader's position instead of snapping to bottom")
    }
}
