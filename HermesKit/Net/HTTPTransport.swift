// One account's URLSessions (spec 01 §8.2, §19.1): ephemeral, no cache, its own cookie jar (never the shared
// storage), redirects never followed, a byte ceiling on every body. Control waits for connectivity. Interactive
// (a chat's opening page and socket tickets) and bulk (other reads, transfers, sockets) both fail fast.

import Foundation
import CryptoKit
import Security
import Synchronization

nonisolated final class HTTPTransport: Sendable {
    let routing = GatewayRouting()
    let routeFallback = Locked<(@Sendable () -> Void)?>(nil)
    private let headers: [String: String]
    let bulk: URLSession
    let control: URLSession
    /// Allocated only on the first interactive request. Discovery probes never need this pool.
    private let interactive = Mutex<URLSession?>(nil)
    private let lanPin: GatewayLANPin?
    private let localPool = Mutex<(pin: GatewayLANPin, session: URLSession)?>(nil)
    /// The account's own cookie jar (the ephemeral configuration's private store), shared by all pools.
    let jar: HTTPCookieStorage?
    /// [ssh] Active SSH tunnel ownership & live ephemeral-port route, when this transport targets an SSH gateway.
    let sshRoute: SSHTunnelRoute?
    private let delegate: TransportDelegate
    private let invalidated = Mutex(false)

    /// `cookies: false` makes a cookieless client (probe, Nous token exchange, Nous accounts).
    /// [cf-access] `headers`: sent on every request of all pools, sockets and transfers included (the gateway's
    /// Cloudflare Access token, `StoredAccount.accessHeaders`). These sessions only ever talk to the gateway's own
    /// address and never follow a redirect, so the headers go nowhere else.
    init(cookies: Bool = true, headers: [String: String] = [:], sshRoute: SSHTunnelRoute? = nil,
         lanPin: GatewayLANPin? = nil) {
        self.lanPin = lanPin
        self.sshRoute = sshRoute
        let config = URLSessionConfiguration.ephemeral
        self.headers = headers
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        if cookies {
            config.httpCookieAcceptPolicy = .always
            config.httpShouldSetCookies = true
        } else {
            config.httpCookieAcceptPolicy = .never
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
        }
        let controlConfig = config.copy() as! URLSessionConfiguration
        controlConfig.waitsForConnectivity = true
        controlConfig.timeoutIntervalForResource = 30
        controlConfig.httpCookieStorage = config.httpCookieStorage
        let delegate = TransportDelegate()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "com.inkbot.app.http"
        self.delegate = delegate
        self.jar = config.httpCookieStorage
        self.bulk = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
        self.control = URLSession(configuration: controlConfig, delegate: delegate, delegateQueue: queue)
    }

    enum Pool: String, Sendable { case bulk, control, interactive }

    /// Called under the invalidation lock. Reuse the same security, delegate and cookie policy as bulk.
    /// A pair of short-lived reads can start even when background sync is using every bulk connection.
    private func session(for pool: Pool, pin: GatewayLANPin? = nil) -> URLSession {
        if let pin {
            return localPool.withLock { current in
                if let current, current.pin == pin { return current.session }
                current?.session.finishTasksAndInvalidate()
                // Never reuse a TLS connection across two pin generations, even
                // if DHCP or a gateway restart recycled the same host and port.
                let config = bulk.configuration
                config.httpCookieStorage = nil
                config.httpShouldSetCookies = false
                config.httpCookieAcceptPolicy = .never
                config.allowsCellularAccess = false
                config.connectionProxyDictionary = [:]
                let session = URLSession(configuration: config, delegate: delegate, delegateQueue: bulk.delegateQueue)
                delegate.pin(pin, to: session)
                current = (pin, session)
                return session
            }
        }
        switch pool {
        case .bulk: return bulk
        case .control: return control
        case .interactive:
            return interactive.withLock { current in
                if let current { return current }
                let config = bulk.configuration
                config.httpCookieStorage = jar
                config.httpMaximumConnectionsPerHost = 2
                let session = URLSession(configuration: config, delegate: delegate, delegateQueue: bulk.delegateQueue)
                current = session
                return session
            }
        }
    }

    /// Assigned by the read scheduler, including timer-delayed catch-up work. Never affects mutations.
    @TaskLocal static var backgroundRead = false

    static func isOpeningHistory(_ path: String, query: [URLQueryItem], priority: TaskPriority) -> Bool {
        guard !backgroundRead, priority >= .medium, path.hasSuffix("/messages") else { return false }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard (segments.count == 5 && segments[1] == "api" && segments[2] == "sessions")
            || (segments.count == 7 && segments[1] == "api" && segments[2] == "plugins" && segments[4] == "sessions")
        else { return false }
        return query.contains { $0.name == "order" && $0.value == "latest" }
            && query.contains { $0.name == "include_compacted" && $0.value == "true" }
            && !query.contains { $0.name == "before_cursor" || $0.name == "offset" }
    }

    /// Sends one request; the whole body is returned once complete. Never follows a redirect (a 3xx is the answer).
    /// Throws `GatewayFailure.responseTooLarge` past `ceiling` (error statuses: past 1 MiB), URLError otherwise.
    func data(for request: URLRequest, pool: Pool, ceiling: Int) async throws -> (Data, HTTPURLResponse) {
        guard AppLog.detailed else { return try await send(request, pool: pool, ceiling: ceiling) }
        // [diagnostics] Detailed Logging: every request's route, answer, size and time; a failure's own words.
        let began = ContinuousClock.now
        let route = "\(request.httpMethod ?? "GET") \(AppLog.path(request.url))\(pool == .bulk ? "" : " (\(pool.rawValue))")"
        do {
            let (data, response) = try await send(request, pool: pool, ceiling: ceiling)
            let status = response.statusCode
            var line = "\(route) → \(status), \(data.count) B, \(AppLog.ms(since: began)) ms"
            if status >= 400 {
                line += ": " + AppLog.scrub(String(decoding: data.prefix(300), as: UTF8.self))
            }
            AppLog.trace("http", line)
            return (data, response)
        } catch {
            AppLog.trace("http", "\(route) → failed after \(AppLog.ms(since: began)) ms: \(AppLog.scrub(String(describing: error)))")
            throw error
        }
    }

    private func prepareRequest(_ request: URLRequest) throws(GatewayFailure) -> (URLRequest, GatewayLANPin?) {
        var (prepared, proof) = try routing.prepared(request, jar: jar)
        if let pin = proof ?? lanPin {
            guard let url = prepared.url, url.scheme == "https" || url.scheme == "wss",
                  url.host == pin.origin.host, url.port == pin.origin.port,
                  url.user == nil, url.password == nil, sshRoute == nil, headers.isEmpty else { throw .invalidDestination }
            prepared.allowsCellularAccess = false
            return (prepared, pin)
        }
        // Access service tokens are scoped to the original origin, including its scheme.
        if prepared.url?.scheme == request.url?.scheme,
           prepared.url?.host == request.url?.host, prepared.url?.port == request.url?.port {
            for (field, value) in headers { prepared.setValue(value, forHTTPHeaderField: field) }
        }
        guard let sshRoute else { return (prepared, nil) }
        return (try sshRoute.tunnels.authorizeRequest(prepared, forSavedPort: sshRoute.savedLocalPort), nil)
    }

    private func send(_ request: URLRequest, pool: Pool, ceiling: Int, allowFallback: Bool = true) async throws -> (Data, HTTPURLResponse) {
        await routing.resolve()
        let hop = routing.hop
        let handshake = routing.isHandshake(request)
        let (prepared, pin) = try prepareRequest(request)
        guard hop == routing.hop else { throw GatewayFailure.connectionChanged }
        let made: (URLSession, URLSessionDataTask)? = invalidated.withLock { dead in
            guard !dead else { return nil }
            let session = self.session(for: pool, pin: pin)
            return (session, session.dataTask(with: prepared))
        }
        guard let (session, task) = made else { throw GatewayFailure.connectionChanged }
        if pool == .interactive {
            task.priority = URLSessionTask.highPriority
        } else if pool == .bulk, request.httpMethod == "GET", Self.backgroundRead || Task.currentPriority < .medium {
            task.priority = URLSessionTask.lowPriority
        }
        let collector = TransportDelegate.Collector(ceiling: ceiling, session: session, pool: pool)
        let delegate = self.delegate
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
                collector.continuation = continuation
                // Atomically verify the transport has not been invalidated, register the collector, and resume the task
                // under the same lock as `invalidate()`/`finishAndInvalidate()` so no task can ever be resumed onto an
                // already-invalidated session with a dangling continuation.
                let started: Bool = invalidated.withLock { dead in
                    if dead || Task.isCancelled { return false }
                    delegate.register(task, collector)
                    task.resume()
                    return true
                }
                if !started {
                    collector.continuation = nil
                    task.cancel()
                    continuation.resume(throwing: Task.isCancelled ? CancellationError() : GatewayFailure.connectionChanged)
                    return
                }
                // Cancelled concurrently with registration/resume: settle immediately if we still own the collector.
                if Task.isCancelled, let taken = delegate.take(task), let cont = taken.continuation {
                    taken.continuation = nil
                    task.cancel()
                    cont.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            task.cancel()
            if invalidated.withLock({ $0 }), let taken = delegate.take(task), let cont = taken.continuation {
                taken.continuation = nil
                cont.resume(throwing: CancellationError())
            }
        }
        // Reachability alone doesn't prove the session works on LAN.
        let status = result.1.statusCode
        if status == 401 || (status == 403 && handshake) {
            guard hop == routing.hop else { throw GatewayFailure.connectionChanged }
            if let hop, routing.fallback(after: hop) {
                routeFallback.value?()
                guard allowFallback, handshake || request.httpMethod == "GET" else {
                    throw GatewayFailure.connectionChanged
                }
                return try await send(request, pool: pool, ceiling: ceiling, allowFallback: false)
            }
            // A secondary origin's refusal isn't evidence that the original login ended.
            if handshake, let endpoint = hop?.selected, routing.delegated(endpoint) {
                throw GatewayFailure.blocked
            }
        }
        guard hop == routing.hop else {
            if handshake { throw GatewayFailure.connectionChanged }
            return result
        }
        acceptRoutedCookies(result.1, request: request)
        return result
    }

    /// A discovery ticket uses a cookieless pool. Honor successful rotations only
    /// for the original account and only while its captured session is unchanged.
    func acceptDiscoveryRenewal(_ response: HTTPURLResponse, base: URL, snapshot: [SavedCookie]) -> Bool {
        guard response.statusCode == 200, base.scheme == "https", routing.hop == nil,
              let source = response.url, source == (try? GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authWsTicket)),
              let value = response.value(forHTTPHeaderField: "Set-Cookie"), let jar,
              !snapshot.isEmpty, Set(cookies(for: base)) == Set(snapshot) else { return false }
        let updates = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: source)
            .filter { GatewayRouting.sessionCookie($0, for: base) }
        guard !updates.isEmpty else { return false }
        jar.setCookies(updates, for: source, mainDocumentURL: source)
        return true
    }

    func acceptRoutedCookies(_ response: HTTPURLResponse, request: URLRequest) {
        guard request.httpShouldHandleCookies, let source = request.url, let destination = response.url,
              let value = response.value(forHTTPHeaderField: "Set-Cookie"), let jar else { return }
        let hop = routing.hop
        let separate = routing.routeJar.withLock { $0 }
        guard let endpoint = routing.responseEndpoint(for: source, receivedAt: destination, binding: separate) else { return }
        let delegated = routing.delegated(endpoint)
        guard hop == routing.hop else { return }
        if delegated, !(200..<300).contains(response.statusCode) { return }
        if let separate {
            // A refusal must not overwrite either login while checking a saved pair.
            guard response.statusCode != 401, response.statusCode != 403 else { return }
            if endpoint == separate.endpoint {
                guard destination.scheme == "https", let storage = separate.storage else { return }
                let updated = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: destination)
                storage.setCookies(updated, for: destination, mainDocumentURL: destination)
                return
            }
        }
        guard let original = GatewayRouting.cookieURL(source, via: destination) else { return }
        let secure = original.scheme == "https"
        let protected = secure ? [] : (jar.cookies ?? []).filter(\.isSecure)
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: original) {
            if delegated, !GatewayRouting.sessionCookie(cookie, for: original) { continue }
            // A cleartext response cannot set Secure cookies or replace one in the shared jar.
            if !secure, cookie.isSecure || protected.contains(where: {
                $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path
            }) { continue }
            jar.setCookies([cookie], for: original, mainDocumentURL: original)
        }
    }

    /// Atomically verifies the bulk pool is still live, registers an invalidation fallback for a per-task transfer
    /// delegate, and resumes `task`. Returns false when invalidated or cancelled before starting.
    func startTransferTask(_ task: URLSessionTask, onInvalidated: @escaping @Sendable (any Error) -> Void) -> Bool {
        invalidated.withLock { dead in
            if dead || Task.isCancelled { return false }
            let pool = localPool.withLock { local -> URLSession in
                guard let local, let url = task.originalRequest?.url, url.host == local.pin.origin.host,
                      url.port == local.pin.origin.port else { return bulk }
                return local.session
            }
            delegate.registerTransfer(task, session: pool, onInvalidated: onInvalidated)
            task.resume()
            return true
        }
    }

    /// Removes a completed or cancelled per-task transfer from the invalidation fallback registry.
    func finishTransferTask(_ task: URLSessionTask) {
        delegate.unregisterTransfer(task)
    }

    /// A WebSocket task on the bulk pool (its handshake carries the jar's cookies).
    func webSocketTask(with request: URLRequest) throws(GatewayFailure) -> URLSessionWebSocketTask {
        let (prepared, pin) = try prepareRequest(request)
        let task: URLSessionWebSocketTask? = invalidated.withLock { dead in
            dead ? nil : session(for: .bulk, pin: pin).webSocketTask(with: prepared)
        }
        guard let task else { throw .connectionChanged }
        return task
    }

    /// An upload task on the bulk pool. Made under the same lock as `invalidate`, so a sign-out or a gateway switch
    /// mid-transfer answers "Connection changed" instead of asking an invalidated session for a task (which raises an
    /// Objective-C exception and ends the app).
    func uploadTask(with request: URLRequest, fromFile file: URL) throws(GatewayFailure) -> URLSessionUploadTask {
        let (prepared, pin) = try prepareRequest(request)
        let task: URLSessionUploadTask? = invalidated.withLock { dead in
            dead ? nil : session(for: .bulk, pin: pin).uploadTask(with: prepared, fromFile: file)
        }
        guard let task else { throw .connectionChanged }
        return task
    }

    /// A download task on the bulk pool (guarded like `uploadTask`).
    func downloadTask(with request: URLRequest) throws(GatewayFailure) -> URLSessionDownloadTask {
        let (prepared, pin) = try prepareRequest(request)
        let task: URLSessionDownloadTask? = invalidated.withLock { dead in
            dead ? nil : session(for: .bulk, pin: pin).downloadTask(with: prepared)
        }
        guard let task else { throw .connectionChanged }
        return task
    }

    // MARK: Cookies

    /// Only the endpoint actually signed into can use this jar. Keep it separate
    /// from the URLSession configuration so the system cannot auto-send it elsewhere.
    func installRouteSession(_ session: GatewayRouteSession?) {
        guard let session, jar != nil else {
            routing.routeJar.withLock { $0 = nil }
            return
        }
        let storage = URLSessionConfiguration.ephemeral.httpCookieStorage
        if session.endpoint.scheme == "https", let storage {
            for cookie in session.cookies.compactMap(\.cookie) where GatewayCookies.applies(cookie, to: session.endpoint) {
                storage.setCookie(cookie)
            }
        }
        routing.routeJar.withLock { $0 = GatewayRouting.RouteJar(endpoint: session.endpoint, storage: storage) }
    }

    var routeSession: GatewayRouteSession? {
        guard let separate = routing.routeJar.withLock({ $0 }) else { return nil }
        let cookies = GatewayCookies.matching(in: separate.storage, for: separate.endpoint)
        return GatewayRouteSession(endpoint: separate.endpoint, cookies: cookies.map(SavedCookie.init))
    }

    var usesRouteSession: Bool {
        guard let endpoint = routing.active else { return false }
        return routing.routeJar.withLock { $0?.endpoint == endpoint }
    }

    func cookies(for url: URL) -> [SavedCookie] {
        GatewayCookies.matching(in: jar, for: routing.cookieStorageURL(url)).map(SavedCookie.init)
    }

    /// Replaces the jar's contents with saved cookies.
    func installCookies(_ cookies: [SavedCookie]) {
        guard let jar else { return }
        jar.cookies?.forEach(jar.deleteCookie)
        cookies.compactMap(\.cookie).forEach(jar.setCookie)
    }

    func clearCookies() {
        installCookies([])
        if let storage = routing.routeJar.withLock({ $0?.storage }) {
            storage.cookies?.forEach(storage.deleteCookie)
        }
    }

    // MARK: Lifetime

    var isInvalidated: Bool { invalidated.withLock { $0 } }

    /// [stale-pool] Drops all pools' idle keep-alive connections, so the next request opens a fresh one. The app closes
    /// its socket for the background: a pooled connection the tunnel or NAT dropped silently while the app was away
    /// would otherwise take the first ticket after the return and sit out its 8 s timeout. `flush`, not `reset`: the
    /// cookie jar (the password session) stays, and requests in flight are left alone.
    func flushConnections() {
        guard !isInvalidated else { return }
        bulk.flush {}
        control.flush {}
        interactive.withLock { $0 }?.flush {}
        localPool.withLock { $0?.session }?.flush {}
    }

    /// Requests whose answer is still awaited (tests).
    var requestsInFlight: Int { delegate.inFlight }
    var hasTransfers: Bool { delegate.hasTransfers }

    /// Cancels everything and releases the sessions (a URLSession keeps its delegate until invalidated).
    func invalidate() {
        let first = invalidated.withLock { dead -> Bool in
            defer { dead = true }
            return !dead
        }
        guard first else { return }
        bulk.invalidateAndCancel()
        control.invalidateAndCancel()
        interactive.withLock { $0 }?.invalidateAndCancel()
        localPool.withLock { $0?.session }?.invalidateAndCancel()
    }

    /// Lets requests in flight finish (a sign-out's logout), then releases the sessions.
    func finishAndInvalidate() {
        let first = invalidated.withLock { dead -> Bool in
            defer { dead = true }
            return !dead
        }
        guard first else { return }
        bulk.finishTasksAndInvalidate()
        control.finishTasksAndInvalidate()
        interactive.withLock { $0 }?.finishTasksAndInvalidate()
        localPool.withLock { $0?.session }?.finishTasksAndInvalidate()
    }
}

/// The sessions' delegate: refuses redirects and collects each data task's body under its ceiling.
nonisolated final class TransportDelegate: NSObject, URLSessionDataDelegate, Sendable {
    private let pins = Mutex<[ObjectIdentifier: GatewayLANPin]>([:])

    func pin(_ pin: GatewayLANPin, to session: URLSession) {
        pins.withLock { $0[ObjectIdentifier(session)] = pin }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let pin = pins.withLock({ $0[ObjectIdentifier(session)] }) else {
            return completionHandler(.performDefaultHandling, nil)
        }
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              !space.isProxy(), space.host == pin.origin.host, space.port == pin.origin.port,
              let trust = space.serverTrust, let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == pin.digest,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, space.host as CFString)) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    /// Touched only on the sessions' serial delegate queue (and once before `resume`).
    final class Collector: @unchecked Sendable {
        let ceiling: Int
        let sessionID: ObjectIdentifier
        let pool: HTTPTransport.Pool
        var data = Data()
        var response: HTTPURLResponse?
        var tooLarge = false
        /// The request went out on a kept-alive connection an earlier request opened, at least once (URLSession may
        /// send it again on a fresh one first): its metrics, nil until they come.
        var reused: Bool?
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        init(ceiling: Int, session: URLSession, pool: HTTPTransport.Pool) {
            self.ceiling = ceiling
            self.sessionID = ObjectIdentifier(session)
            self.pool = pool
        }

        /// Error bodies are capped at 1 MiB whatever the route allows.
        var limit: Int {
            if let status = response?.statusCode, status >= 400 { return min(ceiling, 1 << 20) }
            return ceiling
        }
    }

    /// Keyed by the task object, never by task number: this delegate serves all pools, and each URLSession numbers
    /// its tasks 1, 2, 3… on its own, so a control and a bulk request routinely share a number. An entry leaves the map
    /// when its task completes (or is cancelled before it started), so an address reused by a later task is safe.
    private let collectors = Mutex<[ObjectIdentifier: Collector]>([:])
    /// Per-task transfer delegates (upload/download) running on `bulk` that need to be settled if the session
    /// invalidates without delivering `didCompleteWithError`.
    private let transfers = Mutex<[ObjectIdentifier: (sessionID: ObjectIdentifier, fail: @Sendable (any Error) -> Void)]>([:])

    func register(_ task: URLSessionTask, _ collector: Collector) {
        collectors.withLock { $0[ObjectIdentifier(task)] = collector }
    }
    /// Removes and returns the task's collector (its taker resumes the continuation).
    func take(_ task: URLSessionTask) -> Collector? {
        collectors.withLock { $0.removeValue(forKey: ObjectIdentifier(task)) }
    }
    private func collector(_ task: URLSessionTask) -> Collector? { collectors.withLock { $0[ObjectIdentifier(task)] } }

    func registerTransfer(_ task: URLSessionTask, session: URLSession, onInvalidated: @escaping @Sendable (any Error) -> Void) {
        transfers.withLock { $0[ObjectIdentifier(task)] = (ObjectIdentifier(session), onInvalidated) }
    }

    func unregisterTransfer(_ task: URLSessionTask) {
        _ = transfers.withLock { $0.removeValue(forKey: ObjectIdentifier(task)) }
    }

    /// Requests still waiting for their task to finish (tests: nothing leaks).
    var inFlight: Int { collectors.withLock { $0.count } }
    var hasTransfers: Bool { transfers.withLock { !$0.isEmpty } }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        let sid = ObjectIdentifier(session)
        pins.withLock { $0[sid] = nil }
        let failure: any Error = error ?? GatewayFailure.connectionChanged
        let remainingCollectors = collectors.withLock { map -> [Collector] in
            var drained: [Collector] = []
            for (key, value) in map where value.sessionID == sid {
                drained.append(value)
                map.removeValue(forKey: key)
            }
            return drained
        }
        for collector in remainingCollectors {
            guard let continuation = collector.continuation else { continue }
            collector.continuation = nil
            continuation.resume(throwing: failure)
        }
        let remainingTransfers = transfers.withLock { map -> [@Sendable (any Error) -> Void] in
            var drained: [@Sendable (any Error) -> Void] = []
            for (key, value) in map where value.sessionID == sid {
                drained.append(value.fail)
                map.removeValue(forKey: key)
            }
            return drained
        }
        for fail in remainingTransfers { fail(failure) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil) // Never send credentials to a redirected host; the 3xx is the answer.
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let collector = collector(dataTask) else { return completionHandler(.allow) }
        collector.response = response as? HTTPURLResponse
        if response.expectedContentLength != NSURLSessionTransferSizeUnknown, response.expectedContentLength > Int64(collector.limit) {
            collector.tooLarge = true
            return completionHandler(.cancel)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let collector = collector(dataTask), !collector.tooLarge else { return }
        if collector.data.count + data.count > collector.limit {
            collector.tooLarge = true
            dataTask.cancel()
            return
        }
        collector.data.append(data)
    }

    /// Comes before the task's completion.
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let collector = collector(task) else { return }
        collector.reused = metrics.transactionMetrics.contains(where: \.isReusedConnection)
        // The last transaction is what answered. Separate waiting for a connection from waiting for the
        // first response byte. No query, headers, addresses, identifiers or response content in this line.
        guard AppLog.detailed, metrics.taskInterval.duration >= 1,
              let last = metrics.transactionMetrics.last else { return }
        func elapsed(_ start: Date?, _ end: Date?) -> String {
            guard let start, let end, end >= start else { return "-" }
            return String(Int(end.timeIntervalSince(start) * 1000))
        }
        let setup = elapsed(metrics.taskInterval.start, last.requestStartDate)
        let wait = elapsed(last.requestEndDate, last.responseStartDate)
        let receive = elapsed(last.responseStartDate, last.responseEndDate)
        AppLog.trace("http", "slow \(collector.pool.rawValue) setup=\(setup)ms wait=\(wait)ms receive=\(receive)ms reused=\(last.isReusedConnection) attempts=\(metrics.transactionMetrics.count)")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let collector = take(task),
              let continuation = collector.continuation else { return }
        collector.continuation = nil
        if collector.tooLarge { return continuation.resume(throwing: GatewayFailure.responseTooLarge) }
        if let error {
            // [stale-pool] Says whether a lost connection was a pooled one (`URLError.onReusedConnection`).
            if let lost = error as? URLError, lost.code == .networkConnectionLost, collector.reused == true {
                return continuation.resume(throwing: URLError(lost.code, userInfo: lost.userInfo.merging(
                    [URLError.reusedConnectionKey: true]) { $1 }))
            }
            return continuation.resume(throwing: error)
        }
        guard let response = (task.response as? HTTPURLResponse) ?? collector.response else {
            return continuation.resume(throwing: URLError(.badServerResponse))
        }
        continuation.resume(returning: (collector.data, response))
    }
}

extension URLError {
    static let reusedConnectionKey = "InkBotReusedConnection"

    /// [stale-pool] The request went out on a kept-alive connection an earlier request had opened: a pooled connection
    /// may just have gone stale while the app was away, a fresh one dropped at once is the gateway's (or network's) answer.
    var onReusedConnection: Bool { (userInfo[Self.reusedConnectionKey] as? Bool) == true }
}
