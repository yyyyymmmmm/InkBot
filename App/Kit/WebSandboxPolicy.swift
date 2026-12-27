import Foundation
import WebKit

/// Shared protection for local HTML previews, snapshots and plugin pages.
/// Keep WebKit's content blocker in place alongside the page-specific CSP.
enum WebSandboxPolicy {
    /// Strict CSP for local/isolated HTML documents: allows local inline scripts/styles and `data:`/`blob:` media
    /// needed for artifact rendering, while blocking all external/loopback/LAN network subresources and frames.
    nonisolated static let localDocumentCSP =
        "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; " +
        "img-src 'self' data: blob:; font-src 'self' data: blob:; media-src 'self' data: blob:; " +
        "connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';"

    /// Strict CSP for `hqplugin://page` plugin pages: allows self-origin `hqplugin://page` bundles, inline styles/scripts,
    /// `data:`/`blob:` media, and `connect-src 'self'` (routed through `PluginPageSchemeHandler` / native bridge),
    /// while blocking all external, loopback, and LAN network egress.
    nonisolated static let pluginPageCSP =
        "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; " +
        "img-src 'self' data: blob:; font-src 'self' data: blob:; media-src 'self' data: blob:; " +
        "connect-src 'self'; frame-src 'none'; object-src 'none'; base-uri 'self'; form-action 'self';"

    /// Prepends a `<meta http-equiv="Content-Security-Policy">` tag immediately after any leading `<!doctype ...>`
    /// declaration (or at byte 0), so CSP is enforced from the start of HTML5 parsing and cannot be bypassed by
    /// commented-out `<head>` tags (e.g. `<!-- <head> -->`).
    nonisolated static func injectCSPMeta(into html: String, csp: String = localDocumentCSP) -> String {
        let escaped = csp
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(escaped)\">"
        if let range = html.range(of: #"^\s*<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            var out = html
            out.insert(contentsOf: "\n\(meta)\n", at: range.upperBound)
            return out
        }
        return "\(meta)\n\(html)"
    }

    /// Document-start `WKUserScript` that prepends a `<meta http-equiv="Content-Security-Policy">` element before
    /// page scripts run (for `file://` pages loaded directly via `loadFileURL`).
    @MainActor
    static func cspMetaUserScript(csp: String = localDocumentCSP) -> WKUserScript {
        let jsonCSP = (try? JSONSerialization.data(withJSONObject: [csp]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let js = """
        (function(){
          try {
            var csp = (\(jsonCSP))[0];
            if (!csp) return;
            var meta = document.createElement('meta');
            meta.httpEquiv = 'Content-Security-Policy';
            meta.content = csp;
            var target = document.head || document.documentElement;
            if (target) { target.insertBefore(meta, target.firstChild); }
          } catch (_) {}
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    /// WebKit content-blocker JSON blocking all outbound HTTP(S)/WS(S)/FTP subresource egress (including loopback/LAN).
    /// Excludes top-level `document` so user-tapped links still reach `decidePolicyFor` (`LinkOpener`), while
    /// blocking all subresources (`image`, `style-sheet`, `script`, `font`, `raw` [fetch/XHR/WebSocket/sendBeacon],
    /// `svg-document`, `media`, `popup`). Uses simple DFA patterns (no `|` alternation) per WebKit content-blocker rules.
    nonisolated static let blockNetworkEgressRuleJSON = """
    [
      {
        "trigger": {
          "url-filter": "^https?://",
          "resource-type": ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "popup"]
        },
        "action": { "type": "block" }
      },
      {
        "trigger": {
          "url-filter": "^wss?://"
        },
        "action": { "type": "block" }
      },
      {
        "trigger": {
          "url-filter": "^ftp://",
          "resource-type": ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "popup"]
        },
        "action": { "type": "block" }
      }
    ]
    """

    @MainActor private static var cachedRuleList: WKContentRuleList?
    @MainActor private static var compileTask: Task<WKContentRuleList?, Never>?

    /// Synchronously installs the document-start CSP meta user script and cached `WKContentRuleList` if compiled,
    /// compiling and attaching the rule list asynchronously if not yet cached.
    @MainActor
    static func harden(_ controller: WKUserContentController, csp: String = localDocumentCSP, addCSPScript: Bool = true) {
        if addCSPScript {
            controller.addUserScript(cspMetaUserScript(csp: csp))
        }
        if let cached = cachedRuleList {
            controller.add(cached)
            return
        }
        Task { @MainActor in
            if let list = await compiledEgressRuleList() {
                controller.add(list)
            }
        }
    }

    /// Awaits compilation of the network-egress `WKContentRuleList` and installs it before loading untrusted HTML.
    @MainActor
    static func installEgressRuleList(on controller: WKUserContentController) async {
        if let list = await compiledEgressRuleList() {
            controller.add(list)
        }
    }

    @MainActor
    static func compiledEgressRuleList() async -> WKContentRuleList? {
        if let cached = cachedRuleList { return cached }
        if let existing = compileTask { return await existing.value }
        let task = Task<WKContentRuleList?, Never> { @MainActor in
            guard let store = WKContentRuleListStore.default() else { return nil }
            let identifier = "hq-sandbox-block-network-egress-v1"
            let compiled: WKContentRuleList? = await withCheckedContinuation { cont in
                store.compileContentRuleList(
                    forIdentifier: identifier,
                    encodedContentRuleList: blockNetworkEgressRuleJSON
                ) { list, _ in
                    cont.resume(returning: list)
                }
            }
            if let compiled {
                cachedRuleList = compiled
            }
            compileTask = nil
            return compiled
        }
        compileTask = task
        return await task.value
    }
}
