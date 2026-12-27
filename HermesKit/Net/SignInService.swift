// The facade the sign-in screen and the app model use (spec 01 §4, §5, §6, §17). Every failure it throws is a
// `GatewayFailure` whose `message` is ready to show (empty for a cancelled Nous sheet).

import Foundation
import UIKit

nonisolated enum GatewayRouteIssue: Error, Equatable {
    case remoteLoginRequired, wrongPassword, differentGateway, lanLoginRequired, unverifiedLAN, httpsRequired
}

@MainActor final class SignInService {
    enum RestoreState: Equatable {
        /// A saved session: show the app from cache at once; `client(for:)` checks the session as it connects.
        case signedIn(GatewayAccount)
        /// No usable session. `prefill` is the address (and username) of an account whose session ended.
        case signedOut(prefill: Prefill?)
        /// Keychain couldn't be read (locked before first unlock, unreadable…): say so and retry.
        case unavailable(GatewayFailure)

        /// For the diagnostic log (no address or name).
        var logLabel: String {
            switch self {
            case .signedIn(let account): "signed in (\(account.kind))"
            case .signedOut(let prefill): prefill == nil ? "signed out" : "session ended"
            case .unavailable(let failure): "keychain unavailable: \(failure.message)"
            }
        }
    }

    struct Prefill: Equatable, Sendable {
        var address: String
        var username: String?
        var engine: GatewayEngine = .hermes
    }

    let store: AccountStore
    private var activeClient: (any GatewayClient)?
    /// [all-gateways] Secondary clients kept live alongside `activeClient` when All Gateways Together is on.
    private var pooledClients: [String: any GatewayClient] = [:]
    private var signingIn = false
    #if DEBUG
    /// Optional client factory for DEBUG demo harnesses (`-InkBotDemoAllGateways`) using real `AppModel` + `MultiGatewayPool`.
    var debugClientFactory: ((GatewayAccount) -> (any GatewayClient)?)?
    #endif

    /// [ssh] The tunnels and this device's SSH key (tests bring their own).
    private let tunnels: SSHTunnels
    private let identity: SSHIdentity

    init(store: AccountStore = AccountStore(), tunnels: SSHTunnels = .shared, identity: SSHIdentity = .app) {
        self.store = store
        self.tunnels = tunnels
        self.identity = identity
    }

    var savedAccounts: [GatewayAccount] { store.accounts }
    var currentAccount: GatewayAccount? { store.current }

    // MARK: Probe

    /// Which sign-in buttons to show for the typed address (spec 01 §4.1). Never sends credentials.
    /// [cf-access] `access`: the address's Cloudflare Access token, when the form holds one.
    func probe(_ address: String, access: CloudflareAccess? = nil) async -> ProbeResult {
        if let base = try? GatewayAddress.validated(GatewayAddress.normalizeOpenClawTyped(address)) {
            let choices = savedRoutes(at: base)
            if let routes = choices.first {
                guard choices.count == 1 else { return .unknown }
                let routing = GatewayRouting()
                routing.configure(base: base, routes: routes)
                await routing.resolve()
                guard let target = routing.active else { return .unknown }
                return await SignInFlows.probe(validatedBase: target, access: target == base ? access : nil)
            }
        }
        return await SignInFlows.probe(address, access: access)
    }

    private func savedRoutes(at base: URL) -> Set<GatewayRoutes> {
        Set(store.accounts.filter { $0.baseURL == base }.compactMap { store.stored($0)?.routes })
    }

    /// [cf-access] The Cloudflare Access token saved with a gateway at this address, for the form to start from
    /// (an ended session's form, "Sign In Again", another account on the same Hermes).
    func savedAccess(for address: String) -> CloudflareAccess? {
        guard let base = try? GatewayAddress.validated(GatewayAddress.normalizeTyped(address)) else { return nil }
        return store.accounts.lazy.compactMap { self.store.stored($0) }
            .first { $0.access != nil && URL(string: $0.url)?.absoluteString == base.absoluteString }?.access
    }

    /// [cf-access] Sets or clears a saved gateway's token (Settings › Gateway). The gateway in use connects again
    /// with it: its client is ended here and the caller asks `client(for:)` for the new one.
    func setAccess(_ access: CloudflareAccess?, for account: GatewayAccount) throws -> Bool {
        guard try store.setAccess(access, for: account) else { return false }
        discardClient(for: account)
        return true
    }

    /// Validate a draft separately from the live client. A password is only ever used on
    /// the explicitly selected HTTPS origin. A failed edit cannot log the primary session out.
    @discardableResult
    func validateRoutes(_ routes: GatewayRoutes?, for account: GatewayAccount,
                        remotePassword: String? = nil,
                        reservation: GatewayConnection.RouteReservation? = nil) async throws -> StoredAccount {
        reservation?.discard()
        var completed = false
        defer { if !completed { reservation?.discard() } }
        let vault = store.vault
        await vault.flush()
        try Task.checkCancellation()
        guard let stored = try vault.load()?.active, stored.gatewayAccount?.id == account.id,
              stored.hasSession, !stored.isOpenClaw, stored.ssh == nil,
              stored.routes == store.stored(account)?.routes else { throw GatewayFailure.connectionChanged }
        let candidates: [GatewayRoutes?]
        var next = stored
        next.routes = routes
        if stored.routeSession?.endpoint != routes?.remote { next.routeSession = nil }
        if remotePassword != nil, routes?.remote.scheme != "https" { throw GatewayRouteIssue.httpsRequired }
        // Don't probe both networks twice for a first-time HTTPS binding. The form
        // displays the exact origin before submit. Verify status before sending any password.
        if let routes, routes.mode != .lanOnly, routes.remote.scheme == "https",
           routes.remote != account.baseURL, !stored.isNous, remotePassword == nil,
           next.routeSession == nil, stored.routes?.remote != routes.remote {
            throw GatewayRouteIssue.remoteLoginRequired
        }
        if let routes, routes.mode == .automatic {
            let report = await GatewayRouting.check(routes)
            candidates = try Self.validationRoutes(routes, report: report, stored: stored)
            // Only new, unreachable LANs are pending. The original signed-in LAN is already
            // trusted, even if the user is on cellular when adding their external address.
            let pending = !report.lan.available && !Self.knownLAN(routes.lan, stored: stored)
            next.routes = GatewayRoutes(lan: routes.lan.absoluteString, remote: routes.remote.absoluteString,
                                        mode: .automatic, pendingLAN: pending)
        } else {
            let lan = routes?.mode == .lanOnly
            let url = routes.map { lan ? $0.lan : $0.remote } ?? account.baseURL
            let probe = await GatewayRouting.check(url, lan: lan)
            if let failure = Self.routeProbeFailure(probe, url: url, stored: stored) { throw failure }
            candidates = [routes]
        }

        // Compare only freshly opened routes, never an epoch cached from before a restart.
        var epoch: String?
        for candidate in candidates {
            try Task.checkCancellation()
            guard currentAccount?.id == account.id, store.stored(account)?.routes == stored.routes else {
                throw GatewayFailure.connectionChanged
            }
            let external = candidate?.mode == .remoteOnly
            let target = candidate.map { external ? $0.remote : $0.lan } ?? account.baseURL
            let separate = external && !stored.isNous && target != account.baseURL && target.scheme == "https"
            var loginTransport = separate && remotePassword != nil ? HTTPTransport() : nil
            defer { loginTransport?.invalidate() }
            if separate {
                if let password = remotePassword, !password.isEmpty, let loginTransport {
                    next.routeSession = try await Self.loginRemote(target, password: password, stored: stored,
                                                                  transport: loginTransport)
                } else if next.routeSession == nil {
                    throw GatewayRouteIssue.remoteLoginRequired
                }
            } else if external, !stored.isNous, target.scheme == "http",
                      !GatewayAddress.cleartextAllowed(host: target.host ?? "") {
                throw GatewayRouteIssue.httpsRequired
            }
            do {
                // When both addresses answered we still prefer the LAN. Only a sole remote
                // winner can become the new client's socket without another selection.
                let result = try await GatewayConnection.validateRoute(stored: next, routes: candidate,
                    loginTransport: loginTransport, reservation: external && candidates.count == 1 ? reservation : nil)
                loginTransport = nil // validateRoute either disposed of this transport or reserved it.
                if let epoch, result.epoch != epoch { throw GatewayRouteIssue.differentGateway }
                epoch = result.epoch
                if !result.cookies.isEmpty {
                    if separate { next.routeSession?.cookies = result.cookies }
                    else if target == account.baseURL { next.cookies = result.cookies }
                }
            } catch let error as GatewayFailure where error == .blocked || error.isRejection {
                if separate && remotePassword == nil { throw GatewayRouteIssue.remoteLoginRequired }
                if candidate?.mode == .lanOnly { throw GatewayRouteIssue.lanLoginRequired }
                throw error
            }
        }
        try Task.checkCancellation()
        completed = true
        return next
    }

    nonisolated private static func loginRemote(_ endpoint: URL, password: String,
                                                stored: StoredAccount, transport: HTTPTransport) async throws -> GatewayRouteSession {
        guard endpoint.scheme == "https", !stored.isNous else { throw GatewayRouteIssue.httpsRequired }
        do {
            let login = try await SignInFlows.passwordSignIn(base: endpoint, username: stored.username,
                password: password, transport: transport, verifyPrincipal: true)
            guard !login.cookies.isEmpty else { throw GatewayFailure.blocked }
            guard stored.provider == nil || login.provider == stored.provider,
                  GatewayRouteSession.compatibleScopes(stored.cookies ?? [], login.cookies) else {
                throw GatewayRouteIssue.differentGateway
            }
            return GatewayRouteSession(endpoint: endpoint, cookies: login.cookies)
        } catch GatewayFailure.authRejected {
            throw GatewayRouteIssue.wrongPassword
        }
    }

    nonisolated static func knownLAN(_ lan: URL, stored: StoredAccount) -> Bool {
        if lan == stored.gatewayAccount?.baseURL { return true }
        guard let saved = stored.routes else { return false }
        return saved.lan == lan && !saved.pendingLAN && saved.mode != .remoteOnly
    }

    nonisolated private static func routeProbeFailure(_ probe: GatewayRouting.Probe, url: URL,
                                                       stored: StoredAccount) -> GatewayFailure? {
        if probe.available { return nil }
        switch probe.issue {
        case .timeout: return .timeout
        case .tls: return .tls
        case .unexpectedResponse:
            // An Access-protected original endpoint may hide public status. Only the already
            // configured origin gets its Access headers, and must still pass the socket check.
            return stored.access != nil && url == stored.gatewayAccount?.baseURL ? nil : .notHermes
        default: return .unreachable
        }
    }

    /// Force each check to its own endpoint. An automatic fallback could otherwise make a
    /// broken edit appear to work. A previously active route may be away on this network.
    nonisolated static func validationRoutes(_ routes: GatewayRoutes, report: GatewayRouting.Report,
                                             stored: StoredAccount) throws(GatewayFailure) -> [GatewayRoutes] {
        guard routes.mode == .automatic, report.mode == .automatic else { throw .invalidDestination }
        var known = Set([stored.gatewayAccount?.baseURL].compactMap { $0 })
        if let previous = stored.routes {
            if previous.mode != .remoteOnly && !previous.pendingLAN { known.insert(previous.lan) }
            if previous.mode != .lanOnly { known.insert(previous.remote) }
        }
        var candidates: [GatewayRoutes] = []
        for (url, result, mode) in [(routes.lan, report.lan, GatewayRoutes.Mode.lanOnly),
                                    (routes.remote, report.remote, .remoteOnly)] {
            if let failure = routeProbeFailure(result, url: url, stored: stored) {
                if failure == .unreachable || failure == .timeout {
                    if known.contains(url) || (mode == .lanOnly && report.remote.available) { continue }
                }
                throw failure
            }
            guard let fixed = GatewayRoutes(lan: routes.lan.absoluteString, remote: routes.remote.absoluteString,
                                            mode: mode) else { throw .invalidDestination }
            candidates.append(fixed)
        }
        guard !candidates.isEmpty else { throw .unreachable }
        return candidates
    }

    func setRoutes(_ routes: GatewayRoutes?, for account: GatewayAccount, validated: StoredAccount? = nil,
                   reservation: GatewayConnection.RouteReservation? = nil) throws {
        defer { reservation?.discard() }
        try Task.checkCancellation()
        try store.setRoutes(routes, for: account, validated: validated)
        discardClient(for: account)
        // The vault may have kept a concurrently renewed session. Compare against its
        // committed snapshot before releasing a single event from the isolated socket.
        if let reservation, let validated, let committed = store.storedCurrent,
           committed == validated, committed.gatewayAccount?.id == account.id,
           let client = reservation.makeClient(for: committed, vault: store.vault) {
            activeClient = client
        }
    }

    private func discardClient(for account: GatewayAccount) {
        if let activeClient, activeClient.account.id == account.id {
            activeClient.shutdown()
            self.activeClient = nil
        }
        if let pooled = pooledClients.removeValue(forKey: account.id) {
            pooled.shutdown()
        }
    }

    // MARK: Sign in

    /// Typed password sign-in: one attempt per call (never retried). Saves the account and makes it current.
    func signInWithPassword(address: String, username: String, password: String, label: String? = nil,
                            access: CloudflareAccess? = nil) async throws -> GatewayAccount {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !user.isEmpty, !password.isEmpty else {
            throw GatewayFailure.missingFields
        }
        let base = try GatewayAddress.validated(GatewayAddress.normalizeTyped(address))
        let key = GatewayAddress.accountKey(url: base.absoluteString, username: user)
        let prior = store.accounts.lazy.compactMap { self.store.stored($0) }.first { $0.key == key }
        let routes = prior?.routes
        if routes == nil, base.scheme != "https", !savedRoutes(at: base).isEmpty { throw GatewayFailure.insecureURL }
        guard routes != nil || GatewayAddress.reachable(base) else { throw GatewayFailure.tailscaleOff }
        try beginSignIn()
        defer { signingIn = false }
        let transport = HTTPTransport(headers: access?.headers ?? [:])
        // Never forward a typed password across origins based on automatic routing.
        do {
            let (provider, cookies) = try await SignInFlows.passwordSignIn(base: base, username: user, password: password, transport: transport)
            var stored = StoredAccount(url: base.absoluteString, username: user, cookies: cookies, provider: provider,
                                       label: Self.accountLabel(label), access: access)   // [onboarding] the optional Name, kept on this phone only
            if let routes, routes.remote != base, routes.remote.scheme == "https" {
                stored.routeSession = store.vault.peek(key)?.routeSession.flatMap { $0.endpoint == routes.remote ? $0 : nil }
                    ?? GatewayRouteSession(endpoint: routes.remote, cookies: [])
            }
            try await store.saveOffMain(stored)
            return adopt(store.storedCurrent ?? stored, transport: transport, verified: true)
        } catch {
            transport.invalidate()
            throw GatewayFailure.from(error)
        }
    }

    /// Sign in with Nous in the system sheet, presented over `anchor`.
    func signInWithNous(address: String, anchor: UIWindow?, label: String? = nil, access: CloudflareAccess? = nil) async throws -> GatewayAccount {
        // [cf-access] A saved service token opens the access web view, which sends it on every visit to the gateway.
        try await signInWithNous(address: address,
                                 browser: WebAuthBrowser(anchor: anchor, isPrivate: NousSheetLogin.isPrivate, headers: access?.headers ?? [:]),
                                 label: label, access: access)
    }

    /// Sign in with Nous with any browser (tests drive the fixture's pages with URLSession).
    func signInWithNous(address: String, browser: NousBrowser, relay: LoopbackRelay = .shared, label: String? = nil,
                        access: CloudflareAccess? = nil) async throws -> GatewayAccount {
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw GatewayFailure.missingFields }
        let base = try GatewayAddress.validated(GatewayAddress.normalizeTyped(address))
        let choices = savedRoutes(at: base)
        guard choices.count <= 1 else { throw GatewayFailure.invalidDestination }
        let routes = choices.first
        guard routes != nil || GatewayAddress.reachable(base) else { throw GatewayFailure.tailscaleOff }
        try beginSignIn()
        defer { signingIn = false }
        let transport = HTTPTransport(cookies: false, headers: access?.headers ?? [:])
        transport.routing.configure(base: base, routes: routes)
        do {
            // [own-login] "nous", or the gateway's own login provider (self-hosted OIDC) when it has no Nous one.
            let provider = try await SignInFlows.nousStatus(base: base, transport: transport)
            let destination = transport.routing.active ?? base
            // The Access browser was initialized with the original origin's service token.
            guard access == nil || destination == base else { throw GatewayFailure.invalidDestination }
            let outcome = try await NousSignIn.run(gateway: destination, provider: provider, browser: browser, relay: relay)
            let tokens = try await SignInFlows.redeemNous(base: base, code: outcome.code, verifier: outcome.verifier,
                                                          provider: provider, transport: transport)
            var candidate = StoredAccount(url: base.absoluteString, username: StoredAccount.nousUsername(userId: tokens.userId),
                                          label: Self.accountLabel(label), nous: tokens, access: access)   // [onboarding] the optional Name
            candidate.routes = routes
            // Check the bearer (renewing first if it is already due), then save the pair the gateway now honours.
            // `persisted: false` and an isolated `NousRenewals`: a throw-away check never shares flights with or wipes a
            // saved session of the same Nous account.
            let check = GatewayAuth(stored: candidate, base: base, transport: transport, vault: store.vault, verified: false,
                                    persisted: false, renewals: NousRenewals())
            do { try await check.verify(budget: nil) }
            catch let failure as GatewayFailure where failure.isRejection { throw GatewayFailure.nousFailed }
            await check.close()
            let saved = await check.stored
            try await store.saveOffMain(saved)
            await NousRenewals.shared.forgetSignedIn(candidate.key, tokens: saved.nous)
            NousSheetLogin.finished()
            return adopt(store.storedCurrent ?? candidate, transport: transport, verified: true)
        } catch {
            transport.invalidate()
            throw GatewayFailure.from(error)
        }
    }

    // MARK: [ssh] Over SSH

    /// What the computer at an SSH address shows as its identity, for the person to confirm before anything else is
    /// sent there. `known`: a gateway saved on this device already trusts exactly this key at this address.
    func sshHostKey(_ target: SSHTarget) async throws -> (key: String, known: Bool) {
        do {
            let key = try await tunnels.hostKey(host: target.host, port: target.port)
            let known = savedTunnels.contains { $0.host.lowercased() == target.host.lowercased() && $0.port == target.port && $0.hostKey == key }
            return (key, known)
        } catch {
            throw GatewayFailure.from(error)
        }
    }

    /// This device's SSH key as the line for `~/.ssh/authorized_keys` on the computer running Hermes. nil when the
    /// Keychain can't be used right now.
    var sshPublicKey: String? { identity.key().flatMap { SSHKey.publicLine(privateKey: $0) } }

    private var savedTunnels: [SSHTunnel] { store.accounts.compactMap { self.store.stored($0)?.ssh } }

    /// Signs in to a Hermes through an SSH tunnel: the tunnel comes up (this device's key, or `password` once, which
    /// adds the key), then the Hermes at its end is asked who it is. `hostKey` is the identity the person confirmed.
    /// One attempt per call. Saves the gateway and makes it current.
    func signInOverSSH(_ target: SSHTarget, hostKey: String, password: String?, label: String? = nil) async throws -> GatewayAccount {
        try beginSignIn()
        defer { signingIn = false }
        let saved = savedTunnels
        // The same computer, user and Hermes port again: the same local port, so the same saved gateway.
        let wanted = SSHTunnel(host: target.host, port: target.port, user: target.user, remotePort: target.remotePort,
                               localPort: 0, privateKey: Data(), hostKey: hostKey)
        let prior = saved.first { $0.sameTarget(wanted) }
        guard let key = prior?.privateKey ?? identity.key() else { throw GatewayFailure.keychainUnavailable }
        guard let localPort = prior?.localPort ?? tunnels.freeLocalPort(avoiding: Set(saved.map(\.localPort))) else {
            throw GatewayFailure.ssh(.portBusy)
        }
        var tunnel = wanted
        tunnel.localPort = localPort
        tunnel.privateKey = key
        let sshRoute = SSHTunnelRoute(tunnels: tunnels, savedLocalPort: localPort)
        let transport = HTTPTransport(cookies: false, sshRoute: sshRoute)
        var isSaved = false
        defer { tunnels.settle(tunnel, saved: isSaved, keep: prior == tunnel) }
        do {
            try await tunnels.open(tunnel, password: password)
            let base = try GatewayAddress.validated(tunnel.address)
            let (code, body) = try await SignInFlows.control(base, ChatScreenWire.status, transport: transport)
            guard code == 200, let status = try? JSONValue.parseFast(body), let gated = status["auth_required"] else {
                if code == 400, String(decoding: body.prefix(512), as: UTF8.self).contains("Invalid Host header") { throw GatewayFailure.hostRejected }
                throw GatewayFailure.notHermes
            }
            // A gate that is on wants cookies it marks for https or a browser sign-in at its public address: neither
            // works at this loopback. Its own address is the way in to that Hermes.
            guard gated.bool != true, let token = try await LoopbackSession.read(base: base, transport: transport, sshRoute: sshRoute) else {
                throw GatewayFailure.sshGated
            }
            let known = store.accounts.lazy.compactMap { self.store.stored($0) }.first { $0.ssh?.localPort == localPort }
            let candidate = StoredAccount(url: base.absoluteString, username: StoredAccount.nousUsername(userId: LoopbackSession.userId),
                                          label: Self.accountLabel(label) ?? (known?.label == nil ? target.host : nil),
                                          nous: LoopbackSession.tokens(token), ssh: tunnel)
            let check = GatewayAuth(stored: candidate, base: base, transport: transport, vault: store.vault, verified: false,
                                    persisted: false, renewals: NousRenewals(), tunnels: tunnels)
            do { try await check.verify(budget: nil) }
            catch let failure as GatewayFailure where failure.isRejection { throw GatewayFailure.notHermes }
            await check.close()
            try await store.saveOffMain(candidate)
            isSaved = true
            AppLog.note("auth", "signed in over SSH to a Hermes without a sign-in gate")
            return adopt(store.storedCurrent ?? candidate, transport: transport, verified: true)
        } catch {
            transport.invalidate()
            throw GatewayFailure.from(error)
        }
    }

    /// [onboarding] The form's optional Name as an account label (`W:ios/App/App/HermesNative.swift:2011,2023`): trimmed,
    /// its first 60 characters; nil when blank, which keeps a label this phone already has for the account.
    nonisolated static func accountLabel(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return String(name.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func beginSignIn() throws {
        // One tap, one attempt: a second sign-in while one runs is refused, never queued.
        guard !signingIn else { throw GatewayFailure.gatewayError("sign-in already in progress") }
        signingIn = true
    }

    /// OpenClaw gateway sign-in: verifies WebSocket `connect.challenge` + signed `connect` handshake once before
    /// persisting credentials to Keychain. Reuses any existing device keypair for the same URL (or `existingKey`)
    /// so retrying after approving device pairing keeps the same device id.
    func signInWithOpenClaw(address: String, token: String?, bootstrapToken: String? = nil, password: String?,
                            label: String? = nil, access: CloudflareAccess? = nil, existingKey: Data? = nil,
                            limitedAccess: Bool = false) async throws -> GatewayAccount {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else { throw GatewayFailure.missingFields }
        let base = try GatewayAddress.validated(GatewayAddress.normalizeOpenClawTyped(trimmedAddress))
        guard GatewayAddress.reachable(base) else { throw GatewayFailure.tailscaleOff }
        try beginSignIn()
        defer { signingIn = false }

        var credentials = openClawSignInCredentials(base: base, token: token, bootstrapToken: bootstrapToken,
                                                    password: password, pendingKey: existingKey, limitedAccess: limitedAccess)
        do {
            let hello = try await OpenClawConnection.verifyHandshake(
                base: base,
                credentials: credentials,
                headers: access?.headers ?? [:]
            )
            if let deviceToken = hello.deviceToken, !deviceToken.isEmpty {
                credentials.deviceToken = deviceToken
                let granted = hello.info.grantedScopes
                if !granted.isEmpty {
                    let requested = credentials.operatorScopes ?? OpenClawFrame.defaultScopes
                    credentials.operatorScopes = requested.filter { OpenClawHandshakeInfo.operatorScopeSatisfied($0, granted: granted) }
                }
                // Single-use bootstrap token has been redeemed for a permanent device token.
                credentials.bootstrapToken = nil
            }
            let stored = StoredAccount(
                url: base.absoluteString,
                username: StoredAccount.openClawUsername,
                label: Self.accountLabel(label),
                access: access,
                engine: .openclaw,
                openclaw: credentials
            )
            try await store.saveOffMain(stored)
            return adoptOpenClaw(store.storedCurrent ?? stored)
        } catch {
            throw GatewayFailure.from(error)
        }
    }

    /// The form generates a provisional key for a new pairing. Returning to a saved gateway should use
    /// its approved identity instead. A fresh code or password must never be shadowed by a saved token.
    func openClawSignInCredentials(base: URL, token: String?, bootstrapToken: String?,
                                   password: String?, pendingKey: Data?, limitedAccess: Bool = false) -> OpenClawCredentials {
        func cleaned(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }
        let saved = store.accounts.first { $0.isOpenClaw && $0.baseURL.absoluteString == base.absoluteString }
            .flatMap { store.stored($0)?.openclaw }
        var credentials = OpenClawCredentials(
            token: cleaned(token), bootstrapToken: cleaned(bootstrapToken), password: cleaned(password),
            devicePrivateKey: saved?.devicePrivateKey ?? pendingKey ?? OpenClawDeviceIdentity.generatePrivateKey(),
            clientId: saved?.clientId ?? OpenClawDeviceIdentity.defaultClientId()
        )
        let host = base.host() ?? ""
        let secureOrLocal = base.scheme == "https" || host.lowercased() == "localhost" || GatewayAddress.loopbackAddress(host)
        if credentials.bootstrapToken != nil, limitedAccess || !secureOrLocal {
            credentials.operatorScopes = OpenClawFrame.limitedScopes
        } else if !credentials.hasSecret, secureOrLocal {
            credentials.deviceToken = cleaned(saved?.deviceToken)
            credentials.operatorScopes = saved?.operatorScopes
        }
        return credentials
    }

    /// The new account's client replaces the previous one (whose session stays saved).
    private func adopt(_ stored: StoredAccount, transport: HTTPTransport, verified: Bool) -> GatewayAccount {
        activeClient?.shutdown()
        let client = LiveGatewayClient(stored: stored, transport: transport, vault: store.vault, verified: verified)
        pooledClients.removeValue(forKey: client.account.id)?.shutdown()
        activeClient = client
        return client.account
    }

    private func adoptOpenClaw(_ stored: StoredAccount) -> GatewayAccount {
        activeClient?.shutdown()
        let client = OpenClawGatewayClient(stored: stored, vault: store.vault)
        pooledClients.removeValue(forKey: client.account.id)?.shutdown()
        activeClient = client
        return client.account
    }

    // MARK: Launch

    /// The current saved account with a session, read from Keychain off the main thread (no network; spec 01 §5.2).
    /// nil → show sign-in.
    func restore() async -> GatewayAccount? {
        if case .signedIn(let account) = await restoreState() { return account }
        return nil
    }

    /// Launch: what to show first. The Keychain read runs off the main thread (spec 01 §5.2).
    func restoreState() async -> RestoreState {
        do throws(GatewayFailure) {
            try await store.reloadOffMain()
        } catch {
            return .unavailable(error)
        }
        return currentRestoreState()
    }

    /// `restore()` reading Keychain on the calling (main) thread: tests and places that cannot wait.
    func restoreNow() -> GatewayAccount? {
        if case .signedIn(let account) = restoreStateNow() { return account }
        return nil
    }

    /// `restoreState()` reading Keychain on the calling (main) thread.
    func restoreStateNow() -> RestoreState {
        do throws(GatewayFailure) {
            try store.reload()
        } catch {
            return .unavailable(error)
        }
        return currentRestoreState()
    }

    private func currentRestoreState() -> RestoreState {
        guard let stored = store.storedCurrent, stored.hasSession, let account = stored.gatewayAccount else {
            return .signedOut(prefill: store.prefill().map { Prefill(address: $0.address, username: $0.username, engine: $0.engine) })
        }
        return .signedIn(account)
    }

    /// The client for a saved account (made once; a restored one verifies its session as it first connects).
    func client(for account: GatewayAccount) -> any GatewayClient {
        if let activeClient, activeClient.account.id == account.id, !activeClient.isShutDown { return activeClient }
        activeClient?.shutdown()
        if let pooled = pooledClients.removeValue(forKey: account.id), !pooled.isShutDown {
            activeClient = pooled
            return pooled
        }
        let client = makeClient(for: account)
        activeClient = client
        return client
    }

    /// [all-gateways] Returns (or creates) a live secondary client for `account` without shutting down `activeClient`.
    func pooledClient(for account: GatewayAccount) -> any GatewayClient {
        if let activeClient, activeClient.account.id == account.id, !activeClient.isShutDown { return activeClient }
        if let existing = pooledClients[account.id], !existing.isShutDown { return existing }
        let client = makeClient(for: account)
        pooledClients[account.id] = client
        return client
    }

    /// [all-gateways] Existing non-shutdown secondary client for `accountId`, if any (never instantiates one).
    func existingPooledClient(accountId: String) -> (any GatewayClient)? {
        guard let existing = pooledClients[accountId], !existing.isShutDown else { return nil }
        return existing
    }

    /// [all-gateways] Shuts down and forgets one secondary client.
    func releasePooledClient(accountId: String) {
        pooledClients.removeValue(forKey: accountId)?.shutdown()
    }

    /// [all-gateways] Shuts down and forgets every secondary client (e.g., when All Gateways mode turns off).
    func releaseAllPooledClients() {
        let clients = pooledClients.values
        pooledClients.removeAll()
        for client in clients { client.shutdown() }
    }

    /// [all-gateways] Number of live secondary clients currently pooled (diagnostics / tests).
    var pooledAccountIDs: Set<String> {
        Set(pooledClients.compactMap { $0.value.isShutDown ? nil : $0.key })
    }

    private func makeClient(for account: GatewayAccount) -> any GatewayClient {
        #if DEBUG
        if let custom = debugClientFactory?(account) { return custom }
        #endif
        let stored = store.stored(account)
            ?? StoredAccount(url: account.baseURL.absoluteString, username: account.username ?? "", label: account.label,
                             engine: account.engine)
        if stored.isOpenClaw || account.isOpenClaw {
            return OpenClawGatewayClient(stored: stored, vault: store.vault)
        }
        let sshRoute = stored.ssh.map { SSHTunnelRoute(tunnels: tunnels, savedLocalPort: $0.localPort) }
        return LiveGatewayClient(stored: stored, transport: HTTPTransport(cookies: !stored.isNous, headers: stored.accessHeaders, sshRoute: sshRoute),
                                 vault: store.vault, verified: false)
    }

    /// After a typed sign-in only: is this Hermes new enough (spec 01 §4.3)? `.unknown` never blocks.
    /// [onboarding] A read only: it asks the active client when that is this account's, and never makes or ends a
    /// client (Check Again under a locked sheet must not end another gateway's live client; D35).
    func compatibility(for account: GatewayAccount) async -> GatewayCompatibility {
        guard let activeClient, activeClient.account.id == account.id, !activeClient.isShutDown else { return .unknown }
        return await activeClient.compatibility()
    }

    /// The account the active client belongs to (tests).
    var activeAccountID: String? { activeClient.flatMap { $0.isShutDown ? nil : $0.account.id } }

    /// True when `client` is still this service's current live client for `account` (never instantiates one).
    func isActiveClient(_ client: any GatewayClient, for account: GatewayAccount) -> Bool {
        guard let activeClient, !activeClient.isShutDown, !client.isShutDown else { return false }
        return (activeClient as AnyObject) === (client as AnyObject) && activeClient.account.id == account.id
    }

    // MARK: Sign out, switch, remove (spec 01 §17)

    /// Signs out of the current account at once: socket closed, Keychain entry gone (the next most recent account
    /// becomes current and is returned). A password session is also ended on the gateway in the background (≤ 6 s,
    /// best effort); a Nous session ends on the phone (Portal has no revocation).
    @discardableResult func signOut() -> GatewayAccount? {
        let leaving = store.current
        let stored = store.storedCurrent
        let client = activeClient
        activeClient = nil
        if let live = client as? LiveGatewayClient {
            live.endClient()
        } else {
            client?.shutdown()
        }
        let next = try? store.signOutCurrent()
        if next == nil { releaseAllPooledClients() }
        if let key = stored?.key { Task { await NousRenewals.shared.forgetUnsaved(key) } }
        if let leaving, let stored, leaving.kind == .password {
            let transport: HTTPTransport
            if let live = client as? LiveGatewayClient { transport = live.httpTransport } else {
                transport = HTTPTransport(headers: stored.accessHeaders)
                transport.routing.configure(base: leaving.baseURL, routes: stored.routes)
                transport.installCookies(stored.cookies ?? [])
                transport.installRouteSession(stored.routeSession)
            }
            let base = leaving.baseURL
            Task.detached {
                _ = await withSignOutBudget { await SignInFlows.logout(base: base, transport: transport) }
                transport.invalidate()
            }
        } else {
            (client as? LiveGatewayClient)?.httpTransport.invalidate()
        }
        return next
    }

    /// Makes another saved account current; the caller then asks `client(for:)`. Its session stays as it was.
    func switchTo(_ account: GatewayAccount) throws -> Bool {
        guard try store.select(account) else { return false }
        if let activeClient, activeClient.account.id != account.id {
            activeClient.shutdown()
            self.activeClient = nil
        }
        return true
    }

    /// [all-gateways] Promotes a saved account to current while optionally keeping the outgoing active client
    /// open in `pooledClients`, avoiding socket teardown on fast cross-gateway focus changes.
    func promotePooledClient(for account: GatewayAccount, demotingCurrent: Bool) throws -> Bool {
        guard try store.select(account) else { return false }
        if let prev = activeClient, prev.account.id != account.id {
            if demotingCurrent, !prev.isShutDown {
                pooledClients[prev.account.id] = prev
            } else {
                prev.shutdown()
            }
            self.activeClient = nil
        }
        if let pooled = pooledClients.removeValue(forKey: account.id), !pooled.isShutDown {
            self.activeClient = pooled
        }
        return true
    }

    /// Forgets another saved account (not the current one); removes it from the store before ending its password
    /// session on its gateway so a concurrent switch can never promote it while logout is in flight.
    func remove(_ account: GatewayAccount) async throws {
        guard account.id != store.current?.id else { throw GatewayFailure.accountCurrent }
        guard let stored = store.stored(account) else { throw GatewayFailure.accountMissing }
        releasePooledClient(accountId: account.id)
        try store.remove(account)
        await NousRenewals.shared.forgetUnsaved(stored.key)
        if account.kind == .password, let cookies = stored.cookies, !cookies.isEmpty {
            let transport = HTTPTransport(headers: stored.accessHeaders)
            transport.routing.configure(base: account.baseURL, routes: stored.routes)
            transport.installCookies(cookies)
            transport.installRouteSession(stored.routeSession)
            _ = await withSignOutBudget { await SignInFlows.logout(base: account.baseURL, transport: transport) }
            transport.invalidate()
        }
    }

    #if DEBUG && (targetEnvironment(simulator) || targetEnvironment(macCatalyst))
    /// Simulator (and [mac] Debug Mac builds) only: sign in from `HQN_SIGNIN_URL` / `HQN_SIGNIN_USERNAME` /
    /// `HQN_SIGNIN_PASSWORD` in the process environment (pass them as SIMCTL_CHILD_HQN_SIGNIN_* to `simctl launch`, or
    /// to the Mac app's executable). Never arguments or files.
    func debugSignInFromEnvironment() async throws -> GatewayAccount? {
        let env = ProcessInfo.processInfo.environment
        // [openclaw] `HQN_SIGNIN_URL` + `HQN_SIGNIN_OPENCLAW_TOKEN`: an OpenClaw gateway (screenshots, the stand-in).
        if let url = env["HQN_SIGNIN_URL"], let token = env["HQN_SIGNIN_OPENCLAW_TOKEN"], !token.isEmpty {
            return try await signInWithOpenClaw(address: url, token: token, password: nil, label: env["HQN_SIGNIN_LABEL"])
        }
        guard let url = env["HQN_SIGNIN_URL"], let user = env["HQN_SIGNIN_USERNAME"], let password = env["HQN_SIGNIN_PASSWORD"] else { return nil }
        return try await signInWithPassword(address: url, username: user, password: password)
    }
    #endif
}

/// Sign-out cleanup waits at most 6 s (spec 01 §17); whatever is still in flight is abandoned.
nonisolated func withSignOutBudget<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T? {
    await withChildTasks(of: T?.self) { group in
        group.addTask { await work() }
        group.addTask { try? await Task.sleep(for: .seconds(6)); return nil }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
