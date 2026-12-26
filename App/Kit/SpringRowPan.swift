// UIKit adapter for the interactive row in
// https://stringers.io/motion/code/swiftui/swipe-to-action-spring-row.swift
import UIKit

extension UISwipeActionsConfiguration {
    @MainActor func shortTitles() -> Self {
        performsFirstActionWithFullSwipe = false
        if !InkBotAccessibility.assistiveTouching {
            for action in actions { action.title = action.title.map(SwipeTitle.short) }
        }
        return self
    }
}

extension UICollectionLayoutListConfiguration {
    @MainActor mutating func springRows(in list: UICollectionView?) {
        let leading = leadingSwipeActionsConfigurationProvider
        let trailing = trailingSwipeActionsConfigurationProvider
        leadingSwipeActionsConfigurationProvider = nil
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            if let leading { leadingSwipeActionsConfigurationProvider = { leading($0)?.shortTitles() } }
            if let trailing { trailingSwipeActionsConfigurationProvider = { trailing($0)?.shortTitles() } }
            return
        }
        guard let trailing else { return }
        guard let list, SwipeMotion.enabled, !list.traitCollection.preferredContentSizeCategory.isAccessibilityCategory else {
            trailingSwipeActionsConfigurationProvider = { trailing($0)?.shortTitles() }
            return
        }
        SpringRowPan.install(on: list) { path, _ in trailing(path) }
        trailingSwipeActionsConfigurationProvider = nil
    }
}

@MainActor final class SpringRowPan: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    typealias Provider = (IndexPath, Bool) -> UISwipeActionsConfiguration?

    /// A cell may be SwiftUI-backed, UIKit-backed, or a mixture. The renderer
    /// needs only the column position and the same words shown on that row.
    fileprivate final class Identity {
        let leadingWidth: CGFloat?
        let time: String?
        let unread: Bool
        let title: String?
        init(leadingWidth: CGFloat?, time: String?, unread: Bool, title: String?) {
            self.leadingWidth = leadingWidth
            self.time = time
            self.unread = unread
            self.title = title
        }
    }

    private static let identities = NSMapTable<UIView, Identity>.weakToStrongObjects()
    static func identity(on cell: UIView, leadingWidth: CGFloat?, time: String?, unread: Bool = false, title: String? = nil) {
        identities.setObject(Identity(leadingWidth: leadingWidth, time: time, unread: unread, title: title), forKey: cell)
    }

    static func dismissAll(animated: Bool = true) {
        SwipeOwner.current?.close?(animated)
    }

    private var provider: Provider?
    private let owner = SwipeOwner()
    private let player = SwipePlayer()
    private var row: SwipeRail?
    private weak var peekRail: SwipeRail?
    private weak var pendingCell: UIView?
    private var pendingPath: IndexPath?
    private var pendingConfig: UISwipeActionsConfiguration?

    private static func installed(on list: UIScrollView) -> SpringRowPan? {
        list.gestureRecognizers?.first(where: { $0 is SpringRowPan }) as? SpringRowPan
    }

    static func install(on list: UIScrollView, provider: @escaping Provider) {
        guard SwipeMotion.enabled, !list.traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return }
        if let existing = installed(on: list) {
            existing.provider = provider
            return
        }
        let pan = SpringRowPan(target: nil, action: nil)
        pan.provider = provider
        pan.delegate = pan
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.addTarget(pan, action: #selector(handle))
        list.addGestureRecognizer(pan)
        list.panGestureRecognizer.require(toFail: pan)
        let tap = UITapGestureRecognizer(target: pan, action: #selector(dismissRow))
        tap.delegate = pan
        list.addGestureRecognizer(tap)
    }

    /// The hint uses the same rail, first disk and face as a drag, without
    /// installing any actions or acquiring the user's open-row token.
    static func makePeek(on cell: UICollectionViewListCell) -> ((SwipeMotion.Frame?) -> Void)? {
        var ancestor = cell.superview
        while let parent = ancestor, !(parent is UICollectionView) { ancestor = parent.superview }
        guard SwipeMotion.enabled, let list = ancestor as? UICollectionView,
              let pan = installed(on: list), pan.row == nil, let path = list.indexPath(for: cell),
              pan.peekRail?.superview == nil, let config = pan.provider?(path, false), !config.actions.isEmpty,
              let peek = SwipeRail(cell: cell, path: path, config: config, identity: identities.object(forKey: cell)) else { return nil }
        pan.peekRail = peek
        peek.isUserInteractionEnabled = false
        peek.accessibilityElementsHidden = true
        return { [weak pan] frame in
            guard let frame, let pan, pan.row == nil, pan.isCurrent(peek) else { peek.restore(); return }
            peek.render(frame)
        }
    }

    private func target(at point: CGPoint) -> (UIView, IndexPath)? {
        if let list = view as? UITableView, !list.isEditing, let path = list.indexPathForRow(at: point),
           let cell = list.cellForRow(at: path) { return (cell, path) }
        if let list = view as? UICollectionView, !list.isEditing, let path = list.indexPathForItem(at: point),
           let cell = list.cellForItem(at: path), cell.bounds.width > list.bounds.width * 0.65 {
            return (cell, path)
        }
        return nil
    }

    private func isCurrent(_ rail: SwipeRail) -> Bool {
        guard let cell = rail.superview, cell.window != nil, cell.bounds.size == rail.bounds.size,
              cell.accessibilityIdentifier == rail.identifier, rail.hasOriginalContent(in: cell) else { return false }
        if let list = view as? UITableView, let cell = cell as? UITableViewCell {
            return !list.isEditing && list.indexPath(for: cell) == rail.path
        }
        if let list = view as? UICollectionView, let cell = cell as? UICollectionViewCell {
            return !list.isEditing && list.indexPath(for: cell) == rail.path
        }
        return false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self else {
            guard let row else { return false }
            let point = gestureRecognizer.location(in: row)
            return row.bounds.contains(point) && !row.containsButton(at: point)
        }
        pendingCell = nil
        pendingConfig = nil
        pendingPath = nil
        guard let view, SwipeMotion.enabled else { return false }
        let v = velocity(in: view)
        let point = location(in: view)
        let delta = translation(in: view)
        let start = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
        guard abs(v.x) > 1.3 * abs(v.y), start.x > view.bounds.minX + 20, start.x < view.bounds.maxX - 20,
              let (cell, path) = target(at: start) else { return false }
        if let row, row.superview === cell, isCurrent(row), row.isUserInteractionEnabled { return true }
        guard let config = provider?(path, false), !config.actions.isEmpty else { return false }
        // A wide sideways drag can still end inside the cell. UIKit would otherwise
        // turn a rejected rightward drag into a selection on touch-up.
        guard v.x < 0 else { return true }
        pendingCell = cell
        pendingConfig = config
        pendingPath = path
        return true
    }

    @objc private func dismissRow() { close(animated: true) }

    private func close(animated: Bool = false) {
        guard let row else { return }
        if animated && SwipeMotion.enabled && isCurrent(row) {
            player.settle(false)
            return
        }
        self.row = nil
        owner.release()
        player.didClose = nil
        player.draw = nil
        player.reset()
        row.restore()
    }

    private func reveal(cell: UIView, path: IndexPath, config: UISwipeActionsConfiguration) {
        peekRail?.restore()
        close()
        guard let rail = SwipeRail(cell: cell, path: path, config: config, identity: Self.identities.object(forKey: cell)) else { return }
        row = rail
        owner.claim(cell) { [weak self] animated in self?.close(animated: animated) }
        player.draw = { [weak self] frame in
            guard let self, let row = self.row else { return }
            guard self.isCurrent(row) else { self.close(); return }
            row.render(frame)
        }
        player.didClose = { [weak self] in self?.close() }
        rail.detached = { [weak self] in self?.close() }
        rail.activated = { [weak self] index in self?.activate(index) }
        rail.touchChanged = { [weak self] down in
            guard let self, let row = self.row, self.state != .changed, self.state != .began else { return }
            if down { self.player.begin(stop: row.stop) } else { self.player.settle(true) }
        }
    }

    @objc private func handle() {
        if state == .began {
            if let cell = pendingCell, let path = pendingPath, let config = pendingConfig {
                reveal(cell: cell, path: path, config: config)
            } else if let row, !row.bounds.contains(location(in: row)) {
                close()
            }
            pendingCell = nil
            pendingPath = nil
            pendingConfig = nil
            guard let row else { return }
            player.begin(stop: row.stop)
        }
        guard let row, isCurrent(row) else { close(); return }
        switch state {
        case .began, .changed, .ended:
            player.drag(-translation(in: view).x, velocity: -velocity(in: view).x, ended: state == .ended)
        default:
            player.settle(player.frame.travel > SwipeMotion.open / 2)
        }
    }

    private func activate(_ index: Int) {
        guard let row, isCurrent(row), let cell = row.superview,
              row.config.actions.indices.contains(index) else { close(); return }
        let action = row.config.actions[index]
        let rect = row.buttonFrame(index, in: cell)
        row.isUserInteractionEnabled = false
        SwipeReceipt.perform(from: cell, action: action, buttonFrame: rect, index: index, count: row.config.actions.count) {
            self.close(animated: action.swipeReceiptTitle == nil)
            action.handler(action, cell) { _ in }
        }
    }
}

@MainActor private final class SwipeRail: UIView {
    let config: UISwipeActionsConfiguration
    let path: IndexPath
    let identifier: String?
    let stop: CGFloat
    var detached: (() -> Void)?
    var activated: ((Int) -> Void)?
    var touchChanged: ((Bool) -> Void)?
    private weak var content: UIView?
    private let opacity: CGFloat
    private let accessible: Bool
    private let face: SwipeRowFace
    private var buttons: [SwipePillButton] = []
    private var restored = false

    init?(cell: UIView, path: IndexPath, config: UISwipeActionsConfiguration, identity: SpringRowPan.Identity?) {
        guard let content = (cell as? UITableViewCell)?.contentView ?? (cell as? UICollectionViewCell)?.contentView,
              !cell.bounds.isEmpty, let copy = content.snapshotView(afterScreenUpdates: false) else { return nil }
        self.config = config
        self.path = path
        self.content = content
        identifier = cell.accessibilityIdentifier
        opacity = content.alpha
        accessible = cell.isAccessibilityElement
        stop = SwipeMotion.width(config.actions.count, in: cell.bounds.width)
        face = SwipeRowFace(content: content, copy: copy, identity: identity, bounds: cell.bounds)
        super.init(frame: cell.bounds)
        clipsToBounds = true
        addSubview(face)
        for (index, action) in config.actions.enumerated() {
            let button = SwipePillButton(action: action, traits: cell.traitCollection)
            button.addAction(UIAction { [weak self] _ in self?.activated?(index) }, for: .touchUpInside)
            button.addAction(UIAction { [weak self] _ in self?.touchChanged?(true) }, for: .touchDown)
            button.addAction(UIAction { [weak self] _ in self?.touchChanged?(false) }, for: [.touchUpOutside, .touchCancel])
            buttons.append(button)
            addSubview(button)
        }
        cell.addSubview(self)
        content.alpha = 0
        cell.isAccessibilityElement = false
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self, UITraitUserInterfaceStyle.self]) {
            (rail: SwipeRail, _: UITraitCollection) in rail.restore()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { restore() }
    }

    func hasOriginalContent(in cell: UIView) -> Bool {
        guard let content else { return false }
        return (cell as? UITableViewCell)?.contentView === content || (cell as? UICollectionViewCell)?.contentView === content
    }

    func restore() {
        guard !restored, let cell = superview else { return }
        restored = true
        let cleanup = detached
        detached = nil
        content?.alpha = opacity
        cell.isAccessibilityElement = accessible
        removeFromSuperview()
        cleanup?()
    }

    func containsButton(at point: CGPoint) -> Bool {
        buttons.contains { $0.isUserInteractionEnabled && $0.frame.contains(point) }
    }

    func buttonFrame(_ index: Int, in cell: UIView) -> CGRect {
        let button = buttons[index]
        return button.convert(button.bounds, to: cell)
    }

    func render(_ frame: SwipeMotion.Frame) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.render(frame, stop: stop)
        let pills = frame.pills(count: buttons.count, stop: stop)
        for (button, pill) in zip(buttons, pills) {
            button.render(pill, in: bounds)
        }
        CATransaction.commit()
    }
}

/// Never offset a cell's live contentView. A diffable relayout can put that
/// view back under the buttons at any frame. One snapshot covers the resting
/// row; its avatar column and the title can then move independently.
@MainActor private final class SwipeRowFace: UIView {
    private let surface = UIView()
    private let resting = UIView()
    private let compact = UIView()
    private let name = UILabel()
    private let clock = UILabel()
    private let dot = UIView()
    private let avatar = UIView()
    private let column: CGFloat
    private let hasTitle: Bool
    private let fade = CAGradientLayer()

    init(content: UIView, copy: UIView, identity: SpringRowPan.Identity?, bounds: CGRect) {
        let inset = InkBotSpacing.inset(bounds.width)
        column = identity?.leadingWidth ?? inset
        hasTitle = identity?.title?.isEmpty == false
        super.init(frame: bounds)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        surface.backgroundColor = InkBotPalette.card
        surface.layer.cornerCurve = .continuous
        surface.layer.borderColor = InkBotPalette.label.resolvedColor(with: content.traitCollection).withAlphaComponent(0.06).cgColor
        surface.layer.borderWidth = 0.6
        surface.layer.shadowColor = UIColor.black.cgColor
        surface.layer.shadowRadius = 7
        addSubview(surface)
        resting.clipsToBounds = true
        copy.frame = content.frame
        resting.addSubview(copy)
        addSubview(resting)
        if !hasTitle {
            // Preserve the leading portion of an arbitrary custom cell without
            // guessing which of its labels is a title.
            fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            fade.locations = [0, 0.91, 1]
            fade.startPoint = CGPoint(x: 0, y: 0.5)
            fade.endPoint = CGPoint(x: 1, y: 0.5)
            resting.layer.mask = fade
            return
        }

        compact.frame = self.bounds
        addSubview(compact)
        if identity?.leadingWidth != nil, let portrait = content.snapshotView(afterScreenUpdates: false) {
            // Larger bot portraits use a wider slot than a session avatar.
            let available = column - inset - InkBotListStyle.gap
            let side = min(bounds.height, max(InkBotListStyle.slot, min(44, available)))
            let origin = max(0, column - InkBotListStyle.gap - side)
            avatar.frame = CGRect(x: origin, y: bounds.midY - side / 2, width: side, height: side)
            avatar.clipsToBounds = true
            portrait.frame = content.frame.offsetBy(dx: -avatar.frame.minX, dy: -avatar.frame.minY)
            avatar.addSubview(portrait)
            compact.addSubview(avatar)
        }
        let category = content.traitCollection.preferredContentSizeCategory
        name.font = InkBotFont.scaled(InkBotListStyle.compact ? 15 : 17, weight: .semibold, like: .body, cap: 21, category: category)
        name.textColor = InkBotPalette.label
        name.text = identity?.title
        name.lineBreakMode = .byTruncatingTail
        compact.addSubview(name)
        clock.font = InkBotFont.digits(13, weight: .medium, like: .footnote, cap: 16, category: category)
        clock.textColor = InkBotPalette.label2
        clock.text = identity?.time
        clock.lineBreakMode = .byTruncatingTail
        compact.addSubview(clock)
        dot.backgroundColor = InkBotPalette.tint
        dot.layer.cornerRadius = 4
        dot.bounds.size = CGSize(width: 7, height: 7)
        dot.isHidden = identity?.unread != true
        compact.addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ state: SwipeMotion.Frame, stop: CGFloat) {
        let distance = state.distance(stop: stop)
        let pull = max(0, distance)
        let progress = SwipeMotion.unit(state.travel / SwipeMotion.open)
        let k = CGFloat(SwipeMotion.gate(progress, 0, 1))
        let strain = CGFloat(SwipeMotion.unit((state.travel - SwipeMotion.open) / SwipeMotion.limit))
        let lift = CGFloat(state.lift)
        let height = min(bounds.height - 2, 54 - 2 * CGFloat(state.touch))
        surface.alpha = lift
        surface.layer.shadowOpacity = Float(0.105 * lift)
        surface.layer.shadowOffset = CGSize(width: 0, height: 3 * lift)
        surface.layer.cornerRadius = min(height / 2, 25)
        surface.frame = CGRect(x: 10, y: bounds.midY - height / 2, width: max(0, bounds.width - 20 - pull), height: height)
        let crop = max(0, bounds.width - pull - 10 * k)
        resting.bounds.size = CGSize(width: crop, height: bounds.height)
        resting.center = CGPoint(x: crop / 2 - min(0, distance), y: bounds.midY)
        let touchScale = 1 - 0.017 * state.touch
        resting.transform = CGAffineTransform(scaleX: touchScale, y: touchScale)
        if !hasTitle {
            fade.frame = resting.bounds
            return
        }
        let blend = SwipeMotion.gate(progress, 0.015, 0.25)
        resting.alpha = 1 - blend
        compact.alpha = blend
        compact.transform = CGAffineTransform(scaleX: touchScale, y: touchScale)
        let speed = CGFloat(SwipeMotion.unit(abs(state.pull.v) / 850))
        let compression = 1 - 0.1 * k - 0.12 * strain
        let avatarX = column - InkBotListStyle.gap - avatar.bounds.width / 2
        avatar.center.x = max(33, avatarX - 8 * k) - 5 * strain
        avatar.transform = CGAffineTransform(scaleX: compression * (1 + 0.035 * speed), y: compression * (1 - 0.03 * speed))
        let x = avatar.superview == nil ? max(22, column) : max(avatar.frame.maxX + 4, column - 18 * k - 9 * strain)
        let right = surface.frame.maxX - 11
        let scale = 1 - 0.065 * k - 0.115 * strain
        let hasDetail = clock.text?.isEmpty == false || !dot.isHidden
        let separation = min(10, max(8, bounds.height / 6))
        let slide = CGFloat(progress)
        let clockX = max(x, (bounds.width - 62) * (1 - slide) + x * slide)
        let dock = CGFloat(SwipeMotion.gate(progress, 0.26, 0.56))
        let clockY = bounds.midY - separation + 2 * separation * dock
        // Reserve space for the clock until it clears the first baseline.
        let reserved = clock.text?.isEmpty == false ? max(0, right - clockX + 6) * (1 - dock) : 0
        name.bounds.size = CGSize(width: max(0, right - x - reserved) / scale, height: name.font.lineHeight + 1)
        name.center = CGPoint(x: x + name.bounds.width * scale / 2, y: bounds.midY - (hasDetail ? separation : 0))
        name.transform = CGAffineTransform(scaleX: scale, y: scale)
        let space = max(0, right - x - (dot.isHidden ? 0 : 14))
        let clockWidth = max(0, min(space, clock.intrinsicContentSize.width))
        clock.frame = CGRect(x: clockX, y: clockY - 9, width: clockWidth, height: 18)
        let dotX = (bounds.width - 25.5) * (1 - slide) + (x + clockWidth + 9) * slide + 6 * sin(.pi * slide)
        dot.center = CGPoint(x: dotX, y: bounds.midY + separation)
        dot.transform = CGAffineTransform(scaleX: 1 - 0.2 * k, y: 1 - 0.2 * k)
    }
}

/// The hit rectangle stays still while the surface and glyphs press in.
@MainActor private final class SwipePillButton: UIButton {
    private let skin = UIView()
    private let fill = CAGradientLayer()
    private let gloss = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let outline = CAShapeLayer()
    private let words = UIView()
    private let glyph = UIImageView()
    private let label = UILabel()
    private let labelWidth: CGFloat
    private let hasSymbol: Bool
    private var pressHeight: CGFloat = 0.175

    init(action: UIContextualAction, traits: UITraitCollection) {
        let font = InkBotFont.scaled(13.5, weight: .semibold, like: .footnote, cap: 18, category: traits.preferredContentSizeCategory)
        let title = SwipeTitle.short(action.title ?? "")
        labelWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        hasSymbol = action.image != nil
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = action.accessibilityLabel ?? action.title
        accessibilityTraits = .button
        let tint = (action.backgroundColor ?? (action.style == .destructive ? InkBotPalette.actionRed : InkBotPalette.actionBlue))
            .resolvedColor(with: traits)
        skin.isUserInteractionEnabled = false
        skin.layer.shadowColor = tint.cgColor
        layer.shadowColor = tint.cgColor
        addSubview(skin)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        let top = UIColor(red: r * 0.85 + 0.15, green: g * 0.85 + 0.15, blue: b * 0.85 + 0.15, alpha: 1)
        let bottom = UIColor(red: r * 0.90, green: g * 0.90, blue: b * 0.90, alpha: 1)
        fill.colors = [top.cgColor, tint.cgColor, bottom.cgColor]
        fill.masksToBounds = true
        skin.layer.addSublayer(fill)
        gloss.colors = [UIColor.clear.cgColor, UIColor.white.withAlphaComponent(0.24).cgColor, UIColor.clear.cgColor]
        fill.addSublayer(gloss)
        rim.colors = [UIColor.white.withAlphaComponent(0.56).cgColor, UIColor.white.withAlphaComponent(0.04).cgColor,
                      UIColor.black.withAlphaComponent(0.08).cgColor]
        outline.fillColor = nil
        outline.lineWidth = 0.85
        outline.strokeColor = UIColor.white.cgColor
        rim.mask = outline
        fill.addSublayer(rim)
        words.clipsToBounds = true
        words.isUserInteractionEnabled = false
        addSubview(words)
        glyph.image = action.image?.withConfiguration(UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
            .withRenderingMode(.alwaysTemplate)
        glyph.contentMode = .scaleAspectFit
        glyph.tintColor = .white
        glyph.bounds.size = CGSize(width: 15, height: 15)
        words.addSubview(glyph)
        label.font = font
        label.text = title
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .center
        label.textColor = .white
        words.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ p: SwipeMotion.Pill, in area: CGRect) {
        let width = CGFloat(p.width)
        let height = min(area.height, CGFloat(p.height(0)))
        pressHeight = 1 - min(area.height, CGFloat(p.height(1))) / max(1, height)
        alpha = p.alpha
        isUserInteractionEnabled = p.frame.travel > 80 && width >= 44
        accessibilityElementsHidden = !isUserInteractionEnabled
        bounds.size = CGSize(width: width, height: max(44, height))
        center = CGPoint(x: area.maxX - CGFloat(p.offset) - width / 2, y: area.midY)
        let size = CGSize(width: width, height: height)
        let midpoint = CGPoint(x: bounds.midX, y: bounds.midY)
        skin.bounds.size = size
        skin.center = midpoint
        fill.frame = skin.bounds
        fill.cornerRadius = height / 2
        gloss.frame = skin.bounds
        gloss.startPoint = CGPoint(x: p.sweep - 0.20, y: 0.38)
        gloss.endPoint = CGPoint(x: p.sweep + 0.18, y: 0.62)
        gloss.opacity = Float(p.highlight)
        rim.frame = skin.bounds
        outline.frame = skin.bounds
        guard width > 1, height > 1 else { return }
        let cap = UIBezierPath(roundedRect: skin.bounds, cornerRadius: height / 2).cgPath
        outline.path = cap
        skin.layer.shadowPath = cap
        skin.layer.shadowRadius = 5 * p.depth
        skin.layer.shadowOffset = CGSize(width: 0, height: 3.8 * p.depth)
        skin.layer.shadowOpacity = Float(0.22 * p.depth)
        layer.shadowPath = UIBezierPath(roundedRect: CGRect(origin: CGPoint(x: 0, y: bounds.midY - height / 2), size: size),
                                        cornerRadius: height / 2).cgPath
        layer.shadowRadius = 1.3
        layer.shadowOffset = CGSize(width: 0, height: p.depth)
        layer.shadowOpacity = Float(0.12 * p.depth)
        words.bounds.size = size
        words.center = midpoint
        words.layer.cornerRadius = height / 2
        let slot: CGFloat = hasSymbol ? 19.5 : 0
        let textWidth = min(labelWidth, max(0, width - slot - 10))
        let iconX = width / 2 - (textWidth + 4.5) * CGFloat(p.reveal) / 2
        glyph.center = CGPoint(x: iconX, y: height / 2)
        let angle = (p.inner ? -14.0 : 12.0) * (1 - p.icon) * Double.pi / 180
        let scale = 0.52 + 0.48 * p.icon
        glyph.transform = CGAffineTransform(rotationAngle: angle).scaledBy(x: scale, y: scale)
        glyph.alpha = p.icon
        label.alpha = p.text
        label.bounds.size = CGSize(width: textWidth, height: label.font.lineHeight + 1)
        label.center = CGPoint(x: (width + slot) / 2, y: height / 2 + 3.5 * (1 - p.text))
        let textScale = 0.85 + 0.15 * p.text
        label.transform = CGAffineTransform(scaleX: textScale, y: textScale)
    }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted, !InkBotMotion.reduced else { return }
            let down = isHighlighted
            let samples = (0...30).map { index in
                let t = Double(index) / 60
                return down ? SwipeMotion.rise(t, 0.21, 0.78) : 1 - SwipeMotion.rise(t, 0.24, 0.68)
            }
            func press(_ target: UIView, x: CGFloat, y: CGFloat) {
                let track = CAKeyframeAnimation(keyPath: "transform") // motion-ok: guarded above in isHighlighted
                track.values = samples.map { NSValue(caTransform3D: CATransform3DMakeScale(1 - x * CGFloat($0), 1 - y * CGFloat($0), 1)) }
                track.duration = 0.5
                target.transform = down ? CGAffineTransform(scaleX: 1 - x, y: 1 - y) : .identity
                target.layer.add(track, forKey: "inkbot.swipe.press") // motion-ok: guarded above in isHighlighted
            }
            press(skin, x: 0.092, y: pressHeight)
            press(words, x: 0.066, y: 0.066)
        }
    }
}
