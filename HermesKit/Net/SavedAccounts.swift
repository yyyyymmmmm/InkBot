// What the Keychain item holds (spec 01 §2.1, §2.4, §2.4.1): every gateway account signed in on this phone, the
// current one, each with its own session (password: the gateway's cookies; Nous: the bearer pair). Never a password.
// Pure value types and list rules; the Keychain I/O is in Keychain.swift.

import Foundation

/// Safe `Double` -> `Int` conversions for remote/untrusted numbers (prevents Swift's fatal float-to-int traps on
/// NaN, infinity, or out-of-range finite magnitudes).
nonisolated enum SafeInt {
    // 2^62 is exact in IEEE 754 Double and strictly inside 64-bit Int (unlike Double(Int.max) which rounds to 2^63).
    static let maxBound: Int = 1 << 62
    static let minBound: Int = -(1 << 62)
    static let maxSafeDouble = Double(maxBound)
    static let minSafeDouble = Double(minBound)

    static func clamped(_ value: Double, min lower: Int = minBound, max upper: Int = maxBound, fallback: Int = 0) -> Int {
        guard value.isFinite else { return fallback }
        let safeLower = Swift.max(lower, minBound)
        let safeUpper = Swift.min(upper, maxBound)
        if value <= Double(safeLower) { return safeLower }
        if value >= Double(safeUpper) { return safeUpper }
        return Int(value)
    }

    static func exact(_ value: Double) -> Int? {
        guard value.isFinite, value >= minSafeDouble, value <= maxSafeDouble else { return nil }
        return Int(value)
    }
}

/// A gateway session cookie as saved (never leaves native code).
nonisolated struct SavedCookie: Codable, Sendable, Hashable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Double?
    var secure: Bool
    var httpOnly: Bool?
    var sameSite: String?

    init(name: String, value: String, domain: String, path: String = "/", expires: Double? = nil, secure: Bool = false,
         httpOnly: Bool? = true, sameSite: String? = nil) {
        self.name = name; self.value = value; self.domain = domain; self.path = path
        self.expires = expires; self.secure = secure; self.httpOnly = httpOnly; self.sameSite = sameSite
    }

    init(_ cookie: HTTPCookie) {
        name = cookie.name; value = cookie.value; domain = cookie.domain; path = cookie.path
        expires = cookie.expiresDate?.timeIntervalSince1970; secure = cookie.isSecure
        httpOnly = cookie.isHTTPOnly; sameSite = cookie.sameSitePolicy?.rawValue
    }

    var cookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
        if let expires { properties[.expires] = Date(timeIntervalSince1970: expires) }
        if secure { properties[.secure] = "TRUE" }
        if httpOnly == true { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { properties[.sameSitePolicy] = HTTPCookieStringPolicy(rawValue: sameSite) }
        return HTTPCookie(properties: properties)
    }

    /// The same session: the same cookies by name and value (the gateway renews by issuing new values).
    static func same(_ a: [SavedCookie], _ b: [SavedCookie]) -> Bool {
        Set(a.map { $0.name + "=" + $0.value }) == Set(b.map { $0.name + "=" + $0.value })
    }

    /// True when `newer` extends any matching cookie's expiry materially past `older` (sliding-window cookies whose
    /// value stays unchanged while `Expires` / `Max-Age` moves forward).
    static func extendsExpiry(_ newer: [SavedCookie], over older: [SavedCookie], threshold: Double = 60) -> Bool {
        var oldByKey: [String: Double] = [:]
        for cookie in older {
            guard let exp = cookie.expires, exp.isFinite else { continue }
            let key = cookie.name + "=" + cookie.value
            if let existing = oldByKey[key] { oldByKey[key] = max(existing, exp) } else { oldByKey[key] = exp }
        }
        for cookie in newer {
            guard let newExp = cookie.expires, newExp.isFinite else { continue }
            if let oldExp = oldByKey[cookie.name + "=" + cookie.value], newExp > oldExp + threshold { return true }
        }
        return false
    }
}

/// Sign in with Nous: Portal's short-lived bearer and its rotating refresh token (spec 01 §6, §7).
nonisolated struct NousTokens: Codable, Sendable, Hashable {
    var accessToken: String
    var refreshToken: String
    /// Seconds since 1970 (the access token's `exp`), 0 when the gateway sent none.
    var expiresAt: Double
    /// The Nous account's id (Portal `sub`): public; keeps two Nous accounts on one gateway apart.
    var userId: String
    /// Phone clock (s since 1970) when this pair arrived (D6). nil for a pair this app did not mint.
    var obtainedAt: Double?
    /// [own-login] The gateway's name for the login this pair came from when it isn't Nous (a self-hosted OIDC
    /// provider); nil for Nous. Renewals name it, and take only that provider's pair back.
    var provider: String? = nil

    static let renewBefore: Double = 60

    /// [own-login] False for a login that handed out no refresh token: nothing to renew with, so the session ends
    /// when its access token does (the gateway's 401), and the form asks to sign in again.
    var canRenew: Bool { !refreshToken.isEmpty }

    /// The provider name renewals send: "nous" unless the pair says otherwise.
    var providerName: String { provider ?? NousGatewayProtocol.nous }

    /// Seconds the access token lives, measured on this phone (nil without `obtainedAt` or with non-finite values).
    var lifetime: Double? {
        obtainedAt.flatMap {
            guard expiresAt.isFinite, $0.isFinite else { return nil }
            let diff = expiresAt - $0
            return diff.isFinite ? diff : nil
        }
    }

    /// D6 (spec 01 §7.1): renew once max(lifetime − 60 s, lifetime / 2) has passed since the pair arrived. No proactive
    /// renewal when `expires_at` is missing or the lifetime is not positive (the 401 → renew → retry path covers it).
    /// Without `obtainedAt`, the web rule: renew within 60 s of expiry (and, as above, never ahead of time without one).
    func needsRenewal(now: Double = Date().timeIntervalSince1970) -> Bool {
        guard canRenew, expiresAt.isFinite else { return false }
        guard let obtainedAt, obtainedAt.isFinite else { return expiresAt > 0 && expiresAt - now < Self.renewBefore }
        let lifetime = expiresAt - obtainedAt
        guard expiresAt > 0, lifetime.isFinite, lifetime > 0 else { return false }
        return now >= obtainedAt + max(lifetime - Self.renewBefore, lifetime / 2)
    }

    /// [renew-alongside] Half the lifetime has passed (spec 01 §7.1): renew, but alongside the request rather than
    /// before it, which still goes out with this token. Callers test `needsRenewal` first (that one blocks). False
    /// without a known issue time or a positive lifetime (then only `needsRenewal` and the 401 path renew).
    func renewsAlongside(now: Double = Date().timeIntervalSince1970) -> Bool {
        guard canRenew, let obtainedAt, obtainedAt.isFinite, expiresAt.isFinite, expiresAt > 0 else { return false }
        let lifetime = expiresAt - obtainedAt
        guard lifetime.isFinite, lifetime > 0 else { return false }
        return now >= obtainedAt + lifetime / 2
    }

    /// Whether this pair has sat long enough without a rotation to warrant a proactive keep-alive before Portal's
    /// 24 h rotating refresh token expires (e.g. a parked gateway with no cached chats, or a background refresh wake-up).
    func needsKeepAlive(after interval: TimeInterval = 4 * 3600, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard canRenew else { return false }
        if let obtainedAt, obtainedAt.isFinite { return now - obtainedAt >= interval }
        return expiresAt.isFinite && expiresAt > 0 && now >= expiresAt
    }

    /// The same pair (what compare-and-swap compares; `obtainedAt` is bookkeeping).
    func samePair(_ other: NousTokens) -> Bool {
        accessToken == other.accessToken && refreshToken == other.refreshToken && userId == other.userId
    }

    /// [n20 B1] How old this pair is and what it needs, for the log: "47 s old of 899 s, fresh", "2 h old of 899 s,
    /// expired". A launch that reads a pair already due right after the last run renewed has read a stale copy (two
    /// copies of the app sharing one Keychain item: the Mac sign-out after updating). Never a token.
    func ageNote(now: Double = Date().timeIntervalSince1970) -> String {
        guard let obtainedAt, obtainedAt.isFinite else {
            return expiresAt.isFinite && expiresAt > 0 ? (now >= expiresAt ? "no issue time, expired" : "no issue time") : "no expiry"
        }
        let state = expiresAt.isFinite && expiresAt > 0 && now >= expiresAt ? "expired" : needsRenewal(now: now) ? "renewal due"
            : renewsAlongside(now: now) ? "renews alongside" : "fresh"
        let life = lifetime.map { " of \(SafeInt.clamped($0.rounded())) s" } ?? ""
        return "\(Self.age(now - obtainedAt)) old\(life), \(state)"
    }

    /// "47 s", "12 min", "3 h", "2 d" (a clock that ran back reads as 0 s).
    static func age(_ seconds: Double) -> String {
        let s = SafeInt.clamped(seconds.rounded(), min: 0)
        if s < 120 { return "\(s) s" }
        if s < 7200 { return "\(s / 60) min" }
        if s < 172_800 { return "\(s / 3600) h" }
        return "\(s / 86_400) d"
    }
}

/// Independently authenticated HTTPS origin. No password or bearer is copied between origins.
nonisolated struct GatewayRouteSession: Codable, Hashable, Sendable {
    let endpoint: URL
    var cookies: [SavedCookie]

    // Hermes Webapp scopes cookies to a home, independently of scheme and process restarts.
    // Different scopes disqualify a pair. A match alone is never proof of identity.
    static func compatibleScopes(_ a: [SavedCookie], _ b: [SavedCookie]) -> Bool {
        func scopes(_ cookies: [SavedCookie]) -> Set<String> {
            Set(cookies.compactMap { cookie -> String? in
                for stem in ["hermes_session_at_", "hermes_session_rt_"] {
                    if let range = cookie.name.range(of: stem) {
                        let value = cookie.name[range.upperBound...]
                        if value.count == 16 && value.allSatisfy(\.isHexDigit) { return String(value) }
                    }
                }
                return nil
            })
        }
        let first = scopes(a), second = scopes(b)
        return first.isEmpty || second.isEmpty || first == second
    }
}

/// One saved account (the web app's `Credentials`, minus the password, which is never persisted).
nonisolated struct StoredAccount: Codable, Sendable, Hashable {
    var url: String
    var routes: GatewayRoutes? = nil
    var routeSession: GatewayRouteSession? = nil
    var verifiedLAN: GatewayLANBinding? = nil
    /// Password accounts: the typed username. Nous accounts: "nous:" + user id.
    var username: String
    var cookies: [SavedCookie]? = nil
    var provider: String? = nil
    var label: String? = nil
    var nous: NousTokens? = nil
    /// [cf-access] The gateway's Cloudflare Access service token, when it stands behind one (`CloudflareAccess`).
    var access: CloudflareAccess? = nil
    /// [ssh] The SSH tunnel this gateway is reached through (`SSHTunnel`); `url` is then the tunnel's local end.
    var ssh: SSHTunnel? = nil

    init(url: String, username: String, cookies: [SavedCookie]? = nil, provider: String? = nil, label: String? = nil,
         nous: NousTokens? = nil, access: CloudflareAccess? = nil, ssh: SSHTunnel? = nil) {
        self.url = url; self.username = username; self.cookies = cookies; self.provider = provider
        self.label = label; self.nous = nous; self.access = access; self.ssh = ssh
    }

    /// [cf-access] The headers every request to this gateway carries besides its session.
    var accessHeaders: [String: String] { access?.headers ?? [:] }

    var key: String { GatewayAddress.accountKey(url: url, username: username) }
    /// A browser sign-in (a bearer pair): Nous, or [own-login] the gateway's own login provider.
    var isNous: Bool { nous != nil || username.hasPrefix("nous:") }
    /// Holds a cookie session or bearer pair a launch can resume.
    var hasSession: Bool { !(cookies ?? []).isEmpty || nous != nil }

    /// The contract's account value. `id` is `<url>|<username>` (filesystem-safe after hashing; never a secret).
    var gatewayAccount: GatewayAccount? {
        guard let base = URL(string: url) else { return nil }
        // [ssh] The address is this device's loopback: the computer's own name says where the gateway is.
        let host = ssh?.host ?? base.host(percentEncoded: false) ?? url
        let name = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind: GatewayAccount.Kind = isNous ? .nous : .password
        return GatewayAccount(id: url + "|" + username, baseURL: base, kind: kind,
                              username: kind == .password ? username : nil,
                              label: name?.isEmpty == false ? name! : host,
                              provider: isNous ? (nous?.provider ?? provider) : nil)
    }

    /// What a refused session leaves behind: the prefilled sign-in form's address and username.
    var withoutSession: StoredAccount {
        var account = StoredAccount(url: url, username: username, provider: provider, label: label, access: access, ssh: ssh)   // [cf-access] [ssh] kept
        account.routes = routes
        return account
    }

    static func nousUsername(userId: String) -> String { "nous:" + userId }
}

/// The Keychain item's JSON: `{current, accounts}`, most recently used first (spec 01 §2.4).
nonisolated struct SavedAccounts: Codable, Sendable, Hashable {
    var current: String?
    var accounts: [StoredAccount]

    // Inert rows remain in the same protected item for rollback. They never reach the
    // account roster, SSH tunnels, route selection, credential rotation or share targets.
    private var retired: [JSONValue] = []
    private var retiredCurrent: Int?
    var isEmpty: Bool { accounts.isEmpty && retired.isEmpty }

    init(current: String? = nil, accounts: [StoredAccount] = []) { self.current = current; self.accounts = accounts }

    var active: StoredAccount? { accounts.first { $0.key == current } }
    func account(_ key: String) -> StoredAccount? { accounts.first { $0.key == key } }

    /// Saved (or updated) and made current, first in the list. A save that names no label keeps the old one.
    mutating func save(_ account: StoredAccount) {
        var account = account
        let key = account.key
        if account.label == nil { account.label = accounts.first { $0.key == key }?.label }
        if account.routes == nil, account.ssh == nil { account.routes = self.account(key)?.routes }
        accounts.removeAll { $0.key == key }
        accounts.insert(account, at: 0)
        current = key
        retiredCurrent = nil
    }

    /// Changed in place (order and `current` untouched); false when not saved.
    @discardableResult mutating func update(_ key: String, _ change: (inout StoredAccount) -> Void) -> Bool {
        guard let index = accounts.firstIndex(where: { $0.key == key }) else { return false }
        change(&accounts[index])
        return true
    }

    /// Made current (a switch); false for an account that isn't saved.
    mutating func select(_ key: String) -> Bool {
        guard let index = accounts.firstIndex(where: { $0.key == key }) else { return false }
        accounts.insert(accounts.remove(at: index), at: 0)
        current = key
        retiredCurrent = nil
        return true
    }

    /// Compare-and-swap (spec 01 §7.3 rule 4): the rotated pair replaces `sent` only in an account that still holds it.
    mutating func renewNous(_ key: String, sent: NousTokens, renewed: NousTokens) -> Bool {
        guard let index = accounts.firstIndex(where: { $0.key == key }), let held = accounts[index].nous,
              held.samePair(sent) else { return false }
        accounts[index].nous = renewed
        return true
    }

    /// Removed; removing the current account makes the most recently used other one current (none when it was last).
    @discardableResult mutating func remove(_ key: String) -> StoredAccount? {
        guard let index = accounts.firstIndex(where: { $0.key == key }) else { return nil }
        let removed = accounts.remove(at: index)
        if current == key { current = accounts.first?.key }
        return removed
    }

    /// A sign-out pending at upgrade targets the original row. Never transfer it to
    /// another saved gateway, even when the retired account was the only current one.
    mutating func clearCurrent() {
        if let current { remove(current) }
        else if let retiredCurrent { retired.remove(at: retiredCurrent) }
        retiredCurrent = nil
    }

    private enum CodingKeys: String, CodingKey { case current, accounts }

    init(from decoder: Decoder) throws {
        self.init()
        let list = try decoder.container(keyedBy: CodingKeys.self)
        if list.contains(.accounts) {
            let selected = try list.decodeIfPresent(String.self, forKey: .current)
            var rows = try list.nestedUnkeyedContainer(forKey: .accounts)
            while !rows.isAtEnd { try appendRecord(from: rows.superDecoder(), selected: selected) }
        } else {
            // The web app through build 89 stored a single account. Decoding it as
            // StoredAccount also drops its obsolete plaintext password field.
            try appendRecord(from: decoder, selected: nil, single: true)
        }
    }

    private mutating func appendRecord(from decoder: Decoder, selected: String?, single: Bool = false) throws {
        let fields = try decoder.container(keyedBy: GatewayRecordFormat.self)
        let username = try? fields.decode(String.self, forKey: .username)
        let engine = fields.contains(.engine) ? (try? fields.decode(String.self, forKey: .engine)) ?? "" : nil
        guard GatewayRecordFormat.supports(username: username, engine: engine, hasPayload: fields.contains(.retired)) else {
            var record = try [String: JSONValue](from: decoder)
            record.removeValue(forKey: "password")
            if single {
                retiredCurrent = retired.count
            } else if let username, let url = record["url"]?.string,
                      GatewayAddress.accountKey(url: url, username: username) == selected {
                retiredCurrent = retired.count
            }
            retired.append(.object(record))
            return
        }
        let account = try StoredAccount(from: decoder)
        accounts.append(account)
        if single || account.key == selected { current = account.key }
    }

    func encode(to encoder: Encoder) throws {
        var list = encoder.container(keyedBy: CodingKeys.self)
        try list.encodeIfPresent(current, forKey: .current)
        var rows = list.nestedUnkeyedContainer(forKey: .accounts)
        for account in accounts {
            // A real Hermes user can choose a name reserved by the retired format.
            let row = rows.superEncoder()
            try account.encode(to: row)
            if account.username == GatewayRecordFormat.retired.rawValue {
                var fields = row.container(keyedBy: GatewayRecordFormat.self)
                try fields.encode("hermes", forKey: .engine)
            }
        }
        for record in retired { try rows.encode(record) }
    }

    func encoded() throws -> Data { try JSONEncoder().encode(self) }
    static func decode(_ data: Data) -> SavedAccounts? {
        try? JSONDecoder().decode(SavedAccounts.self, from: data)
    }
}
