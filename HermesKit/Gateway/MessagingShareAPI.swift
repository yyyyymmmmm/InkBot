// [gateway-api] Messaging, webhooks, command-center and share domains: the wire names, REST paths and typed
// `GatewayClient` calls the More pages and the Share extension speak. Feature code calls these helpers; the raw
// method names and paths stay in `MessagingShareMethod` / `MessagingSharePath` in this file.
//
// Note: `ShareKit/ShareSender.swift` is compiled into `InkBotShare` without HermesKit, so it mirrors the share wire
// names locally (`ShareSenderWire`) instead of importing these types.

import Foundation

/// RPC names owned by the messaging/share domains.
nonisolated enum MessagingShareMethod {
    // Share extension socket
    static let clientCapabilities = "client.capabilities"
    static let promptSubmit = "prompt.submit"
    static let sessionResume = "session.resume"
    static let imageAttachBytes = "image.attach_bytes"
    static let imageAttach = "image.attach"
    static let fileAttach = "file.attach"
}

/// REST paths owned by messaging, pairing, webhooks, command center, maintenance and the share extension.
nonisolated enum MessagingSharePath {
    // Messaging
    static let messagingPlatforms = "/api/messaging/platforms"
    static let messagingPlatformsSignature = "/api/messaging/platforms/signature"
    static func messagingCatalogInstall(_ name: String) -> String {
        "/api/messaging/catalog/" + PagesREST.segment(name) + "/install"
    }
    static func messagingPlatform(_ platform: String) -> String {
        "/api/messaging/platforms/" + PagesREST.segment(platform)
    }
    static func messagingPlatformTest(_ platform: String) -> String {
        messagingPlatform(platform) + "/test"
    }
    static let pairing = "/api/pairing"
    static let pairingApprove = "/api/pairing/approve"
    static let pairingRevoke = "/api/pairing/revoke"
    static let whatsAppOnboardingStart = "/api/messaging/whatsapp/onboarding/start"
    static let telegramOnboardingStart = "/api/messaging/telegram/onboarding/start"
    static func telegramOnboarding(_ pairingId: String) -> String {
        "/api/messaging/telegram/onboarding/" + PagesREST.segment(pairingId)
    }
    static func telegramOnboardingApply(_ pairingId: String) -> String {
        telegramOnboarding(pairingId) + "/apply"
    }

    // Webhooks
    static let webhooks = "/api/webhooks"
    static let webhooksEnable = "/api/webhooks/enable"
    static func webhookEnabled(_ name: String) -> String {
        webhooks + "/" + PagesREST.segment(name) + "/enabled"
    }
    static func webhook(_ name: String) -> String {
        webhooks + "/" + PagesREST.segment(name)
    }

    // Status & Maintenance / Usage
    static let status = "/api/status"
    static let logs = "/api/logs"
    static let analyticsUsage = "/api/analytics/usage"
    static let hermesUpdateCheck = "/api/hermes/update/check"
    static let opsDoctor = "/api/ops/doctor"
    static let opsSecurityAudit = "/api/ops/security-audit"
    static let opsBackup = "/api/ops/backup"

    // Share extension (mirrored in ShareKit, which cannot import HermesKit)
    static let files = "/api/files"
    static let filesUploadStream = "/api/files/upload-stream"
    static let authMe = "/api/auth/me"
    static let authWsTicket = "/api/auth/ws-ticket"
    static let ws = "/api/ws"
    static let authNativeRefresh = "/auth/native/refresh"
}

// MARK: - Messaging

extension GatewayClient {
    func messagingPlatformsPage(profile: String?, timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.messagingPlatforms,
                                 query: MoreWire.profileQuery(profile), timeout: timeout)
    }

    func messagingPlatformsSignature(profile: String?, timeout: TimeInterval = 15) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.messagingPlatformsSignature,
                                 query: MoreWire.profileQuery(profile), timeout: timeout)
    }

    func messagingInstallCatalog(_ name: String, profile: String?, timeout: TimeInterval = 300) async throws -> JSONValue {
        let path = MessagingSharePath.messagingCatalogInstall(name)
        let query = MoreWire.profileQuery(profile)
        let data: Data
        if let transfers = self as? any GatewayTransfers {
            data = try await transfers.transfer("POST", path, query: query, body: Data("{}".utf8),
                                                contentType: "application/json", timeout: timeout)
        } else {
            data = try await PagesREST.send(self, "POST", path, query: query, json: .object([:]), timeout: timeout)
        }
        return data.isEmpty ? JSONValue.null : try JSONValue.parse(data)
    }

    func messagingUpdatePlatform(_ platform: String, body: JSONValue, profile: String?,
                                 timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "PUT", MessagingSharePath.messagingPlatform(platform),
                                 query: MoreWire.profileQuery(profile), json: body, timeout: timeout)
    }

    func messagingTestPlatform(_ platform: String, profile: String?, timeout: TimeInterval = 45) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.messagingPlatformTest(platform),
                                 query: MoreWire.profileQuery(profile), timeout: timeout)
    }

    func messagingPairing(profile: String?, timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.pairing,
                                 query: MoreWire.profileQuery(profile), timeout: timeout)
    }

    func messagingApprovePairing(_ body: JSONValue, timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.pairingApprove, json: body, timeout: timeout)
    }

    func messagingRevokePairing(_ body: JSONValue, timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.pairingRevoke, json: body, timeout: timeout)
    }

    func messagingWhatsAppOnboardingStart(body: JSONValue, profile: String?,
                                         timeout: TimeInterval = 45) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.whatsAppOnboardingStart,
                                 query: MoreWire.profileQuery(profile), json: body, timeout: timeout)
    }

    func messagingTelegramOnboardingStart(body: JSONValue, profile: String?,
                                          timeout: TimeInterval = 45) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.telegramOnboardingStart,
                                 query: MoreWire.profileQuery(profile), json: body, timeout: timeout)
    }

    func messagingTelegramOnboardingStatus(_ pairingId: String, profile: String?,
                                           timeout: TimeInterval = 20) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.telegramOnboarding(pairingId),
                                 query: MoreWire.profileQuery(profile), timeout: timeout)
    }

    func messagingTelegramOnboardingApply(_ pairingId: String, body: JSONValue, profile: String?,
                                          timeout: TimeInterval = 60) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.telegramOnboardingApply(pairingId),
                                 query: MoreWire.profileQuery(profile), json: body, timeout: timeout)
    }

    func messagingTelegramOnboardingCancel(_ pairingId: String, profile: String?,
                                           timeout: TimeInterval = 15) async throws {
        _ = try await PagesREST.send(self, "DELETE", MessagingSharePath.telegramOnboarding(pairingId),
                                     query: MoreWire.profileQuery(profile), timeout: timeout)
    }
}

// MARK: - Webhooks

extension GatewayClient {
    func webhooksList(timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.webhooks, timeout: timeout)
    }

    func webhooksEnable(timeout: TimeInterval = 60) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.webhooksEnable, timeout: timeout)
    }

    func webhooksCreate(_ body: JSONValue, timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "POST", MessagingSharePath.webhooks, json: body, timeout: timeout)
    }

    func webhookSetEnabled(_ name: String, _ on: Bool, timeout: TimeInterval = 30) async throws {
        _ = try await PagesREST.json(self, "PUT", MessagingSharePath.webhookEnabled(name),
                                     json: .object(["enabled": .bool(on)]), timeout: timeout)
    }

    func webhookDelete(_ name: String, timeout: TimeInterval = 30) async throws {
        _ = try await PagesREST.send(self, "DELETE", MessagingSharePath.webhook(name), timeout: timeout)
    }
}

// MARK: - Command center

extension GatewayClient {
    func commandCenterStatus(timeout: TimeInterval = 20) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.status, timeout: timeout)
    }

    func commandCenterLogs(query: [URLQueryItem], timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.logs, query: query, timeout: timeout)
    }

    func commandCenterUsage(days: Int, timeout: TimeInterval = 30) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.analyticsUsage,
                                 query: [URLQueryItem(name: "days", value: String(days))], timeout: timeout)
    }

    func commandCenterUpdateCheck(force: Bool = false, timeout: TimeInterval = 45) async throws -> JSONValue {
        try await PagesREST.json(self, "GET", MessagingSharePath.hermesUpdateCheck,
                                 query: force ? [URLQueryItem(name: "force", value: "true")] : [], timeout: timeout)
    }
}

// MARK: - Share extension RPC (typed wrappers; ShareKit mirrors these names locally)

extension GatewayClient {
    func sharePromptSubmit(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(MessagingShareMethod.promptSubmit, params, timeout: timeout)
    }

    func shareSessionResume(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(MessagingShareMethod.sessionResume, params, timeout: timeout)
    }

    func shareImageAttachBytes(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(MessagingShareMethod.imageAttachBytes, params, timeout: timeout)
    }

    func shareImageAttach(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(MessagingShareMethod.imageAttach, params, timeout: timeout)
    }

    func shareFileAttach(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(MessagingShareMethod.fileAttach, params, timeout: timeout)
    }
}
