import Foundation

// Compatibility for previously received task cards. No setup, catalogue or settings API.
nonisolated enum ProactivityBeta {
    static let pluginName = "hermes-hq-proactive"
    static let undoHideVersion = "0.8.0-beta.1"
    static let hiddenWords = String(localized: "Hidden · Fewer like this")
    static let undoTitle = String(localized: "Undo")
    static let undoFailedWords = String(localized: "Couldn’t undo. It stays hidden.")
}
