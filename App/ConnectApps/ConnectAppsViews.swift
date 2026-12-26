// Connect Apps (docs/spec/3x-capabilities.md §10.1, §10.4–§10.9): the sheet, key setup, Home, Bots, an app's page and
// the account menu. Real app logos (logos.composio.dev) are the rule; a monogram tile is the failure fallback only.

import SwiftUI
import UIKit

@MainActor enum ConnectAppsScreens {
    /// More › Composio pushes this on More's own stack (DECISION: a pushed page instead of a second sheet over the
    /// tab, so the sign-in sheet and the chat hand-off have one presenter; the content is the spec's).
    static func makeRoot(services: any AppServices) -> UIViewController { ConnectAppsController(services: services) }
}

final class ConnectAppsController: UIHostingController<InkBotScaledRoot<ConnectAppsRootView>> {
    let model: ComposioModel

    init(services: any AppServices) {
        model = ComposioModel(services: services)
        super.init(rootView: InkBotScaledRoot(ConnectAppsRootView(model: model)))
        title = "Composio"   // [connect-find] owner 2026-11-11: the page is named as the row that opens it
        navigationItem.largeTitleDisplayMode = .never
        model.presenter = self
        rootView.push = { [weak self] controller in
            controller.navigationItem.largeTitleDisplayMode = .never
            self?.navigationController?.pushViewController(controller, animated: true)
        }
        installMenu()
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // [Mac AAA 2026-11-16] The page's own colour behind it from the first frame: the Mac's bar takes the colour of
        // what it finds under it (`MacWindow.pageBar`), and while the page was still loading that was the hosting
        // view's plain background, so Composio's bar was a lighter band over the grouped page.
        view.backgroundColor = InkBotPalette.groupedPage
        Task { await model.start() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if model.phase == .ready { Task { await model.loadHome() } }
    }

    /// §10.9: the Composio account menu, built when it opens so the hint is current.
    private func installMenu() {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            MainActor.assumeIsolated { done(self?.menuItems() ?? []) }
        }])
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: menu)
        item.accessibilityLabel = String(localized: "Account Options")
        item.accessibilityIdentifier = "connect-apps.account"
        navigationItem.rightBarButtonItem = item
    }

    private func menuItems() -> [UIMenuElement] {
        guard model.phase == .ready else {
            return [UIAction(title: String(localized: "Open Composio"), image: UIImage(systemName: "safari")) { _ in
                LinkOpener.openOutside(URL(string: "https://platform.composio.dev")!)
            }]
        }
        let status = model.keys.status()
        let keyTitle = status.hint.isEmpty ? String(localized: "Composio Key Saved") : String(localized: "Composio Key · •••• \(status.hint)")
        let key = UIAction(title: keyTitle,
                           image: UIImage(systemName: "key"), attributes: .disabled) { _ in }
        let open = UIAction(title: String(localized: "Open Composio"), image: UIImage(systemName: "safari")) { _ in
            LinkOpener.openOutside(URL(string: "https://platform.composio.dev")!)
        }
        let remove = UIAction(title: String(localized: "Remove Composio"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            TextPrompt.confirm(title: String(localized: "Remove Composio?"),
                               message: String(localized: "Your bots lose these apps, and this \(DeviceWord.name) forgets the key. Connected accounts stay in your Composio project."),
                               action: String(localized: "Remove"), style: .actionSheet, from: self) {
                Task {
                    _ = await self.model.remove()
                    self.navigationController?.popToViewController(self, animated: true)
                }
            }
        }
        return [key, open, UIMenu(options: .displayInline, children: [remove])]
    }
}

struct ConnectAppsRootView: View {
    @Bindable var model: ComposioModel
    var push: (UIViewController) -> Void = { _ in }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                VStack(spacing: dp(12)) { ProgressView(); Text("Loading…").foregroundStyle(Color.inkBotLabel2) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .setup:
                ConnectAppsSetupView(model: model)
            case .ready:
                ConnectAppsHomeView(model: model, push: push)
            case .failed(let reason):
                // The real reason as the body, as on the other More pages; the connection advice only for a network
                // failure (ComposioModel.start) (UX study #103).
                MoreErrorState(title: String(localized: "Couldn’t Load Composio"), reason: reason) { Task { await model.start() } }
            }
        }
        .background(Color.inkBotGroupedPage)
    }
}

// MARK: - Logos

@MainActor final class ComposioLogoStore {
    static let shared = ComposioLogoStore()
    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    init() { cache.countLimit = 64 }

    /// https on logos.composio.dev or the toolkit's own https logo host (DEBUG: the stand-in's loopback base). No key header, ever.
    nonisolated static func url(slug: String, logo: String) -> URL? {
        #if DEBUG
        let base = ComposioClient.base
        if base != ComposioClient.productionBase {
            return URL(string: "/__mock/logo/\(slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")", relativeTo: base)?.absoluteURL
        }
        #endif
        if let url = URL(string: logo), url.scheme == "https", url.host != nil, url.user == nil { return url }
        return URL(string: "https://logos.composio.dev/api/\(slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")")
    }

    func image(slug: String, logo: String) async -> UIImage? {
        if let hit = cache.object(forKey: slug as NSString) { return hit }
        guard let url = Self.url(slug: slug, logo: logo), let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 256 * 1024,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().hasPrefix("image/"),
              let image = await SVGLogo.decode(data) else { return nil }
        cache.setObject(image, forKey: slug as NSString)
        return image
    }
}

struct AppLogo: View {
    let slug: String
    let name: String
    var logo = ""
    var size: CGFloat = 34
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(size * 0.12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.24))
            } else {
                Text(String(name.prefix(1)).uppercased()).font(Font.inkBotSystem(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color.inkBotTint, in: RoundedRectangle(cornerRadius: size * 0.24))
            }
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size * 0.24).strokeBorder(Color.inkBotFill3, lineWidth: InkBotShape.line(0.5)))
        .accessibilityHidden(true)
        .task(id: slug) { image = await ComposioLogoStore.shared.image(slug: slug, logo: logo) }
    }
}

struct ConnectNotice: View {
    let notice: ComposioModel.Notice
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(10)) {
            Image(systemName: notice.isError ? "exclamationmark.circle.fill" : "info.circle.fill").foregroundStyle(notice.isError ? Color.red : Color.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(notice.title).font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                Text(notice.message).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, dp(4))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Setup (§10.4)

struct ConnectAppsSetupView: View {
    @Bindable var model: ComposioModel
    @State private var key = ""
    @State private var pasteNotice: ComposioModel.Notice?
    /// The last try was Use the Key on Your Gateway: what it ran into shows under that button, not by the key field
    /// further down (out of view on a phone).
    @State private var triedGatewayKey = false

    var body: some View {
        InkBotSettingsList {
            Section {
                VStack(spacing: dp(12)) {
                    HStack(spacing: dp(10)) {
                        ForEach(ComposioCatalog.hero, id: \.self) { AppLogo(slug: $0, name: $0, size: dp(48)) }
                    }
                    Text("Let Your Bots Use Your Apps").font(Font.inkBot(.title2, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.center)
                    // [connect-find] Owner 2026-11-11: say first that a Composio API key is all this takes.
                    Text(Self.blurb)
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, dp(12))
                .listRowBackground(Color.clear)
            }
            // The one-tap way when the gateway already has a key, ahead of the field for another one (UX study #104).
            if model.gatewayKeyProfile != nil {
                Section {
                    Button { triedGatewayKey = true; pasteNotice = nil; model.setUp(typed: nil) } label: {
                        Text(model.settingUp ? String(localized: "Setting Up…") : String(localized: "Use the Key on Your Gateway")).font(Font.inkBot(.body, weight: .semibold))
                            .frame(maxWidth: DeviceWord.isMac ? nil : .infinity, minHeight: DeviceWord.isMac ? nil : 30)
                    }
                    .inkBotProminentButtonStyle()
                    .frame(maxWidth: .infinity)   // [macpass-settings2] on the Mac a push button at its own width, centred under the app
                    .disabled(model.settingUp)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .inkBotDesktopBareRow()
                    .accessibilityIdentifier("connect-apps.use-gateway-key")
                } footer: { InkBotSectionFooter {
                    Text("Your gateway already has a Composio key. To use a different one, paste it below.")
                } }
                if triedGatewayKey, let notice = model.setupNotice {
                    Section { ConnectNotice(notice: notice).accessibilityIdentifier("connect-apps.notice") }
                }
            }
            // [connect-find] The key field leads (it was step 2, under "Get a free Composio key"): someone who has a
            // key pastes it and is done; getting one is the row under Continue.
            Section {
                HStack(spacing: dp(12)) {
                    SecureField("Composio API key", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                        .onSubmit { if !key.isEmpty { triedGatewayKey = false; model.setUp(typed: key) } }
                        .accessibilityLabel("Composio API key")
                        .accessibilityIdentifier("connect-apps.key")
                    Button("Paste") { paste() }.inkBotBorderedButtonStyle().accessibilityIdentifier("connect-apps.paste")
                }
                .padding(.vertical, dp(4))
            } header: { InkBotSectionLabel { Text(Self.keyHeader) } }
            // DECISION 10.4-b: the notice sits by the key field and Continue, where the keyboard leaves it in view
            // (at the top of the page it scrolls under the bar while the field has the keyboard).
            if let notice = (model.gatewayKeyProfile != nil && triedGatewayKey ? nil : model.setupNotice) ?? pasteNotice {
                Section { ConnectNotice(notice: notice).accessibilityIdentifier("connect-apps.notice") }
            }
            Section {
                Button {
                    triedGatewayKey = false
                    model.setUp(typed: key)
                } label: {
                    HStack(spacing: dp(8)) {
                        if model.settingUp { ProgressView().accessibilityLabel("Checking Your Key") }
                        Text("Continue").font(Font.inkBot(.body, weight: .semibold))
                    }
                    .frame(maxWidth: DeviceWord.isMac ? nil : .infinity, minHeight: DeviceWord.isMac ? nil : 30)
                }
                .inkBotProminentButtonStyle()
                // [macpass-settings2] On the Mac the form's default push button at its trailing edge, not a slab across
                // the pane.
                .frame(maxWidth: .infinity, alignment: DeviceWord.isMac ? .trailing : .center)
                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || model.settingUp)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .inkBotDesktopBareRow()
                .accessibilityIdentifier("connect-apps.continue")
            } footer: { InkBotSectionFooter {
                Label("Your key stays in this \(DeviceWord.name)’s Keychain. Nothing changes on your gateway until you turn on a bot.", systemImage: "lock.fill")
                    .font(Font.inkBot(.footnote))
            } }
            Section {
                HStack(spacing: dp(12)) {
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(Self.noKeyTitle).foregroundStyle(Color.inkBotLabel)
                        Text(Self.noKeyDetail).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Open") { LinkOpener.openOutside(URL(string: "https://platform.composio.dev")!) }
                        .inkBotRowActionButtonStyle()
                        .accessibilityIdentifier("connect-apps.open-composio")
                }
                .padding(.vertical, dp(4))
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("connect-apps.setup")
        .onChange(of: model.phase) { key = "" }
    }

    static let blurb = String(localized: "All it takes is your Composio API key. Paste it to connect Gmail, Calendar, GitHub and hundreds more, then choose which bots can use them.")
    static let keyHeader = String(localized: "Your Composio API Key")
    static let noKeyTitle = String(localized: "Don’t have a key?")
    static let noKeyDetail = String(localized: "Composio is free. Sign up, then copy a key from Settings › API Keys.")

    private func paste() {
        model.setupNotice = nil
        triedGatewayKey = false
        guard UIPasteboard.general.hasStrings else {
            pasteNotice = .init(title: String(localized: "Nothing to Paste"), message: String(localized: "Copy your key in Composio first, then \(DeviceWord.tap) Paste."), isError: false); return
        }
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            pasteNotice = .init(title: String(localized: "Couldn’t Paste"), message: String(localized: "\(DeviceWord.Tap) the field and paste the key there instead."), isError: false); return
        }
        pasteNotice = nil
        key = text
    }
}

// MARK: - Home (§10.5)

struct ConnectAppsHomeView: View {
    @Bindable var model: ComposioModel
    let push: (UIViewController) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The plus tile grows with the text, so the glyph keeps room in its circle at large sizes.
    @ScaledMetric(relativeTo: .body) private var plusSide: CGFloat = dp(32)

    private func open(_ toolkit: ComposioToolkit) { push(ConnectAppController(model: model, toolkit: toolkit, push: push)) }

    var body: some View {
        InkBotSettingsList {
            if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                results
            } else {
                header
                Section {
                    Button { push(UIHostingController(rootView: ConnectAppsBotsView(model: model)).titled(String(localized: "Bots"))) } label: { botsRow }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("connect-apps.bots-row")
                }
                if let error = model.connectedError {
                    Section {
                        ConnectNotice(notice: .init(title: String(localized: "Couldn’t Load Your Apps"), message: error, isError: true))
                        Button("Try Again") { Task { await model.loadHome() } }
                    }
                }
                connectedSection
                popularSection
                Section {
                    ForEach(ComposioCatalog.categories) { category in
                        Button { push(SearchPageHost(rootView: ConnectCategoryView(model: model, category: category, push: push)).titled(category.title)) } label: {
                            browseRow(category.title, symbol: category.symbol, color: Color(uiColor: UIColor(rgb: category.color)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("connect-category-\(category.id)")
                    }
                    Button { push(SearchPageHost(rootView: ConnectAllAppsView(model: model, push: push)).titled(String(localized: "All Apps"))) } label: {
                        browseRow(String(localized: "All Apps"), symbol: "square.grid.2x2.fill", color: Color(uiColor: UIColor(rgb: 0x636366)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("connect-apps.all")
                } header: { InkBotSectionLabel { Text("Browse") } }
            }
        }
        .searchable(text: $model.query, prompt: "Search Apps")
        .refreshable { await model.loadHome(); await model.loadBots() }
        .accessibilityIdentifier("connect-apps.home")
    }

    @ViewBuilder private var header: some View {
        Section {
            if let connected = model.connected {
                if connected.isEmpty {
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text("Connect Your First App").font(Font.inkBot(.title3, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                        Text("\(DeviceWord.Tap) an app below to sign in to it. Then choose which bots can use it.").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, dp(4))
                } else {
                    HStack(spacing: dp(10)) {
                        HStack(spacing: -dp(8)) { ForEach(connected.prefix(3)) { AppLogo(slug: $0.slug, name: $0.name, logo: $0.logo, size: dp(34)) } }
                        Text(connected.count == 1 ? "1 app connected" : "\(connected.count) apps connected").font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel)
                    }
                    .padding(.vertical, dp(4))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("connect-apps.count")
                }
            } else {
                SkeletonLine()
            }
        }
    }

    private var botsRow: some View {
        #if targetEnvironment(macCatalyst)
        let words = model.botsRow
        return HStack(spacing: dp(12)) {
            if model.onBots.isEmpty {
                Image(systemName: "plus").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotTint).frame(width: plusSide, height: plusSide)
                    .background(Color.inkBotFill3, in: Circle()).accessibilityHidden(true)
            } else {
                HStack(spacing: -dp(8)) { ForEach(model.onBots.prefix(3)) { HeadImage(raw: $0.head, profile: $0.id, size: dp(30)) } }.accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(words.title).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                if !words.subtitle.isEmpty { Text(words.subtitle).font(Font.inkBot(.subheadline)).foregroundStyle(words.choose ? Color.inkBotTint : Color.inkBotLabel2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsChevron()
        }
        .padding(.vertical, dp(4))
        .contentShape(Rectangle())
        #else
        let selection = model.botStates == nil ? nil : "\(model.onBots.count)/\(model.bots.count)"
        return SettingsDisclosureFace(title: String(localized: "Bots"), systemImage: "person.2", value: selection)
        #endif
    }

    @ViewBuilder private var connectedSection: some View {
        if let connected = model.connected {
            if !connected.isEmpty {
                Section { ForEach(connected) { ConnectAppRow(toolkit: $0, style: .connected) { open($0) } } } header: { InkBotSectionLabel { Text("Connected") } }
            }
        } else {
            Section { SkeletonLine(); SkeletonLine() } header: { InkBotSectionLabel { Text("Connected") } }
        }
    }

    @ViewBuilder private var popularSection: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : typeSize >= .xLarge ? 3 : 4
        Section {
            if model.popular == nil {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: dp(8)), count: columns), spacing: dp(12)) {
                    ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: dp(12)).fill(Color.inkBotFill3).frame(height: dp(70)).accessibilityHidden(true) }
                }
                .padding(.vertical, dp(6))
            } else if model.popularShown.isEmpty {
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text("You’ve connected every popular app").foregroundStyle(Color.inkBotLabel)
                    Text("Find more under Browse.").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
                .padding(.vertical, dp(4))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: dp(8), alignment: .top), count: columns), spacing: dp(12)) {
                    ForEach(model.popularShown) { toolkit in
                        Button { open(toolkit) } label: {
                            VStack(spacing: dp(6)) {
                                AppLogo(slug: toolkit.slug, name: toolkit.name, logo: toolkit.logo, size: dp(44))
                                Text(toolkit.name).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.center)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            }
                            .frame(maxWidth: .infinity, minHeight: dp(70))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(toolkit.name)
                        .accessibilityIdentifier("connect-app-tile-\(toolkit.slug)")
                    }
                }
                .padding(.vertical, dp(6))
            }
        } header: { InkBotSectionLabel { Text("Popular") } }
    }

    private func browseRow(_ title: String, symbol: String, color: Color) -> some View {
        #if targetEnvironment(macCatalyst)
        HStack(spacing: dp(12)) {
            Image(systemName: symbol).font(Font.inkBotSystem(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: dp(29), height: dp(29))
                .background(color, in: RoundedRectangle(cornerRadius: dp(8))).accessibilityHidden(true)
            Text(title).foregroundStyle(Color.inkBotLabel).frame(maxWidth: .infinity, alignment: .leading)
            SettingsChevron()
        }
        .contentShape(Rectangle())
        #else
        SettingsDisclosureFace(title: title, systemImage: symbol, value: nil)
        #endif
    }

    @ViewBuilder private var results: some View {
        Section {
            if let error = model.searchError {
                ConnectNotice(notice: .init(title: String(localized: "Couldn’t Search"), message: error, isError: true))
            } else if let results = model.results {
                if results.isEmpty { Text("No Results for “\(model.query.trimmingCharacters(in: .whitespaces))”").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
                ForEach(results) { ConnectAppRow(toolkit: $0, style: .list) { open($0) } }
            } else {
                SkeletonLine(); SkeletonLine(); SkeletonLine()
            }
        } header: { InkBotSectionLabel { Text("Results") } }
    }
}

extension UIViewController {
    func titled(_ title: String) -> Self { self.title = title; navigationItem.largeTitleDisplayMode = .never; return self }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

struct ConnectAppRow: View {
    enum Style { case connected, list }
    let toolkit: ComposioToolkit
    let style: Style
    let open: (ComposioToolkit) -> Void

    var body: some View {
        Button { open(toolkit) } label: {
            #if targetEnvironment(macCatalyst)
            HStack(spacing: dp(12)) {
                AppLogo(slug: toolkit.slug, name: toolkit.name, logo: toolkit.logo, size: dp(34))
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(toolkit.name).foregroundStyle(Color.inkBotLabel)
                    if toolkit.needsSignIn {
                        Text("Needs a new sign-in").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotOrange)
                    } else if style == .connected {
                        let date = ComposioCatalog.connectedDate(toolkit.account?.createdAt ?? "", short: true)
                        Text(date.isEmpty ? "Connected" : "Connected \(date)").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    } else if !toolkit.description.isEmpty {
                        Text(toolkit.description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if style == .list, toolkit.connected, !toolkit.needsSignIn { Text("Connected").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2) }
                SettingsChevron()
            }
            .padding(.vertical, dp(4))
            .contentShape(Rectangle())
            #else
            HStack(spacing: dp(SettingsListMetrics.iconGap)) {
                AppLogo(slug: toolkit.slug, name: toolkit.name, logo: toolkit.logo, size: dp(SettingsListMetrics.iconSlot))
                    .accessibilityHidden(true)
                SettingsRowLabel(title: toolkit.name, keepsColumn: false,
                                 value: toolkit.needsSignIn ? String(localized: "Needs a new sign-in")
                                    : (style == .list && toolkit.connected ? String(localized: "Connected") : nil),
                                 valueColor: toolkit.needsSignIn ? Color.inkBotOrange : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsChevron()
            }
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("connect-app-row-\(toolkit.slug)")
    }
}

// MARK: - Category and All Apps

struct ConnectCategoryView: View {
    @Bindable var model: ComposioModel
    let category: ComposioCatalog.Category
    let push: (UIViewController) -> Void
    @State private var items: [ComposioToolkit]?
    @State private var error: String?
    @State private var filter = ""

    var body: some View {
        InkBotSettingsList {
            Section {
                if let error {
                    ConnectNotice(notice: .init(title: String(localized: "Couldn’t Load Apps"), message: error, isError: true))
                    Button("Try Again") { Task { await load() } }
                } else if let items {
                    let shown = (model.shown(items) ?? []).filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
                    if shown.isEmpty { Text(filter.isEmpty ? "No Apps" : "No Results for “\(filter)”").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
                    ForEach(shown) { ConnectAppRow(toolkit: $0, style: .list) { push(ConnectAppController(model: model, toolkit: $0, push: push)) } }
                } else {
                    SkeletonLine(); SkeletonLine(); SkeletonLine()
                }
            }
        }
        .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(category.title)")
        .task { await load() }
    }

    private func load() async {
        guard let session = model.session else { return }
        error = nil
        Task { await model.loadSignInRules() }
        do {
            let page = try await model.client.toolkits(session: session.id, slugs: category.slugs, limit: 30)
            let order = Dictionary(category.slugs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            items = page.items.sorted { (order[$0.slug] ?? 99) < (order[$1.slug] ?? 99) }
            AppLog.trace("connect", "composio category page loaded: \(items?.count ?? 0)")
        } catch {
            self.error = error.message
            AppLog.note("connect", "composio category page load failed: \(error.kind)")
        }
    }
}

struct ConnectAllAppsView: View {
    @Bindable var model: ComposioModel
    let push: (UIViewController) -> Void
    @State private var items: [ComposioToolkit]?
    @State private var next = ""
    @State private var error: String?
    @State private var loadingMore = false
    @State private var query = ""
    @State private var generation = 0

    var body: some View {
        InkBotSettingsList {
            Section {
                if let error, items == nil {
                    ConnectNotice(notice: .init(title: String(localized: "Couldn’t Load Apps"), message: error, isError: true))
                    Button("Try Again") { Task { await load(reset: true) } }
                } else if let items = model.shown(items) {
                    if items.isEmpty {
                        Text(query.trimmingCharacters(in: .whitespaces).isEmpty ? "No Apps" : "No Results for “\(query.trimmingCharacters(in: .whitespaces))”")
                            .foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12))
                    }
                    ForEach(items) { ConnectAppRow(toolkit: $0, style: .list) { push(ConnectAppController(model: model, toolkit: $0, push: push)) } }
                    if loadingMore {
                        HStack(spacing: dp(10)) { ProgressView(); Text("Loading More").foregroundStyle(Color.inkBotLabel2) }
                    } else if !next.isEmpty {
                        Button("Show More") { Task { await load(reset: false) } }.accessibilityIdentifier("connect-apps.show-more")
                    }
                } else {
                    SkeletonLine(); SkeletonLine(); SkeletonLine()
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Apps")
        .accessibilityIdentifier("connect-apps.all-list")
        .task { await load(reset: true) }
        .onChange(of: query) {
            generation += 1
            let mine = generation
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                if mine == generation { await load(reset: true) }
            }
        }
    }

    /// A new search starts over and drops late answers; duplicates by slug are dropped; a second tap while a page loads does nothing.
    private func load(reset: Bool) async {
        guard let session = model.session, reset || !loadingMore else { return }
        let mine = generation
        if reset { items = nil; next = ""; error = nil } else { loadingMore = true }
        do {
            let page = try await model.client.toolkits(session: session.id, search: query.trimmingCharacters(in: .whitespaces), cursor: reset ? "" : next, limit: 30)
            guard mine == generation else { return }
            let have = Set((reset ? [] : items ?? []).map(\.slug))
            items = (reset ? [] : items ?? []) + page.items.filter { !have.contains($0.slug) }
            next = page.next
            AppLog.trace("connect", "composio apps page loaded: \(page.items.count), reset=\(reset), more=\(!next.isEmpty)")
        } catch {
            guard mine == generation else { return }
            self.error = error.message
            AppLog.note("connect", "composio apps page load failed: \(error.kind)")
        }
        loadingMore = false
    }
}

// MARK: - Bots (§10.7)

struct ConnectAppsBotsView: View {
    @Bindable var model: ComposioModel

    var body: some View {
        InkBotSettingsList {
            if model.readOnly {
                Section { Text("This gateway is read-only. Turn bots on from a gateway you can change.").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(4)) }
            } else {
                if let notice = model.botsNotice { Section { ConnectNotice(notice: notice).accessibilityIdentifier("connect-apps.bots-notice") } }
                Section {
                    HStack(spacing: dp(12)) {
                        Image(systemName: "person.2.fill").font(Font.inkBotSystem(size: 14, weight: .semibold)).foregroundStyle(Color.inkBotOnTintFill).frame(width: dp(29), height: dp(29))
                            .background(Color.inkBotTintFill, in: RoundedRectangle(cornerRadius: dp(8))).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: dp(4)) {
                            Text("All Bots").foregroundStyle(Color.inkBotLabel)
                            Text("Includes bots you create later").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if model.applyingAll {
                            ProgressView().accessibilityLabel("Updating Bots")
                        } else {
                            Toggle("", isOn: Binding(get: { model.allBots }, set: { model.setAllBots($0) }))
                                .labelsHidden().disabled(model.botStates == nil)
                                .accessibilityLabel("All Bots Can Use Your Apps")
                                .accessibilityIdentifier("connect-apps.all-bots")
                        }
                    }
                    .padding(.vertical, dp(4))
                } footer: { InkBotSectionFooter {
                    Text(model.allBots
                         ? "Every bot can use your apps. When you add a bot, InkBot gives it your apps too; a bot made on another computer gets them the next time InkBot opens."
                         : "Or choose bots one by one. A bot that’s on can use every app you connect.")
                } }
            }
            Section {
                if model.botStates == nil {
                    ForEach(0..<min(max(model.bots.count, 3), 5), id: \.self) { _ in SkeletonLine() }
                } else {
                    ForEach(model.bots) { bot in row(bot) }
                }
            } header: { InkBotSectionLabel {
                Text(model.bots.count == 1 ? "1 bot" : "\(model.bots.count) bots")
            } } footer: { InkBotSectionFooter {
                if !model.readOnly {
                    Text("Turning a bot on adds Composio to it on your gateway. Turning it off takes Composio away again; your connected apps stay.")
                }
            } }
        }
        .accessibilityIdentifier("connect-apps.bots")
        .task { if model.botStates == nil { await model.loadBots() } }
    }

    @ViewBuilder private func row(_ bot: Bot) -> some View {
        let state = model.botStates?[bot.id] ?? .off
        HStack(alignment: .center, spacing: dp(16)) {
            HeadImage(raw: bot.head, profile: bot.id, size: dp(32)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: dp(6)) {
                Text(bot.name).foregroundStyle(Color.inkBotLabel)
                if case .failed(let on, let reason) = state {
                    Text("Couldn’t turn \(on ? String(localized: "on") : String(localized: "off")): \(reason)").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotRed).fixedSize(horizontal: false, vertical: true)
                    if !model.readOnly {
                        Button("Try Again") { model.setBot(bot, on: on) }.inkBotBorderedButtonStyle().font(Font.inkBot(.footnote, weight: .semibold))
                            .accessibilityIdentifier("connect-bot-retry-\(bot.id)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.botBusy.contains(bot.id) {
                ProgressView()
            } else if model.readOnly {
                if state == .on { Image(systemName: "checkmark").foregroundStyle(Color.inkBotTint).accessibilityLabel("On") }
            } else if model.allBots, state == .on {
                Image(systemName: "checkmark").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotTint).accessibilityLabel("On")
            } else {
                Toggle("", isOn: Binding(get: { state == .on }, set: { model.setBot(bot, on: $0) }))
                    .labelsHidden()
                    .accessibilityLabel("\(bot.name) can use your apps")
                    .accessibilityIdentifier("connect-bot-switch-\(bot.id)")
            }
        }
        .padding(.vertical, dp(4))
    }
}

// MARK: - App page (§10.8)

final class ConnectAppController: UIHostingController<InkBotScaledRoot<ConnectAppView>> {
    private let connect = ComposioConnect()

    init(model: ComposioModel, toolkit: ComposioToolkit, push: @escaping (UIViewController) -> Void) {
        super.init(rootView: InkBotScaledRoot(ConnectAppView(model: model, toolkit: toolkit, connect: connect, push: push)))
        model.readIdentities()
        title = toolkit.name
        navigationItem.largeTitleDisplayMode = .never
        rootView.host = { [weak self] in self }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent { connect.cancel() }
    }
}

/// Composio grants access across the project, not separately for each app.
private struct ComposioAccessSummary: View {
    let model: ComposioModel

    var body: some View {
        HStack(spacing: dp(12)) {
            Image(systemName: "person.2").foregroundStyle(Color.inkBotTint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: dp(4)) {
                Text("App Access").foregroundStyle(Color.inkBotLabel)
                if let states = model.botStates {
                    let enabled = model.onBots
                    let unknown = model.bots.contains { states[$0.id] != .on && states[$0.id] != .off }
                    if !enabled.isEmpty {
                        Text(model.allBots && !unknown && enabled.count == model.bots.count
                             ? String(localized: "All Bots") : ComposioCatalog.nameList(enabled.map(\.name)))
                            .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    } else if !unknown {
                        Text("No Bots Use Your Apps Yet").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    }
                    if unknown {
                        Text("Some agents couldn’t be verified. Check access before connecting.")
                            .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotOrange)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, dp(4))
        .accessibilityElement(children: .combine)
    }
}

struct ConnectAppView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: ComposioModel
    @State var toolkit: ComposioToolkit
    @Bindable var connect: ComposioConnect
    let push: (UIViewController) -> Void
    var host: () -> UIViewController? = { nil }
    @State private var tools: [ComposioTool]?
    @State private var actionsFailed = false
    @State private var disconnecting = false
    @State private var disconnectError: String?
    @State private var asking: String?
    /// Every account of this app, oldest first (§10.11); nil until read or when the read failed. Kept on the model so
    /// an account's own page sees the same list.
    private var accounts: [ComposioAccount]? {
        get { model.appAccounts[toolkit.slug] }
        nonmutating set { model.setAccounts(toolkit.slug, newValue) }
    }
    /// The last connect was Add Another Account: its outcome shows under that button.
    @State private var adding = false
    @State private var accountNotice: String?
    @State private var busyAccount: String?

    private var fine: Bool { toolkit.account?.isActive ?? false }
    private var name: String { toolkit.name }

    var body: some View {
        InkBotSettingsList {
            appHeader
            if !fine { authorization }
            if let account = toolkit.account, toolkit.connected { accountSection(account) }
            access
            if fine, let bot = model.onBots.first { tryIt(bot) }
            actions
            if let account = toolkit.account, toolkit.connected {
                let list = accounts ?? [account]
                if list.count == 1, let only = list.first { disconnectSection(only) }
            }
            if DeviceWord.isMac && !fine && !toolkit.noAuth {
                Section { connectButton.listRowBackground(Color.clear).inkBotDesktopBareRow() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !DeviceWord.isMac && !fine && !toolkit.noAuth {
                connectButton
                    .padding(.horizontal, dp(20))
                    .padding(.vertical, dp(10))
                    .background(Color.inkBotGroupedPage)
            }
        }
        .accessibilityIdentifier("connect-app.page")
        .interactiveDismissDisabled(connect.phase == .signIn)
        .task { if tools == nil { await loadActions() } }
        .task { await refresh() }
    }

    private var appHeader: some View {
        Section {
            VStack(spacing: dp(8)) {
                AppLogo(slug: toolkit.slug, name: name, logo: toolkit.logo, size: dp(56))
                Text(name).font(Font.inkBot(.title2, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel)
                if fine {
                    ConnectorStateBadge(words: String(localized: "Connected"), tone: .good)
                        .accessibilityIdentifier("connect-app.connected")
                } else if toolkit.needsSignIn {
                    ConnectorStateBadge(words: String(localized: "Needs a new sign-in"), tone: .warn)
                    if let reason = toolkit.account?.reason, !reason.isEmpty {
                        Text(reason).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    }
                } else if !toolkit.description.isEmpty {
                    Text(toolkit.description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, dp(8))
            .listRowBackground(Color.clear)
        }
    }

    private func loadActions() async {
        actionsFailed = false
        do { tools = try await model.client.tools(toolkit: toolkit.slug) }
        catch { actionsFailed = true }
    }

    private func refresh() async {
        guard let session = model.session, let page = try? await model.client.toolkits(session: session.id, slugs: [toolkit.slug], limit: 5),
              let fresh = page.items.first(where: { $0.slug == toolkit.slug }) else { return }
        toolkit = fresh
        await loadAccounts()
    }

    private func loadAccounts() async {
        guard toolkit.connected else { accounts = nil; return }
        do {
            accounts = try await model.accounts(toolkit.slug)
            AppLog.trace("connect", "composio \(toolkit.slug) accounts loaded: \(accounts?.count ?? 0)")
            await model.loadIdentities(toolkit.slug, accounts: accounts ?? [])
        } catch {
            AppLog.note("connect", "composio \(toolkit.slug) accounts load failed: \(error.kind)")
        }
    }

    private var connectButton: some View {
        Button { signIn() } label: {
            HStack(spacing: dp(8)) {
                if connect.phase != .idle { ProgressView() }
                Text(connect.label ?? (toolkit.needsSignIn ? String(localized: "Sign In Again") : String(localized: "Connect \(name)")))
                    .font(Font.inkBot(.body, weight: .semibold))
            }
            .frame(maxWidth: DeviceWord.isMac ? nil : .infinity, minHeight: DeviceWord.isMac ? nil : dp(34))
        }
        .inkBotGlassProminentButtonStyle()
        .frame(maxWidth: .infinity)
        .disabled(connect.phase != .idle || busyAccount != nil || disconnecting || model.session == nil)
        .accessibilityIdentifier("connect-app.connect")
    }

    private var authorization: some View {
        Section {
            if toolkit.noAuth {
                Text("No sign-in needed. Bots that use your apps can use \(name) already.").foregroundStyle(Color.inkBotLabel2)
            } else {
                Label("You sign in to \(name) in a secure \(DeviceWord.isMac ? String(localized: "browser window") : String(localized: "Safari sheet")). Composio keeps the sign-in; InkBot never sees your password.", systemImage: "lock")
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: { InkBotSectionFooter {
            if !toolkit.noAuth {
                switch adding ? nil : connect.outcome {
                case .failed(let reason): Text(reason).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("connect-app.outcome")
                case .unfinished: Text("Sign-in not finished. \(DeviceWord.Tap) Connect to try again.").accessibilityIdentifier("connect-app.outcome")
                case .needsOwnApp: ownAppNotice
                default: EmptyView()
                }
            }
        } }
    }

    /// §10.13: Composio has no sign-in for this app; the owner can add their own in Composio's dashboard.
    private var ownAppNotice: some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            Text(ComposioSignIn.ownAppMessage(name)).foregroundStyle(Color.inkBotRed)
            Link("Open Composio Dashboard", destination: ComposioSignIn.dashboard).font(Font.inkBot(.footnote, weight: .semibold))
                .accessibilityIdentifier("connect-app.open-dashboard")
        }
        .accessibilityIdentifier("connect-app.outcome")
    }

    /// Connect, or sign in again: Composio's sign-in for this app (§10.8).
    private func signIn(window: UIWindow? = nil) {
        guard let session = model.session else { return }
        adding = false
        Task {
            await connect.run(client: model.client, session: session.id, slug: toolkit.slug, window: window ?? host()?.view.window)
            await refresh()
            await model.loadHome()
        }
    }

    @ViewBuilder private func tryIt(_ bot: Bot) -> some View {
        Section {
            ForEach(ComposioCatalog.tryIt(slug: toolkit.slug, name: name), id: \.self) { prompt in
                Button {
                    asking = prompt
                    ConnectAppsChat.open(bot: bot, prefill: prompt, from: host()) { asking = nil }
                } label: {
                    HStack(spacing: dp(12)) {
                        Text("“\(prompt)”").foregroundStyle(Color.inkBotLabel).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        if asking == prompt { ProgressView().accessibilityLabel("Opening Chat") }
                        else { Text("Ask \(bot.name)").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotTint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(asking != nil)
                .accessibilityIdentifier("connect-app.try-\(ComposioCatalog.tryIt(slug: toolkit.slug, name: name).firstIndex(of: prompt) ?? 0)")
            }
        } header: { InkBotSectionLabel { Text("Try It") } }
    }

    @ViewBuilder private var actions: some View {
        Section {
            if let tools {
                if tools.isEmpty { Text("Composio lists no actions for this app yet").foregroundStyle(Color.inkBotLabel2) }
                ForEach(tools.prefix(3)) { tool in
                    Text(tool.name).foregroundStyle(Color.inkBotLabel)
                }
                if tools.count > 3 {
                    Button {
                        push(SearchPageHost(rootView: ConnectActionsView(tools: tools)).titled(String(localized: "\(name) Actions")))
                    } label: {
                        HStack {
                            Text("See All Actions").foregroundStyle(Color.inkBotLabel)
                            Spacer()
                            Text("\(tools.count)").foregroundStyle(Color.inkBotLabel2)
                            SettingsChevron()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("connect-app.actions")
                }
            } else if actionsFailed {
                HStack {
                    Text("Couldn’t load actions.").foregroundStyle(Color.inkBotLabel2)
                    Spacer()
                    Button("Try Again") { Task { await loadActions() } }.inkBotBorderedButtonStyle()
                }
            } else {
                SkeletonLine(); SkeletonLine(); SkeletonLine()
            }
        } header: { InkBotSectionLabel { Text("What Your Bots Can Do") } }
        footer: { InkBotSectionFooter {
            if !toolkit.noAuth { Text("Available actions depend on the permissions you grant when signing in.") }
        } }
    }

    private var access: some View {
        Section {
            Button {
                push(UIHostingController(rootView: ConnectAppsBotsView(model: model)).titled(String(localized: "Bots")))
            } label: {
                HStack {
                    ComposioAccessSummary(model: model)
                    SettingsChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("connect-app.access")
        } footer: { InkBotSectionFooter {
            Text("Access is shared across your Composio apps.")
        } }
    }

    /// §10.11: every account by its name, each with a menu to name it (and disconnect it when there are several), and
    /// Add Another Account. With one account the Disconnect row below stays as it was.
    @ViewBuilder private func accountSection(_ account: ComposioAccount) -> some View {
        let list = accounts ?? [account]
        Section {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                accountRow(item, number: index + 1, several: list.count > 1)
                    .disabled(connect.phase != .idle || disconnecting || busyAccount != nil)
            }
            if !toolkit.noAuth {
                Button { addAccount(list) } label: {
                    HStack(spacing: dp(8)) {
                        if adding, connect.phase != .idle { ProgressView() } else { Image(systemName: "plus.circle.fill").accessibilityHidden(true) }
                        Text(adding ? connect.label ?? String(localized: "Add Another Account") : String(localized: "Add Another Account"))
                    }
                }
                .disabled(connect.phase != .idle || busyAccount != nil || disconnecting)
                .accessibilityIdentifier("connect-app.add-account")
            }
        } header: { InkBotSectionLabel {
            Text(list.count == 1 ? String(localized: "Account") : String(localized: "Accounts"))
        } } footer: { InkBotSectionFooter {
            if let accountNotice {
                Text(accountNotice).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("connect-app.account-notice")
            } else if adding, case .failed(let reason) = connect.outcome {
                Text(reason).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("connect-app.outcome")
            } else if adding, connect.outcome == .needsOwnApp {
                ownAppNotice
            } else if adding, connect.outcome == .unfinished {
                Text("Sign-in not finished. \(DeviceWord.Tap) Add Another Account to try again.").accessibilityIdentifier("connect-app.outcome")
            } else if list.count > 1 {
                Text("Your bots pick an account by its name.")
            } else if !toolkit.noAuth {
                Text("Add a second \(name) account, like a work one, under its own name.")
            }
        } }
    }

    @ViewBuilder private func accountRow(_ account: ComposioAccount, number: Int, several: Bool) -> some View {
        let identity = model.identities[account.id]
        let title = account.title(number: number, identity: identity)
        HStack(spacing: dp(12)) {
            Button { openAccount(account) } label: {
                HStack(spacing: dp(8)) {
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(title).font(Font.inkBot(.body, weight: .medium)).foregroundStyle(Color.inkBotLabel).lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                        if let email = account.emailLine(identity: identity) {
                            Text(email).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                        }
                        if account.needsSignIn {
                            Text("Needs a new sign-in").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotOrange)
                        } else {
                            let date = ComposioCatalog.connectedDate(account.createdAt)
                            Text([String(localized: "Connected"), date].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsChevron().accessibilityHidden(true)
                }
                .frame(minHeight: dp(44))
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.row)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("connect-app.account-\(number)")
            if busyAccount == account.id {
                ProgressView()
            } else {
                Menu {
                    Button(account.alias.isEmpty ? String(localized: "Name This Account…") : String(localized: "Rename…"), systemImage: "pencil") { rename(account, number: number) }
                    if several {
                        Button("Disconnect", systemImage: "minus.circle", role: .destructive) { disconnect(account, title: title) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotTint)
                        .frame(minWidth: dp(44), minHeight: dp(44)).contentShape(Rectangle())
                }
                .inkBotIconLabel("\(title) Options")
                .accessibilityIdentifier("connect-app.account-menu-\(number)")
            }
        }
        .padding(.vertical, dp(4))
    }

    /// The account's own page (§10.12).
    private func openAccount(_ account: ComposioAccount) {
        let page = ConnectAccountController(model: model, toolkit: toolkit, accountID: account.id, connect: connect,
                                            signIn: { window in signIn(window: window) },
                                            changed: { await refresh(); await model.loadHome() })
        push(page)
    }

    @ViewBuilder private func disconnectSection(_ account: ComposioAccount) -> some View {
        Section {
            Button(disconnecting ? String(localized: "Disconnecting…") : String(localized: "Disconnect"), role: .destructive) {
                TextPrompt.confirm(title: String(localized: "Disconnect \(name)?"), message: String(localized: "Your bots lose access to this \(name) account. You can connect it again anytime."),
                                   action: String(localized: "Disconnect"), style: .actionSheet, from: host()) {
                    disconnecting = true
                    disconnectError = nil
                    let start = ContinuousClock.now
                    Task {
                        defer { disconnecting = false }
                        do {
                            try await model.client.disconnect(account.id)
                            Haptics.play(.success)
                            toolkit.account = nil
                            accounts = nil
                            await refresh()
                            await model.loadHome()
                            AppLog.trace("connect", "composio disconnect \(toolkit.slug) ok in \(AppLog.ms(since: start)) ms")
                        } catch {
                            Haptics.play(.error)
                            disconnectError = (error as? ComposioError)?.message ?? ComposioError.problem.message
                            AppLog.note("connect", "composio disconnect \(toolkit.slug) failed after \(AppLog.ms(since: start)) ms: \(disconnectError ?? "")")
                        }
                    }
                }
            }
            .disabled(disconnecting || busyAccount != nil || connect.phase != .idle)
            .inkBotMacFormButton(destructive: true)
            .accessibilityIdentifier("connect-app.disconnect")
        } footer: { InkBotSectionFooter {
            if let disconnectError { Text("Couldn’t disconnect: \(disconnectError)").foregroundStyle(Color.inkBotRed) }
            else { Text("Your bots lose access to this account. You can connect it again anytime.") }
        } }
    }

    /// Asks for the new account's name, then (moving to a multi-account session first if needed) signs in to it.
    private func addAccount(_ list: [ComposioAccount]) {
        accountNotice = nil
        TextPrompt.present(title: String(localized: "Add Another \(name) Account"), message: String(localized: "Give it a short name, like “work”. Your bots use the name to pick the account."),
                           placeholder: "work", action: String(localized: "Continue"), maxLength: ComposioAlias.maxLength, identifier: "connect-app.alias",
                           autocapitalization: .none, autocorrection: .no, from: host()) { typed in
            guard let alias = ComposioAlias.normalized(typed) else { accountNotice = String(localized: "Use letters or numbers in the name."); return }
            guard !list.contains(where: { $0.alias == alias }) else {
                accountNotice = String(localized: "You already have a \(name) account named “\(ComposioAlias.shown(alias))”."); return
            }
            guard let session = model.session else { return }
            adding = true
            AppLog.trace("connect", "composio add another \(toolkit.slug) account started, \(list.count) already")
            Task {
                await connect.run(client: model.client, session: session.id, slug: toolkit.slug, alias: alias, window: host()?.view.window) {
                    try await model.multiAccountSession().id
                }
                await refresh()
                await model.loadHome()
            }
        }
    }

    private func rename(_ account: ComposioAccount, number: Int) {
        accountNotice = nil
        ConnectAccountNaming.prompt(account, number: number, model: model, toolkit: toolkit, others: accounts ?? [], from: host(),
                                    busy: { busyAccount = $0 ? account.id : nil }, notice: { accountNotice = $0 })
    }

    /// One of several accounts (with one, the Disconnect row does it).
    private func disconnect(_ account: ComposioAccount, title: String) {
        TextPrompt.confirm(title: String(localized: "Disconnect “\(title)”?"), message: String(localized: "Your bots lose access to this \(name) account. You can connect it again anytime."),
                           action: String(localized: "Disconnect"), style: .actionSheet, from: host()) {
            accountNotice = nil
            busyAccount = account.id
            let start = ContinuousClock.now
            Task {
                defer { busyAccount = nil }
                do {
                    try await model.client.disconnect(account.id)
                    Haptics.play(.success)
                    await refresh()
                    await model.loadHome()
                    AppLog.trace("connect", "composio disconnect one \(toolkit.slug) account ok in \(AppLog.ms(since: start)) ms")
                } catch {
                    Haptics.play(.error)
                    accountNotice = String(localized: "Couldn’t disconnect: \((error as? ComposioError)?.message ?? ComposioError.problem.message)")
                    AppLog.note("connect", "composio disconnect one \(toolkit.slug) account failed after \(AppLog.ms(since: start)) ms")
                }
            }
        }
    }
}

// MARK: - An account's own page (§10.12)

/// Naming (or renaming) one account of an app, from its row's menu or its own page. An unnamed account's prompt
/// starts with a name made from its address ("work" for an address at work.com).
@MainActor enum ConnectAccountNaming {
    static func prompt(_ account: ComposioAccount, number: Int, model: ComposioModel, toolkit: ComposioToolkit, others: [ComposioAccount],
                       from host: UIViewController?, busy: @escaping (Bool) -> Void, notice: @escaping (String?) -> Void) {
        let identity = model.identities[account.id]
        let taken = Set(others.filter { $0.id != account.id }.map(\.alias).filter { !$0.isEmpty })
        let suggested = account.alias.isEmpty ? identity.flatMap { ComposioAlias.suggestion(email: $0.email, taken: taken) } : nil
        TextPrompt.present(title: account.alias.isEmpty ? String(localized: "Name This Account…") : String(localized: "Rename \(account.title(number: number, identity: identity))"),
                           message: String(localized: "A short name, like “work”. Your bots use the name to pick the account."), text: suggested ?? account.alias,
                           placeholder: "work", action: String(localized: "Save"), maxLength: ComposioAlias.maxLength, requireChange: suggested == nil,
                           identifier: "connect-app.alias", selectText: true, autocapitalization: .none, autocorrection: .no,
                           from: host) { typed in
            guard let alias = ComposioAlias.normalized(typed) else { notice(String(localized: "Use letters or numbers in the name.")); return }
            guard !taken.contains(alias) else {
                notice(String(localized: "You already have a \(toolkit.name) account named “\(ComposioAlias.shown(alias))”.")); return
            }
            busy(true)
            let start = ContinuousClock.now
            Task {
                defer { busy(false) }
                do throws(ComposioError) {
                    try await model.client.rename(account.id, alias: alias)
                    Haptics.play(.success)
                    if let fresh = try? await model.accounts(toolkit.slug) { model.setAccounts(toolkit.slug, fresh) }
                    AppLog.trace("connect", "composio \(toolkit.slug) account named in \(AppLog.ms(since: start)) ms, suggested=\(suggested != nil)")
                } catch {
                    Haptics.play(.error)
                    notice(String(localized: "Couldn’t save the name: \(error.message)"))
                    AppLog.note("connect", "composio \(toolkit.slug) account naming failed after \(AppLog.ms(since: start)) ms: \(error.kind)")
                }
            }
        }
    }
}

final class ConnectAccountController: UIHostingController<InkBotScaledRoot<ConnectAccountView>> {
    init(model: ComposioModel, toolkit: ComposioToolkit, accountID: String, connect: ComposioConnect,
         signIn: @escaping (UIWindow?) -> Void, changed: @escaping () async -> Void) {
        super.init(rootView: InkBotScaledRoot(ConnectAccountView(model: model, toolkit: toolkit, accountID: accountID, connect: connect, signIn: signIn, changed: changed)))
        title = String(localized: "Account")
        navigationItem.largeTitleDisplayMode = .never
        rootView.host = { [weak self] in self }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// One account of an app: its name, who it is signed in as, its state and date, Composio's code for it, and
/// Disconnect. The account comes from the model's list, so a rename here shows on the app page too.
struct ConnectAccountView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: ComposioModel
    let toolkit: ComposioToolkit
    let accountID: String
    @Bindable var connect: ComposioConnect
    let signIn: (UIWindow?) -> Void
    let changed: () async -> Void
    var host: () -> UIViewController? = { nil }
    @State private var busy = false
    @State private var notice: String?
    @State private var disconnecting = false
    @State private var asked = false

    private var list: [ComposioAccount] {
        // The toolkit already knows its primary account while the all-accounts request is pending.
        model.appAccounts[toolkit.slug] ?? [toolkit.account].compactMap { $0 }
    }
    private var number: Int { (list.firstIndex { $0.id == accountID } ?? 0) + 1 }
    private var account: ComposioAccount? { list.first { $0.id == accountID } }

    var body: some View {
        InkBotSettingsList {
            if let account {
                content(account)
            } else {
                Section { Text("This account is no longer connected.").foregroundStyle(Color.inkBotLabel2) }
            }
        }
        .accessibilityIdentifier("connect-account.page")
        .task {
            // Asked again on open: a renamed or re-signed account may have changed.
            guard !asked, let account else { return }
            asked = true
            await model.loadIdentities(toolkit.slug, accounts: [account], again: model.identities[account.id] == nil)
        }
    }

    @ViewBuilder private func content(_ account: ComposioAccount) -> some View {
        let identity = model.identities[account.id]
        let title = account.title(number: number, identity: identity)
        Section {
            VStack(spacing: dp(8)) {
                AppLogo(slug: toolkit.slug, name: toolkit.name, logo: toolkit.logo, size: dp(56))
                Text(title).font(Font.inkBot(.title2, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.center)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3).truncationMode(.middle).accessibilityIdentifier("connect-account.title")
                if account.needsSignIn {
                    ConnectorStateBadge(words: String(localized: "Needs a new sign-in"), tone: .warn)
                    if !account.reason.isEmpty {
                        Text(account.reason).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).multilineTextAlignment(.center)
                    }
                } else {
                    ConnectorStateBadge(words: account.isActive ? String(localized: "Connected") : account.status.capitalized,
                                        tone: account.isActive ? .good : .quiet)
                }
                Text(toolkit.name).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, dp(6))
            .listRowBackground(Color.clear)
        }
        if account.needsSignIn, !toolkit.noAuth {
            Section {
                Button { signIn(host()?.view.window) } label: {
                    HStack(spacing: dp(8)) {
                        if connect.phase != .idle { ProgressView() }
                        Text(connect.label ?? String(localized: "Sign In Again")).font(Font.inkBot(.body, weight: .semibold))
                    }
                    .frame(maxWidth: DeviceWord.isMac ? nil : .infinity, minHeight: DeviceWord.isMac ? nil : 30)
                }
                .inkBotProminentButtonStyle()
                .frame(maxWidth: .infinity)   // [macpass-settings2] on the Mac a push button at its own width, centred under the app
                .disabled(connect.phase != .idle || busy || disconnecting || model.session == nil)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .inkBotDesktopBareRow()
                .accessibilityIdentifier("connect-account.sign-in")
            } footer: { InkBotSectionFooter {
                if case .failed(let reason) = connect.outcome { Text(reason).foregroundStyle(Color.inkBotRed) }
                else if connect.outcome == .needsOwnApp { Text(ComposioSignIn.ownAppMessage(toolkit.name)).foregroundStyle(Color.inkBotRed) }
                else { Text("You sign in to \(toolkit.name) again in a secure \(DeviceWord.isMac ? String(localized: "browser window") : String(localized: "Safari sheet")).") }
            } }
        }
        Section {
            HStack(spacing: dp(12)) {
                field(String(localized: "Name"), account.alias.isEmpty ? "—" : ComposioAlias.shown(account.alias), dim: account.alias.isEmpty)
                if busy { ProgressView() } else {
                    Button(account.alias.isEmpty ? String(localized: "Name This Account…") : String(localized: "Rename…")) {
                        notice = nil
                        ConnectAccountNaming.prompt(account, number: number, model: model, toolkit: toolkit, others: list, from: host(),
                                                    busy: { busy = $0 }, notice: { notice = $0 })
                    }
                    .font(Font.inkBot(.body))
                    .buttonStyle(.borderless)
                    .disabled(disconnecting || connect.phase != .idle)
                    .accessibilityIdentifier("connect-account.rename")
                }
            }
            if let identity, !identity.email.isEmpty { field(String(localized: "Email"), identity.email).accessibilityIdentifier("connect-account.email") }
            if let identity, !identity.name.isEmpty { field(String(localized: "Name in \(toolkit.name)"), identity.name).accessibilityIdentifier("connect-account.person") }
            let date = ComposioCatalog.connectedDate(account.createdAt)
            if !date.isEmpty { field(String(localized: "Connected"), date) }
        } footer: { InkBotSectionFooter {
            VStack(alignment: .leading, spacing: dp(4)) {
                if let notice { Text(notice).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("connect-account.notice") }
                else { Text("Your bots pick an account by its name.") }
                if !account.wordID.isEmpty {
                    Text("Composio code: \(account.wordID)").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
                        .accessibilityIdentifier("connect-account.code")
                }
            }
        } }
        Section {
            ComposioAccessSummary(model: model)
        } footer: { InkBotSectionFooter {
            Text("Access is shared across your Composio apps.")
        } }
        Section {
            Button(disconnecting ? String(localized: "Disconnecting…") : String(localized: "Disconnect This Account"), role: .destructive) { disconnect(account, title: title) }
                .disabled(disconnecting || busy || connect.phase != .idle)
                .inkBotMacFormButton(destructive: true)   // [macpass-settings2] as the app page's Disconnect
                .accessibilityIdentifier("connect-account.disconnect")
        } footer: { InkBotSectionFooter {
            Text("Your bots lose access to this \(toolkit.name) account. You can connect it again anytime.")
        } }
    }

    private func field(_ label: String, _ value: String, dim: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: dp(2)) {
            Text(label).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            Text(value).foregroundStyle(dim ? Color.inkBotLabel2 : Color.inkBotLabel).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, dp(2))
        .accessibilityElement(children: .combine)
    }

    private func disconnect(_ account: ComposioAccount, title: String) {
        TextPrompt.confirm(title: list.count > 1 ? String(localized: "Disconnect “\(title)”?") : String(localized: "Disconnect \(toolkit.name)?"),
                           message: String(localized: "Your bots lose access to this \(toolkit.name) account. You can connect it again anytime."),
                           action: String(localized: "Disconnect"), style: .actionSheet, from: host()) {
            notice = nil
            disconnecting = true
            let start = ContinuousClock.now
            Task {
                defer { disconnecting = false }
                do {
                    try await model.client.disconnect(account.id)
                    Haptics.play(.success)
                    AppLog.trace("connect", "composio disconnect \(toolkit.slug) account from its page ok in \(AppLog.ms(since: start)) ms")
                    host()?.navigationController?.popViewController(animated: true)
                    await changed()
                } catch {
                    Haptics.play(.error)
                    notice = String(localized: "Couldn’t disconnect: \((error as? ComposioError)?.message ?? ComposioError.problem.message)")
                    AppLog.note("connect", "composio disconnect \(toolkit.slug) account from its page failed after \(AppLog.ms(since: start)) ms")
                }
            }
        }
    }
}

struct ConnectActionsView: View {
    let tools: [ComposioTool]
    @State private var filter = ""

    var body: some View {
        let shown = tools.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.description.localizedCaseInsensitiveContains(filter) }
        InkBotSettingsList {
            if shown.isEmpty { Text("No Results for “\(filter)”").foregroundStyle(Color.inkBotLabel2) }
            ForEach(shown) { tool in
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(tool.name).foregroundStyle(Color.inkBotLabel)
                    if !tool.description.isEmpty { Text(tool.description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.vertical, dp(4))
            }
        }
        .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Actions")
        .accessibilityIdentifier("connect-app.actions-list")
    }
}

// MARK: - Try It: open a bot's chat with the prompt in the composer, not sent (§10.8, DECISION 10.8-a)

@MainActor enum ConnectAppsChat {
    static func open(bot: Bot, prefill: String, from host: UIViewController?, done: @escaping () -> Void) {
        // [m9/ipad] the signed-in tabs in either layout (the window root is the two-pane root).
        guard let tabs = MainTabController.current ?? host?.tabBarController as? MainTabController else {
            done()
            FailureAlert.present(title: String(localized: "Couldn’t Open \(bot.name)"), reason: String(localized: "Couldn’t open \(bot.name)’s chat."), from: host)
            return
        }
        tabs.select(.bots)
        let bots = tabs.botsViewController
        bots.navigationController?.popToRootViewController(animated: false)
        bots.open(bot.id)
        settle(tabs, bot: bot.id, attempts: 40) { chat in
            done()
            guard let chat else {
                FailureAlert.present(title: String(localized: "Couldn’t Open \(bot.name)"), reason: String(localized: "Couldn’t put the message in \(bot.name)’s chat."), from: tabs)
                return
            }
            // An existing draft is kept: the prompt goes on a new line under it.
            let existing = chat.composer.text
            chat.composer.text = existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? prefill : existing + "\n" + prefill
        }
    }

    /// The chat on show in either layout (two panes put it on the right), this bot's, with its push finished.
    private static func settle(_ tabs: MainTabController, bot: String, attempts: Int, _ work: @escaping (ChatViewController?) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let chat = tabs.chatOnShow, chat.session.profile == bot, chat.view.window != nil,
               chat.navigationController?.transitionCoordinator == nil {
                work(chat)
            } else if attempts > 0 {
                // The Bots list ignores `open` while it has no rows yet: ask again every half second.
                if attempts % 5 == 0, tabs.chatOnShow == nil { tabs.botsViewController.open(bot) }
                settle(tabs, bot: bot, attempts: attempts - 1, work)
            } else {
                work(nil)
            }
        }
    }
}
