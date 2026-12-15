// Developer preview and legacy preference compatibility.
#if DEBUG
import Foundation

nonisolated struct WhatsNewFeature: Equatable, Hashable, Identifiable, Sendable {
    enum Accent: String, Equatable, Hashable, Sendable {
        case tint, emerald, amber, indigo, violet
    }

    var id: String
    var symbol: String
    var accent: Accent
    var title: String
    var detail: String
}

nonisolated struct WhatsNewRelease: Equatable, Hashable, Identifiable, Sendable {
    /// Stable major-update key stored in UserDefaults (`hqn.whatsNew.lastSeenRelease`).
    /// Keep this identical across patch releases; bump it only for major feature releases.
    var id: String
    var versionLabel: String
    var title: String
    var subtitle: String
    var features: [WhatsNewFeature]

    // Only the explicit debug preview reads this catalogue.
    static let current = WhatsNewRelease(
        id: "inkbot-preview",
        versionLabel: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–",
        title: String(localized: "What’s New"),
        subtitle: "InkBot",
        features: [
            WhatsNewFeature(id: "sessions", symbol: "bubble.left.and.bubble.right", accent: .tint,
                            title: String(localized: "Chats"), detail: String(localized: "Needs Your Input")),
            WhatsNewFeature(id: "agents", symbol: "person.2", accent: .indigo,
                            title: String(localized: "Agents"), detail: String(localized: "Agent for New Chats")),
            WhatsNewFeature(id: "tasks", symbol: "checklist", accent: .emerald,
                            title: String(localized: "Tasks"), detail: String(localized: "Scheduled Tasks")),
            WhatsNewFeature(id: "library", symbol: "folder", accent: .amber,
                            title: String(localized: "Library"), detail: String(localized: "Continue with Agent"))
        ]
    )
}
#endif
