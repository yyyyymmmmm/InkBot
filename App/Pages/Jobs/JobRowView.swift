// Phone task cards share their title and timing across the overview and the schedule list.
import SwiftUI

struct JobRowModel: Hashable {
    var key: String
    var title: String
    var subtitle: String
    var failure: JobFailure?
    var running: Bool
    var paused: Bool
    var overdue = false
    var wrapsSchedule = false
    /// [jobs-edge] When it runs next (or how late, or how long it has run), at the row's trailing edge.
    var edge: JobWords.RowEdge?
    /// [jobfaces] The bot that owns the job, and its head as the bot list has it (nil before the bots load).
    var owner = ""
    var head: JSONValue?

    var lead: JobWords.RowLead { JobWords.rowLead(running: running, failed: failure != nil, overdue: overdue, paused: paused) }
}

struct JobRowView: View {
    var row: JobRowModel
    var icon: ScheduleIcon = .schedule
    /// Pressed through accessibility: opens the job as a click does (`UICollectionView.pressRow`).
    var open: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var textFaceSize: CGFloat = 22
    /// [ui-sizing] × UI Scale too: a ScaledMetric follows only the text size, and at 150 % the text grew around it.
    private var faceSize: CGFloat { InkBotFont.scaled(textFaceSize) }
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            HStack(spacing: InkBotSpacing.itemGap) {
                ScheduleMark(icon: icon)
                VStack(alignment: .leading, spacing: InkBotSpacing.titleGap) {
                    Text(verbatim: icon.title(row.title))
                        .font(Font.inkBot(.body, weight: .medium))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(large ? nil : 2)
                    subtitle
                        .font(Font.inkBot(.subheadline))
                        .lineLimit(large ? nil : (row.wrapsSchedule ? 3 : 2))
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, InkBotSpacing.cardInset)
            .modifier(JobCardOutline(template: false))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(row.title), \(accessibilitySubtitle)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
        } else {
            standardRow
        }
    }

    /// Respect a leading emoji supplied by the user, without changing the stored task name.
    static func cardTitle(_ title: String) -> (icon: String, title: String) {
        if let first = title.first, !JobWords.taskEmoji(in: title).isEmpty {
            let rest = title.dropFirst().trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return (String(first), rest) }
        }
        let topics = [
            ("🩺", ["健康", "体检", "health"]),
            ("🗂️", ["文件", "资料", "备份", "file", "backup"]),
            ("📰", ["晨报", "简报", "新闻", "资讯", "news", "briefing"]),
            ("📊", ["周报", "回顾", "汇总", "报告", "统计", "report", "weekly review"]),
            ("📚", ["读书", "阅读", "reading"]),
            ("🌤️", ["天气", "weather"])
        ]
        let icon = topics.first { pair in pair.1.contains { title.localizedCaseInsensitiveContains($0) } }?.0
        return (icon ?? "🗓️", title)
    }

    private var standardRow: some View {
        let native = !Theme.isDesktop && !DeviceWord.isMac
        let compact = native && InkBotListStyle.compact
        return HStack(alignment: .firstTextBaseline, spacing: dp(10)) {
            face
            VStack(alignment: .leading, spacing: dp(4)) {
                HStack(alignment: .firstTextBaseline, spacing: dp(10)) {
                    Text(row.title)
                        .font(native ? Font.inkBot(compact ? .subheadline : .body, weight: .medium) : Font.inkBot(.callout))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(large ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !large, let edge = row.edge {
                        Text(edge.text)
                            .font(Font.inkBot(.footnote))
                            .monospacedDigit()
                            .foregroundStyle(edgeColor(edge))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                subtitle
                    .font(Font.inkBot(native && !compact ? .subheadline : .footnote))
                    .lineLimit(large ? nil : (row.wrapsSchedule ? 2 : 1))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, native ? InkBotListStyle.verticalInset : (Theme.isDesktop ? dp(12) : dp(10)))
        .padding(.leading, ListGutter.side)
        .padding(.trailing, ListGutter.side)
        .frame(minHeight: native ? InkBotListStyle.minimumHeight : (Theme.isDesktop ? dp(56) : dp(52)), alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.title), \(accessibilitySubtitle)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }   // [lists] Mac pass round 6
    }

    /// The owner's face, its middle on the middle of the title's first line (capped at 32 pt at the largest sizes).
    @ViewBuilder private var face: some View {
        if !row.owner.isEmpty {
            let size = min(32, faceSize).rounded()
            HeadImage(raw: row.head, profile: row.owner, size: size)
                .frame(width: size, height: size)
                .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + InkBotFont.preferred(.callout).capHeight / 2 }
                .accessibilityHidden(true)
        }
    }

    private var subtitle: Text {
        let leadWords = row.lead.title
        let lead: Text
        switch row.lead {
        case .running: lead = Text(leadWords).foregroundStyle(Color.inkBotLabel2)
        case .failed: lead = Text(leadWords).foregroundStyle(Color.inkBotRed)
        case .overdue: lead = Text(leadWords).foregroundStyle(Color.inkBotOrange)
        case .paused: lead = Text(leadWords).foregroundStyle(Color.inkBotLabel2).inkBotWeight(.semibold, in: .footnote)
        case .none: lead = Text("")
        }
        let words = Text("\(lead)\(Text(row.subtitle).foregroundStyle(Color.inkBotLabel2))")
        guard let edge = row.edge else { return words }
        if UIDevice.current.userInterfaceIdiom == .phone {
            // Recurring schedules already spell out the weekday and time.
            if edge.tone == .plain && !row.subtitle.isEmpty && row.subtitle != "—" { return words }
            let time = Text(edge.text).foregroundStyle(edgeColor(edge))
            let dot = Text("\u{00A0}· ").foregroundStyle(Color.inkBotLabel2)
            let schedule = Text(row.subtitle).foregroundStyle(Color.inkBotLabel2)
            return row.subtitle.isEmpty ? Text("\(lead)\(time)") : Text("\(lead)\(time)\(dot)\(schedule)")
        }
        guard large else { return words }
        return Text("\(words)\(Text("\u{00A0}· ").foregroundStyle(Color.inkBotLabel2))\(Text(edge.text).foregroundStyle(edgeColor(edge)))")
    }

    private func edgeColor(_ edge: JobWords.RowEdge) -> Color {
        switch edge.tone {
        case .plain, .running: Color.inkBotLabel2
        case .late: Color.inkBotOrange
        }
    }

    private var accessibilitySubtitle: String {
        row.lead.title + row.subtitle + (row.edge.map { ", " + $0.spoken } ?? "")
    }
}

/// Let the cell's pressed background show through. Suggested templates use the same
/// dimensions but a dashed outline so they cannot be mistaken for scheduled jobs.
private struct JobCardOutline: ViewModifier {
    let template: Bool

    func body(content: Content) -> some View {
        content
            .padding(.vertical, InkBotSpacing.cardInset)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .contentShape(Rectangle())
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color(uiColor: InkBotPalette.separator),
                                  style: StrokeStyle(lineWidth: 1, dash: template ? [6, 5] : []))
                    .allowsHitTesting(false)
            }
            .inkBotColumn()
            .padding(.vertical, InkBotSpacing.itemGap / 2)
    }
}

/// A 44 pt ⋯ that shows a UIKit menu (built when tapped, so it reflects the job's current state).
struct UIMenuButton: UIViewRepresentable {
    var menu: () -> UIMenu
    var label: String

    func makeUIView(context: Context) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = InkBotPalette.label2
        config.contentInsets = .zero
        let button = UIButton(configuration: config).inkBotPad()
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = label
        button.setContentHuggingPriority(.required, for: .horizontal)
        Self.sizeGlyph(button)
        button.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: UIButton, _) in Self.sizeGlyph(button) }
        return button
    }

    /// 20 pt at the default text size, growing with the text up to 28: the same ⋯ as every other row's
    /// (`RowMoreButton`, the Bots and Sessions rows), where a fixed 20 stayed small beside Extra Large words.
    private static func sizeGlyph(_ button: UIButton) {
        let size = InkBotFont.symbolSize(20, cap: 28, category: button.traitCollection.preferredContentSizeCategory)
        button.configuration?.image = InkGlyph.barImage("ellipsis", size: size)
        button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.accessibilityLabel = label
        let build = menu
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { completion in completion(build().children) }])
    }
}

/// A section header: Subheadline semibold label-2 with a count; Needs Attention leads with a red triangle, Running
/// with a small spinner; Completed (folded) has a trailing Hide when open.
struct JobSectionHeaderView: View {
    var section: JobWords.Section
    var count: Int
    var open: Bool
    var toggle: (() -> Void)?
    var dismiss: (() -> Void)?
    /// [soft-cards] The section stands on a soft card: the name starts where the rows' pictures do, and as far under
    /// the card's top as the last row's words stand over its foot.
    var onCard = false

    private var heading: some View {
        HStack(spacing: dp(6)) {
            // [Mac AAA 2026-11-16] The triangle and the spinner share one slot, so "Needs Attention" and "Running"
            // start on one edge (the spinner's name stood 8 pt left of the triangle's).
            switch section {
            case .needsAttention:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.inkBotRed).font(Font.inkBot(.subheadline))
                    .frame(width: InkBotFont.scaled(18))
            case .running:
                ProgressView().controlSize(.mini).frame(width: InkBotFont.scaled(18))
            default:
                EmptyView()
            }
            // Owner 2026-11-17 (Mac calls Q12): folded, Completed says no count of its own; "Show 1 Completed" under it
            // does (it read "Completed 1", then "Show 1 Completed").
            JobsHeaderWords(title: section.title, count: section == .completed && !open ? nil : count)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        HStack(spacing: dp(6)) {
            heading
            Spacer(minLength: 8)
            if let action = dismiss ?? (open ? toggle : nil) {
                // A 44 pt target inside the header's own padding (UX study #169), so the header keeps its height.
                Button(action: action) {
                    Text(dismiss == nil ? String(localized: "Hide") : String(localized: "Dismiss"))
                        .fixedSize().padding(.top, dp(20)).padding(.bottom, dp(6)).contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotTint)
                    .padding(.top, -dp(20)).padding(.bottom, -dp(6))
                    .accessibilityLabel(dismiss == nil ? String(localized: "Hide") : String(localized: "Dismiss Failures"))
                    .accessibilityIdentifier(dismiss == nil ? "jobs.hide-completed" : "jobs.dismiss-failures")
            }
        }
        .padding(.horizontal, onCard ? ListGutter.side + BackdropCards.side : ListGutter.side)
        // (UI Scale moves the name up in its line, the iPhone's text size down: measured at each.)
        .padding(.top, onCard ? 12 + BackdropCards.grown(9) - 10 * (BackdropCards.textSize - 1) : 20)
        .padding(.bottom, dp(6))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Show N Completed ⌄" (tint), the folded Completed section's only row.
struct ShowCompletedRowView: View {
    var count: Int
    var body: some View {
        HStack(spacing: dp(6)) {
            Text("Show \(count) Completed").font(Font.inkBot(.callout))
            Image(systemName: "chevron.down").font(DeviceWord.isMac ? MacGlyph.accessoryFont() : Font.inkBot(.footnote, weight: .semibold))
            Spacer()
        }
        .foregroundStyle(Color.inkBotTint)
        .padding(.vertical, dp(12))
        .padding(.horizontal, ListGutter.side)
        .frame(minHeight: dp(48))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Show \(count) Completed")
        .accessibilityAddTraits(.isButton)
    }
}

/// The scope menu as a bar button beside the search magnifier ("All Bots ⌄"), only with two bots or more. Kept out of
/// the title's row so every page's large title sits where Bots' does (owner 2026-10-10: the header sat too low; a
/// subtitle row shrinks and lifts the title, a third header style).
@MainActor
final class ScopeBarItem {
    let item: UIBarButtonItem
    private var signature: String?
    /// [desktoplook] In the look the item has no capsule, so its words alone read as the page's title (UX study #123):
    /// there it is drawn as the desktop's quiet control, the words and a chevron in the secondary colour.
    private let lookButton = UIButton(configuration: .plain()).inkBotPad()
    private var themeWatch: NSObjectProtocol?
    /// A page pushed from More (Artifacts with Kanban in tab 3): the scope as a glyph, so the bar's trailing group is
    /// narrow enough for the small title to centre beside Back, as on the other pushed More pages (UX study #88).
    var compact = false
    /// [Mac AAA 2026-11-16] Dimmed with nothing to filter (Tasks waiting on an add-on update): the bar item and the
    /// look's own button (a custom view, which the item's own switch doesn't reach).
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            item.isEnabled = isEnabled
            lookButton.isEnabled = isEnabled
            applyLook()   // its words and chevron carry their own ink: dimmed there
        }
    }

    init() {
        item = UIBarButtonItem(title: String(localized: "All Bots"), menu: nil)
        item.accessibilityIdentifier = "pages.scope"
        lookButton.showsMenuAsPrimaryAction = true
        lookButton.accessibilityIdentifier = "pages.scope"
        themeWatch = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyLook() }
        }
    }

    isolated deinit {
        if let themeWatch { NotificationCenter.default.removeObserver(themeWatch) }
    }

    /// The look's control (a custom view) or the plain bar button (none).
    private func applyLook() {
        // [mac] Stress test 2026-10-28: the Mac draws the words-and-chevron button in both looks ("All Bots" had its
        // chevron only in the Desktop Look).
        guard Theme.isDesktop || DeviceWord.isMac else {
            if item.customView != nil { item.customView = nil }
            #if targetEnvironment(macCatalyst)
            // [mac] The bar button's own title carries no UI Scale: "All Bots" came out smaller than the page under it.
            for state in [UIControl.State.normal, .highlighted] {
                item.setTitleTextAttributes([.font: InkBotFont.system(ofSize: 15, weight: .medium)], for: state)
            }
            #endif
            return
        }
        var config = UIButton.Configuration.plain()
        // [mac] Stress test 2026-10-28 round 6: in the iOS look the bar's + and magnifier are the label colour, and
        // "All Bots" beside them was grey. On the Mac in the iOS look it takes their colour; the Desktop Look keeps
        // its quiet secondary control.
        // [mac] Stress test 2026-10-28 round 7: in the Desktop Look the Mac draws the bar's + and magnifier in its own
        // toolbar grey (white at about 54 % in dark: (148,149,150) on the bar), not the look's label 2, so "All Bots"
        // (176,181,187) was brighter than the glyphs beside it. On the Mac it takes their grey.
        // [mac] Stress test 2026-10-28 round 9: measured again, the + and magnifier beside it peak at (176,181,187), the
        // look's label 2, and the round 7 grey drew "All Bots" at 148, darker than they are. The Desktop Look's words
        // are label 2 on the Mac too, and the chevron (which came out brighter, 214) takes the same ink.
        let ink: UIColor = !isEnabled ? InkBotPalette.label3 : !DeviceWord.isMac || Theme.isDesktop ? InkBotPalette.label2 : InkBotPalette.label
        if compact {
            config.image = item.image
            config.preferredSymbolConfigurationForImage = DeviceWord.isMac ? MacGlyph.bar() : UIImage.SymbolConfiguration(textStyle: .subheadline)
        } else {
            config.attributedTitle = AttributedString(item.title ?? "", attributes: AttributeContainer([
                .font: InkBotFont.preferred(.subheadline), .foregroundColor: ink,
            ]))
            config.image = UIImage(systemName: "chevron.down")
            #if targetEnvironment(macCatalyst)
            // [mac] Stress test 2026-10-28 round 9: drawn in the words' ink. As a template the Mac drew it near white
            // (214) whatever the button's foreground and image colours said.
            config.image = config.image?.withTintColor(ink, renderingMode: .alwaysOriginal)
            #endif
            config.preferredSymbolConfigurationForImage = DeviceWord.isMac ? MacGlyph.close(weight: .medium)
                : UIImage.SymbolConfiguration(textStyle: .caption2, scale: .small)
            config.imagePlacement = .trailing
            config.imagePadding = 4
        }
        config.baseForegroundColor = ink
        config.contentInsets = NSDirectionalEdgeInsets(top: dp(6), leading: dp(8), bottom: dp(6), trailing: dp(8))
        lookButton.configuration = config
        lookButton.menu = item.menu
        lookButton.accessibilityLabel = item.accessibilityLabel
        lookButton.sizeToFit()
        if item.customView !== lookButton { item.customView = lookButton }
    }

    /// The page's own commands in the menu changed (`menuExtra` came or went): the next `update` builds it again.
    func forgetMenu() { signature = nil }

    /// [Mac full pass 2026-11-14] A page that keeps its own bot choice (Sessions' bot filter): its words and menu, drawn
    /// as every other page's "All Bots ⌄". Rebuilt only when `signature` changes, so an open menu is never replaced.
    func show(title: String, menu: UIMenu, signature: String) {
        guard signature != self.signature else { return }
        self.signature = signature
        item.title = title
        item.image = nil
        item.menu = menu
        item.accessibilityLabel = String(localized: "Showing \(title). Change")
        applyLook()
    }

    /// Puts the item left of the search magnifier (or takes it away). `extra` (New Job +) goes at the trailing edge, as
    /// Kanban's New Task does.
    /// [morepages] `search`: the page's own magnifier (`PageBarCapsule.searchItem`).
    /// [tasks] `menuExtra`: the page's other commands, under the bots in this one menu, so the bar keeps three buttons
    /// with Search in the middle as Sessions' [Filter] [Search] [New] (owner 2026-11-04: Tasks' magnifier sat second
    /// of four). With one bot there is no filter, so they keep a ⋯ of their own, left of Search.
    /// [bot-pills] `pills`: the bots are a pill rail under the bar (`BotPillHeader`), so the bar has no bot menu, as
    /// with one bot.
    /// `scopeInMenuExtra`: Tasks on iPhone supplies its own Bots submenu in the deferred filters group; other
    /// callers keep the inline scope choices, including the Mac's sidebar layouts.
    func update(scope: PagesScope, bots: [Bot], on navigationItem: UINavigationItem, extra: [UIBarButtonItem] = [],
                search own: UIBarButtonItem? = nil, menuExtra: UIDeferredMenuElement? = nil, alone: UIBarButtonItem? = nil,
                pills: Bool = false, me: Bool = false, scopeInMenuExtra: Bool = false) {
        let search = own ?? navigationItem.searchBarPlacementBarButtonItem
        guard !pills, let title = ScopeMenu.title(scope: scope, bots: bots, me: me) else {
            let items = extra + [search] + [alone].compactMap { $0 }
            if navigationItem.rightBarButtonItems ?? [] != items { navigationItem.rightBarButtonItems = items }
            return
        }
        // Rebuilt only when what it shows changes: a menu open under the finger is never replaced by a reload.
        let current = scope.effective(bots: bots)
        // Mac pass 2026-11-14: `compact` is in it, so Tasks' table (words) and column (glyph) each get their own; the
        // table kept the column's filter glyph, as the bots alone had not changed.
        let signature = ([current, compact ? "glyph" : "words", scopeInMenuExtra ? "nested" : "inline"] + PagesNames.scopeChoices(bots).map { "\($0.id)\u{1F}\($0.name)" })
            .joined(separator: "\u{1E}")
        if signature != self.signature {
            self.signature = signature
            if compact {
                // A filter glyph, filled while one bot is chosen; VoiceOver hears the scope.
                item.title = nil
                let symbol = current == PagesScope.all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
                item.image = InkGlyph.barImage(symbol)
            } else {
                item.title = title
                item.image = nil
            }
            let menu = ScopeMenu.make(scope: scope, bots: bots, me: me) { _ in }
            item.menu = menuExtra.map { extra in
                if scopeInMenuExtra { return UIMenu(children: [extra]) }
                return UIMenu(children: [UIMenu(options: [.displayInline, .singleSelection], children: menu.children),
                                         UIMenu(options: .displayInline, children: [extra])])
            } ?? menu
            item.accessibilityLabel = String(localized: "Showing \(title). Change")
            applyLook()
        }
        // [mac] Stress test 2026-10-28 #66: with the magnifier at the trailing edge (`DesktopBars.searchToEdge`),
        // Jobs' + sat between it and "All Bots", so All Bots stood one item further in on Jobs than on Artifacts.
        // On the Mac All Bots comes straight after the magnifier on both, and the page's own items after it.
        // [mac-audit G] Owner 2026-11-02 (Mac audit #19): one order on every list's bar, read left to right as
        // Bots and Sessions read: filter (All Bots), then New (+), then Search at the edge.
        // [Mac AAA 2026-11-17] Set again whenever the page's own items change, not only when the filter or search was
        // missing: Tiles' Edit Tiles never put its Done in the bar (the + and the view switch stayed).
        let items = DeviceWord.isMac ? [search] + extra + [item] : extra + [search, item]
        if navigationItem.rightBarButtonItems ?? [] != items { navigationItem.rightBarButtonItems = items }
    }
}

/// The list's count at its end ("9 jobs", "3 of 9 jobs"), as Photos and Files say how many (lower case, as "5 profiles").
struct PageCountView: View {
    var text: String
    var body: some View {
        Text(text)
            .font(Font.inkBot(.footnote))
            .monospacedDigit()
            .foregroundStyle(Color.inkBotLabel2)
            .inkBotPictureBacking(capsule: true)   // [backdrop-cards]
            .frame(maxWidth: .infinity)
            // [ui-sizing 2026-11-09] A quiet line close under the list, not a ~62 pt footer row (owner: no footer rows).
            .padding(.top, dp(8))
            .padding(.bottom, dp(16))
            .accessibilityIdentifier("pages.count")
    }
}

/// The scope menu: All Bots, then the bots (default first), single selection.
@MainActor
enum ScopeMenu {
    /// [bot-pills] `me`: Me after All Bots (Tasks: your own tasks), as the iPhone's Me pill.
    static func make(scope: PagesScope, bots: [Bot], me: Bool = false, changed: @escaping (String) -> Void) -> UIMenu {
        let current = scope.effective(bots: bots)
        var items: [UIMenuElement] = [UIAction(title: String(localized: "All Bots"), state: current == PagesScope.all ? .on : .off) { _ in
            PagesHaptics.selection(); scope.set(PagesScope.all); changed(PagesScope.all)
        }]
        if me {
            items.append(UIAction(title: String(localized: "Just Me"), image: UIImage(systemName: "person"), state: current == PagesScope.me ? .on : .off) { _ in
                PagesHaptics.selection(); scope.set(PagesScope.me); changed(PagesScope.me)
            })
        }
        let bots = PagesNames.scopeChoices(bots).map { bot in
            UIAction(title: bot.name, state: current == bot.id ? .on : .off) { _ in
                PagesHaptics.selection(); scope.set(bot.id); changed(bot.id)
            }
        }
        items.append(UIMenu(options: .displayInline, children: bots))
        return UIMenu(options: .singleSelection, children: items)
    }

    /// Tasks on iPhone keeps scope alongside its other filter submenus.
    static func filter(scope: PagesScope, bots: [Bot]) -> UIMenu {
        let choices = make(scope: scope, bots: bots, me: true) { _ in }
        let menu = UIMenu(title: String(localized: "Bots"), image: UIImage(systemName: "person.2"),
                          options: .singleSelection, children: choices.children)
        menu.accessibilityValue = title(scope: scope, bots: bots, me: true)
        return menu
    }

    static func title(scope: PagesScope, bots: [Bot], me: Bool = false) -> String? {
        guard bots.count >= 2 else { return nil }
        let current = scope.effective(bots: bots)
        if me && current == PagesScope.me { return String(localized: "Just Me") }
        return current == PagesScope.all ? String(localized: "All Bots") : PagesNames.botName(current, bots: bots)
    }
}

/// A Jobs header's words: "Scheduled 4" (Subheadline semibold, the count regular). One Text, so at the large sizes the
/// count follows the last word instead of standing in a column of its own beside a hyphenated name; the count in
/// label-2, as readable text (UX study #167). [desktoplook2] In the look,
/// "SCHEDULED · 4" at the desktop's label size, as Bots' "WORK · 2" (UX study #196: a font set on the Text beat the
/// label's own, so the look drew large tracked capitals).
/// [design-study step 2] A Jobs header's words: the one section header's (`InkBotSectionTitle`).
struct JobsHeaderWords: View {
    var title: String
    /// Nil: the name alone (folded Completed).
    var count: Int?

    var body: some View { InkBotSectionTitle(title, count: count, lines: nil) }
}

// MARK: - [jobs] Blueprints in the Jobs list (docs/spec/3x-jobs.md §6.6)

/// A section header that is only words and a count ("Blueprints 7"), drawn as the job sections' headers.
struct JobsPlainHeaderView: View {
    var title: String
    var count: Int
    var onCard = false

    var body: some View {
        InkBotSectionHeader(title, count: count, inset: onCard ? 0 : ListGutter.side)   // [design-study step 2]
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A job has no logo field. Only the explicit name or a gateway template key
/// can identify a subject. In particular, delivery to Slack isn't a Slack job.
nonisolated enum ScheduleIcon: Hashable {
    case emoji(String), brand(ConnectorBrand)
    case morning, evening, mail, news, meeting, report, backup, reading, reminder, summary, script, schedule

    static func resolve(_ job: CronJob) -> Self {
        let name = (job.name ?? "").pgTrim
        let glyph = JobWords.taskEmoji(in: name)
        if !glyph.isEmpty && name.count > 1 { return .emoji(glyph) }
        if JobWords.jobIsScriptOnly(job) { return .script }
        return subject(name)
    }

    static func template(_ blueprint: Blueprint) -> Self {
        switch blueprint.key {
        case "morning-brief", "workday-start": .morning
        case "evening-winddown": .evening
        case "important-mail": .mail
        case "weekly-review": .report
        case "news-digest": .news
        case "learn-daily": .reading
        case "custom-reminder", "bill-renewal-watch": .reminder
        default: subject(blueprint.displayTitle)
        }
    }

    static func subject(_ name: String) -> Self {
        let words = name.lowercased().split(whereSeparator: { $0.isWhitespace || "·:：/".contains($0) })
        // Avoid ambiguous English names such as Monday, Linear and Square.
        let supported: [ConnectorBrand] = [.gmail, .github, .gitlab, .notion, .slack, .figma, .jira, .trello, .todoist, .dropbox, .zoom]
        for word in words {
            if let brand = ConnectorBrand(rawValue: String(word)), supported.contains(brand) { return .brand(brand) }
        }
        let subjects: [(Self, [String])] = [
            (.mail, ["收件箱", "邮件", "inbox", "email"]),
            (.morning, ["晨报", "早报", "早间简报", "晨间简报", "morning brief"]),
            (.evening, ["晚报", "晚间简报", "evening brief"]),
            (.meeting, ["会议", "日程", "meeting", "calendar"]),
            (.backup, ["备份", "归档", "backup", "back up"]),
            (.news, ["新闻", "资讯", "行业动态", "news"]),
            (.reminder, ["提醒", "reminder"]),
            (.summary, ["摘要", "简报", "summary", "briefing"]),
            (.report, ["周报", "月报", "日报", "汇总", "复盘", "进展", "统计", "report", "weekly review"]),
            (.reading, ["阅读", "读书", "reading"])
        ]
        return subjects.first { pair in pair.1.contains { name.localizedCaseInsensitiveContains($0) } }?.0 ?? .schedule
    }

    func title(_ text: String) -> String {
        if case let .emoji(glyph) = self, text.hasPrefix(glyph), text.count > 1 { return String(text.dropFirst()).pgTrim }
        return text
    }

    var symbol: String {
        switch self {
        case .morning: "sunrise"
        case .evening: "moon.stars"
        case .mail: "envelope"
        case .meeting: "calendar"
        case .news: "newspaper"
        case .backup: "externaldrive"
        case .reading: "book"
        case .reminder: "bell"
        case .summary: "doc.text"
        case .report: "chart.bar"
        case .script: "terminal"
        case .schedule, .emoji, .brand: "clock"
        }
    }

    @MainActor var color: Color {
        switch self {
        case .morning: .orange
        case .meeting: .pink
        case .mail, .backup: .blue
        case .evening, .report: .purple
        case .news, .reading: .teal
        default: .inkBotTintText
        }
    }
}

struct ScheduleMark: View {
    let icon: ScheduleIcon
    var size: CGFloat = 44

    var body: some View {
        let side = min(InkBotFont.scaled(size), size * 1.25)
        Group {
            switch icon {
            case .brand(let brand):
                CatalogLogo(name: brand.rawValue, slugs: [], size: size * 0.8)
            case .emoji(let glyph):
                Text(verbatim: glyph).font(Font.inkBotSystem(size: side * 0.56))
            default:
                Image(systemName: icon.symbol).font(Font.inkBotSystem(size: side * 0.44, weight: .medium))
                    .foregroundStyle(icon.color)
            }
        }
        .frame(width: side, height: side)
        .background(icon.color.opacity(0.1), in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct BlueprintRowView: View {
    var blueprint: Blueprint
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                HStack(spacing: InkBotSpacing.itemGap) {
                    ScheduleMark(icon: .template(blueprint))
                    words
                }
                .padding(.horizontal, InkBotSpacing.cardInset)
                .modifier(JobCardOutline(template: true))
            } else {
                HStack(spacing: dp(12)) {
                    words
                    SettingsChevron()
                }
                .padding(.horizontal, ListGutter.side)
                .padding(.vertical, dp(12))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Preview and customize this task before creating it")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(blueprint.displayTitle)
                .font(Font.inkBot(.body, weight: .medium))
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.leading)
            if !blueprint.displayDescription.isEmpty {
                Text(blueprint.displayDescription)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "No Jobs" above the blueprints (a full-page empty state would cover them).
struct JobsEmptyNoteView: View {
    var text: String

    var body: some View {
        // [design-study step 2] The one empty state (`InkBotEmptyStateView`), as a row over the blueprints.
        InkBotEmptyStateView(symbol: "clock.arrow.circlepath", title: String(localized: "No Jobs"), text: text, placement: .inline)
        .inkBotPictureBacking()   // [backdrop-cards]
        .frame(maxWidth: .infinity)
        .padding(.horizontal, dp(32))
        .padding(.top, dp(40))
        .padding(.bottom, dp(16))
        .accessibilityElement(children: .combine)
    }
}
