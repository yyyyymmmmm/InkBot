import Foundation

// The inkbot-proactive plugin's identity and the words its task cards use. No setup or catalogue API here;
// deployment is InkBotPluginDeployment's.
nonisolated enum ProactivePlugin {
    static let pluginName = "inkbot-proactive"
    static let undoHideVersion = "0.1.0"
    static let hiddenWords = String(localized: "Hidden · Fewer like this")
    static let undoTitle = String(localized: "Undo")
    static let undoFailedWords = String(localized: "Couldn’t undo. It stays hidden.")
}
