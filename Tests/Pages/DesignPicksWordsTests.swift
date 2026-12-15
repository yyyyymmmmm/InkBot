// Owner 2026-11-10 (design picks 14, 23, 24): the short points and lines that replaced paragraphs.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite struct DesignPicksWordsTests {
    /// [terminal-points] The risk leads; the unlock line is there only when an unlock is asked.
    @Test func theTerminalsRiskLeadsAndTheUnlockLineIsOptional() {
        let locked = TerminalConsentWords.points(unlock: "Face ID")
        #expect(locked.count == 3)
        #expect(locked.first?.warning == true)
        #expect(locked.last?.lead == "Face ID is asked")
        #expect(TerminalConsentWords.points(unlock: nil).count == 2)
    }

    @Test func navigationUsesTheDeviceName() {
        #expect(SettingsWords.tabsPageTitle(mac: false) == String(localized: "Bottom Navigation"))
        #expect(SettingsWords.tabsPageTitle(mac: true) == String(localized: "Sidebar"))
    }
}
