import UIKit

// The opened cards' contents (docs/spec/1x-activity.md §4.1, §5.1, §6.3). Text on glass uses only label / label-2 at
// Footnote size or larger (owner: tertiary greys wash out on glass). Wrapping rows keep 12–14 pt vertical padding and
// trailing actions sit apart from the text (M:row-padding-feedback.md). Views are kept by id and updated in place, so a
// live update never rebuilds what is on screen (no flashing, no doubled text — M:subagent-card-glass.md).

enum ShelfText {
    static var footnote: UIFont { InkBotFont.preferred(.footnote) }
    static var footnoteBold: UIFont {
        let f = InkBotFont.preferred(.footnote)
        return InkBotFont.face(ofSize: f.pointSize, weight: .semibold)
    }
    static var caption: UIFont { InkBotFont.preferred(.caption1) }
    static var subheadline: UIFont { InkBotFont.preferred(.subheadline) }

    static func label(_ font: UIFont, color: UIColor = ChatPalette.label, lines: Int = 0) -> UILabel {
        let l = UILabel()
        l.font = font
        l.adjustsFontForContentSizeCategory = true
        l.textColor = color
        l.numberOfLines = lines
        l.lineBreakMode = .byWordWrapping
        return l
    }

    static var isLarge: Bool { UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory }
}

/// An opened card's body: `layoutRevision` moves only when something that can change its height changed, so the piece
/// measures it once per change (a running child's events, the shelf's own updates and the timers don't re-measure up
/// to 16 KiB of transcript each time).
@MainActor protocol ShelfMeasuredBody: UIView {
    var layoutRevision: Int { get }
}

/// Bumps a revision when the hash of a body's inputs changes.
struct ShelfRevision {
    private(set) var value = 0
    private var last: Int?
    mutating func note(_ hash: Int) {
        guard hash != last else { return }
        last = hash
        value &+= 1
    }
}

/// A row that highlights on press (fill-4) inside an opened card.
class ShelfRowControl: UIControl {
    override init(frame: CGRect) {
        super.init(frame: frame)
        PointerEffects.surface(self)   // [mac] Feel list B: lit under the pointer; its press is that fill, deeper
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted && !DeviceWord.isMac ? ChatPalette.fill4 : .clear }
    }
}

// Subagents (§4.1): SubagentBodies.swift.

// MARK: - Tasks (§5.1)

final class TasksBody: UIView, ShelfMeasuredBody {
    private var revision = ShelfRevision()
    var layoutRevision: Int { revision.value &+ disclosureRevision }
    private let stack = UIStackView()
    private var rows: [String: TaskRowView] = [:]
    private var order: [String] = []
    let completedButton = UIButton(type: .system)
    private var completed: [String] = []
    private var showsCompleted = false
    private var disclosureRevision = 0
    var onResize: (() -> Void)?

    private func arrangeRows() {
        let count = completed.count
        var wanted: [UIView] = order.dropLast(count).compactMap { rows[$0] }
        if count > 0 {
            var config = UIButton.Configuration.plain()
            config.title = String(localized: "Completed") + " · \(count)"
            config.image = UIImage(systemName: showsCompleted ? "chevron.down" : "chevron.forward")
            config.preferredSymbolConfigurationForImage = .init(textStyle: .caption1)
            config.imagePlacement = .trailing
            config.imagePadding = dp(8)
            config.contentInsets = .zero
            completedButton.configuration = config
            completedButton.accessibilityValue = showsCompleted ? String(localized: "Expanded") : String(localized: "Collapsed")
            wanted.append(completedButton)
            for id in completed {
                guard let row = rows[id] else { continue }
                row.isHidden = !showsCompleted
                if showsCompleted { wanted.append(row) }
            }
        }
        guard wanted != stack.arrangedSubviews else { return }
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        for view in wanted { stack.addArrangedSubview(view) }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        completedButton.accessibilityIdentifier = "chat.plan.completed"
        completedButton.contentHorizontalAlignment = .leading
        completedButton.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)).isActive = true
        completedButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            showsCompleted.toggle()
            disclosureRevision &+= 1
            arrangeRows()
            onResize?()
        }, for: .touchUpInside)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: dp(14)),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -dp(14)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -dp(4)),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var orderedRows: [TaskRowView] { order.compactMap { rows[$0] } }

    /// `historical`: Previous tasks (an in-progress item shows the pending ring).
    func update(_ todos: [TodoItem], historical: Bool, currentPlanItem: String? = nil, inlineFont: UIFont? = nil) {
        var h = Hasher()
        h.combine(todos); h.combine(historical)
        revision.note(h.finalize())
        let tree = TodoRules.tree(todos)
        // Keep siblings in tree order within each group. Cancellation is not completion.
        let ids: [String]
        let previous = completed
        if inlineFont == nil {
            completed = tree.filter { $0.item.status == .completed }.map(\.item.id)
            ids = tree.filter { $0.item.status == .inProgress || $0.item.status == .pending }.map(\.item.id)
                + tree.filter { $0.item.status == .cancelled }.map(\.item.id) + completed
        } else {
            completed = []
            ids = tree.map(\.item.id)
        }
        if completed.isEmpty || Set(order).isDisjoint(with: ids) { showsCompleted = false }
        let activeIDs = Set(ids)
        for (id, row) in rows where !activeIDs.contains(id) { row.removeFromSuperview(); rows[id] = nil }
        for entry in tree {
            let row = rows[entry.item.id] ?? { let r = TaskRowView(); rows[entry.item.id] = r; return r }()
            row.accessibilityIdentifier = inlineFont != nil ? "chat.plan.item.\(entry.item.id)" : currentPlanItem == entry.item.id ? "steps.plan" : nil
            row.update(entry.item, depth: min(4, entry.depth), historical: historical, inlineFont: inlineFont)
        }
        if ids != order || previous != completed {
            order = ids
            for row in orderedRows { row.isHidden = false }
            arrangeRows()
        }
    }
}

final class TaskRowView: UIView {
    private let glyph = UIImageView()
    private var spinner: WorkProgressOrb?
    private var lastItem: TodoItem?
    private var wasHistorical = false
    private let title = ShelfText.label(ShelfText.footnote)
    private var indent: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        glyph.contentMode = .scaleAspectFit
        for v: UIView in [glyph, title] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        indent = glyph.leadingAnchor.constraint(equalTo: leadingAnchor)
        // [ui-sizing 2026-11-09] A to-do is read, not tapped: 6 pt over and under (as a subagent's steps), no 44 pt
        // minimum. Ten to-dos took about 440 pt. The glyph's box is the spinner's size, so the two don't jump.
        let side = TurnPlan.markWidth
        NSLayoutConstraint.activate([
            indent,
            glyph.widthAnchor.constraint(equalToConstant: side), glyph.heightAnchor.constraint(equalToConstant: side),
            glyph.centerYAnchor.constraint(equalTo: title.firstBaselineAnchor, constant: -dp(4)),
            title.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: dp(10)),
            title.trailingAnchor.constraint(equalTo: trailingAnchor),
            title.topAnchor.constraint(equalTo: topAnchor, constant: dp(6)),
            title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -dp(6)),
        ])
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ item: TodoItem, depth: Int, historical: Bool, inlineFont: UIFont? = nil) {
        indent.constant = CGFloat(depth) * 4
        guard lastItem != item || historical != wasHistorical || (inlineFont != nil && title.font != inlineFont) else { return }
        let justFinished = lastItem?.id == item.id && lastItem?.status != .completed && item.status == .completed
        lastItem = item
        wasHistorical = historical
        if let inlineFont {
            title.font = inlineFont
            title.adjustsFontForContentSizeCategory = false
        }
        title.attributedText = NSAttributedString(string: item.content, attributes:
            inlineFont != nil && item.status == .completed ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue] : [:])
        let done = item.status == .completed || item.status == .cancelled
        title.textColor = done ? ChatPalette.label2 : ChatPalette.label
        let config = UIImage.SymbolConfiguration(pointSize: InkBotFont.symbolSize(15, like: .subheadline, cap: 24), weight: .regular)   // [ui-sizing] grows with the text
        var spinning = false
        switch item.status {
        case .pending:
            glyph.image = UIImage(systemName: "circle.dashed", withConfiguration: config); glyph.tintColor = ChatPalette.label2
        case .inProgress:
            if historical {
                glyph.image = UIImage(systemName: "circle.dashed", withConfiguration: config); glyph.tintColor = ChatPalette.label2
            } else {
                spinning = true
            }
        case .completed:
            glyph.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: config); glyph.tintColor = ChatPalette.green
        case .cancelled:
            glyph.image = UIImage(systemName: "circle.slash", withConfiguration: config); glyph.tintColor = ChatPalette.label3
        }
        glyph.isHidden = spinning
        if spinning, spinner == nil {
            let orb = WorkProgressOrb(frame: .zero)
            orb.translatesAutoresizingMaskIntoConstraints = false
            addSubview(orb)
            NSLayoutConstraint.activate([
                orb.centerXAnchor.constraint(equalTo: glyph.centerXAnchor),
                orb.centerYAnchor.constraint(equalTo: glyph.centerYAnchor),
                orb.widthAnchor.constraint(equalTo: glyph.widthAnchor),
                orb.heightAnchor.constraint(equalTo: glyph.heightAnchor),
            ])
            spinner = orb
        }
        spinner?.isHidden = !spinning
        if justFinished, window != nil, !InkBotMotion.reduced { glyph.inkBotFadeIn(InkBotMotion.fade) }
        let status: String = {
            switch item.status {
            case .pending: return String(localized: "pending")
            case .inProgress: return historical ? String(localized: "pending") : String(localized: "in progress")
            case .completed: return String(localized: "completed")
            case .cancelled: return String(localized: "cancelled")
            }
        }()
        accessibilityLabel = "\(item.content), \(status)"
    }
}

// MARK: - Goal (§6.3)

final class GoalBody: UIView, ShelfMeasuredBody {
    private var revision = ShelfRevision()
    var layoutRevision: Int { revision.value }
    var onDetails: (() -> Void)?
    var onAddCriterion: (() -> Void)?
    var onClearCriteria: (() -> Void)?
    var onRemoveCriterion: ((Int) -> Void)?
    var onDismissError: (() -> Void)?

    private let stack = UIStackView()
    private let errorLabel = ShelfText.label(ShelfText.footnote, color: ChatPalette.red)
    private let errorClose = UIButton(type: .system).inkBotPad()
    private let titleRow = UIStackView()
    private let flag = UIImageView(image: UIImage(systemName: "flag"))
    private let titleLabel = ShelfText.label(ShelfText.subheadline)
    private let reasonLabel = ShelfText.label(ShelfText.footnote, color: ChatPalette.label2)
    private let detailsButton = UIButton(type: .system).inkBotPad()
    private let separator = UIView()
    private let criteriaHeader = ShelfText.label(ShelfText.footnoteBold, color: ChatPalette.label2)
    private let addButton = UIButton(type: .system).inkBotPad()
    private let clearButton = UIButton(type: .system).inkBotPad()
    private let criteria = UIStackView()
    private var busy = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.spacing = dp(6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: dp(14)),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -dp(8)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -dp(8)),
        ])
        // The red failure row with its ✕.
        errorClose.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote)), for: .normal)
        errorClose.tintColor = ChatPalette.red
        errorClose.accessibilityLabel = String(localized: "Close")
        errorClose.addAction(UIAction { [weak self] _ in self?.onDismissError?() }, for: .touchUpInside)
        let errorStack = UIStackView(arrangedSubviews: [errorLabel, errorClose])
        errorStack.alignment = .center
        errorStack.spacing = dp(8)
        errorClose.widthAnchor.constraint(equalToConstant: dp(44)).isActive = true
        errorClose.heightAnchor.constraint(equalToConstant: dp(44)).isActive = true
        errorLabel.accessibilityTraits = .staticText
        stack.addArrangedSubview(errorStack)
        // Title.
        flag.tintColor = ChatPalette.label2
        flag.contentMode = .scaleAspectFit
        flag.setContentHuggingPriority(.required, for: .horizontal)
        titleRow.addArrangedSubview(flag)
        titleRow.addArrangedSubview(titleLabel)
        titleRow.spacing = dp(8)
        titleRow.alignment = .firstBaseline
        stack.addArrangedSubview(titleRow)
        stack.addArrangedSubview(reasonLabel)
        var details = UIButton.Configuration.plain()
        details.title = String(localized: "View Details")
        details.baseForegroundColor = ChatPalette.tintText
        details.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        details.titleLineBreakMode = .byTruncatingTail
        detailsButton.configuration = details
        detailsButton.contentHorizontalAlignment = .leading
        detailsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)).isActive = true
        detailsButton.addAction(UIAction { [weak self] _ in self?.onDetails?() }, for: .touchUpInside)
        stack.addArrangedSubview(detailsButton)
        separator.backgroundColor = ChatPalette.separator
        separator.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        stack.addArrangedSubview(separator)
        for (button, title, color) in [(addButton, String(localized: "Add Criterion"), ChatPalette.tintText), (clearButton, String(localized: "Clear All Criteria"), ChatPalette.red)] {
            var c = UIButton.Configuration.plain()
            c.title = title
            c.baseForegroundColor = color
            c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a; a.font = ShelfText.footnote; return a
            }
            c.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: dp(6), bottom: 0, trailing: dp(6))
            c.titleLineBreakMode = .byTruncatingTail
            button.configuration = c
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)).isActive = true
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        addButton.addAction(UIAction { [weak self] _ in self?.onAddCriterion?() }, for: .touchUpInside)
        clearButton.addAction(UIAction { [weak self] _ in self?.onClearCriteria?() }, for: .touchUpInside)
        let headerRow = UIStackView(arrangedSubviews: [criteriaHeader, addButton, clearButton])
        headerRow.alignment = .center
        headerRow.spacing = dp(4)
        criteriaHeader.numberOfLines = 0
        criteriaHeader.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        criteriaHeader.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if ShelfText.isLarge {
            // At accessibility sizes the actions go under the header (labels never cut).
            headerRow.axis = .vertical
            headerRow.alignment = .leading
        }
        stack.addArrangedSubview(headerRow)
        criteria.axis = .vertical
        stack.addArrangedSubview(criteria)
        accessibilityIdentifier = "chat.goal.card"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ goal: GoalSnapshot, entry: ControlEntry) {
        var h = Hasher()
        h.combine(goal); h.combine(entry)
        revision.note(h.finalize())
        busy = entry.pendingAction != nil
        let error = entry.actionError
        errorLabel.superview?.isHidden = error == nil
        errorLabel.text = error
        if titleLabel.text != goal.title { titleLabel.text = goal.title }
        let reason = ControlRules.reason(goal)
        reasonLabel.text = reason
        reasonLabel.isHidden = reason == nil
        detailsButton.isHidden = !ControlRules.hasDetails(goal)
        criteriaHeader.text = String(localized: "Criteria · \(goal.subgoals.count)")
        addButton.isHidden = goal.status == .done
        clearButton.isHidden = goal.subgoals.isEmpty
        for b in [addButton, clearButton, detailsButton] { b.isEnabled = !busy || b === detailsButton }
        // Criteria rows (rebuilt only when they changed).
        let current = criteria.arrangedSubviews.compactMap { ($0 as? CriterionRow)?.text }
        if current != goal.subgoals {
            for v in criteria.arrangedSubviews { criteria.removeArrangedSubview(v); v.removeFromSuperview() }
            for (i, text) in goal.subgoals.enumerated() {
                let row = CriterionRow(text: text)
                row.onRemove = { [weak self] in self?.onRemoveCriterion?(i + 1) }
                criteria.addArrangedSubview(row)
            }
        }
        criteria.arrangedSubviews.forEach { ($0 as? CriterionRow)?.setBusy(busy) }
    }
}

/// One criterion: a pending ring, the text (wraps), Copy and ✕ 16 pt apart from the text.
final class CriterionRow: UIView {
    let text: String
    var onRemove: (() -> Void)?
    private let copy = UIButton(type: .system).inkBotPad()
    private let remove = UIButton(type: .system).inkBotPad()

    init(text: String) {
        self.text = text
        super.init(frame: .zero)
        let ring = UIImageView(image: UIImage(systemName: "circle.dashed", withConfiguration: UIImage.SymbolConfiguration(pointSize: MacIdiom.half(14))))
        ring.tintColor = ChatPalette.label2
        let label = ShelfText.label(ShelfText.footnote)
        label.text = text
        let small = UIImage.SymbolConfiguration(textStyle: .footnote)
        copy.setImage(UIImage(systemName: "doc.on.doc", withConfiguration: small), for: .normal)
        copy.tintColor = ChatPalette.label2
        copy.accessibilityLabel = String(localized: "Copy criterion")
        copy.addAction(UIAction { _ in
            UIPasteboard.general.string = text
            Haptics.play(.success)
            InkBotAnnounce.say(String(localized: "Criterion copied to clipboard"))
        }, for: .touchUpInside)
        remove.setImage(UIImage(systemName: "xmark", withConfiguration: small), for: .normal)
        remove.tintColor = ChatPalette.label2
        remove.accessibilityLabel = String(localized: "Remove criterion")
        remove.addAction(UIAction { [weak self] _ in self?.onRemove?() }, for: .touchUpInside)
        for v: UIView in [ring, label, copy, remove] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            ring.leadingAnchor.constraint(equalTo: leadingAnchor),
            ring.centerYAnchor.constraint(equalTo: label.firstBaselineAnchor, constant: -dp(4)),
            label.leadingAnchor.constraint(equalTo: ring.trailingAnchor, constant: dp(10)),
            label.topAnchor.constraint(equalTo: topAnchor, constant: dp(14)),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -dp(14)),
            label.trailingAnchor.constraint(equalTo: copy.leadingAnchor, constant: -dp(16)),
            copy.widthAnchor.constraint(equalToConstant: dp(44)), copy.heightAnchor.constraint(equalToConstant: dp(44)),
            copy.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.leadingAnchor.constraint(equalTo: copy.trailingAnchor),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor),
            remove.widthAnchor.constraint(equalToConstant: dp(44)), remove.heightAnchor.constraint(equalToConstant: dp(44)),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        label.isAccessibilityElement = true
        accessibilityElements = [label, copy, remove]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setBusy(_ busy: Bool) { remove.isEnabled = !busy }
}

// MARK: - Inline checklist

extension TurnPlan {
    nonisolated static var markWidth: CGFloat { dp(18) }
    nonisolated static func headerHeight(_ style: ChatStyle) -> CGFloat { max(dp(44), ceil(style.tool.lineHeight) + dp(16)) }

    /// Same font, margins and indentation as TasksBody. The transcript measures on a background queue.
    nonisolated func height(width: CGFloat, style: ChatStyle) -> CGFloat {
        let header = Self.headerHeight(style)
        guard !folded else { return header }
        let column = width - dp(28) - Self.markWidth - dp(10)
        return TodoRules.tree(items).reduce(header + dp(8)) { height, entry in
            let size = CGSize(width: max(1, column - CGFloat(min(4, entry.depth)) * 4), height: .greatestFiniteMagnitude)
            let text = (entry.item.content as NSString).boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                                    attributes: [.font: style.tool], context: nil)
            return height + ceil(max(style.tool.lineHeight, text.height)) + dp(12)
        }
    }
}

/// A disclosure distinct from the work-line button. Reading the checklist never opens or closes the tool sheet.
final class InlinePlanCard: UIView {
    let header = UIControl()
    private let heading = UILabel()
    private let count = UILabel()
    private let arrow = UIImageView()
    private let body = TasksBody()
    private var rendered: TurnPlan?
    private var font: UIFont?
    var elements: [UIView] {
        var result: [UIView] = [header]
        if body.superview != nil { result.append(contentsOf: body.orderedRows) }
        return result
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addSubview(header)
        header.isAccessibilityElement = true
        header.accessibilityIdentifier = "chat.plan"
        header.accessibilityTraits = .button
        heading.textColor = ChatPalette.label
        count.textColor = ChatPalette.label2
        arrow.tintColor = ChatPalette.label2
        arrow.contentMode = .scaleAspectFit
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [heading, count, arrow])
        labels.spacing = dp(8)
        labels.alignment = .center
        labels.isUserInteractionEnabled = false
        labels.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: dp(14)),
            labels.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -dp(14)),
            labels.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            arrow.widthAnchor.constraint(equalToConstant: dp(14)),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ plan: TurnPlan, style: ChatStyle) {
        let top = TurnPlan.headerHeight(style)
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        body.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        guard plan != rendered || font != style.tool else { return }
        let opening = rendered?.key == plan.key && rendered?.folded == true && !plan.folded
        rendered = plan
        font = style.tool
        heading.font = ChatStyle.weighted(style.tool, style.bold ? .bold : .semibold)
        heading.text = plan.heading
        count.font = style.toolMeta
        count.text = TurnPlan.count(plan.items)
        arrow.image = UIImage(systemName: plan.folded ? "chevron.forward" : "chevron.down",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: dp(12), weight: .semibold))
        header.accessibilityLabel = plan.heading + " · " + TurnPlan.count(plan.items)
        header.accessibilityValue = plan.folded ? String(localized: "Collapsed") : String(localized: "Expanded")
        if plan.folded {
            body.removeFromSuperview()
        } else {
            if body.superview == nil { addSubview(body) }
            body.update(plan.items, historical: false, inlineFont: style.tool)
            if opening, !InkBotMotion.reduced { body.inkBotFadeIn(InkBotMotion.fade) }
        }
    }
}
