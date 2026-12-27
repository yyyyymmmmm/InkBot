import Foundation

/// A subscription as seen by one chat or by the profile's new-chat defaults.
/// A provider is not an account. Never average pool percentages or infer a login from its position.
nonisolated struct SubscriptionAccount: Hashable, Sendable, Identifiable {
    let provider: String
    /// Opaque usage identity, distinct from a credential's index, label and pool entry ID.
    let accountID: String?
    let title: String
    let subtitle: String
    let gauges: [UsageGauge]
    let tightest: UsageGauge?
    let isCurrent: Bool
    let canSelect: Bool

    var id: String { "\(provider.utf8.count):\(provider):\(accountID ?? "")" }

    /// When supplied, a provider's allowlist distinguishes subscriptions from API keys in a mixed pool.
    static func build(_ options: ModelOptions, provider: String, selected: [String: String], now: Date = Date(),
                      subscriptionIDs: [String: Set<String>] = [:]) -> [SubscriptionAccount] {
        let requested = provider.isEmpty ? options.provider : provider
        let current = options.providers.first { $0.slug == requested } ?? options.row(matching: requested)
        var rows: [SubscriptionAccount] = []
        var seen: Set<String> = []
        for row in options.providers where row.authenticated != false && !row.slug.isEmpty {
            let slug = row.slug
            guard seen.insert(slug).inserted else { continue }
            let active = current?.slug == slug
            let allowed = subscriptionIDs[slug]
            let oauth = ["openai-codex", "codex", "xai-oauth", "claude-code"].contains(slug)
            let blocked = row.limit.map { $0.account && ($0.resetsAt.map { $0 > now } ?? true) } ?? false
            let providerName = SidebarUsage.providerName(slug: slug, fallback: UsageLimitsModel.providerTitle(row))
            let title = ["openai-codex", "codex"].contains(slug) ? "ChatGPT" : safeName(providerName)
            guard !title.isEmpty else { continue }

            func append(_ windows: [UsageGauge], accountID: String? = nil, subtitle: String = "",
                        current: Bool, restricted: Bool = false) {
                let valid = windows.filter { $0.resetsAt.map { $0 > now } ?? true }
                let tightest = valid.filter { !$0.modelScoped }.min { $0.left < $1.left }
                // A reset in the past does not prove a full allowance. Wait for a fresh reading.
                let expired = windows.contains { !$0.modelScoped && ($0.resetsAt.map { $0 <= now } ?? false) }
                let usable = !blocked && !restricted && !expired && tightest?.left != 0
                rows.append(SubscriptionAccount(provider: slug, accountID: accountID, title: title, subtitle: subtitle,
                                                gauges: valid, tightest: tightest, isCurrent: current, canSelect: usable))
            }

            if let pool = row.usage?.accounts, !pool.isEmpty {
                let candidates = pool.filter { account in
                    guard account.state != .unavailable, !account.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
                    if let allowed { return allowed.contains(account.id) }
                    if account.label.lowercased().hasSuffix("_api_key") { return false }
                    return oauth || account.windows.contains { !isAPI($0.label) }
                }
                let groups = Dictionary(grouping: candidates, by: \.id)
                let aliases = candidates.map { $0.label == $0.id ? "" : safeName($0.label) }
                let counts = Dictionary(grouping: aliases, by: { $0.lowercased() })
                var issued: Set<String> = []
                for (index, account) in candidates.enumerated() where issued.insert(account.id).inserted {
                    // Duplicate opaque IDs may represent different endpoints. Never route by an ambiguous ID.
                    let ambiguous = groups[account.id]?.count != 1
                    let name = aliases[index]
                    let subtitle = !name.isEmpty && counts[name.lowercased()]?.count == 1
                        ? name : String(localized: "Account \(index + 1)")
                    let matches = selected[slug].map { $0 == account.id } ?? (pool.count == 1)
                    let windows = ambiguous ? [] : subscriptionWindows(account.windows)
                    append(windows, accountID: account.id, subtitle: subtitle, current: active && matches && !ambiguous,
                           restricted: ambiguous || account.state == .limited)
                }
            } else if let plan = row.plan, !plan.gauges.isEmpty || plan.kind == "usage_window" || plan.kind == "window" {
                let windows = plan.gauges.enumerated().compactMap { index, g -> UsageGauge? in
                    guard (0...1).contains(g.leftFraction), g.resetsAt?.timeIntervalSince1970.isFinite != false else { return nil }
                    return UsageGauge(id: "plan.\(index)", title: period(g.label, fallback: g.title),
                                      left: g.leftFraction, resetsAt: g.resetsAt, modelScoped: g.modelScoped)
                }
                append(windows, subtitle: safeName(plan.plan ?? ""), current: active,
                       restricted: plan.pausedReason?.isEmpty == false)
            } else {
                let windows = subscriptionWindows(row.usage?.windows ?? [])
                let signedIn = row.authenticated == true || active || !row.models.isEmpty
                guard !windows.isEmpty || (oauth && signedIn) || allowed?.isEmpty == false else { continue }
                append(windows, current: active)
            }
        }
        return rows.filter(\.isCurrent) + rows.filter { !$0.isCurrent }
    }

    /// The active account takes precedence even without a reported number. Keep catalogue order within each group.
    static func featured(_ accounts: [SubscriptionAccount]) -> [SubscriptionAccount] {
        let order = accounts.filter(\.isCurrent) + accounts.filter { !$0.isCurrent && $0.tightest != nil }
            + accounts.filter { !$0.isCurrent && $0.tightest == nil }
        var seen: Set<String> = []
        return Array(order.filter { seen.insert($0.provider).inserted }.prefix(2))
    }

    private static func subscriptionWindows(_ windows: [UsageWindow]) -> [UsageGauge] {
        windows.enumerated().compactMap { index, w in
            guard !isAPI(w.label), (0...100).contains(w.usedPercent) else { return nil }
            return UsageGauge(id: "window.\(index)", title: period(w.label),
                              left: (100 - w.usedPercent) / 100, resetsAt: w.resetsAt, modelScoped: w.modelScoped)
        }
    }

    private static func isAPI(_ label: String) -> Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("api key")
    }

    /// Keep user-assigned aliases. Never put a login address, technical source, credential or URL in a subtitle.
    static func safeName(_ label: String) -> String {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 48,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains("@"), !name.contains("/"), !name.contains(":"),
              !["anthropic_oauth", "hermes_pkce", "device_code", "claude_code"].contains(name.lowercased()),
              DiagnosticRedactor.redact(name) == name else { return "" }
        return name
    }

    private static func period(_ label: String, fallback: String = "") -> String {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name.lowercased() {
        case "current session", "session", "5-hour", "5 hour", "5h": return String(localized: "5-hour allowance")
        case "current week", "this week", "week", "weekly": return String(localized: "Weekly allowance")
        case "current month", "this month", "month", "monthly": return String(localized: "Monthly allowance")
        case "today", "day", "daily": return String(localized: "Daily allowance")
        case "rolling window": return String(localized: "Rolling allowance")
        case "opus week": return String(localized: "Opus weekly")
        case "sonnet week": return String(localized: "Sonnet weekly")
        case "top_tier": return String(localized: "Large Models")
        default:
            let result = safeName(fallback.isEmpty ? name : fallback)
            return result.isEmpty ? String(localized: "Allowance") : result
        }
    }
}
