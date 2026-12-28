import UIKit

/// Small folded-paper marks for the space. Only the bounded extension is cached,
/// never the full file name, path or a user-defined title.
@MainActor enum InkSpaceFileArt {
    private static let cache: NSCache<NSString, UIImage> = {
        let result = NSCache<NSString, UIImage>()
        result.countLimit = 64
        return result
    }()

    static func image(for name: String) -> UIImage? {
        let kind = MediaKinds.kind(ofName: name)
        let label = MediaKinds.iconLabel(kind, fileName: name)
        let key = label as NSString
        if let image = cache.object(forKey: key) { return image }
        let colors: (UInt32, UInt32) = switch kind {
        case .pdf, .slides: (0xff9286, 0xe44249)
        case .archive, .app: (0xf8bf5d, 0xd9760c)
        case .table: (0x56d7a2, 0x06895f)
        case .image, .video, .audio: (0xbc9afa, 0x7644d9)
        case .code, .web: (0x51d8e2, 0x087f9a)
        default: (0x66bdfc, 0x2077f3)
        }
        let stops = [UIColor(hex: colors.0).cgColor, UIColor(hex: colors.1).cgColor]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: stops as CFArray,
                                        locations: nil) else { return MediaKinds.icon(kind, fileName: name) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36)).image { renderer in
            let context = renderer.cgContext
            let page = CGRect(x: 3, y: 0, width: 30, height: 36)
            UIBezierPath(roundedRect: page, cornerRadius: 6).addClip()
            context.move(to: CGPoint(x: 3, y: 0))
            context.addLine(to: CGPoint(x: 23, y: 0))
            context.addLine(to: CGPoint(x: 33, y: 10))
            context.addLine(to: CGPoint(x: 33, y: 36))
            context.addLine(to: CGPoint(x: 3, y: 36))
            context.closePath()
            context.clip()
            context.drawLinearGradient(gradient, start: CGPoint(x: 6, y: 0), end: CGPoint(x: 30, y: 36),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            let fold = UIBezierPath(roundedRect: CGRect(x: 23, y: 0, width: 10, height: 10),
                                    byRoundingCorners: .bottomLeft, cornerRadii: CGSize(width: 3, height: 3))
            UIColor(white: 1, alpha: 0.56).setFill()
            fold.fill()
            let mark = NSAttributedString(string: label.uppercased(), attributes: [
                .font: InkBotFont.scaled(10, weight: .bold, like: .caption2, cap: 10, design: .rounded),
                .foregroundColor: UIColor(white: 1, alpha: 1)
            ])
            let size = mark.size()
            let scale = min(1, 26 / max(1, size.width))
            context.translateBy(x: 18, y: 25)
            context.scaleBy(x: scale, y: scale)
            mark.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        }.withRenderingMode(.alwaysOriginal)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// A read-only view of one agent's files. The library may currently be filtered to
/// a different agent, so never change its scope or take over its onChange callback.
@MainActor final class InkSpaceFiles {
    private weak var app: AppModel?
    private weak var host: UIViewController?
    weak var space: InkAgentSpaceController?
    private let accountID: String?
    private let profile: String
    private var store: ArtifactsStore?
    private var loading: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var onChange: (() -> Void)?
    private var items: [InkSpaceItem] = []

    var isLoading: Bool { loading != nil || store?.refreshing == true }
    private(set) var problem: String?

    init(app: AppModel, screen: ChatViewController) {
        self.app = app
        host = screen
        accountID = (screen.session as? LiveChatSession)?.account.id ?? app.account?.id
        profile = Self.owner(screen.session.profile)
    }

    init(app: AppModel, bot: Bot, from host: UIViewController) {
        self.app = app
        self.host = host
        accountID = app.account?.id
        profile = Self.owner(bot.id)
    }

    private static func owner(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "default" }
        return id
    }

    private var current: Bool {
        guard let accountID, let app, let host, app.account?.id == accountID else { return false }
        if let chat = host as? ChatViewController { return Self.owner(chat.session.profile) == profile }
        return true
    }

    func start(onChange: @escaping () -> Void) {
        let started = self.onChange != nil
        self.onChange = onChange
        guard !started, current, let accountID, let host, let app else { return }
        let hidden = ArtifactHidden.of(accountId: accountID)
        let pins = ArtifactPins.of(accountId: accountID)
        for (event, sender) in [(ArtifactHidden.didChange, hidden as AnyObject), (ArtifactPins.didChange, pins as AnyObject)] {
            observers.append(NotificationCenter.default.addObserver(forName: event, object: sender, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild() }
            })
        }

        // Keep showing files already in the conversation even without a library endpoint.
        let tabs = host.tabBarController as? MainTabController ?? MainTabController.current(for: app)
        guard let library = tabs?.pages?.artifactsStore, library.account.id == accountID,
              library.client === app.client, profile != "all" else {
            rebuild()
            return
        }
        loading = Task { [weak self] in
            await library.index.ready()
            guard !Task.isCancelled, let self, self.current else { return }
            let prefix = ArtifactIndex.key(profile: self.profile, id: "")
            let scoped = ArtifactsStore(client: library.client, account: library.account, directory: nil,
                                        scope: self.profile, hidden: hidden)
            scoped.index.seed(library.index.entries.filter { $0.key.hasPrefix(prefix) })
            scoped.prepare()
            self.store = scoped
            self.loading = nil
            scoped.onChange = { [weak self] in self?.rebuild() }
            self.rebuild()
            let recent = library.lastPass.map { Date().timeIntervalSince($0) < ArtifactsStore.staleAfter } ?? false
            let covered = library.scope == self.profile || library.scope == "all"
            if self.current, self.store === scoped, self.app?.connection == .ready,
               !(covered && recent && library.loadError == nil && !scoped.index.entries.isEmpty) {
                scoped.pageShown()
            }
        }
        rebuild()
    }

    func stop() {
        loading?.cancel()
        loading = nil
        store?.onChange = nil
        store?.reset()
        store = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        onChange = nil
        problem = nil
        items.removeAll()
    }

    isolated deinit { stop() }

    func refresh() {
        guard current, !isLoading else { return }
        if let store { store.refresh(explicit: true) }
        else { rebuild() }
    }

    func rows(filter: String = "") -> [InkSpaceItem] {
        guard current else { return [] }
        return Self.matching(items, query: filter)
    }

    static func matching(_ items: [InkSpaceItem], query: String) -> [InkSpaceItem] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return items }
        return items.filter { row in
            guard let name = row.fileName else { return true } // Keep the full library reachable.
            return row.title.localizedCaseInsensitiveContains(text) || name.localizedCaseInsensitiveContains(text)
        }
    }

    // Read the attachment cards that the conversation already rendered. This includes
    // replies delivered after the last library pass, with no new history request.
    private func chatFiles(_ screen: ChatViewController, accountID: String, recentOnly: Bool = false) -> [ArtifactRecord] {
        var result: [ArtifactRecord] = []
        for row in screen.rows.suffix(recentOnly ? 48 : screen.rows.count) {
            guard case .bubble(let bubble) = row.kind, !bubble.mine, !bubble.streaming else { continue }
            for file in bubble.files {
                guard let scope = file.context ?? bubble.mediaContext ?? screen.mediaContext,
                      scope.accountId == accountID, Self.owner(scope.profile) == profile,
                      file.attachment.kind == .file, let path = file.attachment.gatewayPath, !path.isEmpty else { continue }
                var record = PinActions.record(path: path, name: file.attachment.name, kind: .file, context: scope,
                                               sessionId: scope.storedSessionId, sessionTitle: screen.session.title)
                record.timestamp = ((bubble.spokenTime ?? bubble.time)?.timeIntervalSince1970 ?? 0) * 1000
                result.append(record)
            }
        }
        return result
    }

    /// The timeline uses only previously rendered files and already indexed results.
    /// Opening it does not fetch a transcript, start an index pass or change the library's scope.
    func recentActivity() -> [(Date, InkSpaceItem)] {
        guard current, let accountID, let app, let host else { return [] }
        let hidden = ArtifactHidden.of(accountId: accountID)
        let tabs = host.tabBarController as? MainTabController ?? MainTabController.current(for: app)
        var records = (host as? ChatViewController).map { chatFiles($0, accountID: accountID, recentOnly: true) } ?? []
        if let library = store ?? tabs?.pages?.artifactsStore,
           library.account.id == accountID, library.client === app.client {
            records += library.artifacts.prefix(100)
        }
        let available = records.filter { Self.owner($0.profile) == profile && $0.kind != .link
            && $0.timestamp.isFinite && $0.timestamp > 0 && ArtifactFiles.isGatewayFile($0) && !hidden.isHidden($0) }
        return ArtifactCollector.unique(available).prefix(16).compactMap { record in
            let pin = ArtifactPin(record)
            guard let path = pin.gatewayPath, !path.isEmpty else { return nil }
            let name = MediaStore.fileName(record.label, path: path)
            let date = Date(timeIntervalSince1970: record.timestamp / 1000)
            let item = InkSpaceItem(section: "", title: name, detail: String(localized: "File"), meta: ListTime.string(date),
                                    icon: "doc.text", fileName: name, artKey: pin.id, id: "activity.file") { [weak self] in
                guard let self, current, let app = self.app, let space = self.space, !hidden.isHidden(record) else { return }
                Self.open(record, name: name, path: path, in: space, app: app)
            }
            return (date, item)
        }
    }

    private func rebuild() {
        guard current, let accountID, let host, let app else { return }
        let hidden = ArtifactHidden.of(accountId: accountID)
        let pinned = ArtifactPins.of(accountId: accountID).pins.filter { $0.profile == profile && !hidden.isHidden($0) }
        let local = (host as? ChatViewController).map { chatFiles($0, accountID: accountID) } ?? []
        let records = local + (store?.artifacts ?? []) + pinned.map(\.record)
        let pinnedTitles = Dictionary(pinned.map { ($0.id, $0.title ?? "") }, uniquingKeysWith: { a, _ in a })
        let candidates = records.filter {
            Self.owner($0.profile) == profile && $0.kind != .link && ArtifactFiles.isGatewayFile($0) &&
                !$0.value.isEmpty && $0.timestamp.isFinite && !hidden.isHidden($0)
        }
        let visible = ArtifactCollector.unique(candidates)
        let limit = store == nil ? visible.count : 50
        var common: [InkSpaceItem] = [], favorites: [InkSpaceItem] = []
        for record in visible {
            if common.count >= limit && favorites.count >= pinned.count { break }
            let pin = ArtifactPin(record)
            guard let path = pin.gatewayPath, !path.isEmpty else { continue }
            let savedTitle = pinnedTitles[pin.id]
            let isPinned = savedTitle != nil
            guard isPinned || common.count < limit else { continue }
            let name = MediaStore.fileName(record.label, path: path)
            let title = savedTitle.flatMap { $0.isEmpty ? nil : $0 } ?? name
            let source = store?.displayTitle(record) ?? record.sessionTitle
            let detail = title == name ? source : name
            let index = common.count + favorites.count
            let item = InkSpaceItem(section: "", title: title, detail: detail.isEmpty || detail == title ? nil : detail,
                                    icon: "doc.text", fileName: name, artKey: pin.id, id: "inkbot.space.file.\(index)") { [weak host, weak app, weak space, profile] in
                guard let host, let space, let app, app.account?.id == accountID, !hidden.isHidden(record) else { return }
                if let chat = host as? ChatViewController, Self.owner(chat.session.profile) != profile { return }
                Self.open(record, name: name, path: path, in: space, app: app)
            }
            if isPinned { favorites.append(item) } else { common.append(item) }
        }
        items = favorites + common
        if visible.count > items.count, store != nil {
            let title = String(localized: "All Artifacts")
            items.append(InkSpaceItem(section: "", title: title, icon: "folder",
                                      id: "inkbot.space.files.all") { [weak app, weak host, weak space, profile] in
                guard let app, let host, let space, app.account?.id == accountID else { return }
                let tabs = host.tabBarController as? MainTabController ?? MainTabController.current(for: app)
                guard let pages = tabs?.pages, pages.account?.id == accountID,
                      let list = pages.makeBotArtifacts(profile: profile) else { return }
                let navigation = MenusSheet.wrap(list, title: title)
                navigation.sheetPresentationController?.selectedDetentIdentifier = .large
                space.present(navigation, animated: !InkBotMotion.reduced)
            })
        }
        problem = store?.loadError == nil || !items.isEmpty ? nil : String(localized: "Couldn’t Refresh")
        onChange?()
    }

    private static func open(_ record: ArtifactRecord, name: String, path: String,
                             in space: InkAgentSpaceController, app: AppModel) {
        guard let account = app.account, let client = app.client, client.account.id == account.id else { return }
        let profile = owner(record.profile)
        let scope = MediaContext(accountId: account.id, profile: profile, storedSessionId: record.sessionId)
        let valid = { [weak app] in app?.account?.id == account.id && app?.client === client }
        let stream = client is GatewayFileTransfers
        let page = InkFilePage(name: name, origin: record.sessionTitle) {
            guard valid() else { throw CancellationError() }
            if stream {
                return try await MediaLoader.shared.artifactFile(record, name: name, context: scope,
                    progressKey: FilePreviewPresenter.progressKey(path))
            }
            let data = try await ArtifactFiles.download(client, record)
            try Task.checkCancellation()
            guard valid() else { throw CancellationError() }
            let url = ArtifactFiles.previewURL(account: account, record: record)
            try await ArtifactFiles.save(data, to: url)
            return url
        }
        page.valid = valid
        if stream { page.gateway = (path, scope) }
        page.measure(ChatWorkspace(client: client, profile: profile), path: path, session: record.sessionId)
        page.show(from: space)
    }
}
