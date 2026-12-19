import UIKit
import Testing
@testable import InkBot

@MainActor @Suite(.serialized) struct ScreenChatMenuTests {
    private func actions(_ elements: [UIMenuElement]) -> [UIAction] {
        elements.flatMap { element -> [UIAction] in
            if let menu = element as? UIMenu { return actions(menu.children) }
            return (element as? UIAction).map { [$0] } ?? []
        }
    }

    @Test(arguments: [false, true], ["ivy", ""]) func sessionAndBotChatOfferTheSameScreen(isBotChat: Bool, profile: String) throws {
        let rig = SessionRig()
        var service: ScreenService? = rig.service
        defer { rig.service.shutdown() }
        let harness = try ChatHarness()
        let live = LiveChatSession(client: harness.client, account: harness.client.account, profile: profile,
                                   storedSessionId: harness.stored, title: "Demo session", head: nil,
                                   cache: harness.cache, resolveSessionId: nil)
        live.menus.isBotChat = isBotChat
        let chat = ChatViewController(session: live)
        let menus = ChatMenus.install(on: chat, account: harness.client.account, info: {})
        var opened: String?
        ScreenChatMenu.install(on: chat, menus: menus, service: { service }, open: { selected, presenter in
            opened = selected
            #expect(presenter === chat)
        })
        menus.slotItems[.browser] = { [UIAction(title: "Watch Browser", handler: { _ in })] }

        #if !targetEnvironment(macCatalyst)
        #expect(chat.attachments == nil)
        #expect(actions(menus.moreMenuElements()).filter { $0.accessibilityIdentifier == "chat.more.screen" }.count == 1)
        chat.loadViewIfNeeded()
        try #require(chat.attachments != nil)
        #expect(!menus.composerToolActions().contains { $0.accessibilityIdentifier == "chat.more.screen" })
        #endif
        for kind in [ScreenKind.unknown, .live, .screenshots] {
            rig.holds.rememberKind(kind, rig.account)
            let rows = actions(menus.moreMenuElements())
            #expect(rows.filter { $0.accessibilityIdentifier == "chat.more.screen" }.count == 1)
            let watch = try #require(rows.first { $0.accessibilityIdentifier == "chat.more.screen" })
            #expect(watch.title == kind.menuTitle)
            #expect(watch.image?.isEqual(UIImage(systemName: kind.symbol)) == true)
            #expect(!watch.attributes.contains(.disabled))
            let browserIndex = try #require(rows.firstIndex { $0.title == "Watch Browser" })
            #expect(rows[browserIndex + 1] === watch)
            let button = UIButton(primaryAction: watch)
            button.sendActions(for: .primaryActionTriggered)
            #expect(opened == (profile.isEmpty ? "default" : profile))
        }
        // Availability is read on every opening, not cached when the chat was installed.
        service = nil
        #expect(!actions(menus.moreMenuElements()).contains { $0.accessibilityIdentifier == "chat.more.screen" })
    }
}
