import Testing
import UIKit
@testable import InkBot

@MainActor @Suite("Chat work capsule", .serialized)
struct WorkCapsuleTests {
    private let items = [
        TodoItem(id: "a", content: "Collect", status: .completed),
        TodoItem(id: "b", content: "Review", status: .inProgress),
        TodoItem(id: "c", content: "Export", status: .pending),
    ]

    @Test func groupsAreIndependentAndZeroProgressHasAClock() {
        let capsule = WorkCapsule()
        capsule.update(items: [], helpers: [])
        #expect(capsule.isEmpty)
        capsule.update(items: Array(items.dropFirst()), helpers: [])
        #expect(capsule.progress.text == "0/2")
        #expect(!capsule.clock.isHidden && capsule.divider.isHidden)
        let zero = capsule.measure(maxWidth: 320)
        capsule.update(items: [items[0], items[1]], helpers: [])
        #expect(capsule.measure(maxWidth: 320) == zero)
        capsule.update(items: items, helpers: ["one", "two", "three"])
        #expect(capsule.progress.text == "1/3")
        #expect(!capsule.clock.isHidden && !capsule.divider.isHidden)
        #expect(capsule.colors["one"] == "sky" && capsule.colors["two"] == "coral")
        #expect(Set(capsule.colors.values).count == 3)
        let before = capsule.colors
        capsule.update(items: [items[0]], helpers: ["three", "one"])
        #expect(capsule.divider.isHidden && capsule.progress.isHidden)
        #expect(capsule.colors["one"] == before["one"] && capsule.colors["three"] == before["three"])
        capsule.update(items: [items[0]], helpers: [])
        #expect(capsule.isEmpty)
    }

    @Test func onlyExplicitCompletionKeepsTheFinishedCount() {
        let capsule = WorkCapsule()
        let done = (0..<4).map { TodoItem(id: "item-\($0)", content: "Review", status: .completed) }
        capsule.update(items: done, helpers: ["one"], tasksRunning: false, completed: true)
        #expect(capsule.progress.text == "4/4")
        #expect(!capsule.clock.isHidden && !capsule.divider.isHidden)
        #expect(capsule.clock.tintColor == ChatPalette.green)
        capsule.update(items: done, helpers: ["one"], tasksRunning: false)
        #expect(capsule.clock.isHidden && capsule.progress.isHidden && capsule.divider.isHidden)
        #expect(!capsule.isEmpty)
        capsule.update(items: [], helpers: [], completed: true)
        #expect(capsule.isEmpty)
    }

    @Test func needleAndRobotsFollowIndependentLifetimes() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let capsule = WorkCapsule()
        let helpers = ["one", "two", "three"]
        let pending = Array(items.dropFirst())
        capsule.update(items: pending, helpers: helpers)
        capsule.frame = CGRect(origin: .zero, size: capsule.measure(maxWidth: 320))
        capsule.layoutIfNeeded()
        let hand = try #require(capsule.clock.layer.sublayers?.first { $0 is CAShapeLayer })
        #expect(hand.animation(forKey: "turn") == nil)
        #expect(capsule.clock.bounds.size == CGSize(width: 20, height: 20))
        #expect(abs(hand.position.x - 11.35 * 20 / 24) < 0.001)
        #expect(abs(hand.position.y - 12.65 * 20 / 24) < 0.001)

        host.view.addSubview(capsule)
        capsule.layoutIfNeeded()
        func movingRobots() -> [UIView] { capsule.subviews.filter { $0.layer.animation(forKey: "lift") != nil } }
        if InkBotMotion.reduced {
            #expect(hand.animation(forKey: "turn") == nil && movingRobots().isEmpty)
            return
        }
        let turn = try #require(hand.animation(forKey: "turn") as? CABasicAnimation)
        #expect(turn.keyPath == "transform.rotation.z" && turn.duration == 1.8 && turn.repeatCount == .infinity)
        let robots = movingRobots()
        try #require(robots.count == 2)
        #expect(robots[0].layer.animation(forKey: "lift")?.timeOffset != robots[1].layer.animation(forKey: "lift")?.timeOffset)
        #expect(capsule.layer.mask == nil && capsule.progress.layer.mask == nil)
        #expect(capsule.clock.layer.animation(forKey: "turn") == nil)

        capsule.update(items: pending, helpers: helpers, tasksRunning: false)
        #expect(hand.animation(forKey: "turn") == nil && movingRobots().count == 2)
        capsule.update(items: pending, helpers: helpers, paused: true)
        #expect(hand.animation(forKey: "turn") == nil && movingRobots().isEmpty)
        #expect(robots.allSatisfy { $0.layer.mask == nil })
        capsule.update(items: pending, helpers: helpers)
        #expect(hand.animation(forKey: "turn") != nil && movingRobots().count == 2)
        capsule.isHidden = true
        #expect(hand.animation(forKey: "turn") == nil && movingRobots().isEmpty)
        capsule.isHidden = false
        #expect(hand.animation(forKey: "turn") != nil && movingRobots().count == 2)
        capsule.removeFromSuperview()
        #expect(hand.animation(forKey: "turn") == nil && movingRobots().isEmpty)
    }

    @Test func atMostTwoRobotsEvenOnWideScreens() {
        let capsule = WorkCapsule()
        for n in [1, 2, 3, 5, 10, 25] {
            capsule.update(items: items, helpers: (0..<n).map { "h\($0)" })
            let size = capsule.measure(maxWidth: 600)
            let suffix = capsule.subviews.compactMap { $0 as? UILabel }.first { $0.text?.hasPrefix("+") == true }
            #expect(suffix?.text == (n > 2 ? "+\(n - 2)" : nil))
            #expect(capsule.colors.count == n)
            #expect(size.width < 200)
        }
    }

    @Test func pixelRobotHasNoTileInEitherAppearance() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let image = try #require(WorkCapsule.image(color: "sky", traits: UITraitCollection(userInterfaceStyle: style)).cgImage)
            var rgba = [UInt8](repeating: 0, count: 22 * 22 * 4)
            try rgba.withUnsafeMutableBytes { buffer in
                let context = try #require(CGContext(data: buffer.baseAddress, width: 22, height: 22, bitsPerComponent: 8,
                    bytesPerRow: 22 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 22, height: 22))
            }
            #expect(rgba[11 * 22 * 4 + 3] == 0)
            #expect(rgba[(11 * 22 + 11) * 4 + 3] > 0)
        }
    }

    @Test func centeredAtNarrowWidthAndNoFootprintWhenEmpty() {
        let shelf = ActivityShelfView()
        shelf.summary = ActivityPill(entries: [.init(kind: .subagents, words: "Helpers", isRunning: true)])
        let piece = shelf.piece(.subagents) { ShelfPieceView(kind: .subagents, body: UIView()) }
        piece.setPresent(true, animated: false)
        shelf.pillCenterOffset = -32
        shelf.work.update(items: [], helpers: (0..<20).map { "h\($0)" })
        shelf.frame = CGRect(x: 0, y: 0, width: 224, height: shelf.height(for: 224))
        shelf.layoutIfNeeded()
        #expect(abs(shelf.summaryHeader.frame.midX - shelf.bounds.midX) <= 0.5)
        #expect(shelf.summaryHeader.frame.width <= shelf.bounds.width)
        #expect(shelf.work.subviews.compactMap { $0 as? UILabel }.contains { $0.text?.hasPrefix("+") == true })
        shelf.work.update(items: [], helpers: [])
        piece.setPresent(false, animated: false)
        #expect(shelf.height(for: 224) == 0)
    }

    @Test func planNeverReplacesTheLiveWorkLine() throws {
        let prompt = ChatMessage(id: "request", role: .user, parts: [.text("Review")], timestamp: nil, rowId: nil)
        var input = ChatRowBuilder.Input(messages: [prompt], isRunning: true, botName: "", expanded: [])
        input.activity.style = .line
        input.activity.turnPlan = TurnPlan.summary(items)
        input.activity.planItems = items
        let row = try #require(ChatRowBuilder.build(input).first { $0.messageId == "waiting" })
        let layout = TextLayout.layout(row, width: 340, style: ChatStyleCache.shared.style(for: .large))
        guard case .tool(let tool) = layout.content else { Issue.record("Expected live status"); return }
        #expect(tool.live && tool.rowFrame.height > 0)
        #expect(tool.planFrame == nil)
    }

    @Test func longSheetPlanStartsClosedAndScrollsWithinTheHeader() throws {
        let sheet = StepsListViewController(steps: [], live: true)
        var record = ChatActivityController.TurnHistory()
        record.plan = "Review"
        record.planItems = (0..<60).map { TodoItem(id: "item-\($0)", content: "Review \($0)", status: .pending) }
        sheet.apply(record)
        sheet.loadViewIfNeeded()
        sheet.view.frame = CGRect(x: 0, y: 0, width: 375, height: 630)
        sheet.view.layoutIfNeeded()
        let header = try #require(sheet.tableView.tableHeaderView)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants($0) } }
        let button = try #require(descendants(header).first { $0.accessibilityIdentifier == "steps.plan.title" } as? UIButton)
        #expect(button.configuration?.title?.contains("0/60") == true)
        #expect(!descendants(header).contains { $0 is TaskRowView })
        button.sendActions(for: .primaryActionTriggered)
        header.layoutIfNeeded()
        let scroll = try #require(descendants(header).first { $0.accessibilityIdentifier == "steps.plan.scroll" } as? UIScrollView)
        #expect(scroll.bounds.height > 0 && scroll.bounds.height <= dp(260))
        #expect(descendants(scroll).compactMap { $0 as? TaskRowView }.count == 60)
    }

    @Test func checklistDisclosureSurvivesProgressWithoutLosingRows() {
        let body = TasksBody()
        body.update(items, historical: false)
        #expect(body.orderedRows.map(\.isHidden) == [false, false, true])
        #expect(body.orderedRows.first?.accessibilityLabel?.contains("Review") == true)
        let revision = body.layoutRevision
        body.completedButton.sendActions(for: .touchUpInside)
        #expect(body.layoutRevision != revision)
        var next = items
        next[1].status = .completed
        body.update(next, historical: false)
        #expect(body.orderedRows.first?.accessibilityLabel?.contains("Export") == true)
        #expect(body.orderedRows.allSatisfy { !$0.isHidden })
        body.completedButton.sendActions(for: .touchUpInside)
        #expect(body.orderedRows.map(\.isHidden) == [false, true, true])
    }
}
