import Foundation

/// The phone requests an exact release. The host independently checks provenance,
/// active work and local modifications before it can change any installed file.
@MainActor struct InkBotSuiteManager {
    let client: any GatewayClient
    let profile: String
    var releaseFeed: @Sendable () async -> InkBotReleaseFeed.Snapshot? = { await InkBotReleaseFeed.current(force: true) }

    nonisolated struct Status: Equatable, Sendable {
        let available: Bool
        let busy: Bool
        let phase: String
        let version: String?
        let target: String?
        let message: String?
        fileprivate let commit: String?

        static let unsupported = Status(available: false, busy: false, phase: "idle", version: nil,
                                        target: nil, message: nil, commit: nil)

        static func decode(_ value: JSONValue) throws -> Status {
            guard value["supported"]?.bool == true, let state = value["state"]?.string else {
                throw Failure.unconfirmed
            }
            let phase: String
            let message: String?
            switch state {
            case "idle", "current":
                phase = state
                message = nil
            case "busy":
                phase = "busy"
                message = String(localized: "A task is running.")
            case "queued":
                phase = "queued"
                message = String(localized: "Update scheduled for when tasks finish.")
            case "checking", "applying", "installing":
                phase = "installing"
                message = String(localized: "Updating…")
            case "pendingRestart":
                phase = "restart"
                message = String(localized: "Installed. Waiting for activation.")
            case "failed", "blocked":
                phase = "failed"
                switch value["reason"]?.string {
                case "busy", "active_work": message = String(localized: "A task is running.")
                case "modified", "local_changes": message = String(localized: "Local changes were preserved.")
                case "rolled_back": message = String(localized: "Update failed. Previous version restored.")
                default: message = String(localized: "Update unavailable. Check again later.")
                }
            default: throw Failure.unconfirmed
            }
            return Status(available: true, busy: value["busy"]?.bool == true || state == "busy", phase: phase,
                          version: value["version"]?.nonEmptyString, target: value["target"]?.nonEmptyString,
                          message: message, commit: value["commit"]?.nonEmptyString)
        }
    }

    nonisolated enum Failure: LocalizedError {
        case unconfirmed, unavailable, busy, changed
        var errorDescription: String? {
            switch self {
            case .unconfirmed: String(localized: "Check update status before trying again.")
            case .unavailable: String(localized: "Update unavailable. Check again later.")
            case .busy: String(localized: "A task is running.")
            case .changed: String(localized: "Update changed. Check again.")
            }
        }
    }

    private func request(_ endpoint: String, body: JSONValue? = nil) async throws -> Status {
        guard profile == "default", !client.isShutDown else { throw Failure.unavailable }
        try Task.checkCancellation()
        let path = AppPagesPath.pluginEndpoint("inkbot-bridge", "suite/" + endpoint)
        do {
            let payload = try await PagesREST.json(client, body == nil ? "GET" : "POST", path,
                query: [URLQueryItem(name: "profile", value: profile)], json: body, timeout: body == nil ? 8 : 20)
            try Task.checkCancellation()
            if body == nil, payload["supported"]?.bool == false { return .unsupported }
            return try Status.decode(payload)
        } catch let http as HTTPError where body == nil && PagesREST.isUnknownRoute(http) {
            return .unsupported
        } catch is CancellationError { throw CancellationError() }
        catch { throw body == nil ? Failure.unavailable : Failure.unconfirmed }
    }

    func status() async throws -> Status {
        if profile != "default" { return .unsupported }
        return try await request("status")
    }

    func install(tag: String, whenIdle: Bool) async throws -> Status {
        guard let version = InkBotReleaseFeed.bundleVersion(tag), tag == "inkbot-plugins-v" + version else {
            throw Failure.changed
        }
        let before = try await status()
        guard before.available else { throw Failure.unavailable }
        guard !["queued", "installing", "restart"].contains(before.phase) else { return before }
        guard !before.busy || whenIdle else { throw Failure.busy }
        guard let release = await releaseFeed(), release.tag == tag, Self.validCommit(release.commit),
              InkBotPluginDeployment.ids.allSatisfy({ release.versions[$0] == version }) else { throw Failure.changed }
        let result = try await request("update", body: [
            "profile": .string(profile), "version": .string(version),
            "commit": .string(release.commit), "whenIdle": .bool(whenIdle)
        ])
        if let target = result.target, target != version { throw Failure.changed }
        if result.phase == "current", result.version != version { throw Failure.unconfirmed }
        return result
    }

    func cancel(_ status: Status) async throws -> Status {
        guard status.available, status.phase == "queued", let target = status.target,
              InkBotPluginDeployment.validVersion(target), let commit = status.commit,
              Self.validCommit(commit) else { throw Failure.changed }
        return try await request("cancel", body: [
            "profile": .string(profile), "version": .string(target), "commit": .string(commit)
        ])
    }

    private static func validCommit(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
