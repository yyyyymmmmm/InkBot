import Foundation

/// Supplements one authenticated Grok provider row. The gateway owns billing credentials;
/// the client only receives opaque quota identities, period labels and bounded readings.
nonisolated struct GrokQuotaReading: Equatable, Sendable {
    static let slug = "xai-oauth"
    private let rows: [String: [UsageWindow]]
    let warming: Bool
    let retryAfter: Int

    init?(_ result: JSONValue) {
        guard let status = result["status"]?.string,
              ["ok", "warming", "limited"].contains(status),
              let accounts = result["accounts"]?.array else { return nil }
        warming = status == "warming"
        retryAfter = min(15, max(1, result["retry_after_seconds"]?.int ?? 3))
        var byID: [String: [UsageWindow]] = [:]
        for account in accounts {
            guard let id = account["id"]?.string, !id.isEmpty, byID[id] == nil,
                  id.trimmingCharacters(in: .whitespacesAndNewlines) == id else { return nil }
            let available = ["ready", "limited"].contains(account["state"]?.string ?? "")
            byID[id] = available ? (account["windows"]?.array ?? []).compactMap { value in
                guard let window = UsageWindow(json: value), !window.modelScoped, !window.label.isEmpty,
                      (0...100).contains(window.usedPercent), window.resetsAt != nil else { return nil }
                return window
            } : []
        }
        rows = byID
    }

    var firstReset: Date? { rows.values.flatMap { $0 }.compactMap(\.resetsAt).min() }

    func applying(to catalog: ModelOptions, now: Date = Date()) -> ModelOptions {
        guard let index = catalog.providers.firstIndex(where: { $0.slug == Self.slug && $0.authenticated == true }),
              var usage = catalog.providers[index].usage ?? ProviderUsage(json: [:]) else { return catalog }

        // A future native gateway reading takes precedence. Only the bridge's own expired
        // values disappear here. Never infer either a refill or a zero from a missing number.
        func supplement(_ native: [UsageWindow], with extra: [UsageWindow]) -> [UsageWindow] {
            guard !native.contains(where: { !$0.modelScoped && ($0.resetsAt ?? .distantFuture) > now }) else { return native }
            let valid = extra.filter { ($0.resetsAt ?? .distantPast) > now }
            return valid.isEmpty ? native : native.filter(\.modelScoped) + valid
        }

        if var pool = usage.accounts, !pool.isEmpty {
            let identities = Dictionary(grouping: pool, by: \.id)
            for i in pool.indices {
                let account = pool[i]
                guard account.state != .unavailable, identities[account.id]?.count == 1,
                      let extra = rows[account.id] else { continue }
                pool[i].windows = supplement(account.windows, with: extra)
            }
            usage.accounts = pool
        } else {
            // Hermes omits the pool for a singleton. More than one bridge result is ambiguous.
            guard rows.count == 1, let only = rows.values.first, !only.isEmpty else { return catalog }
            usage.windows = supplement(usage.windows, with: only)
        }
        var copy = catalog
        copy.providers[index].usage = usage
        return copy
    }
}

/// Shared by every visible surface of a gateway/profile. The expensive provider request runs in
/// the bridge. This reader only asks it for a snapshot and polls briefly while it is warming.
@MainActor final class GrokQuotaReader {
    weak var client: (any GatewayClient)?
    private let profile: String
    private var reading: GrokQuotaReading?
    private var pool: Set<String>?
    private var lastAttempt: Date?
    private var nextAutomatic = Date.distantPast
    private var expires = Date.distantPast
    private(set) var work: Task<Void, Never>?

    init(client: any GatewayClient, profile: String) {
        self.client = client
        self.profile = profile
    }

    func invalidate() {
        work?.cancel()
        work = nil
        reading = nil
        lastAttempt = nil
        nextAutomatic = .distantPast
        expires = .distantPast
    }

    private func identities(in catalog: ModelOptions) -> Set<String>? {
        let row = catalog.providers.first { $0.slug == GrokQuotaReading.slug && $0.authenticated == true }
        return row.map { Set(($0.usage?.accounts ?? []).map(\.id)) }
    }

    /// The catalogue can change through the chat menu, even if Settings isn't open.
    func reconcile(_ catalog: ModelOptions) {
        let ids = identities(in: catalog)
        if ids != pool {
            invalidate()
            pool = ids
        }
    }

    func applying(to options: ModelOptions, now: Date = Date()) -> ModelOptions {
        guard client != nil, now < expires, let reading, identities(in: options) == pool else { return options }
        return reading.applying(to: options, now: now)
    }

    func request(refresh: Bool, now: Date = Date(),
                 sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                 changed: @escaping @MainActor () -> Void) {
        guard pool != nil, work == nil, let client else { return }
        if let lastAttempt {
            let afterReset = reading?.firstReset.map { $0 > lastAttempt && $0 <= now } ?? false
            if !afterReset && (refresh ? now.timeIntervalSince(lastAttempt) < 60 : now < nextAutomatic) { return }
        }
        lastAttempt = now
        nextAutomatic = now.addingTimeInterval(240)
        work = Task(priority: .utility) { [weak self, weak client] in
            defer { if !Task.isCancelled { self?.work = nil } }
            for attempt in 0...3 {
                guard let self, let client, !Task.isCancelled else { return }
                let answer: JSONValue
                do {
                    answer = try await client.grokUsage(profile: profile, refresh: refresh && attempt == 0)
                } catch {
                    // Old bridges have no RPC. The catalog and the original usage statistics still work.
                    return
                }
                guard !Task.isCancelled else { return }
                let fresh = GrokQuotaReading(answer)
                let previous = reading
                reading = fresh
                expires = Date().addingTimeInterval(900)
                if fresh?.warming == false { nextAutomatic = Date().addingTimeInterval(240) }
                if previous != fresh { changed() }
                guard let fresh, fresh.warming, attempt < 3 else { return }
                do { try await sleep(.seconds(min(15, fresh.retryAfter * (1 << attempt)))) }
                catch { return }
            }
        }
    }
}
