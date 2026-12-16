// Push rules for the inkbot-bridge plugin (0.1.0 line). Pure Foundation; PushRegistrar applies them.

import CryptoKit
import Foundation
import Security

nonisolated enum PushPolicy {
    /// The signed-in account, as a hash of the normalized gateway address and the username (never a secret), so
    /// UserDefaults can say which account a registration or a tapped answer belongs to. Same hash as the web app's.
    static func owner(url: String, username: String) -> String {
        var parts = URLComponents(string: url)
        let scheme = parts?.scheme?.lowercased(), host = parts?.host?.lowercased()
        parts?.scheme = scheme; parts?.host = host
        parts?.user = nil; parts?.password = nil; parts?.fragment = nil; parts?.query = nil
        while parts?.path.hasSuffix("/") == true { parts?.path.removeLast() }
        let identity = [parts?.string ?? url, username]
        let data = (try? JSONEncoder().encode(identity)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The owner of a saved account (the web app's username for a Nous account is `nous:<id>` too).
    static func owner(_ account: GatewayAccount, storedUsername: String?) -> String {
        owner(url: account.baseURL.absoluteString, username: storedUsername ?? account.username ?? "")
    }

    /// What the plugin's status says it delivers; one that doesn't say delivers both. `delivery: null` delivers nothing.
    static func kinds(_ body: [String: Any]?) -> Set<String> {
        if body?["delivery"] is NSNull { return [] }
        // [prompt-alerts] "input": inkbot-bridge 0.1.0+ alerts a bot waiting for a password, login, code or answer.
        return Set(body?["kinds"] as? [String] ?? ["turnDone", "approval"]).intersection(["turnDone", "approval", "input"])
    }
    static func enabledKinds(_ body: [String: Any]?, preferences: [String: Bool]) -> Set<String> {
        kinds(body).filter { preferences[$0] != false }
    }
    static func delivers(_ kind: String, kinds: Set<String>) -> Bool {
        kinds.contains(kind == "message.complete" ? "turnDone" : kind == "approval.request" ? "approval" : kind)
    }
    /// The plugin seals alerts for a device that gives it a key.
    static func seals(_ body: [String: Any]?) -> Bool { (body?["seal"] as? NSNumber)?.boolValue == true }
    /// A plugin this build can rely on: inkbot-bridge 0.1.0, which seals alerts, watches every bot's replies
    /// (`replies: "watcher"`) and reports every capability flag checked below in its `/status`. Capability flags
    /// are the gate; the version thresholds further down are all the 0.1.0 floor of the new product line.
    static func current(_ body: [String: Any]?) -> Bool {
        seals(body) && body?["replies"] as? String == "watcher" && ownChats(body) && quietStandIns(body) && desktopOpens(body)
            && askCards(body) && pagePreviews(body) && warmup(body) && desktopForward(body) && gatewayLogins(body)
            && namedSites(body) && deviceAccess(body) && deviceAccessKinds(body) && liveSteps(body) && liveEnds(body)
            && liveQuick(body) && terminalKnown(body) && tasks(body) && cronMedia(body) && namedTabs(body)
            && ideasRun(body) && draftCardsKnown(body) && pluginUpdatesKnown(body) && taskFields(body)
            && helperAlerts(body) && jobReportAsks(body) && updatesCheckedKnown(body) && goals(body)
            && vaultSessionFix(body) && privateLoginsMove(body)
    }
    /// [vault-session-fix] Forwards Hermes's pinned `session_id` in `gateway_logins.install_frames` so
    /// `browser_vault` autofill doesn't crash, and alerts when a bot calls `browser_ask_user`. No flag of its
    /// own: the 0.1.0 floor says it.
    static func vaultSessionFix(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, vaultSessionFixVersion) } ?? false
    }
    static let vaultSessionFixVersion = "0.1.0"
    /// [onepassword-main-vault] Context before clarify cards, reply pushes for local Bot Chats, ticking user
    /// task steps from chat, real-photo verification on product and hotel cards, and moving 1Password Private
    /// logins to Main on a tick. No flag of its own: the 0.1.0 floor says it.
    static func privateLoginsMove(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, privateLoginsMoveVersion) } ?? false
    }
    static let privateLoginsMoveVersion = "0.1.0"
    /// [goals-addon] The add-on keeps Goals: `goal_pages` in `/status`. The main bot's copy serves the list;
    /// no bot needs its own.
    static func goals(_ body: [String: Any]?) -> Bool { body?["goal_pages"] is NSNumber }
    /// [job-report-asks] Shows the approval or question of a bot handling a job's report in its Bot Chat and
    /// alerts the phone. No flag of its own: the 0.1.0 floor says it.
    static func jobReportAsks(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, jobReportAsksVersion) } ?? false
    }
    static let jobReportAsksVersion = "0.1.0"
    /// [update-consent] Applies a plugin's update only as the owner saw it (`pluginUpdatesChecked`). Only that
    /// the add-on says so: Hermes on Windows says false and must not be offered the update forever.
    static func updatesCheckedKnown(_ body: [String: Any]?) -> Bool { body?["pluginUpdatesChecked"] is NSNumber }
    /// [helper-alerts] Sends a helper's approval or question alert for the chat that started the helper.
    /// No flag of its own: the 0.1.0 floor says it.
    static func helperAlerts(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, helperAlertsVersion) } ?? false
    }
    static let helperAlertsVersion = "0.1.0"
    /// [tasks-first] Keeps what a task manager's task has: priority, tags, an alert, a start day, repeat on a
    /// shared task, and your own files and links (`task_fields`, `task_files`).
    static func taskFields(_ body: [String: Any]?) -> Bool { (body?["task_fields"] as? NSNumber)?.boolValue == true }
    /// [plugin-consent] Applies a plugin update the owner approved in the app when Hermes only takes it from a
    /// terminal. Only that the add-on says so: Hermes on Windows says false.
    static func pluginUpdatesKnown(_ body: [String: Any]?) -> Bool { body?["pluginUpdates"] is NSNumber }
    /// [drafts] Has `draft_message`: a bot shows a message it wrote for someone else as a draft card with Send,
    /// Edit and Don't Send. Only that the add-on says so.
    static func draftCardsKnown(_ body: [String: Any]?) -> Bool { body?["draftCards"] is NSNumber }
    /// [shopping] The add-on has `show_products` and `order_card` (docs/spec/3x-shopping.md): a bot shows products
    /// and an order as cards. Only that the add-on says so. Not part of `current` yet: no update prompt until that
    /// add-on is published.
    static func shoppingCardsKnown(_ body: [String: Any]?) -> Bool { body?["shoppingCards"] is NSNumber }
    /// [asks] The add-on has `ask_to_act` (HermesKit/Asks/AskCards.swift): a bot asks before it acts for you, as a card.
    /// Only that the add-on says so. Not part of `current` yet: no update prompt until that add-on is published.
    static func actCardsKnown(_ body: [String: Any]?) -> Bool { body?["actCards"] is NSNumber }
    /// [alerts] The add-on has `notify_message` (HermesKit/Alerts/MessageAlertCards.swift): a bot shows incoming Slack
    /// and external channel notifications as rich cards. Only that the add-on says so.
    static func alertCardsKnown(_ body: [String: Any]?) -> Bool { body?["alertCards"] is NSNumber }
    /// [cron-media] Keeps a scheduled job's pictures when the bot it reports to sums it up in a Bot Chat.
    /// No flag of its own: the 0.1.0 floor says it.
    static func cronMedia(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, cronMediaVersion) } ?? false
    }
    static let cronMediaVersion = "0.1.0"
    /// [named-tabs] Asks for a bot's login or one-time code on the site the bot named, never on another site's
    /// tab left open. No flag of its own: the 0.1.0 floor says it.
    static func namedTabs(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, namedTabsVersion) } ?? false
    }
    static let namedTabsVersion = "0.1.0"
    /// [task-ideas] Lets the daily Task ideas run save its ideas on a Hermes whose scheduler runs a job in an
    /// opaque session. No flag of its own: the 0.1.0 floor says it.
    static func ideasRun(_ body: [String: Any]?) -> Bool {
        (body?["pluginVersion"] as? String).map { versionAtLeast($0, ideasRunVersion) } ?? false
    }
    static let ideasRunVersion = "0.1.0"
    /// [tasks] Keeps the shared task list and serves `/tasks` (docs/tasks.md).
    static func tasks(_ body: [String: Any]?) -> Bool { (body?["tasks"] as? NSNumber)?.boolValue == true }
    /// [tool-levels] Enforces a connector tool's level (`tools.permissions`): it puts Hermes's approval in
    /// front of a tool set to ask.
    static func toolPermissions(_ body: [String: Any]?) -> Bool { (body?["toolPermissions"] as? NSNumber)?.boolValue == true }
    /// `toolPermissionsAsk`: false when that computer's Hermes is too old to ask (before v0.21.6). The add-on then
    /// refuses a tool set to ask instead of running it unasked, and the page says so.
    static func toolPermissionsAsk(_ body: [String: Any]?) -> Bool { (body?["toolPermissionsAsk"] as? NSNumber)?.boolValue != false }
    /// [terminal] Has the Terminal socket: `terminal` says whether this computer can open a shell
    /// (false on Windows), `terminalOff` whether its plugin-data terminal.off turned it off.
    static func terminalKnown(_ body: [String: Any]?) -> Bool { body?["terminal"] is NSNumber }
    static func terminal(_ body: [String: Any]?) -> Bool { (body?["terminal"] as? NSNumber)?.boolValue == true }
    static func terminalOff(_ body: [String: Any]?) -> Bool { (body?["terminalOff"] as? NSNumber)?.boolValue == true }
    static func deviceAccessKinds(_ body: [String: Any]?) -> Bool { (body?["deviceAccessKinds"] as? NSNumber)?.boolValue == true }
    static func deviceAccess(_ body: [String: Any]?) -> Bool { (body?["deviceAccess"] as? NSNumber)?.boolValue == true }
    static func namedSites(_ body: [String: Any]?) -> Bool { (body?["namedSites"] as? NSNumber)?.boolValue == true }
    static func gatewayLogins(_ body: [String: Any]?) -> Bool { (body?["gatewayLogins"] as? NSNumber)?.boolValue == true }
    static func desktopForward(_ body: [String: Any]?) -> Bool { (body?["desktopForward"] as? NSNumber)?.boolValue == true }
    static func warmup(_ body: [String: Any]?) -> Bool { (body?["warmup"] as? NSNumber)?.boolValue == true }
    static func pagePreviews(_ body: [String: Any]?) -> Bool { (body?["pagePreviews"] as? NSNumber)?.boolValue == true }
    static func askCards(_ body: [String: Any]?) -> Bool { (body?["askCards"] as? NSNumber)?.boolValue == true }
    static func desktopOpens(_ body: [String: Any]?) -> Bool { (body?["desktopOpens"] as? NSNumber)?.boolValue == true }
    static func quietStandIns(_ body: [String: Any]?) -> Bool { (body?["quietStandIns"] as? NSNumber)?.boolValue == true }
    static func ownChats(_ body: [String: Any]?) -> Bool { (body?["ownChats"] as? NSNumber)?.boolValue == true }
    static func desktopThemes(_ body: [String: Any]?) -> Bool { (body?["desktopThemes"] as? NSNumber)?.boolValue == true }
    static func restartGuard(_ body: [String: Any]?) -> Bool { (body?["restartGuard"] as? NSNumber)?.boolValue == true }
    /// [live-steps] Takes a reply's Live Activity push token and pushes the bot's steps to its card.
    static func liveSteps(_ body: [String: Any]?) -> Bool { (body?["liveSteps"] as? NSNumber)?.boolValue == true }
    /// [task-ideas] Serves the Tasks page's Ideas (`task_ideas`). Not in `current`: only the
    /// Ideas page asks for it (PushSetupOffer.check's `needsIdeas`), so nobody else is offered an update for it.
    static func taskIdeas(_ body: [String: Any]?) -> Bool { (body?["task_ideas"] as? NSNumber)?.boolValue == true }
    /// [task-ideas] What the Ideas page's update asks of the main copy and every bot's
    /// (the daily look runs in the chosen bot's own copy, with its tool and guard).
    static let ideasVersion = "0.1.0"
    /// [live] Pushes those steps at priority 5 and only the turn's end at 10 (and again at 5).
    static func liveEnds(_ body: [String: Any]?) -> Bool { (body?["liveEnds"] as? NSNumber)?.boolValue == true }
    /// [live] Dismisses a Done card a minute after a reply that ran under a minute.
    static func liveQuick(_ body: [String: Any]?) -> Bool { (body?["liveQuick"] as? NSNumber)?.boolValue == true }

    /// Every bot needs its own copy at the 0.1.0 floor: Hermes loads a bot's add-ons from that bot's folder
    /// only, so the main bot's copy sends reply alerts for all of them (one watcher per computer) but a bot
    /// without its own sends no approval or question alerts, doesn't ask on a question card, and lacks the
    /// per-bot hooks (gateway logins, named sites, Device Access, live steps, tasks, helper and job-report
    /// alerts, the vault frame wrapper, clarify context and card photo verification).
    static let everyBotVersion = "0.1.0"

    /// [addon-reminder] The add-on version whose flags `current` checks: the 0.1.0 floor of the new product
    /// line. Raise it with every flag added there; the launch alert offers an update once per `offerLevel`,
    /// after Not Now the app only reminds quietly (AddOnReminder) until a build asks for a newer level.
    static let wantedVersion = "0.1.0"
    static let offerLevel = "\(wantedVersion)/\(everyBotVersion)"
    static let pluginName = "inkbot-bridge"

    /// A bot's own add-ons (plugins.manage list for its profile) hold inkbot-bridge, turned on, at least `minimum`.
    static func botHasPlugin(_ plugins: [PluginInfo], minimum: String = everyBotVersion) -> Bool {
        plugins.contains { $0.name == pluginName && $0.enabled && versionAtLeast($0.version, minimum) }
    }

    /// [load-cache] The same rule over a list kept by PluginListCache.
    static func botHasPlugin(_ kept: PluginListCache.Entry, minimum: String = everyBotVersion) -> Bool {
        kept.plugins.contains { $0.name == pluginName && $0.enabled && versionAtLeast($0.version, minimum) }
    }

    /// Whether an InkBot plugin `version` meets the `minimum` floor (numbers, not text; a missing part counts
    /// as 0 and an unreadable version as too old). The 0.1.0 reset: while the floor is a 0.x line, only that
    /// line counts — a higher version from a retired line (0.9.x, 3.x, a beta) is not newer, it must be
    /// redeployed. Once the floor reaches 1.0 this is a plain comparison again.
    static func versionAtLeast(_ version: String, _ minimum: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let core = text.trimmingCharacters(in: .whitespaces).split(separator: "-").first.map(String.init) ?? ""
            let pieces = core.split(separator: ".").map { Int($0) }
            return pieces.isEmpty || pieces.contains(nil) ? nil : pieces.compactMap { $0 }
        }
        guard let have = parts(version), let need = parts(minimum) else { return false }
        if (need.first ?? 0) == 0 {
            guard have.count >= 2, need.count >= 2, have[0] == 0, have[1] == need[1] else { return false }
        }
        for index in 0..<max(have.count, need.count) {
            let a = index < have.count ? have[index] : 0, b = index < need.count ? need[index] : 0
            if a != b { return a > b }
        }
        return true
    }

    static let route = "/api/plugins/inkbot-bridge"

    enum PluginState: String, Sendable { case ready, outdated, missing, unknown }
    /// "missing" (404), "outdated" (too old to seal, watch every bot or own chats), "ready", or "unknown" (no answer).
    static func pluginState(status: Int, body: [String: Any]?) -> PluginState {
        status == 404 ? .missing : status != 200 ? .unknown : !current(body) ? .outdated : .ready
    }

    /// An alert iOS showed still sealed read only "New notification": Approve there would run a command nobody saw.
    /// When seal keys exist on this device (or Keychain is still locked before first unlock so key presence cannot be
    /// verified), also refuse Approve on any unsealed push lacking a valid `PushSeal` opened-proof MAC.
    static func mayAnswer(_ action: String, delivered: [AnyHashable: Any],
                          sealKeys: [Data] = PushSealKeys.all(),
                          keysLocked: Bool = PushSealKeys.locked()) -> Bool {
        guard action == "approve" else { return true }
        guard delivered["seal"] == nil else { return false }
        guard !keysLocked else { return false }
        guard !sealKeys.isEmpty else { return true }
        return PushSeal.verifyProof(in: delivered, keys: sealKeys)
    }

    /// A request id the approval route takes.
    static func validRequest(_ id: String) -> Bool { id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil }
}

/// Approve/Deny taps from pushed alerts, kept until their account is signed in, sent once, given up after ten minutes.
/// First tap wins; the last 64 settled ids stay. Persisted in Keychain (`PushAnswersVault`), never UserDefaults.
nonisolated struct PushAnswers: Codable, Equatable, Sendable {
    static let legacyDefaultsKey = "hermes.push.answers"

    struct Answer: Codable, Equatable, Sendable {
        let request: String, sessionKey: String, token: String, session: String, choice: String, owner: String
        let tappedAt: Date
        /// What a failure alert about it names (UX study #260): the bot, the command its alert showed, the bot's
        /// profile. Absent in answers saved by an older build.
        var who: String? = nil, command: String? = nil, profile: String? = nil
    }
    enum Outcome: String, Sendable { case queued, answered, failed, expired, stale, waiting, send, duplicate }
    private(set) var pending: [Answer] = []
    private(set) var answered: [String] = []

    var isEmpty: Bool { pending.isEmpty && answered.isEmpty }

    static func decode(_ data: Data?) -> Self { data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self() }

    mutating func enqueue(_ answer: Answer) -> Outcome {
        guard !answered.contains(answer.request), !pending.contains(where: { $0.request == answer.request }) else { return .duplicate }
        var sanitized = answer
        sanitized.command = answer.command.map(NotificationText.redact)
        pending.append(sanitized); return .queued
    }

    mutating func redactCommands() {
        for index in pending.indices {
            pending[index].command = pending[index].command.map(NotificationText.redact)
        }
    }

    func redacted() -> Self {
        var copy = self
        copy.redactCommands()
        return copy
    }
    mutating func decision(_ answer: Answer, owner: String?, ready: Bool, now: Date) -> Outcome {
        if now.timeIntervalSince(answer.tappedAt) >= 600 { settle(answer.request); return .expired }
        if let owner, owner != answer.owner { settle(answer.request); return .stale }
        return ready && owner == answer.owner ? .send : .waiting
    }
    mutating func drop(owner: String) {
        for answer in pending where answer.owner == owner { settle(answer.request) }
    }
    mutating func settle(_ request: String) {
        pending.removeAll { $0.request == request }
        if !answered.contains(request) { answered.append(request) }
        answered = Array(answered.suffix(64))
    }
    mutating func result(_ answer: Answer, status: Int, resolved: Int?) -> Outcome {
        guard status != 0 else { return .waiting }
        settle(answer.request)
        return status == 200 && (resolved ?? 0) >= 1 ? .answered : .failed
    }
}

/// Keychain persistence for pending push approval answers (`AfterFirstUnlockThisDeviceOnly`, non-synchronizable,
/// main-app `.app` group) with an in-memory fallback when Keychain entitlements are unavailable in unsigned test hosts.
nonisolated struct PushAnswersVault: Sendable {
    let service: String
    let account: String

    static let app = PushAnswersVault(service: "\(AppIdentity.current.bundleId).push.answers", account: "pending")

    private static let lock = NSLock()
    nonisolated(unsafe) private static var fallbackStore: [String: Data] = [:]

    private var fallbackKey: String { "\(service)\0\(account)" }

    private var query: [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        KeychainGroups.apply(.app, to: &q)
        return q
    }

    func load() -> PushAnswers? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var find = query
        find[kSecReturnData as String] = true
        find[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(find as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data {
            return try? JSONDecoder().decode(PushAnswers.self, from: data)
        }
        if status == errSecMissingEntitlement || status == errSecNotAvailable {
            guard let data = Self.fallbackStore[fallbackKey] else { return nil }
            return try? JSONDecoder().decode(PushAnswers.self, from: data)
        }
        return nil
    }

    @discardableResult
    func save(_ answers: PushAnswers) -> Bool {
        let sanitized = answers.redacted()
        if sanitized.isEmpty {
            remove()
            return true
        }
        guard let data = try? JSONEncoder().encode(sanitized) else { return false }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let changes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil)
        }
        if status == errSecSuccess {
            Self.fallbackStore.removeValue(forKey: fallbackKey)
            return true
        }
        if status == errSecMissingEntitlement || status == errSecNotAvailable {
            Self.fallbackStore[fallbackKey] = data
            return true
        }
        return false
    }

    func remove() {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        _ = SecItemDelete(query as CFDictionary)
        Self.fallbackStore.removeValue(forKey: fallbackKey)
    }
}

/// Which account's gateway holds this device's registration, and which accounts still owe a removal. It outlives
/// sign-out so a removal is retried when that account is back. (UserDefaults `hermes.push.ledger`.)
nonisolated struct PushLedger: Codable, Equatable, Sendable {
    private(set) var owner: String?
    /// The account whose registration PUT went out unconfirmed (no answer).
    private(set) var candidate: String?
    private(set) var unknown = false
    private(set) var owed: [String] = []
    private(set) var kinds: Set<String> = []

    static func decode(_ data: Data?, legacy: Bool = false) -> Self {
        if let data, let value = try? JSONDecoder().decode(Self.self, from: data) { return value }
        var value = Self(); value.unknown = legacy; return value
    }
    mutating func owe(_ owner: String) {
        if !owed.contains(owner) { owed.append(owner) }
        owed = Array(owed.suffix(4))
    }
    mutating func switchTo(_ next: String) {
        if let owner, owner != next { owe(owner); self.owner = nil; kinds = [] }
        if candidate != next { candidate = nil }
    }
    mutating func adopt(_ account: String) {
        if unknown { owe(account); unknown = false }
    }
    func needsRemoval(_ account: String) -> Bool { unknown || owner == account || owed.contains(account) }
    mutating func attempt(_ account: String) {
        switchTo(account); owe(account); candidate = account
    }
    mutating func registered(_ account: String, kinds: Set<String>) {
        switchTo(account); owner = account; candidate = nil; unknown = false; self.kinds = kinds; owed.removeAll { $0 == account }
    }
    mutating func advertised(_ kinds: Set<String>) { self.kinds.formIntersection(kinds) }
    mutating func removal(_ account: String, status: Int) {
        if [200, 204, 404].contains(status) {
            owed.removeAll { $0 == account }; unknown = false
            if owner == account { owner = nil }
            if candidate == account { candidate = nil }
        } else { owe(account) }
        if owner == nil || owner == account { kinds = [] }
    }
    mutating func unavailable() { kinds = [] }
    mutating func clear() {
        if let owner { owe(owner) }
        if let candidate { owe(candidate) }
        owner = nil; candidate = nil; kinds = []
    }
    /// The account a pushed alert came from, which its answer may go to (nil: none here may answer it).
    func sender(_ tag: String?) -> String? {
        guard let holder = owner ?? candidate else { return nil }
        if let tag { return tag == holder ? holder : nil }
        return unknown || owed.contains(where: { $0 != holder }) ? nil : holder
    }
}
