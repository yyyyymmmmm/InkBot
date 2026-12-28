import SwiftUI
import UIKit

// MENUS (parity 240 §8): the app's side of the chat's ⋯ list actions. A bot's own chat pins its bot (the Bots list's pin,
// as its row and Bot Info do) and its dot is the Bots row's (device-local); another chat writes its session row
// (`PATCH /api/sessions/<id>` {pinned|unread}) and the Sessions list follows at once.

extension AppModel: ChatMenuHosting {
    private func isBotChat(_ chat: any ChatSessionModel) -> Bool { (chat as? LiveChatSession)?.isBotChat ?? false }

    private func storedId(_ chat: any ChatSessionModel) -> String? { (chat as? ChatSessionMoreActions)?.actionsStoredId }

    /// Any chat with a bot the Bots list knows (as the header opens it in a bot's own chat).
    func botInfo(for chat: any ChatSessionModel, over screen: UIViewController) -> (name: String, open: () -> Void)? {
        guard botEditing != nil, let bot = botStore?.bot(named: chat.profile) else { return nil }
        return (bot.name, { [weak self, weak screen] in
            guard let self, let screen, screen.presentedViewController == nil else { return }
            if screen is InkAgentSpaceController { return }
            #if !targetEnvironment(macCatalyst)
            if let chat = screen as? ChatViewController, chat.inkSpaceSourceView != nil,
               chat.menus?.isTaskChat != true, let open = chat.onInkAgentSpace {
                open()
                return
            }
            #endif
            BotInfoSheet.present(bot: self.botStore?.bot(named: bot.id) ?? bot, from: screen, services: self)
        })
    }

    /// [context-window] The chat's bot's Context Window, a sheet over the chat (the model panel's Context fact).
    func contextWindow(for chat: any ChatSessionModel, over screen: UIViewController) -> (() -> Void)? {
        guard let bot = botStore?.bot(named: chat.profile), BotModelPages.available(self) else { return nil }
        return { [weak self, weak screen] in
            guard let self, let screen,
                  let sheet = BotModelPages.contextWindowSheet(self.botStore?.bot(named: bot.id) ?? bot, services: self) else { return }
            MenusSheet.top(screen)?.present(sheet, animated: true)
        }
    }

    func menuState(for chat: any ChatSessionModel) -> ChatMenuState {
        var state = ChatMenuState()
        if isBotChat(chat) {
            if let bot = botStore?.bot(named: chat.profile) {
                state.pinned = bot.pinned
                state.unread = bot.unread
            }
        } else if let id = storedId(chat), let row = sessionStore?.row(for: id) {
            state.pinned = row.pinned == true
            state.unread = row.unread == true
            state.archived = row.archived == true
        }
        if let id = storedId(chat) { state.owner = sessionStore?.row(for: id)?.userId }
        return state
    }

    func setPinned(_ pinned: Bool, chat: any ChatSessionModel) async throws {
        if isBotChat(chat) {
            guard let botStore, let bot = botStore.bot(named: chat.profile) else { throw MenusError(String(localized: "This bot isn’t in the list yet.")) }
            try await botStore.setPinned(name: bot.id, display: bot.name, pinned)
            return
        }
        guard let actions = chat as? ChatSessionMoreActions, let id = actions.actionsStoredId else { throw MenusError.loading }
        let before = sessionStore?.row(for: id)?.pinned
        sessionStore?.updateRow(id: id, profile: chat.profile) { $0.pinned = pinned }
        do {
            try await actions.setPinned(pinned)
        } catch let error as HTTPError where SessionWrite.isMaintenanceRefusal(error) {
            sessionStore?.keepPinOnDevice(pinned, id: id, profile: chat.profile)   // Hermes before 0.22.3 (SessionWrite)
        } catch {
            sessionStore?.updateRow(id: id, profile: chat.profile) { $0.pinned = before }
            throw error
        }
    }

    func setUnread(_ unread: Bool, chat: any ChatSessionModel) async throws {
        if isBotChat(chat) {
            guard let botStore, let bot = botStore.bot(named: chat.profile) else { return }
            if unread { botStore.markUnread(bot) } else { botStore.markRead(bot) }
            return
        }
        guard let actions = chat as? ChatSessionMoreActions, let id = actions.actionsStoredId else { throw MenusError.loading }
        let before = sessionStore?.row(for: id)?.unread
        let beforeReadAt = sessionStore?.row(for: id)?.lastReadAt
        // [read-sync] The row's watermark follows the write, so the list neither writes it again nor takes the
        // gateway's older one for a read made elsewhere.
        sessionStore?.updateRow(id: id, profile: chat.profile, forgetsRead: false) {      // [sessions-m9] §11.2
            $0.unread = unread
            $0.lastReadAt = unread ? 0 : max($0.recency, $0.lastReadAt ?? 0)
        }
        do {
            try await actions.setUnread(unread)
        } catch let error as HTTPError where SessionWrite.isMaintenanceRefusal(error) {
            sessionStore?.keepUnreadOnDevice(unread, id: id, profile: chat.profile)   // Hermes before 0.22.3 (SessionWrite)
        } catch {
            sessionStore?.updateRow(id: id, profile: chat.profile, forgetsRead: false) {      // [sessions-m9] §11.2
                $0.unread = before
                $0.lastReadAt = beforeReadAt
            }
            throw error
        }
    }

    func chatArchived(_ chat: any ChatSessionModel) {
        if let id = storedId(chat) { sessionStore?.forget(id: id, profile: chat.profile) }
        refreshSessions()
    }

    func chatUnarchived(_ chat: any ChatSessionModel) {
        refreshSessions()
    }

    func chatDeleteStarted(_ chat: any ChatSessionModel) {
        if let id = storedId(chat) { sessionStore?.hideForDelete(id: id, profile: chat.profile) }
    }

    func chatDeleteUndone(_ chat: any ChatSessionModel) {
        if let id = storedId(chat) { sessionStore?.keepAfterDelete(id: id, profile: chat.profile) }
    }

    func chatDeleted(_ chat: any ChatSessionModel) {
        if let id = storedId(chat) {
            sessionStore?.forget(id: id, profile: chat.profile, deleting: true)
            sessionStore?.keepAfterDelete(id: id, profile: chat.profile)   // [undo-delete] its rows are gone: no longer hidden
        }
        refreshSessions()
    }

    func openBranch(_ result: ChatBranchResult, of chat: any ChatSessionModel, replacing screen: UIViewController) {
        let parent = chat.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = SessionSummary(id: result.storedId, profile: chat.profile, title: parent.isEmpty ? String(localized: "Branch") : String(localized: "Branch of \(parent)"),
                                     preview: nil, lastActive: Date(), source: nil, unread: false, isRunning: false)
        // The chat opens as any listed chat does (its resume binds the runtime the branch already started).
        let model = self.chat(for: summary)
        let next = makeChatScreen(model)
        next.hidesBottomBarWhenPushed = true
        next.navigationItem.largeTitleDisplayMode = .never
        guard let navigation = screen.navigationController else { return }
        var stack = navigation.viewControllers
        if let index = stack.firstIndex(where: { $0 === screen }) { stack.remove(at: index) }
        stack.append(next)
        navigation.setViewControllers(stack, animated: true)
        Self.markPane(navigation)
        (next as? ChatViewController)?.showNotice(String(localized: "Branched into a new chat."))
        refreshSessions()
    }

    /// [macpass-chat r4] A chat put in place of another in the right pane (Branch, /new) is set on the pane's own stack,
    /// which the split never hears: the Sessions list, the sidebar and the inspector kept following the old chat. They
    /// follow the new one once it is in place (the old one stays first on the stack until the change has played).
    static func markPane(_ navigation: UINavigationController) {
        var holder = navigation.parent
        while let next = holder, !(next is RootSplitController) { holder = next.parent }
        guard let split = holder as? RootSplitController else { return }
        guard let moving = navigation.transitionCoordinator else { split.tabs.paneSelectionChanged(); return }
        moving.animate(alongsideTransition: nil) { [weak split] _ in split?.tabs.paneSelectionChanged() }
    }

    /// `/new` (docs/spec/3x-composer.md §8.2): the chat Bots › New Chat starts (`newChat(for:)`, made on the gateway as
    /// it opens), put where this one was, as /resume and Branch put theirs (Back returns to the list it came from).
    func openNewChat(like chat: any ChatSessionModel, draft: String, replacing screen: UIViewController) -> Bool {
        let keepBot = !DeviceWord.isMac && SessionStripPref.isOn && (chat as? LiveChatSession)?.isBotChat == true
        return openNewChat(like: chat, draft: draft, replacing: screen, keepBot: keepBot)
    }

    func openNewChat(like chat: any ChatSessionModel, draft: String, replacing screen: UIViewController,
                     keepBot: Bool, projectKey: String? = nil, animated: Bool = true) -> Bool {
        let profile = !DeviceWord.isMac && chat.profile.isEmpty ? "default" : chat.profile
        guard let bot = botStore?.bot(named: profile) ?? bots.first(where: { $0.id == profile }),
              let navigation = screen.navigationController else {
            AppLog.note("chat", "/new: no bot or no stack for \(AppLog.tag(chat.profile)); nothing opened")
            return false
        }
        var stack = navigation.viewControllers
        // [bot-chat-sessions] A second click while the first one's chat is still coming in (a double-click on the
        // strip's +): the screen it would replace has already left the stack, so a second new chat was made and pushed
        // over the first, with a Back between them.
        // A kept bot is still in the stack after the first tap; don't push a duplicate over its new chat.
        guard let index = stack.firstIndex(where: { $0 === screen }), !keepBot || navigation.topViewController === screen else { return false }
        let model: any ChatSessionModel
        if let projectKey {
            // The drawer already chose a bot. Use the existing project folder and its chat
            // settings without changing which bot is the project's default.
            guard let store = sessionStore, newChatEnabled(for: chat) == true,
                  let folder = BotChatProject.startFolder(projectKey, profile: profile, store: store) else { return false }
            model = newChat(for: bot, folder: folder, start: store.projectNewChat(projectKey).createParams)
        } else {
            model = newChat(for: bot)
        }
        Haptics.play(.soft)
        let next = makeChatScreen(model)
        SessionStrip.configurePhoneEntry(next, agent: true, services: self)
        next.hidesBottomBarWhenPushed = true
        next.navigationItem.largeTitleDisplayMode = .never
        SessionStrip.carryBack(from: screen, to: next, app: self)   // [bot-chat-back] New Chat from a bot's own chat
        // The mobile live-tab doorway retains the canonical bot screen and its draft for Back.
        if !keepBot { stack.remove(at: index) }
        stack.append(next)
        let draftCount = Self.placeNewChat(next, on: navigation, stack: stack, draft: draft, animated: animated)
        AppLog.trace("chat", "/new: a new chat with \(AppLog.tag(bot.id)) opened in place\(draftCount == 0 ? "" : ", \(draftCount) chars in its field")")
        return true
    }

    /// Marks a newly opened chat to focus its field (and carries any draft) before placing it on `navigation`, so
    /// synchronous appearance (animations disabled, two-pane swaps, tests) still sees `focusesOnAppear`.
    @discardableResult
    static func placeNewChat(_ next: UIViewController, on navigation: UINavigationController,
                             stack: [UIViewController], draft: String, animated: Bool = true) -> Int {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let chatScreen = next as? ChatViewController {
            // Fresh chats take the keys as they appear; set before setViewControllers can fire viewIsAppearing.
            chatScreen.focusesOnAppear = true
            if !words.isEmpty {
                chatScreen.loadViewIfNeeded()
                chatScreen.composer.text = words
            }
        }
        navigation.setViewControllers(stack, animated: animated && !InkBotMotion.reduced)
        Self.markPane(navigation)
        return words.count
    }
}

/// A missing chat model must never fall through to editing the profile default.
@MainActor enum InkSpaceModel {
    static func name(app: AppModel, bot: Bot, chat: ChatViewController?) -> String? {
        guard let account = app.account, app.botStore?.bot(named: bot.id) != nil else { return nil }
        if let chat {
            guard let live = chat.session as? LiveChatSession, live.account.id == account.id,
                  (live.profile.isEmpty ? "default" : live.profile) == bot.id,
                  let menus = chat.menus, menus.session === live,
                  let current = menus.context?.current() else { return nil }
            return current.name.isEmpty ? String(localized: "Choose Model") : current.name
        }
        guard let editing = app.botEditing, app.settingsAPI != nil else { return nil }
        return editing.modelInfo(bot).model ?? String(localized: "Choose Model")
    }

    static func present(app: AppModel, bot: Bot, chat: ChatViewController?, from presenter: UIViewController,
                        onChange: @escaping () -> Void) {
        guard presenter.presentedViewController == nil, let account = app.account,
              name(app: app, bot: bot, chat: chat) != nil else { return }
        if let chat {
            chat.menus?.presentModelPanel(from: presenter) { [weak app, weak chat, weak presenter] in
                guard let app, app.account?.id == account.id, let chat, presenter?.viewIfLoaded?.window != nil,
                      name(app: app, bot: bot, chat: chat) != nil else { return }
                onChange()
            }
            return
        }
        guard let store = SettingsBotScope(base: app, profile: bot.id).configStore else { return }
        let model = SpaceModelDefaults(app: app, bot: bot, store: store)
        model.editor.onSaved = { [weak model] in
            guard let model, model.current else { return }
            let saved = model.app.botEditing?.defaultModel(bot)
            model.catalog.mainModel = saved?.model ?? ""
            model.catalog.mainProvider = saved?.provider ?? ""
            onChange()
        }
        let page = SettingsPageController(title: String(localized: "Default Model"), SpaceModelPanel(model: model))
        let navigation = UINavigationController(rootViewController: page)
        model.navigation = navigation
        page.navigationItem.leftBarButtonItem = .inkBotClose(.close, action: UIAction { [weak navigation] _ in
            navigation?.dismiss(animated: !InkBotMotion.reduced)
        })
        page.navigationItem.backButtonDisplayMode = .minimal
        SheetStyle.apply(navigation, from: presenter, detents: [.medium(), .large()])
        #if targetEnvironment(macCatalyst)
        SheetStyle.macPage(navigation, width: 720, from: presenter)
        if let window = presenter.viewIfLoaded?.window {
            navigation.preferredContentSize = CGSize(width: min(550, max(320, window.bounds.width - 64)),
                                                     height: min(630, SheetStyle.macTallHeight(window)))
        }
        #else
        if let sheet = navigation.sheetPresentationController {
            sheet.selectedDetentIdentifier = .medium
            sheet.inkBotPreferLargeAtAccessibilitySizes()
            sheet.inkBotGlassPage()
        }
        #endif
        presenter.present(navigation, animated: !InkBotMotion.reduced)
    }
}

/// The catalog, capability read and sparse config writes all belong to the agent that opened this sheet.
@MainActor private final class SpaceModelDefaults {
    let app: AppModel
    let bot: Bot
    let store: GatewayConfigStore
    let catalog: ModelCatalogModel
    let editor: BotDefaultModel
    weak var navigation: UINavigationController?

    init(app: AppModel, bot: Bot, store: GatewayConfigStore) {
        self.app = app
        self.bot = bot
        self.store = store
        self.catalog = ModelCatalogModel(api: store.api)
        self.editor = BotDefaultModel(services: app)
        let selection = app.botEditing?.defaultModel(bot)
        catalog.mainModel = selection?.model ?? ""
        catalog.mainProvider = selection?.provider ?? ""
    }

    var current: Bool { app.client === store.api.client && app.botStore?.bot(named: bot.id) != nil }
    var writable: Bool { current && !store.readOnly && app.botEditing?.isReadOnly == false && editor.switching == nil }

    func choose() {
        guard writable, let navigation, navigation.viewControllers.count == 1 else { return }
        Haptics.play(.selection)
        store.flush()
        let title = String(localized: "Default Model")
        let chooser = ModelChooserView(catalog: catalog, title: title, currentProvider: catalog.mainProvider,
                                       currentModel: catalog.mainModel,
                                       note: SettingsWords.botModelScope(bot: bot.name, isDefault: BotModelPages.isDefault(bot.id))) {
            [weak self] provider, model in
            guard let self, writable, let navigation = self.navigation else { return }
            navigation.popViewController(animated: !InkBotMotion.reduced)
            guard model != catalog.mainModel || provider != catalog.mainProvider else { return }
            editor.save(bot, provider: provider, model: model, baseURL: catalog.provider(provider)?.apiURL,
                        confirm: false, from: navigation)
        }
        if let sheet = navigation.sheetPresentationController {
            sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
        }
        navigation.pushViewController(SettingsPageController(title: title, chooser), animated: !InkBotMotion.reduced)
    }
}

/// Only settings actually persisted on a profile. Approval and one-chat overrides stay on the conversation panel.
private struct SpaceModelPanel: View {
    let model: SpaceModelDefaults
    private var store: GatewayConfigStore { model.store }
    private var catalog: ModelCatalogModel { model.catalog }

    var body: some View {
        InkBotSettingsList {
            if let failure = store.failure {
                SaveFailureSection(text: failure.text, detail: failure.detail, retry: { store.retry() },
                                   dismiss: { store.dismissFailure() })
            }
            if case .failed(let message) = store.phase {
                LoadFailureSection(title: String(localized: "Default Model"), text: message) {
                    Task { await store.load(force: true) }
                }
            } else if let message = catalog.loadError {
                LoadFailureSection(title: String(localized: "Couldn’t Load Models"), text: message) {
                    Task { await catalog.load() }
                }
            } else if store.config == nil || !catalog.loaded {
                LoadingSection(text: String(localized: "Loading…"))
            } else if !catalog.mainModel.isEmpty {
                controls
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button(action: model.choose) {
                    VStack(spacing: 1) {
                        HStack(spacing: 4) {
                            Text(catalog.mainModel.isEmpty ? String(localized: "Choose Model")
                                 : catalog.modelName(catalog.mainProvider, catalog.mainModel))
                                .font(.inkBot(.headline)).truncationMode(.middle)
                            if model.writable { Image(systemName: "chevron.forward").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2) }
                        }
                        Text(model.editor.switching == nil ? String(localized: "Default Model") : String(localized: "Switching…"))
                            .font(.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                    }.lineLimit(1).foregroundStyle(Color.inkBotLabel)
                }
                .disabled(!model.writable)
                .accessibilityIdentifier("inkbot.space.default.choose")
            }
            ToolbarItem(placement: .topBarTrailing) {
                HeadImage(raw: model.bot.head, profile: model.bot.id, accountId: model.app.account?.id, size: 38)
                    .accessibilityHidden(true)
            }.sharedBackgroundVisibility(.hidden)
        }
        .task {
            async let config: Void = store.load()
            if !catalog.loaded { await catalog.load() }
            await config
        }
        .onDisappear { store.flush() }
    }

    @ViewBuilder private var controls: some View {
        let caps = catalog.capabilities(provider: catalog.mainProvider, model: catalog.mainModel)
        let fast = ConfigCopy.isFastTier(store.value("agent.service_tier"))
        let effort = ConfigCopy.reasoningEffort(store.value("agent.reasoning_effort"))
        let stops = Self.stops(caps)
        if !stops.isEmpty {
            Section {
                if stops.contains(effort) {
                    SpaceEffortBar(stops: stops, effort: effort, enabled: model.writable) { value in
                        guard model.writable else { return }
                        store.set("agent.reasoning_effort", .string(value))
                    }
                } else {
                    LabeledContent("Reasoning Effort", value: ModelNames.effortLabel(effort))
                }
            }
        }
        Section {
            if !catalog.mainProvider.isEmpty {
                LabeledContent("Provider", value: catalog.providerName(catalog.mainProvider))
            }
            if let window = caps?.contextWindow, window > 0 {
                LabeledContent("Context window", value: ContextWindow.label(window))
            }
            if caps?.fast == true || fast {
                Toggle("Fast Mode", isOn: Binding(get: { fast }, set: { enabled in
                    guard model.writable else { return }
                    Haptics.play(.selection)
                    store.set("agent.service_tier", .string(enabled ? "fast" : "normal"))
                })).disabled(!model.writable)
            }
        } footer: {
            Text(SettingsWords.botModelScope(bot: model.bot.name, isDefault: BotModelPages.isDefault(model.bot.id)))
        }
    }

    static func stops(_ capabilities: ModelCapabilities?) -> [String] {
        guard capabilities?.reasoning != false else { return [] }
        let available = capabilities?.supportedReasoningEfforts ?? ModelNames.reasoningEfforts
        let off = capabilities?.canDisableReasoning != false
        return ModelNames.reasoningEffortValues.filter { $0 == "none" ? off : available.contains($0) }
    }
}

/// Bridge the exact same detents and haptics as the chat panel, committing only when the drag ends.
private struct SpaceEffortBar: UIViewRepresentable {
    let stops: [String]
    let effort: String
    let enabled: Bool
    let commit: (String) -> Void

    final class Coordinator: NSObject {
        var commit: ((String) -> Void)?
        @MainActor @objc func changed(_ bar: ThinkingBar) {
            if let level = bar.level { commit?(level) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ThinkingBar {
        let bar = ThinkingBar()
        bar.stops = stops
        bar.setStop(stops.firstIndex(of: effort) ?? 0, animated: false)
        bar.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .primaryActionTriggered)
        return bar
    }

    func updateUIView(_ bar: ThinkingBar, context: Context) {
        context.coordinator.commit = commit
        let index = stops.firstIndex(of: effort) ?? 0
        if bar.stops != stops {
            bar.stops = stops
            bar.setStop(index, animated: false)
        } else {
            bar.reconcileStop(index)
        }
        bar.isEnabled = enabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ThinkingBar, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.preferredHeight(width: width))
    }
}
