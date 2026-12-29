import UIKit

/// The split Sessions list's profile filter. The controller owns the selection, not the rail.
final class SessionAgentRail: UIScrollView, UIEditMenuInteractionDelegate {
    var orderDefaults: UserDefaults = .standard
    private var orderKey: String?
    private var order: [String] = []
    private lazy var moveMenu = UIEditMenuInteraction(delegate: self)
    private var lifted: Row?
    private var grabOffset: CGFloat = 0
    private var targetIndex = 0
    private var scrollTimer: Timer?
    private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(reorder(_:)))
    static let width: CGFloat = 72
    var onPick: ((String?) -> Void)?
    private var rows: [Row] = []
    private var revealSelection = false
    var buttons: [UIButton] { rows }

    override var intrinsicContentSize: CGSize {
        CGSize(width: Self.width, height: UIView.noIntrinsicMetric)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "sessions.agentRail"
        scrollsToTop = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        addInteraction(UILargeContentViewerInteraction())
        addInteraction(moveMenu)
        hold.minimumPressDuration = 0.4
        addGestureRecognizer(hold)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) {
            (rail: SessionAgentRail, _: UITraitCollection) in
            rail.invalidateRows()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var measuredWidth: CGFloat?

    private func invalidateRows() {
        measuredWidth = nil
        setNeedsLayout()
    }

    /// Pass `chipBots` in display order. A tap on the selected profile clears the filter, like the header chips.
    func configure(bots: [Bot], picked: String?, accountId: String?, focus: [String: ListWork.Focus] = [:],
                   unreadByProfile: [String: Int] = [:]) {
        let key = accountId.map { "sessions.agentRail.order." + $0 }
        let switched = key != orderKey
        if switched {
            orderKey = key
            order = key.flatMap { orderDefaults.stringArray(forKey: $0) } ?? []
        }
        var remaining = Dictionary(bots.filter { !$0.hidden }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = order.compactMap { remaining.removeValue(forKey: $0) }
            + bots.compactMap { remaining.removeValue(forKey: $0.id) }
        let selection = picked.flatMap { id in visible.contains { $0.id == id } ? id : nil }
        let profiles: [String?] = [nil] + visible.map { $0.id }
        if switched || rows.map(\.profile) != profiles {
            finishDrag(commit: false)
            moveMenu.dismissMenu()
            rows.forEach { $0.removeFromSuperview() }
            rows = profiles.map { profile in
                let row = Row(profile: profile)
                row.addAction(UIAction { [weak self, weak row] _ in
                    guard let row else { return }
                    self?.onPick?(row.isSelected ? nil : row.profile)
                }, for: .primaryActionTriggered)
                addSubview(row)
                return row
            }
            updateMoveActions()
            invalidateRows()
        }
        for (row, bot) in zip(rows.dropFirst(), visible) {
            row.update(bot, accountId: accountId, work: ListWork.agent(bot, focus: focus[bot.id]),
                       unread: unreadByProfile[bot.id] ?? 0)
        }
        for row in rows where row.isSelected != (row.profile == selection) {
            row.isSelected = row.profile == selection
            revealSelection = true
            setNeedsLayout()
        }
    }

    private func moves(for row: Row) -> [(String, Int)] {
        guard let index = rows.firstIndex(of: row), index > 0 else { return [] }
        var result: [(String, Int)] = []
        if index > 1 { result.append((String(localized: "Move Up"), -1)) }
        if index + 1 < rows.count { result.append((String(localized: "Move Down"), 1)) }
        return result
    }

    private func updateMoveActions() {
        accessibilityElements = rows
        for row in rows {
            row.accessibilityCustomActions = moves(for: row).map { title, step in
                UIAccessibilityCustomAction(name: title) { [weak self, weak row] _ in
                    guard let self, let row, let index = self.rows.firstIndex(of: row) else { return false }
                    return self.move(row, to: index + step)
                }
            }
        }
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let profile = configuration.identifier as? String,
              let row = rows.first(where: { $0.profile == profile }) else { return nil }
        return UIMenu(children: moves(for: row).map { title, step in
            UIAction(title: title, image: UIImage(systemName: step < 0 ? "arrow.up" : "arrow.down")) { [weak self, weak row] _ in
                guard let self, let row, let index = self.rows.firstIndex(of: row) else { return }
                self.move(row, to: index + step)
            }
        })
    }

    @discardableResult private func move(_ row: Row, to destination: Int) -> Bool {
        guard let source = rows.firstIndex(of: row), source > 0, destination > 0,
              destination < rows.count, source != destination else { return false }
        rows.remove(at: source)
        rows.insert(row, at: destination)
        let visible = rows.compactMap(\.profile)
        // Preserve the slots of temporarily hidden profiles across roster refreshes.
        let ids = Set(visible)
        var next = visible.makeIterator()
        let retained = order.compactMap { ids.contains($0) ? next.next() : $0 }
        order = retained + Array(next)
        if let orderKey { orderDefaults.set(order, forKey: orderKey) }
        updateMoveActions()
        invalidateRows()
        layoutIfNeeded()
        scrollRectToVisible(row.frame, animated: false)
        return true
    }

    @objc private func reorder(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard rows.count > 2, let index = rows.indices.first(where: { rows[$0].frame.contains(point) }), index > 0 else { return }
            let row = rows[index]
            moveMenu.dismissMenu()
            lifted = row
            targetIndex = index
            grabOffset = point.y - row.center.y
            bringSubviewToFront(row)
            row.backgroundColor = InkBotPalette.page
            row.layer.shadowOpacity = 0.18
            row.layer.shadowRadius = 6
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            guard lifted != nil else { return }
            updateDrag()
            if scrollTimer == nil {
                let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
                    guard let self else { timer.invalidate(); return }
                    MainActor.assumeIsolated { self.scrollDuringDrag() }
                }
                scrollTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        case .ended:
            finishDrag(commit: bounds.insetBy(dx: -32, dy: -24).contains(point))
        case .cancelled, .failed: finishDrag(commit: false)
        default: break
        }
    }

    private func scrollDuringDrag() {
        let y = hold.location(in: self).y - bounds.minY
        let delta: CGFloat = y < 32 ? -6 : y > bounds.height - 32 ? 6 : 0
        guard delta != 0 else { return }
        contentOffset.y = max(0, min(contentSize.height - bounds.height, contentOffset.y + delta))
        updateDrag()
    }

    private func updateDrag() {
        guard let row = lifted, let source = rows.firstIndex(of: row) else { return }
        let y = hold.location(in: self).y - grabOffset
        targetIndex = 1 + rows.dropFirst().filter { $0 !== row && $0.center.y < y }.count
        for (index, other) in rows.enumerated() {
            let shift: CGFloat
            if index == source { shift = y - row.center.y }
            else if index > source && index <= targetIndex { shift = -row.bounds.height }
            else if index < source && index >= targetIndex { shift = row.bounds.height }
            else { shift = 0 }
            other.transform = CGAffineTransform(translationX: 0, y: shift)
        }
    }

    private func finishDrag(commit: Bool) {
        guard let row = lifted, let profile = row.profile else { return }
        scrollTimer?.invalidate()
        scrollTimer = nil
        lifted = nil
        row.backgroundColor = .clear
        row.layer.shadowOpacity = 0
        rows.forEach { $0.transform = .identity }
        guard commit else { return }
        if !move(row, to: targetIndex) {
            // Holding and releasing without dragging offers the same actions as VoiceOver.
            moveMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: profile as NSString, sourcePoint: row.center))
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { finishDrag(commit: false) }
    }

    override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            if isHidden { finishDrag(commit: false); moveMenu.dismissMenu() }
            for row in rows { row.orb?.setActive(!isHidden) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Scrolling changes the bounds origin every frame, not the caption measurements.
        if measuredWidth != bounds.width {
            finishDrag(commit: false)
            measuredWidth = bounds.width
            let font = InkBotFont.preferred(.caption1, compatibleWith: traitCollection)
            var y: CGFloat = 8
            for row in rows {
                let height = row.measure(width: bounds.width, font: font)
                row.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
                y += height
            }
            contentSize = CGSize(width: bounds.width, height: y + 8)
        }
        if revealSelection, let selected = rows.first(where: { $0.isSelected }) {
            revealSelection = false
            scrollRectToVisible(selected.frame, animated: false)
        }
    }

    private final class Row: UIButton {
        let profile: String?
        private let face: HeadView?
        private let icon: UIView
        private let caption = UILabel()
        private let marker = UIView()
        private let activity = UIImageView()
        private let badge = UILabel()
        private(set) var orb: WorkProgressOrb?
        private var stamp: FaceStamp?

        private struct FaceStamp: Equatable {
            let account: String?
            let head: JSONValue?
            let work: ListWork?
            let unread: Int
        }

        init(profile: String?) {
            self.profile = profile
            if profile == nil {
                face = nil
                let symbol = UIImageView(image: UIImage(systemName: "square.stack.3d.up"))
                symbol.contentMode = .center
                symbol.backgroundColor = InkBotPalette.fill3
                symbol.layer.cornerRadius = 22
                symbol.tintColor = InkBotPalette.label2
                icon = symbol
            } else {
                let head = HeadView(frame: .zero)
                face = head
                icon = head
            }
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityIdentifier = profile.map { "sessions.agentRail.bot.\($0)" } ?? "sessions.agentRail.all"
            showsLargeContentViewer = true
            isPointerInteractionEnabled = true
            caption.textAlignment = .center
            caption.numberOfLines = 2
            caption.lineBreakMode = .byTruncatingTail
            caption.adjustsFontForContentSizeCategory = true
            caption.textColor = InkBotPalette.label
            marker.backgroundColor = InkBotPalette.selectionRing
            marker.layer.cornerRadius = 2
            marker.isHidden = true
            activity.contentMode = .center
            activity.backgroundColor = InkBotPalette.page
            activity.isHidden = true
            badge.font = InkBotFont.system(ofSize: 11, weight: .semibold)
            badge.backgroundColor = InkBotPalette.red
            badge.textColor = .white
            badge.textAlignment = .center
            badge.clipsToBounds = true
            badge.isAccessibilityElement = false
            badge.isHidden = true
            for view in [icon, caption, marker, activity, badge] {
                view.isUserInteractionEnabled = false
                addSubview(view)
            }
            if profile == nil {
                caption.text = String(localized: "All")
                accessibilityLabel = String(localized: "All Bots")
                largeContentTitle = accessibilityLabel
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func update(_ bot: Bot, accountId: String?, work: ListWork?, unread: Int) {
            let name = bot.name.isEmpty ? bot.id : bot.name
            if caption.text != name {
                caption.text = name
                accessibilityLabel = name
                largeContentTitle = name
                (superview as? SessionAgentRail)?.invalidateRows()
            }
            let next = FaceStamp(account: accountId, head: bot.head, work: work, unread: unread)
            guard next != stamp else { return }
            if stamp == nil || stamp?.head != bot.head || stamp?.account != accountId {
                face?.configure(raw: bot.head, profile: bot.id, accountId: accountId)
            }
            stamp = next
            activity.isHidden = work == nil
            badge.text = ConversationUnreadBadge.label(unread: unread > 0, count: unread)
            badge.isHidden = unread <= 0
            layoutBadge()
            if unread > 0 {
                let exact = String(unread)
                let label = String(localized: "Unread messages: \(exact)")
                accessibilityValue = [work?.label, label].compactMap { $0 }.joined(separator: ". ")
            } else {
                accessibilityValue = work?.label
            }
            if work == .running {
                activity.image = nil
                if orb == nil {
                    let indicator = WorkProgressOrb(frame: CGRect(x: 2, y: 2, width: 14, height: 14))
                    indicator.useBreathingMark()
                    indicator.setActive(superview?.isHidden != true)
                    activity.addSubview(indicator)
                    orb = indicator
                }
            } else {
                orb?.removeFromSuperview()
                orb = nil
                activity.tintColor = work == .failure ? InkBotPalette.red : InkBotPalette.orange
                activity.image = work.flatMap {
                    UIImage(systemName: $0.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
                }
            }
        }

        override var isSelected: Bool {
            didSet {
                marker.isHidden = !isSelected
                caption.textColor = isSelected ? InkBotPalette.tintText : InkBotPalette.label
                accessibilityTraits = isSelected ? [.button, .selected] : .button
            }
        }

        override var isHighlighted: Bool {
            didSet { backgroundColor = isHighlighted ? InkBotPalette.fill3 : .clear }
        }

        private func layoutBadge() {
            let width = max(18, ceil(badge.intrinsicContentSize.width) + 8)
            let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
            let x = rtl ? icon.frame.minX - 10 : icon.frame.maxX + 10 - width
            badge.frame = CGRect(x: x, y: 2, width: width, height: 18)
            badge.layer.cornerRadius = badge.bounds.height / 2
        }

        func measure(width: CGFloat, font: UIFont) -> CGFloat {
            caption.font = font
            let room = max(0, width - 8)
            let height = ceil(caption.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude)).height)
            let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
            icon.frame = CGRect(x: (width - 44) / 2, y: 8, width: 44, height: 44)
            layoutBadge()
            marker.frame = CGRect(x: rtl ? width - 4 : 0, y: 16, width: 4, height: 28)
            activity.frame = CGRect(x: rtl ? icon.frame.minX - 2 : icon.frame.maxX - 16, y: 36, width: 18, height: 18)
            activity.layer.cornerRadius = activity.bounds.height / 2
            caption.frame = CGRect(x: 4, y: 56, width: room, height: height)
            return caption.frame.maxY + 8
        }
    }
}
