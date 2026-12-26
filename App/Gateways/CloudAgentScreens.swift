// One Hermes Cloud agent's pages, pushed over Your Agents (CloudGatewayScreens.swift): the agent's own page (what it
// costs, power, settings, details, delete), Change Size, Variables and Delete Agent. What each control does, and the
// watching after it, is in CloudAgentControls.swift; confirmations are the system's alerts, asked for by the model.

import SwiftUI

extension CloudCopy {
    /// The dot beside an agent's status.
    static func statusColor(_ agent: CloudAgent) -> Color {
        if agent.isFailed { return Color.inkBotRed }
        if agent.isSleeping { return Color.inkBotTint }
        if agent.isReady { return Color.green }
        if agent.isStopped { return Color.inkBotLabel3 }
        return Color.inkBotOrange
    }

    /// "Running · Pro · Virginia, US".
    static func statusLine(_ agent: CloudAgent) -> String {
        var parts = [statusWord(agent)]
        if !agent.size.isEmpty { parts.append(sizeWord(agent.size)) }
        if !agent.region.isEmpty { parts.append(regionWord(agent.region)) }
        return parts.joined(separator: " · ")
    }
}

/// The same actions as the agent's page, for its row's ⋯ button and its context menu.
struct CloudAgentActions: View {
    var model: CloudGatewayModel
    var agent: CloudAgent

    var body: some View {
        let busy = model.busy[agent.id] != nil
        let up = agent.isReady || agent.isRunning || agent.isSleeping
        Group {
            if agent.isStopped, !agent.isSleeping, model.can(.start) {
                Button(CloudCopy.startWord, systemImage: "play.fill") { model.startOnly(agent) }
            } else if up, model.can(.stop) {
                Button(CloudCopy.stopWord + "…", systemImage: "stop.fill") { model.askStop(agent) }
            }
            if up, model.can(.restart) {
                Button(CloudCopy.restartWord + "…", systemImage: "arrow.clockwise") { model.askRestart(agent) }
            }
            Section {
                if model.can(.rename) { Button(CloudCopy.renameWord + "…", systemImage: "pencil") { model.askRename(agent) } }
                if model.can(.resize) { Button(CloudCopy.changeSize + "…", systemImage: "memorychip") { model.onRoute?(.resize(agent.id)) } }
                if model.can(.updateImage) { Button(CloudCopy.updateWord + "…", systemImage: "arrow.down.circle") { model.askUpdate(agent) } }
            }
            Section {
                Button(CloudCopy.details, systemImage: "info.circle") { model.open(agent) }
                if model.can(.destroy) {
                    Button(CloudCopy.deleteTitle + "…", systemImage: "trash", role: .destructive) { model.onRoute?(.delete(agent.id)) }
                }
            }
        }
        .disabled(busy)
    }
}

/// The ⋯ beside an agent's Connect button.
struct CloudAgentMenu: View {
    var model: CloudGatewayModel
    var agent: CloudAgent
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = dp(30)

    var body: some View {
        Menu {
            CloudAgentActions(model: model, agent: agent)
        } label: {
            Image(systemName: "ellipsis")
                .font(Font.inkBot(.body, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
                .frame(width: min(side, 44), height: min(side, 44))
                // [ui-sizing] A 44 pt touch around the drawn ⋯ (it was 30 pt at the default size).
                .contentShape(Rectangle().inset(by: -max(0, 44 - min(side, 44)) / 2))
        }
        .inkBotIconLabel(CloudCopy.moreWord)
        .accessibilityIdentifier("cloud-agent-more-\(agent.name)")
    }
}

// MARK: - The agent's page

struct CloudAgentPage: View {
    @Bindable var model: CloudGatewayModel
    let id: String
    /// False when pushed from Settings › Gateways: a tap on the gateway's row switches to it there.
    var connectable = true

    var body: some View {
        ZStack {
            Color.inkBotGroupedPage.ignoresSafeArea()
            if let agent = model.agent(id) {
                CloudAgentDetail(model: model, agent: agent, connectable: connectable)
            }
        }
        .accessibilityIdentifier("cloud-agent-page")
    }
}

private struct CloudAgentDetail: View {
    @Bindable var model: CloudGatewayModel
    var agent: CloudAgent
    var connectable = true

    var body: some View {
        let busy = model.busy[agent.id]
        let up = agent.isReady || agent.isRunning || agent.isSleeping
        let size = CloudPrices.size(agent.size)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CloudAgentHeader(agent: agent, busy: busy, failure: model.actionFailure[agent.id])
                    .padding(.bottom, dp(28))

                // [cloud-desktop] The agent's own Hermes Desktop (Hermes 0.23's Webapp), inside the app.
                let webapp = model.webappStatus[agent.id]
                if up, !agent.isFailed, CloudDesktopWeb.address(agent.dashboardURL, webapp: webapp) != nil {
                    let webappBlocked = webapp?.state == .notAvailable
                    CloudActionRow(symbol: "macwindow", tint: webappBlocked ? Color.inkBotLabel2 : Color.inkBotTint,
                                   title: CloudDesktopWeb.menuTitle,
                                   detail: webapp?.rowDetail ?? CloudDesktopWeb.rowDetail,
                                   id: "cloud-agent.desktop") { model.onRoute?(.desktop(agent.id)) }
                        .cloudCard()
                        .disabled(busy != nil || webappBlocked)
                        .padding(.bottom, dp(24))
                }

                CloudLabel(text: CloudCopy.cost)
                CloudCostCard(agent: agent, spend: model.spend[agent.id], up: up)

                CloudLabel(text: CloudCopy.power).padding(.top, dp(24))
                VStack(spacing: 0) {
                    if agent.isStopped, !agent.isSleeping {
                        CloudActionRow(symbol: "play.fill", tint: Color.green, title: CloudCopy.startWord, detail: CloudCopy.startDetail(size),
                                       id: "cloud-agent.start") { model.startOnly(agent) }
                            .disabled(!model.can(.start))
                    } else {
                        CloudActionRow(symbol: "stop.fill", tint: Color.inkBotOrange, title: CloudCopy.stopWord, detail: CloudCopy.stopDetail(size),
                                       id: "cloud-agent.stop") { model.askStop(agent) }
                            .disabled(!model.can(.stop) || agent.isFailed)
                    }
                    if up, model.can(.restart) {
                        SettingsHairline().padding(.leading, dp(64))
                        CloudActionRow(symbol: "arrow.clockwise", tint: Color.inkBotTint, title: CloudCopy.restartWord, detail: CloudCopy.restartDetail,
                                       id: "cloud-agent.restart") { model.askRestart(agent) }
                    }
                    if model.can(.updateImage) {
                        SettingsHairline().padding(.leading, dp(64))
                        CloudActionRow(symbol: "arrow.down", tint: Color.inkBotTint, title: CloudCopy.updateWord, detail: CloudCopy.updateDetail(agent),
                                       id: "cloud-agent.update") { model.askUpdate(agent) }
                    }
                }
                .cloudCard()
                .disabled(busy != nil)

                CloudLabel(text: CloudCopy.settingsLabel).padding(.top, dp(24))
                VStack(spacing: 0) {
                    Button { model.askRename(agent) } label: {
                        CloudValueLabel(title: CloudCopy.name, value: agent.name)
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .disabled(!model.can(.rename))
                    .accessibilityIdentifier("cloud-agent.rename")
                    SettingsHairline().padding(.leading, dp(16))
                    Button { model.onRoute?(.resize(agent.id)) } label: {
                        CloudValueLabel(title: CloudCopy.size, value: sizeValue, chevron: true)
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .disabled(!model.can(.resize) || agent.canResize == false)
                    .accessibilityIdentifier("cloud-agent.size")
                    if let screen = CloudScreen.included(memoryMB: agent.memoryMB) {
                        SettingsHairline().padding(.leading, dp(16))
                        CloudValueLabel(title: CloudCopy.screen, value: CloudCopy.screenValue(screen))
                            .accessibilityIdentifier("cloud-agent.screen")
                    }
                    SettingsHairline().padding(.leading, dp(16))
                    disk
                    SettingsHairline().padding(.leading, dp(16))
                    Button { model.onRoute?(.variables(agent.id)) } label: {
                        let count = model.envNames(agent).count
                        CloudValueLabel(title: CloudCopy.variables, value: count == 0 ? "" : "\(count)", chevron: true)
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .disabled(!model.can(.updateEnv))
                    .accessibilityIdentifier("cloud-agent.variables")
                    if model.can(.setFeature) {
                        SettingsHairline().padding(.leading, dp(16))
                        teamGateway
                    }
                }
                .cloudCard()
                .disabled(busy != nil)

                let rows = details
                if !rows.isEmpty {
                    CloudLabel(text: CloudCopy.detailsLabel).padding(.top, dp(24))
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            if index > 0 { SettingsHairline().padding(.leading, dp(16)) }
                            CloudValueLabel(title: row.title, value: row.value, selectable: true)
                        }
                    }
                    .cloudCard()
                }

                if model.can(.destroy) {
                    Button { model.onRoute?(.delete(agent.id)) } label: {
                        Text(CloudCopy.deleteTitle)
                            .font(Font.inkBot(.body))
                            .foregroundStyle(Color.inkBotRed)
                            .frame(maxWidth: .infinity, minHeight: dp(50))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .cloudCard()
                    .padding(.top, dp(28))
                    .disabled(busy != nil)
                    .accessibilityIdentifier("cloud-agent.delete")
                }

                Link(CloudCopy.manage, destination: Portal.agentsPage)
                    .font(Font.inkBot(.footnote, weight: .medium))
                    .foregroundStyle(Color.inkBotTintText)
                    .padding(.horizontal, dp(16))
                    .padding(.top, dp(14))
            }
            .frame(maxWidth: CloudLayout.wide)
            .connectionPageMargins(mac: CloudLayout.gutter)
            .padding(.top, dp(8))
            .padding(.bottom, dp(24))
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refreshAgent(agent) }
        // The bar's title shows once the name under the face has scrolled away (it would say the same thing twice).
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 150 } action: { _, past in
            model.onTitleShown?(agent.id, past)
        }
        #if DEBUG
        .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "InkBotDebugCloudBottom") ? .bottom : .top)
        #endif
        .inkBotCloudActionBar {
            if !agent.isFailed, connectable {
                CloudActionBar {
                    GuideActionButton(title: CloudCopy.connectTitle(agent, saved: model.isSaved(agent)), id: "cloud-agent.connect") {
                        model.connect(agent)
                    }
                    .disabled(busy != nil)
                }
            }
        }
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.move), fades: true), value: busy)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.move), fades: true), value: agent)
    }

    private var sizeValue: String {
        guard !agent.size.isEmpty else { return "" }
        // The row's own memory first (Portal's MCP rows say it); the price table's for a row that doesn't.
        if let mb = agent.memoryMB, mb > 0 { return String(localized: "\(CloudCopy.sizeWord(agent.size)) · \(mb / 1024) GB") }
        return CloudPrices.size(agent.size).map { "\(CloudCopy.sizeWord(agent.size)) · \($0.memory)" } ?? CloudCopy.sizeWord(agent.size)
    }

    /// Grow Disk: a menu of the sizes larger than the one it has.
    private var disk: some View {
        let offers = model.diskOffers(agent)
        return Menu {
            Section(CloudCopy.growDiskWord) {
                ForEach(offers, id: \.self) { gb in
                    Button("\(gb) GB") { model.askDisk(agent, gb) }
                }
            }
        } label: {
            CloudValueLabel(title: CloudCopy.disk, value: agent.diskGB.map { "\($0) GB" } ?? CloudCopy.unknownDisk, menu: true)
        }
        .disabled(offers.isEmpty || !model.can(.growDisk) || agent.canGrowDisk == false)
        .accessibilityIdentifier("cloud-agent.disk")
    }

    private var teamGateway: some View {
        let state = model.teamGateways[agent.id]
        let enabled = state?.enabled ?? agent.relay ?? false
        let on = Binding(get: { enabled }, set: { model.setTeamGateway(agent, on: $0) })
        let platforms = state?.platforms ?? []
        let note = !platforms.isEmpty ? CloudCopy.teamGatewayLinked(platforms) : enabled ? CloudCopy.teamGatewayLink : CloudCopy.teamGatewayDetail
        return Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(CloudCopy.teamGateway).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                Text(note)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Color.inkBotTint)
        .padding(.horizontal, dp(16))
        .padding(.vertical, dp(12))
        .accessibilityIdentifier("cloud-agent.team-gateway")
    }

    private var details: [(title: String, value: String)] {
        var rows: [(title: String, value: String)] = []
        if let host = agent.dashboardURL?.host { rows.append((CloudCopy.address, host)) }
        if !agent.region.isEmpty { rows.append((CloudCopy.region, CloudCopy.regionWord(agent.region))) }
        if !agent.version.isEmpty { rows.append((CloudCopy.version, agent.version)) }
        if !agent.model.isEmpty { rows.append((CloudCopy.model, agent.model)) }
        return rows
    }
}

/// The face, the name, and what it's doing (or what Nous says while an action settles).
private struct CloudAgentHeader: View {
    var agent: CloudAgent
    var busy: CloudBusy?
    var failure: String?
    @ScaledMetric(relativeTo: .largeTitle) private var face: CGFloat = dp(84)

    var body: some View {
        VStack(spacing: 0) {
            HeadImage(head: Head.defaultHead(profile: agent.name), size: min(face, 120), working: busy != nil)
                .padding(.bottom, dp(14))
                .accessibilityHidden(true)
            Text(agent.name)
                .font(Font.inkBot(.title2, weight: .inkBotBold))
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                CloudStatusMark(color: CloudCopy.statusColor(agent), busy: busy != nil)
                Text(busy?.words ?? CloudCopy.statusLine(agent))
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(busy != nil ? Color.inkBotTintText : Color.inkBotLabel2)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
            }
            .padding(.top, dp(6))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cloud-agent.status")
            if let busy {
                TimelineView(.periodic(from: busy.started, by: 1)) { context in
                    Text("\(CloudCopy.elapsed(max(0, Int(context.date.timeIntervalSince(busy.started))))) so far")
                        .font(Font.inkBot(.footnote))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkBotLabel3)
                }
                .padding(.top, dp(4))
                .accessibilityHidden(true)
            }
            if let failure, busy == nil {
                Text(failure)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotRed)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, dp(8))
                    .accessibilityIdentifier("cloud-agent.failure")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, dp(8))
    }
}

/// What it costs a day now, what it has cost, and what a month would be.
private struct CloudCostCard: View {
    var agent: CloudAgent
    var spend: CloudSpend?
    var up: Bool

    var body: some View {
        // [app-store-review] Guideline 3.1.1: no dollar amount, running cost or spend total in the App Store build.
        // (Each branch repeats the trailing modifiers: chaining them after #endif breaks the ViewBuilder's inference.)
        #if APP_STORE
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(CloudCopy.costNote).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(dp(16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .cloudCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cloud-agent.cost")
        #else
        let size = CloudPrices.size(agent.size)
        VStack(alignment: .leading, spacing: dp(4)) {
            if let size {
                // One run of text, so the words wrap under the price at large sizes instead of in a column beside it.
                let price = Text(CloudPrices.dollars(up ? size.perDay : size.stoppedPerDay))
                    .font(Font.inkBot(.title2, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .monospacedDigit()
                Text("\(price) \(up ? String(localized: "a day while it runs") : String(localized: "a day while stopped"))")
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                if !up {
                    Text("\(CloudPrices.dollars(size.perDay)) a day once it’s started.").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            } else {
                Text(CloudCopy.costUnknown).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
            }
            if let line = CloudCopy.spendLine(spend) {
                Text(line).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel3).monospacedDigit()
            }
        }
        .padding(dp(16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .cloudCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cloud-agent.cost")
        #endif
    }
}

/// A power row: a tile, what it does, and what it costs or saves.
private struct CloudActionRow: View {
    var symbol: String
    var tint: Color
    var title: String
    var detail: String
    var id: String
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(InkBotSpacing.itemGap)) {
                CloudTile(symbol: symbol, tint: tint)
                VStack(alignment: .leading, spacing: dp(InkBotSpacing.titleGap)) {
                    Text(title).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                    Text(detail).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, dp(16))
            .padding(.vertical, dp(12))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(InkBotPressStyle.card)
        .accessibilityIdentifier(id)
    }
}

/// "Size        Pro · 4 GB ›": a settings row's title and value.
struct CloudValueLabel: View {
    var title: String
    var value: String
    var chevron = false
    var menu = false
    var selectable = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var typeSize

    init(title: String, value: String, chevron: Bool = false, menu: Bool = false, selectable: Bool = false) {
        self.title = title
        self.value = value
        self.chevron = chevron
        self.menu = menu
        self.selectable = selectable
    }

    @ViewBuilder private func detail(_ style: Font.TextStyle) -> some View {
        let label = Text(verbatim: value)
            .font(Font.inkBot(style))
            .foregroundStyle(Color.inkBotLabel2)
            .fixedSize(horizontal: false, vertical: true)
        if selectable { label.textSelection(.enabled) } else { label }
    }

    var body: some View {
        let name = Text(title).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
            .fixedSize(horizontal: false, vertical: true)
        // Measure both localized strings. Short character counts can still exceed a split pane.
        HStack(spacing: dp(InkBotSpacing.controlGap)) {
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: dp(InkBotSpacing.itemGap)) {
                        name
                        Spacer(minLength: 0)
                        if !value.isEmpty { detail(.body) }
                    }
                }
                VStack(alignment: .leading, spacing: dp(InkBotSpacing.titleGap)) {
                    name
                    if !value.isEmpty { detail(.subheadline) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if chevron {
                Image(systemName: "chevron.right").font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotLabel3).accessibilityHidden(true)
            } else if menu {
                Image(systemName: "chevron.up.chevron.down").font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotLabel3).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, dp(16))
        .padding(.vertical, dp(InkBotSpacing.controlGap))
        .frame(minHeight: dp(50))
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Change Size

struct CloudResizePage: View {
    @Bindable var model: CloudGatewayModel
    let id: String
    @State private var choice: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack {
            Color.inkBotGroupedPage.ignoresSafeArea()
            if let agent = model.agent(id) { content(agent) }
        }
        .accessibilityIdentifier("cloud-resize")
    }

    private func content(_ agent: CloudAgent) -> some View {
        let current = agent.size.lowercased()
        let chosen = choice ?? current
        var choices = model.sizeChoices.isEmpty ? CloudPrices.sizes.sorted { $0.value.perDay < $1.value.perDay }.map(\.key) : model.sizeChoices
        if !current.isEmpty, !choices.contains(current) { choices.insert(current, at: 0) }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: dp(12))) : AnyLayout(HStackLayout(alignment: .top, spacing: dp(12)))
        let up = agent.isReady || agent.isRunning || agent.isSleeping
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(CloudCopy.resizeLead)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, dp(16))
                    .padding(.bottom, dp(16))
                layout {
                    ForEach(choices.filter { $0 != CloudScreen.size(in: choices) }, id: \.self) { key in
                        CloudSizeCard(key: key, fallback: CloudToolSchema.title(key), selected: chosen == key, badge: key == current ? CloudCopy.now : nil) {
                            guard choice != key else { return }
                            Haptics.play(.selection)
                            choice = key
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if let max = CloudScreen.size(in: choices) {
                    CloudScreenSizeCard(key: max, selected: chosen == max, badge: max == current ? CloudCopy.now : nil) {
                        guard choice != max else { return }
                        Haptics.play(.selection)
                        choice = max
                    }
                    .padding(.top, dp(12))
                }
                if chosen != current {
                    VStack(alignment: .leading, spacing: dp(6)) {
                        // [app-store-review] Guideline 3.1.1: no dollar amount for the price difference in the App Store build.
                        #if !APP_STORE
                        if let change = CloudCopy.priceChange(from: CloudPrices.size(current), to: CloudPrices.size(chosen)) {
                            Label {
                                Text(change).font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "creditcard.fill").foregroundStyle(Color.inkBotTint)
                            }
                        }
                        #endif
                        Text(up ? String(localized: "It restarts to change, which takes a minute or two.") : String(localized: "It takes the new size when it next starts."))
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(dp(16))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cloudCard()
                    .padding(.top, dp(20))
                    .transition(.inkBotMotion(.opacity))
                }
            }
            .frame(maxWidth: CloudLayout.wide)
            .connectionPageMargins(mac: CloudLayout.gutter)
            .padding(.vertical, dp(16))
            .frame(maxWidth: .infinity)
        }
        .inkBotCloudActionBar {
            CloudActionBar {
                GuideActionButton(title: chosen == current ? CloudCopy.changeSize : CloudCopy.changeTo(chosen), id: "cloud-resize.change") {
                    model.askResize(agent, to: chosen)
                }
                .disabled(chosen == current || model.busy[agent.id] != nil)
            }
        }
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.pane), fades: true), value: chosen)
    }
}

// MARK: - Variables

struct CloudVariablesPage: View {
    @Bindable var model: CloudGatewayModel
    let id: String
    @State private var name = ""
    @State private var value = ""
    @FocusState private var focus: Field?

    private enum Field { case name, value }

    var body: some View {
        ZStack {
            Color.inkBotGroupedPage.ignoresSafeArea()
            if let agent = model.agent(id) { content(agent) }
        }
        .accessibilityIdentifier("cloud-variables")
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameOK: Bool { CloudEnvNames.isValid(trimmedName) }

    private func content(_ agent: CloudAgent) -> some View {
        let names = model.envNames(agent)
        let busy = model.busy[agent.id]
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(CloudCopy.variablesLead)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, dp(16))
                    .padding(.bottom, dp(16))
                if let busy {
                    HStack(spacing: dp(8)) {
                        ProgressView().controlSize(.small)
                        Text(busy.words).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotTintText)
                    }
                    .padding(.horizontal, dp(16))
                    .padding(.bottom, dp(14))
                } else if let failure = model.actionFailure[agent.id] {
                    Text(failure)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, dp(16))
                        .padding(.bottom, dp(14))
                }
                CloudLabel(text: CloudCopy.variables)
                VStack(spacing: 0) {
                    if names.isEmpty {
                        Text(CloudCopy.variablesNone)
                            .font(Font.inkBot(.body))
                            .foregroundStyle(Color.inkBotLabel2)
                            .frame(maxWidth: .infinity, minHeight: dp(50), alignment: .leading)
                            .padding(.horizontal, dp(16))
                    }
                    ForEach(Array(names.enumerated()), id: \.element) { index, key in
                        if index > 0 { SettingsHairline().padding(.leading, dp(16)) }
                        HStack(spacing: dp(10)) {
                            Text(key).font(Font.inkBotMono(.body)).foregroundStyle(Color.inkBotLabel).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Button { model.askRemoveVariable(agent, name: key) } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(Font.inkBot(.title3))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(Color.white, Color.inkBotRed)
                                    .contentShape(Rectangle().inset(by: -10))   // [ui-sizing] a 44 pt touch (was ~22)
                            }
                            .buttonStyle(.plain)
                            .inkBotIconLabel("Remove \(key)")
                            .accessibilityIdentifier("cloud-variable-remove-\(key)")
                        }
                        .padding(.horizontal, dp(16))
                        .frame(minHeight: dp(50))
                    }
                }
                .cloudCard()
                .disabled(busy != nil)
                Text(CloudCopy.variablesFoot)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, dp(16))
                    .padding(.top, dp(8))

                CloudLabel(text: CloudCopy.addVariable).padding(.top, dp(24))
                VStack(spacing: 0) {
                    TextField(CloudCopy.variableName, text: $name, prompt: Text(CloudCopy.variableNamePlaceholder))
                        .font(Font.inkBotMono(.body))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .name)
                        .onSubmit { focus = .value }
                        .padding(.horizontal, dp(16))
                        .frame(minHeight: dp(50))
                        .accessibilityIdentifier("cloud-variable-name")
                    SettingsHairline().padding(.leading, dp(16))
                    TextField(CloudCopy.variableValue, text: $value, prompt: Text(CloudCopy.variableValuePlaceholder))
                        .font(Font.inkBotMono(.body))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .submitLabel(.done)
                        .focused($focus, equals: .value)
                        .padding(.horizontal, dp(16))
                        .frame(minHeight: dp(50))
                        .accessibilityIdentifier("cloud-variable-value")
                }
                .cloudCard()
                if !trimmedName.isEmpty, !nameOK {
                    Text(CloudCopy.variableBadName)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotRed)
                        .padding(.horizontal, dp(16))
                        .padding(.top, dp(6))
                }
            }
            .frame(maxWidth: CloudLayout.wide)
            .connectionPageMargins(mac: CloudLayout.gutter)
            .padding(.vertical, dp(16))
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .inkBotCloudActionBar {
            CloudActionBar {
                GuideActionButton(title: CloudCopy.setVariable, id: "cloud-variable.set") {
                    focus = nil
                    let key = trimmedName
                    model.askSetVariable(agent, name: key, value: value) {
                        name = ""
                        value = ""
                    }
                }
                .disabled(!nameOK || value.isEmpty || busy != nil)
            }
        }
    }
}

// MARK: - Delete

struct CloudDeletePage: View {
    @Bindable var model: CloudGatewayModel
    let id: String
    @State private var typed = ""
    @ScaledMetric(relativeTo: .title) private var badge: CGFloat = dp(76)
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = dp(34)

    var body: some View {
        ZStack {
            Color.inkBotGroupedPage.ignoresSafeArea()
            if let agent = model.agent(id) { content(agent) }
        }
        .accessibilityIdentifier("cloud-delete")
    }

    private func content(_ agent: CloudAgent) -> some View {
        let busy = model.busy[agent.id]
        let saved = model.savedGateway(agent)
        let matches = typed.trimmingCharacters(in: .whitespacesAndNewlines) == agent.name
        return CloudCentered {
            ZStack {
                Circle().fill(Color.inkBotRed.opacity(0.12))
                Image(systemName: "trash.fill").font(.system(size: min(badge, 110) * 0.4, weight: .semibold)).foregroundStyle(Color.inkBotRed)   // a11y-font-ok: glyph sized to its scaled badge circle
            }
            .frame(width: min(badge, 110), height: min(badge, 110))
            .accessibilityHidden(true)
            Text(CloudCopy.deleteHeading(agent.name))
                .font(Font.inkBot(.title2, weight: .inkBotBold))
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.center)
                .padding(.top, dp(20))
                .accessibilityAddTraits(.isHeader)
            Text(CloudCopy.deleteLead)
                .font(Font.inkBot(.body))
                .foregroundStyle(Color.inkBotLabel2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, dp(8))
            if let saved {
                Text(saved.isCurrent ? CloudCopy.deleteCurrent : CloudCopy.deleteAlsoGateway)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(saved.isCurrent ? Color.inkBotOrange : Color.inkBotLabel2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, dp(10))
            }
            TextField(CloudCopy.deleteType(agent.name), text: $typed, prompt: Text(CloudCopy.deleteType(agent.name)))
                .font(Font.inkBot(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, dp(16))
                .frame(minHeight: dp(52))
                .cloudCard()
                .padding(.top, dp(24))
                .disabled(busy != nil)
                .accessibilityIdentifier("cloud-delete.name")
            if let busy {
                HStack(spacing: dp(8)) {
                    ProgressView().controlSize(.small)
                    Text(busy.words).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotTintText)
                }
                .padding(.top, dp(14))
            } else if let failure = model.actionFailure[agent.id] {
                Text(failure)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotRed)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, dp(10))
            }
        } bar: {
            Button(role: .destructive) { model.destroy(agent) } label: {
                Text(CloudCopy.deleteTitle).font(Font.inkBot(.headline)).frame(maxWidth: .infinity, minHeight: height)
            }
            .controlSize(.large)
            .inkBotGlassProminentButtonStyle()
            .tint(Color.inkBotRed)
            .disabled(!matches || busy != nil)
            .accessibilityIdentifier("cloud-delete.confirm")
        }
    }
}
