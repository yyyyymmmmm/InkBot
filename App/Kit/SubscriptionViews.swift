// The chat button and the drawer use the same ring. A missing reading never looks like an empty plan.
import SwiftUI
import UIKit

private enum SubscriptionDisplay {
    static func tone(_ left: Double, stale: Bool) -> InkBotTone {
        if stale { return .neutral }
        if left <= 0 { return .danger }
        return left <= 0.2 ? .warning : .accent
    }

    static func amount(_ gauge: UsageGauge, compact: Bool = false) -> String {
        if gauge.left <= 0 { return String(localized: "Used up") }
        let percent = gauge.left < 0.005 ? "<1%" : UsageLimitsModel.percent(gauge.left)
        return compact ? percent : String(localized: "\(percent) left")
    }
}

struct SubscriptionRing: View {
    let account: SubscriptionAccount
    let size: CGFloat
    let stale: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        let _ = Theme.touch()
        let traits = UITraitCollection {
            $0.userInterfaceStyle = scheme == .dark ? .dark : .light
            $0.displayScale = scale
        }
        Image(uiImage: Self.image(account: account, size: size, stale: stale, traits: traits))
            .frame(width: size, height: size)
            .accessibilityLabel(Self.accessibilityText(account, stale: stale))
    }

    static func accessibilityText(_ account: SubscriptionAccount, stale: Bool) -> String {
        var words = [account.title, account.subtitle]
        if stale { words.append(String(localized: "Last known quota")) }
        if let gauge = account.tightest {
            words += [gauge.title, SubscriptionDisplay.amount(gauge)]
        } else {
            words.append(String(localized: "Quota unavailable"))
        }
        return words.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func image(account: SubscriptionAccount, size: CGFloat, stale: Bool, traits: UITraitCollection) -> UIImage {
        let side = size * 0.56
        let mark = ProviderLogo.image(provider: account.provider, size: side, traits: traits)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(2, traits.displayScale)
        let canvas = CGSize(width: size, height: size)
        return UIGraphicsImageRenderer(size: canvas, format: format).image { renderer in
            let inset = (size - side) / 2
            mark.draw(in: CGRect(x: inset, y: inset, width: side, height: side))
            guard let gauge = account.tightest else { return }
            let ink = SubscriptionDisplay.tone(gauge.left, stale: stale).uiColor.resolvedColor(with: traits)
            let context = renderer.cgContext
            let stroke = size * 0.083
            context.setLineWidth(stroke)
            context.setLineCap(.round)
            context.setStrokeColor(InkBotPalette.fill3.resolvedColor(with: traits).cgColor)
            context.strokeEllipse(in: CGRect(origin: .zero, size: canvas).insetBy(dx: stroke / 2, dy: stroke / 2))
            if gauge.left > 0 {
                context.setStrokeColor(ink.cgColor)
                context.addArc(center: CGPoint(x: size / 2, y: size / 2), radius: (size - stroke) / 2,
                               startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi * CGFloat(min(1, gauge.left)),
                               clockwise: false)
                context.strokePath()
            }
            if stale || gauge.left <= 0 {
                let badge = CGRect(x: size * 0.59, y: size * 0.59, width: size * 0.41, height: size * 0.41)
                let glyph = stale ? "clock.fill" : "exclamationmark.circle.fill"
                context.setFillColor(InkBotPalette.card.resolvedColor(with: traits).cgColor)
                context.fillEllipse(in: badge.insetBy(dx: -0.5, dy: -0.5))
                UIImage(systemName: glyph)?.withTintColor(ink, renderingMode: .alwaysOriginal).draw(in: badge)
            }
        }.withRenderingMode(.alwaysOriginal)
    }
}

struct SubscriptionPair: View {
    let accounts: [SubscriptionAccount]
    let stale: Bool

    var body: some View {
        let featured = SubscriptionAccount.featured(accounts)
        let more = accounts.count - featured.count
        HStack(spacing: 5) {
            HStack(spacing: -4) {
                ForEach(featured) { account in
                    SubscriptionRing(account: account, size: 26, stale: stale)
                        .background(Circle().fill(Color(uiColor: InkBotPalette.drawer)).padding(-1))
                        .zIndex(account.id == featured.first?.id ? 1 : 0)
                }
            }
            if more > 0 {
                Text(verbatim: "+\(more)")
                    .font(.inkBot(.caption, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(accounts, stale: stale))
    }

    static func accessibilityText(_ accounts: [SubscriptionAccount], stale: Bool) -> String {
        let featured = SubscriptionAccount.featured(accounts)
        var words = featured.map { SubscriptionRing.accessibilityText($0, stale: stale) }
        let more = accounts.count - featured.count
        if more > 0 { words.append(String(localized: "\(more) more")) }
        return words.joined(separator: ", ")
    }
}

// UIKit sheets need a real dismissal completion before opening the existing usage dashboard.
private final class SubscriptionPresentation {
    weak var host: UIViewController?
    private var quotaDetent: UISheetPresentationController.Detent.Identifier?

    func showUsage(_ active: Bool) {
        guard let sheet = host?.sheetPresentationController else { return }
        let destination: UISheetPresentationController.Detent.Identifier
        if active {
            quotaDetent = sheet.selectedDetentIdentifier ?? .medium
            destination = .large
        } else {
            guard let quotaDetent else { return }
            destination = quotaDetent
        }
        guard sheet.selectedDetentIdentifier != destination else { return }
        if InkBotMotion.reduced { sheet.selectedDetentIdentifier = destination }
        else { sheet.animateChanges { sheet.selectedDetentIdentifier = destination } }
    }
}

struct SubscriptionSheet: View {
    let store: SubscriptionStore
    let openUsage: (() -> Void)?
    private let presentation = SubscriptionPresentation()
    @Environment(\.dismiss) private var dismiss
    @State private var showingUsage = false
    @State private var loaded = false
    @State private var openAfterDismiss = false

    init(store: SubscriptionStore, openUsage: (() -> Void)?, showUsage: Bool = false) {
        self.store = store
        self.openUsage = openUsage
        _showingUsage = State(initialValue: showUsage)
    }

    static func make(store: SubscriptionStore, openUsage: (() -> Void)?, showUsage: Bool = false) -> UIViewController {
        let view = SubscriptionSheet(store: store, openUsage: openUsage, showUsage: showUsage)
        let host = UIHostingController(rootView: InkBotScaledRoot(view))
        view.presentation.host = host
        host.modalPresentationStyle = .pageSheet
        host.view.backgroundColor = .clear
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            if showUsage || store.accounts.count > 3 { sheet.selectedDetentIdentifier = .large }
            sheet.prefersGrabberVisible = true
            sheet.inkBotPreferLargeAtAccessibilitySizes()
            sheet.inkBotGlassPage()
        }
        return host
    }

    private var usageTitle: String {
        store.isChat ? String(localized: "Chat usage") : String(localized: "inkbot.drawer.usage", defaultValue: "Usage Statistics")
    }

    private var usageOnly: Bool {
        store.accounts.isEmpty && (showingUsage || (loaded && store.errorText == nil))
    }

    private var usageAction: (() -> Void)? {
        guard let openUsage else { return nil }
        return {
            if let host = presentation.host {
                host.dismiss(animated: !InkBotMotion.reduced, completion: openUsage)
            } else {
                openAfterDismiss = true
                dismiss()
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if showingUsage || usageOnly {
                    SubscriptionUsageContent(store: store, openUsage: usageAction)
                } else {
                    overview
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if usageOnly {
                        Text(usageTitle).font(.inkBot(.headline))
                    } else {
                        InkBotSegmentedPicker(String(localized: "Usage & Limits"),
                                              options: [(String(localized: "Subscription quota"), false), (usageTitle, true)],
                                              selection: $showingUsage)
                            .frame(maxWidth: 248)
                            .accessibilityIdentifier("subscriptions.tabs")
                    }
                }
                if !showingUsage && !usageOnly {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            Haptics.play(.selection)
                            Task { await store.refresh() }
                        } label: {
                            if store.refreshing { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise") }
                        }
                        .accessibilityLabel(String(localized: "Refresh"))
                        .accessibilityIdentifier("subscriptions.refresh")
                        .disabled(store.refreshing || store.switching)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { closeButton }
            }
            .navigationDestination(for: SubscriptionSelection.self) { choice in
                SubscriptionDetail(store: store, accountID: choice.id, close: { dismiss() })
                    .navigationTitle(String(localized: "Subscription details"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { closeButton } }
            }
        }
        .interactiveDismissDisabled(store.switching)
        .inkBotGlassSheetPage()
        .onChange(of: showingUsage || usageOnly) { _, active in presentation.showUsage(active) }
        .task {
            await store.opened()
            loaded = true
        }
        .onDisappear {
            if openAfterDismiss { openAfterDismiss = false; openUsage?() }
        }
    }

    private var closeButton: some View {
        Button(role: .close, action: { dismiss() })
            .disabled(store.switching)
            .accessibilityIdentifier("subscriptions.close")
    }

    private var overview: some View {
        let active = store.accounts.first(where: \.isCurrent)
        let others = store.accounts.filter { $0.id != active?.id }
        return List {
            if store.accounts.isEmpty {
                Section {
                    if store.refreshing || !loaded {
                        ProgressView().frame(maxWidth: .infinity, minHeight: dp(84))
                    } else {
                        InkBotEmptyStateView(symbol: "chart.pie", title: String(localized: "Quota unavailable"),
                                             text: store.errorText, placement: .row)
                    }
                }.inkBotSheetRows()
            } else {
                SubscriptionStatus(store: store)
                if let active {
                    Section { SubscriptionAllowance(account: active, isChat: store.isChat, stale: store.stale) }
                        .inkBotSheetRows()
                }
                if !others.isEmpty {
                    Section {
                        ForEach(others) { account in
                            NavigationLink(value: SubscriptionSelection(id: account.id)) {
                                SubscriptionSummary(account: account, stale: store.stale)
                            }
                            .accessibilityIdentifier("subscriptions.account")
                        }
                    } header: {
                        if active != nil {
                            HStack {
                                Text("Other subscriptions")
                                Spacer()
                                Text(others.count.formatted()).monospacedDigit()
                            }.textCase(nil)
                        }
                    }
                    .inkBotSheetRows()
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, dp(8), for: .scrollContent)
        .listSectionSpacing(dp(14))
        .inkBotGroupedPage()
        .accessibilityIdentifier("subscriptions.overview")
    }
}

private struct SubscriptionSelection: Hashable { let id: String }

private struct SubscriptionStatus: View {
    let store: SubscriptionStore

    @ViewBuilder var body: some View {
        if let error = store.errorText {
            Text(error)
                .font(.inkBot(.footnote))
                .foregroundStyle(Color.inkBotLabel2)
                .accessibilityIdentifier("subscriptions.error")
        } else if store.stale {
            Label {
                if let updated = store.updatedAt {
                    Text(String(localized: "Last known quota") + " · " + UsageLimitsModel.clock(updated, now: Date()))
                } else {
                    Text("Last known quota")
                }
            } icon: {
                Image(systemName: "clock")
            }
            .font(.inkBot(.footnote))
            .foregroundStyle(Color.inkBotLabel2)
        }
    }
}

private struct SubscriptionIdentity: View {
    let account: SubscriptionAccount

    var body: some View {
        HStack(spacing: dp(10)) {
            ProviderLogoView(provider: account.provider, size: dp(26))
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(account.title)
                    .font(.inkBot(.body, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                if !account.subtitle.isEmpty {
                    Text(account.subtitle)
                        .font(.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SubscriptionSummary: View {
    let account: SubscriptionAccount
    let stale: Bool

    var body: some View {
        HStack(spacing: dp(10)) {
            SubscriptionIdentity(account: account)
            Spacer(minLength: 0)
            if let gauge = account.tightest {
                VStack(alignment: .trailing, spacing: dp(2)) {
                    Text(SubscriptionDisplay.amount(gauge, compact: true))
                        .font(.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(SubscriptionDisplay.tone(gauge.left, stale: stale).foregroundColor)
                        .monospacedDigit()
                    Text(gauge.title)
                        .font(.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .multilineTextAlignment(.trailing)
                }
            } else if account.gauges.isEmpty {
                Text("Quota unavailable")
                    .font(.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: dp(44))
        .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionAllowance: View {
    let account: SubscriptionAccount
    let isChat: Bool
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: dp(14)) {
            HStack(spacing: dp(10)) {
                SubscriptionIdentity(account: account)
                Spacer(minLength: 0)
                if account.isCurrent {
                    Text(isChat ? String(localized: "For this chat") : String(localized: "New chat default"))
                        .font(.inkBot(.footnote, weight: .medium))
                        .foregroundStyle(Color.inkBotTintText)
                        .multilineTextAlignment(.trailing)
                }
            }
            .accessibilityElement(children: .combine)
            if account.gauges.isEmpty {
                Text("Quota unavailable")
                    .foregroundStyle(Color.inkBotLabel2)
                    .font(.inkBot(.subheadline))
                if account.provider == "xai-oauth", let url = URL(string: "https://grok.com/dashboard") {
                    Link(destination: url) {
                        Label("View on Grok", systemImage: "arrow.up.right")
                            .font(.inkBot(.subheadline, weight: .medium))
                            .frame(minHeight: dp(44))
                    }
                    .foregroundStyle(Color.inkBotTintText)
                    .buttonStyle(.plain)
                }
            }
            ForEach(account.gauges) { gauge in
                meter(gauge)
            }
        }
        .padding(.vertical, dp(5))
        .accessibilityIdentifier("subscriptions.allowance")
    }

    private func meter(_ gauge: UsageGauge) -> some View {
        let color = SubscriptionDisplay.tone(gauge.left, stale: stale).foregroundColor
        return VStack(alignment: .leading, spacing: dp(2)) {
            HStack(alignment: .firstTextBaseline) {
                Text(gauge.title).font(.inkBot(.subheadline))
                Spacer(minLength: dp(6))
                Text(SubscriptionDisplay.amount(gauge))
                    .font(.inkBot(.subheadline, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .layoutPriority(1)
            }
            UsageBar(left: gauge.left, elapsed: nil, height: dp(6), tint: color)
                .animation(InkBotMotion.swiftUI(.smooth(duration: 0.28)), value: gauge.left)
            if let reset = gauge.resetsAt, reset > Date() {
                Text(String(localized: "Resets \(UsageLimitsModel.clock(reset, now: Date()))"))
                    .font(.inkBot(.caption))
                    .foregroundStyle(Color.inkBotLabel2)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionDetail: View {
    let store: SubscriptionStore
    let accountID: String
    let close: () -> Void
    @State private var selectedModel = ""

    private var actionTitle: String {
        store.isChat ? String(localized: "Use this account") : String(localized: "Set as default for new chats")
    }

    var body: some View {
        List {
            SubscriptionStatus(store: store)
            if let account = store.accounts.first(where: { $0.id == accountID }) {
                Section {
                    SubscriptionAllowance(account: account, isChat: store.isChat, stale: store.stale)
                }.inkBotSheetRows()
                if !account.isCurrent {
                    controls(for: account)
                }
            } else {
                Text("Quota unavailable").foregroundStyle(Color.inkBotLabel2)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, dp(8), for: .scrollContent)
        .listSectionSpacing(dp(14))
        .inkBotGroupedPage()
        .navigationBarBackButtonHidden(store.switching)
        .alert(actionTitle, isPresented: Binding(get: { store.requestConfirmation != nil }, set: { _ in })) {
            Button("Cancel", role: .cancel) { store.cancelConfirmation() }
            Button("Confirm") {
                Task {
                    if await store.confirmSelection() { finish() }
                }
            }
        } message: {
            Text(store.requestConfirmation ?? "")
        }
    }

    @ViewBuilder private func controls(for account: SubscriptionAccount) -> some View {
        let canSwitch = store.canSwitch(account)
        let choices = store.models(for: account)
        let needsModel = !choices.isEmpty
        let valid = !needsModel || choices.contains(selectedModel)
        let hint = store.switchHint(account)
        if canSwitch || store.switching {
            if needsModel {
                Section {
                    Picker(String(localized: "Model"), selection: $selectedModel) {
                        Text("Choose Model").tag("")
                        ForEach(choices, id: \.self) { model in
                            Text(verbatim: model).tag(model)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(store.switching)
                    .accessibilityIdentifier("subscriptions.model")
                }.inkBotSheetRows()
            }
            Section {
                if let hint, !hint.isEmpty {
                    Text(hint)
                        .font(.inkBot(.footnote))
                        .foregroundStyle(Color(uiColor: InkBotPalette.glassInk2))
                        .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
                        .listRowSeparator(.hidden)
                }
                Button {
                    guard valid, !store.switching else { return }
                    let model = needsModel ? selectedModel : nil
                    Haptics.play(.selection)
                    Task {
                        if await store.select(account, model: model) { finish() }
                    }
                } label: {
                    HStack {
                        if store.switching { ProgressView().controlSize(.small) }
                        Text(store.switching ? String(localized: "Switching…") : actionTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .inkBotButton(.primary, size: .large)
                .disabled(!valid || store.refreshing || store.switching)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("subscriptions.select")
            }
            .listRowBackground(Color.clear)
        } else if let hint, !hint.isEmpty {
            Section {
                Text(hint)
                    .font(.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
            }.inkBotSheetRows()
        }
    }

    private func finish() {
        Haptics.play(.success)
        close()
    }
}
