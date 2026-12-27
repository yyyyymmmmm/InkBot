// A single non-persistent, offline renderer for diagrams that the native layout
// cannot express. Rows receive an image, never a live web view or a JS bridge.
import UIKit
import WebKit

@MainActor
final class OfflineDiagramRenderer: NSObject, WKNavigationDelegate {
    static let shared = OfflineDiagramRenderer()

    final class Output {
        let image: UIImage
        let rows: [[String]]
        let title: String

        init?(_ result: Any?) {
            guard let payload = result as? [String: Any],
                  let raw = payload["png"] as? String, raw.utf8.count <= 24_000_000,
                  let bytes = Data(base64Encoded: raw), let image = UIImage(data: bytes, scale: 2),
                  image.size.width > 0, image.size.height > 0 else { return nil }
            self.image = image
            self.rows = payload["rows"] as? [[String]] ?? []
            self.title = payload["title"] as? String ?? ""
        }

        func table() -> MarkdownTable? {
            guard let first = rows.first, !first.isEmpty, rows.count > 1 else { return nil }
            let text = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            return MarkdownTable(header: first.map { NSAttributedString(string: $0) },
                                 rows: rows.dropFirst().map { $0.map { NSAttributedString(string: $0) } },
                                 alignments: Array(repeating: .natural, count: first.count),
                                 plain: text, flat: NSAttributedString(string: text),
                                 numeric: first.indices.map { index in
                                     rows.dropFirst().allSatisfy { index < $0.count && Double($0[index]) != nil }
                                 }, caption: title.isEmpty ? nil : title)
        }
    }

    private struct Job {
        let id = UUID()
        let source: String
        let chart: Bool
        let dark: Bool
        let key: NSString
        var completions: [(Output?) -> Void]
    }
    private var jobs: [Job] = []
    private var browser: WKWebView?
    private var loadedChart: Bool?
    private var timeout: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    private let cache = NSCache<NSString, Output>()

    private override init() {
        super.init()
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 24
        NotificationCenter.default.addObserver(self, selector: #selector(trim),
                                              name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    @objc private func trim() {
        cache.removeAllObjects()
        if jobs.isEmpty { discard() }
    }

    private func discard() {
        browser?.navigationDelegate = nil
        browser?.stopLoading()
        browser = nil
        loadedChart = nil
    }

    func render(_ diagram: MermaidDiagram, dark: Bool, completion: @escaping (Output?) -> Void) {
        guard let kind = diagram.webKind, kind != .pending else { completion(nil); return }
        let chart = kind == .chart
        let key = "\(dark):\(chart):\(diagram.source)" as NSString
        if let hit = cache.object(forKey: key) { completion(hit); return }
        if let index = jobs.firstIndex(where: { $0.key == key }) {
            jobs[index].completions.append(completion)
            return
        }
        let start = jobs.isEmpty
        if jobs.count >= 12 {
            let old = jobs.remove(at: 1)
            old.completions.forEach { $0(nil) }
        }
        jobs.append(Job(source: diagram.source, chart: chart, dark: dark, key: key, completions: [completion]))
        if start { next() }
    }

    private func next() {
        idle?.cancel()
        guard let job = jobs.first else {
            idle = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { self?.discard() }
            }
            return
        }
        timeout = Task { [weak self, id = job.id] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, jobs.first?.id == id else { return }
            discard()
            finish(nil)
        }
        if loadedChart == job.chart, let browser { draw(in: browser); return }
        discard()
        let names = job.chart ? ["echarts.min", "InkBotChart", "InkBotDiagram"] : ["mermaid.min", "InkBotDiagram"]
        let urls = names.compactMap { Bundle.main.url(forResource: $0, withExtension: "js") }
        guard urls.count == names.count else { finish(nil); return }
        let load = Task.detached(priority: .utility) {
            try? urls.map { try String(contentsOf: $0, encoding: .utf8) }
        }
        Task { [weak self, id = job.id] in
            let scripts = await load.value
            guard let self, jobs.first?.id == id else { return }
            guard let scripts else { finish(nil); return }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            for script in scripts {
                config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            }
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 430, height: 400), configuration: config)
            view.navigationDelegate = self
            browser = view
            // No file URL grants, network, inline scripts, iframes, or external resources.
            view.loadHTMLString("""
                <!doctype html><meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data: blob:; base-uri 'none'; form-action 'none'">
                <body></body>
                """, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard browser === webView else { return }
        loadedChart = jobs.first?.chart
        draw(in: webView)
    }

    private func draw(in view: WKWebView) {
        guard let job = jobs.first else { return }
        view.callAsyncJavaScript("return await window.inkBotDiagram(source, chart, dark)",
            arguments: ["source": job.source, "chart": job.chart, "dark": job.dark],
            in: nil, in: .page) { [weak self, id = job.id] result in
            guard let self, jobs.first?.id == id else { return }
            finish(Output(try? result.get()))
        }
    }

    private func finish(_ output: Output?) {
        timeout?.cancel()
        guard !jobs.isEmpty else { return }
        let job = jobs.removeFirst()
        if let output, let cg = output.image.cgImage {
            cache.setObject(output, forKey: job.key, cost: cg.bytesPerRow * cg.height)
        }
        next()
        job.completions.forEach { $0(output) }
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        guard view === browser else { return }
        discard()
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        webViewWebContentProcessDidTerminate(webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        webViewWebContentProcessDidTerminate(webView)
    }
}
