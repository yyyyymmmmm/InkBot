// [addon-whats-new] The update sheet says which add-on, from which version to which, and what the new one does.
// Release commits in yyyyymmmmm/hermes-plugins name the plugin and version ("inkbot-bridge 0.1.0: …", or joint
// releases separated by "&"). This reads those subjects into one line per version newer than the one Hermes has,
// merges them with curated built-in release notes so offline/rate-limited or non-standard commits never leave an
// InkBot plugin update unexplained, and formats clear fallback copy when no per-version lines apply. Pure (the
// fetch is in AddOnUpdate), so it is unit-tested.

import Foundation

nonisolated enum AddOnChanges {
    struct Change: Equatable, Sendable {
        var version: String
        /// What the version does, in its commit's words, first letter capitalised, up to the first ";".
        var line: String
    }

    /// Any first-party InkBot plugin published in `yyyyymmmmm/hermes-plugins` (the `inkbot-*` line).
    static func isInkBotPlugin(_ plugin: String) -> Bool {
        plugin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("inkbot-")
    }

    /// Friendly display name shown in update sheets and reminders.
    static func displayTitle(for plugin: String) -> String {
        switch plugin {
        case PushPolicy.pluginName: String(localized: "InkBot Add-on")
        case "inkbot-browser": String(localized: "Browser Add-on")
        case ProactivePlugin.pluginName: String(localized: "Proactivity (Beta)")
        default: DisplayName.title(plugin)
        }
    }

    /// Commit subject prefixes used in `yyyyymmmmm/hermes-plugins` for each plugin.
    static func commitAliases(for plugin: String) -> [String] { [plugin] }

    /// Minimum known target version for built-in InkBot plugins when live GitHub notes are unavailable.
    static func defaultTargetVersion(for plugin: String) -> String? {
        switch plugin {
        case PushPolicy.pluginName: PushPolicy.wantedVersion
        case "inkbot-browser": BrowserAddOn.wantedVersion
        case ProactivePlugin.pluginName: builtInNotes[plugin]?.first?.version
        default: nil
        }
    }

    private static let validPluginPattern = #"^[A-Za-z0-9._-]+$"#
    private static let validRepoPattern = #"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"#

    /// GitHub's commit list for one add-on's folder, newest first (no sign-in: 60 reads an hour per address is plenty
    /// for a sheet opened by hand).
    static func url(plugin: String, repo: String = "yyyyymmmmm/hermes-plugins") -> URL? {
        guard plugin.range(of: validPluginPattern, options: .regularExpression) != nil,
              plugin != ".", plugin != "..",
              repo.range(of: validRepoPattern, options: .regularExpression) != nil else {
            return nil
        }
        let repoParts = repo.split(separator: "/", maxSplits: 1)
        guard repoParts.count == 2,
              repoParts[0] != ".", repoParts[0] != "..",
              repoParts[1] != ".", repoParts[1] != ".." else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(repoParts[0])/\(repoParts[1])/commits"
        components.queryItems = [
            URLQueryItem(name: "path", value: "InkBot/\(plugin)"),
            URLQueryItem(name: "per_page", value: "60"),
        ]
        return components.url
    }

    // MARK: - Version parsing & semver comparison (including pre-releases like 0.1.0)

    private struct ParsedVersion: Equatable {
        var core: [Int]
        var preRelease: [String]
    }

    private static func parseVersion(_ raw: String) -> ParsedVersion? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        guard !text.isEmpty else { return nil }
        if let plus = text.firstIndex(of: "+") { text = String(text[..<plus]) }
        let coreText: String
        let preRelease: [String]
        if let dash = text.firstIndex(of: "-") {
            coreText = String(text[..<dash])
            let pre = String(text[text.index(after: dash)...])
            guard !pre.isEmpty else { return nil }
            preRelease = pre.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if preRelease.contains(where: \.isEmpty) { return nil }
        } else {
            coreText = text
            preRelease = []
        }
        let pieces = coreText.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !pieces.isEmpty, !pieces.contains(nil) else { return nil }
        return ParsedVersion(core: pieces.compactMap { $0 }, preRelease: preRelease)
    }

    /// True for standard (`0.1.0`) and pre-release (`0.1.0-beta.1`) version strings.
    static func isValidVersion(_ raw: String) -> Bool { parseVersion(raw) != nil }

    /// True when `raw` looks like a Git commit SHA (7–40 hex characters, no dot) rather than a version number.
    static func isCommitSHA(_ raw: String?) -> Bool {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.count >= 7, text.count <= 40, !text.contains(".") else { return false }
        return text.allSatisfy(\.isHexDigit)
    }

    /// Semver comparison supporting pre-release tags (`0.4.0` > `0.1.0` > `0.1.0` > `0.1.0`).
    /// Returns `< 0` if `lhs < rhs`, `0` if equal, `> 0` if `lhs > rhs`, or `nil` if either isn't a valid version.
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int? {
        guard let a = parseVersion(lhs), let b = parseVersion(rhs) else { return nil }
        let count = max(a.core.count, b.core.count)
        for index in 0..<count {
            let av = index < a.core.count ? a.core[index] : 0
            let bv = index < b.core.count ? b.core[index] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        if a.preRelease.isEmpty && b.preRelease.isEmpty { return 0 }
        if a.preRelease.isEmpty { return 1 }   // stable > pre-release of same core
        if b.preRelease.isEmpty { return -1 }
        let preCount = max(a.preRelease.count, b.preRelease.count)
        for index in 0..<preCount {
            if index >= a.preRelease.count { return -1 }
            if index >= b.preRelease.count { return 1 }
            let ap = a.preRelease[index], bp = b.preRelease[index]
            if ap == bp { continue }
            if let ai = Int(ap), let bi = Int(bp) { return ai < bi ? -1 : 1 }
            if Int(ap) != nil { return -1 }   // numeric identifier has lower precedence than non-numeric
            if Int(bp) != nil { return 1 }
            return ap.localizedStandardCompare(bp) == .orderedAscending ? -1 : 1
        }
        return 0
    }

    /// Semver `version >= minimum` (supports pre-release tags like `0.1.0`).
    static func versionAtLeast(_ version: String, _ minimum: String) -> Bool {
        (compareVersions(version, minimum) ?? -1) >= 0
    }

    // MARK: - Parsing release commits

    /// The versions newer than `after` (the newest `limit`: three keep the sheet's steps in view), newest first, one line each.
    /// A version with several commits takes its first (oldest) one, which names the release; follow-ups fix tests or
    /// words. `data`: GitHub's JSON array of commits.
    static func parse(_ data: Data, plugin: String, after: String?, limit: Int = 3) -> [Change] {
        guard let commits = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let subjects = commits.compactMap { ($0["commit"] as? [String: Any])?["message"] as? String }
            .map { $0.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "" }
        return changes(subjects: subjects, plugin: plugin, after: after, limit: limit)
    }

    /// The same over commit subjects, newest first.
    static func changes(subjects: [String], plugin: String, after: String?, limit: Int = 3) -> [Change] {
        var order: [String] = []
        var lines: [String: String] = [:]
        for subject in subjects {
            guard let colon = subject.firstIndex(of: ":") else { continue }
            let header = String(subject[..<colon])
            guard let version = extractVersion(from: header, plugin: plugin) else { continue }
            if let after, versionAtLeast(after, version) { continue }   // Hermes has it already
            let words = tidy(String(subject[subject.index(after: colon)...]))
            guard !words.isEmpty else { continue }
            if lines[version] == nil { order.append(version) }
            lines[version] = words   // older commits come later: the release's own words win
        }
        let newestFirst = order.sorted(by: Self.isNewer)
        return newestFirst.prefix(limit).map { Change(version: $0, line: lines[$0] ?? "") }
    }

    /// Strict weak ordering, newest version first: compares semver components including pre-release tags
    /// (missing trailing numeric parts count as 0) and breaks equivalent ties (e.g. "1.0" vs "1.0.0")
    /// deterministically by raw string order.
    static func isNewer(_ lhs: String, than rhs: String) -> Bool {
        if let cmp = compareVersions(lhs, rhs), cmp != 0 { return cmp > 0 }
        return lhs > rhs
    }

    /// Extracts `<version>` for `plugin` from a commit header before `:`.
    /// Supports single headers (`inkbot-bridge 0.1.0`) and compound headers
    /// (`inkbot-bridge 0.1.0 & inkbot-browser 0.1.0`).
    private static func extractVersion(from header: String, plugin: String) -> String? {
        let aliases = commitAliases(for: plugin)
        let parts = header.split(whereSeparator: { $0 == "&" || $0 == "+" })
        for rawPart in parts {
            let segment = rawPart.trimmingCharacters(in: .whitespaces)
            for alias in aliases {
                let prefix = alias + " "
                guard segment.count > prefix.count,
                      segment.prefix(prefix.count).caseInsensitiveCompare(prefix) == .orderedSame else { continue }
                var candidate = String(segment.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if candidate.hasPrefix("v") || candidate.hasPrefix("V") { candidate.removeFirst() }
                guard candidate.first?.isNumber == true, isValidVersion(candidate) else { continue }
                return candidate
            }
        }
        return nil
    }

    /// Merges live GitHub release lines with curated built-in notes so future releases appear automatically while
    /// offline, rate-limited, or unusually formatted commits still explain what changed.
    static func merge(live: [Change], plugin: String, after: String?, limit: Int = 25) -> [Change] {
        var byVersion: [String: String] = [:]
        // Live commits first (captures every future version published after this build).
        for change in live where isValidVersion(change.version) {
            if let after, versionAtLeast(after, change.version) { continue }
            if !change.line.isEmpty { byVersion[change.version] = change.line }
        }
        // Curated built-in notes fill any offline/rate-limited gaps and replace internal/unparsed release notes.
        for change in builtInChanges(plugin: plugin, after: after, limit: limit) {
            byVersion[change.version] = change.line
        }
        let sorted = byVersion.keys.sorted(by: Self.isNewer)
        return sorted.prefix(limit).map { Change(version: $0, line: byVersion[$0] ?? "") }
    }

    /// Curated built-in release notes newer than `after`, newest first.
    static func builtInChanges(plugin: String, after: String?, limit: Int = 25) -> [Change] {
        guard let all = builtInNotes[plugin] else { return [] }
        let filtered = all.filter { change in
            guard let after, isValidVersion(after) else { return true }
            return !versionAtLeast(after, change.version)
        }
        return Array(filtered.prefix(limit))
    }

    /// The newest version the list names (the one an update gets), or nil.
    static func newest(_ changes: [Change]) -> String? { changes.first?.version }

    /// Best human-readable target version for an update card: prefers a real version from `changes` over a raw Git SHA
    /// or older minimum target, and falls back to `fallbackTo` or the plugin's known required version.
    static func bestTargetVersion(liveNewest: String?, fallbackTo: String?, plugin: String) -> String? {
        let trimmedFallback = fallbackTo?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let knownDefault = defaultTargetVersion(for: plugin)
        let baseline: String?
        if let trimmedFallback, !isCommitSHA(trimmedFallback) {
            baseline = trimmedFallback
        } else {
            baseline = knownDefault ?? trimmedFallback
        }
        guard let live = liveNewest?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty else { return baseline }
        guard let baseline, !isCommitSHA(baseline) else { return live }
        if let cmp = compareVersions(live, baseline) { return cmp >= 0 ? live : baseline }
        return live
    }

    /// Guaranteed plain-English explanation when an update card has no per-version lines (e.g. a brand-new unlisted
    /// build, a reinstall on bots that didn't have it yet, or an offline check past known versions).
    static func fallbackSummary(plugin: String, from: String?, to: String?, setUp: Bool, botsNote: String? = nil, description: String? = nil) -> String {
        let title = displayTitle(for: plugin)
        if setUp {
            switch plugin {
            case PushPolicy.pluginName:
                return String(localized: "Installs the InkBot Add-on for lock-screen alerts, question and draft cards, shared tasks, goals, and live activity updates.")
            case "inkbot-browser":
                return String(localized: "Installs the Browser Add-on so you can watch a bot’s browser live and take over when it needs you.")
            case ProactivePlugin.pluginName:
                return String(localized: "Installs Proactivity (Beta) for open-loop tracking, quiet background checks, and daily briefs (starts off until enabled).")
            default:
                if let desc = description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                    return desc
                }
                return String(localized: "Installs \(title) on Hermes.")
            }
        }
        if let from, let to, !from.isEmpty, from == to {
            if let botsNote, !botsNote.isEmpty {
                return String(localized: "Brings the remaining bots onto version \(to) so every bot has the same features and fixes.")
            }
            return String(localized: "Reinstalls version \(to) with the latest build fixes for \(title).")
        }
        switch plugin {
        case PushPolicy.pluginName:
            return String(localized: "Upgrades the InkBot Add-on with the latest fixes and features for notifications, interactive cards, tasks, and goals.")
        case "inkbot-browser":
            return String(localized: "Upgrades the Browser Add-on with the latest live browser watching, takeover, and Hermes compatibility fixes.")
        case ProactivePlugin.pluginName:
            return String(localized: "Upgrades Proactivity (Beta) with the latest improvements to open-loop tracking, suggestions, and chat hand-offs.")
        default:
            if let desc = description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                return String(localized: "Updates \(title) to the newest available version. \(desc)")
            }
            return String(localized: "Updates \(title) with the latest fixes and improvements.")
        }
    }

    // MARK: - Cleaning commit lines

    /// A bracketed aside with a code name in it: a snake_case word, a dotted name or anything in backticks.
    private static let codeAside = try! NSRegularExpression(
        pattern: #"\s*\([^()]*(?:\b[A-Za-z0-9]+_\w+|\b[a-z]\w+\.[a-z]\w+\b|`[^`]*`)[^()]*\)"#)

    /// A bracketed internal attribution or issue tag: `(owner 2026-11-23)`, `(issue #11)`, `(inkbot#413)`.
    private static let metaAside = try! NSRegularExpression(
        pattern: #"\s*\((?:owner\b[^()]*|issue\s+#\d+[^()]*|[a-z0-9-]+#\d+[^()]*)\)"#,
        options: [.caseInsensitive])

    /// "after an update the app reads …; the add-on says …" → "After an update the app reads …".
    static func tidy(_ text: String) -> String {
        var words = text.trimmingCharacters(in: .whitespaces)
        if let semicolon = words.firstIndex(of: ";") { words = String(words[..<semicolon]).trimmingCharacters(in: .whitespaces) }
        // Cut inside brackets ("turned off entirely (tools hidden; …"): the aside goes, not left open.
        if words.filter({ $0 == "(" }).count > words.filter({ $0 == ")" }).count, let open = words.lastIndex(of: "(") {
            words = String(words[..<open]).trimmingCharacters(in: .whitespaces)
        }
        // Mac polish #145: an aside naming code ("(browser_exec only)", a tool's or a module's name) means nothing to
        // the person updating: it goes, the sentence around it stays.
        words = codeAside.stringByReplacingMatches(in: words, range: NSRange(words.startIndex..., in: words), withTemplate: "")
        words = metaAside.stringByReplacingMatches(in: words, range: NSRange(words.startIndex..., in: words), withTemplate: "")
            .trimmingCharacters(in: .whitespaces)   // an aside that opened the line left its space behind
        if words.count > 120 { words = String(words.prefix(119)).trimmingCharacters(in: .whitespaces) + "…" }
        guard let first = words.first else { return "" }
        return first.uppercased() + words.dropFirst()
    }

    /// The newest release version for `plugin` strictly newer than `installed`, merging live GitHub releases with
    /// curated built-in notes. Returns nil when `installed` is already at or ahead of every known release.
    static func newerRelease(live: [Change], plugin: String, installed: String?) -> String? {
        let merged = merge(live: live, plugin: plugin, after: installed, limit: 25)
        guard let top = newest(merged) else { return nil }
        if let installed, isValidVersion(installed), versionAtLeast(installed, top) { return nil }
        return top
    }

    // MARK: - Curated built-in release notes (newest first per InkBot plugin)

    private static let builtInNotes: [String: [Change]] = [
        PushPolicy.pluginName: [
            Change(version: "0.1.0", line: String(localized: "Phone Link for lock-screen alerts, question and draft cards, shared tasks, goals, and live activity updates")),
        ],
        "inkbot-browser": [
            Change(version: "0.1.0", line: String(localized: "Browser watching and takeover, with alerts when a bot asks for your browser")),
        ],
        ProactivePlugin.pluginName: [
            Change(version: "0.1.0", line: String(localized: "Proactive reminders with open-loop tracking, quiet background checks, and daily briefs")),
        ],
        "inkbot-screen": [
            Change(version: "0.1.0", line: String(localized: "Screen sharing from your Mac, with separate helper authorization")),
        ],
    ]
}

private extension String {
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}
