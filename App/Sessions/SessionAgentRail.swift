import UIKit

/// The split Sessions list's profile filter. The controller owns the selection, not the rail.
final class SessionAgentRail: UIScrollView {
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
    func configure(bots: [Bot], picked: String?, accountId: String?, focus: [String: ListWork.Focus] = [:]) {
        let visible = bots.filter { !$0.hidden }
        let selection = picked.flatMap { id in visible.contains { $0.id == id } ? id : nil }
        let profiles: [String?] = [nil] + visible.map { $0.id }
        if rows.map(\.profile) != profiles {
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
            invalidateRows()
        }
        for (row, bot) in zip(rows.dropFirst(), visible) {
            row.update(bot, accountId: accountId, work: ListWork.agent(bot, focus: focus[bot.id]))
        }
        for row in rows where row.isSelected != (row.profile == selection) {
            row.isSelected = row.profile == selection
            revealSelection = true
            setNeedsLayout()
        }
    }

    override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            for row in rows { row.orb?.setActive(!isHidden) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Scrolling changes the bounds origin every frame, not the caption measurements.
        if measuredWidth != bounds.width {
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
        private(set) var orb: WorkProgressOrb?
        private var stamp: FaceStamp?

        private struct FaceStamp: Equatable {
            let account: String?
            let head: JSONValue?
            let work: ListWork?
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
            for view in [icon, caption, marker, activity] {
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

        func update(_ bot: Bot, accountId: String?, work: ListWork?) {
            let name = bot.name.isEmpty ? bot.id : bot.name
            if caption.text != name {
                caption.text = name
                accessibilityLabel = name
                largeContentTitle = name
                (superview as? SessionAgentRail)?.invalidateRows()
            }
            let next = FaceStamp(account: accountId, head: bot.head, work: work)
            guard next != stamp else { return }
            if stamp == nil || stamp?.head != bot.head || stamp?.account != accountId {
                face?.configure(raw: bot.head, profile: bot.id, accountId: accountId)
            }
            stamp = next
            activity.isHidden = work == nil
            accessibilityValue = work?.label
            if work?.moving == true {
                activity.image = nil
                if orb == nil {
                    let indicator = WorkProgressOrb(frame: CGRect(x: 2, y: 2, width: 14, height: 14))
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

        func measure(width: CGFloat, font: UIFont) -> CGFloat {
            caption.font = font
            let room = max(0, width - 8)
            let height = ceil(caption.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude)).height)
            let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
            icon.frame = CGRect(x: (width - 44) / 2, y: 8, width: 44, height: 44)
            marker.frame = CGRect(x: rtl ? width - 4 : 0, y: 16, width: 4, height: 28)
            activity.frame = CGRect(x: rtl ? icon.frame.minX - 2 : icon.frame.maxX - 16, y: 36, width: 18, height: 18)
            activity.layer.cornerRadius = activity.bounds.height / 2
            caption.frame = CGRect(x: 4, y: 56, width: room, height: height)
            return caption.frame.maxY + 8
        }
    }
}
