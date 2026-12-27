// More › Usage (docs/spec/3x-morepages.md §15, D-M12): the gateway's usage over 7, 30 or 90 days, every bot together.
// Period totals, daily selection, model shares and top skills. The chart retains its VoiceOver audio graph.
// [status-page] It was Command Center's Usage tab; a page of its own beside Status & Maintenance (owner 2026-11-03: one
// home per page). Not the chat's Usage & Limits (that chat's plan allowances) or its Full Usage Report (that chat's
// /usage): this is the whole gateway's history, which neither shows.

import Accessibility
import Charts
import SwiftUI
import UIKit

extension MorePages {
    static func installUsage() {
        factories["usage"] = { context in UsagePage.make(context: context) }
    }
}

@MainActor
enum UsagePage {
    private static let lastReport = RecentUsageReport()

    static func history(client: any GatewayClient) -> UsagePageModel {
        UsagePageModel(api: CommandCenterAPI(client: client), recent: lastReport, initialDays: 7)
    }

    static func make(context: MorePages.Context) -> UIViewController {
        let model = UsagePageModel(
            api: CommandCenterAPI(client: context.client),
            recent: UIDevice.current.userInterfaceIdiom == .phone ? lastReport : nil
        )
        let page = MorePageController(title: CommandCenterNames.usage, identifier: "more-usage.page", UsagePageView(model: model))
        page.retained = [model]
        page.keyRefresh = { [weak model] in Task { await model?.read() } }   // [Mac UI check 2026-11-13] ⌘R, as a pull (the Mac has no pull)
        page.onAppear = { [weak model] in model?.appear() }
        return page
    }
}

/// Keep one successful aggregate for a quick return from the drawer. Never retain
/// the client or persist report data. Reconnecting with a new client starts cold.
@MainActor
final class RecentUsageReport {
    private weak var client: (any GatewayClient)?
    private var account: String?
    private var saved: (days: Int, report: UsageReport, started: ContinuousClock.Instant)?

    func snapshot(for source: any GatewayClient) -> (days: Int, report: UsageReport)? {
        guard client === source, account == source.account.id, let saved,
              ContinuousClock.now - saved.started < .seconds(300) else { return nil }
        return (saved.days, saved.report)
    }

    func record(_ report: UsageReport, days: Int, source: any GatewayClient, started: ContinuousClock.Instant) {
        // An older page can finish loading after a newer page was opened and read.
        if let saved, saved.started > started { return }
        client = source
        account = source.account.id
        saved = (days, report, started)
    }
}

@MainActor @Observable
final class UsagePageModel {
    enum Load: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @ObservationIgnored let api: CommandCenterAPI
    @ObservationIgnored private let recent: RecentUsageReport?

    // Plan windows are current gateway readings, independent of the selected history range.
    private(set) var allowances: [UsageBlock] = []
    private(set) var balance: String?
    var allowanceRefresh = 0
    @ObservationIgnored private var lastAllowanceRefresh = 0
    private var allowanceSettings: GatewaySettingsAPI { GatewaySettingsAPI(client: api.client) }

    private func showAllowances(_ catalog: ModelOptions) {
        let blocks = UsageLimitsModel.blocks(catalog, currentProvider: catalog.provider).filter { !$0.gauges.isEmpty }
        if blocks != allowances { allowances = blocks }
    }

    /// Grok can finish after the catalog read. Consume its overlay without starting another read.
    func catalogStored(_ notification: Notification) {
        guard UIDevice.current.userInterfaceIdiom == .phone, usage != nil,
              let account = notification.userInfo?["account"] as? String, account == api.client.account.id,
              let profile = notification.userInfo?["profile"] as? String,
              SidebarUsage.normalizeProfile(profile) == SidebarUsage.normalizeProfile(allowanceSettings.profile),
              let snapshot = ModelCatalogCache.shared.quotaSnapshot(account: account, profile: profile) else { return }
        showAllowances(snapshot.options)
    }

    func readAllowances() async {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let settings = allowanceSettings
        let manual = allowanceRefresh != lastAllowanceRefresh
        lastAllowanceRefresh = allowanceRefresh
        guard let responseCatalog = try? await settings.modelCatalog(refreshQuota: manual), !Task.isCancelled else { return }
        let catalog = ModelCatalogCache.shared.quotaSnapshot(account: api.client.account.id, profile: settings.profile ?? "")?.options ?? responseCatalog
        showAllowances(catalog)
        guard catalog.providers.contains(where: { $0.slug == UsageLimitsModel.nous && $0.authenticated != false }) else {
            balance = nil
            return
        }
        guard let response = try? await api.client.billingState(.object([:]), timeout: .seconds(12)), !Task.isCancelled else { return }
        if case .amount(let value) = UsageLimitsModel.nousBalance(response) { balance = value }
        else { balance = nil }
    }

    var days: Int {
        didSet { if days != oldValue { PagesHaptics.selection(); Task { await read() } } }   // a pick (spec 1x §2.6)
    }
    /// The period the numbers on screen are for (a failed read for another period leaves them).
    private(set) var shownDays = 30
    private(set) var usage: UsageReport?
    private(set) var load: Load = .loading
    private(set) var busy = false
    private(set) var refreshFailed = false
    @ObservationIgnored private var readSerial = 0
    @ObservationIgnored private var appeared = false

    init(api: CommandCenterAPI, recent: RecentUsageReport? = nil, initialDays: Int = 30) {
        self.api = api
        self.recent = recent
        let last = recent?.snapshot(for: api.client)
        days = last?.days ?? initialDays
        if let last {
            usage = last.report
            shownDays = last.days
            load = .ready
        }
    }

    func appear() {
        // [macpass-tools] Mac full pass 2026-11-14 (round 3): the Mac keeps the page; opened again after a first read
        // failed (offline), it reads again instead of showing "Couldn't Load Usage" until Try Again.
        if appeared, case .failed = load { retry(); return }
        guard !appeared else { return }
        appeared = true
        Task { await read() }
    }

    /// The newest period asked wins, whatever order the answers land in.
    func read() async {
        let started = ContinuousClock.now
        readSerial += 1
        let serial = readSerial, asked = days
        busy = true
        defer { if serial == readSerial { busy = false } }
        do {
            let report = try await api.usage(days: asked)
            guard serial == readSerial else { return }
            recent?.record(report, days: asked, source: api.client, started: started)
            usage = report
            shownDays = asked
            load = .ready
            refreshFailed = false
        } catch {
            guard serial == readSerial else { return }
            if usage == nil { load = .failed(PagesREST.reason(error)) } else { refreshFailed = true }
        }
    }

    /// Audit 863 (08d-5): the line over numbers a refresh couldn't replace, naming their period when another was picked.
    var refreshFailedText: String {
        shownDays == days ? String(localized: "Couldn’t refresh. Showing the last numbers.")
            : String(localized: "Couldn’t load \(days) days. Showing the last \(shownDays) days.")
    }

    func retry() {
        if usage == nil { load = .loading }
        Task { await read() }
    }
}

// MARK: - The page

struct UsagePageView: View {
    @Bindable var model: UsagePageModel
    var embedded = false
    @State private var showProgress = false
    /// [mac-tools] The page's width: wide enough on the Mac, it is the dashboard (UsageDashboard.swift).
    @State private var width: CGFloat = 0

    var body: some View {
        Group {
            switch model.load {
            case .loading where UIDevice.current.userInterfaceIdiom != .phone:
                MoreSkeleton(label: "Loading \(CommandCenterNames.usage)…") { model.retry() }
            case .failed(let reason):
                MoreErrorState(title: String(localized: "Couldn’t Load \(CommandCenterNames.usage)"), reason: reason) { model.retry() }
            // [macpass r4 tools] Also with nothing used yet: picking a period with no usage swapped the whole page for the
            // phone's list (a centred "Period" menu row), so the range switch moved and changed kind under the pointer.
            case .ready where DeviceWord.isMac && width >= UsageDashboard.wideAt && model.usage != nil:
                if let usage = model.usage { UsageDashboard(model: model, usage: usage) }
            case .ready, .loading:
                List { UsageSections(model: model, showProgress: showProgress, embedded: embedded) }
                    .inkBotMacForm()   // [mac] Stress test 2026-10-28 #8: the rows at a readable width
                    .inkBotGroupedPage()
                    .listStyle(.insetGrouped)
                    .contentMargins(.top, MacInset.top(otherwise: 0), for: .scrollContent)   // [mac] Stress test 2026-10-28 #53
                    .task(id: model.busy) {
                        // The range belongs to the first frame. Only slow reads add transient UI.
                        showProgress = false
                        guard UIDevice.current.userInterfaceIdiom == .phone, model.busy else { return }
                        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                        if model.busy { showProgress = true }
                    }
                    .task(id: model.usage == nil ? nil : model.allowanceRefresh) {
                        if !embedded, model.usage != nil { await model.readAllowances() }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: ModelCatalogCache.didStore)) { note in
                        if !embedded { model.catalogStored(note) }
                    }
                    .refreshable {
                        if !embedded { model.allowanceRefresh += 1 }
                        await model.read()
                    }
                    .accessibilityIdentifier("more-usage.list")
            }
        }
        .background(Color.inkBotGroupedPage)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

struct UsageSections: View {
    @Bindable var model: UsagePageModel
    let showProgress: Bool
    var embedded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var periods: [(title: String, value: Int)] {
        [7, 30, 90].map { (String(localized: "\($0) Days"), $0) }
    }

    private var period: some View {
        Picker(selection: $model.days) {
            ForEach(periods, id: \.value) { option in Text(option.title).tag(option.value) }
        } label: {
            HStack(spacing: dp(8)) {
                Text("Period").foregroundStyle(Color.inkBotLabel)
                if model.busy && (!phone || showProgress) { ProgressView().controlSize(.small) }
            }
        }
        .accessibilityIdentifier("more-usage.period")
    }

    var body: some View {
        Section {
            if embedded {
                HStack {
                    Text("All Agents")
                    Spacer()
                    if model.busy && showProgress {
                        ProgressView().controlSize(.small)
                    } else if let daily = model.usage?.daily, let start = daily.first, let end = daily.last {
                        let format = Date.FormatStyle.dateTime.month(.twoDigits).day()
                        Text(verbatim: start.date.formatted(format) + " – " + end.date.formatted(format))
                    }
                }
                .foregroundStyle(Color.inkBotLabel2)
                .font(Font.inkBot(.footnote))
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if (phone || embedded) && !typeSize.isAccessibilitySize {
                InkBotSegmentedPicker(String(localized: "Period"), options: periods, selection: $model.days, ticks: false)
                    .accessibilityIdentifier("more-usage.period")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } else {
                period.inkBotMenuPicker()
            }
        }
        if model.usage == nil && model.busy && showProgress {
            Section {
                MoreSkeleton(rows: 3, label: "Loading \(CommandCenterNames.usage)…") { model.retry() }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        if model.refreshFailed {
            Section {
                HStack(spacing: dp(12)) {
                    Text(model.refreshFailedText).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Try Again") { model.retry() }.inkBotBorderedButtonStyle()
                }
                .padding(.vertical, dp(4))
                .accessibilityIdentifier("more-usage.refresh-failed")
            }
        }
        if let usage = model.usage {
            if usage.isEmpty {
                Section {
                    InkBotEmptyStateView(symbol: "chart.bar", title: String(localized: "No usage data yet."), text: nil, placement: .inline)
                        .padding(.vertical, dp(24))
                        .listRowBackground(Color.clear)
                        .inkBotDesktopBareRow()   // Mac polish 2026-11-06 #104: on the page, not in an empty outlined box
                        .accessibilityIdentifier("more-usage.empty")
                }
                if phone && !embedded { UsageAllowanceSection(blocks: model.allowances, balance: model.balance) }
            } else {
                if phone || embedded {
                    if embedded {
                        Section {
                            UsageFigures(tokens: usage.tokens, count: usage.sessions, cost: usage.cost)
                        }
                    } else {
                        phoneSummary(usage)
                    }
                    if usage.daily.contains(where: \.hasTokens) {
                        Section {
                            UsageDailyTrend(report: usage)
                                .id(model.shownDays)
                        } header: { InkBotSectionLabel { Text("Daily token usage") } }
                    }
                    if !embedded { UsageAllowanceSection(blocks: model.allowances, balance: model.balance) }
                    if !usage.models.isEmpty {
                        let base = usage.modelShareBase
                        Section {
                            let rows = usage.models.sorted { $0.tokens > $1.tokens }.prefix(12)
                            if embedded {
                                UsageDistribution(rows: rows.map { row in
                                    UsageDistribution.Entry(title: row.id, tokens: row.hasTokens ? row.tokens : nil,
                                                            note: [row.sessions.map { UsageFormat.sessions($0) },
                                                                   row.cost.map { UsageFormat.cost($0) }]
                                                            .compactMap { $0 }.joined(separator: " · "))
                                }, total: base)
                            } else {
                                ForEach(rows) { row in
                                    UsageModelSummary(row: row, base: base)
                                }
                            }
                        } header: { InkBotSectionLabel { Text("Token share by model") } }
                    }
                } else {
                    regularReport(usage)
                }
                if !usage.skills.isEmpty {
                    Section {
                        ForEach(usage.skills.prefix(12)) { row in
                            LabeledContent(row.id, value: UsageFormat.actions(row.count))
                        }
                    } header: { InkBotSectionLabel {
                        Text(String(localized: "Top Skills"))
                    } }
                }
                if embedded {
                    historyDetails(usage)
                }
            }
        }
    }

    @ViewBuilder private func historyDetails(_ usage: UsageReport) -> some View {
        if usage.inputTokens != nil || usage.outputTokens != nil {
            Section {
                DisclosureGroup("Token breakdown") {
                    LabeledContent("Input tokens", value: usage.inputTokens?.formatted() ?? "—")
                    LabeledContent("Output tokens", value: usage.outputTokens?.formatted() ?? "—")
                }
            }
        }
        if usage.cost != nil {
            Text("Estimate excludes subscription fees.")
                .foregroundStyle(Color.inkBotLabel2)
                .font(Font.inkBot(.footnote))
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private func phoneSummary(_ usage: UsageReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: dp(6)) {
                HStack {
                    Text("Total tokens")
                    Spacer()
                    if model.busy && showProgress { ProgressView().controlSize(.small) }
                    Text("\(usage.periodDays) Days")
                }
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotLabel2)
                UsageTokenDrum(total: usage.tokens)
            }
            .padding(.vertical, dp(6))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("more-usage.tile.tokens")

            LabeledContent("Estimated cost", value: UsageFormat.cost(usage.cost))
                .accessibilityIdentifier("more-usage.tile.cost")
            LabeledContent("Sessions", value: usage.sessions?.formatted() ?? "—")
                .accessibilityIdentifier("more-usage.tile.sessions")
            if usage.inputTokens != nil || usage.outputTokens != nil {
                LabeledContent("Input tokens", value: usage.inputTokens?.formatted() ?? "—")
                LabeledContent("Output tokens", value: usage.outputTokens?.formatted() ?? "—")
            }
        }
    }

    @ViewBuilder private func regularReport(_ usage: UsageReport) -> some View {
        Section { tiles(usage) }
        if !usage.daily.isEmpty {
            Section {
                UsageChart(report: usage)
                    .frame(height: dp(190))
                    .padding(.vertical, dp(8))
            } header: { InkBotSectionLabel {
                Text("Daily Tokens")
            } }
        }
        if !usage.models.isEmpty {
            Section {
                ForEach(usage.models.prefix(12)) { row in
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4)))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: dp(12)))
                    layout {
                        VStack(alignment: .leading, spacing: dp(4)) {
                            Text(row.id).foregroundStyle(Color.inkBotLabel).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            Text([row.sessions.map { UsageFormat.sessions($0) }, row.cost.map { UsageFormat.cost($0) }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Text(UsageFormat.compact(row.tokens)).foregroundStyle(Color.inkBotLabel2).monospacedDigit()
                            .layoutPriority(1)
                    }
                    .padding(.vertical, dp(6))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(row.id), \(UsageFormat.compact(row.tokens)) tokens, \(UsageFormat.sessions(row.sessions))")
                }
            } header: { InkBotSectionLabel {
                Text("By Model")
            } }
        }
    }

    @ViewBuilder private func tiles(_ usage: UsageReport) -> some View {
        let items = [(String(localized: "Tokens"), UsageFormat.compact(usage.tokens), "tokens"), (String(localized: "Sessions"), usage.sessions.map { UsageFormat.compact($0) } ?? "—", "sessions"),
                     (String(localized: "Est. Cost"), UsageFormat.cost(usage.cost), "cost")]
        // One card, three numbers side by side (stacked at accessibility sizes, where three no longer fit a row).
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(12))) : AnyLayout(HStackLayout(spacing: dp(8)))
        layout {
            ForEach(items, id: \.0) { title, value, key in
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(value).font(Font.inkBot(.title2, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                        .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                    Text(title).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title == String(localized: "Est. Cost") ? String(localized: "Estimated cost") : title)
                .accessibilityValue(value)
                .accessibilityIdentifier("more-usage.tile.\(key)")
            }
        }
        .padding(.vertical, dp(8))
    }
}

/// Keep the most recent reported day selected until the reader chooses another.
private struct UsageDailyTrend: View {
    let report: UsageReport
    @State private var selected: Date?

    private var selectedDay: UsageReport.Day? {
        if let selected, let day = report.daily.first(where: { Calendar.current.isDate($0.date, inSameDayAs: selected) }) {
            return day
        }
        return report.daily.last(where: \.hasTokens)
    }

    var body: some View {
        let day = selectedDay
        VStack(alignment: .leading, spacing: dp(12)) {
            UsageChart(report: report, selected: day?.date)
                .chartOverlay { proxy in
                    GeometryReader { frame in
                        if let plot = proxy.plotFrame {
                            let rect = frame[plot]
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onTapGesture { location in
                                    guard rect.contains(location),
                                          let date: Date = proxy.value(atX: location.x - rect.minX),
                                          report.daily.contains(where: { Calendar.current.isDate($0.date, inSameDayAs: date) }) else { return }
                                    selected = date
                                    PagesHaptics.selection()
                                }
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(height: dp(176))
                .accessibilityAdjustableAction { direction in
                    guard let day, let index = report.daily.firstIndex(of: day) else { return }
                    let next = index + (direction == .increment ? 1 : -1)
                    guard report.daily.indices.contains(next) else { return }
                    selected = report.daily[next].date
                }
                .accessibilityValue(day.map {
                    $0.date.formatted(.dateTime.month().day()) + ", " + ($0.hasTokens ? $0.tokens.formatted() : "—")
                } ?? "")
            if let day {
                Divider()
                LabeledContent {
                    Text(day.hasTokens ? day.tokens.formatted() : "—")
                        .monospacedDigit().foregroundStyle(Color.inkBotLabel)
                } label: {
                    Text(day.date, format: .dateTime.month().day().weekday(.abbreviated))
                        .foregroundStyle(Color.inkBotLabel2)
                }
                .accessibilityIdentifier("more-usage.selected-day")
                if report.daily.contains(where: { $0.cost != nil }) {
                    LabeledContent("Estimated cost", value: UsageFormat.cost(day.cost))
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            }
        }
        .padding(.vertical, dp(8))
    }
}

private struct UsageModelSummary: View {
    let row: UsageReport.Model
    let base: Double?

    var body: some View {
        let share = row.hasTokens ? base.map { Double(row.tokens) / $0 } : nil
        VStack(alignment: .leading, spacing: dp(InkBotSpacing.fieldGap)) {
            HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                Text(row.id).lineLimit(2).foregroundStyle(Color.inkBotLabel)
                Spacer(minLength: 0)
                if let share {
                    Text(share, format: .percent.precision(.fractionLength(0...1)))
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .monospacedDigit().foregroundStyle(Color.inkBotLabel)
                        .fixedSize()
                }
            }
            Text([row.hasTokens ? String(localized: "\(UsageFormat.compact(row.tokens)) tokens") : "—",
                  row.sessions.map { UsageFormat.sessions($0) },
                  row.cost.map { UsageFormat.cost($0) }].compactMap { $0 }.joined(separator: " · "))
                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            if let share {
                ProgressView(value: share).tint(Color.inkBotTint).accessibilityHidden(true)
            }
        }
        .padding(.vertical, dp(6))
        .accessibilityElement(children: .combine)
    }
}

/// "Daily Tokens": one bar a day.
struct UsageChart: View {
    var report: UsageReport
    var selected: Date?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Chart(report.daily) { day in
            BarMark(x: .value(String(localized: "Day"), day.date, unit: .day), y: .value(String(localized: "Tokens"), day.tokens))
                .foregroundStyle(Color.inkBotTint.opacity(selected == nil || day.date == selected ? 1 : 0.44))
                .cornerRadius(dp(2))
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let tokens = value.as(Int.self) { Text(UsageFormat.compact(tokens)) }
                }
                #if targetEnvironment(macCatalyst)
                // [mac] Mac polish 2026-11-06 #103: the app's caption, 10 pt on the Mac's screen; the chart's own came
                // out at 8.5 to 9 pt at the Mac's 77 %, the smallest text in the app.
                .font(Font.inkBot(.caption))
                #endif
            }
        }
        .chartXAxis {
            // Large dates would run into each other.
            AxisMarks(values: .automatic(desiredCount: textSize.isAccessibilitySize ? 2 : 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                #if targetEnvironment(macCatalyst)
                .font(Font.inkBot(.caption))   // [mac] Mac polish 2026-11-06 #103, as the token labels
                #endif
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(report.chartSummary())
        .accessibilityChartDescriptor(UsageChartDescriptor(report: report))
        .accessibilityIdentifier("more-usage.chart")
    }
}

/// VoiceOver's audio graph of the daily tokens.
struct UsageChartDescriptor: AXChartDescriptorRepresentable {
    var report: UsageReport

    func makeChartDescriptor() -> AXChartDescriptor {
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let labels = report.daily.map { $0.date.formatted(format) }
        let top = Double(report.daily.map(\.tokens).max() ?? 0)
        let x = AXCategoricalDataAxisDescriptor(title: String(localized: "Day"), categoryOrder: labels)
        let y = AXNumericDataAxisDescriptor(title: String(localized: "Tokens"), range: 0...max(top, 1), gridlinePositions: []) { UsageFormat.compact(Int($0)) }
        let series = AXDataSeriesDescriptor(name: String(localized: "Daily tokens"), isContinuous: false,
                                            dataPoints: zip(labels, report.daily).map { AXDataPoint(x: $0, y: Double($1.tokens)) })
        return AXChartDescriptor(title: String(localized: "Daily Tokens"), summary: report.chartSummary(), xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {}
}

private struct UsageAllowanceSection: View {
    let blocks: [UsageBlock]
    let balance: String?

    var body: some View {
        if !blocks.isEmpty || balance != nil {
            Section {
                if let balance {
                    LabeledContent("Nous balance", value: balance)
                }
                ForEach(blocks) { block in
                    VStack(alignment: .leading, spacing: dp(12)) {
                        Text([block.title, block.account].compactMap { $0 }.joined(separator: " · "))
                            .font(Font.inkBot(.body, weight: .semibold))
                        ForEach(block.gauges) { gauge in
                            VStack(alignment: .leading, spacing: dp(InkBotSpacing.fieldGap)) {
                                LabeledContent(gauge.title, value: gauge.leftText)
                                    .font(Font.inkBot(.subheadline))
                                UsageBar(left: gauge.left, elapsed: nil, height: dp(5))
                                    .accessibilityHidden(true)
                                if let reset = gauge.resetsAt {
                                    LabeledContent("Resets", value: reset.formatted(date: .abbreviated, time: .shortened))
                                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                }
                            }.accessibilityElement(children: .combine)
                        }
                        ForEach(block.notes.indices, id: \.self) { i in
                            Text(block.notes[i]).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }.padding(.vertical, dp(4))
                }
            } header: { InkBotSectionLabel { Text("Current plan limits") } }
        }
    }
}
