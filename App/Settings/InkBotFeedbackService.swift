import Combine
import CryptoKit
import Security
import UIKit

/// The InkBot feedback Worker uses a per-account reply key and an idempotent client submission ID.
/// Keep only receipt metadata on disk. Drafts, contact details and images stay in the form.
///
/// Destinations are public product configuration in Info.plist (`InkBotFeedbackEndpointURL`,
/// `InkBotFeedbackEmail`), checked in with the app: no locally generated file, so CI and a fresh
/// clone submit exactly like a release build. The endpoint is a pure HTTPS origin; this service
/// appends `/feedback`, `/feedback/status` and `/feedback/replies` itself.
@MainActor
final class InkBotFeedbackService: ObservableObject {
    enum Category: String, CaseIterable, Codable, Hashable {
        case bug, feature, connection, other
    }

    struct Record: Identifiable, Codable {
        let id: String
        let date: Date
        let category: Category
        var ticket: String?
        var status = "pending"
        var fingerprint: String?
        var replies: [String] = []

        enum CodingKeys: CodingKey { case id, date, category, ticket, status, fingerprint }
    }

    @Published private(set) var records: [Record]
    private let storageKey: String
    private let session: URLSession
    private var refreshing = false

    init(accountID: String? = MainTabController.current?.pages?.account?.id,
         session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
        let scope = SHA256.hash(data: Data((accountID ?? "local").utf8))
        storageKey = "InkBot.feedback." + Data(scope).base64EncodedString()
        records = UserDefaults.standard.data(forKey: storageKey)
            .flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
    }

    private static func setting(_ key: String) -> String? {
        let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    /// The endpoint as a pure origin, or nil when the configured value is not one. A path, query,
    /// fragment or credentials in the configuration are a setup error, not something to silently
    /// rewrite: `request` appends the route, so `https://host/feedback` would post to a doubled path.
    static func endpointURL(raw: String, path: String, query: URLQueryItem? = nil) -> URL? {
        guard var parts = URLComponents(string: raw), parts.scheme == "https", parts.host != nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        parts.path = "/" + path
        parts.queryItems = query.map { [$0] }
        return parts.url
    }

    static var email: String { setting("InkBotFeedbackEmail") ?? "" }

    // Restrict diagnostics to an explicit allowlist. Send exactly the preview; the log is separate
    // and only ever attached when its own switch is on.
    static var diagnostics: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        let device = UIDevice.current
        return "InkBot \(version) (\(build))\n\(device.systemName) \(device.systemVersion) · \(device.model)\n\(Locale.current.identifier)"
    }

    /// The same allowlisted fields in the Worker's structured shape, so its mail formats them
    /// instead of reporting "no diagnostics" beside the preview text in the message.
    static var diagnosticsFields: [String: Any] {
        let device = UIDevice.current
        return [
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "buildNumber": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "platform": device.systemName,
            "osVersion": device.systemVersion,
            "deviceModel": device.model,
            "localeIdentifier": Locale.current.identifier
        ]
    }

    /// The log attachment's cap: the Worker's per-file diagnostic limit is 512 KB decoded and its
    /// whole-body limit is 2.5 MB shared with up to three screenshots, so 256 KB leaves room.
    static let logAttachmentMaxBytes = 256 << 10
    static let logAttachmentFilename = "inkbot-log.txt"

    /// A snapshot of the recent log for the form's preview and the attachment: the tail of
    /// `app.log`, redacted again on the way out (lines are already scrubbed as written).
    /// Nil when there is no log yet.
    static func logAttachmentText() -> String? {
        logAttachmentText(from: DiagnosticLog.shared.tail(bytes: logAttachmentMaxBytes))
    }

    static func logAttachmentText(from raw: String, maxBytes: Int = logAttachmentMaxBytes) -> String? {
        var text = raw
        // A tail cut can start mid-line (or mid-character, which decoding already replaced).
        if text.utf8.count >= maxBytes, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        let redacted = DiagnosticRedactor.redact(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return redacted.isEmpty ? nil : redacted + "\n"
    }

    private func replyKey(create: Bool) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "InkBot.feedback.reply",
            kSecAttrAccount as String: storageKey,
            kSecReturnData as String: true
        ]
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecSuccess, let data = value as? Data { return String(data: data, encoding: .utf8) }
        guard create, result == errSecItemNotFound else { return nil }
        let key = UUID().uuidString
        query.removeValue(forKey: kSecReturnData as String)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess ? key : nil
    }

    private func request(_ path: String, query: URLQueryItem? = nil) -> URLRequest? {
        guard let raw = Self.setting("InkBotFeedbackEndpointURL"),
              let url = Self.endpointURL(raw: raw, path: path, query: query),
              let key = replyKey(create: path == "feedback") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        // The shared feedback Worker still reads the legacy header names; send both spellings so
        // the reply key (status/replies ownership) and the optional shared client value keep
        // working until the Worker accepts the InkBot names, then drop the legacy pair.
        // `InkBotFeedbackClientHeader` is unset today (the Worker has no shared value enabled);
        // if one is ever set it ships inside the app, so it is a public value, never admin auth.
        let clientHeader = Self.setting("InkBotFeedbackClientHeader")
        for (field, value) in [("X-InkBot-Client", "InkBot-iOS"), ("X-OneDay-Client", "InkBot-iOS"),
                               ("X-InkBot-Reply-Key", key), ("X-OneDay-Reply-Key", key),
                               ("X-InkBot-Feedback-Token", clientHeader),
                               ("X-OneDay-Feedback-Token", clientHeader)] {
            request.setValue(value, forHTTPHeaderField: field)
        }
        return request
    }

    private func save(_ record: Record) {
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records = [record] + records.prefix(19)
        }
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: storageKey) }
    }

    private struct Receipt: Decodable { let ok: Bool; let ticket_id: String }
    private struct Status: Decodable { let id: String; let status: String }
    private struct Reply: Decodable { let ticket: String; let message: String }

    /// The Worker payload. The log travels as a `diagnostic_files` attachment (the Worker's
    /// existing contract: it joins the screenshots as a mail attachment), never inside the
    /// message text. `app` names InkBot for the shared Worker; a Worker that does not know it
    /// yet falls back to its default brand, so sending it is safe before that update lands.
    static func payload(category: Category, message: String, contact: String, screenshots: [Data],
                        diagnostics: String?, log: String?) -> [String: Any] {
        // Worker notification templates carry InkBot branding for structured diagnostics.
        // Put the source and optional preview in the message visible on every delivery channel.
        let preview = diagnostics.map { "\n\n" + $0 } ?? ""
        var payload: [String: Any] = [
            "app": "inkbot", "source": "InkBot", "category": category.rawValue,
            "message": "[InkBot] " + message + preview,
            "contact": contact.trimmingCharacters(in: .whitespacesAndNewlines),
            "screenshots": screenshots.enumerated().map { index, data in
                ["filename": "screenshot-\(index + 1).jpg", "mimeType": "image/jpeg",
                 "base64Data": data.base64EncodedString()]
            }
        ]
        if diagnostics != nil { payload["diagnostics"] = diagnosticsFields }
        if let log, !log.isEmpty {
            payload["diagnostic_files"] = [[
                "filename": logAttachmentFilename, "mimeType": "text/plain",
                "base64Data": Data(log.utf8).base64EncodedString()
            ]]
        }
        return payload
    }

    func submit(category: Category, message: String, contact: String, screenshots: [Data],
                diagnostics: String?, log: String? = nil) async throws -> Record {
        guard var post = request("feedback") else {
            throw failure(String(localized: "In-app feedback is unavailable. Please use email or copy your feedback."))
        }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { throw failure(String(localized: "Please enter at least two characters.")) }
        guard screenshots.count <= 3 else {
            throw failure(String(localized: "The attachments are too large. Remove an image and try again."))
        }
        // Screenshots and the log share the Worker's 2.5 MB body limit: shrink the log tail
        // (never the screenshots the person picked) until the whole payload fits.
        var log = log
        var payload = Self.payload(category: category, message: text, contact: contact,
                                   screenshots: screenshots, diagnostics: diagnostics, log: log)
        var encoded = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        while encoded.count > 2_400_000, let current = log, current.utf8.count > 16 << 10 {
            log = Self.logAttachmentText(from: String(current.suffix(current.count / 2)),
                                         maxBytes: current.utf8.count / 2)
            payload = Self.payload(category: category, message: text, contact: contact,
                                   screenshots: screenshots, diagnostics: diagnostics, log: log)
            encoded = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        }
        guard encoded.count <= 2_400_000 else {
            throw failure(String(localized: "The attachments are too large. Remove an image and try again."))
        }
        let fingerprint = Data(SHA256.hash(data: encoded)).base64EncodedString()
        var record = records.first { $0.fingerprint == fingerprint && $0.ticket == nil }
            ?? Record(id: UUID().uuidString, date: Date(), category: category, fingerprint: fingerprint)
        var body = payload
        body["client_submission_id"] = record.id
        let encoded = try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)
        post.httpMethod = "POST"
        post.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        post.httpBody = encoded
        save(record)
        if let (bytes, response) = try? await session.data(for: post),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let receipt = try? JSONDecoder().decode(Receipt.self, from: bytes),
           receipt.ok, !receipt.ticket_id.isEmpty {
            record.ticket = receipt.ticket_id
            record.status = "received"
            record.fingerprint = nil
            save(record)
            return record
        }
        if let resolved = await resolve(record) { return resolved }
        throw failure(String(localized: "Delivery could not be confirmed. Retry with the same details to avoid a duplicate."))
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "InkBot.feedback", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func resolve(_ record: Record) async -> Record? {
        let query = URLQueryItem(name: record.ticket == nil ? "client_id" : "id", value: record.ticket ?? record.id)
        guard let request = request("feedback/status", query: query),
              let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let status = try? JSONDecoder().decode(Status.self, from: data),
              !status.id.isEmpty, ["received", "fixed", "closed"].contains(status.status),
              var updated = records.first(where: { $0.id == record.id }),
              updated.ticket == nil || updated.ticket == status.id else { return nil }
        updated.ticket = status.id
        updated.status = status.status
        updated.fingerprint = nil
        save(updated)
        return updated
    }

    func refresh() async {
        guard !refreshing, !records.isEmpty, let replies = request("feedback/replies") else { return }
        refreshing = true
        defer { refreshing = false }
        for record in records where record.status != "closed" {
            guard !Task.isCancelled else { return }
            _ = await resolve(record)
        }
        guard let (data, response) = try? await session.data(for: replies),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let items = try? JSONDecoder().decode([Reply].self, from: data) else { return }
        let byTicket = Dictionary(grouping: items, by: \.ticket)
        records = records.map { record in
            var result = record
            if let ticket = record.ticket { result.replies = byTicket[ticket]?.map(\.message) ?? [] }
            return result
        }
    }
}
