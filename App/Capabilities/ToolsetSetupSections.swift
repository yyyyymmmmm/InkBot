// Tool setup on the tool page (docs/spec/3x-capabilities.md §4.3): what the tool runs on, its keys, a one-time
// install, a model, and for the terminal its execution backend. Computer Use permissions and the real browser profile
// stay on the gateway computer, each with one plain sentence (DECISION 4-c).

import SwiftUI
import UIKit

// The gateway's name still identifies every switch, setup page and provider. Custom
// toolsets retain their labels and descriptions, including when the app is offline.
nonisolated extension Toolset {
    var directoryTitle: String {
        switch name.lowercased() {
        case "web": String(localized: "Web Search")
        case "terminal": String(localized: "Terminal")
        case "image_gen": String(localized: "Image Generation")
        case "vision": String(localized: "Image Analysis")
        case "browser": String(localized: "Browser")
        case "computer_use": String(localized: "Computer Use")
        case "file", "files", "filesystem": String(localized: "Files")
        case "code_execution": String(localized: "Code Execution")
        case "tts", "text_to_speech": String(localized: "Text to Speech")
        case "video_gen": String(localized: "Video Generation")
        case "session_search": String(localized: "Search Chats")
        case "memory": String(localized: "Memory")
        case "skills": String(localized: "Skills")
        case "todo": String(localized: "To-Do List")
        case "cronjob": String(localized: "Scheduled Tasks")
        case "delegate": String(localized: "Task Delegation")
        case "clarify": String(localized: "Clarifying Questions")
        default: label.isEmpty ? name : label
        }
    }

    var directoryPurpose: String {
        switch name.lowercased() {
        case "web": String(localized: "Search the web and read pages")
        case "terminal" where tools.contains("write_file"): String(localized: "Run commands and edit files")
        case "terminal": String(localized: "Run commands and inspect their output")
        case "image_gen": String(localized: "Create illustrations and posters from a description")
        case "vision": String(localized: "Read screenshots and explain charts")
        case "browser": String(localized: "Open pages, follow links and fill out forms")
        case "computer_use": String(localized: "View the screen and control desktop apps")
        case "file", "files", "filesystem": String(localized: "Find files and read their contents")
        case "code_execution": String(localized: "Run code to process data and check results")
        case "tts", "text_to_speech": String(localized: "Turn written text into spoken audio")
        case "video_gen": String(localized: "Create a video from a description")
        case "session_search": String(localized: "Find a decision or a detail in past chats")
        case "memory": String(localized: "Remember your preferences across chats")
        case "skills": String(localized: "Find and read instructions for a task")
        case "todo": String(localized: "Break work into steps and track progress")
        case "cronjob": String(localized: "Schedule one-time or repeating tasks")
        case "delegate": String(localized: "Assign part of a task to another agent")
        case "clarify": String(localized: "Ask for missing details before continuing")
        default: description
        }
    }
}

struct ToolsetMark: View {
    let toolset: Toolset
    let size: CGFloat

    var body: some View {
        ToolArtwork(name: toolset.name, label: toolset.label, size: size)
    }
}

/// The same built-in action has the same artwork in Tools, Skills and Connectors.
/// Resolve service marks locally so a custom tool name never leaves the device.
private struct ToolArtwork: View {
    let name: String
    let label: String
    let size: CGFloat
    var isProvider = false

    private var key: String { name.lowercased() }

    private var providerMark: Bool {
        if isProvider { return ProviderBrand.resolve(provider: key) != .custom }
        return ProviderBrand(rawValue: key)?.assetName != nil || key == "gemini" || key == "claude"
    }

    var body: some View {
        let side = InkBotFont.scaled(size)
        Group {
            switch key {
            case "web", "web_search":
                SkillIcon(name: "web-search", category: nil, size: size)
            case "browser":
                ConnectorSymbolTile(name: "browser", size: size)
            case "file", "files", "filesystem":
                ConnectorSymbolTile(name: "files", size: size)
            case "vision":
                PluginIcon(name: "local-vision", size: size)
            case "duckduckgo", "ddgs":
                SkillIcon(name: "duckduckgo", category: nil, size: size)
            case "arxiv", "blender", "apple-notes", "apple-reminders", "findmy", "calendar":
                SkillIcon(name: key, category: nil, size: size)
            default:
                if let brand = ConnectorBrand.resolve(name: name, slugs: [label]) {
                    CatalogLogo(name: brand.rawValue, slugs: [], size: size)
                } else if MessagingChannelIdentity.artwork(key) != nil {
                    MessagingChannelMark(id: key, size: size)
                } else if PluginIcon(name: key).brand != nil {
                    PluginIcon(name: key, size: size)
                } else if providerMark {
                    ProviderLogoView(provider: key, size: side)
                } else {
                    tile(side)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func tile(_ side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
        let (symbol, color) = design
        return ZStack {
            shape.fill(color.gradient)
            switch key {
            case "terminal":
                HStack(spacing: side * 0.06) {
                    Image(systemName: "chevron.right")
                        .font(Font.inkBotSystem(size: size * 0.42, weight: .heavy))
                    Capsule().fill(Color.mint)
                        .frame(width: side * 0.26, height: side * 0.08)
                        .offset(y: side * 0.18)
                }
            case "computer_use":
                Image(systemName: "display")
                    .font(Font.inkBotSystem(size: size * 0.49, weight: .medium))
                Image(systemName: "cursorarrow")
                    .font(Font.inkBotSystem(size: size * 0.32, weight: .bold))
                    .foregroundStyle(Color.indigo)
                    .padding(side * 0.04)
                    .background(.white, in: Circle())
                    .offset(x: side * 0.21, y: side * 0.17)
            case "image_gen":
                Image(systemName: "photo.fill")
                    .font(Font.inkBotSystem(size: size * 0.49, weight: .medium))
                    .offset(x: -side * 0.04, y: side * 0.05)
                Image(systemName: "sparkles")
                    .font(Font.inkBotSystem(size: size * 0.32, weight: .semibold))
                    .padding(side * 0.025)
                    .background(Color.purple, in: Circle())
                    .offset(x: side * 0.22, y: -side * 0.22)
            default:
                Image(systemName: symbol)
                    .font(Font.inkBotSystem(size: size * 0.48, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: side, height: side)
        .overlay(shape.strokeBorder(Color.inkBotStroke, lineWidth: 0.5))
    }

    private var design: (String, Color) {
        switch key {
        case "terminal": return ("terminal", Color(red: 0.14, green: 0.18, blue: 0.25))
        case "computer_use": return ("display", .indigo)
        case "image_gen": return ("photo.fill", .pink)
        case "code_execution": return ("chevron.left.forwardslash.chevron.right", .indigo)
        case "tts", "text_to_speech": return ("waveform", .red)
        case "video_gen": return ("video.fill", .purple)
        case "session_search": return ("bubble.left.and.text.bubble.right.fill", .blue)
        case "memory": return ("brain", .purple)
        case "skills": return ("sparkles", .teal)
        case "todo": return ("checklist", .green)
        case "cronjob": return ("alarm.fill", .orange)
        case "delegate": return ("person.2.fill", .teal)
        case "clarify": return ("questionmark.bubble.fill", .blue)
        default:
            let glyph = ConnectorSymbol.of(name)
            return (glyph == "powerplug" ? "wrench.and.screwdriver.fill" : glyph, MarketplaceTile.color(for: name))
        }
    }
}

struct ToolsetSetupSections: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var page: ToolsetPageModel
    let toolset: Toolset
    let router: SettingsRouter
    @Binding var editing: ToolEnvVar?

    var body: some View {
        switch page.setup {
        case .loading:
            Section {
                InkBotDelayedProgressView(label: String(localized: "Loading setup…"), labelFont: Font.inkBot(.body))
            }
        case .absent:
            if !toolset.configured, !page.readOnly {
                Section {
                    Button("Open Keys") { SettingsNavigator.openRoot("keys", router: router) }.accessibilityIdentifier("toolset-open-keys")
                }
            }
        case .failed:
            Section {
                VStack(alignment: .leading, spacing: dp(8)) {
                    Text("Couldn’t load this tool’s setup.").foregroundStyle(Color.inkBotLabel2)
                    Button("Try Again") { Task { await page.load() } }.inkBotBorderedButtonStyle()
                }
                .padding(.vertical, dp(4))
            }
        case .loaded(let config):
            runsOn(config)
            if let provider = page.expandedProvider {
                keys(provider)
                if let key = provider.postSetup { oneTime(provider, key: key) }
                if let models = page.models { modelSection(models, provider: provider) }
            }
        }
        if toolset.name == "terminal" { backends }
        if toolset.name == "vision" {
            // 3x §17.5 g (DECISION R3-d): the web's hint, then the way to the model (the web's link opens its Models
            // settings; here the row opens Auxiliary Models, where Vision is a row). Not shown when this gateway has
            // no vision helper job to set: never a control that does nothing.
            Section {
                if page.hasVisionTask {
                    Button {
                        // [model-scope] Another bot's Vision opens that bot's own Auxiliary Models (it opened the
                        // default bot's, whose pick would not reach this bot); the default bot's stays Settings' page.
                        if BotModelPages.isDefault(page.profile) {
                            SettingsNavigator.openRoot("auxiliary-models", router: router)
                        } else {
                            router.push("Auxiliary Models", AuxiliaryModelsView(router: router, profile: page.profile, botName: page.bot))
                        }
                    } label: {
                        HStack {
                            Text("Choose Vision Model").foregroundStyle(Color.inkBotLabel)
                            Spacer()
                            SettingsChevron()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("toolset-vision-model")
                }
            } footer: { InkBotSectionFooter {
                Text("Vision uses your auxiliary model configuration — the image-capable model is picked there, not per-provider here.")
            } }
            .task {
                guard !page.hasVisionTask, let shared = router.gatewaySettings?.settingsAPI else { return }
                // [model-scope] This bot's own helper jobs, as the page the row opens reads them.
                let api = BotModelPages.isDefault(page.profile) ? shared : GatewaySettingsAPI(client: shared.client, profile: page.profile)
                page.hasVisionTask = ((try? await api.auxiliary()) ?? []).contains { $0.task == "vision" }
            }
        }
        if toolset.name == "computer_use" {
            Section {} footer: { InkBotSectionFooter {
                Text("Computer Use needs permissions granted on the screen of \(HostWord.phrase). Set it up in Hermes there.")
            } }
        }
        if toolset.name == "browser" {
            Section {} footer: { InkBotSectionFooter {
                Text("To let \(page.bot) browse with your saved logins, turn on Use My Real Browser Profile in Hermes on \(HostWord.phrase).")
            } }
        }
    }

    // MARK: Runs On

    @ViewBuilder private func runsOn(_ config: ToolsetConfig) -> some View {
        if !config.hasCategory {
            Section {} footer: { InkBotSectionFooter { Text("This toolset has no provider options — enable it and it works with your current setup.") }}
        } else if config.providers.isEmpty {
            Section { Text("No providers are available for this toolset right now.").foregroundStyle(Color.inkBotLabel2) } header: { InkBotSectionLabel { Text("Providers") } }
        } else {
            Section {
                ForEach(config.providers) { provider in
                    providerRow(provider, config: config)
                }
                if let name = page.needsNous {
                    NoticeRow(text: String(localized: "Sign in with your Nous account. \(name) is saved but will only work once you sign in with your Nous account."),
                              symbol: "person.crop.circle.badge.exclamationmark", tint: .orange, action: "Open Gateway",
                              run: { SettingsNavigator.openRoot("gateway", router: router) })
                }
            } header: { InkBotSectionLabel {
                Text("Providers")
            } } footer: { InkBotSectionFooter {
                if toolset.name == "web" {
                    Text("Search: \(config.searchBackend ?? String(localized: "not set")) · Extract: \(config.extractBackend ?? String(localized: "not set"))")
                        .accessibilityIdentifier("toolset-web-backends")
                }
            } }
        }
    }

    @ViewBuilder private func providerRow(_ provider: ToolProvider, config: ToolsetConfig) -> some View {
        let isWeb = toolset.name == "web"
        VStack(alignment: .leading, spacing: dp(8)) {
            Button {
                if isWeb || provider.isActive { page.expand(provider) } else { page.select(provider) }
            } label: {
                HStack(spacing: dp(12)) {
                    ToolArtwork(name: provider.name, label: provider.webBackend ?? "", size: Theme.isDesktop ? 30 : 36, isProvider: true)
                    VStack(alignment: .leading, spacing: dp(4)) {
                        HStack(spacing: dp(6)) {
                            Text(provider.name).font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                            if !provider.badge.isEmpty {
                                InkBotBadge(text: provider.badge.lowercased() == "free" ? String(localized: "Free") : provider.badge,
                                        tone: .neutral, style: .soft)
                            }
                        }
                        if !provider.tag.isEmpty {
                            Text(providerPurpose(provider.tag)).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                        }
                        if let word = provider.statusWord {
                            Text(word).font(Font.inkBot(.caption)).foregroundStyle(provider.status == "ready" ? Color.inkBotGreen : Color.inkBotOrange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if page.selecting == provider.name {
                        ProgressView()
                    } else if isWeb, page.expandedProvider?.name == provider.name {
                        Image(systemName: "checkmark.circle.fill").font(Font.inkBot(.body, weight: .semibold))
                            .foregroundStyle(Color.inkBotTint).accessibilityLabel("Selected")
                    } else if !isWeb, provider.isActive {
                        Image(systemName: "checkmark").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotTint).accessibilityLabel("In use")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.card)
            .disabled((page.readOnly && !isWeb) || page.selecting != nil)
            .accessibilityIdentifier("toolset-provider-\(provider.name)")
            if isWeb {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(8)))
                                                          : AnyLayout(HStackLayout(spacing: dp(10)))
                layout {
                    if provider.capabilities.contains("search") {
                        capability(provider, "search", inUse: config.searchBackend != nil && config.searchBackend == provider.webBackend)
                    }
                    if provider.capabilities.contains("extract") {
                        capability(provider, "extract", inUse: config.extractBackend != nil && config.extractBackend == provider.webBackend)
                    }
                }
            }
        }
        .padding(.vertical, dp(4))
    }

    private func providerPurpose(_ tag: String) -> String {
        switch tag {
        case "Search and read pages": String(localized: "Search the web and read pages")
        case "Search only": String(localized: "Search only")
        case "Fast image models": String(localized: "Fast image models")
        default: tag
        }
    }

    @ViewBuilder private func capability(_ provider: ToolProvider, _ kind: String, inUse: Bool) -> some View {
        if inUse {
            Label(kind == "search" ? String(localized: "Search backend") : String(localized: "Extract backend"), systemImage: "checkmark")
                .font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotTint)
                .accessibilityIdentifier("toolset-in-\(kind)-\(provider.name)")
        } else if !page.readOnly {
            Button(kind == "search" ? String(localized: "Use for Search") : String(localized: "Use for Extract")) {
                page.select(provider, capability: kind)
            }
            .inkBotRowActionButtonStyle().font(Font.inkBot(.footnote, weight: .semibold))
            .disabled(page.selecting != nil)
            .accessibilityIdentifier("toolset-use-\(kind)-\(provider.name)")
        }
    }

    // MARK: Keys

    @ViewBuilder private func keys(_ provider: ToolProvider) -> some View {
        Section {
            if provider.envVars.isEmpty {
                Text("No API key required.").foregroundStyle(Color.inkBotLabel2)
            }
            ForEach(provider.envVars) { variable in
                Button {
                    if !page.readOnly { editing = variable }
                } label: {
                    HStack {
                        Text(variable.prompt).foregroundStyle(Color.inkBotLabel).frame(maxWidth: .infinity, alignment: .leading)
                        if page.keyBusy == variable.key { ProgressView() }
                        else { Text(variable.isSet ? String(localized: "Set") : String(localized: "Not Set")).foregroundStyle(variable.isSet ? Color.inkBotLabel2 : Color.inkBotOrange) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle.card)
                .disabled(page.readOnly || page.keyBusy != nil)
                .accessibilityIdentifier("toolset-key-\(variable.key)")
                if let link = variable.url, let url = URL(string: link) {
                    Button("Get a Key") { LinkOpener.openOutside(url) }.accessibilityIdentifier("toolset-get-key-\(variable.key)")
                }
            }
        } header: { InkBotSectionLabel {
            Text(provider.envVars.isEmpty ? String(localized: "Keys") : String(localized: "Keys for \(provider.name)"))
        } }
    }

    // MARK: One-time install

    @ViewBuilder private func oneTime(_ provider: ToolProvider, key: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: dp(10)) {
                switch page.install {
                case .done:
                    Text("Setup complete. \(key) installed.").foregroundStyle(Color.inkBotLabel).accessibilityIdentifier("toolset-setup-done")
                case .failed:
                    Text("Setup finished with errors. Setting up \(key) did not finish. Run it again, or check \(HostWord.phrase).")
                        .foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("toolset-setup-failed")
                default:
                    Text(provider.status == "ready" ? "Installed. Run setup again only if something is broken."
                         : "This backend needs a one-time install (\(key)). It runs on \(HostWord.phrase) and may take a few minutes.")
                        .foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                }
                if case .running(let line) = page.install {
                    HStack(spacing: dp(10)) { ProgressView(); Text("Installing…").foregroundStyle(Color.inkBotLabel2) }
                    if !line.isEmpty { Text(line).font(Font.inkBotMono(.caption)).foregroundStyle(Color.inkBotLabel2).lineLimit(1) }
                } else if !page.readOnly {
                    Button(page.install == .failed ? String(localized: "Run Again") : (provider.status == "ready" || page.install == .done ? String(localized: "Run Setup Again") : String(localized: "Run Setup"))) {
                        page.runSetup(key)
                    }
                    .inkBotBorderedButtonStyle()
                    .accessibilityIdentifier("toolset-post-setup")
                }
            }
            .padding(.vertical, dp(4))
        } header: { InkBotSectionLabel { Text("One-Time Install") } }
    }

    // MARK: Model

    @ViewBuilder private func modelSection(_ models: ToolModels, provider: ToolProvider) -> some View {
        Section {
            ForEach(models.models) { model in
                Button { page.setModel(model) } label: {
                    HStack(spacing: dp(12)) {
                        VStack(alignment: .leading, spacing: dp(4)) {
                            Text(model.id == models.fallback ? String(localized: "\(model.display) · default") : model.display).foregroundStyle(Color.inkBotLabel)
                            if !model.caption.isEmpty { Text(model.caption).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if page.settingModel == model.id { ProgressView() }
                        else if models.current == model.id {
                            Image(systemName: "checkmark").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotTint).accessibilityLabel("In use")
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle.card)
                .disabled(!provider.isActive || page.readOnly || page.settingModel != nil)
                .accessibilityIdentifier("toolset-model-\(model.id)")
            }
        } header: { InkBotSectionLabel {
            Text("Model · \(CapabilitiesModel.plural(models.models.count, String(localized: "model"), String(localized: "models")))")
        } } footer: { InkBotSectionFooter {
            if !provider.isActive { Text("Select this backend first to change its model.") }
            // [model-scope] Owner 2026-11-03: whose it is (`setToolModel(profile:)`); the page's footer says new chats.
            else { Text(SettingsWords.toolModelScope(bot: page.bot)).accessibilityIdentifier("toolset-model-scope") }
        } }
    }

    // MARK: Terminal

    @ViewBuilder private var backends: some View {
        if let list = page.backends {
            let active = list.first(where: \.active)
            Section {
                ForEach(list) { backend in
                    Button { page.pick(backend) } label: {
                        HStack(spacing: dp(12)) {
                            VStack(alignment: .leading, spacing: dp(4)) {
                                Text(backend.label).font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                                if !backend.description.isEmpty {
                                    Text(backend.description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                                }
                                Text(backend.isReady ? String(localized: "Ready") : backend.status == "unavailable" ? String(localized: "Unavailable") : String(localized: "Needs setup"))
                                    .font(Font.inkBot(.caption)).foregroundStyle(backend.isReady ? Color.inkBotGreen : backend.status == "unavailable" ? Color.inkBotRed : Color.inkBotOrange)
                                if !backend.isReady, !backend.detail.isEmpty {
                                    Text(backend.detail).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if page.settingBackend == backend.name { ProgressView() }
                            else if backend.active {
                                Image(systemName: "checkmark").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotTint).accessibilityLabel("In use")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .disabled(page.readOnly || page.settingBackend != nil)
                    .accessibilityIdentifier("terminal-backend-\(backend.name)")
                }
                if let active, !active.isReady, active.name != "local", !page.readOnly, let local = list.first(where: { $0.name == "local" }) {
                    Button("Use Local") { page.setBackend(local) }.accessibilityIdentifier("terminal-use-local")
                }
            } header: { InkBotSectionLabel {
                Text("Execution Backend")
            } } footer: { InkBotSectionFooter {
                if let active, !active.isReady {
                    Text("This backend is currently selected without full setup — commands will fail until setup is complete.").foregroundStyle(Color.inkBotRed)
                }
            } }
        } else if page.backendsFailed {
            Section {
                VStack(alignment: .leading, spacing: dp(8)) {
                    Text("Couldn’t load terminal backends").foregroundStyle(Color.inkBotLabel2)
                    Button("Try Again") { Task { await page.loadBackends() } }.inkBotBorderedButtonStyle()
                }
            } header: { InkBotSectionLabel { Text("Execution Backend") } }
        }
    }
}
