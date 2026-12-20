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

    @Test func onlyExplicitSecureOrigins() {
        for bad in ["http://192.168.1.1", "ws://lan.example.com", "foo.example.com", "https://user@example.com",
                    "https://example.com?query", "https://example.com/#fragment", "https://example.com/a/../b"] {
            #expect(GatewayRoutes(lan: bad, remote: base.absoluteString, mode: .automatic) == nil)
            #expect(GatewayRoutes(lan: base.absoluteString, remote: bad, mode: .remoteOnly) == nil)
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
        #expect(transport.routing.cookieURL(origin).scheme == "https")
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