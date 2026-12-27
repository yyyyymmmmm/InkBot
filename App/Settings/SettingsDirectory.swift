// One ordered list of destinations for iPhone/iPad Settings and the Mac Settings sidebar.
// Each group is a heading, never an extra screen. Gateway availability also governs search and restoration.

import UIKit

struct SettingsDirectory {
    struct Group: Identifiable {
        let title: String
        let items: [SettingsDestination]
        var id: String { title }

        init(_ title: String, _ items: [SettingsDestination]) {
            self.title = title
            self.items = items
        }
    }

    let groups: [Group]

    /// Supplement the catalog only for destinations already present in the signed-in index.
    static let searchAliases: [String: [String]] = [
        "row:ui-scale": ["字号", "字体", "字体大小", "放大文字", "调大字体"],
        "row:appearance": ["外观模式", "明暗模式", "深色模式", "暗色模式", "浅色模式", "dark mode", "light mode"],
        "row:send-while-busy": ["插话", "打断", "排队发送"],
        "config:model": ["换模型", "切换模型", "添加模型", "添加服务商", "全部服务商", "自定义服务商", "默认模型"],
        "openclaw:models": ["换模型", "切换模型", "添加模型", "添加服务商", "全部服务商", "默认模型"],
        "skills": ["技能市场", "安装技能", "添加技能"],
        "plugins": ["插件中心", "安装插件", "添加插件"],
        "connectors": ["连接应用", "添加连接器", "接入应用"],
        "more:messaging": ["消息渠道", "添加渠道", "接入渠道"],
        "device-access": ["相册权限", "日历权限", "定位权限", "通讯录权限"],
    ]

    /// Keep retired add-ons out of Settings search and old saved routes.
    static func retiredTool(_ id: String) -> Bool {
        id == "proactivity-beta" || id.hasPrefix("proactivity-beta:") ||
            id == "gbrain" || id == "more:gbrain" || id == PluginCatalogEntry.gbrainRowID ||
            id == "more:" + PluginCatalogEntry.gbrainRowID
    }

    // Nested routes stay searchable and restorable, without repeating their rows on the first screen.
    let children: [SettingsDestination: [SettingsDestination]]

    static let openClawConnection = ["config", "devices", "status", "labs", "debug", "about"]
    static let openClawSetup = ["models", "profile", "voice", "search", "portals", "secrets", "approvals", "memory-import"] + openClawConnection

    static func isSetupPage(_ id: String) -> Bool {
        id.hasPrefix("openclaw-") && openClawSetup.contains(String(id.dropFirst("openclaw-".count)))
    }

    func owner(of destination: SettingsDestination) -> SettingsDestination {
        children.first { $0.value.contains(destination) }?.key ?? destination
    }

    init(services: any AppServices, moreRows: [MoreRow] = []) {
        self.init(openClaw: services.account?.isOpenClaw == true, connected: (services as? AppModel)?.gateway != nil,
                  hasConfig: (services as? GatewaySettingsServices)?.configStore != nil, moreIDs: moreRows.map(\.id))
    }

    init(openClaw: Bool, connected: Bool, hasConfig: Bool, moreIDs: [String] = []) {
        let preferences: [SettingsDestination] = [.appearance, .chat, openClaw ? .sounds : .notifications]
        var groups = [Group(String(localized: "Preferences"), preferences)]
        var children: [SettingsDestination: [SettingsDestination]] = [:]
        let agent = String(localized: "Agent")
        let tools = String(localized: "Tools & Services")
        let privacy = String(localized: "Privacy & Data")
        let localPrivacy: [SettingsDestination] = DeviceWord.isMac ? [] : [.deviceLock]

        if openClaw {
            if connected {
                groups += [
                    Group(agent, [.openClaw("models"), .openClaw("profile"), .openClaw("voice")]),
                    Group(tools, [.openClaw("search"), .openClaw("portals"), .openClaw("secrets")]),
                    Group(privacy, localPrivacy + [.openClaw("approvals"), .openClaw("memory-import")]),
                ]
                children[.gateway] = Self.openClawConnection.map(SettingsDestination.openClaw)
            } else if !localPrivacy.isEmpty {
                groups.append(Group(privacy, localPrivacy))
            }
        } else {
            children[.notifications] = [.sounds]
            if hasConfig {
                groups += [
                    Group(agent, [.config("model"), .config("chat"), .config("voice")]),
                    Group(tools, [.capabilities, .config("workspace"), .services]),
                    Group(privacy, localPrivacy + [.config("safety"), .backup]),
                ]
                children[.gateway] = [.billing]
                children[.services] = [.providers, .keys, .shopping]
                children[.config("chat")] = [.config("memory")]
                children[.config("safety")] = [.deviceAccess, .passwords]
                children[.capabilities] = [.config("browser")]
                children[.config("workspace")] = [.config("advanced")]
            } else {
                groups.append(Group(agent, [.config("voice")]))
                if DeviceWord.isMac { groups.append(Group(tools, [.capabilities])) }
                groups.append(Group(privacy, localPrivacy + [.deviceAccess]))
            }
        }
        // Mac-only bot/channel management belongs to the active connection.
        if !openClaw || connected {
            children[.gateway, default: []] += moreIDs.filter { !Self.retiredTool($0) }.map(SettingsDestination.more)
        }
        groups.append(Group(String(localized: "Help & Support"), [.help, .feedback, .about]))
        self.groups = groups
        self.children = children
    }

    func contains(_ destination: SettingsDestination) -> Bool {
        let root = owner(of: destination)
        return root == .gateway || groups.contains { $0.items.contains(root) }
    }
}

/// The storage key is also the search route. Changing a group or its label leaves restored pages intact.
enum SettingsDestination: Hashable, Identifiable {
    case gateway
    // App
    case appearance
    case chat
    case notifications
    case sounds
    case deviceLock
    case deviceAccess
    // Gateway settings
    case config(String)
    case openClaw(String)
    case capabilities
    // Accounts & Keys
    case services
    case passwords
    case shopping
    case providers
    case keys
    case billing
    // Bots & Channels (Mac-only setup pages dissolved from More)
    case more(String)
    // Backup & About
    case backup
    case help, feedback, about

    var id: String { storageKey }

    /// Preserve the identifiers used by shortcuts, UI automation and accessibility.
    var rowIdentifier: String {
        switch self {
        case .appearance, .chat, .sounds: "settings.\(storageKey)-row"
        default: "settings." + storageKey.replacingOccurrences(of: ":", with: ".")
        }
    }

    var storageKey: String {
        switch self {
        case .gateway: "gateway"
        case .appearance: "appearance"
        case .chat: "chat"
        case .notifications: "notifications"
        case .sounds: "sounds"
        case .deviceLock: "device-lock"
        case .deviceAccess: "device-access"
        case .openClaw(let id): "openclaw:\(id)"
        case .config(let id): "config:\(id)"
        case .capabilities: "capabilities"
        case .services: "services"
        case .passwords: "vault"
        case .shopping: "shopping"
        case .providers: "providers"
        case .keys: "keys"
        case .billing: "billing"
        case .more(let id): "more:\(id)"
        case .backup: "backup-reset"
        case .help: "help"
        case .feedback: "feedback"
        case .about: "about"
        }
    }

    init?(storageKey: String) {
        guard !SettingsDirectory.retiredTool(storageKey) else { return nil }
        if storageKey.hasPrefix("config:") {
            let id = String(storageKey.dropFirst("config:".count))
            guard ConfigCatalog.section(id) != nil else { return nil }
            self = .config(id)
            return
        }
        if storageKey.hasPrefix("openclaw:") {
            self = .openClaw(String(storageKey.dropFirst("openclaw:".count)))
            return
        }
        if storageKey.hasPrefix("more:"), SettingsDirectory.isSetupPage(String(storageKey.dropFirst("more:".count))) {
            self = .openClaw(String(storageKey.dropFirst("more:openclaw-".count)))
            return
        }
        if storageKey.hasPrefix("more:") {
            self = .more(String(storageKey.dropFirst("more:".count)))
            return
        }
        switch storageKey {
        case "gateway": self = .gateway
        case "appearance": self = .appearance
        case "chat": self = .chat
        case "notifications": self = .notifications
        case "sounds": self = .sounds
        case "device-lock": self = .deviceLock
        case "device-access": self = .deviceAccess
        case "capabilities": self = .capabilities
        case "services": self = .services
        case "vault": self = .passwords
        case "shopping": self = .shopping
        case "providers": self = .providers
        case "keys": self = .keys
        case "billing": self = .billing
        case "backup-reset": self = .backup
        case "help": self = .help
        case "feedback": self = .feedback
        case "about": self = .about
        default: return nil
        }
    }

    func title(services: any AppServices, moreRows: [MoreRow] = []) -> String {
        switch self {
        case .gateway: String(localized: "Current Connection")
        case .appearance: AppearancePage.title
        case .chat: ChatSettingsPage.title
        case .notifications: String(localized: "Notifications & Sounds")
        case .sounds: SoundsHapticsPage.title
        case .deviceLock: String(localized: "Device Lock")
        case .deviceAccess: String(localized: "Device Access")
        case .openClaw(let id): SettingsSearch.openClawPages.first { $0.id == storageKey }?.label ?? id.capitalized
        case .config(let id):
            ConfigCatalog.section(id).map { ConfigScreens.displayTitle(for: $0, services: services) } ?? id.capitalized
        case .capabilities: String(localized: "Tools & Extensions")
        case .services: String(localized: "Services & Keys")
        case .passwords: String(localized: "Passwords")
        case .shopping: String(localized: "Shopping & Payments")
        case .providers: String(localized: "Providers")
        case .keys: String(localized: "Keys")
        case .billing: String(localized: "Billing")
        case .more(let id): moreRows.first { $0.id == id }?.title ?? id.capitalized
        case .backup: BackupResetPage.title
        case .help: String(localized: "Help Center")
        case .feedback: String(localized: "Feedback")
        case .about: String(localized: "About InkBot")
        }
    }

    func symbol(moreRows: [MoreRow] = []) -> String {
        switch self {
        case .gateway: "desktopcomputer"
        case .appearance: DeviceWord.isMac ? "paintbrush" : "paintpalette"
        case .chat: "bubble.left.and.bubble.right"
        case .notifications: "bell.badge"
        case .sounds: "speaker.wave.2"
        case .deviceLock: "lock.shield"
        case .deviceAccess: "hand.raised"
        case .openClaw(let id):
            switch id {
            case "models": "cpu"
            case "search": "globe"
            case "voice": "waveform"
            case "config": "slider.horizontal.3"
            case "approvals": "checkmark.shield"
            case "devices": "desktopcomputer"
            case "status": "gauge.with.dots.needle.67percent"
            case "labs": "flask"
            case "debug": "ant"
            case "about": "info.circle"
            case "secrets": "key"
            case "profile": "person.crop.square"
            case "memory-import": "square.and.arrow.down"
            case "portals": "globe"
            default: "gearshape"
            }
        case .config("chat") where !DeviceWord.isMac: "brain.head.profile"
        case .config(let id): ConfigCatalog.section(id)?.symbol ?? "gearshape"
        case .capabilities: "square.grid.2x2"
        case .services: "key.horizontal"
        case .passwords: "person.badge.key"
        case .shopping: "bag"
        case .providers: "bolt"
        case .keys: "key"
        case .billing: "creditcard"
        case .more(let id): moreRows.first { $0.id == id }?.symbol.map(PagesTabs.outlineSymbol) ?? "square.grid.2x2"
        case .backup: "arrow.up.arrow.down.circle"
        case .help: "questionmark.circle"
        case .feedback: "text.bubble"
        case .about: "info.circle"
        }
    }

    /// Search and the directory use the same icon for a destination. A field inherits its page.
    static func searchSymbol(for target: SettingsSearchEntry.Target) -> String {
        switch target {
        case .page(let key), .field(let key, _):
            return ConfigCatalog.page(key)?.symbol ?? "slider.horizontal.3"
        case .action(let action):
            switch action {
            case "import": return "square.and.arrow.down"
            case "export": return "square.and.arrow.up"
            case "clear-models": return "star.slash"
            default: return "arrow.counterclockwise"
            }
        case .root(let id):
            switch id {
            case "row:language": return "globe"
            case AppearanceRows.lightOrDark: return "circle.lefthalf.filled"
            case AppearanceRows.uiScale: return "textformat.size"
            case "app-icon": return "app"
            case AppearanceRows.chatBackground, "background:app": return "photo"
            case ChatSettingsRows.sendWhileBusy: return "paperplane"
            case ChatSettingsRows.dictationShortcut: return "mic"
            case ChatSettingsRows.openLinksIn: return "safari"
            case "tool-calls", ChatSettingsRows.workSummary: return "square.3.layers.3d"
            case "phone-calls": return "phone"
            case "openclaw:skills", "openclaw:skill-workshop": return CapabilitiesTab.skills.symbol
            case "openclaw:plugins": return CapabilitiesTab.plugins.symbol
            case "openclaw:mcp": return CapabilitiesTab.connectors.symbol
            case "openclaw:channels": return "message"
            default: break
            }
            if let tab = CapabilitiesTab(rawValue: id) { return tab.symbol }
            if id.hasPrefix("more:"), let row = MorePages.pages.first(where: { "more:" + $0.id == id }) {
                return PagesTabs.outlineSymbol(row.symbol)
            }
            return (section(forRootID: id) ?? section(forRowID: id))?.symbol() ?? "slider.horizontal.3"
        }
    }

    /// Maps legacy `SettingsCategory` jumps (e.g. from Open Quickly or older callers) to a sensible default section.
    static func defaultSection(for category: SettingsCategory) -> SettingsDestination {
        switch category {
        case .general: .notifications
        case .appearance: .appearance
        case .chat: .chat
        case .gateway: .config("model")
        case .accounts: .providers
        case .tools: .capabilities
        case .about: .about
        }
    }

    /// The legacy `SettingsCategory` this section belongs to, so `router.jump(category)` is a no-op when the user is
    /// already inside a section of that category (e.g. clicking a sub-page row inside `Advanced` or `Voice` keeps the
    /// current section as root instead of jumping back to `Models`).
    var legacyCategory: SettingsCategory {
        switch self {
        case .notifications, .sounds, .deviceLock, .deviceAccess: .general
        case .appearance: .appearance
        case .chat: .chat
        case .gateway, .config, .backup: .gateway
        case .openClaw: SettingsNavigator.openClawCategory(of: storageKey) ?? .gateway
        case .services, .passwords, .shopping, .providers, .keys, .billing: .accounts
        case .capabilities, .more: .tools
        case .help, .feedback, .about: .about
        }
    }

    /// Maps a `SettingsNavigator.openRoot` id to its owning sidebar section.
    static func section(forRootID id: String) -> SettingsDestination? {
        guard !SettingsDirectory.retiredTool(id) else { return nil }
        if id.hasPrefix("openclaw:") { return SettingsDestination(storageKey: id) }
        if id.hasPrefix("config:") {
            return .config(String(id.dropFirst("config:".count)))
        }
        if id.hasPrefix("more:") {
            return .more(String(id.dropFirst("more:".count)))
        }
        if id.hasPrefix("background:") { return .appearance }
        if id == "about:privacy" || id == "about:terms" { return .about }
        switch id {
        case "gateway", SettingsSearch.statusTarget: return .gateway
        case "appearance", "theme", "backgrounds", "tab-order", "app-icon":
            return .appearance
        case "chat", "tool-calls": return .chat
        case "notifications": return .notifications
        case "sounds", "sound-picker": return .sounds
        case "device-lock": return .deviceLock
        case "device-access": return .deviceAccess
        case "auxiliary-models": return .config("model")
        case "attachment-limit": return .config("chat")
        case "sessions": return .config("workspace")
        case "browser-use-cloud": return .config("browser")
        case "phone-calls": return .config("voice")
        case "capabilities", "skills", "connectors", "tools", "plugins", ComposioRow.id: return .capabilities
        case "services": return .services
        case "vault": return .passwords
        case "shopping": return .shopping
        case "providers": return .providers
        case "keys": return .keys
        case "billing": return .billing
        case "backup-reset": return .backup
        case "help", "diagnostics", "about:perf-log", "about:detailed-log": return .help
        case "feedback": return .feedback
        case "about", "licenses": return .about
        default: return nil
        }
    }

    /// Maps an inline row id (`row:…`) to the Mac sidebar section that owns it.
    static func section(forRowID row: String) -> SettingsDestination? {
        if AppearanceRows.contains(row) { return .appearance }
        if SoundsHapticsRows.contains(row) { return .sounds }
        if ChatSettingsRows.contains(row) || row == "row:share-menu" { return .chat }
        switch row {
        case "row:tasks": return .config("workspace")
        case "row:inkbot-deployment", "row:plugin-update-checks", "row:check-plugin-updates": return .capabilities
        default: return nil
        }
    }
}
