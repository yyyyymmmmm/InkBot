// Bot Info › Artifacts (tester, 2026-10-31: "if the Bot's menu could show its artifacts like iMessage shows
// links/attachments"), as iMessage's details list a chat's photos, links and documents: the bot's newest pages and
// pictures as a grid of small pictures, its newest files and links as rows, and All Artifacts, which opens Artifacts
// for this bot alone inside the sheet. Read from the Artifacts index already kept on the device (no transcript is read
// to draw it); All Artifacts reads the chats that changed since.
// [tabs] 2026-11-01: its own tab (Bot Info was "getting really busy"), so the strip became a grid, and the bot's pins
// lead it.

import SwiftUI
import UIKit

@MainActor @Observable
final class BotArtifactsModel {
    let profile: String
    private(set) var records: [ArtifactRecord] = []
    private(set) var loaded = false
    /// Bumped when a picture lands.
    private(set) var tick = 0
    /// [tabs] The bot's pins, in library order.
    private(set) var pinned: [ArtifactPin] = []
    @ObservationIgnored private let previews: ArtifactPreviews
    @ObservationIgnored private var requestedPages: Set<String> = []
    @ObservationIgnored private let lastCopies = NSMapTable<NSString, UIImage>.strongToWeakObjects()
    @ObservationIgnored private let store: ArtifactsStore
    @ObservationIgnored private let pins: ArtifactPins
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var pinsObserver: NSObjectProtocol?
    @ObservationIgnored private var hiddenObserver: NSObjectProtocol?
    private var hidden: ArtifactHidden { store.hidden }

    init(store: ArtifactsStore, profile: String) {
        self.store = store
        self.profile = profile
        pins = ArtifactPins.of(accountId: store.account.id)
        previews = ArtifactPreviews(client: store.client, account: store.account)
        previews.onUpdate = { [weak self] _ in self?.tick += 1 }
        readPins()
        pinsObserver = NotificationCenter.default.addObserver(forName: ArtifactPins.didChange, object: pins, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPins() }
        }
        // Removed in Artifacts (or See All): gone here too.
        hiddenObserver = NotificationCenter.default.addObserver(forName: ArtifactHidden.didChange, object: store.hidden, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.readPins()
                self.records = self.hidden.visible(self.records)
            }
        }
    }

    isolated deinit {
        if let pinsObserver { NotificationCenter.default.removeObserver(pinsObserver) }
        if let hiddenObserver { NotificationCenter.default.removeObserver(hiddenObserver) }
    }

    private func readPins() { pinned = hidden.visible(pins.pins).filter { $0.profile == profile } }

    /// A pinned file can have a custom display name.
    var pinNames: [String: String] {
        Dictionary(pinned.map { ($0.record.id, pins.name($0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// The pages and pictures for the grid, newest first (three rows of three).
    /// An icon-sized picture already seen (`ArtifactThumbs.isTiny`) is left out.
    var visual: [ArtifactRecord] {
        Array(unpinned.filter { ($0.kind == .image && !ArtifactThumbs.shared.isTiny(store.account, $0.id)) || Self.isPage($0) }.prefix(9))
    }
    /// The newest files and links.
    var others: [ArtifactRecord] { Array(unpinned.filter { $0.kind != .image && !Self.isPage($0) }.prefix(5)) }

    /// Show each artifact once, even when it is pinned.
    private var unpinned: [ArtifactRecord] {
        let pinnedIDs = Set(pinned.map(\.id))
        return records.filter { !pinnedIDs.contains(ArtifactPin.key(profile: $0.profile, value: $0.value)) }
    }

    static func isPage(_ record: ArtifactRecord) -> Bool {
        record.kind == .file && ["html", "htm"].contains(ArtifactFiles.fileExtension(record.value))
    }

    func load() {
        guard !asked else { return }
        asked = true
        store.refreshJobNames()   // a cron run's row says its job's current name, as the library does
        Task { [weak self] in
            guard let self else { return }
            await self.store.index.ready()
            let mine = self.store.index.entries.values.flatMap(\.artifacts).filter { ($0.profile ?? "default") == self.profile }
            self.records = self.hidden.visible(ArtifactCollector.unique(mine)).filter { !self.store.unavailable.contains($0.id) }
            self.loaded = true
            AppLog.trace("pages", "bot info artifacts: \(self.records.count) for one bot")
        }
    }

    func displayTitle(_ record: ArtifactRecord) -> String { store.displayTitle(record) }

    func context(_ pin: ArtifactPin) -> MediaContext {
        MediaContext(accountId: store.account.id, profile: pin.profile, storedSessionId: pin.sessionId)
    }

    func picture(_ record: ArtifactRecord, dark: Bool, highContrast: Bool = false) -> UIImage? {
        _ = tick
        if record.kind == .image {
            previews.request(record, pixels: 360)
            if case .image(let image) = previews.state(record) { return image }
            return nil
        }
        guard Self.isPage(record) else { return nil }
        let pin = ArtifactPin(record)
        guard let path = pin.gatewayPath else { return nil }
        Theme.touch()
        let snapshots = PageSnapshots.shared
        let scope = context(pin)
        let traits = PageSnapshots.traits(dark: dark, highContrast: highContrast)
        if let image = snapshots.cached(path: path, context: scope, traits: traits) { return image }
        let key = snapshots.key(path: path, context: scope, traits: traits)
        guard requestedPages.insert(key).inserted else { return lastCopies.object(forKey: key as NSString) }
        snapshots.picture(path: path, name: pin.label, context: scope, traits: traits) { [weak self] image in
            guard let self, let image else { return }
            // An offline result can be a previous generation. Display it without starting another read on every redraw.
            if snapshots.cached(path: path, context: scope, traits: traits) == nil {
                self.lastCopies.setObject(image, forKey: key as NSString)
            } else {
                self.requestedPages.remove(key)
            }
            self.tick += 1
        }
        return nil
    }
}

/// The Artifacts tab in Bot Info: Pinned (the bot's pins), Pages & Pictures, Files & Links, then All Artifacts.
struct BotArtifactsSection: View {
    var model: BotArtifactsModel
    var botName: String
    var open: (ArtifactRecord) -> Void
    var seeAll: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Three across a phone's sheet (two at the accessibility sizes), more where the sheet is wider.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? dp(140) : dp(92), maximum: 160), spacing: dp(10), alignment: .top)]
    }

    var body: some View {
        Group {
            if model.loaded && model.records.isEmpty && model.pinned.isEmpty {
                Section {
                    Button(action: seeAll) {
                        HStack {
                            VStack(alignment: .leading, spacing: dp(2)) {
                                Text("Artifacts").foregroundStyle(Color.inkBotLabel)
                                Text("Pages, pictures, files and links from \(botName)’s chats")
                                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                            }
                            Spacer(minLength: 8)
                            SettingsChevron()
                        }
                        .padding(.vertical, dp(4))
                    }
                    .accessibilityIdentifier("bot-info.artifacts.find")
                }
            } else {
                if !model.pinned.isEmpty {
                    Section {
                        grid(model.pinned.map(\.record), names: model.pinNames, identifier: "bot-info.pin-tile")
                    } header: { InkBotSectionLabel { Text("Pinned") } }
                }
                if !model.visual.isEmpty {
                    Section {
                        grid(model.visual, identifier: "bot-info.artifact-tile")
                    } header: { InkBotSectionLabel { Text("Pages & Pictures") } }
                }
                if !model.others.isEmpty {
                    Section {
                        ForEach(model.others, id: \.id) { record in
                            Button { open(record) } label: { row(record) }
                                .accessibilityIdentifier("bot-info.artifact-row")
                        }
                    } header: { InkBotSectionLabel { Text("Files & Links") } }
                }
                Section {
                    if model.loaded {
                        Button(action: seeAll) {
                            HStack {
                                Text("All Artifacts").foregroundStyle(Color.inkBotLabel)
                                Spacer(minLength: 8)
                                Text("\(model.records.count)").foregroundStyle(Color.inkBotLabel2).monospacedDigit()
                                SettingsChevron()
                            }
                        }
                        .accessibilityIdentifier("bot-info.artifacts.all")
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, dp(8))
                    }
                }
            }
        }
        .onAppear { model.load() }
    }

    private func grid(_ records: [ArtifactRecord], names: [String: String] = [:], identifier: String) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: dp(12)) {
            ForEach(records, id: \.id) { record in
                let name = names[record.id] ?? record.label
                Button { open(record) } label: { thumbnail(record, name: name) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(Self.kindWord(record)), \(name)")
                    .accessibilityIdentifier(identifier)
            }
        }
        .padding(.horizontal, dp(16))
        .padding(.vertical, dp(12))
        .listRowInsets(EdgeInsets())
    }

    private static func kindWord(_ record: ArtifactRecord) -> String {
        BotArtifactsModel.isPage(record) ? "Page" : record.kind == .image ? "Image" : record.kind == .link ? "Link" : "File"
    }

    private func thumbnail(_ record: ArtifactRecord, name: String) -> some View {
        let picture = model.picture(record, dark: scheme == .dark, highContrast: contrast == .increased)
        let page = BotArtifactsModel.isPage(record)
        let shape = RoundedRectangle(cornerRadius: InkBotShape.radius(10, .card), style: .continuous)
        return VStack(alignment: .leading, spacing: dp(6)) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Rectangle().fill(Color.inkBotFill3)
                        .overlay {
                            if let picture {
                                if page {
                                    Image(uiImage: picture).resizable().scaledToFit().padding(4)
                                } else {
                                    Image(uiImage: picture).resizable().scaledToFill()
                                }
                            } else {
                                Image(systemName: ArtifactRowView.glyph(record))
                                    .inkBotSymbolFont(20, weight: .light, cap: 30).foregroundStyle(Color.inkBotLabel3)
                            }
                        }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.inkBotStroke, lineWidth: InkBotShape.line(Theme.isDesktop ? 1 : 0.5)) }
                .overlay(alignment: .bottomLeading) {
                    if page {
                        Image(systemName: "safari").inkBotSymbolFont(DeviceWord.isMac ? MacGlyph.closeSize : 10, weight: .semibold, cap: DeviceWord.isMac ? 20 : 14).foregroundStyle(.white)
                            .padding(dp(4)).background(Circle().fill(Color.black.opacity(0.4))).padding(dp(6))
                    }
                }
            // The name stops growing at the largest standard size (VoiceOver reads it whole).
            Text(name)
                .font(typeSize.isAccessibilitySize ? Font(InkBotFont.style(.caption2, cap: 15) as CTFont) : Font.inkBot(.caption2))
                .foregroundStyle(Color.inkBotLabel2)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func row(_ record: ArtifactRecord) -> some View {
        HStack(spacing: dp(12)) {
            Image(systemName: ArtifactRowView.glyph(record))
                .inkBotSymbolFont(15, cap: 22)
                .foregroundStyle(Color.inkBotTint)
                .frame(width: dp(32), height: dp(32))
                .background(RoundedRectangle(cornerRadius: InkBotShape.radius(8, .card), style: .continuous).fill(Color.inkBotFill3))
            VStack(alignment: .leading, spacing: 1) {
                Text(record.label).foregroundStyle(Color.inkBotLabel).lineLimit(1).truncationMode(.middle)
                Text(ArtifactListWords.subtitle(sessionTitle: model.displayTitle(record), timestamp: record.timestamp))
                    .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

extension PagesTabs {
    /// Bot Info › Artifacts, for the signed-in gateway (none in previews and tests without one).
    func botArtifactsSection(_ bot: Bot, host: UIViewController) -> AnyView? {
        guard let store = artifactsStore else { return nil }
        let model = BotArtifactsModel(store: store, profile: bot.id)
        return AnyView(BotArtifactsSection(model: model, botName: bot.name, open: { [weak self, weak host] record in
            guard let self, let host else { return }
            self.openBotArtifact(record, model: model, from: host)
        }, seeAll: { [weak self, weak host] in
            guard let self, let navigation = host?.navigationController, let page = self.makeBotArtifacts(profile: bot.id) else { return }
            PagesHaptics.selection()
            navigation.pushViewController(page, animated: true)
        }))
    }

    /// A page live, a picture or file as the chat opens it, a link in the browser; a relative path (resolved against
    /// its chat's folder) goes through the bot's Artifacts page.
    private func openBotArtifact(_ record: ArtifactRecord, model: BotArtifactsModel, from host: UIViewController) {
        if record.kind == .link || ArtifactFiles.opening(record) == .link {
            if let url = URL(string: record.value) { LinkOpener.openOutside(url) }
            return
        }
        let pin = ArtifactPin(record)
        if let path = pin.gatewayPath, path.hasPrefix("/") || path.hasPrefix("~") {
            AppLog.trace("pages", "bot info artifact opened (\(record.kind.rawValue))")
            FilePreviewPresenter.shared.open(path: path, name: record.label, context: model.context(pin), from: host, row: nil)
            return
        }
        guard let navigation = host.navigationController, let page = makeBotArtifacts(profile: model.profile) else { return }
        navigation.pushViewController(page, animated: true)
        page.loadViewIfNeeded()
        page.open(record)
    }

    /// Artifacts for one bot, pushed inside Bot Info: its own store, starting from the shared index's entries for the
    /// bot (in memory: it never writes the shared file). Show in Chat closes the sheet and opens the chat behind it.
    func makeBotArtifacts(profile: String) -> ArtifactsViewController? {
        guard let main = artifactsStore, let scope, let services else { return nil }
        let store = ArtifactsStore(client: main.client, account: main.account, directory: nil, scope: profile)
        store.profilesProvider = main.profilesProvider
        store.displayName = main.displayName
        let prefix = ArtifactIndex.key(profile: profile, id: "")
        store.index.seed(main.index.entries.filter { $0.key.hasPrefix(prefix) })
        let page = ArtifactsViewController(store: store, scope: scope, services: services, fixedProfile: profile, makeChat: makeChat)
        page.navigationItem.largeTitleDisplayMode = .never
        page.showInChatOverride = { [weak page] record in
            guard let sheet = page?.navigationController else { return }
            let session = SessionSummary(id: record.sessionId, profile: record.profile ?? "default", title: record.sessionTitle,
                                         preview: nil, lastActive: nil, source: nil, unread: false, isRunning: false)
            sheet.dismiss(animated: true) {
                BotExtras.botsList()?.push(services.chat(for: session))
            }
        }
        return page
    }
}

#if DEBUG
extension PagesTabs {
    /// Capture the library with pinned items and the bot info tabs.
    func debugPinsTour(root: MainTabController, shoot: (String) async -> Void) async {
        guard let store = artifactsStore, let stack = more?.navigationController else { return }
        root.select(.more)
        stack.pushViewController(makeArtifacts(), animated: false)
        await store.index.ready()
        try? await Task.sleep(for: .seconds(5))
        let pins = ArtifactPins.of(accountId: store.account.id)
        let newest = ArtifactCollector.unique(store.index.entries.values.flatMap(\.artifacts)).sorted { $0.timestamp > $1.timestamp }
        let visual = newest.filter { $0.kind == .image || BotArtifactsModel.isPage($0) }
        for record in (visual + newest).prefix(6) where !pins.isPinned(record) { _ = pins.toggle(record) }
        try? await Task.sleep(for: .seconds(5))
        await shoot("pins-shelf")
        guard let bot = root.services.bots.first(where: { $0.id == "deploys" }) ?? root.services.bots.first else {
            AppLog.trace("pages", "pins tour: no bot"); return
        }
        for tab in BotInfoTab.allCases {
            BotInfoSheet.present(bot: bot, from: root.view.window?.rootViewController ?? root, services: root.services, tab: tab)
            try? await Task.sleep(for: .seconds(tab == .artifacts ? 6 : 4))
            await shoot("pins-bot-info-\(tab.rawValue)")
            // The rest of a long tab, a sheet's height at a time.
            var top = root.view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            func scroller(_ view: UIView) -> UIScrollView? {
                if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
                return view.subviews.lazy.compactMap(scroller).first
            }
            if let sheet = top?.view, let scroll = scroller(sheet) {
                for page in 1...3 {
                    let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                    if scroll.contentOffset.y >= bottom - 1 { break }
                    scroll.setContentOffset(CGPoint(x: 0, y: min(bottom, scroll.contentOffset.y + scroll.bounds.height * 0.8)), animated: false)
                    try? await Task.sleep(for: .seconds(2))
                    await shoot("pins-bot-info-\(tab.rawValue)-\(page)")
                }
            }
            top?.dismiss(animated: false)
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
#endif

/// Installs the group once; it reads the signed-in gateway's pages each time Bot Info draws.
@MainActor
enum BotArtifactsHook {
    static weak var pages: PagesTabs?
    private static var installed = false

    static func attach(_ pages: PagesTabs) {
        self.pages = pages
        guard !installed else { return }
        installed = true
        // [tabs] Bot Info's Artifacts tab.
        BotInfoHooks.artifacts = { bot, host in Self.pages?.botArtifactsSection(bot, host: host) }
    }
}
