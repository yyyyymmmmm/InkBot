import Foundation

/// One published version for the suite. Component change thresholds avoid
/// interrupting people just because another feature received a new build.
nonisolated enum InkBotReleaseFeed {
    static let refreshInterval: TimeInterval = 15 * 60
    struct Snapshot: Sendable, Equatable, Codable {
        let versions: [String: String]
        let commit: String
        let tag: String
        var changedIn: [String: String] = [:]
        var archiveSHA256: String? = nil
        var routesVersion: String?
        var routesSHA256: String?
        var routesRelease: RoutesRelease? {
            guard let bundle = suiteVersion, tag == "inkbot-plugins-v" + bundle,
                  bundle.compare("0.1.17", options: .numeric) != .orderedAscending,
                  InkBotReleaseFeed.hash(commit, length: 40),
                  let routesVersion, InkBotReleaseFeed.stable(routesVersion),
                  routesVersion.compare("0.2.0", options: .numeric) != .orderedAscending,
                  let routesSHA256, InkBotReleaseFeed.hash(routesSHA256, length: 64) else { return nil }
            return RoutesRelease(version: routesVersion, commit: commit, tag: tag, sha256: routesSHA256)
        }
        var suiteVersion: String? { InkBotReleaseFeed.bundleVersion(tag) }
        var notificationVersions: [String: String] {
            versions.merging(changedIn) { _, changed in changed }
        }
    }

    static let repository = "yyyyymmmmm/hermes-plugins"
    private static let api = "https://api.github.com/repos/" + repository
    private static let releases = "https://github.com/" + repository + "/releases"
    static let releaseURL = URL(string: releases + "/latest")!
    static let manifestURL = releaseURL.appending(path: "download/InkBot-Release.json")

    static func releaseURL(for tag: String) -> URL? {
        guard bundleVersion(tag) != nil else { return nil }
        return URL(string: releases + "/tag/" + tag)
    }

    private static func stable(_ text: String) -> Bool {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        return fields.count == 3 && fields.allSatisfy { field in
            guard let number = UInt32(field) else { return false }
            return String(number) == field
        }
    }

    static func bundleVersion(_ tag: String) -> String? {
        // Old releases used the bridge prefix even when other plugins changed.
        for prefix in ["inkbot-plugins-v", "inkbot-bridge-v"] where tag.hasPrefix(prefix) {
            let version = String(tag.dropFirst(prefix.count))
            return stable(version) ? version : nil
        }
        return nil
    }

    private static func hash(_ text: String, length: Int) -> Bool {
        text.utf8.count == length && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name, state: String
            let size: Int
        }
        let tag_name: String
        let draft, prerelease: Bool
        let assets: [Asset]
    }

    private struct Ref: Decodable {
        struct Object: Decodable { let type, sha: String }
        let object: Object
    }

    private struct Catalog: Decodable {
        struct Row: Decodable {
            let version, sha256: String
            let changedIn: String?
        }
        let suiteVersion: String?
        let schema: Int
        let plugins: [String: Row]

        // A missing or malformed optional entry disables only that entry. Never
        // merge it into the suite's four rows, version checks or notifications.
        private struct OptionalPlugins: Decodable {
            let routes: Row?
            private enum Key: String, CodingKey { case routes = "inkbot-routes" }
            init(from decoder: Decoder) throws {
                routes = try? decoder.container(keyedBy: Key.self).decode(Row.self, forKey: .routes)
            }
        }
        private let optionalPlugins: OptionalPlugins?

        func snapshot(tag: String, commit: String, archiveSHA256: String? = nil) throws -> Snapshot {
            guard schema == 1, let bundle = InkBotReleaseFeed.bundleVersion(tag), suiteVersion.map({ $0 == bundle }) ?? true,
                  suiteVersion != nil || tag.hasPrefix("inkbot-bridge-v")
            else { throw URLError(.cannotParseResponse) }
            var changed: [String: String] = [:]
            var versions: [String: String] = [:]
            for id in InkBotPluginNames.ids {
                guard let row = plugins[id], InkBotReleaseFeed.stable(row.version), InkBotReleaseFeed.hash(row.sha256, length: 64)
                else { throw URLError(.cannotParseResponse) }
                if suiteVersion != nil {
                    guard row.version == bundle, let floor = row.changedIn, InkBotReleaseFeed.stable(floor),
                          floor.compare(bundle, options: .numeric) != .orderedDescending
                    else { throw URLError(.cannotParseResponse) }
                    changed[id] = floor
                }
                versions[id] = row.version
            }
            return Snapshot(versions: versions, commit: commit, tag: tag, changedIn: changed, archiveSHA256: archiveSHA256,
                            routesVersion: optionalPlugins?.routes?.version, routesSHA256: optionalPlugins?.routes?.sha256)
        }
    }

    private struct Manifest: Decodable {
        let tag, commit, archive, sha256: String
    }

    static func published(_ data: Data, redirectedTag: String? = nil) throws -> Snapshot {
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: data)
        let catalog = try decoder.decode(Catalog.self, from: data)
        guard let version = catalog.suiteVersion, manifest.tag == "inkbot-plugins-v" + version,
              redirectedTag == nil || redirectedTag == manifest.tag,
              manifest.archive == "InkBot-Hermes-Plugins-\(version).zip",
              hash(manifest.commit, length: 40), hash(manifest.sha256, length: 64)
        else { throw URLError(.cannotParseResponse) }
        return try catalog.snapshot(tag: manifest.tag, commit: manifest.commit, archiveSHA256: manifest.sha256)
    }

    // Resolve only GitHub's own release redirects. Neither the API fallback nor a
    // repository move may silently route an install check to another project.
    nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// No account, credentials, profile names or cookies go to this public endpoint.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    struct Throttled: Error {
        let until: Date
        let apiOnly: Bool
    }

    static func retryDate(_ http: HTTPURLResponse, now: Date) -> Date? {
        let retry = http.value(forHTTPHeaderField: "Retry-After")
        guard http.statusCode == 403 || http.statusCode == 429 || (http.statusCode == 503 && retry != nil)
        else { return nil }
        var delay: TimeInterval = 60
        if let retry, let seconds = TimeInterval(retry), seconds.isFinite {
            delay = max(delay, seconds)
        } else if let retry {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: retry) { delay = max(delay, date.timeIntervalSince(now)) }
        }
        if let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let seconds = TimeInterval(reset), seconds.isFinite {
            delay = max(delay, seconds - now.timeIntervalSince1970 + 1)
        }
        return now.addingTimeInterval(min(delay, 86_400))
    }

    private static func response(_ url: URL, head: Bool = false) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if head { request.httpMethod = "HEAD" }
        let isAPI = url.host == "api.github.com"
        if isAPI { request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw URLError(.badServerResponse) }
        if let retry = retryDate(http, now: Date()) { throw Throttled(until: retry, apiOnly: isAPI) }
        guard data.count < 256_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return (data, http)
    }

    private static func read(_ url: URL) async throws -> Data {
        let (data, http) = try await response(url)
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    static func allowedRedirect(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil, url.fragment == nil else { return false }
        switch url.host {
        case "github.com":
            let tag = url.deletingLastPathComponent().lastPathComponent
            return bundleVersion(tag) != nil && url.absoluteString == releases + "/download/" + tag + "/InkBot-Release.json"
        case "release-assets.githubusercontent.com", "objects.githubusercontent.com":
            return true
        default: return false
        }
    }

    /// A release asset replaces the multi-request REST flow. Only a missing
    /// asset on an older release permits that fallback, never a malformed feed.
    static func latest(fetch: @Sendable (URL) async throws -> (Data, HTTPURLResponse),
                       legacy: @Sendable () async throws -> Snapshot) async throws -> Snapshot {
        var url = manifestURL
        var tag: String?
        for _ in 0..<4 {
            let (data, http) = try await fetch(url)
            switch http.statusCode {
            case 200: return try published(data, redirectedTag: tag)
            case 404 where url.host == "github.com": return try await legacy()
            case 301, 302, 303, 307, 308:
                guard let location = http.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: url)?.absoluteURL,
                      allowedRedirect(next) else { throw URLError(.redirectToNonExistentLocation) }
                if next.host == "github.com" {
                    guard tag == nil else { throw URLError(.httpTooManyRedirects) }
                    tag = next.deletingLastPathComponent().lastPathComponent
                }
                url = next
            default: throw URLError(.badServerResponse)
            }
        }
        throw URLError(.httpTooManyRedirects)
    }

    static func resolve(fetch: @Sendable (URL) async throws -> Data) async throws -> Snapshot {
        func get<T: Decodable>(_ type: T.Type, _ path: String) async throws -> T {
            let data = try await fetch(URL(string: api + path)!)
            return try JSONDecoder().decode(type, from: data)
        }
        let release = try await get(Release.self, "/releases/latest")
        guard !release.draft, !release.prerelease, let bundle = bundleVersion(release.tag_name)
        else { throw URLError(.cannotParseResponse) }
        let zip = "InkBot-Hermes-Plugins-\(bundle).zip"
        let assets = Set(release.assets.filter { $0.state == "uploaded" && $0.size > 0 }.map(\.name))
        guard assets.contains(zip), assets.contains(zip + ".sha256") else { throw URLError(.resourceUnavailable) }
        var ref = try await get(Ref.self, "/git/ref/tags/" + release.tag_name)
        if ref.object.type == "tag", hash(ref.object.sha, length: 40) {
            ref = try await get(Ref.self, "/git/tags/" + ref.object.sha)
        }
        let sha = ref.object.sha
        guard ref.object.type == "commit", hash(sha, length: 40) else { throw URLError(.cannotParseResponse) }
        let catalog = try await get(Catalog.self, "/contents/InkBot/catalog.json?ref=" + sha)
        return try catalog.snapshot(tag: release.tag_name, commit: sha)
    }

    /// During an API quota outage on a pre-manifest release, the public release
    /// page and its tag's catalog can still provide a display-only version.
    private static func preview() async throws -> Snapshot {
        let (_, http) = try await response(releaseURL, head: true)
        guard (300...399).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let next = URL(string: location, relativeTo: releaseURL)?.absoluteURL,
              next == releaseURL(for: next.lastPathComponent) else { throw URLError(.badServerResponse) }
        let tag = next.lastPathComponent
        let catalogURL = URL(string: "https://raw.githubusercontent.com/" + repository + "/" + tag + "/InkBot/catalog.json")!
        let catalog = try JSONDecoder().decode(Catalog.self, from: await read(catalogURL))
        return try catalog.snapshot(tag: tag, commit: "")
    }

    struct RoutesRelease: Sendable, Equatable {
        let version, commit, tag, sha256: String
    }

    private struct Record: Codable {
        var good: Snapshot?
        var checkedAt: Date?
        var retryAt: Date?
        var limitedUntil: Date?
    }

    /// Only public release metadata persists. Manual checks bypass the ordinary
    /// TTL, never a rate-limit deadline. Installation always forces a live check.
    actor Cache {
        private var inFlight: Task<Snapshot?, Never>?
        private let storageKey: String?
        private var record: Record

        init(storageKey: String? = nil) {
            self.storageKey = storageKey
            if let storageKey, let data = UserDefaults.standard.data(forKey: storageKey),
               let saved = try? JSONDecoder().decode(Record.self, from: data) {
                record = saved
            } else { record = Record() }
        }

        func lastKnown() -> Snapshot? { record.good }
        func verified(now: Date) -> Snapshot? {
            guard let time = record.checkedAt, (0.0..<InkBotReleaseFeed.refreshInterval).contains(now.timeIntervalSince(time)) else { return nil }
            return record.good
        }

        func current(force: Bool, now: Date = Date(), fallback: (@Sendable () async throws -> Snapshot)? = nil,
                     load: @escaping @Sendable () async throws -> Snapshot?) async -> Snapshot? {
            if let inFlight { return await inFlight.value }
            if let until = record.limitedUntil, until > now { return nil }
            if !force {
                if let retry = record.retryAt, retry > now { return nil }
                if let time = record.checkedAt, (0.0..<InkBotReleaseFeed.refreshInterval).contains(now.timeIntervalSince(time)) { return record.good }
            }
            let task = Task(priority: .utility) { await self.refresh(now: now, load: load, fallback: fallback) }
            inFlight = task
            return await task.value
        }

        private func refresh(now: Date, load: @Sendable () async throws -> Snapshot?,
                             fallback: (@Sendable () async throws -> Snapshot)?) async -> Snapshot? {
            defer {
                if let storageKey, let data = try? JSONEncoder().encode(record) {
                    UserDefaults.standard.set(data, forKey: storageKey)
                }
                inFlight = nil
            }
            record.limitedUntil = nil
            do {
                if let fresh = try await load() {
                    record = Record(good: fresh, checkedAt: now)
                    return fresh
                }
            } catch let limit as Throttled {
                record.limitedUntil = limit.until
                if limit.apiOnly, record.good == nil, let fallback {
                    record.good = try? await fallback()
                }
            } catch { /* Keep the last good version for display only. */ }
            record.checkedAt = nil
            record.retryAt = record.limitedUntil ?? now.addingTimeInterval(900)
            return nil
        }
    }

    private static let cache = Cache(storageKey: "inkbot.public-release.v1")

    static func lastKnown() async -> Snapshot? { await cache.lastKnown() }
    static func recent() async -> Snapshot? { await cache.verified(now: Date()) }

    static func current(force: Bool = false) async -> Snapshot? {
        await cache.current(force: force, fallback: preview) {
            try await latest(fetch: { try await response($0) }, legacy: { try await resolve(fetch: read) })
        }
    }
}
