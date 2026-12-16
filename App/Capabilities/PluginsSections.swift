// Capabilities › Plugins (docs/spec/3x-capabilities.md §9): the bot's plugins with a switch each, Kanban's "Show in
// InkBot", a page per plugin (update, uninstall, settings), Install from Git, and [find-plugins] Find Plugins
// (the Hermes catalog, PluginCatalogPages.swift).

import SwiftUI
import UIKit

// The app icons are local, so cached plugins have the same identity before the catalog loads.
// An exact service match uses its real mark. Other extensions get a symbol for their function.
struct PluginIcon: View {
    var name: String
    var category: PluginCatalogCategory? = nil
    var symbol: String? = nil
    var size: CGFloat = 42

    var brand: String? {
        let id = name.lowercased()
        switch id {
        case "hindsight", "mem0", "obsidian", "treg", "hermes-browser-extension", "unbrowse",
             "openviking", "cognee", "agentmemory", "anarlog", "honcho": return id
        default: return nil
        }
    }

    @ViewBuilder private func mark(_ glyph: String, side: CGFloat) -> some View {
        switch name.lowercased() {
        case "kanban":
            HStack(alignment: .top, spacing: side * 0.055) {
                ForEach([0.55, 0.32, 0.45], id: \.self) { height in
                    RoundedRectangle(cornerRadius: side * 0.045)
                        .fill(Color.white.opacity(height == 0.55 ? 1 : 0.86))
                        .frame(width: side * 0.15, height: side * height)
                }
            }
        case "local-vision":
            Image(systemName: "viewfinder")
                .font(Font.inkBotSystem(size: size * 0.63, weight: .medium))
                .overlay {
                    Image(systemName: "eye.fill")
                        .font(Font.inkBotSystem(size: size * 0.3, weight: .medium))
                }
        case "web-clipper":
            Image(systemName: "doc.fill")
                .font(Font.inkBotSystem(size: size * 0.55, weight: .medium))
                .rotationEffect(.degrees(-9))
                .overlay {
                    Image(systemName: "scissors")
                        .font(Font.inkBotSystem(size: size * 0.27, weight: .bold))
                        .foregroundStyle(Color(red: 0.02, green: 0.47, blue: 0.51))
                        .offset(y: side * 0.04)
                }
        default:
            Image(systemName: glyph)
                .font(Font.inkBotSystem(size: size * 0.5, weight: .semibold))
        }
    }

    private var design: (String, Color) {
        switch name.lowercased() {
        case "kanban", "workboard": return ("rectangle.split.3x1.fill", .indigo)
        case "calendar": return ("calendar", .pink)
        case "memory-core": return ("brain", .purple)
        case "web-clipper": return ("scissors", .teal)
        case "local-vision": return ("viewfinder", .orange)
        case "field-notes", "notes", "notes-plugin": return ("note.text", .orange)
        case "memory-wiki", "hermes-memory-wiki": return ("books.vertical.fill", .purple)
        case "hindsight": return ("brain", .indigo)
        case "mem0": return ("square.3.layers.3d", .purple)
        case "obsidian": return ("diamond.fill", .purple)
        case "treg": return ("arrow.triangle.branch", .blue)
        case "hermes-browser-extension": return ("safari.fill", .blue)
        case "unbrowse": return ("globe", .teal)
        case "my-plugin": return ("chevron.left.forwardslash.chevron.right", .blue)
        default:
            let fallback = ConnectorSymbol.of(name)
            let glyph = symbol ?? (fallback == "powerplug" ? category?.symbol ?? "puzzlepiece.extension.fill" : fallback)
            return (glyph, category?.storeColor ?? .indigo)
        }
    }

    var body: some View {
        let side = InkBotFont.scaled(size)
        if let brand, let logo = UIImage(named: "PluginLogos/\(brand)") {
            let backed = brand == "cognee" || brand == "hermes-browser-extension"
            Image(uiImage: logo).renderingMode(.original).resizable().scaledToFit()
                .padding(backed ? side * 0.1 : 0)
                .frame(width: side, height: side)
                .background(backed ? Color.white : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
                .accessibilityHidden(true)
        } else if MessagingChannelIdentity.artwork(name) != nil {
            MessagingChannelMark(id: name, size: size)
        } else if name.lowercased() == "google" || name.lowercased() == "claude-subscription-directsdk" {
            ProviderLogoView(provider: name.lowercased() == "google" ? "google" : "anthropic", size: side)
        } else if name.lowercased() == "duckduckgo" {
            SkillIcon(name: name, category: nil, size: size)
        } else if ConnectorBrand.resolve(name: name, slugs: []) != nil {
            CatalogLogo(name: name, slugs: [], size: size)
        } else {
            let (glyph, color) = design
            mark(glyph, side: side)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background {
                    let shape = RoundedRectangle(cornerRadius: side * 0.245, style: .continuous)
                    shape.fill(color)
                        .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.12), .black.opacity(0.24)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing)))
                }
                .accessibilityHidden(true)
        }
    }
}

// Keep the author's full description in detail. Only known catalog or bundled extensions
// get short local-language summaries. An arbitrary Git install keeps its own description.
extension PluginInfo {
    var cardSummary: String {
        switch (source, name) {
        case ("bundled", "kanban"): return String(localized: "Plan tasks and track progress on a board")
        case ("bundled", "local-vision"): return String(localized: "Analyze images with a local model")
        case ("catalog", "web-clipper"): return String(localized: "Save web pages for your agent to read later")
        default: return description.isEmpty ? (sourceWords ?? "") : description
        }
    }
}

extension PluginCatalogEntry {
    var shortPurpose: String? {
        switch name.lowercased() {
        case "hindsight": String(localized: "Recall related facts across conversations")
        case "mem0": String(localized: "Extract facts from chats and search by meaning")
        case "obsidian": String(localized: "Work with notes and canvases in Obsidian")
        case "treg": String(localized: "Route tool calls through a single entry point")
        case "hermes-browser-extension": String(localized: "Connect your agent to the Hermes browser extension")
        case "web-clipper": String(localized: "Save web pages for your agent to read later")
        case "unbrowse": String(localized: "Read sites as Markdown and automate web tasks")
        case "openviking": String(localized: "Search past chats for useful facts")
        case "cognee": String(localized: "Connect decisions and conversations in a knowledge graph")
        case "agentmemory": String(localized: "Save, recall and search your agent’s memories")
        case "anarlog": String(localized: "Look up your meeting notes in Anarlog")
        case "honcho": String(localized: "Keep context as people and projects change")
        case "accent-picker": String(localized: "Adjust the accent color in Hermes Desktop")
        case "claude-subscription-directsdk": String(localized: "Use a Claude subscription as a model provider")
        case "hermes-memory-wiki": String(localized: "Browse memories by topic or date")
        case "feishu": String(localized: "Chat with your agent in Feishu or Lark")
        case "google": String(localized: "Run Gemini models through Google")
        case "fish-audio": String(localized: "Listen and speak with Fish Audio")
        case "hermes-talk": String(localized: "Talk with your agent in real time")
        case "spotify": String(localized: "Search for music and manage the play queue")
        default: nil
        }
    }
}

struct PluginsSections: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter

    private var searching: Bool { !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if !searching && DeviceWord.isMac {
            CapabilityTabs(options: [(String(localized: "Installed"), true),
                                     (String(localized: "Discover Plugins"), false)],
                           selection: $model.showInstalledPlugins, identifier: "capabilities.plugins.tabs")
        }
        if let notice = model.pluginNotice {
            Section {
                NoticeRow(text: notice, symbol: "info.circle.fill", tint: Color.inkBotTint,
                          action: noticeActionTitle, run: noticeAction, close: { model.pluginNotice = nil; model.pluginNoticeAction = nil })
                    .accessibilityIdentifier("plugins.notice")
            }
        }
        if searching || model.showInstalledPlugins { installed }
        if searching || !model.showInstalledPlugins { PluginFindSection(model: model, router: router) }
    }

    @ViewBuilder private var installed: some View {
        if let plugins = model.plugins {
            let shown = model.shownPlugins
            updateAllSection
            if !searching && plugins.isEmpty {
                Section {
                    InkBotEmptyStateView(symbol: "puzzlepiece.extension", title: String(localized: "No plugins installed"),
                                     text: String(localized: "Browse extensions for memory, tools and more."), placement: .row) {
                        Button("Discover Plugins") { model.showInstalledPlugins = false }
                            .inkBotBorderedButtonStyle()
                            .accessibilityIdentifier("plugins.discover")
                    }
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("plugins.empty")
                }
            } else if !shown.isEmpty {
                Section {
                    ForEach(shown) { plugin in
                        PluginRow(plugin: plugin, busy: model.pluginBusy.contains(plugin.name), readOnly: model.readOnly,
                                  online: model.isConnected,
                                  updateAvailable: PluginUpdateReminder.shared.showsUpdate(profile: model.profile, plugin: plugin),
                                  warnings: model.pluginWarnings[plugin.name] ?? [],
                                  toggle: { model.setPlugin(plugin, enabled: $0) },
                                  open: { router.push(PluginPageController(model: model, plugin: plugin, router: router)) },
                                  page: model.dashboardPage(for: plugin),
                                  openPage: { PluginPagesSection.open($0, model: model, router: router) })
                        if plugin.isKanban && DeviceWord.isMac { PluginBoardPreference(model: model) }
                    }
                } header: {
                    if !DeviceWord.isMac {
                        ConnectorGroupHeader(title: searching ? String(localized: "Installed") : String(localized: "My Plugins"), count: shown.count)
                            .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
                    } else if searching { InkBotSectionLabel { Text("Installed") } }
                } footer: {
                    if !model.isConnected { InkBotSectionFooter { Text("Waiting for your gateway…") } }
                    else if !searching, !model.readOnly {
                        InkBotSectionFooter { Text("Plugin changes take effect after your gateway restarts.") }
                    }
                }
            }
            if !searching {
                Section {
                    if !plugins.isEmpty, !DeviceWord.isMac {
                        Button { model.showInstalledPlugins = false } label: {
                            HStack(spacing: dp(12)) {
                                Label("Discover Plugins", systemImage: "square.grid.2x2")
                                    .foregroundStyle(Color.inkBotTint)
                                Spacer()
                                SettingsChevron()
                            }
                            .frame(minHeight: dp(34)).contentShape(Rectangle())
                        }
                        .buttonStyle(InkBotPressStyle.dims(0.7))
                        .accessibilityIdentifier("plugins.discover")
                    }
                    if !model.readOnly {
                        Button { router.push(PluginInstallController(model: model, router: router)) } label: {
                            HStack(spacing: dp(12)) {
                                Label("Install from Git…", systemImage: "arrow.triangle.branch")
                                Spacer()
                                SettingsChevron()
                            }
                            .frame(minHeight: dp(34)).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("plugins.install")
                        .disabled(!model.isConnected)
                        .inkBotMacPushButton(leading: true)
                        .inkBotMacSettingsControl()
                    }
                }
            }
        } else if model.pluginsUnavailable {
            Section {
                Text("This gateway’s Hermes is too old to manage plugins here. Update Hermes on \(HostWord.updateTarget).")
                    .foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12))
                    .accessibilityIdentifier("plugins.too-old")
                HermesUpdateButton()
            }
        } else {
            let rows = model.shownPluginPreview
            if !rows.isEmpty {
                Section {
                    ForEach(rows, id: \.name) { plugin in
                        HStack(spacing: dp(12)) {
                            PluginIcon(name: plugin.name)
                            Text(DisplayName.title(plugin.name)).foregroundStyle(Color.inkBotLabel)
                            Spacer()
                            Text(plugin.version).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("plugins.preview-\(plugin.name)")
                    }
                } header: { InkBotSectionLabel { Text("Cached") } }
            }
            if let error = model.pluginsError {
                LoadErrorSection(title: String(localized: "Couldn’t Load Plugins"), reason: error) { Task { await model.reloadPlugins() } }
            } else if !model.isConnected {
                Section { Text("Waiting for your gateway…").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
            } else if rows.isEmpty {
                Section { ForEach(0..<3, id: \.self) { _ in SkeletonLine() } }
            }
        }
    }

    /// [plugin-updates] Quick one-tap access to update plugins directly from Capabilities › Plugins, matching Settings.
    @ViewBuilder
    private var updateAllSection: some View {
        let reminder = PluginUpdateReminder.shared, update = AddOnUpdate.shared
        let busy = update.busy && update.pluginRun
        if !model.readOnly, model.isConnected, model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           busy || reminder.badged,
           let app = (model.services as? AppModel) ?? M2Wiring.model {
            Section {
                Button {
                    PluginUpdateFlow.shared.run(model: app, preferCached: true, from: router.presenter)
                } label: {
                    HStack(spacing: dp(12)) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(Font.inkBot(.title, weight: .medium))
                            .foregroundStyle(Color.inkBotTint)
                            .frame(width: InkBotFont.scaled(42), height: InkBotFont.scaled(42))
                            .background(Color.inkBotTint.opacity(0.10), in: RoundedRectangle(cornerRadius: dp(12)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: dp(4)) {
                            Text(busy ? update.rowLabel : (reminder.count == 1 ? String(localized: "Update Plugin") : String(localized: "Update Plugins")))
                                .font(Font.inkBot(.callout, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                            if let text = busy ? update.rowStatus : reminder.footer {
                                Text(text).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if busy { ProgressView().controlSize(.small) } else { CountBadgeView(count: reminder.count) }
                        SettingsChevron()
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, dp(8))
                    .frame(minHeight: dp(76))
                    .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle.dims(0.7))
                .inkBotMacFormRowHeight()
                .inkBotMacRowHover()
                .accessibilityIdentifier("plugins.update-all")
                .connectedRowInsets()
            }
        }
    }

    private var noticeActionTitle: String? {
        switch model.pluginNoticeAction {
        case .openKeys: String(localized: "Open Keys")
        case .setUp: String(localized: "Set It Up")
        case nil: model.pluginNeedsKeys ? String(localized: "Open Keys") : nil
        }
    }

    private var noticeAction: (() -> Void)? {
        switch model.pluginNoticeAction {
        case .setUp(let name):
            return {
                if let plugin = model.plugins?.first(where: { $0.name == name }), !plugin.schema.isEmpty {
                    router.push(PluginPageController(model: model, plugin: plugin, router: router))
                } else {
                    SettingsNavigator.openRoot("keys", router: router)
                }
            }
        case .openKeys: return { SettingsNavigator.openRoot("keys", router: router) }
        case nil: return model.pluginNeedsKeys ? { SettingsNavigator.openRoot("keys", router: router) } : nil
        }
    }

}

private struct PluginBoardPreference: View {
    let model: CapabilitiesModel

    var body: some View {
        let _ = model.kanbanTick
        let on = model.kanbanShown
        return Toggle(isOn: Binding(get: { on }, set: { model.setKanbanShown($0) })) {
            VStack(alignment: .leading, spacing: dp(4)) {
                Text("Show in InkBot").foregroundStyle(Color.inkBotLabel)
                Text(on ? String(localized: "A task board your bots work from. It’s the Kanban tab.") : String(localized: "A task board your bots work from. Turn it on to add a Kanban tab."))
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityLabel(String(localized: "Show Kanban in InkBot"))
        .accessibilityIdentifier("plugin-kanban-show")
        .padding(.vertical, dp(4))
    }
}

struct PluginRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let plugin: PluginInfo
    let busy: Bool
    let readOnly: Bool
    var online: Bool = true
    var updateAvailable: Bool? = nil
    let warnings: [String]
    let toggle: (Bool) -> Void
    let open: () -> Void
    /// [plugin-pages] The page the plugin adds, opened by the row's Open.
    var page: PluginDashboardPage? = nil
    var openPage: (PluginDashboardPage) -> Void = { _ in }

    var body: some View {
        let stacked = typeSize.isAccessibilitySize || (page != nil && !DeviceWord.isMac)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4))) : AnyLayout(HStackLayout(spacing: dp(10)))
        layout {
            Button(action: open) {
                HStack(spacing: dp(12)) {
                    PluginIcon(name: plugin.catalogName ?? plugin.name, symbol: page?.symbol, size: DeviceWord.isMac ? 34 : 42)
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(plugin.title)
                            .font(Font.inkBot(.callout, weight: SkillRowMetrics.titleWeight))
                            .foregroundStyle(Color.inkBotLabel)
                        if !plugin.cardSummary.isEmpty {
                            Text(plugin.cardSummary).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : Density.compact ? 1 : 2)
                        }
                        let issues = plugin.servers.compactMap(\.words) + warnings
                        if !issues.isEmpty {
                            Label("Needs Attention", systemImage: "exclamationmark.triangle.fill")
                                .labelStyle(.titleAndIcon).font(Font.inkBot(.caption, weight: .medium)).foregroundStyle(Color.inkBotOrange)
                        } else if updateAvailable ?? plugin.updateAvailable {
                            Text("Update Available").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotTint)
                        }
                        if readOnly || plugin.key == nil {
                            Text(plugin.enabled ? String(localized: "Enabled") : String(localized: "Disabled"))
                                .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsChevron()
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, dp(8))
                .frame(minHeight: Theme.isDesktop ? dp(54) : dp(76))
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.dims(0.72))
            .accessibilityIdentifier("plugin-row-\(plugin.name)")
            .contextMenu {
                if let page {
                    Button { openPage(page) } label: { Label("Open \(page.label)", systemImage: page.symbol) }
                }
            }
            if page != nil || (plugin.key != nil && !readOnly) {
                HStack(spacing: dp(10)) {
                    if let page {
                        Button("Open") { openPage(page) }
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .inkBotRowActionButtonStyle()
                            .accessibilityLabel(String(localized: "Open \(page.label)"))
                            .accessibilityIdentifier("plugin-open-\(plugin.name)")
                        if stacked { Spacer() }
                    }
                    if let key = plugin.key, !readOnly {
                        if busy { ProgressView().controlSize(.small).accessibilityLabel("Saving…") }
                        Toggle("", isOn: Binding(get: { plugin.enabled }, set: { toggle($0) }))
                            .labelsHidden()
                            .inkBotMacRowSwitch()
                            .disabled(busy || !online)
                            .accessibilityLabel(plugin.title)
                            .accessibilityIdentifier("plugin-switch-\(key)")
                    }
                }
                .padding(.bottom, stacked ? dp(10) : 0)
            }
        }
        .connectedRowInsets()
    }
}

// MARK: - Plugin page

@MainActor @Observable
final class PluginPageModel {
    let parent: CapabilitiesModel
    let name: String
    let profile: String
    let scope: CapabilitiesModel.MarketScope
    let bot: String
    @ObservationIgnored weak var presenter: UIViewController?
    @ObservationIgnored var pop: (() -> Void)?
    /// [plugin-pages] For the page's Open (a plugin that adds a page).
    @ObservationIgnored var router: SettingsRouter?
    var busy = false
    var notice: String?
    // Settings form: drafts by field key. Secrets live here in memory only and die with the page.
    var texts: [String: String] = [:]
    var bools: [String: Bool] = [:]
    var secrets: [String: String] = [:]
    var fieldError: String?
    var saving = false

    init(parent: CapabilitiesModel, plugin: PluginInfo) {
        self.parent = parent
        name = plugin.name
        profile = parent.profile
        scope = parent.marketScope
        bot = parent.botName
        reset(plugin)
    }

    var plugin: PluginInfo? { scope == parent.marketScope ? parent.plugins?.first { $0.name == name } : nil }
    var store: CapabilitiesStore? { parent.store }
    var readOnly: Bool { scope != parent.marketScope || !parent.isMarketAccount || parent.readOnly || !parent.isConnected }
    var canEdit: Bool { !readOnly && plugin?.key != nil }

    static func text(_ field: PluginField) -> String {
        guard let value = field.value ?? field.fallback else { return field.type == "enum" ? (field.choices.first ?? "") : "" }
        switch value {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default:
            guard let data = try? value.encoded(), let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed),
                  let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]) else { return "" }
            return String(data: pretty, encoding: .utf8) ?? ""
        }
    }

    func reset(_ plugin: PluginInfo) {
        texts = [:]; bools = [:]
        for field in plugin.schema {
            if field.type == "boolean" { bools[field.key] = (field.value ?? field.fallback)?.bool ?? false }
            else if field.type != "secret" { texts[field.key] = Self.text(field) }
        }
    }

    /// The changed non-secret values, or the first field error.
    func changes(_ plugin: PluginInfo) -> Result<[String: JSONValue], BotWriteError> {
        var out: [String: JSONValue] = [:]
        for field in plugin.schema {
            switch field.type {
            case "boolean":
                let now = bools[field.key] ?? false
                if now != ((field.value ?? field.fallback)?.bool ?? false) { out[field.key] = .bool(now) }
            case "string", "enum":
                let now = texts[field.key] ?? ""
                if now != Self.text(field) { out[field.key] = .string(now) }
            case "number":
                let now = (texts[field.key] ?? "").trimmingCharacters(in: .whitespaces)
                guard now != Self.text(field) else { continue }
                guard let number = Double(now), number.isFinite else { return .failure(BotWriteError(title: "", reason: String(localized: "\(field.label): expected a number"))) }
                out[field.key] = .number(number)
            case "json":
                let now = texts[field.key] ?? ""
                guard now != Self.text(field) else { continue }
                guard let data = now.data(using: .utf8), let value = try? JSONValue.parse(data) else {
                    return .failure(BotWriteError(title: "", reason: String(localized: "\(field.label): not valid JSON")))
                }
                out[field.key] = value
            default: continue
            }
        }
        return .success(out)
    }

    func typedSecrets(_ plugin: PluginInfo) -> [(env: String, value: String)] {
        plugin.schema.compactMap { field in
            guard field.type == "secret", let env = field.env, let value = secrets[field.key], !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return (env, value)
        }
    }

    var dirty: Bool {
        guard let plugin else { return false }
        if !typedSecrets(plugin).isEmpty { return true }
        if case .success(let changes) = changes(plugin) { return !changes.isEmpty }
        return true
    }

    func saveSettings() {
        guard canEdit, let store, let plugin, let key = plugin.key, !saving, !busy else { return }
        fieldError = nil
        let values: [String: JSONValue]
        switch changes(plugin) {
        case .failure(let error): fieldError = error.reason; return
        case .success(let changes): values = changes
        }
        let typed = typedSecrets(plugin)
        saving = true
        let start = ContinuousClock.now
        Task {
            defer { saving = false }
            do {
                // Secrets first; if one fails nothing else is sent, and what was typed stays in its field.
                for secret in typed {
                    guard canEdit else { return }
                    try await store.setEnv(secret.env, value: secret.value, profile: profile)
                }
                guard canEdit else { return }
                if !values.isEmpty { _ = try await store.plugin(.settings(key: key, values: values), profile: profile) }
                secrets = [:]
                guard scope == parent.marketScope else { return }
                await parent.reloadPlugins()
                guard scope == parent.marketScope else { return }
                if let fresh = self.plugin { reset(fresh) }
                Haptics.play(.success)
                flash(String(localized: "\(name) settings saved."))
                AppLog.trace("capabilities", "plugin \(name) settings saved in \(AppLog.ms(since: start)) ms, \(values.count) field(s), \(typed.count) secret(s)")
            } catch {
                AppLog.note("capabilities", "plugin \(name) settings save failed after \(AppLog.ms(since: start)) ms: \(type(of: error))")
                FailureAlert.present(title: String(localized: "Couldn’t Save \(name) Settings"), reason: McpEntryMask.phone.text(CapabilitiesStore.detail(error)), from: presenter)
            }
        }
    }

    func flash(_ text: String) {
        notice = text
        InkBotAnnounce.say(text)
        Task {
            try? await Task.sleep(for: .seconds(5))
            if notice == text { notice = nil }
        }
    }

    /// Version label shown in the plugin page's Update button, never exposing a raw Git commit SHA.
    nonisolated static func updateButtonVersionLabel(for plugin: PluginInfo) -> String {
        if let target = plugin.newVersion, !AddOnChanges.isCommitSHA(target) { return target }
        if AddOnChanges.isInkBotPlugin(plugin.name),
           let known = AddOnChanges.defaultTargetVersion(for: plugin.name),
           !AddOnChanges.versionAtLeast(plugin.version, known) { return known }
        return String(localized: "the Latest Version")
    }

    func update() {
        guard !readOnly, plugin != nil, !PluginCatalogEntry.isRetired(name),
              let app = (parent.services as? AppModel) ?? M2Wiring.model else { return }
        PluginUpdateFlow.shared.run(model: app, only: .init(profile: profile, name: name), preferCached: true, from: presenter)
    }

    func uninstall() {
        guard !readOnly, plugin?.canUninstall == true, let store, !busy, !saving else { return }
        TextPrompt.confirm(title: String(localized: "Uninstall \(name)?"), message: String(localized: "This deletes the plugin’s files from \(bot) on \(HostWord.phrase). You can install it again later."),
                           action: String(localized: "Uninstall"), from: presenter) { [self] in
            guard !readOnly, plugin?.canUninstall == true, !busy, !saving else { return }
            busy = true
            let start = ContinuousClock.now
            Task {
                defer { busy = false }
                do {
                    guard !readOnly, plugin?.canUninstall == true else { return }
                    let result = try await store.plugin(.remove(name: name), profile: profile)
                    guard scope == parent.marketScope else { return }
                    if let reason = PluginInstallState.refusal(result) {
                        FailureAlert.present(title: String(localized: "Couldn’t Uninstall \(name)"), reason: reason, from: presenter)
                        return
                    }
                    Haptics.play(.success)   // as a skill's uninstall
                    parent.pluginNotice = "\(name) uninstalled. Restart your gateway to unload it."
                    parent.pluginNeedsKeys = false
                    parent.pluginNoticeAction = nil
                    await parent.reloadPlugins()
                    guard scope == parent.marketScope else { return }
                    AppLog.trace("capabilities", "plugin \(name) uninstalled in \(AppLog.ms(since: start)) ms")
                    pop?()
                } catch {
                    AppLog.note("capabilities", "plugin \(name) uninstall failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
                    FailureAlert.present(title: String(localized: "Couldn’t Uninstall \(name)"), reason: McpEntryMask.phone.text(CapabilitiesStore.detail(error)), from: presenter)
                }
            }
        }
    }
}

final class PluginPageController: UIHostingController<InkBotScaledRoot<PluginPageView>> {
    let page: PluginPageModel

    init(model: CapabilitiesModel, plugin: PluginInfo, router: SettingsRouter) {
        page = PluginPageModel(parent: model, plugin: plugin)
        super.init(rootView: InkBotScaledRoot(PluginPageView(page: page)))
        title = DeviceWord.isMac ? plugin.title : nil
        navigationItem.largeTitleDisplayMode = .never
        page.presenter = self
        page.router = router
        page.pop = { [weak self] in self?.inkBotBackOut() }
        // Leaving with unsaved settings asks first (§9.5).
        navigationItem.backAction = UIAction { [weak self] _ in
            guard let self else { return }
            guard self.page.canEdit, self.page.dirty else { self.inkBotBackOut(); return }
            let alert = UIAlertController(title: String(localized: "Discard Changes?"), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Discard"), style: .destructive) { _ in self.inkBotBackOut() })
            alert.addAction(UIAlertAction(title: String(localized: "Keep Editing"), style: .cancel))
            self.present(alert, animated: true)
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct PluginPageView: View {
    @Bindable var page: PluginPageModel

    var body: some View {
        List {
            if let plugin = page.plugin {
                Section {
                    VStack(alignment: .leading, spacing: dp(6)) {
                        HStack(spacing: dp(14)) {
                            PluginIcon(name: plugin.catalogName ?? plugin.name, symbol: page.parent.dashboardPage(for: plugin)?.symbol, size: 60)
                            VStack(alignment: .leading, spacing: dp(4)) {
                                Text(plugin.title).font(Font.inkBot(.title3, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel)
                                let meta = [plugin.sourceWords, plugin.version].compactMap { $0 }.filter { !$0.isEmpty }
                                Text(meta.joined(separator: " · ")).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                            }
                        }
                        if !plugin.cardSummary.isEmpty {
                            Text(plugin.cardSummary).foregroundStyle(Color.inkBotDetail).font(Font.inkBot(.subheadline)).fixedSize(horizontal: false, vertical: true)
                        }
                        if plugin.key == nil {
                            Text("Update Hermes on \(HostWord.updateTarget) to turn this plugin on or off here.")
                                .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    .padding(.vertical, dp(4))
                    if let key = plugin.key, !page.readOnly {
                        Toggle("On for \(page.bot)", isOn: Binding(get: { plugin.enabled }, set: { page.parent.setPlugin(plugin, enabled: $0) }))
                            .disabled(page.parent.pluginBusy.contains(plugin.name))
                            .accessibilityIdentifier("plugin-page-switch-\(key)")
                    }
                } footer: { InkBotSectionFooter {
                    if plugin.hasDesktopHalf, !plugin.isKanban { Text("Part of this plugin shows only in Hermes on a computer.") }
                } }
                if plugin.isKanban && !DeviceWord.isMac { Section { PluginBoardPreference(model: page.parent) } }
                let issues = plugin.servers.compactMap(\.words) + (page.parent.pluginWarnings[plugin.name] ?? [])
                if !issues.isEmpty {
                    Section {
                        ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                            Text(McpEntryMask.phone.text(issue)).foregroundStyle(Color.inkBotDetail).font(Font.inkBot(.subheadline))
                        }
                        InkBotAsyncButton(String(localized: "Try Again"), role: .secondary, loadingTitle: String(localized: "Refreshing…")) {
                            await page.parent.reloadPlugins()
                        }
                        .disabled(!page.parent.isConnected)
                    } header: { InkBotSectionLabel { Text("Needs Attention") } }
                }
                if let shown = page.parent.dashboardPage(for: plugin), let router = page.router {
                    Section {
                        Button { PluginPagesSection.open(shown, model: page.parent, router: router) } label: {
                            Text("Open \(shown.label)").font(Font.inkBot(.body, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: dp(34))
                        }
                        .inkBotGlassProminentButtonStyle()
                        .accessibilityIdentifier("plugin.open-page")
                    } footer: { InkBotSectionFooter {
                        Text("\(plugin.title) adds a page. It opens here, as it does in the Hermes dashboard.")
                    } }
                    .listRowBackground(Color.clear)
                }
                if let notice = page.notice {
                    Section { NoticeRow(text: notice, symbol: "checkmark.circle.fill").accessibilityIdentifier("plugin.notice") }
                }
                let hasUpdate = PluginUpdateReminder.shared.showsUpdate(profile: page.profile, plugin: plugin)
                if !page.readOnly, hasUpdate || plugin.canUninstall {
                    Section {
                        if hasUpdate {
                            // [plugin-updates] While its update runs a tap brings the sheet back.
                            let isOwnAddOn = PluginUpdateReminder.ownAddOns.contains(plugin.name)
                            let updating = AddOnUpdate.shared.busy && (isOwnAddOn ? !AddOnUpdate.shared.pluginRun : AddOnUpdate.shared.pluginRun)
                            let versionLabel = PluginPageModel.updateButtonVersionLabel(for: plugin)
                            Button(updating ? "Updating…" : "Update to \(versionLabel)") { page.update() }
                                .disabled(page.busy)
                                .accessibilityIdentifier("plugin.update")
                        }
                        if plugin.canUninstall {
                            Button("Uninstall", role: .destructive) { page.uninstall() }.disabled(page.busy)
                                .accessibilityIdentifier("plugin.uninstall")
                        }
                    }
                }
                if !plugin.schema.isEmpty { settings(plugin) }
            } else {
                Section { Text("This plugin isn’t on \(page.bot) any more.").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
            }
        }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("plugin-page")
    }

    @ViewBuilder private func settings(_ plugin: PluginInfo) -> some View {
        let editable = page.canEdit
        Section {
            ForEach(plugin.schema) { field in
                fieldRow(field, editable: editable)
            }
            if let error = page.fieldError {
                Text(error).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("plugin.settings.error")
            }
            if editable {
                Button(page.saving ? String(localized: "Saving…") : String(localized: "Save Settings")) { page.saveSettings() }
                    .disabled(page.saving || !page.dirty)
                    .accessibilityIdentifier("plugin.settings.save")
            }
        } header: { InkBotSectionLabel {
            Text("Settings")
        } } footer: { InkBotSectionFooter {
            if plugin.key == nil { Text("Update Hermes on \(HostWord.updateTarget) to change these here.") }
        } }
    }

    @ViewBuilder private func fieldRow(_ field: PluginField, editable: Bool) -> some View {
        let id = "plugin.settings.\(field.key)"
        VStack(alignment: .leading, spacing: dp(6)) {
            switch field.type {
            case "boolean":
                Toggle(isOn: Binding(get: { page.bools[field.key] ?? false }, set: { page.bools[field.key] = $0 })) { label(field) }
                    .disabled(!editable).accessibilityIdentifier(id)
            case "enum":
                HStack {
                    label(field)
                    Spacer()
                    Picker("", selection: Binding(get: { page.texts[field.key] ?? "" }, set: { page.texts[field.key] = $0 })) {
                        ForEach(field.choices, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).disabled(!editable).accessibilityIdentifier(id)
                }
            case "secret":
                label(field)
                if field.env == nil {
                    Text("Set this one on \(HostWord.phrase).").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                } else {
                    SecureField(field.hasValue ? "•••••••• (set)" : "", text: Binding(get: { page.secrets[field.key] ?? "" }, set: { page.secrets[field.key] = $0 }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .disabled(!editable).accessibilityIdentifier(id)
                        .accessibilityHint("Saved as \(field.env ?? "") on the computer running Hermes")
                }
            case "json":
                label(field)
                TextEditor(text: Binding(get: { page.texts[field.key] ?? "" }, set: { page.texts[field.key] = $0 }))
                    .font(Font.inkBotMono(.footnote)).frame(minHeight: dp(80), maxHeight: dp(220))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(!editable).accessibilityIdentifier(id)
            case "string", "number":
                label(field)
                TextField(field.label, text: Binding(get: { page.texts[field.key] ?? "" }, set: { page.texts[field.key] = $0 }))
                    .keyboardType(field.type == "number" ? .decimalPad : .default)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(!editable).accessibilityIdentifier(id)
                    .modifier(NumberPadDoneIf(on: field.type == "number"))   // [diagnostics] the decimal pad has no Return
            default:
                label(field)
                Text(McpEntryMask.phone.text(PluginPageModel.text(field))).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            }
            let caption = [field.description,
                           field.type == "secret" && field.env != nil
                               ? "Saved as a secret on the computer running Hermes. Leave blank to keep the current value." : ""]   // the env name: the field's hint (UX study #180)
                .filter { !$0.isEmpty }.joined(separator: " ")
            if !caption.isEmpty { Text(caption).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, dp(4))
    }

    private func label(_ field: PluginField) -> some View {
        Text("\(Text(field.label).foregroundStyle(Color.inkBotLabel))\(Text(field.required ? "" : String(localized: " (optional)")).foregroundStyle(Color.inkBotLabel2))")
    }
}

// MARK: - Install from Git (§9.4)

nonisolated enum PluginRepo {
    enum Check: Equatable { case empty, ok, insecure, invalid }

    static func check(_ raw: String) -> Check {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return .empty }
        if value.count > 500 || value.hasPrefix("-") || value.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.value < 0x20 || $0.value == 0x7F }) {
            return .invalid
        }
        let lower = value.lowercased()
        if lower.hasPrefix("https://") { return URL(string: value)?.host == nil ? .invalid : .ok }
        if JSRegex(#"^git@[A-Za-z0-9.-]+:[\w.~/-]+$"#).test(value) { return .ok }
        // owner/repo, and a plugin in a folder of it as Hermes takes one: owner/repo/folder or owner/repo#folder
        // (2026-11-27: "acme/plugins/notes" was refused here though `hermes plugins install` accepts it).
        if JSRegex(#"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*(#[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*)?$"#).test(value) {
            return value.split(whereSeparator: { $0 == "/" || $0 == "#" }).contains { $0.allSatisfy { $0 == "." } } ? .invalid : .ok
        }
        if JSRegex(#"^[a-z][a-z0-9+.-]*:"#, "i").test(value) { return .insecure }
        return .invalid
    }

    static func refValid(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespaces)
        return value.isEmpty || JSRegex(#"^[0-9a-fA-F]{40}$"#).test(value)
    }
}

@MainActor @Observable
final class PluginInstallState {
    let model: CapabilitiesModel
    var repo = ""
    var enable = true
    var force = false
    var ref = ""
    var installing = false
    var checkingInstallation = false
    var inspecting = false
    var already: String?
    var uncertain = false
    var lockedUntil: Date?
    @ObservationIgnored weak var presenter: UIViewController?
    @ObservationIgnored var pop: (() -> Void)?
    /// One install at a time per gateway.
    static var running = false

    private let scope: CapabilitiesModel.MarketScope

    init(model: CapabilitiesModel) {
        self.model = model
        scope = model.marketScope
    }

    var check: PluginRepo.Check { PluginRepo.check(repo) }
    var canInstall: Bool {
        model.marketScope == scope && model.isMarketAccount && model.isConnected && !model.readOnly && !model.pluginsUnavailable
            && (check == .ok || check == .insecure) && PluginRepo.refValid(ref) && !installing && !inspecting && !Self.running && (lockedUntil.map { $0 < Date() } ?? true)
    }

    static func refusal(_ result: PluginResult) -> String? {
        if result.consentRequired { return String(localized: "Hermes needs your approval on the gateway before it can turn on this plugin.") }
        guard !result.ok || result.scanBlocked else { return nil }
        let fallback = result.scanBlocked ? "The gateway’s security scan blocked this plugin." : "Hermes couldn’t complete this request. Try again."
        return PageStates.scrubbed(result.error ?? result.warnings.first ?? fallback)
    }

    func ask() {
        guard canInstall, !model.readOnly, let store = model.store else { return }
        let identifier = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = ref.trimmingCharacters(in: .whitespaces)
        let pinOrNil = pin.isEmpty ? nil : pin
        inspecting = true
        let profile = model.profile
        Task {
            defer { inspecting = false }
            let inspected: PluginResult?
            do {
                // An older gateway without inspection returns nil. A refused or failed check must stop here.
                inspected = try await store.inspectPlugin(identifier: identifier, ref: pinOrNil, profile: profile)
            } catch {
                FailureAlert.present(title: String(localized: "Couldn’t Check Plugin"), reason: PageStates.scrubbed(CapabilitiesStore.detail(error)), from: presenter)
                return
            }
            guard scope == model.marketScope, !model.readOnly, presenter?.viewIfLoaded?.window != nil else { return }
            if let inspected, let reason = Self.refusal(inspected) {
                FailureAlert.present(title: String(localized: "Couldn’t Check Plugin"), reason: reason, from: presenter)
                return
            }
            presentConfirm(
                identifier: identifier,
                inspectedSha: inspected?.sha,
                disclosure: inspected?.capabilities,
                consent: inspected?.capabilityConsent
            )
        }
    }

    private func presentConfirm(identifier: String, inspectedSha: String?, disclosure: PluginCapabilityDisclosure?, consent: PluginCapabilityConsent?) {
        let profile = model.profile
        var message = String(localized: "Hermes will download \(identifier) and run its code on \(HostWord.phrase) for \(model.botName).")
        if let disclosure, !disclosure.isEmpty {
            let lines = disclosure.summaryLines().map { "• \($0)" }.joined(separator: "\n")
            message += String(localized: "\n\nDeclared host capabilities:\n\(lines)")
        }
        TextPrompt.confirmPlain(title: String(localized: "Install This Plugin?"),
                                message: message,
                                action: disclosure?.isEmpty == false ? String(localized: "Grant & Install") : String(localized: "Install"),
                                from: presenter) { [weak self] in
            guard let self, self.model.profile == profile, self.canInstall else { return }
            self.run(identifier, inspectedSha: inspectedSha, capabilityConsent: consent)
        }
    }

    private func run(_ identifier: String, inspectedSha: String? = nil, capabilityConsent: PluginCapabilityConsent? = nil) {
        guard canInstall, let store = model.store, !Self.running else { return }
        installing = true
        Self.running = true
        already = nil
        uncertain = false
        let profile = model.profile, model = self.model
        let pin = ref.trimmingCharacters(in: .whitespaces)
        let action = PluginAction.install(identifier: identifier, force: force, enable: enable,
                                          ref: pin.isEmpty ? nil : pin,
                                          inspectedSha: inspectedSha,
                                          capabilityConsent: capabilityConsent)
        let start = ContinuousClock.now
        let tag = AppLog.tag(identifier)
        AppLog.trace("capabilities", "plugin install \(tag) started, force=\(force), enable=\(enable), pinned=\(!pin.isEmpty)")
        Task {
            defer { installing = false; checkingInstallation = false; Self.running = false }
            do {
                guard scope == model.marketScope, !model.readOnly, model.isConnected else { return }
                let result = try await store.plugin(action, profile: profile)
                guard scope == model.marketScope else { return }
                if let reason = Self.refusal(result) {
                    InkBotExtensionNotice.send("安装未完成，请查看原因", success: false)
                    FailureAlert.present(title: String(localized: "Couldn’t Install Plugin"), reason: reason, from: presenter)
                    return
                }
                model.noteInstalled(result, name: result.name ?? identifier)
                checkingInstallation = true
                await model.reloadPlugins()
                guard scope == model.marketScope else { return }
                InkBotExtensionNotice.installed(result, found: model.plugins?.contains { $0.name == result.name } == true)
                AppLog.trace("capabilities", "plugin install \(tag) ok in \(AppLog.ms(since: start)) ms, missingEnv=\(result.missingEnv.count), needsRestart=\(result.needsRestart), warnings=\(result.warnings.count)")
                pop?()
            } catch {
                guard scope == model.marketScope else { return }
                InkBotExtensionNotice.send("未确认插件安装结果，请查看详情", success: false)
                let detail = CapabilitiesStore.detail(error)
                if (error as? RPCError)?.code == 4090 || detail.lowercased().contains("already installed") {
                    already = "\(identifier) is already installed. Turn on Replace If Already Installed to install it again."
                    AppLog.note("capabilities", "plugin install \(tag) refused after \(AppLog.ms(since: start)) ms: already installed")
                } else if detail.lowercased().contains("timed out") || detail.lowercased().contains("took too long") || error is CancellationError {
                    uncertain = true
                    lockedUntil = Date().addingTimeInterval(30)
                    AppLog.note("capabilities", "plugin install \(tag) ended with no status after \(AppLog.ms(since: start)) ms (timed out)")
                    Task { try? await Task.sleep(for: .seconds(30)); lockedUntil = nil }
                } else {
                    AppLog.note("capabilities", "plugin install \(tag) failed after \(AppLog.ms(since: start)) ms: \(detail)")
                    FailureAlert.present(title: String(localized: "Couldn’t Install Plugin"), reason: String(McpEntryMask.phone.text(detail).prefix(600)), from: presenter)
                }
            }
        }
    }
}

final class PluginInstallController: UIHostingController<InkBotScaledRoot<PluginInstallView>> {
    init(model: CapabilitiesModel, router: SettingsRouter) {
        let state = PluginInstallState(model: model)
        super.init(rootView: InkBotScaledRoot(PluginInstallView(state: state)))
        title = String(localized: "Install Plugin")
        navigationItem.largeTitleDisplayMode = .never
        state.presenter = self
        state.pop = { [weak self] in
            guard let self, self.navigationController?.topViewController === self else { return }
            self.navigationController?.popViewController(animated: true)
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct PluginInstallView: View {
    @Bindable var state: PluginInstallState

    var body: some View {
        Form {
            Section {
                Text("Install only from sources you trust. A plugin is code that runs on \(HostWord.phrase).")
                    .foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                TextField("https://github.com/owner/repo", text: $state.repo)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("plugins.install.repo")
            } header: { InkBotSectionLabel {
                Text("Repository")
            } } footer: { InkBotSectionFooter {
                if state.check == .invalid {
                    Text("That doesn’t look like a repository address.").foregroundStyle(Color.inkBotRed).accessibilityIdentifier("plugins.install.invalid")
                } else if state.check == .insecure {
                    Text("This URL uses an insecure or local scheme. Prefer https:// or git@ for production installs.").foregroundStyle(Color.inkBotOrange)
                        .accessibilityIdentifier("plugins.install.insecure")
                } else if let already = state.already {
                    Text(already).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("plugins.install.already")
                } else {
                    Text("owner/repo and owner/repo/folder work too.")
                }
            } }
            Section {
                Toggle("Turn On After Installing", isOn: $state.enable).accessibilityIdentifier("plugins.install.enable")
                Toggle("Replace If Already Installed", isOn: $state.force).accessibilityIdentifier("plugins.install.force")
                TextField("Full 40-character commit SHA", text: $state.ref)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().font(Font.inkBotMono(.body))
                    .accessibilityLabel(String(localized: "Pin to Commit (Optional)"))
                    .accessibilityIdentifier("plugins.install.ref")
            } header: { InkBotSectionLabel {
                Text("Options")
            } } footer: { InkBotSectionFooter {
                if PluginRepo.refValid(state.ref) {
                    Text("Pin to Commit (Optional): everyone installing this SHA gets the same code; the plugin then refuses updates until re-pinned. Leave empty for the latest commit.")
                } else {
                    Text("Must be a full 40-character commit SHA (branches and tags are not accepted).").foregroundStyle(Color.inkBotRed)
                        .accessibilityIdentifier("plugins.install.ref-invalid")
                }
            } }
            if state.uncertain {
                Section {
                    NoticeRow(text: String(localized: "Hermes stopped waiting for the install result, but the plugin may still be installing. Go back and \(DeviceWord.refresh) Plugins before trying Install again."),
                              symbol: "exclamationmark.triangle.fill", tint: .orange)
                        .accessibilityIdentifier("plugins.install.uncertain")
                }
            }
            Section {
                Button {
                    state.ask()
                } label: {
                    HStack(spacing: dp(8)) {
                        if state.installing || state.inspecting { ProgressView() }
                        Text(state.checkingInstallation ? "正在核对安装结果…" : state.installing ? "正在安装…" : state.inspecting ? String(localized: "Checking…") : String(localized: "Install"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(!state.canInstall)
                .accessibilityIdentifier("plugins.install.go")
            } footer: { InkBotSectionFooter {
                Text("Installs for \(state.model.botName). Plugin changes take effect after your gateway restarts.")
            } }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .scrollDismissesKeyboard(.interactively)
    }
}
