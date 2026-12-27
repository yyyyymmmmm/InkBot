// [sidebar-usage] Owner 2026-11-28: "make it so that usage bars can show up on the bottom" of the Mac's sidebar. What
// is left on each signed-in plan, cut down to what fits at the sidebar's foot: one entry per provider,
// individual subscription readings in the popover,
// crisp short provider names, normalized Session/Weekly labels, and zero-polling event-driven refresh intervals.

import Foundation

/// One provider at the sidebar's foot. Multiple accounts get a count instead of a combined allowance.
nonisolated struct SidebarUsageRow: Hashable, Sendable, Identifiable {
    var id: String
    /// Crisp short provider name that never truncates on the sidebar or folded rail ("Claude", "Codex", "Nous").
    var title: String
    /// Number of signed-in logins rolled into this row (1 for a single login, 2+ for a credential pool).
    var accountCount: Int
    /// The bars drawn: the provider's tightest allowances, in order.
    var gauges: [UsageGauge]
    /// What a bar can't say ("Rate limited · back in 2h"), shown when there are no bars.
    var note: String?
    /// Every allowance of the provider, for tooltips and VoiceOver.
    var all: [UsageGauge]

    /// The allowance with the least left: the folded rail's ring.
    var tightest: UsageGauge? { all.min { $0.left < $1.left } }

    /// Reserve the warning glyph for actionable limits. No reading must not look like 0%.
    var unreported: Bool { gauges.isEmpty && note == String(localized: "Quota unavailable") }

    var ringText: String {
        if let tightest { return SidebarUsage.figure(tightest) }
        if accountCount > 1 { return "×\(accountCount)" }
        return unreported ? "—" : "!"
    }
}

nonisolated enum SidebarUsage {
    /// The most providers listed: the foot is a glance, the popover has the rest.
    static let maxRows = 3
    static let gaugesPerRow = 2

    /// How a bar is coloured, as on the page: under a tenth left warns in red, under a quarter in orange.
    nonisolated enum Level: Sendable { case fine, warning, low }

    static func level(_ gauge: UsageGauge) -> Level { gauge.low ? .low : gauge.warning ? .warning : .fine }

    /// Crisp canonical short provider name for compact UI chrome (never "ChatGPT or Codex Subscription" or
    /// "Anthropic OAuth: Required Extra Usage Credits…").
    static func providerName(slug: String, fallback: String) -> String {
        switch slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "openai-codex", "codex": return "Codex"
        case "anthropic", "claude", "claude-code": return "Claude"
        case "nous", "nous-portal": return "Nous"
        case "openrouter": return "OpenRouter"
        case "openai", "openai-api": return "OpenAI"
        case "gemini", "google", "vertex": return "Gemini"
        case "copilot", "github-copilot", "copilot-acp": return "Copilot"
        case "xai", "xai-oauth": return "Grok"
        case "minimax", "minimax-oauth", "minimax-cn": return "MiniMax"
        case "qwen-oauth", "alibaba": return "Qwen"
        case "kimi-coding", "kimi-coding-cn": return "Kimi"
        case "deepseek": return "DeepSeek"
        case "fireworks": return "Fireworks"
        case "ollama", "ollama-cloud": return "Ollama"
        case "bedrock": return "Bedrock"
        case "cursor": return "Cursor"
        default:
            var name = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { name = slug.trimmingCharacters(in: .whitespacesAndNewlines) }
            // Strip verbose gateway suffixes so even unknown providers stay concise.
            for suffix in [" Subscription", " Account", " Portal", " OAuth", " Plan"] {
                if name.lowercased().hasSuffix(suffix.lowercased()), name.count > suffix.count {
                    name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return name
        }
    }

    /// Notes that are no news at a glance: the page says them, the foot leaves the plan out.
    static let quietNotes: Set<String> = [UsageLimitsModel.notReported, String(localized: "Signed out")]

    /// Count the whole pool before filtering unreported windows. One reading among several
    /// logins is not necessarily the active one. The popover shows each login separately.
    static func rows(_ blocks: [UsageBlock]) -> (rows: [SidebarUsageRow], more: Int) {
        var order: [String] = []
        var grouped: [String: [UsageBlock]] = [:]
        for block in blocks {
            let key = block.provider.isEmpty ? block.id : block.provider
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(block)
        }
        let all = order.compactMap { key -> SidebarUsageRow? in
            guard let items = grouped[key], let first = items.first else { return nil }
            let name = providerName(slug: first.provider, fallback: first.title)
            if items.count > 1 {
                return SidebarUsageRow(id: key, title: name, accountCount: items.count,
                                       gauges: [], note: nil, all: [])
            }
            let gauges = first.gauges.filter { !$0.modelScoped }
            var note = first.notes.first { !quietNotes.contains($0) }
            if key == "xai-oauth", note == nil, gauges.isEmpty, !first.notes.contains(String(localized: "Signed out")) {
                note = String(localized: "Quota unavailable")
            }
            guard !gauges.isEmpty || note != nil else { return nil }
            return SidebarUsageRow(id: key, title: name, accountCount: 1,
                                   gauges: tightest(gauges), note: note, all: gauges)
        }
        // A pool is actionable even in the absence of a selected login.
        let ordered = all.filter { $0.accountCount > 1 || !$0.gauges.isEmpty }
            + all.filter { $0.accountCount == 1 && $0.gauges.isEmpty }
        return (Array(ordered.prefix(maxRows)), max(0, ordered.count - maxRows))
    }

    /// The `gaugesPerRow` allowances with the least left, kept in the plan's order (the session before the week).
    static func tightest(_ gauges: [UsageGauge]) -> [UsageGauge] {
        guard gauges.count > gaugesPerRow else { return gauges }
        let kept = Set(gauges.enumerated().sorted { ($0.element.left, $0.offset) < ($1.element.left, $1.offset) }
            .prefix(gaugesPerRow).map(\.offset))
        return gauges.enumerated().filter { kept.contains($0.offset) }.map(\.element)
    }

    /// Normalized allowance name so every provider matches cleanly ("Current session" / "Session" → "Session",
    /// "Current week" / "This Week" / "Week" / "Weekly" → "Weekly", "This Month" / "Month" / "Monthly" → "Monthly").
    static func shortTitle(_ gauge: UsageGauge) -> String {
        shortTitle(gauge.title)
    }

    static func shortTitle(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["Current ", "This "] where name.lowercased().hasPrefix(lead.lowercased()) {
            name = String(name.dropFirst(lead.count))
        }
        switch name.lowercased() {
        case "session", "5-hour", "5 hour", "5h": return String(localized: "Session")
        case "week", "weekly": return String(localized: "Weekly")
        case "month", "monthly": return String(localized: "Monthly")
        case "day", "today": return String(localized: "Today")
        case "daily": return String(localized: "Daily")
        default: return name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    /// "62%": what is left, as the bar's own figure.
    static func figure(_ gauge: UsageGauge) -> String { UsageLimitsModel.percent(gauge.left) }

    /// Under the pointer: the provider and every allowance in full ("Session: 62% left · resets in 2h 14m").
    static func tip(_ row: SidebarUsageRow) -> String {
        let head = row.accountCount > 1 ? String(localized: "\(row.title) (\(row.accountCount) accounts)") : row.title
        var lines = [head]
        lines += row.all.map { "\(shortTitle($0)): \($0.detail)" }
        if let note = row.note { lines.append(note) }
        if row.accountCount > 1 { lines.append(String(localized: "Click for per-account details")) }
        return lines.joined(separator: "\n")
    }

    /// What VoiceOver reads for a plan: "Claude. Session, 62% left, resets in 2h 14m. Weekly, 24% left."
    static func spoken(_ row: SidebarUsageRow) -> String {
        let head = row.accountCount > 1 ? String(localized: "\(row.title), \(row.accountCount) accounts") : row.title
        var parts = [head]
        parts += row.all.map { [shortTitle($0), $0.leftText, $0.reset].compactMap { $0 }.joined(separator: ", ") }
        if let note = row.note { parts.append(note) }
        return parts.joined(separator: ". ")
    }

    /// Event-driven freshness intervals (zero blind periodic polling):
    /// - `foregroundStaleAfter`: returning to the app catches CLI/mobile usage without firing on quick Alt-Tabs.
    /// - `afterTurnMinimum`: matches Hermes gateway's own 120s usage cache TTL after a chat turn completes.
    /// - `afterTurnDelay`: brief settle pause after `message.complete` so the gateway's post-turn fetch lands first.
    /// - `clickMinimum`: clicking the block refreshes if at least a minute old (popover Refresh always asks).
    static let foregroundStaleAfter: TimeInterval = 300
    static let afterTurnMinimum: TimeInterval = 120
    static let afterTurnDelay: TimeInterval = 3
    static let clickMinimum: TimeInterval = 60

    static func due(last: Date?, now: Date, every: TimeInterval) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= every
    }

    /// Soonest upcoming reset date across all active gauges, so the store can schedule a single exact wake instead
    /// of a repeating timer.
    static func nextReset(in blocks: [UsageBlock], now: Date) -> Date? {
        blocks.flatMap(\.gauges).compactMap(\.resetsAt).filter { $0 > now }.min()
    }

    /// Normalized profile cache key (`""` for default).
    static func normalizeProfile(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty || trimmed == "default" ? "" : trimmed
    }

    /// True when `row` carries populated allowance data (plan gauges, single-account windows, or at least one pool
    /// account with windows).
    static func hasReportedUsage(_ row: ModelProviderRow) -> Bool {
        guard row.authenticated != false else { return false }
        if let plan = row.plan, !plan.gauges.isEmpty { return true }
        if let accounts = row.usage?.accounts, !accounts.isEmpty {
            return accounts.contains { !$0.windows.isEmpty }
        }
        return !(row.usage?.windows.isEmpty ?? true)
    }

    /// True when a signed-in provider in a catalog has models, yet no populated allowance windows/plan yet (the
    /// gateway's per-profile `account_usage_cache` is cold or >15 min stale and refreshing in the background).
    /// An account-wide live rate limit is never treated as pending (the live cooldown note is more truthful than
    /// carrying forward an older percentage bar).
    static func hasPendingUsage(_ row: ModelProviderRow) -> Bool {
        guard row.slug != "xai-oauth", row.authenticated != false, !row.models.isEmpty else { return false }
        if row.limit?.account == true { return false }
        if row.plan != nil { return false }
        if let accounts = row.usage?.accounts, !accounts.isEmpty {
            return accounts.contains { $0.state == .unknown && $0.windows.isEmpty }
        }
        return row.usage?.windows.isEmpty ?? true
    }

    /// True when `incoming` leaves at least one still-signed-in provider without usage that `known` previously showed
    /// with usage (e.g., a cold `model.options` read where Nous is already populated while Codex is still warming).
    static func hasMissingKnownProvider(in incoming: ModelOptions, comparedTo known: ModelOptions?) -> Bool {
        guard let known else { return false }
        let knownSlugs = Set(known.providers.filter(hasReportedUsage).map(\.slug))
        guard !knownSlugs.isEmpty else { return false }
        return incoming.providers.contains { knownSlugs.contains($0.slug) && hasPendingUsage($0) }
    }

    /// Reuse one profile's own warm readings while its catalog is warming. A provider name
    /// cannot identify a pooled login. Only a unique unchanged usage ID can inherit a window.
    /// Grok readings and their lifetime are owned by the shared subscription cache.
    static func stabilized(incoming: ModelOptions, sameProfile: ModelOptions?) -> ModelOptions {
        guard let sameProfile else { return incoming }
        var result = incoming
        for index in result.providers.indices {
            var row = result.providers[index]
            guard row.slug != "xai-oauth", hasPendingUsage(row),
                  let own = sameProfile.providers.first(where: { $0.slug == row.slug && hasReportedUsage($0) }) else { continue }
            if var usage = row.usage, var accounts = usage.accounts {
                let prior = Dictionary(grouping: own.usage?.accounts ?? [], by: \.id)
                let current = Dictionary(grouping: accounts, by: \.id)
                for i in accounts.indices where accounts[i].state == .unknown && accounts[i].windows.isEmpty {
                    let id = accounts[i].id
                    guard !id.isEmpty, current[id]?.count == 1, let previous = prior[id], previous.count == 1,
                          let known = previous.first, known.state != .unavailable else { continue }
                    accounts[i].windows = known.windows
                }
                usage.accounts = accounts
                row.usage = usage
            } else if own.usage?.accounts == nil {
                row.plan = own.plan
                row.usage = own.usage
            }
            result.providers[index] = row
        }
        return result
    }
}

/// Platform-agnostic state machine backing `SidebarUsageStore` on Mac Catalyst so profile switching, caching,
/// `ModelCatalogCache` piggybacking, and gateway warm-up retries are directly testable in `InkBotTests`.
@MainActor
final class SidebarUsageEngine {
    enum RefreshReason: Sendable {
        case initial
        case foreground
        case afterTurn
        case click
        case manual
    }

    private struct ProfileSnapshot {
        var options: ModelOptions
        var askedAt: Date
        var updatedAt: Date
    }

    var now: () -> Date = { Date() }
    var sleep: (Duration) async -> Void = { duration in try? await Task.sleep(for: duration) }
    var followUpDelay: Duration = .seconds(4)
    var afterTurnDelay: Duration = .seconds(SidebarUsage.afterTurnDelay)
    var isShown: () -> Bool = { true }
    var isAppActive: () -> Bool = { true }
    var currentAccount: () -> String? = { nil }
    var cachedCatalog: (_ account: String, _ normalizedProfile: String) -> ModelOptions? = { _, _ in nil }
    /// Dynamic gateway fetcher provider (returns `nil` while signed out). Defaults to `fetchCatalog`.
    var fetcher: ((_ manual: Bool) -> ((_ profile: String?) async throws -> ModelOptions)?)?
    var fetchCatalog: ((_ profile: String?) async throws -> ModelOptions)?
    var onChange: () -> Void = {}
    var onLog: (String) -> Void = { _ in }

    private func activeFetcher(manual: Bool = false) -> ((_ profile: String?) async throws -> ModelOptions)? {
        if let fetcher { return fetcher(manual) }
        return fetchCatalog
    }

    private var options: ModelOptions?
    private var account: String?
    private(set) var activeProfile: String?
    private var lastAsked: Date?
    /// Settled snapshots per normalized profile (`""` for default). Provisional cold reads never overwrite this cache.
    private var cacheByProfile: [String: ProfileSnapshot] = [:]
    private var visible = true
    private var reading: Task<Void, Never>?
    private var pendingTurnRefresh: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?
    private var generation = 0
    private(set) var blocks: [UsageBlock] = []
    private(set) var updatedAt: Date?
    private(set) var isRefreshing = false

    var rows: (rows: [SidebarUsageRow], more: Int) { SidebarUsage.rows(blocks) }
    var profileKey: String { SidebarUsage.normalizeProfile(activeProfile) }

    func waitForIdle() async {
        await reading?.value
    }

    @discardableResult
    private func syncAccount() -> String? {
        let id = currentAccount()
        if id != account {
            let hadPrevious = account != nil
            account = id
            if hadPrevious || id == nil {
                forget()
            }
        }
        return id
    }

    func setVisible(_ isVisible: Bool) {
        guard isVisible != visible else { return }
        visible = isVisible
        if isVisible {
            refresh(reason: .foreground)
        } else {
            pendingTurnRefresh?.cancel()
            pendingTurnRefresh = nil
        }
    }

    func setProfile(_ profile: String?) {
        let nextKey = SidebarUsage.normalizeProfile(profile)
        let changedGateway = currentAccount() != account
        _ = syncAccount()
        guard changedGateway || nextKey != profileKey else { return }
        activeProfile = nextKey.isEmpty ? nil : nextKey
        pendingTurnRefresh?.cancel()
        pendingTurnRefresh = nil
        reading?.cancel()
        reading = nil
        isRefreshing = false
        generation += 1

        // 1. Reuse our settled in-memory snapshot for this profile if we already loaded it.
        if let snap = cacheByProfile[nextKey] {
            options = snap.options
            lastAsked = snap.askedAt
            updatedAt = snap.updatedAt
            show(snap.options)
            scheduleNextReset()
            refresh(reason: .foreground)
            return
        }

        // Clear the previous bot's figures synchronously, even if this gateway is offline.
        resetTask?.cancel()
        resetTask = nil
        options = nil
        lastAsked = nil
        updatedAt = nil
        if !blocks.isEmpty {
            blocks = []
            onChange()
        }

        // 2. Otherwise piggyback on ModelCatalogCache if a chat under this bot already read a complete `model.options`.
        if let acc = account, let cached = cachedCatalog(acc, nextKey) {
            let complete = adoptExternalCatalog(cached, forProfile: nextKey, scheduleFollowUpIfIncomplete: false)
            if complete { return }
            // An incomplete cached copy may predate any active gateway warm-up.
        }

        // 3. No complete local answer yet.
        refresh(reason: .initial)
    }

    func catalogStored(account acc: String?, profile prof: String?, loaded: ModelOptions) {
        guard isShown(), let acc else { return }
        let current = syncAccount()
        guard acc == current else { return }
        let normalized = SidebarUsage.normalizeProfile(prof)
        _ = adoptExternalCatalog(loaded, forProfile: normalized, scheduleFollowUpIfIncomplete: true)
    }

    /// Applies an externally-fetched catalog (`ModelCatalogCache.didStore` or sibling lookup).
    /// Returns `true` when the catalog settled cleanly (no follow-up read needed).
    @discardableResult
    private func adoptExternalCatalog(
        _ loaded: ModelOptions,
        forProfile key: String,
        scheduleFollowUpIfIncomplete: Bool
    ) -> Bool {
        let ts = now()
        let existingOwn = cacheByProfile[key]?.options
        let isActive = key == profileKey
        let missingKnown = SidebarUsage.hasMissingKnownProvider(in: loaded, comparedTo: existingOwn)
        let needsFollowUp = missingKnown || (existingOwn == nil && UsageLimitsModel.worthAskingAgain(loaded))

        let merged = SidebarUsage.stabilized(incoming: loaded, sameProfile: existingOwn)

        if !needsFollowUp {
            cacheByProfile[key] = ProfileSnapshot(options: merged, askedAt: ts, updatedAt: ts)
        }

        guard isActive else { return !needsFollowUp }
        options = merged
        if !needsFollowUp {
            lastAsked = ts
            updatedAt = ts
        } else if updatedAt == nil {
            updatedAt = ts
        }
        show(merged)
        scheduleNextReset()

        if scheduleFollowUpIfIncomplete, needsFollowUp, reading == nil {
            startFollowUpOnly(forProfile: key)
        }
        return !needsFollowUp
    }

    func turnCompleted(account acc: String?, profile prof: String?) {
        guard isShown(), visible else { return }
        guard acc == nil || acc == currentAccount() else { return }
        guard isAppActive() else { return }
        if let prof, SidebarUsage.normalizeProfile(prof) != profileKey { return }
        pendingTurnRefresh?.cancel()
        pendingTurnRefresh = Task { [weak self] in
            guard let self else { return }
            await self.sleep(self.afterTurnDelay)
            guard !Task.isCancelled else { return }
            self.pendingTurnRefresh = nil
            self.refresh(reason: .afterTurn)
        }
    }

    func refresh(reason: RefreshReason = .foreground) {
        guard isShown() else { return }
        if !visible, reason != .click, reason != .manual { return }
        guard let fetch = activeFetcher(manual: reason == .manual) else { forget(); return }
        guard let id = syncAccount() else { forget(); return }
        if reason != .manual, reason != .afterTurn, lastAsked == nil,
           let cached = cachedCatalog(id, profileKey) {
            if adoptExternalCatalog(cached, forProfile: profileKey, scheduleFollowUpIfIncomplete: false) {
                return
            }
        }
        guard reading == nil else { return }
        let ts = now()
        let interval: TimeInterval = switch reason {
        case .initial: SidebarUsage.foregroundStaleAfter
        case .foreground: SidebarUsage.foregroundStaleAfter
        case .afterTurn: SidebarUsage.afterTurnMinimum
        case .click: SidebarUsage.clickMinimum
        case .manual: 0
        }
        if interval > 0, !SidebarUsage.due(last: lastAsked, now: ts, every: interval) { return }
        lastAsked = ts
        generation += 1
        let mine = generation
        let targetProfile = activeProfile
        let targetKey = profileKey
        isRefreshing = true
        onChange()
        reading = Task { [weak self] in
            defer {
                if let self, self.generation == mine {
                    self.reading = nil
                    if self.isRefreshing {
                        self.isRefreshing = false
                        self.onChange()
                    }
                }
            }
            let first: ModelOptions
            do { first = try await fetch(targetProfile) } catch {
                self?.onLog("sidebar usage: the catalog read failed (\(type(of: error)))")
                return
            }
            guard !Task.isCancelled, let self, self.generation == mine else { return }
            let worthRetry = UsageLimitsModel.worthAskingAgain(first)
            self.heard(first, forProfile: targetKey, read: mine, settled: !worthRetry)
            guard worthRetry else { return }
            await self.sleep(self.followUpDelay)
            // A second read is only for providers still warming. It must not force
            // another Grok refresh or follow a switch to a different gateway.
            guard !Task.isCancelled, self.generation == mine, self.currentAccount() == id,
                  let followUp = self.activeFetcher(),
                  let again = try? await followUp(targetProfile) else { return }
            guard !Task.isCancelled, self.generation == mine else { return }
            self.heard(again, forProfile: targetKey, read: mine, settled: true)
        }
    }

    /// Waits one follow-up interval after an external `model.options` read already kicked off the gateway's
    /// background usage fetch, then reads once to settle any providers that were still warming.
    private func startFollowUpOnly(forProfile targetKey: String) {
        guard isShown(), visible, let fetch = activeFetcher(), reading == nil else { return }
        generation += 1
        let mine = generation
        let targetProfile = activeProfile
        isRefreshing = true
        onChange()
        reading = Task { [weak self] in
            defer {
                if let self, self.generation == mine {
                    self.reading = nil
                    if self.isRefreshing {
                        self.isRefreshing = false
                        self.onChange()
                    }
                }
            }
            guard let self else { return }
            await self.sleep(self.followUpDelay)
            guard !Task.isCancelled, self.generation == mine, self.currentAccount() == self.account else { return }
            guard let again = try? await fetch(targetProfile) else { return }
            guard !Task.isCancelled, self.generation == mine else { return }
            self.heard(again, forProfile: targetKey, read: mine, settled: true)
        }
    }

    private func scheduleNextReset() {
        resetTask?.cancel()
        resetTask = nil
        let ts = now()
        guard isShown(), let next = SidebarUsage.nextReset(in: blocks, now: ts) else { return }
        // Weekly/monthly allowances often reset more than a day away. This wake is
        // independent of the short catalog warm-up retry and does not retain the store.
        let delay = next.timeIntervalSince(ts) + 0.1
        guard delay.isFinite, delay <= 366 * 86_400 else { return }
        resetTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.resetTask = nil
            if let options = self.options { self.show(options) }
            self.scheduleNextReset()
            if self.visible, self.isAppActive() {
                self.refresh(reason: .click)
            }
        }
    }

    private func heard(_ incoming: ModelOptions, forProfile key: String, read: Int, settled: Bool) {
        guard read == generation, key == profileKey, currentAccount() == account else { return }
        let ts = now()
        let existingOwn = cacheByProfile[key]?.options
        let merged = SidebarUsage.stabilized(incoming: incoming, sameProfile: existingOwn)
        if settled {
            cacheByProfile[key] = ProfileSnapshot(options: merged, askedAt: ts, updatedAt: ts)
            lastAsked = ts
            isRefreshing = false
        }
        options = merged
        updatedAt = ts
        show(merged)
        scheduleNextReset()
        let signedIn = merged.providers.filter { $0.authenticated != false }.count
        onLog("sidebar usage: \(signedIn) signed-in providers, \(blocks.count) report a plan, \(rows.rows.count) at the foot")
    }

    private func show(_ options: ModelOptions) {
        var next = UsageLimitsModel.blocks(options, currentProvider: "", now: now())
        // Keep the official usage link reachable while the Grok bridge is warming or unavailable.
        if !next.contains(where: { $0.provider == "xai-oauth" }),
           options.providers.contains(where: { $0.slug == "xai-oauth" && $0.authenticated == true }) {
            next.append(UsageBlock(id: "xai-oauth", provider: "xai-oauth", title: "Grok", account: nil,
                                   current: false, gauges: [], notes: [UsageLimitsModel.notReported]))
        }
        let changed = next != blocks
        blocks = next
        if changed || isRefreshing == false { onChange() }
    }

    func forget() {
        generation += 1
        reading?.cancel()
        reading = nil
        pendingTurnRefresh?.cancel()
        pendingTurnRefresh = nil
        resetTask?.cancel()
        resetTask = nil
        options = nil
        cacheByProfile = [:]
        lastAsked = nil
        updatedAt = nil
        isRefreshing = false
        guard !blocks.isEmpty else { return }
        blocks = []
        onChange()
    }
}
