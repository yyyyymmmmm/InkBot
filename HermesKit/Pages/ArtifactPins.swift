// Ordinary library pins are scoped to one account and keyed by profile and path.
// The gateway and older clients use the same "pins" document.

import CryptoKit
import Foundation

nonisolated struct ArtifactPin: Codable, Sendable, Hashable, Identifiable {
    /// `"<profile>\u{1F}<value>"` (profile "default" when unset).
    var id: String
    var kind: ArtifactRecord.Kind
    /// The path or URL, as the bot wrote it.
    var value: String
    var label: String
    var profile: String
    /// The newest chat seen naming it (Show in Chat; a relative path resolves against that chat's folder).
    var sessionId: String
    var sessionTitle: String
    /// Seconds since 1970.
    var pinnedAt: Double
    var title: String?
    var pageTitle: String?

    // Pass through existing wire fields without creating layout or automation state for new files.
    // A string also accepts legacy sizes this client has never seen.
    private var size: String?
    private var page: String?
    private var jobId: String?
    private var version: Int?
    fileprivate var chatAt: Double?

    var name: String {
        if let title, !title.isEmpty { return title }
        return automaticName
    }

    /// Its name without the owner's: the page's title, else the file name in words (a link: its label).
    var automaticName: String {
        if let pageTitle, !pageTitle.isEmpty { return pageTitle }
        return kind == .link ? label : ArtifactPinNames.pretty(label)
    }

    /// Its name is its file's in words: no name of the owner's or the page's own.
    var namedByFile: Bool { (title ?? "").isEmpty && (pageTitle ?? "").isEmpty && kind != .link }

    nonisolated static func key(profile: String?, value: String) -> String {
        let p = (profile ?? "").trimmingCharacters(in: .whitespaces)
        return (p.isEmpty ? "default" : p) + "\u{1F}" + value
    }

    init(kind: ArtifactRecord.Kind, value: String, label: String, profile: String?, sessionId: String, sessionTitle: String,
         pinnedAt: Double = Date().timeIntervalSince1970) {
        let owner = (profile ?? "").isEmpty ? "default" : profile!
        id = Self.key(profile: owner, value: value)
        self.kind = kind
        self.value = value
        self.label = label.isEmpty ? ArtifactCollector.label(value, kind: kind) : label
        self.profile = owner
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.pinnedAt = pinnedAt
    }

    init(_ record: ArtifactRecord) {
        self.init(kind: record.kind, value: record.value, label: record.label, profile: record.profile,
                  sessionId: record.sessionId, sessionTitle: record.sessionTitle)
    }

    /// The pin as an Artifacts record, so it opens, previews and shares as any artifact does. Its id is the pin's own
    /// ("pin:" first), apart from the chat-by-chat records in the list.
    var record: ArtifactRecord {
        ArtifactRecord(id: "pin:" + id, kind: kind, value: value, href: ArtifactCollector.href(value), label: label,
                       sessionId: sessionId, profile: profile, sessionTitle: sessionTitle, timestamp: pinnedAt * 1000)
    }

    /// An HTML page (pictured, and opened live).
    var isPage: Bool { kind == .file && ["html", "htm"].contains(ArtifactFiles.fileExtension(value)) }

    /// A path on the bot's computer the app can read straight (absolute, `~/`, or `file://`).
    var gatewayPath: String? {
        guard kind != .link, !value.hasPrefix("http://"), !value.hasPrefix("https://"), !value.hasPrefix("data:") else { return nil }
        if value.hasPrefix("file://") { return URL(string: value)?.path(percentEncoded: false) }
        return value
    }
}

/// Human-readable fallback names for pinned files. Links keep their original labels.
nonisolated enum ArtifactPinNames {
    /// Small words that stay lower case inside a name ("Calls of the Week").
    private static let small: Set<String> = ["a", "an", "and", "as", "at", "by", "for", "in", "of", "on", "or", "the", "to", "vs", "with"]

    /// A file name as words: no extension, dashes, underscores and dots as spaces, camelCase split, each word capitalised
    /// (a word with capitals or digits of its own, "Otto" or "Q3", kept as it is).
    static func pretty(_ fileName: String) -> String {
        var base = fileName
        if let slash = base.lastIndex(where: { $0 == "/" || $0 == "\\" }) { base = String(base[base.index(after: slash)...]) }
        let ext = (base as NSString).pathExtension
        if !ext.isEmpty, ext.count <= 5 { base = (base as NSString).deletingPathExtension }
        var spaced = ""
        var previous: Character?
        for ch in base {
            if ch == "-" || ch == "_" || ch == "." || ch == "+" {
                spaced.append(" ")
            } else {
                // "revenueWeek" → "revenue Week"
                if let previous, previous.isLowercase, ch.isUppercase { spaced.append(" ") }
                spaced.append(ch)
            }
            previous = ch
        }
        let words = spaced.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return fileName }
        return words.enumerated().map { index, word in
            if word.contains(where: { $0.isUppercase || $0.isNumber }) { return word }
            if index > 0, small.contains(word) { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    /// Keep the extension when two names would otherwise be identical.
    static func pretty(_ fileName: String, keepsExtension: Bool) -> String {
        let words = pretty(fileName)
        let file = fileName.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? fileName
        let ext = (file as NSString).pathExtension
        guard keepsExtension, !ext.isEmpty, ext.count <= 5, words != fileName else { return words }
        return words + "." + ext.lowercased()
    }

    /// Only disambiguate automatically generated names.
    static func clashing(_ names: [(id: String, name: String, byFile: Bool)]) -> Set<String> {
        var count: [String: Int] = [:]
        for entry in names { count[entry.name.lowercased(), default: 0] += 1 }
        return Set(names.filter { $0.byFile && count[$0.name.lowercased(), default: 0] > 1 }.map(\.id))
    }
}

@MainActor
final class ArtifactPins {
    /// Posted on the main actor after any change; `object` is the store.
    static let didChange = Notification.Name("hq.artifactPins.didChange")
    /// Preserve the existing per-account limit.
    static let limit = 120

    private static var stores: [String: ArtifactPins] = [:]

    /// The pins of the account with this id (one store per account, made on first use).
    static func of(accountId: String) -> ArtifactPins {
        if let store = stores[accountId] { return store }
        let store = ArtifactPins(fileURL: fileURL(accountId: accountId))
        stores[accountId] = store
        return store
    }

    #if DEBUG
    /// Reset fixture pins only when requested by the test harness.
    static func debugReset() {
        try? FileManager.default.removeItem(at: PagesCache.root.appending(path: "pins", directoryHint: .isDirectory))
        stores = [:]
    }
    #endif

    nonisolated static func fileURL(accountId: String, root: URL = PagesCache.root) -> URL {
        let hash = SHA256.hash(data: Data(accountId.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16)
        return root.appending(path: "pins", directoryHint: .isDirectory).appending(path: "\(hash).json")
    }

    let fileURL: URL?
    /// Newly pinned files come first. Existing lists keep their saved order.
    private(set) var pins: [ArtifactPin] { didSet { clashCache = nil } }

    /// Mac polish #45: a pin's name as every list shows it: `ArtifactPin.name`, except that pins named by their files
    /// that read the same ("index.md" and "index.html", both "Index") keep their extensions.
    func name(_ pin: ArtifactPin) -> String {
        clashes.contains(pin.id) ? ArtifactPinNames.pretty(pin.label, keepsExtension: true) : pin.name
    }

    /// The pin to draw: a copy named as `name(_:)` says (the kept pin is unchanged).
    func shown(_ pin: ArtifactPin) -> ArtifactPin {
        guard clashes.contains(pin.id) else { return pin }
        var copy = pin
        copy.title = name(pin)
        return copy
    }

    private var clashCache: Set<String>?
    private var clashes: Set<String> {
        if let clashCache { return clashCache }
        let found = ArtifactPinNames.clashing(pins.map { ($0.id, $0.name, $0.namedByFile) })
        clashCache = found
        return found
    }

    // Legacy devices share the same document. Keep their metadata private and unchanged
    // when a normal file is pinned or unpinned. Only a gateway merge updates the sidecar.
    nonisolated private struct LegacyPage: Codable, Identifiable, Sendable, Equatable {
        let id: String
        let name: String
        let symbol: String?
    }

    nonisolated private struct LegacyArchive: Codable, Sendable {
        var pages: [LegacyPage] = []
        var current = "main"
    }

    private let archiveURL: URL?
    private var archive: LegacyArchive

    init(fileURL: URL?) {
        self.fileURL = fileURL
        pins = fileURL.flatMap { PagesCache.read([ArtifactPin].self, $0) } ?? []
        archiveURL = fileURL?.deletingPathExtension().appendingPathExtension("pages.json")
        archive = archiveURL.flatMap { PagesCache.read(LegacyArchive.self, $0) } ?? LegacyArchive()
    }

    func isPinned(profile: String?, value: String) -> Bool {
        let key = ArtifactPin.key(profile: profile, value: value)
        return pins.contains { $0.id == key }
    }

    func isPinned(_ record: ArtifactRecord) -> Bool { isPinned(profile: record.profile, value: record.value) }

    /// Refuse new pins at the limit instead of silently discarding the oldest.
    var isFull: Bool { pins.count >= Self.limit }

    /// Pins it first; false when it's refused (full). Already pinned counts as pinned.
    @discardableResult
    func pin(_ pin: ArtifactPin) -> Bool {
        guard !pins.contains(where: { $0.id == pin.id }) else { return true }
        guard !isFull else { return false }
        pins.insert(pin, at: 0)
        changed()
        return true
    }

    /// Restore an unpinned record in its original position.
    func restore(_ pin: ArtifactPin, at index: Int) {
        guard !pins.contains(where: { $0.id == pin.id }), !isFull else { return }
        pins.insert(pin, at: min(max(0, index), pins.count))
        changed()
    }

    func unpin(id: String) {
        let before = pins.count
        pins.removeAll { $0.id == id }
        if pins.count != before { changed() }
    }

    func unpin(profile: String?, value: String) { unpin(id: ArtifactPin.key(profile: profile, value: value)) }

    /// Pins `record` if it isn't, else unpins it; true when it is pinned now.
    @discardableResult
    func toggle(_ record: ArtifactRecord) -> Bool {
        if isPinned(record) { unpin(profile: record.profile, value: record.value); return false }
        return pin(ArtifactPin(record))
    }

    /// An empty name restores the automatic file name.
    func rename(id: String, to name: String) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        let words = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let title: String? = words.isEmpty ? nil : words
        guard pins[index].title != title else { return }
        pins[index].title = title
        changed()
    }

    /// A newer chat named a pinned file: the pin follows it (Show in Chat goes to where the file was last made).
    func follow(_ records: [ArtifactRecord]) {
        var newest: [String: ArtifactRecord] = [:]
        for record in records {
            let key = ArtifactPin.key(profile: record.profile, value: record.value)
            if let kept = newest[key], kept.timestamp >= record.timestamp { continue }
            newest[key] = record
        }
        var moved = false
        for index in pins.indices {
            guard let record = newest[pins[index].id], record.sessionId != pins[index].sessionId
                    || record.sessionTitle != pins[index].sessionTitle else { continue }
            // Old imports may refer to a newer session outside the library's current time range.
            if let chatAt = pins[index].chatAt, record.sessionId != pins[index].sessionId, record.timestamp / 1000 <= chatAt { continue }
            pins[index].sessionId = record.sessionId
            pins[index].sessionTitle = record.sessionTitle
            moved = true
        }
        if moved { changed() }
    }

    /// [sync] Told after every change (the gateway copy follows).
    var syncChanged: (() -> Void)?

    private func changed() {
        if let fileURL { PagesCache.write(pins, to: fileURL) }
        NotificationCenter.default.post(name: Self.didChange, object: self)
        syncChanged?()
    }
}

extension ArtifactPins: GatewaySynced {
    var syncName: String { "pins" }

    nonisolated private struct SyncedPins: Codable {
        var pins: [ArtifactPin]
        var pages: [LegacyPage]?
    }

    func syncValue() -> JSONValue {
        (try? JSONEncoder().encode(SyncedPins(pins: pins, pages: archive.pages))).flatMap { try? JSONValue.parse($0) } ?? .null
    }

    func adoptSynced(_ value: JSONValue, merge: GatewaySyncMerge, base: JSONValue?) {
        guard let remote = Self.decodeSynced(value) else { return }
        let previous = archive.pages
        switch merge {
        case .replace:
            pins = remote.pins
            if let pages = remote.pages { archive.pages = pages }
        case .firstContact:
            // Both devices had pins before they met: the gateway's first, then this device's that it lacked.
            let ids = Set(remote.pins.map(\.id))
            pins = Array((remote.pins + pins.filter { !ids.contains($0.id) }).prefix(Self.limit))
            if let pages = remote.pages {
                let ids = Set(pages.map(\.id))
                archive.pages = pages + previous.filter { !ids.contains($0.id) }
            }
        case .rebase:
            let was = base.flatMap(Self.decodeSynced)
            pins = Self.merged(remote.pins, local: pins, base: was?.pins ?? []) { remote, mine, original in
                if mine.pinnedAt != original.pinnedAt { return mine }
                // A rename or a newer chat must not overwrite unrelated fields from an older client.
                var result = remote
                if mine.title != original.title { result.title = mine.title }
                if mine.sessionId != original.sessionId || mine.sessionTitle != original.sessionTitle {
                    result.sessionId = mine.sessionId
                    result.sessionTitle = mine.sessionTitle
                }
                return result
            }
            if let pages = remote.pages {
                archive.pages = Self.merged(pages, local: previous, base: was?.pages ?? [])
            }
            if pins.count > Self.limit { pins.removeLast(pins.count - Self.limit) }
        }
        if let archiveURL, archive.pages != previous { PagesCache.write(archive, to: archiveURL) }
        changed()
    }

    private static func decodeSynced(_ value: JSONValue) -> SyncedPins? {
        guard let data = try? value.encoded() else { return nil }
        return try? JSONDecoder().decode(SyncedPins.self, from: data)
    }

    /// A three-way merge of two lists of items by id: `remote`'s order, less what `local` dropped since `base`, with
    /// what `local` added first and `local`'s version of an item it changed.
    nonisolated static func merged<T: Identifiable & Equatable>(
        _ remote: [T], local: [T], base: [T], resolve: (T, T, T) -> T = { _, mine, _ in mine }
    ) -> [T] where T.ID == String {
        let baseById = Dictionary(base.map { ($0.id, $0) }) { a, _ in a }
        let localById = Dictionary(local.map { ($0.id, $0) }) { a, _ in a }
        let remoteIds = Set(remote.map(\.id))
        let dropped = Set(base.map(\.id)).subtracting(localById.keys)
        let added = local.filter { baseById[$0.id] == nil && !remoteIds.contains($0.id) }
        var out = added
        for item in remote where !dropped.contains(item.id) {
            if let mine = localById[item.id], let was = baseById[item.id], mine != was {
                out.append(resolve(item, mine, was))
            } else {
                out.append(item)
            }
        }
        return out
    }
}
