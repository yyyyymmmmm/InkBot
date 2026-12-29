import UIKit

/// The shelf header remains the only hit target and VoiceOver element. This layer only draws work.
final class WorkCapsule: UIView {
    private static let clockSize: CGFloat = 20
    private static let clockGap: CGFloat = 7
    let progress = UILabel()
    let divider = UIView()
    let clock = UIImageView()
    private let hand = CAShapeLayer()
    private var turning = false
    private var paused = false
    private var completedAt: CFTimeInterval?
    private let extra = UILabel()
    private let other = UIImageView(image: UIImage(systemName: "ellipsis"))
    private var faces: [CapsuleRobot] = []
    private(set) var colors: [String: String] = [:]
    private var ids: [String] = []
    private let palette = ["sky", "coral", "mint", "lilac", "peach", "teal", "pink"]
    var isEmpty: Bool { progress.isHidden && ids.isEmpty }
    override var isHidden: Bool { didSet { if oldValue != isHidden { syncMotion() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        progress.textColor = ChatPalette.label
        progress.adjustsFontSizeToFitWidth = true
        extra.textColor = ChatPalette.label2
        extra.adjustsFontSizeToFitWidth = true
        divider.backgroundColor = ChatPalette.separator
        other.tintColor = ChatPalette.label2
        other.contentMode = .scaleAspectFit
        for view in [clock, progress, divider, extra, other] { addSubview(view); view.isHidden = true }

        let unit = Self.clockSize / 24
        let center = InkTabArt.clockCenter
        hand.bounds = CGRect(x: 0, y: 0, width: Self.clockSize, height: Self.clockSize)
        hand.anchorPoint = CGPoint(x: center.x / 24, y: center.y / 24)
        hand.position = CGPoint(x: center.x * unit, y: center.y * unit)
        let needle = CGMutablePath()
        needle.move(to: hand.position)
        needle.addLine(to: CGPoint(x: hand.position.x, y: hand.position.y - InkTabArt.longHandLength * unit))
        hand.path = needle
        hand.lineCap = .round
        hand.lineWidth = InkTabArt.handWidth * unit
        hand.fillColor = nil
        clock.layer.addSublayer(hand)

        for name in [InkBotAccessibility.didChange, UIAccessibility.reduceMotionStatusDidChangeNotification,
                     AppVisibility.didChange, UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification,
                     UIScene.didEnterBackgroundNotification, UIScene.didActivateNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(syncMotion), name: name, object: nil)
        }
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [ThemeGenerationTrait.self, UITraitDisplayScale.self]) { (view: WorkCapsule, _) in
            view.paintClock()
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(items: [TodoItem], helpers: [String], tasksRunning: Bool = true, paused: Bool = false, completed: Bool = false) {
        // Finished history is not a completion event. Only the controller can start the brief checkmark state.
        let finished = completed && !items.isEmpty && items.allSatisfy { $0.status == .completed }
        let active = TodoRules.active(items)
        self.paused = paused
        turning = active && tasksRunning && !paused
        completedAt = finished ? (completedAt ?? CACurrentMediaTime()) : nil
        clock.isHidden = !active && !finished
        progress.isHidden = clock.isHidden
        progress.text = clock.isHidden ? nil : TurnPlan.count(items)
        divider.isHidden = clock.isHidden || helpers.isEmpty
        paintClock()
        if ids != helpers {
            ids = helpers
            let remaining = Set(ids)
            colors = colors.filter { remaining.contains($0.key) }
            var assigned = Set(colors.values)
            for (index, id) in ids.enumerated() where colors[id] == nil {
                let color = palette.first { !assigned.contains($0) } ?? palette[index % palette.count]
                colors[id] = color
                assigned.insert(color)
            }
        }
        syncMotion()
        setNeedsLayout()
    }

    private func paintClock() {
        guard !clock.isHidden else { return }
        let check = completedAt != nil
        let scale = max(1, traitCollection.displayScale)
        let tint = check ? ChatPalette.green : turning ? ChatPalette.red : ChatPalette.label2
        if clock.image?.scale != scale || hand.isHidden != check {
            let art = InkTabArt(face: .jobs, size: Self.clockSize, active: false, running: !check)
            clock.image = art.image(progress: 0, scale: scale, includeLongHand: false).withRenderingMode(.alwaysTemplate)
        }
        clock.tintColor = tint
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hand.contentsScale = scale
        hand.isHidden = check
        hand.strokeColor = tint.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    func measure(maxWidth: CGFloat, hasOtherActivity: Bool = false) -> CGSize {
        other.isHidden = !hasOtherActivity
        let font = ShelfText.subheadline
        progress.font = InkBotFont.monoDigitFace(ofSize: font.pointSize, weight: .medium)
        extra.font = ShelfText.footnoteBold
        let clockWidth = clock.isHidden ? 0 : Self.clockSize + Self.clockGap
        let padding: CGFloat = 28 + (hasOtherActivity ? 22 : 0) + clockWidth + (divider.isHidden ? 0 : 19)
        let width = maxWidth - padding
        var count = min(2, ids.count)
        let digits = progress.isHidden ? 0 : ceil(progress.intrinsicContentSize.width)
        var used: CGFloat = 0
        repeat {
            extra.text = count < ids.count ? "+\(ids.count - count)" : nil
            used = digits + robotWidth(count) + (extra.text == nil ? 0 : ceil(extra.intrinsicContentSize.width))
            if used <= width || count == 0 { break }
            count -= 1
        } while true
        extra.isHidden = extra.text == nil
        while faces.count > count {
            let face = faces.removeLast()
            face.syncMotion(false, index: faces.count)
            face.removeFromSuperview()
        }
        while faces.count < count {
            let face = CapsuleRobot()
            addSubview(face)
            faces.append(face)
        }
        setNeedsLayout()
        return CGSize(width: min(maxWidth, max(44, padding + used)), height: max(44, ceil(font.lineHeight) + 18))
    }

    private func robotWidth(_ count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * (CapsuleRobot.side + 3) + (extra.text == nil ? -3 : 2)
    }

    /// The detail row uses the same two transparent pictures as the live robot, without the avatar tile.
    static func image(color: String, traits: UITraitCollection) -> UIImage {
        let art = CapsuleRobot.parts(color: color, traits: traits)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, traits.displayScale)
        format.opaque = false
        let size = CGSize(width: CapsuleRobot.side, height: CapsuleRobot.side)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .none
            art.body.draw(in: CapsuleRobot.artRect)
            art.eyes.draw(in: CapsuleRobot.artRect)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        var x: CGFloat = 14
        func place(_ view: UIView, _ w: CGFloat, _ h: CGFloat, gap: CGFloat = 0) {
            guard !view.isHidden else { return }
            view.frame = CGRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
            x += w + gap
        }
        place(clock, Self.clockSize, Self.clockSize, gap: Self.clockGap)
        let reserve = robotWidth(faces.count) + (other.isHidden ? 0 : 22) + (divider.isHidden ? 0 : 19)
        let textSpace = max(0, bounds.width - x - 14 - reserve)
        let suffix = extra.isHidden ? 0 : ceil(extra.intrinsicContentSize.width)
        let digits = progress.isHidden ? 0 : ceil(progress.intrinsicContentSize.width)
        let overflow = suffix * min(1, textSpace / max(1, digits + suffix))
        place(progress, textSpace - overflow, bounds.height)
        if !divider.isHidden { x += 9; place(divider, 1, 14, gap: 9) }
        for (id, face) in zip(ids, faces) {
            face.show(color: colors[id] ?? palette[0], traits: traitCollection)
            place(face, CapsuleRobot.side, CapsuleRobot.side, gap: 3)
        }
        if !faces.isEmpty { x += 2 }
        place(extra, overflow, bounds.height)
        x = bounds.width - 29
        place(other, 15, 15)
        syncMotion()
    }

    override func didMoveToWindow() { super.didMoveToWindow(); syncMotion() }

    @objc private func syncMotion() {
        let moving = !paused && !InkBotMotion.reduced && !bounds.isEmpty && AppVisibility.isViewVisiblyOnScreen(self)
            && window?.windowScene?.activationState != .background
        if moving && turning {
            if hand.animation(forKey: "turn") == nil {
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.fromValue = 0
                turn.toValue = 2 * CGFloat.pi
                turn.isAdditive = true
                turn.timingFunction = CAMediaTimingFunction(name: .linear)
                turn.duration = 1.8
                turn.repeatCount = .infinity
                turn.preferredFrameRateRange = InkBotMotion.pulseFrameRate
                hand.add(turn, forKey: "turn")
            }
        } else if hand.animation(forKey: "turn") != nil {
            // Keep the displayed angle while waiting instead of snapping the hand back to twelve.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hand.transform = hand.presentation()?.transform ?? hand.transform
            hand.removeAnimation(forKey: "turn")
            CATransaction.commit()
        }
        syncCompletion(moving)
        for (index, face) in faces.enumerated() {
            face.syncMotion(moving && index < ids.count, index: index)
        }
    }

    /// The controller removes the group at 1.23 s. Re-layout and helper updates keep the original deadline.
    private func syncCompletion(_ moving: Bool) {
        for view in [clock, progress, divider] {
            let layer = view.layer
            guard moving, let completedAt, !view.isHidden else {
                if layer.animation(forKey: "completion") != nil { layer.removeAnimation(forKey: "completion") }
                continue
            }
            guard layer.animation(forKey: "completion") == nil else { continue }
            let fade = CABasicAnimation(keyPath: "opacity") // InkBotMotion.reduced checked by syncMotion
            fade.fromValue = 1
            fade.toValue = 0
            fade.beginTime = layer.convertTime(completedAt + 1.05, from: nil)
            fade.duration = 0.18
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: "completion")
        }
    }

}

/// The pixel theme normally paints a tile even for “none”. Only the body and eyes have clear backgrounds.
private final class CapsuleRobot: UIView {
    static let side: CGFloat = 22
    // Frame the 16-cell sprite, not the entire 1024-unit avatar canvas (48 units per cell).
    static let artRect = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: -side / 6, dy: -side / 6)
    private let body = UIImageView()
    private let eyes = UIImageView()
    private var color: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        for part in [body, eyes] {
            part.layer.magnificationFilter = .nearest
            part.layer.minificationFilter = .nearest
            addSubview(part)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func parts(color: String, traits: UITraitCollection) -> (body: UIImage, eyes: UIImage) {
        var record = HeadRecord()
        record.theme = "pixel"
        record.tile = "none"
        record.color = color
        let head = Head(record: record) ?? Head()
        let cache = HeadImageCache.shared
        let scale = max(1, traits.displayScale)
        let dark = traits.userInterfaceStyle == .dark
        return (cache.image(for: head, side: artRect.width, scale: scale, dark: dark, parts: .moving),
                cache.image(for: head, side: artRect.width, scale: scale, dark: dark, parts: .face))
    }

    func show(color: String, traits: UITraitCollection) {
        guard self.color != color || body.image?.scale != max(1, traits.displayScale) else { return }
        self.color = color
        let art = Self.parts(color: color, traits: traits)
        body.image = art.body
        eyes.image = art.eyes
        eyes.layer.anchorPoint = HeadImageCache.shared.eyeCentre(of: art.eyes, key: "work.pixel.\(art.eyes.scale)")
        body.frame = Self.artRect
        eyes.frame = Self.artRect
    }

    func syncMotion(_ moving: Bool, index: Int) {
        guard moving, !bounds.isEmpty else {
            layer.removeAnimation(forKey: "lift")
            eyes.layer.removeAnimation(forKey: "blink")
            layer.mask = nil
            return
        }
        let lead = Double(index) * 0.79 + 0.12
        // WorkCapsule.syncMotion gates all three local loops on InkBotMotion.reduced and visibility.
        func loop(_ path: String, duration: Double, offset: Double) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.duration = duration
            animation.timeOffset = offset
            animation.repeatCount = .infinity
            animation.preferredFrameRateRange = InkBotMotion.pulseFrameRate
            return animation
        }
        if layer.animation(forKey: "lift") == nil {
            let lift = loop("transform.translation.y", duration: 1.65, offset: lead)
            lift.values = [0.65, -1.45, 0.65]
            let ease = CAMediaTimingFunction(name: .easeInEaseOut)
            lift.timingFunctions = [ease, ease]
            layer.add(lift, forKey: "lift")
        }
        if eyes.layer.animation(forKey: "blink") == nil {
            let blink = loop("transform.scale.y", duration: 4.5, offset: lead * 2.9)
            blink.values = [1, 1, 0.15, 0.15, 1, 1]
            blink.keyTimes = [0, 0.74, 0.755, 0.765, 0.78, 1]
            eyes.layer.add(blink, forKey: "blink")
        }
        guard !InkBotAccessibility.reduceTransparency else { layer.mask = nil; return }
        guard layer.mask?.animation(forKey: "mist") == nil else { return }
        let travel = bounds.width * 1.35
        let veil = CAGradientLayer()
        veil.frame = bounds.insetBy(dx: -travel, dy: 0)
        veil.startPoint = CGPoint(x: 0, y: 0.375)
        veil.endPoint = CGPoint(x: 1, y: 0.625)
        veil.colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.68).cgColor, UIColor.black.cgColor]
        veil.locations = [0.34, 0.48, 0.62]
        layer.mask = veil
        let sweep = loop("transform.translation.x", duration: 3.6, offset: lead)
        sweep.values = [-travel, travel, travel]
        sweep.keyTimes = [0, 0.44, 1]
        veil.add(sweep, forKey: "mist")
    }
}
