import Combine
import CryptoKit
import Security
import UIKit

/// The InkBot feedback Worker uses a per-account reply key and an idempotent client submission ID.
/// Keep only receipt metadata on disk. Drafts, contact details and images stay in the form.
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

    private static let configuration: [String: String] = {
        guard let url = Bundle.main.url(forResource: "InkBotFeedback", withExtension: "plist"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? PropertyListDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    private static func setting(_ key: String) -> String? {
        for raw in [Bundle.main.object(forInfoDictionaryKey: key) as? String, configuration[key]] {
            if let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static var email: String { setting("InkBotFeedbackEmail") ?? "" }

    // Restrict diagnostics to an explicit allowlist. Send exactly the preview, without logs.
    static var diagnostics: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        let device = UIDevice.current
        return "InkBot \(version) (\(build))\n\(device.systemName) \(device.systemVersion) · \(device.model)\n\(Locale.current.identifier)"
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
              var parts = URLComponents(string: raw), parts.scheme == "https", parts.host != nil,
              let key = replyKey(create: path == "feedback") else { return nil }
        parts.path = "/" + path
        parts.queryItems = query.map { [$0] }
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        request.setValue("InkBot-iOS", forHTTPHeaderField: "X-InkBot-Client")
        request.setValue(key, forHTTPHeaderField: "X-InkBot-Reply-Key")
        request.setValue(Self.setting("InkBotFeedbackClientHeader"), forHTTPHeaderField: "X-InkBot-Feedback-Token")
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

    func submit(category: Category, message: String, contact: String, screenshots: [Data],
                diagnostics: String?) async throws -> Record {
        guard var post = request("feedback") else {
            throw failure(String(localized: "In-app feedback is unavailable. Please use email or copy your feedback."))
        }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { throw failure(String(localized: "Please enter at least two characters.")) }
        // Worker notification templates carry InkBot branding for structured diagnostics.
        // Put the source and optional preview in the message visible on every delivery channel.
        let preview = diagnostics.map { "\n\n" + $0 } ?? ""
        let payload: [String: Any] = [
            "source": "InkBot", "category": category.rawValue, "message": "[InkBot] " + text + preview,
            "contact": contact.trimmingCharacters(in: .whitespacesAndNewlines),
            "screenshots": screenshots.enumerated().map { index, data in
                ["filename": "screenshot-\(index + 1).jpg", "mimeType": "image/jpeg",
                 "base64Data": data.base64EncodedString()]
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        let fingerprint = Data(SHA256.hash(data: data)).base64EncodedString()
        var record = records.first { $0.fingerprint == fingerprint && $0.ticket == nil }
            ?? Record(id: UUID().uuidString, date: Date(), category: category, fingerprint: fingerprint)
        var body = payload
        body["client_submission_id"] = record.id
        let encoded = try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)
        guard screenshots.count <= 3, encoded.count <= 2_500_000 else {
            throw failure(String(localized: "The screenshots are too large. Remove an image and try again."))
        }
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
