import Foundation

/// Called only on the authenticated account socket. Never interpret a public status,
/// a QR code or an unsolicited event as permission to contact another origin.
nonisolated enum GatewayDiscovery {
    static let method = "inkbot.routes.discover"
    // Hermes plugin RPCs are namespaced. The read-only listener plugin can also
    // return ordinary hints, which do not authorize delegation of a login.
    static let pluginMethod = "plugin.inkbot-routes.discover"
    static let secureMethod = "plugin.inkbot-routes.secure"

    // A private HTTP listener is an address hint only. The pin comes exclusively
    // from a second RPC on the *authenticated original* TLS socket.
    static func privateHint(_ hint: JSONValue, base: URL) -> String? {
        guard hint["version"] == .number(1), hint["trusted_routes"] == nil,
              origin(base.absoluteString) == base, let host = base.host,
              !GatewayAddress.cleartextAllowed(host: host), matchesRemote(hint, base: base),
              let raw = hint["lan_url"]?.string, let url = URL(string: raw),
              let ip = url.host, isPrivateIPv4(ip), let port = url.port, (1...65535).contains(port),
              raw == "http://\(ip):\(port)" else { return nil }
        return ip
    }

    static func secureLAN(_ reply: JSONValue, hint: JSONValue, base: URL) -> GatewayLANPin? {
        guard let ip = privateHint(hint, base: base), reply["version"] == .number(2),
              matchesRemote(reply, base: base), let raw = reply["lan_url"]?.string,
              let lan = origin(raw), lan.host == ip, raw == lan.absoluteString,
              let encoded = reply["lan_cert_sha256"]?.string, encoded.utf8.count == 44,
              let digest = Data(base64Encoded: encoded), digest.base64EncodedString() == encoded else { return nil }
        let pin = GatewayLANPin(origin: lan, digest: digest)
        return pin.routes(for: base) == nil ? nil : pin
    }

    private static func matchesRemote(_ reply: JSONValue, base: URL) -> Bool {
        guard let value = reply["remote_url"] else { return true }
        guard let remote = value.string.flatMap(origin) else { return false }
        return remote.host == base.host && (remote.port ?? 443) == (base.port ?? 443)
    }

    static func isPrivateIPv4(_ ip: String) -> Bool {
        let bytes = ip.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({ String($0) }).joined(separator: ".") == ip else { return false }
        return bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) || (bytes[0] == 192 && bytes[1] == 168)
    }

    static func authorizedPluginReply(_ reply: JSONValue) -> Bool {
        reply["trusted_routes"] == .bool(true)
    }

    // Native and namespaced RPCs must both explicitly authorize the complete pair.
    // An omitted endpoint is fine for parsing hints, not for sharing a session.
    static func authorizedRoutes(_ reply: JSONValue, base: URL) -> GatewayRoutes? {
        guard authorizedPluginReply(reply), reply["lan_url"] != nil, reply["remote_url"] != nil else { return nil }
        return parse(reply, base: base)
    }

    static func parse(_ reply: JSONValue, base: URL) -> GatewayRoutes? {
        guard reply["version"] == .number(1), origin(base.absoluteString) == base else { return nil }
        // An omitted side means the current origin. An explicitly malformed side
        // invalidates the whole advertisement, even if the other URL looks valid.
        func address(_ key: String) -> URL? {
            guard let value = reply[key] else { return base }
            guard let url = value.string.flatMap(origin) else { return nil }
            // Keep the exact account URL as the cookie namespace, even for explicit :443.
            if url.host == base.host, (url.port ?? 443) == (base.port ?? 443) { return base }
            return url
        }
        guard let lan = address("lan_url"), let remote = address("remote_url"),
              lan == base || remote == base,
              lan.host != remote.host || (lan.port ?? 443) != (remote.port ?? 443) else { return nil }
        return GatewayRoutes(lan: lan.absoluteString, remote: remote.absoluteString, mode: .automatic)
    }

    fileprivate static func origin(_ raw: String) -> URL? {
        guard raw.utf8.count <= 512, raw.lowercased().hasPrefix("https://"),
              !raw.contains("%"), !raw.contains("\\"), !raw.contains(where: { $0.isWhitespace }),
              let url = URL(string: raw, encodingInvalidCharacters: false),
              url.path(percentEncoded: true).isEmpty || url.path(percentEncoded: true) == "/", !raw.hasSuffix(":"), !raw.hasSuffix(":/"),
              let checked = GatewayRoutes.explicitAddress(raw), checked.scheme == "https" else { return nil }
        return checked
    }
}

nonisolated struct GatewayLANPin: Codable, Hashable, Sendable {
    let origin: URL
    let digest: Data

    func routes(for base: URL) -> GatewayRoutes? {
        guard digest.count == 32, let host = origin.host, GatewayDiscovery.isPrivateIPv4(host),
              let port = origin.port, (1...65535).contains(port), origin.absoluteString == "https://\(host):\(port)",
              GatewayDiscovery.origin(base.absoluteString) == base, let remote = base.host,
              !GatewayAddress.cleartextAllowed(host: remote) else { return nil }
        return GatewayRoutes(lan: origin.absoluteString, remote: base.absoluteString, mode: .automatic)
    }
}

/// Saved alongside the account in Keychain only after a successful two-socket proof.
/// Never a replacement for a live session or the primary account origin.
nonisolated struct GatewayLANBinding: Codable, Hashable, Sendable {
    let accountKey: String
    let pin: GatewayLANPin
    let epoch: String
    let verifiedAt: Date
}