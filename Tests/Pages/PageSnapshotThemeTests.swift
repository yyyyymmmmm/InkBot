import Foundation
import Testing
import UIKit
import WebKit
@testable import HermesHQNative

@MainActor
struct PageSnapshotThemeTests {
    @Test func contentHashMatchesIdenticalBytesAndChangesOnDiff() {
        let a = PageSnapshots.contentHash(Data("<html>hello</html>".utf8))
        let b = PageSnapshots.contentHash(Data("<html>hello</html>".utf8))
        let c = PageSnapshots.contentHash(Data("<html>world</html>".utf8))
        #expect(a.count == 64)
        #expect(a == b)
        #expect(a != c)
    }

    @Test func themeKeyTracksVisualThemeAndModeOnly() {
        let light = HTMLPageSheet.pageTraits(dark: false)
        let dark = HTMLPageSheet.pageTraits(dark: true)
        let highLight = HTMLPageSheet.pageTraits(dark: false, highContrast: true)

        let lightKey = HTMLPageSheet.themeKey(light)
        let darkKey = HTMLPageSheet.themeKey(dark)
        let highKey = HTMLPageSheet.themeKey(highLight)
        #expect(lightKey != darkKey)
        #expect(lightKey != highKey)

        let skinKey = ThemeTable.$testSet.withValue(ThemeResolver.resolve(ThemeState(skinID: "paper"))) {
            HTMLPageSheet.themeKey(light)
        }
        #expect(skinKey != lightKey)

        let desktopKey = ThemeTable.$testSet.withValue(ThemeResolver.resolve(ThemeState(desktopLook: true))) {
            HTMLPageSheet.themeKey(light)
        }
        #expect(desktopKey != lightKey)

        let unrelatedKey = ThemeTable.$testSet.withValue(ThemeResolver.resolve(ThemeState(bubbleCorners: 20, density: .compact))) {
            HTMLPageSheet.themeKey(light)
        }
        #expect(unrelatedKey == lightKey)

        let ctx = MediaContext(accountId: MediaContext.demoAccount, profile: "otto", storedSessionId: "s-theme")
        #expect(PageSnapshots.shared.key(path: "/Users/me/page.html", context: ctx, traits: light)
                != PageSnapshots.shared.key(path: "/Users/me/page.html", context: ctx, traits: dark))
    }

    @Test func applyThemeUpdatesWebViewInPlaceWithoutReload() async throws {
        let html = """
        <!doctype html><html><body>
        <h2 id="h" style="color:#1d3a5c">Heading</h2>
        <p id="p" style="color:var(--foreground);border:1px solid var(--accent)">Body</p>
        </body></html>
        """
        let lightTraits = HTMLPageSheet.pageTraits(dark: false)
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(
            source: HTMLPageSheet.prelude(lightTraits, talks: false),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 320), configuration: config)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = web.frame
        window.overrideUserInterfaceStyle = .light
        window.addSubview(web)
        window.isHidden = false
        defer { window.isHidden = true }

        web.loadHTMLString(html, baseURL: nil)
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(50))
            let ready = (try? await web.evaluateJavaScript(
                "document.readyState === 'complete' && !!window.__hqLegible && typeof window.__hqApplyTheme === 'function'"
            )) as? Bool
            if ready == true { break }
        }

        let darkTraits = HTMLPageSheet.pageTraits(dark: true)
        web.overrideUserInterfaceStyle = .dark
        let needsReload = try await web.evaluateJavaScript(HTMLPageSheet.applyThemeScript(darkTraits)) as? Bool
        #expect(needsReload == false)
        try await Task.sleep(for: .milliseconds(100))

        let scheme = try #require(try await web.evaluateJavaScript("getComputedStyle(document.documentElement).colorScheme") as? String)
        #expect(scheme.contains("dark"))

        let headingRGB = try #require(try await web.evaluateJavaScript(
            "getComputedStyle(document.getElementById('h')).color"
        ) as? String)
        #expect(headingRGB != "rgb(29, 58, 92)", "dark heading ink should be lifted in place for dark ground, got \(headingRGB)")

        let beforeBorder = try #require(try await web.evaluateJavaScript(
            "getComputedStyle(document.getElementById('p')).borderTopColor"
        ) as? String)
        let claudeAccent = try await ThemeTable.$testSet.withValue(ThemeResolver.resolve(ThemeState(skinID: "claude"))) {
            let traits = HTMLPageSheet.pageTraits(dark: true)
            let reload = try await web.evaluateJavaScript(HTMLPageSheet.applyThemeScript(traits)) as? Bool
            #expect(reload == false)
            return try #require(try await web.evaluateJavaScript(
                "getComputedStyle(document.getElementById('p')).borderTopColor"
            ) as? String)
        }
        #expect(claudeAccent != beforeBorder)

        _ = try await web.evaluateJavaScript("document.body.appendChild(document.createElement('canvas'));0")
        let canvasNeedsReload = try await web.evaluateJavaScript(HTMLPageSheet.applyThemeScript(lightTraits)) as? Bool
        #expect(canvasNeedsReload == true)
    }

    @Test func snapshotReRendersWithNewThemeAndCancelsStalePrewarm() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "page-theme-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pageURL = dir.appending(path: "page.html")
        let html = """
        <!doctype html><html><head><style>
        html,body{margin:0;width:100vw;height:100vh;overflow:hidden}
        body{background:var(--card,#ffffff);color:var(--foreground,#111111)}
        @media(prefers-color-scheme:dark){body{background:#101218;color:#f5f5f7}}
        </style></head><body><div>Page</div></body></html>
        """
        try Data(html.utf8).write(to: pageURL)

        let ctx = MediaContext(accountId: MediaContext.demoAccount, profile: "otto", storedSessionId: "s-snap-theme")
        let lightTraits = HTMLPageSheet.pageTraits(dark: false)
        let darkTraits = HTMLPageSheet.pageTraits(dark: true)

        let lightResult = await snapshot(path: pageURL.path, name: "page.html", context: ctx, traits: lightTraits)
        guard case .image(let lightImg) = lightResult else {
            Issue.record("expected light snapshot image")
            return
        }

        let darkResult = await snapshot(path: pageURL.path, name: "page.html", context: ctx, traits: darkTraits)
        guard case .image(let darkImg) = darkResult else {
            Issue.record("expected dark snapshot image")
            return
        }

        let lightData = try #require(lightImg.pngData())
        let darkData = try #require(darkImg.pngData())
        #expect(lightData != darkData)

        let skinResult = await ThemeTable.$testSet.withValue(ThemeResolver.resolve(ThemeState(skinID: "paper"))) {
            let traits = HTMLPageSheet.pageTraits(dark: false)
            return await snapshot(path: pageURL.path, name: "page.html", context: ctx, traits: traits)
        }
        guard case .image(let skinImg) = skinResult else {
            Issue.record("expected paper light snapshot image")
            return
        }
        let skinData = try #require(skinImg.pngData())
        #expect(skinData != lightData)

        // Verify cancelling background prewarm settles pending callbacks cleanly without hanging.
        var prewarmResults: [PageSnapshots.SnapshotResult] = []
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let extraURL = dir.appending(path: "prewarm.html")
            try? Data(html.utf8).write(to: extraURL)
            PageSnapshots.shared.pictureResult(path: extraURL.path, name: "prewarm.html", context: ctx,
                                               traits: darkTraits,
                                               priority: .background, localOnly: true, cancelOnModeChange: true) { result in
                prewarmResults.append(result)
                done.resume()
            }
            PageSnapshots.shared.cancelPrewarm()
        }
        #expect(prewarmResults.count == 1)
    }

    private func snapshot(path: String, name: String, context: MediaContext, traits: UITraitCollection) async -> PageSnapshots.SnapshotResult {
        await withCheckedContinuation { continuation in
            PageSnapshots.shared.pictureResult(path: path, name: name, context: context, traits: traits) {
                continuation.resume(returning: $0)
            }
        }
    }
}
