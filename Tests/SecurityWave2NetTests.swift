// Wave 2 Apple Networking and Terminal security regression tests:
// - SEC-M12 (AWP-07): OSC 52/8/title limits & sanitization, multi-line paste confirmation
// - SEC-M13 (ANA-04): PublicHostPolicy port/NAT64/Teredo/no-positive-cache, RemoteImageLoad peer-IP enforcement

import Foundation
import Synchronization
import Testing
import UIKit
@testable import InkBot

@Suite("Security Wave 2: Net, Terminal", .serialized)
struct SecurityWave2NetTests {

    // MARK: - SEC-M13: PublicHostPolicy & RemoteImageLoad

    @Test("PublicHostPolicy restricts ports to 443 and blocks RFC 8215 NAT64 and Teredo")
    func publicHostPolicyPortsAndIPv6Ranges() {
        #expect(PublicHostPolicy.publicHTTPS(URL(string: "https://cdn.example.com/a.png")))
        #expect(PublicHostPolicy.publicHTTPS(URL(string: "https://cdn.example.com:443/a.png")))
        #expect(!PublicHostPolicy.publicHTTPS(URL(string: "https://cdn.example.com:8443/a.png")))
        #expect(!PublicHostPolicy.publicHTTPS(URL(string: "https://cdn.example.com:8080/a.png")))
        #expect(!PublicHostPolicy.publicHTTPS(URL(string: "https://93.184.216.34:444/a.png")))

        // RFC 8215 local-use NAT64: 64:ff9b:1::/48 must always be blocked even with a public embedded IPv4
        let nat64LocalPublic = PublicHostPolicy.addressBytes("64:ff9b:1::93.184.216.34")!
        let nat64Local = PublicHostPolicy.addressBytes("64:ff9b:1::1")!
        #expect(!PublicHostPolicy.publicAddress(nat64LocalPublic))
        #expect(!PublicHostPolicy.publicAddress(nat64Local))

        // Well-known NAT64 64:ff9b::/96 still judges by embedded IPv4
        #expect(PublicHostPolicy.publicAddress(PublicHostPolicy.addressBytes("64:ff9b::93.184.216.34")!))
        #expect(!PublicHostPolicy.publicAddress(PublicHostPolicy.addressBytes("64:ff9b::10.0.0.1")!))

        // Teredo 2001::/32 must be blocked
        let teredo = PublicHostPolicy.addressBytes("2001:0:4136:e378:8000:63bf:3fff:fdd2")!
        #expect(!PublicHostPolicy.publicAddress(teredo))

        // Global unicast IPv6 outside blocked ranges still allowed
        #expect(PublicHostPolicy.publicAddress(PublicHostPolicy.addressBytes("2606:2800:220:1:248:1893:25c8:1946")!))
    }

    @Test("PublicHosts does not cache positive DNS verdicts across rebinding")
    func publicHostsRefusesReboundDNS() async {
        let count = Mutex(0)
        let hosts = PublicHostPolicy.PublicHosts { _ in
            let n = count.withLock { c -> Int in
                c += 1
                return c
            }
            return n == 1 ? [[93, 184, 216, 34]] : [[10, 0, 0, 5]]
        }
        let url = URL(string: "https://rebind.example.com/photo.png")!
        #expect(await PublicHostPolicy.allowed(url, hosts: hosts))
        #expect(!(await PublicHostPolicy.allowed(url, hosts: hosts)), "rebound private IP must not hit a stale positive cache")
    }

    @Test("PublicHostPolicy.evaluatePeerAddresses enforces public peer IPs and fails closed on missing")
    func evaluatePeerAddressesVerdicts() {
        #expect(PublicHostPolicy.evaluatePeerAddresses(["93.184.216.34"]) == .allPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["93.184.216.34", "2606:2800:220:1:248:1893:25c8:1946"]) == .allPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["93.184.216.34", "10.0.0.5"]) == .nonPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["127.0.0.1"]) == .nonPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["100.64.0.1"]) == .nonPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["64:ff9b:1::1"]) == .nonPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["2001:0:4136:e378:8000:63bf:3fff:fdd2"]) == .nonPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses(["not-an-ip"]) == .nonPublic)
        #expect(PublicHostPolicy.evaluatePeerAddresses([]) == .missing)
        #expect(PublicHostPolicy.evaluatePeerAddresses([nil, ""]) == .missing)
    }

    @Test("RemoteImageLoad rejects private peer IPs and missing peer metrics, accepts verified public peer")
    func remoteImageLoadPeerIPChecks() async throws {
        let png = Self.oneByOnePNG()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubImageURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        StubImageURLProtocol.body.withLock { $0 = png }

        func runLoad(reportedAddresses: [String?]?) async throws -> Data {
            let extractor: RemoteImageLoad.PeerAddressExtractor = if let addresses = reportedAddresses {
                { @Sendable _ in addresses }
            } else {
                { @Sendable metrics in metrics.transactionMetrics.map(\.remoteAddress) }
            }
            let load = RemoteImageLoad(ceiling: 1024 * 64, checksPeer: true, extractPeerAddresses: extractor) { _, _ in true }
            let request = URLRequest(url: URL(string: "https://cdn.example.com/pixel.png")!)
            return try await withCheckedThrowingContinuation { continuation in
                load.start(request, on: session, continuation)
            }
        }

        // Private IPv4 peer rejected
        await #expect(throws: RemoteImageFetch.Refused.self) {
            _ = try await runLoad(reportedAddresses: ["10.0.0.5"])
        }
        // Loopback peer rejected
        await #expect(throws: RemoteImageFetch.Refused.self) {
            _ = try await runLoad(reportedAddresses: ["127.0.0.1"])
        }
        // Tailscale CGNAT peer rejected
        await #expect(throws: RemoteImageFetch.Refused.self) {
            _ = try await runLoad(reportedAddresses: ["100.100.100.100"])
        }
        // Real URLProtocol transaction metrics with no remoteAddress fail closed
        await #expect(throws: RemoteImageFetch.Refused.self) {
            _ = try await runLoad(reportedAddresses: nil)
        }
        // Missing address in metrics fails closed
        await #expect(throws: RemoteImageFetch.Refused.self) {
            _ = try await runLoad(reportedAddresses: [])
        }
        // Public peer IP succeeds and returns decoded PNG bytes
        let data = try await runLoad(reportedAddresses: ["93.184.216.34"])
        #expect(data == png)
    }

    // MARK: - SEC-M12: Terminal OSC & Paste Guard

    @MainActor
    @Test("TerminalOSCPolicy bounds OSC bytes, sanitizes titles, validates links, caps OSC 52, and checks multi-line paste")
    func terminalOSCPolicyGuards() {
        #expect(TerminalOSCPolicy.maximumOscBytes == 128 * 1024)
        #expect(TerminalOSCPolicy.maximumClipboardBytes == 64 * 1024)
        #expect(TerminalOSCPolicy.maximumTitleLength == 120)

        // InkBotTerminalView initializes cleanly with hardened options
        let view = InkBotTerminalView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), font: nil)
        #expect(view.bounds.width == 320)

        // Title sanitization: strips control, bidi, invisible chars, collapses whitespace, caps length
        let dirtyTitle = "  \u{001B}[31mzsh\u{202E}evil\u{200B}\u{FEFF}\n\t—  shell\u{0007}  "
        #expect(TerminalOSCPolicy.sanitizeTitle(dirtyTitle) == "[31mzshevil — shell")
        let hugeTitle = String(repeating: "x", count: 250)
        #expect(TerminalOSCPolicy.sanitizeTitle(hugeTitle).count == 120)

        // OSC 52 clipboard payload cap
        let validPayload = Data("hello world".utf8)
        #expect(TerminalOSCPolicy.validatedClipboardPayload(validPayload) == "hello world")
        #expect(TerminalOSCPolicy.validatedClipboardPayload(Data()) == nil)
        let exactLimit = Data(repeating: 0x61, count: TerminalOSCPolicy.maximumClipboardBytes)
        #expect(TerminalOSCPolicy.validatedClipboardPayload(exactLimit)?.count == TerminalOSCPolicy.maximumClipboardBytes)
        let overLimit = Data(repeating: 0x61, count: TerminalOSCPolicy.maximumClipboardBytes + 1)
        #expect(TerminalOSCPolicy.validatedClipboardPayload(overLimit) == nil)
        let invalidUTF8 = Data([0xFF, 0xFE, 0xFD])
        #expect(TerminalOSCPolicy.validatedClipboardPayload(invalidUTF8) == nil)

        // OSC 8 link validation
        #expect(TerminalOSCPolicy.validatedOpenLink("https://docs.example.com/guide")?.host == "docs.example.com")
        #expect(TerminalOSCPolicy.validatedOpenLink("http://example.com/path")?.scheme == "http")
        #expect(TerminalOSCPolicy.validatedOpenLink("javascript:alert(1)") == nil)
        #expect(TerminalOSCPolicy.validatedOpenLink("file:///etc/passwd") == nil)
        #expect(TerminalOSCPolicy.validatedOpenLink("data:text/html,hi") == nil)
        #expect(TerminalOSCPolicy.validatedOpenLink("https://trusted.example.com@evil.example.com/") == nil)
        #expect(TerminalOSCPolicy.validatedOpenLink("https://example.com/\u{202E}spoof") == nil)

        // Multi-line paste guard
        #expect(TerminalOSCPolicy.pasteLineCountNeedingConfirmation("ls -la", bracketedPasteMode: false) == nil)
        #expect(TerminalOSCPolicy.pasteLineCountNeedingConfirmation("ls -la\n", bracketedPasteMode: false) == 1)
        #expect(TerminalOSCPolicy.pasteLineCountNeedingConfirmation("echo 1\necho 2\necho 3", bracketedPasteMode: false) == 3)
        #expect(TerminalOSCPolicy.pasteLineCountNeedingConfirmation("echo 1\necho 2", bracketedPasteMode: true) == nil)
    }

    // MARK: - Helpers

    private static func oneByOnePNG() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1))
        return renderer.pngData { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }
}

private nonisolated final class StubImageURLProtocol: URLProtocol, @unchecked Sendable {
    static let body = Mutex<Data>(Data())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let data = Self.body.withLock { $0 }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://cdn.example.com/pixel.png")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "image/png", "Content-Length": "\(data.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
