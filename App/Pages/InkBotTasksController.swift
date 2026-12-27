// The overview projects the active gateway's existing stores. The phone opens
// the source sheets directly, keeping its selected section and scroll position.
import Observation
import SwiftUI
import UIKit

extension JobsViewController: ListPaneContent {}
extension TasksViewController: ListPaneContent {}
extension KanbanViewController: ListPaneContent {}

/// Shared spacing and type for the task and library lists.
@MainActor enum InkBotListMetrics {
    static func inset(_ width: CGFloat) -> CGFloat { InkBotSpacing.inset(width) }
    static var height: CGFloat { max(44, ceil(font(.regular).lineHeight) + 26) }
    static func font(_ weight: UIFont.Weight) -> UIFont {
        InkBotFont.scaled(15, weight: weight, like: .subheadline)
    }
}

/// Only navigation changes move the viewport. Store updates, layout passes and
/// returning from a detail leave UIKit's live scroll position alone.
@MainActor final class InkBotListHistory<Section: Hashable, ID> {
    struct Place {
        var depth: CGFloat = 0
        var anchor: (id: ID, offset: CGFloat)?
        var limit: Int?

        @MainActor func restore(in list: UIScrollView, frame: (ID) -> CGRect?) {
            UIView.performWithoutAnimation {
                list.layoutIfNeeded()
                let inset = list.adjustedContentInset
                var target = depth - inset.top
                if depth > 0, let anchor, let rect = frame(anchor.id) {
                    target = rect.minY - max(anchor.offset, -rect.height + 24) - inset.top
                }
                let bottom = list.contentSize.height + inset.bottom - list.bounds.height
                list.setContentOffset(CGPoint(x: 0, y: max(-inset.top, min(target, bottom))), animated: false)
            }
        }
    }

    private(set) var scope: String?
    private var section: Section?
    private var query = ""
    private var places: [Section: Place] = [:]

    /// Remember only the unfiltered list, never every search keystroke.
    func move(to next: Section, scope profile: String, query text: String, capture: () -> Place) -> Place? {
        defer { section = next; scope = profile; query = text }
        guard let previous = section else { return nil }
        guard scope == profile else {
            places.removeAll()
            return Place()
        }
        guard previous != next || query != text else { return nil }
        if query.isEmpty { places[previous] = capture() }
        return text.isEmpty ? places[next] ?? Place() : Place()
    }
}

/// The category bar sits below the shared title and search rows. Only this
/// layout reserves their combined safe area, including the selection toolbar.
@MainActor struct InkBotCategoryLayout {
    let width: CGFloat
    let inset: CGFloat
    private let origin: CGPoint
    private let headerHeight: CGFloat

    init?(host: UIViewController, header: InkBotHeader?) {
        let safe = host.view.safeAreaInsets
        let available = host.view.bounds.width - safe.left - safe.right
        guard available > 0 else { return nil }
        width = available
        inset = InkBotSpacing.inset(available)
        headerHeight = header?.height ?? 0
        let systemTop = max(0, safe.top - host.additionalSafeAreaInsets.top)
        origin = CGPoint(x: safe.left, y: systemTop + headerHeight)
    }

    func layout(segments: InkBotListSegments, selection: UIView? = nil) {
        let slot = InkBotSpacing.iconSlot
        selection?.frame = CGRect(x: inset, y: 0, width: max(0, width - 2 * inset), height: slot)
        let top = (selection == nil ? 0 : slot) + InkBotSpacing.controlGap
        segments.frame = CGRect(x: 0, y: top, width: width, height: segments.rowHeight)
    }

    func place(_ container: UIView, in host: UIViewController, height: CGFloat) {
        let frame = CGRect(origin: origin, size: CGSize(width: width, height: height))
        if container.frame != frame { container.frame = frame }
        let total = headerHeight + height
        if abs(host.additionalSafeAreaInsets.top - total) > 0.5 { host.additionalSafeAreaInsets.top = total }
    }
}

/// Phone lists keep segment labels readable by allowing horizontal overflow.
final class InkBotListSegments: UIScrollView {
    let control = InkBotSegmentedControl(items: [])
    private var titles: [String] = []
    private var revealSelection = true
    private var viewportWidth: CGFloat = 0

    var rowHeight: CGFloat {
        max(InkBotSpacing.iconSlot, ceil(segmentFont(.selected).lineHeight) + 2 * InkBotSpacing.controlGap)
    }

    private func segmentFont(_ state: UIControl.State) -> UIFont {
        InkBotFont.scaled(13, weight: state == .selected ? .semibold : .medium,
                          like: .footnote, category: traitCollection.preferredContentSizeCategory)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        control.autoWidths = false
        control.backgroundColor = .clear
        addSubview(control)
        control.addAction(UIAction { [weak self] _ in
            self?.revealSelection = true
            self?.setNeedsLayout()
        }, for: .valueChanged)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self]) {
            (strip: InkBotListSegments, _: UITraitCollection) in strip.updateFonts()
        }
        updateFonts()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateFonts() {
        control.selectedSegmentTintColor = InkBotPalette.label.withAlphaComponent(0.12)
        for state in [UIControl.State.normal, .selected] {
            var attributes = control.titleTextAttributes(for: state) ?? [:]
            attributes[.foregroundColor] = InkBotPalette.label
            attributes[.font] = segmentFont(state)
            control.setTitleTextAttributes(attributes, for: state)
        }
        revealSelection = true
        setNeedsLayout()
    }

    func display(_ titles: [String], selected: Int) {
        let changed = self.titles != titles
        guard changed || control.selectedSegmentIndex != selected else { return }
        if changed {
            self.titles = titles
            control.removeAllSegments()
            for (index, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: index, animated: false)
            }
        }
        control.selectedSegmentIndex = selected
        revealSelection = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, !titles.isEmpty else { return }
        let inset = InkBotListMetrics.inset(bounds.width)
        let font = control.drawnFont
        var widths = titles.map { max(48, ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 24) }
        let available = bounds.width - 2 * inset
        let equal = available / CGFloat(titles.count)
        if widths.allSatisfy({ $0 <= equal }) {
            widths = Array(repeating: equal, count: titles.count)
        } else {
            let extra = max(0, available - widths.reduce(0, +)) / CGFloat(titles.count)
            widths = widths.map { $0 + extra }
        }
        let width = widths.reduce(0, +)
        let size = CGSize(width: width + 2 * inset, height: bounds.height)
        if contentSize != size { contentSize = size; revealSelection = true }
        if viewportWidth != bounds.width { viewportWidth = bounds.width; revealSelection = true }
        // Size the native control itself, not just its scroll viewport.
        control.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        control.center = CGPoint(x: inset + width / 2, y: bounds.height / 2)
        for (index, dimension) in widths.enumerated() where abs(control.widthForSegment(at: index) - dimension) > 0.01 {
            control.setWidth(dimension, forSegmentAt: index)
        }
        guard revealSelection else { return }
        revealSelection = false
        let index = control.selectedSegmentIndex
        guard titles.indices.contains(index) else { return }
        let offset = widths.prefix(index).reduce(0, +)
        let x = effectiveUserInterfaceLayoutDirection == .rightToLeft ? width - offset - widths[index] : offset
        scrollRectToVisible(CGRect(x: x, y: 0, width: widths[index] + 2 * inset, height: bounds.height), animated: false)
    }
}

class InkBotTaskRowCell: UITableViewCell {
    private(set) var surface: SoftCardSurface?
    private(set) var showsDivider = false

    func configureRow(phone: Bool, carded: Bool, first: Bool, last: Bool) {
        backgroundColor = phone ? .clear : InkBotPalette.panePage
        showsDivider = phone && !last
        if phone && carded {
            if surface == nil {
                let backing = UIView()
                let card = SoftCardSurface()
                backing.addSubview(card)
                backgroundView = backing
                surface = card
            }
            var open: SoftCardSurface.Sides = []
            if !first { open.insert(.top) }
            if !last { open.insert(.bottom) }
            surface?.open = open
        } else {
            surface = nil
            backgroundView = nil
        }
        setNeedsLayout()
    }

    func rowInset(for width: CGFloat) -> CGFloat {
        surface == nil ? InkBotListMetrics.inset(width) : BackdropCards.side(for: width) + InkBotSpacing.cardInset
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        surface?.frame = bounds.insetBy(dx: BackdropCards.side(for: bounds.width), dy: 0)
    }
}

private final class InkBotWorkCell: InkBotTaskRowCell {
    private let divider = UIView()
    private let symbol = UIImageView()
    private let face = HeadView(frame: .zero)
    private let emoji = UILabel()
    private let name = UILabel()
    private let detail = UILabel()
    private let tail = UILabel()
    private let content = UIStackView()
    private let words = UIStackView()
    private let phone = UIDevice.current.userInterfaceIdiom == .phone
    private lazy var iconWidth = symbol.widthAnchor.constraint(equalToConstant: InkBotSpacing.iconSlot)
    private lazy var minimumHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: InkBotSpacing.rowHeight)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        symbol.contentMode = .center
        symbol.tintColor = InkBotPalette.label
        name.numberOfLines = 2
        detail.numberOfLines = 2
        detail.textColor = InkBotPalette.label2
        tail.textAlignment = .natural
        tail.setContentCompressionResistancePriority(.required, for: .horizontal)
        tail.setContentHuggingPriority(.required, for: .horizontal)
        for label in [name, detail, tail] { label.adjustsFontForContentSizeCategory = true }
        name.font = InkBotFont.scaled(17, weight: .medium, like: .body)
        detail.font = InkBotListMetrics.font(.regular)
        tail.font = InkBotFont.scaled(13, like: .footnote)
        words.axis = .vertical
        words.spacing = InkBotSpacing.titleGap
        words.addArrangedSubview(name)
        words.addArrangedSubview(detail)
        content.alignment = .center
        content.spacing = InkBotSpacing.itemGap
        content.addArrangedSubview(symbol)
        face.frame = CGRect(x: 4, y: 4, width: 36, height: 36)
        emoji.frame = face.frame
        emoji.textAlignment = .center
        emoji.font = InkBotFont.scaled(22, like: .title2, cap: 34)
        symbol.addSubview(face)
        symbol.addSubview(emoji)
        content.addArrangedSubview(words)
        content.addArrangedSubview(tail)
        content.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(content)
        divider.backgroundColor = InkBotPalette.separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(divider)
        contentView.insetsLayoutMarginsFromSafeArea = false
        contentView.preservesSuperviewLayoutMargins = false
        let margins = contentView.layoutMarginsGuide
        minimumHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            minimumHeight,
            divider.leadingAnchor.constraint(equalTo: words.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
            iconWidth,
            symbol.heightAnchor.constraint(equalTo: symbol.widthAnchor),
            content.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            content.centerYAnchor.constraint(equalTo: margins.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: margins.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: margins.bottomAnchor)
        ])
        updateTextLayout()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self]) { (cell: InkBotWorkCell, _: UITraitCollection) in
            cell.updateTextLayout()
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private lazy var trailingLimit = tail.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.32)

    private func updateTextLayout() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if phone {
            let compact = InkBotListStyle.compact && !stacked
            let size = InkBotListStyle.avatar
            let offset = (InkBotListStyle.slot - size) / 2
            face.frame = CGRect(x: offset, y: offset, width: size, height: size)
            emoji.frame = face.frame
            iconWidth.constant = InkBotListStyle.slot
            minimumHeight.constant = InkBotListStyle.minimumHeight
            words.spacing = InkBotListStyle.textGap
            content.spacing = InkBotListStyle.gap
            name.font = compact ? InkBotListMetrics.font(.medium) : InkBotFont.scaled(17, weight: .medium, like: .body)
            detail.font = compact ? InkBotFont.scaled(13, like: .footnote) : InkBotListMetrics.font(.regular)
        }
        let parent = stacked ? words : content
        if tail.superview !== parent {
            trailingLimit.isActive = false
            tail.removeFromSuperview()
            parent.addArrangedSubview(tail)
        }
        trailingLimit.isActive = !stacked
        content.alignment = stacked ? .top : .center
        for label in [name, detail, tail] { label.numberOfLines = stacked ? 0 : 2 }
    }

    override func layoutSubviews() {
        divider.isHidden = !showsDivider
        let inset = rowInset(for: bounds.width)
        let vertical = phone ? InkBotListStyle.verticalInset : InkBotSpacing.itemGap
        let margins = NSDirectionalEdgeInsets(top: vertical, leading: inset, bottom: vertical, trailing: inset)
        if contentView.directionalLayoutMargins != margins { contentView.directionalLayoutMargins = margins }
        super.layoutSubviews()
    }

    func identity(_ bot: Bot?, account: String?, glyph: String?) {
        face.isHidden = bot == nil
        emoji.isHidden = glyph == nil
        emoji.text = glyph
        if let bot {
            face.configure(raw: bot.head, profile: bot.id, accountId: account, working: true, follows: true)
        }
        if bot != nil || glyph != nil { symbol.image = nil }
    }

    func display(title: String, subtitle: String, icon: String, trailing: String?, alert: Bool) {
        symbol.tintColor = alert ? InkBotPalette.red : icon == "checkmark.circle" ? InkBotPalette.green : InkBotPalette.tint
        symbol.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        name.text = title
        detail.text = subtitle
        tail.text = trailing
        tail.isHidden = trailing?.isEmpty != false
        tail.textColor = alert ? InkBotPalette.red : InkBotPalette.label
        updateTextLayout()
        accessibilityLabel = [title, subtitle, trailing].compactMap { $0 }.joined(separator: ", ")
    }
}

final class InkBotTasksController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating {
    enum Status: Int, CaseIterable {
        case enabled, paused, completed

        var title: String {
            switch self {
            case .enabled: String(localized: "Enabled Tasks")
            case .paused: String(localized: "Paused")
            case .completed: String(localized: "Ended Tasks")
            }
        }

        var empty: String {
            switch self {
            case .enabled: String(localized: "Nothing Scheduled")
            case .paused: String(localized: "No Paused Tasks")
            case .completed: String(localized: "No Completed Tasks")
            }
        }

        static func forJob(_ section: JobWords.Section) -> Self {
            switch section {
            case .paused: .paused
            case .completed: .completed
            case .running, .scheduled, .needsAttention: .enabled
            }
        }

        func loadState(jobs: (loading: Bool, error: String?), todos: (loading: Bool, error: String?),
                       board: (loading: Bool, error: String?)) -> (pending: Bool, error: String?) {
            guard self != .paused else { return (jobs.loading, jobs.error) }
            // Missing plugins are optional. A scheduling error always takes precedence.
            let optionalError = [todos.error, board.error].compactMap { $0 }.first { !TasksStore.isMissingPlugin($0) }
            return (jobs.loading || todos.loading || board.loading, jobs.error ?? optionalError)
        }

        func recentJob(_ job: CronJob, section: JobWords.Section) -> (date: Date?, detail: String)? {
            guard self != .paused else { return nil }
            let failed = JobWords.hasFailedResult(job)
            let successful = !failed && ["ok", "success", "completed", "succeeded"].contains(job.lastStatus?.lowercased() ?? "")
            let end = PagesDate.parse(job.lastRunAt)
            // A completed schedule can have a failed final run. A recurring one needs a dated success.
            guard section == .completed || (successful && end != nil) else { return nil }
            if failed { return (end, String(localized: "Last run failed")) }
            return (end, successful ? String(localized: "Last run succeeded") : JobWords.statusWord(job))
        }
    }

    /// One schedule belongs to exactly one status filter. A manual run doesn't
    /// reactivate a paused or terminal schedule.
    struct Schedule {
        let job: CronJob
        let section: JobWords.Section
        let date: Date?

        init(_ job: CronJob, attention: JobAttention, running: Bool) {
            self.job = job
            let original = attention.section
            section = running && Status.forJob(original) == .enabled ? .running : original
            switch section {
            case .paused: date = nil
            case .completed: date = PagesDate.parse(job.lastRunAt)
            default: date = PagesDate.parse(job.nextRunAt)
            }
        }

        private var priority: Int {
            switch section {
            case .needsAttention: 0
            case .running: 1
            default: 2
            }
        }

        func precedes(_ other: Self) -> Bool {
            if priority != other.priority { return priority < other.priority }
            if date == other.date { return job.key < other.job.key }
            if section == .completed { return (date ?? .distantPast) > (other.date ?? .distantPast) }
            return (date ?? .distantFuture) < (other.date ?? .distantFuture)
        }
    }

    enum Source: CaseIterable {
        case todos, jobs, board, goals

        var name: String {
            switch self {
            case .todos: String(localized: "To Do")
            case .jobs: String(localized: "Schedules")
            case .board: String(localized: "Kanban")
            case .goals: String(localized: "Goals")
            }
        }

        var createTitle: String {
            switch self {
            case .todos: String(localized: "New To Do")
            case .jobs: String(localized: "New Job")
            case .board: String(localized: "New Kanban Task")
            case .goals: String(localized: "New Goal")
            }
        }

        var symbol: String {
            switch self {
            case .todos: "circle"
            case .jobs: "clock"
            case .board: "rectangle.split.3x1"
            case .goals: "flag"
            }
        }
    }

    static func phoneSources(_ available: [Source]) -> [Source] {
        [.jobs, .todos, .board, .goals].filter { available.contains($0) }
    }

    private enum Group: Int, CaseIterable {
        case attention, running, today, upcoming, goals, recent
        var title: String {
            switch self {
            case .attention: String(localized: "Work Requiring Attention")
            case .running: String(localized: "Running Now")
            case .recent: String(localized: "Recently Completed")
            case .today: String(localized: "Today")
            case .upcoming: String(localized: "Future Plans")
            case .goals: String(localized: "Goals")
            }
        }
    }

    private struct Entry {
        let source: Source
        let key: String
        let title: String
        let detail: String
        let group: Group
        let date: Date?
        let trailing: String?
        var keywords = ""
        var output: TodoMade?
        var owner: String?
        var icon: ScheduleIcon = .schedule
    }

    private struct ScheduleRow: View {
        let row: Entry
        let last: Bool
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            let compact = InkBotListStyle.compact && !typeSize.isAccessibilitySize
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: InkBotSpacing.fieldGap)) :
                AnyLayout(HStackLayout(spacing: InkBotSpacing.controlGap))
            HStack(spacing: InkBotListStyle.gap) {
                ScheduleMark(icon: row.icon, size: InkBotListStyle.avatar)
                    .frame(width: InkBotListStyle.slot)
                layout {
                    VStack(alignment: .leading, spacing: InkBotListStyle.textGap) {
                        Text(row.title)
                            .font(Font.inkBot(compact ? .subheadline : .body, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Text(row.detail)
                            .font(Font.inkBot(compact ? .footnote : .subheadline))
                            .foregroundStyle(row.group == .attention ? Color.inkBotRed : Color.inkBotLabel2)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    status
                        .font(Font.inkBot(.footnote, weight: .medium))
                        .layoutPriority(1)
                }
                .padding(.vertical, InkBotListStyle.verticalInset)
                .frame(minHeight: InkBotListStyle.minimumHeight)
                .overlay(alignment: .bottom) {
                    if !last { Divider() }
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }

        @ViewBuilder private var status: some View {
            if row.group == .attention {
                Image(systemName: "exclamationmark.triangle")
                    .font(Font.inkBot(.body, weight: .medium)).foregroundStyle(Color.inkBotRed)
                    .accessibilityLabel("Review Needed")
            } else if row.group == .running {
                ProgressView().controlSize(.small).tint(Color.inkBotTint)
                    .accessibilityLabel("Task Running")
            } else if let date = row.date {
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: InkBotListStyle.textGap) {
                    Text(JobWords.edgeDay(date, Date(), calendar: .current))
                        .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                    Text(date.formatted(date: .omitted, time: .shortened))
                        .font(Font.inkBot(.footnote, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Color.inkBotLabel2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel([row.group == .recent ? String(localized: "Last Run") : String(localized: "Next Run"),
                                     JobWords.relativeDateTime(date)].joined(separator: " "))
            }
        }
    }

    private weak var pages: PagesTabs?
    let jobs: JobsViewController
    private(set) weak var activeBoard: KanbanViewController?
    private var list = UITableView(frame: .zero, style: .plain)
    private let phone = UIDevice.current.userInterfaceIdiom == .phone
    private var pageTitle: String {
        phone ? String(localized: "inkbot.iphone.tasks.title", defaultValue: "Tasks") : String(localized: "Task Overview")
    }
    private let filters = UIView()
    private weak var templateHeader: UIStackView?
    private var folded = Set<Group>()
    private var recentCount = 0
    private let sourceStrip = InkBotListSegments(frame: .zero)
    private var displayedSources: [Source] = []
    private let statusButton = UIButton(type: .system)
    private var status: Status = .enabled
    private var phoneSource: Source = .jobs
    private struct PhoneSection: Hashable {
        let source: Source
        let status: Status
    }
    private var lastStatus: [Source: Status] = [:]
    private let history = InkBotListHistory<PhoneSection, String>()
    private var schedules: Bool { phone && phoneSource == .jobs }
    private var phoneStatuses: [Status] {
        switch phoneSource {
        case .jobs, .goals: Status.allCases
        case .todos, .board: [.enabled, .completed]
        }
    }

    /// Selecting the section already visible from the drawer preserves its filter and scroll position.
    func isShowingSection(_ id: String) -> Bool {
        guard phone else { return false }
        switch phoneSource {
        case .jobs: return id == "jobs"
        case .todos: return id == "tasks"
        case .board: return id == "kanban"
        case .goals: return id == "goals"
        }
    }

    fileprivate func selectSource(_ source: Source) {
        guard phone else { return }
        loadViewIfNeeded()
        guard source != phoneSource else { return }
        releaseRefresh()
        lastStatus[phoneSource] = status
        phoneSource = source
        status = lastStatus[source] ?? .enabled
        updatePhoneControls()
        refreshAvailability()
    }
    private var templates: [Blueprint] = []
    private let searchScope = UIButton(type: .system)
    private let clearScope = UIButton(type: .system)
    private var sections: [(Group, [Entry])] = []
    private var header: InkBotHeader?
    private var searchCapsule: PageBarCapsule?
    private var query = ""
    private var onlyCurrent = false
    private var visible = false
    private var watching: TasksStore?
    private weak var board: KanbanStore?
    private var observation = 0
    private var timer: Timer?
    private var refreshing: Task<Void, Never>?
    private var refreshGeneration = 0
    private var requestedRefresh = false
    private var scopeObserver: UUID?
    private let addItem = UIBarButtonItem(image: InkGlyph.barImage("plus"), style: .plain, target: nil, action: nil)

    init(pages: PagesTabs, jobs: JobsViewController) {
        self.pages = pages
        self.jobs = jobs
        super.init(nibName: nil, bundle: nil)
        PageChrome.applyListHeader(to: self, title: pageTitle)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A delayed presentation after an account switch must never pick up a second gateway's context.
    private var context: MorePages.Context? {
        guard let context = MorePages.context, let pages,
              context.account.id == pages.account?.id, context.client === jobs.store.client,
              context.pages === pages.services, context.pages.gateway === context.client else { return nil }
        return context
    }

    fileprivate var todoContext: MorePages.Context? {
        guard let context, !context.account.isOpenClaw, !TasksHub.isOff(context.account),
              !MoreAvailability.unavailable(context.account).contains("tasks") else { return nil }
        return context
    }

    fileprivate var supportsBoard: Bool {
        guard let pages, let context, !context.account.isOpenClaw else { return false }
        return pages.availability != .absent
    }

    private var sources: [Source] {
        var available: [Source] = []
        if let watching, !watching.needsAddOn && watching.settings.enabled { available.append(.todos) }
        available.append(.jobs)
        if supportsBoard { available.append(.board) }
        if available.contains(.todos), watching?.goalsSupported == true { available.append(.goals) }
        return available
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.panePage
        list.backgroundColor = view.backgroundColor
        if phone { list.separatorStyle = .none }
        list.frame = view.bounds
        list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.accessibilityIdentifier = "inkbot.tasks"
        list.dataSource = self
        list.delegate = self
        SpringRowPan.install(on: list) { [weak self] path, leading in
            guard !leading else { return nil }
            return self?.springActions(at: path)
        }
        list.sectionHeaderTopPadding = 0
        list.separatorColor = InkBotPalette.separator
        list.separatorInsetReference = .fromCellEdges
        list.register(UITableViewCell.self, forCellReuseIdentifier: "schedule")
        list.register(InkBotTaskRowCell.self, forCellReuseIdentifier: "taskRow")
        list.register(InkBotWorkCell.self, forCellReuseIdentifier: "work")
        list.rowHeight = UITableView.automaticDimension
        list.estimatedRowHeight = phone ? InkBotListStyle.minimumHeight : 68
        list.keyboardDismissMode = .onDrag
        if phone {
            let sourceControl = sourceStrip.control
            sourceControl.accessibilityIdentifier = "inkbot.tasks.source"
            sourceControl.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let index = self.sourceStrip.control.selectedSegmentIndex
                guard self.displayedSources.indices.contains(index) else { return }
                Haptics.play(.selection)
                self.selectSource(self.displayedSources[index])
            }, for: .valueChanged)
            statusButton.accessibilityIdentifier = "inkbot.tasks.views"
            statusButton.accessibilityLabel = String(localized: "Filter")
            statusButton.showsMenuAsPrimaryAction = true
            statusButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] resolve in
                resolve(self?.viewMenu() ?? [])
            }])
            updatePhoneControls()
            filters.addSubview(sourceStrip)
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self]) {
                (controller: InkBotTasksController, _: UITraitCollection) in
                controller.configureStatusButton()
                controller.view.setNeedsLayout()
                controller.draw()
            }
        }
        searchScope.accessibilityIdentifier = "inkbot.tasks.searchScope"
        searchScope.contentHorizontalAlignment = .leading
        searchScope.showsMenuAsPrimaryAction = true
        searchScope.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] resolve in
            guard let self, let context = self.context else { return resolve([]) }
            resolve(ScopeMenu.make(scope: self.jobs.scope, bots: context.bots) { _ in }.children)
        }])
        filters.addSubview(searchScope)
        filters.addSubview(clearScope)
        updateScopeHeader()
        clearScope.accessibilityIdentifier = "inkbot.tasks.clearScope"
        clearScope.accessibilityHint = String(localized: "Clear Filter")
        clearScope.contentHorizontalAlignment = .leading
        clearScope.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.phone { self.jobs.scope.set(PagesScope.all) }
            else { self.setCurrentOnly(false) }
        }, for: .primaryActionTriggered)
        view.addSubview(list)
        // Match the Library hierarchy. The outer scroll view owns the header
        // while the full-height table scrolls underneath the system tab bar.
        if !DeviceWord.isMac {
            ListBarAppearance.pinTitle(in: self, grouped: false, softEdgeAround: list)
        }
        if phone {
            // The source segments stay fixed below search as the list scrolls.
            view.addSubview(filters)
            ListBarAppearance.clipListBelowFixedHeader(list)
            // Install after the title band so it shares the Library's wallpaper and safe-area alignment.
            PageBackdrop.install(in: self, clearing: [list]).onCardsChange = { [weak self] in
                self?.list.reloadData()
            }
            for name in [Backdrop.didChange, Backdrop.pictureReady] {
                NotificationCenter.default.addObserver(self, selector: #selector(refreshTaskInk(_:)), name: name, object: nil)
            }
        }
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        list.refreshControl = refresh
        searchCapsule = .search(on: self, page: "inkbot.tasks", placeholder: String(localized: "Search Work"), updater: self)
        scopeObserver = jobs.scope.observe { [weak self] _ in
            guard let self, self.visible else { return }
            self.jobs.store.setScope(self.jobs.scope.effective(bots: self.context?.bots ?? []))
            if self.phone { self.observeStores() }
        }
        addItem.accessibilityLabel = phone ? Source.jobs.createTitle : String(localized: "New Task")
        addItem.accessibilityIdentifier = "inkbot.tasks.new"
        addItem.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] resolve in
            resolve(self?.creationMenu() ?? [])
        }])
        if let services = pages?.services as? any AppServices {
            header = InkBotHeader(host: self, services: services, scrollView: list, title: pageTitle,
                                   search: { [weak self] in self?.searchCapsule?.openSearch() }, add: nil, secondary: nil,
                                   reservesInset: !phone, phoneTitleID: "inkbot.tasks.heading")
            if phone { header?.installPageAction(statusButton) }
        }
        updateItems()
    }

    isolated deinit {
        refreshing?.cancel()
        timer?.invalidate()
        if let scopeObserver { jobs.scope.stopObserving(scopeObserver) }
    }

    private func updateItems() {
        let add = (context?.readOnly == false && jobs.actions.canEdit) ? addItem : nil
        if phone {
            if header == nil {
                navigationItem.rightBarButtonItems = [add, searchCapsule?.searchItem, UIBarButtonItem(customView: statusButton)].compactMap { $0 }
            }
            header?.update(add: add, secondary: nil)
            return
        }
        let filter = UIBarButtonItem(image: UIImage(systemName: onlyCurrent ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"),
                                     style: .plain, target: nil, action: nil)
        filter.accessibilityIdentifier = "inkbot.tasks.views"
        filter.accessibilityLabel = [String(localized: "Filter"), String(localized: "Task Views")].joined(separator: ", ")
        filter.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] resolve in
            resolve(self?.viewMenu() ?? [])
        }])
        // A capability refresh can arrive after layout. Do not put a second
        // set of buttons back on the hidden bar before pushing a detail.
        if header?.isHidden != false || navigationItem.searchController != nil {
            navigationItem.rightBarButtonItems = [add, searchCapsule?.searchItem, filter].compactMap { $0 }
        }
        header?.update(add: add, secondary: filter)
    }

    private func statusTitle(_ value: Status) -> String {
        if schedules || value == .paused { return value.title }
        return value == .enabled ? String(localized: "In progress") : String(localized: "Completed")
    }

    private func updatePhoneControls() {
        let available = Self.phoneSources(sources + [phoneSource])
        displayedSources = available
        let titles = available.map { $0 == .jobs ? String(localized: "Scheduled Tasks") : $0.name }
        sourceStrip.display(titles, selected: available.firstIndex(of: phoneSource) ?? 0)
        addItem.accessibilityLabel = phoneSource.createTitle
        if statusButton.accessibilityValue != statusTitle(status) { configureStatusButton() }
    }

    private func configureStatusButton() {
        let title = statusTitle(status)
        let icon = status == .enabled ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
        statusButton.setImage(InkGlyph.barImage(icon), for: .normal)
        statusButton.tintColor = status == .enabled ? InkBotPalette.label : InkBotPalette.tintText
        statusButton.accessibilityValue = title
        view.setNeedsLayout()
    }

    private func viewMenu() -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        if !phone, let bot = header?.activeBotID, let context {
            let all = UIAction(title: String(localized: "All Bots"), state: onlyCurrent ? .off : .on) { [weak self] _ in
                self?.setCurrentOnly(false)
            }
            let current = UIAction(title: context.botName(bot), state: onlyCurrent ? .on : .off) { [weak self] _ in
                guard self?.header?.activeBotID == bot else { return }
                self?.setCurrentOnly(true)
            }
            items.append(UIMenu(options: .displayInline, children: [all, current]))
        }
        if phone {
            items.append(contentsOf: phoneStatuses.map { value in
                let action = UIAction(title: statusTitle(value), state: status == value ? .on : .off) { [weak self] _ in
                    guard let self, self.phoneStatuses.contains(value), self.status != value else { return }
                    self.status = value
                    self.draw()
                }
                action.accessibilityIdentifier = "inkbot.tasks.status.\(value)"
                return action
            })
            guard schedules else { return items }
            let failures = sections.flatMap { $0.1 }.compactMap { row -> JobFailure? in
                guard row.group == .attention, let job = jobs.store.job(key: row.key),
                      !jobs.store.showsRunning(job) else { return nil }
                let attention = jobs.store.attention(job)
                return attention.failed ? attention.failure : nil
            }
            if failures.count > 1 {
                let dismiss = UIAction(title: String(localized: "inkbot.iphone.tasks.dismiss-failure-notices", defaultValue: "Dismiss Failure Notices"),
                                       image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
                    guard let self, self.context != nil else { return }
                    self.jobs.actions.confirmDismissal(failures, from: self)
                }
                dismiss.accessibilityIdentifier = "jobs.dismiss-failures"
                items.append(dismiss)
            }
            return items
        }
        let views = sources.map { source in
            let action = UIAction(title: source.name, image: UIImage(systemName: source.symbol)) { [weak self] _ in
                self?.open(source)
            }
            action.accessibilityIdentifier = "inkbot.tasks.\(source)"
            return action
        }
        items.append(UIMenu(title: String(localized: "Task Views"), options: .displayInline, children: views))
        return items
    }

    private func setCurrentOnly(_ enabled: Bool) {
        onlyCurrent = enabled
        updateItems()
        draw()
        list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false)
    }

    private var selectedProfile: String? {
        if !phone { return onlyCurrent ? header?.activeBotID : nil }
        let id = jobs.scope.effective(bots: context?.bots ?? [])
        return id == PagesScope.all ? nil : id
    }

    private func updateScopeHeader() {
        if phone {
            layoutPhoneHeader()
            return
        }
        let width = list.bounds.width
        let inset = InkBotListMetrics.inset(width)
        let height = InkBotListMetrics.height
        searchScope.isHidden = true
        if let bot = selectedProfile, let context {
            let name = context.botName(bot)
            if clearScope.isHidden || clearScope.configuration?.title != name
                || clearScope.configuration?.contentInsets.leading != inset {
                var config = UIButton.Configuration.plain()
                config.baseForegroundColor = InkBotPalette.tintText
                config.image = UIImage(systemName: "xmark.circle.fill")
                config.imagePadding = 6
                config.title = name
                config.titleLineBreakMode = .byTruncatingTail
                config.contentInsets = .init(top: 0, leading: inset, bottom: 0, trailing: inset)
                clearScope.configuration = config
            }
            let frame = CGRect(x: 0, y: 0, width: width, height: height)
            if clearScope.frame != frame { clearScope.frame = frame }
        } else if onlyCurrent {
            onlyCurrent = false
            updateItems()
        }
        clearScope.isHidden = selectedProfile == nil
        guard !clearScope.isHidden else {
            if list.tableHeaderView != nil { list.tableHeaderView = nil }
            return
        }
        let size = CGSize(width: width, height: height)
        if list.tableHeaderView == nil || filters.frame.size != size {
            filters.frame.size = size
            list.tableHeaderView = filters
        }
    }

    /// The source segments sit below the shared phone search field.
    private func layoutPhoneHeader() {
        guard filters.superview != nil, let layout = InkBotCategoryLayout(host: self, header: header) else { return }
        let width = layout.width
        let inset = layout.inset
        let segmentHeight = InkBotListMetrics.height
        let ink = PageBackdrop.inkStyle(on: self)
        if filters.overrideUserInterfaceStyle != ink { filters.overrideUserInterfaceStyle = ink }
        if let templateHeader, templateHeader.overrideUserInterfaceStyle != ink {
            templateHeader.overrideUserInterfaceStyle = ink
        }
        let searching = searchCapsule?.searchController?.isActive == true
        layout.layout(segments: sourceStrip)
        let top = sourceStrip.frame.maxY + BackdropCards.topGap
        // Keep the full roster available while searching without adding another toolbar button.
        let picking = searching && (context?.bots.count ?? 0) > 1
        searchScope.isHidden = !picking
        if picking {
            searchScope.setTitle(ScopeMenu.title(scope: jobs.scope, bots: context?.bots ?? []), for: .normal)
            searchScope.setImage(UIImage(systemName: "line.3.horizontal.decrease.circle"), for: .normal)
            searchScope.tintColor = InkBotPalette.tintText
            searchScope.frame = CGRect(x: inset, y: top, width: max(0, width - 2 * inset), height: segmentHeight)
        }
        if !picking, let bot = selectedProfile, let context {
            let name = context.botName(bot)
            if clearScope.isHidden || clearScope.configuration?.title != name
                || clearScope.configuration?.contentInsets.leading != inset {
                var config = UIButton.Configuration.plain()
                config.baseForegroundColor = InkBotPalette.tintText
                config.image = UIImage(systemName: "xmark.circle.fill")
                config.imagePadding = 6
                config.title = name
                config.titleLineBreakMode = .byTruncatingTail
                config.contentInsets = .init(top: 0, leading: inset, bottom: 0, trailing: inset)
                clearScope.configuration = config
            }
            clearScope.frame = CGRect(x: 0, y: top, width: width, height: segmentHeight)
        } else if onlyCurrent {
            onlyCurrent = false
            updateItems()
        }
        clearScope.isHidden = picking || selectedProfile == nil
        let height = top + (picking || !clearScope.isHidden ? segmentHeight : 0)
        layout.place(filters, in: self, height: height)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        header?.bindGateways(pages?.inkBotSwitcher(for: self))
        header?.willAppear(animated)
        searchCapsule?.restoreIfTyped()
        if !visible {
            visible = true
            jobs.store.noteAppear()
            jobs.store.setScope(jobs.scope.effective(bots: context?.bots ?? []))
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw() }
            }
        }
        refreshAvailability()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // When returning from a task detail the tab bar may still be hidden
        // during willAppear. Bind after UIKit has restored the bar as well.
        header?.layout()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        header?.willDisappear(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard visible else { return }
        visible = false
        releaseRefresh()
        observation += 1
        timer?.invalidate()
        timer = nil
        jobs.store.noteDisappear()
        watching?.setVisible(false)
        watching = nil
        board = nil
    }

    @objc private func refreshTaskInk(_ notification: Notification) {
        view.setNeedsLayout()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard isViewLoaded, phone else { return }
        layoutPhoneHeader()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        header?.layout()
        let inset = InkBotListMetrics.inset(list.bounds.width)
        list.separatorInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        if phone || onlyCurrent { updateScopeHeader() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { header?.didScroll() }

    private var canRefresh: Bool {
        guard visible, let services = pages?.services else { return false }
        return services.account?.id == jobs.store.account.id && services.gateway === jobs.store.client
    }

    func refreshAvailability() {
        guard visible else { return }
        let next = todoContext.map { TasksHub.store($0) }
        if watching !== next {
            watching?.setVisible(false)
            watching = next
            next?.prepare()
            next?.setVisible(true)
            if let next {
                Task { [weak self] in
                    guard let self, self.canRefresh, self.watching === next else { return }
                    await next.refresh()
                }
            }
        }
        let availableBoard = (!phone || phoneSource == .board) && supportsBoard ? pages?.kanbanStore : nil
        if board !== availableBoard {
            board = availableBoard
            availableBoard?.prepare()
            availableBoard?.refreshAll(force: false)
        }
        updateItems()
        observeStores()
    }

    private func observeStores() {
        guard visible else { return }
        observation += 1
        let version = observation
        withObservationTracking {
            _ = jobs.store.dismissedFailures
            _ = jobs.store.runInFlight
            _ = jobs.store.stillRunning
            _ = jobs.store.jobs
            _ = jobs.store.blueprints
            _ = jobs.store.readOnlyGateway
            _ = jobs.store.loading
            _ = jobs.store.hasList
            _ = jobs.store.loadError
            _ = jobs.store.loadInterrupted
            _ = watching?.goalsSupported
            _ = watching?.needsAddOn
            _ = watching?.settings.enabled
            if !schedules {
                _ = watching?.tasks
                _ = watching?.goals
                _ = watching?.loading
                _ = watching?.error
                _ = watching?.loadInterrupted
            }
            _ = board?.board
            _ = board?.boardError
            _ = board?.loadInterrupted
            _ = board?.loadingBoard
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observation == version else { return }
                self.observeStores()
            }
        }
        draw()
    }

    // A store read can still serve other pages. Release only this pull's UI
    // ownership so its late completion cannot stop a newer refresh.
    private func releaseRefresh() {
        refreshGeneration += 1
        refreshing = nil
        requestedRefresh = false
        if list.refreshControl?.isRefreshing == true { list.refreshControl?.endRefreshing() }
    }

    private func refresh() {
        guard refreshing == nil else { return }
        let source = phoneSource
        let generation = refreshGeneration
        refreshing = Task { [weak self] in
            guard let self, generation == self.refreshGeneration else { return }
            defer {
                if generation == self.refreshGeneration {
                    self.list.refreshControl?.endRefreshing()
                    self.refreshing = nil
                    if self.canRefresh { self.draw() }
                }
            }
            guard self.canRefresh else { return }
            guard self.phoneSource == source else { return }
            self.requestedRefresh = true
            if self.phone {
                switch source {
                case .jobs: await self.jobs.store.refresh()
                case .todos, .goals: await self.watching?.refresh(force: true)
                case .board: _ = await self.board?.pullToRefresh()
                }
                return
            }
            async let jobsRead: Void = self.jobs.store.refresh()
            async let tasksRead: Void? = self.watching?.refresh(force: true)
            async let boardRead = self.board?.pullToRefresh()
            _ = await (jobsRead, tasksRead, boardRead)
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        searchCapsule?.updateSearchState()
        let text = (searchController.searchBar.text ?? "").pgTrim
        guard text != query else { return }
        query = text
        draw()
    }

    private func scheduleEntries() -> [Entry] {
        let now = Date()
        let profile = selectedProfile
        let store = jobs.store
        let schedules = store.jobs.compactMap { job -> Schedule? in
            guard profile == nil || profile == job.owner else { return nil }
            let schedule = Schedule(job, attention: store.attention(job, now: now), running: store.showsRunning(job))
            return Status.forJob(schedule.section) == status ? schedule : nil
        }
        return schedules.sorted { $0.precedes($1) }.compactMap { item -> Entry? in
            let job = item.job
            let icon = ScheduleIcon.resolve(job)
            let title = icon.title(store.title(job))
            let agent = context?.botName(job.owner) ?? job.profileName ?? job.owner
            let group: Group
            let note: String
            switch item.section {
            case .needsAttention:
                group = .attention
                note = job.lastError.flatMap { $0.isEmpty ? nil : ErrorPlainWords.explain($0).title } ?? JobWords.statusWord(job)
            case .running:
                group = .running
                note = JobWords.scheduleCadence(job)
            case .completed:
                group = .recent
                note = JobWords.hasFailedResult(job) ? String(localized: "Last run failed") : JobWords.scheduleWords(job)
            case .paused, .scheduled:
                group = .upcoming
                note = item.date == nil ? JobWords.scheduleWords(job) : JobWords.scheduleCadence(job)
            }
            let detail = [agent, note].filter { !$0.isEmpty && $0 != "—" }.joined(separator: " · ")
            if !query.isEmpty {
                let terms = [title, detail, job.name, job.prompt, job.scheduleDisplay, job.schedule?.expr,
                             job.deliver, JobWords.rowSubtitle(job, now: now)]
                guard terms.contains(where: { $0?.localizedCaseInsensitiveContains(query) == true }) else { return nil }
            }
            return Entry(source: .jobs, key: job.key, title: title, detail: detail, group: group,
                         date: item.date, trailing: nil, owner: job.owner, icon: icon)
        }
    }

    private func entries() -> [Entry] {
        let now = Date()
        let calendar = Calendar.current
        let profile = selectedProfile
        func scheduled(_ date: Date?) -> Group {
            guard let date else { return .upcoming }
            if calendar.isDate(date, inSameDayAs: now) { return .today }
            return date < now ? .attention : .upcoming
        }
        func words(_ source: Source, _ bot: String?, _ note: String?) -> String {
            let owner = bot.flatMap { context?.botName($0) }
            return [source.name, owner, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        func time(_ date: Date?, hasTime: Bool = true) -> String? {
            guard let date else { return nil }
            if calendar.isDate(date, inSameDayAs: now) {
                return hasTime ? date.formatted(date: .omitted, time: .shortened) : nil
            }
            return date.formatted(.dateTime.month(.defaultDigits).day())
        }
        var result: [Entry] = []
        for job in jobs.store.jobs where !phone && (profile == nil || job.owner == profile) {
            let attention = jobs.store.attention(job, now: now)
            let section: JobWords.Section = jobs.store.showsRunning(job) ? .running : attention.section
            let keywords = [jobs.store.title(job), job.prompt, job.scheduleDisplay, job.schedule?.expr,
                            job.deliver, JobWords.rowSubtitle(job, now: now)].compactMap { $0 }.joined(separator: " ")
            if let recent = status.recentJob(job, section: section) {
                result.append(Entry(source: .jobs, key: job.key, title: JobWords.jobTitle(job),
                                    detail: words(.jobs, job.owner, recent.detail),
                                    group: .recent, date: recent.date, trailing: time(recent.date), keywords: keywords))
            }
            guard section != .completed, Status.forJob(section) == status else { continue }
            let next = PagesDate.parse(job.nextRunAt)
            let dueToday = next.map { calendar.isDate($0, inSameDayAs: now) } ?? false
            let group: Group = section == .needsAttention ? .attention : section == .running ? .running :
                (dueToday && section != .paused ? .today : .upcoming)
            let note = group == .attention ? (job.lastError.flatMap { $0.isEmpty ? nil : ErrorPlainWords.explain($0).title } ?? JobWords.statusWord(job)) :
                section == .running ? JobWords.statusWord(job) : JobWords.scheduleWords(job)
            result.append(Entry(source: .jobs, key: job.key, title: JobWords.jobTitle(job),
                                detail: words(.jobs, job.owner, note), group: group, date: next,
                                trailing: group == .attention ? String(localized: "Review Cause") : section == .paused ? nil : time(next),
                                keywords: keywords, owner: job.owner))
        }
        if status != .paused || phoneSource == .goals, let watching, !watching.needsAddOn && watching.settings.enabled {
            for task in watching.tasks where profile == nil || task.bot == profile {
                if task.status == "done" {
                    let end = PagesDate.parse(task.doneAt ?? task.updatedAt)
                    let made = task.made.last { $0.kind == "file" || $0.kind == "link" }
                    result.append(Entry(source: .todos, key: task.id, title: task.title,
                                        detail: words(.todos, task.bot, made?.title ?? task.statusNote),
                                        group: .recent, date: end, trailing: time(end), output: made))
                    continue
                }
                guard status == .enabled else { continue }
                let due = TodoDates.due(task.due)
                let section = TodoSections.section(task, now: now)
                let attention = section == .ready || section == .needsYou || section == .overdue
                let list = watching.sections.first { $0.id == task.section }?.name
                let note = TodoWords.dueInRow(task, section: section, now: now) ?? task.statusNote
                let detail = words(.todos, task.bot, attention || task.status == "working" ? note : list)
                result.append(Entry(source: .todos, key: task.id, title: task.title, detail: detail,
                                    group: attention ? .attention : task.status == "working" ? .running : scheduled(due?.date), date: due?.date,
                                    trailing: time(due?.date, hasTime: due?.hasTime == true), keywords: note, owner: task.bot))
            }
            if (status == .enabled || phoneSource == .goals) && watching.goalsSupported {
                for goal in watching.goals {
                    let goalStatus: Status = switch goal.state {
                    case .active: .enabled
                    case .paused: .paused
                    case .achieved, .letGo: .completed
                    }
                    guard goalStatus == status else { continue }
                    if let profile, goal.lead != profile && !goal.helpers.contains(profile) { continue }
                    let progress = GoalViews.fraction(goal, tasks: watching.tasks).map(GoalViews.percent)
                    let line = GoalViews.line(goal, tasks: watching.tasks, now: now)
                    result.append(Entry(source: .goals, key: goal.id, title: goal.title, detail: words(.goals, goal.lead, line),
                                        group: status == .completed ? .recent : .goals, date: TodoDates.due(goal.due)?.date, trailing: progress,
                                        keywords: words(.goals, goal.lead, GoalViews.current(goal)?.title)))
                }
            }
        }
        if status != .paused, let board {
            for task in board.board?.allTasks ?? [] {
                guard task.status != "archived", profile == nil || profile == task.assignee else { continue }
                let done = ["done", "completed"].contains(task.status)
                guard done || status == .enabled else { continue }
                let group: Group = done ? .recent : task.status == "blocked" ? .attention : task.status == "running" ? .running : .upcoming
                let end = task.completedAt.map { Date(timeIntervalSince1970: $0 > 1e11 ? $0 / 1000 : $0) }
                result.append(Entry(source: .board, key: task.id, title: task.title,
                                    detail: words(.board, task.assignee, board.boardTitle), group: group, date: end,
                                    trailing: done ? time(end) : KanbanModel.label(task.status), owner: task.assignee))
            }
        }
        return result.filter { entry in
            if phone {
                guard entry.source == phoneSource, (entry.group == .recent) == (status == .completed) else { return false }
            }
            return query.isEmpty || [entry.title, entry.detail, entry.keywords, entry.trailing ?? ""].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    private func loadState(hasRows: Bool) -> (pending: Bool, error: String?) {
        // Suppress an interrupted background read before combining sources. Otherwise a
        // timeout in one source could hide a refusal in another on the combined overview.
        let quiet = hasRows && !requestedRefresh
        let jobs = (self.jobs.store.loading, quiet && self.jobs.store.loadInterrupted ? nil : self.jobs.store.loadError)
        let todos = (watching?.loading == true, quiet && watching?.loadInterrupted == true ? nil : watching?.error)
        let board = (self.board?.loadingBoard == true, quiet && self.board?.loadInterrupted == true ? nil : self.board?.boardError)
        if phone {
            switch phoneSource {
            case .jobs: return jobs
            case .todos, .goals: return todos
            case .board: return board
            }
        }
        return status.loadState(jobs: jobs, todos: (todos.0, watching?.needsAddOn == true ? nil : todos.1), board: board)
    }

    private func nextPhonePosition() -> InkBotListHistory<PhoneSection, String>.Place? {
        guard phone else { return nil }
        let scope = selectedProfile ?? PagesScope.all
        if let previous = history.scope, previous != scope { releaseRefresh() }
        return history.move(to: PhoneSection(source: phoneSource, status: status), scope: scope, query: query) {
            let depth = max(0, list.contentOffset.y + list.adjustedContentInset.top)
            guard let row = list.indexPathsForVisibleRows?.first, row.section == 0,
                  let entries = sections.first?.1, entries.indices.contains(row.row) else { return .init(depth: depth) }
            return .init(depth: depth, anchor: (entries[row.row].key, list.rectForRow(at: row).minY - depth))
        }
    }

    private func draw() {
        guard visible else { return }
        let position = nextPhonePosition()
        if phone { updatePhoneControls() }
        let rows = schedules ? scheduleEntries() : entries()
        updateScopeHeader()
        if phone {
            sections = rows.isEmpty ? [] : [(.upcoming, rows)]
        } else {
            groupEntries(rows)
        }
        let (pending, error) = loadState(hasRows: !rows.isEmpty)
        if schedules, status == .enabled, query.isEmpty, rows.contains(where: { $0.group == .attention }) {
            jobs.store.markAttentionSeen()
        }
        let profile = selectedProfile
        let emptyScope = rows.isEmpty && !jobs.store.jobs.contains { profile == nil || $0.owner == profile }
        let offerTemplates = schedules && emptyScope && query.isEmpty && status == .enabled && jobs.store.hasList &&
            context?.readOnly == false && jobs.actions.canEdit && error == nil && !pending
        templates = offerTemplates ? Array(availableTemplates.prefix(3)) : []
        // A saved list remains usable through an automatic reconnect. A pull-to-refresh or
        // an explicit retry still deserves an answer, as does any non-transport failure.
        if error == nil, !pending, refreshing == nil { requestedRefresh = false }
        let retrying = requestedRefresh && refreshing != nil
        let failure: UIView?
        if let error, !retrying, !(pending && rows.isEmpty) {
            let interrupted = switch phoneSource {
            case .jobs: jobs.store.loadInterrupted
            case .todos, .goals: watching?.loadInterrupted == true
            case .board: board?.loadInterrupted == true
            }
            failure = loadFailureRow(detail: phone && interrupted ? nil : error, hasRows: !rows.isEmpty)
        } else { failure = nil }
        // Keep a failed pull beside the refresh control, even when the list is long.
        if phone { list.tableHeaderView = failure }
        if let failure {
            list.tableFooterView = phone ? nil : failure
        } else if rows.isEmpty {
            let empty = phone && !schedules ? String(localized: "No Results") : schedules && status == .completed ? String(localized: "No Ended Tasks") : status.empty
            let loading = pending || retrying
            var config = UIButton.Configuration.plain()
            config.showsActivityIndicator = loading
            config.title = loading ? String(localized: "Loading…") : query.isEmpty ? empty : String(localized: "No Results")
            let create = !loading && query.isEmpty && status == .enabled && context?.readOnly == false && jobs.actions.canEdit && (!phone || (schedules && emptyScope))
            if create {
                config.title = phone ? String(localized: "Custom Scheduled Task") : String(localized: "Give your agent a recurring task")
                config.subtitle = phone ? nil : String(localized: "New Task")
                config.image = InkGlyph.barImage("plus.circle", size: 20)
                config.imagePlacement = .top
            }
            config.titleAlignment = .center
            config.baseForegroundColor = create ? InkBotPalette.tintText : InkBotPalette.label2
            let placeholder = UIButton(configuration: config)
            if create {
                placeholder.addAction(UIAction { [weak self] _ in
                    if let self { self.jobs.actions.newJob(from: self) }
                }, for: .primaryActionTriggered)
            }
            placeholder.titleLabel?.numberOfLines = 3
            placeholder.isUserInteractionEnabled = create
            if !create { placeholder.accessibilityTraits = .staticText }
            let footer = UIView(frame: CGRect(x: 0, y: 0, width: list.bounds.width, height: 116))
            placeholder.translatesAutoresizingMaskIntoConstraints = false
            footer.addSubview(placeholder)
            NSLayoutConstraint.activate([
                placeholder.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
                placeholder.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
                placeholder.widthAnchor.constraint(lessThanOrEqualTo: footer.widthAnchor, constant: -40)
            ])
            list.tableFooterView = footer
        } else { list.tableFooterView = nil }
        list.reloadData()
        position?.restore(in: list) { key in
            guard let index = rows.firstIndex(where: { $0.key == key }) else { return nil }
            return list.rectForRow(at: IndexPath(row: index, section: 0))
        }
    }

    private func loadFailureRow(detail: String?, hasRows: Bool) -> UIView {
        let title = hasRows ? String(localized: "Couldn’t Refresh") : String(localized: "Couldn’t load")
        let category = traitCollection.preferredContentSizeCategory
        let label = UILabel()
        label.accessibilityIdentifier = "inkbot.tasks.loadFailure"
        label.text = title
        label.font = InkBotFont.scaled(14, like: .subheadline, category: category)
        label.textColor = InkBotPalette.label2
        label.numberOfLines = 0
        label.textAlignment = .center

        let retry = UIButton(type: .system)
        retry.accessibilityIdentifier = "inkbot.tasks.retry"
        retry.setTitle(String(localized: "Try Again"), for: .normal)
        retry.titleLabel?.font = InkBotFont.scaled(14, weight: .semibold, like: .subheadline, category: category)
        retry.tintColor = InkBotPalette.tintText
        retry.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .primaryActionTriggered)
        let actions = UIStackView(arrangedSubviews: [retry])
        if let reason = detail, !reason.isEmpty {
            let info = UIButton(type: .system)
            info.setImage(UIImage(systemName: "info.circle"), for: .normal)
            info.tintColor = InkBotPalette.label2
            info.accessibilityLabel = String(localized: "Show Details")
            info.accessibilityIdentifier = "inkbot.tasks.failureDetails"
            info.addAction(UIAction { [weak self] _ in
                guard let self, self.canRefresh else { return }
                let alert = UIAlertController(title: title, message: PageStates.scrubbed(reason), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                self.present(alert, animated: true)
            }, for: .primaryActionTriggered)
            actions.addArrangedSubview(info)
        }
        for button in actions.arrangedSubviews {
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        let row = UIStackView(arrangedSubviews: [label, actions])
        row.alignment = .center
        row.spacing = InkBotSpacing.controlGap
        let width = list.bounds.width
        let inset = InkBotListMetrics.inset(width)
        if category.isAccessibilityCategory || row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width > width - 2 * inset {
            row.axis = .vertical
        }
        let footer = UIStackView(arrangedSubviews: [row])
        footer.axis = .vertical
        footer.alignment = .center
        footer.isLayoutMarginsRelativeArrangement = true
        footer.directionalLayoutMargins = .init(top: 8, leading: inset, bottom: 8, trailing: inset)
        if phone { footer.overrideUserInterfaceStyle = PageBackdrop.inkStyle(on: self) }
        let height = footer.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                   withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        footer.frame = CGRect(x: 0, y: 0, width: width, height: ceil(height))
        return footer
    }

    private func groupEntries(_ rows: [Entry]) {
        sections = Group.allCases.compactMap { group in
            var values = rows.filter { $0.group == group }
            if group == .recent {
                values.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                recentCount = values.count
                if status == .enabled && query.isEmpty { values = Array(values.prefix(3)) }
            } else {
                values.sort { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            }
            return values.isEmpty ? nil : (group, values)
        }
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count + (templates.isEmpty ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == sections.count ? templates.count : (status == .enabled && folded.contains(sections[section].0) ? 0 : sections[section].1.count)
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if section == sections.count { return InkBotListMetrics.height + 6 }
        return !phone && status == .enabled ? ceil(InkBotListMetrics.font(.semibold).lineHeight) + 27 : .leastNormalMagnitude
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if section == sections.count {
            let stack = UIStackView()
            if phone {
                templateHeader = stack
                stack.overrideUserInterfaceStyle = PageBackdrop.inkStyle(on: self)
            }
            stack.isLayoutMarginsRelativeArrangement = true
            stack.directionalLayoutMargins = .init(top: 0, leading: InkBotListMetrics.inset(list.bounds.width), bottom: 0, trailing: 0)
            let title = UILabel()
            title.font = InkBotListMetrics.font(.semibold)
            title.text = String(localized: "Start from a Template")
            title.textColor = InkBotPalette.label2
            title.accessibilityTraits.insert(.header)
            stack.addArrangedSubview(title)
            return stack
        }
        guard !phone, status == .enabled else { return nil }
        let header = UIView()
        header.backgroundColor = InkBotPalette.panePage
        let (group, rows) = sections[section]
        let label = UIButton(type: .system)
        label.contentHorizontalAlignment = .leading
        let recent = group == .recent
        label.setTitle(group.title + "  " + String(recent ? recentCount : rows.count) + (recent ? "    " + String(localized: "View All") + " ›" : folded.contains(group) ? "  ›" : "  ﹀"), for: .normal)
        label.titleLabel?.font = InkBotListMetrics.font(.semibold)
        label.tintColor = InkBotPalette.label2
        label.accessibilityIdentifier = "inkbot.group.\(group)"
        label.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if recent {
                self.status = .completed
                self.list.setContentOffset(CGPoint(x: 0, y: -self.list.adjustedContentInset.top), animated: false)
            } else if !self.folded.insert(group).inserted { self.folded.remove(group) }
            self.draw()
        }, for: .touchUpInside)
        label.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(label)
        let inset = InkBotListMetrics.inset(tableView.bounds.width)
        label.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -inset).isActive = true
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: inset),
            label.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -7)
        ])
        return header
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let carded = phone && BackdropCards.on(self)
        if indexPath.section == sections.count {
            let blueprint = templates[indexPath.row]
            let cell = tableView.dequeueReusableCell(withIdentifier: "schedule", for: indexPath)
            cell.backgroundColor = .clear
            cell.separatorInset = UIEdgeInsets(top: 0, left: tableView.bounds.width, bottom: 0, right: 0)
            cell.accessibilityIdentifier = "inkbot.tasks.recommendation." + blueprint.key
            cell.contentConfiguration = UIHostingConfiguration {
                BlueprintRowView(blueprint: blueprint)
                    .background {
                        if carded {
                            SoftCardBackground()
                                .inkBotColumn()
                                .padding(.vertical, InkBotSpacing.itemGap / 2)
                        }
                    }
            }.margins(.all, 0)
            return cell
        }
        let row = sections[indexPath.section].1[indexPath.row]
        let last = indexPath.row == sections[indexPath.section].1.count - 1
        let taskCell = tableView.dequeueReusableCell(withIdentifier: schedules ? "taskRow" : "work", for: indexPath) as! InkBotTaskRowCell
        taskCell.configureRow(phone: phone, carded: carded, first: indexPath.row == 0, last: last)
        if phone {
            let leading = taskCell.rowInset(for: tableView.bounds.width) + InkBotListStyle.slot + InkBotListStyle.gap
            let title = !schedules && row.source == .jobs ? JobRowView.cardTitle(row.title).title : row.title
            let time = schedules ? row.date?.formatted(date: .omitted, time: .shortened) : row.trailing
            SpringRowPan.identity(on: taskCell, leadingWidth: leading,
                                  time: row.group == .attention || row.group == .running ? nil : time, title: title)
        }
        if schedules {
            taskCell.accessibilityIdentifier = (row.group == .recent ? "inkbot.completed." : "inkbot.schedule.") + row.key
            taskCell.contentConfiguration = UIHostingConfiguration {
                ScheduleRow(row: row, last: last)
            }.margins(.vertical, 0).margins(.horizontal, taskCell.rowInset(for: tableView.bounds.width))
            return taskCell
        }
        let cell = taskCell as! InkBotWorkCell
        let alert = row.group == .attention
        let running = row.group == .running
        let recent = row.group == .recent
        cell.accessibilityIdentifier = (recent ? "inkbot.completed." : row.source == .jobs ? "inkbot.schedule." : "inkbot.work.") + row.key
        cell.display(title: row.source == .jobs ? JobRowView.cardTitle(row.title).title : row.title, subtitle: row.detail,
                     icon: alert ? "exclamationmark.circle" : recent ? "checkmark.circle" : running ? "ellipsis.circle" : row.source.symbol,
                     trailing: running ? String(localized: "Running Now") : row.trailing, alert: alert)
        let actor = running ? context?.bots.first { $0.id == row.owner } : nil
        let glyph = row.source == .jobs && !recent && !running && !alert ? JobRowView.cardTitle(row.title).icon : nil
        cell.identity(actor, account: context?.account.id, glyph: glyph)
        cell.accessoryView = nil
        if let output = row.output {
            let button = UIButton(type: .system)
            button.frame.size = CGSize(width: 44, height: 44)
            button.setImage(UIImage(systemName: "doc"), for: .normal)
            button.accessibilityLabel = output.title
            button.addAction(UIAction { [weak self] _ in self?.showOutput(output, for: row) }, for: .touchUpInside)
            cell.accessoryView = button
        }
        return cell
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPath.section < sections.count else { return nil }
        let entry = sections[indexPath.section].1[indexPath.row]
        guard entry.source == .jobs, let context, !context.readOnly || !jobs.actions.canEdit else { return nil }
        let key = entry.key
        let source = tableView.cellForRow(at: indexPath)
        return UIContextMenuConfiguration(identifier: key as NSString, previewProvider: nil) { [weak self, weak source] _ in
            guard let self, let context = self.context, !context.readOnly || !self.jobs.actions.canEdit,
                  let job = self.jobs.store.job(key: key) else { return nil }
            return self.jobs.listMenu(job, from: self) { [weak source] in source }
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == sections.count {
            guard context?.readOnly == false, !jobs.store.readOnlyGateway,
                  templates.indices.contains(indexPath.row) else { return }
            let blueprint = templates[indexPath.row]
            guard selectedProfile == nil || selectedProfile == jobs.store.listProfile,
                  jobs.store.blueprints.contains(blueprint) else { return }
            jobs.actions.startRecommendation(blueprint, from: self)
            return
        }
        let row = sections[indexPath.section].1[indexPath.row]
        open(row.source, key: row.key)
    }

    private func showOutput(_ output: TodoMade, for row: Entry) {
        guard let context, let task = watching?.tasks.first(where: { $0.id == row.key }),
              task.made.contains(output) else { return }
        if output.kind == "link", let url = TodoMade.linkURL(output.ref) { UIApplication.shared.open(url); return }
        let link = TaskChatLinks.link(task, account: context.account)
        let profile = link?.profile ?? task.helper ?? task.source?.profile ?? "default"
        let media = MediaContext(accountId: context.account.id, profile: profile, storedSessionId: link?.sessionId)
        WorkspacePage.present(path: output.ref, workspace: ChatWorkspace(client: context.client, profile: profile), media: media, from: self)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard tableView.gestureRecognizers?.contains(where: { $0 is SpringRowPan }) != true else { return nil }
        return springActions(at: indexPath)?.shortTitles()
    }

    private func springActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard sections.indices.contains(indexPath.section), sections[indexPath.section].1.indices.contains(indexPath.row),
              context?.readOnly == false, jobs.actions.canEdit else { return nil }
        let row = sections[indexPath.section].1[indexPath.row]
        guard row.source == .jobs, let job = jobs.store.job(key: row.key), !jobs.store.isBusy(job) else { return nil }
        guard row.group != .running, !jobs.store.showsRunning(job), !JobWords.isRunning(job) else { return nil }
        let run = UIContextualAction(style: .normal, title: String(localized: "Run Now")) { [weak self] _, _, done in
            guard let self, self.context?.readOnly == false, self.jobs.actions.canEdit,
                  let current = self.jobs.store.job(key: row.key), !self.jobs.store.isBusy(current),
                  !self.jobs.store.showsRunning(current), !JobWords.isRunning(current) else { done(false); return }
            done(true)
            self.jobs.actions.runNow(current, from: self)
        }
        let pause = UIContextualAction(style: .normal, title: JobActions.isPaused(job) ? String(localized: "Resume") : String(localized: "Pause")) { [weak self] _, _, done in
            guard let self, self.context?.readOnly == false, self.jobs.actions.canEdit,
                  let current = self.jobs.store.job(key: row.key), !self.jobs.store.isBusy(current),
                  !self.jobs.store.showsRunning(current), !JobWords.isRunning(current),
                  JobActions.isPaused(current) == JobActions.isPaused(job) else { done(false); return }
            done(true)
            self.jobs.actions.togglePause(current, from: self)
        }
        if phone {
            run.image = UIImage(systemName: "bolt.fill")
            pause.image = UIImage(systemName: JobActions.isPaused(job) ? "play.fill" : "pause.fill")
        }
        run.backgroundColor = InkBotPalette.actionBlue
        pause.backgroundColor = InkBotPalette.actionOrange
        let actions = UISwipeActionsConfiguration(actions: row.group == .running || row.group == .recent ? [run] : [pause, run])
        actions.performsFirstActionWithFullSwipe = false
        return actions
    }

    func prepareAlternatives(_ model: JobEditorModel) {
        for source in sources where source != .jobs {
            let hints: [String]
            switch source {
            case .todos: hints = ["待办","提醒我","todo","to do"]
            case .goals: hints = ["目标","goal"]
            case .board: hints = ["看板","kanban"]
            case .jobs: continue
            }
            model.alternatives.append((source.createTitle, hints, { [weak self, weak model] in
                guard let self, let model, self.context?.readOnly == false, self.sources.contains(source) else { return }
                let title = model.form.prompt.pgTrim
                let actor = model.bots.first { title.localizedCaseInsensitiveContains($0.name) }?.id
                self.dismiss(animated: true) { [weak self] in
                    guard let self, self.context?.readOnly == false, self.sources.contains(source) else { return }
                    if self.usesPhoneSheets {
                        self.openPhoneSheet(source, key: nil, actor: actor, seed: title)
                        return
                    }
                    switch source {
                    case .todos: self.todoActionHost(nil)?.newTask(bot: actor, seed: title)
                    case .goals: self.todoActionHost(.goals)?.newGoal(seed: title)
                    case .board: self.boardActionHost()?.newTask(seed: title)
                    case .jobs: break
                    }
                }
            }))
        }
    }

    private var availableTemplates: [Blueprint] {
        guard selectedProfile == nil || selectedProfile == jobs.store.listProfile else { return [] }
        return jobs.store.blueprints
    }

    private func creationMenu() -> [UIMenuElement] {
        guard context?.readOnly == false, !jobs.store.readOnlyGateway else { return [] }
        if phone && !schedules {
            let source = phoneSource
            let create = UIAction(title: source.createTitle, image: UIImage(systemName: source.symbol)) { [weak self] _ in
                self?.open(source, create: true)
            }
            create.accessibilityIdentifier = "inkbot.tasks.createSection"
            return [create]
        }
        if phone {
            let custom = UIAction(title: String(localized: "Custom Scheduled Task"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                self?.open(.jobs, create: true)
            }
            custom.accessibilityIdentifier = "inkbot.tasks.custom"
            let profile = jobs.store.listProfile
            let choices = availableTemplates.map { blueprint in
                let action = UIAction(title: blueprint.displayTitle, image: UIImage(systemName: ScheduleIcon.template(blueprint).symbol)) { [weak self] _ in
                    guard let self, self.context?.readOnly == false, !self.jobs.store.readOnlyGateway,
                          profile == self.jobs.store.listProfile, self.availableTemplates.contains(blueprint) else { return }
                    self.jobs.actions.startRecommendation(blueprint, from: self)
                }
                action.accessibilityIdentifier = "inkbot.tasks.recommendation." + blueprint.key
                return action
            }
            guard !choices.isEmpty else { return [custom] }
            return [custom, UIMenu(title: String(localized: "Start from a Template"), options: .displayInline, children: choices)]
        }
        return sources.map { source in
            UIAction(title: source.name, image: UIImage(systemName: source.symbol)) { [weak self] _ in self?.open(source, create: true) }
        }
    }

    private func open(_ source: Source, key: String? = nil, create: Bool = false) {
        guard sources.contains(source), let context else { return }
        if create && (context.readOnly || jobs.store.readOnlyGateway) { return }
        if phone, key == nil, !create {
            selectSource(source)
            return
        }
        if usesPhoneSheets, source != .jobs {
            openPhoneSheet(source, key: key)
            return
        }
        switch source {
        case .jobs:
            if let key {
                jobs.openDetail(key, from: self)
            } else if create {
                jobs.actions.newJob(from: self)
            } else {
                showJobs()
            }
        case .todos:
            guard let page = todoActionHost(nil) else { return }
            if let key { page.openTask(key) }
            else if create { page.newTask() }
        case .goals:
            guard let page = todoActionHost(.goals) else { return }
            if let key { page.openGoal(key) }
            else if create { page.newGoal() }
        case .board:
            guard let page = boardActionHost() else { return }
            if let key { page.openTask(key) }
            else if create { page.newTask() }
        }
    }

    private var usesPhoneSheets: Bool {
        phone && (tabBarController as? MainTabController)?.split?.isDouble != true
    }

    /// The segmented dashboard already is the list. Pushing a second list here
    /// left the user on a different page after closing a card or cancelling Add.
    private func openPhoneSheet(_ source: Source, key: String?, actor: String? = nil, seed: String = "") {
        guard navigationController?.topViewController === self, presentedViewController == nil,
              let context, key != nil || (!context.readOnly && !jobs.store.readOnlyGateway) else { return }
        if source == .board {
            guard supportsBoard, let store = pages?.kanbanStore else { return }
            if let key {
                guard store.board?.allTasks.contains(where: { $0.id == key }) == true else { return }
                store.onNotice = { [weak self] text in self?.boardNotice(text) }
                store.onWriteFailed = { [weak self] text in
                    PagesHaptics.error()
                    self?.boardNotice(text)
                }
                store.onWriteSucceeded = { PagesHaptics.success() }
                present(KanbanTaskSheet.make(taskId: key, store: store, services: context.pages), animated: true)
            } else {
                NewTaskSheet.presentOverList(from: self, store: store, services: context.pages, seed: seed)
            }
            return
        }
        guard let context = todoContext, let store = watching, !store.needsAddOn,
              store.settings.enabled, key != nil || !store.readOnlyGateway else { return }
        store.onNotice = { [weak self] text in
            guard let self, self.context != nil else { return }
            if let sheet = self.presentedViewController { TaskSheets.notice(text, over: sheet) }
            else if self.viewIfLoaded?.window != nil { PagesHUD.show(text, from: self) }
        }
        switch source {
        case .todos:
            if let key { openPhoneTodo(key); return }
            PagesHaptics.selection()
            let preferred = actor.flatMap { id in context.bots.contains { $0.id == id } ? id : nil }
                ?? selectedProfile.flatMap { $0 == PagesScope.me ? nil : $0 }
            let form = NewTodoSheet.make(store: store, bots: context.bots, preferredBot: preferred, seed: seed) { [weak self] task in
                guard let task, task.helper != nil else { return }
                self?.openPhoneTodo(task.id, question: task.whoKind == .bot ? TaskNow.startRequest : TodoWords.helpQuestion)
            }
            present(form, animated: true)
        case .goals:
            guard store.goalsSupported else { return }
            if let key { openPhoneGoal(key); return }
            PagesHaptics.selection()
            let form = NewGoalSheet.make(store: store, seed: seed, onCreated: { [weak self] goal in
                if let goal { self?.openPhoneGoal(goal.id) }
            }, onPlan: { [weak self] goal, plan in
                self?.openPhoneGoal(goal.id, plan: plan)
            })
            present(form, animated: true)
        case .jobs, .board: break
        }
    }

    private func boardNotice(_ text: String) {
        guard context != nil else { return }
        if let sheet = presentedViewController as? UINavigationController,
           let task = sheet.viewControllers.first as? KanbanTaskHostController {
            task.model.show(text)
        } else if viewIfLoaded?.window != nil { PagesHUD.show(text, from: self) }
    }

    private func openPhoneTodo(_ id: String, question: String? = nil, replacing: Bool = false) {
        guard let context = todoContext, let store = watching, store.task(id) != nil,
              navigationController?.topViewController === self, presentedViewController == nil else { return }
        TaskSheets.presentTask(id, store: store, context: context, from: self, question: question,
                               animated: !replacing) { [weak self] words in
            // Assign can finish after a swipe to dismiss. Only replace the sheet
            // whose task acquired a chat, never another detail opened since.
            guard let self, let sheet = self.presentedViewController as? UINavigationController,
                  !sheet.isBeingDismissed, TodoSheet.model(of: sheet.viewControllers.first)?.taskID == id else { return }
            sheet.dismiss(animated: false) { [weak self] in
                self?.openPhoneTodo(id, question: words, replacing: true)
            }
        }
    }

    private func openPhoneGoal(_ id: String, plan: String? = nil) {
        guard let context = todoContext, let store = watching, store.goal(id) != nil,
              navigationController?.topViewController === self, presentedViewController == nil else { return }
        TaskSheets.presentGoal(id, store: store, context: context, from: self, chat: plan != nil, plan: plan)
    }

    /// Use a synchronous push for notifications and shortcuts that open a detail immediately.
    private func reveal(_ page: UIViewController) {
        guard let navigationController else { return }
        if navigationController.topViewController !== page {
            if navigationController.viewControllers.contains(where: { $0 === page }) {
                navigationController.popToViewController(page, animated: false)
            } else {
                if phone { navigationController.popToViewController(self, animated: false) }
                else { navigationController.popToRootViewController(animated: false) }
                navigationController.pushViewController(page, animated: false)
            }
        }
        page.loadViewIfNeeded()
    }

    func showJobs() {
        if phone { selectSource(.jobs) }
        else { reveal(jobs) }
    }

    @discardableResult func showBoard() -> UIViewController? {
        guard supportsBoard else { return nil }
        if phone { selectSource(.board); return self }
        return boardActionHost()
    }

    fileprivate func boardActionHost() -> KanbanViewController? {
        guard supportsBoard, let page = activeBoard ?? (pages?.makeKanban() as? KanbanViewController) else { return nil }
        activeBoard = page
        reveal(page)
        return page
    }

    @discardableResult func showTasks() -> UIViewController? {
        guard todoContext != nil else { return nil }
        if phone { selectSource(.todos); return self }
        return todoActionHost(nil)
    }

    @discardableResult func showGoals() -> UIViewController? {
        guard todoContext != nil else { return nil }
        if phone { selectSource(.goals); return self }
        return todoActionHost(.goals)
    }

    func todoActionHost(_ view: TodoView?) -> TasksViewController? {
        guard let context = todoContext else { return nil }
        let store = TasksHub.store(context)
        if let current = navigationController?.viewControllers.reversed().compactMap({ $0 as? TasksViewController })
            .first(where: { $0.representsDashboardView(view, store: store) }) {
            reveal(current)
            if DeviceWord.isMac { current.show(view ?? .today) }
            return current
        }
        let page = TasksViewController(store: store, context: context, pinnedView: view)
        reveal(page)
        return page
    }
}

extension MainTabController {
    /// Route all mobile task destinations through the same dashboard, pinned or hidden.
    @discardableResult
    func openInkBotWorkPage(_ id: String) -> UIViewController? {
        func select(_ stack: UINavigationController) {
            if let split { split.switchPlace(to: stack) { self.show(stack) } }
            else { show(stack) }
        }
        #if targetEnvironment(macCatalyst)
        if ["tasks", "kanban"].contains(id),
           let stack = placedTab(tagged: TabChoice.page(id).tag) as? UINavigationController,
           let page = stack.viewControllers.first {
            select(stack)
            stack.popToRootViewController(animated: false)
            return page
        }
        #endif
        switch id {
        case "tasks", "goals", "kanban", "jobs":
            #if targetEnvironment(macCatalyst)
            guard let stack = controller(for: .jobs) as? UINavigationController,
                  let dashboard = stack.viewControllers.first as? InkBotTasksController else { return nil }
            if id == "kanban", !dashboard.supportsBoard { return nil }
            if id == "tasks" || id == "goals", dashboard.todoContext == nil { return nil }
            select(stack)
            #else
            guard let dashboard = taskOverview() else { return nil }
            dashboard.loadViewIfNeeded()
            #endif
            switch id {
            case "tasks": return dashboard.showTasks()
            case "goals": return dashboard.showGoals()
            case "kanban": return dashboard.showBoard()
            default:
                #if targetEnvironment(macCatalyst)
                dashboard.showJobs(); return dashboard.jobs
                #else
                dashboard.selectSource(.jobs)
                return dashboard
                #endif
            }
        case "artifacts":
            guard pages?.account?.isOpenClaw == false else { return nil }
            guard let stack = controller(for: .workspace) as? UINavigationController,
                  let library = stack.viewControllers.first as? ArtifactsViewController else { return nil }
            select(stack)
            stack.popToRootViewController(animated: false)
            return library
        default: return nil
        }
    }

    var canOpenInkBotGoals: Bool {
        guard let stack = controller(for: .jobs) as? UINavigationController,
              let dashboard = stack.viewControllers.first as? InkBotTasksController,
              let context = dashboard.todoContext else { return false }
        return TasksHub.loadedGoalsSupported(in: context)
    }

    var canOpenInkBotBoard: Bool {
        guard let pages, pages.account?.isOpenClaw == false, pages.availability != .absent else { return false }
        if let stack = placedTab(tagged: TabChoice.page("kanban").tag) as? UINavigationController,
           stack.viewControllers.first is KanbanViewController { return true }
        if let stack = controller(for: .jobs) as? UINavigationController,
           let dashboard = stack.viewControllers.first as? InkBotTasksController { return dashboard.supportsBoard }
        return false
    }

    /// The search action "New Task" creates a Kanban card. Recheck the live gateway and stack
    /// after the switch so that a second navigation or account change cancels the presentation.
    @discardableResult
    func openInkBotNewBoardTask() -> Bool {
        guard canOpenInkBotBoard, let context = MorePages.context, !context.readOnly else { return false }
        if UIDevice.current.userInterfaceIdiom == .phone, split?.isDouble != true {
            guard let stack = selectedViewController as? UINavigationController,
                  let source = stack.topViewController, source.viewIfLoaded?.window != nil,
                  source.presentedViewController == nil, stack.transitionCoordinator == nil,
                  services.account?.id == context.account.id, pages?.services === context.pages,
                  context.pages.gateway === context.client, let store = pages?.kanbanStore else { return false }
            return NewTaskSheet.presentOverList(from: source, store: store, services: context.pages)
        }
        guard let destination = openInkBotWorkPage("kanban"),
              let board = (destination as? KanbanViewController) ?? (destination as? InkBotTasksController)?.boardActionHost() else { return false }
        DispatchQueue.main.async { [weak self, weak board] in
            guard let self, self === MainTabController.current, let board,
                  self.selectedViewController === board.navigationController,
                  board.navigationController?.topViewController === board,
                  let live = MorePages.context, live.services === context.services,
                  live.account.id == context.account.id, live.client === context.client,
                  !live.readOnly, self.canOpenInkBotBoard else { return }
            board.newTask()
        }
        return true
    }
}
