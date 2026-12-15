import Testing
import UIKit
@testable import HermesHQNative

@MainActor
struct PageSnapshotRaceTests {
    private let context = MediaContext(accountId: "a|b", profile: "c", storedSessionId: "one")

    @Test func staleReadCannotPublishHeadOrDeletion() {
        let snapshots = PageSnapshots.shared
        let path = "/\(UUID()).html"
        let stale = snapshots.ticket(path, context)
        snapshots.freshen(context)
        #expect(!snapshots.publish(.missing, ticket: stale))
        #expect(!snapshots.isGone(path: path, context: context))
        #expect(!snapshots.publish(.network(URL(fileURLWithPath: path)), ticket: stale))
        #expect(snapshots.head(path: path, context: context) == nil)
    }

    @Test func fallbackIsScopedAndCannotReturnAfterDeletion() {
        let snapshots = PageSnapshots.shared
        let path = "/\(UUID()).html"
        let page = snapshots.ticket(path, context)
        let image = UIImage()
        snapshots.remember(image, page: page, theme: "light")
        snapshots.freshen(context)
        let next = snapshots.ticket(path, context)
        #expect(snapshots.fallback(next, theme: "light") === image)
        #expect(snapshots.fallback(next, theme: "dark") == nil)
        let other = MediaContext(accountId: "a", profile: "b|c", storedSessionId: "one")
        #expect(snapshots.fallback(snapshots.ticket(path, other), theme: "light") == nil)
        #expect(snapshots.publish(.missing, ticket: next))
        #expect(snapshots.fallback(next, theme: "light") == nil)
        let restored = snapshots.ticket(path, context)
        #expect(snapshots.publish(.network(URL(fileURLWithPath: path)), ticket: restored))
        #expect(snapshots.fallback(restored, theme: "light") == nil)
    }

    @Test func reusedWorkerRejectsLateReady() {
        let old = UUID(), current = UUID()
        #expect(!PageSnapshots.acceptsReady(old.uuidString, draw: current))
        #expect(!PageSnapshots.acceptsReady(true, draw: current))
        #expect(PageSnapshots.readyScript(draw: current).contains(current.uuidString))
        #expect(PageSnapshots.acceptsReady(current.uuidString, draw: current))
    }
}
