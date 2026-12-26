// Haptics at the places the 2026-11-11 pass filled in (owner: "We don't have Taptic feedback in every place that it
// needs to be"). Each test is synchronous on the main actor, so no other test's cue can land in its sink.

import Testing
import UIKit
@testable import InkBot

@MainActor @Suite struct HapticsPlacesTests {
    /// Runs `body` with the switch on and every cue recorded; gives back what played.
    private func heard(_ body: () -> Void) -> [Haptics.Kind] {
        let before = UserDefaults.standard.object(forKey: Haptics.key)
        let oldSink = Haptics.sink
        defer {
            Haptics.sink = oldSink
            if let before { UserDefaults.standard.set(before, forKey: Haptics.key) } else { UserDefaults.standard.removeObject(forKey: Haptics.key) }
        }
        UserDefaults.standard.removeObject(forKey: Haptics.key)
        var cues: [Haptics.Kind] = []
        Haptics.sink = { cues.append($0) }
        body()
        return cues
    }

    private func buttons(in view: UIView) -> [UIButton] {
        if let button = view as? UIButton { return [button] }
        return view.subviews.flatMap(buttons)
    }

    @Test func settingsNavigationTapsOncePerPushAndBack() throws {
        let root = UIViewController()
        let staged = UIViewController()
        let navigation = UINavigationController(rootViewController: root)
        navigation.setViewControllers([root, staged], animated: false)
        let feedback = SettingsNavigationFeedback()
        feedback.attach(to: navigation)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let detail = UIViewController()
        defer { window.isHidden = true }
        let cues = heard {
            window.rootViewController = navigation
            window.isHidden = false
            window.layoutIfNeeded()
            feedback.navigationController(navigation, didShow: staged, animated: true)
            navigation.pushViewController(detail, animated: false)
            navigation.view.layoutIfNeeded()
            navigation.popViewController(animated: false)
            navigation.view.layoutIfNeeded()
        }
        #expect(cues == [.soft, .soft])
    }

    @Test func settingsPopTapsAtStartAndNeverAgainOnCancellation() {
        let root = UIViewController()
        let navigation = UINavigationController(rootViewController: root)
        let feedback = SettingsNavigationFeedback()
        feedback.attach(to: navigation)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let page = UIViewController()
        let cues = heard {
            feedback.navigationController(navigation, willShow: page, animated: true)
            feedback.navigationController(navigation, didShow: page, animated: true)
            // A gesture already started the pop. Returning to the original page adds no second tap.
            feedback.navigationController(navigation, willShow: root, animated: true)
            feedback.navigationController(navigation, didShow: page, animated: true)
            feedback.navigationController(navigation, willShow: root, animated: true)
            feedback.navigationController(navigation, didShow: root, animated: true)
            UserDefaults.standard.set(false, forKey: Haptics.key)
            feedback.navigationController(navigation, willShow: page, animated: true)
            feedback.navigationController(navigation, didShow: page, animated: true)
        }
        #expect(cues == [.soft, .soft, .soft])
    }

    @Test func settingsSelectionAndAutomaticReturnShareACue() {
        let cues = heard {
            Haptics.play(.selection)
            Haptics.settingsTransition()
        }
        #expect(cues == [.selection])
    }

    @Test func drawerCommitsOneLightTapPerChange() {
        var drawer = InkBotDrawerFeedback()
        let cues = heard {
            drawer.commit(open: false, phone: true) // cancelled opening pan
            drawer.commit(open: true, phone: true)
            drawer.commit(open: true, phone: true)  // cancelled closing pan
            drawer.commit(open: false, phone: true) // menu selection
            drawer.commit(open: false, phone: true) // its reveal animation
        }
        #expect(cues == [.light, .light])
    }

    @Test func drawerFeedbackStaysLocalAndHonorsTheHapticsSwitch() {
        var drawer = InkBotDrawerFeedback()
        let cues = heard {
            drawer.commit(open: true, phone: false)
            drawer.commit(open: false, phone: false)
            UserDefaults.standard.set(false, forKey: Haptics.key)
            drawer.commit(open: true, phone: true)
            drawer.commit(open: false, phone: true)
        }
        #expect(cues.isEmpty)
    }

    /// The Undo pill's Undo: a light tap once, then nothing for a second press while it fades.
    @Test func undoTapsOnce() {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var undone = 0
        let cues = heard {
            let pill = UndoPill.show(label: "Hidden", in: host) { undone += 1 }
            let undo = pill.flatMap { buttons(in: $0).first { !$0.isHidden } }
            #expect(undo != nil)
            undo?.sendActions(for: .primaryActionTriggered)
            undo?.sendActions(for: .primaryActionTriggered)
        }
        #expect(undone == 1)
        #expect(cues == [.light])
    }

    /// The tab bar at the foot (owner 2026-11-11): every tap ticks once, a second tap of the tab on show too. The system
    /// bar's tick plays only while it is the bar on show, so a pick on the app's own bar never ticks twice.
    @Test func tabBarTapsTickOnce() {
        #expect(MainTabController.systemBarTicks(barHidden: false, ownBar: false))
        #expect(!MainTabController.systemBarTicks(barHidden: true, ownBar: false), "the app's own bar plays its own")
        #expect(!MainTabController.systemBarTicks(barHidden: false, ownBar: true))
        let host = UITabBarController()
        host.viewControllers = [UIViewController(), UIViewController(), UIViewController()]
        host.selectedIndex = 0
        let cues = heard {
            DesktopTabBar.select(1, in: host, animated: false)   // another tab
            DesktopTabBar.select(1, in: host, animated: false)   // the same tab again (back to its top)
        }
        #expect(host.selectedIndex == 1)
        #expect(cues == [.selection, .selection])
    }

    /// Every way a Connect Apps sign-in fails gives the error tap with its red line, once.
    @Test func aFailedConnectTapsAnError() {
        let connect = ComposioConnect()
        let cues = heard {
            connect.outcome = nil
            connect.outcome = .failed("The sign-in was declined.")
            connect.outcome = .failed("The sign-in was declined.")   // the same line set again: no second tap
            connect.outcome = .unfinished
            connect.outcome = .connected   // success plays its own where the account turns active
        }
        #expect(cues == [.error])
    }
}
