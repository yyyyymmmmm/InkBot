// [device-access] Advertised capabilities allow the gateway to ask, not to read or write.
// Only a matching account-scoped grant or a foreground decision authorizes a handler.

import Foundation
import Observation
import UIKit

@MainActor @Observable final class DeviceAccessCenter {
    static let shared = DeviceAccessCenter()

    private(set) var grants: [DeviceGrant] = []
    private(set) var requestsEnabled: Bool
    @ObservationIgnored var gatewayName = "Hermes"
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var coldLaunch = true
    @ObservationIgnored private var registration: Task<Int, Never>?
    // Handlers rechecking consent before a write see only this request's scopes.
    @ObservationIgnored private(set) var settings = DeviceAccess.Settings()
    /// Recent Requests, newest first (the last 50; kept on this phone only).
    private(set) var recent: [DeviceAccess.LogEntry] = []

    /// A handler's time for one request: a silent push's background time is about 30 seconds in all.
    static let answerSeconds: Double = 20
    /// Audit 09-8: every request a wake-up in the background answers fits in this much, all together (iOS gives about
    /// 30 seconds). What doesn't fit is left waiting: the add-on hands it out again on the next fetch.
    static let backgroundSeconds: Double = 26
    static let recentKey = "hq.deviceAccess.recent"
    private static let grantsKey = "hq.deviceAccess.grants."
    private static let pausedKey = "hq.deviceAccess.paused"

    /// A bot's name as the app shows it, from its profile (set by the signed-in app; else the profile made readable).
    @ObservationIgnored var botNames: ((String) -> String)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    /// When a wake-up's background time runs out (nil: the app is on screen, or no wake-up is being answered).
    @ObservationIgnored private var backgroundEnds: ContinuousClock.Instant?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if DEBUG
        // UI tests: `-InkBotDebugResetDeviceAccess YES` starts with nothing shared, no gateway told and no drafts waiting.
        if defaults.bool(forKey: "InkBotDebugResetDeviceAccess") {
            defaults.removeObject(forKey: DeviceAccess.Settings.key)
            defaults.removeObject(forKey: "hq.deviceAccess.holders")
            defaults.removeObject(forKey: Self.recentKey)
            defaults.removeObject(forKey: Self.pausedKey)
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.grantsKey) || key.hasPrefix(Self.recentKey + ".") {
                defaults.removeObject(forKey: key)
            }
            defaults.removeObject(forKey: DraftsStore.key)
        }
        #endif
        requestsEnabled = !defaults.bool(forKey: Self.pausedKey)
    }

    /// The accounts whose gateway holds this phone's sharing (a PUT went through), so turning everything off or
    /// leaving tells them; one that was never told isn't bothered.
    private var holders: Set<String> {
        get { Set(defaults.stringArray(forKey: "hq.deviceAccess.holders") ?? []) }
        set { defaults.set(Array(newValue), forKey: "hq.deviceAccess.holders") }
    }

    private var route: String { DeviceAccess.route(PushRegistrar.deviceID) }

    // MARK: Consent

    #if DEBUG
    // The legacy Health screenshot hook must never mint a grant.
    func set(_ kind: DeviceAccess.Kind, _ keys: Set<String>, on: Bool) {}
    #endif

    private func bind(_ account: String?) {
        owner = account
        grants = []
        recent = []
        guard let account else { return }
        if let data = defaults.data(forKey: Self.grantsKey + account),
           let saved = try? JSONDecoder().decode([DeviceGrant].self, from: data) {
            grants = saved.filter { $0.owner == account && $0.canRemember }
        }
        if let data = defaults.data(forKey: Self.recentKey + "." + account) {
            recent = (try? JSONDecoder().decode([DeviceAccess.LogEntry].self, from: data)) ?? []
        }
    }

    private func invalidate() {
        running?.cancel()
        running = nil
        backgroundEnds = nil
        settings = DeviceAccess.Settings()
    }

    private func saveGrants() {
        guard let owner else { return }
        defaults.set(try? JSONEncoder().encode(grants), forKey: Self.grantsKey + owner)
    }

    func revoke(_ grant: DeviceGrant) {
        guard grant.owner == owner, grants.contains(grant) else { return }
        invalidate()
        grants.removeAll { $0.id == grant.id }
        saveGrants()
    }

    func revokeAll() {
        invalidate()
        grants.removeAll()
        saveGrants()
    }

    func setRequestsEnabled(_ enabled: Bool) {
        guard enabled != requestsEnabled else { return }
        invalidate()
        requestsEnabled = enabled
        defaults.set(!enabled, forKey: Self.pausedKey)
        synchronize()
    }

    func clearRecent() {
        recent = []
        if let owner { defaults.removeObject(forKey: Self.recentKey + "." + owner) }
    }

    // MARK: Lifecycle

    func accountReady() {
        invalidate()
        coldLaunch = false
        bind(PushRegistrar.shared.owner)
        synchronize()
    }

    private func synchronize() {
        guard let owner else { return }
        Task { @MainActor in
            guard owner == self.owner else { return }
            await tellGateway()
            if owner == self.owner, requestsEnabled { await fetch() }
        }
    }

    func appActive() {
        guard requestsEnabled, PushRegistrar.shared.call != nil else { return }
        Task { @MainActor in await fetch() }
    }

    func forget(_ account: String) {
        if account == owner { revokeAll(); clearRecent() }
        defaults.removeObject(forKey: Self.grantsKey + account)
        defaults.removeObject(forKey: Self.recentKey + "." + account)
    }

    // Detach synchronously. A queued DELETE must never look up the next account's client.
    @discardableResult
    func leaving(call: PushRegistrar.Call? = nil) -> Task<Int, Never>? {
        invalidate()
        coldLaunch = false
        defer { bind(nil) }
        guard let owner, let call = call ?? PushRegistrar.shared.call else { return nil }
        return enqueue(owner: owner, call: call, enabled: false)
    }

    @discardableResult
    func tellGateway() async -> Int {
        guard let call = PushRegistrar.shared.call, let owner, owner == PushRegistrar.shared.owner else { return 0 }
        return await enqueue(owner: owner, call: call, enabled: requestsEnabled).value
    }

    // Order PUT and DELETE even across fast focus hops between users on one server.
    private func enqueue(owner: String, call: @escaping PushRegistrar.Call, enabled: Bool) -> Task<Int, Never> {
        let task = Task { @MainActor [registration] in
            _ = await registration?.value
            return await register(owner: owner, call: call, enabled: enabled)
        }
        registration = task
        return task
    }

    private func register(owner: String, call: PushRegistrar.Call, enabled: Bool) async -> Int {
        if enabled {
            guard requestsEnabled, owner == self.owner, owner == PushRegistrar.shared.owner else { return 0 }
            let body: [String: Any] = ["access": DeviceGrant.capabilities.wire, "account": owner, "name": DeviceWord.name,
                                       "platform": DeviceWord.isMac ? "mac" : "ios"]
            holders.insert(owner) // Even a lost PUT response may require a later DELETE.
            let result = await call(route, "PUT", body)
            AppLog.note("device", "shared (\(result.status))")
            return result.status
        }
        guard holders.contains(owner) else { return 0 }
        let result = await call(route, "DELETE", nil)
        if [200, 204, 404].contains(result.status) { holders.remove(owner) }
        AppLog.note("device", "stopped sharing (\(result.status))")
        return result.status
    }

    // MARK: Requests

    /// Whether a request finds the app open: on screen and active. [mac] Mac polish #26: on the Mac a window behind
    /// another app's is still open (its scene is in the foreground, inactive), so Location answers there without While
    /// Locked and a wake-up isn't timed as the background; only a minimized, hidden or closed window counts as away.
    /// A locked Mac, its screens asleep or another user's session counts as away too: the window is on screen for nobody.
    static var appOpen: Bool {
        #if targetEnvironment(macCatalyst)
        !MacTrail.nobodyAtIt && UIApplication.shared.connectedScenes.contains { onScreen($0.activationState) }
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    /// [mac] A Mac window in this state is on screen, frontmost or not.
    nonisolated static func onScreen(_ state: UIScene.ActivationState) -> Bool {
        state == .foregroundActive || state == .foregroundInactive
    }

    /// The add-on's silent push: answer what waits, within iOS's short background time. Before the app's sign-in is
    /// back (a launch in the background), the saved sign-in makes the calls.
    func woke() async {
        guard requestsEnabled else { return }
        AppLog.note("device", "woken")
        if !Self.appOpen, backgroundEnds == nil {
            backgroundEnds = .now + .seconds(Self.backgroundSeconds)
        }
        await fetch(fallback: true)
    }

    /// One pass at a time; a call while one runs makes it go round once more (a request may have come meanwhile).
    private var againFallback = false

    func fetch(fallback: Bool = false) async {
        guard requestsEnabled else { return }
        if let running {
            again = true
            if fallback { againFallback = true }
            await running.value
            return
        }
        let task = Task { @MainActor in
            var useFallback = fallback
            repeat {
                guard !Task.isCancelled else { return }
                again = false
                againFallback = false
                await pass(fallback: useFallback)
                useFallback = againFallback
            } while again && !Task.isCancelled
            if !Task.isCancelled {
                running = nil
                backgroundEnds = nil
            }
        }
        running = task
        await task.value
    }

    /// The time the next request may take: the handler's own, or less when a wake-up's background time is short;
    /// nil when it's too short to start another (back on screen, there's no limit but the handler's).
    private var nextRequestSeconds: Double? {
        guard let backgroundEnds, !Self.appOpen else { return Self.answerSeconds }
        return DeviceAccess.requestSeconds(left: (backgroundEnds - .now) / .seconds(1), each: Self.answerSeconds)
    }

    private func pass(fallback: Bool) async {
        guard let call = await resolvedCall(fallback: fallback) else {
            AppLog.note("device", "no sign-in to answer with")
            return
        }
        guard let owner, current(owner) else { return }
        let result = await call(route + "/pending", "POST", [:])
        guard current(owner) else { return }
        guard result.status == 200 else {
            AppLog.note("device", "pending (\(result.status))")
            return
        }
        let requests = DeviceAccess.requests(result.body)
        for request in requests {
            guard current(owner) else { return }
            guard let seconds = nextRequestSeconds else {
                AppLog.note("device", "background time short: \(requests.count) asked, the rest wait for the next fetch")
                break
            }
            guard var answer = await run(request, owner: owner, within: seconds) else { continue }
            guard current(owner) else { return }
            if answer.file != nil, !mayShare(request, owner: owner) {
                answer = .unavailable(DeviceAccess.unknownWords)
            }
            if let file = answer.file {
                // A photo goes up first; the add-on hands the bot its saved copy with the result.
                let body: [String: Any] = ["type": file.type, "name": file.name, "data": file.data.base64EncodedString()]
                let sent = await call(route + "/files/" + request.id, "POST", body)
                if sent.status != 200 { answer = .failed("The photo couldn’t be sent (\(sent.status)).") }
            }
            guard current(owner) else { return }
            if answer.status == .done, !mayShare(request, owner: owner) {
                answer = .unavailable(DeviceAccess.unknownWords)
            }
            let sent = await call(route + "/results/" + request.id, "POST", answer.body)
            guard current(owner) else { return }
            AppLog.note("device", "\(DeviceAccess.operations[request.op] == nil ? "unknown" : request.op) \(answer.status.rawValue) \(answer.count ?? 0) (\(sent.status))")
            // Audit 09-9: an answer the gateway never got isn't "Answered" in Recent Requests.
            note(request, answer, delivered: sent.status == 200)
        }
    }

    // Every consent withdrawal and account transition cancels the pass, including a switch
    // away and back to the same account. A one-time approval never escapes that pass.
    private func current(_ account: String) -> Bool {
        !Task.isCancelled && requestsEnabled && owner == account &&
            (coldLaunch ? PushRegistrar.shared.call == nil : PushRegistrar.shared.owner == account && PushRegistrar.shared.call != nil)
    }

    private var foreground: Bool {
        !coldLaunch && Self.appOpen && UIApplication.shared.applicationState == .active
    }

    // An approved one-shot result must not escape after the app leaves the foreground.
    // Re-evaluate remembered scopes too: a time-bounded request may no longer qualify.
    private func mayShare(_ request: DeviceAccess.Request, owner: String) -> Bool {
        guard current(owner), let grant = DeviceGrant.candidate(request, owner: owner) else { return false }
        return foreground || grants.contains { $0.matches(grant) }
    }

    // nil leaves the request pending on the bridge for appActive().
    private func run(_ request: DeviceAccess.Request, owner: String, within seconds: Double) async -> DeviceAccess.Answer? {
        guard let grant = DeviceGrant.candidate(request, owner: owner) else { return .unavailable(DeviceAccess.unknownWords) }
        let handler = DeviceAccessHandlers.handler(grant.kind)
        let remembered = grant.canRemember && grants.contains { $0.matches(grant) }
        let read = ["calendar.list", "reminders.list", "alarms.list", "photos.search"].contains(request.op)
        let needsPermission = grant.kind == .reminders || grant.kind == .alarms ||
            request.op == "calendar.list" || request.op == "photos.search"
        let interactive = !remembered || !read || (needsPermission && handler.permission == .notAsked)
        guard !interactive || foreground else { return nil }
        var remember = false
        if !remembered {
            let decision = await DeviceGrantPrompt.ask(grant, request: request, gateway: gatewayName)
            guard current(owner), foreground else { return nil }
            guard let decision else { return .unavailable(DeviceAccess.notAllowedWords(grant.kind)) }
            remember = decision && grant.canRemember
        }
        if needsPermission {
            guard let key = grant.scopes.first, await handler.requestPermission(turningOn: key) else {
                return .unavailable(DeviceAccess.notAllowedWords(grant.kind))
            }
            // Authorization callbacks can precede didBecomeActive. Leave the request pending
            // if the user actually switched apps during the system dialog.
            if interactive {
                for _ in 0..<20 where UIApplication.shared.applicationState == .inactive && current(owner) {
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        guard current(owner), !interactive || foreground else { return nil }
        if remember {
            grants.insert(grant, at: 0)
            saveGrants()
        }
        settings.set(grant.kind, grant.scopes, on: true)
        defer { if current(owner) { settings = DeviceAccess.Settings() } }
        // Never race a system picker, confirmation or write against a timeout. Only a
        // background read can be abandoned when the silent push budget runs out.
        if !interactive && !Self.appOpen {
            return await Self.within(seconds, late: DeviceAccess.tooLongWords(request.op)) {
                guard self.current(owner), self.grants.contains(where: { $0.matches(grant) }) else { return .failed("Cancelled.") }
                return await handler.answer(request, scopes: grant.scopes)
            }
        }
        return await handler.answer(request, scopes: grant.scopes)
    }

    /// The work's answer, or `late` once `seconds` pass (the work is cancelled and its late answer dropped).
    private static func within(_ seconds: Double, late: String,
                               _ work: @escaping @MainActor () async -> DeviceAccess.Answer) async -> DeviceAccess.Answer {
        final class Once {
            private var continuation: CheckedContinuation<DeviceAccess.Answer, Never>?
            nonisolated init(_ continuation: CheckedContinuation<DeviceAccess.Answer, Never>) { self.continuation = continuation }
            var done: Bool { continuation == nil }
            func finish(_ answer: DeviceAccess.Answer) {
                continuation?.resume(returning: answer)
                continuation = nil
            }
        }
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            let worker = Task { @MainActor in once.finish(await work()) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                guard !once.done else { return }
                worker.cancel()
                once.finish(.failed(late))
            }
        }
    }

    /// "" for no bot.
    func botName(_ profile: String) -> String {
        profile.isEmpty ? "" : botNames?(profile) ?? SessionsViewController.readableProfileName(profile)
    }

    private func note(_ request: DeviceAccess.Request, _ answer: DeviceAccess.Answer, delivered: Bool) {
        guard let owner else { return }
        let entry = DeviceAccess.LogEntry(id: request.id, date: .now, op: request.op, bot: botName(request.bot),
                                          summary: DeviceAccess.describe(request),
                                          status: delivered ? answer.status.rawValue : DeviceAccess.LogEntry.undelivered, count: answer.count)
        recent.removeAll { $0.id == entry.id }
        recent.insert(entry, at: 0)
        if recent.count > 50 { recent.removeLast(recent.count - 50) }
        defaults.set(try? JSONEncoder().encode(recent), forKey: Self.recentKey + "." + owner)
    }

    /// The live sign-in's call; on a wake-up before it exists, one made from the saved sign-in.
    private func resolvedCall(fallback: Bool) async -> PushRegistrar.Call? {
        if !coldLaunch { return PushRegistrar.shared.call }
        guard fallback, PushRegistrar.shared.call == nil else { return nil }
        let store = AccountStore()
        guard (try? await store.reloadOffMain()) != nil, let stored = store.storedCurrent,
              coldLaunch, !Task.isCancelled, stored.hasSession, PushRegistrar.shared.call == nil else { return nil }
        bind(PushPolicy.owner(url: stored.url, username: stored.username))
        return { path, method, body in
            let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            let answer = await AccountREST.call(stored, method: method, path: path, body: data)
            return (answer.status, answer.data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] })
        }
    }
}
