import UIKit

/// Phone-only presentation. The chat controller owns all state and actions.
final class WorkProgressPage: UIViewController, UISheetPresentationControllerDelegate {
    let body = SubagentsBody()
    var onClose: (() -> Void)?
    var onJobs: (() -> Void)?
    private(set) var seen = Set<String>()
    var selected: String? {
        didSet {
            guard selected != oldValue else { return }
            view.endEditing(true)
            scroll.setContentOffset(.zero, animated: false)
        }
    }
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let plan = UIStackView()
    private let rows = UIStackView()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let taskTitle = ShelfText.label(InkBotFont.preferred(.headline))
    private let count = ShelfText.label(ShelfText.footnote, color: ChatPalette.label2)
    private let helperCount = ShelfText.label(ShelfText.footnote, color: ChatPalette.label2)
    private let helperHeader = UIStackView()
    private let divider = UIView()
    private let jobMeter = JobMeter()
    private let jobRow = UIStackView()
    private let jobsButton = UIButton(type: .system)
    private let resize = UIButton(type: .system)
    private let empty = ShelfText.label(ShelfText.subheadline, color: ChatPalette.label2)
    private var lastItems: [TodoItem] = []
    private var lastState = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        // solid-ok: continuous reading surface for unboxed tasks, controls and helper timelines.
        view.backgroundColor = .systemBackground
        let sheet = sheetPresentationController
        sheet?.detents = [.medium(), .large()]
        sheet?.selectedDetentIdentifier = ShelfText.isLarge ? .large : .medium
        sheet?.inkBotPreferLargeAtAccessibilitySizes()
        sheet?.prefersGrabberVisible = true
        sheet?.preferredCornerRadius = dp(28)
        sheet?.delegate = self
        let titleLabel = ShelfText.label(InkBotFont.preferred(.title3))
        titleLabel.font = InkBotFont.face(ofSize: titleLabel.font.pointSize, weight: .bold)
        titleLabel.text = String(localized: "Work progress")
        titleLabel.accessibilityTraits = .header
        let close = UIButton(type: .close)
        close.accessibilityLabel = String(localized: "Close")
        close.addAction(UIAction { [weak self] _ in
            guard let self, !self.isBeingDismissed else { return }
            Haptics.play(.soft)
            self.dismiss(animated: !InkBotMotion.reduced)
        }, for: .touchUpInside)
        resize.tintColor = ChatPalette.label2
        resize.addAction(UIAction { [weak self] _ in
            guard let self, self.sheetPresentationController?.selectedDetentIdentifier == .large else { return }
            Haptics.play(.selection)
            self.setLarge(false)
        }, for: .touchUpInside)
        updateResize()
        for button in [resize, close] {
            let width = button.widthAnchor.constraint(equalToConstant: dp(44))
            if button === resize { width.priority = .defaultHigh } // Allow the stack to collapse the hidden control.
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: dp(44)).isActive = true
        }
        let bar = UIStackView(arrangedSubviews: [titleLabel, resize, close])
        bar.alignment = .center
        for v in [bar, scroll] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        scroll.keyboardDismissMode = .interactive
        scroll.contentInsetAdjustmentBehavior = .never
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        let guide = scroll.contentLayoutGuide
        let edge = dp(18) // scale-ok: match the approved task and title inset
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: dp(12)),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: edge),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -dp(10)),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: dp(8)),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            content.topAnchor.constraint(equalTo: guide.topAnchor), content.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -dp(12)),
            content.leadingAnchor.constraint(equalTo: guide.leadingAnchor), content.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        for stack in [content, plan, rows] { stack.axis = .vertical }
        plan.spacing = dp(8)
        content.spacing = dp(8)
        for stack in [plan, helperHeader] {
            stack.isLayoutMarginsRelativeArrangement = true
            stack.directionalLayoutMargins = .init(top: 0, leading: edge, bottom: 0, trailing: edge)
        }
        let taskHeader = UIStackView(arrangedSubviews: [taskTitle, count])
        let helpers = ShelfText.label(InkBotFont.preferred(.headline))
        helpers.text = String(localized: "Collaborating helpers")
        for label in [taskTitle, helpers] { label.accessibilityTraits = .header }
        helperHeader.addArrangedSubview(helpers)
        helperHeader.addArrangedSubview(helperCount)
        for header in [taskHeader, helperHeader] {
            header.spacing = dp(8)
            header.alignment = .center
        }
        for label in [count, helperCount] { label.textAlignment = .natural; label.setContentHuggingPriority(.required, for: .horizontal) }
        progress.progressTintColor = WorkCapsule.planColor
        progress.isAccessibilityElement = false
        plan.addArrangedSubview(taskHeader)
        plan.addArrangedSubview(progress)
        plan.addArrangedSubview(rows)
        divider.backgroundColor = ChatPalette.separator
        divider.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)).isActive = true
        body.progressOverview = true
        body.onEditingChange = { [weak self] in
            guard let self, self.body.isEditingSteer else { return }
            self.setLarge(true)
            self.view.setNeedsLayout()
        }
        jobRow.alignment = .center
        jobRow.spacing = dp(8)
        jobRow.isLayoutMarginsRelativeArrangement = true
        jobRow.directionalLayoutMargins = plan.directionalLayoutMargins
        jobRow.addArrangedSubview(jobMeter)
        jobRow.addArrangedSubview(jobsButton)
        jobsButton.contentHorizontalAlignment = .leading
        NSLayoutConstraint.activate([
            jobMeter.widthAnchor.constraint(equalToConstant: dp(JobMeter.width)),
            jobMeter.heightAnchor.constraint(equalToConstant: dp(JobMeter.height)),
        ])
        jobsButton.addAction(UIAction { [weak self] _ in
            guard let self, !self.isBeingDismissed, let open = self.onJobs else { return }
            Haptics.play(.selection)
            open()
        }, for: .touchUpInside)
        jobsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)).isActive = true
        empty.textAlignment = .center
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if body.isEditingSteer, !scroll.isDragging, let frame = body.steerRowFrame(in: scroll) {
            scroll.scrollRectToVisible(frame, animated: false)
        }
    }

    private func setLarge(_ large: Bool) {
        guard let sheet = sheetPresentationController else { return }
        sheet.animateChanges { sheet.selectedDetentIdentifier = large ? .large : .medium }
        updateResize()
    }

    func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ sheetPresentationController: UISheetPresentationController) { updateResize() }

    private func updateResize() {
        let large = sheetPresentationController?.selectedDetentIdentifier == .large
        resize.isHidden = !large
        resize.setImage(UIImage(systemName: "chevron.down.circle.fill",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: dp(28), weight: .regular)), for: .normal)
        resize.accessibilityLabel = String(localized: "Minimize")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        jobMeter.syncMotion()
        ActivityClock.shared.subscribe(self) { [weak self] in self?.body.tick(now: Date().timeIntervalSince1970) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        ActivityClock.shared.unsubscribe(self)
        if isBeingDismissed || presentingViewController == nil { onClose?(); onClose = nil }
    }

    func render(items: [TodoItem], retained: [TodoItem] = [], previous: Bool, paused: Bool, offline: Bool,
                children: [SubagentProgress], colors: [String: String], jobs: Int, jobFraction: Double? = nil) {
        seen.formUnion(children.map(\.id))
        body.workColors.merge(colors) { _, new in new }
        body.reconnecting = offline
        let live = children.filter(\.isLive)
        helperCount.text = offline && !live.isEmpty ? String(localized: "Reconnecting…") : ChatActivityController.helperCounts(
            live: live.map(\.status), done: children.filter { $0.status == .completed }.count)
        jobMeter.configure(jobFraction, running: jobs > 0 && selected == nil && !offline)
        jobsButton.accessibilityValue = offline ? String(localized: "Reconnecting…") : jobMeter.percentage
        jobsButton.setTitle(String(localized: "Background Tasks") + " · \(jobs)", for: .normal)
        var parts: [UIView] = []
        if selected == nil {
            if !items.isEmpty {
                updatePlan(items, previous: previous, paused: paused, offline: offline)
                parts.append(plan)
                if !children.isEmpty { parts.append(divider) }
            }
            if !children.isEmpty { parts.append(helperHeader) }
        }
        if !children.isEmpty { parts.append(body) }
        if jobs > 0 && selected == nil { parts.append(jobRow) }
        if parts.isEmpty {
            // Only confirm the plan this sheet actually showed, never an unrelated retained list.
            if TodoRules.completes(lastItems, with: retained) {
                empty.text = String(localized: "Completed") + " \(retained.count)/\(retained.count)"
            } else {
                empty.text = String(localized: "Result unconfirmed")
            }
            parts.append(empty)
        } else if items.isEmpty {
            // A later disappearance of helpers or jobs says nothing about their outcome.
            lastItems = []
        }
        guard parts != content.arrangedSubviews else { return }
        for part in content.arrangedSubviews where !parts.contains(part) { part.removeFromSuperview() }
        for (index, part) in parts.enumerated() where part.superview == nil { content.insertArrangedSubview(part, at: index) }
        if helperHeader.superview != nil { content.setCustomSpacing(0, after: helperHeader) }
    }

    private func updatePlan(_ items: [TodoItem], previous: Bool, paused: Bool, offline: Bool) {
        let state = "\(previous)-\(paused)-\(offline)-\(traitCollection.preferredContentSizeCategory.rawValue)"
        guard lastItems != items || lastState != state else { return }
        lastItems = items
        lastState = state
        taskTitle.text = previous ? String(localized: "Previous tasks") : String(localized: "Tasks")
        let done = items.filter { $0.status == .completed }.count
        count.text = String(localized: "Completed") + " \(done)/\(items.count)"
        progress.setProgress(Float(done) / Float(items.count), animated: view.window != nil && !InkBotMotion.reduced)
        let inactive = previous || paused || offline
        for v in rows.arrangedSubviews { v.removeFromSuperview() }
        for entry in TodoRules.tree(items) {
            let row = TaskRowView()
            row.update(entry.item, depth: min(4, entry.depth), historical: inactive, inlineFont: ShelfText.subheadline)
            let note = ShelfText.label(ShelfText.caption, color: ChatPalette.label2)
            switch entry.item.status {
            case .completed: note.text = String(localized: "Completed")
            case .cancelled: note.text = String(localized: "Cancelled")
            case .pending: note.text = String(localized: "Not started")
            case .inProgress:
                if previous { note.text = String(localized: "Result unconfirmed") }
                else if offline { note.text = String(localized: "Reconnecting…") }
                else if paused { note.text = String(localized: "Paused") }
                else { note.text = String(localized: "In progress"); note.textColor = .systemBlue }
            }
            note.setContentHuggingPriority(.required, for: .horizontal)
            note.setContentCompressionResistancePriority(.required, for: .horizontal)
            let line = UIStackView(arrangedSubviews: [row, note])
            line.spacing = dp(8)
            line.axis = ShelfText.isLarge ? .vertical : .horizontal
            line.alignment = ShelfText.isLarge ? .fill : .center
            line.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(40)).isActive = true
            rows.addArrangedSubview(line)
        }
    }
}
