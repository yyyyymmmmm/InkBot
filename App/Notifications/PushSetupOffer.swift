import Foundation

/// Shared compatibility reads and restart timing used by the general plugin manager.
/// InkBot never requests installation of gateway companion plugins.
@MainActor enum PushSetupOffer {
    nonisolated static let oldPlugin = "dispatch-push"
    nonisolated static let browserPlugin = "hermes-hq-browser"
    nonisolated static let byHandWatch: TimeInterval = 24 * 60 * 60

    /// The restart, once only (the web server loads a plugin's routes when it starts).
    nonisolated static var restartStep: String {
        let app = AppIdentity.current.displayName
        return """
        Hermes loads a plugin's web routes only when its web server starts, and its fixes when a gateway starts, so the server \(app) connects to (hermes dashboard or hermes serve) needs one restart, and so does the messaging gateway (hermes gateway) if one runs as its own service. Find how each runs first (hermes dashboard --status, and whether a launchd, systemd or other service manages it), then restart each the same way, keeping its arguments and profile. The restart drops this chat for a moment, so tell me before you do it and start it in the background about 15 seconds after your reply (for example nohup sh -c 'sleep 15; <restart command>' >/dev/null 2>&1 &). Run it once only: not through launchctl submit, a LaunchAgent, cron or a timer, which would restart it again and again and keep Hermes down. Don't restart anything else.
        """
    }

    static func setupBot(_ bots: [Bot]) -> Bot? { bots.first { $0.id == "default" } }

    nonisolated static func neededVersion(main: Bool) -> String {
        guard main else { return PushPolicy.everyBotVersion }
        return PushPolicy.versionAtLeast(PushPolicy.wantedVersion, PushPolicy.everyBotVersion) ? PushPolicy.wantedVersion : PushPolicy.everyBotVersion
    }

    /// How many bots' lists are asked for at once ([load-cache]): serialized one at a time so slow backends cannot
    /// saturate the shared RPC pool that opening a chat needs too (PluginListCache).
    static let listReadWidth = 1

    struct BotsCheck: Equatable {
        var without: [Bot]
        /// False when the sweep was skipped (automatic checks off, timeout backoff) or failed to read every bot's list.
        var complete: Bool
    }

    /// The higher of `base` and an explicit newer `target` version (if valid).
    nonisolated static func effectiveMinimum(_ base: String, target: String?) -> String {
        guard let target, PushPolicy.versionAtLeast(target, base) else { return base }
        return target
    }

    /// True when no explicit target version is required, or the live running add-on version meets `minimum`.
    nonisolated static func pushVersionSatisfied(liveVersion: String?, minimum: String?) -> Bool {
        guard let minimum else { return true }
        guard let liveVersion else { return false }
        return PushPolicy.versionAtLeast(liveVersion, minimum)
    }

    /// Read-only list cache compatibility. No server-side changes are made.
    /// `fresh`: every list is asked for (Settings); otherwise a list kept by PluginListCache stands in for a bot known
    /// to have the add-on—and once the launch offer was already shown (`alreadyOffered`), for bots known to lack it too
    /// for `PluginListCache.keep` so cold launches don't re-query secondary bots on every open. Automatic checks opt-out
    /// skips the sweep, and a timeout stops it early so a slow backend's RPC pool isn't saturated.
    static func botsWithout(store: CapabilitiesStore?, bots: [Bot], fresh: Bool,
                            alreadyOffered: Bool = false, minimum: String = PushPolicy.everyBotVersion,
                            defaults: UserDefaults = .standard) async -> [Bot] {
        await botsWithoutCheck(store: store, bots: bots, fresh: fresh, alreadyOffered: alreadyOffered, minimum: minimum, defaults: defaults).without
    }

    static func botsWithoutCheck(store: CapabilitiesStore?, bots: [Bot], fresh: Bool,
                                 alreadyOffered: Bool = false, minimum: String = PushPolicy.everyBotVersion,
                                 defaults: UserDefaults = .standard) async -> BotsCheck {
        guard let store else { return BotsCheck(without: [], complete: false) }
        let account = store.client.account
        if !fresh, !PluginUpdateReminder.isAutomatic(account: account.id, defaults: defaults) {
            AppLog.trace("push", "setup: skipping launch add-on list read (automatic plugin checks off)")
            return BotsCheck(without: [], complete: false)
        }
        if !fresh, store.pluginListTimedOutRecently() {
            AppLog.note("push", "setup: skipping launch add-on list read after a recent timeout")
            return BotsCheck(without: [], complete: false)
        }
        let others = bots.filter { $0.id != "default" }
        var lacking = Set<String>()
        var complete = true
        let toRead = others.map(\.id).filter { id in
            guard !fresh, let entry = store.pluginLists.entry(account: account, profile: id) else { return true }
            if PushPolicy.botHasPlugin(entry, minimum: minimum) { return false }
            if alreadyOffered {
                lacking.insert(id)
                return false
            }
            return true
        }
        if !toRead.isEmpty {
            if fresh {
                AppLog.trace("push", "setup: reading \(toRead.count) of \(others.count) bots' add-on lists, \(PluginUpdateFlow.foregroundListReadWidth) at a time")
                let result = await PluginUpdateFlow.readListsWithErrors(store: store, profiles: toRead, width: PluginUpdateFlow.foregroundListReadWidth)
                for id in toRead {
                    if let list = result.lists[id] {
                        if !PushPolicy.botHasPlugin(list, minimum: minimum) { lacking.insert(id) }
                    } else {
                        complete = false
                    }
                }
            } else {
                AppLog.trace("push", "setup: reading \(toRead.count) of \(others.count) bots' add-on lists, one at a time")
                for id in toRead {
                    guard !Task.isCancelled else { complete = false; break }
                    if !PluginUpdateReminder.isAutomatic(account: account.id, defaults: defaults) {
                        complete = false
                        break
                    }
                    if let current = store.pluginLists.entry(account: account, profile: id),
                       PushPolicy.botHasPlugin(current, minimum: minimum) { continue }
                    do {
                        let list = try await store.plugins(id)
                        if !PushPolicy.botHasPlugin(list, minimum: minimum) { lacking.insert(id) }
                    } catch {
                        complete = false
                        if QueryRetry.timedOut(error) {
                            AppLog.note("push", "setup: stopping launch add-on list read after timeout")
                            break
                        }
                    }
                }
            }
        }
        if !lacking.isEmpty { AppLog.note("push", "setup: \(lacking.count) bot(s) without their own add-on") }
        return BotsCheck(without: others.filter { lacking.contains($0.id) }, complete: complete)
    }

    /// "Gym", "Gym and Ivy", "Gym, Ivy and 3 more".
    static func names(_ bots: [Bot]) -> String { AddOnReminder.names(bots.map(\.name)) }

    nonisolated static func watchTicks(since began: Date, now: Date = Date()) -> Int {
        let passed = now.timeIntervalSince(began)
        return passed < 4 * 60 ? 6 : passed < 15 * 60 ? 40 : 120
    }
}
