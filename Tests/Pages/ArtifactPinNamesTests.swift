import Foundation
import Testing
@testable import HermesHQNative

@MainActor
struct ArtifactPinNamesTests {
    @Test func fileNamesReadAsWords() {
        #expect(ArtifactPinNames.pretty("revenue-week.html") == "Revenue Week")
        #expect(ArtifactPinNames.pretty("/home/hermes/dashboards/weather_of_the_week.html") == "Weather of the Week")
        #expect(ArtifactPinNames.pretty("tasksByStage.html") == "Tasks By Stage")
        #expect(ArtifactPinNames.pretty("Otto-q3-goals.htm") == "Otto q3 Goals")
        #expect(ArtifactPinNames.pretty("plan.html") == "Plan")
    }

    @Test func pageTitlesAreTidied() {
        #expect(HTMLDocumentHead.cleanTitle("  Revenue\n  this   week ") == "Revenue this week")
        #expect(HTMLDocumentHead.cleanTitle("revenue-week.html") == "Revenue Week")
        #expect(HTMLDocumentHead.cleanTitle("   ") == nil)
        #expect(HTMLDocumentHead.cleanTitle(nil) == nil)
        let long = HTMLDocumentHead.cleanTitle("Open pull requests by repository and reviewer, oldest first")
        #expect(long == "Open pull requests by repository and…")
    }

    @Test func headGivesDecodedTitle() {
        let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <title>Sales &amp; Calls</title>
        </head><body>…</body></html>
        """
        #expect(HTMLDocumentHead(html).title == "Sales & Calls")
        #expect(HTMLDocumentHead("<html><body>no head</body></html>").title == nil)
    }

    @Test func pinNameOrder() {
        var pin = ArtifactPin(kind: .file, value: "/home/h/dashboards/revenue-week.html", label: "", profile: "otto",
                              sessionId: "s", sessionTitle: "t")
        #expect(pin.name == "Revenue Week")
        pin.pageTitle = "Revenue This Week"
        #expect(pin.name == "Revenue This Week")
        pin.title = "Money"
        #expect(pin.name == "Money")
    }
}
