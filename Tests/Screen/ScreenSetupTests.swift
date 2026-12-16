import Foundation
import Testing
@testable import InkBot

struct ScreenSetupTests {
    @Test func clientDoesNotBundleAScreenInstaller() {
        for name in ["InkBotScreenSetup", "HermesHQScreenSetup", "hermes-hq-screen-setup"] {
            #expect(Bundle.main.url(forResource: name, withExtension: "zip") == nil)
        }
    }

    @Test func missingScreenStillOffersReadOnlyScreenshots() {
        let words = ScreenshotRules.heading(.unsupported, name: "Demo", host: .mac, blocker: nil)
        #expect(words.detail.contains("Demo"))
        #expect(!words.detail.contains("hermes-hq-screen"))
    }
}
