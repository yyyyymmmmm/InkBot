// More › Messaging (docs/spec/3x-morepages.md §12): the list of messaging apps with a status line each, and a
// platform's page (On, Keys, Test Connection, Who Can Message This Bot, Setup Guide, the restart notice).
// Wording: `V/i18n/en.ts` messaging, with the phone rewrites of `B/fe-pages-gates.ts`, in the app's Title Case.

import SwiftUI
import UIKit

extension MorePages {
    static func installMessaging() {
        factories["messaging"] = { context in MessagingPages.list(context) }
    }
}

/// The search field behind the bar's magnifier, for a SwiftUI list page (Messaging, Webhooks).
final class MessagingPageSearch: NSObject, UISearchResultsUpdating {
    let controller = UISearchController(searchResultsController: nil)
    var capsule: PageBarCapsule?
    private let changed: (String) -> Void

    init(page: String, placeholder: String, changed: @escaping (String) -> Void) {
        self.changed = changed
        super.init()
        controller.searchResultsUpdater = self
        controller.obscuresBackgroundDuringPresentation = false
        controller.searchBar.placeholder = placeholder
        controller.searchBar.searchTextField.accessibilityIdentifier = "\(page).search.field"
    }

    func updateSearchResults(for searchController: UISearchController) {
        changed(searchController.searchBar.text ?? "")
        capsule?.updateSearchState()
    }
}

@MainActor
enum MessagingPages {
    static func list(_ context: MorePages.Context) -> UIViewController {
        let model = MessagingModel(context: context)
        let page = MorePageController(title: String(localized: "Messaging"), identifier: "messaging.page", MessagingListView(model: model))
        model.host = page
        let search = MessagingPageSearch(page: "messaging", placeholder: String(localized: "Search")) { [weak model] in model?.query = $0 }
        let capsule = PageBarCapsule(host: page, configuration: .init(page: "messaging", search: search.controller))
        capsule.install()
        search.capsule = capsule
        if DeviceWord.isMac {
            hideSearchWhileUnavailable(model, capsule)
        } else {
            let button = UIButton(type: .system)
            button.accessibilityIdentifier = "more.bot-picker"
            page.navigationItem.titleView = button
            observeScope(model, button)
        }
        page.retained = [model, search, capsule]
        page.keyRefresh = { [weak model] in Task { await model?.refresh() } }   // [Mac UI check 2026-11-13] ⌘R, as a pull (the Mac has no pull)
        page.onAppear = { [weak model, weak capsule] in
            capsule?.restoreIfTyped()
            model?.front = nil
            model?.appear()
        }
        page.onDisappear = { [weak model, weak page] in
            // Still on the stack under a platform's page: keep following the link.
            if page?.navigationController == nil { model?.disappear() }
        }
        return page
    }

    private static func observeScope(_ model: MessagingModel, _ button: UIButton) {
        let (name, bots, profile) = withObservationTracking {
            (model.botName, model.context.botChoices, model.profile)
        } onChange: { [weak model, weak button] in
            Task { @MainActor in
                if let model, let button { observeScope(model, button) }
            }
        }
        let menu = bots.count > 1 ? UIMenu(children: bots.map { bot in
            UIAction(title: bot.name, state: profile == bot.id ? .on : .off) { [weak model] _ in
                guard let model, model.profile != bot.id, model.context.botChoices.contains(where: { $0.id == bot.id }) else { return }
                Haptics.play(.selection)
                model.profile = bot.id
            }
        }) : nil
        AgentScopeTitle.update(button, title: String(localized: "Messaging"), name: name, menu: menu)
    }

    /// [mac-audit] Owner 2026-11-02 (#21): no search magnifier over "Not Available on This Hermes".
    private static func hideSearchWhileUnavailable(_ model: MessagingModel, _ capsule: PageBarCapsule) {
        withObservationTracking {
            capsule.searchItem?.isHidden = model.isUnavailable
        } onChange: { [weak model, weak capsule] in
            Task { @MainActor in
                guard let model, let capsule else { return }
                hideSearchWhileUnavailable(model, capsule)
            }
        }
    }

    static func open(_ platform: MessagingPlatform, model: MessagingModel) {
        guard let navigation = MorePages.activeStack(from: model.host) else { return }
        let page = MorePageController(title: DeviceWord.isMac ? platform.name : "", identifier: "messaging.platform.page",
                                      MessagingPlatformView(model: model, platformId: platform.id))
        page.keyRefresh = { [weak model] in Task { await model?.refresh() } }   // [Mac UI check 2026-11-13] ⌘R, as a pull (the Mac has no pull)
        page.onAppear = { [weak model, weak page] in model?.front = page }
        navigation.pushViewController(page, animated: !InkBotMotion.reduced)
    }

    /// The app's key page (Settings › Keys) over this platform's keys.
    /// `-InkBotPagesReadOnly YES` (DEBUG): these pages show no write control, as on a read-only gateway.
    static var debugReadOnly: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "InkBotPagesReadOnly")
        #else
        return false
        #endif
    }

    static func openKey(_ key: MessagingEnvVar, platform: MessagingPlatform, model: MessagingModel) {
        guard !model.readOnly, let navigation = MorePages.activeStack(from: model.front ?? model.host) else { return }
        let keys = EnvKeysModel(api: nil, readOnly: model.readOnly)
        let id = platform.id, name = platform.name
        keys.store = EnvKeyStore(
            load: { [weak model] in model?.platform(id)?.envVars.map(\.info) ?? [] },
            save: { [weak model] key, value in try await model?.saveKey(id, key, value) },
            remove: { [weak model] key in try await model?.removeKey(id, key) },
            removeFooter: { String(localized: "Removes \($0) from \(HostWord.phrase). \(name) may stop working until you add it again.") })
        keys.vars = platform.envVars.map(\.info)
        keys.loaded = true
        let page = MorePageController(title: key.label, identifier: "messaging.key.page",
                                      EnvKeyEditor(key: key.key, label: key.label, model: keys))
        page.retained = [keys]
        navigation.pushViewController(page, animated: !InkBotMotion.reduced)
    }

    static func openTelegram(model: MessagingModel) {
        guard model.canWrite, let host = model.front ?? model.host, host.presentedViewController == nil else { return }
        let setup = model.telegramSetup()
        let profile = model.profile
        let page = MorePageController(title: String(localized: "Set Up with Telegram"), identifier: "messaging.telegram.sheet", TelegramSetupView(setup: setup))
        page.retained = [setup]
        page.onDisappear = { [weak page] in
            // Closed (✕ or a swipe): before Finish the pairing is given back.
            if page?.navigationController?.presentingViewController == nil || page?.navigationController?.isBeingDismissed == true {
                setup.close()
            }
        }
        setup.onApplied = { [weak model, weak page] applied in
            page?.dismiss(animated: true)
            model?.telegramApplied(applied, for: profile)
        }
        setup.onFinishRefused = { PagesHaptics.error() }
        let sheet = ChatSheet.wrap(page, title: String(localized: "Set Up with Telegram"), detents: [.large()])
        host.present(sheet, animated: true)
        setup.start()
    }
}

// MARK: - Shared channel identity

/// Names on the wire are identifiers, not search terms. Only exact IDs and
/// known spelling variants get a brand. Custom bridges keep their own name.
nonisolated enum MessagingChannelIdentity {
    static func key(_ id: String) -> String {
        let id = ChatSource.id(id)
        switch id {
        case "wechat": return "weixin"
        case "wecom_callback", "wechat-work": return "wecom"
        case "qqbot": return "qq"
        case "google_chat", "google-chat": return "googlechat"
        case "msteams", "teams", "microsoft-teams": return "microsoftteams"
        case "home_assistant": return "homeassistant"
        case "lark": return "feishu"
        default: return id
        }
    }

    static func artwork(_ id: String) -> String? {
        let id = key(id)
        switch id {
        case "dingtalk", "wecom", "feishu", "googlechat", "qq", "yuanbao", "line", "simplex":
            return "ChannelLogos/\(id)"
        default: return nil
        }
    }

    static func purpose(_ id: String) -> String? {
        switch key(id) {
        case "telegram": String(localized: "Message your agent in Telegram")
        case "whatsapp": String(localized: "Chat with your agent on WhatsApp")
        case "weixin": String(localized: "Ask your agent a question in WeChat")
        case "qq": String(localized: "Chat with your agent in QQ")
        case "feishu", "wecom", "dingtalk", "slack", "microsoftteams", "googlechat", "mattermost":
            String(localized: "Bring your agent into team conversations")
        case "discord": String(localized: "Answer questions in your community")
        case "signal", "line", "simplex", "imessage", "bluebubbles", "matrix":
            String(localized: "Talk to your agent in your messaging app")
        case "email": String(localized: "Send requests to your agent by email")
        case "sms": String(localized: "Send requests by text message")
        case "webhook": String(localized: "Send events from another service")
        case "api_server": String(localized: "Send requests from your own app")
        default: nil
        }
    }
}

/// Shared by both channel directories and their detail pages. Always local:
/// opening a directory never reveals the gateway's channel IDs to a logo service.
struct MessagingChannelMark: View {
    let id: String
    var symbol: String? = nil
    var size: CGFloat = 42

    var body: some View {
        let key = MessagingChannelIdentity.key(id)
        let side = InkBotFont.scaled(size)
        let shape = RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
        Group {
            if let name = MessagingChannelIdentity.artwork(id) {
                Image(name).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: side, height: side).clipShape(shape)
            } else if let mark = ConnectorBrand(rawValue: key) {
                CatalogLogo(name: mark.rawValue, slugs: [], size: size)
            } else if case .brand(let name) = ChatSource.mark(key).mark {
                let rgb = ChatSource.mark(key).color
                let ink = Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
                Image("Platforms/\(name)").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: side * 0.71, height: side * 0.71)
                    .foregroundStyle(.white)
                    .frame(width: side, height: side).background(ink, in: shape)
            } else {
                Image(systemName: fallback(key))
                    .font(Font.inkBotSystem(size: size * 0.49, weight: .medium))
                    .foregroundStyle(Color.inkBotTint)
                    .frame(width: side, height: side).background(Color.inkBotAccentSoft, in: shape)
            }
        }
        .accessibilityHidden(true)
    }

    private func fallback(_ key: String) -> String {
        if let symbol, UIImage(systemName: symbol) != nil { return symbol }
        if case .symbol(let name) = ChatSource.mark(key).mark { return name }
        return "bubble.left.and.bubble.right.fill"
    }
}

// MARK: - List

/// A channel can be configured and still be unreachable. Keep the setup
/// directory separate from status, so an error never hides a channel.
private struct MessagingDirectory: View {
    @Bindable var model: MessagingModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch model.phase {
        case .loading:
            MoreSkeleton(tile: true, label: String(localized: "Loading messaging apps…")) { model.reload() }
        case .failed(let reason):
            MoreErrorState(title: String(localized: "Couldn’t Load Messaging"), reason: reason) { model.reload() }
        case .loaded:
            VStack(spacing: 0) {
                if model.hasAny, !model.searching {
                    InkBotSegmentedTabs(tabs: [MessagingModel.Tab.added, .available],
                                    title: { $0 == .added ? String(localized: "Added") : String(localized: "Available to Add") },
                                    selection: $model.tab, identifier: "messaging.tabs")
                        .padding(.horizontal, dp(20))
                        .padding(.vertical, dp(10))
                }
                directory
                    .id(model.profile)
            }
        }
    }

    private var directory: some View {
        let shown = model.shown
        let catalog = model.shownAvailable
        let added = shown.filter(model.isAdded)
        let ready = shown.filter { !model.isAdded($0) }
        let others = model.platforms.filter { !model.isAdded($0) }
        return List {
            if model.refreshFailed {
                Section {
                    Text("Couldn’t refresh. Showing the last list.").foregroundStyle(Color.inkBotLabel2)
                    Button("Try Again") { model.reload() }
                }
            } else if !model.online {
                Section { Text(MorePages.offlineFooter).foregroundStyle(Color.inkBotLabel2) }
            }
            if !model.hasAny {
                Section {
                    MoreEmptyState(symbol: "bubble.left.and.bubble.right", title: String(localized: "No Messaging Apps"),
                                   text: String(localized: "This gateway has no messaging apps to set up.")) {
                        Button("Refresh") { model.reload() }.inkBotBorderedButtonStyle()
                    }
                    .inkBotListedEmptyState(minHeight: dp(320))
                    .listRowBackground(Color.clear)
                }
            } else if shown.isEmpty, catalog.isEmpty {
                empty
            } else {
                if !added.isEmpty { managed(added) }
                if !ready.isEmpty { discover(ready) }
                if !catalog.isEmpty {
                    Section {
                        ForEach(catalog) { item in
                            MessagingCatalogRow(item: item, installing: model.installingCatalog.contains(item.name),
                                                canWrite: model.canWrite) { model.askInstallCatalog(item) }
                        }
                    } header: {
                        heading(String(localized: "Available to Install"), catalog.count)
                    } footer: {
                        InkBotSectionFooter { Text("Catalog messaging plugins install directly into \(model.botName).") }
                    }
                }
                if !model.searching, model.tab == .added, !model.readOnly, !others.isEmpty || !model.available.isEmpty {
                    explore(others)
                }
            }
        }
        .inkBotSettingsSpacing()
        .listStyle(.insetGrouped)
        #if targetEnvironment(macCatalyst)
        .listSectionSpacing(dp(20))
        .contentMargins(.horizontal, dp(20), for: .scrollContent)
        .contentMargins(.top, dp(10), for: .scrollContent)
        #endif
        .inkBotGroupedPage()
        .refreshable { await model.refresh() }
        .accessibilityIdentifier("messaging.list")
    }

    private var empty: some View {
        Section {
            if model.searching {
                InkBotEmptyState.searchView(model.query, placement: .inline)
                    .inkBotListedEmptyState(minHeight: dp(280))
                    .listRowBackground(Color.clear)
            } else {
                let added = model.tab == .added
                InkBotEmptyStateView(symbol: "bubble.left.and.bubble.right", title: added
                                 ? String(localized: "No channels added yet.") : String(localized: "No channels available to add."),
                                 text: nil, placement: .row) {
                    Button(added ? String(localized: "Available to Add") : String(localized: "Added")) {
                        model.tab = added ? .available : .added
                    }
                    .inkBotBorderedButtonStyle()
                    .accessibilityIdentifier("messaging.switch-tabs")
                }
                .listRowBackground(Color.clear)
            }
        }
    }

    private func heading(_ title: String, _ count: Int) -> some View {
        ConnectorGroupHeader(title: title, count: count)
            .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
    }

    @ViewBuilder private func managed(_ rows: [MessagingPlatform]) -> some View {
        let attention = rows.filter { model.needsAttention($0) }
        let other = rows.filter { !model.needsAttention($0) }
        if !attention.isEmpty {
            section(attention, title: String(localized: "Needs Attention"))
        }
        if !other.isEmpty {
            section(other, title: String(localized: "Channel Status"))
        }
    }

    @ViewBuilder private func discover(_ rows: [MessagingPlatform]) -> some View {
        if !model.searching, !model.readOnly, let telegram = rows.first(where: { $0.id == "telegram" }) {
            Section { telegramCard(telegram) }
            let remaining = rows.filter { $0.id != telegram.id }
            if !remaining.isEmpty { section(remaining, title: String(localized: "More Channels")) }
        } else {
            section(rows, title: String(localized: "Available to Add"))
        }
    }

    private func section(_ rows: [MessagingPlatform], title: String) -> some View {
        Section {
            ForEach(rows) { platform in
                let added = model.isAdded(platform)
                let status = model.status(platform)
                let pending = model.pendingCount(platform)
                Button { MessagingPages.open(platform, model: model) } label: {
                    HStack(spacing: dp(14)) {
                        MessagingChannelMark(id: platform.id, symbol: platform.symbol)
                        VStack(alignment: .leading, spacing: dp(4)) {
                            Text(platform.name).font(Font.inkBot(.callout, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                            if added {
                                MessagingStatusLine(status: status, lines: typeSize.isAccessibilitySize ? 6 : 2)
                            } else {
                                Text(model.purpose(platform))
                                    .font(Font.inkBot(.footnote))
                                    .foregroundStyle(Color.inkBotLabel2)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            }
                            if pending > 0, typeSize.isAccessibilitySize { pendingWord(pending) }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if pending > 0, !typeSize.isAccessibilitySize { pendingWord(pending) }
                        if !added, model.canWrite, !typeSize.isAccessibilitySize {
                            Text("Set up").font(Font.inkBot(.footnote, weight: .semibold))
                                .foregroundStyle(Color.inkBotTint)
                                .padding(.horizontal, dp(14)).frame(minHeight: dp(34))
                                .background(Color.inkBotAccentSoft, in: Capsule())
                        } else { SettingsChevron() }
                    }
                    .padding(.vertical, dp(8))
                    .frame(minHeight: dp(76))
                    .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle.card)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(platform.name), \(status.text)")
                .accessibilityValue(pending > 0 ? String(localized: "\(pending) pending") : "")
                .accessibilityHint(added ? String(localized: "View status and messaging access") : model.purpose(platform))
                .accessibilityIdentifier("messaging.row.\(platform.id)")
                .connectedRowInsets()
            }
        } header: { heading(title, rows.count) }
    }

    private func pendingWord(_ count: Int) -> some View {
        Text("\(count) pending")
            .font(Font.inkBot(.footnote, weight: .medium))
            .foregroundStyle(Color.inkBotTint)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Open setup instructions first. Creating a pairing takes another, explicit tap.
    private func telegramCard(_ telegram: MessagingPlatform) -> some View {
        Button { MessagingPages.open(telegram, model: model) } label: {
            HStack(spacing: dp(12)) {
                VStack(alignment: .leading, spacing: dp(10)) {
                    HStack(spacing: dp(6)) {
                        MessagingChannelMark(id: telegram.id, size: 23)
                        Text(telegram.name).font(Font.inkBot(.footnote, weight: .semibold))
                    }
                    Text("Chat with \(model.botName) in Telegram")
                        .font(Font.inkBot(.title3, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Label("See how to set it up", systemImage: "arrow.right")
                        .labelStyle(.titleAndIcon)
                        .font(Font.inkBot(.footnote, weight: .medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.leading)
                if !typeSize.isAccessibilitySize, let bot = model.context.botChoices.first(where: { $0.id == model.profile }) {
                    ZStack {
                        Circle().fill(Color.inkBotAccentSoft)
                        HeadImage(raw: bot.head, profile: bot.id, size: dp(58))
                            .background(Color.white, in: Circle())
                            .padding(dp(4))
                            .background(Color.white, in: Circle())
                        Image(systemName: "ellipsis.bubble.fill")
                            .font(Font.inkBot(.largeTitle))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.inkBotOnTintFill, Color.inkBotTintFill)
                            .offset(x: dp(31), y: -dp(28))
                    }
                    .frame(width: dp(98), height: dp(98))
                    .accessibilityHidden(true)
                }
            }
            .padding(dp(20))
            .background(Color.inkBotGroupedCard)
            .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(telegram.name), \(model.status(telegram).text)")
        .accessibilityHint("Chat with \(model.botName) in Telegram")
        .accessibilityIdentifier("messaging.row.telegram")
        .listRowInsets(EdgeInsets())
    }

    private func explore(_ rows: [MessagingPlatform]) -> some View {
        let logos = Array((rows.map(\.id) + model.available.map(\.name)).prefix(3))
        return Section {
            Button {
                Haptics.play(.selection)
                model.tab = .available
            } label: {
                HStack(spacing: dp(14)) {
                    if !typeSize.isAccessibilitySize {
                        HStack(spacing: -dp(8)) {
                            ForEach(Array(logos.enumerated()), id: \.offset) { _, id in
                                MessagingChannelMark(id: id, size: 32)
                                    .padding(dp(2)).background(.white, in: RoundedRectangle(cornerRadius: dp(10)))
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text("Add a channel").font(Font.inkBot(.callout, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                        Text("Chat with \(model.botName) in other apps")
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsChevron()
                }
                .padding(dp(16)).background(Color.inkBotAccentSoft.opacity(0.68))
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.card)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("messaging.explore")
            .listRowInsets(EdgeInsets())
        }
    }
}

struct MessagingListView: View {
    let model: MessagingModel

    var body: some View {
        if DeviceWord.isMac { desktop } else { MessagingDirectory(model: model) }
    }

    @ViewBuilder private var desktop: some View {
        switch model.phase {
        case .loading:
            MoreSkeleton(tile: true, label: String(localized: "Loading messaging apps…")) { model.reload() }
        case .failed(let reason):
            if DeviceWord.isMac, model.isUnavailable {
                // [mac-audit] Owner 2026-11-02 (#21): the state alone, with no Bot picker over it.
                MoreErrorState(title: String(localized: "Couldn’t Load Messaging"), reason: reason) { model.reload() }
            } else if model.showsBotPicker, DeviceWord.isMac {
                // [mac] Stress test 2026-10-28 #9: centred under the picker, no card, in both looks.
                MoreStateUnderPicker(bots: model.context.botChoices, selection: profile) {
                    MoreErrorState(title: String(localized: "Couldn’t Load Messaging"), reason: reason) { model.reload() }
                }
            } else if model.showsBotPicker {
                List { Group {
                    picker
                    Section {
                        MoreErrorState(title: String(localized: "Couldn’t Load Messaging"), reason: reason) { model.reload() }
                            .inkBotListedEmptyState(minHeight: dp(380))   // [mac] Stress test 2026-10-28 #9
                            .listRowBackground(Color.clear)
                    }
                }.inkBotMacSettingsRowInsets() }
                .inkBotSettingsSpacing()
                .settingsList()
                #if targetEnvironment(macCatalyst)
                .contentMargins(.top, MacInset.top(otherwise: 0), for: .scrollContent)   // the first card at Capabilities' height (UX study #174)   // [mac] Stress test 2026-10-28 #53
                #endif
            } else {
                MoreErrorState(title: String(localized: "Couldn’t Load Messaging"), reason: reason) { model.reload() }
            }
        case .loaded:
            list
        }
    }

    private var profile: Binding<String> { Binding(get: { model.profile }, set: { model.profile = $0 }) }

    @ViewBuilder private var picker: some View {
        if model.showsBotPicker {
            Section {
                MoreBotPicker(bots: model.context.botChoices, selection: profile)
            }
        }
    }

    @ViewBuilder private var list: some View {
        let rows = model.shown
        let catalogRows = model.shownAvailable
        let hasAny = model.hasAny
        if !hasAny, !model.showsBotPicker {
            MoreEmptyState(symbol: "bubble.left.and.bubble.right", title: String(localized: "No Messaging Apps"),
                           text: String(localized: "This gateway has no messaging apps to set up."))
        } else if !hasAny, DeviceWord.isMac {
            // [mac] Stress test 2026-10-28 #9: centred under the picker, no card, in both looks.
            MoreStateUnderPicker(bots: model.context.botChoices, selection: profile) {
                MoreEmptyState(symbol: "bubble.left.and.bubble.right", title: String(localized: "No Messaging Apps"),
                               text: String(localized: "This gateway has no messaging apps to set up."))
            }
        } else {
            List { Group {
                picker
                if hasAny, !model.searching {
                    CapabilityTabs(options: [(String(localized: "Added"), MessagingModel.Tab.added),
                                             (String(localized: "Available to Add"), .available)],
                                   selection: Binding(get: { model.tab }, set: { model.tab = $0 }),
                                   identifier: "messaging.tabs")
                }
                if model.refreshFailed {
                    Section {
                        Text("Couldn’t refresh. Showing the last list.").foregroundStyle(Color.inkBotLabel2)
                        Button("Try Again") { model.reload() }
                    }
                }
                if !hasAny {
                    Section {
                        MoreEmptyState(symbol: "bubble.left.and.bubble.right", title: String(localized: "No Messaging Apps"),
                                       text: String(localized: "This gateway has no messaging apps to set up."))
                            .inkBotListedEmptyState(minHeight: dp(320))   // [mac] Stress test 2026-10-28 #9
                            .listRowBackground(Color.clear)
                    }
                } else if rows.isEmpty, catalogRows.isEmpty, !model.searching {
                    Section {
                        Text(model.tab == .added ? String(localized: "No channels added yet.") : String(localized: "No channels available to add."))
                            .foregroundStyle(Color.inkBotLabel2)
                            .padding(.vertical, dp(8))
                    }
                } else if rows.isEmpty, catalogRows.isEmpty {
                    Section {
                        InkBotEmptyState.searchView(model.query, placement: .inline)
                            .inkBotListedEmptyState(minHeight: dp(280))   // [mac] Stress test 2026-10-28 #9
                            .listRowBackground(Color.clear)
                    }
                } else {
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { platform in
                                Button { MessagingPages.open(platform, model: model) } label: {
                                    MessagingRow(platform: platform, status: model.status(platform), added: model.isAdded(platform))
                                }
                                .accessibilityIdentifier("messaging.row.\(platform.id)")
                            }
                        } header: { InkBotSectionLabel {
                            // The scope: these are this bot's apps (Status & Maintenance lists the whole gateway's).
                            if !model.showsBotPicker { Text("For \(model.botName)") }
                        } } footer: { InkBotSectionFooter {
                            if !model.online, !model.readOnly { Text(MorePages.offlineFooter) }
                        } }
                    }
                    if !catalogRows.isEmpty, !model.readOnly {
                        Section {
                            ForEach(catalogRows) { item in
                                MessagingCatalogRow(
                                    item: item,
                                    installing: model.installingCatalog.contains(item.name),
                                    canWrite: model.canWrite
                                ) {
                                    model.askInstallCatalog(item)
                                }
                            }
                        } header: { InkBotSectionLabel {
                            Text("Available to Install")
                        } } footer: { InkBotSectionFooter {
                            Text("Catalog messaging plugins install directly into \(model.botName).")
                        } }
                    }
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotSettingsSpacing()
            .settingsList()
            #if targetEnvironment(macCatalyst)
            .contentMargins(.top, MacInset.top(otherwise: 0), for: .scrollContent)   // the first card at Capabilities' height (UX study #174)   // [mac] Stress test 2026-10-28 #53
            #endif
            .refreshable { await model.refresh() }
            .accessibilityIdentifier("messaging.list")
        }
    }
}

struct MessagingCatalogRow: View {
    var item: MessagingCatalogPlatform
    var installing: Bool
    var canWrite: Bool
    var install: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stack = typeSize.isAccessibilitySize
        let row = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(8)))
                        : AnyLayout(HStackLayout(alignment: .center, spacing: dp(12)))
        let title = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4)))
                          : AnyLayout(HStackLayout(spacing: dp(6)))
        row {
            MessagingChannelMark(id: item.name, symbol: "puzzlepiece.extension.fill", size: DeviceWord.isMac ? 30 : 42)
            VStack(alignment: .leading, spacing: dp(4)) {
                title {
                    Text(item.title)
                        .font(Font.inkBot(.body, weight: .medium))
                        .foregroundStyle(Color.inkBotLabel)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.badgeWord)
                        .font(Font.inkBot(.caption, weight: .medium))
                        .foregroundStyle(Color.inkBotLabel2)
                        .padding(.horizontal, dp(6))
                        .padding(.vertical, dp(2))
                        .background(Color.inkBotFill3, in: Capsule())
                }
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(stack ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item.isBlocked, !item.blockedReason.isEmpty {
                    Text(item.blockedReason)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !stack { Spacer(minLength: 8) }
            if installing {
                ProgressView()
                    .controlSize(.small)
                    .frame(minWidth: dp(52))
                    .accessibilityLabel("Installing \(item.title)")
            } else {
                Button(item.isBlocked ? String(localized: "Details") : String(localized: "Install"), action: install)
                    .inkBotRowActionButtonStyle()
                    .disabled(!canWrite)
                    .accessibilityLabel(item.isBlocked ? String(localized: "Details for \(item.title)") : String(localized: "Install \(item.title)"))
                    .accessibilityIdentifier("messaging.catalog.\(item.name)")
            }
        }
        .padding(.vertical, DeviceWord.isMac ? 0 : dp(6))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messaging.catalog.row.\(item.name)")
    }
}

extension MessagingStatus.Tone {
    var color: Color {
        switch self {
        case .good: return Color.inkBotGreen
        case .muted: return Color.inkBotLabel2
        case .warn: return Color.inkBotOrange
        case .bad: return Color.inkBotRed
        }
    }
}

/// A status dot and its words; an error is written in red.
struct MessagingStatusLine: View {
    var status: MessagingStatus
    var lines = 2

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
            Circle().fill(status.tone.color).frame(width: dp(8), height: dp(8)).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                .accessibilityHidden(true)
            Text(status.text)
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(status.tone == .bad ? Color.inkBotRed : Color.inkBotLabel2)
                .lineLimit(typeSize.isAccessibilitySize ? nil : lines)
                .multilineTextAlignment(.leading)
        }
    }
}

struct MessagingRow: View {
    var platform: MessagingPlatform
    var status: MessagingStatus
    var added: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: dp(12)) {
            MessagingChannelMark(id: platform.id, symbol: platform.symbol, size: 30)
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(platform.name).font(Font.inkBot(.body, weight: .medium)).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                if added {
                    MessagingStatusLine(status: status)
                } else if !platform.description.isEmpty {
                    Text(platform.description)
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .multilineTextAlignment(.leading)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
            }
            Spacer(minLength: 8)
            SettingsChevron()
                .accessibilityHidden(true)
        }
        // [Mac AAA 2026-11-16] The list's own row margins are room enough on the Mac: with 6 more each two-line row
        // stood 70 pt tall, a third taller than Jobs' two-line rows beside it.
        .padding(.vertical, DeviceWord.isMac ? 0 : dp(6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(platform.name), \(status.text)")
    }
}

// MARK: - A platform's page

struct MessagingPlatformView: View {
    let model: MessagingModel
    let platformId: String
    @State private var advancedOpen = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let platform = model.platform(platformId) {
            if model.isPreview {
                // Tapping a warm row pushes immediately, but keys and actions require a current answer.
                List {
                    if !DeviceWord.isMac { summary(platform) }
                    Section {
                        if DeviceWord.isMac, !platform.description.isEmpty { Text(platform.description) }
                        if model.refreshFailed {
                            Text("Couldn’t Refresh").foregroundStyle(Color.inkBotLabel2)
                            Button("Try Again") { model.reload() }
                        } else {
                            ProgressView("Loading…")
                        }
                    }
                }
                .inkBotSettingsSpacing()
                .settingsList()
            } else {
                ScrollViewReader { proxy in
                    page(platform, proxy: proxy)
                }
            }
        } else {
            MoreEmptyState(symbol: "bubble.left.and.bubble.right", title: String(localized: "No Longer Listed"),
                           text: String(localized: "Your gateway no longer lists this messaging app."))
        }
    }

    private func summary(_ platform: MessagingPlatform) -> some View {
        Section {
            VStack(alignment: .leading, spacing: dp(14)) {
                HStack(spacing: dp(14)) {
                    MessagingChannelMark(id: platform.id, symbol: platform.symbol, size: 62)
                    VStack(alignment: .leading, spacing: dp(6)) {
                        Text(platform.name)
                            .font(Font.inkBot(.title, weight: .bold))
                            .foregroundStyle(Color.inkBotLabel)
                            .accessibilityAddTraits(.isHeader)
                        Text("For \(model.botName)")
                            .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
                MessagingStatusLine(status: model.status(platform), lines: 8)
                    .accessibilityIdentifier("messaging.platform.status")
                if model.status(platform).tone != .bad {
                    Text(model.purpose(platform))
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: dp(4), leading: dp(2), bottom: dp(2), trailing: dp(2)))
            .listRowBackground(Color.clear)
        }
    }

    private func page(_ platform: MessagingPlatform, proxy: ScrollViewProxy) -> some View {
        List { Group {
            if !DeviceWord.isMac {
                summary(platform)
                if model.refreshFailed {
                    Section {
                        Text("Couldn’t refresh. Showing the last list.").foregroundStyle(Color.inkBotLabel2)
                        Button("Try Again") { model.reload() }
                    }
                }
                if model.pendingCount(platform) > 0 {
                    Section {
                        Button {
                            if InkBotMotion.reduced { proxy.scrollTo("messaging.people", anchor: .top) }
                            else { withAnimation { proxy.scrollTo("messaging.people", anchor: .top) } }
                        } label: {
                            HStack {
                                Label("Review requests", systemImage: "person.2.badge.gearshape")
                                Spacer()
                                Text("\(model.pendingCount(platform)) pending").font(Font.inkBot(.footnote))
                                Image(systemName: "arrow.down").accessibilityHidden(true)
                            }
                            .frame(minHeight: dp(44))
                        }
                        .accessibilityIdentifier("messaging.review")
                    }
                }
            } else {
                Section {
                VStack(alignment: .leading, spacing: dp(8)) {
                    if !platform.description.isEmpty {
                        Text(platform.description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MessagingStatusLine(status: model.status(platform), lines: 6)
                        .accessibilityIdentifier("messaging.platform.status")
                }
                .padding(.vertical, dp(6))
                }
            }
            if platform.id == "telegram", !platform.configured, !model.readOnly {
                Section {
                    if DeviceWord.isMac {
                        // [macpass-settings2] The page's first step as the Mac's blue push button, not a bold link row.
                        HStack {
                            Button("Set Up with Telegram") { MessagingPages.openTelegram(model: model) }
                                .buttonStyle(MacPushButtonStyle(kind: .prominent))
                                .disabled(!model.canWrite)
                                .accessibilityIdentifier("messaging.telegram.setup")
                            Spacer(minLength: 0)
                        }
                        .macBareRow()
                    } else {
                        Button { MessagingPages.openTelegram(model: model) } label: {
                            Label("Set Up with Telegram", systemImage: "paperplane.fill")
                                .frame(maxWidth: .infinity, minHeight: dp(44))
                        }
                        .inkBotGlassProminentButtonStyle()
                        .disabled(!model.canWrite)
                        .accessibilityIdentifier("messaging.telegram.setup")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                } footer: { InkBotSectionFooter {
                    Text("Hermes creates the bot and finds your Telegram user ID for you. You confirm it in Telegram.")
                } }
            }
            if let hint = model.credentialsHint(for: platform.id), !model.readOnly {
                Section {
                    Label(hint, systemImage: "key.fill")
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotOrange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("messaging.platform.credentials-hint")
                }
            }
            if model.showsRestartNotice {
                if case .finished(ok: true, _) = model.restart.phase, !model.restartNeeded {
                    Section { GatewayRestartProgress(run: model.restart).padding(.vertical, dp(6)) }
                } else {
                    GatewayRestartNotice(text: model.restartNoticeText(for: platform.id), run: model.restart, canWrite: model.canWrite) { model.askRestart() }
                }
            }
            if !DeviceWord.isMac, !platform.configured, let url = platform.guide {
                guide(url)
            }
            Section {
                if model.readOnly {
                    LabeledContent("On", value: platform.enabled ? "Yes" : "No")
                } else {
                    Toggle(isOn: Binding(get: { platform.enabled }, set: { model.setEnabled(platform.id, $0) })) {
                        HStack(spacing: dp(10)) {
                            if DeviceWord.isMac {
                                Text("On")
                            } else {
                                Text("Enable for \(model.botName)")
                                if model.isBusy("platform:\(platform.id)") { ProgressView().controlSize(.small) }
                            }
                        }
                    }
                        .disabled(!model.canWrite || model.isBusy("platform:\(platform.id)"))
                        .accessibilityIdentifier("messaging.platform.on")
                }
            } footer: { InkBotSectionFooter {
                if !model.online, !model.readOnly { Text(MorePages.offlineFooter) }
            } }
            Section {
                if platform.envVars.isEmpty {
                    Text(model.readOnly ? String(localized: "This messaging app has no keys.") : String(localized: "Nothing to paste for this messaging app. Turn it on with the switch above."))
                        .foregroundStyle(Color.inkBotLabel2)
                        .padding(.vertical, dp(6))
                } else if platform.keys.isEmpty {
                    Text("Every key of this messaging app is under Advanced.").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(6))
                }
                ForEach(platform.keys) { key in keyRow(key, platform) }
            } header: { InkBotSectionLabel { Text("Keys") } }
            .inkBotFormGroup(platform.keys.map { ($0.label, Self.value($0)) })
            if !platform.advancedKeys.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $advancedOpen) {
                        ForEach(platform.advancedKeys) { key in keyRow(key, platform) }
                    } label: {
                        Text("Advanced").foregroundStyle(Color.inkBotLabel)
                    }
                    .inkBotFormGroup(platform.advancedKeys.map { ($0.label, Self.value($0)) })
                    .accessibilityIdentifier("messaging.advanced")
                }
            }
            if !model.readOnly {
                Section {
                    if DeviceWord.isMac {
                        // [macpass-settings2] On the Mac a push button under the form, not a blue link row in a card,
                        // with its answer under it on the page.
                        HStack(spacing: dp(8)) {
                            Button(model.tests[platform.id] == .running ? "Testing…" : "Test Connection") { model.test(platform.id) }
                                .buttonStyle(MacPushButtonStyle(kind: .plain))
                                .disabled(!model.online || model.tests[platform.id] == .running)
                                .accessibilityIdentifier("messaging.test")
                            if model.tests[platform.id] == .running { ProgressView().controlSize(.small) }
                            Spacer(minLength: 0)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: MacInset.side, bottom: 0, trailing: MacInset.side))
                        .inkBotDesktopBareRow()
                    } else {
                    Button {
                        model.test(platform.id)
                    } label: {
                        HStack {
                            Label(model.tests[platform.id] == .running ? "Testing…" : "Test Connection", systemImage: "network")
                            Spacer()
                            if model.tests[platform.id] == .running { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(!model.online || model.tests[platform.id] == .running)
                    .accessibilityIdentifier("messaging.test")
                    }
                    if case .done(let result) = model.tests[platform.id] {
                        Label {
                            Text(result.message).foregroundStyle(result.ok ? Color.green : Color.inkBotRed)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(result.ok ? Color.green : Color.inkBotRed)
                        }
                        .font(Font.inkBot(.subheadline))
                        .padding(.vertical, dp(6))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("messaging.test.result")
                        .macBareRow()
                    }
                }
            }
            people(platform).id("messaging.people")
            if DeviceWord.isMac || platform.configured, let url = platform.guide {
                guide(url)
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .settingsList()
        .refreshable { await model.refresh() }
        .environment(\.openURL, LinkOpener.openURLAction)   // [links-browser]
        .accessibilityIdentifier("messaging.platform.list")
    }

    private func guide(_ url: URL) -> some View {
        Section {
            Button { openURL(url) } label: {
                HStack {
                    Label("Setup Guide", systemImage: "book")
                    Spacer()
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("messaging.guide")
        }
    }

    @ViewBuilder
    private func keyRow(_ key: MessagingEnvVar, _ platform: MessagingPlatform) -> some View {
        let content = HStack(spacing: dp(8)) {
            VStack(alignment: .leading, spacing: dp(4)) {
                InkBotFormRow(value: Self.value(key), valueFont: Font.inkBot(.subheadline)) {
                    Text(key.label).foregroundStyle(Color.inkBotLabel)
                }
                if !key.description.isEmpty {
                    Text(key.description).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !model.readOnly { SettingsChevron().fixedSize() }
        }
        .padding(.vertical, dp(6))
        .contentShape(Rectangle())
        if model.readOnly {
            content.accessibilityElement(children: .combine).accessibilityIdentifier("messaging.key.\(key.key)")
        } else {
            Button { MessagingPages.openKey(key, platform: platform, model: model) } label: { content }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("messaging.key.\(key.key)")
        }
    }

    /// "Set" (with the gateway's redacted preview when it gives one), "Not Set", or "Required".
    static func value(_ key: MessagingEnvVar) -> String {
        guard key.isSet else { return key.required ? String(localized: "Required") : String(localized: "Not Set") }
        // A preview that is all dots or stars says nothing: plain "Set".
        guard let preview = EnvKeys.preview(key.redactedValue), preview.contains(where: { $0.isLetter || $0.isNumber }) else { return String(localized: "Set") }
        return String(localized: "Set · \(preview)")
    }

    @ViewBuilder
    private func people(_ platform: MessagingPlatform) -> some View {
        let waiting = model.pairing.pending(for: platform.id)
        let approved = model.pairing.approved(for: platform.id)
        Section {
            if model.pairingLoading {
                ProgressView("Loading…")
            } else if model.pairingFailed {
                Text("Couldn’t Refresh").foregroundStyle(Color.inkBotLabel2)
                Button("Try Again") { model.reload() }
            } else if waiting.isEmpty, approved.isEmpty {
                Text("No one has asked to message this bot here.").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(6))
            }
            ForEach(waiting) { person in
                HStack(spacing: dp(12)) {
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(person.name).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                        Text([String(localized: "Waiting"), person.age].compactMap { $0 }.joined(separator: " · "))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    Spacer(minLength: 8)
                    if !model.readOnly {
                        Button(model.isBusy("person:\(person.id)") ? String(localized: "Approving…") : String(localized: "Approve")) { model.approve(person) }
                            .inkBotRowActionButtonStyle()
                            .disabled(!model.canWrite || model.isBusy("person:\(person.id)"))
                            .accessibilityIdentifier("messaging.approve.\(person.userId)")
                    }
                }
                .padding(.vertical, dp(6))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("messaging.waiting.\(person.userId)")
            }
            ForEach(approved) { person in
                HStack(spacing: dp(12)) {
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(person.name).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                        Text("Approved").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    Spacer(minLength: 8)
                    if model.isBusy("person:\(person.id)") { ProgressView().controlSize(.small) }
                }
                .padding(.vertical, dp(6))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("messaging.approved.\(person.userId)")
                .springSwipeActions {
                    if model.canWrite {
                        // Asks first, so the row stays put until the answer.
                        SwipeCommand(String(localized: "Remove"), "person.fill.xmark", InkBotPalette.actionRed,
                                     id: "messaging.remove.\(person.userId)") { model.askRemove(person) }
                    }
                }
                .contextMenu {
                    if model.canWrite {
                        Button("Remove", systemImage: "person.fill.xmark", role: .destructive) { model.askRemove(person) }
                    }
                }
            }
        } header: { InkBotSectionLabel {
            Text("Who Can Message This Bot")
        } } footer: { InkBotSectionFooter {
            if !approved.isEmpty, model.canWrite { Text(DeviceWord.isMac ? String(localized: "Control\u{2011}click a person to remove them.") : String(localized: "Swipe a person to remove them.")) }
        } }
    }
}

private extension View {
    /// [macpass-settings2] On the Mac a row drawn on the page (no card), on the form's text column: Test Connection's
    /// answer under its push button.
    @ViewBuilder func macBareRow() -> some View {
        if DeviceWord.isMac {
            listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: MacInset.side, bottom: 0, trailing: MacInset.side))
                .inkBotDesktopBareRow()
        } else {
            self
        }
    }
}
