import Foundation
import Testing
@testable import InkBot

@MainActor
struct InkSpaceIntelligenceTests {
    @MainActor private final class Probe {
        var calls: [InkSpaceIntelligence.Sample] = []
        var updates = 0
        var allowed = true
        var pause = false
        func classify(_ sample: InkSpaceIntelligence.Sample) async -> InkSpaceTopic? {
            calls.append(sample)
            while pause && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .route
        }
        func make() -> InkSpaceIntelligence {
            InkSpaceIntelligence(debounce: .zero, allowed: { self.allowed }, classify: { await self.classify($0) })
        }
    }

    @Test func structuredToolEvidencePrecedesTextAndIgnoresGenericPrimitives() {
        #expect(InkSpaceIntelligence.toolTopic(["terminal", "mcp__calendar__create_event"]) == .calendar)
        #expect(InkSpaceIntelligence.toolTopic(["gmail.send", "write_file"]) == .mail)
        #expect(InkSpaceIntelligence.toolTopic(["image_generate", "web_extract"]) == .image)
        #expect(InkSpaceIntelligence.toolTopic(["execute_code"]) == .code)
        #expect(InkSpaceIntelligence.toolTopic(["web_search"]) == .web)
        #expect(InkSpaceIntelligence.toolTopic(["terminal", "write_file", "todo", "myemail"]) == nil)
    }

    @Test func predictionsAreBoundedCoalescedAndScopedToOneAccountAndAgent() async {
        let probe = Probe()
        let engine = probe.make()
        let id = UUID().uuidString
        let longTitle = String(repeating: "?", count: 800)
        let detail = String(repeating: "怎样走 ", count: 300)
        for _ in 0..<10 {
            let initial = engine.topic(account: "one", profile: "a", id: id, title: longTitle, detail: detail) {
                probe.updates += 1
            }
            #expect(initial == .conversation)
        }
        let updated = await waitUntil { probe.updates == 1 }
        #expect(updated)
        #expect(probe.calls.count == 1)
        #expect(probe.calls.first?.title.count == 120)
        #expect(probe.calls.first?.summary?.count == 160)
        let another = probe.make()
        func lookup(_ account: String, _ profile: String, _ title: String) -> InkSpaceTopic {
            another.topic(account: account, profile: profile, id: id, title: title, detail: nil, infer: false) {}
        }
        #expect(lookup("one", "a", longTitle) == .route)
        #expect(lookup("two", "a", longTitle) == .conversation)
        #expect(lookup("one", "b", longTitle) == .conversation)
        #expect(lookup("one", "a", "新的主题") == .conversation)
    }

    @Test func cancellingAHiddenSpaceDiscardsLateAnswers() async {
        let probe = Probe()
        let engine = probe.make()
        let id = UUID().uuidString
        probe.pause = true
        _ = engine.topic(account: "one", profile: "a", id: id, title: "A", detail: nil) { probe.updates += 1 }
        let started = await waitUntil { probe.calls.count == 1 }
        #expect(started)
        engine.cancel()
        probe.pause = false
        _ = engine.topic(account: "one", profile: "a", id: id, title: "B", detail: nil) { probe.updates += 1 }
        let finished = await waitUntil { probe.updates == 1 }
        #expect(finished)
        let old = engine.topic(account: "one", profile: "a", id: id, title: "A", detail: nil, infer: false) {}
        #expect(old == .conversation)
        #expect(probe.calls.count == 2)
    }

    @Test func explicitToolsAndPowerSavingSkipModelWork() async {
        let probe = Probe()
        let engine = probe.make()
        let id = UUID().uuidString
        probe.allowed = false
        let hint = engine.topic(account: "one", profile: "a", id: id, title: "Fix code", detail: nil) {}
        #expect(hint == .code)
        probe.allowed = true
        let tool = engine.topic(account: "one", profile: "a", id: id, title: "Fix code", detail: nil,
                                tools: ["calendar_add"]) {}
        #expect(tool == .calendar)
        _ = engine.topic(account: "one", profile: "a", id: id, title: "Where?", detail: nil) { probe.updates += 1 }
        let done = await waitUntil { probe.updates == 1 }
        #expect(done)
        #expect(probe.calls.map(\.title) == ["Where?"])
    }

    @Test func embeddingFallbackRejectsWeakTiedOrInvalidMatches() {
        let anchors: [(InkSpaceTopic, [Double])] = [(.mail, [1, 0]), (.calendar, [0, 2])]
        #expect(SpaceLocalClassifier.nearest([0, 8], anchors: anchors) == .calendar)
        #expect(SpaceLocalClassifier.nearest([1, 1], anchors: anchors) == nil)
        #expect(SpaceLocalClassifier.nearest([1, -5], anchors: anchors) == nil)
        #expect(SpaceLocalClassifier.nearest([0, 0], anchors: anchors) == nil)
        #expect(SpaceLocalClassifier.nearest([1], anchors: anchors) == nil)
    }
}
