import Testing
import UIKit
@testable import InkBot

@MainActor @Suite struct SwipeMotionTests {
    @Test func stopAndCompactLayout() {
        #expect(SwipeMotion.width(0, in: 390) == 0)
        #expect(SwipeMotion.width(1, in: 390) == 98)
        #expect(SwipeMotion.width(2, in: 390) == 184)
        #expect(SwipeMotion.width(2, in: 150) == 120)
        let closed = SwipeMotion.Frame()
        #expect(closed.pills(count: 2, stop: 184).allSatisfy { $0.alpha == 0 })
        let first = SwipeMotion.Frame(pull: .init(x: 40)).pills(count: 2, stop: 184)
        #expect(first[0].width == 0 && first[1].width == 30)
        #expect(first[1].text == 0)
        let full = SwipeMotion.Frame(pull: .init(x: 184)).pills(count: 2, stop: 184)
        #expect(full[0].width == 80 && full[1].width == 88)
        #expect(full[0].offset == 12 && full[1].offset == 98)
        #expect(full.allSatisfy { $0.text == 1 && $0.height(1) < $0.height(0) })
    }

    @Test func releaseDependsOnSpeedAndDistance() {
        #expect(!SwipeMotion.Motion(x: 88).shouldOpen)
        #expect(SwipeMotion.Motion(x: 89).shouldOpen)
        #expect(SwipeMotion.Motion(x: 30, v: 600).shouldOpen)
        #expect(!SwipeMotion.Motion(x: 180, v: -900).shouldOpen)
        let fast = SwipeMotion.Motion(x: 214, v: 400).resisted
        #expect(fast.x == 199 && fast.v == 100)
        #expect(fast.fingerPosition == 214)
        #expect(fast.released(0, open: true) == fast)
        // The near-stop spring is still decaying just before the player parks it.
        #expect(abs(fast.released(1.24, open: true).x - 184) < 0.001)
        #expect(fast.released(1.3, open: true) == .init(x: 184))
        #expect(fast.released(1.25, open: false) == .init())
    }

    @Test func interruptedDragAndReuse() {
        let player = SwipePlayer()
        defer { player.reset() }
        player.begin(stop: 98)
        player.drag(49, velocity: 0, ended: false)
        #expect(abs(player.frame.pull.x - 92) < 0.01)
        player.begin(stop: 98)
        player.drag(-14, velocity: -50, ended: false)
        #expect(abs(player.frame.distance(stop: 98) - 35) < 0.01)
        player.reset()
        player.drag(200, velocity: 900, ended: true)
        #expect(!player.isOpen && player.frame == .init())
    }

    @Test func receiptAndUndoMilestones() {
        let start = SwipeReceiptPhase(age: 0)
        #expect(start.check == 0 && start.title == 0 && start.status == 0)
        let confirmed = SwipeReceiptPhase(age: 0.3)
        #expect(confirmed.check == 1 && confirmed.title == 1)
        #expect(SwipeReceiptPhase(age: 0.82).flight == 0)
        #expect(SwipeReceiptPhase(age: 1.24).flight == 1)
        #expect(SwipeReceiptPhase(age: 6, undo: 0.055).back == 0)
        #expect(SwipeReceiptPhase(age: 6, undo: 0.475).back == 1)
        #expect(SwipeReceiptPhase(age: 6, undo: 0.56).opacity == 0)
        #expect(SwipeReceiptPhase(age: 6, undo: 1.4).echo == 0)
    }

    @Test func missingHostAndUnmarkedActionsStillInvokeExactlyOnce() {
        let row = UIView()
        let action = UIContextualAction(style: .normal, title: "Example") { _, _, finish in finish(true) }
        var count = 0
        for name: String? in [nil, "Done"] {
            action.swipeReceiptTitle = name
            #expect(action.swipeReceiptTitle == name)
            SwipeReceipt.perform(from: row, action: action, buttonFrame: .zero, index: 0, count: 1) { count += 1 }
        }
        #expect(count == 2)
        #expect(row.subviews.isEmpty)
    }

    @Test func receiptRequiresANewUndoAndReleasesItsHoldWhenInterrupted() throws {
        let controller = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let list = UIScrollView(frame: controller.view.bounds)
        controller.view.addSubview(list)
        let row = UIView(frame: CGRect(x: 0, y: 160, width: 390, height: 68))
        list.addSubview(row)
        let button = CGRect(x: 298, y: 11, width: 80, height: 46)
        func run(_ action: () -> Void) {
            SwipeReceipt.perform(from: row, title: "Done", color: InkBotPalette.actionBlue,
                                 buttonFrame: button, index: 0, count: 2, invoke: action)
        }
        let old = try #require(UndoPill.show(label: "Previous", in: controller) {})
        run {}
        #expect(old.swipeReceipt == nil)
        old.dismiss(animated: false)
        var next: InkBotToast?
        run { next = UndoPill.show(label: "Changed", in: controller) {} }
        let toast = try #require(next)
        defer { toast.dismiss(animated: false) }
        if SwipeMotion.enabled && !row.traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            let receipt = try #require(toast.swipeReceipt)
            #expect(receipt.superview === controller.view)
            #expect(!toast.isUserInteractionEnabled)
            receipt.cancel()
            #expect(receipt.superview == nil)
            #expect(toast.swipeDock?.alpha == 1)
        }
        #expect(toast.isUserInteractionEnabled)
    }

    @Test func receiptTimeDoesNotConsumeTheUndoWindow() {
        let now = Date()
        var clock = UndoPillClock(duration: 8, accessibilitySize: false)
        _ = clock.resume(now: now)
        clock.hold(.swipeFlight, now: now)
        clock.hold(.finger, now: now.addingTimeInterval(1))
        let waiting = clock.release(.swipeFlight, now: now.addingTimeInterval(1.25))
        #expect(waiting == nil)
        let remaining = clock.release(.finger, now: now.addingTimeInterval(2))
        #expect(remaining == 8)
    }
}
