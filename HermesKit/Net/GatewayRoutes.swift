import Foundation
import Network
import Synchronization

/// The account URL remains the identity and cookie namespace. Only the final transport hop changes.
nonisolated struct GatewayRoutes: Codable, Hashable, Sendable {
    enum Mode: String, Codable, Sendable { case automatic, lanOnly, remoteOnly }
    let lan: URL
    let remote: URL
    let mode: Mode

    init?(lan: String, remote: String, mode: Mode) {
        func explicitAddress(_ text: String) -> URL? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ["http://", "https://", "ws://", "wss://"].contains(where: { trimmed.lowercased().hasPrefix($0) }),
                  !trimmed.contains("\\"), !trimmed.contains(where: { $0.isWhitespace }),
                  let url = try? GatewayAddress.validatedRoute(GatewayAddress.normalizeOpenClawTyped(trimmed)),
                  url.standardized == url, (1...65535).contains(url.port ?? (url.scheme == "https" ? 443 : 80)),
                  !url.path(percentEncoded: false).split(separator: "/").contains("..") else { return nil }
            return url
        }
        guard let local = explicitAddress(lan), let external = explicitAddress(remote), local != external else { return nil }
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
/// No application request is ever used as a probe or replayed on a different route.
nonisolated final class GatewayRouting: Sendable {
    private struct State: Sendable {
        let base: URL
        let routes: GatewayRoutes
        var selected: URL?
        var pending: Task<Bool, Never>?
        var generation = 0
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
            let next = ($0?.generation ?? 0) + 1
            $0?.pending?.cancel()
            $0 = State(base: base, routes: routes, selected: routes.mode == .automatic ? nil :
                        (routes.mode == .lanOnly ? routes.lan : routes.remote), generation: next)
        }
    }

    func pathChanged() {
        state.withLock {
            guard $0?.routes.mode == .automatic else { return }
            $0?.generation += 1
            $0?.pending?.cancel()
            $0?.pending = nil
            $0?.selected = nil
        }
    }

    struct Hop: Equatable, Sendable {
        let generation: Int
        let selected: URL?
    }

    var hop: Hop? {
        state.withLock { $0.map { Hop(generation: $0.generation, selected: $0.selected) } }
    }

    func fallback(after hop: Hop) -> Bool {
        state.withLock {
            guard let current = $0, current.generation == hop.generation,
                  current.selected == hop.selected, current.routes.mode == .automatic,
                  current.selected == current.routes.lan else { return false }
            $0?.selected = current.routes.remote
            return true
        }
    }

    func lanFailed() {
        state.withLock {
            guard let current = $0, current.routes.mode == .automatic, current.selected == current.routes.lan else { return }
            $0?.selected = current.routes.remote
        }
    }

    func resolve(probe: @escaping @Sendable (URL) async -> Bool = GatewayRouting.probeLAN) async {
        let work: (Task<Bool, Never>, Int)? = state.withLock { value in
            guard let current = value, current.selected == nil else { return nil }
            let task = current.pending ?? Task { await probe(current.routes.lan) }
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

    // An HTTP probe checks reachability, not identity; HTTPS keeps system TLS verification.
    // Never send a cookie, bearer or Access header here.
    private static func probeLAN(_ base: URL) async -> Bool {
        (try? await untilDeadline(.now + .seconds(2), late: { GatewayFailure.timeout }) {
            let monitor = NWPathMonitor()
            let (paths, continuation) = AsyncStream<Bool>.makeStream()
            monitor.pathUpdateHandler = { path in
                continuation.yield(path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)))
                continuation.finish()
            }
            monitor.start(queue: .global(qos: .utility))
            defer { monitor.cancel() }
            var iterator = paths.makeAsyncIterator()
            guard await iterator.next() == true, GatewayAddress.reachable(base) else { return false }
            let transport = HTTPTransport(cookies: false)
            defer { transport.invalidate() }
            var request = URLRequest(url: try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.status), timeoutInterval: 1.5)
            request.allowsCellularAccess = false
            request.httpShouldHandleCookies = false
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await transport.data(for: request, pool: .bulk, ceiling: 65536)
            guard response.statusCode == 200 else { return false }
            return try JSONValue.parseFast(data)["auth_providers"]?.array != nil
        }) ?? false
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