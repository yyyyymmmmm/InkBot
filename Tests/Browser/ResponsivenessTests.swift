import Foundation
import Testing
import WebKit
@testable import InkBot

@MainActor
struct ResponsivenessTests {
    @Test func discoveryWakesOnCreationAndReconnectNotRepeatedLists() {
        let changed = BrowserViewerController.discoveryChanged
        #expect(changed(true, true, ["bot"], []))
        #expect(changed(true, false, [], []))
        #expect(!changed(true, true, ["bot"], ["bot"]))
        #expect(!changed(false, true, [], ["bot"]))
    }

    @Test func advancingSnapshotGenerationCancelsOnlyThatSession() {
        let path = "/page-\(UUID().uuidString).html"
        let first = MediaContext(accountId: MediaContext.demoAccount, profile: "otto", storedSessionId: "first-\(path)")
        let second = MediaContext(accountId: first.accountId, profile: first.profile, storedSessionId: "other-\(path)")
        let snapshots = PageSnapshots.shared
        let traits = HTMLPageSheet.pageTraits(dark: false)
        var cancelled: [String] = []
        for context in [first, second] {
            snapshots.pictureResult(path: path, name: "page.html", context: context, traits: traits) { result in
                if case .cancelled = result { cancelled.append(context.storedSessionId ?? "") }
            }
        }
        snapshots.freshen(first)
        #expect(cancelled == [first.storedSessionId!])
        snapshots.freshen(second)
        #expect(cancelled == [first.storedSessionId!, second.storedSessionId!])
    }

    @Test func sameDocumentRequiresTheExpectedHistoryItem() {
        let first = URL(string: "https://example.org/#first")!
        let second = URL(string: "https://example.org/#second")!
        let matches = PreviewTabController.matchesHistoryChange
        #expect(matches(second, second, false, true))
        #expect(!matches(first, second, false, true))
        #expect(!matches(second, second, true, true))
        #expect(!matches(second, second, false, false))
        #expect(!matches(nil, nil, false, true))
    }

    @Test func callbackBeforePollSleepIsNotLost() async {
        let wake = McpSignIn.PollWake()
        wake.signal()
        let start = ContinuousClock.now
        await wake.wait(for: .seconds(2))
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}