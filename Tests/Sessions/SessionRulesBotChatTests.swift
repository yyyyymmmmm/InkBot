import Foundation
import Testing
@testable import InkBot

@Suite(.serialized) struct SessionRulesBotChatTests {
    private func row(title: String?, hidden: Bool?, preview: String? = nil) -> SidebarSessionRow {
        SidebarSessionRow(id: "s1", profile: "ivy", title: title, preview: preview, hidden: hidden)
    }

    @Test func gatewayFlagIsTheTruthWhenItSays() {
        // Reported visible: listed whatever it is titled, even a minted-looking name.
        #expect(!SessionRules.isBotChat(row(title: "Bot Chat", hidden: false)))
        #expect(!SessionRules.isBotChat(row(title: "Group: rmfixture-launch · tfixture-two", hidden: false)))
        #expect(!SessionRules.isBotChat(row(title: "Trip ideas", hidden: false)))
        // Reported hidden: out whatever it was renamed to.
        #expect(SessionRules.isBotChat(row(title: "Trip ideas", hidden: true)))
        #expect(SessionRules.isBotChat(row(title: nil, hidden: true)))
    }

    @Test func mintedTitleStandsInOnlyWhenGatewayDoesNotSay() {
        #expect(SessionRules.isBotChat(row(title: "Bot Chat", hidden: nil)))
        #expect(SessionRules.isBotChat(row(title: "Group: rmfixture-launch · tfixture-two", hidden: nil)))
        #expect(!SessionRules.isBotChat(row(title: "Trip ideas", hidden: nil)))
        #expect(!SessionRules.isBotChat(row(title: nil, hidden: nil)))
    }

    @Test func tileChatsStayOutEitherWay() {
        // Known by first message, not title: an older app made some in the open (hidden == false).
        let preview = "Make me a live tile for my InkBot Dashboard showing: Rev..."
        #expect(SessionRules.isBotChat(row(title: "Weekly revenue", hidden: false, preview: preview)))
        #expect(SessionRules.isBotChat(row(title: "Weekly revenue", hidden: nil, preview: preview)))
    }
}
