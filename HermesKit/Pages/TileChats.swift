import Foundation

nonisolated enum TileChats {
    // Read-only recognition of old, internal dashboard conversations. Never update the gateway.
    static let openings = [
        "Make me a live tile for my InkBot Dashboard",
        "Change my InkBot Dashboard tile",
        "I rolled my InkBot tile",
        // Earlier clients used the upstream name.
        "Make me a live tile for my Hermes HQ Dashboard",
        "Change my Hermes HQ Dashboard tile",
        "I rolled my Hermes HQ tile",
    ]

    /// A chat's first message (the gateway's `preview`) is one of the app's asks for a tile.
    static func isTileChat(preview: String?) -> Bool {
        guard let preview else { return false }
        let text = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        return openings.contains { text.hasPrefix($0) }
    }

    static func isTileChat(_ row: SidebarSessionRow) -> Bool { isTileChat(preview: row.preview) }
}
