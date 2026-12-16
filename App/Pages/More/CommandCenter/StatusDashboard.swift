// [mac-tools] Status & Maintenance on the Mac, as a dashboard across the window (owner 2026-11-09, the Tools sketch:
// "a dashboard across the window, not Settings cards in a strip"). A headline says how the gateway is, with Restart
// beside it; four tiles give the numbers; the gateway's recent log lines fill the main column and keep themselves
// fresh; the messaging apps, Hermes' update and the maintenance actions are cards down the side. Narrower than
// `StatusDashboard.wideAt` (a page open beside it) the page is the list it was. iPhone and iPad keep the list.

import SwiftUI
import UIKit

@MainActor
enum MacDash {
    /// A card's outline where the card is the page's colour (the Desktop Look, the light iOS look).
    nonisolated static let edge = UIColor { @Sendable traits in
        let desktop = ThemeTable.withSet(generation: traits[ThemeGenerationTrait.self]) { $0.state.desktopLook }
        return desktop || traits.userInterfaceStyle != .dark ? InkBotPalette.separator.resolvedColor(with: traits) : .clear
    }

    /// `page` is about to show beside a whole-window tool: it gets a ✕ that closes it (the tool takes the window back).
    static func closes(_ page: UIViewController) {
        #if targetEnvironment(macCatalyst)
        guard let split = MainTabController.current?.split, split.isDouble else { return }
        let close = UIBarButtonItem(image: UIImage(systemName: "xmark"), primaryAction: UIAction { _ in
            MainTabController.current?.split?.closeDetail(animated: true)
        })
        close.accessibilityLabel = String(localized: "Close")
        close.accessibilityIdentifier = "dash.detail.close"
        page.navigationItem.leftBarButtonItem = close
        #endif
    }
}

/// A dashboard's card: a small grey heading (and what sits at its right), then what it holds.
struct MacDashCard<Trailing: View, Content: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: dp(12)) {
            HStack(spacing: dp(10)) {
                Text(title.uppercased()).font(Font.inkBot(.caption, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing()
            }
            // [Mac AAA 2026-11-16] One header height in every card, whatever sits at its right: Recent Logs' Show All
            // and Open (30–32 pt) made its heading sit 3 pt below Hermes Update's beside it. They now overhang the
            // band evenly instead of growing it.
            .frame(minHeight: InkBotFont.scaled(26))
            content()
        }
        .padding(dp(20))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(uiColor: InkBotPalette.card), in: RoundedRectangle(cornerRadius: InkBotShape.radius(14, .card), style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: InkBotShape.radius(14, .card), style: .continuous).strokeBorder(Color(uiColor: MacDash.edge)) }
    }
}

extension MacDashCard where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

/// A dashboard's number: what it counts, the number large, a line under it.
struct MacDashTile: View {
    var title: String
    var value: String
    var dot: Color? = nil
    var note: String? = nil
    var noteColor: Color = .inkBotLabel2

    var body: some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            Text(title.uppercased()).font(Font.inkBot(.caption, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
            HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                if let dot {
                    // [Mac AAA 2026-11-16] Centred on the number's capitals: on the baseline it read as a full stop (". Running").
                    Circle().fill(dot).frame(width: dp(12), height: dp(12))
                        .alignmentGuide(.firstTextBaseline) { $0.height / 2 + InkBotFont.preferred(.title1).capHeight / 2 }
                        .accessibilityHidden(true)
                }
                Text(value).font(Font.inkBot(.title, weight: .semibold)).foregroundStyle(Color.inkBotLabel).monospacedDigit().lineLimit(2).minimumScaleFactor(0.8)
            }
            Text(note ?? " ").font(Font.inkBot(.footnote)).foregroundStyle(noteColor).lineLimit(1)
        }
        .padding(dp(20))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: InkBotPalette.card), in: RoundedRectangle(cornerRadius: InkBotShape.radius(14, .card), style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: InkBotShape.radius(14, .card), style: .continuous).strokeBorder(Color(uiColor: MacDash.edge)) }
        .accessibilityElement(children: .combine)
    }
}

/// A pop-up button's face on a dashboard: "Show  All ⌃".
struct MacDashPop: View {
    var lead: String?
    var value: String

    var body: some View {
        HStack(spacing: dp(6)) {
            if let lead { Text(lead).foregroundStyle(Color.inkBotLabel2) }
            Text(value).foregroundStyle(Color.inkBotLabel).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(Font.inkBot(.caption2, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
                .padding(.leading, MacPopUpInsets.chevronGap - dp(6))
        }
        .font(Font.inkBot(.subheadline))
        .padding(.leading, MacPopUpInsets.leading).padding(.trailing, MacPopUpInsets.trailing).padding(.vertical, dp(6))   // [popup-room]
        .background(Color(uiColor: MacPush.fill), in: RoundedRectangle(cornerRadius: MacField.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacField.radius, style: .continuous).strokeBorder(Color(uiColor: MacPush.stroke)))
        .contentShape(Rectangle())
    }
}

struct StatusDashboard: View {
    @Bindable var model: CommandCenterModel
    /// The gateway's recent lines, read by the dashboard itself (Recent Logs' own page has its own).
    @State private var logs: CommandCenterLogsModel
    /// The status couldn't be read: its reason stands where the headline and tiles would be.
    var failed: String?

    /// The page is drawn at 77 % on the Mac: about 740 pt of window.
    static let wideAt: CGFloat = MacIdiom.pt(960)

    init(model: CommandCenterModel, failed: String? = nil) {
        self.model = model
        self.failed = failed
        _logs = State(initialValue: CommandCenterLogsModel(api: model.api))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: dp(16)) {
                headline
                if let status = model.status { tiles(status) }
                HStack(alignment: .top, spacing: dp(16)) {
                    logsCard
                    VStack(spacing: dp(16)) {
                        if let status = model.status, !status.platforms.isEmpty { appsCard(status) }
                        if model.status != nil { hermesCard }
                        if !model.readOnly { maintenanceCard }
                    }
                    .frame(width: dp(470))
                }
            }
            // [macpass-tools] Mac full pass 2026-11-14 (round 2): the Tools' one side inset (`MacInset.side`), under the
            // page title's left edge; the dashboards' own 24 put their cards ~19 px in where Files' rows and Star Map
            // stand ~15 px in.
            .padding(.leading, DeviceWord.isMac ? MacInset.side : 24)
            .padding(.trailing, DeviceWord.isMac ? MacInset.side + ScrollBarLane.listTrailing : 24)
            .padding(.top, MacInset.top(otherwise: 18)).padding(.bottom, dp(28))
        }
        .background(Color.inkBotGroupedPage)
        .refreshable { await model.refresh(); await logs.read() }
        .task {
            await logs.read()
            // A dashboard is watched, not pulled: the status and the lines are read again while it is on show.
            while !Task.isCancelled {
                await PowerPolls.wait(.seconds(30), floor: .zero)
                guard !Task.isCancelled, model.online, !model.anyActionBusy else { continue }
                await model.loadStatus()
                await logs.read()
            }
        }
        .onChange(of: model.updateRun?.end) { _, end in if end != nil { model.updateEnded() } }
        .accessibilityIdentifier("command-center.dashboard")
    }

    // MARK: The headline

    private var summary: (words: String, detail: String, color: Color, symbol: String) {
        if let failed { return ("Couldn’t Load Status", failed, .inkBotOrange, "exclamationmark.triangle.fill") }
        guard let status = model.status else { return (String(localized: "Loading…"), "", .inkBotLabel2, "circle.dotted") }
        if !model.online { return (String(localized: "Not Connected"), MorePages.offlineFooter, .inkBotLabel2, "wifi.slash") }
        if status.gatewayRunning == false {
            return ("Messaging Is Stopped", "Bots can’t answer in their chat apps until it runs again.", .inkBotRed, "xmark.octagon.fill")
        }
        let down = status.platforms.filter(\.isDown)
        if !down.isEmpty {
            let names = down.map(\.name).formatted(.list(type: .and))
            return (down.count == 1 ? "1 App Needs Attention" : "\(down.count) Apps Need Attention", "\(names) can’t connect.", .inkBotOrange,
                    "exclamationmark.triangle.fill")
        }
        // [Mac AAA 2026-11-16] "…and its messaging apps are up" beside a Messaging Apps tile reading None.
        return (String(localized: "Everything Is Running"), status.platforms.isEmpty ? String(localized: "The gateway is up.") : String(localized: "The gateway and its messaging apps are up."),
                .green, "checkmark.circle.fill")
    }

    private var headline: some View {
        let summary = summary
        return HStack(alignment: .center, spacing: dp(14)) {
            Image(systemName: summary.symbol).font(Font.inkBot(.largeTitle)).foregroundStyle(summary.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(summary.words).font(Font.inkBot(.title2, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel)
                    .accessibilityAddTraits(.isHeader)
                if !summary.detail.isEmpty {
                    Text(summary.detail).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(2)
                }
                if model.statusRefreshFailed {
                    Text("Couldn’t refresh. Showing the last status.").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotOrange)
                        .accessibilityIdentifier("command-center.refresh-failed")
                }
            }
            Spacer(minLength: 12)
            if failed != nil {
                Button("Try Again") { model.retryStatus() }.inkBotMacBordered().fixedSize()
                    .accessibilityIdentifier("more.page.retry")
            }
            if !model.readOnly {
                // [macpass-tools] Mac full pass 2026-11-14 (round 3): a finished restart's words stand BESIDE the button,
                // not in its place; "Gateway Restarted" took the button away until the page was opened again.
                if !model.restart.isBusy {
                    if model.restart.phase != .idle { GatewayRestartProgress(run: model.restart).frame(maxWidth: dp(360), alignment: .trailing) }
                    Button("Restart Gateway…") { model.askRestart() }
                        .inkBotMacBordered().fixedSize()
                        .disabled(!model.canStartAction)
                        .help("Restarting stops replies for a moment.")
                        .accessibilityIdentifier("command-center.restart")
                } else {
                    GatewayRestartProgress(run: model.restart)
                }
            }
        }
        .padding(.vertical, dp(4))
    }

    // MARK: The tiles

    private func tiles(_ status: GatewayStatusReport) -> some View {
        let up = status.platforms.filter(\.isUp).count
        let down = status.platforms.filter(\.isDown).count
        let check = model.update
        let updateNote: (String, Color) = check.map { check in
            check.updateAvailable ? (CommandCenterSystem.updateWords(check), Color.inkBotTint) : (check.words, Color.inkBotLabel2)
        } ?? (model.updateChecked ? String(localized: "Couldn’t check for updates") : String(localized: "Checking for updates…"), Color.inkBotLabel2)
        return HStack(spacing: dp(16)) {
            MacDashTile(title: String(localized: "Messaging"), value: status.gatewayWords,
                        dot: status.gatewayRunning.map { $0 ? .green : Color.inkBotRed }, note: String(localized: "The gateway’s chat-app service"))
                .accessibilityIdentifier("command-center.gateway")
            MacDashTile(title: "Hermes", value: status.version ?? "—", note: updateNote.0, noteColor: updateNote.1)
                .accessibilityIdentifier("command-center.version")
            MacDashTile(title: String(localized: "Active Sessions"), value: status.sessionsWords, note: String(localized: "Chats running right now"))
                .accessibilityIdentifier("command-center.sessions")
            MacDashTile(title: String(localized: "Messaging Apps"), value: status.platforms.isEmpty ? "None" : "\(up) of \(status.platforms.count)",
                        note: status.platforms.isEmpty ? String(localized: "Set up in Messaging") : down > 0 ? "\(down) with an error" : "connected",
                        noteColor: down > 0 ? .inkBotRed : .inkBotLabel2)
        }
    }

    // MARK: Recent logs

    private var logsCard: some View {
        MacDashCard(title: String(localized: "Recent Logs")) {
            if logs.busy, logs.load != .loading { ProgressView().controlSize(.small) }   // [Mac AAA 2026-11-16] one spinner while loading
            Menu {
                Picker("Show", selection: $logs.level) {
                    ForEach(LogLevelFilter.allCases) { Text($0.title).tag($0) }
                }
                // [macpass-tools] Round 3: the choices in the menu itself; a menu Picker is a one-item "Show ›" submenu.
                .pickerStyle(.inline)
            } label: { MacDashPop(lead: String(localized: "Show"), value: logs.level.title) }
            .buttonStyle(.plain).fixedSize()
            .accessibilityIdentifier("command-center.logs.level")
            Button("Open") { model.openLogs() }
                .inkBotMacBordered().fixedSize()
                .help("The last 200 lines on their own page, with Share")
                .accessibilityIdentifier("command-center.logs")
        } content: {
            Group {
                switch logs.load {
                // [Mac AAA 2026-11-16] With no lines the card keeps its height (no jump when they come), and its one
                // sentence stands in the middle of the well, as the page's other empty states do, not alone in the
                // top-left corner of a 560 pt box.
                case .loading:
                    logsNote(symbol: nil, Text("Reading the gateway’s log…"))
                case .failed(let reason):
                    logsNote(symbol: "exclamationmark.triangle", Text(reason)) {
                        Button("Try Again") { logs.retry() }.inkBotMacBordered().fixedSize()
                    }
                case .ready where logs.lines.isEmpty:
                    logsNote(symbol: "doc.plaintext", Text(logs.emptyText))
                        .accessibilityIdentifier("command-center.logs.empty")
                case .ready:
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if logs.refreshFailed {
                                Text(logs.refreshFailedText).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotOrange).padding(.bottom, dp(6))
                            }
                            ForEach(Array(logs.lines.prefix(120).enumerated()), id: \.offset) { index, line in
                                logLine(line).accessibilityIdentifier("command-center.logs.line.\(index)")
                            }
                        }
                        .padding(.top, dp(12)).padding(.bottom, dp(12))
                        .padding(.leading, dp(12)).padding(.trailing, 12 + ScrollBarLane.listTrailing)
                    }
                    .background(Color(uiColor: InkBotPalette.groupedPage).opacity(0.56), in: RoundedRectangle(cornerRadius: InkBotShape.radius(8, .card), style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, minHeight: dp(560), maxHeight: dp(560), alignment: .topLeading)
        }
    }

    /// The logs well with no lines: a quiet mark and a sentence (and a button) in its middle.
    private func logsNote<Extra: View>(symbol: String?, _ words: Text, @ViewBuilder extra: () -> Extra = { EmptyView() }) -> some View {
        VStack(spacing: dp(10)) {
            if let symbol {
                Image(systemName: symbol).font(Font.inkBot(.title2)).foregroundStyle(Color.inkBotLabel3).accessibilityHidden(true)
            } else {
                ProgressView().controlSize(.small)
            }
            words.font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).multilineTextAlignment(.center)
            extra()
        }
        .padding(dp(24))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: InkBotPalette.groupedPage).opacity(0.56), in: RoundedRectangle(cornerRadius: InkBotShape.radius(8, .card), style: .continuous))
    }

    private func logLine(_ line: String) -> some View {
        let level = LogLines.level(of: line)
        return Text(line.isEmpty ? " " : line)
            .font(Font.inkBotSystem(.caption, design: .monospaced))
            .foregroundStyle(level == .error ? Color.inkBotRed : (level == .warning ? Color.inkBotOrange : Color.inkBotLabel))
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, dp(4))
            .contentShape(Rectangle())
            .contextMenu {
                Button {
                    UIPasteboard.general.string = line
                    PagesHaptics.success()
                } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
    }

    // MARK: The side cards

    private func appsCard(_ status: GatewayStatusReport) -> some View {
        MacDashCard(title: String(localized: "Messaging Apps")) {
            if model.canOpenMessaging {
                Button("Messaging") { model.openMessaging() }.inkBotMacBordered().fixedSize()
                    .accessibilityIdentifier("command-center.messaging")
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(status.platforms.enumerated()), id: \.element.id) { index, platform in
                    if index > 0 { InkBotHairline() }
                    let fix = (platform.isDown || !platform.isUp) && model.canOpenMessaging
                    Button { if fix { model.openMessaging() } } label: {
                        VStack(alignment: .leading, spacing: dp(4)) {
                            HStack(spacing: dp(10)) {
                                Text(platform.name).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                                Spacer(minLength: 8)
                                MoreStatusLine(text: platform.words, color: platform.isUp ? .green : (platform.isDown ? Color.inkBotRed : Color.inkBotLabel2))
                                if fix { SettingsChevron() }
                            }
                            if let error = platform.error {
                                Text(error).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotRed).fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .padding(.vertical, dp(10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(fix)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(fix ? String(localized: "Opens Messaging") : "")
                    .accessibilityIdentifier("command-center.platform.\(platform.id)")
                }
                Text("For the whole gateway, all bots together.").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, dp(8))
            }
        }
    }

    private var hermesCard: some View {
        let check = model.update
        let canUpdate = !model.readOnly && check?.updateAvailable == true
        let recheck = (check == nil || check?.couldNotCheck == true) && model.updateChecked
        return MacDashCard(title: String(localized: "Hermes Update")) {
            VStack(alignment: .leading, spacing: dp(8)) {
                if let run = model.updateRun {
                    HermesUpdateRow(run: run).buttonStyle(.plain)
                } else {
                    HStack(spacing: dp(12)) {
                        VStack(alignment: .leading, spacing: dp(2)) {
                            Text(check.map(CommandCenterSystem.updateWords) ?? (model.updateChecked ? String(localized: "Couldn’t Check") : String(localized: "Checking…")))
                                .font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                            Text(model.status?.versionWords ?? "").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("command-center.update")
                        if canUpdate {
                            Button("Update Hermes…") { model.askUpdate() }
                                .inkBotMacBordered().fixedSize()
                                .disabled(!model.canStartAction)
                                .accessibilityIdentifier("command-center.update.start")
                        } else if recheck {
                            Button("Check Again") { model.retryUpdateCheck() }
                                .inkBotMacBordered().fixedSize()
                                .disabled(!model.online)
                                .accessibilityIdentifier("command-center.update.retry")
                        }
                    }
                }
                if let check, !check.canUpdateNow || model.readOnly, check.behind != 0, let message = check.message, model.updateRun == nil {
                    Text(message).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var maintenanceCard: some View {
        MacDashCard(title: String(localized: "Maintenance")) {
            VStack(spacing: 0) {
                ForEach(Array(MaintenanceAction.allCases.enumerated()), id: \.element.id) { index, action in
                    if index > 0 { InkBotHairline() }
                    HStack(spacing: dp(12)) {
                        VStack(alignment: .leading, spacing: dp(2)) {
                            Text(action.title).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                            Text(action.detail).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if model.maintenance.isBusy, model.maintenanceAction == action {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Run") { model.run(action) }
                                .inkBotMacBordered().fixedSize()
                                .disabled(!model.canStartMaintenance)
                                .accessibilityLabel(action.title)
                                .accessibilityIdentifier("command-center.maintenance.\(action.rawValue)")
                        }
                    }
                    .padding(.vertical, dp(10))
                }
                if let action = model.maintenanceAction, let words = ActionWords.maintenance(model.maintenance.phase) {
                    InkBotHairline()
                    Button { model.openMaintenanceOutput() } label: {
                        HStack(spacing: dp(8)) {
                            Image(systemName: words.isBusy ? "hourglass" : words.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(words.isBusy ? Color.inkBotLabel2 : words.isError ? Color.inkBotOrange : Color.green)
                            Text("\(action.outputTitle) Output").font(Font.inkBot(.body)).foregroundStyle(Color.inkBotTint)
                            Spacer(minLength: 8)
                            Text(words.text).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
                            SettingsChevron()
                        }
                        .padding(.vertical, dp(10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("command-center.maintenance.output")
                }
                Text(model.online ? String(localized: "These run on \(HostWord.phrase). Nothing is sent anywhere else.") : MorePages.offlineFooter)
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, dp(8))
            }
        }
    }
}
