import Testing
import UserNotifications
@testable import InkBot

@MainActor @Suite struct DeviceLockTests {
    @Test func offDoesNotCoverOrPrompt() {
        var state = DeviceLockSession(delay: nil)
        #expect(!state.covered)
        state.background()
        let ask = state.activate()
        #expect(!ask && !state.covered)
    }

    @Test func coldLaunchAndCancellationDoNotLoop() {
        for delay in DeviceLockDelay.allCases {
            var state = DeviceLockSession(delay: delay)
            #expect(state.covered)
            let ask = state.activate()
            #expect(ask && state.locked && state.covered)
            state.resign()
            let again = state.activate()
            #expect(!again && state.covered)
            let unlocked = state.unlock(generation: state.generation)
            #expect(unlocked && !state.covered)
            state.resign()
            #expect(state.covered)
            let afterSystemDialog = state.activate()
            #expect(!afterSystemDialog && !state.covered)
        }
    }

    @Test func foregroundBoundaryUsesTimeInBackground() {
        for delay in DeviceLockDelay.allCases {
            var state = DeviceLockSession(delay: nil)
            let start = ContinuousClock.now
            _ = state.activate(at: start)
            state.setAuthenticated(delay)
            state.resign()
            #expect(state.covered)
            if delay != .immediately {
                state.background(at: start)
                let early = state.activate(at: start + .seconds(delay.rawValue) - .milliseconds(1))
                #expect(!early && !state.covered)
            }
            let left = start + .seconds(4000)
            state.background(at: left)
            #expect(state.covered)
            let onTime = state.activate(at: left + .seconds(delay.rawValue))
            #expect(onTime && state.covered)
        }
    }

    @Test func staleAuthenticationCannotOpenNextForeground() {
        var state = DeviceLockSession(delay: .hour)
        _ = state.activate()
        let challenge = state.generation
        state.resign()
        state.background()
        let oldSuccess = state.unlock(generation: challenge)
        let retry = state.activate()
        #expect(!oldSuccess && retry && state.covered)
        state.resign()
        let success = state.unlock(generation: state.generation)
        #expect(success && state.covered)
        let ask = state.activate()
        #expect(!ask && !state.covered)
    }

    @Test func lockDisablesActionsForLocalAndRemoteApprovals() {
        let original = NotificationHub.categories()
        let locked = NotificationHub.categories(locked: true)
        #expect(original.count == 2)
        #expect(original.allSatisfy { $0.actions.map(\.identifier) == ["approve", "deny"] })
        #expect(locked.map(\.identifier) == original.map(\.identifier))
        #expect(locked.allSatisfy { $0.actions.isEmpty })
    }

    @Test func availableOfflineAndSearchable() {
        guard !DeviceWord.isMac else { return }
        #expect(SettingsDestination(storageKey: "device-lock") == .deviceLock)
        for claw in [false, true] {
            for online in [false, true] {
                let directory = SettingsDirectory(openClaw: claw, connected: online, hasConfig: online)
                #expect(directory.groups.contains { $0.items.first == .deviceLock })
                let index = claw ? SettingsSearch.openClawIndex(connected: online) : SettingsSearch.index()
                for term in ["Face ID", "应用锁", "指纹"] {
                    #expect(SettingsSearch.results(term, in: index).first?.target == .root("device-lock"))
                }
            }
        }
    }
}
