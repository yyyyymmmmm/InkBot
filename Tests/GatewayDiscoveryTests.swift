import Foundation
import Testing
@testable import InkBot

@Suite("Authenticated gateway discovery")
nonisolated struct GatewayDiscoveryTests {
    let base = URL(string: "https://edge.example.com")!
    let local = "https://lan.example.com:8443"

    @Test func authenticatedLANRequiresMatchingPrivateHintAndFullCertificateDigest() throws {
        let digest = Data(repeating: 4, count: 32).base64EncodedString()
        let hint: JSONValue = ["version": 1, "lan_url": "http://192.168.44.23:9120"]
        let target = "https://192.168.44.23:45678"
        func candidate(_ address: String, _ hash: String, _ entry: URL) -> GatewayLANPin? {
            let answer: JSONValue = ["version": 2, "lan_url": .string(address), "lan_cert_sha256": .string(hash)]
            return GatewayDiscovery.secureLAN(answer, hint: hint, base: entry)
        }
        let pin = try #require(candidate(target, digest, base))
        #expect(pin.origin.absoluteString == target)
        #expect(pin.digest == Data(repeating: 4, count: 32))
        #expect(candidate(target, "AAAA", base) == nil)
        #expect(candidate(target, digest, URL(string: "http://192.168.44.23:9120")!) == nil)
        for bad in ["https://192.168.44.24:45678", "http://192.168.44.23:45678", target + "/a",
                    "https://127.0.0.1:45678", "https://192.168.44.23:0", target + "?foo",
                    "https://example.com:45678", "https://192.168.44.23", "https://user@192.168.44.23:45678"] {
            #expect(candidate(bad, digest, base) == nil)
        }
        let mismatch: JSONValue = ["version": 2, "lan_url": .string(target), "lan_cert_sha256": .string(digest),
                                   "remote_url": "https://elsewhere.example.com"]
        #expect(GatewayDiscovery.secureLAN(mismatch, hint: hint, base: base) == nil)
        #expect(GatewayDiscovery.authorizedRoutes(hint, base: base) == nil)
    }

    @Test func savedPinIsScopedAndColdLaunchRechecksLANWithoutChangingTheLogin() async throws {
        let address = URL(string: "https://192.168.44.23:45678")!
        let pin = GatewayLANPin(origin: address, digest: Data(repeating: 4, count: 32))
        let cookie = SavedCookie(name: "__Host-hermes_session_at", value: "test", domain: base.host!, secure: true)
        var account = StoredAccount(url: base.absoluteString, username: "demo", cookies: [cookie])
        let now = Date()
        account.verifiedLAN = GatewayLANBinding(accountKey: account.key, pin: pin, epoch: "one", verifiedAt: now)
        let saved = try JSONDecoder().decode(StoredAccount.self, from: JSONEncoder().encode(account))
        let routing = GatewayRouting()
        #expect(routing.restore(saved, base: base, now: now))
        #expect(routing.active == nil)
        await routing.resolve { $0 == address }
        let request = URLRequest(url: try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authMe))
        let (lan, proof) = try routing.prepared(request, jar: nil)
        #expect(lan.url?.host == address.host && !lan.allowsCellularAccess)
        #expect(proof == pin)
        #expect(routing.retryAfterFailure())
        let (remote, plain) = try routing.prepared(request, jar: nil)
        #expect(remote.url == request.url && plain == nil)
        routing.pathChanged()
        await routing.resolve { _ in true }
        #expect(routing.active == address)
        #expect(routing.invalidateDiscovery(unlessEpoch: "different"))
        #expect(!routing.restore(saved, base: base, now: now.addingTimeInterval(31 * 86400)))
        #expect(!routing.restore(saved.withoutSession, base: base, now: now))
        account.username = "another"
        #expect(!routing.restore(account, base: base, now: now))
        #expect(saved.routes == nil && saved.url == base.absoluteString)
    }

    @Test func keepsWebappSignInBindingOnlyForTheSameHome() throws {
        let suffix = "_0011223344556677"
        let jar = HTTPTransport()
        defer { jar.invalidate() }
        let pair = try #require(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local)], base: base))
        #expect(jar.routing.bind(pair, base: base, currentEpoch: "one", candidateEpoch: "one"))
        let candidate = try #require(jar.routing.candidate)
        #expect(jar.routing.adopt(candidate))
        let login = "__Host-hermes_webapp_signin" + suffix
        let names = [login, "__Host-hermes_session_at" + suffix, "__Host-hermes_session_provider" + suffix,
                     "__Host-hermes_webapp_signin_1111222233334444", "hermes_session_pkce" + suffix]
        jar.installCookies(names.map { SavedCookie(name: $0, value: "test", domain: base.host!, secure: true) })
        let request = URLRequest(url: try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authWsTicket))
        let prepared = try jar.routing.prepare(request, jar: jar.jar)
        let sent = try #require(prepared.value(forHTTPHeaderField: "Cookie"))
        #expect(sent.contains(login + "=test"))
        #expect(!sent.contains("1111222233334444"))
        #expect(!sent.contains("pkce"))
    }

    @Test func requiresLiveProofAndDoesNotOverrideManualRoutes() async throws {
        let pair = try #require(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local)], base: base))
        let routing = GatewayRouting()
        #expect(!routing.bind(pair, base: base, currentEpoch: nil, candidateEpoch: nil))
        #expect(!routing.bind(pair, base: base, currentEpoch: "one", candidateEpoch: "two"))
        #expect(routing.hop == nil)
        #expect(routing.bind(pair, base: base, currentEpoch: "one", candidateEpoch: "one"))
        #expect(routing.active == base)
        let candidate = try #require(routing.candidate)
        #expect(routing.adopt(candidate))
        #expect(routing.active == pair.lan)
        #expect(routing.retryAfterFailure())
        #expect(routing.active == base)
        routing.pathChanged()
        await routing.resolve { _ in true }
        #expect(routing.active == pair.lan)
        let manual = try #require(GatewayRoutes(lan: local, remote: base.absoluteString, mode: .remoteOnly))
        routing.configure(base: base, routes: manual)
        #expect(!routing.bind(pair, base: base, currentEpoch: "one", candidateEpoch: "one"))
        #expect(routing.active == base)
        #expect(!routing.automatic)
    }

    @Test func lanOnlyAndRestartKeepOriginalAccountAndRejectStaleCandidates() throws {
        let routing = GatewayRouting()
        let lan = try #require(URL(string: local))
        let request = URLRequest(url: try GatewayAddress.endpoint(base: lan, path: SettingsAuthPath.authMe))
        #expect(GatewayDiscovery.authorizedRoutes(["version": 1, "lan_url": .string(local)], base: lan) == nil)
        #expect(try routing.prepare(request, jar: nil).url == request.url)
        let pair = try #require(GatewayDiscovery.parse(["version": 1, "remote_url": .string(base.absoluteString)], base: lan))
        #expect(routing.bind(pair, base: lan, currentEpoch: "one", candidateEpoch: "one"))
        #expect(routing.retryAfterFailure())
        #expect(try routing.prepare(request, jar: nil).url?.host == base.host)
        let stale = try #require(routing.candidate)
        #expect(!routing.invalidateDiscovery(unlessEpoch: "one"))
        #expect(routing.invalidateDiscovery(unlessEpoch: "two"))
        #expect(!routing.adopt(stale))
        #expect(try routing.prepare(request, jar: nil).url == request.url)
        #expect(routing.discoveredRoutes == nil)
    }

    @Test func onlySecureHermesCookiesCanCrossAfterBinding() throws {
        let routing = GatewayRouting()
        let pair = try #require(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local)], base: base))
        #expect(routing.bind(pair, base: base, currentEpoch: "one", candidateEpoch: "one"))
        let candidate = try #require(routing.candidate)
        #expect(routing.adopt(candidate))
        let session = HTTPTransport()
        defer { session.invalidate() }
        session.installCookies([SavedCookie(name: "__Host-hermes_session_at", value: "example", domain: base.host!, secure: true),
                                SavedCookie(name: "hermes_session_rt", value: "other", domain: base.host!),
                                SavedCookie(name: "unrelated", value: "other", domain: base.host!, secure: true)])
        var request = URLRequest(url: try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authMe))
        request.setValue("other", forHTTPHeaderField: "Authorization")
        request.setValue("example", forHTTPHeaderField: "CF-Access-Client-Secret")
        request.setValue("example", forHTTPHeaderField: "X-Hermes-Tunnel-Auth")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let prepared = try routing.prepare(request, jar: session.jar)
        #expect(prepared.value(forHTTPHeaderField: "CF-Access-Client-Secret") == nil)
        #expect(prepared.value(forHTTPHeaderField: "X-Hermes-Tunnel-Auth") == nil)
        #expect(prepared.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(!prepared.httpShouldHandleCookies)
        #expect(prepared.value(forHTTPHeaderField: "Cookie") == "__Host-hermes_session_at=example")
        #expect(prepared.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(!prepared.allowsCellularAccess)
        request.url = try GatewayAddress.socketURL(base: base, profile: "default", ticket: "example")
        let socket = try routing.prepare(request, jar: session.jar)
        #expect(socket.url?.scheme == "wss")
        #expect(socket.url?.host == pair.lan.host)
        #expect(socket.value(forHTTPHeaderField: "Cookie") == nil)
        request.url = try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authLogout)
        let logout = try routing.prepare(request, jar: session.jar)
        #expect(logout.url?.host == pair.lan.host)
        request.url = URL(string: base.absoluteString + SettingsAuthPath.apiPrefix + "%2e%2e" + SettingsAuthPath.authPasswordLogin)
        #expect(throws: GatewayFailure.self) { try routing.prepare(request, jar: session.jar) }
        request.url = try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authPasswordLogin)
        #expect(throws: GatewayFailure.self) { try routing.prepare(request, jar: session.jar) }
    }

    @Test func rejectedSpeculativeTicketCannotClearOrReplaceLiveSession() throws {
        let session = HTTPTransport()
        defer { session.invalidate() }
        let original = SavedCookie(name: "hermes_session_at", value: "original", domain: base.host!, secure: true)
        session.installCookies([original])
        let snapshot = session.cookies(for: base)
        let url = try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authWsTicket)
        func answer(_ status: Int) throws -> HTTPURLResponse {
            try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                headerFields: ["Set-Cookie": "hermes_session_at=new; Path=/; Secure; HttpOnly"]))
        }
        let rejected = try answer(401), accepted = try answer(200)
        #expect(!session.acceptDiscoveryRenewal(rejected, base: base, snapshot: snapshot))
        #expect(session.cookies(for: base) == snapshot)
        #expect(session.acceptDiscoveryRenewal(accepted, base: base, snapshot: snapshot))
        #expect(session.cookies(for: base).first?.value == "new")
        #expect(!session.acceptDiscoveryRenewal(accepted, base: base, snapshot: snapshot))
    }

    @Test func delegatedResponsesCannotWidenCookieScope() throws {
        let session = HTTPTransport()
        defer { session.invalidate() }
        let routes = try #require(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local)], base: base))
        let routing = session.routing
        #expect(routing.bind(routes, base: base, currentEpoch: "one", candidateEpoch: "one"))
        let next = try #require(routing.candidate)
        #expect(routing.adopt(next))
        let request = URLRequest(url: try GatewayAddress.endpoint(base: base, path: SettingsAuthPath.authMe))
        let target = try GatewayAddress.endpoint(base: routes.lan, path: SettingsAuthPath.authMe)
        let name = "hermes_session_at_0011223344556677"
        session.installCookies([SavedCookie(name: name, value: "original", domain: base.host!, secure: true)])
        for (status, attributes) in [(401, "Secure; HttpOnly"), (200, "Secure"), (200, "HttpOnly"),
                                     (200, "Secure; HttpOnly; Domain=.example.com")] {
            let response = try #require(HTTPURLResponse(url: target, statusCode: status, httpVersion: nil,
                headerFields: ["Set-Cookie": "\(name)=replacement; Path=/; \(attributes)"]))
            session.acceptRoutedCookies(response, request: request)
            #expect(session.cookies(for: base).map(\.value) == ["original"])
        }
    }

    @Test func hintsWithoutExplicitPairNeverDelegate() throws {
        var reply: JSONValue = ["version": 1, "lan_url": .string(local), "remote_url": "https://edge.example.com:443/"]
        #expect(GatewayDiscovery.authorizedRoutes(reply, base: base) == nil)
        reply = ["version": 1, "trusted_routes": true, "lan_url": .string(local)]
        #expect(GatewayDiscovery.authorizedRoutes(reply, base: base) == nil)
        reply = ["version": 1, "trusted_routes": true, "lan_url": .string(local), "remote_url": "https://edge.example.com:443/"]
        let routes = try #require(GatewayDiscovery.authorizedRoutes(reply, base: base))
        #expect(routes.remote == base)
        #expect(routes.lan.absoluteString == local)
        let explicit = try #require(URL(string: "https://edge.example.com:443"))
        #expect(GatewayDiscovery.authorizedRoutes(reply, base: explicit)?.remote == explicit)
        #expect(GatewayDiscovery.authorizedRoutes(reply, base: routes.lan)?.lan == routes.lan)
    }

    @Test func onlyAnAnchoredHTTPSPairIsEligible() throws {
        #expect(!GatewayDiscovery.authorizedPluginReply(["version": 1, "remote_url": .string(base.absoluteString)]))
        #expect(!GatewayDiscovery.authorizedPluginReply(["trusted_routes": "true"]))
        #expect(GatewayDiscovery.authorizedPluginReply(["trusted_routes": true]))
        #expect(GatewayDiscovery.parse(["version": 1], base: base) == nil)
        #expect(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local), "remote_url": .null], base: base) == nil)
        let pair = try #require(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local)], base: base))
        #expect(pair.remote == base)
        #expect(pair.lan.absoluteString == local)
        #expect(pair.mode == .automatic)
        #expect(GatewayDiscovery.parse(["version": 1, "remote_url": .string(base.absoluteString)], base: pair.lan) == pair)
        #expect(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local), "remote_url": "https://other.example.com"], base: base) == nil)
        #expect(GatewayDiscovery.parse(["version": 2, "lan_url": .string(local)], base: base) == nil)
        #expect(GatewayDiscovery.parse(["version": 1, "lan_url": .string(local)], base: URL(string: "http://edge.example.com")!) == nil)
        for invalid in [base.absoluteString, "http://lan.example.com", "https://user@lan.example.com",
                        local + "?", local + "#", local + "/api/ws", "https://lan.example.com:0", "https://lan.example.com:65536"] {
            #expect(GatewayDiscovery.parse(["version": 1, "lan_url": .string(invalid)], base: base) == nil)
        }
    }
}