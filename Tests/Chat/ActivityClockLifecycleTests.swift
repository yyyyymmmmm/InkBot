import Foundation
import Testing
import UIKit
@testable import InkBot

@MainActor
@Suite("ActivityClock and ChatActivityController lifecycle", .serialized)
struct ActivityClockLifecycleTests {
    #if targetEnvironment(macCatalyst)
    @Test func macInlineWorkDismissesOnceWithoutStoppingOrChangingPlanFold() throws {
        let session = ActivityLifecycleSession()
        session.messages = [ChatMessage(id: "request", role: .user, parts: [.text("Check the sample")], timestamp: nil, rowId: nil)]
        session.activity.liveTodos = [TodoItem(id: "check", content: "Check sample", status: .inProgress)]
        let chat = ChatViewController(session: session)
        let row = try #require(chat.rows.first { $0.messageId == "waiting" })
        guard case .toolRun(let run) = row.kind else { Issue.record("Expected a provisional work line"); return }
        let plan = try #require(run.line?.plan)
        chat.chatCellToggle(rowId: row.id)
        chat.chatCellTogglePlan(rowId: row.id)
        chat.view.frame = CGRect(x: 0, y: 0, width: 920, height: 760)
        chat.settleForInitialDisplay()
        chat.tableView.layoutIfNeeded()
        #expect(chat.hasExpandedInlineWork)
        #expect(chat.collapseInlineWorkIfNeeded())
        #expect(!chat.collapseInlineWorkIfNeeded())
        #expect(!chat.expanded.contains(plan.key))
        #expect(chat.expanded.contains(plan.foldKey))
        #expect(session.stopCount == 0)
    }

    @Test func macStandaloneHelperResultYieldsToExpandedShelf() throws {
        let session = ActivityLifecycleSession()
        session.isRunning = false
        session.messages = [ChatMessage(id: "report", role: .system, parts: [.text("Subagent Task Completed: Count samples")],
                                        timestamp: nil, rowId: 1, report: "Three samples counted.")]
        let chat = ChatViewController(session: session)
        let row = try #require(chat.rows.first { $0.id == "report|bg" })
        chat.chatCellToggle(rowId: row.id)
        chat.view.frame = CGRect(x: 0, y: 0, width: 920, height: 760)
        chat.settleForInitialDisplay()
        chat.activity.shelf.expanded = true
        #expect(!chat.collapseInlineWorkIfNeeded())
        #expect(chat.expanded.contains(row.id))
        chat.activity.shelf.expanded = false
        #expect(chat.collapseInlineWorkIfNeeded())
        #expect(!chat.expanded.contains(row.id))
    }

    @Test func macInlineWorkTapOnlyAcceptsTranscriptWhitespace() {
        let table = ChatTableView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), style: .plain)
        let point = CGPoint(x: 30, y: 16)
        #expect(InlineWorkTapGate.isBlank(table, at: point, in: table))
        let work = ChatToolCell(style: .default, reuseIdentifier: nil)
        #expect(!InlineWorkTapGate.isBlank(work.contentView, at: point, in: table))
        let cell = ChatBaseCell(style: .default, reuseIdentifier: nil)
        cell.frame = CGRect(x: 0, y: 0, width: 600, height: 60)
        cell.layoutIfNeeded()
        table.addSubview(cell)
        let hit = cell.contentView.convert(point, to: table)
        #expect(InlineWorkTapGate.isBlank(cell.contentView, at: hit, in: table))
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 120, height: 32))
        cell.contentView.addSubview(label)
        #expect(!InlineWorkTapGate.isBlank(cell.contentView, at: hit, in: table))
        #expect(!InlineWorkTapGate.isBlank(UIButton(), at: hit, in: table))
        #expect(!InlineWorkTapGate.isBlank(UITextView(), at: hit, in: table))
    }
    #endif

    @Test func turnHistoryRespectsRequestBoundariesAndGatewayVisibility() {
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        let tool = ToolCall(id: "read", name: "read_file", title: "Read", argsText: nil, summary: nil,
                            state: .done, durationSeconds: 1)
        let first = ChatMessage(id: "a", role: .assistant, parts: [.tool(tool)], timestamp: nil, rowId: nil)
        let prompt = ChatMessage(id: "b", role: .user, parts: [.text("Next")], timestamp: nil, rowId: nil)
        session.messages = [first, prompt]
        #expect(chat.activity.turnHistoryAction() == nil)
        #expect(chat.activity.turnHistory(endingAt: first.id).steps.count == 1)
        let answer = ChatMessage(id: "c", role: .assistant, parts: [.reasoning("Plan")], timestamp: nil, rowId: nil)
        session.messages.append(answer)
        #expect(chat.activity.turnHistory(endingAt: nil).thought == "Plan")
        #expect(chat.activity.turnHistory(endingAt: nil).steps.isEmpty)
        #expect(chat.activity.turnHistoryAction()?.accessibilityIdentifier == "chat.more.turn-history")
        session.displayFlags.showReasoning = false
        #expect(chat.activity.turnHistoryAction() == nil)
        session.messages[2].parts.append(.tool(tool))
        session.displayFlags.toolProgressOff = true
        #expect(chat.activity.turnHistoryAction() == nil)
        var failure = tool
        failure.state = .failed
        session.messages[2].parts = [.tool(failure)]
        #expect(chat.activity.turnHistory(endingAt: nil).steps.first?.call.state == .failed)
        #expect(chat.activity.turnHistory(endingAt: "missing").isEmpty)
    }

    @Test func planPrecedesFirstReplyAndCoexistsWithSummary() {
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        session.messages = [ChatMessage(id: "prompt", role: .user, parts: [.text("Inspect")], timestamp: nil, rowId: nil)]
        session.displayFlags.toolProgressOff = true
        session.activity.liveTodos = [TodoItem(id: "task", content: "Inspect entries", status: .inProgress)]
        let early = chat.activity.turnHistory(endingAt: nil)
        #expect(early.plan == "Inspect entries")
        #expect(early.request == "prompt")
        #expect(early.running)
        #expect(early.thought == nil)
        #expect(chat.activity.turnHistoryAction() != nil)
        session.messages.append(ChatMessage(id: "response", role: .assistant, parts: [.reasoning("Compare totals")],
                                            timestamp: nil, rowId: nil))
        let both = chat.activity.turnHistory(endingAt: "response")
        #expect(both.plan == early.plan)
        #expect(both.thought == "Compare totals")
        session.displayFlags.showReasoning = false
        let hidden = chat.activity.turnHistory(endingAt: nil)
        #expect(hidden.plan == early.plan)
        #expect(hidden.thought == nil)
        session.isRunning = false
        #expect(chat.activity.turnHistory(endingAt: nil).plan == nil)
    }

    @Test func planCountsConfirmedItemsAndStaysVisibleBesidePublicUpdates() throws {
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        session.messages = [ChatMessage(id: "request", role: .user, parts: [.text("Review the sample")], timestamp: nil, rowId: nil)]
        session.activity.liveTodos = [
            TodoItem(id: "read", content: "Read sample", status: .completed),
            TodoItem(id: "skip", content: "Skipped task", status: .cancelled),
            TodoItem(id: "compare", content: "Compare totals", status: .inProgress),
            TodoItem(id: "write", content: "Write report", status: .pending),
        ]
        func lines(folding keys: Set<String> = []) -> [OneLineRow] {
            var input = ChatRowBuilder.Input(messages: session.messages, isRunning: true, botName: "", expanded: keys)
            input.activity = chat.activity.rowsInput()
            return ChatRowBuilder.build(input).compactMap {
                if case .toolRun(let run) = $0.kind { return run.line }
                return nil
            }
        }
        let early = try #require(lines().first)
        let plan = try #require(early.plan)
        #expect(!plan.folded)
        #expect(TurnPlan.count(plan.items) == "1/4")
        let style = ChatStyleCache.shared.style(for: .large)
        let card = InlinePlanCard(frame: CGRect(x: 0, y: 0, width: 340, height: plan.height(width: 340, style: style)))
        card.update(plan, style: style)
        #expect(card.elements.count == 5)
        let previousRow = card.elements[2]
        #expect(previousRow.accessibilityIdentifier == "chat.plan.item.skip")
        let silent = ToolCall(id: "update", name: "todo", title: "Updating tasks", argsText: nil,
                              summary: nil, state: .done, durationSeconds: nil)
        session.messages.append(ChatMessage(id: "reply", role: .assistant, parts: [.text("I found the sample."), .tool(silent)],
                                            timestamp: nil, rowId: nil))
        let shown = lines()
        #expect(shown.count == 1)
        #expect(shown.first?.plan?.key == early.plan?.key)
        let folded = try #require(lines(folding: [plan.foldKey]).first?.plan)
        #expect(folded.folded && folded.heading == "Compare totals")
        card.update(folded, style: style)
        #expect(card.elements.count == 1)
        session.activity.liveTodos?[1].status = .completed
        let tick = try #require(lines(folding: [plan.foldKey]).first?.plan)
        #expect(tick.folded && TurnPlan.count(tick.items) == "2/4")
        card.update(tick, style: style)
        #expect(card.elements.count == 1 && card.header.accessibilityLabel == "Compare totals · 2/4")
        let reopened = try #require(lines().first?.plan)
        card.update(reopened, style: style)
        #expect(card.elements[2] === previousRow)
        let label = try #require(previousRow.subviews.compactMap { $0 as? UILabel }.first)
        #expect(label.attributedText?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) != nil)
        session.activity.liveTodos?[2].content = String(repeating: "测", count: 100)
        let wrapped = try #require(lines().first?.plan)
        #expect(wrapped.height(width: 340, style: style) > reopened.height(width: 340, style: style))
        session.activity.liveTodos?[2].status = .completed
        session.activity.liveTodos?[3].status = .completed
        #expect(chat.activity.rowsInput().planItems.isEmpty)
        #expect(chat.activity.rowsInput().turnPlan == nil)
        session.activity.liveTodos = nil
        #expect(lines().isEmpty)
    }

    @Test func helperFailuresAndUnconfirmedDispatchNeverCountAsCompleted() {
        let helpers = [SubagentStatus.running, .failed, .interrupted, .dispatched].enumerated().map { i, status in
            SubagentProgress(id: "helper-\(i)", goal: "Sample", status: status, taskCount: 1, taskIndex: 0,
                             startedAt: 1, updatedAt: 1)
        }
        let text = HelperStatusRows.Group.summary(helpers)
        #expect(text.contains(String(localized: "working")))
        #expect(text.contains(String(localized: "failed")))
        #expect(!text.contains(String(localized: "done")))
    }

    @Test func planSheetStartsClosedAndKeepsAnExplicitCollapseAcrossTicks() throws {
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        session.messages = [ChatMessage(id: "request", role: .user, parts: [.text("Review")], timestamp: nil, rowId: nil)]
        session.activity.liveTodos = (0..<6).map {
            TodoItem(id: "item-\($0)", content: "Item \($0)", status: $0 == 0 ? .inProgress : .pending)
        }
        let sheet = StepsListViewController(steps: [], live: true)
        sheet.apply(chat.activity.turnHistory(endingAt: nil))
        sheet.loadViewIfNeeded()
        sheet.view.frame = CGRect(x: 0, y: 0, width: 390, height: 640)
        sheet.view.layoutIfNeeded()
        func descendants(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        let header = try #require(sheet.tableView.tableHeaderView)
        let button = try #require(descendants(header).first { $0.accessibilityIdentifier == "steps.plan.title" } as? UIButton)
        #expect(!descendants(header).contains { $0 is TaskRowView })
        button.sendActions(for: .primaryActionTriggered)
        #expect(descendants(header).compactMap { $0 as? TaskRowView }.count == 6)
        #expect(button.configuration?.title?.contains("0/6") == true)
        var disclosures: [Bool] = []
        sheet.onPlanDisclosure = { disclosures.append($0) }
        button.sendActions(for: .primaryActionTriggered)
        session.activity.liveTodos?[4].status = .completed
        sheet.apply(chat.activity.turnHistory(endingAt: nil))
        #expect(button.configuration?.title?.contains("1/6") == true)
        #expect(!descendants(header).contains { $0 is TaskRowView })
        button.sendActions(for: .primaryActionTriggered)
        #expect(disclosures == [false, true])
        #expect(descendants(header).compactMap { $0 as? TaskRowView }.count == 5)
        #expect(descendants(header).contains { $0.accessibilityIdentifier == "steps.plan" && $0.accessibilityLabel?.contains("Item 0") == true })
    }

    @Test func answerMenuRecoversPublicProgressWithoutHiddenReasoning() {
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        let tool = ToolCall(id: "scan", name: "read_file", title: "Read", argsText: nil, summary: nil,
                            state: .done, durationSeconds: 1)
        session.isRunning = false
        session.displayFlags.showReasoning = false
        session.messages = [
            ChatMessage(id: "prompt", role: .user, parts: [.text("Inspect")], timestamp: nil, rowId: nil),
            ChatMessage(id: "response", role: .assistant, parts: [.reasoning("Hidden summary"),
                .text("<think>Hidden block</think>Checking totals"), .tool(tool), .text("Totals match")],
                        timestamp: nil, rowId: nil),
        ]
        let record = chat.activity.turnHistory(endingAt: "response")
        #expect(record.thought == nil)
        #expect(record.updates == ["Checking totals"])
        #expect(chat.activity.stepsMenuItem(forMessage: "response")?.title == String(localized: "Work process"))
        #expect(record.steps.count == 1)
        #expect(!record.running)

        var input = ChatRowBuilder.Input(messages: session.messages, isRunning: false, botName: "", expanded: [])
        input.activity.style = .rows
        let folded = ChatActivityController.history(in: session.messages[1...], flags: session.displayFlags, input: input)
        #expect(folded.thought == "Checking totals")
        #expect(folded.steps.count == 1)
    }

    @Test func splitReplyMenuIncludesOnlyItsOwnRequest() {
        let session = ActivityLifecycleSession()
        session.isRunning = false
        let chat = ChatViewController(session: session)
        func work(_ id: String) -> ChatMessage {
            let call = ToolCall(id: id, name: "terminal", title: "Run", argsText: nil, summary: nil,
                                state: .done, durationSeconds: 1)
            return ChatMessage(id: id, role: .assistant, parts: [.text(id), .tool(call)], timestamp: nil, rowId: nil)
        }
        session.messages = [work("prior"), ChatMessage(id: "u", role: .user, parts: [.text("Check")], timestamp: nil, rowId: nil),
                            work("first"), work("second"),
                            ChatMessage(id: "final", role: .assistant, parts: [.text("Result")], timestamp: nil, rowId: nil),
                            ChatMessage(id: "next", role: .user, parts: [.text("Next")], timestamp: nil, rowId: nil), work("later")]
        let record = chat.activity.turnHistory(endingAt: "final")
        #expect(record.steps.map(\.call.id) == ["first", "second"])
        #expect(record.updates == ["first", "second"])
        #expect(chat.activity.stepsMenuItem(forMessage: "final")?.accessibilityIdentifier == "message.work-process")
        #expect(chat.activity.stepsMenuItem(forMessage: "u") == nil)
    }

    @Test func workSheetKeepsStatusOnIndividualTools() {
        let call = ToolCall(id: "read", name: "read_file", title: "Read", argsText: nil, summary: nil,
                            state: .running, durationSeconds: nil)
        let step = StepsListViewController.Step(messageId: "response", call: call)
        let sheet = StepsListViewController(steps: [step], live: true)
        sheet.loadViewIfNeeded()
        #expect(sheet.navigationItem.subtitle == nil)
        #expect(StepLineCell.status(call) == String(localized: "Running"))

        var record = ChatActivityController.TurnHistory()
        record.steps = [step]
        record.steps[0].call.state = .failed
        record.running = true
        sheet.apply(record)
        #expect(sheet.navigationItem.subtitle == nil)
        #expect(StepLineCell.status(record.steps[0].call) == String(localized: "Failed"))
        record.running = false
        sheet.apply(record)
        #expect(sheet.navigationItem.subtitle == nil)
        #expect(sheet.tableView.numberOfRows(inSection: 0) == 1)
    }

    @Test func hiddenContinuationKeepsItsAnchorInTheEarlierTurn() {
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        session.messages = [
            ChatMessage(id: "prompt", role: .user, parts: [.text("Inspect")], timestamp: nil, rowId: nil),
            ChatMessage(id: "anchor", role: .assistant, parts: [.reasoning("Earlier")], timestamp: nil, rowId: nil),
        ]
        session.hiddenTurnAnchor = "anchor"
        session.activity.liveTodos = [TodoItem(id: "check", content: "Verify", status: .inProgress)]
        let pending = chat.activity.turnHistory(endingAt: nil)
        #expect(pending.thought == nil)
        #expect(pending.request == "anchor")
        #expect(pending.plan == "Verify")
        session.messages.append(ChatMessage(id: "continuation", role: .assistant, parts: [.reasoning("Current")],
                                            timestamp: nil, rowId: nil))
        let earlier = chat.activity.turnHistory(endingAt: "anchor")
        #expect(earlier.thought == "Earlier")
        #expect(earlier.request == "prompt")
        #expect(earlier.plan == nil)
        #expect(!earlier.running)
        let current = chat.activity.turnHistory(endingAt: nil)
        #expect(current.request == "anchor")
        #expect(current.thought == "Current")
        #expect(current.running)
    }

    private final class Subscriber {}

    @Test(arguments: [Head.defaultShapeHead(profile: "ivy"), Head.defaultMatrixHead(profile: "ivy")])
    func headerFaceFollowsLiveWorkInLowPowerMode(head: Head) async throws {
        let power = PowerState.shared
        let originalPower = power.override, originalThermal = power.thermalOverride
        defer {
            power.thermalOverride = originalThermal
            power.override = originalPower
        }
        power.thermalOverride = .nominal
        power.override = true
        let session = ActivityLifecycleSession()
        let chat = ChatViewController(session: session)
        let face = HeadView(side: 34)
        face.configure(head: head, follows: session.profile)
        chat.titleAccessoryView = face
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UINavigationController(rootViewController: chat)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()

        // Both styles animate their body on the first sublayer. Keyframes are built asynchronously.
        let body = try #require(face.layer.sublayers?.first)
        BotMoods.shared.started(session.profile)
        defer { BotMoods.shared.settle(session.profile) }
        try #require(face.chatHasLiveWork)
        if InkBotMotion.reduced {
            #expect(body.animation(forKey: "act") == nil)
            return
        }
        try #require(await waitUntil { body.animation(forKey: "act") != nil })
        let turn = try #require(body.animation(forKey: "act"))
        #expect(turn.repeatCount == .infinity)
        #expect(turn.preferredFrameRateRange.maximum == 30)
        power.override = false
        #expect(await waitUntil { body.animation(forKey: "act")?.preferredFrameRateRange.maximum == 60 })
        power.override = true
        #expect(await waitUntil { body.animation(forKey: "act")?.preferredFrameRateRange.maximum == 30 })

        let now = Date().timeIntervalSince1970
        session.activity.subagents = [
            SubagentProgress(id: "fixture-helper", goal: "Sort labels", status: .running,
                             taskCount: 1, taskIndex: 0, startedAt: now, updatedAt: now)
        ]
        session.onActivityChange?()
        session.isRunning = false
        chat.activity.stateChanged()
        BotMoods.shared.settle(session.profile)
        #expect(body.animation(forKey: "act") != nil, "The helper outlives the reply")

        power.thermalOverride = .serious
        #expect(body.animation(forKey: "act") == nil)
        func showsBitmap(_ layer: CALayer) -> Bool {
            !layer.isHidden && (layer.contents != nil || (layer.sublayers ?? []).contains(where: showsBitmap))
        }
        #expect(showsBitmap(body), "The animated outline must give way to the still face")
        power.thermalOverride = .nominal
        try #require(await waitUntil { body.animation(forKey: "act") != nil })
        session.activity.subagents[0].status = .completed
        session.onActivityChange?()
        #expect(body.animation(forKey: "act") == nil, "A finished helper can stay in the transcript without keeping the face moving")
    }

    @Test func headerFaceTracksBackgroundCommandsAfterTheReply() async throws {
        let harness = try ChatHarness()
        harness.setPage("24", rows: [])
        let session = harness.make()
        try #require(await harness.open())
        defer { session.stopObserving() }
        harness.client.onCall { method, _ in
            guard method == "process.list" else { return [:] }
            return ["processes": [["session_id": "job", "command": "sleep 10", "status": "running"]]]
        }
        let chat = ChatViewController(session: session)
        let face = HeadView(side: 34)
        face.configure(raw: session.head, profile: session.profile, follows: true)
        chat.titleAccessoryView = face
        chat.loadViewIfNeeded()
        #expect(!face.chatHasLiveWork)
        chat.activity.setAttached(true)
        defer { chat.activity.setAttached(false) }
        try #require(await waitUntil { face.chatHasLiveWork })

        // Returning to the chat refreshes the running commands immediately.
        chat.activity.setAttached(false)
        harness.client.onCall { _, _ in [:] }
        chat.activity.setAttached(true)
        #expect(await waitUntil { !face.chatHasLiveWork })
    }

    @Test func activityClockHoldsSubscribersWeaklyAndStopsTimerWhenEmpty() {
        let clock = ActivityClock()
        var ticks = 0
        weak var weakSubscriber: Subscriber?

        do {
            let subscriber = Subscriber()
            weakSubscriber = subscriber
            clock.subscribe(subscriber) { ticks += 1 }
            #expect(clock.isRunning)
            #expect(clock.subscriberCount == 1)

            clock.fireForTesting()
            #expect(ticks == 1)
        }

        #expect(weakSubscriber == nil, "ActivityClock must not strongly retain its subscriber")
        clock.fireForTesting()
        #expect(ticks == 1)
        #expect(clock.subscriberCount == 0)
        #expect(!clock.isRunning)
    }

    @Test func chatActivityControllerDeallocatesAfterClockSubscriptionAndSurvivesSettingsNotification() {
        let session = ActivityLifecycleSession()
        let now = Date().timeIntervalSince1970
        session.activity.subagents = [
            SubagentProgress(id: "fixture-helper-1", goal: "Check invented inventory", status: .running,
                             taskCount: 1, taskIndex: 0, startedAt: now - 5, updatedAt: now)
        ]

        weak var weakChat: ChatViewController?
        weak var weakActivity: ChatActivityController?

        autoreleasepool {
            let chat = ChatViewController(session: session)
            weakChat = chat
            weakActivity = chat.activity
            chat.loadViewIfNeeded()
            chat.activity.setAttached(true)
            chat.activity.shelf.onToggle?()
            if chat.activity.shelf.directDetailKind != .subagents {
                chat.activity.shelf.pieces[.subagents]?.onToggle?()
            }
            #expect(ActivityClock.shared.isRunning)
        }

        #expect(weakChat == nil, "ChatViewController should deallocate once dropped")
        #expect(weakActivity == nil, "ChatActivityController must not leak via ActivityClock")

        ActivityClock.shared.fireForTesting()
        NotificationCenter.default.post(name: ToolCallSettings.didChange, object: nil)
    }

    @Test func lingeringChatActivityControllerDoesNotTrapWhenChatDeallocatesBeforeSettingsNotification() {
        let session = ActivityLifecycleSession()
        weak var weakChat: ChatViewController?
        var lingering: ChatActivityController?

        autoreleasepool {
            let chat = ChatViewController(session: session)
            weakChat = chat
            chat.loadViewIfNeeded()
            lingering = chat.activity
        }

        #expect(weakChat == nil)
        #expect(lingering?.chat == nil)

        NotificationCenter.default.post(name: ToolCallSettings.didChange, object: nil)
        lingering?.updateShelf(animated: false)
        _ = lingering?.rowsInput()
    }

    @Test func detachingUnsubscribesFromActivityClock() {
        let session = ActivityLifecycleSession()
        let now = Date().timeIntervalSince1970
        session.activity.subagents = [
            SubagentProgress(id: "fixture-helper-2", goal: "Sort invented labels", status: .running,
                             taskCount: 1, taskIndex: 0, startedAt: now - 3, updatedAt: now)
        ]

        let baseline = ActivityClock.shared.subscriberCount
        let chat = ChatViewController(session: session)
        chat.loadViewIfNeeded()
        chat.activity.setAttached(true)
        chat.activity.shelf.onToggle?()
        if chat.activity.shelf.directDetailKind != .subagents {
            chat.activity.shelf.pieces[.subagents]?.onToggle?()
        }
        #expect(ActivityClock.shared.subscriberCount == baseline + 1)

        chat.activity.setAttached(false)
        #expect(ActivityClock.shared.subscriberCount == baseline)
    }
}

@MainActor
private final class ActivityLifecycleSession: ChatSessionModel, ChatActivityProviding {
    let title = "Invented lifecycle"
    let profile = "lifecycle-fixture"
    let head: JSONValue? = nil
    var messages: [ChatMessage] = []
    var isRunning = true
    var hasOlder = false
    var isLoadingOlder = false
    var connection: ConnectionState = .ready
    var statusText: String? = "Working"
    var onChange: ((ChatChange) -> Void)?
    var activity = ChatActivity()
    var onActivityChange: (() -> Void)?
    var liveStep: ToolLine? { nil }
    var statusIsWorking: Bool { true }
    var providerWait: String? { nil }
    var displayFlags = DisplayFlags()
    var activityStore: ActivityStore?
    var activityRuntimeId: String? { "fixture-runtime" }
    var hiddenTurnAnchor: String?
    var revealedSteps: Set<String> = []
    func start() {}
    func stopObserving() {}
    func loadOlder() {}
    func send(_ text: String) {}
    private(set) var stopCount = 0
    func stop() { stopCount += 1 }
    func sendHidden(_ text: String, display: String?) {}
    func reasoningSeconds(messageId: String) -> [Int: Double] { [:] }
    func setActivityVisible(_ visible: Bool, openSubagent: String?) {}
}
