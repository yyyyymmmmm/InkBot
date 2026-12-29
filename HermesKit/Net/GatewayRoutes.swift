import Foundation
import Network
import Synchronization

/// The account URL remains the identity and cookie namespace. Only the final transport hop changes.
nonisolated struct GatewayRoutes: Codable, Hashable, Sendable {
    enum Mode: String, Codable, Sendable { case automatic, lanOnly, remoteOnly }
    let lan: URL
    let remote: URL
    let mode: Mode
    /// Saved while away. A pending address is a draft, never a transport destination.
    let pendingLAN: Bool

    static func explicitAddress(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["http://", "https://", "ws://", "wss://"].contains(where: { trimmed.lowercased().hasPrefix($0) }),
              !trimmed.contains("\\"), !trimmed.contains(where: { $0.isWhitespace }),
              let url = try? GatewayAddress.validatedRoute(GatewayAddress.normalizeGatewayInput(trimmed)),
              url.standardized == url, (1...65535).contains(url.port ?? (url.scheme == "https" ? 443 : 80)),
              !url.path(percentEncoded: false).split(separator: "/").contains("..") else { return nil }
        return url
    }

    init?(lan: String, remote: String, mode: Mode, pendingLAN: Bool = false) {
        guard let local = Self.explicitAddress(lan), let external = Self.explicitAddress(remote),
              local != external, !pendingLAN || mode == .automatic else { return nil }
        self.lan = local
        self.remote = external
        self.mode = mode
        self.pendingLAN = pendingLAN
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let routes = try GatewayRoutes(lan: values.decode(String.self, forKey: .lan),
                                             remote: values.decode(String.self, forKey: .remote),
                                             mode: values.decode(Mode.self, forKey: .mode),
                                             pendingLAN: values.decodeIfPresent(Bool.self, forKey: .pendingLAN) ?? false) else {
            throw GatewayFailure.invalidDestination
        }
        self = routes
    }

    static func redirect(_ original: URL, from base: URL, to destination: URL) throws(GatewayFailure) -> URL {
        let socket = original.scheme == "ws" || original.scheme == "wss"
        let prefix = base.path(percentEncoded: true)
        let path = original.path(percentEncoded: true)
        guard original.host == base.host, original.port == base.port, original.user == nil, original.password == nil,
              original.fragment == nil, socket || original.scheme == base.scheme,
              path.hasPrefix(prefix + "/"), destination.scheme == "https" || destination.scheme == "http"
        else { throw .invalidDestination }
        let suffix = String(path.dropFirst(prefix.count)) + (original.query(percentEncoded: true).map { "?" + $0 } ?? "")
        let url = try GatewayAddress.endpoint(base: destination, path: suffix)
        if !socket { return url }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = destination.scheme == "https" ? "wss" : "ws"
        guard let socketURL = parts?.url else { throw .invalidDestination }
        return socketURL
    }
}

/// One decision per transport and settled path, shared by the ticket, sockets, REST and transfers.
/// Discovery is anonymous. Application writes never race or fail over to a second address.
nonisolated final class GatewayRouting: Sendable {
    private struct State: Sendable {
        let base: URL
        let routes: GatewayRoutes
        var discovered = false
        var discoveryEpoch: String? = nil
        var pin: GatewayLANPin? = nil
        var selected: URL?
        var pending: Task<Bool, Never>?
        var generation = UUID()
        var retryLANAfter: ContinuousClock.Instant?
        var recoveringRemote = false
    }
    private let state = Mutex<State?>(nil)
    // While waiting to prove a trusted pair, two Wi-Fi paths can have identical
    // interface signatures. Observe that transition without selecting a route.
    let awaitingLocalPath = Locked(false)
    var automatic: Bool { state.withLock { $0?.routes.mode == .automatic } }
    var active: URL? { state.withLock { $0?.selected } }
    var discoveredRoutes: GatewayRoutes? { state.withLock { $0?.discovered == true ? $0?.routes : nil } }

    func delegated(_ endpoint: URL) -> Bool {
        state.withLock {
            guard let current = $0, current.discovered, current.base != endpoint else { return false }
            return endpoint == current.routes.lan || endpoint == current.routes.remote
        }
    }

    /// A public status check is insufficient: the other TLS origin must
    /// accept the account's one-use socket ticket and report the same live epoch.
    func bind(_ routes: GatewayRoutes, base: URL, currentEpoch: String?, candidateEpoch: String?,
              pin: GatewayLANPin? = nil) -> Bool {
        guard let currentEpoch, !currentEpoch.isEmpty, currentEpoch == candidateEpoch,
              pin == nil || pin?.routes(for: base) == routes,
              routes.mode == .automatic, !routes.pendingLAN, base == routes.lan || base == routes.remote,
              routes.lan.scheme == "https", routes.remote.scheme == "https" else { return false }
        return state.withLock {
            guard $0 == nil else { return false }
            $0 = State(base: base, routes: routes, discovered: true, discoveryEpoch: currentEpoch, pin: pin, selected: base)
            return true
        }
    }

    func restore(_ account: StoredAccount, base: URL, now: Date = Date()) -> Bool {
        guard let saved = account.verifiedLAN, saved.accountKey == account.key,
              account.gatewayAccount?.baseURL == base, account.routes == nil, account.routeSession == nil,
              account.ssh == nil, account.access == nil, !account.isNous,
              !saved.epoch.isEmpty, saved.epoch.utf8.count <= 256,
              (0..<(29 * 86400.0)).contains(now.timeIntervalSince(saved.verifiedAt)),
              let routes = saved.pin.routes(for: base),
              !Self.loginCookies((account.cookies ?? []).compactMap(\.cookie), for: base).isEmpty else { return false }
        return state.withLock {
            guard $0 == nil else { return false }
            $0 = State(base: base, routes: routes, discovered: true, discoveryEpoch: saved.epoch, pin: saved.pin)
            return true
        }
    }

    /// A restarted gateway may have withdrawn or replaced its operator-approved pair.
    /// Never reuse a candidate or pending path decision from the old instance.
    func invalidateDiscovery(unlessEpoch epoch: String?) -> Bool {
        state.withLock {
            guard let current = $0, current.discovered, current.discoveryEpoch != epoch else { return false }
            current.pending?.cancel()
            $0 = nil
            return true
        }
    }

    static func sessionCookie(_ cookie: HTTPCookie, for origin: URL) -> Bool {
        guard cookie.isSecure, cookie.isHTTPOnly, cookie.path == "/",
              cookie.domain.lowercased() == origin.host?.lowercased() else { return false }
        return cookie.name.wholeMatch(of: #/(?:__Host-|__Secure-)?hermes_(?:session_(?:at|rt|provider)|webapp_signin)(?:_[a-fA-F0-9]{16})?/#) != nil
    }

    /// Webapp cookies carry a gateway-home suffix. Never combine a login with
    /// another home's sign-in binding, even if both lived on the same host.
    static func loginCookies(_ cookies: [HTTPCookie], for origin: URL) -> [HTTPCookie] {
        let eligible = cookies.filter { sessionCookie($0, for: origin) && ($0.expiresDate ?? .distantFuture) > Date() }
        func scope(_ cookie: HTTPCookie) -> String {
            let suffix = cookie.name.split(separator: "_").last ?? ""
            return suffix.count == 16 ? String(suffix) : ""
        }
        let homes = Set(eligible.filter { $0.name.contains("hermes_session_at") || $0.name.contains("hermes_session_rt") }.map(scope))
        guard homes.count == 1, let home = homes.first else { return [] }
        return eligible.filter { scope($0) == home }
    }

    // Persistence keeps the full canonical jar; transport matching uses the actual hop's scheme.
    func cookieStorageURL(_ original: URL) -> URL {
        guard state.withLock({ $0 != nil }), var parts = URLComponents(url: original, resolvingAgainstBaseURL: false) else { return original }
        parts.scheme = "https"
        return parts.url ?? original
    }

    static func cookieURL(_ original: URL, via destination: URL) -> URL? {
        guard var parts = URLComponents(url: original, resolvingAgainstBaseURL: false) else { return nil }
        switch destination.scheme {
        case "https", "wss": parts.scheme = "https"
        case "http", "ws": parts.scheme = "http"
        default: return nil
        }
        return parts.url
    }

    func reachable(_ base: URL) -> Bool {
        if let active { return GatewayAddress.reachable(active) }
        return automatic || GatewayAddress.reachable(base)
    }

    func configure(base: URL, routes: GatewayRoutes?, confirmedRemote: URL? = nil, discovered: Bool = false,
                   pin: GatewayLANPin? = nil) {
        state.withLock {
            guard let routes else { $0?.pending?.cancel(); $0 = nil; return }
            if $0?.routes == routes, $0?.base == base, $0?.discovered == discovered, $0?.pin == pin { return }
            $0?.pending?.cancel()
            let selected: URL?
            switch routes.mode {
            // A just-verified remote socket already chose the first hop while the LAN was away.
            // A future path change still runs the usual automatic selection.
            case .automatic: selected = routes.pendingLAN || confirmedRemote == routes.remote ? routes.remote : nil
            case .remoteOnly: selected = routes.remote
            case .lanOnly: selected = routes.lan
            }
            $0 = State(base: base, routes: routes, discovered: discovered, pin: pin, selected: selected)
        }
    }

    /// Fast escape from a dead LAN. A failed remote dial reconsiders both routes on its next retry.
    func retryAfterFailure() -> Bool {
        guard let hop else { return false }
        if fallback(after: hop, refused: false) { return true }
        state.withLock {
            guard let current = $0, current.generation == hop.generation, current.routes.mode == .automatic,
                  current.selected == current.routes.remote else { return }
            $0?.generation = UUID()
            $0?.selected = current.routes.pendingLAN ? current.routes.remote : nil
            $0?.recoveringRemote = true
        }
        return false
    }

    func pathChanged() {
        state.withLock {
            guard let current = $0, current.routes.mode == .automatic else { return }
            $0?.generation = UUID()
            $0?.pending?.cancel()
            $0?.pending = nil
            $0?.selected = current.routes.pendingLAN ? current.routes.remote : nil
            $0?.recoveringRemote = false
        }
    }

    struct Hop: Equatable, Sendable {
        let generation: UUID
        let selected: URL?
    }

    var hop: Hop? {
        state.withLock { $0.map { Hop(generation: $0.generation, selected: $0.selected) } }
    }

    /// The canonical ticket POST is the only non-GET allowed to retry after a rejected session.
    /// A user request whose path merely ends in the same suffix is never a handshake.
    func isHandshake(_ request: URLRequest) -> Bool {
        guard let base = state.withLock({ $0?.base }) else { return false }
        switch request.httpMethod {
        case "POST": return request.url == (try? GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authWsTicket))
        case "GET": return request.url == (try? GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authMe))
        default: return false
        }
    }

    /// An authentication mismatch (e.g. Secure cookies on an HTTP LAN) must not keep
    /// dropping a working remote route every time the public LAN status check passes.
    @discardableResult
    func fallback(after hop: Hop, refused: Bool = true) -> Bool {
        state.withLock {
            guard let current = $0, current.generation == hop.generation,
                  current.selected == hop.selected, current.routes.mode == .automatic,
                  current.selected == current.routes.lan else { return false }
            $0?.selected = current.routes.remote
            $0?.generation = UUID()
            $0?.retryLANAfter = refused ? .now + .seconds(300) : nil
            return true
        }
    }

    @discardableResult
    func lanFailed() -> Bool {
        guard let hop else { return false }
        return fallback(after: hop, refused: false)
    }

    /// The caller holds the old socket open until this exact candidate has said gateway.ready.
    struct Candidate: Sendable {
        let hop: Hop
        let routes: GatewayRoutes
        var pin: GatewayLANPin? = nil
    }

    var onAutomaticLAN: Bool {
        state.withLock {
            guard let current = $0 else { return false }
            return current.routes.mode == .automatic && current.selected == current.routes.lan
        }
    }

    var onAutomaticRemote: Bool {
        state.withLock {
            guard let current = $0 else { return false }
            return current.routes.mode == .automatic && current.selected == current.routes.remote
        }
    }

    /// REST has already failed over. Reconcile a still-working LAN socket without
    /// temporarily selecting LAN again or waiting on the LAN authentication hold.
    func pendingRemote(from socket: URL?) -> Candidate? {
        state.withLock {
            guard let current = $0, current.routes.mode == .automatic, current.selected == current.routes.remote,
                  current.routes.lan == socket else { return nil }
            return Candidate(hop: Hop(generation: current.generation, selected: current.selected), routes: current.routes, pin: current.pin)
        }
    }

    var candidate: Candidate? {
        state.withLock {
            guard let current = $0, current.routes.mode == .automatic, current.selected == current.routes.remote,
                  !current.routes.pendingLAN,
                  current.retryLANAfter.map({ $0 <= .now }) ?? true else { return nil }
            return Candidate(hop: Hop(generation: current.generation, selected: current.selected), routes: current.routes, pin: current.pin)
        }
    }

    func adopt(_ candidate: Candidate) -> Bool {
        state.withLock {
            guard let current = $0, current.generation == candidate.hop.generation,
                  current.selected == current.routes.remote, current.routes.mode == .automatic,
                  !current.routes.pendingLAN, current.routes == candidate.routes else { return false }
            $0?.generation = UUID()
            $0?.selected = current.routes.lan
            $0?.retryLANAfter = nil
            return true
        }
    }

    func resolve() async {
        await resolveSelection { routes, recovering, pin in
            await Self.selectLAN(routes, recovering: recovering, onLocalNetwork: { await Self.onLocalNetwork() }) { url, lan in
                await Self.probeEndpoint(url, lan: lan, pathChecked: true, pin: lan ? pin : nil).available
            }
        }
    }

    /// A deterministic single decision for simulated reachability in tests.
    func resolve(probe: @escaping @Sendable (URL) async -> Bool) async {
        await resolveSelection { routes, _, _ in await probe(routes.lan) }
    }

    private func resolveSelection(_ select: @escaping @Sendable (GatewayRoutes, Bool, GatewayLANPin?) async -> Bool) async {
        let work: (Task<Bool, Never>, UUID)? = state.withLock { value in
            guard let current = value, current.selected == nil else { return nil }
            if let retry = current.retryLANAfter, retry > .now {
                value?.selected = current.routes.remote
                return nil
            }
            let task = current.pending ?? Task { await select(current.routes, current.recoveringRemote, current.pin) }
            value?.pending = task
            return (task, current.generation)
        }
        guard let (task, generation) = work else { return }
        let local = await task.value
        state.withLock {
            guard let current = $0, current.generation == generation, current.selected == nil else { return }
            $0?.selected = local ? current.routes.lan : current.routes.remote
            $0?.recoveringRemote = false
            $0?.pending = nil
        }
    }

    /// On cellular the authenticated request itself is our first contact with the remote.
    /// On Wi-Fi a short LAN-only probe keeps an unrelated private subnet off the critical
    /// path. After a failed remote dial give a slow LAN a full chance on this path.
    static func selectLAN(_ routes: GatewayRoutes, recovering: Bool, budget: Duration = .milliseconds(300),
                          onLocalNetwork: @escaping @Sendable () async -> Bool,
                          probe: @escaping @Sendable (URL, Bool) async -> Bool) async -> Bool {
        guard !routes.pendingLAN, !Task.isCancelled else { return false }
        let deadline = ContinuousClock.now + (recovering ? .seconds(2) : budget)
        return (try? await untilDeadline(deadline, late: { GatewayFailure.timeout }) {
            guard await onLocalNetwork(), !Task.isCancelled else { return false }
            if recovering { return await preferLAN(routes, probe: probe) }
            return await probe(routes.lan, true)
        }) == true
    }

    /// Give a fast LAN a chance to finish without contacting the remote at all. The head start
    /// comes out of the existing grace, so an unresponsive LAN doesn't add another timeout.
    /// A verified remote gets going after a short LAN grace,
    /// without waiting for an unrelated private address to time out. The remote may sit behind
    /// an Access challenge, so a failed anonymous remote probe does not disqualify that route.
    static func preferLAN(_ routes: GatewayRoutes, grace: Duration = .milliseconds(180),
                          probe: @escaping @Sendable (URL, Bool) async -> Bool) async -> Bool {
        await withChildTasks(of: Bool?.self) { group in
            group.addTask { await probe(routes.lan, true) }
            group.addTask {
                let headStart = min(grace, .milliseconds(60))
                if headStart > .zero {
                    do { try await Task.sleep(for: headStart) } catch { return nil }
                }
                guard !Task.isCancelled else { return nil }
                guard await probe(routes.remote, false) else { return nil }
                try? await Task.sleep(for: grace - headStart)
                return false
            }
            defer { group.cancelAll() }
            while let result = await group.next() {
                if let result { return result }
            }
            return false
        }
    }

    enum Issue: Sendable, Equatable { case notOnLAN, unreachable, tls, timeout, unexpectedResponse }

    struct Probe: Sendable, Equatable {
        let milliseconds: Int?
        let issue: Issue?
        var available: Bool { issue == nil && milliseconds != nil }
    }

    struct Report: Sendable, Equatable {
        let lan: Probe
        let remote: Probe
        let mode: GatewayRoutes.Mode
        var usable: Bool {
            switch mode {
            case .automatic: lan.available || remote.available
            case .lanOnly: lan.available
            case .remoteOnly: remote.available
            }
        }
    }

    /// Explicit test from settings: collect both outcomes even when one finishes first.
    static func check(_ routes: GatewayRoutes) async -> Report {
        async let lan = check(routes.lan, lan: true)
        async let remote = check(routes.remote, lan: false)
        return await Report(lan: lan, remote: remote, mode: routes.mode)
    }

    /// Only anonymous status requests use this ephemeral pool. No cookie jar, URL cache,
    /// credential store, Access headers or authenticated requests ever enter it.
    private static let discovery = HTTPTransport(cookies: false)

    static func check(_ url: URL, lan: Bool, pin: GatewayLANPin? = nil) async -> Probe {
        await probeEndpoint(url, lan: lan, pathChecked: false, pin: pin)
    }

    /// Explicit remote checks can include a cold cellular radio, DNS and a TLS handshake.
    /// This budget is independent of the LAN head start during normal connection setup.
    private static func probeEndpoint(_ url: URL, lan: Bool, pathChecked: Bool, pin: GatewayLANPin? = nil) async -> Probe {
        do {
            return try await untilDeadline(.now + .seconds(lan ? 2 : 9), late: { GatewayFailure.timeout }) {
                if lan, !pathChecked, !(await onLocalNetwork()) { return Probe(milliseconds: nil, issue: .notOnLAN) }
                try Task.checkCancellation()
                guard GatewayAddress.reachable(url) else { return Probe(milliseconds: nil, issue: .unreachable) }
                var request = URLRequest(url: try GatewayAddress.endpoint(base: url, path: SettingsAuthPath.status),
                                         timeoutInterval: lan ? 1.5 : 8)
                request.allowsCellularAccess = !lan
                request.httpShouldHandleCookies = false
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let began = ContinuousClock.now
                let pinned = pin.map { HTTPTransport(cookies: false, lanPin: $0) }
                defer { pinned?.invalidate() }
                let (data, response) = try await (pinned ?? discovery).data(for: request, pool: .bulk, ceiling: 65536)
                guard response.statusCode == 200, (try? JSONValue.parseFast(data)["auth_providers"]?.array) != nil else {
                    return Probe(milliseconds: nil, issue: .unexpectedResponse)
                }
                return Probe(milliseconds: max(1, ConnectSteps.ms(began.duration(to: .now))), issue: nil)
            }
        } catch {
            switch GatewayFailure.from(error) {
            case .timeout: return Probe(milliseconds: nil, issue: .timeout)
            case .tls: return Probe(milliseconds: nil, issue: .tls)
            default: return Probe(milliseconds: nil, issue: .unreachable)
            }
        }
    }

    static func onLocalNetwork() async -> Bool {
        let monitor = NWPathMonitor()
        let (paths, continuation) = AsyncStream<Bool>.makeStream()
        monitor.pathUpdateHandler = { path in
            continuation.yield(path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)))
            continuation.finish()
        }
        monitor.start(queue: .global(qos: .utility))
        defer { monitor.cancel() }
        var iterator = paths.makeAsyncIterator()
        return await iterator.next() == true
    }

    /// A separately signed-in HTTPS route has its own cookie namespace, even when all of
    /// its cookies have expired. Falling back to the base jar would leak the other login.
    struct RouteJar: Sendable {
        let endpoint: URL
        let storage: HTTPCookieStorage?

        /// During a replacement, never fall through to the LAN login on an unbound remote.
        func accepts(_ target: URL, base: URL, routes: GatewayRoutes) -> Bool {
            target == base || target == routes.lan || endpoint == target
        }
    }
    let routeJar = Mutex<RouteJar?>(nil)

    /// A transfer may complete after a handoff. Attribute the response to its original
    /// destination, not the currently selected route, and ignore replies from removed routes.
    func responseEndpoint(for source: URL, receivedAt destination: URL, binding: RouteJar?) -> URL? {
        guard let current = state.withLock({ $0 }) else { return nil }
        for endpoint in [current.routes.lan, current.routes.remote] {
            if current.routes.pendingLAN && endpoint == current.routes.lan { continue }
            if let binding, !binding.accepts(endpoint, base: current.base, routes: current.routes) { continue }
            if (try? GatewayRoutes.redirect(source, from: current.base, to: endpoint)) == destination { return endpoint }
        }
        return nil
    }

    func prepare(_ request: URLRequest, jar: HTTPCookieStorage?) throws(GatewayFailure) -> URLRequest {
        try prepared(request, jar: jar).0
    }

    // Capture the endpoint and its TLS policy in one routing snapshot. A path
    // change must never turn a pinned request into an ordinary PKI request.
    func prepared(_ request: URLRequest, jar: HTTPCookieStorage?) throws(GatewayFailure) -> (URLRequest, GatewayLANPin?) {
        guard let current = state.withLock({ $0 }) else { return (request, nil) }
        guard let target = current.selected, let original = request.url else { throw .connectionChanged }
        guard !current.routes.pendingLAN || target != current.routes.lan else { throw .connectionChanged }
        guard GatewayAddress.reachable(target) else { throw .tailscaleOff }
        var result = request
        let destination = try GatewayRoutes.redirect(original, from: current.base, to: target)
        let delegated = current.discovered && target != current.base
        if delegated {
            let path = destination.standardized.path(percentEncoded: false)
            guard target.scheme == "https", !path.split(separator: "/").contains(".."), !path.contains("\\"),
                  path.hasPrefix(SettingsAuthPath.apiPrefix) || path == SettingsAuthPath.authLogout else {
                throw .invalidDestination
            }
            // Rebuild headers instead of trying to enumerate every possible access secret.
            let allowed = ["accept", "content-type", "range", "if-range", "if-none-match", "if-modified-since"]
            // Foundation can merge a dictionary assignment into existing fields.
            for name in (request.allHTTPHeaderFields ?? [:]).keys where !allowed.contains(name.lowercased()) {
                result.setValue(nil, forHTTPHeaderField: name)
            }
            // Ticket-authenticated sockets need no long-lived session cookies.
            if destination.scheme == "wss" { result.httpShouldHandleCookies = false }
        }
        result.url = destination
        if target == current.routes.lan { result.allowsCellularAccess = false }
        result.setValue(nil, forHTTPHeaderField: "Cookie")
        let binding = routeJar.withLock { $0 }
        if let binding, !binding.accepts(target, base: current.base, routes: current.routes) {
            throw .connectionChanged
        }
        let independent = binding?.endpoint == target ? binding : nil
        if independent != nil {
            guard target.scheme == "https" else { throw .insecureURL }
            result.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        if result.httpShouldHandleCookies {
            result.httpShouldHandleCookies = false
            let storage = independent != nil ? independent?.storage : jar
            let scope = independent != nil ? destination : original
            if let canonical = Self.cookieURL(scope, via: destination), let cookies = storage?.cookies(for: canonical) {
                let eligible = delegated ? Self.loginCookies(cookies, for: current.base)
                    : cookies.filter { canonical.scheme == "https" || !$0.isSecure }
                if !eligible.isEmpty {
                    result.setValue(HTTPCookie.requestHeaderFields(with: eligible)["Cookie"], forHTTPHeaderField: "Cookie")
                }
            }
        }
        return (result, target == current.routes.lan ? current.pin : nil)
    }
}
