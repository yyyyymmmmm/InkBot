import Testing
import UIKit
@testable import InkBot

@MainActor
private final class NewChatMenuHost: ChatMenuHosting {
    var enabled: Bool? = true
    var openedProfiles: [String] = []
    var openedDrafts: [String] = []
    var next: ChatViewController?
    func newChatEnabled(for chat: any ChatSessionModel) -> Bool? { enabled }
    func menuState(for chat: any ChatSessionModel) -> ChatMenuState { ChatMenuState() }
    func setPinned(_ pinned: Bool, chat: any ChatSessionModel) async throws {}
    func setUnread(_ unread: Bool, chat: any ChatSessionModel) async throws {}
    func chatArchived(_ chat: any ChatSessionModel) {}
    func chatUnarchived(_ chat: any ChatSessionModel) {}
    func chatDeleted(_ chat: any ChatSessionModel) {}
    func openBranch(_ result: ChatBranchResult, of chat: any ChatSessionModel, replacing screen: UIViewController) {}
    func openNewChat(like chat: any ChatSessionModel, draft: String, replacing screen: UIViewController) -> Bool {
        openedProfiles.append(chat.profile)
        openedDrafts.append(draft)
        guard let navigation = screen.navigationController else { return false }
        let client = FakeGatewayClient()
        let session = LiveChatSession(client: client, account: client.account, profile: chat.profile,
                                      storedSessionId: nil, title: "New Chat", head: nil, cache: makeTempCache(),
                                      resolveSessionId: nil, frameMode: .manual)
        let fresh = ChatViewController(session: session)
        next = fresh
        AppModel.placeNewChat(fresh, on: navigation, stack: [navigation.viewControllers[0], fresh], draft: draft)
        return true
    }
}

@MainActor
@Suite("In-chat New Chat", .serialized)
struct ChatMenuNewChatTests {
    private func screen(botChat: Bool) -> ChatViewController {
        let client = FakeGatewayClient()
        let session = LiveChatSession(client: client, account: client.account, profile: "ivy",
                                      storedSessionId: botChat ? nil : "demo-session", title: "Ivy", head: nil,
                                      cache: makeTempCache(), resolveSessionId: nil, frameMode: .manual)
        session.menus.isBotChat = botChat
        return ChatViewController(session: session)
    }

    private func flattenedRows(_ menus: ChatMenus) -> [UIMenuElement] {
        let elements = menus.moreMenuElements()
        #if targetEnvironment(macCatalyst)
        return elements.flatMap { ($0 as? UIMenu)?.children ?? [$0] }
        #else
        return elements
        #endif
    }

    @Test(arguments: [true, false]) func newChatWithoutDuplicateModel(botChat: Bool) throws {
        let chat = screen(botChat: botChat)
        let host = NewChatMenuHost()
        let menus = ChatMenus.install(on: chat, account: nil, info: {})
        menus.host = host
        let rows = flattenedRows(menus)
        let index = try #require(rows.firstIndex { ($0 as? UIAction)?.accessibilityIdentifier == "chat.more.newChat" })
        #expect(!rows.contains { ($0 as? UIAction)?.accessibilityIdentifier == "chat.more.model" })
        #if !targetEnvironment(macCatalyst)
        // No Find or Share tile until there is a message.
        #expect(menus.menuState().empty)
        #expect(index == 0)
        let live = try #require(chat.session as? LiveChatSession)
        live.messages = [ChatMessage(id: "fixture", role: .user, parts: [.text("Example")], timestamp: Date())]
        let populated = flattenedRows(menus)
        let tiles = try #require(populated.first as? UIMenu)
        #expect(tiles.options.contains(.displayInline))
        #expect(populated.firstIndex { ($0 as? UIAction)?.accessibilityIdentifier == "chat.more.newChat" } == 1)
        #endif
        #expect(rows[index].title == "New Chat")
        #expect((rows[index] as? UIAction)?.attributes.contains(.disabled) == false)
        #expect(host.openedProfiles.isEmpty)
    }

    #if !targetEnvironment(macCatalyst)
    @Test func browserIsOnlyInChatActions() {
        let chat = screen(botChat: false)
        let menus = ChatMenus.install(on: chat, account: nil, info: {})
        let browser = UIAction(title: "Watch Browser", attributes: .disabled) { _ in }
        menus.slotItems[.browser] = { [browser] }
        menus.slotItems[.readAloud] = { [UIAction(title: "Read") { _ in }] }
        menus.slotItems[.more] = { [UIAction(title: "Tool Calls") { _ in }] }
        let actions = menus.moreMenuElements()
        #expect(actions.filter { $0 === browser }.count == 1)
        #expect(!actions.contains { $0.title == "Read" || $0.title == "Tool Calls" })
        #expect(!menus.composerToolActions().contains { $0 === browser })
        menus.slotItems[.browser] = nil
        #expect(!menus.moreMenuElements().contains { $0 === browser })
    }
    #endif

    @Test func chatMenuContainsOnlyInlineSections() {
        let chat = screen(botChat: false)
        let menus = ChatMenus.install(on: chat, account: nil, info: {})
        let sections = menus.moreMenuElements().compactMap { $0 as? UIMenu }
        #expect(!sections.isEmpty)
        #expect(sections.allSatisfy { $0.options.contains(.displayInline) })
        #if !targetEnvironment(macCatalyst)
        #expect(menus.detailActions().map(\.id).starts(with: ["files", "changes"]))
        #endif
    }

    @Test(arguments: [true, false]) func startsEmptySameBotWithFocus(botChat: Bool) async throws {
        let chat = screen(botChat: botChat)
        let navigation = UINavigationController(rootViewController: UIViewController())
        navigation.setViewControllers([navigation.viewControllers[0], chat], animated: false)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer { window.isHidden = true; window.rootViewController = nil }
        let host = NewChatMenuHost()
        let menus = ChatMenus.install(on: chat, account: nil, info: {})
        menus.host = host
        menus.startNewChat()
        #expect(host.openedProfiles == ["ivy"])
        #expect(host.openedDrafts == [""])
        let fresh = try #require(host.next)
        let end = ContinuousClock.now + .seconds(2)
        while !fresh.composer.textView.isFirstResponder, ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(fresh.composer.textView.isFirstResponder)
        #expect(fresh.composer.text.isEmpty)
        #expect(fresh.session.messages.isEmpty)
        #expect(navigation.topViewController === fresh)
    }

    @Test func unavailableOrReadOnlyCannotStart() {
        let chat = screen(botChat: true)
        let host = NewChatMenuHost()
        let menus = ChatMenus.install(on: chat, account: nil, info: {})
        #expect(!flattenedRows(menus).contains { $0.title == "New Chat" })
        menus.host = host
        host.enabled = nil
        #expect(!flattenedRows(menus).contains { $0.title == "New Chat" })
        menus.startNewChat()
        host.enabled = false
        let row = flattenedRows(menus).compactMap { $0 as? UIAction }.first { $0.title == "New Chat" }
        #expect(row?.attributes.contains(.disabled) == true)
        menus.startNewChat()
        #expect(host.openedProfiles.isEmpty)
        host.enabled = true
        menus.isTaskChat = true
        #expect(!flattenedRows(menus).contains { $0.title == "New Chat" })
        menus.startNewChat()
        #expect(host.openedProfiles.isEmpty)
    }
}
