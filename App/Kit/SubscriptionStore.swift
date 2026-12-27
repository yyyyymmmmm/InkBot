import Observation
import UIKit

/// Only the catalog is shared. The model and selected credential always belong to one runtime.
@MainActor @Observable
final class SubscriptionStore {
    private(set) weak var services: (any AppServices)?
    private(set) weak var chat: LiveChatSession?
    private(set) weak var menus: ChatMenus?
    let isChat: Bool
    private let accountID: String
    private let profile: String
    private(set) var accounts: [SubscriptionAccount] = []
    private(set) var refreshing = false
    private(set) var switching = false
    private(set) var stale = false
    private(set) var updatedAt: Date?
    private(set) var errorText: String?
    private(set) var requestConfirmation: String?
    private(set) var busy = false
    private var routes: [String: SubscriptionRoute] = [:]
    private var options: ModelOptions?
    private var runtime: String?
    private var provider = ""
    private var confirmation: (SubscriptionAccount, String)?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var stateTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var lastReadFailed = false

    var current: SubscriptionAccount? { accounts.first { $0.isCurrent && $0.tightest != nil } }
    private var bot: Bot? {
        services?.bots.first { SidebarUsage.normalizeProfile($0.id) == SidebarUsage.normalizeProfile(profile) }
    }
    private var editor: (any BotEditing)? { (services as? any SettingsServices)?.botEditing }
    var gateway: (any GatewayClient)? {
        guard services?.account?.id == accountID,
              !isChat || chat?.account.id == accountID else { return nil }
        let client = chat?.client ?? (services as? any GatewaySettingsServices)?.settingsAPI?.client
        return client?.account.id == accountID ? client : nil
    }
    private var online: Bool {
        guard gateway != nil else { return false }
        return (chat?.connection ?? services?.connection) == .ready
    }
    private var key: ModelCatalogCache.Key {
        .init(account: accountID, profile: profile, scope: "global")
    }

    init(services: any AppServices, profile: String?) {
        self.services = services
        self.profile = profile ?? ""
        accountID = services.account?.id ?? ""
        isChat = false
        seed()
    }

    init(services: any AppServices, chat: LiveChatSession, menus: ChatMenus) {
        self.services = services
        self.chat = chat
        self.menus = menus
        self.profile = chat.profile
        accountID = chat.account.id
        isChat = true
        seed()
    }

    private func seed() {
        guard gateway != nil else { accounts = []; return }
        if let snapshot = ModelCatalogCache.shared.quotaSnapshot(account: accountID, profile: profile) {
            options = snapshot.options
            updatedAt = snapshot.at
        }
        project()
    }

    private func resolvedProvider() -> String {
        if isChat {
            let live = menus?.context?.current().provider ?? ""
            if !live.isEmpty { return live }
            // A different chat's catalog is a source of windows, never this chat's identity.
            return chat?.modelState.provider ?? ""
        }
        return bot.flatMap { editor?.defaultModel($0).provider }
            ?? ModelCatalogCache.shared.cached(key)?.provider ?? ""
    }

    private func project() {
        let next = resolvedProvider()
        let canonical = options?.row(matching: next)?.slug ?? next
        if runtime != chat?.runtimeSessionId || canonical != provider {
            runtime = chat?.runtimeSessionId
            provider = canonical
            routes.removeAll()
        }
        busy = chat?.isRunning == true
        let age = -(updatedAt?.timeIntervalSinceNow ?? 0)
        stale = !online || lastReadFailed || age >= 900
        guard let options, age < 21600, gateway != nil else { accounts = []; return }
        let selected = routes.compactMapValues(\.selected)
        let nextAccounts = SubscriptionAccount.build(options, provider: provider.isEmpty ? "___unresolved___" : provider, selected: selected)
        if nextAccounts != accounts { accounts = nextAccounts }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        resetTask?.cancel()
        guard visible, let updatedAt else { return }
        let now = Date()
        let dates = accounts.flatMap(\.gauges).compactMap(\.resetsAt) + [updatedAt.addingTimeInterval(900), updatedAt.addingTimeInterval(21600)]
        guard let next = dates.filter({ $0 > now }).min() else { return }
        resetTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(next.timeIntervalSince(now) + 0.1)) } catch { return }
            self?.project()
            self?.schedule(delay: 0, age: 0)
        }
    }

    func start() {
        guard !visible else { return }
        guard let client = gateway else { accounts = []; return }
        visible = true
        seed()
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: ModelCatalogCache.didStore, object: nil, queue: .main) { [weak self] note in
            let id = note.userInfo?["account"] as? String
            let name = note.userInfo?["profile"] as? String
            MainActor.assumeIsolated {
                guard let self, id == self.accountID, SidebarUsage.normalizeProfile(name) == SidebarUsage.normalizeProfile(self.profile) else { return }
                self.lastReadFailed = false
                self.seed()
                if !self.refreshing { self.requestRoutes() }
            }
        })
        tokens.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.chatChanged(); self?.schedule(delay: 1, age: 120) }
        })
        stateTask = Task { [weak self] in
            for await state in client.connectionStates() {
                guard let self, !Task.isCancelled else { return }
                if state == .ready {
                    self.chatChanged()
                    self.refreshCachedGrok()
                    self.schedule(delay: self.isChat ? 1 : 0.15, age: 120)
                } else {
                    stale = true
                    routes = [:]
                    if case .signedOut = state { accounts = []; options = nil }
                }
            }
        }
        refreshCachedGrok()
        schedule(delay: isChat ? 1 : 0.15, age: 120)
        requestRoutes()
    }

    func stop() {
        visible = false
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
        refreshTask?.cancel()
        routeTask?.cancel()
        resetTask?.cancel()
        stateTask?.cancel()
        generation += 1
        refreshing = false
    }

    isolated deinit { stop() }

    func chatChanged() {
        guard visible, !switching else { return }
        let finished = busy && chat?.isRunning == false
        let last = runtime, oldProvider = provider, wasStale = stale
        project()
        if finished || last != runtime || oldProvider != provider || (wasStale && !stale) {
            if finished { refreshCachedGrok() }
            requestRoutes()
            schedule(delay: finished ? 3 : 1, age: finished ? 60 : 120)
        }
    }

    private func schedule(delay: TimeInterval, age: TimeInterval) {
        guard visible else { return }
        refreshTask?.cancel()
        refreshTask = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.visible, self.online, UIApplication.shared.applicationState == .active,
                  self.chat?.isRunning != true, -(self.updatedAt?.timeIntervalSinceNow ?? -.infinity) >= age else { return }
            await self.read()
        }
    }

    private func refreshCachedGrok() {
        guard online, !busy, let client = gateway else { return }
        ModelCatalogCache.shared.requestGrokQuota(client: client, profile: profile)
    }

    func opened() async {
        project()
        errorText = nil
        if updatedAt == nil || stale || -(updatedAt?.timeIntervalSinceNow ?? 0) >= 60 { await read() }
        else { refreshCachedGrok(); requestRoutes() }
    }

    func refresh() async { await read(manual: true) }

    private struct ReadKey: Hashable {
        let client: ObjectIdentifier
        let profile: String
    }
    private static var reads: [ReadKey: Task<ModelOptions, Error>] = [:]

    /// Shared read for the two surfaces. Hermes fills its allowance cache in the background.
    static func catalog(client: any GatewayClient, profile: String, manual: Bool = false) async throws -> ModelOptions {
        let key = ReadKey(client: ObjectIdentifier(client), profile: SidebarUsage.normalizeProfile(profile))
        if let pending = reads[key] { return try await pending.value }
        let pending = Task(priority: .utility) {
            try await GatewaySettingsAPI(client: client, profile: profile.isEmpty ? nil : profile).modelCatalog(refreshQuota: manual)
        }
        reads[key] = pending
        defer { reads[key] = nil }
        return try await pending.value
    }

    private func read(manual: Bool = false) async {
        guard !refreshing, !switching else { return }
        guard online, let client = gateway else { stale = true; return }
        generation += 1
        let ticket = generation
        refreshing = true
        errorText = nil
        defer { if generation == ticket { refreshing = false } }
        do {
            _ = try await Self.catalog(client: client, profile: profile, manual: manual)
            guard generation == ticket, gateway === client else { return }
            lastReadFailed = false
            seed()
            requestRoutes()
            let warming = accounts.contains { $0.gauges.isEmpty && ["openai-codex","claude-code","anthropic"].contains($0.provider) }
            if warming { scheduleFollowUp(client, ticket: ticket) }
        } catch {
            guard generation == ticket else { return }
            lastReadFailed = true
            stale = true
            if accounts.isEmpty { errorText = String(localized: "Couldn’t load quota.") }
        }
    }

    private func scheduleFollowUp(_ client: any GatewayClient, ticket: Int) {
        refreshTask = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, visible, generation == ticket, online, !switching, !busy, gateway === client,
                  (try? await Self.catalog(client: client, profile: profile)) != nil,
                  generation == ticket, gateway === client else { return }
            seed()
        }
    }

    private func isPool(_ slug: String) -> Bool {
        (options?.row(matching: slug)?.usage?.accounts?.count ?? 0) > 1
    }

    private func requestRoutes() {
        routeTask?.cancel()
        guard isChat, let runtime, let client = gateway, online, !switching, !busy else { return }
        let pools = accounts.map(\.provider).filter(isPool)
        guard !pools.isEmpty else { return }
        let scope = profile, currentProvider = provider
        routeTask = Task(priority: .utility) { [weak self] in
            var next = [String: SubscriptionRoute]()
            for slug in pools where next[slug] == nil {
                guard !Task.isCancelled else { return }
                next[slug] = try? await client.subscriptionRoute(session: runtime, profile: scope, provider: slug)
            }
            guard let self, !Task.isCancelled, self.gateway === client, self.runtime == runtime,
                  self.provider == currentProvider, !self.switching else { return }
            routes = next
            project()
        }
    }

    func models(for account: SubscriptionAccount) -> [String] {
        guard provider != account.provider, let row = options?.row(matching: account.provider) else { return [] }
        var seen = Set<String>()
        return row.models.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func restriction(_ account: SubscriptionAccount) -> String? {
        guard !stale, online else { return String(localized: "Refresh when connected to switch.") }
        guard !account.isCurrent, account.canSelect, accounts.contains(account) else {
            return String(localized: "This subscription is unavailable.")
        }
        if (services as? any GatewaySettingsServices)?.isReadOnlyGateway == true {
            return String(localized: "Read Only")
        }
        let pool = isPool(account.provider)
        if isChat {
            guard let chat, let runtime, chat.runtimeSessionId == runtime,
                  !busy, !chat.isRunning, !ModelSwitcher.isPending(runtime), menus?.switcher != nil else {
                return String(localized: "Switch once this reply finishes.")
            }
            if pool {
                guard let id = account.accountID, let route = routes[account.provider], route.accepted else {
                    return String(localized: "Account switching unavailable on this gateway.")
                }
                guard route.choices.contains(id) else { return String(localized: "This subscription is unavailable.") }
            }
        } else {
            guard !pool else { return String(localized: "Choose an account in the chat.") }
            guard let services, editor != nil, bot != nil, InkBotHeader.currentBot(in: services)?.id == bot?.id else {
                return String(localized: "Reopen the sidebar to switch.")
            }
        }
        if provider != account.provider && models(for: account).isEmpty {
            return String(localized: "No models available")
        }
        if provider == account.provider && !pool { return String(localized: "This subscription is unavailable.") }
        return nil
    }

    func canSwitch(_ account: SubscriptionAccount) -> Bool {
        !switching && restriction(account) == nil
    }

    func switchHint(_ account: SubscriptionAccount) -> String? {
        if account.isCurrent { return nil }
        if let why = restriction(account) { return why }
        return isChat ? String(localized: "Applies to the next message in this chat.")
                      : String(localized: "Only new chats will use this model.")
    }

    func cancelConfirmation() {
        confirmation = nil
        requestConfirmation = nil
    }

    func confirmSelection() async -> Bool {
        guard let (account, model) = confirmation else { return false }
        cancelConfirmation()
        return await apply(account, model: model, confirmed: true)
    }

    func select(_ account: SubscriptionAccount, model: String? = nil) async -> Bool {
        await apply(account, model: model, confirmed: false)
    }

    /// A failed selection may have changed the route on the server. A fresh
    /// read must still identify our write and allow the previous route.
    static func rollbackRoute(prior: SubscriptionRoute?, selected: String, latest: SubscriptionRoute) -> String? {
        guard let prior, prior.accepted, let original = prior.selected, original != selected,
              latest.accepted, latest.selected == selected, latest.choices.contains(original) else { return nil }
        return original
    }

    private func apply(_ account: SubscriptionAccount, model: String?, confirmed: Bool) async -> Bool {
        guard !switching, !refreshing else { return false }
        project()
        guard canSwitch(account), let client = gateway else { return false }
        let target = account.provider
        let crossing = provider != target
        if crossing && !models(for: account).contains(model ?? "") { return false }
        switching = true
        errorText = nil
        routeTask?.cancel()
        defer {
            switching = false
            project()
            requestRoutes()
        }
        do {
            if isChat {
                guard let chat, let runtime, let switcher = menus?.switcher else { return false }
                guard switcher.context.chat === chat else { return false }
                let previous = switcher.context.current()
                let pooled = isPool(target)
                var priorRoute: SubscriptionRoute?
                if pooled, let id = account.accountID {
                    let check = try await client.subscriptionRoute(session: runtime, profile: profile, provider: target)
                    guard check.choices.contains(id), gateway === client, chat.runtimeSessionId == runtime,
                          !chat.isRunning, accounts.contains(account), switcher.context.current().key == previous.key,
                          !ModelSwitcher.isPending(runtime) else { throw SettingsSaveError.refused }
                    priorRoute = check
                }
                let changeModel = crossing || (model != nil && model != previous.id)
                if changeModel {
                    guard let model, options?.row(matching: target)?.models.contains(model) == true,
                          let picked = options?.describe(id: model, provider: target),
                          await switcher.switchModel(picked, restorePreset: false) else { return false }
                    guard gateway === client, chat.runtimeSessionId == runtime, !chat.isRunning,
                          chat.modelState.provider == target, chat.modelState.model == model else { throw SettingsSaveError.refused }
                    project()
                }
                if pooled, let id = account.accountID {
                    func stillOwnsSelection() -> Bool {
                        gateway === client && chat.runtimeSessionId == runtime && !chat.isRunning
                            && menus?.switcher === switcher && !ModelSwitcher.isPending(runtime)
                            && switcher.context.current().id == (model ?? previous.id)
                            && switcher.context.canonicalProvider(resolvedProvider()) == target
                    }
                    do {
                        guard stillOwnsSelection() else { throw SettingsSaveError.refused }
                        let written = try await client.subscriptionRoute(session: runtime, profile: profile, provider: target, selecting: id)
                        guard written.selected == id, stillOwnsSelection() else { throw SettingsSaveError.refused }
                        let readback = try await client.subscriptionRoute(session: runtime, profile: profile, provider: target)
                        guard readback.selected == id, stillOwnsSelection() else { throw SettingsSaveError.refused }
                        routes[target] = readback
                    } catch {
                        // A timed-out write may have reached Hermes. Undo only a route
                        // still pointing at our selection, never a later choice on another device.
                        if stillOwnsSelection(), priorRoute?.selected != nil,
                           let latest = try? await client.subscriptionRoute(session: runtime, profile: profile, provider: target),
                           let prior = Self.rollbackRoute(prior: priorRoute, selected: id, latest: latest), stillOwnsSelection() {
                            _ = try? await client.subscriptionRoute(session: runtime, profile: profile, provider: target, selecting: prior)
                        }
                        routes[target] = nil
                        if changeModel, stillOwnsSelection(), !previous.id.isEmpty, !previous.provider.isEmpty {
                            _ = await switcher.switchModel(previous, restorePreset: false)
                        }
                        throw error
                    }
                }
            } else {
                guard let bot, let editor, let model else { return false }
                try await editor.setDefaultModel(bot, provider: target, model: model, baseURL: nil, confirm: confirmed)
                guard gateway === client else { return false }
                let applied = editor.defaultModel(bot)
                guard applied.model == model, applied.provider.map({ options?.row(matching: $0)?.slug ?? $0 }) == target
                else { throw SettingsSaveError.refused }
            }
            project()
            guard accounts.contains(where: { $0.id == account.id && $0.isCurrent }) else { throw SettingsSaveError.refused }
            return true
        } catch ModelSetError.confirm(let message) where !confirmed {
            if let model {
                confirmation = (account, model)
                requestConfirmation = message
            }
        } catch {
            errorText = String(localized: "Couldn’t verify the switch. Check the current account.")
        }
        return false
    }
}
