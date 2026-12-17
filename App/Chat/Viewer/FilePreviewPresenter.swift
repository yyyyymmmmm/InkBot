import UIKit
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import QuickLook
import AVFoundation

// Opening a file from a chat (docs/spec/1x-attachments.md §10): from the media store at once, else downloaded
// (1 TB ceiling) with the row reading "Downloading… 40 %" (a second tap cancels: "Cancelled"); then a Markdown file
// formatted (`MarkdownFileSheet`), anything else Quick Look, or the share sheet for a type Quick Look can't show. Errors
// say what happened in an alert.

@MainActor final class FilePreviewPresenter: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    static let shared = FilePreviewPresenter()

    private var previewURL: URL?
    private var downloads: [String: Task<Void, Never>] = [:]
    private var tokens: [String: TransferProgressCenter.Token] = [:]
    /// What a file does once it is on the phone: opens, goes to the share sheet, or ([mac-audit] Mac audit J1) to the
    /// Mac's save panel.
    enum Delivery { case open, share, save }
    /// What a running download does when it lands (the latest ask wins).
    private var sharing: [String: Delivery] = [:]

    /// The progress key of a file download.
    static func progressKey(_ path: String) -> String { "dl|" + path }

    /// The row while it still shows `path` (a reused cell may show another file by the time the download moves on).
    private static func showing(_ row: FileRowView?, _ path: String) -> FileRowView? {
        guard let row, row.item?.attachment.gatewayPath == path else { return nil }
        return row
    }

    /// Opens a video in the native player (`AVPlayerViewController` / `MacFileWindow`), downloading first if needed.
    func openVideo(url localURL: URL?, path: String?, name: String, context: MediaContext?, startTime: CMTime?, from vc: UIViewController) {
        if let localURL, FileManager.default.fileExists(atPath: localURL.path) {
            Task { [weak self, weak vc] in
                let playable = await Self.canPreview(localURL)
                guard let self, let vc else { return }
                if playable && VideoPlayerController.handles(localURL) {
                    VideoPlayerController.present(localURL, startTime: startTime, from: vc)
                } else {
                    self.present(localURL, from: vc, anchor: nil)
                }
            }
            return
        }
        guard let path, let context else { return }
        let safeName = MediaStore.fileName(name, path: path)
        let store = MediaLoader.shared.store(for: context.accountId)
        if let cached = store.cachedFile(MediaStore.gatewayKey(accountId: context.accountId, profile: context.profile, path: path), name: safeName) {
            openVideo(url: cached, path: path, name: safeName, context: context, startTime: startTime, from: vc)
            return
        }
        let key = Self.progressKey(path)
        Task { [weak self, weak vc] in
            do {
                let downloaded = try await MediaLoader.shared.file(path: path, name: safeName, context: context, progressKey: key)
                guard let self, let vc else { return }
                self.openVideo(url: downloaded, path: path, name: safeName, context: context, startTime: startTime, from: vc)
            } catch is CancellationError {
            } catch {
                guard let vc else { return }
                let message = (error as? MediaLoadError)?.fileMessage ?? MediaLoadError.unreachable.fileMessage
                Self.alert(message, on: vc)
            }
        }
    }

    /// Opens a gateway file (a tap on a file row, "Tap to open" on a too-large photo).
    func open(path: String, name: String, context: MediaContext, from vc: UIViewController, row: FileRowView?,
              bytes: Int64? = nil) {
        if InkFilePage.enabled {
            let title = MediaStore.fileName(name, path: path)
            let chat = vc as? ChatViewController
            let origin = chat.map { [$0.botName, $0.session.title].filter { !$0.isEmpty }.joined(separator: " · ") }
            let page = InkFilePage(name: title, origin: origin ?? String(localized: "Workspace"),
                                   bytes: bytes ?? row?.item?.attachment.byteSize) {
                if let current = MorePages.context, current.account.id == context.accountId,
                   !(current.client is GatewayFileTransfers) {
                    let record = PinActions.record(path: path, name: title, context: context,
                                                   sessionId: context.storedSessionId, sessionTitle: origin ?? "")
                    let data = try await ArtifactFiles.download(current.client, record)
                    try Task.checkCancellation()
                    let url = ArtifactFiles.previewURL(account: current.account, record: record)
                    try await ArtifactFiles.save(data, to: url)
                    return url
                }
                return try await MediaLoader.shared.file(path: path, name: title, context: context,
                    progressKey: Self.progressKey(path), fresh: HTMLPageSheet.opens(URL(fileURLWithPath: title)))
            }
            if let current = MorePages.context, current.account.id == context.accountId {
                page.valid = { MorePages.context?.account.id == context.accountId }
                page.measure(ChatWorkspace(client: current.client, profile: context.profile), path: path, session: context.storedSessionId)
            } else if let client = AttachmentCenter.existing(context.accountId)?.client {
                page.measure(ChatWorkspace(client: client, profile: context.profile), path: path, session: context.storedSessionId)
            }
            page.gateway = (path, context)
            page.host = vc
            if let chat {
                page.source = {}
                page.pin = { [weak chat] in chat?.pinAction(path: path, name: title, context: context) }
                if MorePages.context?.readOnly != true {
                    page.process = { [weak chat] in chat?.prepareFileDraft(path) }
                }
            }
            page.show(from: vc)
            return
        }
        fetch(path: path, name: name, context: context, from: vc, row: row, share: .open)
    }

    /// The row's Share…: the same download as Open (the row reads "Downloading… 40 %", a second tap cancels), then the
    /// share sheet.
    func shareFile(path: String, name: String, context: MediaContext, from vc: UIViewController, row: FileRowView?) {
        fetch(path: path, name: name, context: context, from: vc, row: row, share: .share)
    }

    /// [mac-audit] Owner 2026-11-02 (Mac audit J1): the row's Save As…: the same download as Share… (the row's progress,
    /// a second click cancels), then the Mac's save panel.
    func saveFile(path: String, name: String, context: MediaContext, from vc: UIViewController, row: FileRowView?) {
        fetch(path: path, name: name, context: context, from: vc, row: row, share: .save)
    }

    private func fetch(path: String, name: String, context: MediaContext, from vc: UIViewController, row: FileRowView?,
                       share: Delivery) {
        let name = MediaStore.fileName(name, path: path)   // a label without the file's type kept it from opening
        let key = Self.progressKey(path)
        if downloads[key] != nil {
            // Share… while it downloads to open (or the reverse) changes what it does when it lands (review: it cancelled).
            if sharing[key] != share { sharing[key] = share; return }
            // [page-open] A card has no row to show "Cancelled": a repeat tap from it is the same open, still coming.
            guard row != nil else { return }
            // A second tap while it downloads cancels it.
            downloads[key]?.cancel()
            downloads[key] = nil
            tokens[key] = nil
            sharing[key] = nil
            TransferProgressCenter.shared.set(key, nil)
            Self.showing(row, path)?.showCancelled()
            AppLog.trace("chatui", "file \(share) cancelled (second tap)")
            return
        }
        let store = MediaLoader.shared.store(for: context.accountId)
        // A page is read again each time it opens (a bot rewrites its page in place); the kept copy if that fails.
        let page = share == .open && HTMLPageSheet.opens(name: name)
        if !page, let cached = store.cachedFile(MediaStore.gatewayKey(accountId: context.accountId, profile: context.profile, path: path), name: name) {
            AppLog.trace("chatui", "file \(share) from cache: \(Self.byteSize(cached)) bytes")
            deliver(cached, from: vc, anchor: row, share: share, gateway: (path, context))
            return
        }
        row?.showDownload(0)
        // [page-open] Under way from the first moment (before any byte): a page card reads "Opening…" until it lands.
        TransferProgressCenter.shared.set(key, 0)
        sharing[key] = share
        let started = ContinuousClock.now
        AppLog.trace("chatui", "file \(share) downloading")
        tokens[key] = TransferProgressCenter.shared.observe(key) { [weak row] fraction in
            if let fraction { Self.showing(row, path)?.showDownload(fraction) }
        }
        downloads[key] = Task { [weak self, weak vc, weak row] in
            do {
                let url = try await MediaLoader.shared.file(path: path, name: name, context: context, progressKey: key, fresh: page)
                TransferProgressCenter.shared.set(key, nil)
                guard let self else { return }
                self.downloads[key] = nil
                self.tokens[key] = nil
                let share = self.sharing.removeValue(forKey: key) ?? share
                Self.showing(row, path)?.showDownload(nil)
                AppLog.trace("chatui", "file downloaded: \(Self.byteSize(url)) bytes in \(AppLog.ms(since: started)) ms")
                if let vc { self.deliver(url, from: vc, anchor: Self.showing(row, path), share: share, gateway: (path, context)) }
            } catch is CancellationError {
                TransferProgressCenter.shared.set(key, nil)
            } catch {
                TransferProgressCenter.shared.set(key, nil)
                guard let self else { return }
                self.downloads[key] = nil
                self.tokens[key] = nil
                self.sharing[key] = nil
                if Task.isCancelled { return }
                Self.showing(row, path)?.showDownload(nil)
                let message = (error as? MediaLoadError)?.fileMessage ?? MediaLoadError.unreachable.fileMessage
                let known = (error as? MediaLoadError).map { String(describing: $0) } ?? "\(type(of: error))"
                AppLog.note("chatui", "file download failed (\(known)) after \(AppLog.ms(since: started)) ms: \(AppLog.scrub(message))")
                if let vc { Self.alert(message, on: vc) }
            }
        }
    }

    /// Byte size for logs only (never the file name).
    private static func byteSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func deliver(_ url: URL, from vc: UIViewController, anchor: UIView?, share: Delivery,
                         gateway: (path: String, context: MediaContext)) {
        switch share {
        case .share: self.share(url, from: vc, anchor: anchor)
        case .save: FileSaver.present(url, from: vc)   // the cached copy stays: only a copy goes where you save it
        case .open: present(url, from: vc, anchor: anchor, gateway: gateway)
        }
    }

    /// A file already on the phone (a tray tile): no download.
    func openLocal(_ url: URL, from vc: UIViewController, anchor: UIView?) {
        if InkFilePage.enabled {
            InkFilePage(name: url.lastPathComponent, origin: String(localized: "On this device"), local: true) { url }.show(from: vc)
        } else { present(url, from: vc, anchor: anchor) }
    }

    static func alert(_ message: String, on vc: UIViewController) {
        Haptics.play(.error)   // as `FailureAlert`
        let alert = UIAlertController(title: String(localized: "Couldn’t Open File"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        vc.present(alert, animated: true)
    }

    /// A Markdown file reads formatted (`MarkdownFileSheet`), an HTML page live (`HTMLPageSheet`); anything else Quick
    /// Look, or the share sheet.
    private func present(_ url: URL, from vc: UIViewController, anchor: UIView?,
                         gateway: (path: String, context: MediaContext)? = nil) {
        if MarkdownFileSheet.opens(url) {
            MarkdownFileSheet.present(url, from: vc, gateway: gateway)
            return
        }
        // A page a bot made runs its scripts (Quick Look draws HTML without them).
        if HTMLPageSheet.opens(url) {
            HTMLPageSheet.present(url, source: gateway.map { Self.pageSource($0.path, $0.context, from: vc) }, from: vc)
            return
        }
        Task { [weak self, weak vc, weak anchor] in
            let previewable = await Self.canPreview(url)
            guard let self, let vc else { return }
            #if targetEnvironment(macCatalyst)
            // [mac-files] A window of its own on the Mac, not a sheet over the chat.
            if previewable, MacFileWindow.open(url) { return }
            #endif
            if previewable {
                let quickLook = { [weak self, weak vc] in
                    guard let self, let vc else { return }
                    self.previewURL = url
                    let preview = QLPreviewController()
                    preview.dataSource = self
                    preview.delegate = self
                    AppLog.trace("chatui", "file preview opened: \(Self.byteSize(url)) bytes")
                    vc.present(preview, animated: true)
                }
                // A photo opens in a viewer it can be flung out of (Quick Look takes no swipe to close).
                if LocalPhotoViewer.opens(url) { LocalPhotoViewer.present(url, from: vc, fallback: quickLook) } else { quickLook() }
            } else {
                AppLog.trace("chatui", "file preview unsupported, sharing instead: \(Self.byteSize(url)) bytes")
                self.share(url, from: vc, anchor: anchor)
            }
        }
    }

    /// Where a page lives, and the chat it was opened from (its buttons message that chat's bot).
    static func pageSource(_ path: String, _ context: MediaContext, from vc: UIViewController) -> HTMLPageSheet.Source {
        var chat: ChatViewController?
        var cursor: UIViewController? = vc
        while let c = cursor, chat == nil {
            chat = c as? ChatViewController
            cursor = c.parent ?? c.presentingViewController
        }
        let activity = chat?.session as? ChatActivityProviding
        let send: ((String) -> Void)? = activity.map { provider in { [weak provider] prompt in provider?.sendHidden(prompt, display: nil) } }
        // [page-comment] A comment on the page is your own message: it shows in the chat, short, and the bot gets the
        // part of the page it is about as well.
        let session = chat?.session
        let comment: ((String, String) -> Void)? = session.map { session in { [weak session] text, display in
            if let live = session as? LiveChatSession { live.send(text, display: display) } else { session?.send(text) }
        } }
        return HTMLPageSheet.Source(path: path, context: context, send: send, botName: chat?.botName ?? String(localized: "the bot"), comment: comment)
    }

    /// Quick Look takes the type; a movie or a sound must also be one AVFoundation can play (a file named .mov that
    /// isn't a movie gets the share sheet, not Quick Look's error).
    static func supportsQuickLook(_ url: URL) -> Bool {
        #if targetEnvironment(macCatalyst)
        true  // Mac Quick Look can also display a generic file icon.
        #else
        QLPreviewController.canPreview(url as NSURL)
        #endif
    }

    static func canPreview(_ url: URL) async -> Bool {
        guard supportsQuickLook(url) else { return false }
        let kind = MediaKinds.kind(ofName: url.lastPathComponent)
        guard kind == .video || kind == .audio else { return true }
        return (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
    }

    func share(_ url: URL, from vc: UIViewController, anchor: UIView?) {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = anchor ?? vc.view
        if let anchor { sheet.popoverPresentationController?.sourceRect = anchor.bounds }   // [mac-audit] the row, not its corner
        vc.present(sheet, animated: true)
    }

    // MARK: Quick Look

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        (previewURL ?? URL(fileURLWithPath: "/")) as NSURL
    }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        AppLog.trace("chatui", "file preview closed")
        if let url = previewURL { MediaLoader.shared.purgeBigPreview(url) }
        previewURL = nil
    }
}

extension MediaLoader {
    /// Returns the per-file `<64-hex>` parent directory if `url` canonicalizes strictly inside
    /// `<caches>/HQNMedia/<accountKey>/files/<64-hex>/<filename>`, or `nil` otherwise.
    nonisolated static func purgeableBigPreviewParent(for url: URL, cachesRoot: URL? = nil) -> URL? {
        guard url.isFileURL else { return nil }
        let caches = cachesRoot
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let mediaRoot = caches
            .appending(path: "HQNMedia", directoryHint: .isDirectory)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let baseParts = mediaRoot.pathComponents
        let fileParts = canonical.pathComponents
        guard fileParts.count == baseParts.count + 4,
              Array(fileParts.prefix(baseParts.count)) == baseParts else { return nil }
        let accountDir = fileParts[baseParts.count]
        let filesDir = fileParts[baseParts.count + 1]
        let hashDir = fileParts[baseParts.count + 2]
        let fileName = fileParts[baseParts.count + 3]
        guard !accountDir.isEmpty, accountDir != ".", accountDir != "..",
              filesDir == "files",
              hashDir.count == 64,
              hashDir.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }),
              !fileName.isEmpty, fileName != ".", fileName != ".." else { return nil }
        return canonical.deletingLastPathComponent()
    }

    /// A file preview over 64 MB isn't kept once it closes (spec §8.1).
    func purgeBigPreview(_ url: URL, limit: Int64 = MediaStore.keepFileLimit, cachesRoot: URL? = nil) {
        guard let parent = Self.purgeableBigPreviewParent(for: url, cachesRoot: cachesRoot) else { return }
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let values = try? canonical.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, Int64(values?.fileSize ?? 0) > limit else { return }
        try? FileManager.default.removeItem(at: parent)
    }
}


/// A single presentation owns one transfer, its preview and the export actions.
/// The caller supplies the original account-scoped loader, never a path inferred from a label.
@MainActor final class InkFilePage: UIViewController, QLPreviewControllerDataSource {
    static var enabled: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private let name: String
    private let origin: String
    private let loader: @MainActor () async throws -> URL
    private var probe: (() async -> Int64?)?
    func measure(_ workspace: ChatWorkspace, path: String, session: String? = nil) {
        probe = {
            guard let info = try? await workspace.stat(path, sessionId: session), info.size > 0 else { return nil }
            return Int64(info.size)
        }
    }
    private let local: Bool
    private var bytes: Int64?
    private var transfer: Task<Void, Never>?
    private var progressWatch: TransferProgressCenter.Token?
    private var request = UUID()
    private var url: URL?
    private var started = false
    private let stage = UIView()
    private var panel: UIHostingController<FileLanding>?
    private var output: Bool?
    private var transferOnly: Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        if ["zip","rar","7z","tar","gz","bz2","xz","tgz","dmg","exe","apk","ipa","bin"].contains(ext) { return true }
        if ArtifactFiles.textExtensions.contains(ext) || ["md","markdown","doc","docx","ppt","pptx","xls","xlsx","pages","key","numbers","csv","html","htm","pdf","rtf"].contains(ext) { return false }
        guard let type = UTType(filenameExtension: ext) else { return true }
        return ![UTType.text, .image, .audiovisualContent].contains(where: { type.conforms(to: $0) })
    }
    weak var host: UIViewController?
    var gateway: (path: String, context: MediaContext)?
    var pin: (() -> UIAction?)?
    var source: (() -> Void)?
    var process: (() -> Void)?
    var reader: ((URL) -> UIViewController?)?
    var details: (() -> Void)?
    var valid: () -> Bool = { true }

    init(name: String, origin: String, bytes: Int64? = nil, local: Bool = false,
         load: @escaping @MainActor () async throws -> URL) {
        self.name = name
        self.origin = origin
        self.bytes = bytes
        self.local = local
        self.loader = load
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(from host: UIViewController) {
        guard host.presentedViewController == nil else { return }
        self.host = host
        let nav = UINavigationController(rootViewController: self)
        if transferOnly { nav.modalPresentationStyle = .fullScreen }
        else { nav.sheetPresentationController?.detents = [.large()] }
        host.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityIdentifier = "file.page"
        navigationItem.largeTitleDisplayMode = .never
        if navigationController?.viewControllers.first === self {
            let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.leave(nil) })
            close.accessibilityIdentifier = "file.close"
            navigationItem.leftBarButtonItem = close
        }
        let menu = UIDeferredMenuElement.uncached { [weak self] done in
            MainActor.assumeIsolated { done(self?.options() ?? []) }
        }
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [menu]))
        more.accessibilityIdentifier = transferOnly ? "file.more" : "file.pendingMenu"
        more.accessibilityLabel = String(localized: "More")
        navigationItem.rightBarButtonItem = more
        navigationItem.title = name
        stage.frame = view.bounds
        stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stage)
        if transferOnly { render() }
    }

    private func render(_ status: String? = nil, _ button: String? = nil, busy: Bool = false, perform: (() -> Void)? = nil) {
        let content = FileLanding(name: name, bytes: bytes, transferOnly: transferOnly, origin: origin, status: status, button: button, busy: busy,
                                  action: perform, output: { [weak self] in self?.export(save: $0) })
        if let panel { panel.rootView = content; return }
        let panel = UIHostingController(rootView: content)
        self.panel = panel
        addChild(panel)
        panel.view.frame = stage.bounds
        panel.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.addSubview(panel.view)
        panel.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        if transferOnly {
            transfer = Task { [weak self, probe, local, loader] in
                let size: Int64?
                if local, let file = try? await loader() {
                    size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                } else { size = await probe?() }
                guard !Task.isCancelled, let self, self.valid() else { return }
                self.bytes = size ?? self.bytes
                self.render()
            }
        } else { loadFile() }
    }

    private func export(save: Bool) {
        guard valid() else { return }
        guard let url else {
            output = save
            loadFile()
            return
        }
        if save { FileSaver.present(url, from: self) }
        else { FilePreviewPresenter.shared.share(url, from: self, anchor: nil) }
    }

    private func options() -> [UIMenuElement] {
        guard valid() else { return [] }
        var items: [UIMenuElement] = []
        if url != nil || transferOnly {
            for save in [true, false] {
                let item = UIAction(title: save ? String(localized: "Save to Files") : String(localized: "Share"),
                                    image: UIImage(systemName: save ? "square.and.arrow.down" : "square.and.arrow.up")) { [weak self] _ in
                    self?.export(save: save)
                }
                item.accessibilityIdentifier = save ? "file.save" : "file.share"
                items.append(item)
            }
        }
        if let viewer = children.compactMap({ $0 as? ArtifactTextViewController }).first,
           let toggle = viewer.fileModeAction { items.append(toggle) }
        if let process {
            let item = UIAction(title: String(localized: "Continue processing"), image: UIImage(systemName: "sparkles")) { [weak self] _ in
                guard let self, self.valid() else { return }
                self.leave(process)
            }
            item.accessibilityIdentifier = "file.process"
            items.append(item)
        }
        if let source {
            let item = UIAction(title: String(localized: "Show in Chat"), image: UIImage(systemName: "bubble.left")) { [weak self] _ in self?.leave(source) }
            item.accessibilityIdentifier = "file.source"
            items.append(item)
        }
        if let action = pin?() { items.append(action) }
        if let details {
            items.append(UIAction(title: String(localized: "File Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in self?.leave(details) })
        }
        if let url, FilePreviewPresenter.supportsQuickLook(url) {
            items.append(UIAction(title: String(localized: "Open in Quick Look"), image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in
                guard let self else { return }
                QuickLookPresenter.present(url: url, from: self)
            })
        }
        return items
    }

    private func cancel() {
        request = UUID()
        transfer?.cancel()
        transfer = nil
        progressWatch = nil
    }

    /// Remote files say they are downloading, with the percent and the bytes already in, until the file is local.
    private func watchDownload(_ id: UUID) {
        guard !local, let path = gateway?.path else { return }
        progressWatch = TransferProgressCenter.shared.observe(FilePreviewPresenter.progressKey(path)) { [weak self] fraction in
            guard let self, self.request == id, self.url == nil else { return }
            self.showFetching(fraction)
        }
    }

    private func showFetching(_ fraction: Double?) {
        let status = local ? String(localized: "Opening file…") : downloadLine(fraction)
        render(status, String(localized: "Cancel"), busy: true) { [weak self] in
            self?.cancel()
            self?.render(String(localized: "Cancelled"), String(localized: "Try Again")) { [weak self] in self?.loadFile() }
        }
    }

    private func downloadLine(_ fraction: Double?) -> String {
        guard let fraction else { return String(localized: "Downloading…") }
        let percent = Int((fraction * 100).rounded(.down))
        let head = String(localized: "Downloading… \(percent) %")
        guard let total = bytes, total > 0 else { return head }
        let got = Int64((Double(total) * min(1, max(0, fraction))).rounded())
        let style = ByteCountFormatStyle(style: .file)
        return "\(head) · \(style.format(got)) / \(style.format(total))"
    }

    private func loadFile() {
        cancel()
        let id = request
        guard valid() else { render(String(localized: "File unavailable"), nil); return }
        showFetching(nil)
        watchDownload(id)
        let fetch = loader
        transfer = Task { [weak self] in
            do {
                if let self, !self.local, self.bytes == nil {
                    self.bytes = await self.probe?()
                    try Task.checkCancellation()
                    guard self.request == id else { return }
                    self.showFetching(nil)
                }
                try Task.checkCancellation()
                let url = try await fetch()
                try Task.checkCancellation()
                guard let self, self.request == id else { return }
                guard self.valid() else { self.render(String(localized: "File unavailable"), nil); return }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                self.bytes = Int64(size)
                self.url = url
                self.progressWatch = nil
                self.navigationItem.rightBarButtonItem?.accessibilityIdentifier = "file.more"
                if let save = self.output {
                    self.output = nil
                    self.render()
                    self.export(save: save)
                    return
                }
                if size == 0 { self.render(String(localized: "This file is empty."), nil); return }
                if let reader = self.reader?(url) { self.embed(reader); return }
                if MarkdownFileSheet.opens(url) {
                    self.embed(MarkdownFileSheet.page(self.name, file: { url }, gateway: self.gateway, host: self.host))
                    return
                }
                let suffix = url.pathExtension.lowercased()
                if size <= ArtifactFiles.textLimit && ArtifactFiles.textExtensions.contains(suffix) {
                    let reader = ArtifactTextViewController(title: self.name, markdown: false, language: ArtifactFiles.language(suffix)) {
                        try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
                    }
                    reader.shareItem = { url }
                    self.embed(reader)
                    return
                }
                if HTMLPageSheet.opens(url), let host = self.host {
                    let source = self.gateway.map { FilePreviewPresenter.pageSource($0.path, $0.context, from: host) }
                    self.leave { HTMLPageSheet.present(url, source: source, from: host) }
                    return
                }
                if suffix == "pdf", let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 {
                    let reader = UIViewController()
                    let pdf = PDFView()
                    pdf.document = document
                    pdf.autoScales = true
                    pdf.accessibilityIdentifier = "file.pdf"
                    reader.view = pdf
                    self.embed(reader)
                    return
                }
                let archive = ["zip","rar","7z","tar","gz","bz2","xz"].contains(url.pathExtension.lowercased())
                if !archive, await FilePreviewPresenter.canPreview(url), self.request == id {
                    let preview = QLPreviewController()
                    preview.dataSource = self
                    self.embed(preview)
                } else {
                    self.render()
                }
            } catch {
                guard let self, self.request == id, !Task.isCancelled else { return }
                let reason = (error as? MediaLoadError)?.fileMessage ?? MoreWorkspace.openFailure(error)
                self.render(reason, String(localized: "Try Again")) { [weak self] in self?.loadFile() }
            }
        }
    }

    private func embed(_ controller: UIViewController) {
        panel?.willMove(toParent: nil)
        panel?.view.removeFromSuperview()
        panel?.removeFromParent()
        panel = nil
        stage.accessibilityIdentifier = "file.reader"
        stage.isAccessibilityElement = false
        addChild(controller)
        let body = controller.view!
        body.frame = stage.bounds
        body.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.addSubview(body)
        controller.didMove(toParent: self)
    }

    private func leave(_ follow: (() -> Void)?) {
        cancel()
        if navigationController?.viewControllers.first === self {
            dismiss(animated: true, completion: follow)
        } else {
            navigationController?.popViewController(animated: true)
            follow?()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true {
            cancel()
            if let url, gateway != nil { MediaLoader.shared.purgeBigPreview(url) }
        }
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { url == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url! as NSURL }
}

// OneDay FileOpenView transferLanding, with InkBot's file handlers and accessibility IDs.
private enum FileColors {
    static func pair(_ day: Int, _ night: Int) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let filePaper = pair(0xEDEEEF, 0x454549)
    static let fileFold = pair(0xFFFFFF, 0x77777B)
    static let primaryText = Color.primary
    static let secondaryText = Color.secondary
    static let shadowBase = Color.black
    static let muted = pair(0x6B6B6B, 0x9B9B9B)
    static let fileActionFill = pair(0x206DE5, 0x85B0FF)
    static let fileActionSurface = pair(0xEAEAEA, 0x2C2C2E)
    static let fileActionText = pair(0xFFFFFF, 0x000000)
    static let link = pair(0x0052D9, 0x85B0FF)
}

private struct FileLanding: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private enum Output { case save }
    let name: String
    let bytes: Int64?
    let transferOnly: Bool
    let origin: String
    let status: String?
    let button: String?
    let busy: Bool
    let action: (() -> Void)?
    let output: (Bool) -> Void

    @ViewBuilder var body: some View {
        if !transferOnly, let status, let button {
            if busy {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(status).font(Font.inkBot(.callout)).foregroundStyle(Color.inkBotLabel2)
                        .accessibilityIdentifier("file.status")
                    Text(verbatim: name).font(Font.inkBot(.callout)).foregroundStyle(Color.inkBotLabel2)
                    if let bytes { Text(ByteCountFormatStyle(style: .file).format(bytes)).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel3) }
                    command(button)
                }
                .multilineTextAlignment(.center)
                .padding(20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        HStack(alignment: .top, spacing: 12) {
                            document
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: name).font(Font.inkBot(.title3).weight(.semibold)).lineLimit(3)
                                Text([(name as NSString).pathExtension.uppercased(), bytes.map { ByteCountFormatStyle(style: .file).format($0) }]
                                    .compactMap { $0 }.joined(separator: " · ")).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                                Text(origin).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top, spacing: 12) {
                                if button == String(localized: "Try Again"), status != String(localized: "Cancelled") {
                                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                }
                                Text(status).font(Font.inkBot(.callout)).accessibilityIdentifier("file.status")
                            }
                            command(button)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
            }
        } else { transferLanding }
    }

    private func command(_ title: String) -> some View {
        Button(title) { action?() }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("file.action")
    }

    private var document: some View {
        let ext = (name as NSString).pathExtension.uppercased()
        let sheet = ["CSV", "XLS", "XLSX"].contains(ext)
        let base = sheet ? 0x35A05A : ext == "PDF" ? 0xD93A3A : 0x4877CC
        let fold = sheet ? 0x2A8549 : ext == "PDF" ? 0xB92C2C : 0x305DAB
        return ZStack {
            DocShape(fold: 11.56).fill(FileColors.pair(base, base))
            DocFoldShape(fold: 11.56).fill(FileColors.pair(fold, fold))
            Text(sheet ? "X" : String(ext.prefix(4)))
                .font(Font.inkBotSystem(size: sheet ? 14.45 : 8.91, weight: .bold, design: .rounded))
                .foregroundStyle(.white).padding(.top, 6)
        }
        .frame(width: 37.56, height: 48.16)
        .frame(width: 56, height: 56)
        .accessibilityHidden(true)
    }

    private var transferLanding: some View {
        ScrollView {
            VStack(spacing: 16) {
                if busy { ProgressView() } else { TransferDocumentIcon() }
                Text(verbatim: name)
                    .font(Font.inkBot(.subheadline).weight(.medium))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("file.transfer.name")
                if let bytes {
                    Text(ByteCountFormatStyle(style: .file).format(bytes))
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(FileColors.muted)
                        .accessibilityIdentifier("file.transfer.size")
                }
                VStack(spacing: 8) {
                    Text(status ?? String(localized: "Unable to preview"))
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(FileColors.muted)
                        .accessibilityIdentifier("file.status")
                    if let button {
                        Button(button) { action?() }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .accessibilityIdentifier("file.action")
                    } else {
                        transferActions
                    }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)
            .padding(20)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .background(FileColors.pair(0xFFFFFF, 0x121212))
        .accessibilityIdentifier("file.transfer.page")
    }

    @ViewBuilder
    private var transferActions: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) { outputButtons }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { outputButtons }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 8) { outputButtons }
            }
        }
    }

    @ViewBuilder
    private var outputButtons: some View {
        outputButton(.save, title: String(localized: "Save"))
            .accessibilityIdentifier("file.save")
    }

    private func outputButton(_ output: Output, title: String) -> some View {
        let primary = output == .save
        let surface = primary ? FileColors.fileActionFill : FileColors.fileActionSurface
        return Button {
            self.output(primary)
        } label: {
            Text(title)
                .font(Font.inkBot(.body))
                .foregroundStyle(primary ? FileColors.fileActionText : FileColors.link)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(minHeight: 34)
                .background(surface, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

}

private struct TransferDocumentIcon: View {
    var body: some View {
        let paper = DocShape(fold: 12)
        ZStack(alignment: .bottom) {
            paper.fill(FileColors.filePaper)
                .overlay(paper.stroke(FileColors.primaryText.opacity(0.10), lineWidth: 0.5))
                .shadow(color: FileColors.shadowBase.opacity(0.12), radius: 0.8, y: 0.5)
            DocFoldShape(fold: 12, radius: 4)
                .fill(FileColors.fileFold)
                .shadow(color: FileColors.shadowBase.opacity(0.18), radius: 1.4, y: 1.2)
                .clipShape(paper)
            Image(systemName: "questionmark")
                .font(Font.inkBot(.caption).weight(.bold))
                .foregroundStyle(FileColors.secondaryText)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .padding(.bottom, 6)
        }
        .frame(width: 35, height: 42)
        .accessibilityHidden(true)
    }
}

/// 文档形：圆角矩形＋右上折角切口
private nonisolated struct DocShape: Shape {
    let fold: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) * 0.13
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + fold))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r, startAngle: .degrees(0),
            endAngle: .degrees(90), clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r, startAngle: .degrees(90),
            endAngle: .degrees(180), clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r, startAngle: .degrees(180),
            endAngle: .degrees(270), clockwise: false
        )
        p.closeSubpath()
        return p
    }
}

/// 折角三角（深一档同色）
private nonisolated struct DocFoldShape: Shape {
    let fold: CGFloat
    var radius: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX - fold, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + fold))
        let corner = CGPoint(x: rect.maxX - fold, y: rect.minY + fold)
        p.addLine(to: CGPoint(x: corner.x + radius, y: corner.y))
        if radius > 0 {
            p.addQuadCurve(to: CGPoint(x: corner.x, y: corner.y - radius), control: corner)
        }
        p.closeSubpath()
        return p
    }
}
