import Foundation
import Synchronization
import Testing
@testable import InkBot

@Suite("Gateway dual routes")
nonisolated struct GatewayRouteTests {
    private let base = URL(string: "https://account.example.com/root")!
    private func routes(_ mode: GatewayRoutes.Mode = .automatic) -> GatewayRoutes {
        GatewayRoutes(lan: "wss://lan.example.com:8443/local/", remote: "https://edge.example.com", mode: mode)!
    }

    @Test func onlyCurrentAutomaticLANCanFailOver() async throws {
        let routing = GatewayRouting()
        routing.configure(base: base, routes: routes())
        await routing.resolve { _ in true }
        let first = try #require(routing.hop)
        routing.pathChanged()
        await routing.resolve { _ in true }
        #expect(!routing.fallback(after: first))
        let current = try #require(routing.hop)
        #expect(routing.fallback(after: current))
        #expect(routing.active == routes().remote)
        #expect(!routing.fallback(after: current))
    }

    @Test func immediateLANSkipsRemoteDiscoveryAndSelectedHopIsReused() async {
        let remoteChecks = Mutex(0)
        let local = await GatewayRouting.preferLAN(routes()) { _, lan in
            if !lan { remoteChecks.withLock { $0 += 1 } }
            return true
        }
        #expect(local)
        #expect(remoteChecks.withLock { $0 } == 0)
        let routing = GatewayRouting()
        routing.configure(base: base, routes: routes())
        await routing.resolve { _ in local }
        let hop = routing.hop
        await routing.resolve { _ in Issue.record("Existing route probed again"); return false }
        #expect(routing.hop == hop)
        #expect(routing.active == routes().lan)
    }

    @Test func cellularGoesStraightToTheRemoteWithoutAStatusRequest() async {
        for recovering in [false, true] {
            let local = await GatewayRouting.selectLAN(routes(), recovering: recovering, onLocalNetwork: { false }) { _, _ in
                Issue.record("A cellular path already ruled out LAN")
                return true
            }
            #expect(!local)
        }
    }

    @Test func firstDialOnlyTestsLANAndBoundsTheWaitOnUnrelatedWiFi() async {
        let pair = routes()
        let attempted = Mutex<[URL]>([])
        let local = await GatewayRouting.selectLAN(pair, recovering: false, onLocalNetwork: { true }) { url, lan in
            attempted.withLock { $0.append(url) }
            return lan
        }
        #expect(local)
        #expect(attempted.withLock { $0 } == [pair.lan])
        let slow = await GatewayRouting.selectLAN(pair, recovering: false, budget: .milliseconds(30),
                                                  onLocalNetwork: { true }) { _, lan in
            if !lan { Issue.record("The first dial must not preflight the remote") }
            try? await Task.sleep(for: .milliseconds(350))
            return true
        }
        #expect(!slow)
        let recovered = await GatewayRouting.selectLAN(pair, recovering: true, budget: .milliseconds(30),
                                                       onLocalNetwork: { true }) { _, lan in
            guard lan else { return false }
            try? await Task.sleep(for: .milliseconds(100))
            return true
        }
        #expect(recovered)
    }

    @Test func unverifiedLANIsNeverSelectedEvenAfterAPathChangeOrRemoteFailure() async throws {
        let pair = routes()
        let draft = try #require(GatewayRoutes(lan: pair.lan.absoluteString, remote: pair.remote.absoluteString,
                                               mode: .automatic, pendingLAN: true))
        let restored = try JSONDecoder().decode(GatewayRoutes.self, from: JSONEncoder().encode(draft))
        #expect(restored.pendingLAN)
        let routing = GatewayRouting()
        routing.configure(base: base, routes: restored)
        for step in 0...2 {
            if step == 1 { routing.pathChanged() }
            if step == 2 { #expect(!routing.retryAfterFailure()) }
            await routing.resolve { _ in Issue.record("Discovery cannot grant trust"); return true }
            #expect(routing.active == pair.remote)
            #expect(routing.candidate == nil)
            let hop = try #require(routing.hop)
            let forced = GatewayRouting.Candidate(hop: hop, routes: draft)
            #expect(!routing.adopt(forced))
            let request = URLRequest(url: base.appendingPathComponent("api/status"))
            let target = try routing.prepare(request, jar: nil)
            #expect(target.url == pair.remote.appendingPathComponent("api/status"))
        }
        routing.configure(base: base, routes: pair)
        await routing.resolve { _ in true }
        #expect(routing.active == pair.lan)
    }

    @Test func slowRemoteProbeStillSucceedsAndNeverCarriesCookiesAcrossChecks() async throws {
        let server = try LoopbackHTTP(delay: { request in request.path.hasPrefix("/cold/") ? 2.1 : 0 },
                                      headers: { _ in ["Set-Cookie": "fixture=sample; Path=/"] }) { _ in
            (200, Data(#"{"auth_providers":[]}"#.utf8))
        }
        let port = try await server.start()
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(port)"))
        let cold = await GatewayRouting.check(url.appendingPathComponent("cold"), lan: false)
        #expect(cold.available)
        #expect((cold.milliseconds ?? 0) >= 2_000)
        let warm = await GatewayRouting.check(url, lan: false)
        #expect(warm.available)
        #expect(server.requests.count == 2)
        #expect(server.requests.allSatisfy { $0.headers["cookie"] == nil && $0.authorization == nil })
    }

    @Test func fastRemoteBoundsWaitForUnrelatedWiFiAndRespectsLANGrace() async {
        let cancelled = Mutex(false)
        let local = await GatewayRouting.preferLAN(routes(), grace: .milliseconds(15)) { _, lan in
            guard lan else { return true }
            do { try await Task.sleep(for: .seconds(3)) }
            catch { cancelled.withLock { $0 = true } }
            return true
        }
        #expect(!local)
        #expect(cancelled.withLock { $0 })

        let near = await GatewayRouting.preferLAN(routes(), grace: .seconds(1)) { _, lan in
            if lan { try? await Task.sleep(for: .milliseconds(20)) }
            return true
        }
        #expect(near)
        let protected = await GatewayRouting.preferLAN(routes(), grace: .zero) { _, lan in
            if lan { try? await Task.sleep(for: .milliseconds(20)) }
            return lan
        }
        #expect(protected)
    }

    @Test func pendingLANHandoffIsScopedToExactlyOneRouteGeneration() async throws {
        let routing = GatewayRouting()
        routing.configure(base: base, routes: routes())
        await routing.resolve { _ in false }
        let previous = try #require(routing.candidate)
        routing.pathChanged()
        await routing.resolve { _ in false }
        #expect(!routing.adopt(previous))
        let current = try #require(routing.candidate)
        #expect(routing.active == routes().remote)
        #expect(routing.adopt(current))
        #expect(routing.active == routes().lan)
        #expect(!routing.adopt(current))
        let lan = try #require(routing.hop)
        #expect(routing.retryAfterFailure())
        #expect(!routing.fallback(after: lan))
        #expect(routing.active == routes().remote)
        #expect(!routing.retryAfterFailure())
        #expect(routing.active == nil)
        await routing.resolve { _ in true }
        #expect(routing.active == routes().lan)
    }

    @Test func rejectedLANSessionDoesNotCycleBackOnPublicStatusAlone() async throws {
        let routing = GatewayRouting()
        routing.configure(base: base, routes: routes())
        await routing.resolve { _ in true }
        let hop = try #require(routing.hop)
        #expect(routing.fallback(after: hop))
        #expect(routing.candidate == nil)
        routing.pathChanged()
        await routing.resolve { _ in Issue.record("Credentials were just refused on LAN"); return true }
        #expect(routing.active == routes().remote)
        routing.configure(base: base, routes: nil)
        routing.configure(base: base, routes: routes())
        await routing.resolve { _ in true }
        #expect(!routing.fallback(after: hop))
    }

    /// A REST 401 can arrive long after the LAN socket reached ready. Reconcile the socket
    /// on a second, authenticated connection without clearing the REST fallback decision.
    @Test func aLiveLANSocketFollowsRESTFallbackAtIdle() async throws {
        let ready = #"{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{"replay_epoch":"test"}}}"#
        let lan = try LoopbackWebSocketServer(onOpen: { $0.sendText(ready) }, onRPC: { _, _ in })
        let remote = try LoopbackWebSocketServer(onOpen: { $0.sendText(ready) }, onRPC: { peer, frame in
            guard let id = frame["id"]?.int else { return }
            peer.sendText(#"{"jsonrpc":"2.0","id":\#(id),"result":{"remote":true}}"#)
        })
        let localPort = try await lan.start()
        defer { lan.stop() }
        let remotePort = try await remote.start()
        defer { remote.stop() }
        let routes = try #require(GatewayRoutes(lan: "http://127.0.0.1:\(localPort)",
                                                remote: "http://127.0.0.1:\(remotePort)", mode: .automatic))
        var stored = StoredAccount(url: routes.remote.absoluteString, username: "tester")
        stored.routes = routes
        let transport = HTTPTransport()
        transport.routing.configure(base: routes.remote, routes: routes)
        await transport.routing.resolve { _ in true }
        let vault = Fixtures.testVault("fallback-\(UUID().uuidString)")
        defer { vault.removeAll() }
        let client = LiveGatewayClient(stored: stored, transport: transport, vault: vault, verified: false, watchNetwork: false)
        defer { client.shutdown() }
        try await waitFor(client, .ready, within: 8)
        #expect(client.activeGatewayRoute == routes.lan)
        let hop = try #require(transport.routing.hop)
        #expect(transport.routing.fallback(after: hop))
        transport.routeFallback.value?()
        try await eventually(within: 5, "socket follows remote REST route") { client.activeGatewayRoute == routes.remote }
        #expect(transport.routing.candidate == nil)
        #expect(client.state == .ready)
        let reply = try await client.call("profiles.list", [:], timeout: .seconds(5))
        #expect(reply["remote"]?.bool == true)
    }

    @Test func onlyExactTicketPathCanRetryAPost() throws {
        let routing = GatewayRouting()
        routing.configure(base: base, routes: routes())
        var ticket = URLRequest(url: try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authWsTicket))
        ticket.httpMethod = "POST"
        #expect(routing.isHandshake(ticket))
        for path in ["/files" + SettingsAuthPath.authWsTicket, SettingsAuthPath.authMe, SettingsAuthPath.authWsTicket + "?echo=1"] {
            ticket.url = try GatewayAddress.endpoint(base: base, path: path)
            #expect(!routing.isHandshake(ticket))
        }
    }

    @Test func diagnosticStatusChecksAreAnonymousAndRequireHermes() async throws {
        let server = try LoopbackHTTP { req in
            (200, Data((req.path == SettingsAuthPath.status ? #"{"auth_providers":[]}"# : #"{"other":true}"#).utf8))
        }
        let port = try await server.start()
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(port)"))
        let up = await GatewayRouting.check(url, lan: false)
        let unexpected = await GatewayRouting.check(url.appendingPathComponent("other"), lan: false)
        #expect(up.available && (up.milliseconds ?? 0) > 0)
        #expect(!unexpected.available && unexpected.issue == .unexpectedResponse)
        #expect(server.requests.count == 2)
        for request in server.requests {
            #expect(request.method == "GET")
            #expect(request.body.isEmpty)
            #expect(request.authorization == nil)
            #expect(request.headers["cookie"] == nil)
            #expect(request.headers["cf-access-client-secret"] == nil)
        }
        #expect(GatewayRouting.Report(lan: up, remote: unexpected, mode: .automatic).usable)
        #expect(!GatewayRouting.Report(lan: up, remote: unexpected, mode: .remoteOnly).usable)
        #expect(GatewayRouting.Report(lan: up, remote: unexpected, mode: .lanOnly).usable)
    }

    @Test func legacyAndRoundTrip() throws {
        let legacy = Data(#"{"url":"https://account.example.com/root","username":"test"}"#.utf8)
        var account = try JSONDecoder().decode(StoredAccount.self, from: legacy)
        #expect(account.routes == nil)
        let key = account.key
        let id = account.gatewayAccount?.id
        account.routes = routes()
        let saved = try JSONDecoder().decode(StoredAccount.self, from: JSONEncoder().encode(account))
        #expect(saved.key == key)
        #expect(saved.gatewayAccount?.id == id)
        #expect(saved.withoutSession.routes == routes())
    }

    @Test func onlyExplicitValidAddresses() {
        for bad in ["ftp://lan.example.com", "foo.example.com", "https://user@example.com", "http://user@example.com",
                    "https://example.com?query", "http://example.com/#fragment", "http://example.com/a/../b",
                    "http://example.com:0", "http://example.com:65536"] {
            #expect(GatewayRoutes(lan: bad, remote: base.absoluteString, mode: .automatic) == nil)
            #expect(GatewayRoutes(lan: base.absoluteString, remote: bad, mode: .remoteOnly) == nil)
        }
        #expect(GatewayRoutes(lan: "ws://edge.example.com/", remote: "http://edge.example.com", mode: .lanOnly) == nil)
        #expect(throws: GatewayFailure.self) { try GatewayAddress.validated("http://edge.example.com") }
    }

    @Test(arguments: ["http", "https"], ["http", "https"])
    func restAndSocketFollowTheSelectedEndpoint(lanScheme: String, remoteScheme: String) throws {
        let routing = GatewayRouting()
        let rest = URLRequest(url: URL(string: "https://account.example.com/root/api?q=a%2Bb")!)
        let socket = URLRequest(url: URL(string: "wss://account.example.com/root/api/ws?t=a%2Bb")!)
        for (mode, scheme, address) in [(GatewayRoutes.Mode.lanOnly, lanScheme, "lan.example.com:8080/local"),
                                        (.remoteOnly, remoteScheme, "edge.example.com:8443/remote")] {
            let routes = try #require(GatewayRoutes(lan: "\(lanScheme)://lan.example.com:8080/local/",
                                                     remote: "\(remoteScheme)://edge.example.com:8443/remote/", mode: mode))
            let decoded = try JSONDecoder().decode(GatewayRoutes.self, from: JSONEncoder().encode(routes))
            #expect(decoded == routes)
            routing.configure(base: base, routes: decoded)
            let preparedREST = try routing.prepare(rest, jar: nil)
            let preparedSocket = try routing.prepare(socket, jar: nil)
            let socketScheme = scheme == "https" ? "wss" : "ws"
            #expect(preparedREST.url?.absoluteString == "\(scheme)://\(address)/api?q=a%2Bb")
            #expect(preparedSocket.url?.absoluteString == "\(socketScheme)://\(address)/api/ws?t=a%2Bb")
        }
    }

    @Test func socketPrefixAndOrigin() throws {
        let socket = URL(string: "wss://account.example.com/root/ws?t=a%2Bb")!
        let target = try GatewayRoutes.redirect(socket, from: base, to: routes().lan)
        #expect(target.absoluteString == "wss://lan.example.com:8443/local/ws?t=a%2Bb")
        for bad in ["https://other.example.com/root/api", "https://account.example.com/root2/api",
                    "https://account.example.com:1234/root/ws"] {
            #expect(throws: GatewayFailure.self) {
                try GatewayRoutes.redirect(URL(string: bad)!, from: base, to: routes().remote)
            }
        }
    }

    @Test func sharedProbeAndStickyFallback() async throws {
        let routing = GatewayRouting()
        routing.configure(base: base, routes: routes())
        let calls = Mutex(0)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { await routing.resolve { _ in calls.withLock { $0 += 1 }; return true } }
            }
        }
        let count = calls.withLock { $0 }
        #expect(count == 1)
        #expect(routing.active == routes().lan)
        var post = URLRequest(url: base.appendingPathComponent("send"))
        post.httpMethod = "POST"
        post.httpBody = Data([1, 2])
        let prepared = try routing.prepare(post, jar: nil)
        #expect(prepared.httpBody == post.httpBody)
        #expect(!prepared.allowsCellularAccess)
        routing.lanFailed()
        await routing.resolve { _ in true }
        #expect(routing.active == routes().remote)
        #expect(prepared.url?.host == routes().lan.host)
        routing.pathChanged()
        await routing.resolve { _ in routing.pathChanged(); return true }
        #expect(routing.active == nil)
        await routing.resolve { _ in false }
        #expect(routing.active == routes().remote)
    }

    @Test func cookieScopeAndBearerIsolation() throws {
        let transport = HTTPTransport()
        defer { transport.invalidate() }
        transport.routing.configure(base: base, routes: routes(.lanOnly))
        transport.installCookies([SavedCookie(name: "fixture", value: "sample", domain: "account.example.com", secure: true)])
        var request = URLRequest(url: base.appendingPathComponent("api"))
        let routed = try transport.routing.prepare(request, jar: transport.jar)
        #expect(routed.value(forHTTPHeaderField: "Cookie") == "fixture=sample")
        #expect(!routed.httpShouldHandleCookies)
        request.httpShouldHandleCookies = false
        let bearer = try transport.routing.prepare(request, jar: transport.jar)
        #expect(bearer.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func cleartextDoesNotSendOrSetSecureCookies() throws {
        let transport = HTTPTransport()
        defer { transport.invalidate() }
        let lan = "http://lan.example.com/local"
        let remote = "https://edge.example.com"
        transport.routing.configure(base: base, routes: GatewayRoutes(lan: lan, remote: remote, mode: .lanOnly))
        transport.installCookies([
            SavedCookie(name: "secure", value: "sample", domain: "account.example.com", secure: true),
            SavedCookie(name: "plain", value: "sample", domain: "account.example.com")
        ])
        let request = URLRequest(url: base.appendingPathComponent("api"))
        let socket = URLRequest(url: URL(string: "wss://account.example.com/root/api/ws")!)
        for original in [request, socket] {
            let prepared = try transport.routing.prepare(original, jar: transport.jar)
            #expect(prepared.value(forHTTPHeaderField: "Cookie") == "plain=sample")
            #expect(!prepared.httpShouldHandleCookies)
        }
        let replyURL = URL(string: lan + "/api")!
        // An HTTP response may arrive after the selected route has switched back to HTTPS.
        transport.routing.configure(base: base, routes: GatewayRoutes(lan: lan, remote: remote, mode: .remoteOnly))
        for cookie in ["injected=no; Path=/; Secure", "secure=no; Path=/", "new=yes; Path=/"] {
            let response = try #require(HTTPURLResponse(url: replyURL, statusCode: 200, httpVersion: nil,
                                                         headerFields: ["Set-Cookie": cookie]))
            transport.acceptRoutedCookies(response, request: request)
        }
        let saved = transport.cookies(for: base)
        #expect(!saved.contains { $0.name == "injected" })
        #expect(saved.contains { $0.name == "new" })
        let prepared = try transport.routing.prepare(socket, jar: transport.jar)
        #expect(prepared.value(forHTTPHeaderField: "Cookie")?.contains("secure=sample") == true)
    }

    @Test func legacyCleartextIdentityNeverBecomesTheTransport() throws {
        let origin = URL(string: "http://192.168.1.1:8080")!
        let transport = HTTPTransport()
        defer { transport.invalidate() }
        transport.routing.configure(base: origin, routes: routes())
        let request = URLRequest(url: origin.appendingPathComponent("api"))
        #expect(throws: GatewayFailure.self) { try transport.routing.prepare(request, jar: nil) }
        transport.routing.configure(base: origin, routes: routes(.remoteOnly))
        let prepared = try transport.routing.prepare(request, jar: nil)
        #expect(prepared.url?.absoluteString == "https://edge.example.com/api")
        #expect(transport.routing.cookieStorageURL(origin).scheme == "https")
    }

    @Test func fixedModesNeverProbeOrFailOver() async {
        for mode in [GatewayRoutes.Mode.lanOnly, .remoteOnly] {
            let routing = GatewayRouting()
            routing.configure(base: base, routes: routes(mode))
            routing.pathChanged()
            routing.lanFailed()
            await routing.resolve { _ in Issue.record("Unexpected probe"); return false }
            #expect(routing.active == (mode == .lanOnly ? routes().lan : routes().remote))
        }
    }
}
