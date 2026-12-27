import Foundation
import Testing
@testable import InkBot

@MainActor @Suite struct SignInResponsivenessTests {
    private final class Driver: SignInDriving {
        var probes = 0
        var holdFirst = false
        var held: CheckedContinuation<SignInOptions, Never>?
        var started: CheckedContinuation<Void, Never>?

        func probe(_ address: String) async -> SignInOptions {
            probes += 1
            if holdFirst && probes == 1 {
                return await withCheckedContinuation {
                    held = $0
                    started?.resume()
                    started = nil
                }
            }
            return SignInOptions(reachable: true, offersNous: false, offersPassword: true)
        }
        func signInWithPassword(address: String, username: String, password: String) async throws {}
        func signInWithNous(address: String) async throws {}
    }

    @Test func typingWaitsButPasteAndReturnShareOneProbe() async {
        let driver = Driver()
        let model = SignInModel(driver: driver, onSignedIn: {})
        model.delay = .seconds(60)
        model.editAddress("h")
        #expect(model.probeTask == nil)
        model.editAddress("hq.example.org")
        model.ask()
        await model.probeTask?.value
        #expect(driver.probes == 1)
        model.editAccess("abc.access", secret: false)
        model.editAccess("token", secret: true)
        model.ask()
        await model.probeTask?.value
        #expect(driver.probes == 2)
    }

    @Test func oldAnswerCannotReplaceNewTokenResultAtSameAddress() async {
        let driver = Driver()
        driver.holdFirst = true
        let model = SignInModel(driver: driver, onSignedIn: {})
        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            driver.started = started
            model.editAddress("hq.example.org")
        }
        let old = model.probeTask
        guard let held = driver.held else { Issue.record("Missing initial probe"); return }
        model.editAccess("abc.access", secret: false)
        model.editAccess("token", secret: true)
        await model.probeTask?.value
        held.resume(returning: SignInOptions(reachable: true, offersNous: true, offersPassword: false))
        await old?.value
        #expect(model.ways == .password)
        #expect(model.waysAreCurrent)
    }
}
