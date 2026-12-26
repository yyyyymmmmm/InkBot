// [connectors-ux] The pieces every Connectors row and page share (owner 2026-10-31: "The connectors page needs a lot
// of UI UX work"): one status line (a coloured dot, then the words), one header for a connector's, a catalog app's and
// a managed app's page, and one stand-in for a missing logo (a symbol on a quiet tile, never a letter:
// `mem:composio-connectors.md`, "never letter tiles").

import SwiftUI
import UIKit

/// How a connector is doing, as the dot (and, for trouble, the words) show it.
enum ConnectorTone {
    case good, quiet, busy, warn, bad

    var dot: Color {
        switch self {
        case .good: Color.inkBotGreen
        case .quiet: Color.inkBotLabel3
        case .busy: Color.inkBotLabel2
        case .warn: Color.inkBotOrange
        case .bad: Color.inkBotRed
        }
    }

    /// Trouble is said in its colour; everything else in the row's second ink.
    var words: Color {
        switch self {
        case .warn: Color.inkBotOrange
        case .bad: Color.inkBotRed
        default: Color.inkBotLabel2
        }
    }

    var isTrouble: Bool { self == .warn || self == .bad }

    var inkBotTone: InkBotTone {
        switch self {
        case .good: .success
        case .warn: .warning
        case .bad: .danger
        case .quiet, .busy: .neutral
        }
    }

    static func of(_ server: McpServer) -> ConnectorTone {
        if !server.enabled { return .quiet }
        if ServerIssues.kind(of: server) == .needsAuth { return .warn }
        switch server.status {
        case "connected": return .good
        case "failed": return .bad
        case "connecting": return .busy
        default: return .quiet
        }
    }

    static func of(_ app: ManagedApp, connecting: Bool = false) -> ConnectorTone {
        if connecting { return .warn }
        switch app.state {
        case .connected: return .good
        case .broken: return .bad
        case .expired, .connecting: return .warn
        default: return .quiet
        }
    }
}

/// "● Connected · 12 tools": the row's second line.
struct ConnectorStatusLine: View {
    var words: String
    var tone: ConnectorTone
    /// The dot grows with the words, up to 10 pt.
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = dp(7)

    var body: some View {
        let dot = min(side, 10)
        HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
            Circle().fill(tone.dot).frame(width: dot, height: dot)
                // centred on the first line's lowercase letters, not sitting on its baseline
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + dot * 0.32 }
                .accessibilityHidden(true)
            Text(words).font(Font.inkBot(.subheadline)).foregroundStyle(tone.words)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The state word in a semantic badge, for a page's header (adapts shape across Native & Desktop Looks).
struct ConnectorStateBadge: View {
    var words: String
    var tone: ConnectorTone

    var body: some View {
        InkBotBadge(text: words, tone: tone.inkBotTone, style: .soft, showsDot: true)
    }
}

/// The top of a connector's, a catalog app's or a managed app's page: its logo, its name, its state and where it comes
/// from, and what it does. One layout for the three, so they read as one family.
struct ConnectorHeader<Logo: View>: View {
    var title: String
    var state: (words: String, tone: ConnectorTone)?
    /// Where it comes from ("Managed", "From the Browser plugin", "Hermes app catalog").
    var kind: String?
    var description: String = ""
    var stateID = "connector-header-state"
    @ViewBuilder var logo: () -> Logo

    var body: some View {
        Section {
            // One row: what it does sits under the name and logo, not in a row of its own under a rule that started
            // at the name.
            VStack(alignment: .leading, spacing: dp(10)) {
                HStack(alignment: .center, spacing: dp(14)) {
                    logo()
                    VStack(alignment: .leading, spacing: dp(6)) {
                        Text(title).font(Font.inkBot(.title3, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel)
                            .fixedSize(horizontal: false, vertical: true)
                        if state != nil || kind != nil {
                            // A long kind goes under the badge rather than squeezing it.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: dp(6)) { badge; kindText }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading, spacing: dp(4)) { badge; kindText }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !description.isEmpty {
                    Text(description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, dp(6))
        }
    }

    @ViewBuilder private var badge: some View {
        if let state { ConnectorStateBadge(words: state.words, tone: state.tone).accessibilityIdentifier(stateID) }
    }

    @ViewBuilder private var kindText: some View {
        if let kind { Text(kind).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true) }
    }
}

/// First-party tools have stable, distinct glyphs even with no network or catalog.
struct ConnectorSymbolTile: View {
    var name: String
    var symbol: String? = nil
    var size: CGFloat = 34

    static func builtIn(_ name: String) -> String? {
        switch name.lowercased() {
        case "browser", "浏览器": "globe"
        case "files", "filesystem", "file system", "file-system", "file_system", "文件", "文件系统": "folder.fill"
        default: nil
        }
    }

    var body: some View {
        let side = InkBotFont.scaled(size)
        Group {
            if symbol == nil, let glyph = Self.builtIn(name) {
                let web = glyph == "globe"
                let colors = web
                    ? [Color(red: 0.13, green: 0.76, blue: 0.94), Color(red: 0.06, green: 0.28, blue: 0.90)]
                    : [Color(red: 0.46, green: 0.57, blue: 1), Color(red: 0.29, green: 0.25, blue: 0.84)]
                Image(systemName: glyph)
                    .font(Font.inkBotSystem(size: size * (web ? 0.64 : 0.51), weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: side, height: side)
                    .background(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: side * 0.24))
            } else {
                Image(systemName: symbol ?? ConnectorSymbol.of(name))
                    .font(Font.inkBotSystem(size: size * 0.46, weight: .regular))
                    .foregroundStyle(Color.inkBotLabel2)
                    .frame(width: side, height: side)
                    .background(Color.inkBotFill3, in: RoundedRectangle(cornerRadius: side * 0.24))
            }
        }
        .accessibilityHidden(true)
    }
}

nonisolated enum ConnectorSymbol {
    /// Words in a connector's name and the symbol each one suggests; the first that appears wins.
    private static let words: [(String, String)] = [
        ("shop", "bag.fill"), ("pay", "creditcard"),
        ("browser", "globe"), ("chrome", "globe"), ("web", "globe"), ("fetch", "arrow.down.circle"),
        ("file", "folder"), ("drive", "folder"), ("memory", "brain"), ("terminal", "terminal"), ("shell", "terminal"),
        ("git", "arrow.triangle.branch"), ("sql", "cylinder"), ("postgres", "cylinder"), ("database", "cylinder"),
        ("db", "cylinder"), ("time", "clock"), ("calendar", "calendar"), ("mail", "envelope"), ("search", "magnifyingglass"),
        ("map", "map"), ("weather", "cloud.sun"), ("image", "photo"), ("photo", "photo"), ("voice", "waveform"),
        ("audio", "waveform"), ("note", "note.text"), ("think", "brain"),
    ]

    static func of(_ name: String) -> String {
        let lower = name.lowercased()
        let tokens = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // A short word counts only at either end of one of the name's words ("github", "mysql", "duckdb"), not inside
        // one ("digital", "feedback", "runtime").
        func has(_ word: String) -> Bool {
            word.count > 4 ? lower.contains(word) : tokens.contains { $0.hasPrefix(word) || $0.hasSuffix(word) }
        }
        return words.first { has($0.0) }?.1 ?? "powerplug"
    }
}

extension McpCatalogEntry {
    /// The description without the name it often starts with ("GitLab: issues, merge requests…" → "Issues, merge
    /// requests…"): the row already says whose it is.
    var shortDescription: String {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in [title, DisplayName.title(name)] where !prefix.isEmpty {
            for joiner in [": ", " — ", " - "] where text.lowercased().hasPrefix((prefix + joiner).lowercased()) {
                let rest = String(text.dropFirst(prefix.count + joiner.count))
                return rest.prefix(1).uppercased() + rest.dropFirst()
            }
        }
        return text
    }
}

/// "See All Apps   64 ›": the row under a short list that opens the whole one (Popular's, Managed Apps').
struct BrowseRowLabel: View {
    var title: String
    var count: Int

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Color.inkBotTint)
            Spacer()
            Text("\(count)").foregroundStyle(Color.inkBotLabel2)
            SettingsChevron()
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}
