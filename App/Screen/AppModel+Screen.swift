import SwiftUI
import UIKit

// [screen] Bot Screen's hooks into the app (docs/spec/3x-screen.md §5.1, §5.13, §6.1): the Bots row menu's Screen
// entry, the Bot Info tile and Computer row, opening the viewer, and "Set up with Hermes".

/// The stream's public seam for other streams (presence's Computer group and Watch notices, groups' room menu).
@MainActor enum ScreenHooks {
    /// What a bot's Screen entry opens: the live Screen, the latest screenshots, or not known yet.
    static var currentService: () -> ScreenService? = { nil }
    static var kind: (Bot) -> ScreenKind = { _ in .unknown }
    /// The bot's screen is running and the bot itself is in control.
    static var isLive: (Bot) -> Bool = { _ in false }
    static var open: (Bot, UIViewController) -> Void = { _, _ in }
    /// The account's screenshot-expiry checker (the step sheet asks it).
    static var expiry: () -> ScreenshotExpiry? = { nil }
    /// This stream shows the Computer group by itself until presence's group is in: presence turns this off and calls
    /// `row` as its group's first row, so there is never a second "Computer" group.
    static var ownsComputerGroup = true

    /// The Computer group's Screen row: opens the Screen over Bot Info.
    static func row(_ bot: Bot, host: UIViewController) -> AnyView {
        AnyView(ScreenInfoRow(bot: bot, host: host))
    }
}

private struct ScreenInfoRow: View {
    let bot: Bot
    weak var host: UIViewController?
    /// Bot Info stays open under the Screen (#94): when the Screen closes, the row shows what it learned (Live).
    @State private var seen = 0
    @State private var target: String?

    var body: some View {
        let _ = seen
        let kind = ScreenHooks.kind(bot)
        let service = ScreenHooks.currentService()
        Button {
            // Over Bot Info, as Watch Browser opens: closing the Screen comes back to the bot's page (UX study #94).
            if let host { ScreenHooks.open(bot, host) }
        } label: {
            HStack(spacing: dp(8)) {
                // An icon, a title and a line under it, as Watch Browser below (UX study #5).
                Label {
                    VStack(alignment: .leading, spacing: dp(2)) {
                        Text(kind.menuTitle).foregroundStyle(Color.inkBotLabel)
                        if let target, kind != .screenshots {
                            Text(verbatim: target).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(1).truncationMode(.middle).privacySensitive()
                        } else {
                            Text(Self.subtitle(kind)).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                } icon: {
                    Image(systemName: kind.symbol).foregroundStyle(Color.inkBotLabel)
                }
                Spacer(minLength: 8)
                if ScreenHooks.isLive(bot) { Text("Live").foregroundStyle(Color.inkBotLabel2) }
                SettingsChevron()
            }
            .padding(.vertical, dp(4))
        }
        .accessibilityIdentifier("bot-info.screen")
        .task(id: [service?.accountId ?? "", bot.id, service?.status(for: bot.id)?.display ?? "", service?.status(for: bot.id)?.placement ?? ""]) {
            target = nil
            guard let service, !bot.id.isEmpty, kind != .screenshots else { return }
            let status: ScreenStatus?
            if let known = service.status(for: bot.id) {
                status = known
            } else {
                let value = try? await service.client.call("display.status", ScreenWire.profileParams(bot.id), timeout: .seconds(6))
                status = ScreenStatus.parse(value)
            }
            guard let status, status.supported, !Task.isCancelled else { return }
            var name: String?
            if status.isMac {
                let stats = try? await PagesREST.json(service.client, "GET", "/api/system/stats", timeout: 6)
                name = InkBotComputerTarget.host(stats)
            }
            guard !Task.isCancelled, ScreenHooks.currentService() === service, !service.client.isShutDown else { return }
            target = InkBotComputerTarget.desktop(status, host: name)
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenService.knownChanged)) { _ in seen &+= 1 }
    }

    /// The line under the title: what the row shows.
    static func subtitle(_ kind: ScreenKind) -> String {
        kind == .screenshots ? "See what was on its screen last" : "See its desktop live"
    }
}

/// Shared by the phone's compact menu and the Mac's chat toolbar menu.
@MainActor enum ScreenChatMenu {
    static func install(on chat: ChatViewController, menus: ChatMenus,
                        service: @escaping () -> ScreenService?,
                        open: @escaping (String, ChatViewController) -> Void) {
        menus.slotItems[.screen] = { [weak chat] in
            guard let chat, let service = service(),
                  !(chat.session is ChatRoomSurface) else { return [] }
            let profile = chat.session.profile.isEmpty ? "default" : chat.session.profile
            let kind = service.kind(for: profile)
            #if !targetEnvironment(macCatalyst)
            if kind == .screenshots && chat.attachments != nil { return [] }
            #endif
            let watch = UIAction(title: kind.menuTitle, image: UIImage(systemName: kind.symbol)) { [weak chat] _ in
                guard let chat else { return }
                open(profile, chat)
            }
            watch.accessibilityIdentifier = "chat.more.screen"
            return [watch]
        }
    }
}

extension AppModel {
    /// A desktop belongs to the bot, not to one of its chats. Use the same service and labels as its row menu.
    func installScreen(on chat: ChatViewController, menus: ChatMenus) {
        ScreenChatMenu.install(on: chat, menus: menus, service: { [weak self] in self?.screen }) { [weak self] profile, chat in
            guard let self else { return }
            let name = self.botStore?.bot(named: profile)?.name
                ?? (chat.session as? LiveChatSession)?.botName ?? chat.session.title
            self.openScreen(profile: profile, name: name, from: chat)
        }
    }

    func openScreen(_ bot: Bot, from presenter: UIViewController) {
        openScreen(profile: bot.id, name: bot.name, from: presenter)
    }

    /// The one entry to a bot's Screen (other streams: presence's Watch notices, groups' "View <name>'s Screen").
    func openScreen(profile: String, name: String, from presenter: UIViewController) {
        guard let screen else { return }
        // [ship, m9] The bot's "is using its screen" notice has nothing left to offer once its Screen is up.
        PresenceNotice.shared.dismiss(about: profile)
        ScreenViewerController.present(profile: profile, name: name, service: screen, from: presenter) { viewer in
            let base = screen.client.account.baseURL
            if CloudGatewayFlow.isCloud(base) {
                viewer.openCloudAgent = { [weak self, weak viewer] in
                    guard let self, let viewer else { return }
                    CloudGatewayFlow.present(from: viewer, services: self, agent: base)
                }
            }
            viewer.ownsSession = { [weak self] runtime in
                guard let self, !runtime.isEmpty else { return false }
                return self.screenOwnsSession(runtime, profile: profile)
            }
        }
    }

    private static var screenInfoInstalled = false

    /// Bots › a bot's menu › Watch Screen / View Screen / Latest Screenshots, Bot Info's Screen tile and Computer row.
    func registerScreenMenu() {
        ScreenHooks.currentService = { [weak self] in self?.screen }
        ScreenHooks.kind = { [weak self] bot in self?.screen?.kind(for: bot.id) ?? .unknown }
        ScreenHooks.isLive = { [weak self] bot in self?.screen?.tone(for: bot.id) == .live }
        ScreenHooks.open = { [weak self] bot, host in self?.openScreen(bot, from: host) }
        ScreenHooks.expiry = { [weak self] in self?.screen?.expiry }
        if !Self.screenInfoInstalled {
            Self.screenInfoInstalled = true
            BotInfoHooks.sections.append { [weak self] bot, host in
                guard ScreenHooks.ownsComputerGroup, self?.account?.isOpenClaw != true, self?.screen != nil else { return nil }
                return AnyView(Section { ScreenHooks.row(bot, host: host) } header: { InkBotSectionLabel { Text("Computer") } })
            }
        }
        BotMenuHooks.providers[.screen] = { [weak self] bot, host in
            guard self?.account?.isOpenClaw != true, let screen = self?.screen else { return nil }
            // Read when the menu is built: the label cannot change under the finger. No request is made here.
            let kind = screen.kind(for: bot.id)
            return .action(kind.menuTitle, kind.symbol) { [weak self, weak host] in
                guard let self, let host else { return }
                self.openScreen(bot, from: host)
            }
        }
        joinComputerHooks()
    }

    /// [ship, m9] The join between this stream and presence (neither branch could name the other's types): Bot Info has
    /// ONE Computer group, presence's, with the Screen row first; the "is using its screen" notice's Watch opens the
    /// real Screen; and no notice shows while a Screen is up. UI tests that need presence's stand-in opener (an alert
    /// they can leave on screen) pass `-InkBotDebugScreenRow YES`, and then the stand-in is left in place.
    private func joinComputerHooks() {
        ScreenHooks.ownsComputerGroup = false
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "InkBotDebugScreenRow") { return }
        #endif
        BotComputerHooks.screenRow = { bot, host in ScreenHooks.row(bot, host: host) }
        BotComputerHooks.openScreen = { bot, host in ScreenHooks.open(bot, host) }
        BotComputerHooks.screenIsOpen = { ScreenViewerController.current != nil }
    }
}
