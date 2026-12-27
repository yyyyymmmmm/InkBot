// Settings shows the same directory as the Mac sidebar, using native grouped rows.
// A row, a Settings search result and a More search result all open the same destination.

import GameController
import Observation
import SwiftUI
import UIKit
import UserNotifications

@MainActor private final class WeakSettingsRoot {
    weak var controller: SettingsRootController?
    init(_ controller: SettingsRootController) { self.controller = controller }
}

private extension UISearchTextField {
    @objc func inkBotSettingsResultKey(_ key: UIKeyCommand) {
        let owner = objc_getAssociatedObject(self, &SettingsRootController.keyboardOwnerKey) as? WeakSettingsRoot
        owner?.controller?.performSearchKey(key.input)
    }
}

@MainActor @Observable
final class SettingsRootModel {
    /// [mac] Stress test 2026-10-28 #66: Settings is in the right pane beside the More list, whose first row is the
    /// same gateway card: Settings leaves its own out.
    var moreBeside = false
    /// [mac-layout] Settings in its own window: the list's soft top edge shows only once rows scroll under the bar.
    var ownWindow = false
    /// [mac-ui-issues] Owner 2026-11-09 ("The settings page looks exactly like it does on the iPhone … It looks like we
    /// didn't even try"): on the Mac, Settings in the main window is a Mac settings page: its categories in a column at
    /// the left (General, Appearance, Chat…), the picked one's controls beside it, and the whole room right of the
    /// sidebar its own (the More list folds away: its setup pages are rows of Bots & Tools here). Off in a sheet, in a
    /// narrow window and on the iPhone and iPad, where it stays the one list.
    var twoColumn = false
    /// [Mac AAA 2026-11-16] Two columns: the right side's page stack, hosted beside the column (`SettingsPaneHost`).
    var pane: UINavigationController?
    /// ⌘F in the Settings window: raised to put the caret in the column's Search Settings field.
    var focusSearch = 0
    /// The category on show in two columns; nil shows every section (a search result's row being scrolled to).
    var category: SettingsCategory? = {
        #if DEBUG
        // `-InkBotDebugSettingsCategory <appearance|chat|…>`: the category on show when Settings opens (pictures).
        if let asked = UserDefaults.standard.string(forKey: "InkBotDebugSettingsCategory").flatMap(SettingsCategory.init(rawValue:)) { return asked }
        #endif
        // [macpass-settings2] The Mac's Settings window opens on the category it was closed on (it always came back
        // on General), as the Mac's own System Settings does.
        if DeviceWord.isMac, let last = UserDefaults.standard.string(forKey: SettingsRootModel.lastCategoryKey)
            .flatMap(SettingsCategory.init(rawValue:)) { return last }
        return .general
    }() {
        didSet {
            guard DeviceWord.isMac, twoColumn, let category else { return }
            UserDefaults.standard.set(category.rawValue, forKey: Self.lastCategoryKey)
        }
    }
    static let lastCategoryKey = "hqn.settings.lastCategory"
    func shows(_ wanted: SettingsCategory) -> Bool { !twoColumn || category == nil || category == wanted }
    /// [mac-ui-issues] Two columns: the column picked a category or typed in its search field. The controller brings the
    /// right side back to the category's own page (a pushed page leaves) and names it.
    @ObservationIgnored var columnChanged: (() -> Void)?
    /// [macpass-settings r2] Two columns: the gateway card's page is the right side's own page (no "‹ Appearance" Back
    /// to the category shown before), and the column marks the card instead of that category.
    var gatewayMarked = false
    @ObservationIgnored var openGateway: (() -> Void)?
    var gatewayName = ""
    var host = ""
    var connection: ConnectionState = .connecting
    var rosterCount = 0
    var version: String?
    var completionSound = CompletionCue.isOn
    /// The search field's text (the list shows results while it isn't empty).
    var query = "" {
        didSet {
            if oldValue != query { markedSearchID = nil }
        }
    }
    let usesNativePhoneSearch = UIDevice.current.userInterfaceIdiom == .phone
    var phoneSearching = false
    var hasSearchQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private(set) var recentSearchIDs: [String] = []
    private var recentKey: String { "settings.recent.v1." + (services.account?.id ?? "local") }
    private var recentAccountKey: String?

    func beginPhoneSearch() {
        recentAccountKey = recentKey
        recentSearchIDs = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        phoneSearching = true
    }

    /// Resolve recent destinations in this gateway's current index. Never replay actions or aliases of the same page.
    static func recentDestinations(in entries: [SettingsSearchEntry], ids: [String]) -> [SettingsSearchEntry] {
        var seen = Set<SettingsSearchEntry.Target>()
        var recent: [SettingsSearchEntry] = []
        for savedID in ids {
            // Both old work-display links now land on the same switch. Deduplicate after resolving the IDs.
            let id = (savedID == "app:tool-calls" || savedID == "app:tool-call-style") ? "app:work-summary" : savedID
            guard let entry = entries.first(where: { $0.id == id }) else { continue }
            if case .action = entry.target { continue }
            if seen.insert(entry.target).inserted { recent.append(entry) }
            if recent.count == 3 { break }
        }
        return recent
    }

    func clearRecentSearches() {
        recentSearchIDs = []
        UserDefaults.standard.removeObject(forKey: recentKey)
    }

    func chooseResult(_ entry: SettingsSearchEntry) {
        // Store stable destination IDs only. Never persist typed queries or repeat file actions.
        if phoneSearching, case .action = entry.target {
            openResult?(entry.target)
            return
        }
        if phoneSearching {
            if recentAccountKey != recentKey { beginPhoneSearch() }
            recentSearchIDs = [entry.id] + recentSearchIDs.filter { $0 != entry.id }.prefix(2)
            UserDefaults.standard.set(recentSearchIDs, forKey: recentKey)
        }
        openResult?(entry.target)
    }

    var markedSearchID: String?
    var keyboardAttached = DeviceWord.isMac || GCKeyboard.coalesced != nil

    func markedResult(in results: [SettingsSearchEntry]) -> SettingsSearchEntry? {
        results.first { $0.id == markedSearchID } ?? results.first
    }

    func moveSearchMark(by step: Int) -> KeyPress.Result {
        let results = searchResults
        guard !results.isEmpty else { return .ignored }
        let current = results.firstIndex { $0.id == markedSearchID } ?? 0
        markedSearchID = results[min(max(current + step, 0), results.count - 1)].id
        return .handled
    }

    var inAppTips = InAppTips.isOn
    var fileChanges = ToolCallSettings.fileChanges
    var newChatAsksProject = NewChatProjectChoice.isOn
    /// [ui-prefs-sync] Mac local `~/.hermes` folder connected for direct Hermes Desktop sync (nil when not connected).
    var desktopSyncFolder: String? = HermesDesktopFolderAccess.shared.displayPath
    private var desktopFolderObserver: NSObjectProtocol?
    var haptics = Haptics.isOn

    static func searchRowShown(_ entry: SettingsSearchEntry) -> Bool {
        if !DeviceWord.isMac && ["app:tips", "app:session-strip", "app:message-reactions", "app:swipe-left"].contains(entry.id) { return false }
        return (entry.id != "app:new-chat-project" || NewChatKeyBot.mode == .session)
            && (entry.id != "app:desktop-model-sync" || DeviceWord.isMac)
    }

    /// [app-icons] The icon the app wears (Appearance › App Icon's value).
    var appIconTitle = AppIcons.wornTitle
    /// [session-strip] Other Chats at the Top (opt-in; on on the Mac): the bot's other chats as pills under a chat's bar.
    var sessionStrip = SessionStripPref.isOn
    /// Message Reactions (default Off): Tapbacks in a message's menu.
    var messageReactions = MessageReactionsPref.isOn
    /// [links-browser] Open Links In: the browsers on this device, and the one web links open in.
    var linkBrowsers = LinkOpener.browsers()
    var linkChoice = LinkOpener.choice
    var newChatKeyBot = NewChatKeyBot.chosen   // [cmd-n]
    var launchStartPage = LaunchStartPage.chosen   // [start-page] the Mac opens on a new chat
    var newChatKeyMode = NewChatKeyBot.mode     // [cmd-n] a tester: New Session or Bot Chat
    var newChatKeyProject = NewChatKeyBot.project ?? ""   // [cmd-n] "" is No Project
    var shortcutDefaultBot = ShortcutDefaultBot.profile() ?? ShortcutDefaultBot.ask   // [#559] "" is Ask Every Time
    /// §4 Largest Attachment, in MB (1…32).
    var attachmentLimit = AttachmentLimit.megabytes
    var soundName = CompletionSoundVariant.preset(CompletionCue.variant).name
    /// How the last Import / Reset went.
    var fileStatus: String?
    /// A reset is writing (UX study 2026-10-21 #209: the row waits).
    var resetting = false
    /// The Notifications row's value (#119): read from iOS each time the page shows.
    var notificationsSummary: String?
    /// The main bot (the gateway's default profile), whose settings On Your Gateway edits (#186).
    var defaultBotName: String?
    /// A search result on the root itself ("row:…", #108): the list scrolls to it and marks it for a moment.
    var revealed: String?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    /// Opens a search result using the same route as clicking its row.
    @ObservationIgnored var openResult: ((SettingsSearchEntry.Target) -> Void)?

    @ObservationIgnored let services: any AppServices
    @ObservationIgnored private var token: UUID?

    init(services: any AppServices) {
        self.services = services
        refresh()
    }

    var settings: (any SettingsServices)? { services as? SettingsServices }

    /// [cmd-n] New Chat (⌘N)'s choices: Hermes, the other bots (hidden ones left out, as Choose a Bot leaves them),
    /// then Ask Every Time. A chosen bot the gateway no longer has stays listed, so the pop-up still shows it.
    var newChatKeyOptions: [String] {
        let bots = services.bots.filter { !$0.hidden || $0.id == "default" }.map(\.id)
        var ids = ["default"] + bots.filter { $0 != "default" }
        if newChatKeyBot != NewChatKeyBot.ask, !ids.contains(newChatKeyBot) { ids.append(newChatKeyBot) }
        return ids + [NewChatKeyBot.ask]
    }

    /// [cmd-n] New Chat Project's choices: No Project, then every bot's projects by name. A chosen project no bot has
    /// any more stays listed, so the pop-up still shows it.
    var newChatKeyProjects: [String] {
        var keys = ((services as? AppModel)?.sessionStore?.projectEntries() ?? []).map(\.key).filter { $0 != SessionProjects.homeKey }
        if !newChatKeyProject.isEmpty, !keys.contains(newChatKeyProject) { keys.append(newChatKeyProject) }
        return [""] + keys
    }

    func newChatKeyProjectTitle(_ key: String) -> String {
        if key.isEmpty { return String(localized: "No Project") }
        return (services as? AppModel)?.sessionStore?.projectEntries().first { $0.key == key }?.label ?? (key as NSString).lastPathComponent
    }

    func newChatKeyTitle(_ id: String) -> String {
        if id == NewChatKeyBot.ask { return String(localized: "Ask Every Time") }
        return services.bots.first { $0.id == id }?.name ?? (id == "default" ? "Hermes" : id)
    }

    /// [#559] Side Button / Shortcuts default bot options: Ask Every Time, then Hermes and visible bots.
    var shortcutDefaultBotOptions: [String] {
        let bots = services.bots.filter { !$0.hidden || $0.id == "default" }.map(\.id)
        var ids = [ShortcutDefaultBot.ask] + (bots.contains("default") ? ["default"] : []) + bots.filter { $0 != "default" }
        if !shortcutDefaultBot.isEmpty, !ids.contains(shortcutDefaultBot) { ids.append(shortcutDefaultBot) }
        return ids
    }

    func shortcutDefaultBotTitle(_ id: String) -> String {
        if id.isEmpty { return String(localized: "Ask Every Time") }
        return services.bots.first { $0.id == id }?.name ?? (id == "default" ? "Hermes" : id)
    }
    var gatewaySettings: (any GatewaySettingsServices)? { services as? GatewaySettingsServices }
    var configStore: GatewayConfigStore? { gatewaySettings?.configStore }

    /// "Reopen Last Chat on Launch": the gateway's record once read, this phone's last-known value until then.
    var resumeLastSession: Bool {
        if let config = configStore?.config { return ConfigCopy.resumeLastSession(config) }
        return services.account.map { GatewayLaunchPrefs.resumeLastSession(accountId: $0.id) } ?? true
    }

    func setResumeLastSession(_ on: Bool) {
        guard let store = configStore else { return }
        Haptics.play(.selection)
        if store.config == nil {
            Task {
                await store.load()
                store.set("display.resume_last_session", .bool(on))
            }
        } else {
            store.set("display.resume_last_session", .bool(on))
        }
        if let account = services.account { GatewayLaunchPrefs.remember(.object(["display": ["resume_last_session": .bool(on)]]), accountId: account.id) }
    }

    /// Whether the active gateway (connected or disconnected) is an OpenClaw gateway.
    var isOpenClaw: Bool { services.account?.isOpenClaw == true }

    @ObservationIgnored private var indexedEntries: [SettingsSearchEntry] = []
    @ObservationIgnored private var searchIndex = SettingsSearch.Index([])

    var searchResults: [SettingsSearchEntry] {
        let terms = SettingsSearch.normalize(query).split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return [] }
        let entries = Self.searchEntries(services: services)
        if entries != indexedEntries {
            indexedEntries = entries
            searchIndex = SettingsSearch.Index(entries)
        }
        return searchIndex.results(terms: terms, limit: 60)
    }

    /// More, Settings and Open Quickly use the same gateway, schema, labels and availability checks.
    static func searchEntries(services: any AppServices) -> [SettingsSearchEntry] {
        let app = services as? AppModel
        let openClaw = services.account?.isOpenClaw == true
        let store = (services as? GatewaySettingsServices)?.configStore
        let directory = SettingsDirectory(services: services)
        let canUpdatePlugins = CapabilitiesHubView.canUpdatePlugins(app)
        let hasProjects = DeviceWord.isMac && (NewChatKeyBot.project != nil ||
            app?.sessionStore?.projectEntries().contains { $0.key != SessionProjects.homeKey } == true)
        let source = openClaw
            ? SettingsSearch.openClawIndex(connected: app?.gateway != nil, openClawLook: BackdropLines.offered)
            : SettingsSearch.index(schema: store?.schema ?? [:], side: .current,
                                   tasks: MorePages.context != nil, calls: app?.client != nil)
        var entries = source.filter { entry in
            guard searchRowShown(entry) else { return false }
            switch entry.target {
            case .root(let id) where SettingsDirectory.retiredTool(id): return false
            case .root("row:new-chat-project"): return hasProjects
            case .root("row:new-chat-asks-project"): return DeviceWord.isMac || store != nil
            case .root("row:inkbot-deployment"), .root("row:plugin-update-checks"), .root("row:check-plugin-updates"): return canUpdatePlugins
            case .root("row:tasks"): return store != nil && MorePages.context != nil
            case .root("row:resume-last-chat"): return store != nil
            case .root("phone-calls"): return app?.client != nil
            case .root(ComposioRow.id): return ConnectAppsFeature.isOn && services.account != nil
            case .root("app-icon"): return AppIcons.canChange
            case .root("attachment-limit"): return true
            // iOS can push any native page. Mac workspace tools open from the sidebar via Open Quickly.
            case .root(let id) where id.hasPrefix("openclaw:") && !DeviceWord.isMac: return true
            case .root(let id):
                guard let owner = SettingsDestination.section(forRootID: id) else { return true }
                return directory.contains(owner)
            case .page(let page), .field(let page, _):
                return store != nil || page.hasPrefix("voice.")
            case .action(let action): return action == "clear-models" || store != nil
            }
        }
        if !openClaw, SettingsHooks.commandCenter?() != nil { entries.append(SettingsSearch.statusEntry) }
        if !DeviceWord.isMac {
            if let usage = InkBotToolLink.row("usage", account: services.account?.id) {
                entries.append(.init(id: "more:usage", label: usage.title, context: String(localized: "Gateway"),
                                     keywords: ["usage", "token", "tokens", "cost", "消耗", "费用", "用量", "花费", "额度"],
                                     target: .root("more:usage"), isPage: true))
            }
            for (id, group) in [("messaging", "Tools & Services"), ("webhooks", "Tools & Extensions"), ("import-sessions", "Data Management"), ("star-map", "Personalization & Memory")] {
                if store != nil, let row = InkBotToolLink.row(id, account: services.account?.id) {
                    entries.append(.init(id: "more:" + id, label: row.title, context: NSLocalizedString(group, comment: ""), keywords: MorePages.keywords(for: id), target: .root("more:" + id), isPage: true))
                }
            }
            for index in entries.indices {
                // Match the task as people describe it, even when the app language differs.
                if case .root(let id) = entries[index].target,
                   let keywords = SettingsDirectory.searchAliases[id] {
                    entries[index].keywords += keywords
                }
                switch entries[index].target {
                case .root(ChatSettingsRows.newChatAsksProject): entries[index].context = String(localized: "Projects")
                case .root(ChatSettingsRows.shortcutDefaultBot): entries[index].context = String(localized: "Quick Actions")
                case .root(ChatSettingsRows.dictationShortcut): entries[index].context = String(localized: "Voice & Calls")
                case .action("clear-models") where !openClaw: entries[index].context = SettingsSearch.modelsTitle
                case .root(ChatSettingsRows.sendWhileBusy): entries[index].label = String(localized: "Send During Reply")
                case .root(ChatSettingsRows.openLinksIn): entries[index].label = String(localized: "Open Links Using")
                case .root(ChatSettingsRows.resumeLastChat): entries[index].label = String(localized: "Resume Last Chat")
                default: break
                }
            }
        }
        // Show the same heading seen while browsing, including when the result is opened from More.
        let headings = Dictionary(uniqueKeysWithValues: directory.groups.flatMap { group in
            group.items.map { ($0.storageKey, group.title) }
        })
        for index in entries.indices {
            guard case .root(let id) = entries[index].target else { continue }
            if let heading = headings[id] {
                entries[index].context = heading
            } else if let item = SettingsDestination(storageKey: id), directory.contains(item) {
                entries[index].context = directory.owner(of: item).title(services: services)
            } else if id.hasPrefix("openclaw:") {
                entries[index].context = "OpenClaw"
            }
        }
        #if targetEnvironment(macCatalyst)
        if let account = services.account, MainTabController.current?.pages?.account?.id == account.id,
           !openClaw || app?.gateway != nil {
            entries += SettingsRootView.movedFromMore().map { row in
                let native = openClaw ? SettingsSearch.openClawMoreKeywords[row.id] ?? [] : []
                let keywords = MorePages.keywords(for: row.id) + (MoreSearch.pageKeywords[row.id] ?? []) + native
                return SettingsSearchEntry(id: "more:\(row.id)", label: row.title, context: String(localized: "Bots & Channels"),
                                           keywords: keywords, target: .root("more:\(row.id)"), isPage: true)
            }
        }
        #endif
        return entries
    }

    func reveal(_ row: String) {
        revealTask?.cancel()
        // [macpass-settings2] Two columns: the row's own category is marked in the column and names the page (a
        // search result for ⌘N Bot showed Chat's rows under the title "General" with nothing marked in the column).
        // A row not in the table: every section shows while it is found, as before.
        if twoColumn {
            category = Self.category(ofRow: row)
            columnChanged?()
        }
        revealed = row
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { self?.revealed = nil }
        }
    }

    /// [appearance-groups] Whether `row` is on Appearance's own page here (one column), not on this list.
    func opensAppearancePage(for row: String) -> Bool {
        !twoColumn && AppearanceRows.contains(row)
    }

    /// Whether `row` is on Chat's own page here (one column), not on the Settings root list.
    func opensChatPage(for row: String) -> Bool {
        !twoColumn && ChatSettingsRows.contains(row)
    }

    /// Whether `row` is on Sounds & Haptics' own page here (one column), not on the Settings root list.
    func opensSoundsPage(for row: String) -> Bool {
        !twoColumn && SoundsHapticsRows.contains(row)
    }

    static func category(ofRow row: String) -> SettingsCategory? {
        if AppearanceRows.contains(row) { return .appearance }
        if SoundsHapticsRows.contains(row) { return .general }
        switch row {
        case "row:language", "row:share-menu", "row:resume-last-chat", "row:tips": return .general
        case "row:inkbot-deployment", "row:plugin-update-checks", "row:check-plugin-updates": return .tools
        case "row:tasks": return .gateway
        default: return ChatSettingsRows.contains(row) ? .chat : nil
        }
    }

    /// The Notifications row's value: what this app's switch, iOS and the gateway's add-on say.
    func refreshNotifications() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let plugin: PushPolicy.PluginState? = PushRegistrar.available ? PushRegistrar.shared.lastPluginState : nil
        notificationsSummary = SettingsWords.notificationsSummary(enabled: NotificationPrefs.load().enabled, denied: status == .denied,
                                                                  undetermined: status == .notDetermined, plugin: plugin)
    }

    func refreshDirectory() async {
        refresh()
        settings?.refreshGatewayVersion(force: true)
        await refreshNotifications()
        await configStore?.load(force: true)
    }

    func start() {
        if desktopFolderObserver == nil {
            desktopFolderObserver = NotificationCenter.default.addObserver(forName: HermesDesktopFolderAccess.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.desktopSyncFolder = HermesDesktopFolderAccess.shared.displayPath }
            }
        }
        guard token == nil, let gateways = settings?.gateways else { return }
        token = gateways.observe { [weak self] in self?.refreshIfActive() }
        settings?.refreshGatewayVersion(force: true)
    }

    func stop() {
        if let desktopFolderObserver { NotificationCenter.default.removeObserver(desktopFolderObserver) }
        desktopFolderObserver = nil
        if let token { settings?.gateways.stopObserving(token) }
        token = nil
    }

    isolated deinit { stop() }

    // An overdue timer and gateway notifications can both arrive before iOS accepts touches.
    // The next regular tick reads the latest state; don't replay missed callbacks on activation.
    func refreshIfActive() {
        #if targetEnvironment(macCatalyst)
        guard AppVisibility.shared.isVisible else { return }
        #else
        guard AppVisibility.shared.isFrontmost else { return }
        #endif
        refresh()
    }

    func refresh() {
        if phoneSearching, recentAccountKey != recentKey { beginPhoneSearch() }
        let rows = settings?.gateways.accounts ?? []
        if let current = rows.first(where: \.isCurrent) {
            if gatewayName != current.title { gatewayName = current.title }
            if host != current.hostAndPort { host = current.hostAndPort }
        } else if let account = services.account {
            let nextName = GatewayNaming.title(url: account.baseURL, label: nil)
            let nextHost = GatewayNaming.host(account.baseURL, port: true)
            if gatewayName != nextName { gatewayName = nextName }
            if host != nextHost { host = nextHost }
        }
        let nextConnection = services.connection.forDisplay
        if connection != nextConnection { connection = nextConnection }
        let nextRosterCount = settings?.rosterCount ?? services.bots.count
        if rosterCount != nextRosterCount { rosterCount = nextRosterCount }
        let nextDefaultBotName = services.bots.first { $0.id == "default" }?.name
        if defaultBotName != nextDefaultBotName { defaultBotName = nextDefaultBotName }
        let nextVersion = settings?.gatewayVersion
        if version != nextVersion { version = nextVersion }
        let nextSound = CompletionSoundVariant.preset(CompletionCue.variant).name
        if soundName != nextSound { soundName = nextSound }
        let nextLimit = AttachmentLimit.megabytes   // [settings] the page that changes it pops back here
        if attachmentLimit != nextLimit { attachmentLimit = nextLimit }
        let nextIcon = AppIcons.wornTitle          // [app-icons]
        if appIconTitle != nextIcon { appIconTitle = nextIcon }
        let nextDesktopSync = HermesDesktopFolderAccess.shared.displayPath
        if desktopSyncFolder != nextDesktopSync { desktopSyncFolder = nextDesktopSync }
        let nextShortcutBot = ShortcutDefaultBot.profile() ?? ShortcutDefaultBot.ask
        if shortcutDefaultBot != nextShortcutBot { shortcutDefaultBot = nextShortcutBot }
    }

    // MARK: The card's status line (§3.3)

    var stateWords: String {
        switch connection {
        case .ready: String(localized: "Connected")
        case .connecting: String(localized: "Connecting…")
        case .reconnecting: String(localized: "Reconnecting…")
        case .offline: String(localized: "Offline")
        case .signedOut: String(localized: "Signed Out")
        }
    }

    var dotColor: Color {
        switch connection {
        case .ready: .inkBotGreen
        case .connecting, .reconnecting: .inkBotOrange
        case .offline: .inkBotRed
        case .signedOut: .inkBotMuted
        }
    }

    /// `[state, "9 Bots", "Hermes 0.21.5"]`, each piece kept on one line.
    var statusPieces: [String] { [stateWords] + factPieces }

    /// `["9 Bots", "Hermes 0.21.5"]` or `["2 Bots", "OpenClaw 2026.4"]`: the card's line under the state.
    var factPieces: [String] {
        var pieces: [String] = []
        if rosterCount > 0 {
            let bots = rosterCount == 1 ? String(localized: "1 Bot") : String(localized: "\(rosterCount) Bots")
            pieces.append(bots)
        }
        let engine = services.account?.engine ?? .hermes
        if let version, !version.isEmpty {
            pieces.append("\(engine.displayName)\u{00A0}\(version)")
        } else if engine == .openclaw {
            pieces.append(engine.displayName)
        }
        return pieces
    }

    /// The pieces joined with " · ".
    var statusLine: String { statusPieces.joined(separator: " · ") }

    /// The gateway's name with break chances after its dots, colons and slashes, so a long address wraps between
    /// its parts ("127.0.0.1:" / "9951") instead of mid-number.
    var gatewayNameForWrapping: String { Self.wrappable(gatewayName) }

    /// Break chances word by word: a hostname may break after its dots, colons and slashes; a number address
    /// (127.0.0.1) only after its colons and slashes, so it never reads "127.0.0." / "1:10067".
    static func wrappable(_ name: String) -> String {
        name.split(separator: " ", omittingEmptySubsequences: false).map { word in
            let breaks = isNumberAddress(word) ? ":/" : ".:/"
            return String(word.flatMap { breaks.contains($0) ? [$0, "\u{200B}"] : [$0] })
        }.joined(separator: " ")
    }

    /// "127.0.0.1:9951" or "http://10.0.0.2/": the host part is only digits and dots.
    static func isNumberAddress(_ word: Substring) -> Bool {
        var rest = word
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        let host = rest.prefix { $0 != ":" && $0 != "/" }
        return host.contains(".") && host.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
    }
}

final class SettingsRootController: UIHostingController<InkBotScaledRoot<SettingsRootView>>, UISearchResultsUpdating, UISearchControllerDelegate, KeySearchable {
    let router: SettingsRouter
    let model: SettingsRootModel
    let actions: SettingsFileActions
    var isSheetRoot = false
    private var timer: Timer?
    private var searchCapsule: PageBarCapsule?
    private var phoneSearch: UISearchController?
    private var phoneSettingsClose: UIBarButtonItem?
    private var searchField: UISearchTextField? {
        (phoneSearch ?? searchCapsule?.searchController)?.searchBar.searchTextField
    }

    private enum PhoneSearchNavigation {
        case opening(SettingsSearchEntry.Target)
        case returnToResults
    }
    private var phoneSearchNavigation: PhoneSearchNavigation?
    private weak var searchKeyHost: UIViewController?
    private lazy var searchKeys: [UIKeyCommand] = [
        UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(UISearchTextField.inkBotSettingsResultKey(_:))),
        UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(UISearchTextField.inkBotSettingsResultKey(_:))),
        UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(UISearchTextField.inkBotSettingsResultKey(_:))),
    ].map { command in
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    init(services: any AppServices) {
        let router = SettingsRouter(services: services, navigation: nil)
        let model = SettingsRootModel(services: services)
        let actions = SettingsFileActions(router: router)
        self.router = router
        self.model = model
        self.actions = actions
        super.init(rootView: InkBotScaledRoot(SettingsRootView(model: model, router: router, actions: actions)))
        if services.account?.isOpenClaw == true && !DeviceWord.isMac { OCLookBar.mark(navigationItem) }
        actions.onStatus = { [weak model] in model?.fileStatus = $0 }
        actions.onResetting = { [weak model] in model?.resetting = $0 }
        model.openResult = { [weak self] target in self?.openSearchResult(target) }
        title = String(localized: "Settings")
        navigationItem.largeTitleDisplayMode = DeviceWord.isMac ? .always : .never
        if model.usesNativePhoneSearch {
            let search = UISearchController(searchResultsController: nil)
            search.delegate = self
            search.searchResultsUpdater = self
            search.hidesNavigationBarDuringPresentation = false
            search.obscuresBackgroundDuringPresentation = false
            search.searchBar.placeholder = String(localized: "Search Settings")
            search.searchBar.searchTextField.autocorrectionType = .no
            navigationItem.preferredSearchBarPlacement = .stacked
            navigationItem.searchBarPlacementAllowsToolbarIntegration = false
            navigationItem.searchBarPlacementAllowsExternalIntegration = false
            navigationItem.hidesSearchBarWhenScrolling = false
            navigationItem.searchController = search
            definesPresentationContext = true
            phoneSearch = search
        } else {
            let capsule = PageBarCapsule.search(on: self, page: "settings", placeholder: DeviceWord.isMac ? String(localized: "Search Settings") : String(localized: "Search"),
                                               updater: self)
            navigationItem.rightBarButtonItems = [capsule.searchItem].compactMap { $0 }
            searchCapsule = capsule
        }
        guard let field = searchField else { return }
        field.autocapitalizationType = .none
        field.textColor = InkBotPalette.label
        field.tintColor = InkBotPalette.tintText
        if phoneSearch != nil {
            field.backgroundColor = InkBotPalette.settingsField
            field.leftView?.tintColor = InkBotPalette.settingsHint
            field.attributedPlaceholder = NSAttributedString(
                string: String(localized: "Search Settings"),
                attributes: [.foregroundColor: InkBotPalette.settingsHint]
            )
        }
        field.accessibilityIdentifier = "settings.search"
        field.addTarget(self, action: #selector(syncSearchKeys), for: [.editingDidBegin, .editingChanged, .editingDidEnd])
        objc_setAssociatedObject(field, &Self.keyboardOwnerKey, WeakSettingsRoot(self), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        field.addTarget(self, action: #selector(openMarkedResult), for: .editingDidEndOnExit)
    }

    func openSearchFromKeyboard() {
        if let phoneSearch {
            phoneSearch.isActive = true
            phoneSearch.searchBar.searchTextField.becomeFirstResponder()
        } else {
            searchCapsule?.openSearch()
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        if searchController === phoneSearch {
            guard searchController.isActive, phoneSearchNavigation == nil else { return }
        } else {
            searchCapsule?.updateSearchState()
        }
        model.query = searchController.searchBar.searchTextField.text ?? ""
        syncSearchKeys()
    }

    func willPresentSearchController(_ searchController: UISearchController) {
        guard searchController === phoneSearch else { return }
        model.beginPhoneSearch()
        // The standard search cancel, not the settings sheet's Close, is the visible exit while searching.
        if phoneSettingsClose != nil { navigationItem.leftBarButtonItem = nil }
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        guard searchController === phoneSearch, !searchController.isActive else { return }
        if let phoneSettingsClose { navigationItem.leftBarButtonItem = phoneSettingsClose }
        switch phoneSearchNavigation {
        case .opening(let target):
            // Leave the search controller's dismissal transaction before
            // starting the detail push. Discard a late result after closing.
            DispatchQueue.main.async { [weak self] in
                guard let self, case .opening = self.phoneSearchNavigation else { return }
                guard let stack = self.navigationController, stack.topViewController === self,
                      !stack.isBeingDismissed, self.viewIfLoaded?.window != nil else {
                    self.resetPhoneSearch()
                    return
                }
                self.routePhoneSearchResult(target)
            }
        case .returnToResults:
            break
        case nil:
            resetPhoneSearch()
        }
    }

    private func resetPhoneSearch() {
        phoneSearchNavigation = nil
        model.phoneSearching = false
        model.query = ""
        phoneSearch?.searchBar.text = ""
    }

    private func openSearchResult(_ target: SettingsSearchEntry.Target) {
        guard let phoneSearch else {
            endSearch { [weak self] in self?.open(target: target) }
            return
        }
        guard phoneSearchNavigation == nil else { return }
        if phoneSearch.isActive {
            // Let UIKit complete its dismissal before pushing; do not clear the query or unmount either list.
            phoneSearchNavigation = .opening(target)
            UIView.performWithoutAnimation { phoneSearch.isActive = false }
        } else {
            routePhoneSearchResult(target)
        }
    }

    private func routePhoneSearchResult(_ target: SettingsSearchEntry.Target) {
        open(target: target)
        if let stack = navigationController, stack.topViewController !== self, model.hasSearchQuery {
            phoneSearchNavigation = .returnToResults
        } else {
            // An in-place row or a dialog is a destination too, but has no detail-page back navigation.
            resetPhoneSearch()
        }
    }

    /// A result opened: the search ends (as the web clears its field) and the page is pushed.
    private func endSearch(then: (() -> Void)? = nil) {
        #if targetEnvironment(macCatalyst)
        if model.twoColumn {   // the column's own field: nothing to dismiss
            model.query = ""
            columnChanged()
            then?()
            return
        }
        #endif
        guard let search = searchCapsule?.searchController else { then?(); return }
        search.searchBar.text = ""
        let wasActive = search.isActive
        search.isActive = false
        model.query = ""
        guard let then else { return }
        // Pushes made while the search field is still letting go are dropped: wait for its dismissal.
        if wasActive, let coordinator = search.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in then() }
        } else if wasActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: then)
        } else {
            then()
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.paneGroupedPage
        if router.navigation == nil { router.navigation = navigationController }
        if isSheetRoot {
            let close = UIBarButtonItem.inkBotClose(action: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
            close.accessibilityIdentifier = "settings.close"
            #if targetEnvironment(macCatalyst)
            navigationItem.inkBotPlaceClose(close)
            navigationItem.largeTitleDisplayMode = .never
            #else
            if model.usesNativePhoneSearch {
                phoneSettingsClose = close
                navigationItem.leftBarButtonItem = close
            } else {
                navigationItem.rightBarButtonItems = [close] + (navigationItem.rightBarButtonItems ?? [])
            }
            navigationItem.largeTitleDisplayMode = .never
            #endif
        }
        #if !targetEnvironment(macCatalyst)
        NotificationCenter.default.addObserver(self, selector: #selector(hardwareKeyboardChanged), name: .GCKeyboardDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(hardwareKeyboardChanged), name: .GCKeyboardDidDisconnect, object: nil)
        #endif
        // [macpass-settings2] The category column's width follows UI Scale: the pane beside it moves when it changes.
        themeWatch = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.view.setNeedsLayout() }
        }
    }
    private var themeWatch: NSObjectProtocol?

    #if !targetEnvironment(macCatalyst)
    @objc private func hardwareKeyboardChanged() {
        model.keyboardAttached = GCKeyboard.coalesced != nil
        if !model.keyboardAttached { model.markedSearchID = nil }
    }
    #endif

    #if targetEnvironment(macCatalyst)
    /// [mac] Stress test 2026-10-28 #66: whether the More list (gateway card first) is beside this page, checked as the
    /// panes change (one pane or two, a tab picked) and when the page shows.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        noteMoreBeside()
    }

    #endif

    fileprivate static var keyboardOwnerKey: UInt8 = 0

    /// The navigation bar can host the field outside this page's responder chain.
    /// Attach the commands where the active text field actually lives.
    @objc private func syncSearchKeys() {
        guard let field = searchField else { return }
        // A native clear can send editingChanged before the search bar updates its text.
        if phoneSearch?.isActive == true, phoneSearchNavigation == nil, field.isFirstResponder,
           field.text?.isEmpty != false, !model.query.isEmpty {
            model.query = ""
        }
        var host: UIViewController?
        if field.isFirstResponder, field.markedTextRange == nil, !model.query.isEmpty {
            var ancestor: UIResponder? = field
            while let next = ancestor, !(next is UIViewController) { ancestor = next.next }
            host = ancestor as? UIViewController
        }
        guard host !== searchKeyHost else { return }
        for key in searchKeys { searchKeyHost?.removeKeyCommand(key) }
        searchKeyHost = host
        for key in searchKeys { host?.addKeyCommand(key) }
    }

    fileprivate func performSearchKey(_ input: String?) {
        guard let searchField, searchField.markedTextRange == nil else { return }
        switch input {
        case UIKeyCommand.inputUpArrow: _ = model.moveSearchMark(by: -1)
        case UIKeyCommand.inputDownArrow: _ = model.moveSearchMark(by: 1)
        case "\r": openMarkedResult()
        default: break
        }
    }

    @objc private func openMarkedResult() {
        guard let searchField, searchField.markedTextRange == nil,
              let result = model.markedResult(in: model.searchResults) else { return }
        model.chooseResult(result)
    }

    #if targetEnvironment(macCatalyst)
    /// The Settings window, just shown: its columns before a page is pushed into them.
    func settleColumns() { noteMoreBeside() }

    private func noteMoreBeside() {
        var beside = false
        // [mac-ui-issues] In the Settings window, or in the main window's right pane with room for the category column
        // and a form beside it.
        let columns = !isSheetRoot && (model.ownWindow ? view.bounds.width >= dp(640)
            : view.bounds.width >= dp(820) && navigationController === MainTabController.current?.split?.detail)
        if model.twoColumn != columns {
            model.twoColumn = columns
            if columns, model.category == nil { model.category = .general }
            MainTabController.current?.split?.listFoldMayHaveChanged()
        }
        followColumns()
        if !isSheetRoot, !columns, let root = MainTabController.current, let split = root.split, split.isDouble, !split.listFolded,
           navigationController === split.detail, root.pages?.isMore(root.selectedViewController) == true {
            beside = true
        }
        if model.moreBeside != beside { model.moreBeside = beside }
    }

    /// Two columns: the split folds the More list away for this page (`RootSplitController.listFolded`).
    var takesList: Bool { model.twoColumn }

    /// [mac-ui-issues] Owner 2026-11-09 ("too iOS-like … the entire experience doesn't feel right"): in two columns the
    /// right side is a page stack of its own, so opening Notifications or Theme slides a page in beside the categories
    /// instead of replacing the whole pane with a Back button. The pane's own bar (Settings, the magnifier) is hidden:
    /// the column has the search field, and each page on the right has its own title.
    private(set) var paneStack: UINavigationController?
    /// Kept: the gateway card's page stands in for it as the stack's root while the card is marked.
    private var paneRoot: UIViewController?

    private func followColumns() {
        guard isViewLoaded else { return }
        if model.twoColumn {
            if paneStack == nil {
                let page = UIHostingController(rootView: InkBotScaledRoot(SettingsRootView(model: model, router: router, actions: actions, pane: true)))
                page.view.backgroundColor = InkBotPalette.paneGroupedPage
                page.navigationItem.largeTitleDisplayMode = .never
                let stack = UINavigationController(rootViewController: page)
                stack.navigationBar.prefersLargeTitles = false
                stack.delegate = PushedPageTitles.shared
                stack.view.backgroundColor = InkBotPalette.paneGroupedPage
                // [Mac AAA 2026-11-16] Hosted by the SwiftUI page beside the column (`SettingsPaneHost`), not added to
                // this hosting controller's own view: UIKit warned it does not support that ("Adding … as a subview
                // of UIHostingController.view is not supported").
                paneStack = stack
                model.pane = stack
                paneRoot = page
                model.columnChanged = { [weak self] in self?.columnChanged() }
                model.openGateway = { [weak self] in self?.showGateway() }
                router.jump = { [weak self] category in self?.jump(to: category) }
                router.openGateway = { [weak self] in self?.model.query = ""; self?.showGateway() }   // [Mac AAA 2026-11-16]
                namePane()
                MacWindow.pageBar(page)
            }
            router.navigation = paneStack
            placePane()
            if navigationController?.topViewController === self, navigationController?.isNavigationBarHidden == false {
                navigationController?.setNavigationBarHidden(true, animated: false)
            }
        } else if paneStack != nil {
            model.pane = nil
            paneStack = nil
            paneRoot = nil
            model.gatewayMarked = false
            model.columnChanged = nil
            model.openGateway = nil
            router.jump = nil
            router.openGateway = nil
            router.navigation = navigationController
            navigationController?.setNavigationBarHidden(false, animated: false)
        }
    }

    /// [Mac AAA 2026-11-16] The pane is laid out by the SwiftUI page beside the column (`SettingsPaneHost`).
    private func placePane() {}

    private func namePane() {
        let searching = !model.query.trimmingCharacters(in: .whitespaces).isEmpty
        paneRoot?.title = searching ? String(localized: "Search") : (model.category?.title ?? String(localized: "Settings"))
        // [Mac UI check 2026-11-13] `MacBackTitle` names Back once and keeps it: a later category's pages said
        // "‹ General" (the first category shown) under Hermes or About. Cleared, the next push names it afresh.
        paneRoot?.navigationItem.backButtonTitle = nil
    }

    /// Settings asked for again while it is on show (⌘, the gear): back to the category's own page.
    func backToIndex() { columnChanged() }

    /// [Mac UI check 2026-11-13] A page of `category` opening from elsewhere (`SettingsRouter.jump`): the column marks
    /// it, and a page of another category leaves first, so Back names the category's page, not the page shown before.
    private func jump(to category: SettingsCategory) {
        guard model.category != category || model.gatewayMarked else { return }
        model.query = ""
        model.category = category
        columnChanged()
    }

    private func columnChanged() {
        namePane()
        model.gatewayMarked = false
        guard let stack = paneStack else { return }
        if let paneRoot, stack.viewControllers.first !== paneRoot {
            stack.setViewControllers([paneRoot], animated: false)
        } else if stack.viewControllers.count > 1 {
            stack.popToRootViewController(animated: false)
        }
    }

    /// [macpass-settings r2] The gateway card in two columns: its page is the right side's root (no Back to the
    /// category shown before) and the card carries the column's mark until a category is picked.
    private func showGateway() {
        guard let stack = paneStack else { return }
        model.gatewayMarked = true
        let page = GatewayPageController(services: model.services, router: router)
        stack.setViewControllers([page], animated: false)
        MacWindow.pageBar(page)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        placePane()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Another page over Settings in the pane, or the pane given to something else: its bar comes back.
        if paneStack != nil { navigationController?.setNavigationBarHidden(false, animated: false) }
    }
    #endif

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        #if targetEnvironment(macCatalyst)
        noteMoreBeside()   // [mac] stress test #66
        #endif
        searchCapsule?.restoreIfTyped()
        if router.navigation == nil { router.navigation = navigationController }
        model.refresh()
        model.start()
        Task { [model] in await model.refreshNotifications() }
        if let store = model.configStore { Task { await store.load() } }
        // The connection and roster have single owners (the lists); a settled second is plenty for this page.
        timer?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.refreshIfActive()
            }
        }
        timer.tolerance = 0.75
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let id = pendingReveal {
            pendingReveal = nil
            // An explicit destination takes precedence over the old search results that would hide the row.
            if case .returnToResults = phoneSearchNavigation { resetPhoneSearch() }
            model.reveal(id)
        } else if case .returnToResults = phoneSearchNavigation, let phoneSearch {
            phoneSearchNavigation = nil
            phoneSearch.searchBar.text = model.query
            // Restore the same results without a second search-bar transition.
            UIView.performWithoutAnimation { phoneSearch.isActive = true }
        }
    }

    /// Also used by More when it has just installed this root and its SwiftUI list is not on screen yet.
    func open(target: SettingsSearchEntry.Target) {
        switch target {
        case .root("appearance"), .root("theme"):
            if model.twoColumn { router.jump?(.appearance) }
            else { router.push(AppearancePage.make(model: model, router: router)) }
        case .root("tool-calls"):
            reveal(ChatSettingsRows.workSummary)
        case .root("chat"):
            if model.twoColumn { router.jump?(.chat) }
            else { router.push(ChatSettingsPage.make(model: model, router: router, actions: actions)) }
        case .root("sounds"):
            reveal(SoundsHapticsRows.completionSound)
        case .root("backup-reset"):
            router.push(BackupResetPage.make(model: model, actions: actions))
        case .root(let id) where !DeviceWord.isMac &&
            ["row:plugin-update-checks", "row:check-plugin-updates"].contains(id) &&
            CapabilitiesHubView.canUpdatePlugins(model.services as? AppModel):
            router.push([CapabilitiesHubController(services: model.services, settingsPage: true),
                         CapabilitiesPages.deployment(router: router, settingsPage: true, reveal: id)])
        case .root("row:inkbot-deployment") where CapabilitiesHubView.canUpdatePlugins(model.services as? AppModel):
            SettingsNavigator.openRoot("row:inkbot-deployment", router: router)
        case .root("capabilities"), .root("row:inkbot-deployment"), .root("row:plugin-update-checks"), .root("row:check-plugin-updates"):
            let mark: String? = if case .root(let id) = target, id.hasPrefix("row:") { id } else { nil }
            router.push(CapabilitiesHubController(services: model.services, settingsPage: true, reveal: mark))
        case .root(let id) where id.hasPrefix("row:"):
            reveal(id)
        case .root("attachment-limit") where DeviceWord.isMac && model.configStore == nil:
            reveal(ChatSettingsRows.attachmentLimit)
        case .root("sound-picker"):
            reveal(model.completionSound ? SoundsHapticsRows.sound : SoundsHapticsRows.completionSound)
        case .root(SettingsSearch.statusTarget) where model.openGateway != nil:
            guard let make = SettingsHooks.commandCenter?() else { return }
            model.openGateway?()
            DispatchQueue.main.async { [router] in router.push(make()) }
        default:
            SettingsNavigator.open(target, router: router, actions: actions)
        }
    }

    /// Scrolls to and marks a root row (`row:<id>`), as a result from this page's own search does. Asked for
    /// before the page is on screen (More's search pushes it first), the mark waits for it to appear.
    func reveal(_ id: String) {
        #if targetEnvironment(macCatalyst)
        if let stack = paneStack, stack.viewControllers.count > 1 { stack.popToRootViewController(animated: false) }
        #endif
        // [appearance-groups] A row of Appearance's, Chat's, or Sounds' own page: open the page scrolled to the row.
        if !DeviceWord.isMac {
            switch id {
            case ChatSettingsRows.newChatAsksProject:
                if let page = ConfigCatalog.page("workspace.projects") { ConfigScreens.open(page: page, router: router) }
                return
            case ChatSettingsRows.dictationShortcut:
                VoiceSettingsScreens.openDictationShortcut(router: router)
                return
            case ChatSettingsRows.shortcutDefaultBot:
                router.push(ShortcutBotPage.make(services: model.services))
                return
            default: break
            }
        }
        if model.opensAppearancePage(for: id) {
            router.push(AppearancePage.make(model: model, router: router, reveal: id))
            return
        }
        if model.opensChatPage(for: id) {
            router.push(ChatSettingsPage.make(model: model, router: router, actions: actions, reveal: id))
            return
        }
        if model.opensSoundsPage(for: id) || (model.twoColumn && !model.isOpenClaw && SoundsHapticsRows.contains(id)) {
            if model.isOpenClaw {
                router.push(SoundsHapticsPage.make(model: model, router: router, reveal: id))
            } else {
                router.push(NotificationsSettingsController(app: model.services as? AppModel, reveal: id))
            }
            return
        }
        if id == "row:tasks", let workspace = ConfigCatalog.section("workspace") {
            ConfigScreens.open(section: workspace, router: router, reveal: id)
            return
        }
        if viewIfLoaded?.window != nil { model.reveal(id) } else { pendingReveal = id }
        #if targetEnvironment(macCatalyst)
        namePane()
        #endif
    }

    private var pendingReveal: String?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        timer?.invalidate()
        timer = nil
    }
}

/// [Mac AAA 2026-11-16] The right side of two columns: the pane's page stack as a child of the SwiftUI page, beside
/// the category column (it was added straight to the hosting controller's view, which UIKit does not support).
struct SettingsPaneHost: UIViewControllerRepresentable {
    let stack: UINavigationController
    func makeUIViewController(context: Context) -> UINavigationController { stack }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

/// [liquid-glass] The scroll edge is the system's: it fades in by itself as content passes under the bar. This used to
/// force the top edge hidden at rest (`scrollEdgeEffectHidden(atTop:, for: .top)`), a manual patch that fought the
/// system's own edge; the list now leaves the edge to the system. Kept as the shared name other pages still apply
/// (`Marketplace`, `InkBotScaledRoot`), a pass-through.
struct SoftEdgeOnlyScrolled: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
    }
}

struct SettingsUsageCard: View {
    let context: MorePages.Context
    let row: MoreRow
    let router: SettingsRouter
    @State private var report: UsageReport?

    var body: some View {
        Button {
            guard MorePages.context?.account.id == context.account.id,
                  let page = row.make() else { return }
            router.push(page)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SettingsRowLabel(title: row.title, systemImage: "chart.bar")
                        .font(Font.inkBot(.headline))
                    Spacer()
                    if !context.account.isOpenClaw {
                        Text("Last 30 Days").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    }
                    SettingsChevron()
                }
                if let report {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { metrics(report) }
                        VStack(alignment: .leading, spacing: 10) { metrics(report) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.usage")
        .task {
            // OpenClaw supplies its own quota windows on the detail page.
            guard !context.account.isOpenClaw else { return }
            let result = try? await CommandCenterAPI(client: context.client).usage(days: 30)
            if !Task.isCancelled { report = result }
        }
    }

    @ViewBuilder private func metrics(_ report: UsageReport) -> some View {
        metric("Tokens", UsageFormat.compact(report.tokens))
        metric("Sessions", UsageFormat.compact(report.sessions))
        metric("Est. Cost", UsageFormat.cost(report.cost))
    }

    private func metric(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: InkBotSpacing.titleGap) {
            Text(title).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            Text(value).font(Font.inkBot(.title3, weight: .semibold)).monospacedDigit()
                .foregroundStyle(value == "—" ? Color.inkBotLabel2 : Color.inkBotLabel)
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Read only the app domain. The global language list is the fallback, not an explicit choice.
enum InkBotLanguage: String, CaseIterable {
    case system, chinese = "zh-Hans", english = "en"

    var title: String {
        switch self {
        case .system: String(localized: "Follow System")
        case .chinese: "简体中文"
        case .english: "English"
        }
    }

    static func stored(_ defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) -> Self {
        guard let domain, let list = defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String],
              let first = list.first else { return .system }
        if first.hasPrefix("zh-Hans") || first == "zh-CN" { return .chinese }
        return first == "en" || first.hasPrefix("en-") ? .english : .system
    }

    func save(_ defaults: UserDefaults = .standard) {
        if self == .system { defaults.removeObject(forKey: "AppleLanguages") }
        else { defaults.set([rawValue], forKey: "AppleLanguages") }
    }
}

private struct AppLanguageRow: View {
    @State private var selection = InkBotLanguage.stored()
    @State private var changed = false

    var body: some View {
        let title = String(localized: "Language / 语言")
        Menu {
            Picker(title, selection: Binding(get: { selection }, set: { value in
                guard selection != value else { return }
                value.save()
                Haptics.play(.selection)
                selection = value
                changed = true
            })) {
                ForEach(InkBotLanguage.allCases, id: \.self) { choice in
                    Text(verbatim: choice.title).tag(choice)
                }
            }
        } label: {
            SettingsMenuRowFace(title: title, systemImage: "globe", value: selection.title)
        }
        .accessibilityLabel(title)
        .accessibilityValue(selection.title)
        .accessibilityIdentifier("settings.language")
        if changed {
            Text("Fully close and reopen InkBot to apply the language. 请完全退出并重新打开 InkBot。")
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color.inkBotLabel2)
                .accessibilityIdentifier("settings.language.reopen")
        }
    }
}

/// Search and capability links use the same outline symbols as preference rows.
struct SettingsIndexIcon: View {
    let symbol: String
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var glyphSize: CGFloat = 21

    var body: some View {
        let width = DeviceWord.isMac ? MacIcon.rowColumn : dp(SettingsListMetrics.iconSlot)
        InkActionIcon(SettingsRowLabel.outline(symbol, dark: scheme == .dark), size: min(width, glyphSize * InkBotFont.glyphScale))
            .symbolRenderingMode(.monochrome)
            .symbolVariant(.none)
            .font(Font.inkBotSystem(size: glyphSize, weight: .regular))
            .foregroundStyle(Color(uiColor: InkBotPalette.settingsIcon))
            .minimumScaleFactor(0.75)
            .frame(width: width, height: width)
            .accessibilityHidden(true)
    }
}

struct SettingsRootView: View {
    @AppStorage(AppearanceSetting.key) private var appearance: AppearanceSetting = .system
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    let actions: SettingsFileActions
    /// [mac-ui-issues] The right side of two columns (`SettingsRootController.paneStack`'s first page): the list alone.
    var pane = false

    var body: some View {
        if pane {
            list
        } else if model.twoColumn {
            // The column stays put; the right side is a page stack of its own laid over the clear room beside it, so a
            // pushed page (Notifications, Theme) slides in there and the categories never leave.
            HStack(spacing: 0) {
                SettingsCategoryColumn(model: model, router: router)
                    .overlay(alignment: .trailing) {
                        // [Mac AAA 2026-11-16] The Mac's pane line, as between the sidebar and the chat: the stroke token drew
                        // the column's edge darker than the page in dark (it could not be seen at all).
                        // Overlaid on the column rather than taking fractional width in the HStack, so a 1-pixel divider on
                        // 2x Retina Macs never shifts `SettingsPaneHost` to a half-point origin/width.
                        #if targetEnvironment(macCatalyst)
                        Rectangle().fill(Color(uiColor: InkBotPalette.paneLine)).frame(width: InkBotShape.pixel(displayScale)).ignoresSafeArea()
                        #else
                        Rectangle().fill(Color.inkBotStroke).frame(width: InkBotShape.pixel(displayScale)).ignoresSafeArea()
                        #endif
                    }
                if let pane = model.pane {
                    SettingsPaneHost(stack: pane).ignoresSafeArea()
                } else {
                    Color.clear
                }
            }
            .background(Color(uiColor: InkBotPalette.paneGroupedPage).ignoresSafeArea())
        } else if model.usesNativePhoneSearch {
            phoneLists
        } else {
            list
        }
    }

    private var phoneLists: some View {
        let showingResults = model.phoneSearching && model.hasSearchQuery
        return ZStack {
            ScrollViewReader { proxy in
                List {
                    Group {
                        mainSections
                        if model.phoneSearching && !showingResults && !model.recentSearchIDs.isEmpty {
                            recentSearchSection()
                        }
                    }
                    .inkBotMacSettingsRowInsets()
                }
                .inkBotGroupedPage()   // [desktoplook] the page follows the skin
                .inkBotSettingsList()
                .refreshable { await model.refreshDirectory() }
                .accessibilityIdentifier("settings.list")
                .onChange(of: model.revealed) { _, row in
                    guard let row else { return }
                    InkBotMotion.withAnimation { proxy.scrollTo(row, anchor: .center) }
                }
            }
            .opacity(showingResults ? 0 : 1)
            .allowsHitTesting(!showingResults)
            .accessibilityHidden(showingResults)

            // Keep the directory mounted and preserve results on a detail round-trip.
            // Clearing the field removes the results list, including its cached VoiceOver rows.
            if model.hasSearchQuery {
                ScrollViewReader { proxy in
                    List {
                        searchSection.inkBotMacSettingsRowInsets()
                    }
                    .inkBotGroupedPage()
                    .inkBotSettingsList()
                    .accessibilityIdentifier("settings.search.results")
                    .onChange(of: model.markedSearchID) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
                .opacity(showingResults ? 1 : 0)
                .allowsHitTesting(showingResults)
                .accessibilityHidden(!showingResults)
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List {
                Group {
                    if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                        mainSections
                    } else {
                        searchSection
                    }
                }
                .inkBotMacSettingsRowInsets()
            }
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .inkBotSettingsList()
            #if !targetEnvironment(macCatalyst)
            .refreshable { await model.refreshDirectory() }
            #endif
            .accessibilityIdentifier("settings.list")
            .inkBotMacListHeight()   // [Mac AAA 2026-11-16] the search's empty state centred in the pane
            .onChange(of: model.markedSearchID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: model.revealed) { _, row in
                guard let row else { return }
                // A beat for the list to come back from the search results before it scrolls.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    InkBotMotion.withAnimation { proxy.scrollTo(row, anchor: .center) }
                }
            }
        }
    }

    #if targetEnvironment(macCatalyst)
    /// More's setup pages, as this gateway has them (a page its Hermes lacks shows dimmed in More; here it's left out).
    static func movedFromMore() -> [MoreRow] {
        guard let pages = MainTabController.current?.pages else { return [] }
        let ids = pages.account?.isOpenClaw == true ? ["profiles", "import-sessions"] : ["profiles", "messaging", "webhooks", "import-sessions"]
        let rows = pages.moreSections().flatMap { $0.rows() }
        return ids.compactMap { id in rows.first { $0.id == id && !$0.dimmed } }
    }
    #endif

    @ViewBuilder private func recentSearchSection() -> some View {
        let entries = SettingsRootModel.searchEntries(services: model.services)
        let recent = SettingsRootModel.recentDestinations(in: entries, ids: model.recentSearchIDs)
        if !recent.isEmpty {
            Section {
                ForEach(recent) { entry in
                    Button { model.chooseResult(entry) } label: {
                        searchFace(entry, showContext: true)
                    }
                    .accessibilityIdentifier("settings.recent." + entry.id)
                }
            } header: {
                HStack {
                    Text("Recent Searches").foregroundStyle(Color.inkBotLabel2)
                    Spacer()
                    Button {
                        Haptics.play(.selection)
                        model.clearRecentSearches()
                    } label: {
                        Text("Clear").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                        .buttonStyle(.plain).foregroundStyle(Color.inkBotTintText)
                        .accessibilityIdentifier("settings.recent.clear")
                }
            }
        }
    }

    private func matchedText(_ value: String) -> Text {
        var text = AttributedString(value)
        for term in model.query.split(whereSeparator: \.isWhitespace) {
            if let range = text.range(of: String(term), options: [.caseInsensitive, .diacriticInsensitive]) {
                text[range].foregroundColor = Color.inkBotTintText
            }
        }
        return Text(text)
    }

    private func searchFace(_ entry: SettingsSearchEntry, showContext: Bool = false) -> some View {
        HStack(spacing: dp(SettingsListMetrics.iconGap)) {
            if typeSize < .accessibility3 {
                SettingsIndexIcon(symbol: SettingsDestination.searchSymbol(for: entry.target))
            }
            VStack(alignment: .leading, spacing: dp(InkBotSpacing.fieldGap / 2)) {
                matchedText(entry.label).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                if showContext && !entry.context.isEmpty && entry.context != entry.label {
                    matchedText(entry.context).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
            if case .action = entry.target {
                InkActionIcon("ellipsis", size: InkBotFont.symbolSize(18, cap: 22))
                    .foregroundStyle(Color(uiColor: InkBotPalette.settingsIcon)).accessibilityHidden(true)
            } else {
                SettingsChevron().fixedSize()
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var searchSection: some View {
        let results = model.searchResults
        let markedID = (model.keyboardAttached || model.markedSearchID != nil) ? model.markedResult(in: results)?.id : nil
        #if targetEnvironment(macCatalyst)
        let selectionColor = Color(uiColor: MacSelection.accent)
        #else
        let selectionColor = Color.inkBotControlActive
        #endif
        if results.isEmpty {
            if DeviceWord.isMac {
                // [Mac AAA 2026-11-16] The app's empty state, as Tools' and Voice's no-result pages draw it (and System
                // Settings' search), not one grey line in a card at the top of a blank pane.
                Section {
                    InkBotEmptyStateView(symbol: "magnifyingglass", title: String(localized: "No Results for “\(model.query.trimmingCharacters(in: .whitespaces))”"), text: String(localized: "Check the spelling or try other words."), placement: .row)
                    .listRowBackground(Color.clear)
                    .inkBotMacEmptyPlacement()
                    .inkBotMacListedEmptyState(above: 40)
                    .accessibilityIdentifier("settings.search-empty")
                }
            } else {
                Section {
                    InkBotEmptyStateView(symbol: "magnifyingglass", title: String(localized: "No Results"),
                                     text: String(localized: "Check the spelling or try other words."), placement: .row)
                        .listRowBackground(Color.clear)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.search-empty")
                }
            }
        } else {
            Section {
                ForEach(results) { result in
                    Button { model.chooseResult(result) } label: {
                        if !DeviceWord.isMac {
                            searchFace(result, showContext: true)
                        } else {
                            HStack(spacing: dp(8)) {
                                InkBotFormRow(value: result.context, valueColor: Color.inkBotDetail, valueFont: Font.inkBotDetail) {
                                    Text(result.label).foregroundStyle(Color.inkBotLabel)
                                }
                                SettingsChevron().fixedSize()
                            }
                            .contentShape(Rectangle())
                            .inkBotMacRowHover()
                        }
                    }
                    .inkBotMacFormRowHeight()
                    .id(result.id)
                    .listRowBackground(result.id == markedID ? selectionColor : nil)
                    .accessibilityAddTraits(result.id == markedID ? .isSelected : [])
                    .accessibilityIdentifier("settings.result.\(result.id)")
                }
            }
            .inkBotFormGroup(results.map { ($0.label, $0.context) })
        }
    }

    /// Local preferences and search remain usable when the gateway's configuration is unavailable.
    @ViewBuilder private var connectionNotice: some View {
        if !DeviceWord.isMac {
            switch model.connection {
            case .offline, .signedOut:
                InkBotSectionFooter {
                    Text("Tap your gateway to reconnect. You can still change preferences on this device.")
                }
            case .ready where model.gatewaySettings?.isReadOnlyGateway == true:
                InkBotSectionFooter { Text("Gateway settings are read-only.") }
            default: EmptyView()
            }
        }
    }

    @ViewBuilder private func agentStatus(_ store: GatewayConfigStore) -> some View {
        if case .failed = store.phase, model.connection == .ready {
            Button {
                Task { await store.load(force: true) }
            } label: {
                InkBotFormRow(value: String(localized: "Try Again"), valueColor: Color.inkBotTint) {
                    Text("Couldn’t load agent settings.")
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings.config.retry")
        }
    }

    @ViewBuilder
    private var mainSections: some View {
        if !model.moreBeside, !model.twoColumn {   // in two columns the gateway heads the category column
            Section {
                Button { router.push(GatewayPageController(services: model.services, router: router)) } label: {
                    GatewayCardView(model: model, padV: 2)
                }
                .accessibilityIdentifier("settings.gateway-card")
            } header: {
                if DeviceWord.isMac { InkBotSectionLabel { Text("Current Connection") } }
            } footer: { connectionNotice }
        }

        // [appearance-groups] Owner 2026-11-18: Appearance's rows in groups by what they change (`AppearanceSections`).
        // The Mac's category pane draws the groups; on the iPhone and iPad they are a page of their own behind the
        // Appearance row below.
        if model.shows(.appearance), model.twoColumn {
            AppearanceSections(model: model, router: router, revealed: model.revealed)
        }

        if model.twoColumn, model.shows(.general) {
            Section {
                if !DeviceWord.isMac { directoryRow(.deviceLock, more: []) }
                AppLanguageRow().revealRow("row:language", model.revealed)
                if model.isOpenClaw {
                    SoundsHapticsRowsContent(revealed: model.revealed)
                } else {
                    directoryRow(.notifications, more: [])
                    if model.configStore == nil { directoryRow(.deviceAccess, more: []) }
                }
            } header: { InkBotSectionLabel { Text("System & Alerts") } }
            Section {
                if model.configStore != nil {
                    Toggle(isOn: Binding(get: { model.resumeLastSession }, set: { model.setResumeLastSession($0) })) {
                        SettingsRowLabel(title: String(localized: "Reopen Last Chat on Launch"), systemImage: "arrow.counterclockwise")
                    }
                    .help(ChatRowNotes.resumeLastChat)
                    .accessibilityIdentifier("settings.resume-last-chat")
                    .revealRow(ChatSettingsRows.resumeLastChat, model.revealed)
                }
                Toggle(isOn: Binding(get: { model.inAppTips }, set: { on in
                    Haptics.play(.selection)
                    model.inAppTips = on
                    InAppTips.isOn = on
                })) {
                    SettingsRowLabel(title: String(localized: "In-App Tips"), systemImage: "lightbulb")
                }
                .accessibilityIdentifier("settings.tips")
                .revealRow(ChatSettingsRows.tips, model.revealed)
                #if targetEnvironment(macCatalyst)
                // [mac] Stress test 2026-10-28 #40: macOS keeps a new app's Share extension off until it is switched on, and
                // nothing said so. The row opens the System Settings page that does it.
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "Share Menu"), systemImage: "square.and.arrow.up")
                    Spacer(minLength: 16)
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.share-services") {
                            UIApplication.shared.open(url)
                        }
                    }
                    .inkBotMacPushButton()
                    .fixedSize()
                    .accessibilityIdentifier("settings.share-menu")
                }
                .inkBotMacFormRowHeight()
                .revealRow("row:share-menu", model.revealed)
                #endif
            } header: { InkBotSectionLabel { Text("App & Sharing") } } footer: {
                #if targetEnvironment(macCatalyst)
                InkBotSectionFooter {
                    Text("To send files, links and text to a bot from other apps' Share menus, switch on InkBot in System Settings › General › Login Items & Extensions › Sharing.")
                }
                #endif
            }
        }

        if model.shows(.chat), model.twoColumn {
            ChatSections(model: model, router: router, actions: actions, revealed: model.revealed, includeAppStartup: false)
        }

        directorySections
    }

    @ViewBuilder private var directorySections: some View {
        let _ = Theme.touch()
        #if targetEnvironment(macCatalyst)
        let more = Self.movedFromMore()
        #else
        let more: [MoreRow] = []
        #endif
        let directory = SettingsDirectory(services: model.services, moreRows: more)
        ForEach(directory.groups) { group in
            // The legacy Mac category pane already renders App controls inline above.
            let items = group.items.filter { item in
                !model.twoColumn || (model.shows(item.legacyCategory) &&
                    ![.general, .appearance, .chat].contains(item.legacyCategory))
            }
            if !items.isEmpty {
                let agentStore = !DeviceWord.isMac && items.contains(.config("model")) ? model.configStore : nil
                Section {
                    if let agentStore { agentStatus(agentStore) }
                    ForEach(items) { item in
                        directoryRow(item, more: more)
                    }
                    if items.contains(.services) {
                        SettingsToolLink(id: "messaging", router: router)
                    }
                    if !model.twoColumn && items.contains(.appearance) {
                        AppLanguageRow().revealRow("row:language", model.revealed)
                    }
                } header: {
                    InkBotSectionLabel {
                        HStack {
                            Text(group.title)
                            if let agentStore, agentStore.phase == .loading {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityLabel(String(localized: "Loading settings…"))
                                    .accessibilityIdentifier("settings.config.loading")
                            }
                        }
                    }
                } footer: {
                    if items.contains(.about) {
                        SettingsDocumentLinks { model.openResult?($0) }
                    }
                }
                #if targetEnvironment(macCatalyst)
                .inkBotFormGroup(items.map { ($0.title(services: model.services, moreRows: more), summary($0)) })
                #endif
            }
        }
    }

    private func summary(_ item: SettingsDestination) -> String? {
        switch item {
        case .appearance:
            appearance.title
        case .notifications: model.notificationsSummary
        case .sounds: SoundsHapticsPage.summary(model: model)
        case .deviceLock: DeviceLock.shared.summary
        case .deviceAccess: DeviceAccessCenter.shared.requestsEnabled ? nil : String(localized: "Paused")
        case .capabilities: CapabilitiesIssues.moreStatus()?.text ?? PluginUpdateReminder.shared.hubValue
        case .about where !DeviceWord.isMac: AboutView.appVersion
        default: nil
        }
    }

    private func directoryRow(_ item: SettingsDestination, more: [MoreRow]) -> some View {
        let issue = item == .capabilities ? CapabilitiesIssues.moreStatus() : nil
        let title = item.title(services: model.services, moreRows: more)
        let value = summary(item)
        return NavRow(title: title, systemImage: item.symbol(moreRows: more), value: value, valueIsIssue: issue != nil) {
            model.openResult?(.root(item.storageKey))
        }
        .accessibilityValue(issue?.spoken ?? value ?? "")
        .accessibilityIdentifier(item.rowIdentifier)
    }
}

extension View {
    func settingsColumnInset(_ inset: Binding<CGFloat>) -> some View {
        onGeometryChange(for: CGFloat.self) { proxy in
            InkBotSpacing.inset(proxy.size.width - proxy.safeAreaInsets.leading - proxy.safeAreaInsets.trailing)
        } action: { inset.wrappedValue = $0 }
    }
}

nonisolated enum SettingsListMetrics {
    static let pageInset = InkBotSpace.s16
    static let rowInset = InkBotSpacing.cardInset
    static let iconSlot = InkBotSpace.s24
    static let iconGap = InkBotSpacing.itemGap
    static let minimumRowHeight: CGFloat = 56
    // 44 pt controls and their insets fit in one standard row.
    static let verticalInset = InkBotSpace.s6
    // The native header contributes its own line and bottom padding, and grows with Dynamic Type.
    static let sectionSpacing = InkBotSpacing.itemGap
}

#if !targetEnvironment(macCatalyst)
extension EnvironmentValues {
    @Entry var inkBotSettingsLayout = false
}

private struct SettingsListSpacing: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.inkBotSettingsLayout, true)
            .environment(\.defaultMinListRowHeight, dp(SettingsListMetrics.minimumRowHeight))
            .font(Font.inkBot(.body))
            .listSectionSpacing(dp(SettingsListMetrics.sectionSpacing))
            .contentMargins(.top, dp(InkBotSpacing.itemGap), for: .scrollContent)
            .contentMargins(.horizontal, dp(SettingsListMetrics.pageInset), for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            // The edges are the system's scroll edge effects: automatic, shown as rows pass under the bars.
    }
}
#endif

extension View {
    func inkBotSettingsSpacing() -> some View {
        #if targetEnvironment(macCatalyst)
        self
        #else
        modifier(SettingsListSpacing())
        #endif
    }

    /// The List itself owns its single inkBotGroupedPage() background, even inside a reader.
    /// This modifier handles spacing and layout without installing another backdrop or toggle style.
    func inkBotSettingsList(settingsPage: Bool = true) -> some View {
        self.inkBotSettingsSpacing()
            .inkBotMacForm(settings: settingsPage)
            .listStyle(.insetGrouped)
    }
}

/// Standard settings pages apply the row surface to the sections (not the List)
/// so child pages inherit the same card, separator, insets and typography.
struct InkBotSettingsList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List { Group { content }.inkBotMacSettingsRowInsets() }
            .inkBotGroupedPage()
            .inkBotSettingsList()
    }
}

struct SettingsDocumentLinks: View {
    let open: (SettingsSearchEntry.Target) -> Void

    var body: some View {
        HStack(spacing: dp(8)) {
            link(.privacy)
            Text("·").accessibilityHidden(true)
            link(.terms)
        }
        .font(Font.inkBot(.footnote))
        .foregroundStyle(Color.inkBotLabel2)
        .frame(maxWidth: .infinity)
        .textCase(nil)
    }

    private func link(_ document: InkBotDocument) -> some View {
        Button { open(.root("about:" + document.rawValue)) } label: {
            Text(document.title)
                .frame(minHeight: DeviceWord.isMac ? 28 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("about." + document.rawValue)
    }
}

/// [mac-ui-issues] Settings' categories on the Mac (`SettingsRootModel.twoColumn`).
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, appearance, chat, gateway, accounts, tools, about
    static let openClawCases: [SettingsCategory] = [.general, .appearance, .chat, .gateway, .accounts, .tools, .about]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .appearance: String(localized: "Appearance")
        case .chat: String(localized: "Chat")
        case .gateway: "Hermes"
        case .accounts: String(localized: "Accounts & Keys")
        case .tools: String(localized: "Bots & Tools")
        case .about: String(localized: "About")
        }
    }
    func title(isOpenClaw: Bool) -> String {
        guard isOpenClaw else { return title }
        switch self {
        case .gateway: return "OpenClaw"
        case .accounts: return String(localized: "Secrets & Env")
        case .tools: return String(localized: "Skills & Channels")
        default: return title
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .chat: "bubble.left.and.bubble.right"
        case .gateway: "server.rack"
        case .accounts: "key"
        case .tools: "wrench.and.screwdriver"
        case .about: "info.circle"
        }
    }
}

/// The category column: the gateway (its page), then the categories; the one on show carries the window's own mark.
/// [mac-ten] Owner 2026-11-11 ("weird UI issues"): it was filled in the full tint with white words, as System
/// Settings' sidebar marks its own: the one saturated row in the app, a few points from the sidebar's soft mark, and
/// it stayed blue when Chat Bubbles › Colour (a page of this very list) gave the Mac's chosen row another colour.
/// It is the sidebar's mark now (`MacSelection.accent`): the same fill, the symbol in the tint; on the Mac the name
/// keeps its regular weight (owner decision, as the sidebar's rows).
struct SettingsCategoryColumn: View {
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    /// [macpass-settings2] Grows with UI Scale, as `MacForm.labelWidth` does: at a fixed 270 the field's "Search
    /// Settings" was cut to "Search Setti" at 130 %, and the category names came close to the edge.
    static var width: CGFloat {
        (270 * CGFloat(ThemeTable.current.state.uiScalePercent) / 100).rounded()
    }
    /// The chosen category's fill and corners: the sidebar's on the Mac (the only place the column is drawn).
    @Environment(\.appearsActive) private var appearsActive
    private var mark: Color {
        #if targetEnvironment(macCatalyst)
        Color(uiColor: appearsActive ? MacSelection.accent : MacSelection.grey)
        #else
        Color.inkBotTint.opacity(0.32)
        #endif
    }
    private static var markRadius: CGFloat {
        #if targetEnvironment(macCatalyst)
        MacSelection.radius
        #else
        9
        #endif
    }
    @FocusState private var searching: Bool

    var body: some View {
        let _ = Theme.touch()
        #if targetEnvironment(macCatalyst)
        VStack(spacing: dp(2)) {
            searchField
            ScrollView { VStack(alignment: .leading, spacing: dp(2)) { destinations } }
        }
        .padding(.leading, dp(12))
        .padding(.trailing, 12 + ScrollBarLane.listTrailing)
        .padding(.top, dp(14))
        .padding(.bottom, dp(14))
        .frame(width: Self.width)
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: dp(2)) {
                searchField
                destinations
            }
            .padding(.leading, dp(12))
            .padding(.trailing, 12 + ScrollBarLane.listTrailing)
            .padding(.vertical, dp(14))
        }
        .frame(width: Self.width)
        #endif
    }

    private var searchField: some View {
        HStack(spacing: dp(6)) {
            InkActionIcon("magnifyingglass", size: InkBotFont.symbolSize(18, like: .subheadline, cap: 24))
                .font(Font.inkBot(.subheadline)).foregroundStyle(Color(uiColor: InkBotPalette.settingsHint))
            // [macpass-settings] Only a real change: the field writes its words back when it loses focus (a sheet opening
            // over the window), and each write popped the pane to its root, so Add Gateway… closed the Gateway page.
            // [macpass-settings] One line of body text sets the field's height, the field laid over it: an
            // editing field is a point taller than a resting one, and the whole column jumped as you typed.
            Text(verbatim: " ").font(Font.inkBot(.body)).frame(maxWidth: .infinity).hidden().accessibilityHidden(true)
                .overlay {
                    TextField(String(localized: "Search Settings"), text: Binding(get: { model.query }, set: { guard $0 != model.query else { return }; model.query = $0; model.columnChanged?() }))
                        .textFieldStyle(.plain)
                        .font(Font.inkBot(.body))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("settings.search")
                        .focused($searching)
                        .onChange(of: model.focusSearch) { _, _ in searching = true }
                        // Return opens the marked result and Escape empties the field, as
                        // in System Settings' search; they did nothing.
                        #if targetEnvironment(macCatalyst)
                        .onKeyPress(.upArrow) { model.moveSearchMark(by: -1) }
                        .onKeyPress(.downArrow) { model.moveSearchMark(by: 1) }
                        #endif
                        .onSubmit {
                            #if targetEnvironment(macCatalyst)
                            let result = model.markedResult(in: model.searchResults)
                            #else
                            let result = model.searchResults.first
                            #endif
                            guard let result else { return }
                            searching = false
                            model.chooseResult(result)
                        }
                        .onKeyPress(.escape) {
                            guard !model.query.isEmpty else { return .ignored }
                            model.query = ""
                            model.columnChanged?()
                            return .handled
                        }
                }
            // Always laid out, shown only with words in the field (it is laid out the same either way).
            Button { model.query = ""; model.columnChanged?() } label: {
                Image(systemName: "xmark.circle.fill").font(Font.inkBot(.subheadline)).foregroundStyle(Color(uiColor: InkBotPalette.settingsHint))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Clear Search"))
            .opacity(model.query.isEmpty ? 0 : 1)
            .disabled(model.query.isEmpty)
            .accessibilityHidden(model.query.isEmpty)
        }
        .padding(.horizontal, dp(8))
        .padding(.vertical, dp(6))
        .background(Color(uiColor: InkBotPalette.settingsField), in: RoundedRectangle(cornerRadius: dp(8), style: .continuous))
        .padding(.bottom, dp(10))
    }

    @ViewBuilder private var destinations: some View {
        Button {
            model.query = ""
            if let open = model.openGateway {
                open()
            } else {
                model.columnChanged?()
                router.push(GatewayPageController(services: model.services, router: router))
            }
        } label: {
            HStack(spacing: dp(10)) {
                // [macpass-settings2] The column's pictures follow UI Scale as its words do (they stayed 20 and
                // 16 pt beside text that grew and shrank).
                Image(systemName: "desktopcomputer")
                    .font(.system(size: InkBotFont.scaled(20)))   // a11y-font-ok: the Mac Settings window's column picture; the Mac has no Dynamic Type
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Color(uiColor: InkBotPalette.settingsIcon))
                    .frame(width: dp(30))
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.gatewayName.isEmpty ? String(localized: "Gateway") : model.gatewayName)
                        .font(Font.inkBot(.headline))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(2)
                    Text(model.host)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, dp(10))
            .padding(.vertical, dp(8))
            .background(model.gatewayMarked ? mark : Color.clear, in: RoundedRectangle(cornerRadius: Self.markRadius, style: .continuous))
            .inkBotPointerFill(Self.markRadius, on: !model.gatewayMarked)   // [mac] Feel list B: the column's rows light under the pointer
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.gateway-card")
        .padding(.bottom, dp(10))
        ForEach(model.isOpenClaw ? SettingsCategory.openClawCases : SettingsCategory.allCases) { category in
            let on = model.category == category && model.query.isEmpty && !model.gatewayMarked
            Button { model.query = ""; model.category = category; model.columnChanged?() } label: {
                HStack(spacing: dp(10)) {
                    // [type-body] On the Mac the glyph at its words' size (MacIcon.rowSize, the body), as Mail's and
                    // Finder's sidebars draw theirs: 16 × UI Scale stood a size bigger than 13 pt words.
                    Image(systemName: category.symbol)
                        .font(.system(size: DeviceWord.isMac ? MacIcon.rowSize : InkBotFont.scaled(16)))   // a11y-font-ok: as above
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(Color(uiColor: InkBotPalette.settingsIcon))
                        .frame(width: dp(30))
                    Text(category.title(isOpenClaw: model.isOpenClaw))
                        .font(Font.inkBot(.body, weight: on && !DeviceWord.isMac ? .semibold : .regular))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, dp(10))
                .padding(.vertical, dp(8))
                .background(on ? mark : Color.clear, in: RoundedRectangle(cornerRadius: Self.markRadius, style: .continuous))
                .inkBotPointerFill(Self.markRadius, on: !on)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? [.isSelected] : [])
            .accessibilityIdentifier("settings.category.\(category.rawValue)")
        }
    }
}

/// The gateway card (`S/ui-nav/more-account.tsx:18-63`): app mark 48 pt, name (Title 3 semibold, wraps), status line
/// with its dot, chevron. Min 64 pt (76 in the Desktop Look), 14 pt gap. [compact] iOS look: its own padding is 10 pt where nothing pads it (More's
/// cell); in a List row, which already pads its rows, 2 pt (owner 2026-10-17: the card was too tall).
struct GatewayCardView: View {
    let model: SettingsRootModel
    var padV: CGFloat = dp(10)
    @Environment(\.dynamicTypeSize) private var typeSize
    /// [a11y] The status line's capital height (10.5 pt at the default size): the dot stays level with the middle
    /// of the first line as the text grows, instead of sitting at its foot.
    @ScaledMetric(relativeTo: .subheadline) private var statusCap: CGFloat = dp(10.5)
    /// The status dot grows with the text (8 pt at the default size, at most 14), so it isn't a speck at AX sizes.
    @ScaledMetric(relativeTo: .subheadline) private var dotSize: CGFloat = dp(8)

    // [mac] Stress test 2026-10-28 round 6: the dot no longer hangs in the gap before the text column (#68 did); it
    // leads the status line inside the column, its left edge under the name's, on every device.
    /// [mac] The name is an address (one word, no spaces) and the text isn't at an accessibility size.
    private var oneLineAddress: Bool {
        DeviceWord.isMac && !typeSize.isAccessibilitySize && !model.gatewayName.contains(" ")
    }

    /// [mac-audit] Owner 2026-11-02 (#22): on the Mac a gateway with a name (its computer's, or one given here) has its
    /// address under the name, as Settings › Gateway's rows do. The iPhone's card keeps its two lines.
    private var showsAddress: Bool {
        DeviceWord.isMac && !model.host.isEmpty && model.host != model.gatewayName
    }

    var body: some View {
        HStack(spacing: dp(14)) {
            // At accessibility sizes the icon goes above the text (as in iOS Settings), so the name keeps the width.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: dp(10)) {
                    icon
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                icon
                details
                    // Takes the whole text column on the first layout pass (with a Spacer beside it, HStack split the
                    // room and ViewThatFits couldn't see the column's width until a second pass).
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !DeviceWord.isMac { SettingsChevron().fixedSize() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.isDesktop ? dp(12) : padV)
        .frame(minHeight: Theme.isDesktop ? dp(76) : dp(64))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        // UX study #64: an unnamed gateway's name is its address, so the address is said once; where it goes is a hint.
        .accessibilityLabel(SettingsWords.gatewayCardLabel(name: model.gatewayName, status: model.statusLine, host: model.host))
        .accessibilityHint(SettingsWords.gatewayCardHint)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var icon: some View {
        if !DeviceWord.isMac {
            InkActionIcon("server.rack", size: dp(25))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(Color(uiColor: InkBotPalette.settingsIcon))
                .frame(width: dp(43), height: dp(43))
                .background(Color(uiColor: InkBotPalette.searchFill), in: RoundedRectangle(cornerRadius: dp(14), style: .continuous))
                .accessibilityHidden(true)
        } else if model.isOpenClaw {
            OpenClawMark().frame(width: dp(48), height: dp(48))
        } else {
            InkBotAppMark(side: dp(48))
        }
    }

    /// How far the dot's middle sits above the status line's baseline.
    /// [mac] Stress test 2026-10-28 round 7: on the Mac the line's font is scaled by the look's base and UI Scale (about
    /// 19.5 pt at 100 % against iOS's 15) but `statusCap` isn't, so the dot sat about 2 pt low. There its middle is the
    /// middle of the font's own x-height, as "Connected" is drawn.
    private var dotLift: CGFloat {
        if DeviceWord.isMac { return (InkBotFont.preferred(.subheadline).xHeight / 2).rounded(.toNearestOrAwayFromZero) }
        return statusCap / 2 - 2.25
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            if oneLineAddress {
                // [mac] Stress test 2026-10-28 (leftover): in a 320 pt list "127.0.0.1:9871" broke after its colon;
                // an address (one word) keeps one line and gives up its middle.
                Text(model.gatewayName)
                    .font(Font.inkBot(.title3, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text(model.gatewayNameForWrapping)
                    .font(Font.inkBot(DeviceWord.isMac ? .title3 : .body, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsAddress {
                Text(model.host)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            // The dot's middle sits at the middle of the capitals (3 pt above the baseline at the default size).
            let dot = min(dotSize, 14)
            let lift = dotLift
            let state = HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                Circle().fill(model.dotColor).frame(width: dot, height: dot)
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + lift }
                // Owner 2026-11-04: "Connected · 1 Bot · Hermes 0.22.6" broke wherever the width ran out, its tail
                // indented under "Connected", and read as an accident. The state has its own line; the facts sit
                // under it, smaller and quieter, from the column's left edge.
                Text(model.stateWords)
                    .font(Font.inkBot(.subheadline, weight: .medium))
                    .foregroundStyle(Color.inkBotLabel2)
            }
            // [gateway-card] Owner 2026-11-10 (design pick 19): when the state and the facts fit one line they share
            // it ("● Connected · 8 Bots · Hermes 0.21.5"), so the card is two lines. When they don't, the 2026-11-04
            // form stands: the state on its own line and the facts under it, never a broken line.
            if model.factPieces.isEmpty {
                state
            } else if typeSize.isAccessibilitySize {
                twoLineStatus(state)
            } else {
                // Chosen synchronously with ViewThatFits over `details`'s full column width (a `@State` width from
                // `onGeometryChange` measured two lines on cell reuse and shrank to one on the next turn, snapping More
                // and Settings back ~16 pt whenever a slow upward scroll reached the gateway card).
                let facts = " · " + model.factPieces.joined(separator: " · ")
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        state.fixedSize()
                        Text(facts)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color(uiColor: InkBotPalette.cardNote))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                        Circle().fill(model.dotColor).frame(width: dp(7), height: dp(7))
                            .alignmentGuide(.firstTextBaseline) { $0.height / 2 + lift - 0.5 }
                        Text("\(Text(model.stateWords).inkBotWeight(.medium, in: .caption).foregroundStyle(Color.inkBotLabel2))\(Text(facts).foregroundStyle(Color(uiColor: InkBotPalette.cardNote)))")
                            .font(Font.inkBot(.caption))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    twoLineStatus(state)
                }
            }
        }
    }

    private func twoLineStatus<StateView: View>(_ state: StateView) -> some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            state
            // Mac polish #68: label 2 in the iOS look (label 3 read about 2.1:1 on the card); the Desktop Look's 3.
            DotSeparatedText(pieces: model.factPieces)
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color(uiColor: InkBotPalette.cardNote))
        }
    }
}

/// The disclosure stays at the end of the row even when its value moves below the title.
struct NavRow: View {
    var title: String
    var systemImage: String? = nil
    var value: String? = nil
    var valueIsIssue = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsDisclosureFace(title: title, systemImage: systemImage, value: value,
                                   valueColor: valueIsIssue ? Color.inkBotRed : nil)
        }
        .inkBotMacFormRowHeight()
        .inkBotMacRowHover()
        .accessibilityAddTraits(.isButton)
    }
}

struct SettingsDisclosureFace: View {
    var title: String
    var systemImage: String?
    var value: String?
    var valueColor: Color?
    var showsChevron = true

    var body: some View {
        HStack(spacing: dp(8)) {
            SettingsRowLabel(title: title, systemImage: systemImage, keepsColumn: false, value: value, valueColor: valueColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron { SettingsChevron().fixedSize() }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }
}

/// Labels with an icon put the value in their text column. A plain label can pass it here.
struct SettingsMenuRowFace<RowLabel: View>: View {
    var label: RowLabel
    var value: String?

    var body: some View {
        HStack(spacing: dp(8)) {
            if let value {
                InkBotFormRow(value: value) { label }
            } else {
                label.frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(Font.inkBot(.footnote, weight: .semibold))
                .foregroundStyle(Color(uiColor: InkBotPalette.settingsChevron))
                .fixedSize()
        }
        .accessibilityHidden(true)
    }
}

extension SettingsMenuRowFace where RowLabel == SettingsRowLabel {
    init(title: String, systemImage: String, value: String) {
        label = SettingsRowLabel(title: title, systemImage: systemImage, value: value)
    }
}

/// A row's title with its symbol in a fixed-width column (UX study #66: glyphs of different widths started their titles
/// at different places from card to card). NavRow and the menu rows share it. A switch or picker has no symbol
/// (#66) but keeps the column empty in a card whose other rows have one, so the card's titles start together (#60).
struct SettingsRowLabel: View {
    var title: String
    var systemImage: String? = nil
    /// [mac] Stress test 2026-10-28 #24, #93: the symbol a switch or picker row has on the Mac, where every row of the
    /// Settings list has one (some had, some hadn't, and the two kinds were different heights).
    var macSymbol: String? = nil
    /// No symbol: whether the empty column is kept (a card with symbols) or the title starts at the edge.
    var keepsColumn = true
    /// [Mac AAA 2026-11-17] Q18: a line under the title, in the style of Notifications' rows (footnote, the second
    /// label colour, 2 pt under the title, wrapping). Settings › Chat on the Mac.
    var subtitle: String? = nil
    var value: String?
    var valueColor: Color?
    @ScaledMetric(relativeTo: .body) private var glyphSize: CGFloat = 21
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder private var titleText: some View {
        // [mac-idiom] Under the Mac idiom SwiftUI's Label sets its title 5 pt closer to the icon than the iPad idiom did.
        titleWords.padding(.leading, MacIdiom.on ? 5 : 0)
    }

    @ViewBuilder private var titleWords: some View {
        if let subtitle {
            VStack(alignment: .leading, spacing: DeviceWord.isMac ? dp(2) : dp(InkBotSpacing.titleGap)) {
                Text(title).foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(Font.inkBotDetail).foregroundStyle(Color.inkBotDetail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if let value, !value.isEmpty, !DeviceWord.isMac, !typeSize.isAccessibilitySize,
                  valueColor == nil, !value.contains(where: \.isNewline) {
            // A directory summary previews the destination. Its length must not change
            // the heights of neighbouring rows. Keep warnings, multiline input and AX sizes intact.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(title)
                    .foregroundStyle(Color.inkBotLabel)
                    .layoutPriority(1)
                Spacer(minLength: dp(InkBotSpacing.controlGap))
                Text(value)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(valueColor ?? Color.inkBotLabel2)
                    .truncationMode(.tail)
                    .allowsHitTesting(false)
            }
            .lineLimit(1)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        } else if let value, !value.isEmpty {
            InkBotFormRow(value: value, valueColor: valueColor) {
                Text(title).foregroundStyle(Color.inkBotLabel)
            }
        } else {
            Text(title).foregroundStyle(Color.inkBotLabel)
                .fixedSize(horizontal: false, vertical: true)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }

    var body: some View {
        let symbol = systemImage ?? (DeviceWord.isMac ? macSymbol : nil)
        let systemImage = symbol.map { Self.outline($0, dark: scheme == .dark) }
        // Release the decorative column before large titles start breaking within a word.
        if (!DeviceWord.isMac && typeSize >= .accessibility3) || (systemImage == nil && !keepsColumn) {
            titleWords
        } else {
            Label {
                titleText
            } icon: {
                let width = DeviceWord.isMac ? MacIcon.rowColumn : dp(SettingsListMetrics.iconSlot)
                let capHalf = InkBotFont.preferred(.body).capHeight / 2
                if symbol == "app.badge" {
                    WornAppIcon(side: width)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                        .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                } else if let systemImage {
                    Color.clear.frame(width: width, height: width)
                        .overlay {
                            InkActionIcon(systemImage, size: min(width, glyphSize * InkBotFont.glyphScale))
                                .symbolRenderingMode(.monochrome)
                                .symbolVariant(.none)
                                .font(DeviceWord.isMac ? Self.fittedFont(systemImage, column: width)
                                                      : Font.inkBotSystem(size: glyphSize, weight: .regular))
                                .foregroundStyle(Color(uiColor: InkBotPalette.settingsIcon))
                                .minimumScaleFactor(0.75)
                        }
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                        .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                        .accessibilityHidden(true)
                } else {
                    Color.clear.frame(width: width, height: 1).accessibilityHidden(true)
                }
            }
            #if targetEnvironment(macCatalyst)
            .labelStyle(.titleAndIcon)
            #else
            .labelStyle(SettingsRowLabelStyle())
            #endif
        }
    }
}

private struct SettingsRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: dp(SettingsListMetrics.iconGap)) {
            configuration.icon
            configuration.title.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }
}

extension SettingsRowLabel {
    /// [mac] Stress test 2026-10-28 round 6: "face.smiling" draws as a filled disc in a dark window (the system swaps
    /// in its lit face; its ".inverse" is the outline there), so Message Reactions had the one filled glyph among the
    /// outlines in dark mode. Use unfilled variants when available.
    static func outline(_ name: String, dark: Bool) -> String {
        if dark && name == "face.smiling" { return "face.smiling.inverse" }
        if name.hasSuffix(".fill") || name.hasSuffix(".inverse") {
            let outline = String(name.dropLast(name.hasSuffix(".fill") ? 5 : 8))
            if UIImage(systemName: outline) != nil { return outline }
        }
        return name
    }

    /// [mac] Stress test 2026-10-28 round 6: the row glyph's font, made just small enough for a wide symbol to fit the
    /// icon column (Mixture of Agents' "rectangle.3.group" was about 4 pt wider and stuck out left of the column on the
    /// Model hub). Every other glyph keeps the row's size.
    /// [macpass-settings r3] Fitting only to the column left the wide, busy glyphs (Memory's brain, Advanced's two
    /// gears, Archiving's folder with a gear, Billing's card) about a quarter larger than the others on Hermes' list,
    /// so they read heavier. Every glyph now fits one box, at most 1.3 × the text size wide and 1.4 × tall (measured
    /// on that list: brain, gears and folder-gear 24–25 pt wide against 19–22 pt for the rest).
    static func fittedFont(_ name: String, column: CGFloat) -> Font {
        let size = MacIcon.rowSize
        guard let glyph = UIImage(systemName: name, withConfiguration: MacIcon.row)?.size, glyph.width > 0, glyph.height > 0 else {
            return MacIcon.rowFont
        }
        let scale = min(1, min(column, size * 1.3) / glyph.width, size * 1.4 / glyph.height)
        guard scale < 1 else { return MacIcon.rowFont }
        return Font.system(size: (size * scale * 10).rounded(.down) / 10, weight: .regular)
    }
}

/// A root row a search result can lead to (UX study 2026-10-21 #108): its id for the list to scroll to, and a tint
/// that fades in and out while it is the one revealed. [kanban-tab-one] Tabs marks its Kanban Tab row the same way.
struct RevealMark: ViewModifier {
    var on: Bool

    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: dp(10), style: .continuous)
                .fill(Color.inkBotTint.opacity(on ? 0.18 : 0))
                .padding(.horizontal, -dp(10))
                .padding(.vertical, -dp(6))
                .animation(InkBotMotion.swiftUI(.easeInOut(duration: InkBotMotion.move)), value: on)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    func revealRow(_ id: String, _ revealed: String?) -> some View {
        modifier(RevealMark(on: revealed == id)).id(id)
    }
}
