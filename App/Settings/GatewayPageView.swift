// Settings › Gateway (spec 1x-settings §3.4, §4.3–4.5): the saved gateways (check on the one in use; tap to switch;
// Rename and Remove by swipe, menu or Edit; Add Gateway…), the connection in use, and Sign Out.

import Combine
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class GatewayPageModel {
    var rows: [GatewayAccountRow] = []
    var editing = false
    var failure: String?
    var switching: String?
    /// The row whose removal (its gateway's logout, up to 6 s) is running.
    var removing: String?
    var address = ""
    var accountName = ""
    var host = ""
    /// The gateway ended this phone's session and "Sign in again" was put off: the Connection card offers it.
    var signedOut = false
    private(set) var routes: GatewayRouteEditor?
    /// [all-gateways] Optional unified view showing bots from every saved gateway together.
    var allGateways = AllGatewaysMode.isOn

    @ObservationIgnored let services: any AppServices
    @ObservationIgnored let router: SettingsRouter
    @ObservationIgnored private var token: UUID?
    @ObservationIgnored private var allGatewaysToken: NSObjectProtocol?
    /// The rows' order as first shown, kept while the page is open (`refresh`).
    @ObservationIgnored private var shownOrder: [GatewayAccountRow.ID] = []
    /// Verify round 3: where the Sign Out row is on screen (window coordinates), for its confirmation's arrow.
    @ObservationIgnored var signOutFrame: CGRect = .zero
    /// The page's title changes with the number of gateways (its controller sets it).
    @ObservationIgnored var onTitleChange: ((String) -> Void)?
    /// Hermes Cloud, once a saved gateway is hosted by Nous: the agent's controls on this page and its rows' state.
    private(set) var cloud: CloudGatewayModel?

    init(services: any AppServices, router: SettingsRouter) {
        self.services = services
        self.router = router
        refresh()
    }

    var gateways: (any GatewayAccounts)? { (services as? SettingsServices)?.gateways }

    func start() {
        guard token == nil else { return }
        token = gateways?.observe { [weak self] in self?.refresh() }
        if allGatewaysToken == nil {
            allGatewaysToken = NotificationCenter.default.addObserver(forName: AllGatewaysMode.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.allGateways = AllGatewaysMode.isOn }
            }
        }
        // [update-flow] Each gateway's Hermes version and whether an update is out (one read per gateway per app run;
        // a gateway that isn't in use through its own saved session). OpenClaw gateways don't run Hermes updates.
        for row in rows where row.hasSession && !row.account.isOpenClaw { HermesUpdateCenter.shared.refresh(row.account) }
    }

    /// [update-flow] A row's Hermes: its version, an update that's out (and its Update button), or the update running.
    func update(_ row: GatewayAccountRow) -> GatewayRowUpdate? {
        if row.account.isOpenClaw { return nil }
        let center = HermesUpdateCenter.shared
        if let run = center.run(row.account.id) {
            return GatewayRowUpdate(version: nil, available: nil, run: run, update: nil, from: router.presenter)
        }
        // A Nous agent updates through Nous (its image), as its own page does, never through Hermes' own update route.
        let agent = cloudAgent(row)
        if let agent, let run = center.run("cloud:" + agent.id) {
            return GatewayRowUpdate(version: nil, available: nil, run: run, update: nil, from: router.presenter)
        }
        let nous = CloudGatewayFlow.isCloud(row.account.baseURL)
        let version = center.versions[row.account.id]
        let check = center.checks[row.account.id]
        let available = check?.updateAvailable == true
            ? (check?.sourceVersion ?? check?.rollbackTo).map { String(localized: "\(HermesUpdateEnd.normalized($0)) available") } ?? String(localized: "Update available") : nil
        guard version != nil || available != nil else { return nil }
        let readOnly = row.isCurrent && ((services as? AppModel)?.readOnlyGateway ?? false)
        return GatewayRowUpdate(version: version.map { "Hermes \(HermesUpdateEnd.normalized($0))" }, available: available, run: nil,
                                update: available != nil && row.hasSession && !readOnly && (!nous || agent != nil)
                                    ? { [weak self] in self?.updateHermes(row) } : nil)
    }

    func updateHermes(_ row: GatewayAccountRow) {
        if CloudGatewayFlow.isCloud(row.account.baseURL) {
            // Nous agent: the Nous reinstall (the agent page's Update); one Hermes Cloud hasn't listed gets no Update.
            guard let cloud, let agent = cloudAgent(row) else { return }
            cloud.askUpdate(agent)
            return
        }
        HermesUpdateCenter.shared.update(row.account, from: router.presenter)
    }

    /// The Nous agent a Nous-hosted row is, once Hermes Cloud has listed it.
    private func cloudAgent(_ row: GatewayAccountRow) -> CloudAgent? {
        guard CloudGatewayFlow.isCloud(row.account.baseURL) else { return nil }
        return cloud?.agent(atHost: row.account.baseURL)
    }

    func stop() {
        routes?.stop()
        if let token { gateways?.stopObserving(token) }
        token = nil
        if let allGatewaysToken { NotificationCenter.default.removeObserver(allGatewaysToken) }
        allGatewaysToken = nil
    }

    isolated deinit { stop() }

    func refresh() {
        rows = gateways?.accounts ?? services.account.map {
            let name = GatewayNaming.accountName($0)
            let row = GatewayNaming.row(url: $0.baseURL, label: nil, accountName: name, hasSession: true)
            return [GatewayAccountRow(id: $0.id, account: $0, title: row.title, subtitle: row.subtitle, label: nil,
                                      hostAndPort: GatewayNaming.host($0.baseURL, port: true), accountName: name,
                                      isCurrent: true, hasSession: true, news: 0)]
        } ?? []
        // [macpass-settings2] The rows keep the places they had while the page is open: the store puts the gateway in
        // use first, so a click on a gateway made it jump to the top and the other one took its place under the pointer.
        if !shownOrder.isEmpty {
            let place = Dictionary(shownOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            rows = rows.enumerated().sorted { (place[$0.element.id] ?? shownOrder.count + $0.offset, $0.offset)
                < (place[$1.element.id] ?? shownOrder.count + $1.offset, $1.offset) }.map(\.element)
        }
        shownOrder = rows.map(\.id)
        switching = gateways?.switchingTo
        if let account = services.account {
            address = account.baseURL.absoluteString
            accountName = GatewayNaming.accountName(account)
            host = GatewayNaming.host(account.baseURL, port: true)
        }
        if rows.count < 2 { editing = false }
        if cloud == nil, let settings = services as? SettingsServices, rows.contains(where: { CloudGatewayFlow.isCloud($0.account.baseURL) }) {
            cloud = CloudGatewayFlow.settingsModel(settings: settings, services: services, router: router)
            #if DEBUG
            if let state = UserDefaults.standard.string(forKey: "InkBotDebugCloudPanel"), let url = current?.account.baseURL {
                cloud?.debugPanel(state, host: url, other: rows.first { !$0.isCurrent }?.account.baseURL)
            }
            #endif
            cloud?.appear()
        }
        signedOut = (services as? AppModel)?.offlineHub.sessionEnded ?? false
        if let app = services as? AppModel, let account = current?.account,
           app.account?.id == account.id, app.supportsGatewayRoutes {
            let saved = app.gatewayRoutes
            if routes?.accountID != account.id || routes?.saved != saved {
                routes?.stop()
                routes = GatewayRouteEditor(account: account, saved: saved)
            }
            routes?.connection = app.connection
            routes?.active = (app.client as? LiveGatewayClient)?.activeGatewayRoute
        } else {
            routes?.stop()
            routes = nil
        }
        allGateways = AllGatewaysMode.isOn
        onTitleChange?(pageTitle)
    }

    /// "Gateways" once there are several (the title menu's Manage Gateways… and the list's own header say so too).
    var pageTitle: String { rows.count > 1 ? String(localized: "Gateways") : String(localized: "Gateway") }

    var footer: String {
        if let failure { return failure }
        return rows.count > 1
            // Push comes from one gateway (MEM gateway-switcher): the footer says so (UX study #268).
            ? String(localized: "Each gateway keeps its own chats, drafts and sign-in on this \(DeviceWord.name). Switching doesn’t sign you out.") + " "
                + String(localized: "Alerts come only from the gateway in use.")
            // [gateway-rows] A sentence (design pick 25 as approved): Add Gateway… is the row right above it.
            : String(localized: "Each gateway keeps its own chats, drafts and sign-in.")
    }

    /// The address and account are the rows just above, so the footer says only what they don't. UX study #24: it ties
    /// the Address row back to the one typed at sign-in, and names the computer as HostWord does.
    /// [mac] Stress test 2026-10-28 #60: the host is named once, as HostWord does, and not set against "your Mac" (which
    /// is often the same computer, so the sentence read as two).
    var connectionFooter: String {
        // [gateway-rows] Two short sentences (design pick 25 as approved).
        if services.account?.isOpenClaw == true {
            return String(localized: "The address is where InkBot finds your OpenClaw gateway. You stay signed in through the \(DeviceWord.system) Keychain.")
        }
        return String(localized: "The address is where InkBot finds \(HostWord.localizedPhrase). You stay signed in through the \(DeviceWord.system) Keychain.")
    }

    /// The gateway in use, for the Connection card's Name row (Rename without a swipe or Edit).
    var current: GatewayAccountRow? { gateways == nil ? nil : rows.first(where: \.isCurrent) }

    /// [all-gateways] True when at least two Hermes gateways are saved on this device.
    var canShowAllGateways: Bool {
        AllGatewaysMode.canEnable(accounts: rows.map(\.account))
    }

    func setAllGateways(_ on: Bool) {
        allGateways = on
        AllGatewaysMode.isOn = on
    }

    /// [all-gateways] Footer under the "Show All Gateways Together" switch.
    var allGatewaysFooter: String {
        if rows.contains(where: { $0.account.isOpenClaw }) {
            return String(localized: "Show bots from every signed-in Hermes gateway grouped together in one list. OpenClaw gateways stay separate in the gateway switcher.")
        }
        return String(localized: "Show bots from every signed-in gateway grouped together in one list. Gateway tools, settings and alerts follow the active gateway.")
    }

    // MARK: Actions

    func tap(_ row: GatewayAccountRow) {
        guard !row.isCurrent, switching == nil, removing != row.id, let gateways else { return }
        GatewaySwitchGuard.confirm(switchingTo: row.title, from: router.presenter) { [weak self] in
            self?.switchTo(row, gateways)
        }
    }

    private func switchTo(_ row: GatewayAccountRow, _ gateways: any GatewayAccounts) {
        guard switching == nil, removing != row.id else { return }
        failure = nil
        Task {
            do {
                try await gateways.switchTo(row.id)
                refresh()
            } catch GatewaySwitchError.needsSignIn(let account) {
                AddGatewayFlow.present(from: router.presenter, services: services, prefill: account)
            } catch is AccountStorageError {                // [offline] §3.4: the storage sentence
                Haptics.play(.error)
                failure = StartupProblems.storage
                refresh()
            } catch {
                Haptics.play(.error)
                failure = GatewaySwitchError.reason(switchingTo: row.title)
                refresh()
            }
        }
    }

    func rename(_ row: GatewayAccountRow) {
        TextPrompt.present(title: String(localized: "Rename Gateway"),
                           message: String(localized: "A name for \(row.hostAndPort) on this \(DeviceWord.name). Leave it blank to use its address."),
                           text: row.label ?? "", placeholder: row.title, action: String(localized: "Save"), maxLength: 60, allowBlank: true,
                           // A gateway's name is often a host-style label ("studio", "my-mac.tail"): typed as is.
                           identifier: "gateway.rename.field", autocapitalization: .none, autocorrection: .no,
                           from: router.presenter) { [weak self] text in
            guard let self else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != (row.label ?? "") else { return }
            do {
                try self.gateways?.rename(row.id, trimmed.isEmpty ? nil : trimmed)
                Haptics.play(.success)
                self.failure = nil
            } catch {
                Haptics.play(.error)
                self.failure = String(localized: "Couldn’t rename \(row.title). Try again.")
            }
            self.refresh()
        }
    }

    // MARK: [cf-access] Cloudflare Access (public issue #37)

    /// Whether the gateway in use has a Cloudflare Access service token saved.
    var hasAccess: Bool { (services as? AppModel)?.cloudflareAccess != nil }

    /// The token's two fields in a prompt: Save connects again with it; Remove (when one is saved) without it.
    func editAccess() {
        guard let app = services as? AppModel, let presenter = FailureAlert.topmost(router.presenter) else { return }
        let saved = app.cloudflareAccess
        let target = services.account?.isOpenClaw == true ? String(localized: "an OpenClaw gateway") : String(localized: "a Hermes")
        let alert = UIAlertController(title: String(localized: "Cloudflare Access"),
                                      message: String(localized: "A service token from Cloudflare Zero Trust, for \(target) behind Cloudflare Access. It stays in this \(DeviceWord.name)’s Keychain and goes only to \(host)."),
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = String(localized: "Client ID"); field.text = saved?.clientId
            field.autocapitalizationType = .none; field.autocorrectionType = .no
            field.accessibilityIdentifier = "gateway.access.id"
        }
        alert.addTextField { field in
            field.placeholder = String(localized: "Client Secret"); field.text = saved?.clientSecret
            field.isSecureTextEntry = true
            field.accessibilityIdentifier = "gateway.access.secret"
        }
        let apply: (CloudflareAccess?) -> Void = { [weak self] access in
            guard let self, access != saved else { return }
            do {
                try app.setCloudflareAccess(access)
                Haptics.play(.success)
                self.failure = nil
            } catch {
                Haptics.play(.error)
                self.failure = String(localized: "Couldn’t save the Cloudflare Access token. Try again.")
            }
            self.refresh()
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if saved != nil { alert.addAction(UIAlertAction(title: String(localized: "Remove"), style: .destructive) { _ in apply(nil) }) }
        let save = UIAlertAction(title: String(localized: "Save"), style: .default) { [weak alert] _ in
            // Half a token opens nothing: both fields, or it is left as it was.
            guard let access = CloudflareAccess(clientId: alert?.textFields?.first?.text, clientSecret: alert?.textFields?.last?.text) else { return }
            apply(access)
        }
        alert.addAction(save)
        #if !targetEnvironment(macCatalyst)
        alert.preferredAction = save
        #endif
        // [Mac UI check 2026-11-13] Save with a field empty closed the prompt and saved nothing, silently: it waits for both.
        let check = { [weak alert, weak save] in
            let ok = CloudflareAccess(clientId: alert?.textFields?.first?.text, clientSecret: alert?.textFields?.last?.text) != nil
            save?.isEnabled = ok
            #if targetEnvironment(macCatalyst)
            alert?.preferredAction = ok ? save : nil
            #endif
        }
        for field in alert.textFields ?? [] { field.addAction(UIAction { _ in check() }, for: .editingChanged) }
        check()
        presenter.present(alert, animated: true)
    }

    func remove(_ row: GatewayAccountRow) {
        guard !row.isCurrent else { return }
        TextPrompt.confirm(title: String(localized: "Remove \(row.title)?"),
                           message: SignOutWords.remove(row),
                           action: String(localized: "Remove Gateway"), from: router.presenter) { [weak self] in
            guard let self, self.removing == nil else { return }
            self.removing = row.id
            self.failure = nil
            Task {
                do {
                    try await self.gateways?.remove(row.id)
                    Haptics.play(.success)
                    self.failure = nil
                } catch {
                    Haptics.play(.error)
                    self.failure = String(localized: "Couldn’t remove \(row.title). Try again.")
                }
                self.removing = nil
                self.refresh()
            }
        }
    }

    func addGateway() {
        // A sign-in that succeeds switches to the new gateway: Talk or a memo take would end with it.
        GatewaySwitchGuard.confirm(switchingTo: nil, from: router.presenter) { [weak self] in
            guard let self else { return }
            AddGatewayFlow.present(from: self.router.presenter, services: self.services)
        }
    }

    /// A Hermes that Nous hosts, made or picked from Hermes Cloud (App/Gateways/CloudGatewayFlow.swift).
    func addCloudGateway() {
        GatewaySwitchGuard.confirm(switchingTo: nil, from: router.presenter) { [weak self] in
            guard let self else { return }
            CloudGatewayFlow.present(from: self.router.presenter, services: self.services)
        }
    }

    /// The session ended and "Sign in again" was put off (UX study #121): the notice's own action, from here.
    /// The current gateway's agent when it's hosted by Nous and Hermes Cloud has found it.
    var currentCloudURL: URL? {
        guard let url = current?.account.baseURL, CloudGatewayFlow.isCloud(url) else { return nil }
        return url
    }

    /// Nous's word on a hosted gateway's row ("Running · Standard · $0.56 a day"), once Hermes Cloud has listed it.
    func cloudLine(_ row: GatewayAccountRow) -> String? {
        guard CloudGatewayFlow.isCloud(row.account.baseURL), let agent = cloud?.agent(atHost: row.account.baseURL) else { return nil }
        if let busy = cloud?.busy[agent.id] { return busy.words }
        return CloudCopy.gatewayRowLine(agent)
    }

    /// Another Nous-hosted gateway's controls, without switching to it (its ⓘ, as Wi-Fi's).
    func manageCloud(_ row: GatewayAccountRow) {
        guard let cloud else { return }
        if let agent = cloud.agent(atHost: row.account.baseURL) { cloud.open(agent) }
        else { CloudGatewayFlow.present(from: router.presenter, services: services, agent: row.account.baseURL) }
    }

    /// Pull to refresh: Nous's list again.
    func refreshCloud() async {
        await cloud?.refresh()
    }

    func signInAgain() {
        guard let hub = (services as? AppModel)?.offlineHub else { return }
        // A sheet goes first: the app's root changes to the sign-in form.
        if let sheet = router.presenter?.navigationController?.presentingViewController {
            sheet.dismiss(animated: true) { hub.signInAgain() }
        } else {
            hub.signInAgain()
        }
    }

    func signOut() {
        let services = self.services
        let presenter = router.presenter
        // The given name, as everywhere else (#75); the address when the page has no rows.
        let name = current?.title ?? host
        let next = rows.first { !$0.isCurrent }?.title
        let words = SignOutWords.signOut(accountId: services.account?.id, name: name, next: next)
        let alert = UIAlertController(title: words.title, message: words.message, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Sign Out"), style: .destructive) { [weak presenter] _ in
            // A sheet goes first: the app's root changes after a sign-out.
            if let sheet = presenter?.navigationController?.presentingViewController {
                sheet.dismiss(animated: true) { services.signOut() }
            } else {
                services.signOut()
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController, let view = presenter?.view {
            // From the Sign Out row itself (verify round 3: a fixed point near the view's bottom landed in the tab bar
            // on More's stack, and in empty space in the Bots bar's sheet).
            popover.sourceView = view
            let row = signOutFrame.isEmpty ? .null : view.convert(signOutFrame, from: nil)
            popover.sourceRect = row.isNull || !view.bounds.intersects(row)
                ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0) : row
        }
        FailureAlert.topmost(presenter)?.present(alert, animated: true)
    }
}

final class GatewayPageController: UIHostingController<InkBotScaledRoot<GatewayPageView>> {
    let model: GatewayPageModel

    init(services: any AppServices, router: SettingsRouter) {
        let model = GatewayPageModel(services: services, router: router)
        self.model = model
        super.init(rootView: InkBotScaledRoot(GatewayPageView(model: model)))
        title = model.pageTitle
        navigationItem.largeTitleDisplayMode = .never
        model.onTitleChange = { [weak self] title in
            if self?.title != title { self?.title = title }
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Pushed from More's gateway card, its router learns the stack it is on here.
        if model.router.navigation == nil { model.router.navigation = navigationController }
        model.refresh()
        model.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController == nil || isMovingFromParent { model.stop() }
    }
}

/// The form always edits a copy. An invalid pair must never be interpreted as turning off routing.
nonisolated struct GatewayRouteDraft: Equatable {
    var enabled: Bool
    var mode: GatewayRoutes.Mode
    var lan: String
    var remote: String

    init(base: URL, saved: GatewayRoutes?) {
        let local = GatewayAddress.cleartextAllowed(host: base.host ?? "") && !GatewayAddress.throughTailscale(base)
        enabled = saved != nil
        mode = saved?.mode ?? .automatic
        lan = saved?.lan.absoluteString ?? (local ? base.absoluteString : "")
        remote = saved?.remote.absoluteString ?? (local ? "" : base.absoluteString)
    }

    var routes: GatewayRoutes? {
        enabled ? GatewayRoutes(lan: lan, remote: remote, mode: mode) : nil
    }

    func canSave(over saved: GatewayRoutes?) -> Bool {
        if !enabled { return saved != nil }
        guard routes != nil else { return false }
        return saved?.pendingLAN == true || !matches(saved)
    }

    /// A pending LAN is a verification result, never an edit to an address.
    func matches(_ saved: GatewayRoutes?) -> Bool {
        guard let routes, let saved else { return false }
        return routes.mode == saved.mode && routes.lan == saved.lan && routes.remote == saved.remote
    }

    func fieldError(local: Bool) -> String? {
        let text = (local ? lan : remote).trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !text.isEmpty else { return nil }
        guard let url = GatewayRoutes.explicitAddress(text) else {
            return String(localized: "Enter a full address starting with https:// or http://.")
        }
        if !local, url == GatewayRoutes.explicitAddress(lan) {
            return String(localized: "Use different addresses for LAN and remote access.")
        }
        return nil
    }
}

/// Kept by the page, not a recycled List row. Scrolling past the form must not cancel a save.
@MainActor @Observable
final class GatewayRouteEditor {
    let accountID: String
    let base: URL
    let saved: GatewayRoutes?
    let username: String?
    var connection: ConnectionState = .connecting
    var active: URL? {
        didSet {
            guard active != oldValue, !editing, !saving, saved != nil else { return }
            stop()
            lanCheck = nil
            remoteCheck = nil
        }
    }
    var editing = false
    var draft: GatewayRouteDraft {
        didSet {
            guard draft != oldValue else { return }
            stop()
            failure = nil
            lanCheck = nil
            remoteCheck = nil
        }
    }
    private(set) var failure: String?
    private(set) var checking = false
    private(set) var saving = false
    private(set) var lanCheck: GatewayRouting.Probe?
    private(set) var remoteCheck: GatewayRouting.Probe?
    private(set) var remoteLogin: URL?
    var password = "" {
        didSet {
            if remoteLogin != nil, !password.isEmpty { failure = nil }
        }
    }
    @ObservationIgnored private var work: Task<Void, Never>?

    init(account: GatewayAccount, saved: GatewayRoutes?) {
        accountID = account.id
        base = account.baseURL
        username = account.kind == .password ? account.username : nil
        self.saved = saved
        draft = GatewayRouteDraft(base: account.baseURL, saved: saved)
    }

    func stop() {
        stopWork()
        remoteLogin = nil
        password = ""
    }

    private func stopWork() {
        work?.cancel()
        work = nil
        checking = false
        saving = false
    }

    func cancel() {
        stop()
        failure = nil
        draft = GatewayRouteDraft(base: base, saved: saved)
        editing = false
    }

    func check(manual: Bool) {
        guard !checking, !saving, let routes = draft.routes else { return }
        if !manual, !draft.matches(saved) || lanCheck != nil || remoteCheck != nil { return }
        checking = true
        work = Task { [weak self] in
            // Only a deliberate test of both addresses may contact a disabled route.
            if manual || routes.mode == .automatic {
                let report = await GatewayRouting.check(routes)
                guard !Task.isCancelled else { return }
                self?.lanCheck = report.lan
                self?.remoteCheck = report.remote
            } else {
                let local = routes.mode == .lanOnly
                let probe = await GatewayRouting.check(local ? routes.lan : routes.remote, lan: local)
                guard !Task.isCancelled else { return }
                if local { self?.lanCheck = probe } else { self?.remoteCheck = probe }
            }
            self?.checking = false
            self?.work = nil
        }
    }

    var canSubmit: Bool {
        guard !saving else { return false }
        if let remoteLogin {
            guard remoteLogin == draft.routes?.remote, !password.isEmpty else { return false }
        }
        // Reverify saved addresses after a session expires, without requiring a dummy edit.
        return draft.canSave(over: saved) || (editing && saved != nil && draft.routes != nil)
    }

    func save(in app: AppModel) {
        guard canSubmit else { return }
        stopWork()
        let submitted = remoteLogin == nil ? nil : password
        password = ""
        failure = nil
        saving = true
        let routes = draft.routes
        work = Task { [weak self, accountID, saved] in
            do {
                try Task.checkCancellation()
                guard app.gatewayRoutes == saved else { throw GatewayFailure.connectionChanged }
                try await app.setGatewayRoutes(routes, accountID: accountID, remotePassword: submitted)
                // Reauthentication may leave the address pair unchanged and reuse this editor.
                self?.remoteLogin = nil
                self?.editing = false
                Haptics.play(.success)
            } catch {
                guard !Task.isCancelled else { return }
                self?.receiveFailure(error)
                if self?.failure != nil { Haptics.play(.error) }
            }
            self?.saving = false
            self?.work = nil
        }
    }

    func receiveFailure(_ error: any Error) {
        password = ""
        remoteLogin = nil
        guard let issue = error as? GatewayRouteIssue else {
            failure = Self.failureWords(error as? GatewayFailure)
            return
        }
        switch issue {
        case .remoteLoginRequired, .wrongPassword:
            guard let routes = draft.routes, routes.mode != .lanOnly,
                  routes.remote.scheme == "https", username?.isEmpty == false else {
                failure = String(localized: "Sign in to the remote gateway.")
                return
            }
            remoteLogin = routes.remote
            failure = issue == .wrongPassword ? String(localized: "Incorrect password. Try again.") : nil
        case .differentGateway: failure = String(localized: "These addresses lead to different gateways.")
        case .lanLoginRequired: failure = String(localized: "Sign in on the LAN first.")
        case .unverifiedLAN: failure = String(localized: "Connect to the LAN to verify this address.")
        case .httpsRequired: failure = String(localized: "Use HTTPS for remote sign-in.")
        }
    }

    static func failureWords(_ failure: GatewayFailure?) -> String {
        switch failure {
        case .invalidDestination, .invalidURL:
            String(localized: "Check the gateway address.")
        case .notHermes, .hostRejected:
            String(localized: "Couldn’t verify the gateway. Check the address.")
        case .blocked: String(localized: "Access denied. Check permissions.")
        case .authRejected, .sessionEnded, .signedOut:
            String(localized: "Sign in to the gateway again.")
        case .noPassword: String(localized: "Password sign-in is unavailable.")
        case .tls: String(localized: "Check certificate")
        case .timeout: String(localized: "Connection timed out. Try again.")
        case .unreachable, .unavailable, .socketDead:
            String(localized: "Can’t connect. Check the route.")
        case .some(let reason): reason.message
        case nil: String(localized: "Couldn’t save gateway addresses. Try again.")
        }
    }

    var status: String {
        SessionInfoRows.gatewayNote(connection, routes: saved, active: active)
    }
}

private struct GatewayRouteSection: View {
    let app: AppModel
    @Bindable var editor: GatewayRouteEditor
    @FocusState private var passwordFocused: Bool

    private var modifying: Bool { editor.editing || editor.saved == nil }

    var body: some View {
        Section {
            HStack(spacing: dp(SettingsListMetrics.iconGap)) {
                SettingsIndexIcon(symbol: editor.connection == .ready ? "checkmark.circle" : "network")
                InkBotFormRow(value: editor.saved.map { modeTitle($0.mode) }) {
                    Text(editor.status).foregroundStyle(Color.inkBotLabel)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("gateway.routes.status")
            .onAppear { editor.check(manual: false) }
            .onChange(of: editor.active) { _, active in
                if active != nil { editor.check(manual: false) }
            }

            if modifying {
                Toggle("Use LAN and Remote Addresses", isOn: $editor.draft.enabled)
                    .tint(Color.inkBotTint)
                    .disabled(editor.saving)
                    .accessibilityIdentifier("gateway.routes.enabled")
            }
            if editor.draft.enabled {
                address(local: true)
                address(local: false)
                if modifying {
                    Picker("Gateway routing", selection: $editor.draft.mode) {
                        Text(modeTitle(.automatic)).tag(GatewayRoutes.Mode.automatic)
                        Text(modeTitle(.lanOnly)).tag(GatewayRoutes.Mode.lanOnly)
                        Text(modeTitle(.remoteOnly)).tag(GatewayRoutes.Mode.remoteOnly)
                    }
                    .disabled(editor.saving)
                    .accessibilityIdentifier("gateway.routes.mode")
                }
                if editor.remoteLogin == nil {
                    Button { editor.check(manual: true) } label: {
                        if editor.checking { Text("Checking…") } else { Text("Test Both Addresses") }
                    }
                    .disabled(editor.saving || editor.checking || editor.draft.routes == nil)
                    .accessibilityIdentifier("gateway.routes.test")
                }
            } else if editor.saved != nil {
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text("Use the original address after saving.")
                    Text(SettingsRootModel.wrappable(editor.base.absoluteString))
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityLabel(editor.base.absoluteString)
                }
            }
            if !modifying {
                Button("Edit Routes") { editor.editing = true }
                    .accessibilityIdentifier("gateway.routes.edit")
            } else if editor.draft.enabled || editor.saved != nil {
                if let remote = editor.remoteLogin, let username = editor.username {
                    signIn(remote: remote, username: username)
                } else if let failure = editor.failure {
                    Label(failure, systemImage: InkBotTone.danger.defaultSymbolName)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("gateway.routes.failure")
                        .onAppear { InkBotAnnounce.say(failure, priority: .high, coalesce: true) }
                }
                Button { submit() } label: {
                    if editor.saving {
                        Text("Verifying…")
                    } else if editor.remoteLogin != nil {
                        Text("Sign In and Save")
                    } else {
                        Text("Verify and Save")
                    }
                }
                .disabled(!editor.canSubmit)
                .accessibilityIdentifier("gateway.routes.save")
                if editor.saved != nil || editor.saving || editor.remoteLogin != nil {
                    Button("Cancel") {
                        editor.cancel()
                        editor.check(manual: false)
                    }
                        .accessibilityIdentifier("gateway.routes.cancel")
                }
            }
        } header: {
            InkBotSectionLabel { Text("Connection Routes") }
        } footer: {
            if modifying, editor.draft.enabled, editor.remoteLogin == nil {
                InkBotSectionFooter {
                    Text("Use two trusted addresses for the same gateway. Both can receive your session. HTTP is not encrypted.")
                }
            }
        }
    }

    private func submit() {
        guard editor.canSubmit else { return }
        passwordFocused = false
        editor.save(in: app)
    }

    private func signIn(remote: URL, username: String) -> some View {
        InkBotField(label: String(localized: "Remote sign-in · \(username)"), error: editor.failure) {
            VStack(alignment: .leading, spacing: dp(InkBotSpace.s6)) {
                Text(SettingsRootModel.wrappable(remote.absoluteString))
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(remote.absoluteString)
                SecureField("Password", text: $editor.password)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .focused($passwordFocused)
                    .submitLabel(.go)
                    .onSubmit { submit() }
                    .disabled(editor.saving)
                    .accessibilityIdentifier("gateway.routes.password")
                    .onAppear { passwordFocused = !editor.saving }
                    .onChange(of: editor.failure) { _, failure in
                        if failure != nil { passwordFocused = true }
                    }
            }
        }
    }

    private func modeTitle(_ mode: GatewayRoutes.Mode) -> String {
        switch mode {
        case .automatic: String(localized: "Prefer LAN automatically")
        case .lanOnly: String(localized: "LAN only")
        case .remoteOnly: String(localized: "Remote only")
        }
    }

    private func address(local: Bool) -> some View {
        let label = local ? String(localized: "LAN address") : String(localized: "Remote address")
        let id = local ? "gateway.routes.lan" : "gateway.routes.remote"
        let text = local ? $editor.draft.lan : $editor.draft.remote
        let probe = local ? editor.lanCheck : editor.remoteCheck
        let pending = local && editor.saved?.pendingLAN == true && editor.draft.matches(editor.saved)
        return VStack(alignment: .leading, spacing: dp(6)) {
            LabeledContent {
                if editor.checking {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking…")
                } else if pending, probe?.issue == nil || probe?.issue == .notOnLAN {
                    Text("Pending verification")
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityIdentifier(id + ".result")
                } else if let probe {
                    Text(probeWords(probe))
                        .foregroundStyle(Color.inkBotLabel2)
                        .monospacedDigit()
                        .accessibilityIdentifier(id + ".result")
                }
            } label: {
                Text(label).font(Font.inkBot(.subheadline, weight: .semibold))
            }
            .font(Font.inkBot(.subheadline))
            if modifying {
                TextField(label, text: text, prompt: Text(verbatim: "https://…"))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(editor.saving)
                    .accessibilityIdentifier(id)
                if let error = editor.draft.fieldError(local: local) {
                    Text(error).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotRed)
                }
            } else {
                Text(SettingsRootModel.wrappable(text.wrappedValue))
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(text.wrappedValue)
                    .accessibilityIdentifier(id)
            }
        }
    }

    private func probeWords(_ probe: GatewayRouting.Probe) -> String {
        switch probe.issue {
        case .notOnLAN: return String(localized: "No local network")
        case .timeout: return String(localized: "Timed out")
        case .unreachable: return String(localized: "Unreachable")
        case .tls: return String(localized: "Check certificate")
        case .unexpectedResponse: return String(localized: "Check address or access controls")
        case nil:
            if let ms = probe.milliseconds { return String(localized: "Reachable · \(ms) ms") }
            return String(localized: "Unreachable")
        }
    }
}

struct GatewayPageView: View {
    @Bindable var model: GatewayPageModel

    /// The account stays keyed to the sign-in address, even while the socket is on the other route.
    private var addressLabel: String {
        model.routes?.saved == nil ? String(localized: "Address") : String(localized: "Original address")
    }

    @ViewBuilder private var connectionSettings: some View {
        #if targetEnvironment(macCatalyst)
        let rows = SettingsRootView.movedFromMore()
        #else
        let rows: [MoreRow] = []
        #endif
        let directory = SettingsDirectory(services: model.services, moreRows: rows)
        Section {
            if let context = MorePages.context, context.account.id == model.services.account?.id,
               let page = MorePages.pages.first(where: { $0.id == "usage" }),
               let row = MorePages.row(page), !row.dimmed {
                SettingsUsageCard(context: context, row: row, router: model.router)
                    .id(context.account.id)
            }
            ForEach(directory.children[.gateway] ?? []) { item in
                SettingsLink(item: item, router: model.router, moreRows: rows)
            }
        } header: { InkBotSectionLabel { Text("Current Connection") } }
    }

    var body: some View {
        ScrollViewReader { proxy in
        List { Group {
            // Hosted by Nous: the agent itself comes first (its power and settings), then the gateway's own sections.
            if let url = model.currentCloudURL, let cloud = model.cloud {
                CloudGatewayPanel(model: cloud, host: url)
            }
            Section {
                ForEach(model.rows) { row in
                    GatewayRowView(row: row, switching: model.switching == row.id, removing: model.removing == row.id,
                                   editing: model.editing, rename: { model.rename(row) }, remove: { model.remove(row) },
                                   cloudLine: model.cloudLine(row), update: model.update(row),
                                   manage: CloudGatewayFlow.isCloud(row.account.baseURL) && !row.isCurrent ? { model.manageCloud(row) } : nil)
                        .contentShape(Rectangle())
                        .onTapGesture { if !model.editing { model.tap(row) } }
                        .accessibilityAddTraits(row.isCurrent ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("gateway-row-\(row.title)")
                        .springSwipeActions {
                            if !row.isCurrent {
                                // Red, but not the destructive role: that role animates the row out at once, before the
                                // confirm, and the list's own update then crashed (row counts disagreed).
                                SwipeCommand(String(localized: "Remove"), "minus.circle", InkBotPalette.actionRed) { model.remove(row) }
                            }
                            SwipeCommand(String(localized: "Rename"), "pencil", InkBotPalette.actionBlue) { model.rename(row) }
                        }
                        .contextMenu {
                            if CloudGatewayFlow.isCloud(row.account.baseURL), !row.isCurrent {
                                Button(CloudCopy.manageAgent, systemImage: "cloud") { model.manageCloud(row) }
                            }
                            Button("Rename…", systemImage: "pencil") { model.rename(row) }
                            if !row.isCurrent {
                                Button("Remove…", systemImage: "minus.circle", role: .destructive) { model.remove(row) }
                            }
                        }
                }
                Button { model.addGateway() } label: {
                    if DeviceWord.isMac { Text("Add Gateway…") }
                    else { SettingsRowLabel(title: String(localized: "Add Gateway…"), systemImage: "plus") }
                }
                .accessibilityIdentifier("gateway.add")
                .inkBotMacPushButton(leading: true)   // [mac] Stress test 2026-10-28 #51: a push button under the list's rows, at its leading edge
                .inkBotMacSettingsControl()   // [mac] Stress test 2026-10-28 round 10: 59 pt like the rows (it was 62)
                Button { model.addCloudGateway() } label: {
                    if DeviceWord.isMac { Text(CloudCopy.menuTitle) }
                    else { SettingsRowLabel(title: CloudCopy.menuTitle, systemImage: "cloud") }
                }
                .accessibilityIdentifier("gateway.add-cloud")
                .inkBotMacPushButton(leading: true)
                .inkBotMacSettingsControl()
            } header: { InkBotSectionLabel {
                HStack {
                    Text("Gateways")
                    Spacer()
                    if model.rows.count >= 2 {
                        Button(model.editing ? String(localized: "Done") : String(localized: "Edit")) {
                            InkBotMotion.withAnimation { model.editing.toggle() }
                        }
                        .font(Font.inkBot(.subheadline, weight: model.editing ? .semibold : .regular))
                        .textCase(nil)
                        .accessibilityIdentifier("gateway.edit")
                    }
                }
            } } footer: {
                if let failure = model.failure {
                    InkBotSectionFooter {
                        Text(failure).foregroundStyle(Color.inkBotRed)
                    }
                }
            }

            connectionSettings

            if let app = model.services as? AppModel, let routes = model.routes {
                GatewayRouteSection(app: app, editor: routes).id(ObjectIdentifier(routes))
            }

            if model.canShowAllGateways {
                Section {
                    Toggle(isOn: Binding(get: { model.allGateways }, set: { model.setAllGateways($0) })) {
                        Text(model.rows.contains(where: { $0.account.isOpenClaw }) ? String(localized: "Show All Hermes Gateways Together") : String(localized: "Show All Gateways Together"))
                            .foregroundStyle(Color.inkBotLabel)
                    }
                    .tint(Color.inkBotTint)
                    .accessibilityIdentifier("gateway.all-gateways")
                }
            }

            Section {
                if model.signedOut {
                    Button("Sign In Again") { model.signInAgain() }
                        .accessibilityIdentifier("gateway.sign-in-again")
                }
                // Hosted by Nous and found there: its name is the agent's (the Agent section renames it on Nous).
                if let current = model.current, model.currentCloudURL.flatMap({ model.cloud?.agent(atHost: $0) }) == nil {
                    Button { model.rename(current) } label: {
                        // A name given is a value (secondary, as Account below); none yet is an invitation (tint).
                        LabeledContent {
                            HStack(spacing: dp(6)) {
                                // [mac] Stress test 2026-10-28 #85: on the Mac a name given is grey like the others and has
                                // no chevron (Rename asks in a prompt; it doesn't push a page). Mac polish #97: none yet
                                // is tinted there too, or "Add Name…" read as a value you can't change.
                                Text(current.label ?? String(localized: "Add Name…"))
                                    .foregroundStyle(current.label == nil ? Color.inkBotTintText : Color.inkBotLabel2)
                                if !DeviceWord.isMac {
                                    SettingsChevron()
                                }
                            }
                        } label: {
                            Text("Name").foregroundStyle(Color.inkBotLabel)
                        }
                    }
                    .accessibilityIdentifier("gateway.name")
                    .accessibilityLabel(String(localized: "Name"))
                    .accessibilityValue(current.label ?? String(localized: "None"))
                    .accessibilityHint("Renames this gateway on this \(DeviceWord.name)")
                }
                Group {
                    if DeviceWord.isMac {
                        // [mac] Stress test 2026-10-28 #85: the address is a value on the right, as Name, Account and
                        // Saved Sign-In are (it put its value under a grey label). It still breaks between its parts.
                        LabeledContent {
                            Text(SettingsRootModel.wrappable(model.address))
                                .foregroundStyle(Color.inkBotLabel2)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(model.address)
                        } label: {
                            Text(addressLabel).foregroundStyle(Color.inkBotLabel)
                        }
                    } else {
                        // [gateway-rows] Owner 2026-11-10 (design pick 25): an address that fits is a value on the
                        // right of its row, as Name, Account and Saved Sign-In are; a longer one keeps the label over
                        // it, breaking only between its parts.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: dp(12)) {
                                Text(addressLabel).foregroundStyle(Color.inkBotLabel).fixedSize()
                                Spacer(minLength: 12)
                                Text(model.address).foregroundStyle(Color.inkBotLabel2).lineLimit(1).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: dp(4)) {
                                Text(addressLabel).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                                // Breaks only between the address's parts; VoiceOver and Copy get the plain address.
                                Text(SettingsRootModel.wrappable(model.address))
                                    .font(Font.inkBot(.body))
                                    .foregroundStyle(Color.inkBotLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel(model.address)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(addressLabel)
                        .accessibilityValue(model.address)
                    }
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = model.address; Haptics.play(.success) }
                }
                // Stress test 2026-10-28 #85 (both): every value in one colour (the system's secondary grey differed
                // from Name's).
                LabeledContent { Text(model.accountName).foregroundStyle(Color.inkBotLabel2) } label: { Text("Account").foregroundStyle(Color.inkBotLabel) }
                // [cf-access] A Hermes of your own may stand behind Cloudflare Access; one Nous hosts never does.
                if model.current != nil, model.currentCloudURL == nil {
                    Button { model.editAccess() } label: {
                        LabeledContent {
                            Text(model.hasAccess ? String(localized: "On") : String(localized: "Off")).foregroundStyle(Color.inkBotLabel2)
                        } label: {
                            Text("Cloudflare Access").foregroundStyle(Color.inkBotLabel)
                        }
                    }
                    .accessibilityIdentifier("gateway.access")
                    .accessibilityHint("Sets a Cloudflare Access service token for this gateway")
                }
                LabeledContent {
                    Text(model.rows.first(where: \.isCurrent)?.hasSession == false ? String(localized: "None") : String(localized: "\(DeviceWord.system) Keychain")).foregroundStyle(Color.inkBotLabel2)
                } label: { Text("Saved Sign-In").foregroundStyle(Color.inkBotLabel) }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gateway.keychain")
            } header: { InkBotSectionLabel {
                Text("Connection")
            } }

            // Where to restart or update this gateway: Status & Maintenance, one tap from its own page (UX study #189).
            // [status-page] The row says the page's own name, as More does (owner 2026-11-03: one page, one name).
            if let open = SettingsHooks.commandCenter?() {
                Section {
                    // [mac] Stress test 2026-10-28 #85: the page's only icon, alone among plain rows; the Mac drops it.
                    NavRow(title: CommandCenterNames.page, systemImage: DeviceWord.isMac ? nil : "gauge.with.dots.needle.67percent") {
                        let page = open()
                        page.navigationItem.largeTitleDisplayMode = .never
                        model.router.push(page)
                    }
                    .accessibilityIdentifier("gateway.command-center")
                }
            }

            if let url = model.currentCloudURL, let cloud = model.cloud {
                CloudGatewayDeleteSection(model: cloud, host: url)
            }

            Section {
                Button("Sign Out", role: .destructive) { model.signOut() }
                    .accessibilityIdentifier("gateway.sign-out")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.signOutFrame = $0 }
                    .inkBotMacFormButton(destructive: true)   // [mac] Stress test 2026-10-28 #51: a red push button under the form, not alone in a card
            }
            .id("gateway.sign-out")
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .refreshable { await model.refreshCloud() }
        #if DEBUG
        .task {
            // Screenshots: `-InkBotDebugGatewaysScroll gateways|bottom` (App/Debug/DebugHooks.swift).
            guard let target = UserDefaults.standard.string(forKey: "InkBotDebugGatewaysScroll") else { return }
            try? await Task.sleep(for: .seconds(4))       // after the Hermes Cloud panel has drawn above
            if let first = model.rows.first?.id { proxy.scrollTo(first, anchor: .center) }
            guard target == "bottom" else { return }
            try? await Task.sleep(for: .seconds(1))     // Sign Out is drawn once the list is near it
            proxy.scrollTo("gateway.sign-out", anchor: .bottom)
        }
        #endif
        }
        .inkBotSettingsList()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            // This page owns the secret even if the form row scrolled out of view.
            model.routes?.password = ""
        }
        .onReceive(NotificationCenter.default.publisher(for: LiveGatewayClient.routeChanged)) { _ in
            // A handover may keep the same account and remain ready throughout.
            model.routes?.active = ((model.services as? AppModel)?.client as? LiveGatewayClient)?.activeGatewayRoute
        }
        .accessibilityIdentifier("gateway.list")
    }
}

struct GatewayRowView: View {
    let row: GatewayAccountRow
    let switching: Bool
    let removing: Bool
    let editing: Bool
    let rename: () -> Void
    let remove: () -> Void
    /// Hosted by Nous: its state and price a day, in place of the usual subtitle.
    var cloudLine: String? = nil
    /// [update-flow] Its Hermes version and update.
    var update: GatewayRowUpdate? = nil
    /// Hosted by Nous and not in use: ⓘ opens its controls without switching.
    var manage: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the check (or the Edit buttons) goes under the text, so the address keeps the width.
        let large = typeSize.isAccessibilitySize || (!DeviceWord.isMac && editing && typeSize >= .xxLarge)
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(6))) : AnyLayout(HStackLayout(spacing: dp(12)))
        layout {
            // [mac] Stress test 2026-10-31: the Mac's option list, a radio leading the row as on every other page (#51);
            // the ✓ sat at the far end, about 600 pt from the gateway it marked.
            HStack(alignment: .firstTextBaseline, spacing: DeviceWord.isMac ? MacForm.radioGap : 0) {
            InkBotRadioMark(selected: row.isCurrent)
            VStack(alignment: .leading, spacing: dp(4)) {
                let heading = large
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(InkBotSpacing.titleGap)))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: dp(InkBotSpacing.fieldGap)))
                heading {
                    Text(SettingsRootModel.wrappable(row.title))
                        .font(Font.inkBot(.body))
                        .foregroundStyle(Color.inkBotLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(row.title)
                    if row.account.isOpenClaw {
                        Text(GatewayEngine.openclaw.displayName)
                            .font(Font.inkBot(.caption, weight: .semibold))
                            .foregroundStyle(Color.inkBotTintText)
                            .padding(.horizontal, dp(6))
                            .padding(.vertical, dp(2))
                            .background(Capsule().fill(Color.inkBotTint.opacity(InkBotAlpha.border)))
                            .accessibilityIdentifier("gateway-row-engine-openclaw")
                    }
                }
                let subtitle = switching ? String(localized: "Switching…") : removing ? String(localized: "Removing…") : cloudLine ?? row.subtitle
                if !subtitle.isEmpty {
                    Text(SettingsRootModel.wrappable(subtitle))
                        // [mac] Stress test 2026-10-28 round 10: the subtitle size of every other Settings row (it read as
                        // body size beside them).
                        .font(DeviceWord.isMac ? MacType.footnoteFont : Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(subtitle)
                }
                if let update, !switching, !removing { updateLine(update) }
            }
            }
            if !large { Spacer(minLength: 16) }
            if removing {
                ProgressView()
            } else if editing {
                Button("Rename", action: rename).buttonStyle(.borderless)
                if !row.isCurrent {
                    Button("Remove", role: .destructive, action: remove).buttonStyle(.borderless)
                }
            } else if switching {
                ProgressView()
            } else if row.isCurrent {
                if !DeviceWord.isMac {
                    Image(systemName: "checkmark")
                        .font(Font.inkBot(.body, weight: .semibold))
                        .foregroundStyle(Color.inkBotTint)
                        .accessibilityHidden(true)
                }
            } else if let news = GatewayNews.newsLabel(row.news) {
                Text(news).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotTintText)
            }
            if let action = update?.update, !editing, !removing, !switching {
                // [update-flow] Update Hermes on this gateway, in use or not: the sheet names it.
                Button("Update", action: action)
                    .inkBotMacBordered()   // [mac-ui-issues] the Mac's push button, as Add Gateway… under it (was a tinted pill)
                    .controlSize(.small)
                    .accessibilityLabel(String(localized: "Update Hermes on \(row.title)"))
                    .accessibilityIdentifier("gateway-row-update-\(row.title)")
            }
            if let manage, !editing, !removing {
                Button(action: manage) {
                    Image(systemName: "info.circle").font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotTint)
                        .frame(minWidth: DeviceWord.isMac ? nil : 44, minHeight: DeviceWord.isMac ? nil : 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(CloudCopy.manageAgent)
                .accessibilityIdentifier("gateway-row-manage-\(row.title)")
            }
        }
        .accessibilityElement(children: editing || manage != nil || update?.update != nil || update?.run != nil ? .contain : .combine)
    }

    private func versionText(_ update: GatewayRowUpdate) -> Text {
        let version = Text(update.version ?? "").foregroundStyle(Color.inkBotLabel2)
        guard let available = update.available else { return version }
        let tail = Text(available).foregroundStyle(Color.inkBotTintText)
        return update.version == nil ? tail : version + Text(" · ").foregroundStyle(Color.inkBotLabel2) + tail
    }

    /// [update-flow] "Hermes 0.22.5 · 0.23.0 available", or "Updating Studio…" with the step under way (a tap: the sheet).
    @ViewBuilder private func updateLine(_ update: GatewayRowUpdate) -> some View {
        let font = DeviceWord.isMac ? MacType.footnoteFont : Font.inkBot(.footnote)
        if let run = update.run {
            Button { run.show(from: update.from) } label: {
                HStack(spacing: dp(6)) {
                    if run.isRunning { ProgressView().controlSize(.mini) }
                    Text(run.isRunning ? (run.rowStatus.map { "\(run.rowTitle) \($0)" } ?? run.rowTitle) : run.headline)
                        .font(font)
                        .foregroundStyle(Color.inkBotTintText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Shows the update")
            .accessibilityIdentifier("gateway-row-updating-\(row.title)")
        } else {
            // One Text, so a narrow row wraps it as a sentence ("Update available" stood in its own two-line column).
            versionText(update)
                .font(font)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("gateway-row-version-\(row.title)")
        }
    }
}

/// [update-flow] What a gateway row shows about its Hermes.
struct GatewayRowUpdate {
    var version: String?
    var available: String?
    var run: HermesUpdate?
    var update: (() -> Void)?
    /// [mac] Where the run's sheet goes: this page, so the Settings window's own, not the main window behind it (Mac
    /// polish #36).
    weak var from: UIViewController?
}
