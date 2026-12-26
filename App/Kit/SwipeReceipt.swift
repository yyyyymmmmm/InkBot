// The selected pill is a visual receipt, never the owner of a delete or its clock.
// Geometry and timing adapted from stringers.io/motion/code/swiftui/swipe-to-action-spring-row.swift.
import UIKit

extension UIContextualAction {
    @MainActor private static var receiptKey: UInt8 = 0
    @MainActor var swipeReceiptTitle: String? {
        get { objc_getAssociatedObject(self, &Self.receiptKey) as? String }
        set { objc_setAssociatedObject(self, &Self.receiptKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }
}

nonisolated struct SwipeReceiptPhase {
    let age: Double
    let undo: Double
    init(age: Double, undo: Double = -1) {
        self.age = age
        self.undo = undo
    }
    var spread: Double { SwipeMotion.rise(age, 0.36, 0.81) }
    var check: Double { SwipeMotion.gate(age, 0.097, 0.277) }
    var title: Double { SwipeMotion.gate(age, 0.094, 0.19) * (1 - SwipeMotion.gate(age, 0.51, 0.625)) }
    var fold: Double { SwipeMotion.rise(age - 0.58, 0.46, 0.84) }
    var flight: Double { SwipeMotion.gate(age, 0.82, 1.24) }
    var back: Double { SwipeMotion.gate(undo, 0.055, 0.475) }
    var lane: Double {
        SwipeMotion.gate(age, 0.735, 0.92) * (1 - SwipeMotion.gate(flight, 0.76, 1))
            + SwipeMotion.gate(undo, 0, 0.15) * (1 - SwipeMotion.gate(back, 0.79, 1))
    }
    var dock: Double { SwipeMotion.gate(back, 0.83, 1) }
    var opacity: Double { 1 - SwipeMotion.gate(undo, 0.435, 0.56) }
    var echo: Double { SwipeMotion.gate(undo, 0.315, 0.53) * (1 - SwipeMotion.gate(undo, 0.66, 1.40)) }
    var fill: Double { undo >= 0 ? 1 - SwipeMotion.rise(undo - 0.075, 0.65, 0.73) : SwipeMotion.rise(age - 0.84, 0.61, 0.74) }
    var button: Double { SwipeMotion.rise(age - 1.12, 0.43, 0.69) }
    var status: Double { SwipeMotion.unit(SwipeMotion.rise(age - 1.06, 0.44)) }
}

@MainActor final class SwipeReceipt: UIView {
    private weak var toast: InkBotToast?
    private weak var scroll: UIScrollView?
    private weak var host: UIView?
    private weak var dock: UIView?
    private var sourceID: String?
    private var origin = CGRect.zero
    private var initial = CGRect.zero
    private var scrollY: CGFloat = 0
    private var destination = CGPoint.zero
    private var started = 0.0
    private var returning = false
    private var link: CADisplayLink?
    private var lower: UIView?
    private var maskRow: UIView?
    private var compactRow: UIView?
    private var pressed: UIView?
    private var neighbor: UIView?
    private var neighborDirection: CGFloat = 1
    private let body = CAGradientLayer()
    private let shine = CAGradientLayer()
    private let tick = CAShapeLayer()
    private let echo = CAGradientLayer()
    private let label = UILabel()

    static func perform(from view: UIView, action: UIContextualAction, buttonFrame: CGRect,
                        index: Int, count: Int, invoke: () -> Void) {
        guard let title = action.swipeReceiptTitle else { invoke(); return }
        perform(from: view, title: title, color: action.backgroundColor ?? InkBotPalette.actionBlue,
                buttonFrame: buttonFrame, index: index, count: count, invoke: invoke)
    }

    static func perform(from view: UIView, title: String, color: UIColor, buttonFrame: CGRect,
                        index: Int, count: Int, invoke: () -> Void) {
        guard SwipeMotion.enabled, let window = view.window, !buttonFrame.isEmpty, view.bounds.width > 100,
              !view.traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { invoke(); return }
        let receipt = SwipeReceipt(frame: window.bounds)
        let context = window.rootViewController?.view ?? window
        let previous = InkBotToast.recovery(in: context)
        let revision = previous?.swipeRevision
        receipt.origin = view.convert(view.bounds, to: window)
        receipt.initial = view.convert(buttonFrame, to: window)
        receipt.sourceID = view.accessibilityIdentifier
        var ancestor = view.superview
        while let item = ancestor, !(item is UIScrollView) { ancestor = item.superview }
        receipt.scroll = ancestor as? UIScrollView
        receipt.scrollY = receipt.scroll?.contentOffset.y ?? 0
        receipt.captureBelow(in: window)
        // The original row retreats for the first few frames while the selected button expands.
        let stop = SwipeMotion.width(count, in: view.bounds.width)
        let face = CGRect(x: view.bounds.minX, y: view.bounds.minY,
                          width: max(0, view.bounds.width - stop), height: view.bounds.height)
        func snapshot(_ box: CGRect) -> UIView? {
            let rect = view.convert(box, to: window)
            guard !rect.isEmpty else { return nil }
            let piece = window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
            piece?.frame = rect
            return piece
        }
        receipt.compactRow = snapshot(face)
        receipt.pressed = snapshot(buttonFrame)
        receipt.pressed?.layer.cornerRadius = buttonFrame.height / 2
        receipt.pressed?.clipsToBounds = true
        if count == 2 {
            let inner = index == 0
            let other = SwipeMotion.Frame(pull: .init(x: SwipeMotion.open)).pills(count: count, stop: stop)[inner ? 1 : 0]
            let box = CGRect(x: view.bounds.maxX - other.offset - other.width, y: buttonFrame.minY,
                             width: other.width, height: buttonFrame.height)
            receipt.neighbor = snapshot(box)
            receipt.neighborDirection = inner ? -1 : 1
        }

        // The real handler decides whether the operation is accepted. A menu, confirmation,
        // rejected request or an unrelated existing Undo must never yield a success animation.
        invoke()
        guard let pill = InkBotToast.recovery(in: context), pill.window === window,
              pill !== previous || pill.swipeRevision != revision, let host = pill.superview,
              let mark = pill.attachSwipeReceipt(receipt, color: color) else { return }
        receipt.host = host
        receipt.toast = pill
        receipt.dock = mark
        receipt.origin = host.convert(receipt.origin, from: window)
        receipt.initial = host.convert(receipt.initial, from: window)
        receipt.frame = host.bounds
        for part in [receipt.lower, receipt.compactRow, receipt.pressed, receipt.neighbor].compactMap({ $0 }) {
            part.frame = host.convert(part.frame, from: window)
        }
        receipt.prepare(title: title, color: color)
        pill.setHold(.swipeFlight, true)
        host.layoutIfNeeded()
        host.addSubview(receipt)
        receipt.play()
    }

    private func captureBelow(in space: UIView) {
        guard let scroll else { return }
        // The scroll view extends under the floating tab bar. Keep the moving
        // snapshot inside the list, including while Undo pushes content down.
        var area = scroll.convert(scroll.bounds, to: space).intersection(space.bounds)
        if let bar = InkBotToast.controller(for: scroll)?.tabBarController?.tabBar,
           bar.window != nil, !bar.isHidden, !bar.bounds.isEmpty {
            let foot = bar.convert(bar.bounds, to: space).minY
            if foot > area.minY { area.size.height = min(area.height, foot - area.minY) }
        }
        let top = returning ? origin.minY : origin.maxY
        guard area.contains(CGPoint(x: origin.midX, y: top)), area.maxY > top + 1 else { return }
        let slice = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
        guard let snapshot = scroll.resizableSnapshotView(from: scroll.convert(slice, from: space),
                                                         afterScreenUpdates: false, withCapInsets: .zero) else { return }
        let viewport = UIView(frame: area)
        viewport.clipsToBounds = true
        snapshot.frame = slice.offsetBy(dx: -area.minX, dy: -area.minY)
        viewport.addSubview(snapshot)
        lower = viewport
    }

    private func prepare(title: String, color: UIColor) {
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        let cover = UIView(frame: origin)
        cover.backgroundColor = InkBotPalette.page
        maskRow = cover
        addSubview(cover)
        if let lower { addSubview(lower) }
        if let compactRow { addSubview(compactRow) }
        if let neighbor { addSubview(neighbor) }
        echo.colors = [color.withAlphaComponent(0.12).cgColor, color.withAlphaComponent(0.04).cgColor]
        echo.startPoint = CGPoint(x: 0, y: 0.5)
        echo.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(echo)
        body.colors = [color.withAlphaComponent(0.8).cgColor, color.cgColor, color.cgColor]
        body.backgroundColor = color.cgColor
        body.shadowColor = color.cgColor
        body.shadowOpacity = 0.22
        body.borderWidth = 0.85
        body.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
        layer.addSublayer(body)
        shine.colors = [UIColor.clear.cgColor, UIColor.white.withAlphaComponent(0.24).cgColor, UIColor.clear.cgColor]
        body.addSublayer(shine)
        tick.fillColor = nil
        tick.strokeColor = UIColor.white.cgColor
        tick.lineJoin = .round
        tick.lineCap = .round
        body.addSublayer(tick)
        if let pressed { addSubview(pressed) }
        label.text = title
        label.font = InkBotFont.scaled(15.2, weight: .semibold, like: .subheadline, category: traitCollection.preferredContentSizeCategory)
        label.textColor = .white
        label.sizeToFit()
        addSubview(label)
    }

    private func play() {
        link?.invalidate()
        started = CACurrentMediaTime()
        guard !InkBotMotion.reduced else { cancel(); return }
        let proxy = InkBotDisplayLinkProxy(owner: self) { item, _ in item.step() }
        let ticker = CADisplayLink(target: proxy, selector: #selector(InkBotDisplayLinkProxy.tick(_:)))
        ticker.preferredFrameRateRange = InkBotMotion.smoothFrameRate
        link = ticker
        ticker.add(to: .main, forMode: .common)
        step()
    }

    func cancel() {
        link?.invalidate()
        link = nil
        lower?.removeFromSuperview()
        lower = nil
        compactRow?.removeFromSuperview()
        compactRow = nil
        pressed?.removeFromSuperview()
        pressed = nil
        neighbor?.removeFromSuperview()
        neighbor = nil
        maskRow?.removeFromSuperview()
        maskRow = nil
        removeFromSuperview()
        if !returning {
            dock?.alpha = 1
            toast?.swipeEntrance(1)
            toast?.setHold(.swipeFlight, false)
        }
    }

    func returnToRow() {
        guard let host, let dock, dock.window != nil, visible, !InkBotMotion.reduced else { cancel(); return }
        destination = dock.convert(CGPoint(x: dock.bounds.midX, y: dock.bounds.midY), to: host)
        cancel()
        returning = true
        dock.alpha = 0
        captureBelow(in: host)
        if let lower { insertSubview(lower, at: 0) }
        host.addSubview(self)
        play()
    }

    private var visible: Bool {
        guard let host, let scroll, let window = host.window, scroll.window === window,
              abs(scroll.contentOffset.y - scrollY) < 2, abs(host.bounds.width - bounds.width) < 1 else { return false }
        return scroll.convert(scroll.bounds, to: host).contains(CGPoint(x: origin.midX, y: origin.midY))
    }

    private func step() {
        guard visible, SwipeMotion.enabled, let host, superview === host else { cancel(); return }
        let t = CACurrentMediaTime() - started
        if returning {
            if t >= 1.40 { cancel(); return }
            if let sourceID, let list = scroll as? UICollectionView,
               let cell = list.visibleCells.first(where: { $0.accessibilityIdentifier == sourceID }) {
                origin = cell.convert(cell.bounds, to: host)
            }
        } else {
            guard t < 1.42, let dock, dock.window != nil, toast?.isOnShow == true else { cancel(); return }
            destination = dock.convert(CGPoint(x: dock.bounds.midX, y: dock.bounds.midY), to: host)
        }
        if !returning && t >= 1.24 {
            dock?.alpha = 1
            toast?.setHold(.swipeFlight, false)
        }
        let phase = returning ? SwipeReceiptPhase(age: 6 + t, undo: t) : SwipeReceiptPhase(age: t)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        paint(phase)
        CATransaction.commit()
    }

    private func paint(_ p: SwipeReceiptPhase) {
        let gate = SwipeMotion.gate
        let unit = SwipeMotion.unit
        let rise = SwipeMotion.rise
        func mix(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }
        if !returning { toast?.swipeEntrance(p.status, buttonProgress: p.button) }
        compactRow?.transform = CGAffineTransform(translationX: -32 * unit(p.spread), y: 0)
        compactRow?.alpha = 1 - gate(p.spread, 0, 0.32)
        let retreat = unit(rise(p.age, 0.235, 0.83))
        neighbor?.transform = CGAffineTransform(translationX: neighborDirection * 15 * retreat, y: 0).scaledBy(x: 1 - retreat, y: 1 - retreat)
        neighbor?.alpha = 1 - gate(retreat, 0.08, 0.86)
        maskRow?.alpha = 1 - gate(p.age, 0.78, 0.93)
        let distance = origin.height * (returning ? 1 - p.fill : -p.fill)
        lower?.subviews.first?.transform = CGAffineTransform(translationX: 0, y: distance)
        lower?.alpha = returning ? 1 - gate(p.undo, 0.20, 0.49) : 1 - gate(p.age, 0.96, 1.24)
        if returning {
            let length = 52 + (origin.width - 74) * gate(p.undo, 0.33, 0.96)
            echo.frame = CGRect(x: origin.minX + 11, y: origin.midY - 28, width: length, height: 56)
            echo.cornerRadius = 28
        }
        echo.opacity = Float(p.echo)
        let press = 1 - rise(p.age, 0.24, 0.68)
        let oldLabel = 1 - gate(p.age, 0, 0.115)
        pressed?.alpha = oldLabel
        pressed?.transform = CGAffineTransform(translationX: 0, y: -4 * (1 - oldLabel)).scaledBy(x: 1 - 0.092 * press, y: 1 - 0.175 * press)
        let width = mix(initial.width * (1 - 0.092 * press), origin.width - 24, p.spread)
        let height = mix(initial.height * (1 - 0.175 * press), min(50, origin.height), p.spread) + 4.5 * sin(.pi * unit(p.spread))
        let bead = unit(p.fold)
        let flight = p.flight - p.back
        let velocity = 4 * (p.flight * (1 - p.flight) + p.back * (1 - p.back))
        let diameter = 28 - 8 * unit(p.flight) - 5 * p.lane + 17 * p.dock
        let w = mix(width, diameter, p.fold) - 1.6 * velocity
        let h = mix(height, diameter, p.fold) + 5 * velocity + 4 * sin(.pi * bead)
        let foldedX = mix(mix(initial.midX, origin.midX, p.spread), origin.minX + 35, p.fold)
        // Stay in the avatar gutter before turning toward the actual Undo mark.
        let turn = gate(flight, 0.65, 1)
        let x = mix(foldedX, destination.x, turn) - 22 * p.lane + 7 * p.dock
        let y = mix(origin.midY, destination.y, flight)
        pressed?.center = CGPoint(x: x, y: y)
        body.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        body.position = CGPoint(x: x, y: y)
        body.opacity = !returning && p.age >= 1.24 ? 0 : Float(p.opacity)
        body.cornerRadius = min(w, h) / 2
        let depth = mix(1 - 0.77 * press, 0.36, bead) + 0.24 * p.lane
        body.shadowRadius = 5 * depth
        body.shadowOffset = CGSize(width: 0, height: 3.8 * depth)
        body.shadowPath = UIBezierPath(roundedRect: body.bounds, cornerRadius: body.cornerRadius).cgPath
        shine.frame = body.bounds
        shine.cornerRadius = body.cornerRadius
        let sweep = 0.36 * unit(184 / 210.0) + 1.05 * unit(p.age / 0.61)
        shine.startPoint = CGPoint(x: sweep - 0.20, y: 0.38)
        shine.endPoint = CGPoint(x: sweep + 0.18, y: 0.62)
        shine.opacity = Float(0.38 + 0.6 * sin(.pi * unit(p.age / 0.62)))
        let size = min(15.5, h * 0.55)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: size * 0.09, y: size * 0.54))
        path.addLine(to: CGPoint(x: size * 0.39, y: size * 0.82))
        path.addLine(to: CGPoint(x: size * 0.93, y: size * 0.17))
        tick.path = path
        tick.lineWidth = size * 0.153
        tick.strokeEnd = p.check
        let left = (label.bounds.width / 2 + 10) * (1 - gate(p.age, 0.555, 0.705))
        tick.frame = CGRect(x: w / 2 - left - size / 2, y: (h - size) / 2, width: size, height: size)
        label.alpha = p.title
        label.center = CGPoint(x: x + 10, y: y + 5 * (1 - p.title))
    }
}

/// Draw from the existing Undo clock. A layer animates the remaining arc without
/// polling and stops at the exact fraction when any of the toast's holds begins.
@MainActor final class SwipeCountdown: UIView {
    private let arc = CAShapeLayer()
    override var intrinsicContentSize: CGSize { CGSize(width: 14, height: 14) }

    init() {
        super.init(frame: .zero)
        isAccessibilityElement = false
        arc.path = UIBezierPath(arcCenter: CGPoint(x: 7, y: 7), radius: 6, startAngle: -.pi / 2,
                                endAngle: 1.5 * .pi, clockwise: true).cgPath
        arc.fillColor = nil
        arc.strokeColor = InkBotPalette.label2.cgColor
        arc.lineWidth = 1.5
        arc.lineCap = .round
        layer.addSublayer(arc)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func display(_ left: TimeInterval, duration: TimeInterval, running: Bool) {
        let fraction = SwipeMotion.unit(left / max(0.01, duration))
        arc.removeAnimation(forKey: "remaining")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.strokeEnd = running ? 0 : fraction
        CATransaction.commit()
        guard running, !InkBotMotion.reduced, left > 0 else { return }
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.fromValue = fraction
        animation.toValue = 0
        animation.duration = left
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        arc.add(animation, forKey: "remaining")
    }
}
