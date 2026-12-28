import Foundation
import Testing
@testable import InkBot

/// Settings › Feedback: the checked-in destinations, the pure-origin endpoint rule and the
/// optional log attachment (App/Settings/InkBotFeedbackService.swift).
@MainActor @Suite struct FeedbackServiceTests {
    @Test func unexpectedSubmissionErrorsNeverRevealDiagnostics() {
        let error = NSError(domain: "example", code: 7, userInfo: [NSLocalizedDescriptionKey: "internal serialization failure"])
        #expect(InkBotFeedbackService.failureText(error) == String(localized: "Delivery could not be confirmed. Retry with the same details to avoid a duplicate."))
    }

    @Test func destinationsShipInTheBundle() {
        // No locally generated file: a fresh clone and CI read the same Info.plist values.
        #expect(Bundle.main.object(forInfoDictionaryKey: "InkBotFeedbackEndpointURL") as? String
            == "https://feedback.inkroot.cn")
        #expect(InkBotFeedbackService.email.contains("@"))
    }

    @Test func endpointMustBeAPureOrigin() {
        #expect(InkBotFeedbackService.endpointURL(raw: "https://feedback.example.com", path: "feedback")?.absoluteString
            == "https://feedback.example.com/feedback")
        #expect(InkBotFeedbackService.endpointURL(raw: "https://feedback.example.com/", path: "feedback/status",
                                                  query: URLQueryItem(name: "id", value: "OD-1"))?.absoluteString
            == "https://feedback.example.com/feedback/status?id=OD-1")
        // A configured path would double up with the route the client appends.
        #expect(InkBotFeedbackService.endpointURL(raw: "https://feedback.example.com/feedback", path: "feedback") == nil)
        #expect(InkBotFeedbackService.endpointURL(raw: "http://feedback.example.com", path: "feedback") == nil)
        #expect(InkBotFeedbackService.endpointURL(raw: "https://feedback.example.com?x=1", path: "feedback") == nil)
        #expect(InkBotFeedbackService.endpointURL(raw: "https://user@feedback.example.com", path: "feedback") == nil)
        #expect(InkBotFeedbackService.endpointURL(raw: "", path: "feedback") == nil)
    }

    @Test func logAttachmentIsRedactedAndDropsTheCutLine() {
        let raw = "partial first line\n[net] token=sk-fixture-0123456789abcdef\n[chat] opened\n"
        let text = InkBotFeedbackService.logAttachmentText(from: raw, maxBytes: raw.utf8.count)
        #expect(text?.contains("partial first line") == false)
        #expect(text?.contains("sk-fixture") == false)
        #expect(text?.contains("[chat] opened") == true)
        #expect(InkBotFeedbackService.logAttachmentText(from: "  \n") == nil)
    }

    @Test func payloadCarriesTheLogAsADiagnosticFile() throws {
        let payload = InkBotFeedbackService.payload(
            category: .bug, message: "it broke", contact: " me@example.com ",
            screenshots: [Data([0xFF, 0xD8])], diagnostics: "InkBot 0.1.0", log: "[chat] opened\n")
        #expect(payload["app"] as? String == "inkbot")
        #expect(payload["contact"] as? String == "me@example.com")
        #expect((payload["diagnostics"] as? [String: Any])?["appVersion"] != nil)
        let files = try #require(payload["diagnostic_files"] as? [[String: String]])
        #expect(files.count == 1)
        #expect(files.first?["filename"] == "inkbot-log.txt")
        #expect(files.first?["mimeType"] == "text/plain")
        #expect(Data(base64Encoded: files.first?["base64Data"] ?? "") == Data("[chat] opened\n".utf8))
        // The log is an attachment, never message text.
        #expect((payload["message"] as? String)?.contains("[chat] opened") == false)

        let bare = InkBotFeedbackService.payload(
            category: .other, message: "hello there", contact: "",
            screenshots: [], diagnostics: nil, log: nil)
        #expect(bare["diagnostic_files"] == nil)
        #expect(bare["diagnostics"] == nil)
    }
}
