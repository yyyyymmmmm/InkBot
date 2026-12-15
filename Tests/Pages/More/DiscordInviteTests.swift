import Testing
@testable import HermesHQNative

struct InkBotLinksTests {
    @Test func projectLinksAndUpstreamCreditsAreDistinct() {
        #expect(InkBotLinks.repository.absoluteString == "https://github.com/yyyyymmmmm/oneday-app")
        #expect(InkBotLinks.feedback.absoluteString == InkBotLinks.repository.absoluteString + "/issues")
        #expect(InkBotLinks.support.absoluteString == "https://oneday.didichou.site/support")
        #expect(InkBotLinks.hermesAgent.path == "/NousResearch/hermes-agent")
        #expect(InkBotLinks.hermesHQ.path == "/mrcharlesiv/hermes-hq-app")
    }
}
