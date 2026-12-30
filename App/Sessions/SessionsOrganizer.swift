// Row menus and swipes share the same actions. Only the read action can run on a full swipe.
// Chat deletion waits for the Undo window to close before committing.

import SwiftUI
import UIKit

/// What the Sessions list needs from the app for the row actions. AppModel adopts it.
@MainActor protocol SessionsServices: AnyObject {
    var sessionStore: SessionStore? { get }
}

/// [sessions-m9] Mark All as Read also clears every bot's own chat, as the web does (docs/spec/3x-sessions.md §5.6).
@MainActor protocol SessionsBotReads: AnyObject {
    func markAllBotChatsRead()
}

extension AppModel: SessionsServices {}

@MainActor final class SessionsOrganizer {
    // List-only operations (manual order, current project, row lookup) belong to the actual list.
    // Alerts, sheets and popovers can also originate from a chat drawer with no Sessions tab.
    private weak var presenter: UIViewController?
    var host: SessionsViewController? { presenter as? SessionsViewController }
    private weak var drawerSurface: UIView?
    private weak var drawerOrigin: UIViewController?
    private weak var drawerStore: SessionStore?
    private let drawerOpen: ((any ChatSessionModel) -> Void)?
    var drawerProjectKey: String?
    weak var drawerSearch: DrawerChatList?
    let services: any AppServices
    let sessionsServices: any SessionsServices
    private var sharing = false

    private func rowTitle(_ session: SessionSummary) -> String {
        guard let host else { return SessionRowView.title(session) }
        return SessionRowView.title(SessionRowWords.presentation(session, detail: host.rowDetail))
    }

    init(host: UIViewController, services: any AppServices, sessionsServices: any SessionsServices,
         drawerSurface: UIView? = nil, drawerOpen: ((any ChatSessionModel) -> Void)? = nil) {
        presenter = host
        self.drawerSurface = drawerSurface
        drawerOrigin = drawerOpen == nil ? nil : host.presentingViewController
        self.drawerOpen = drawerOpen
        drawerStore = drawerOpen == nil ? nil : sessionsServices.sessionStore
        self.services = services
        self.sessionsServices = sessionsServices
    }

    var store: SessionStore? {
        let current = sessionsServices.sessionStore
        // Never apply a delayed menu choice to a newly focused gateway.
        return drawerOpen == nil || current === drawerStore ? current : nil
    }

    /// Where a row's HUD, Undo pill and popover show: the page its row is on (the list, or the Other Apps page pushed
    /// over it).
    var surface: UIViewController? {
        // The overlay is above the chat, on the navigation controller. Anchor Undo to its
        // controller so it remains usable after the drawer closes.
        if let drawerSurface, let owner = InkBotToast.controller(for: drawerSurface) { return owner }
        return presenter?.navigationController?.topViewController ?? presenter ?? drawerOrigin
    }

    private func open(_ session: SessionSummary, fresh: Bool = false) {
        if let drawerOpen {
            guard store != nil, drawerSurface?.window != nil else { return }
            drawerOpen(services.chat(for: session))
        } else {
            host?.openChat(session, fresh: fresh)
        }
    }

    private func leaveRemovedChat(_ session: SessionSummary) {
        guard drawerOpen == nil || store != nil else { return }
        if drawerOpen != nil, let screen = presenter as? ChatViewController,
           let live = screen.session as? LiveChatSession, live.account.id == store?.account.id,
           !live.isBotChat, SessionStripRules.sameBot(live.profile, session.profile),
           (live.storedSessionId ?? live.resolvedStoredId) == session.id {
            MainTabController.current?.leave(screen, animated: true)
        } else {
            MainTabController.current?.leaveDetailChat(profile: session.profile, sessionId: session.id)
        }
    }

    // MARK: - The menu

    /// Only the active profile's cached projects matter here. A submenu, if shown,
    /// can refresh its targets when opened without delaying the initial menu.
    static func phoneActions(writable: Bool, projectCount: Int) -> [PhoneAction] {
        guard writable else { return [.read] }
        var actions: [PhoneAction] = [.pin, .rename, .read]
        if projectCount > 1 { actions.append(.move) }
        return actions + [.archive, .delete]
    }

    enum PhoneAction { case pin, rename, read, move, archive, delete }

    private func phoneMenu(for session: SessionSummary, row: String?) -> [BotMenuNode] {
        guard let store else { return [] }
        let actions = Self.phoneActions(writable: !store.readOnlyGateway,
                                        projectCount: store.projectsByProfile[session.profile]?.count ?? 0)
        var rows: [BotMenuNode] = []
        var delete: BotMenuNode?
        for action in actions {
            switch action {
            case .pin:
                rows.append(PhoneRowMenu.pin(Self.pinned(session)) { [weak self] in self?.pin(session) })
            case .rename:
                rows.append(.action(String(localized: "Rename"), "pencil") { [weak self] in self?.rename(session) })
            case .read:
                let read = session.unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread")
                rows.append(.action(read, BotExtrasRules.readSymbol(unread: session.unread)) { [weak self] in
                    self?.toggleRead(session)
                })
            case .move:
                rows.append(BotMenuNode(title: String(localized: "Move to Project"), image: "folder",
                                        kind: .submenu(moveNodes(for: session))))
            case .archive:
                if onProjectPage {
                    rows += quickProjectActions(for: session)
                    rows += prMarkNodes(for: session)
                }
                let words = archiveWords(session)
                rows.append(.action(words.menu, words.symbol) { [weak self] in self?.archive(session, compact: true) })
            case .delete:
                delete = .action(String(localized: "Delete"), "trash", destructive: true) { [weak self] in
                    guard let self else { return }
                    TextPrompt.confirm(title: String(localized: "Delete “\(self.rowTitle(session))”?"), message: nil,
                                       action: String(localized: "Delete"), from: self.surface) { [weak self] in
                        guard self?.store === store, !store.readOnlyGateway else { return }
                        self?.deleteChat(session)
                    }
                }
                delete?.hint = String(localized: "Delete Chat")
            }
        }
        if InkBotAccessibility.assistiveTouching {
            rows += orderActions(for: row ?? SessionListPipeline.key(session))
        }
        return PhoneRowMenu.groups(rows, last: delete) { [weak self] in self?.store === store }
    }

    private func orderActions(for item: String) -> [BotMenuNode] {
        guard let moves = host?.chatMoves(item) else { return [] }
        return [
            .action(String(localized: "Move Up"), "arrow.up", disabled: !moves.up) { [weak self] in self?.host?.moveChat(item, by: -1) },
            .action(String(localized: "Move Down"), "arrow.down", disabled: !moves.down) { [weak self] in self?.host?.moveChat(item, by: 1) },
        ]
    }

    private func quickProjectActions(for session: SessionSummary) -> [BotMenuNode] {
        guard let host, let action = host.codingQuickSwipeAction(for: session), let title = action.title else { return [] }
        let symbol = CodingPipeline.isReadyToMerge(session) ? "checkmark.circle" : "wrench.and.screwdriver"
        return [.action(title, symbol) { [weak host] in
            guard let host else { return }
            action.handler(action, host.view) { _ in }
        }]
    }

    /// `row`: the list item the menu was opened on (a chat's second row in its project has an id of its own), so Move
    /// Up / Move Down act in the group that row is in; nil is the chat's own row.
    func menuNodes(for session: SessionSummary, row: String? = nil) -> [BotMenuNode] {
        if UIDevice.current.userInterfaceIdiom == .phone { return phoneMenu(for: session, row: row) }
        func deleteNode() -> BotMenuNode {
            .action(String(localized: "Delete Chat"), "trash", destructive: true) { [weak self] in self?.deleteChat(session) }
        }
        let tiles: [BotMenuNode] = [
            .action(Self.pinned(session) ? String(localized: "Unpin") : String(localized: "Pin"), Self.pinned(session) ? "pin.slash" : "pin") { [weak self] in self?.pin(session) },
            // UX study 2026-10-19 #35: a verb, as the Bots menus say it; "Mark Read" (not "Mark as Read") fits a third of
            // the tile row at Extra Large text. The swipe buttons keep their short titles.
            .action(drawerOpen == nil ? Self.readTitle(unread: session.unread) : (session.unread ? String(localized: "Read") : String(localized: "Unread")), session.unread ? "envelope.open" : "envelope.badge") { [weak self] in
                self?.toggleRead(session)
            },
            .action(MenuWords.share, "square.and.arrow.up") { [weak self] in self?.share(session) },
        ]
        var palette: [BotMenuNode] = []
        let swatches = SessionColors.names.indices.map { index in
            BotMenuNode(title: SessionColors.names[index], checked: session.color == index, color: Self.uiColor(index),
                        identifier: "session-color-\(SessionColors.names[index])", kind: .action({ [weak self] in self?.setColor(session, index) }))
        }
        for start in stride(from: 0, to: swatches.count, by: 6) {
            palette.append(BotMenuNode(title: "", kind: .palette(Array(swatches[start..<min(start + 6, swatches.count)]))))
        }
        palette.append(.action(String(localized: "No Color"), "circle.slash", checked: session.color == nil) { [weak self] in self?.setColor(session, nil) })
        let transfer: [BotMenuNode] = [
            .action(Self.exportTitle, "square.and.arrow.down") { [weak self] in self?.exportJSON(session) },
            .action(String(localized: "Copy Chat ID"), "doc.on.doc") { [weak self] in self?.copyID(session) },
        ]
        let shortcut = BotChatsUnder.shortcutNode(session, services: services)
        let main: [BotMenuNode] = [shortcut].compactMap { $0 } + [
            .action(String(localized: "Rename…"), "pencil") { [weak self] in self?.rename(session) },
            .action(String(localized: "Branch in New Chat"), "arrow.triangle.branch") { [weak self] in self?.branch(session) },
            FavoritesPinAction.sessionNode(session, from: presenter),
        ] + [newChatNode(for: session)].compactMap { $0 } + [
            BotMenuNode(title: String(localized: "Move to Project"), image: "folder", kind: .submenu(moveNodes(for: session))),
            BotMenuNode(title: String(localized: "Color"), image: "paintpalette", kind: .submenu(palette)),
        ]
        // [manual-order] Sort By Manual: the chat's place in its group, without the drag (VoiceOver, Switch Control).
        // [pinned-in-project] Opened on a pinned chat's row in its project card, they move it there, not in Pinned.
        let order = orderActions(for: row ?? SessionListPipeline.key(session))
        let end: [BotMenuNode] = prMarkNodes(for: session) + [
            .action(archiveWords(session).menu, archiveWords(session).symbol) { [weak self] in
                self?.archive(session)
            },
        ]
        // [safer-deletes] Delete Chat alone at the end, as the Bots, Jobs and Kanban menus keep Delete (owner 2026-11-03:
        // "destructive actions sit next to everyday ones").
        let delete: [BotMenuNode] = [
            deleteNode(),
        ]
        return [
            BotMenuNode(title: "", kind: .tiles(tiles)),
            BotMenuNode(title: "", kind: .inline(main)),
            BotMenuNode(title: "", kind: .inline(transfer)),
        ] + (order.isEmpty ? [] : [BotMenuNode(title: "", kind: .inline(order))]) + [
            BotMenuNode(title: "", kind: .inline(end)),
            BotMenuNode(title: "", destructive: true, kind: .inline(delete)),
        ]
    }

    // [mac-audit K] Owner 2026-11-02: the Mac's menus say each action one way: "Mark as Read" as the chat's ⋯, the
    // Chat menu and the Bots menus do (the Mac's menu shows rows, not the phone's narrow tiles), and "Export Chat…" as
    // the ⋯ and the Chat menu do (a save panel follows).
    #if targetEnvironment(macCatalyst)
    private static func readTitle(unread: Bool) -> String { unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread") }
    private static let exportTitle = String(localized: "Export Chat…")
    #else
    private static func readTitle(unread: Bool) -> String { unread ? String(localized: "Mark Read") : String(localized: "Mark Unread") }
    private static let exportTitle = String(localized: "Export Chat")
    #endif

    private func newChatNode(for session: SessionSummary) -> BotMenuNode? {
        guard let store, let project = store.project(of: session) else { return nil }
        let key = SessionProjects.key(project, profile: session.profile)
        let disabled = drawerOpen != nil && !ProjectSheets.canStartChat(store: store, key: key, hasBots: !projectBotChoices(key: key).isEmpty)
        return .action(String(localized: "New Chat in \(project.label)"), "square.and.pencil", disabled: disabled) { [weak self] in
            guard let self else { return }
            if self.drawerOpen != nil { self.newChat(inProject: key, profile: session.profile) }
            else { self.newChat(profile: session.profile, folder: project.root) }
        }
    }

    /// Move to Project ›: the profile's projects (read as the submenu opens), each but the chat's own, then New Project….
    private func moveNodes(for session: SessionSummary) -> [BotMenuNode] {
        guard let store else { return [] }
        let newProject = BotMenuNode.action(String(localized: "New Project…"), "folder.badge.plus") { [weak self] in
            guard self?.store === store else { return }
            self?.newProjectThenMove(session)
        }
        let load: @MainActor (@escaping @MainActor ([BotMenuNode]) -> Void) -> Void = { [weak self] completion in
            guard let self, self.store === store else { completion([]); return }
            Task { @MainActor in
                _ = try? await store.projects(for: session.profile)
                guard self.store === store else { completion([]); return }
                let targets = store.moveTargets(for: session) ?? []
                let titles = Dictionary(store.projectEntries(bot: session.profile).map { ($0.key, $0.displayName) },
                                        uniquingKeysWith: { first, _ in first })
                let rows = targets.map { project in
                    let key = SessionProjects.key(project, profile: session.profile)
                    let icon = ProjectLookMenuIcon.menuAppearance(for: store.projectLook(key))
                    return BotMenuNode.action(titles[key] ?? project.label, icon.image, color: icon.color, customImage: icon.customImage) { [weak self] in
                        guard self?.store === store else { return }
                        self?.move(session, to: project)
                    }
                }
                var items: [BotMenuNode] = []
                if store.usesProjectMembership, store.project(of: session) != nil {
                    items.append(BotMenuNode.action(String(localized: "Remove from Project"), "folder.badge.minus") { [weak self] in
                        guard self?.store === store else { return }
                        self?.removeFromProject(session)
                    })
                }
                items += rows
                completion(items.isEmpty ? [newProject] : items + [BotMenuNode(title: "", kind: .inline([newProject]))])
            }
        }
        return [BotMenuNode(title: "", kind: .deferred(load))]
    }

    func uiMenu(for session: SessionSummary, row: String? = nil) -> UIMenu {
        BotMenuNode.uiMenu(menuNodes(for: session, row: row), title: rowTitle(session)).menu
    }

    /// `row`: the list item held (see `menuNodes(for:row:)`).
    func contextMenu(for session: SessionSummary, key: String, row: String? = nil) -> UIContextMenuConfiguration {
        let originalStore = store
        return UIContextMenuConfiguration(identifier: key as NSString, previewProvider: nil) { [weak self] _ in
            guard let self, self.store === originalStore else { return nil }
            self.lentAnchor = nil
            let menu = self.uiMenu(for: session, row: row)
            #if !targetEnvironment(macCatalyst)
            if row != nil, (UIDevice.current.userInterfaceIdiom != .phone || self.onProjectPage),
               let branch = self.host?.branchLead(for: session), SessionRowView.branchShown(branch) != branch {
                let copy = UIAction(title: String(localized: "Copy Branch Name"), image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = branch
                    Haptics.play(.selection)
                }
                copy.accessibilityIdentifier = "session-copy-branch"
                copy.accessibilityLabel = String(localized: "Copy Branch Name: \(branch)")
                let section = UIMenu(title: branch, options: .displayInline, children: [copy])
                return menu.replacingChildren([section] + menu.children)
            }
            #endif
            return menu
        }
    }

    /// [Mac UI check 2026-11-13] A chat's menu shown away from this list (the Mac sidebar's chat under its bot): the
    /// same actions, and a sheet one of them opens (Share…) points at `anchor` while the list's own row isn't on screen.
    func uiMenu(for session: SessionSummary, anchor: UIView) -> UIMenu {
        lentAnchor = anchor
        return uiMenu(for: session)
    }

    /// The row a menu shown elsewhere came from (`uiMenu(for:anchor:)`).
    private weak var lentAnchor: UIView?

    /// Where a sheet for row `key` points: its cell while on screen, else the lent row, else the page.
    private func anchor(forKey key: String) -> UIView? {
        if let cell = host?.cell(forKey: key), cell.window != nil { return cell }
        if let lentAnchor, lentAnchor.window != nil { return lentAnchor }
        return surface?.view
    }

    static func uiColor(_ index: Int) -> UIColor {
        let rgb = SessionColors.rgb(index)
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    // MARK: - Swipes

    func leadingActions(for session: SessionSummary, quickPR: UIContextualAction? = nil) -> UISwipeActionsConfiguration {
        let read = UIContextualAction(style: .normal, title: session.unread ? String(localized: "Read") : String(localized: "Unread")) { [weak self] _, _, done in
            self?.toggleRead(session)
            done(true)
        }
        read.image = UIImage(systemName: session.unread ? "envelope.open.fill" : "envelope.badge.fill")
        read.backgroundColor = InkBotPalette.actionBlue
        read.accessibilityLabel = session.unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread")
        var list = [read]
        if let quickPR { list.insert(quickPR, at: 0) }
        let actions = UISwipeActionsConfiguration(actions: list)
        actions.performsFirstActionWithFullSwipe = quickPR == nil
        return actions
    }

    func trailingActions(for session: SessionSummary) -> UISwipeActionsConfiguration {
        let pin = UIContextualAction(style: .normal, title: Self.pinned(session) ? String(localized: "Unpin") : String(localized: "Pin")) { [weak self] _, _, done in
            self?.pin(session)
            done(true)
        }
        pin.image = UIImage(systemName: Self.pinned(session) ? "pin.slash.fill" : "pin.fill")
        pin.backgroundColor = InkBotPalette.actionOrange
        let delete = UIContextualAction(style: .normal, title: String(localized: "Delete")) { [weak self] _, _, done in
            done(true)
            self?.deleteChat(session)
        }
        delete.image = UIImage(systemName: "trash.fill")
        delete.backgroundColor = InkBotPalette.actionRed
        let archive = UIContextualAction(style: .normal, title: archiveWords(session).swipe) { [weak self] _, _, done in
            done(true)
            self?.archive(session, compact: UIDevice.current.userInterfaceIdiom == .phone)
        }
        archive.image = UIImage(systemName: archiveWords(session).symbol + ".fill")
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        archive.backgroundColor = phone ? InkBotPalette.actionBlue : InkBotPalette.actionNeutral
        if phone, store?.readOnlyGateway == false {
            delete.swipeReceiptTitle = String(localized: "Deleted")
            if !session.archived, store?.view.showArchived == false {
                archive.swipeReceiptTitle = onProjectPage ? String(localized: "Done") : String(localized: "Archived")
            }
        }
        // UIKit orders actions from the trailing edge inward. Pin and Read stay in the long-press menu.
        let actions = UISwipeActionsConfiguration(actions: phone ? [delete, archive] : [delete, archive, pin])
        actions.performsFirstActionWithFullSwipe = false
        return actions
    }

    /// The desktop row button: the long press's menu as a pull-down from the row's end (`RowMoreMenu`); a row not on screen gets
    /// it as an action sheet, submenus as sheets of their own.
    func openMenu(key: String) {
        guard let session = host?.session(forKey: key) else { return }
        if RowMoreMenu.open(uiMenu(for: session), from: host?.cell(forKey: key)) { return }
        presentSheet(title: rowTitle(session), nodes: menuNodes(for: session), key: key)
    }

    private func presentSheet(title: String?, nodes: [BotMenuNode], key: String) {
        guard let host, let top = FailureAlert.topmost(host) else { return }
        // A submenu read on open (Move to Project ›): read it, then show it.
        if nodes.count == 1, case .deferred(let load) = nodes[0].kind {
            load { [weak self] children in self?.presentSheet(title: title, nodes: children, key: key) }
            return
        }
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        sheet.view.accessibilityIdentifier = "session-more-sheet"
        func add(_ nodes: [BotMenuNode]) {
            for node in nodes where !node.disabled {
                switch node.kind {
                case .action(let run):
                    let name = node.checked ? String(localized: "\(node.title) ✓") : node.title
                    sheet.addAction(UIAlertAction(title: name, style: node.destructive ? .destructive : .default) { _ in run() })
                case .submenu(let children):
                    sheet.addAction(UIAlertAction(title: node.title + "…", style: .default) { [weak self] _ in
                        self?.presentSheet(title: node.title, nodes: children, key: key)
                    })
                case .inline(let children), .tiles(let children), .palette(let children):
                    add(children)
                case .deferred:
                    break
                }
            }
        }
        add(nodes)
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            let cell = host.cell(forKey: key)
            let source = cell ?? (surface ?? host).view
            popover.sourceView = source
            if let source { popover.sourceRect = source.bounds }
            if cell == nil { popover.permittedArrowDirections = [] }
        }
        top.present(sheet, animated: true)
    }

    // MARK: - Compose (`S/stress-c-compose.ts`, `S/phone-new-chat.ts`)

    /// Only a synchronous chat open can share the sheet's dismissal. Follow-up
    /// forms and asynchronous project creation retain their normal presentation.
    private var stagingPhoneChat = false
    private weak var phoneComposeMenu: PhoneNewChatMenu?

    func showPhoneMenu(from button: UIButton, picked: String?) {
        guard let host, let store, host.presentedViewController == nil, button.window != nil,
              phoneComposeMenu == nil, !store.readOnlyGateway else { return }
        let menu = PhoneNewChatMenu(organizer: self, store: store, button: button, picked: picked)
        guard !menu.bots.isEmpty else { return }
        phoneComposeMenu = menu
        // Respect the explicit Settings opt-out without inheriting a list filter's working folder.
        if !NewChatProjectChoice.isOn, picked == menu.profile {
            newChat(profile: menu.profile)
            return
        }
        Haptics.play(.selection)
        menu.present(from: host)
    }

    func refreshPhoneMenu() { phoneComposeMenu?.refresh() }

    private func finishChoice(_ sheet: UINavigationController, startsChat: Bool, deliver: @escaping () -> Void) {
        guard !sheet.isBeingDismissed else { return }
        if startsChat, drawerOpen == nil, services is BotChatStarting,
           let list = host, let navigation = list.navigationController,
           ListChatTransition.phone(navigation.tabBarController) {
            let previous = navigation.topViewController
            stagingPhoneChat = true
            deliver()
            stagingPhoneChat = false
            let chat = navigation.paneChat
            let focus = chat != nil && chat !== previous
            sheet.dismiss(animated: !InkBotMotion.reduced) { [weak navigation, weak chat] in
                guard focus, let chat, navigation?.topViewController === chat,
                      chat.viewIfLoaded?.window != nil, chat.presentedViewController == nil else { return }
                chat.focusComposer()
            }
        } else {
            sheet.dismiss(animated: true, completion: deliver)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { deliver() }
        }
    }

    /// The bar's Compose (and the empty page's New Chat, ⇧⌘N): the one New Chat sheet. The bot is a lit pill (the
    /// picked chip's, else the bot the sheet started with last); a tap on a project's row starts the chat there
    /// (Start Chat for none, New Project… last). Tester 2026-11-10; owner: "There should be one go-to".
    /// Filter › Project narrowed to one project: the new chat starts in it, with no sheet.
    /// `asksProject`: a caller that is the go-to. Without it a `profile` starts its chat in no project at once (⌘N, a
    /// Home card's New Chat row); so does a picked chip with Settings › Chat › New Chat Asks for a Project off.
    func compose(profile: String? = nil, asksProject: Bool = false) {
        if drawerOpen == nil, let only = store?.effectiveProjects, only.count == 1, let key = only.first, key != SessionProjects.homeKey {
            newChat(inProject: key, profile: profile)
            return
        }
        if let profile, !(asksProject && NewChatProjectChoice.isOn) { newChat(profile: profile); return }
        store?.loadProjects()
        // [own-folder] Saved projects, then the folders Hermes found that are no bot's own working folder.
        var projects = store?.newChatEntries() ?? []
        if drawerOpen != nil, let store {
            projects.removeAll { store.archivedProjects.contains($0.key) || projectBotChoices(key: $0.key).isEmpty }
        }
        presentNewChat(projects: projects, picked: profile)
    }

    /// The New Chat sheet. The sheet itself is dismissed, and the pick delivered once, as `chooseBot` does.
    private func presentNewChat(projects: [SessionProjectEntry], picked: String?) {
        // Hidden bots are left out, as the chips leave them out (Hermes and the picked chip's bot are always offered).
        let bots = services.bots.filter { !$0.hidden || $0.id == "default" || $0.id == picked }
        let ordered = bots.filter { $0.id == "default" } + bots.filter { $0.id != "default" }
        guard let host = presenter, !ordered.isEmpty else { newChat(profile: picked ?? "default"); return }
        final class Box { weak var sheet: UINavigationController?; var delivered = false; var bot = "" }
        let box = Box()
        let source = store
        let start: (String, String?) -> Void = { [weak self] bot, project in
            guard !box.delivered else { return }
            box.delivered = true
            guard self?.store === source else { return }
            // New Project…: the New Project alert for the lit bot, then the chat starts in the project made.
            if project == NewChatSheetView.newProjectTag {
                NewChatLast.note(bot: bot, project: NewChatLast.project(for: bot).flatMap { $0 == NewChatLast.none ? nil : $0 })
                self?.newProject(profile: bot, startsChat: true)
                return
            }
            if self?.drawerOpen == nil || project == nil { NewChatLast.note(bot: bot, project: project) }
            if let project { self?.newChat(inProject: project, profile: bot) } else { self?.newChat(profile: bot) }
        }
        let current = InkBotHeader.currentBot(in: services)?.id
        let opensOn = NewChatLast.opensOn(picked: picked, last: current ?? NewChatLast.bot, among: ordered.map(\.id))
        let pick: (String, String?) -> Void = { [weak self] bot, project in
            guard !box.delivered else { return }
            guard let sheet = box.sheet, sheet.presentingViewController != nil else { start(bot, project); return }
            self?.finishChoice(sheet, startsChat: project != NewChatSheetView.newProjectTag) { start(bot, project) }
        }
        // A bot's recent projects: the ones the sheet started for it, then the ones its newest chats are in.
        let chats = (store?.sessions ?? []).sorted { ($0.lastActive ?? .distantPast) > ($1.lastActive ?? .distantPast) }
        let byProfile = store?.projectsByProfile ?? [:]
        // [favorite-in-new-chat] Favorites lead the short list (in the order they were starred), ahead of the recent ones.
        let favorites = store?.device.favoriteProjects ?? []
        let recent: (String) -> [String] = { bot in
            favorites + NewChatLast.recents(for: bot) + chats.filter { $0.profile == bot }.map {
                SessionProjects.key(projectId: $0.projectId, cwd: $0.cwd, profile: bot, projectsByProfile: byProfile)
            }
        }
        // All Projects: every project, A to Z, on a page of its own in the sheet (which goes to its full height).
        let looks = store?.projectLooks ?? [:]
        let showAll: (String) -> Void = { bot in
            guard let sheet = box.sheet else { return }
            let name = ordered.first { $0.id == bot }?.name ?? String(localized: "this bot")
            let all = NewChatKeysPage(rootView: AnyView(InkBotScaledRoot(NewChatAllProjectsView(projects: projects, looks: looks, botName: name,
                                                                                           last: NewChatLast.project(for: bot)) { pick(bot, $0) })))
            let allTitle = NewChatSheetView.allTitle(projects)
            // [Mac UI check 2026-11-13] C2: Escape here goes back one step to the sheet's first page, not out of the sheet.
            all.onEscape = { [weak all] in all?.navigationController?.popViewController(animated: true) }
            all.view.backgroundColor = InkBotPalette.sheetPage
            all.title = allTitle
            all.navigationItem.largeTitleDisplayMode = .never
            sheet.sheetPresentationController?.animateChanges { sheet.sheetPresentationController?.selectedDetentIdentifier = .large }
            sheet.pushViewController(all, animated: true)
        }
        box.bot = opensOn
        let view = NewChatSheetView(bots: ordered, projects: projects, looks: looks, bot: opensOn, recent: recent, start: pick, showAll: showAll,
                                    onBot: { box.bot = $0 })
        let page = NewChatKeysPage(rootView: AnyView(InkBotScaledRoot(view)))
        // [Mac UI check 2026-11-13] C2: Return starts the chat with the lit bot, as the Start Chat button at the foot does.
        page.onReturn = { pick(box.bot, nil) }
        page.view.backgroundColor = InkBotPalette.sheetPage   // [glass] the glass shows around the rows
        // The sheet is as tall as its rows (New Project…, the last one, is on show without a scroll) up to the full
        // height: the title bar, the pills, Start Chat and the heading, then the projects, All Projects and New Project….
        let listed = NewChatLast.shown(all: projects.map(\.key), recent: favorites)
        let folderHeading = projects.contains { $0.isFolder && listed.keys.contains($0.key) } ? 1 : 0   // [own-folder]
        let rows = CGFloat(listed.keys.count + (listed.more ? 1 : 0) + 1 + folderHeading)
        let fit = UISheetPresentationController.Detent.custom(identifier: .init("new-chat.fit")) { context in
            min(280 + rows * InkBotFont.scaled(44), context.maximumDetentValue)
        }
        // [ipad-polish] Two panes: a pop-over off the compose button, as tall as its rows.
        if let list = self.host {
            PanePopover.hangNext(on: list.composeAnchor?.bar, rect: list.composeAnchor?.rect, arrow: .up, from: list,
                                 size: CGSize(width: dp(400), height: dp(640)), bar: false)
        }
        let sheet = ChatSheet.wrap(page, title: String(localized: "New Chat"), detents: [fit, .large()])
        box.sheet = sheet
        host.present(sheet, animated: true)
    }

    /// [cmd-n] ⌘N: a new chat with the bot Settings › Chat › New Chat (⌘N) names (Hermes unless changed), no chooser;
    /// Filter › Project on one project still starts it there. Ask Every Time is `compose()`, which ⇧⌘N always is.
    /// The project there (owner 2026-11-02) wins over Filter › Project; a project no bot has any more is left out.
    func composeWithKeyBot() {
        let profile = NewChatKeyBot.profile(among: services.bots.map(\.id))
        let keys = (store?.projectEntries() ?? []).map(\.key).filter { $0 != SessionProjects.homeKey }
        if let project = NewChatKeyBot.project(among: keys) {
            newChat(inProject: project, profile: profile)   // Ask Every Time: Choose a Bot, then the chat in the project
            return
        }
        compose(profile: profile)
    }

    /// [cmd-n] ⌥⌘N (New Chat Here): a new chat with the open chat's bot, in the project that holds its folder (Home when
    /// none does). Owner 2026-11-02: "Any others we should have?"
    func newChat(like chat: LiveChatSession) {
        let profile = chat.profile.isEmpty ? "default" : chat.profile
        let membership = chat.storedSessionId.flatMap { store?.listedRow(id: $0, profile: profile)?.projectId }
        let key = store.map { SessionProjects.key(projectId: membership, cwd: chat.workingDirectory, profile: profile, projectsByProfile: $0.projectsByProfile) }
            ?? SessionProjects.homeKey
        if key == SessionProjects.homeKey { newChat(profile: profile) } else { newChat(inProject: key, profile: profile) }
    }

    /// A project's New Chat (its header's +, Compose with Filter › Project on one project): a new chat in the
    /// project's folder, with the picked chip's bot, else Choose a Bot (every bot). A bot without the project is given
    /// it first (same name and folder), so the chat lists under the project rather than under Home.
    /// [project-default-bot] With no bot picked the project's default bot starts the chat at once (`ProjectDefaultBot`);
    /// `asks` (New Chat With…, a card's Other Bots…) always opens the chooser.
    func newChat(inProject key: String, profile: String? = nil, asks: Bool = false) {
        guard let store else { return }
        let holders = store.projectHolders(key: key)
        let label = holders.first?.project.label ?? store.projectEntries().first { $0.key == key }?.label
            ?? (key as NSString).lastPathComponent
        // Drawer membership includes bots that merely worked in this folder. Never add a project to
        // one of them implicitly. Offer a bot that actually has the folder, even for a stale default.
        if drawerOpen != nil {
            let choices = projectBotChoices(key: key).map(\.id)
            guard ProjectSheets.canStartChat(store: store, key: key, hasBots: !choices.isEmpty) else { return }
            let start: (String) -> Void = { [weak self] id in
                guard let self, let store = self.store, let folder = BotChatProject.startFolder(key, profile: id, store: store),
                      ProjectSheets.canStartChat(store: store, key: key, hasBots: true) else { return }
                NewChatLast.note(bot: id, project: key)
                self.newChat(profile: id, folder: folder, start: store.projectNewChat(key).createParams)
            }
            let usual = projectDefaultBot(key: key)
            if !asks, let id = profile ?? usual, choices.contains(id) { start(id); return }
            chooseBot(project: (label, choices), usual: (usual, { [weak self] bot in
                self?.store?.setProjectBotChoice(key, bot)
            }), start)
            return
        }
        // [project-new-chat-model] Project Settings › New Chats: the model and reasoning the chat starts with (read as
        // the chat starts, so a choice made a moment ago counts); nothing chosen adds nothing to `session.create`.
        let start: (String) -> Void = { [weak self] profile in
            let chosen = self?.store?.projectNewChat(key).createParams ?? [:]
            if let held = holders.first(where: { $0.profile == profile }) {
                self?.newChat(profile: profile, folder: held.project.root, start: chosen)
            } else if !holders.isEmpty, holders.allSatisfy({ $0.project.isAuto == true }) {
                // [own-folder] A folder Hermes found, saved by nobody: the chat starts there and no project is made.
                self?.newChat(profile: profile, folder: key, start: chosen)
            } else {
                self?.addProjectThenChat(profile: profile, name: label, folder: key, start: chosen)
            }
        }
        // [sessions-ux] The chooser says which project the chat starts in, the project's own bots first (it read
        // "Choose a Bot" over every bot, Hermes first, with no word of the project).
        if let profile { start(profile); return }
        let usual = projectDefaultBot(key: key)
        if !asks, let usual { start(usual); return }
        chooseBot(project: (label, holders.map(\.profile)), startsChat: true, usual: (usual, { [weak self] bot in
            self?.store?.setProjectBotChoice(key, bot)
        }), start)
    }

    /// [project-default-bot] The bot a project's New Chat starts with; nil asks.
    func projectDefaultBot(key: String) -> String? {
        guard let store else { return nil }
        let bots = services.bots
        let own = store.projectHolders(key: key).map(\.profile).filter { id in
            bots.contains { $0.id == id && (!$0.hidden || id == "default") }
        }
        let available = drawerOpen == nil ? bots.map(\.id) : own
        return ProjectDefaultBot.resolve(stored: store.projectBotChoice(key), own: own, bots: available)
    }

    /// [project-default-bot] The bots a project's Default Bot menu offers: Hermes first, hidden ones left out (the one
    /// chosen stays).
    func projectBotChoices(key: String) -> [(id: String, name: String)] {
        let usual = projectDefaultBot(key: key)
        var bots = services.bots.filter { !$0.hidden || $0.id == "default" || $0.id == usual }
        if drawerOpen != nil {
            let holders = Set(store?.projectHolders(key: key).map(\.profile) ?? [])
            bots.removeAll { !holders.contains($0.id) }
        }
        return (bots.filter { $0.id == "default" } + bots.filter { $0.id != "default" }).map { ($0.id, $0.name) }
    }

    /// A bot without the project: `projects.create` for it with the project's name and folder, then the new chat there.
    /// A failure is said, not hidden: the chat never starts outside the project.
    private func addProjectThenChat(profile: String, name: String, folder: String, start: [String: JSONValue] = [:]) {
        guard let store else { return }
        let hud = slowHUD(String(localized: "Adding Project…"))
        Task { [weak self] in
            defer { hud() }
            guard self?.store === store else { return }
            do {
                let project = try await store.createProject(name: name, folder: folder, profile: profile)
                guard self?.store === store else { return }
                hud()
                store.loadProjects(force: true, also: [profile])
                self?.newChat(profile: profile, folder: project.root, start: start)
            } catch is CancellationError {
            } catch {
                guard let self, self.store === store else { return }
                let reason = SessionActionText.reason(error)
                let retry: (() -> Void)? = reason == SessionActionText.projectsUnsupported ? nil : { [weak self] in
                    guard self?.store === store else { return }
                    self?.addProjectThenChat(profile: profile, name: name, folder: folder, start: start)
                }
                FailureAlert.present(title: String(localized: "Couldn’t Start a New Chat"), reason: reason, detail: SessionActionText.detail(error),
                                     from: self.presenter, retry: retry)
            }
        }
    }

    /// One bot: it is the answer. More: Choose a Bot first (Hermes first, then the Bots list's order); hidden bots left
    /// out, as the chips leave them out (Hermes is always offered).
    /// `project`: a project's New Chat: its name (the sheet is "New Chat", its first heading "In <project>") and the
    /// bots that have it, which are listed first; the others follow under "Other Bots".
    /// [project-default-bot] `usual`: the project's default bot (its row says Default) and what a hold on a row's Make
    /// Default calls.
    func chooseBot(project: (name: String, bots: [String])? = nil, startsChat: Bool = false,
                   usual: (bot: String?, set: (String) -> Void)? = nil, _ picked: @escaping (String) -> Void) {
        var bots = services.bots.filter { !$0.hidden || $0.id == "default" || project?.bots.contains($0.id) == true }
        if drawerOpen != nil, let project {
            bots.removeAll { !project.bots.contains($0.id) }
            guard !bots.isEmpty else { return }
        }
        guard bots.count > 1 || (drawerOpen != nil && project != nil), let host = presenter else {
            picked(bots.first?.id ?? "default")
            return
        }
        let ordered = bots.filter { $0.id == "default" } + bots.filter { $0.id != "default" }
        var groups = [ChooseBotView.Group(title: nil, bots: ordered)]
        if let project {
            let own = ordered.filter { project.bots.contains($0.id) }, others = ordered.filter { !project.bots.contains($0.id) }
            groups = own.isEmpty ? [.init(title: String(localized: "In \(project.name)"), bots: ordered)]
                : [.init(title: String(localized: "In \(project.name)"), bots: own)] + (others.isEmpty ? [] : [.init(title: String(localized: "Other Bots"), bots: others)])
        }
        // The sheet itself is dismissed, not `host.presentedViewController` (which can be nil or another controller: a
        // search the page keeps in its presentation context, a sheet still arriving), and the pick is delivered once,
        // even when UIKit drops the dismissal's completion (a tap during the sheet's own animation).
        final class Box { weak var sheet: UINavigationController?; var delivered = false }
        let box = Box()
        let source = store
        let deliver: (String) -> Void = { [weak self] id in
            guard !box.delivered else { return }
            box.delivered = true
            guard self?.store === source else { return }
            picked(id)
        }
        let setUsual: ((String) -> Void)? = usual.map { choice in
            { [weak self] id in
                guard self?.store === source else { return }
                choice.set(id)
            }
        }
        // [ui-sizing] The scaled root, as every hosted page: its bot names stayed 17 pt beside 75 pt faces at 150 %.
        let picker = UIHostingController(rootView: InkBotScaledRoot(ChooseBotView(groups: groups, usual: usual?.bot,
                                                                                  project: project?.name, setUsual: setUsual) { [weak self] bot in
            guard !box.delivered else { return }
            guard let sheet = box.sheet, sheet.presentingViewController != nil else { deliver(bot.id); return }
            self?.finishChoice(sheet, startsChat: startsChat) { deliver(bot.id) }
        }))
        picker.view.backgroundColor = InkBotPalette.sheetPage   // [glass] the glass shows around the rows
        let chooser = ChatSheet.wrap(picker, title: project == nil ? String(localized: "Choose a Bot") : String(localized: "New Chat"))
        box.sheet = chooser
        host.present(chooser, animated: true)
    }

    /// A new chat in `profile`, started the way the Bots tab starts one (`AppModel.newChat(for:)`): the chat opens at
    /// once with no stored id and makes its session (`session.create`) as it opens. A gateway mints the session live
    /// and writes its row only with the first prompt, so a stored id taken here and opened as a listed chat names a
    /// row that does not exist yet.
    /// `folder`: a project's root; the chat starts there.
    /// [project-new-chat-model] `start`: what the project's settings add to `session.create`.
    func newChat(profile: String, folder: String? = nil, start: [String: JSONValue] = [:]) {
        if drawerOpen != nil {
            guard let store, !store.readOnlyGateway, drawerSurface?.window != nil else { return }
        }
        // The phone menu's list push already plays feedback in openChat(model:).
        if phoneComposeMenu == nil || !(services is BotChatStarting) { Haptics.play(.soft) }
        if let starter = services as? BotChatStarting, let bot = services.bots.first(where: { $0.id == profile }) {
            let chat = start.isEmpty ? starter.newChat(for: bot, folder: folder) : starter.newChat(for: bot, folder: folder, start: start)
            if let drawerOpen { drawerOpen(chat) }
            else { host?.openChat(model: chat, fresh: true, animated: !stagingPhoneChat) }
            return
        }
        guard let store else { return }
        run(String(localized: "Couldn’t Start a New Chat"), {
            let made = try await store.newChat(profile: profile, folder: folder, start: start)
            guard self.store === store else { return }
            let summary = SessionSummary(id: made.storedId, profile: made.profile, title: String(localized: "New Chat"), preview: nil, lastActive: Date(),
                                         source: nil, unread: false, isRunning: false)
            self.open(summary, fresh: true)
        })
    }

    // MARK: - Actions

    /// Runs a write; a failure shows the "Couldn’t …" alert (Try Again runs `retry`, default the same write).
    private func run(_ title: String, owner: String? = nil, _ work: @escaping () async throws -> Void, done: (() -> Void)? = nil,
                     failed: (() -> Void)? = nil, retry: (() -> Void)? = nil) {
        guard let store else { return }
        Task { [weak self] in
            do {
                try await work()
                guard self?.store === store else { return }
                done?()
            } catch is CancellationError {
            } catch {
                guard let self, self.store === store else { return }
                failed?()
                FailureAlert.present(title: title, reason: SessionActionText.reason(error, owner: owner), detail: SessionActionText.detail(error), from: self.presenter) { [weak self] in
                    guard self?.store === store else { return }
                    if let retry { retry() } else { self?.run(title, owner: owner, work, done: done, failed: failed) }
                }
            }
        }
    }

    /// [pr-manage] On a coding project's page: the owner's own label on the chat's code changes (owner 2026-11-19:
    /// "How do I mark a PR as closed"). Mark as Closed where nothing is merged; Reopen takes the mark back. A label
    /// only, so it says nothing of branches. Not shown on a gateway that takes no marks.
    func prMarkNodes(for session: SessionSummary) -> [BotMenuNode] {
        guard onProjectPage, let store, store.prManage, store.isCodingSession(profile: session.profile, cwd: session.cwd) else { return [] }
        let status = store.pullRequest(profile: session.profile, id: session.id) ?? session.pullRequest
        if status?.manual == true {
            return [BotMenuNode(title: String(localized: "Reopen"), image: "arrow.uturn.backward.circle", identifier: "sessions.row.prReopen",
                                kind: .action({ [weak self] in self?.markPRClosed(session, false) }))]
        }
        // [pr-multi] An add-on that lists items (0.1.0) labels an open pull request too; an older one doesn't.
        let marks: Set<SessionPRStatus.State> = status?.items != nil ? [.draft, .open, .none, .unknown] : [.draft, .none, .unknown]
        guard let state = status?.state, marks.contains(state) else { return [] }
        return [BotMenuNode(title: String(localized: "Mark as Closed"), image: "xmark.circle", identifier: "sessions.row.prClose",
                            kind: .action({ [weak self] in self?.markPRClosed(session, true) }))]
    }

    func markPRClosed(_ session: SessionSummary, _ closed: Bool) {
        guard let store else { return }
        Haptics.play(.selection)
        run(closed ? String(localized: "Couldn’t Mark as Closed") : String(localized: "Couldn’t Reopen"), owner: session.owner) { try await store.setPRClosed(session, closed) }
    }

    /// [project-pins] Pinned as the row shows it: everywhere, or on this project's page alone.
    static func pinned(_ session: SessionSummary) -> Bool { session.pinned || session.projectPinned }

    func pin(_ session: SessionSummary) {
        guard let store else { return }
        // [project-pins] On a project's page: a chat pinned there alone unpins there; with Pins Stay in Project on, an
        // unpinned chat pins there alone. A chat pinned everywhere still unpins everywhere (it says so wherever it is).
        let project: String?
        if onProjectPage {
            project = drawerProjectKey ?? host?.projectPageKey
        } else if let host, surface === host, host.isProjectDirectory, host.inlineProjects {
            project = SessionProjects.key(projectId: session.projectId, cwd: session.cwd, profile: session.profile,
                                          projectsByProfile: store.displayProjectsByProfile)
        } else {
            project = nil
        }
        if let key = project {
            if session.projectPinned || (!session.pinned && store.isProjectPinsLocal(key)) {
                Haptics.play(.selection)
                store.setProjectPinned(session, project: key, !session.projectPinned)
                return
            }
        }
        Haptics.play(.selection)
        let pinned = !session.pinned
        run(pinned ? String(localized: "Couldn’t Pin Chat") : String(localized: "Couldn’t Unpin Chat"), owner: session.owner, {
            try await store.setPinned(session, pinned)
        }, done: { [weak self] in self?.drawerSearch?.invalidate(session) })
    }

    func toggleRead(_ session: SessionSummary) {
        Haptics.play(.selection)
        store?.setUnread(session, !session.unread, resolved: drawerSearch?.raw(session)) { [weak self] in
            self?.drawerSearch?.invalidate(session)
        }
    }

    /// [three-piles] On a project's page an archived chat is in its Done pile, so there the verb is Done (and Not Done
    /// to take it back out); everywhere else it is Archive and Unarchive. The same write either way.
    var onProjectPage: Bool { drawerProjectKey != nil || (host?.isProjectPage == true && surface === host) }
    func archiveWords(_ session: SessionSummary) -> (menu: String, swipe: String, symbol: String) {
        if onProjectPage {
            return session.archived ? (String(localized: "Mark as Not Done"), String(localized: "Not Done"), "arrow.uturn.backward.circle") : (String(localized: "Mark as Done"), String(localized: "Done"), "checkmark.circle")
        }
        return session.archived ? (String(localized: "Unarchive"), String(localized: "Unarchive"), "tray.and.arrow.up") : (String(localized: "Archive"), String(localized: "Archive"), "archivebox")
    }

    /// Archive asks nothing: the row goes and "Archived “<title>” · Undo" shows at the tap, with Filter › Archived as
    /// the way back drawn under it (not while Show › Archived is on: the row comes back marked). An Undo tapped before
    /// the gateway answered waits for the archive, then unarchives. On an archived row the same verb unarchives (no
    /// pill: "Unarchived" shows once the gateway has it).
    func archive(_ session: SessionSummary, compact: Bool = false) {
        guard let store else { return }
        Haptics.play(.selection)
        let resolved = drawerSearch?.raw(session)
        if session.archived {
            run(String(localized: "Couldn’t Unarchive Chat"), owner: session.owner, { try await store.setArchived(session, false, resolved: resolved) },
                done: { [weak self] in
                    self?.drawerSearch?.invalidate(session)
                    MenusHUD.show(self?.onProjectPage == true ? String(localized: "Back in Active") : String(localized: "Unarchived"), in: self?.surface?.view)
                },
                retry: { [weak self] in self?.archive(session) })
            return
        }
        let archiving = Task { try await store.setArchived(session, true, resolved: resolved) }
        let page = onProjectPage
        let wayBack = drawerOpen == nil ? (page ? SessionActionText.doneWayBack : SessionActionText.archivedWayBack)
            : (page ? String(localized: "Find it in Done in this project.") : String(localized: "Find it in Archived."))
        let label = compact
            ? (page ? String(localized: "Done") : String(localized: "Archived"))
            : (page ? String(localized: "Done “\(rowTitle(session))”") : String(localized: "Archived “\(rowTitle(session))”"))
        let pill = store.readOnlyGateway ? nil : UndoPill.show(label: label, wayBack: wayBack,
            showsWayBack: !compact && (drawerOpen != nil || page || !store.view.showArchived),
            in: surface) { [self] in
            Task {
                guard (try? await archiving.value) != nil, self.store === store else { return }
                var archived = session
                archived.archived = true
                self.run(String(localized: "Couldn’t Unarchive Chat"), owner: session.owner) { try await store.setArchived(archived, false) }
            }
        }
        Task { [weak self] in
            do {
                try await archiving.value
                guard self?.store === store else { return }
                self?.drawerSearch?.invalidate(session)
                self?.leaveRemovedChat(session)
            } catch {
                pill?.dismiss(animated: true)
                guard let self, self.store === store else { return }
                FailureAlert.present(title: String(localized: "Couldn’t Archive Chat"), reason: SessionActionText.reason(error, owner: session.owner), detail: SessionActionText.detail(error), from: self.presenter) { [weak self] in
                    guard self?.store === store else { return }
                    self?.archive(session)
                }
            }
        }
    }

    /// [undo-delete] Delete asks nothing (owner 2026-12-05, Grok Bot design study; it used to ask in an action sheet):
    /// the row goes at once and "Chat Deleted · Undo" shows for about 5 s. The delete is sent only when the toast ends
    /// without Undo (`DeferredDelete`); a failure then puts the row back and says why. A read-only gateway refuses at
    /// once with its reason (`deleteNow`), as before.
    func deleteChat(_ session: SessionSummary) {
        guard let store else { return }
        guard !store.readOnlyGateway else { deleteNow(session); return }
        Haptics.play(.selection)
        DeferredDelete.run(in: surface, hide: {
            store.hideForDelete(id: session.id, profile: session.profile)
            leaveRemovedChat(session)
        }, restore: {
            store.keepAfterDelete(id: session.id, profile: session.profile)
        }, commit: { [weak self] in
            // Each pending deletion commits to its original store, even if the active account changed.
            try await store.delete(session)
            guard self?.store === store else { return }
            self?.drawerSearch?.invalidate(session)
        }, failed: { [self, weak origin = drawerOrigin ?? surface] error in
            guard self.store === store else { return }
            FailureAlert.present(title: String(localized: "Couldn’t Delete Chat"), reason: SessionActionText.reason(error, owner: session.owner),
                                 detail: SessionActionText.detail(error), from: self.presenter ?? origin) { [self] in
                guard self.store === store else { return }
                self.deleteChat(session)
            }
        })
    }

    /// The delete sent at once: the row dims with a spinner and closes up when the gateway has deleted it (a failure
    /// undims it and says why).
    private func deleteNow(_ session: SessionSummary) {
        guard let store else { return }
        let key = SessionsViewController.key(session)
        host?.setBusy(key, true)
        run(String(localized: "Couldn’t Delete Chat"), owner: session.owner, { try await store.delete(session) },
            done: { [weak self] in
                Haptics.play(.success)
                self?.host?.setBusy(key, false)
                self?.leaveRemovedChat(session)
            },
            failed: { [weak self] in self?.host?.setBusy(key, false) },
            retry: { [weak self] in self?.deleteNow(session) })
    }

    /// Rename… : a prompt with the title, Save off until it changes.
    func rename(_ session: SessionSummary) {
        guard let host = presenter, let store else { return }
        if UIDevice.current.userInterfaceIdiom == .phone {
            InkTitleDetail.editChat(from: host, current: session.title, identifier: "session.rename",
                                    owner: session.owner) { [weak self] typed in
                guard self?.store === store else { throw MenusError.offline }
                let stored = try await store.rename(session, to: typed)
                if self?.store === store { self?.drawerSearch?.invalidate(session) }
                return stored
            }
            return
        }
        TextPrompt.present(title: String(localized: "Rename Chat"), text: session.title, placeholder: String(localized: "Untitled Chat"), action: String(localized: "Save"), requireChange: true,
                           identifier: "session.rename", selectText: true, from: host) { [weak self] text in
            guard self?.store === store else { return }
            let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard typed != session.title.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            self?.run(String(localized: "Couldn’t Rename Chat"), owner: session.owner, { try await store.rename(session, to: typed) }, done: { [weak self] in
                self?.drawerSearch?.invalidate(session)
                Haptics.play(.success)
            })
        }
    }

    /// A project header's hold › Rename Project…: the new name goes to every bot that holds the project's folder.
    func renameProject(key: String, title: String) {
        guard let host = presenter, let store else { return }
        TextPrompt.present(title: String(localized: "Rename Project"), text: title, placeholder: String(localized: "Project Name"), action: String(localized: "Save"), requireChange: true,
                           identifier: "project.rename", selectText: true, from: host) { [weak self] text in
            guard self?.store === store else { return }
            let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !typed.isEmpty, typed != title.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            self?.run(String(localized: "Couldn’t Rename Project"), { try await store.renameProject(key: key, to: typed) }, done: {
                Haptics.play(.success)
                store.loadProjects(force: true)
            })
        }
    }

    /// A project header's hold › Remove Saved Project…: asked first; the chats and the folder are kept.
    func deleteProject(key: String, title: String, showFolder: Bool = false) {
        guard let host = presenter, let store else { return }
        let folder = key.hasPrefix("/") || key.hasPrefix("~/") ? "\(key)\n\n" : ""
        let scope = showFolder || store.projectHolders(key: key).count > 1 ? String(localized: "It is removed for every bot that has it.") + "\n\n" : ""
        TextPrompt.confirm(title: String(localized: "Remove “\(title)”?"),
                           message: folder + scope + String(localized: "Its chats and its folder are kept. Chats still in the folder will show under the folder’s name instead."),
                           action: String(localized: "Remove Saved Project"), from: host) { [weak self] in
            guard self?.store === store else { return }
            self?.run(String(localized: "Couldn’t Remove Saved Project"), { try await store.deleteProject(key: key) }, done: { [weak self] in
                Haptics.play(.success)
                MenusHUD.show(String(localized: "Removed \(title)"), in: self?.surface?.view)
                store.loadProjects(force: true)
            })
        }
    }

    func setColor(_ session: SessionSummary, _ color: Int?) {
        Haptics.play(.selection)
        store?.setColor(session, color, resolved: drawerSearch?.raw(session))
        drawerSearch?.invalidate(session)
    }

    func copyID(_ session: SessionSummary) {
        UIPasteboard.general.string = session.id
        #if DEBUG
        DebugHooks.recordText(session.id, as: "copy.txt")
        #endif
        Haptics.play(.success)
        InkBotToast.copied(over: surface?.view)
    }

    /// Show the concrete working folders before changing which files the bot will use. A project-only
    /// pin belongs to its original folder and is cleared by the store only after the move succeeds.
    private func confirmMove(_ session: SessionSummary, folder: String, label: String, adding: Bool = false,
                             membership: Bool = false, onMove: @escaping () -> Void) {
        guard let host = presenter, let store else { return }
        let source = SessionProjects.key(projectId: session.projectId, cwd: session.cwd, profile: session.profile, projectsByProfile: store.displayProjectsByProfile)
        let localPin = store.projectPinKeys[source]?.contains(SessionListPipeline.key(session)) == true
        let bot = self.host?.ownerName(of: session) ?? store.ownerName(for: session)
        let from = session.cwd.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Home")
        var lines = membership
            ? [String(localized: "The chat joins \(label). Its working folder stays \(from), so \(bot) keeps working there.")]
            : [String(localized: "From \(from)\nTo \(folder)"), String(localized: "\(bot) will use the new folder for future work. The chat keeps its history and existing files stay where they are.")]
        if adding { lines.append(String(localized: "This also adds the project for \(bot).")) }
        if localPin { lines.append(String(localized: "The pin in the original project will be removed.")) }
        if session.isRunning || session.status == .working { lines.append(String(localized: "Work already running may still use the original folder.")) }
        let prompt = UIAlertController(title: String(localized: "Move to \(label)?"), message: lines.joined(separator: "\n\n"), preferredStyle: .alert)
        prompt.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        prompt.addAction(UIAlertAction(title: String(localized: "Move Chat"), style: .default) { [weak self] _ in
            guard self?.store === store else { return }
            onMove()
        })
        FailureAlert.topmost(host)?.present(prompt, animated: true)
    }

    func move(_ session: SessionSummary, to project: SessionProject) {
        guard let store else { return }
        let membership = store.usesProjectMembership && project.isAuto != true
        confirmMove(session, folder: project.root, label: project.label, membership: membership) { [weak self] in
            self?.run(String(localized: "Couldn’t Move Chat"), { try await store.move(session, to: project) }) { [weak self] in
                Haptics.play(.success)
                self?.drawerSearch?.invalidate(session)
                MenusHUD.show(String(localized: "Moved to \(project.label)"), in: self?.surface?.view)
            }
        }
    }

    /// Take a chat out of its project to Home (Hermes 1.0+ explicit project membership).
    func removeFromProject(_ session: SessionSummary) {
        guard let store else { return }
        run(String(localized: "Couldn’t Move Chat"), { try await store.removeFromProject(session) }) { [weak self] in
            Haptics.play(.success)
            self?.drawerSearch?.invalidate(session)
            MenusHUD.show(String(localized: "Moved to Home"), in: self?.surface?.view)
        }
    }

    /// [drag-to-project] A chat dropped on a project's group (`key`, `SessionProjects.key`): its bot's project there, and a
    /// bot without one is given it first (same name and folder), as a project's New Chat does, so the chat lists under
    /// the project it was dropped on.
    func move(_ session: SessionSummary, toProject key: String, label: String) {
        guard let store else { return }
        if let held = store.projectHolders(key: key).first(where: { $0.profile == session.profile }) {
            move(session, to: held.project)
            return
        }
        confirmMove(session, folder: key, label: label, adding: true) { [weak self] in
            self?.run(String(localized: "Couldn’t Move Chat"), {
                let project = try await store.createProject(name: label, folder: key, profile: session.profile)
                guard self?.store === store else { return }
                store.loadProjects(force: true, also: [session.profile])
                try await store.move(session, to: project)
            }, done: { [weak self] in
                Haptics.play(.success)
                self?.drawerSearch?.invalidate(session)
                MenusHUD.show(String(localized: "Moved to \(label)"), in: self?.surface?.view)
            })
        }
    }

    /// Move to Project › New Project…: a name, folder, and optional icon/color, then the chat moves into it.
    func newProjectThenMove(_ session: SessionSummary) {
        guard let store else { return }
        askNewProject(profile: session.profile) { [weak self] name, folder, look in
            Task { [weak self] in
                guard self?.store === store else { return }
                do {
                    let project = try await store.createProject(name: name, folder: folder, profile: session.profile)
                    guard self?.store === store else { return }
                    if !look.isEmpty { store.setProjectLook(SessionProjects.key(project, profile: session.profile), look) }
                    store.loadProjects(force: true, also: [session.profile])
                    self?.move(session, to: project)
                } catch is CancellationError {
                } catch {
                    guard self?.store === store else { return }
                    FailureAlert.present(title: String(localized: "Couldn’t Create Project"), reason: SessionActionText.reason(error),
                                         detail: SessionActionText.detail(error), from: self?.presenter)
                }
            }
        }
    }

    /// [sessions-m9] Filter › Project › New Project… (docs/spec/3x-sessions.md §8): the project is the
    /// picked chip's bot's, else (with more than one bot) the bot chosen first. It is only created, never turned on as
    /// a filter.
    func newProjectFromFilter(profile: String?) {
        if let profile { newProject(profile: profile) } else { chooseBot { [weak self] profile in self?.newProject(profile: profile) } }
    }

    /// The directory opens the saved project. Filter and New Chat keep their own destinations.
    func createAndOpenProject(profile: String?) {
        let create: (String) -> Void = { [weak self] profile in
            self?.newProject(profile: profile, opensProject: true)
        }
        if let profile { create(profile) } else { chooseBot(create) }
    }

    /// `name`, `folder`, `look`: what was chosen before a failure (Try Again brings it back).
    /// `startsChat`: the New Chat sheet's New Project…: a new chat opens in the project once it is made.
    func newProject(profile: String, name: String = "", folder: String = "", look: ProjectLook = ProjectLook(), startsChat: Bool = false, opensProject: Bool = false) {
        guard let store else { return }
        askNewProject(profile: profile, name: name, folder: folder, look: look) { [weak self] name, folder, look in
            // A slow gateway: "Creating Project…" once the call has taken 400 ms, until it answers (30 s at most).
            let hud = self?.slowHUD(String(localized: "Creating Project…")) ?? {}
            Task { [weak self] in
                defer { hud() }
                guard self?.store === store else { return }
                do {
                    let project = try await store.createProject(name: name, folder: folder, profile: profile)
                    guard self?.store === store else { return }
                    if !look.isEmpty {
                        store.setProjectLook(SessionProjects.key(project, profile: profile), look)
                    }
                    hud()
                    // The bot it was made for is read again whether or not it owns a listed chat.
                    store.loadProjects(force: true, also: [profile])
                    if startsChat { self?.newChat(profile: profile, folder: project.root); return }
                    if opensProject, let host = self?.host {
                        host.openProjectPage(SessionProjects.key(project, profile: profile))
                        return
                    }
                    Haptics.play(.success)
                    MenusHUD.show(String(localized: "Created \(project.label)"), in: self?.surface?.view)
                } catch is CancellationError {
                } catch {
                    guard let self, self.store === store else { return }
                    let reason = SessionActionText.reason(error)
                    // A gateway without projects cannot be asked again to any use.
                    let retry: (() -> Void)? = reason == SessionActionText.projectsUnsupported ? nil : { [weak self] in
                        guard self?.store === store else { return }
                        self?.newProject(profile: profile, name: name, folder: folder, look: look, startsChat: startsChat, opensProject: opensProject)
                    }
                    FailureAlert.present(title: String(localized: "Couldn’t Create Project"), reason: reason, detail: SessionActionText.detail(error),
                                         from: self.presenter, retry: retry)
                }
            }
        }
    }

    /// Presents the SwiftUI New Project sheet (Name, Folder with inline Choose Folder…, and optional Icon & Color).
    private func askNewProject(profile: String, name: String = "", folder: String = "", look: ProjectLook = ProjectLook(),
                               create made: @escaping (_ name: String, _ folder: String, _ look: ProjectLook) -> Void) {
        guard let store, let host = FailureAlert.topmost(presenter) else { return }
        NewProjectSheet.present(from: host, store: store, profile: profile, name: name, folder: folder, look: look, onCreate: made)
    }

    /// Branch in New Chat: the gateway copies the chat into a new one, which opens.
    func branch(_ session: SessionSummary) {
        guard let store else { return }
        let hud = slowHUD(String(localized: "Branching…"))
        run(String(localized: "Couldn’t Branch Chat"), {
            defer { hud() }
            let made = try await store.branch(session)
            guard self.store === store else { return }
            var opened = session
            opened.id = made.storedId
            opened.profile = made.profile
            opened.unread = false
            opened.pinned = false
            opened.archived = false
            opened.color = nil
            opened.searchSnippet = nil
            opened.lastActive = Date()
            self.open(opened)
        })
    }

    /// Share: the whole chat as text through the share sheet; "Preparing to Share…" once it takes over 400 ms.
    func share(_ session: SessionSummary) {
        guard let store, !sharing else { return }
        sharing = true
        let hud = slowHUD(String(localized: "Preparing to Share…"))
        let bot = host?.ownerName(of: session) ?? store.ownerName(for: session)
        Task { [weak self] in
            defer { self?.sharing = false }
            do {
                let text = try await store.transcriptText(session, botName: bot)
                hud()
                guard self?.store === store else { return }
                #if DEBUG
                DebugHooks.recordText(text, as: "share.txt")
                #endif
                self?.present(items: [TranscriptShareItem(text: text, title: session.title)], key: SessionsViewController.key(session))
            } catch {
                hud()
                guard let self, self.store === store else { return }
                FailureAlert.present(title: String(localized: "Couldn’t Share Chat"), reason: SessionActionText.reason(error), detail: SessionActionText.detail(error), from: self.presenter) { [weak self] in
                    guard self?.store === store else { return }
                    self?.share(session)
                }
            }
        }
    }

    /// Export Chat: the stored chat as a .json file through the share sheet (Save to Files, AirDrop…).
    func exportJSON(_ session: SessionSummary) {
        guard let store else { return }
        let hud = slowHUD(String(localized: "Preparing Export…"))
        run(String(localized: "Couldn’t Export Chat"), {
            defer { hud() }
            let data = try await store.exportJSON(session)
            guard self.store === store else { return }
            let folder = FileManager.default.temporaryDirectory.appending(path: "session-export", directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: SessionActionText.exportFilename(sessionId: session.id, title: session.title))
            try data.write(to: url, options: .atomic)
            #if DEBUG
            DebugHooks.recordText(url.lastPathComponent + "\n" + (String(data: data, encoding: .utf8) ?? ""), as: "export.txt")
            #endif
            self.present(items: [url], key: SessionsViewController.key(session))
        })
    }

    private func present(items: [Any], key: String) {
        guard let top = FailureAlert.topmost(presenter) else { return }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = anchor(forKey: key)
        }
        top.present(sheet, animated: true)
    }

    /// A HUD that shows only when the work takes longer than 400 ms; the returned stop takes it down.
    private func slowHUD(_ text: String) -> () -> Void {
        let box = SlowHUDBox()
        let view = surface?.view
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard !box.stopped else { return }
            box.shown = MenusHUD.show(text, symbol: nil, in: view, seconds: nil)
        }
        return {
            box.stopped = true
            MenusHUD.hide(box.shown)
        }
    }
}

private final class SlowHUDBox {
    var shown: UIView?
    var stopped = false
}

/// Choose a Bot: each bot's face and name (a project's New Chat with no bot picked, New Project… from the filter).
struct ChooseBotView: View {
    struct Group { var title: String?; var bots: [Bot] }
    var groups: [Group]
    /// [project-default-bot] The project's default bot: its row says Default. A hold on a row offers Make Default
    /// (`setUsual`), which leaves the sheet open.
    @State var usual: String? = nil
    var project: String? = nil
    var setUsual: ((String) -> Void)? = nil
    var pick: (Bot) -> Void

    var body: some View {
        List {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            Section {
                ForEach(group.bots) { bot in
                    Button { pick(bot) } label: {
                        // [ui-sizing 2026-11-09] A name-only row: a 32 pt face in a 44 pt row (× UI Scale), not the Bots
                        // list's 50 pt face in a 58 pt row; four bots filled the half sheet on a 375 pt phone.
                        HStack(spacing: dp(12)) {
                            HeadImage(raw: bot.head, profile: bot.id, size: InkBotFont.scaled(32), working: false)
                            Text(bot.name).foregroundStyle(Color.inkBotLabel)
                            Spacer(minLength: 0)
                            if usual == bot.id {
                                Text("Default").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                    .accessibilityIdentifier("choose-bot-default-mark")
                            }
                        }
                        .frame(minHeight: InkBotFont.scaled(44))
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("choose-bot-\(bot.id)")
                    .contextMenu {
                        if let setUsual, usual != bot.id {
                            Button {
                                Haptics.play(.selection)
                                usual = bot.id
                                setUsual(bot.id)
                            } label: {
                                Label(project.map { String(localized: "Make Default for \($0)") } ?? String(localized: "Make Default"), systemImage: "checkmark.circle")
                            }
                            .accessibilityIdentifier("choose-bot-make-default")
                        }
                    }
                }
            } header: {
                if let title = group.title { Text(title).accessibilityIdentifier("choose-bot-heading") }
            }
            .inkBotSheetRows()
            }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .listStyle(.insetGrouped)
    }
}

/// Filter the records before grouping: a discovered root must never supply a saved project's
/// name, or force a path suffix on an unrelated saved project of the same name.
nonisolated enum PhoneChatProjects {
    static func entries(_ projects: [String: [SessionProject]], profile: String, archived: Set<String>) -> [SessionProjectEntry] {
        let saved = projects.mapValues { rows in
            rows.filter { $0.isAuto != true && ProjectPageHeader.workingFolder($0.root) != nil &&
                !archived.contains(SessionProjects.folderKey($0.root)) }
        }
        return SessionProjects.entries(saved, order: [profile])
    }
}

/// A single presentation for all three levels. The gateway and agent are checked again after
/// dismissal, before a selection can create a project or open a chat.
@MainActor @Observable private final class PhoneNewChatMenu {
    enum Destination { case plain, project(String), create }
    @ObservationIgnored private weak var organizer: SessionsOrganizer?
    @ObservationIgnored private weak var button: UIButton?
    @ObservationIgnored private weak var page: UIViewController?
    private let source: SessionStore
    private(set) var profile: String
    private(set) var bots: [Bot]
    private(set) var projects: [SessionProjectEntry] = []
    private var closing = false

    init(organizer: SessionsOrganizer, store: SessionStore, button: UIButton, picked: String?) {
        self.organizer = organizer
        source = store
        self.button = button
        let choices = Self.choices(in: organizer.services)
        bots = choices
        profile = NewChatLast.opensOn(picked: picked, last: InkBotHeader.currentBot(in: organizer.services)?.id ?? NewChatLast.bot,
                                      among: choices.map(\.id))
    }

    private static func choices(in services: any AppServices) -> [Bot] {
        let visible = services.bots.filter { !$0.hidden || $0.id == "default" }
        return visible.filter { $0.id == "default" } + visible.filter { $0.id != "default" }
    }

    func present(from host: UIViewController) {
        let controller = UIHostingController(rootView: InkBotScaledRoot(PhoneNewChatPanel(menu: self)))
        controller.modalPresentationStyle = .overFullScreen
        controller.view.backgroundColor = .clear
        controller.view.accessibilityViewIsModal = true
        page = controller
        host.present(controller, animated: false)
        source.loadProjects(also: bots.map(\.id))
        refresh()
    }

    var anchorBottom: CGFloat {
        guard let button else { return 0 }
        return button.convert(button.bounds, to: button.window).maxY
    }

    func refresh() {
        guard !closing else { return }
        guard let organizer, organizer.store === source, !source.readOnlyGateway else { return close() }
        let ordered = Self.choices(in: organizer.services)
        guard ordered.contains(where: { $0.id == profile }) else { return close() }
        if bots != ordered { bots = ordered }
        let entries = PhoneChatProjects.entries(source.projectsByProfile, profile: profile, archived: source.archivedProjects)
        if projects != entries { projects = entries }
    }

    func select(_ bot: Bot) {
        guard let organizer, organizer.store === source, bots.contains(where: { $0.id == bot.id }) else { return }
        profile = bot.id
        if InkBotHeader.note(profile: profile, in: organizer.services) {
            (organizer.host?.tabBarController as? MainTabController)?.botsViewController.setNeedsReload(animated: false)
        }
        refresh()
    }

    func close(_ destination: Destination? = nil) {
        guard let page, !closing else { return }
        closing = true
        page.dismiss(animated: false) { [self] in
            guard let destination, let organizer, organizer.store === source, !source.readOnlyGateway,
                  organizer.host?.viewIfLoaded?.window != nil,
                  Self.choices(in: organizer.services).contains(where: { $0.id == profile }) else { return }
            switch destination {
            case .plain:
                NewChatLast.note(bot: profile, project: nil)
                organizer.newChat(profile: profile)
            case .project(let key):
                guard PhoneChatProjects.entries(source.projectsByProfile, profile: profile, archived: source.archivedProjects)
                    .contains(where: { $0.key == key }) else { return }
                NewChatLast.note(bot: profile, project: key)
                organizer.newChat(inProject: key, profile: profile)
            case .create:
                Haptics.play(.selection)
                organizer.newProject(profile: profile, startsChat: true)
            }
        }
    }
}

private struct PhoneNewChatPanel: View {
    enum Level { case main, projects, agents }
    let menu: PhoneNewChatMenu
    @State private var level = Level.main
    @State private var query = ""
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var rowHeight: CGFloat { max(44, ceil(InkBotFont.preferred(.body).lineHeight) + 16) }
    private let startTitle = String(localized: "New Chat")
    private let projectsTitle = String(localized: "Chat in a Project")
    private let agentsTitle = String(localized: "Switch Agent")
    private let createTitle = String(localized: "New Project")

    private func width(available: CGFloat) -> CGFloat {
        let titles = level == .main ? [startTitle, projectsTitle, agentsTitle, createTitle]
            : [String(localized: "Choose a Project"), String(localized: "Choose an Agent")]
        let text = titles.map { ($0 as NSString).size(withAttributes: [.font: InkBotFont.preferred(.body)]).width }.max() ?? 0
        let needed = level == .main ? max(164, ceil(text) + 44) : max(220, ceil(text) + 77)
        return min(needed, max(0, available - 32))
    }

    var body: some View {
        GeometryReader { proxy in
            let top = max(0, menu.anchorBottom + 7 - proxy.frame(in: .global).minY)
            let shape = RoundedRectangle(cornerRadius: level == .main ? 26 : 34, style: .continuous)
            ZStack(alignment: .topTrailing) {
                Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture { cancel() }
                VStack(spacing: 0) {
                    if level == .main { actions } else { choices }
                }
                .font(.inkBot(.body))
                .foregroundStyle(Color.inkBotLabel)
                .buttonStyle(MenuPress())
                .padding(.vertical, level == .main ? 7 : 9)
                .frame(width: width(available: proxy.size.width))
                .background(Color.inkBotGroupedCard.opacity(0.986), in: shape) // scale-ok: B5 masks list text beneath the menu.
                .background(.regularMaterial, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.inkBotStroke, lineWidth: 0.5).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.10), radius: 15, y: 8)
                .contentShape(shape)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("new-chat-menu")
                .accessibilityAction(.escape) { back() }
                .scaleEffect(appeared ? 1 : 0.84, anchor: UnitPoint(x: level == .main ? 0.6 : 0.7, y: 0))
                .opacity(appeared ? 1 : 0)
                .padding(.trailing, 16)
                .padding(.top, top)
                .padding(.bottom, 8)
            }
            .background(Button(action: back) { EmptyView() }.keyboardShortcut(.cancelAction))
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.2)) { appeared = true }
        }
    }

    private func cancel() {
        Haptics.play(.soft)
        menu.close()
    }

    private func back() {
        if level == .main { cancel() } else { show(.main) }
    }

    private func show(_ next: Level) {
        Haptics.play(.selection)
        query = ""
        level = next
    }

    private var actions: some View {
        ViewThatFits(in: .vertical) {
            mainRows.fixedSize(horizontal: false, vertical: true)
            ScrollView { mainRows }
        }
    }

    private var mainRows: some View {
        VStack(spacing: 0) {
            action(startTitle, "new-chat-start") { menu.close(.plain) }
            action(projectsTitle, "new-chat-project-all") { show(.projects) }
            action(agentsTitle, "new-chat-switch-agent") { show(.agents) }
            action(createTitle, "new-chat-project-new") { menu.close(.create) }
        }
    }

    private func action(_ title: String, _ id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(verbatim: title).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                .padding(.horizontal, 22).contentShape(Rectangle()) // scale-ok: B5 leaves 120 pt for text in the 164 pt panel.
        }
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var choices: some View {
        Button(action: back) {
            row(level == .projects ? String(localized: "Choose a Project") : String(localized: "Choose an Agent")) {
                Image(systemName: "chevron.backward")
            }
        }
        .accessibilityIdentifier("new-chat-back")
        .accessibilityHint(Text("Back"))
        if level == .projects {
            if menu.projects.count > NewChatLast.showAllUpTo {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.inkBotLabel2)
                    TextField("Search projects", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("new-chat-all-search")
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Color.inkBotFill3, in: Capsule())
                .padding(.horizontal, 12).padding(.vertical, 4)
            }
            let results = menu.projects.count <= NewChatLast.showAllUpTo || query.isEmpty
                ? menu.projects : menu.projects.filter { $0.matches(query) }
            if results.isEmpty {
                Text(menu.projects.isEmpty ? String(localized: "No Projects Yet") : String(localized: "No projects match."))
                    .font(.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    .frame(minHeight: rowHeight).padding(.horizontal, 16)
                    .accessibilityIdentifier("new-chat-project-empty")
            } else {
                rows(count: results.count) {
                    ForEach(results) { entry in
                        Button { menu.close(.project(entry.key)) } label: {
                            row(entry.displayName) { Image(systemName: "folder").foregroundStyle(Color.inkBotTint) }
                        }
                        .accessibilityIdentifier("new-chat-project-\(entry.displayName)")
                    }
                }
                .id(query)
            }
        } else {
            rows(count: menu.bots.count) {
                ForEach(menu.bots) { bot in
                    let selected = bot.id == menu.profile
                    Button { menu.select(bot); show(.main) } label: {
                        row(bot.name, checked: selected) { HeadImage(raw: bot.head, profile: bot.id, size: 23) }
                    }
                    .accessibilityIdentifier("new-chat-bot-\(bot.id)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func rows<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        ScrollView { LazyVStack(spacing: 0) { content() } }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: rowHeight * CGFloat(min(count, NewChatLast.showAllUpTo)))
    }

    private func row<Icon: View>(_ title: String, checked: Bool = false, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 14) {
            icon().frame(width: 23, height: 23).accessibilityHidden(true)
            Text(verbatim: title).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            if checked { Image(systemName: "checkmark").foregroundStyle(Color.inkBotTint).accessibilityHidden(true) }
        }
        .padding(.leading, 24).padding(.trailing, 16)
        .frame(minHeight: rowHeight).contentShape(Rectangle())
    }

    private struct MenuPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.48 : 1)
        }
    }
}

/// Compose's New Chat sheet (owner 2026-11-10, "one go-to"; 2026-11-11, "without overwhelm"): the bots as pills, one
/// lit; under "In a project (optional)" the projects (all of them while there are few, else the lit bot's five most
/// recent and All Projects), then New Project…; Start Chat, the usual case, at the foot of the sheet. A tap on a pill
/// changes the bot; the button or a project's row starts the chat.
struct NewChatSheetView: View {
    /// The New Project… row (never a project's key, which is a folder path).
    static let newProjectTag = "\u{1F}new-project"
    var bots: [Bot]
    var projects: [SessionProjectEntry]
    var looks: [String: ProjectLook] = [:]
    @State var bot: String
    /// The lit bot's recent projects, newest first.
    var recent: (String) -> [String] = { _ in [] }
    /// `project`: nil (no project), a project's key, or `newProjectTag`.
    var start: (_ bot: String, _ project: String?) -> Void
    var showAll: (_ bot: String) -> Void = { _ in }
    /// The lit bot changed (the sheet's Return starts the chat with it).
    var onBot: (_ bot: String) -> Void = { _ in }

    private var faceSize: CGFloat { Theme.isDesktop ? InkBotFont.scaled(20) : InkBotFont.scaled(24) }
    /// A sheet card's row margin: the Mac's one list gutter; 16 pt on the iPhone and iPad, as its form rows.
    fileprivate static var rowSide: CGFloat { DeviceWord.isMac ? ListGutter.side : 16 }
    private static var rowInsets: EdgeInsets { EdgeInsets(top: 0, leading: rowSide, bottom: 0, trailing: rowSide) }
    /// The bot pills' room inside their card (owner 2026-11-22: 2pt left them pressed against the card's sides). The
    /// same 8 all round, so the pills sit centred with an even rim; on the phone it is the strip's content inset, so a
    /// scrolled pill still slides out under the card's edge.
    private static let pillInset = EdgeInsets(top: dp(8), leading: dp(8), bottom: dp(8), trailing: dp(8))

    private var botName: String { bots.first { $0.id == bot }?.name ?? "Hermes" }

    /// [own-folder] The row and the page that hold every entry: named for what they hold.
    static func allTitle(_ entries: [SessionProjectEntry]) -> String {
        entries.contains(where: \.isFolder) ? String(localized: "All Projects and Folders") : String(localized: "All Projects")
    }

    private func entryRow(_ key: String, last: String?) -> some View {
        Group {
            if let entry = projects.first(where: { $0.key == key }) {
                NewChatProjectRow(title: entry.displayName, look: looks[key] ?? ProjectLook(), last: NewChatLast.marks(stored: last, row: key)) { start(bot, key) }
                    .listRowInsets(Self.rowInsets)
                    .accessibilityIdentifier("new-chat-\(entry.isFolder ? "folder" : "project")-\(entry.label)")
            }
        }
    }

    private var newProjectRow: some View {
        Button { start(bot, Self.newProjectTag) } label: {
            HStack(spacing: dp(12)) {
                Image(systemName: "folder.badge.plus").frame(width: InkBotFont.scaled(24))
                Text("New Project…")
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.inkBotTintText)
            .frame(minHeight: max(44, InkBotFont.scaled(44)))
            .contentShape(Rectangle())
        }
        .listRowInsets(Self.rowInsets)
        .accessibilityIdentifier("new-chat-project-new")
    }

    @ViewBuilder private var botPills: some View {
        ForEach(bots) { item in
            SessionPill(caption: item.name, name: item.name, picked: bot == item.id,
                        identifier: "new-chat-bot-\(item.id)", hasFace: true) {
                bot = item.id
            } face: {
                HeadImage(raw: item.head, profile: item.id, size: faceSize, working: false)
            }
            .id(item.id)
        }
    }

    var body: some View {
        let listed = NewChatLast.shown(all: projects.map(\.key), recent: recent(bot))
        let last = NewChatLast.project(for: bot)
        // [own-folder] Saved projects under their heading; folders Hermes found (nobody saved them) under their own.
        let folderKeys = Set(projects.filter(\.isFolder).map(\.key))
        let shownProjects = listed.keys.filter { !folderKeys.contains($0) }
        let shownFolders = listed.keys.filter { folderKeys.contains($0) }
        let hasProjects = projects.count > folderKeys.count
        List {
            Section {
                if DeviceWord.isMac {
                    // Mac pass 2026-11-14: a plain mouse wheel can't move a sideways strip, so a bot past the sheet's
                    // edge (Finance, cut in half with five bots) was out of reach without a trackpad. On the Mac the
                    // pills wrap to another line, as the job editor's faces do (FEEL-LIST #32).
                    PagesFlowLayout(spacing: dp(8), lineSpacing: 8) { botPills }
                        .padding(Self.pillInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .inkBotDesktopBareRow()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing: dp(8)) { botPills }
                                .padding(Self.pillInset)
                        }
                        .scrollIndicators(.hidden)
                        .onAppear { proxy.scrollTo(bot, anchor: .center) }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .inkBotDesktopBareRow()
                }
            } header: { InkBotSectionLabel { Text("Bot") } }
            let allRow = Button { showAll(bot) } label: {
                HStack(spacing: dp(12)) {
                    Image(systemName: "folder").foregroundStyle(Color.inkBotLabel3).frame(width: InkBotFont.scaled(24))
                    Text(Self.allTitle(projects)).foregroundStyle(Color.inkBotLabel2)
                    Spacer(minLength: 8)
                    Text("\(projects.count)").foregroundStyle(Color.inkBotLabel2)
                    Image(systemName: "chevron.right").font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotLabel3)
                }
                .frame(minHeight: max(44, InkBotFont.scaled(44)))
                .contentShape(Rectangle())
            }
            .listRowInsets(Self.rowInsets)
            .accessibilityIdentifier("new-chat-project-all")
            Section {
                ForEach(shownProjects, id: \.self) { entryRow($0, last: last) }
                if listed.more, shownFolders.isEmpty { allRow }
                // With no saved project the row that makes one stands in their place.
                if !hasProjects { newProjectRow }
            } header: { InkBotSectionLabel { Text("In a project ") + Text("(optional)").inkBotWeight(.regular, font: Font.inkBotSystem(size: InkBotFont.legibleLiteral(DesktopRows.labelSize * InkBotFont.dynamicRatio(nil)))) } }
            .inkBotSheetRows()
            if !shownFolders.isEmpty {
                Section {
                    ForEach(shownFolders, id: \.self) { entryRow($0, last: last) }
                    if listed.more { allRow }
                } header: { InkBotSectionLabel { Text("In a Folder") } }
                .inkBotSheetRows()
            }
            if hasProjects {
                Section { newProjectRow }.inkBotSheetRows()
            }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, InkBotFont.scaled(44))
        .listSectionSpacing(.compact)
        .onChange(of: bot) { _, now in onBot(now) }
        // Start Chat stays at the foot of the sheet, under the thumb, however long the list is (owner 2026-11-11).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { start(bot, nil) } label: {
                Text("Start Chat")
                    .font(Font.inkBot(.body, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: InkBotFont.scaled(34))
            }
            .inkBotProminentButtonStyle()
            .buttonBorderShape(.capsule)
            .padding(.horizontal, ListGutter.side)
            .padding(.top, dp(8))
            .padding(.bottom, dp(6))
            .accessibilityLabel(String(localized: "Start Chat with \(botName)"))
            .accessibilityIdentifier("new-chat-start")
        }
    }
}

/// One project in the New Chat sheet: its icon, name, and "Last used" on the one the lit bot started in last.
private struct NewChatProjectRow: View {
    var title: String
    var look = ProjectLook()
    var last: Bool
    /// The sheet keeps a name to one line (it is as tall as its rows); All Projects, which scrolls, gives it two.
    var lines = 1
    var action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(12)) {
                ProjectLookMark(look: look, size: 17, defaultFilled: false)
                    .frame(width: InkBotFont.scaled(24))
                let stacked = typeSize.isAccessibilitySize
                let layout = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: InkBotSpace.s4))
                    : AnyLayout(HStackLayout(spacing: InkBotSpace.s8))
                layout {
                    Text(title)
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(stacked ? nil : lines)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if !stacked { Spacer(minLength: 0) }
                    if last {
                        Text("Last Used")
                            .font(Font.inkBot(.caption, weight: .semibold))
                            .foregroundStyle(Color.inkBotTintText)
                            .padding(.horizontal, dp(8)).padding(.vertical, dp(4))
                            .background(Color.inkBotTint.opacity(0.12), in: RoundedRectangle(cornerRadius: dp(8), style: .continuous))
                            .layoutPriority(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, lines > 1 || typeSize.isAccessibilitySize ? dp(6) : 0)
            .frame(minHeight: max(44, InkBotFont.scaled(44)))
            .contentShape(Rectangle())
        }
    }
}

/// All Projects: every project A to Z with a search field; a tap starts the chat there with the sheet's lit bot.
struct NewChatAllProjectsView: View {
    var projects: [SessionProjectEntry]
    var looks: [String: ProjectLook] = [:]
    var botName: String
    var last: String?
    var start: (String) -> Void
    @State private var query = ""

    private var rows: [SessionProjectEntry] {
        let sorted = projects.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? sorted : sorted.filter { $0.matches(words) }
    }

    /// [own-folder] The list holds folders Hermes found as well as saved projects.
    private var mixed: Bool { projects.contains(where: \.isFolder) }

    private func row(_ entry: SessionProjectEntry) -> some View {
        NewChatProjectRow(title: entry.displayName, look: looks[entry.key] ?? ProjectLook(), last: NewChatLast.marks(stored: last, row: entry.key), lines: 2) { start(entry.key) }
            .listRowInsets(EdgeInsets(top: 0, leading: NewChatSheetView.rowSide, bottom: 0, trailing: NewChatSheetView.rowSide))
            .accessibilityIdentifier("new-chat-all-\(entry.label)")
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: dp(8)) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.inkBotLabel2)
                    TextField(mixed ? String(localized: "Search projects and folders") : String(localized: "Search projects"), text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("new-chat-all-search")
                }
                .frame(minHeight: max(44, InkBotFont.scaled(40)))
                .listRowInsets(EdgeInsets(top: 0, leading: NewChatSheetView.rowSide, bottom: 0, trailing: NewChatSheetView.rowSide))
            }
            .inkBotSheetRows()
            // [own-folder] Saved projects, then the folders Hermes found, each A to Z under its own heading.
            let saved = rows.filter { !$0.isFolder }, folders = rows.filter(\.isFolder)
            if !saved.isEmpty || folders.isEmpty {
                Section {
                    ForEach(saved) { row($0) }
                    if rows.isEmpty { Text(mixed ? String(localized: "Nothing matches.") : String(localized: "No projects match.")).foregroundStyle(Color.inkBotLabel2) }
                } header: { if mixed, !saved.isEmpty { InkBotSectionLabel { Text("Projects") } } }
                  footer: { if folders.isEmpty { InkBotSectionFooter { Text("Starts the chat with \(botName).") } } }
                .inkBotSheetRows()
            }
            if !folders.isEmpty {
                Section {
                    ForEach(folders) { row($0) }
                } header: { InkBotSectionLabel { Text("Folders") } }
                  footer: { InkBotSectionFooter { Text("Starts the chat with \(botName).") } }
                .inkBotSheetRows()
            }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, InkBotFont.scaled(40))
        .listSectionSpacing(.compact)
    }
}

/// [Mac UI check 2026-11-13] C2: a New Chat sheet page that takes the keyboard: Return starts the chat (`onReturn`), and
/// on a pushed page Escape goes back one step (`onEscape`) instead of the app's Escape closing the whole sheet. It
/// takes the keyboard as it shows, so its keys reach it with nothing focused in the sheet.
final class NewChatKeysPage: UIHostingController<AnyView> {
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if presentedViewController == nil { becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        if onReturn != nil {
            let start = UIKeyCommand(title: String(localized: "Start Chat"), action: #selector(returnPressed), input: "\r")
            start.wantsPriorityOverSystemBehavior = true
            commands.append(start)
        }
        // [macpass] 2026-11-14: on the sheet's first page too. This page holds the keyboard, and the SwiftUI host under
        // it took Escape without doing anything, so the menu's Escape (Close) never closed the sheet.
        let back = UIKeyCommand(title: onEscape == nil ? String(localized: "Close") : String(localized: "Back"), action: #selector(inkBotEscape(_:)), input: UIKeyCommand.inputEscape)
        back.wantsPriorityOverSystemBehavior = true
        commands.append(back)
        return commands
    }

    @objc private func returnPressed() { onReturn?() }

    /// The app's Escape (`KeyCommands.escape`) stops here first while this page is in the responder chain: a pushed
    /// page goes back a step, the first page closes the sheet.
    @objc func inkBotEscape(_ sender: Any?) {
        if let onEscape { onEscape(); return }
        (navigationController ?? self).presentingViewController?.dismiss(animated: true)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(inkBotEscape(_:)) { return presentedViewController == nil }
        return super.canPerformAction(action, withSender: sender)
    }
}
