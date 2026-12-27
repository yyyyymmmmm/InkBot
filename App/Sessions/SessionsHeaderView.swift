// [sessions-m9] The Sessions page's fixed header (docs/spec/3x-sessions.md §6.2, §7.2): the bot chips rail, then the
// strip that names the Filter menu's filters. It sits under the navigation bar and never scrolls with the list (the
// owner rejected chips that scroll away). It draws no blur or tint of its own. Owner 2026-11-01: in the iOS look it is
// clear, with no rule, and sits over the list's soft edge as the bar's title does (`pinTitle(softEdgeAround:)` reaches
// under it); the Desktop Look keeps a band in the page colour under its bar.

import SwiftUI
import UIKit

/// [perf] What a chip draws, and nothing else: a bot's preview, time or unread changing (every stream event) leaves
/// the rail's array equal, so the rail is not drawn and measured again. The head is resolved once here, not per body.
struct SessionChipBot: Identifiable, Equatable {
    let id: String
    let name: String
    let head: Head
    let isWorking: Bool

    /// A single bot is still a selectable scope on the InkBot phone rail.
    static func chips(from bots: [Bot], includeSingle: Bool = false) -> [SessionChipBot] {
        guard includeSingle || bots.count > 1 else { return [] }
        return bots.map { SessionChipBot(id: $0.id, name: $0.name, head: Head.resolve($0.head, profile: $0.id), isWorking: $0.isWorking) }
    }
}

/// The phone reserves the largest visible count at the current font before sizing the bot label.
nonisolated enum SessionsNewChip {
    static let reservedCaption = String(localized: "99+ New")

    static func caption(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? reservedCaption : String(localized: "\(count) New")
    }
}

/// Measures a hidden widest-count pill for the filter budget, never for the visible pill's width.
/// Subviews are the filter, the hidden reservation, and the current intrinsic-width New pill.
struct SessionsInlineNewLayout: Layout {
    var spacing: CGFloat
    var showsNew: Bool

    func filterBudget(rowWidth: CGFloat, reservedWidth: CGFloat) -> CGFloat {
        max(0, rowWidth - (showsNew ? spacing + reservedWidth : 0))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let reserved = subviews[1].sizeThatFits(.unspecified)
        let width = proposal.width ?? subviews[0].sizeThatFits(.unspecified).width + (showsNew ? spacing + reserved.width : 0)
        let filter = subviews[0].sizeThatFits(ProposedViewSize(width: filterBudget(rowWidth: width, reservedWidth: reserved.width), height: proposal.height))
        let chip = subviews[2].sizeThatFits(.unspecified)
        return CGSize(width: width, height: max(filter.height, showsNew ? chip.height : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let reserved = subviews[1].sizeThatFits(.unspecified)
        let budget = filterBudget(rowWidth: bounds.width, reservedWidth: reserved.width)
        let filterProposal = ProposedViewSize(width: budget, height: bounds.height)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: filterProposal)
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}

@MainActor @Observable
final class SessionsHeaderModel {
    /// The visible roster in gateway order, with the default bot first.
    var bots: [SessionChipBot] = []
    /// The chip's bot; nil: All.
    var picked: String?
    /// The strip's words; nil: no strip.
    var strip: String?
    /// [sessions-fresh] The New and Working chips after All (iPhone and iPad, Group By Recent): their counts under the
    /// bot chip, and the one picked. A chip shows while it has a chat or is picked.
    var statusChips: [SessionStatusChip: Int] = [:]
    var status: SessionStatusChip?
    /// [project-pills] The pills are the bots or the projects (Filter › Pills); the project pills, in order, and the
    /// lit one(s) (Filter › Project's picks).
    var pills: SessionPills = .bots
    var projects: [SessionProjectPill] = []
    /// [project-look] The projects' own emoji and colour (key → look; only the ones that say something).
    var projectLooks: [String: ProjectLook] = [:]
    var pickedProjects: Set<String> = []
    /// [project-pills] A bot picked another way (Filter › All Bots off) keeps All from lighting.
    var botPicked = false
    /// [mac-top] The Mac shows a project's page: its header carries the counts, so the row under the bar leaves them out.
    var onPage = false
    /// In Projects, show only the active filters. Search supplies its own scope switch.
    var mobileProjects = false
    var projectSearch = false
    /// Wide-window reading-column padding computed by `SessionsViewController.layoutHeader()` so Mac header controls
    /// and filter strips line up pixel-for-pixel with the centered list below.
    var macLeadingPad: CGFloat = 0
    var macTrailingPad: CGFloat = 0
    /// [mac-scope-menu] Each bot's New and Working counts, for its row in the Mac's menu.
    var botCounts: [String: [SessionStatusChip: Int]] = [:]
    /// [mac-scope-menu] A bot's face (its photo as a circle, or its head): profile, side, dark, scale.
    @ObservationIgnored var face: (String, CGFloat, Bool, CGFloat) -> UIImage? = { _, _, _, _ in nil }
    @ObservationIgnored var onPick: (String?) -> Void = { _ in }
    @ObservationIgnored var onPickProject: (String?) -> Void = { _ in }

    /// [project-pills] The project pills drawn: a status pill (New, Working) keeps the projects it stands for (and the
    /// picked one, so it can be tapped off).
    var shownProjects: [SessionProjectPill] {
        guard let status else { return projects }
        return projects.filter { $0.matches(status) || pickedProjects.contains($0.key) }
    }
    @ObservationIgnored var onPickStatus: (SessionStatusChip?) -> Void = { _ in }
    /// All: every bot and no status chip.
    @ObservationIgnored var onPickAll: () -> Void = {}
    @ObservationIgnored var onClearStrip: () -> Void = {}

    /// The live status chips drawn, in strict triage order (Needs You, Working, New).
    var shownStatus: [SessionStatusChip] {
        return SessionStatusChip.liveChips.filter { (statusChips[$0] ?? 0) > 0 || status == $0 }
    }

    /// An empty or archived-only list has no inline New chip, even if the status filter is still selected.
    var showsInlineNew: Bool {
        shownStatus.contains(.new) && SessionsNewChip.caption(statusChips[.new] ?? 0) != nil
    }

    var searching = false
    var pendingCount: Int {
        guard usesPhoneFilterMenu, !searching, !botPicked, status == nil, strip == nil else { return 0 }
        return statusChips[.needsYou] ?? 0
    }

    /// Fold and filter share a row only if the first section contains the whole pending set.
    /// Pinned-first, tree, scoped and search layouts must not lose the shortcut or double count it.
    var pendingInFirstGroup = false
    static func canCombinePending(_ first: SessionGroup?, count: Int) -> Bool {
        guard count > 0, let first, first.id == SessionListPipeline.triageNeedsId,
              SessionListPipeline.folds(first) else { return false }
        return first.total == count
    }

    var showsPendingShortcut: Bool { pendingCount > 0 && !pendingInFirstGroup }
    var isEmpty: Bool { !hasRail && strip == nil && !showsPendingShortcut }
    /// When true on Mac (no Projects switch shown), the scope picker lives inline in the navigation bar beside Filter
    /// and Search instead of occupying a mostly-empty sub-row beneath the bar.
    var macBarHoldsScope = false
    /// Unread chat count shown as a quiet count pill next to the `Chats` underline tab on Mac.
    var macUnreadCount: Int = 0
    /// Keep the directory itself as the picker. Show an active scope so it can be cleared in place.
    var hasRail: Bool {
        if DeviceWord.isMac {
            return !onPage && (pills != .projects || botPicked || !pickedProjects.isEmpty || status != nil)
        }
        if onPage { return false }
        if projectSearch { return botPicked || status != nil }
        if usesPhoneFilterMenu { return showsSwitch || botPicked || phoneStatus != nil }
        return showsSwitch || !bots.isEmpty || !shownStatus.isEmpty
    }
    /// [projects-switch] Owner 2026-11-15: the project view was three taps into Filter. With projects to show, the rail
    /// starts with a Bots | Projects switch (one tap; Group By follows it).
    var showsSwitch = false
    @ObservationIgnored var onSwitch: (SessionPills) -> Void = { _ in }
    /// The side of the switch that is shown.
    func switchShows(_ view: SessionPills) -> Bool {
        pills == view
    }
    /// A side's word, glyph and identifier.
    func switchWord(_ view: SessionPills) -> String {
        SessionsPillsSwitch.word(view)
    }
    func switchSymbol(_ view: SessionPills) -> String {
        SessionsPillsSwitch.symbol(view)
    }
    func switchIdentifier(_ view: SessionPills) -> String {
        "sessions.pills.\(view.rawValue)"
    }
}

struct SessionsHeaderView: View {
    var model: SessionsHeaderModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var scopeHover = Self.debugHover
    /// `-InkBotDebugScopeHover YES` draws the menu button as under the pointer, for a picture.
    private static var debugHover: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "InkBotDebugScopeHover")
        #else
        false
        #endif
    }
    static let allId = "sessions.chip.all"

    var body: some View {
        VStack(spacing: 0) {
            if model.showsPendingShortcut {
                Button { model.onPickStatus(.needsYou) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock").foregroundStyle(Color.inkBotOrange)
                        Text(model.pendingCount == 1 ? String(localized: "1 chat needs attention")
                             : String(localized: "\(model.pendingCount) chats need attention"))
                        Image(systemName: "chevron.right").font(Font.inkBot(.caption, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel)
                    .inkBotColumn()
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sessions.pending")
            }
            if model.hasRail { rail }
            if let strip = model.strip {
                PageFilterToken(text: strip, identifier: "sessions.filter-strip", clearWords: String(localized: "Clear Filters"), clear: model.onClearStrip)
                    .padding(.leading, DeviceWord.isMac ? model.macLeadingPad : 0)
                    .padding(.trailing, DeviceWord.isMac ? model.macTrailingPad : 0)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(uiColor: DesktopPillBand.color))   // [desktop-hard-edge] the hard band shows through on the iPhone
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.strip)
    }

    @ViewBuilder private var rail: some View {
        if DeviceWord.isMac {
            macRow
        } else if model.usesPhoneFilterMenu {
            phoneScopes
        } else {
            pillRail
        }
    }

    /// Keep navigation fixed. Bot and activity filters share one anchored menu, even for a long roster.
    private var phoneScopes: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if model.showsSwitch {
                    projectSwitch
                    Spacer(minLength: 0)
                }
                phoneScopePicker.frame(maxWidth: model.showsSwitch ? 148 : nil, alignment: model.showsSwitch ? .trailing : .leading)
                if !model.showsSwitch { Spacer(minLength: 0) }
            }
            VStack(alignment: .leading, spacing: 4) {
                if model.showsSwitch { projectSwitch }
                phoneScopePicker
            }
        }
        .inkBotColumn()
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var phoneScopePicker: some View {
        let bot = model.bots.first { $0.id == model.picked }
        let status = model.phoneStatus
        let active = bot != nil || status != nil
        let title = [bot?.name, status.map(Self.phoneStatusName)].compactMap { $0 }.joined(separator: " · ")
        let label = active ? title : String(localized: "All")
        if active {
            HStack(spacing: 6) {
                if let bot {
                    HeadImage(head: bot.head, profile: bot.id, size: 21, working: bot.isWorking,
                              phase: HeadView.phase(for: bot.id), moods: true)
                } else if let status {
                    StatusChipMark(chip: status, picked: false)
                }
                ScopeNameKeep(least: 48) {
                    Text(label).lineLimit(1).truncationMode(.tail)
                }
                Image(systemName: "chevron.down").font(Font.inkBot(.caption2, weight: .semibold))
            }
            .font(Font.inkBot(.subheadline, weight: .medium))
            .foregroundStyle(active ? Color.inkBotTintText : Color.inkBotLabel)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(active ? Color.inkBotTint.opacity(0.12) : Color.inkBotFill3, in: Capsule())
            .frame(minHeight: 44)
            .accessibilityHidden(true)
            .overlay {
                SessionsScopeMenuButton(model: model, title: label, phoneFilters: true)
            }
            if status != nil && bot == nil && !model.showsSwitch {
                Button { model.onPickStatus(nil) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Font.inkBot(.body))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Filters")
                .accessibilityIdentifier("sessions.status.clear")
            }
        }
    }

    /// Mac Sessions sub-header beneath the `Chats | Projects` underline tabs bar:
    /// - On `Projects`: crisp horizontal project filter chips (`All` + each project) + optional bot scope.
    /// - On `Chats`: calm 1-row triage strip (`Needs`, `Work`, `New`, `Done`) + compact `[All Bots ⌄]` scope menu.
    private var macRow: some View {
        Group {
            if model.pills == .projects && !model.projects.isEmpty {
                macProjectsChipRow
            } else {
                ViewThatFits(in: .horizontal) {
                    macTriageRow(words: true)
                    macTriageRow(words: false)
                    macCompactFilters
                }
            }
        }
        .frame(height: SessionsMacControl.height)
        .padding(.leading, ProjectCard.lead + model.macLeadingPad)
        .padding(.trailing, ProjectCard.lead + model.macTrailingPad)
        .padding(.top, Theme.isDesktop ? dp(6) : dp(4))
        .padding(.bottom, dp(8))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var macProjectsChipRow: some View {
        HStack(spacing: dp(6)) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: dp(6)) {
                    let allPicked = model.pickedProjects.isEmpty
                    Button { model.onPickProject(nil) } label: {
                        Text("All")
                            .font(Font.inkBot(.footnote, weight: allPicked ? .semibold : .medium))
                            .foregroundStyle(allPicked ? Color.inkBotTintText : Color.inkBotLabel2)
                            .padding(.horizontal, dp(8))
                            .frame(height: SessionsMacControl.height - dp(2))
                            .background {
                                Capsule()
                                    .fill(allPicked ? Color.inkBotTint.opacity(0.18) : Color.clear)
                                    .overlay {
                                        Capsule().strokeBorder(allPicked ? Color.inkBotTint.opacity(0.40) : Color.inkBotStroke.opacity(0.56), lineWidth: InkBotShape.hairline)
                                    }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sessions.mac.project.all")

                    ForEach(model.shownProjects, id: \.key) { project in
                        let picked = model.pickedProjects.contains(project.key)
                        Button { model.onPickProject(project.key) } label: {
                            HStack(spacing: dp(4)) {
                                if let emoji = model.projectLooks[project.key]?.emoji, !emoji.isEmpty {
                                    Text(emoji).font(Font.inkBotSystem(size: InkBotFont.scaled(11)))
                                }
                                Text(project.entry.displayName)
                                    .lineLimit(1)
                            }
                            .font(Font.inkBot(.footnote, weight: picked ? .semibold : .medium))
                            .foregroundStyle(picked ? Color.inkBotTintText : Color.inkBotLabel2)
                            .padding(.horizontal, dp(8))
                            .frame(height: SessionsMacControl.height - dp(2))
                            .background {
                                Capsule()
                                    .fill(picked ? Color.inkBotTint.opacity(0.18) : Color.clear)
                                    .overlay {
                                        Capsule().strokeBorder(picked ? Color.inkBotTint.opacity(0.40) : Color.inkBotStroke.opacity(0.56), lineWidth: InkBotShape.hairline)
                                    }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sessions.mac.project.\(project.key)")
                    }
                }
            }
            if !model.bots.isEmpty {
                macBotScopeButton(compact: true)
            }
        }
    }

    private func macTriageRow(words: Bool) -> some View {
        HStack(spacing: dp(6)) {
            ForEach(SessionStatusChip.liveChips, id: \.self) { chip in
                if (model.statusChips[chip] ?? 0) > 0 || model.status == chip {
                    macStatus(chip, words: words)
                }
            }
            macStatus(.done, words: true)
            Spacer(minLength: dp(4))
            if !model.bots.isEmpty { macBotScopeButton(compact: !words) }
        }
    }

    /// A narrow pane keeps the selected bot and the active status. Fold the other counts into a menu.
    private var macCompactFilters: some View {
        HStack(spacing: dp(6)) {
            Menu {
                Button { model.onPickStatus(nil) } label: {
                    if model.status == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
                }
                ForEach(model.shownStatus + [.done], id: \.self) { chip in
                    let title = String(localized: "\(Self.statusName(chip)) (\(model.statusChips[chip] ?? 0))")
                    Button { model.onPickStatus(chip == model.status ? nil : chip) } label: {
                        if chip == model.status { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                    .accessibilityIdentifier("sessions.chip.status.\(chip.rawValue)")
                }
            } label: {
                HStack(spacing: dp(4)) {
                    if let chip = model.status { StatusChipMark(chip: chip, picked: false) }
                    Text(model.status.map(Self.statusName) ?? String(localized: "Status"))
                        .font(Font.inkBot(.footnote, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(MacGlyph.accessoryFont(weight: .semibold))
                }
                .foregroundStyle(Color.inkBotLabel)
                .padding(.horizontal, dp(8))
                .frame(height: SessionsMacControl.height)
                .background(Color.inkBotFill3, in: RoundedRectangle(cornerRadius: SessionsMacControl.radius))
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("Status")
            .accessibilityValue(model.status.map(Self.statusName) ?? String(localized: "All"))
            .accessibilityIdentifier("sessions.mac.status")
            Spacer(minLength: 0)
            if !model.bots.isEmpty { macBotScopeButton(compact: true) }
        }
    }

    fileprivate static func phoneStatusName(_ chip: SessionStatusChip) -> String {
        switch chip {
        case .new: String(localized: "inkbot.iphone.sessions.new-replies", defaultValue: "New")
        case .done: String(localized: "inkbot.iphone.sessions.archived", defaultValue: "Archived Chats")
        default: statusName(chip)
        }
    }

    fileprivate static func statusName(_ chip: SessionStatusChip) -> String {
        switch chip {
        case .needsYou: String(localized: "Needs You")
        case .working: String(localized: "Working")
        case .new: String(localized: "New")
        case .done: String(localized: "Done")
        }
    }

    /// Compact `[All Bots ⌄]` scope menu for the Mac Sessions Queue header (always picks bots, since projects live in the sidebar).
    private func macBotScopeButton(compact: Bool) -> some View {
        let dark = colorScheme == .dark
        let pickedName = model.picked.flatMap { id in model.bots.first { $0.id == id }?.name }
        let title = pickedName ?? (compact ? String(localized: "Bots") : String(localized: "All Bots"))
        let side = InkBotFont.scaled(14)
        return HStack(spacing: dp(4)) {
            if let id = model.picked, let face = model.face(id, side, dark, displayScale) {
                Image(uiImage: face).resizable().frame(width: side, height: side)
            }
            Text(title)
                .font(Font.inkBot(.footnote, weight: .medium))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: dp(96), alignment: .leading)
            Image(systemName: "chevron.down")
                .font(MacGlyph.accessoryFont(weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
                .fixedSize()
        }
        .padding(.horizontal, dp(8))
        .frame(height: SessionsMacControl.height)
        .background {
            let shape = RoundedRectangle(cornerRadius: SessionsMacControl.radius, style: .continuous)
            shape.fill(scopeHover ? Color.inkBotLabel.opacity(0.18) : Color.clear)
                .overlay { shape.strokeBorder(Color.inkBotStroke, lineWidth: InkBotShape.hairline) }
        }
        .fixedSize(horizontal: !compact, vertical: true)
        .accessibilityHidden(true)
        .overlay {
            SessionsScopeMenuButton(model: model, title: pickedName ?? String(localized: "All Bots"), botsOnly: true) { scopeHover = $0 }
        }
    }

    /// Triage chip in the Mac Queue bar (`◆ N Needs`, `◌ N Work`, `● N New`, `Done`).
    private func macStatus(_ chip: SessionStatusChip, words: Bool = true) -> some View {
        let count = model.statusChips[chip] ?? 0
        let picked = model.status == chip
        let shortWord: String = switch chip {
        case .needsYou: String(localized: "Needs")
        case .working: String(localized: "Work")
        case .new: String(localized: "New")
        case .done: String(localized: "Done")
        }
        let spokenWord = Self.statusName(chip)
        let helpText: String = switch chip {
        case .needsYou: String(localized: "Chats waiting for your input or approval")
        case .working: String(localized: "Chats a bot is actively working in")
        case .new: String(localized: "Chats with an unread reply")
        case .done: String(localized: "Archived and completed chats")
        }
        let activeFill: Color = switch chip {
        case .needsYou: Color.inkBotOrange.opacity(picked ? 0.24 : 0.12)
        case .new: picked ? Color.inkBotTint.opacity(0.18) : Color.inkBotFill3
        case .working, .done: picked ? Color.inkBotLabel.opacity(0.18) : Color.inkBotFill3
        }
        let activeStroke: Color = switch chip {
        case .needsYou: Color.inkBotOrange.opacity(picked ? 0.56 : 0.32)
        case .new: picked ? Color.inkBotTint.opacity(0.40) : Color.inkBotStroke.opacity(0.56)
        case .working, .done: picked ? Color.inkBotLabel.opacity(0.32) : Color.inkBotStroke.opacity(0.56)
        }
        let ink: Color = switch chip {
        case .needsYou: Color.inkBotOrange
        case .new: picked ? Color.inkBotTintText : Color.inkBotLabel2
        case .working, .done: picked ? Color.inkBotLabel : Color.inkBotLabel2
        }
        let text: String = chip == .done ? (count > 0 ? String(localized: "Done \(count)") : String(localized: "Done")) : (words ? "\(count) \(shortWord)" : "\(count)")
        return Button { model.onPickStatus(picked ? nil : chip) } label: {
            HStack(spacing: dp(4)) {
                if chip != .done {
                    StatusChipMark(chip: chip, picked: false)
                }
                Text(text)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .font(Font.inkBot(.footnote, weight: picked || chip == .needsYou ? .medium : .regular))
            .foregroundStyle(ink)
            .padding(.horizontal, dp(8))
            .frame(height: SessionsMacControl.height)
            .background {
                Capsule()
                    .fill(activeFill)
                    .overlay {
                        Capsule().strokeBorder(activeStroke, lineWidth: InkBotShape.hairline)
                    }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(helpText)
        .accessibilityLabel(chip == .done ? String(localized: "Done") : String(localized: "\(spokenWord), \(count) \(count == 1 ? "chat" : "chats")"))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("sessions.chip.status.\(chip.rawValue)")
    }

    /// The phone keeps New beside the bot filter; only the filter label yields width (tail ellipsis).
    /// Working and Needs You are surfaced directly in the list (triage sections / urgency-sorted projects) and
    /// in Filter › Status, so the phone never opens a second triage pill row. iPad and Mac retain their layouts.
    private var inlineNew: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var triageStatus: [SessionStatusChip] {
        inlineNew || model.mobileProjects ? [] : model.shownStatus
    }

    private var pillRail: some View {
        let hasTopRow = model.showsSwitch || !model.bots.isEmpty || (inlineNew && model.showsInlineNew)
        return VStack(spacing: 0) {
            if hasTopRow {
                iosPrimaryBar
                    .zIndex(1)
            }
            if !triageStatus.isEmpty {
                iosTriageBar(underTopRow: hasTopRow)
            }
        }
        .padding(.bottom, Theme.isDesktop ? dp(2) : dp(4))
    }

    private var iosPrimaryBar: some View {
        Group {
            if model.projectSearch {
                projectFilters
            } else if model.mobileProjects {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: dp(8)) {
                        projectSwitch
                        Spacer(minLength: 0)
                        projectFilters
                    }
                    VStack(alignment: .leading, spacing: dp(4)) {
                        projectSwitch
                        projectFilters
                    }
                }
            } else if inlineNew && !model.showsSwitch {
                SessionsInlineNewLayout(spacing: dp(8), showsNew: model.showsInlineNew) {
                    if !model.bots.isEmpty { iosBotScopeDropdown() } else { Color.clear.frame(width: 0) }
                    iosStatusPill(.new, words: true, caption: SessionsNewChip.reservedCaption)
                        .hidden().accessibilityHidden(true)
                    if model.showsInlineNew { iosStatusPill(.new, words: true) } else { Color.clear.frame(width: 0) }
                }
                .inkBotPickGlassRow()
            } else {
                ViewThatFits(in: .horizontal) {
                    iosPrimaryBarContent(phoneIcons: true)
                    iosPrimaryBarContent(phoneIcons: false)
                }
            }
        }
        .frame(minHeight: dp(44))
        .padding(.horizontal, Theme.isDesktop ? DesktopRows.gutter : 16)
        .padding(.top, DesktopRows.underBar)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var projectSwitch: some View {
        SessionsPillsSwitch(model: model, phoneIcons: false)
            .fixedSize()
            .id("sessions.chip.switch")
    }

    /// Keep a selected bot or a live status carried over from Chats visible and removable.
    @ViewBuilder private var projectFilters: some View {
        if model.botPicked || model.status != nil {
            HStack(spacing: dp(8)) {
                if model.botPicked { iosBotScopeDropdown(leading: true).id("sessions.scope") }
                if let status = model.status { iosStatusPill(status, words: true) }
            }
            .inkBotPickGlassRow()
        }
    }

    private func iosPrimaryBarContent(phoneIcons: Bool) -> some View {
        HStack(spacing: dp(8)) {
            if model.showsSwitch {
                SessionsPillsSwitch(model: model, phoneIcons: phoneIcons)
                    .fixedSize()
                    .layoutPriority(1)
                    .id("sessions.chip.switch")
                Spacer(minLength: dp(6))
            }
            if !model.bots.isEmpty {
                iosBotScopeDropdown()
                    .id("sessions.scope")
            }
            if inlineNew && model.showsInlineNew {
                iosStatusPill(.new, words: true)
                    .layoutPriority(1)
            }
            if inlineNew && !model.showsSwitch { Spacer(minLength: 0) }
        }
        .inkBotPickGlassRow()
    }

    /// Composable `[All Bots ⌄]` scope dropdown shared by iPhone Chats and Projects, styled identically to `SessionPill` / `MorePill`.
    private func iosBotScopeDropdown(leading: Bool = false) -> some View {
        let _ = BotFaces.shared.version
        let pickedBot = model.picked.flatMap { id in model.bots.first { $0.id == id } }
        let title = pickedBot?.name ?? String(localized: "All Bots")
        let height = SessionPill<EmptyView>.height
        let side = SessionPill<EmptyView>.faceSize
        let active = pickedBot != nil
        return HStack(spacing: dp(6)) {
            if let pickedBot {
                HeadImage(head: pickedBot.head, profile: pickedBot.id, size: side,
                          working: pickedBot.isWorking, phase: HeadView.phase(for: pickedBot.id))
            }
            Text(title)
                .font(Font.inkBot(Theme.isDesktop ? .footnote : .subheadline, weight: .medium))
                .foregroundStyle(active ? Theme.pickedPillInk : Color.inkBotLabel)
                .lineLimit(1)
                .truncationMode(.tail)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            Image(systemName: "chevron.down")
                .font(Font.inkBot(.caption2, weight: .semibold))
                .foregroundStyle(active ? Theme.pickedPillInk.opacity(0.68) : Color.inkBotLabel2)
        }
        .padding(.leading, pickedBot != nil ? (height - side) / 2 : dp(12))
        .padding(.trailing, dp(10))
        .padding(.vertical, dp(4))
        .frame(minHeight: height)
        .background {
            if Theme.isDesktop {
                RoundedRectangle(cornerRadius: DesktopRows.radius, style: .continuous).fill(active ? Color.inkBotTint : Color.inkBotFill3)
            }
        }
        .inkBotPickGlass(active, in: Capsule(), prominent: true)
        .frame(minHeight: dp(44))
        .contentShape(Rectangle())
        .accessibilityHidden(true)
        .overlay {
            SessionsScopeMenuButton(model: model, title: title, botsOnly: true)
        }
        .frame(maxWidth: model.showsSwitch ? dp(160) : nil, alignment: leading ? .leading : .trailing)
    }

    /// Adaptive triage strip shared by iPhone Chats and Projects: hides zero counts and collapses completely at Inbox Zero.
    /// Extra vertical padding inside the horizontal `ScrollView` (cancelled outside, as `JobEditorView.jobStripRoom`)
    /// gives iOS 26 Liquid Glass shadows full fade room without chopping them on a hard horizontal seam.
    private func iosTriageBar(underTopRow: Bool) -> some View {
        let shadowRoom = dp(16)
        return ScrollView(.horizontal) {
            HStack(spacing: dp(8)) {
                ForEach(triageStatus, id: \.self) { chip in
                    iosStatusPill(chip, words: true)
                }
            }
            .padding(.horizontal, Theme.isDesktop ? DesktopRows.gutter : 16)
            .padding(.top, (underTopRow ? 0 : DesktopRows.underBar) + shadowRoom)
            .padding(.bottom, shadowRoom)
            .inkBotPickGlassRow()
        }
        .scrollIndicators(.never)
        .inkBotScrollEdgeFade(width: dp(20), preservesGlass: true, verticalInset: shadowRoom)
        .padding(.vertical, -shadowRoom)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Sorts bots by urgency (`Needs You -> Working -> New -> Quiet`), preserving roster order inside each tier.
    nonisolated static func urgencySorted(_ bots: [SessionChipBot], counts: [String: [SessionStatusChip: Int]]) -> [SessionChipBot] {
        func tier(_ bot: SessionChipBot) -> Int {
            let c = counts[bot.id] ?? [:]
            if (c[.needsYou] ?? 0) > 0 { return 0 }
            if (c[.working] ?? 0) > 0 || bot.isWorking { return 1 }
            if (c[.new] ?? 0) > 0 { return 2 }
            return 3
        }
        return bots.enumerated().sorted { a, b in
            let ta = tier(a.element), tb = tier(b.element)
            return ta != tb ? ta < tb : a.offset < b.offset
        }.map(\.element)
    }

    private func iosStatusPill(_ chip: SessionStatusChip, words: Bool, caption: String? = nil) -> some View {
        let count = model.statusChips[chip] ?? 0
        let shortWord: String = switch chip {
        case .needsYou: String(localized: "Needs")
        case .working: String(localized: "Work")
        case .new: String(localized: "New")
        case .done: String(localized: "Done")
        }
        let spokenWord = Self.statusName(chip)
        let picked = model.status == chip
        let pillHeight = SessionPill<EmptyView>.height
        return Button {
            model.onPickStatus(picked ? nil : chip)
        } label: {
            HStack(spacing: words ? dp(6) : dp(4)) {
                StatusChipMark(chip: chip, picked: picked)
                Text(caption ?? (inlineNew && chip == .new ? (SessionsNewChip.caption(count) ?? shortWord) : (words ? "\(count) \(shortWord)" : "\(count)")))
                    .font(Font.inkBot(Theme.isDesktop ? .footnote : .subheadline, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(picked ? Theme.pickedPillInk : Color.inkBotLabel)
                    .lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .fixedSize()
            }
            .padding(.horizontal, words ? dp(12) : dp(10))
            .padding(.vertical, dp(4))
            .frame(minHeight: pillHeight)
            .background {
                if Theme.isDesktop {
                    RoundedRectangle(cornerRadius: DesktopRows.radius, style: .continuous).fill(picked ? Color.inkBotTint : Color.inkBotFill3)
                }
            }
            .inkBotPickGlass(picked, in: Capsule(), prominent: true)
            .frame(minHeight: dp(44))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .animation(InkBotMotion.reduced ? nil : .snappy(duration: 0.2), value: picked)
        .accessibilityLabel("\(spokenWord), \(count) \(count == 1 ? "chat" : "chats")")
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("sessions.chip.status.\(chip.rawValue)")
        .id("status-\(chip.rawValue)")
    }

    /// A head that is a plain circle (a round Shapes head with no backdrop, or any dot-matrix head: its LEDs sit in a
    /// round glow): its ring is a circle too. Every other head (a square, a pill, a star, a head on a tile) is ringed
    /// by a rounded square that clears its corners.
    static func isRound(_ head: Head) -> Bool {
        (head.theme == .shape && head.form == .round && head.tile == .none) || head.theme == .matrix
    }
}

/// Shared compact selector for favorites and choosing an agent for a new conversation.
struct SessionPill<Face: View>: View {
    var caption: String
    var name: String
    var picked: Bool
    var identifier: String
    var hasFace = false
    /// [sessions-fresh] The room before a small mark (a status chip's), in place of the face's.
    var lead: CGFloat? = nil
    var action: () -> Void
    @ViewBuilder var face: () -> Face

    /// [density] UI Scale in the iOS look too, but not Compact: the pills are controls, kept easy to tap and read beside
    /// the bar's buttons, and shrinking their one row saved about 6 pt (owner 2026-11-09).
    static var faceSize: CGFloat { Theme.isDesktop ? InkBotFont.scaled(20) : InkBotFont.scaled(24) }
    /// The pill's own height (its touch reaches 44 pt).
    static var height: CGFloat { Theme.isDesktop ? InkBotFont.scaled(28) : InkBotFont.scaled(34) }
    private var height: CGFloat { Self.height }

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(6)) {
                if hasFace { face() }
                Text(caption)
                    .font(Font.inkBot(Theme.isDesktop ? .footnote : .subheadline, weight: .medium))
                    .foregroundStyle(picked ? Theme.pickedPillInk : Color.inkBotLabel)
                    .lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(.leading, lead ?? (hasFace ? (height - Self.faceSize) / 2 : 14))
            .padding(.trailing, hasFace ? dp(12) : dp(14))
            .padding(.vertical, dp(4))                      // large text grows the pill, never touching its edge
            .frame(minHeight: height)
            .background {
                if Theme.isDesktop {
                    RoundedRectangle(cornerRadius: DesktopRows.radius, style: .continuous).fill(picked ? Color.inkBotTint : Color.inkBotFill3)
                }
            }
            // Owner 2026-11-01: the rows scroll under the rail (the bar is clear), so in the iOS look each pill is glass,
            // as the bar's buttons beside it are: a row passing under it is blurred, never read through a grey fill.
            .inkBotPickGlass(picked, in: Capsule(), prominent: true)
            // The touch reaches 44 pt tall around the 34 pt pill.
            .frame(minHeight: dp(44))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(InkBotMotion.reduced ? nil : .snappy(duration: 0.2), value: picked)
        .accessibilityLabel(name)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// Crisp rotated diamond mark reserved exclusively for `Needs You` (approval / user input required).
struct StatusDiamond: View {
    var size: CGFloat = dp(6.5)
    var color: Color = Color.inkBotOrange

    var body: some View {
        RoundedRectangle(cornerRadius: dp(2), style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(45))
            .accessibilityHidden(true)
    }
}

/// Unified spinning ring for all working states across Sessions (status chips, 12pt status rail, subtitles,
/// project rows, and project page counts). `neutral: true` draws in calm secondary ink (`InkBotPalette.label2`) so
/// Working never visually collides with New/Unread system blue.
struct StatusWorkingRing: View {
    var size: CGFloat = dp(11)
    var lineWidth: CGFloat = dp(1.6)
    var picked = false
    var neutral = false

    var body: some View {
        ProjectWorkingRing(diameter: size, picked: picked, neutral: neutral, lineWidth: lineWidth, showsCenter: true)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// [sessions-fresh] Strict encoding grammar marks: amber diamond (Needs You), neutral hollow spinning arc (Working),
/// blue dot (New), and archive glyph (Done).
struct StatusChipMark: View {
    var chip: SessionStatusChip
    var picked: Bool

    var body: some View {
        switch chip {
        case .needsYou:
            StatusDiamond(size: dp(6.5), color: picked ? Theme.pickedPillInk : Color.inkBotOrange)
        case .working:
            StatusWorkingRing(size: dp(11), lineWidth: dp(1.6), picked: picked, neutral: !picked)
        case .new:
            Circle().fill(picked ? Theme.pickedPillInk : Color.inkBotTint).frame(width: dp(7), height: dp(7))
        case .done:
            Image(systemName: "archivebox")
                .font(.system(size: dp(10), weight: .medium))   // a11y-font-ok: compact chip glyph
                .foregroundStyle(picked ? Theme.pickedPillInk : Color.inkBotLabel2)
        }
    }
}

/// [project-pills] A project pill's mark: what its chats are doing. Needs You an orange dot, Ready the tint's dot,
/// Working a concentric spinning ring orbiting the project's icon (custom or default folder), quiet a folder; archived
/// an archive box.
struct ProjectPillMark: View {
    var state: SessionProjectState
    var archived: Bool
    var picked: Bool
    /// [project-look] The project's own emoji, symbol and colour: they stand where the folder did; Needs You and Ready
    /// show a small dot on its corner, while Working frames the icon inside a concentric spinning ring.
    var look = ProjectLook()

    /// Whether this pill draws the orbiting working ring around its icon.
    nonisolated static func showsOrbitRing(state: SessionProjectState, archived: Bool) -> Bool {
        !archived && state == .working
    }

    /// Concentric diameter of the orbiting ring inside `SessionPill.height` (22 pt on iOS's 34 pt capsule, 20 pt on
    /// Desktop Look's 28 pt box, scaling with UI Scale).
    static var orbitDiameter: CGFloat {
        orbitDiameter(desktop: Theme.isDesktop, scale: InkBotFont.scale)
    }

    nonisolated static func orbitDiameter(desktop: Bool, scale: CGFloat) -> CGFloat {
        ((desktop ? 20 : 22) * scale * 2).rounded() / 2
    }

    static var orbitLineWidth: CGFloat {
        orbitLineWidth(desktop: Theme.isDesktop)
    }

    nonisolated static func orbitLineWidth(desktop: Bool) -> CGFloat {
        desktop ? 1.5 : 1.75
    }

    /// `ProjectLookMark.size` nested inside the orbiting ring (leaves clean clearance inside the stroke for colored
    /// folders, plain folders, emojis and SF Symbols alike).
    static var orbitIconSize: CGFloat {
        orbitIconSize(desktop: Theme.isDesktop)
    }

    nonisolated static func orbitIconSize(desktop: Bool) -> CGFloat {
        desktop ? 10.5 : 12
    }

    /// Leading inset for a project pill: concentric with the pill's left endcap when the orbiting ring shows
    /// (`(height - orbitDiameter) / 2`, 6 pt on iOS / 4 pt on Desktop Look) so working adds ~0 pt of pill width.
    static func pillLead(state: SessionProjectState, archived: Bool) -> CGFloat {
        pillLead(state: state, archived: archived,
                 pillHeight: SessionPill<EmptyView>.height, orbitDiameter: orbitDiameter)
    }

    nonisolated static func pillLead(state: SessionProjectState, archived: Bool,
                                     pillHeight: CGFloat, orbitDiameter: CGFloat) -> CGFloat {
        guard showsOrbitRing(state: state, archived: archived) else { return 12 }
        return max(4, ((pillHeight - orbitDiameter) / 2 * 2).rounded() / 2)
    }

    var body: some View {
        let pickedInk = Theme.pickedPillInk
        let ink = picked ? pickedInk : Color.inkBotLabel
        Group {
            if archived {
                Image(systemName: "archivebox").font(Font.inkBotSystem(size: InkBotFont.scaled(13), weight: .medium)).foregroundStyle(ink.opacity(0.68))
            } else if Self.showsOrbitRing(state: state, archived: archived) {
                let diameter = Self.orbitDiameter
                ZStack {
                    ProjectWorkingRing(diameter: diameter, picked: picked, lineWidth: Self.orbitLineWidth)
                    ProjectLookMark(look: look, size: Self.orbitIconSize,
                                    ink: picked ? pickedInk : nil, defaultFilled: picked)
                }
                .frame(width: diameter, height: diameter)
            } else if !look.isEmpty {
                // On a picked pill a colour would fight the tint: the folder takes the pill's ink (an emoji keeps its own).
                ProjectLookMark(look: look, size: 15, ink: picked ? pickedInk : nil)
                    .overlay(alignment: .topTrailing) {
                        Group {
                            switch state {
                            case .needsYou: Circle().fill(picked ? pickedInk : Color.inkBotOrange).frame(width: dp(7), height: dp(7))
                            case .ready: Circle().fill(picked ? pickedInk : Color.inkBotTint).frame(width: dp(7), height: dp(7))
                            case .working, .quiet: EmptyView()
                            }
                        }
                        .offset(x: dp(3), y: -3)
                    }
            } else {
                switch state {
                case .needsYou: Circle().fill(picked ? pickedInk : Color.inkBotOrange).frame(width: dp(8), height: dp(8))
                case .ready: Circle().fill(picked ? pickedInk : Color.inkBotTint).frame(width: dp(8), height: dp(8))
                case .working, .quiet:
                    Image(systemName: picked ? "folder.fill" : "folder")
                        .font(Font.inkBotSystem(size: InkBotFont.scaled(14), weight: .medium))
                        .foregroundStyle(picked ? pickedInk : Color.inkBotLabel2)
                }
            }
        }
        .frame(minWidth: dp(14))
        .accessibilityHidden(true)
    }
}

/// [project-pills] Concentric spinning ring framing a working project pill's icon: Core Animation rotation at
/// 60–120 Hz on the render server, restarting cleanly on window attach and foreground return; still under Reduce
/// Motion so active work stays legible without motion.
struct ProjectWorkingRing: UIViewRepresentable {
    var diameter: CGFloat
    var picked: Bool
    var neutral = false
    var lineWidth: CGFloat = ProjectPillMark.orbitLineWidth
    var showsCenter = false

    func makeUIView(context: Context) -> ProjectWorkingRingView { ProjectWorkingRingView() }

    func updateUIView(_ view: ProjectWorkingRingView, context: Context) {
        let _ = Theme.touch()
        view.picked = picked
        view.neutral = neutral
        view.showsCenter = showsCenter
        view.softPaperPicked = Theme.paperPills == .soft
        view.lineWidth = lineWidth
        view.paint()
        view.syncAnimation()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ProjectWorkingRingView, context: Context) -> CGSize {
        CGSize(width: diameter, height: diameter)
    }
}

typealias ProjectWorkingRingView = WorkProgressOrb

/// The list's empty state when the filters (or a chip) leave nothing (§6.3).
/// A chip alone (`bot`, its name) says the bot has no chats yet and offers New Chat with it; Clear Filters still clears
/// the chip.
struct SessionsNoMatchView: View {
    var bot: String? = nil
    var compose: (() -> Void)? = nil
    var clear: () -> Void

    var body: some View {
        // [design-study step 2] The one empty state (`InkBotEmptyStateView`).
        InkBotEmptyStateView(symbol: bot == nil ? "line.3.horizontal.decrease.circle" : "bubble.left.and.bubble.right",
                         title: bot.map { String(localized: "\($0) Has No Chats Yet") } ?? String(localized: "No Matching Chats"),
                         text: bot.map { String(localized: "New chats you start with \($0) appear here.") } ?? String(localized: "No chats match these filters.")) {
            if let bot, let compose {
                Button("New Chat with \(bot)", action: compose)
                    .inkBotGlassButtonStyle()
                    .accessibilityIdentifier("sessions.empty.compose")
            }
            Button("Clear Filters", action: clear)
                .inkBotGlassButtonStyle()
                .accessibilityIdentifier("sessions.empty.clear")
        }
    }
}

// MARK: - Item 20: a short fade where a horizontally scrolling chip row has more past the edge

/// Which edges currently have more content past them (so the fade only shows there).
private struct ScrollEdgeFadeState: Equatable {
    var leading = false
    var trailing = false
}

/// Pure rule for whether `inkBotScrollEdgeFade` applies a `.mask(...)`: skips masking when `preservesGlass` is set and
/// live Liquid Glass is active (masking a `GlassEffectContainer` flattens untinted `Glass.regular` to invisible).
nonisolated enum ScrollEdgeFadeRule {
    static func appliesMask(width: CGFloat, preservesGlass: Bool, desktop: Bool, flatPicks: Bool, flatPills: Bool) -> Bool {
        guard width > 0 else { return false }
        if preservesGlass && !desktop && !flatPicks && !flatPills { return false }
        return true
    }
}

private struct ScrollEdgeFade: ViewModifier {
    var width: CGFloat = dp(20)
    var preservesGlass = false
    var verticalInset: CGFloat = 0
    @Environment(\.inkBotFlatPicks) private var flatPicks
    @State private var state = ScrollEdgeFadeState()

    @ViewBuilder func body(content: Content) -> some View {
        let _ = Theme.touch()
        if ScrollEdgeFadeRule.appliesMask(width: width, preservesGlass: preservesGlass,
                                          desktop: Theme.isDesktop, flatPicks: flatPicks, flatPills: Theme.flatPills) {
            content
                .onScrollGeometryChange(for: ScrollEdgeFadeState.self) { geometry in
                    ScrollEdgeFadeState(
                        leading: geometry.contentOffset.x > geometry.contentInsets.leading + 0.5,
                        trailing: geometry.contentOffset.x < geometry.contentSize.width - geometry.containerSize.width - geometry.contentInsets.trailing - 0.5)
                } action: { _, next in state = next }
                .mask(alignment: .leading) {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: state.leading ? width : 0)
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: state.trailing ? width : 0)
                    }
                }
        } else if width > 0 && !Backdrop.app.shows {
            // Preserve live Liquid Glass (no `.mask` over `GlassEffectContainer`) while softening clipped edges over solid pages.
            content
                .onScrollGeometryChange(for: ScrollEdgeFadeState.self) { geometry in
                    ScrollEdgeFadeState(
                        leading: geometry.contentOffset.x > geometry.contentInsets.leading + 0.5,
                        trailing: geometry.contentOffset.x < geometry.contentSize.width - geometry.containerSize.width - geometry.contentInsets.trailing - 0.5)
                } action: { _, next in state = next }
                .overlay {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [Color.inkBotPage, Color.inkBotPage.opacity(0)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: state.leading ? width : 0)
                        Spacer(minLength: 0)
                        LinearGradient(colors: [Color.inkBotPage.opacity(0), Color.inkBotPage], startPoint: .leading, endPoint: .trailing)
                            .frame(width: state.trailing ? width : 0)
                    }
                    .padding(.vertical, verticalInset)
                    .allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}

extension View {
    /// A chip row cut off flat at the screen edge read as clipping, not more to scroll to (item 20): a short fade on
    /// the trailing edge while more chips lie off screen, and on the leading edge once scrolled.
    /// Pass `preservesGlass: true` on rails carrying live Liquid Glass pills so the mask never flattens the glass.
    func inkBotScrollEdgeFade(width: CGFloat = 20, preservesGlass: Bool = false, verticalInset: CGFloat = 0) -> some View {
        modifier(ScrollEdgeFade(width: width, preservesGlass: preservesGlass, verticalInset: verticalInset))
    }
}

/// [mac-scope-menu] The Mac's "All Bots" / "All Projects" menu: a clear button over the drawn one, opening a UIKit
/// menu built when it opens (faces, subtitles and the submenu SwiftUI's picker could not draw).
struct SessionsScopeMenuButton: UIViewRepresentable {
    var model: SessionsHeaderModel
    var title: String
    /// Forces the menu to list bots even when `model.pills == .projects` (for `2A` composable bot scope & Mac queue).
    var botsOnly = false
    var phoneFilters = false
    /// The pointer came over the button, or left it.
    var onHover: (Bool) -> Void = { _ in }

    final class Coordinator: NSObject {
        var onHover: (Bool) -> Void = { _ in }
        @objc func hovered(_ hover: UIHoverGestureRecognizer) {
            switch hover.state {
            case .began, .changed: onHover(true)
            default: onHover(false)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom).inkBotPad()
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "pages.scope"
        #if targetEnvironment(macCatalyst)
        MacHover.drawsOwnHover(button)   // SwiftUI draws the pill's hover via onHover
        #endif
        button.addGestureRecognizer(UIHoverGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hovered)))
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.onHover = onHover
        let model = model
        let botsOnly = botsOnly
        let phoneFilters = phoneFilters
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak button] done in
            let traits = button?.traitCollection ?? .current
            let dark = traits.userInterfaceStyle == .dark
            let scale = traits.displayScale
            if phoneFilters {
                done(model.phoneFilterElements(dark: dark, scale: scale))
                return
            }
            done(botsOnly ? model.botMenuElements(dark: dark, scale: scale) : model.scopeMenuElements(dark: dark, scale: scale))
        }])
        button.accessibilityLabel = title
        if phoneFilters {
            button.accessibilityHint = String(localized: "Filter")
            button.isSelected = model.botPicked || model.phoneStatus != nil
            return
        }
        button.accessibilityHint = (!botsOnly && model.pills == .projects) ? String(localized: "Picks a project") : String(localized: "Picks a bot")
        button.isSelected = botsOnly ? model.picked != nil : (model.pills == .projects ? !model.pickedProjects.isEmpty : model.picked != nil)
        #if targetEnvironment(macCatalyst)
        button.toolTip = title
        #endif
    }
}

extension SessionsHeaderModel {
    /// "1 needs you · 2 working · 1 new"; nil when nothing is going on.
    nonisolated static func countWords(_ counts: [SessionStatusChip: Int]) -> String? {
        var parts: [String] = []
        if let needs = counts[.needsYou], needs > 0 { parts.append(needs == 1 ? String(localized: "1 needs you") : String(localized: "\(needs) need you")) }
        if let working = counts[.working], working > 0 { parts.append(String(localized: "\(working) working")) }
        if let new = counts[.new], new > 0 { parts.append("\(new) new") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A project's row: what its bots are doing there ("Needs you · Working"); nil when quiet.
    nonisolated static func projectWords(_ project: SessionProjectPill) -> String? {
        var parts: [String] = []
        if project.states.contains(.needsYou) { parts.append(String(localized: "Needs you")) }
        if project.states.contains(.working) { parts.append(String(localized: "Working")) }
        if project.states.contains(.ready) { parts.append(String(localized: "New")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// [mac-scope-button] The button's words: the picked project or bot, else every one. [bot-home] Home's page (opened
    /// from its row; Home has no pill and no row in the menu) says Home: it read "All Projects" over one bot's chats.
    nonisolated static func scopeTitle(projects: Bool, pickedProjects: Set<String>, labels: [(key: String, label: String)], bot: String?) -> String {
        guard projects else { return bot ?? String(localized: "All Bots") }
        guard pickedProjects.count == 1, let key = pickedProjects.first else { return String(localized: "All Projects") }
        if key == SessionProjects.homeKey { return SessionProjects.homeLabel }
        return labels.first { $0.key == key }?.label ?? String(localized: "All Projects")
    }

    /// The menu's rows: All, then each bot with its face and counts (or each project with its folder and states, the
    /// archived ones in a submenu). The picked one is checked.
    func scopeMenuElements(dark: Bool, scale: CGFloat) -> [UIMenuElement] {
        if pills == .projects {
            let one = pickedProjects.count == 1 ? pickedProjects.first : nil
            let all = UIAction(title: String(localized: "All Projects"), image: UIImage(systemName: "square.stack"), state: one == nil ? .on : .off) { [weak self] _ in self?.onPickProject(nil) }
            func row(_ project: SessionProjectPill) -> UIAction {
                let action = UIAction(title: project.entry.displayName, image: UIImage(systemName: projectLooks[project.key]?.symbol ?? "folder"),
                                      state: one == project.key ? .on : .off) { [weak self] _ in self?.onPickProject(project.key) }
                if let words = Self.projectWords(project) { action.accessibilityHint = words }
                return action
            }
            let live = projects.filter { !$0.archived }.map(row)
            let archived = projects.filter(\.archived).map(row)
            var out: [UIMenuElement] = [all]
            if !live.isEmpty { out.append(UIMenu(options: .displayInline, children: live)) }
            if !archived.isEmpty {
                out.append(UIMenu(title: String(localized: "Archived"), image: UIImage(systemName: "archivebox"), children: archived))
            }
            return out
        }
        return botMenuElements(dark: dark, scale: scale)
    }

    var usesPhoneFilterMenu: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && pills == .bots && !projectSearch && !onPage
    }

    var phoneStatus: SessionStatusChip? { status }

    func phoneFilterElements(dark: Bool, scale: CGFloat) -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        if botPicked || phoneStatus != nil {
            let clear = UIAction(title: String(localized: "Clear Filters"), image: UIImage(systemName: "xmark")) { [weak self] _ in
                guard let self else { return }
                self.onPickAll()
            }
            clear.accessibilityIdentifier = SessionsHeaderView.allId
            items.append(clear)
        }
        let statuses = shownStatus.map { chip in
            let name = SessionsHeaderView.phoneStatusName(chip)
            let title = String(localized: "\(name) (\(statusChips[chip] ?? 0))")
            let action = UIAction(title: title, state: status == chip ? .on : .off) { [weak self] _ in
                self?.onPickStatus(self?.status == chip ? nil : chip)
            }
            action.accessibilityIdentifier = "sessions.chip.status.\(chip.rawValue)"
            return action
        }
        if !statuses.isEmpty {
            items.append(UIMenu(title: String(localized: "Status"), options: .displayInline, children: statuses))
        }
        if bots.count > 1 {
            items.append(UIMenu(title: String(localized: "Bots"), options: .displayInline, children: botMenuElements(dark: dark, scale: scale, toggle: true)))
        }
        return items
    }

    /// Always builds the bots scope menu (used by iPhone Chats & Projects `[All Bots ⌄]` and Mac Queue `[All Bots ⌄]`),
    /// sorted by urgency (`Needs You -> Working -> New -> Quiet`) so active bots surface at the top.
    func botMenuElements(dark: Bool, scale: CGFloat, toggle: Bool = false) -> [UIMenuElement] {
        let all = UIAction(title: String(localized: "All Bots"), image: UIImage(systemName: "person.2"), state: picked == nil ? .on : .off) { [weak self] _ in
            self?.onPick(nil)
        }
        var total: [SessionStatusChip: Int] = [:]
        for counts in botCounts.values { for (chip, count) in counts { total[chip, default: 0] += count } }
        if let words = Self.countWords(total) { all.accessibilityHint = words }
        let sortedBots = SessionsHeaderView.urgencySorted(bots, counts: botCounts)
        let rows: [UIMenuElement] = sortedBots.map { bot in
            let image = face(bot.id, 18, dark, scale)?.withRenderingMode(.alwaysOriginal)
            let action = UIAction(title: bot.name, image: image, state: picked == bot.id ? .on : .off) { [weak self] _ in
                self?.onPick(toggle && self?.picked == bot.id ? nil : bot.id)
            }
            if toggle { action.accessibilityIdentifier = "sessions.chip.\(bot.id)" }
            if let words = Self.countWords(botCounts[bot.id] ?? [:]) { action.accessibilityHint = words }
            return action
        }
        return [all, UIMenu(options: .displayInline, children: rows)]
    }

    /// A photo as a circle, as a face is drawn beside a name.
    private static let circledCache = NSMapTable<UIImage, NSMutableDictionary>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    static func circled(_ image: UIImage, side: CGFloat, scale: CGFloat) -> UIImage {
        let sizeKey = "\(Int((side * 10).rounded()))x\(Int((scale * 10).rounded()))" as NSString
        if let perImage = circledCache.object(forKey: image), let hit = perImage[sizeKey] as? UIImage {
            return hit
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).addClip()
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let perImage = circledCache.object(forKey: image) ?? {
            let dict = NSMutableDictionary()
            circledCache.setObject(dict, forKey: image)
            return dict
        }()
        perImage[sizeKey] = rendered
        return rendered
    }
}

/// [mac-top] The Mac row's controls share one height, corner and type size (the switch, the menu, the counts).
@MainActor enum SessionsMacControl {
    /// Uses `MacForm.controlHeight` so the Sessions controls stay one height across Native and Desktop looks (no 13% drift).
    static var height: CGFloat { MacForm.controlHeight }
    static let radius: CGFloat = MacRadius.chip
    static var font: Font { Font.inkBot(.subheadline, weight: .medium) }
}

struct SessionsPillsSwitch: View {
    var model: SessionsHeaderModel
    /// [mac-top] The Mac's switch names its sides; icons default off for a clean native segmented control.
    var macIcons = false
    /// On iPhone/iPad, icons show beside Chats and Projects (falling back to words-only only if horizontal space overflows).
    var phoneIcons = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.inkBotFlatPicks) private var flatPicks

    var body: some View {
        if DeviceWord.isMac { macBody } else { phoneBody }
    }

    /// [mac-top] Owner 2026-11-19: the Mac's switch is a segmented control of the menu's height and corner beside it (it
    /// was the iPhone's 44 pt glass capsule, a second style of control in one row). The view shown is a raised grey
    /// segment, never the tint. [switch-sides] Each segment goes to its own view, the one shown to its home, as on the
    /// iPhone.
    private var macBody: some View {
        let inner = SessionsMacControl.radius - dp(2)
        let selectedIndex = model.switchShows(.projects) ? 1 : 0
        return SegmentedThumbLayout(selectedIndex: selectedIndex) {
            RoundedRectangle(cornerRadius: inner, style: .continuous)
                .fill(Color.inkBotLabel.opacity(0.12))
            macSwitchButton(.bots)
            macSwitchButton(.projects)
        }
        .animation(InkBotMotion.swiftUI(Self.switchSpring), value: selectedIndex)
        .padding(dp(2))
        .frame(height: SessionsMacControl.height)
        .background(Color.inkBotFill3, in: RoundedRectangle(cornerRadius: SessionsMacControl.radius, style: .continuous))
    }

    private func macSwitchButton(_ view: SessionPills) -> some View {
        let here = model.switchShows(view)
        return Button { model.onSwitch(view) } label: {
            HStack(spacing: dp(4)) {
                if macIcons {
                    Image(systemName: model.switchSymbol(view)).font(Font.inkBotSystem(size: InkBotFont.scaled(11), weight: .medium))
                }
                Text(model.switchWord(view)).lineLimit(1).fixedSize()
            }
            .font(SessionsMacControl.font)
            .foregroundStyle(here ? Color.inkBotLabel : Color.inkBotLabel2)
            .padding(.horizontal, dp(8))
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(here ? model.switchWord(view) + String(localized: ": back to the top") : String(localized: "Show ") + model.switchWord(view))
        .modifier(SwitchSideAccessibility(word: model.switchWord(view), identifier: model.switchIdentifier(view), here: here))
    }

    /// Fluid spring for the sliding selection pill: matches the 0.36 s list pager slide with a gentle cushion
    /// (~0.5 pt overshoot, staying well inside the 2 pt track inset). Always wrapped in `InkBotMotion.swiftUI(...)`.
    private static let switchSpring: Animation = .spring(duration: 0.36, bounce: 0.14)

    /// Joined Liquid Glass toggle (`[Chats | Projects]`) styled to match the app-wide `SessionPill` chrome on Tiles,
    /// Tasks, and Favorites: clear untinted Liquid Glass track (matching `[All Bots ⌄]` and unselected page pills) with
    /// the active side highlighted in the same accent blue (`Color.inkBotTint` / dark-adjusted tint) and `Theme.pickedPillInk`.
    private var phoneBody: some View {
        Group {
            let _ = Theme.touch()
            let glass = !Theme.isDesktop && !flatPicks && !Theme.flatPills
            let dark = colorScheme == .dark
            let paper = Theme.paperPills
            let thumbFill: Color = {
                if !Theme.isDesktop && (flatPicks || Theme.flatPills), paper == .soft {
                    return Color(uiColor: InkBotPalette.iconTile)
                }
                if glass && dark && Theme.inkIcons == nil {
                    return Color.inkBotTint.mix(with: .black, by: 0.3)
                }
                if !Theme.isDesktop && (flatPicks || Theme.flatPills) && dark && paper == nil {
                    return Color.inkBotTint.mix(with: .black, by: 0.3)
                }
                return Color.inkBotTint
            }()
            let side: CGFloat = Theme.isDesktop ? InkBotFont.scaled(24) : InkBotFont.scaled(30)
            let half = side + dp(8)
            // Each side's touch reaches this far past the capsule (into the rail's margin, and the gap before the
            // next control), so it is 44 pt wide as every pill's is.
            let reach = max(0, 44 - half - 2)
            let touch: CGFloat = dp(44)
            let views: [SessionPills] = [.bots, .projects]
            let selectedIndex = model.switchShows(.projects) ? 1 : 0
            let opaqueThumb = paper != .soft
            Group {
                if opaqueThumb {
                    // Single persistent blue pill sliding smoothly across the track, with the selected white ink
                    // masked to the exact sliding pill so every pixel inside the pill stays crisp white mid-flight.
                    SegmentedThumbLayout(selectedIndex: selectedIndex) {
                        thumbBackground(fill: thumbFill)
                            .zIndex(1)
                        switchSide(.bots, here: false, half: half, side: side)
                            .zIndex(0)
                        switchSide(.projects, here: false, half: half, side: side)
                            .zIndex(0)
                    }
                    .overlay {
                        HStack(spacing: 0) {
                            switchSide(.bots, here: true, half: half, side: side)
                            switchSide(.projects, here: true, half: half, side: side)
                        }
                        .mask {
                            SegmentedThumbLayout(selectedIndex: selectedIndex) {
                                thumbBackground(fill: .black)
                                switchSide(.bots, here: false, half: half, side: side).hidden()
                                switchSide(.projects, here: false, half: half, side: side).hidden()
                            }
                        }
                    }
                } else {
                    SegmentedThumbLayout(selectedIndex: selectedIndex) {
                        thumbBackground(fill: thumbFill)
                        switchSide(.bots, here: selectedIndex == 0, half: half, side: side)
                        switchSide(.projects, here: selectedIndex == 1, half: half, side: side)
                    }
                }
            }
            .animation(InkBotMotion.swiftUI(Self.switchSpring), value: selectedIndex)
            .padding(dp(2))
            .background {
                if Theme.isDesktop {
                    RoundedRectangle(cornerRadius: DesktopRows.radius, style: .continuous).fill(Color.inkBotFill3)
                }
            }
            .inkBotPickGlass(false, in: Capsule(), prominent: true)
            .accessibilityHidden(true)
            .frame(height: touch)
            // [switch-sides] The touch: a clear button over each side (its own drawing, unseen, sizes it), the outer one
            // reaching past its end of the capsule. Each goes to its own view; the side shown goes to that view's home.
            .overlay {
                HStack(spacing: 0) {
                    ForEach(views, id: \.self) { view in
                        Button {
                            model.onSwitch(view)
                        } label: {
                            switchSide(view, here: model.switchShows(view), half: half, side: side).hidden()
                                .padding(view == .bots ? .leading : .trailing, 2 + reach)
                                .frame(height: touch)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(SwitchSideAccessibility(word: model.switchWord(view), identifier: model.switchIdentifier(view),
                                                          here: model.switchShows(view)))
                    }
                }
                .fixedSize()
            }
        }
    }

    /// [chats-switch] A tester, 2026-11-20: the switch's left side is "Chats", told apart from the bots themselves (the
    /// Bots tab, a bot's own sessions), with the Sessions tab's chat bubbles for its glyph; it was "Bots" and the
    /// robot. The view's value is still `SessionPills.bots` and its button `sessions.pills.bots`; the rail of bot
    /// pills (and its All Bots) is still the bots'.
    static func word(_ view: SessionPills) -> String { view == .bots ? String(localized: "Chats") : String(localized: "Projects") }
    static func symbol(_ view: SessionPills) -> String { view == .bots ? "bubble.left.and.bubble.right" : "folder" }

    /// [switch-thumb] The side shown: concentric with the track (the Desktop Look's box, else the glass capsule).
    @ViewBuilder private func thumbBackground(fill: Color) -> some View {
        if Theme.isDesktop {
            RoundedRectangle(cornerRadius: max(2, DesktopRows.radius - 2), style: .continuous).fill(fill)
        } else {
            Capsule().fill(fill)
        }
    }

    /// One side of the switch: its icon (when shown) and name, styled with `SessionPill` typography and ink.
    private func switchSide(_ view: SessionPills, here: Bool, half: CGFloat, side: CGFloat) -> some View {
        HStack(spacing: dp(6)) {
            if phoneIcons {
                Image(systemName: model.switchSymbol(view))
                    .font(Font.inkBot(Theme.isDesktop ? .caption : .footnote, weight: .semibold))
                    .foregroundStyle(here ? Theme.pickedPillInk : Color.inkBotLabel2)
            }
            Text(model.switchWord(view))
                .font(Font.inkBot(Theme.isDesktop ? .footnote : .subheadline, weight: .medium))
                .foregroundStyle(here ? Theme.pickedPillInk : Color.inkBotLabel)
                .lineLimit(1)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .fixedSize()
        }
        .padding(.horizontal, phoneIcons ? dp(10) : dp(12))
        .frame(minWidth: half, minHeight: side, maxHeight: side)
    }

}

/// [chats-switch] Places two horizontal segments side by side and a single persistent thumb view aligned to the
/// selected segment. Changing `selectedIndex` smoothly animates both the thumb's x-origin and width across the track
/// without tearing down or crossfading the thumb, preserving spring velocity on rapid toggles.
private struct SegmentedThumbLayout: Layout {
    var selectedIndex: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 3 else { return .zero }
        let first = subviews[1].sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        let second = subviews[2].sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        return CGSize(width: first.width + second.width, height: max(first.height, second.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 3 else { return }
        let first = subviews[1].sizeThatFits(ProposedViewSize(width: nil, height: bounds.height))
        let second = subviews[2].sizeThatFits(ProposedViewSize(width: nil, height: bounds.height))
        let height = bounds.height
        let thumbX = selectedIndex == 0 ? bounds.minX : bounds.minX + first.width
        let thumbWidth = selectedIndex == 0 ? first.width : second.width
        subviews[0].place(
            at: CGPoint(x: thumbX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: thumbWidth, height: height)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: first.width, height: height)
        )
        subviews[2].place(
            at: CGPoint(x: bounds.minX + first.width, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: second.width, height: height)
        )
    }
}

/// [projects-tidy] The scope menu's name, never narrower than `least` (or than itself, when shorter): "All Projects"
/// whole, a long project's name down to its first dozen letters. Past that it is cut as any text is.
private struct ScopeNameKeep: Layout {
    var least: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        let floor = min(ideal.width, least)
        guard let width = proposal.width else { return ideal }
        return CGSize(width: min(ideal.width, max(width, floor)), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// [switch-sides] One side of the Chats | Projects switch to VoiceOver: its view's name, selected while shown (a tap
/// there goes to that view's home). Its id is the view's (`sessions.pills.bots` is the Chats side).
private struct SwitchSideAccessibility: ViewModifier {
    let word: String
    let identifier: String
    let here: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(word)
            .accessibilityAddTraits(here ? .isSelected : [])
            .accessibilityHint(here ? String(localized: "Back to the top of ") + word : "")
            .accessibilityIdentifier(identifier)
    }
}

/// Pure UIKit minimal underline tabs (`Chats [N]` | `Projects`) mounted in the Mac Sessions navigation bar.
/// Uses plain `UIView` controls instead of a `UIHostingController` so placing it inside `UIBarButtonItem(customView:)`
/// never triggers `UIViewControllerHierarchyInconsistency` when `UINavigationController` moves across tab transitions.
@MainActor
final class MacChatsProjectsTabsView: UIView {
    var onSwitch: (SessionPills) -> Void = { _ in }

    private let stack = UIStackView()
    private let chatsButton = UIButton(type: .custom)
    private let chatsRow = UIStackView()
    private let chatsLabel = UILabel()
    private let countPill = UIView()
    private let countLabel = UILabel()
    private let projectsButton = UIButton(type: .custom)
    private let projectsLabel = UILabel()
    private let underlineView = UIView()

    private var activePills: SessionPills = .bots
    private var showProjects = false
    private var unreadCount = 0
    private var hovered: SessionPills?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        translatesAutoresizingMaskIntoConstraints = false

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = dp(16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        chatsRow.axis = .horizontal
        chatsRow.alignment = .center
        chatsRow.spacing = dp(4)
        chatsRow.isUserInteractionEnabled = false
        chatsRow.translatesAutoresizingMaskIntoConstraints = false

        chatsLabel.text = String(localized: "Chats")
        chatsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        chatsLabel.setContentHuggingPriority(.required, for: .horizontal)
        chatsRow.addArrangedSubview(chatsLabel)

        countPill.isUserInteractionEnabled = false
        countPill.translatesAutoresizingMaskIntoConstraints = false
        countPill.isHidden = true
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.textAlignment = .center
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countPill.addSubview(countLabel)
        NSLayoutConstraint.activate([
            countLabel.leadingAnchor.constraint(equalTo: countPill.leadingAnchor, constant: dp(6)),
            countLabel.trailingAnchor.constraint(equalTo: countPill.trailingAnchor, constant: -dp(6)),
            countLabel.topAnchor.constraint(equalTo: countPill.topAnchor, constant: dp(1)),
            countLabel.bottomAnchor.constraint(equalTo: countPill.bottomAnchor, constant: -dp(1)),
        ])
        chatsRow.addArrangedSubview(countPill)

        chatsButton.translatesAutoresizingMaskIntoConstraints = false
        chatsButton.accessibilityIdentifier = "sessions.mac.tab.bots"
        chatsButton.addSubview(chatsRow)
        chatsButton.addAction(UIAction { [weak self] _ in self?.onSwitch(.bots) }, for: .touchUpInside)
        chatsButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hoverChats(_:))))
        NSLayoutConstraint.activate([
            chatsRow.leadingAnchor.constraint(equalTo: chatsButton.leadingAnchor),
            chatsRow.trailingAnchor.constraint(equalTo: chatsButton.trailingAnchor),
            chatsRow.centerYAnchor.constraint(equalTo: chatsButton.centerYAnchor),
            chatsButton.heightAnchor.constraint(equalToConstant: dp(32)),
        ])

        projectsLabel.text = String(localized: "Projects")
        projectsLabel.isUserInteractionEnabled = false
        projectsLabel.translatesAutoresizingMaskIntoConstraints = false
        projectsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        projectsLabel.setContentHuggingPriority(.required, for: .horizontal)
        projectsButton.translatesAutoresizingMaskIntoConstraints = false
        projectsButton.accessibilityIdentifier = "sessions.mac.tab.projects"
        projectsButton.addSubview(projectsLabel)
        projectsButton.addAction(UIAction { [weak self] _ in self?.onSwitch(.projects) }, for: .touchUpInside)
        projectsButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hoverProjects(_:))))
        NSLayoutConstraint.activate([
            projectsLabel.leadingAnchor.constraint(equalTo: projectsButton.leadingAnchor),
            projectsLabel.trailingAnchor.constraint(equalTo: projectsButton.trailingAnchor),
            projectsLabel.centerYAnchor.constraint(equalTo: projectsButton.centerYAnchor),
            projectsButton.heightAnchor.constraint(equalToConstant: dp(32)),
        ])

        stack.addArrangedSubview(chatsButton)
        stack.addArrangedSubview(projectsButton)

        underlineView.isUserInteractionEnabled = false
        underlineView.layer.cornerCurve = .continuous
        addSubview(underlineView)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: dp(32)),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.applyStyle()
        }
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(pills: SessionPills, showProjects: Bool, unreadCount: Int, animated: Bool) {
        let pillsChanged = activePills != pills
        let layoutChanged = self.showProjects != showProjects || self.unreadCount != unreadCount
        activePills = pills
        self.showProjects = showProjects
        self.unreadCount = unreadCount

        projectsButton.isHidden = !showProjects
        countPill.isHidden = unreadCount <= 0
        if unreadCount > 0 { countLabel.text = "\(unreadCount)" }

        applyStyle()
        if layoutChanged {
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
        if pillsChanged && animated && !InkBotMotion.reduced && window != nil {
            UIView.animate(withDuration: InkBotMotion.pane, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.positionUnderline()
            }
        } else {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        countPill.layer.cornerRadius = countPill.bounds.height / 2
        positionUnderline()
    }

    private func positionUnderline() {
        let target: UIView = (activePills == .projects && !projectsButton.isHidden) ? projectsButton : chatsButton
        let rect = target.convert(target.bounds, to: self)
        let h = dp(2)
        underlineView.frame = CGRect(x: rect.minX, y: bounds.height - h, width: rect.width, height: h)
        underlineView.layer.cornerRadius = h / 2
    }

    private func applyStyle() {
        let subSize = InkBotFont.preferred(.subheadline).pointSize
        let chatsActive = activePills == .bots || !showProjects
        let projectsActive = activePills == .projects && showProjects

        chatsLabel.font = InkBotFont.face(ofSize: subSize, weight: chatsActive ? .semibold : .medium)
        chatsLabel.textColor = chatsActive ? InkBotPalette.label : (hovered == .bots ? InkBotPalette.label.withAlphaComponent(0.80) : InkBotPalette.label2)
        chatsButton.accessibilityLabel = unreadCount > 0 ? String(localized: "Chats, \(unreadCount) unread") : String(localized: "Chats")
        chatsButton.accessibilityTraits = chatsActive ? [.button, .selected] : [.button]
        chatsButton.toolTip = chatsActive ? String(localized: "Chats: back to top") : String(localized: "Show Chats")

        projectsLabel.font = InkBotFont.face(ofSize: subSize, weight: projectsActive ? .semibold : .medium)
        projectsLabel.textColor = projectsActive ? InkBotPalette.label : (hovered == .projects ? InkBotPalette.label.withAlphaComponent(0.80) : InkBotPalette.label2)
        projectsButton.accessibilityLabel = String(localized: "Projects")
        projectsButton.accessibilityTraits = projectsActive ? [.button, .selected] : [.button]
        projectsButton.toolTip = projectsActive ? String(localized: "Projects: back to top") : String(localized: "Show Projects")

        countLabel.font = InkBotFont.monoDigit(ofSize: InkBotFont.preferred(.caption2).pointSize, weight: .bold)
        countLabel.textColor = InkBotPalette.tintText
        countPill.backgroundColor = InkBotPalette.tint.withAlphaComponent(0.18)
        underlineView.backgroundColor = InkBotPalette.tint
    }

    @objc private func hoverChats(_ gesture: UIHoverGestureRecognizer) {
        updateHover(.bots, state: gesture.state)
    }

    @objc private func hoverProjects(_ gesture: UIHoverGestureRecognizer) {
        updateHover(.projects, state: gesture.state)
    }

    private func updateHover(_ side: SessionPills, state: UIGestureRecognizer.State) {
        let next: SessionPills? = switch state {
        case .began, .changed: side
        default: hovered == side ? nil : hovered
        }
        guard next != hovered else { return }
        hovered = next
        applyStyle()
    }
}
