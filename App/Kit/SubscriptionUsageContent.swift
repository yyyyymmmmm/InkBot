// The second segment of the quota sheet. A live conversation and the gateway's
// history have different scopes. Neither changes when a subscription is inspected.
import Combine
import SwiftUI

struct SubscriptionUsageContent: View {
    let store: SubscriptionStore
    let openUsage: (() -> Void)?

    var body: some View {
        if let client = store.gateway {
            if store.isChat {
                if let chat = store.chat, chat.client === client {
                    ConversationUsage(chat: chat, openUsage: openUsage)
                        .id(ObjectIdentifier(chat))
                } else {
                    unavailable
                }
            } else {
                GatewayHistory(client: client)
                    .id(ObjectIdentifier(client))
            }
        } else {
            unavailable
        }
    }

    private var unavailable: some View {
        ContentUnavailableView("Offline", systemImage: "wifi.slash")
    }
}

/// Uses the same cache, reader, chart and range selection as the standalone
/// statistics page. Quotas already have their own segment in this sheet.
private struct GatewayHistory: View {
    @State private var model: UsagePageModel

    init(client: any GatewayClient) {
        _model = State(initialValue: UsagePage.history(client: client))
    }

    var body: some View {
        UsagePageView(model: model, embedded: true)
            .onAppear { model.appear() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.play(.selection)
                        Task { await model.read() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(String(localized: "Refresh"))
                    .disabled(model.busy)
                    .accessibilityIdentifier("subscription.history.refresh")
                }
            }
    }
}

private struct ConversationUsage: View {
    let chat: LiveChatSession
    let openUsage: (() -> Void)?
    @State private var usage: SessionUsage?
    @State private var refreshing = false

    init(chat: LiveChatSession, openUsage: (() -> Void)?) {
        self.chat = chat
        self.openUsage = openUsage
        _usage = State(initialValue: chat.shownUsage)
    }

    var body: some View {
        List {
            if let usage, usage.total != nil || usage.calls != nil || usage.costUsd != nil
                || usage.input != nil || usage.output != nil || usage.prompt != nil {
                Section {
                    UsageFigures(tokens: usage.total, count: usage.calls, cost: usage.costUsd, isChat: true)
                } header: {
                    InkBotSectionLabel { Text("This chat only") }
                }
                let entries = breakdown(usage)
                if !entries.isEmpty {
                    Section {
                        UsageDistribution(rows: entries, total: usage.total.map { Double($0) })
                    } header: {
                        InkBotSectionLabel { Text("Token breakdown") }
                    }
                }
            } else if refreshing {
                Section {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            } else {
                Section {
                    InkBotEmptyStateView(symbol: "chart.bar", title: String(localized: "No usage data yet."), text: nil, placement: .inline)
                        .padding(.vertical, dp(20))
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                NavigationLink {
                    GatewayHistory(client: chat.client)
                        .navigationTitle(String(localized: "All usage statistics"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Text("All usage statistics").foregroundStyle(Color.inkBotTint)
                }
                .accessibilityIdentifier("subscription.usage.all")
                if let openUsage {
                    Button(action: openUsage) {
                        Text("Usage & Limits").foregroundStyle(Color.inkBotTint)
                    }
                }
            }
        }
        .inkBotGroupedPage()
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
        .font(Font.inkBot(.body))
        .refreshable { await refresh() }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: LiveChatSession.turnCompleted)) { event in
            guard let source = event.object as? LiveChatSession, source === chat else { return }
            usage = chat.shownUsage
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.play(.selection)
                    Task { await refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(String(localized: "Refresh"))
                .disabled(refreshing)
                .accessibilityIdentifier("subscription.usage.refresh")
            }
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        usage = chat.shownUsage
        // Never create a runtime, interrupt a turn, or request a model response.
        guard chat.connection == .ready, chat.runtimeSessionId != nil, !chat.isRunning else { return }
        refreshing = true
        defer { refreshing = false }
        await chat.refreshUsage()
        guard !Task.isCancelled else { return }
        usage = chat.shownUsage
    }

    private func breakdown(_ usage: SessionUsage) -> [UsageDistribution.Entry] {
        // prompt counts both cache reads and writes. Never infer a read count
        // from the rounded hit rate, or double count reasoning as extra output.
        var rows: [UsageDistribution.Entry] = []
        if let input = usage.input ?? usage.prompt {
            rows.append(.init(title: String(localized: "Input"), tokens: input))
        }
        if let output = usage.output {
            rows.append(.init(title: String(localized: "Output"), tokens: output))
        }
        if let input = usage.input, let prompt = usage.prompt, prompt > input {
            rows.append(.init(title: String(localized: "Cache"), tokens: prompt - input))
        }
        return rows
    }
}

struct UsageFigures: View {
    let tokens: Int?
    let count: Int?
    let cost: Double?
    var isChat = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: dp(12))) : AnyLayout(HStackLayout(spacing: dp(6)))
        layout {
            figure(String(localized: "Tokens"), UsageFormat.compact(tokens), key: "tokens", exact: tokens?.formatted())
            if !size.isAccessibilitySize { Divider().frame(height: dp(28)) }
            figure(isChat ? String(localized: "Model calls") : String(localized: "Sessions"), UsageFormat.compact(count),
                   key: isChat ? "calls" : "sessions", exact: count?.formatted())
            if !size.isAccessibilitySize { Divider().frame(height: dp(28)) }
            figure(String(localized: "Est. Cost"), UsageFormat.cost(cost), key: "cost")
        }
        .padding(.vertical, dp(8))
    }

    private func figure(_ title: String, _ value: String, key: String, exact: String? = nil) -> some View {
        VStack(spacing: dp(4)) {
            Text(value).font(Font.inkBot(.title3, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color.inkBotLabel)
            Text(title).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(exact ?? value)
        .accessibilityIdentifier("more-usage.tile.\(key)")
    }
}

struct UsageDistribution: View {
    struct Entry {
        let title: String
        let tokens: Int?
        var note: String? = nil
    }

    let rows: [Entry]
    let total: Double?
    @Environment(\.dynamicTypeSize) private var size
    @State private var expanded: String?

    private var base: Double? {
        let known = rows.reduce(0.0) { $0 + Double($1.tokens ?? 0) }
        // A gateway can report a partial list. Don't scale those few models to 100%.
        guard let total, total > 0, known <= total else { return nil }
        return total
    }

    private func tint(_ index: Int) -> Color {
        let palette: [Color] = [.inkBotTint, .inkBotGreen, .inkBotOrange, .inkBotLabel2]
        return palette[index % palette.count]
    }

    var body: some View {
        let denominator = base
        VStack(spacing: dp(12)) {
            if let total = denominator {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(rows.indices, id: \.self) { i in
                            if let tokens = rows[i].tokens, tokens > 0 {
                                tint(i).frame(width: geo.size.width * CGFloat(Double(tokens) / total))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: dp(7))
                .background(Color.inkBotFill3)
                .clipShape(Capsule())
                .accessibilityHidden(true)
            }
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                if let note = row.note, !note.isEmpty {
                    Button {
                        expanded = expanded == row.title ? nil : row.title
                    } label: {
                        VStack(alignment: .leading, spacing: dp(4)) {
                            line(row, index: index, denominator: denominator)
                            if expanded == row.title {
                                Text(note).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: dp(44), alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(note)
                } else {
                    line(row, index: index, denominator: denominator)
                }
            }
        }
        .font(Font.inkBot(.subheadline))
        .padding(.vertical, dp(6))
    }

    private func line(_ row: Entry, index: Int, denominator: Double?) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4))) : AnyLayout(HStackLayout(spacing: dp(8)))
        return layout {
            HStack(spacing: dp(8)) {
                Circle().fill(tint(index)).frame(width: dp(8), height: dp(8))
                Text(row.title).foregroundStyle(Color.inkBotLabel)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
            }
            Text(UsageFormat.compact(row.tokens))
                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).monospacedDigit()
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            if let total = denominator, let tokens = row.tokens {
                Text(Double(tokens) / total, format: .percent.precision(.fractionLength(0...1)))
                    .font(Font.inkBot(.subheadline, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel).fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
