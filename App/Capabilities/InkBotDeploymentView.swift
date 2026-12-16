import SwiftUI
import CryptoKit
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
    static func installed(_ result: PluginResult, found: Bool) {
        if !found { send(String(localized: "Install receipt received; please re-check the plugin list"), success: false) }
        else if result.needsRestart { send(String(localized: "Plugin installed; it takes effect after the service restarts"), success: true) }
        else if !result.missingEnv.isEmpty { send(String(localized: "Plugin installed; more configuration is needed"), success: true) }
        else { send(String(localized: "Plugin installed"), success: true) }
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
            if let restoreSha256 { return restoreSha256 == (next.installedSha256 ?? "") }
            return ["missing", "current", "update"].contains(next.state)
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
private enum KitChange: Identifiable {
    case plugin(InkBotPluginDeployment.Item)
    case files([KitEntry], restore: Bool)
    var id: String { summary }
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

@MainActor struct InkBotDeploymentView: View {
    let services: any AppServices
    let openPlugins: (String) -> Void
    let openMarket: (String) -> Void
    private let transfer = ExtensionTransfer.shared
    @State private var review: InkBotPluginDeployment.Review?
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
    @State private var pending: KitChange?
    @State private var preview: KitPreview?
    @State private var reviewingSkills = false
    @State private var confirmedSkills: [KitEntry] = []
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

    init(services: any AppServices, openPlugins: @escaping (String) -> Void, openMarket: @escaping (String) -> Void) {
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
    private var writable: Bool {
        !busy && !AddOnUpdate.shared.busy && account != nil && services.account?.id == account && services.connection == .ready
            && store?.readOnlyGateway == false && (services as? AppModel)?.isReadOnlyGateway != true
            && store.map(ObjectIdentifier.init) == storeID && bots.contains { $0.id == profile }
    }
    private let path = "/api/plugins/inkbot-bridge/deployment"
    private var query: [URLQueryItem] {
        [URLQueryItem(name: "profile", value: profile),
         URLQueryItem(name: "locale", value: InkBotPluginNames.localeParameter)]
    }
    private var chosen: [KitEntry] { entries.filter { selected.contains($0.id) && $0.installable } }

    private var eligible: [KitEntry] { entries.filter(\.installable) }
    private var recommended: Set<String> { Set(entries.filter(\.recommended).map(\.id)) }
    private var unmodified: Set<String> { Set(eligible.filter { !$0.custom }.map(\.id)) }
    private var pendingUpdates: Int {
        plugins.filter { $0.state == "update" }.count + entries.filter { $0.state == "update" }.count
    }
    private var incomplete: Bool {
        !pluginNotice.isEmpty || verifiedProfile != profile || plugins.contains { $0.state == "restart" || $0.state == "blocked"
            || ($0.installedVersion != nil && $0.releaseVersion == nil) }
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
    private var historyKey: String {
        let scope = Data(((account ?? "") + "\u{0}" + profile).utf8)
        return "inkbot.deployment." + Data(SHA256.hash(data: scope)).base64EncodedString()
    }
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
        NavigationStack {
            mainList
                .navigationBarHidden(true)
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
                         actionTitle: String(localized: "Try Again"),
                         actionIdentifier: "inkbot.extensions.retry",
                         onAction: { Task { await prepare(failure.item) } },
                         onDismiss: { pluginFailure = nil })
        }
    }

    // v7 (先生 2026-12-16 定版): one page, one task. Overview card, feature
    // rows, two entry rows; skills and low-frequency entries are secondary.
    private var mainList: some View {
        List {
            overview
            if let pluginFailure { pluginFailureSection(pluginFailure) }
            firstParty
            entrySection
            if !kitNotice.isEmpty && verifiedProfile == nil {
                Section("Skills & Prompts") {
                    Text(kitNotice).font(Font.inkBot(.subheadline)).textSelection(.enabled)
                    if plugins.first(where: { $0.id == "inkbot-bridge" })?.action == nil { retry }
                }
            }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar }
        .task {
            history = readHistory()
            if checked == nil || visitedCatalog { visitedCatalog = false; await refresh() }
        }
        .refreshable { await refresh() }
        .onChange(of: transfer.completed) { _, _ in
            guard !busy, review == nil, pending == nil, checked == nil else { return }
            history = readHistory()
            Task { await refresh() }
        }
        .sheet(item: $review, onDismiss: {
            guard let item = accepting else { return }
            accepting = nil
            Task { await apply(.plugin(item)) }
        }) { request in
            InkBotInstallReview(title: request.item.title, destination: (services.account?.label ?? "") + " · " + name,
                                report: request.report, summary: request.item.summary) {
                accepting = request.item
                review = nil
            }
        }
        .alert("Confirm \(pending?.verb ?? "Action")", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { change in
            Button("Cancel", role: .cancel) {}
            Button(change.verb) { Task { await apply(change) } }
        } message: { change in
            Text("\(services.account?.label ?? "") · \(name)\n\n\(change.summary)")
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
            if !files.isEmpty { Task { await apply(.files(files, restore: false)) } }
        }) {
            SkillReview(files: chosen, destination: (services.account?.label ?? "") + " · " + name) { approved in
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
            NavigationLink {
                skillsList
                    .navigationTitle("Skills & Templates").navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "wand.and.stars").frame(width: 26).accessibilityHidden(true)
                    Text("Skills & Templates")
                    Spacer()
                    if !recommended.isEmpty {
                        Text(verbatim: "\(recommended.count)")
                            .font(Font.inkBot(.caption, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Color.inkBotRed, in: Capsule())
                    }
                }
            }.accessibilityIdentifier("inkbot.deployment.skills")
            NavigationLink {
                moreList
                    .navigationTitle("More").navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "ellipsis").frame(width: 26).accessibilityHidden(true)
                    Text("More")
                }
            }.accessibilityIdentifier("inkbot.deployment.more")
        }
    }

    private var skillsList: some View {
        List {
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
                } footer: {
                    Text("Tap a name to see the full text and differences. Skills with personal changes need overwrite confirmation one by one. Templates can be merged, overwritten or restored individually.")
                }
                group("skill", String(localized: "Skills"), "square.grid.2x2")
                group("prompt", String(localized: "Prompts & Identity"), "text.alignleft")
                if let item = entries.first(where: { $0.id == "MEMORY.md" && supportsPrompt($0) }),
                   String(localized: "Hermes Native Memory").localizedCaseInsensitiveContains(filter) || filter.isEmpty ||
                    entries.contains(where: { $0.category == "memory" && matches($0) }) {
                    Section {
                        Button { prompt = item } label: {
                            Label("Hermes Native Memory", systemImage: "book.closed")
                        }.disabled(busy)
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
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar }
    }

    private var moreList: some View {
        List {
            pluginSection
            Section {
                Button { Task { await refresh() } } label: {
                    Label(checked == nil && !result.isEmpty ? String(localized: "Check again") : String(localized: "Check for updates"), systemImage: "arrow.clockwise")
                }.disabled(busy)
            } footer: {
                if let checked { Text("Last check finished \(checked.formatted(date: .abbreviated, time: .shortened))") }
            }
            if !history.isEmpty { historySection }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar }
    }

    @ViewBuilder private var actionBar: some View {
        if busy || !chosen.isEmpty {
            HStack(spacing: 12) {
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
                    Button("Review \(chosen.count) selected") { reviewingSkills = true }
                        .buttonStyle(.borderedProminent).disabled(!writable)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(.regularMaterial)
        }
    }

    private var readyCount: Int { plugins.filter { $0.state == "current" }.count }
    private var installAllCount: Int {
        plugins.filter { $0.action != nil }.count + recommended.count
    }

    private var overview: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    progressRing
                    VStack(alignment: .leading, spacing: 4) {
                        Text(overviewStatus)
                            .font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel)
                        HStack(spacing: 12) {
                            statusDot("Gateway", ok: services.connection == .ready)
                            statusDot("Agent", ok: verifiedProfile == profile)
                        }
                    }
                    Spacer(minLength: 0)
                }
                Picker("Agent", selection: Binding(get: { profile }, set: { next in
                    guard !busy, profile != next else { return }
                    profile = next
                    clear()
                    history = readHistory()
                    Task { await refresh() }
                })) {
                    ForEach(bots, id: \.id) { bot in Text(bot.name).tag(bot.id) }
                    if !bots.contains(where: { $0.id == profile }) { Text(profile).tag(profile) }
                }.disabled(busy)
                if checked != nil && installAllCount > 0 {
                    let actionablePlugins = plugins.filter { $0.action != nil }.count
                    Button { Task { await installAll() } } label: {
                        Text("Install all (\(installAllCount))")
                            .font(Font.inkBot(.body, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!writable)
                    .accessibilityIdentifier("inkbot.deployment.installAll")
                    Text("\(actionablePlugins) plugins + \(recommended.count) recommended skills")
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .accessibilityIdentifier("inkbot.deployment.installAll.composition")
                }
                if checked != nil && !busy && !writable && !AddOnUpdate.shared.busy {
                    Label("The current connection or profile is not writable; check the gateway and admin permissions.", systemImage: "lock")
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
                if !result.isEmpty { Text(result).font(Font.inkBot(.subheadline)).textSelection(.enabled) }
            }
            .padding(.vertical, 4)
        } footer: {
            if AddOnUpdate.shared.busy { Text("Another plugin is updating; deployment can continue when it finishes.") }
            else if let checked { Text("Last check finished \(checked.formatted(date: .abbreviated, time: .shortened))") }
        }
    }

    private var overviewStatus: String {
        if checked == nil { return String(localized: "Checking…") }
        if !plugins.isEmpty && readyCount == plugins.count && recommended.isEmpty {
            return String(localized: "All features ready")
        }
        if installAllCount > 0 {
            return String(localized: "\(installAllCount) more to install")
        }
        return incomplete ? String(localized: "Partly to verify") : String(localized: "No updates found")
    }

    private var progressRing: some View {
        let total = max(plugins.count, 1)
        let fraction = plugins.isEmpty ? 0 : Double(readyCount) / Double(total)
        let done = !plugins.isEmpty && readyCount == plugins.count
        return ZStack {
            Circle().stroke(Color.inkBotLabel3.opacity(0.24), lineWidth: 6)
            Circle().trim(from: 0, to: fraction)
                .stroke(done ? Color.inkBotGreen : Color.inkBotTint,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if done {
                Image(systemName: "checkmark").font(Font.inkBot(.headline, weight: .semibold))
                    .foregroundStyle(Color.inkBotGreen)
            } else {
                Text(verbatim: "\(readyCount)/\(plugins.count)")
                    .font(Font.inkBot(.subheadline, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel)
            }
        }
        .frame(width: 56, height: 56)
        .accessibilityLabel(overviewStatus)
    }

    private func statusDot(_ title: LocalizedStringKey, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Color.inkBotGreen : Color.inkBotLabel3).frame(width: 8, height: 8)
            Text(title).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
        }
    }

    // One tap installs every actionable plugin in order (each still goes
    // through source verification; a scan-review sheet pauses the run),
    // then opens the recommended-skills review.
    private func installAll() async {
        for _ in 0..<8 {
            guard let item = plugins.first(where: { $0.action != nil }) else { break }
            let before = item.state
            await prepare(item)
            guard let current = pending, case .plugin(let ready) = current else { return }
            pending = nil
            await apply(.plugin(ready))
            if review != nil { return }
            guard plugins.first(where: { $0.id == item.id })?.state != before
                    || plugins.first(where: { $0.id == item.id })?.action == nil else { return }
        }
        if !recommended.isEmpty {
            selected.formUnion(recommended)
            reviewingSkills = true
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

    private var retry: some View {
        Button { Task { await refresh() } } label: {
            Label("Check again", systemImage: "arrow.clockwise")
        }.disabled(busy)
    }

    private var pluginSection: some View {
        Group {
            Section {
                Button { visitedCatalog = true; openMarket(profile) } label: {
                    Label("Browse the plugin marketplace", systemImage: "square.grid.2x2")
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.market")
                Button { visitedCatalog = true; openPlugins(profile) } label: {
                    Label("Manage all plugins", systemImage: "puzzlepiece.extension")
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.installed")
            }
        }
    }

    private var firstParty: some View {
        Section {
            if !pluginNotice.isEmpty {
                Text(pluginNotice).foregroundStyle(Color.inkBotLabel2)
                retry
            }
            ForEach(plugins) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: Self.symbol(item.id))
                            .font(Font.inkBot(.title3)).frame(width: 26).accessibilityHidden(true)
                        Text(item.title).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                        Spacer()
                        trailing(item)
                    }
                    .frame(minHeight: 52)
                    if item.state != "current" && item.detail != item.purpose {
                        Text(item.detail).font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(item.title + " · " + item.purpose)
            }
            if !plugins.isEmpty && plugins.contains(where: { $0.state == "restart" }) { retry }
        } header: {
            HStack {
                Text("Features")
                Spacer()
                if !plugins.isEmpty {
                    Text(verbatim: "\(readyCount)/\(plugins.count)").monospacedDigit()
                }
            }
        }
    }

    @ViewBuilder private func trailing(_ item: InkBotPluginDeployment.Item) -> some View {
        if item.state == "current" {
            Image(systemName: "checkmark.circle.fill")
                .font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotGreen)
                .accessibilityLabel(String(localized: "Verified"))
        } else if let action = item.action {
            Button(action) { Task { await prepare(item) } }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                .disabled(!writable).accessibilityLabel(action + " " + item.title)
                .accessibilityIdentifier("inkbot.extensions.action." + item.id)
        } else {
            Image(systemName: "exclamationmark.circle.fill")
                .font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotOrange)
                .accessibilityLabel(String(localized: "To verify"))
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
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.leading)
            if recommended {
                Text("Recommended")
                    .font(Font.inkBot(.caption, weight: .semibold))
                    .foregroundStyle(Color.inkBotTint)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.inkBotTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Spacer()
            Text(labels[state] ?? String(localized: "To verify")).font(Font.inkBot(.caption, weight: .medium))
                .foregroundStyle(state == "current" ? Color.inkBotGreen : state == "update" ? Color.inkBotTintText : Color.inkBotLabel2)
        }.contentShape(Rectangle())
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
                    Button("Restore previous version") { pending = .files([item], restore: true) }
                }
            }.buttonStyle(.borderless).disabled(!writable)
        }.padding(.vertical, 4)
    }

    private func clear() {
        plugins = []; entries = []; selected = []; checked = nil; verifiedProfile = nil
        pluginNotice = ""; kitNotice = ""; result = ""; filter = ""
        pluginFailure = nil
        pending = nil; preview = nil; prompt = nil; review = nil; accepting = nil; promptIDs = []; packVersion = nil
    }

    private func same(_ origin: CapabilitiesStore) -> Bool {
        store === origin && services.account?.id == account && account != nil
            && origin.client.account.id == account && services.connection == .ready
    }

    private func refresh(keeping message: String = "") async {
        guard !busy, !reviewingSkills, prompt == nil, preview == nil, review == nil, pending == nil else { return }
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
        plugins = []; entries = []; selected.removeAll(); verifiedProfile = nil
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

    private func prepare(_ item: InkBotPluginDeployment.Item) async {
        guard writable, let origin = store, same(origin), plugins.contains(item) else { return }
        stage = String(localized: "Checking source and permissions")
        defer { stage = "" }
        do {
            let ready = try await InkBotPluginDeployment(client: origin.client, profile: profile).prepare(item)
            guard same(origin) else { clear(); return }
            pluginFailure = nil
            pending = .plugin(ready)
        } catch {
            guard same(origin) else { return }
            let reason = PageStates.scrubbed(CapabilitiesStore.detail(error))
            let detail = failureDetail(error)
            pluginFailure = PluginFailure(item: item, reason: reason, detail: detail)
            FailureAlert.present(title: String(localized: "Couldn’t Install \(item.title)"), reason: reason, detail: detail,
                                 from: InkBotToast.frontController()) { [item] in
                Task { await prepare(item) }
            }
        }
    }

    private func apply(_ change: KitChange) async {
        guard writable, let origin = store, same(origin), !AddOnUpdate.shared.busy else {
            result = String(localized: "The target or update state changed; check again first."); return
        }
        guard transfer.scope == nil, !PluginInstallState.running else {
            result = String(localized: "A plugin is already installing; please wait.")
            return
        }
        pending = nil
        PluginInstallState.running = true
        ownsTransfer = true
        transfer.scope = historyKey
        if case .plugin(let item) = change { transfer.operation = item.title }
        else { transfer.operation = change.verb }
        transfer.step = String(localized: "Submitting")
        defer { PluginInstallState.running = false; transfer.end(); ownsTransfer = false }
        var message: String
        var acknowledged = false
        stage = String(localized: "Running \(change.verb)")
        do {
            switch change {
            case .plugin(let item):
                message = try await InkBotPluginDeployment(client: origin.client, profile: profile, store: origin).perform(item) { step in
                    stage = step
                    transfer.step = step
                }
                if same(origin), item.id == "inkbot-bridge" { (services as? AppModel)?.refreshInkBotCards() }
            case .files(let files, let restore):
                guard verifiedProfile == profile, !files.isEmpty, files.allSatisfy({ entries.contains($0) && (restore ? $0.canRestore == true : $0.installable) })
                else { stage = ""; result = String(localized: "The catalog changed; please select again."); return }
                stage = restore ? String(localized: "Verifying the backup and restoring skills") : String(localized: "Backing up originals and deploying skills")
                transfer.step = stage
                let payload = try KitEntry.request(files, restore: restore)
                let data = try await PagesREST.send(origin.client, "POST", path, query: query, json: payload, timeout: 120)
                let inventory = try JSONDecoder().decode(KitInventory.self, from: data)
                guard inventory.profile == profile else { throw URLError(.badServerResponse) }
                message = inventory.message ?? String(localized: "Receipt received; the state below was read back.")
            }
            acknowledged = true
        } catch let request as InkBotPluginDeployment.Review {
            stage = ""
            guard same(origin) else { clear(); return }
            result = String(localized: "Hermes asks you to confirm the scan result. Nothing is installed yet.")
            review = request
            return
        } catch {
            let reason = PageStates.scrubbed(CapabilitiesStore.detail(error))
            if case .plugin(let item) = change {
                let detail = failureDetail(error)
                pluginFailure = PluginFailure(item: item, reason: reason, detail: detail)
                FailureAlert.present(title: String(localized: "Couldn’t Install \(item.title)"), reason: reason, detail: detail,
                                     from: InkBotToast.frontController()) { [item] in
                    Task { await prepare(item) }
                }
                message = ""
            } else {
                message = String(localized: "The result was not confirmed. \(reason) Check the latest state before deciding whether to retry.")
            }
        }
        stage = ""
        transfer.step = String(localized: "Reading back the result")
        guard same(origin) else { clear(); result = String(localized: "The connection changed; the result is to be verified."); return }
        await refresh(keeping: message)
        guard same(origin) else { return }
        let outcome: String
        let notification: String
        var success = false
        switch change {
        case .plugin(let item):
            if acknowledged { pluginFailure = nil }
            let state = plugins.first { $0.id == item.id }?.state
            if acknowledged && state == "current" && (item.id != "inkbot-bridge" || verifiedProfile == profile) {
                outcome = String(localized: "Verified")
                notification = item.title + String(localized: " is ready")
                success = true
                result = notification
            } else if !acknowledged && state == "missing" {
                outcome = String(localized: "Not installed")
                notification = item.title + String(localized: " is not installed; see why")
            } else if acknowledged && state == "blocked" {
                outcome = String(localized: "Needs setup")
                notification = item.title + String(localized: " is installed and needs setup")
            } else if acknowledged && state == "disabled" {
                outcome = String(localized: "Needs enabling")
                notification = item.title + String(localized: " is installed and needs enabling")
            } else if acknowledged && state == "restart" {
                outcome = String(localized: "Needs re-check")
                notification = item.title + String(localized: " needs a restart or re-check")
            } else {
                outcome = String(localized: "To verify")
                notification = item.title + String(localized: " readiness was not confirmed; see details")
            }
        case .files(let files, let restoring):
            success = acknowledged && verifiedProfile == profile && files.allSatisfy { file in
                guard let entry = entries.first(where: { $0.id == file.id }) else { return false }
                return file.verified(after: entry, restore: restoring)
            }
            outcome = success ? String(localized: "Read back") : String(localized: "To verify")
            notification = success ? (restoring ? String(localized: "Skills restored") : String(localized: "Skills deployed")) : String(localized: "Skill changes to verify")
        }
        record(change, acknowledged: acknowledged, outcome: outcome)
        InkBotExtensionNotice.send(notification, success: success)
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
            List {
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
            }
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
            List {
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
            }
            .inkBotGroupedPage()
            .navigationTitle("Review deployment").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(replacements.isEmpty ? String(localized: "Deploy \(approved.count) items") : String(localized: "Deploy \(approved.count) items, including \(replacements.count) overwrites")) {
                    confirm(approved)
                }.buttonStyle(.borderedProminent).disabled(approved.isEmpty).padding()
                    .frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
    }
}
