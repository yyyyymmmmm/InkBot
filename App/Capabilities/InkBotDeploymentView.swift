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

nonisolated private struct PluginFailure: Identifiable, Sendable {
    let id = UUID()
    let item: InkBotPluginDeployment.Item
    let reason: String
    let detail: String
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
    let items: [InkBotPluginDeployment.Item]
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
    @State private var showingSkills = false
    @State private var showingMore = false
    @State private var directoryRequest: Bool?
    @State private var shouldRecheck = false
    @State private var batchVerified = 0
    @State private var batchTotal = 0
    @State private var pluginFailure: PluginFailure?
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
        self.openPlugins = openPlugins
        self.openMarket = openMarket
        self.services = services
        _profile = State(initialValue: InkBotHeader.currentBot(in: services)?.id ?? "default")
        _account = State(initialValue: services.account?.id)
    }

    private var store: CapabilitiesStore? { (services as? SettingsServices)?.capabilities as? CapabilitiesStore }
    private var bots: [Bot] { services.bots.filter { !$0.hidden } }
    private var name: String { bots.first { $0.id == profile }?.name ?? profile }
    private var busy: Bool { !stage.isEmpty || (transfer.scope != nil && !ownsTransfer) }
    private var allowsWrites: Bool {
        services.account?.isOpenClaw == false && store?.readOnlyGateway == false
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
    private var actionablePlugins: [InkBotPluginDeployment.Item] { plugins.filter { $0.action != nil } }
    private var catalogOK: Bool { verifiedProfile == profile && kitNotice.isEmpty }
    private var pluginInventoryOK: Bool {
        pluginNotice.isEmpty && Set(plugins.map(\.id)) == InkBotPluginDeployment.ids
    }
    private var overviewState: InkBotDeploymentStatus {
        InkBotDeploymentStatus(
            connected: currentScope != nil, writeAllowed: allowsWrites, checked: checked != nil, busy: busy,
            pluginInventoryOK: pluginInventoryOK, catalogOK: catalogOK, expectedPlugins: InkBotPluginDeployment.ids,
            verifiedPlugins: Set(plugins.filter { $0.state == "current" }.map(\.id)),
            changes: actionablePlugins.count + eligible.count,
            actionBlocked: shouldRecheck || plugins.contains {
                ["restart", "blocked"].contains($0.state) || ($0.installedVersion != nil && $0.releaseVersion == nil)
            } || entries.contains { $0.state == "blocked" },
            knownFeatures: plugins.contains { ["current", "missing", "update", "disabled"].contains($0.state) }
        )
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

    var body: some View {
        ScrollViewReader { proxy in
            mainList.task {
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
    }

    /// The raw line behind Show Details and the banner's ERR code: the error's own sentence when it has one,
    /// otherwise its description (for an RPCError: its code and message), scrubbed of tokens and paths.
    private func failureDetail(_ error: Error) -> String {
        PageStates.scrubbed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
    }

    /// The persistent half of a failed install: the system alert has been dismissed, the cause and its ERR code
    /// stay here until the install succeeds or the owner closes the banner.
    @ViewBuilder private func pluginFailureSection(_ failure: PluginFailure) -> some View {
        Section {
            InkBotBanner(tone: .danger,
                         title: String(localized: "Couldn’t Install \(failure.item.title)"),
                         message: failure.reason,
                         detail: failure.detail,
                         route: "extensions",
                         actionTitle: String(localized: "Check again"),
                         actionIdentifier: "inkbot.extensions.retry",
                         onAction: { Task { await recheck() } },
                         onDismiss: { pluginFailure = nil })
        }
    }

    private var mainList: some View {
        List { Group {
            overview
            if !DeviceWord.isMac, let app = services as? AppModel, let updateRouter,
               CapabilitiesHubView.canUpdatePlugins(app) {
                PluginUpdateControls(app: app, router: updateRouter, revealed: revealed)
                    .disabled(transfer.scope != nil || ownsTransfer)
            }
            targetSection
            if let pluginFailure { pluginFailureSection(pluginFailure) }
            firstParty
            entrySection
            if !kitNotice.isEmpty && !catalogOK {
                Section("Skills & Templates") {
                    Text(kitNotice).font(Font.inkBot(.subheadline)).textSelection(.enabled)
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom, spacing: 0) { overviewActionBar }
        .task {
            history = readHistory()
            if checked == nil || visitedCatalog { visitedCatalog = false; await refresh() }
        }
        .refreshable { await recheck() }
        .onChange(of: transfer.completed) { _, _ in
            guard !busy, review == nil, pending == nil, plan == nil else { return }
            history = readHistory()
            if checked == nil { Task { await refresh(keeping: result) } }
        }
        .sheet(item: $plan, onDismiss: {
            guard let confirmed = confirmedPlan else { return }
            confirmedPlan = nil
            Task { await run(confirmed) }
        }) { proposal in
            PluginPlanReview(plan: proposal, destination: destination) {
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
            Task {
                let receipt = await apply(.plugin(item), expected: expected)
                if receipt != .verified { shouldRecheck = true }
            }
        }) { request in
            InkBotInstallReview(title: request.item.title, destination: destination,
                                report: request.report, summary: request.item.summary) {
                accepting = request.item
                review = nil
            }
        }
        .sheet(isPresented: $showingSkills) {
            NavigationStack {
                skillsWithActions
                    .navigationTitle("Skills & Templates").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showingSkills = false } } }
            }
        }
        .sheet(isPresented: $showingMore, onDismiss: {
            guard let market = directoryRequest else { return }
            directoryRequest = nil
            visitedCatalog = true
            if market { openMarket(profile) } else { openPlugins(profile) }
        }) {
            NavigationStack {
                moreList
                    .navigationTitle("More").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showingMore = false } } }
            }
        }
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

    private var entrySection: some View {
        Section {
            NavRow(title: String(localized: "Skills & Templates"), systemImage: "wand.and.stars") {
                showingSkills = true
            }
            .accessibilityIdentifier("inkbot.deployment.skills")
            NavRow(title: String(localized: "More"), systemImage: "ellipsis") { showingMore = true }
        }
    }

    private var skillsList: some View {
        List { Group {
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
                    Section { Text("Update Mobile Link to 0.1.0 to manage Hermes Native Memory.").font(Font.inkBot(.footnote)) }
                }
            }
            if entries.isEmpty {
                Section {
                    Text(kitNotice.isEmpty ? String(localized: "No skills yet. Check for updates first.") : kitNotice)
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar() }
    }

    private var moreList: some View {
        List { Group {
            pluginSection
            Section {
                Button { Task { await recheck() } } label: {
                    Label(checked == nil && !result.isEmpty ? String(localized: "Check again") : String(localized: "Check for updates"), systemImage: "arrow.clockwise")
                }.disabled(busy)
            } footer: {
                if let checked { Text("Last check finished \(checked.formatted(date: .abbreviated, time: .shortened))") }
            }
            if !history.isEmpty { historySection }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar() }
    }

    @ViewBuilder private func actionBar(compact: Bool = false) -> some View {
        if busy || !chosen.isEmpty {
            let controls = HStack(spacing: 12) {
                if busy {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 4) {
                        if transfer.scope == historyKey {
                            Text(transfer.operation).font(Font.inkBot(.subheadline, weight: .semibold))
                        }
                        if batchTotal > 1 {
                            Text("\(batchVerified) of \(batchTotal) verified").font(Font.inkBot(.footnote))
                                .foregroundStyle(Color.inkBotLabel2)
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
                        .inkBotProminentButtonStyle().disabled(!writable)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if compact {
                controls.padding(.horizontal, dp(SettingsListMetrics.pageInset)).padding(.vertical, dp(6))
            } else {
                controls.padding().background(.regularMaterial)
            }
        }
    }

    private var overview: some View {
        Section {
            VStack(alignment: .leading, spacing: dp(8)) {
                Label {
                    Text(overviewTitle).font(Font.inkBot(.title3, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                } icon: {
                    Image(systemName: overviewSymbol).foregroundStyle(overviewTint).accessibilityHidden(true)
                }
                if !result.isEmpty {
                    Text(result).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
                } else if let overviewDescription {
                    Text(overviewDescription).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        } footer: {
            if let checked { Text("Last check finished \(checked.formatted(date: .abbreviated, time: .shortened))") }
        }
    }

    private var targetSection: some View {
        Section {
            Picker("Agent", selection: Binding(get: { profile }, set: { next in
                guard !busy, profile != next else { return }
                profile = next
                clear()
                history = readHistory()
                Task { await refresh() }
            })) {
                ForEach(bots, id: \.id) { bot in Text(bot.name).tag(bot.id) }
                if !bots.contains(where: { $0.id == profile }) { Text(profile).tag(profile) }
            }
            .disabled(busy || plan != nil || review != nil)
            .accessibilityIdentifier("inkbot.deployment.target")
        } footer: {
            if let label = services.account?.label { Text(label).privacySensitive() }
        }
    }

    private var overviewTitle: String {
        switch overviewState {
        case .checking: transfer.scope == historyKey ? String(localized: "Updating extensions") : String(localized: "Checking…")
        case .disconnected: String(localized: "Gateway not ready")
        case .readOnly: String(localized: "Read-only gateway")
        case .needsCheck(let hasKnownFeatures):
            hasKnownFeatures ? String(localized: "Partly to verify") : String(localized: "Features not yet verified")
        case .changes(let count): String(localized: "\(count) changes available")
        case .ready: String(localized: "All features ready")
        case .noChanges: String(localized: "No updates found")
        }
    }

    private var overviewDescription: String? {
        switch overviewState {
        case .checking, .noChanges: nil
        case .disconnected: String(localized: "Make sure the gateway is connected; after switching accounts, reopen this page.")
        case .readOnly: String(localized: "The current connection or profile is not writable; check the gateway and admin permissions.")
        case .needsCheck(let hasKnownFeatures):
            hasKnownFeatures ? String(localized: "Some results are not yet verified. Check again before retrying a change.")
                : String(localized: "No feature status has been verified yet. Check again before making changes.")
        case .changes: String(localized: "Review the changes and target before continuing.")
        case .ready: nil
        }
    }

    private var overviewSymbol: String {
        switch overviewState {
        case .ready: "checkmark.circle"
        case .needsCheck, .disconnected: "exclamationmark.circle"
        case .readOnly: "lock"
        default: "shippingbox"
        }
    }

    private var overviewTint: Color {
        switch overviewState {
        case .ready: Color.inkBotGreen
        case .needsCheck, .disconnected: Color.inkBotOrange
        default: Color.inkBotTint
        }
    }

    @ViewBuilder private var overviewActionBar: some View {
        let action = overviewState.primaryAction(pluginChanges: actionablePlugins.count, hasSkills: !eligible.isEmpty)
        if action == .progress {
            actionBar(compact: true)
        } else if action != .none {
            Group {
                switch action {
                case .recheck:
                    overviewButton("Check again", identifier: "inkbot.deployment.recheck") {
                        Task { await recheck() }
                    }
                    .accessibilityHint(Text("Checks status without installing again."))
                case .reviewPlugins(let count):
                    overviewButton("Review \(count) plugin changes", identifier: "inkbot.deployment.installAll") {
                        let items = actionablePlugins
                        Task { await preparePlan(items) }
                    }.disabled(!writable)
                case .reviewSkills:
                    overviewButton("Review skills", identifier: "inkbot.deployment.reviewSkills") {
                        selected.formUnion(recommended)
                        showingSkills = true
                    }
                case .checkUpdates:
                    overviewButton("Check for updates", identifier: "inkbot.deployment.checkUpdates") {
                        Task { await recheck() }
                    }
                case .progress, .none:
                    EmptyView()
                }
            }
            .padding(.horizontal, dp(SettingsListMetrics.pageInset))
            .padding(.vertical, dp(6))
        }
    }

    private func overviewButton(_ title: LocalizedStringKey, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .inkBotProminentButtonStyle()
        .accessibilityIdentifier(identifier)
    }

    private func preparePlan(_ items: [InkBotPluginDeployment.Item]) async {
        guard writable, !shouldRecheck, let scope = currentScope, let origin = store, !items.isEmpty,
              items.allSatisfy({ actionablePlugins.contains($0) }) else { return }
        stage = String(localized: "Checking source and permissions")
        defer { stage = "" }
        var proposed: [InkBotPluginDeployment.Item] = []
        for item in items {
            do {
                let prepared = try await InkBotPluginDeployment(client: origin.client, profile: scope.profileID).prepare(item)
                guard scope == currentScope else { clear(); return }
                proposed.append(prepared)
            } catch {
                guard scope == currentScope else { clear(); return }
                showFailure(item, error: error)
                shouldRecheck = true
                return
            }
        }
        pluginFailure = nil
        plan = PluginPlan(scope: scope, items: proposed)
    }

    private func run(_ proposal: PluginPlan) async {
        guard currentScope == proposal.scope else {
            result = String(localized: "The target or update state changed; check again first.")
            shouldRecheck = true
            return
        }
        batchTotal = proposal.items.count
        batchVerified = 0
        defer { batchTotal = 0; batchVerified = 0 }
        for item in proposal.items {
            let receipt = await apply(.plugin(item), expected: proposal.scope, notify: batchTotal == 1)
            guard currentScope == proposal.scope else { return }
            guard let receipt else {
                // A gateway confirmation sheet may be pending. Never continue with other items behind it.
                if review == nil { shouldRecheck = true }
                return
            }
            guard receipt == .verified else {
                if batchTotal > 1 {
                    let summary = String(localized: "\(batchVerified) of \(batchTotal) plugin changes verified. Remaining changes were paused.")
                    result += "\n" + summary
                    InkBotExtensionNotice.send(summary, success: false)
                }
                return
            }
            batchVerified += 1
        }
        if batchTotal > 1 {
            result = String(localized: "\(batchVerified) plugin changes verified.")
            InkBotExtensionNotice.send(result, success: true)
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
                NavRow(title: String(localized: "Browse the plugin marketplace"), systemImage: "square.grid.2x2") {
                    directoryRequest = true
                    showingMore = false
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.market")
                NavRow(title: String(localized: "Manage all plugins"), systemImage: "puzzlepiece.extension") {
                    directoryRequest = false
                    showingMore = false
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.installed")
            }
        }
    }

    private var firstParty: some View {
        Section {
            if !pluginNotice.isEmpty {
                Text(pluginNotice).foregroundStyle(Color.inkBotLabel2)
            }
            ForEach(plugins) { item in
                DisclosureGroup {
                    Text(item.detail == item.purpose ? item.purpose : item.purpose + "\n" + item.detail)
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
                    if let action = item.action {
                        Button(action) { Task { await preparePlan([item]) } }
                            .disabled(!writable || shouldRecheck).accessibilityLabel(action + " " + item.title)
                            .accessibilityIdentifier("inkbot.extensions.action." + item.id)
                    }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            featureLabel(item)
                            Spacer(minLength: 4)
                            featureStatus(item).fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            featureLabel(item)
                            featureStatus(item)
                        }
                    }
                }
            }
        } header: {
            Text("Features")
        }
    }

    private func featureLabel(_ item: InkBotPluginDeployment.Item) -> some View {
        SettingsRowLabel(title: item.title, systemImage: Self.symbol(item.id))
    }

    private func featureStatus(_ item: InkBotPluginDeployment.Item) -> some View {
        let key: LocalizedStringKey
        let color: Color
        switch item.state {
        case "current":
            key = "Verified"; color = Color.inkBotGreen
        case "missing":
            key = "Not installed"; color = Color.inkBotLabel2
        case "update":
            key = "Update available"; color = Color.inkBotTint
        case "disabled":
            key = "Not enabled"; color = Color.inkBotLabel2
        default:
            key = "To verify"; color = Color.inkBotOrange
        }
        return Text(key).font(Font.inkBot(.caption, weight: .medium)).foregroundStyle(color)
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
            }.buttonStyle(.borderless).disabled(!writable || shouldRecheck)
        }.padding(.vertical, 4)
    }

    private func clear() {
        plugins = []; entries = []; selected = []; checked = nil; verifiedProfile = nil
        pluginNotice = ""; kitNotice = ""; result = ""; filter = ""
        pluginFailure = nil; plan = nil; confirmedPlan = nil; shouldRecheck = false; riskScope = nil
        pending = nil; preview = nil; prompt = nil; review = nil; accepting = nil; promptIDs = []; packVersion = nil
    }

    private func same(_ origin: CapabilitiesStore) -> Bool {
        store === origin && services.account?.id == account && account != nil
            && origin.client.account.id == account && services.connection == .ready
    }

    private func recheck() async {
        guard !busy else { return }
        await refresh()
        // Only reads. Either successfully read domain can be reviewed again from
        // its new state; failure to read the other domain never authorizes a write there.
        if checked != nil, pluginInventoryOK || catalogOK {
            shouldRecheck = false
            pluginFailure = nil
        }
    }

    private func refresh(keeping message: String = "") async {
        guard !busy, !reviewingSkills, prompt == nil, preview == nil, review == nil, pending == nil, plan == nil else { return }
        guard let origin = store, same(origin) else {
            clear()
            result = String(localized: "Make sure the gateway is connected; after switching accounts, reopen this page.")
            return
        }
        let previousSelection = storeID == ObjectIdentifier(origin) && message.isEmpty ? selected : []
        storeID = ObjectIdentifier(origin)
        stage = ownsTransfer ? String(localized: "Checking install state") : String(localized: "Checking plugins and updates")
        defer { stage = "" }
        result = message
        pluginNotice = ""; kitNotice = ""
        plugins = []; entries = []; selected.removeAll(); verifiedProfile = nil; checked = nil
        promptIDs = []; packVersion = nil
        let target = profile
        do {
            plugins = try await InkBotPluginDeployment(client: origin.client, profile: target).check()
        } catch { pluginNotice = String(localized: "Plugin check did not finish. \(error.localizedDescription)") }
        guard same(origin), target == profile else { clear(); result = String(localized: "The connection changed; please check again."); return }
        let bridge = plugins.first { $0.id == "inkbot-bridge" }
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
            kitNotice = Self.bridgeHelp(bridge)
        } catch { kitNotice = String(localized: "Could not read the catalog. \(PagesREST.reason(error))") }
        guard same(origin), target == profile else { clear(); result = String(localized: "The connection changed; please check again."); return }
        checked = Date()
    }

    private static func bridgeHelp(_ bridge: InkBotPluginDeployment.Item?) -> String {
        switch bridge?.state {
        case "missing": String(localized: "Install and enable Mobile Link above to see skills and prompts.")
        case "disabled": String(localized: "Mobile Link is installed. Tap Enable above, then check again.")
        case "update": String(localized: "Mobile Link needs an update. Update to 0.1.0 or later, then restart the Hermes service and dashboard.")
        case "blocked": bridge?.detail ?? String(localized: "Check whether an old plugin is still running.")
        case nil: String(localized: "Could not verify Mobile Link. Check the connection and plugin admin permissions.")
        default: String(localized: "Mobile Link is registered, but the dashboard is not serving skills and prompts yet. Check the main profile's Mobile Link version and enabled state, restart the Hermes gateway and dashboard, then check again.")
        }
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

    private func showFailure(_ item: InkBotPluginDeployment.Item, error: Error) {
        pluginFailure = PluginFailure(item: item, reason: PageStates.scrubbed(CapabilitiesStore.detail(error)),
                                      detail: failureDetail(error))
    }

    @discardableResult
    private func apply(_ change: KitChange, expected: InkBotDeploymentScope, notify: Bool = true) async -> InkBotDeploymentReceipt? {
        guard currentScope == expected, writable, let origin = store, same(origin) else {
            result = String(localized: "The target or update state changed; check again first.")
            shouldRecheck = true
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
        defer { PluginInstallState.running = false; transfer.end(); ownsTransfer = false }
        var message = ""
        var acknowledged = false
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
            result = String(localized: "Hermes needs confirmation before installing this plugin. Other reviewed items are paused.")
            riskScope = expected
            review = request
            return nil
        } catch {
            guard currentScope == expected else { stage = ""; return nil }
            if case .plugin(let item) = change {
                showFailure(item, error: error)
            } else {
                let reason = PageStates.scrubbed(CapabilitiesStore.detail(error))
                message = String(localized: "The result was not confirmed. \(reason) Check the latest state before deciding whether to retry.")
            }
        }
        stage = ""
        transfer.step = String(localized: "Reading back the result")
        guard currentScope == expected else {
            result = String(localized: "The connection changed; the result is to be verified.")
            shouldRecheck = true
            return nil
        }
        await refresh(keeping: message)
        guard currentScope == expected else {
            result = String(localized: "The connection changed; the result is to be verified.")
            shouldRecheck = true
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
        let receipt = InkBotDeploymentReceipt(acknowledged: acknowledged, readBackMatches: matches)
        let outcome: String
        let summary: String
        switch receipt {
        case .verified:
            pluginFailure = nil
            outcome = String(localized: "Verified")
            switch change {
            case .plugin(let item): summary = item.title + String(localized: " is ready")
            case .files(_, let restoring): summary = restoring ? String(localized: "Skills restored") : String(localized: "Skills deployed")
            }
        case .written:
            outcome = String(localized: "Receipt received; verification pending")
            summary = String(localized: "The gateway recorded the change, but verification did not finish.")
        case .unknown:
            outcome = String(localized: "To verify")
            summary = String(localized: "The gateway receipt could not be confirmed. Check again before retrying.")
        }
        shouldRecheck = receipt != .verified
        result = receipt == .verified || message.isEmpty ? summary : summary + "\n" + message
        record(change, acknowledged: acknowledged, outcome: outcome)
        if notify { InkBotExtensionNotice.send(summary, success: receipt == .verified) }
        return receipt
    }
}

@MainActor private struct PluginPlanReview: View {
    let plan: PluginPlan
    let destination: String
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { Group {
                Section("Install to") {
                    Label(destination, systemImage: "person.crop.circle").privacySensitive()
                }
                Section {
                    ForEach(plan.items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Label(item.title, systemImage: "puzzlepiece.extension")
                                .font(Font.inkBot(.headline))
                            if let action = item.action {
                                Text(action).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotTint)
                            }
                            // Adapter supplies the checked version, source/commit, limitations and permission summary.
                            Text(verbatim: item.summary)
                                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                .textSelection(.enabled).privacySensitive()
                        }.padding(.vertical, 4)
                    }
                } header: {
                    Text("Changes")
                } footer: {
                    Text("Only these plugins are changed. The run pauses if Hermes needs a decision or a result cannot be verified. Skills and templates are reviewed separately.")
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotGroupedPage()
            .inkBotSettingsList(settingsPage: true)
            .navigationTitle("Review changes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button("Confirm \(plan.items.count) plugin changes", action: confirm)
                    .frame(maxWidth: .infinity).inkBotProminentButtonStyle()
                    .padding().background(.regularMaterial)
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
