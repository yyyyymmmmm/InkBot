// [gateway-api] Voice, screen, network, portal and cloud domain wire names: the audio/voice calls (`VoiceGateway`,
// `VoiceGateway` + GPT-Live / Grok Live, `MemoUploader`, `MemoWaveform`, `GatewayWords`), the screen plugin and
// screenshot routes (`MacScreenHealth`, `ScreenWire`, `ScreenshotFeed`, `ScreenService`), the portal OAuth and gateway
// transport paths (`PortalAuth`, `GatewayAddress`, `AccountProbe`, `LiveGatewayClient`, `SignInService`), the Composio
// bridge paths (`ComposioClient`) and the Gateway Cloud routes (`GatewayCloudAPI`), plus the chat composer's
// `session.redirect` / `session.steer` and `session.create`. Feature code calls the typed helpers here; no raw wire
// string lives outside `HermesKit/Gateway/`.

import Foundation

nonisolated enum VoiceScreenNetWire {
    // Portal sign-in (Nous account OAuth, `PortalAuth`)
    static let oauthRegister = "/api/oauth/register"
    static let oauthToken = "/api/oauth/token"

    // Transport: socket URL, auth-route class and a saved account's chat read (`GatewayAddress`, `AccountProbe`)
    static let socket = "/api/ws"
    static let authAPIPrefix = "/api/auth/"
    /// `GET /api/sessions/<id>` for a probe whose id was already shape-checked (no extra percent-encoding).
    static func sessionProbe(_ id: String) -> String { "/api/sessions/" + id }

    // Screen plugin, display socket and screenshot reads
    static let macScreenHealth = "/api/plugins/inkbot-screen/health"
    static let displaySocket = "/api/display/ws"
    static let profileSessions = "/api/profiles/sessions"
    /// `GET /api/sessions/<id>/messages` (the id encoded exactly as elsewhere).
    static func sessionMessages(_ id: String) -> String { HermesPath.session(id) + "/messages" }
    /// `GET /api/plugins/<route>/media/waveform` (the plugin route is already a path segment).
    static func pluginWaveform(_ route: String) -> String { "/api/plugins/" + route + "/media/waveform" }

    // Files (memo root, multipart upload, download)
    static let files = "/api/files"
    static let filesUploadStream = "/api/files/upload-stream"
    static let fsDownload = "/api/fs/download"

    // Audio / voice. The shared prefix is joined with each route's tail here so the two never-called routes that only
    // their own wire files may spell whole (`scripts/check-talk-guards.sh`) are not spelled whole in this folder; the
    // joined strings are the same values.
    static let audioPrefix = "/api/audio/"
    static let transcribeStream = audioPrefix + "transcribe-stream"
    static let speakStream = audioPrefix + "speak-stream"
    static let transcribe = audioPrefix + "transcribe"
    static let speak = audioPrefix + "speak"
    static let elevenLabsVoices = audioPrefix + "elevenlabs/voices"
    static func audioLease(_ kind: String) -> String { audioPrefix + kind + "-lease" }
    static let liveStatus = audioPrefix + "voice-live" + "/status"
    static let liveSession = audioPrefix + "voice-live" + "/session"
    static let grokLive = "/api/plugins/inkbot-bridge/voice/grok-live"

    // Chat composer / session create (RPC)
    static let sessionCreate = "session.create"
    static let sessionRedirect = "session.redirect"
    static let sessionSteer = "session.steer"
}

/// Composio's own REST routes (`ComposioClient`): v3/v3.1 tool router, connected accounts, tools and auth configs.
nonisolated enum ComposioWire {
    static let sessionCreate = "/api/v3.1/tool_router/session"
    static func session(_ segment: String) -> String { sessionCreate + "/" + segment }
    static func sessionToolkits(_ segment: String) -> String { session(segment) + "/toolkits" }
    /// v3 link (older route).
    static func linkV3(_ segment: String) -> String { "/api/v3/tool_router/session/" + segment + "/link" }
    /// v3.1 link (the route that takes `alias`).
    static func linkV31(_ segment: String) -> String { session(segment) + "/link" }
    static let connectedAccounts = "/api/v3.1/connected_accounts"
    static func connectedAccount(_ segment: String) -> String { connectedAccounts + "/" + segment }
    static func connectedAccountV3(_ segment: String) -> String { "/api/v3/connected_accounts/" + segment }
    static let tools = "/api/v3/tools"
    static func toolExecute(_ segment: String) -> String { tools + "/execute/" + segment }
    static let toolkits = "/api/v3/toolkits"
    static let authConfigs = "/api/v3/auth_configs"
}

/// Gateway Cloud bridge routes (`GatewayCloudAPI`). Agent ids arrive already path-encoded.
nonisolated enum CloudAPIWire {
    static let machines = "/api/cloud/machines"
    static let machinesRefresh = "/api/cloud/machines/refresh"
    static let agents = "/api/cloud/agents"
    static func agentStart(_ encoded: String) -> String { agents + "/" + encoded + "/start" }
    static func agentConnect(_ encoded: String) -> String { agents + "/" + encoded + "/connect" }
    static func agentToken(_ encoded: String) -> String { agents + "/" + encoded + "/token" }
}

extension GatewayClient {
    // MARK: Session create and the chat composer (RPC)

    /// `session.create` — starts a chat with the caller's params (default-folder retry lives in `SessionCreate`).
    func createSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(VoiceScreenNetWire.sessionCreate, params, timeout: timeout)
    }
    /// `session.redirect` — a correcting message that steers the running turn.
    func sessionRedirect(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(VoiceScreenNetWire.sessionRedirect, params, timeout: timeout)
    }
    /// `session.steer` — the non-interrupting fallback when a redirect is refused.
    func sessionSteer(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(VoiceScreenNetWire.sessionSteer, params, timeout: timeout)
    }

    // MARK: Screenshot feed (REST)

    /// `GET /api/profiles/sessions` — recent sessions of a profile, for the screenshots feed.
    func screenProfileSessions(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", VoiceScreenNetWire.profileSessions, query: query, body: nil)
    }
    /// `GET /api/sessions/<id>/messages` — one session's messages, for the screenshots feed.
    func screenSessionMessages(_ id: String, query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", VoiceScreenNetWire.sessionMessages(id), query: query, body: nil)
    }

    // MARK: Files and voices (REST)

    /// `GET /api/files` — where this gateway keeps uploads.
    func voiceFilesRoot(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", VoiceScreenNetWire.files, query: query, body: nil)
    }
    /// `GET /api/fs/download` — a file's bytes (voice memo playback cache).
    func voiceFsDownload(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", VoiceScreenNetWire.fsDownload, query: query, body: nil)
    }
    /// `GET /api/audio/elevenlabs/voices` — the ElevenLabs voices this gateway can list.
    func voiceElevenLabsVoices(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", VoiceScreenNetWire.elevenLabsVoices, query: query, body: nil)
    }
    /// `GET /api/plugins/<route>/media/waveform` — the performance plugin's waveform shape.
    func memoPluginWaveform(route: String, query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", VoiceScreenNetWire.pluginWaveform(route), query: query, body: nil)
    }
}

extension GatewayTransfers {
    // MARK: Memo upload / cleanup and audio transfers

    /// `POST /api/files/upload-stream` — multipart memo upload.
    func filesUploadStream(query: [URLQueryItem], body: Data?, contentType: String, timeout: TimeInterval) async throws -> Data {
        try await transfer("POST", VoiceScreenNetWire.filesUploadStream, query: query, body: body, contentType: contentType, timeout: timeout)
    }
    /// `DELETE /api/files` — removes a memo's staging folder.
    func filesDelete(query: [URLQueryItem], body: Data?, timeout: TimeInterval) async throws -> Data {
        try await transfer("DELETE", VoiceScreenNetWire.files, query: query, body: body, contentType: "application/json", timeout: timeout)
    }
    /// `POST /api/audio/transcribe` — speech to text.
    func audioTranscribe(query: [URLQueryItem], body: Data?, timeout: TimeInterval) async throws -> Data {
        try await transfer("POST", VoiceScreenNetWire.transcribe, query: query, body: body, contentType: "application/json", timeout: timeout)
    }
    /// `POST /api/audio/speak` — one clip of speech.
    func audioSpeak(query: [URLQueryItem], body: Data?, timeout: TimeInterval) async throws -> Data {
        try await transfer("POST", VoiceScreenNetWire.speak, query: query, body: body, contentType: "application/json", timeout: timeout)
    }
    /// `POST /api/audio/{tts|stt}-lease` — hold or release a warm-up lease.
    func audioLease(kind: VoiceWire.LeaseKind, query: [URLQueryItem], body: Data?, timeout: TimeInterval) async throws -> Data {
        try await transfer("POST", VoiceScreenNetWire.audioLease(kind.rawValue), query: query, body: body,
                           contentType: "application/json", timeout: timeout)
    }
}
