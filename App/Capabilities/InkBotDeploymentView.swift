import SwiftUI
import UserNotifications

// Keep a single mutation in flight across split panes and navigation changes.
@MainActor @Observable private final class ExtensionTransfer {
    static let shared = ExtensionTransfer()
    var scope: String?
    var operation = ""
    var step = ""
    var completed: UUID?
    func end() {
        scope = nil
        operation = ""
        step = ""
        completed = UUID()
    }
}

@MainActor enum InkBotExtensionNotice {
    /// Keep the result on the originating page while it is visible. If the user has left,
    /// the usual foreground toast or background notification still carries the outcome.
    static func showsResult(on page: UIViewController?) -> Bool {
        guard let page, let window = page.viewIfLoaded?.window,
              window.windowScene?.activationState == .foregroundActive,
              !page.isBeingDismissed, !page.isMovingFromParent, page.presentedViewController == nil else { return false }
        return page.navigationController.map { $0.visibleViewController === page && !$0.isBeingDismissed } ?? true
    }

    static func reportElsewhere(_ text: String, success: Bool, page: UIViewController?) {
        if showsResult(on: page) {
            InkBotAnnounce.say(text, coalesce: true)
        } else {
            send(text, success: success)
        }
    }

    static func installed(_ result: PluginResult, found: Bool, page: UIViewController? = nil) {
        if !found { send(String(localized: "Install receipt received; please re-check the plugin list"), success: false) }
        else if result.needsRestart { send(String(localized: "Plugin installed; it takes effect after the service restarts"), success: true) }
        else if !result.missingEnv.isEmpty { send(String(localized: "Plugin installed; more configuration is needed"), success: true) }
        else { reportElsewhere(String(localized: "Plugin installed"), success: true, page: page) }
    }

    static func send(_ text: String, success: Bool) {
        if UIApplication.shared.applicationState == .active {
            Haptics.play(success ? .success : .error)
            InkBotToast.show(text, symbol: success ? "checkmark.circle" : "exclamationmark.circle",
                         in: InkBotToast.frontController(), identifier: "inkbot.extension.result")
            return
        }
        // Never ask for permission during setup or put account data on the lock screen.
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "InkBot · Extensions & Updates")
            content.body = text
            try? await center.add(UNNotificationRequest(identifier: "inkbot.extension." + UUID().uuidString,
                                                        content: content, trigger: nil))
        }
    }
}

private struct PluginIssue {
    let description: String
    let detail: String
    let requiresReadBack: Bool
}

nonisolated private struct KitRecord: Codable {
    let date: Date
    let operation: String
    let count: Int
    let acknowledged: Bool
    var outcome: String?
}


/// The package is owned by the gateway. Never send personal prompt files to the catalog.
nonisolated struct KitEntry: Codable, Identifiable, Hashable {
    let id, title, category, state, detail: String
    var canRestore: Bool?
    var version, installedVersion, sha256: String?
    var token, warning, installedSha256, restoreSha256: String?
    var installable: Bool {
        category == "skill" && (["missing", "update"].contains(state) || (state == "modified" && token?.isEmpty == false))
    }
    var recommended: Bool { installable && warning == nil && state != "modified" }
    var custom: Bool { state == "modified" }
    func verified(after next: KitEntry, restore: Bool) -> Bool {
        guard id == next.id, next.state != "blocked" else { return false }
        if restore {
            guard let restoreSha256 else { return false }
            if restoreSha256.isEmpty { return next.state == "missing" && next.installedSha256?.isEmpty != false }
            return restoreSha256 == next.installedSha256
        }
        return next.state == "current" && (sha256 == nil || sha256 == next.installedSha256)
    }

    static func request(_ files: [KitEntry], restore: Bool) throws -> JSONValue {
        guard !files.isEmpty, Set(files.map(\.id)).count == files.count,
              files.allSatisfy({ $0.category == "skill" && (restore ? $0.canRestore == true : $0.installable) }) else {
            throw URLError(.badServerResponse)
        }
        var body: [String: JSONValue] = ["action": .string(restore ? "restore" : "install"),
                                         "ids": .array(files.map { .string($0.id) })]
        if files.contains(where: { $0.token != nil || $0.custom || $0.warning != nil }) {
            var tokens: [String: JSONValue] = [:]
            for file in files {
                guard let token = file.token, !token.isEmpty else { throw URLError(.badServerResponse) }
                tokens[file.id] = .string(token)
            }
            body["tokens"] = .object(tokens)
            if !restore { body["overwrite"] = .array(files.filter(\.custom).map { .string($0.id) }) }
        }
        return .object(body)
    }
}
nonisolated private struct KitInventory: Decodable {
    var items: [KitEntry]
    var profile: String
    var message: String?
    var packVersion: String?
    var promptIDs: [String]?
}
nonisolated private struct KitPreview: Decodable, Identifiable {
    let title, content: String
    var diff: String?
    var id: String { title }
}
private enum KitChange {
    case plugin(InkBotPluginDeployment.Item)
    case files([KitEntry], restore: Bool)
    var summary: String {
        switch self {
        case .plugin(let item): return item.summary
        case .files(let entries, let restore):
            let names = entries.map(\.title).joined(separator: "、")
            return names + "\n\n" + (restore
                ? String(localized: "Restores the state before the last deployment. Skills installed for the first time will be removed.")
                : String(localized: "Only the listed skills are handled. Original files are backed up before overwriting."))
        }
    }
    var verb: String {
        switch self {
        case .plugin(let item): return item.action ?? String(localized: "Continue")
        case .files(let entries, let restore): return restore ? String(localized: "Restore") : String(localized: "Deploy \(entries.count) items")
        }
    }
}

private struct ScopedKitChange {
    let change: KitChange
    let scope: InkBotDeploymentScope
}

private struct PluginPlan: Identifiable {
    let id = UUID()
    let scope: InkBotDeploymentScope
    let item: InkBotPluginDeployment.Item
}

private struct RecommendedPlan: Identifiable {
    let id = UUID()
    let scope: InkBotDeploymentScope
    let skills: [KitEntry]
    // Only empty destinations reach the sheet. Never retain personal text or backups.
    struct Prompt: Identifiable {
        let id, digest, proposed: String
    }
    let prompts: [Prompt]
}

@MainActor struct InkBotDeploymentView: View {
    let services: any AppServices
    private let updateRouter: SettingsRouter?
    private let reveal: String?
    @State private var revealed: String?
    @State private var didReveal = false
    let openPlugins: (String) -> Void
    let openMarket: (String) -> Void
    private let transfer = ExtensionTransfer.shared
    @State private var review: InkBotPluginDeployment.Review?
    @State private var riskScope: InkBotDeploymentScope?
    @State private var plan: PluginPlan?
    @State private var confirmedPlan: PluginPlan?
    @State private var setupPlan: RecommendedPlan?
    @State private var approvedSetup: RecommendedPlan?
    @State private var checkedPrompts = Set<String>()
    @State private var promptBlockers = Set<String>()
    @Environment(\.scenePhase) private var scenePhase
    private var page: Page = .home
    @State private var manager: InkBotSuiteManager.Status?
    @State private var lastKnownRelease: String?
    @State private var lastCompleted: UUID?
    @State private var managementChecked = false
    @State private var updateIntent: UpdateIntent?
    @State private var confirmingUpdate = false
    @State private var remindersEnabled: Bool?
    @State private var savingReminders = false
    @State private var loadingReminders = false
    @State private var reminderLookupFailed = false
    @State private var shouldRecheckSkills = false
    @State private var issues: [String: PluginIssue] = [:]
    @State private var accepting: InkBotPluginDeployment.Item?
    @State private var ownsTransfer = false
    @State private var visitedCatalog = false
    @State private var profile: String
    @State private var verifiedProfile: String?
    @State private var account: String?
    @State private var storeID: ObjectIdentifier?
    @State private var plugins: [InkBotPluginDeployment.Item] = []
    @State private var entries: [KitEntry] = []
    @State private var pending: ScopedKitChange?
    @State private var preview: KitPreview?
    @State private var reviewingSkills = false
    @State private var confirmedSkills: [KitEntry] = []
    @State private var skillsScope: InkBotDeploymentScope?
    @State private var prompt: KitEntry?
    @State private var packVersion: String?
    @State private var promptIDs: Set<String> = []
    @State private var history: [KitRecord] = []
    @State private var stage = ""
    @State private var result = ""
    @State private var pluginNotice = ""
    @State private var kitNotice = ""
    @State private var checked: Date?
    @State private var selected = Set<String>()
    @State private var filter = ""
    @State private var expanded: Set<String> = ["skill"]

    init(services: any AppServices, updateRouter: SettingsRouter? = nil, reveal: String? = nil,
         openPlugins: @escaping (String) -> Void, openMarket: @escaping (String) -> Void) {
        self.updateRouter = updateRouter
        self.reveal = reveal
        if reveal == "row:plugin-update-checks" || reveal == "row:check-plugin-updates" { self.page = .updates }
        self.openPlugins = openPlugins
        self.openMarket = openMarket
        self.services = services
        let unread = PluginUpdateReminder.shared.unreadProfile(account: services.account?.id, profiles: services.bots.filter { !$0.hidden }.map(\.id))
        _profile = State(initialValue: unread ?? InkBotHeader.currentBot(in: services)?.id ?? "default")
        _account = State(initialValue: services.account?.id)
    }

    private var store: CapabilitiesStore? { (services as? SettingsServices)?.capabilities as? CapabilitiesStore }
    private var bots: [Bot] { services.bots.filter { !$0.hidden } }
    private var name: String { bots.first { $0.id == profile }?.name ?? profile }
    private var busy: Bool { savingReminders || !stage.isEmpty || (transfer.scope != nil && !ownsTransfer) }
    private var allowsWrites: Bool {
        services.account != nil && store?.readOnlyGateway == false
            && (services as? AppModel)?.isReadOnlyGateway != true
    }
    private var currentScope: InkBotDeploymentScope? {
        guard let account, let store, same(store), bots.contains(where: { $0.id == profile }) else { return nil }
        return InkBotDeploymentScope(accountID: account, profileID: profile, storeID: ObjectIdentifier(store))
    }
    private var writable: Bool {
        !busy && !AddOnUpdate.shared.busy && allowsWrites && currentScope?.storeID == storeID && currentScope != nil
    }
    private var destination: String { (services.account?.label ?? "") + " · " + name }
    private let path = AppPagesPath.deployment
    private var query: [URLQueryItem] {
        [URLQueryItem(name: "profile", value: profile),
         URLQueryItem(name: "locale", value: InkBotPluginNames.localeParameter)]
    }
    private var chosen: [KitEntry] { entries.filter { selected.contains($0.id) && $0.installable } }

    private var eligible: [KitEntry] { entries.filter(\.installable) }
    private var recommended: Set<String> { Set(entries.filter(\.recommended).map(\.id)) }
    private var unmodified: Set<String> { Set(eligible.filter { !$0.custom }.map(\.id)) }
    private var catalogOK: Bool { verifiedProfile == profile && kitNotice.isEmpty }
    private var pluginInventoryOK: Bool {
        pluginNotice.isEmpty && Set(plugins.map(\.id)) == InkBotPluginDeployment.ids
    }
    private var availablePromptIDs: Set<String> {
        promptIDs.intersection(["SOUL.md", "SYSTEM_PROMPT.md", "AGENTS.md", "IDENTITY.md", "INBOX.md",
                                "MEMORY.md", "memory/people/INDEX.md", "memory/people/_template.md",
                                "memory/scenes/work.md", "deliverables/README.md"])
    }
    private func supportsPrompt(_ item: KitEntry) -> Bool {
        ["prompt", "memory"].contains(item.category) && availablePromptIDs.contains(item.id) && verifiedProfile == profile
    }
    // Keep only dates, operation kinds and counts. No account/profile names, paths, server text or prompt content.
    private var historyKey: String { InkBotDeploymentScope.historyKey(accountID: account, profileID: profile) }
    private func readHistory() -> [KitRecord] {
        guard let data = UserDefaults.standard.data(forKey: historyKey) else { return [] }
        return (try? JSONDecoder().decode([KitRecord].self, from: data)) ?? []
    }
    private func record(_ change: KitChange, acknowledged: Bool, outcome: String) {
        let operation: String
        let count: Int
        switch change {
        case .plugin(let item):
            operation = item.title + " · " + change.verb
            count = 1
        case .files(let files, let restore):
            operation = restore ? String(localized: "Restore skills") : String(localized: "Deploy skills")
            count = files.count
        }
        record(operation: operation, count: count, acknowledged: acknowledged, outcome: outcome)
    }

    private func record(operation: String, count: Int, acknowledged: Bool, outcome: String) {
        history = Array(([KitRecord(date: Date(), operation: operation, count: count, acknowledged: acknowledged, outcome: outcome)] + readHistory()).prefix(20))
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: historyKey) }
    }

    private enum Page: Equatable {
        case home, updates, skills, diagnostics, feature(String)
    }

    // Each pushed page has its own interaction state. Reuse the last checked inventory from
    // this account only. Pending confirmations and selections never migrate between pages.
    private init(parent: Self, page: Page) {
        self.init(services: parent.services, updateRouter: parent.updateRouter,
                  openPlugins: parent.openPlugins, openMarket: parent.openMarket)
        self.page = page
        _account = State(initialValue: parent.account)
        // Suite management belongs to the default profile. A feature's local picker must
        // never turn into implicit permission to update that different profile.
        _profile = State(initialValue: parent.profile)
        _lastCompleted = State(initialValue: parent.transfer.completed)
        _storeID = State(initialValue: parent.storeID)
        _checked = State(initialValue: parent.checked)
        _plugins = State(initialValue: parent.plugins)
        _issues = State(initialValue: parent.issues)
        _pluginNotice = State(initialValue: parent.pluginNotice)
        _manager = State(initialValue: parent.manager)
    }

    private func push(_ next: Page, title: String) {
        guard let updateRouter, services.account?.id == account,
              updateRouter.navigation?.topViewController is SettingsPageController<InkBotDeploymentView>
        else { return }
        updateRouter.push(title, Self(parent: self, page: next))
    }

    private var suite: InkBotSuiteStatus { InkBotSuiteStatus(plugins: plugins) }
    private var phase: String { manager?.phase ?? "" }
    private var waiting: Bool { phase == "queued" || phase == "installing" }
    private var updateSummary: String? {
        switch phase {
        case "queued": return String(localized: "Waiting for idle")
        case "installing": return String(localized: "Updating…")
        case "restart": return String(localized: "Pending activation")
        case "failed": return String(localized: "Update failed")
        default: break
        }
        if suite.availableVersion != nil { return String(localized: "Update available") }
        if suite.pendingActivation { return String(localized: "Pending activation") }
        guard suite.isCurrent, pluginInventoryOK else { return nil }
        return String(localized: "Up to date")
    }

    var body: some View {
        ScrollViewReader { proxy in
            content.task {
                guard let reveal, !didReveal else { return }
                didReveal = true
                do {
                    try await Task.sleep(for: .milliseconds(350))
                    InkBotMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
                    revealed = reveal
                    try await Task.sleep(for: .seconds(1.4))
                } catch {}
                revealed = nil
            }
        }
        .task {
            history = readHistory()
            let changed = lastCompleted != transfer.completed
            lastCompleted = transfer.completed
            if page == .skills || page == .updates || checked == nil || visitedCatalog || changed || storeID != store.map({ ObjectIdentifier($0) }) {
                visitedCatalog = false
                await refresh(force: page == .updates && !waiting)
            }
            if page == .updates {
                markReviewed()
                if !suite.releaseKnown { lastKnownRelease = await InkBotReleaseFeed.lastKnown()?.suiteVersion }
                await monitorUpdates()
            } else if page == .feature("inkbot-proactive") {
                await readReminders()
            } else if page == .home && changed {
                await readManager()
            }
        }
        .onChange(of: transfer.completed) { _, _ in
            guard !busy, review == nil, pending == nil, plan == nil else { return }
            history = readHistory()
            guard lastCompleted != transfer.completed else { return }
            lastCompleted = transfer.completed
            Task {
                await refresh(keeping: result)
                if page == .home { await readManager() }
            }
        }
        .sheet(item: $plan, onDismiss: {
            guard let confirmed = confirmedPlan else { return }
            confirmedPlan = nil
            Task { await applyPlugin(confirmed.item, expected: confirmed.scope) }
        }) { proposal in
            PluginPlanReview(item: proposal.item, destination: destination) {
                confirmedPlan = proposal
                plan = nil
            }
        }
        .sheet(item: $review, onDismiss: {
            let expected = riskScope
            riskScope = nil
            let item = accepting
            accepting = nil
            guard let item, let expected else { return }
            Task { await applyPlugin(item, expected: expected) }
        }) { request in
            InkBotInstallReview(title: request.item.title, destination: destination,
                                report: request.report, summary: request.item.summary) {
                accepting = request.item
                review = nil
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .home: homeList
        case .updates: updateList
        case .skills: skillsWithActions
        case .diagnostics: moreList
        case .feature(let id): featureList(id)
        }
    }

    private var homeList: some View {
        List { Group {
            agentPicker
            recommendedSection
            Section {
                updateLink.accessibilityIdentifier("inkbot.deployment.updates")
            }
            Section {
                ForEach(InkBotPluginNames.ids, id: \.self) { id in
                    let item = plugins.first { $0.id == id }
                    if id != "inkbot-bridge" || (item?.state == "missing" || item?.state == "disabled") {
                        let title = InkBotPluginNames.title(id) ?? ""
                        NavRow(title: title, systemImage: Self.symbol(id), value: featureStatus(item)) {
                            if id == "inkbot-browser", let updateRouter, updateRouter.gatewaySettings?.configStore != nil,
                               item?.state != "missing", item?.state != "disabled", item?.state != "blocked" {
                                SettingsNavigator.openRoot(SettingsDestination.config("browser").storageKey, router: updateRouter)
                            } else {
                                push(.feature(id), title: title)
                            }
                        }
                        .accessibilityIdentifier("inkbot.extensions.action." + id)
                    }
                }
            } header: { Text("Extensions") }
            InkBotRoutesSection(services: services, profile: profile, writable: writable)
            Section {
                NavRow(title: String(localized: "Skills & Templates"), systemImage: "wand.and.stars") {
                    push(.skills, title: String(localized: "Skills & Templates"))
                }.accessibilityIdentifier("inkbot.deployment.skills")
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage().inkBotSettingsList(settingsPage: true)
        .refreshable { await recheck() }
        .sheet(item: $setupPlan, onDismiss: {
            guard let approved = approvedSetup else { return }
            approvedSetup = nil
            Task { await deployRecommended(approved) }
        }) { proposal in
            setupReview(proposal)
        }
    }

    // Mobile Link supplies the deployment API. Browser, reminders, screen sharing and
    // device permissions are separate opt-ins, not prerequisites for a new profile.
    private var bridge: InkBotPluginDeployment.Item? { plugins.first { $0.id == "inkbot-bridge" } }
    private static let generalPrompts = ["AGENTS.md", "SOUL.md"]
    private var setupSkills: [KitEntry] {
        entries.filter { $0.recommended && $0.token?.isEmpty == false && $0.sha256?.isEmpty == false }
    }
    private var setupGaps: [String] {
        guard currentScope != nil, currentScope?.storeID == storeID else {
            return [String(localized: "Make sure the gateway is connected; after switching accounts, reopen this page.")]
        }
        guard pluginInventoryOK, let bridge else { return [String(localized: "Check the plugin list again.")] }
        if let issue = issues[bridge.id] {
            let hint = bridge.service == .pendingActivation ? bridge.service.detail : issue.detail
            return [issue.description, hint].filter { !$0.isEmpty }
        }
        if bridge.state == "missing" || bridge.state == "disabled" {
            return [bridge.title + " · " + (featureStatus(bridge) ?? bridge.detail)]
        }
        guard bridge.service == .ready else {
            return [bridge.title + " · " + (bridge.detail.isEmpty ? String(localized: "Check again") : bridge.detail)]
        }
        guard catalogOK else { return [kitNotice.isEmpty ? String(localized: "Couldn’t load skills. Try again.") : kitNotice] }
        var gaps: [String] = []
        if !entries.contains(where: { $0.category == "skill" }) {
            gaps.append(String(localized: "No skills yet. Check for updates first."))
        } else if !setupSkills.isEmpty {
            gaps.append(String(localized: "Recommended skills to deploy: \(setupSkills.count)"))
        }
        let automatic = Set(setupSkills.map(\.id))
        let manual = entries.filter {
            $0.category == "skill" && !$0.custom && ($0.warning != nil || ($0.state != "current" && !automatic.contains($0.id)))
        }
        if !manual.isEmpty {
            let names = manual.map(\.title).joined(separator: ", ")
            gaps.append(String(localized: "Review manually in Skills & Templates: \(names)"))
        }
        let remaining = Self.generalPrompts.filter { !checkedPrompts.contains($0) }
        if !remaining.isEmpty {
            let names = remaining.joined(separator: ", ")
            gaps.append(promptBlockers.isEmpty && availablePromptIDs.isSuperset(of: remaining)
                ? String(localized: "Prompts to check: \(names)")
                : String(localized: "Check Mobile Link and review these templates manually: \(names)"))
        }
        return gaps
    }

    private var recommendedSection: some View {
        Section {
            if busy {
                ProgressView(stage.isEmpty ? String(localized: "Checking install state") : stage)
            } else {
                let gaps = setupGaps
                if gaps.isEmpty {
                    Label("Recommended setup is ready", systemImage: "checkmark.circle")
                } else {
                    ForEach(gaps.indices, id: \.self) { index in
                        Text(gaps[index]).font(Font.inkBot(.subheadline)).privacySensitive()
                    }
                }
                if !result.isEmpty { Text(result).font(Font.inkBot(.footnote)).privacySensitive() }
                if !allowsWrites { Text("A writable gateway connection is required for setup.") }
                if AddOnUpdate.shared.busy || PluginInstallState.running || waiting {
                    Text("A plugin is already installing; please wait.")
                }
                Button {
                    Task { await startRecommended() }
                } label: {
                    Label(gaps.isEmpty ? String(localized: "Check again") : String(localized: "Set up recommended features"), systemImage: "checklist")
                }.disabled(!writable || waiting || PluginInstallState.running)
                    .accessibilityIdentifier("inkbot.deployment.recommended")
            }
        } header: { Text("Recommended setup") } footer: {
            Text("Review Mobile Link, recommended skills and empty prompt files. Existing prompts, personal skills, memory and device permissions stay unchanged.")
        }
    }

    private func setupReview(_ proposal: RecommendedPlan) -> some View {
        NavigationStack {
            List {
                LabeledContent("Apply to", value: destination).privacySensitive()
                if !proposal.skills.isEmpty {
                    Section {
                        ForEach(proposal.skills) { file in Text(file.title) }
                    } header: { Text("Install & Update") } footer: {
                        Text("Original files are backed up before deployment. Skills do not automatically get third-party authorization or device permissions.")
                    }
                }
                ForEach(proposal.prompts) { file in
                    Section {
                        Text(verbatim: file.proposed).font(Font.inkBot(.footnote)).textSelection(.enabled).privacySensitive()
                    } header: { Text(verbatim: file.id) }
                }
            }
            .inkBotGroupedPage().inkBotSettingsList(settingsPage: true)
            .navigationTitle("Review deployment").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { setupPlan = nil } } }
            .safeAreaInset(edge: .bottom) {
                Button("Deploy \(proposal.skills.count + proposal.prompts.count) items") {
                    approvedSetup = proposal
                    setupPlan = nil
                }.inkBotProminentButtonStyle().padding().disabled(!writable || currentScope != proposal.scope)
            }
        }
    }

    private func startRecommended() async {
        guard writable, let expected = currentScope else { return }
        await refresh(force: true)
        guard writable, currentScope == expected, !Task.isCancelled, scenePhase == .active,
              pluginInventoryOK, let bridge, issues[bridge.id] == nil else { return }
        if bridge.state == "missing" || bridge.state == "disabled" {
            guard bridge.action != nil else {
                result = String(localized: "Check the release source and gateway permissions before installing Mobile Link.")
                return
            }
            await preparePlan(bridge)
        } else {
            await prepareRecommended(expected)
        }
    }

    private func applyPlugin(_ item: InkBotPluginDeployment.Item, expected: InkBotDeploymentScope) async {
        // Both the normal review and an explicit risk review resume here. A receipt
        // alone, a cancelled sheet or a pending restart must not advance setup.
        guard await apply(.plugin(item), expected: expected) == .verified,
              page == .home, item.id == "inkbot-bridge" else { return }
        await prepareRecommended(expected)
    }

    private func readPrompt(_ id: String, scope: InkBotDeploymentScope, origin: CapabilitiesStore) async throws -> InkBotPromptSnapshot {
        guard currentScope == scope, same(origin), Self.generalPrompts.contains(id),
              availablePromptIDs.contains(id) else { throw URLError(.badServerResponse) }
        let data = try await PagesREST.send(origin.client, "GET", AppPagesPath.deploymentPrompt,
            query: query + [.init(name: "template", value: id)], timeout: 30)
        let snapshot = try JSONDecoder().decode(InkBotPromptSnapshot.self, from: data)
        guard currentScope == scope, same(origin), snapshot.profile == scope.profileID,
              snapshot.id == id, !snapshot.isMemory, !snapshot.digest.isEmpty else { throw URLError(.cannotParseResponse) }
        return snapshot
    }

    private func prepareRecommended(_ scope: InkBotDeploymentScope) async {
        guard currentScope == scope, writable, let origin = store, bridge?.service == .ready, catalogOK else { return }
        stage = String(localized: "Checking the current profile and template")
        defer { stage = "" }
        var prompts: [RecommendedPlan.Prompt] = []
        for id in Self.generalPrompts {
            guard currentScope == scope, scenePhase == .active, !Task.isCancelled else { return }
            do {
                let snapshot = try await readPrompt(id, scope: scope, origin: origin)
                if !snapshot.current.isEmpty {
                    checkedPrompts.insert(id)
                } else if let text = snapshot.target(.apply), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    prompts.append(.init(id: id, digest: snapshot.digest, proposed: text))
                } else { promptBlockers.insert(id) }
            } catch { promptBlockers.insert(id) }
        }
        guard currentScope == scope, scenePhase == .active, !Task.isCancelled else { return }
        let skills = setupSkills
        if !skills.isEmpty || !prompts.isEmpty {
            setupPlan = RecommendedPlan(scope: scope, skills: skills, prompts: prompts)
        }
    }

    private func deployRecommended(_ proposal: RecommendedPlan) async {
        let scope = proposal.scope
        guard currentScope == scope, writable, scenePhase == .active, let origin = store,
              catalogOK, bridge?.service == .ready else {
            result = String(localized: "The target or update state changed; check again first.")
            return
        }
        if !proposal.skills.isEmpty {
            let preserved = checkedPrompts
            let blockers = promptBlockers
            guard await apply(.files(proposal.skills, restore: false), expected: scope) == .verified,
                  currentScope == scope, bridge?.service == .ready else { return }
            checkedPrompts = preserved
            promptBlockers = blockers
        }
        guard !proposal.prompts.isEmpty else { return }
        guard writable, transfer.scope == nil, !PluginInstallState.running else {
            result = String(localized: "The target or update state changed; check again first.")
            return
        }
        PluginInstallState.running = true
        ownsTransfer = true
        transfer.scope = historyKey
        transfer.operation = String(localized: "Merge template")
        stage = String(localized: "Verifying and saving")
        transfer.step = stage
        defer {
            stage = ""
            PluginInstallState.running = false
            transfer.end()
            lastCompleted = transfer.completed
            ownsTransfer = false
        }
        for file in proposal.prompts {
            do {
                let before = try await readPrompt(file.id, scope: scope, origin: origin)
                guard scenePhase == .active, !Task.isCancelled, allowsWrites, !AddOnUpdate.shared.busy,
                      before.current.isEmpty, before.digest == file.digest, before.target(.apply) == file.proposed,
                      let body = before.request(.apply, memoryConfirmed: false) else {
                    result = String(localized: "The target or update state changed; check again first.")
                    return
                }
                let data = try await PagesREST.send(origin.client, "POST", AppPagesPath.deploymentPrompt,
                    query: query, json: body, timeout: 60)
                let receipt = try JSONDecoder().decode(InkBotPromptSnapshot.self, from: data)
                let after = try await readPrompt(file.id, scope: scope, origin: origin)
                guard receipt.profile == scope.profileID, receipt.id == file.id, receipt.current == file.proposed,
                      after.current == file.proposed, after.canRestore, after.restoreContent == before.current else {
                    throw URLError(.cannotParseResponse)
                }
                checkedPrompts.insert(file.id)
                record(operation: transfer.operation, count: 1, acknowledged: true, outcome: String(localized: "Read back"))
            } catch {
                guard currentScope == scope else { clear(); return }
                promptBlockers.insert(file.id)
                result = String(localized: "Template write to verify; please read again")
                record(operation: transfer.operation, count: 1, acknowledged: false, outcome: String(localized: "To verify"))
                return
            }
        }
        result = String(localized: "Templates verified. Start a new conversation to use them.")
    }

    private func failureDetail(_ error: Error) -> String {
        PageStates.scrubbed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
    }

    private var updateList: some View {
        List { Group {
            Section {
                VStack(spacing: dp(8)) {
                    Image("AppIcon-Preview").resizable().scaledToFit()
                        .frame(width: dp(66), height: dp(66))
                        .clipShape(RoundedRectangle(cornerRadius: dp(16), style: .continuous))
                        .accessibilityHidden(true)
                    Text("InkBot Extensions").font(Font.inkBot(.title3, weight: .semibold))
                    if let version = manager?.version ?? suite.installedVersion {
                        Text(verbatim: version).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    }
                    if busy {
                        ProgressView().accessibilityLabel(stage)
                    } else if !result.isEmpty {
                        Text(result).foregroundStyle(Color.inkBotLabel2)
                    } else if let status = manager?.message ?? updateSummary {
                        Text(status).foregroundStyle(Color.inkBotLabel2)
                    } else if !suite.releaseKnown, let lastKnownRelease {
                        Text("Last known release: \(lastKnownRelease)").foregroundStyle(Color.inkBotLabel2)
                    } else if checked != nil, !suite.releaseKnown {
                        Text("Unable to check for updates").foregroundStyle(Color.inkBotLabel2)
                    }
                }
                .font(Font.inkBot(.subheadline))
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, dp(12))
            }.listRowBackground(Color.clear)
            if profile != "default", bots.contains(where: { $0.id == "default" }), suite.availableVersion != nil {
                agentPicker
            }
            updateAction
            if let app = services as? AppModel, let updateRouter, CapabilitiesHubView.canUpdatePlugins(app) {
                PluginUpdateControls(app: app, router: updateRouter, revealed: revealed,
                                     recheck: { Task { await recheck() } }, checking: busy || waiting)
                    .disabled(transfer.scope != nil || ownsTransfer)
            } else {
                Section { retryRow }
            }
            Section {
                NavRow(title: String(localized: "Advanced"), systemImage: "slider.horizontal.3") {
                    push(.diagnostics, title: String(localized: "Advanced"))
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage().inkBotSettingsList(settingsPage: true)
        .refreshable { await recheck() }
        .alert("Update InkBot Extensions?", isPresented: $confirmingUpdate) {
            Button("Cancel", role: .cancel) { updateIntent = nil }
            Button("Continue") {
                guard let intent = updateIntent else { return }
                updateIntent = nil
                Task { await submitUpdate(intent) }
            }
        } message: {
            Text("\(destination)\n\nThis updates all InkBot extensions on this gateway. Active tasks will not be interrupted.")
        }
    }

    private var latestTag: String? {
        guard let version = suite.availableVersion else { return nil }
        return plugins.compactMap(\.releaseTag).first { InkBotReleaseFeed.bundleVersion($0) == version }
    }

    @ViewBuilder private var updateAction: some View {
        if waiting {
            if phase == "queued", manager?.available == true, profile == "default" {
                Section {
                    Button("Cancel scheduled update", role: .cancel) {
                        guard let scope = currentScope else { return }
                        Task { await submitUpdate(UpdateIntent(scope: scope, tag: nil, whenIdle: true)) }
                    }.disabled(!writable)
                }
            }
        } else if phase != "restart", let version = suite.availableVersion, let tag = latestTag {
            Section {
                if manager?.available == true, profile == "default", allowsWrites {
                    Button("Update Now") { confirm(tag: tag, whenIdle: false) }
                        .disabled(!writable || manager?.busy == true)
                        .accessibilityIdentifier("inkbot.extensions.updateNow")
                    Button("Update When Idle") { confirm(tag: tag, whenIdle: true) }
                        .disabled(!writable)
                        .accessibilityIdentifier("inkbot.extensions.updateWhenIdle")
                } else if !busy && managementChecked {
                    Text("Update the extension package on the host after tasks finish.")
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
                if let url = InkBotReleaseFeed.releaseURL(for: tag) {
                    Link(destination: url) { Label("Release notes", systemImage: "arrow.up.right.square") }
                }
            } header: { Text(verbatim: "InkBot " + version).textCase(nil) }
        }
    }

    private struct UpdateIntent {
        let scope: InkBotDeploymentScope
        let tag: String?
        let whenIdle: Bool
    }

    private func confirm(tag: String, whenIdle: Bool) {
        guard writable, let scope = currentScope, manager?.available == true else { return }
        updateIntent = UpdateIntent(scope: scope, tag: tag, whenIdle: whenIdle)
        confirmingUpdate = true
    }

    private func submitUpdate(_ intent: UpdateIntent) async {
        guard writable, currentScope == intent.scope, profile == "default", let store,
              manager?.available == true, transfer.scope == nil, !PluginInstallState.running else { return }
        if let tag = intent.tag {
            guard tag == latestTag, !waiting else { return }
        } else if phase != "queued" { return }
        PluginInstallState.running = true
        transfer.scope = historyKey
        ownsTransfer = true
        transfer.operation = String(localized: "Software Update")
        stage = String(localized: "Updating…")
        transfer.step = stage
        result = ""
        defer {
            stage = ""
            PluginInstallState.running = false
            transfer.end()
            lastCompleted = transfer.completed
            ownsTransfer = false
        }
        let api = InkBotSuiteManager(client: store.client, profile: profile)
        do {
            let status: InkBotSuiteManager.Status
            if let tag = intent.tag {
                status = try await api.install(tag: tag, whenIdle: intent.whenIdle)
            } else {
                guard let manager else { return }
                status = try await api.cancel(manager)
            }
            guard currentScope == intent.scope else { clear(); return }
            manager = status
            result = status.message ?? ""
            if status.phase == "current" {
                stage = ""
                await refresh(force: true)
            }
        } catch {
            guard currentScope == intent.scope else { clear(); return }
            result = (error as? InkBotSuiteManager.Failure)?.errorDescription
                ?? String(localized: "Check update status before trying again.")
            if let latest = try? await api.status(), currentScope == intent.scope {
                manager = latest
                if waiting { result = "" }
            }
        }
    }

    private func readManager() async {
        guard let scope = currentScope, profile == "default", let store else {
            manager = nil
            managementChecked = true
            return
        }
        let status = try? await InkBotSuiteManager(client: store.client, profile: profile).status()
        guard currentScope == scope, !Task.isCancelled, !ownsTransfer else { return }
        managementChecked = true
        if status != nil || !waiting { manager = status }
    }

    private func monitorUpdates() async {
        await readManager()
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(waiting ? 5 : 15)) } catch { return }
            let monitor = waiting || phase == "restart"
            guard !busy, monitor || (manager?.busy == true && suite.availableVersion != nil) else { continue }
            await readManager()
            if monitor && !waiting && phase != "restart" && manager != nil {
                await refresh(force: true)
                result = manager?.message ?? ""
            }
        }
    }

    private var retryRow: some View {
        Button { Task { await recheck() } } label: {
            HStack {
                SettingsRowLabel(title: String(localized: "Check for updates"), systemImage: "arrow.clockwise")
                if busy { ProgressView().controlSize(.small) }
            }
        }.disabled(busy || waiting).accessibilityIdentifier("inkbot.deployment.recheck")
    }

    private var skillsWithActions: some View {
        skillsList
        .alert("Confirm \(pending?.change.verb ?? "Action")", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { proposal in
            Button("Cancel", role: .cancel) {}
            Button(proposal.change.verb) {
                Task { _ = await apply(proposal.change, expected: proposal.scope) }
            }
        } message: { proposal in
            Text("\(destination)\n\n\(proposal.change.summary)")
        }
        .sheet(item: $prompt, onDismiss: {
            if !busy { Task { await refresh() } }
        }) { item in
            InkBotPromptDeploymentView(services: services, profile: profile, templateID: item.id, title: item.category == "memory" ? String(localized: "Hermes Native Memory") : item.title) { operation, success in
                record(operation: operation, count: 1, acknowledged: success, outcome: success ? String(localized: "Read back") : String(localized: "To verify"))
            }
        }
        .sheet(isPresented: $reviewingSkills, onDismiss: {
            let files = confirmedSkills
            confirmedSkills = []
            let expected = skillsScope
            skillsScope = nil
            if !files.isEmpty, let expected { Task { _ = await apply(.files(files, restore: false), expected: expected) } }
        }) {
            SkillReview(files: chosen, destination: destination) { approved in
                confirmedSkills = approved
                reviewingSkills = false
            }
        }
        .sheet(item: $preview) { page in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let diff = page.diff, !diff.isEmpty {
                            Text("Differences from the new version").font(Font.inkBot(.headline))
                            Text(verbatim: diff).font(Font.inkBotMono(.footnote)).privacySensitive()
                            Divider()
                            Text("New version in full").font(Font.inkBot(.headline))
                        }
                        Text(verbatim: page.content).font(Font.inkBot(.body))
                    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { preview = nil } }
            }
        }
    }

    private var skillsList: some View {
        List { Group {
            agentPicker
            if !result.isEmpty { Section { Text(result).foregroundStyle(Color.inkBotLabel2) } }
            if !entries.isEmpty {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.inkBotLabel2)
                        TextField("Search skills, templates or memory", text: $filter)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !filter.isEmpty {
                            Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("Clear search").buttonStyle(.borderless)
                        }
                    }
                    if filter.isEmpty && !recommended.isEmpty {
                        Button {
                            if recommended.isSubset(of: selected) { selected.subtract(recommended) }
                            else { selected.formUnion(recommended) }
                        } label: {
                            Label(recommended.isSubset(of: selected) ? String(localized: "Deselect recommended") : String(localized: "Select recommended skills (\(recommended.count))"),
                                  systemImage: "checklist")
                        }.disabled(!writable)
                    }
                    if filter.isEmpty && unmodified.count > recommended.count {
                        Button {
                            if unmodified.isSubset(of: selected) { selected.subtract(unmodified) }
                            else { selected.formUnion(unmodified) }
                        } label: {
                            Label(unmodified.isSubset(of: selected) ? String(localized: "Deselect unchanged") : String(localized: "Select all unchanged skills (including dependency warnings)"),
                                  systemImage: "checkmark.circle")
                        }.disabled(!writable)
                    }
                    if !filter.isEmpty && !String(localized: "Hermes Native Memory").localizedCaseInsensitiveContains(filter) && !entries.contains(where: { matches($0) }) {
                        ContentUnavailableView.search(text: filter)
                    }
                } header: {
                    HStack {
                        Text("Skills & Templates")
                        Spacer()
                        if let packVersion { Text(verbatim: packVersion).textCase(nil) }
                    }
                }
                group("skill", String(localized: "Skills"), "square.grid.2x2")
                group("prompt", String(localized: "Prompts & Identity"), "text.alignleft")
                if let item = entries.first(where: { $0.id == "MEMORY.md" && supportsPrompt($0) }),
                   String(localized: "Hermes Native Memory").localizedCaseInsensitiveContains(filter) || filter.isEmpty ||
                    entries.contains(where: { $0.category == "memory" && matches($0) }) {
                    Section {
                        NavRow(title: String(localized: "Hermes Native Memory"), systemImage: "book.closed") { prompt = item }
                            .disabled(busy)
                    } footer: {
                        Text("Add or change a memory; it takes effect in new sessions.")
                    }
                } else if availablePromptIDs.contains("MEMORY.md") == false && filter.isEmpty {
                    Section { Text("Update Mobile Link to manage memory.").font(Font.inkBot(.footnote)) }
                }
            }
            if entries.isEmpty && !busy {
                Section {
                    Text(kitNotice.isEmpty ? String(localized: "No skills yet. Check for updates first.") : kitNotice)
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar() }
        .refreshable { await recheck() }
    }

    private var moreList: some View {
        List { Group {
            Section {
                LabeledContent("Gateway", value: services.account?.label ?? "—").privacySensitive()
                if let checked { LabeledContent("Last checked", value: checked.formatted(date: .abbreviated, time: .shortened)) }
                Link(destination: InkBotReleaseFeed.releaseURL) {
                    Label("Release notes", systemImage: "arrow.up.right.square")
                }
            }
            if !pluginNotice.isEmpty || !issues.isEmpty {
                Section("Diagnostics") {
                    if !pluginNotice.isEmpty { Text(pluginNotice).textSelection(.enabled) }
                    ForEach(plugins) { item in
                        if let issue = issues[item.id] {
                            DisclosureGroup(item.title) { Text(issue.detail).textSelection(.enabled) }
                        }
                    }
                }.font(Font.inkBot(.footnote)).privacySensitive()
            }
            pluginSection
            if !history.isEmpty { historySection }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
    }

    @ViewBuilder private func actionBar() -> some View {
        if busy || !chosen.isEmpty {
            let controls = HStack(spacing: 12) {
                if busy {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 4) {
                        if transfer.scope == historyKey {
                            Text(transfer.operation).font(Font.inkBot(.subheadline, weight: .semibold))
                        }
                        Text(verbatim: !stage.isEmpty ? stage : (transfer.scope == historyKey ? transfer.step : String(localized: "Another extension operation is in progress")))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).accessibilityAddTraits(.updatesFrequently)
                    }
                    Spacer(minLength: 0)
                } else {
                    Button("Clear") { selected.removeAll() }
                    Spacer()
                    Button("Review \(chosen.count) selected") {
                        skillsScope = currentScope
                        reviewingSkills = true
                    }
                        .inkBotProminentButtonStyle().disabled(!writable || shouldRecheckSkills)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            controls.padding().background(.regularMaterial)
        }
    }

    @ViewBuilder private var agentPicker: some View {
        if bots.count > 1 {
            Section {
                Picker(selection: Binding(get: { profile }, set: { next in
                    guard !busy, !waiting, profile != next else { return }
                    profile = next
                    clear()
                    history = readHistory()
                    Task {
                        await refresh()
                        if page == .feature("inkbot-proactive") { await readReminders() }
                        if page == .updates { await readManager() }
                    }
                })) {
                    ForEach(bots, id: \.id) { bot in Text(bot.name).tag(bot.id) }
                    if !bots.contains(where: { $0.id == profile }) { Text(profile).tag(profile) }
                } label: {
                    SettingsRowLabel(title: String(localized: "Agent"), systemImage: "person.crop.circle")
                }
                .disabled(busy || waiting || plan != nil || review != nil)
                .accessibilityIdentifier("inkbot.deployment.target")
            }
        }
    }

    private func featureStatus(_ item: InkBotPluginDeployment.Item?) -> String? {
        guard let item else { return nil }
        switch item.state {
        case "missing": return String(localized: "Not installed")
        case "disabled": return String(localized: "Not enabled")
        default: return item.service.label
        }
    }

    private func featureList(_ id: String) -> some View {
        List { Group {
            agentPicker
            if let item = plugins.first(where: { $0.id == id }) {
                if let issue = issues[id] {
                    Section {
                        Text(issue.description)
                        Button("Check again") { Task { await recheck() } }.disabled(busy)
                    }
                } else if item.state == "missing" || item.state == "disabled" {
                    Section {
                        if let title = item.action {
                            Button(title) { Task { await preparePlan(item) } }.disabled(!writable)
                        } else {
                            updateLink
                        }
                    } footer: { Text(item.purpose) }
                } else if id == "inkbot-proactive" && (item.service == .ready || item.service == .off) {
                    remindersControl
                } else {
                    Section {
                        if id == "inkbot-screen" {
                            LabeledContent("Screen Sharing", value: item.service == .ready ? String(localized: "On") :
                                (item.service.label ?? String(localized: "Temporarily unavailable")))
                        }
                        if item.service == .incompatible || item.service == .pendingActivation || item.state == "update" {
                            updateLink
                        } else if id != "inkbot-screen" || item.service == .unavailable || item.service == .unknown {
                            Button("Check again") { Task { await recheck() } }.disabled(busy)
                        }
                    } footer: {
                        if id == "inkbot-screen", item.service == .off || item.service == .ready {
                            Text("Manage screen sharing and control on your Mac.")
                        } else if !item.service.detail.isEmpty {
                            Text(item.service.detail)
                        }
                    }
                }
            } else if busy {
                Section { ProgressView() }
            } else {
                Section {
                    Button("Check again") { Task { await recheck() } }
                } footer: { Text("Temporarily unavailable") }
            }
            if !result.isEmpty { Section { Text(result).foregroundStyle(Color.inkBotLabel2) } }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage().inkBotSettingsList(settingsPage: true)
        .refreshable { await recheck() }
    }

    private var updateLink: some View {
        NavRow(title: String(localized: "Software Update"), systemImage: "arrow.triangle.2.circlepath", value: updateSummary) {
            push(.updates, title: String(localized: "Software Update"))
        }
    }

    @ViewBuilder private var remindersControl: some View {
        Section {
            if let enabled = remindersEnabled {
                Toggle(isOn: Binding(get: { enabled }, set: { value in
                    Task { await saveReminders(value) }
                })) {
                    SettingsRowLabel(title: String(localized: "Proactive Reminders"), systemImage: "bell")
                }.disabled(!writable || savingReminders)
                .accessibilityIdentifier("inkbot.extensions.reminders")
            } else if busy || loadingReminders {
                ProgressView()
            } else if reminderLookupFailed {
                Button("Check again") { Task { await recheck() } }
            } else {
                updateLink
            }
        } footer: {
            if remindersEnabled != nil {
                Text("Your agent can send reminders and briefings.")
            } else if !busy && !loadingReminders && !reminderLookupFailed {
                Text("Update InkBot Extensions to manage reminders here.")
            }
        }
    }

    private func readReminders() async {
        guard let scope = currentScope, let store, !loadingReminders,
              plugins.contains(where: { $0.id == "inkbot-proactive" && $0.state != "disabled" && ($0.service == .ready || $0.service == .off) })
        else { return }
        reminderLookupFailed = false
        loadingReminders = true
        defer { loadingReminders = false }
        let params = [URLQueryItem(name: "profile", value: scope.profileID), URLQueryItem(name: "health", value: "true")]
        do {
            let data = try await PagesREST.json(store.client, "GET", AppPagesPath.pluginEndpoint("inkbot-proactive", "status"),
                                                 query: params, timeout: 8)
            guard currentScope == scope else { return }
            guard data["profile"]?.string == scope.profileID, data["plugin"]?.string == "inkbot-proactive",
                  data["activation"]?.string == "current", data["ok"]?.bool == true else {
                remindersEnabled = nil
                return
            }
            remindersEnabled = data["enabled"]?.bool
        } catch {
            guard currentScope == scope, !Task.isCancelled else { return }
            reminderLookupFailed = true
            remindersEnabled = nil
            result = String(localized: "Reminders are temporarily unavailable.")
        }
    }

    private func saveReminders(_ enabled: Bool) async {
        guard writable, !savingReminders, !loadingReminders, let store, let scope = currentScope,
              let previous = remindersEnabled, enabled != previous else { return }
        savingReminders = true
        remindersEnabled = enabled
        result = ""
        defer {
            savingReminders = false
            transfer.completed = UUID()
            lastCompleted = transfer.completed
        }
        do {
            let data = try await PagesREST.json(store.client, "PATCH", AppPagesPath.pluginEndpoint("inkbot-proactive", "settings"),
                query: [URLQueryItem(name: "profile", value: scope.profileID)],
                json: ["enabled": .bool(enabled), "expected_profile": .string(scope.profileID)], timeout: 15)
            guard currentScope == scope else { return }
            guard data["profile"]?.string == scope.profileID, data["ok"]?.bool == true,
                  data["status"]?["enabled"]?.bool == enabled else { throw URLError(.badServerResponse) }
            remindersEnabled = enabled
        } catch {
            guard currentScope == scope else { return }
            remindersEnabled = previous
            await readReminders()
            if remindersEnabled != enabled { result = String(localized: "Couldn’t confirm the change. Try again.") }
        }
    }

    // Prepare exactly the reviewed version. A failure here precedes any write.
    private func preparePlan(_ item: InkBotPluginDeployment.Item) async {
        guard writable, let scope = currentScope, let origin = store, plugins.contains(item),
              issues[item.id] == nil, item.action != nil, !item.requiresManualUpdate else { return }
        stage = String(localized: "Checking source and permissions")
        defer { stage = "" }
        do {
            let prepared = try await InkBotPluginDeployment(client: origin.client, profile: scope.profileID).prepare(item)
            guard scope == currentScope else { clear(); return }
            plan = PluginPlan(scope: scope, item: prepared)
        } catch {
            guard scope == currentScope else { clear(); return }
            issues[item.id] = PluginIssue(description: String(localized: "Check failed"), detail: failureDetail(error), requiresReadBack: false)
        }
    }

    private var historySection: some View {
        Section {
            DisclosureGroup {
                ForEach(history, id: \.date) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(row.operation + (row.count > 1 ? String(localized: " · \(row.count) items") : ""), value: row.outcome ?? (row.acknowledged ? String(localized: "Receipt received") : String(localized: "To verify")))
                        Text(row.date.formatted(date: .abbreviated, time: .standard)).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
                Text("Only the last 20 plugin and skill operations on this device are recorded. A receipt does not mean the service is live.")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                Button("Clear local records", role: .destructive) {
                    UserDefaults.standard.removeObject(forKey: historyKey)
                    history = []
                }.disabled(busy)
            } label: {
                Label("Install & Update History", systemImage: "clock.arrow.circlepath")
            }
        }
    }

    private var pluginSection: some View {
        Group {
            Section {
                if !DeviceWord.isMac, updateRouter != nil, CapabilitiesHubView.canUpdatePlugins(services as? AppModel) {
                    NavRow(title: String(localized: "Check third-party plugins"), systemImage: "arrow.triangle.2.circlepath") {
                        guard let app = services as? AppModel, let updateRouter, currentScope != nil else { return }
                        PluginUpdateFlow.shared.run(model: app, from: updateRouter.presenter)
                    }.disabled(busy || AddOnUpdate.shared.busy)
                }
                NavRow(title: String(localized: "Browse the plugin marketplace"), systemImage: "square.grid.2x2") {
                    visitedCatalog = true
                    openMarket(profile)
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.market")
                NavRow(title: String(localized: "Manage all plugins"), systemImage: "puzzlepiece.extension") {
                    visitedCatalog = true
                    openPlugins(profile)
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.installed")
            }
        }
    }

    private static func symbol(_ id: String) -> String {
        switch id {
        case "inkbot-bridge": "link"
        case "inkbot-browser": "safari"
        case "inkbot-proactive": "bell"
        default: "desktopcomputer"
        }
    }

    private func heading(_ title: String, _ state: String, category: String, recommended: Bool = false) -> some View {
        let labels = ["missing": String(localized: "Not installed"), "update": String(localized: "Update available"), "current": category == "plugin" ? String(localized: "Verified") : String(localized: "Installed"),
                      "disabled": String(localized: "Not enabled"), "restart": String(localized: "Needs re-check"), "modified": String(localized: "Customized"), "blocked": String(localized: "Restricted"),
                      "readonly": String(localized: "Read-only"), "preview": String(localized: "View & manage")]
        return InkBotResponsiveRow(spacing: dp(8), verticalSpacing: dp(4)) {
            Text(title)
                .font(Font.inkBot(.body, weight: .medium))
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.leading)
        } trailing: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: dp(6)) {
                    deploymentStatus(labels[state], state: state, recommended: recommended)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: dp(4)) {
                    deploymentStatus(labels[state], state: state, recommended: recommended)
                }
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func deploymentStatus(_ label: String?, state: String, recommended: Bool) -> some View {
        if recommended {
            Text("Recommended")
                .font(Font.inkBot(.caption, weight: .semibold))
                .foregroundStyle(Color.inkBotTintText)
                .padding(.horizontal, dp(6)).padding(.vertical, dp(2))
                .background(Color.inkBotTint.opacity(0.12), in: RoundedRectangle(cornerRadius: dp(6), style: .continuous))
        }
        Text(label ?? String(localized: "To verify"))
            .font(Font.inkBot(.footnote, weight: .medium))
            .foregroundStyle(state == "current" ? Color.inkBotGreen : state == "update" ? Color.inkBotTintText : Color.inkBotLabel2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func matches(_ item: KitEntry) -> Bool {
        filter.isEmpty || item.title.localizedCaseInsensitiveContains(filter) || item.id.localizedCaseInsensitiveContains(filter)
    }

    private func categorySummary(_ items: [KitEntry]) -> String {
        if items.first?.category == "skill" {
            let installed = items.filter { $0.installedSha256 != nil || $0.installedVersion != nil || ["current", "update"].contains($0.state) }.count
            return String(localized: "Installed \(installed)/\(items.count)")
        }
        let previews = items.filter { supportsPrompt($0) }.count
        return previews == items.count ? String(localized: "\(previews) manageable") : String(localized: "\(previews) manageable · Update Mobile Link to manage the other \(items.count - previews)")
    }

    @ViewBuilder private func group(_ key: String, _ title: String, _ icon: String) -> some View {
        let items = entries.filter { $0.category == key && matches($0) }
        // 24 of the 28 bundled skills are not adapted yet: keep them out of the way until asked for, unless a
        // search is narrowing the list. A filter shows every match so search never hides one.
        let foldsBlocked = key == "skill" && filter.isEmpty
        let shown = foldsBlocked ? items.filter { $0.state != "blocked" } : items
        let blocked = foldsBlocked ? items.filter { $0.state == "blocked" } : []
        if !items.isEmpty {
            Section {
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(key) || !filter.isEmpty }, set: { show in
                    if show { expanded.insert(key) } else { expanded.remove(key) }
                })) {
                    ForEach(shown) { item in entryRow(item) }
                    if !blocked.isEmpty {
                        DisclosureGroup(String(localized: "Other skills not yet supported (\(blocked.count))")) {
                            ForEach(blocked) { item in entryRow(item) }
                        }
                    }
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title)
                            Text(categorySummary(items)).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                        }
                    } icon: { Image(systemName: icon) }
                }
            }
        }
    }

    private func entryRow(_ item: KitEntry) -> some View {
        let state = item.category == "skill" ? item.state : (supportsPrompt(item) ? "preview" : "readonly")
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard let origin = store, same(origin), ObjectIdentifier(origin) == storeID, verifiedProfile == profile else {
                    result = String(localized: "The connection changed; check again before opening.")
                    return
                }
                if supportsPrompt(item) { prompt = item }
                else { Task { await open(item) } }
            } label: { heading(item.title, state, category: item.category, recommended: item.category == "skill" && recommended.contains(item.id)) }
                .buttonStyle(.plain).disabled(busy)
            if let version = item.version {
                let label = item.installedVersion.map { $0 == version ? String(localized: "Version \($0)") : "\($0) → \(version)" } ?? String(localized: "Version \(version)")
                Text(label).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
            }
            if let warning = item.warning {
                Label(warning, systemImage: "exclamationmark.triangle").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
            if !supportsPrompt(item) { Text(item.detail).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
            HStack {
                if item.installable {
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        let on = selected.contains(item.id)
                        Label(on ? String(localized: "Selected") : (item.custom ? String(localized: "Review overwrite") : String(localized: "Select to deploy")), systemImage: on ? "checkmark.circle.fill" : "circle")
                    }
                }
                if item.canRestore == true && item.category == "skill" {
                    Button("Restore previous version") {
                        guard let scope = currentScope else { return }
                        pending = ScopedKitChange(change: .files([item], restore: true), scope: scope)
                    }
                }
            }.buttonStyle(.borderless).disabled(!writable || shouldRecheckSkills)
        }.padding(.vertical, 4)
    }

    private func clear() {
        setupPlan = nil; approvedSetup = nil; checkedPrompts = []; promptBlockers = []
        plugins = []; entries = []; selected = []; checked = nil; verifiedProfile = nil
        pluginNotice = ""; kitNotice = ""; result = ""; filter = ""
        manager = nil; managementChecked = false; remindersEnabled = nil
        issues.removeAll(); plan = nil; confirmedPlan = nil; shouldRecheckSkills = false; riskScope = nil
        pending = nil; preview = nil; prompt = nil; review = nil; accepting = nil; promptIDs = []; packVersion = nil
    }

    private func same(_ origin: CapabilitiesStore) -> Bool {
        store === origin && services.account?.id == account && account != nil
            && origin.client.account.id == account && services.connection == .ready
    }

    private func markReviewed() {
        let visible = updateRouter?.navigation?.visibleViewController is SettingsPageController<InkBotDeploymentView>
        guard page == .updates, let account, currentScope != nil, !Task.isCancelled, visible || updateRouter == nil else { return }
        let known = plugins.filter {
            $0.releaseKnown && !["unavailable", "blocked"].contains($0.state) && issues[$0.id] == nil
        }
        PluginUpdateReminder.shared.reviewed(account: account, profile: profile, items: known)
    }

    private func recheck() async {
        guard !busy, !waiting else { return }
        await refresh(force: true)
        if page == .updates {
            await readManager()
            if !suite.releaseKnown { lastKnownRelease = await InkBotReleaseFeed.lastKnown()?.suiteVersion }
        }
        if page == .feature("inkbot-proactive") { await readReminders() }
    }

    private func refresh(keeping message: String = "", force: Bool = false) async {
        guard !busy, !reviewingSkills, prompt == nil, preview == nil, review == nil, pending == nil, plan == nil, setupPlan == nil, !confirmingUpdate else { return }
        guard let origin = store, same(origin) else {
            clear()
            result = String(localized: "Make sure the gateway is connected; after switching accounts, reopen this page.")
            return
        }
        let previousSelection = storeID == ObjectIdentifier(origin) && message.isEmpty ? selected : []
        storeID = ObjectIdentifier(origin)
        stage = ownsTransfer ? String(localized: "Checking install state") : String(localized: "Checking plugins and updates")
        defer { stage = "" }
        result = ownsTransfer ? "" : message
        let target = profile
        do {
            var checks = InkBotPluginDeployment(client: origin.client, profile: target)
            // Opening the features list must never wait for an external release server.
            if !force && (page == .home || page == .skills) {
                checks.releaseFeed = { _ in await InkBotReleaseFeed.recent() }
            }
            let inventory = try await checks.check(force: force)
            guard same(origin), target == profile else { clear(); return }
            plugins = inventory
            pluginNotice = ""
            if force && !ownsTransfer {
                for item in inventory where item.state != "unavailable" && item.releaseKnown {
                    issues[item.id] = nil
                }
            }
            markReviewed()
        } catch {
            guard same(origin), target == profile else { clear(); return }
            if Task.isCancelled { return }
            pluginNotice = failureDetail(error)
            plugins = []
        }
        if page == .home {
            checkedPrompts = []; promptBlockers = []
            if bridge?.service != .ready { entries = []; verifiedProfile = nil; promptIDs = [] }
        }
        guard page == .skills || ownsTransfer || (page == .home && bridge?.service == .ready) else {
            checked = Date()
            return
        }
        entries = []; selected.removeAll(); verifiedProfile = nil
        promptIDs = []; packVersion = nil
        stage = String(localized: "Reading skills and prompts")
        do {
            let data = try await PagesREST.send(origin.client, "GET", path, query: query)
            let catalog = try JSONDecoder().decode(KitInventory.self, from: data)
            guard catalog.profile == target, Set(catalog.items.map(\.id)).count == catalog.items.count else {
                throw URLError(.cannotParseResponse)
            }
            verifiedProfile = catalog.profile
            packVersion = catalog.packVersion
            promptIDs = Set(catalog.promptIDs ?? [])
            entries = catalog.items.sorted { lhs, rhs in
                if lhs.installable != rhs.installable { return lhs.installable }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            selected = previousSelection.intersection(eligible.map(\.id))
            kitNotice = ""
        } catch let http as HTTPError where http.status == 404 {
            kitNotice = String(localized: "Update InkBot Extensions to manage skills here.")
        } catch { kitNotice = String(localized: "Couldn’t load skills. Try again.") }
        guard same(origin), target == profile else { clear(); result = String(localized: "The connection changed; please check again."); return }
        if force && catalogOK && !ownsTransfer { shouldRecheckSkills = false }
        checked = Date()
    }

    private func open(_ entry: KitEntry) async {
        guard !busy, let origin = store, same(origin), entries.contains(entry) else { return }
        stage = String(localized: "Reading \(entry.title)")
        defer { stage = "" }
        do {
            let data = try await PagesREST.send(origin.client, "GET", path,
                query: query + [URLQueryItem(name: "preview", value: entry.id)])
            guard same(origin) else { clear(); return }
            preview = try JSONDecoder().decode(KitPreview.self, from: data)
        } catch { result = String(localized: "Preview failed. \(PagesREST.reason(error))") }
    }

    @discardableResult
    private func apply(_ change: KitChange, expected: InkBotDeploymentScope) async -> InkBotDeploymentReceipt? {
        guard currentScope == expected, writable, let origin = store, same(origin) else {
            result = String(localized: "The target or update state changed; check again first.")
            return nil
        }
        guard transfer.scope == nil, !PluginInstallState.running else {
            result = String(localized: "A plugin is already installing; please wait.")
            return nil
        }
        pending = nil
        PluginInstallState.running = true
        ownsTransfer = true
        transfer.scope = historyKey
        if case .plugin(let item) = change { transfer.operation = item.title }
        else { transfer.operation = change.verb }
        transfer.step = String(localized: "Submitting")
        defer {
            PluginInstallState.running = false
            transfer.end()
            lastCompleted = transfer.completed
            ownsTransfer = false
        }
        var message = ""
        var acknowledged = false
        var rejected = false
        var diagnostic = ""
        stage = String(localized: "Running \(change.verb)")
        do {
            switch change {
            case .plugin(let item):
                message = try await InkBotPluginDeployment(client: origin.client, profile: expected.profileID, store: origin)
                    .perform(item, wrote: {
                        acknowledged = true
                    }) { step in
                        stage = step
                        transfer.step = step
                    }
                if currentScope == expected, item.id == "inkbot-bridge" { (services as? AppModel)?.refreshInkBotCards() }
            case .files(let files, let restore):
                guard catalogOK, !files.isEmpty,
                      files.allSatisfy({ entries.contains($0) && (restore ? $0.canRestore == true : $0.installable) })
                else { stage = ""; result = String(localized: "The catalog changed; please select again."); return nil }
                stage = restore ? String(localized: "Verifying the backup and restoring skills") : String(localized: "Backing up originals and deploying skills")
                transfer.step = stage
                let payload = try KitEntry.request(files, restore: restore)
                let data = try await PagesREST.send(origin.client, "POST", path, query: query, json: payload, timeout: 120)
                let inventory = try JSONDecoder().decode(KitInventory.self, from: data)
                guard inventory.profile == expected.profileID else { throw URLError(.badServerResponse) }
                acknowledged = true
            }
        } catch let request as InkBotPluginDeployment.Review {
            stage = ""
            guard currentScope == expected else { clear(); return nil }
            result = ""
            riskScope = expected
            review = request
            return nil
        } catch {
            guard currentScope == expected else { stage = ""; return nil }
            if case .plugin = change {
                rejected = InkBotPluginDeployment.isDefiniteFailure(error)
                diagnostic = failureDetail(error)
            } else {
                let reason = PageStates.scrubbed(CapabilitiesStore.detail(error))
                message = String(localized: "The result was not confirmed. \(reason) Check the latest state before deciding whether to retry.")
            }
        }
        stage = ""
        transfer.step = String(localized: "Reading back the result")
        guard currentScope == expected else {
            result = String(localized: "The connection changed; the result is to be verified.")
            return nil
        }
        await refresh(keeping: message, force: true)
        guard currentScope == expected else {
            result = String(localized: "The connection changed; the result is to be verified.")
            return nil
        }
        let matches: Bool
        switch change {
        case .plugin(let item):
            matches = item.verified(after: plugins.first(where: { $0.id == item.id }), catalogOK: catalogOK)
        case .files(let files, let restoring):
            matches = catalogOK && files.allSatisfy { file in
                guard let entry = entries.first(where: { $0.id == file.id }) else { return false }
                return file.verified(after: entry, restore: restoring)
            }
        }
        let receipt = InkBotDeploymentReceipt(acknowledged: acknowledged, readBackMatches: matches, rejected: rejected)
        let outcome: String
        let summary: String
        switch receipt {
        case .verified:
            outcome = String(localized: "Verified")
            switch change {
            case .plugin(let item): summary = item.title + String(localized: " is ready")
            case .files(_, let restoring): summary = restoring ? String(localized: "Skills restored") : String(localized: "Skills deployed")
            }
        case .failed:
            if case .plugin(let item) = change {
                switch item.state {
                case "missing": outcome = String(localized: "Install failed")
                case "update": outcome = String(localized: "Update failed")
                default: outcome = String(localized: "Couldn’t enable")
                }
            } else { outcome = String(localized: "Change failed") }
            summary = outcome
        case .written:
            outcome = String(localized: "Check running version")
            summary = outcome
        case .unknown:
            outcome = String(localized: "Check results")
            summary = outcome
        }
        switch change {
        case .plugin(let item):
            result = ""
            if receipt == .verified {
                issues[item.id] = nil
            } else {
                let issue = PluginIssue(description: outcome, detail: diagnostic.isEmpty ? message : diagnostic, requiresReadBack: receipt != .failed)
                issues[item.id] = issue
                if plugins.isEmpty { result = item.title + " · " + outcome }
            }
        case .files:
            shouldRecheckSkills = receipt != .verified
            result = receipt == .verified || message.isEmpty ? summary : summary + "\n" + message
        }
        record(change, acknowledged: acknowledged, outcome: outcome)
        if case .plugin = change, receipt != .verified {
            InkBotExtensionNotice.reportElsewhere(summary, success: false, page: updateRouter?.navigation?.topViewController as? SettingsPageController<InkBotDeploymentView>)
        } else {
            InkBotExtensionNotice.send(summary, success: receipt == .verified)
        }
        return receipt
    }
}

@MainActor private struct PluginPlanReview: View {
    let item: InkBotPluginDeployment.Item
    let destination: String
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    LabeledContent("Apply to", value: destination).privacySensitive()
                } footer: {
                    Text(item.purpose)
                }
                Section {
                    if item.state == "missing" {
                        // Keep all capabilities and warnings visible before a new installation.
                        if item.id == "inkbot-bridge" {
                            Text("Installing grants the listed plugin permissions. Device access is separate.")
                        }
                        Text(verbatim: item.summary).font(Font.inkBot(.footnote)).textSelection(.enabled).privacySensitive()
                    } else if item.state == "disabled" {
                        Text("This plugin will run on the gateway. A restart may be required.")
                    } else {
                        if let tag = item.releaseTag, let url = InkBotReleaseFeed.releaseURL(for: tag) {
                            Link(destination: url) { Label("Release notes", systemImage: "arrow.up.right.square") }
                        }
                        Text("Wait for running tasks to finish before updating.")
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotGroupedPage().inkBotSettingsList(settingsPage: true)
            .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(action: confirm) {
                    Text(item.action ?? String(localized: "Continue"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .inkBotProminentButtonStyle()
                .padding(.horizontal, dp(SettingsListMetrics.pageInset)).padding(.vertical, dp(8))
                .accessibilityIdentifier("inkbot.deployment.confirmPlan")
            }
        }
    }
}

@MainActor private struct InkBotInstallReview: View {
    let title: String
    let destination: String
    let report: String
    let summary: String
    let accept: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    Label("Hermes asks for extra confirmation", systemImage: "exclamationmark.shield")
                        .font(Font.inkBot(.headline))
                    Text("The plugin is not installed yet. Check the source and scan report first. Continuing lets this plugin run on the server.")
                    LabeledContent("Plugin", value: title)
                    LabeledContent("Install to", value: destination).privacySensitive()
                }
                Section("Install source & permissions") {
                    Text(verbatim: summary).font(Font.inkBot(.subheadline)).textSelection(.enabled)
                }
                Section("Hermes scan report") {
                    Text(verbatim: report).font(Font.inkBotMono(.footnote)).textSelection(.enabled)
                }
                Section {
                    Button("Accept this risk and install", role: .destructive, action: accept)
                        .accessibilityIdentifier("inkbot.extensions.acceptCaution")
                } footer: {
                    Text("Only the version checked this time is accepted. It stops if the source, profile or install state changes.")
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotSettingsSpacing()
            .inkBotGroupedPage()
            .navigationTitle("Review install risk").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}


@MainActor private struct SkillReview: View {
    let files: [KitEntry]
    let destination: String
    let confirm: ([KitEntry]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var replacements = Set<String>()
    private var approved: [KitEntry] { files.filter { !$0.custom || replacements.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    LabeledContent("Install to", value: destination).privacySensitive()
                    LabeledContent("Will deploy", value: String(localized: "\(approved.count) items"))
                } footer: {
                    Text("Original files are backed up before deployment. Skills do not automatically get third-party authorization or device permissions.")
                }
                let custom = files.filter(\.custom)
                if !custom.isEmpty {
                    Section {
                        ForEach(custom) { file in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(file.title).font(Font.inkBot(.headline))
                                if let warning = file.warning { Text(warning).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
                                InkBotSegmentedPicker(file.title, options: [(String(localized: "Keep mine"), false), (String(localized: "Back up & overwrite"), true)],
                                                  selection: Binding(get: { replacements.contains(file.id) }, set: { replace in
                                                      if replace { replacements.insert(file.id) } else { replacements.remove(file.id) }
                                                  }))
                            }
                        }
                    } header: { Text("Personal changes detected") } footer: {
                        Text("Overwriting replaces the whole skill folder, including files you added. Go back and tap a skill name to see differences.")
                    }
                }
                let regular = files.filter { !$0.custom }
                if !regular.isEmpty {
                    Section("Install & Update") {
                        ForEach(regular) { file in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(file.title)
                                if let warning = file.warning {
                                    Label(warning, systemImage: "exclamationmark.triangle").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                }
                            }
                        }
                    }
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotSettingsSpacing()
            .inkBotGroupedPage()
            .navigationTitle("Review deployment").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(replacements.isEmpty ? String(localized: "Deploy \(approved.count) items") : String(localized: "Deploy \(approved.count) items, including \(replacements.count) overwrites")) {
                    confirm(approved)
                }.inkBotProminentButtonStyle().disabled(approved.isEmpty).padding()
                    .frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
    }
}
