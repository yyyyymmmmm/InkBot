import Testing
@testable import InkBot

struct InkBotLinksTests {
    @Test func projectLinksAndUpstreamCreditsAreDistinct() {
        #expect(InkBotLinks.repository.absoluteString == "https://github.com/yyyyymmmmm/InkBot")
        #expect(InkBotLinks.feedback.absoluteString == InkBotLinks.repository.absoluteString + "/issues")
        #expect(InkBotLinks.support.absoluteString == "https://github.com/yyyyymmmmm/InkBot/issues")
        #expect(InkBotLinks.hermesAgent.path == "/NousResearch/hermes-agent")
    }
}
