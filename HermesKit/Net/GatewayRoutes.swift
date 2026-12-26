import Foundation
import Network
import Synchronization

/// The account URL remains the identity and cookie namespace. Only the final transport hop changes.
nonisolated struct GatewayRoutes: Codable, Hashable, Sendable {
    enum Mode: String, Codable, Sendable { case automatic, lanOnly, remoteOnly }
    let lan: URL
    let remote: URL
    let mode: Mode

    static func explicitAddress(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["http://", "https://", "ws://", "wss://"].contains(where: { trimmed.lowercased().hasPrefix($0) }),
              !trimmed.contains("\\"), !trimmed.contains(where: { $0.isWhitespace }),
              let url = try? GatewayAddress.validatedRoute(GatewayAddress.normalizeOpenClawTyped(trimmed)),
              url.standardized == url, (1...65535).contains(url.port ?? (url.scheme == "https" ? 443 : 80)),
              !url.path(percentEncoded: false).split(separator: "/").contains("..") else { return nil }
        return url
    }

    init?(lan: String, remote: String, mode: Mode) {
        guard let local = Self.explicitAddress(lan), let external = Self.explicitAddress(remote), local != external else { return nil }
        self.lan = local
        self.remote = external
        self.mode = mode
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let routes = try GatewayRoutes(lan: values.decode(String.self, forKey: .lan),
                                             remote: values.decode(String.self, forKey: .remote),
                                             mode: values.decode(Mode.self, forKey: .mode)) else {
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
        var selected: URL?
        var pending: Task<Bool, Never>?
        var generation = UUID()
        var retryLANAfter: ContinuousClock.Instant?
    }
    private let state = Mutex<State?>(nil)
    var automatic: Bool { state.withLock { $0?.routes.mode == .automatic } }
    var active: URL? { state.withLock { $0?.selected } }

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

    func configure(base: URL, routes: GatewayRoutes?) {
        state.withLock {
            guard let routes else { $0?.pending?.cancel(); $0 = nil; return }
            if $0?.routes == routes, $0?.base == base { return }
            $0?.pending?.cancel()
            $0 = State(base: base, routes: routes, selected: routes.mode == .automatic ? nil :
                        (routes.mode == .lanOnly ? routes.lan : routes.remote))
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
            $0?.selected = nil
        }
        return false
    }

    func pathChanged() {
        state.withLock {
            guard $0?.routes.mode == .automatic else { return }
            $0?.generation = UUID()
            $0?.pending?.cancel()
            $0?.pending = nil
            $0?.selected = nil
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
            return Candidate(hop: Hop(generation: current.generation, selected: current.selected), routes: current.routes)
        }
    }

    var candidate: Candidate? {
        state.withLock {
            guard let current = $0, current.routes.mode == .automatic, current.selected == current.routes.remote,
                  current.retryLANAfter.map({ $0 <= .now }) ?? true else { return nil }
            return Candidate(hop: Hop(generation: current.generation, selected: current.selected), routes: current.routes)
        }
    }

    func adopt(_ candidate: Candidate) -> Bool {
        state.withLock {
            guard let current = $0, current.generation == candidate.hop.generation,
                  current.selected == current.routes.remote, current.routes.mode == .automatic,
                  current.routes == candidate.routes else { return false }
            $0?.generation = UUID()
            $0?.selected = current.routes.lan
            $0?.retryLANAfter = nil
            return true
        }
    }

    func resolve() async {
        await resolveSelection { routes in
            await Self.preferLAN(routes) { url, lan in await Self.check(url, lan: lan).available }
        }
    }

    /// A deterministic single decision for simulated reachability in tests.
    func resolve(probe: @escaping @Sendable (URL) async -> Bool) async {
        await resolveSelection { routes in await probe(routes.lan) }
    }

    private func resolveSelection(_ select: @escaping @Sendable (GatewayRoutes) async -> Bool) async {
        let work: (Task<Bool, Never>, UUID)? = state.withLock { value in
            guard let current = value, current.selected == nil else { return nil }
            if let retry = current.retryLANAfter, retry > .now {
                value?.selected = current.routes.remote
                return nil
            }
            let task = current.pending ?? Task { await select(current.routes) }
            value?.pending = task
            return (task, current.generation)
        }
        guard let (task, generation) = work else { return }
        let local = await task.value
        state.withLock {
            guard let current = $0, current.generation == generation, current.selected == nil else { return }
            $0?.selected = local ? current.routes.lan : current.routes.remote
            $0?.pending = nil
        }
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

    /// New ephemeral sessions carry neither credentials nor Access headers. A public status
    /// response identifies the protocol, not the particular account or its session.
    static func check(_ url: URL, lan: Bool) async -> Probe {
        do {
            return try await untilDeadline(.now + .seconds(2), late: { GatewayFailure.timeout }) {
                if lan, !(await onLocalNetwork()) { return Probe(milliseconds: nil, issue: .notOnLAN) }
                try Task.checkCancellation()
                guard GatewayAddress.reachable(url) else { return Probe(milliseconds: nil, issue: .unreachable) }
                let transport = HTTPTransport(cookies: false)
                defer { transport.invalidate() }
                var request = URLRequest(url: try GatewayAddress.endpoint(base: url, path: SettingsAuthPath.status),
                                         timeoutInterval: 1.5)
                request.allowsCellularAccess = !lan
                request.httpShouldHandleCookies = false
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let began = ContinuousClock.now
                let (data, response) = try await transport.data(for: request, pool: .bulk, ceiling: 65536)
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

    private static func onLocalNetwork() async -> Bool {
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

    func prepare(_ request: URLRequest, jar: HTTPCookieStorage?) throws(GatewayFailure) -> URLRequest {
        guard let current = state.withLock({ $0 }) else { return request }
        guard let target = current.selected, let original = request.url else { throw .connectionChanged }
        guard GatewayAddress.reachable(target) else { throw .tailscaleOff }
        var result = request
        let destination = try GatewayRoutes.redirect(original, from: current.base, to: target)
        result.url = destination
        if target == current.routes.lan { result.allowsCellularAccess = false }
        if request.httpShouldHandleCookies {
            result.httpShouldHandleCookies = false
            if let canonical = Self.cookieURL(original, via: destination), let cookies = jar?.cookies(for: canonical) {
                let eligible = cookies.filter { canonical.scheme == "https" || !$0.isSecure }
                if !eligible.isEmpty {
                    result.setValue(HTTPCookie.requestHeaderFields(with: eligible)["Cookie"], forHTTPHeaderField: "Cookie")
                }
            }
        }
        return result
    }
}
