import Foundation
import Testing
@testable import InkBot

@Suite nonisolated struct InkBotReleaseFeedTests {
    private static let sha = String(repeating: "b", count: 40)
    private static func fixture(_ path: String, _ variant: String) throws -> Data {
        let tag = variant == "unified" || variant == "future" ? "inkbot-plugins-v1.2.3" : "inkbot-bridge-v1.2.3"
        let prefix = "/repos/" + InkBotReleaseFeed.repository
        let value: Any
        switch path {
        case prefix + "/releases/latest":
            let zip = "InkBot-Hermes-Plugins-1.2.3.zip"
            value = ["tag_name": tag, "target_commitish": "main",
                     "draft": false, "prerelease": variant == "preview",
                     "assets": [zip, zip + ".sha256"].map { ["name": $0, "state": "uploaded", "size": variant == "empty" ? 0 : 100] }]
        case prefix + "/git/ref/tags/" + tag:
            value = ["object": ["type": "tag", "sha": String(repeating: "a", count: 40)]]
        case prefix + "/git/tags/" + String(repeating: "a", count: 40):
            value = ["object": ["type": "commit", "sha": sha]]
        case prefix + "/contents/InkBot/catalog.json":
            var rows = Dictionary(uniqueKeysWithValues: InkBotPluginNames.ids.map {
                ($0, ["version": "0.1.2", "sha256": String(repeating: "a", count: 64)])
            })
            if variant == "missing" { rows.removeValue(forKey: "inkbot-screen") }
            if variant == "invalid" { rows["inkbot-browser"]?["version"] = "0.2-rc1" }
            if variant == "hash" { rows["inkbot-proactive"]?["sha256"] = "bad" }
            if variant == "unified" || variant == "future" {
                for name in InkBotPluginNames.ids {
                    rows[name]?["version"] = "1.2.3"
                    rows[name]?["changedIn"] = variant == "future" ? "1.2.4" : (name == "inkbot-bridge" ? "1.2.3" : "0.1.2")
                }
                value = ["schema": 1, "suiteVersion": "1.2.3", "plugins": rows]
            } else {
                value = ["schema": 1, "plugins": rows]
            }
        default: throw URLError(.unsupportedURL)
        }
        return try JSONSerialization.data(withJSONObject: value)
    }

    @Test func usesPublishedComponentsNotBundleNumber() async throws {
        let feed = try await InkBotReleaseFeed.resolve { url in
            #expect(url.host == "api.github.com")
            if url.path.hasSuffix("/catalog.json") { #expect(url.query == "ref=" + Self.sha) }
            return try Self.fixture(url.path, "")
        }
        #expect(feed.commit == Self.sha)
        #expect(feed.versions["inkbot-bridge"] == "0.1.2")
        #expect(InkBotReleaseFeed.releaseURL(for: "inkbot-bridge-v0.1.9") != nil)
        #expect(InkBotReleaseFeed.releaseURL(for: "inkbot-plugins-v1.2.3/../other") == nil)
    }

    @Test func oneReleaseSkipsUnchangedComponents() async throws {
        let feed = try await InkBotReleaseFeed.resolve { try Self.fixture($0.path, "unified") }
        #expect(Set(feed.versions.values) == ["1.2.3"])
        #expect(feed.notificationVersions["inkbot-browser"] == "0.1.2")
        #expect(feed.notificationVersions["inkbot-bridge"] == "1.2.3")
    }

    @Test(arguments: ["future", "empty", "preview", "missing", "invalid", "hash"])
    func refusesUnpublishedOrPartialManifest(_ variant: String) async {
        let feed = try? await InkBotReleaseFeed.resolve { try Self.fixture($0.path, variant) }
        #expect(feed == nil)
    }

    @Test func refreshCannotAuthorizeStaleVersion() async {
        let cache = InkBotReleaseFeed.Cache()
        let good = InkBotReleaseFeed.Snapshot(versions: [:], commit: Self.sha, tag: "inkbot-plugins-v1.2.3")
        let first = await cache.current(force: false) { good }
        let hit = await cache.current(force: false) { nil }
        let failed = await cache.current(force: true) { nil }
        #expect(first == good && hit == first && failed == nil)
    }

    @Test func interpolatedServiceRoutes() {
        for id in InkBotPluginNames.ids {
            #expect(AppPagesPath.plugin(id) == "/api/plugins/" + id)
            #expect(AppPagesPath.pluginEndpoint(id, "status") == "/api/plugins/" + id + "/status")
        }
        #expect(AppPagesPath.pluginMessageContent(route: "inkbot-bridge", encodedSession: "a%2Fb", row: 8)
                == "/api/plugins/inkbot-bridge/sessions/a%2Fb/messages/8/content")
    }

    private static func manifest(overrides: [String: String] = [:]) throws -> Data {
        let catalog = try fixture("/repos/" + InkBotReleaseFeed.repository + "/contents/InkBot/catalog.json", "unified")
        var values = try JSONSerialization.jsonObject(with: catalog) as! [String: Any]
        values["archive"] = "InkBot-Hermes-Plugins-1.2.3.zip"
        values["sha256"] = String(repeating: "c", count: 64)
        values["tag"] = "inkbot-plugins-v1.2.3"
        values["commit"] = sha
        for (key, value) in overrides { values[key] = value }
        return try JSONSerialization.data(withJSONObject: values)
    }

    private static func reply(_ url: URL, _ code: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!
    }

    @Test func fixedAssetIsEnoughForAnEntireSuite() async throws {
        let redirected = "https://github.com/" + InkBotReleaseFeed.repository + "/releases/download/inkbot-plugins-v1.2.3/InkBot-Release.json"
        let feed = try await InkBotReleaseFeed.latest(fetch: { url in
            if url == InkBotReleaseFeed.manifestURL {
                #expect(url.path.hasSuffix("/releases/latest/download/InkBot-Release.json"))
                return (Data(), Self.reply(url, 302, ["Location": redirected]))
            }
            #expect(url.absoluteString == redirected)
            return (try Self.manifest(), Self.reply(url, 200))
        }, legacy: { throw URLError(.unsupportedURL) })
        #expect(feed.suiteVersion == "1.2.3")
        #expect(feed.archiveSHA256 == String(repeating: "c", count: 64))
        #expect(feed.notificationVersions["inkbot-browser"] == "0.1.2")
        #expect(feed.versions.count == InkBotPluginNames.ids.count)
    }

    @Test func bindsReleaseToTagAndArchive() throws {
        let good = try Self.manifest()
        #expect(throws: (any Error).self) {
            try InkBotReleaseFeed.published(good, redirectedTag: "inkbot-plugins-v2.0.0")
        }
        for override in [["tag": "inkbot-plugins-v1.0.0"], ["commit": "main"], ["sha256": "bad"],
                         ["archive": "old.zip"], ["suiteVersion": "1.2.4"]] {
            let data = try Self.manifest(overrides: override)
            #expect(throws: (any Error).self) { try InkBotReleaseFeed.published(data) }
        }
        for raw in ["http://github.com", "https://example.com/releases/InkBot-Release.json",
                    "https://github.com/example/other/releases/download/inkbot-plugins-v1.2.3/InkBot-Release.json",
                    "https://objects.githubusercontent.com.example.com/asset"] {
            #expect(!InkBotReleaseFeed.allowedRedirect(URL(string: raw)!))
        }
    }

    @Test func onlyMissingAssetPermitsLegacyResolution() async throws {
        let known = try InkBotReleaseFeed.published(Self.manifest())
        for status in [404, 403, 429, 500, 200] {
            let value = try? await InkBotReleaseFeed.latest(fetch: { url in
                (Data(), Self.reply(url, status))
            }, legacy: { known })
            #expect(value == (status == 404 ? known : nil))
        }
    }

    @Test func releaseRefreshesAfterFifteenMinutesAndOnDemand() async throws {
        let cache = InkBotReleaseFeed.Cache()
        let good = try InkBotReleaseFeed.published(Self.manifest())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        _ = await cache.current(force: false, now: now) { good }
        let retained = await cache.current(force: false, now: now.addingTimeInterval(899)) { nil }
        let expired = await cache.current(force: false, now: now.addingTimeInterval(900)) { nil }
        let manual = await cache.current(force: true, now: now.addingTimeInterval(901)) { good }
        #expect(retained == good && expired == nil && manual == good)
    }

    @Test func preservesLastGoodAcrossLaunchAndBlocksStaleInstalls() async throws {
        let key = "tests.release." + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let good = try InkBotReleaseFeed.published(Self.manifest())
        let now = Date(timeIntervalSince1970: 1000)
        let cache = InkBotReleaseFeed.Cache(storageKey: key)
        let first = await cache.current(force: false, now: now) { good }
        let warm = InkBotReleaseFeed.Cache(storageKey: key)
        let reused = await warm.current(force: false, now: now.addingTimeInterval(600)) { nil }
        let failed = await warm.current(force: true, now: now.addingTimeInterval(601)) { nil }
        let reopened = InkBotReleaseFeed.Cache(storageKey: key)
        let allowed = await reopened.current(force: false, now: now.addingTimeInterval(602)) { good }
        let visible = await reopened.lastKnown()
        #expect(first == good && reused == first)
        #expect(failed == nil && allowed == nil && visible == good)
    }

    @Test func doesNotOverrideRateLimitOrPromotePreviewToLatest() async throws {
        let now = Date(timeIntervalSince1970: 1000)
        let response = Self.reply(InkBotReleaseFeed.manifestURL, 403, ["X-RateLimit-Reset": "1600", "Retry-After": "90"])
        let until = try #require(InkBotReleaseFeed.retryDate(response, now: now))
        #expect(until > now.addingTimeInterval(600))
        let cache = InkBotReleaseFeed.Cache()
        let preview = InkBotReleaseFeed.Snapshot(versions: [:], commit: "", tag: "inkbot-plugins-v1.2.3")
        let good = try InkBotReleaseFeed.published(Self.manifest())
        let blocked = await cache.current(force: false, now: now, fallback: { preview }) {
            throw InkBotReleaseFeed.Throttled(until: until, apiOnly: true)
        }
        let last = await cache.lastKnown()
        let retry = await cache.current(force: true, now: now.addingTimeInterval(599)) { good }
        let recovered = await cache.current(force: false, now: until) { good }
        #expect(blocked == nil && last == preview && retry == nil && recovered == good)
    }
}
