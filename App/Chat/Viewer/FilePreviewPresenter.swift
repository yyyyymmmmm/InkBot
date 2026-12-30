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
    /// A tap in a second conversation must never change how another file is delivered.
    nonisolated struct DeliveryKey: Hashable {
        let path: String
        let context: MediaContext
    }
    private var downloads: [DeliveryKey: Task<Void, Never>] = [:]
    private var tokens: [DeliveryKey: TransferProgressCenter.Token] = [:]
    /// What a file does once it is on the phone: opens, goes to the share sheet, or ([mac-audit] Mac audit J1) to the
    /// Mac's save panel.
    enum Delivery { case open, share, save }
    /// What a running download does when it lands (the latest ask wins).
    private var sharing: [DeliveryKey: Delivery] = [:]

    /// The progress key of a file download.
    static func progressKey(_ path: String) -> String { "dl|" + path }

    /// The row while it still shows `path` (a reused cell may show another file by the time the download moves on).
    private static func showing(_ row: FileRowView?, _ key: DeliveryKey) -> FileRowView? {
        guard let row, row.item?.attachment.gatewayPath == key.path, row.item?.context == key.context else { return nil }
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
              bytes: Int64? = nil, in space: InkAgentSpaceController? = nil) {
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
            page.show(from: space ?? vc, origin: vc)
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
        let key = DeliveryKey(path: path, context: context)
        let progress = Self.progressKey(path)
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
            TransferProgressCenter.shared.set(progress, nil)
            Self.showing(row, key)?.showCancelled()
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
        TransferProgressCenter.shared.set(progress, 0)
        sharing[key] = share
        let started = ContinuousClock.now
        AppLog.trace("chatui", "file \(share) downloading")
        tokens[key] = TransferProgressCenter.shared.observe(progress) { [weak row] fraction in
            if let fraction { Self.showing(row, key)?.showDownload(fraction) }
        }
        downloads[key] = Task { [weak self, weak vc, weak row] in
            do {
                let url = try await MediaLoader.shared.file(path: path, name: name, context: context, progressKey: progress, fresh: page)
                guard !Task.isCancelled, let self else { return }
                self.downloads[key] = nil
                self.tokens[key] = nil
                let share = self.sharing.removeValue(forKey: key) ?? share
                TransferProgressCenter.shared.set(progress, nil)
                Self.showing(row, key)?.showDownload(nil)
                AppLog.trace("chatui", "file downloaded: \(Self.byteSize(url)) bytes in \(AppLog.ms(since: started)) ms")
                if let vc { self.deliver(url, from: vc, anchor: Self.showing(row, key), share: share, gateway: (path, context)) }
            } catch {
                // A user cancel already removed this task. Its delayed result must not
                // clear a new download or dismiss progress after a quick retry.
                guard !Task.isCancelled, let self else { return }
                self.downloads[key] = nil
                self.tokens[key] = nil
                self.sharing[key] = nil
                TransferProgressCenter.shared.set(progress, nil)
                Self.showing(row, key)?.showDownload(nil)
                if error is CancellationError { return }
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
    static func copyNameAction(_ name: String, host: UIViewController) -> UIAction {
        UIAction(title: String(localized: "Copy File Name"), image: UIImage(systemName: "doc.on.doc")) { [weak host] _ in
            UIPasteboard.general.string = name
            Haptics.play(.success)
            InkBotToast.copied(over: host?.view)
        }
    }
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
    // A destination prepared under the sheet only needs the sheet dismissal.
    var stageSource: (() -> Bool)?
    var stageProcess: (() -> Bool)?
    var keepsPreviewForDialogs = false
    private weak var sourceSpace: InkAgentSpaceController?
    private var leaving = false
    var reader: ((URL) -> UIViewController?)?
    var details: (() -> Void)?
    var valid: () -> Bool = { true }

    init(name: String, origin: String, bytes: Int64? = nil, local: Bool = false,
         load: @escaping @MainActor () async throws -> URL) {
        self.name = name
        self.origin = origin
        self.bytes = bytes.flatMap { $0 >= 0 ? $0 : nil }
        self.local = local
        self.loader = load
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(from host: UIViewController, origin: UIViewController? = nil) {
        guard host.presentedViewController == nil, !host.isBeingDismissed else { return }
        self.host = origin ?? host
        sourceSpace = host as? InkAgentSpaceController
        let nav = UINavigationController(rootViewController: self)
        if transferOnly { nav.modalPresentationStyle = .fullScreen }
        else { nav.sheetPresentationController?.detents = [.large()] }
        host.present(nav, animated: !InkBotMotion.reduced)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.page
        view.accessibilityIdentifier = "file.page"
        navigationItem.largeTitleDisplayMode = .never
        if navigationController?.viewControllers.first === self {
            let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.leave(nil) })
            close.accessibilityIdentifier = "file.close"
            navigationItem.leftBarButtonItem = close
        }
        if transferOnly {
            let share = UIBarButtonItem(systemItem: .action, primaryAction: UIAction { [weak self] _ in
                self?.export(save: false)
            })
            share.accessibilityIdentifier = "file.share"
            share.accessibilityLabel = String(localized: "Share")
            navigationItem.rightBarButtonItem = share
        } else {
            let menu = UIDeferredMenuElement.uncached { [weak self] done in
                MainActor.assumeIsolated { done(self?.options() ?? []) }
            }
            let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [menu]))
            more.accessibilityIdentifier = "file.pendingMenu"
            more.accessibilityLabel = String(localized: "More")
            navigationItem.rightBarButtonItem = more
        }
        navigationItem.title = String(localized: "File")
        stage.frame = view.bounds
        stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stage)
        if transferOnly { render() }
    }

    private func render(_ status: String? = nil, _ button: String? = nil, busy: Bool = false, perform: (() -> Void)? = nil) {
        if transferOnly { navigationItem.rightBarButtonItem?.isEnabled = !busy && valid() }
        let content = FileLanding(name: name, bytes: bytes, transferOnly: transferOnly, status: status, button: button, busy: busy,
                                  action: perform, canExport: valid(), output: { [weak self] in self?.export(save: $0) })
        if let panel { panel.rootView = content; return }
        let panel = UIHostingController(rootView: content)
        panel.view.backgroundColor = InkBotPalette.page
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
            guard valid() else { render(String(localized: "File unavailable")); return }
            guard bytes == nil else { return }
            transfer = Task { [weak self, probe, local, loader] in
                let size: Int64?
                if local, let file = try? await loader() {
                    size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                } else { size = await probe?() }
                guard !Task.isCancelled, let self else { return }
                guard self.valid() else { self.render(String(localized: "File unavailable")); return }
                self.bytes = size
                self.render()
            }
        } else { loadFile() }
    }

    private func export(save: Bool) {
        guard valid() else { render(String(localized: "File unavailable")); return }
        guard presentedViewController == nil else { return }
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
        var exports: [UIMenuElement] = []
        var conversation: [UIMenuElement] = []
        var preview: [UIMenuElement] = []
        if panel == nil, url != nil {
            for save in [true, false] {
                let item = UIAction(title: save ? String(localized: "Save to Files") : String(localized: "Share"),
                                    image: UIImage(systemName: save ? "square.and.arrow.down" : "square.and.arrow.up")) { [weak self] _ in
                    self?.export(save: save)
                }
                item.accessibilityIdentifier = save ? "file.save" : "file.share"
                exports.append(item)
            }
        }
        exports.append(Self.copyNameAction(name, host: self))
        if let viewer = children.compactMap({ $0 as? ArtifactTextViewController }).first,
           let toggle = viewer.fileModeAction { preview.append(toggle) }
        if let process {
            let item = UIAction(title: String(localized: "Continue processing"), image: UIImage(systemName: "sparkles")) { [weak self] _ in
                guard let self, self.valid(), !self.leaving else { return }
                if self.keepsPreviewForDialogs { process() }
                else { self.openChat(process, stage: self.stageProcess) }
            }
            item.accessibilityIdentifier = "file.process"
            conversation.append(item)
        }
        if let source {
            let item = UIAction(title: String(localized: "Show in Chat"), image: UIImage(systemName: "bubble.left")) { [weak self] _ in
                guard let self, self.valid() else { return }
                self.openChat(source, stage: self.stageSource)
            }
            item.subtitle = origin.isEmpty ? nil : origin
            item.accessibilityIdentifier = "file.source"
            conversation.append(item)
        }
        if let action = pin?() { exports.append(action) }
        if let details {
            preview.append(UIAction(title: String(localized: "File Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                guard let self, self.valid(), !self.leaving else { return }
                if self.keepsPreviewForDialogs { details() } else { self.leave(details) }
            })
        }
        if let url, FilePreviewPresenter.supportsQuickLook(url) {
            preview.append(UIAction(title: String(localized: "Open in Quick Look"), image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in
                guard let self else { return }
                QuickLookPresenter.present(url: url, from: self)
            })
        }
        return [conversation, exports, preview].filter { !$0.isEmpty }.map {
            UIMenu(options: .displayInline, children: $0)
        }
    }

    private func cancel() {
        request = UUID()
        transfer?.cancel()
        transfer = nil
        progressWatch = nil
    }

    /// File size stays under the name; progress occupies a separate line.
    private func watchDownload(_ id: UUID) {
        guard !local, let path = gateway?.path else { return }
        progressWatch = TransferProgressCenter.shared.observe(FilePreviewPresenter.progressKey(path)) { [weak self] fraction in
            guard let self, self.request == id, self.url == nil else { return }
            self.showFetching(fraction)
        }
    }

    private func showFetching(_ fraction: Double?) {
        let status: String
        if local {
            status = String(localized: "Opening file…")
        } else if let fraction, fraction.isFinite {
            let percent = Int(min(1, max(0, fraction)) * 100)
            status = String(localized: "Downloading… \(percent) %")
        } else {
            status = String(localized: "Downloading…")
        }
        render(status, String(localized: "Cancel"), busy: true) { [weak self] in
            self?.cancel()
            self?.render(String(localized: "Cancelled"), String(localized: "Try Again")) { [weak self] in self?.loadFile() }
        }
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
                if let self, !self.local, self.bytes == nil, !self.transferOnly {
                    self.bytes = await self.probe?()
                    try Task.checkCancellation()
                    guard self.request == id else { return }
                    self.showFetching(nil)
                }
                try Task.checkCancellation()
                let url = try await fetch()
                try Task.checkCancellation()
                guard let self, self.request == id else { return }
                self.progressWatch = nil
                guard self.valid() else { self.render(String(localized: "File unavailable"), nil); return }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                self.bytes = Int64(size)
                self.url = url
                if !self.transferOnly { self.navigationItem.rightBarButtonItem?.accessibilityIdentifier = "file.more" }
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
                if HTMLPageSheet.opens(url) {
                    // The transfer page already owns the sheet. Attach its live
                    // reader here so the chat never flashes between two modals.
                    let source = self.gateway.flatMap { gateway in
                        self.host.map { FilePreviewPresenter.pageSource(gateway.path, gateway.context, from: $0) }
                    }
                    let reader = HTMLPageSheet(file: url, source: source)
                    reader.title = HTMLPageSheet.titleInPage(url) ?? self.name
                    self.embed(reader)
                    self.navigationItem.title = reader.title
                    self.navigationItem.subtitle = reader.navigationItem.subtitle
                    self.navigationItem.rightBarButtonItems = reader.navigationItem.rightBarButtonItems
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
                let canPreview = archive ? false : await FilePreviewPresenter.canPreview(url)
                guard !Task.isCancelled, self.request == id else { return }
                if canPreview {
                    let preview = QLPreviewController()
                    preview.dataSource = self
                    self.embed(preview)
                } else {
                    self.render()
                }
            } catch {
                guard let self, self.request == id, !Task.isCancelled else { return }
                self.progressWatch = nil
                let reason = Self.failureMessage(error)
                self.render(reason, String(localized: "Try Again")) { [weak self] in self?.loadFile() }
            }
        }
    }

    /// Keep raw HTTP details and filesystem paths out of the landing page.
    private static func failureMessage(_ error: Error) -> String {
        if MoreWorkspace.isTooLarge(error) { return ArtifactFiles.tooLargeText }
        if let media = error as? MediaLoadError {
            switch media {
            case .unreachable: return String(localized: "Can’t reach the gateway.")
            case .unavailable: return String(localized: "File unavailable")
            default: return media.fileMessage
            }
        }
        switch PagesREST.status(error) {
        case 403: return MediaLoadError.forbidden.fileMessage
        case 404: return MediaLoadError.notFound.fileMessage
        default:
            if (error as? GatewayFailure)?.isNoAnswer == true || error is URLError {
                return String(localized: "Can’t reach the gateway.")
            }
            return String(localized: "Couldn’t Open File")
        }
    }

    private func embed(_ controller: UIViewController) {
        navigationItem.title = name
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

    private func openChat(_ follow: @escaping () -> Void, stage: (() -> Bool)?) {
        guard let nav = navigationController, nav.topViewController === self,
              !leaving, !nav.isBeingDismissed, presentedViewController == nil else { return }
        if nav.viewControllers.first === self {
            // "Show in Chat" on a file reached from the space returns through
            // both covers in a single dismissal. Closing the file alone stays in Files.
            if let cover = sourceSpace?.navigationController, let presenter = cover.presentingViewController,
               cover.presentedViewController === nav {
                leaving = true
                cancel()
                presenter.dismiss(animated: !InkBotMotion.reduced, completion: follow)
                return
            }
            if stage?() == true { leave(nil); return }
        }
        leave(follow)
    }

    private func leave(_ follow: (() -> Void)?) {
        guard !leaving, let nav = navigationController, nav.topViewController === self, !nav.isBeingDismissed else { return }
        leaving = true
        cancel()
        if nav.viewControllers.first === self {
            dismiss(animated: !InkBotMotion.reduced, completion: follow)
        } else {
            // A follow-up may push another page. Never start it during a pop.
            nav.popViewController(animated: follow == nil && !InkBotMotion.reduced)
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

private struct FileLanding: View {
    let name: String
    let bytes: Int64?
    let transferOnly: Bool
    let status: String?
    let button: String?
    let busy: Bool
    let action: (() -> Void)?
    let canExport: Bool
    let output: (Bool) -> Void

    var body: some View {
        // The name is never clipped. Extra space centers the file above its actions.
        // On a short display or with large text the whole layout can scroll.
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: InkBotSpacing.sectionGap) {
                    Spacer(minLength: 0)
                    document
                    Spacer(minLength: 0)
                    controls
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .padding(.horizontal, InkBotSpace.s24)
                .padding(.vertical, InkBotSpace.s20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.inkBotPage)
        .accessibilityIdentifier(transferOnly ? "file.transfer.page" : "file.preview.page")
    }

    private var document: some View {
        VStack(spacing: InkBotSpacing.sectionGap) {
            MediaKindIcon(kind: MediaKinds.kind(ofName: name), fileName: name, size: dp(96))
                .accessibilityHidden(true)
            VStack(spacing: InkBotSpacing.itemGap) {
                Text(verbatim: name)
                    .font(Font.inkBot(.title3, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("file.transfer.name")
                if let bytes {
                    Text(ByteCountFormatStyle(style: .file).format(bytes))
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityIdentifier("file.transfer.size")
                }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: InkBotSpacing.itemGap) {
            HStack(spacing: InkBotSpace.s8) {
                if busy {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else if button != nil, status != String(localized: "Cancelled") {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Color.inkBotOrange).accessibilityHidden(true)
                }
                Text(status ?? String(localized: "Unable to preview"))
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("file.status")
            }
            if let button, let action {
                Button(action: action) {
                    Text(button).frame(minHeight: dp(44)).padding(.horizontal, InkBotSpace.s12)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("file.action")
            } else if canExport {
                Button { output(true) } label: {
                    Text("Save to Files").font(Font.inkBot(.body, weight: .semibold))
                        .foregroundStyle(Color(uiColor: ChatPalette.onTintFill))
                        .padding(.horizontal, InkBotSpace.s24)
                        .padding(.vertical, InkBotSpace.s12)
                        .frame(minWidth: dp(200), minHeight: dp(48))
                        .background(Color(uiColor: ChatPalette.tintFill), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("file.save")
                if !transferOnly {
                    Button { output(false) } label: {
                        Text("Share").font(Font.inkBot(.body, weight: .medium))
                            .frame(minWidth: dp(88), minHeight: dp(44))
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("file.share")
                }
            }
        }
    }
}
