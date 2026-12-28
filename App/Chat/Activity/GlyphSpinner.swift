import UIKit

// One shared ticker drives every braille spinner on screen (docs/spec/1x-activity.md §7.4): frames of the vendor's
// `unicode-animations` 1.0.3 package, one glyph at a time in a fixed-size label so a chip never resizes and no column of
// frames ever shows (M:native-glass-chip-spinner.md). Paused while nothing is on screen or the app is inactive; Reduce
// Motion draws a still ⠿. A second shared clock ticks once a second for the elapsed timers.

enum GlyphFrames {
    static let braille = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏").map(String.init)
    static let breathe = Array("⠀⠂⠌⡑⢕⢝⣫⣟⣿⣟⣫⢝⢕⡑⠌⠂⠀").map(String.init)
    /// The subagent purple (V:styles.css:249).
    static let purple = UIColor(red: 0x9E / 255, green: 0x94 / 255, blue: 0xD5 / 255, alpha: 1)
}

/// The 80 ms (braille) / 100 ms (breathe) frame clocks: one timer per style, running only while a spinner of that
/// style can be seen (in a window, neither it nor any view above it hidden or transparent) and the app is active. A
/// timer that finds nothing to turn stops itself; showing a spinner (or a piece that holds one) starts it again.
final class GlyphTicker {
    static let shared = GlyphTicker()
    private var spinners = NSHashTable<GlyphSpinner>.weakObjects()
    private var timers: [GlyphSpinner.Style: Timer] = [:]
    private var observers: [NSObjectProtocol] = []
    private var appActive = true
    private var updateQueued = false

    private init() {
        let center = NotificationCenter.default
        #if targetEnvironment(macCatalyst)
        // [mac] Mac polish #84: beside another app the window stays in view when it is not frontmost, and a reply's
        // spinner stood still while its timer counted. Pause whenever the app is hidden, occluded, minimized, or away.
        appActive = AppVisibility.shared.isVisible
        observers.append(center.addObserver(forName: AppVisibility.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.appActive = AppVisibility.shared.isVisible
                self?.update()
            }
        })
        #else
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appActive = true; self?.update() }
        })
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appActive = false; self?.update() }
        })
        #endif
        for name in [InkBotAccessibility.didChange, UIAccessibility.reduceMotionStatusDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    for spinner in self.spinners.allObjects { spinner.resetFrame() }
                    self.update()
                }
            })
        }
    }

    func add(_ spinner: GlyphSpinner) { spinners.add(spinner); setNeedsUpdate() }
    func remove(_ spinner: GlyphSpinner) { spinners.remove(spinner); setNeedsUpdate() }

    /// Something that may show or hide a spinner changed (its own `isHidden`, a shelf piece, a cell): the timers are
    /// checked once the current layout and animations have been set up.
    func setNeedsUpdate() {
        guard !updateQueued else { return }
        updateQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateQueued = false
            self.update()
        }
    }

    private func update() {
        for style in [GlyphSpinner.Style.braille, .breathe, .work] {
            let wanted = appActive && !InkBotMotion.reduced
                && spinners.allObjects.contains { $0.style == style && $0.isShowing }
            if wanted, timers[style] == nil {
                let t = Timer(timeInterval: style == .work ? 1.0 / 24 : (style == .braille ? 0.08 : 0.1), repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.fire(style) }
                }
                t.tolerance = 0.015
                RunLoop.main.add(t, forMode: .common)
                timers[style] = t
            } else if !wanted, let t = timers[style] {
                t.invalidate()
                timers[style] = nil
            }
        }
    }

    private func fire(_ style: GlyphSpinner.Style) {
        var any = false
        for spinner in spinners.allObjects where spinner.style == style && spinner.isShowing {
            spinner.advance()
            any = true
        }
        if !any, let t = timers[style] {
            // Nothing of this style can be seen (its piece faded, its cell went back to the pool): pause.
            t.invalidate()
            timers[style] = nil
        }
    }
}

/// One spinner glyph. Fixed size: it never changes the width of what holds it.
enum WorkMark: Equatable {
    case breath, robot, ring(done: Int, total: Int)

    @MainActor func draw(in bounds: CGRect, time t: CGFloat) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let scale = min(bounds.width, bounds.height) / 100
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: bounds.midX, y: bounds.midY)
        c.scaleBy(x: scale, y: scale)
        ChatPalette.tintText.setFill()
        ChatPalette.tintText.setStroke()
        switch self {
        case .breath:
            let radius = 37 + 5 * sin(t * 1.85)
            for i in 0..<44 {
                let y = (CGFloat(i) + 0.5) / 22 - 1
                let r = sqrt(1 - y * y)
                let a = CGFloat(i) * 2.399963 + t * 0.72
                let z = r * sin(a)
                let dot = 3.6 + 1.35 * z
                c.setAlpha(0.69 + 0.31 * z)
                c.fillEllipse(in: CGRect(x: radius * r * cos(a) - dot, y: radius * y - dot, width: 2 * dot, height: 2 * dot))
            }
        case .robot:
            c.translateBy(x: 0, y: 8 + 2 * sin(t * 2))
            c.fill(CGRect(x: -3, y: -40, width: 6, height: 18))
            c.fillEllipse(in: CGRect(x: -6, y: -46, width: 12, height: 12))
            UIBezierPath(roundedRect: CGRect(x: -46, y: -9, width: 92, height: 20), cornerRadius: 8).fill()
            UIBezierPath(roundedRect: CGRect(x: -38, y: -27, width: 76, height: 56), cornerRadius: 18).fill()
            c.setBlendMode(.clear)
            let height: CGFloat = 21 - 16 * pow(max(0, cos(t * 2.1 - 3)), 35)
            for x: CGFloat in [-15, 15] {
                let eye = CGRect(x: x - 6 + 2 * sin(t * 1.6), y: -height / 2, width: 12, height: height)
                UIBezierPath(roundedRect: eye, cornerRadius: 6).fill()
            }
        case let .ring(done, total):
            c.setLineWidth(10)
            c.setLineCap(.round)
            c.setAlpha(0.24)
            c.strokeEllipse(in: CGRect(x: -39, y: -39, width: 78, height: 78))
            c.setAlpha(1)
            let fraction = CGFloat(min(total, max(done, 0))) / CGFloat(max(1, total))
            if fraction > 0 {
                let start = -CGFloat.pi / 2
                c.addArc(center: .zero, radius: 39, startAngle: start, endAngle: start + 2 * .pi * fraction, clockwise: false)
                c.strokePath()
            }
            if done < total {
                c.addArc(center: .zero, radius: 14, startAngle: t * 3, endAngle: t * 3 + 4.36, clockwise: false)
                c.strokePath()
            } else if total > 0 {
                c.addLines(between: [CGPoint(x: -14, y: 0), CGPoint(x: -4, y: 10), CGPoint(x: 15, y: -10)])
                c.strokePath()
            }
        }
    }
}

final class GlyphSpinner: UILabel {
    enum Style { case braille, breathe, work }
    private let originalStyle: Style
    var style: Style { mark == nil ? originalStyle : .work }
    var frozen = false { didSet { if oldValue != frozen { resetFrame(); GlyphTicker.shared.setNeedsUpdate() } } }
    var mark: WorkMark? {
        didSet {
            guard oldValue != mark else { return }
            resetFrame()
            GlyphTicker.shared.setNeedsUpdate()
        }
    }

    override func drawText(in rect: CGRect) {
        guard let mark else { super.drawText(in: rect); return }
        let phase = frozen || InkBotMotion.reduced ? 0 : CACurrentMediaTime().truncatingRemainder(dividingBy: 200 * .pi)
        mark.draw(in: bounds, time: CGFloat(phase))
    }
    private var index = 0
    private var frames: [String] { style == .braille ? GlyphFrames.braille : GlyphFrames.breathe }

    /// `prescaled`: `size` was read from a themed font, so UI Scale is already in it.
    init(style: Style = .braille, color: UIColor = GlyphFrames.purple, size: CGFloat = 15, prescaled: Bool = false) {
        self.originalStyle = style
        super.init(frame: .zero)
        font = prescaled ? InkBotFont.monoFace(ofSize: size, weight: .regular) : InkBotFont.mono(ofSize: size, weight: .regular)
        textColor = color
        textAlignment = .center
        isAccessibilityElement = false
        isOpaque = false
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [ThemeGenerationTrait.self]) { (view: GlyphSpinner, _) in view.setNeedsDisplay() }
        text = InkBotMotion.reduced ? "⠿" : frames[0]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHidden: Bool {
        didSet { if isHidden != oldValue { GlyphTicker.shared.setNeedsUpdate() } }
    }

    /// In a visible window, and neither it nor any view above it hidden or fully transparent.
    var isShowing: Bool {
        guard !frozen, let window, AppVisibility.isWindowVisible(window) else { return false }
        var view: UIView? = self
        while let v = view {
            if v.isHidden || v.alpha < 0.01 { return false }
            view = v.superview
        }
        return true
    }

    /// Reduce Motion turned on or off: a still ⠿, or the first frame.
    func resetFrame() {
        if mark != nil { setNeedsDisplay(); return }
        index = 0
        UIView.performWithoutAnimation { text = InkBotMotion.reduced ? "⠿" : frames[0] }
    }

    override var intrinsicContentSize: CGSize {
        let side = ceil(font.lineHeight)
        return CGSize(width: side, height: side)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { GlyphTicker.shared.add(self) } else { GlyphTicker.shared.remove(self) }
    }

    fileprivate func advance() {
        if mark != nil { setNeedsDisplay(); return }
        guard !InkBotMotion.reduced else { return }
        index = (index + 1) % frames.count
        UIView.performWithoutAnimation { text = frames[index] }
    }
}

/// The 1 s clock for elapsed timers (one for the whole app; subscribers are weak).
final class ActivityClock {
    static let shared = ActivityClock()

    private struct Entry {
        weak var owner: AnyObject?
        let run: () -> Void
    }

    private var handlers: [ObjectIdentifier: Entry] = [:]
    private var timer: Timer?
    private var visibilityObserver: NSObjectProtocol?

    init() {
        visibilityObserver = NotificationCenter.default.addObserver(forName: AppVisibility.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncTimer(catchUp: true) }
        }
    }

    isolated deinit {
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
        timer?.invalidate()
    }

    var isRunning: Bool { timer != nil }
    var subscriberCount: Int { handlers.count }

    func subscribe(_ owner: AnyObject, _ run: @escaping () -> Void) {
        handlers[ObjectIdentifier(owner)] = Entry(owner: owner, run: run)
        syncTimer(catchUp: false)
    }

    func unsubscribe(_ owner: AnyObject) {
        handlers[ObjectIdentifier(owner)] = nil
        if handlers.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func syncTimer(catchUp: Bool) {
        let shouldRun = !handlers.isEmpty && AppVisibility.shared.isVisible
        if shouldRun {
            guard timer == nil else { return }
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.fire() } }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            timer = t
            if catchUp { fire() }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func fireForTesting() { fire() }

    private func fire() {
        for (key, entry) in Array(handlers) {
            guard entry.owner != nil else {
                if handlers[key]?.owner == nil { handlers[key] = nil }
                continue
            }
            entry.run()
        }
        for (key, entry) in handlers where entry.owner == nil {
            handlers[key] = nil
        }
        if handlers.isEmpty { timer?.invalidate(); timer = nil }
    }
}

/// The desktop's `shimmer` on running text (tw-shimmer 0.4.12, V:styles.css:3): a band `4ch + 80px` wide leaning 15°,
/// one pass taking (200 + band + 200·tan 15°) / 200 s with a 100 ms rest after it, its edges on the package's 17-stop
/// sine falloff. Light: the band fades the text to a fifth of its alpha (`alpha * 0.2`). Dark: it lights the text up
/// (`l ≥ 0.8, alpha + 0.4`, drawn as the primary label over the text's own shape). Every shimmer runs on one clock, so
/// a cell laid out again doesn't restart its pass. [skeleton] It is the placeholders' clock (`InkBotSkeleton.period`): a
/// working line and the skeletons under it shine in step. Off under Reduce Motion and while saving power
/// (`InkBotMotion.decorativeStill`; the desktop has no gate).
enum Shimmer {
    private static let name = "shimmer"
    private static let speed: CGFloat = 200, track: CGFloat = 200, rest: CFTimeInterval = 0.1
    private static let lean = tan(15 * CGFloat.pi / 180)
    /// The stops, as a share of the band from its centre, and how much of the resting colour each holds.
    private static let stops: [CGFloat] = [-0.5, -0.44, -0.37, -0.31, -0.25, -0.19, -0.12, -0.06, 0, 0.06, 0.12, 0.19, 0.25, 0.31, 0.37, 0.44, 0.5]
    private static let resting: [CGFloat] = [1, 0.96, 0.83, 0.67, 0.5, 0.33, 0.17, 0.04, 0, 0.04, 0.17, 0.33, 0.5, 0.67, 0.83, 0.96, 1]

    /// `4ch + 80px`: four widths of the text's "0".
    static func band(_ font: UIFont?) -> CGFloat {
        4 * ("0" as NSString).size(withAttributes: [.font: font ?? InkBotFont.scaled(13, like: .footnote, cap: 22)]).width + 80
    }

    /// `contentToken`: changes whenever the view's drawing does (`TextDrawView.drawGeneration`). [perf] With one, the dark
    /// glow re-snapshots the text only when it changed; without one, on every call (the text may have changed in place).
    static func set(_ on: Bool, on view: UIView, font: UIFont? = nil, contentToken: Int? = nil) {
        let dark = view.traitCollection.userInterfaceStyle == .dark
        let glow = view.layer.sublayers?.first { $0.name == name }
        guard on, !InkBotMotion.decorativeStill, AppVisibility.shared.isVisible, view.bounds.width > 0, view.bounds.height > 0 else {
            if view.layer.mask?.name == name { view.layer.mask = nil }
            glow?.removeFromSuperlayer()
            return
        }
        let spread = band(font ?? (view as? UILabel)?.font)
        let size = view.bounds.size
        let traits = view.traitCollection
        let key = "\(dark) \(size.width) \(size.height) \(spread) \(traits[ThemeGenerationTrait.self]) \(traits.displayScale)"
        if dark, let glow, glow.value(forKey: "key") as? String == key {
            if let contentToken, glow.value(forKey: "token") as? Int == contentToken { return }
            glow.sublayers?.first?.mask?.contents = shape(of: view, without: glow)
            glow.setValue(contentToken, forKey: "token")
            return
        }
        if !dark, let mask = view.layer.mask, mask.name == name, mask.value(forKey: "key") as? String == key { return }
        if view.layer.mask?.name == name { view.layer.mask = nil }
        glow?.removeFromSuperlayer()

        let sweep = sweep(size: size, spread: spread, dark: dark)
        if dark {
            let layer = CALayer(), ink = CALayer(), shape = CALayer()
            layer.name = name
            layer.frame = view.bounds
            ink.frame = view.bounds
            ink.backgroundColor = ChatPalette.label.resolvedColor(with: view.traitCollection).cgColor
            shape.frame = view.bounds
            shape.contents = self.shape(of: view, without: nil)
            shape.contentsScale = view.traitCollection.displayScale
            ink.mask = shape
            layer.addSublayer(ink)
            layer.mask = sweep
            layer.setValue(key, forKey: "key")
            layer.setValue(contentToken, forKey: "token")
            view.layer.addSublayer(layer)
        } else {
            sweep.name = name
            sweep.setValue(key, forKey: "key")
            view.layer.mask = sweep
        }
    }

    /// The moving band: as a mask, opaque where the text rests (light) or clear there (dark, over the text).
    private static func sweep(size: CGSize, spread: CGFloat, dark: Bool) -> CAGradientLayer {
        let slack = size.height / 2 * lean + 1
        let reach = size.width + slack                      // the width the band must cross besides itself
        let width = 2 * reach + spread + 2 * slack
        let layer = CAGradientLayer()
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.colors = resting.map { r in UIColor(white: 0, alpha: dark ? 1 - r : r + (1 - r) * 0.2).cgColor }
        layer.locations = stops.map { NSNumber(value: Double((slack + reach + spread * ($0 + 0.5)) / width)) }
        layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: size.height)
        layer.transform = CATransform3DMakeAffineTransform(CGAffineTransform(a: 1, b: 0, c: -lean, d: 1, tx: 0, ty: 0))
        let from = -slack - spread - reach - slack, to = -slack
        layer.position = CGPoint(x: from, y: size.height / 2)
        // The pass, inside the one clock's period (it rests for what is left of it).
        let pass = min(CFTimeInterval((track + spread + track * lean) / speed), InkBotSkeleton.period - rest)
        let move = CABasicAnimation(keyPath: "position.x")   // motion-ok: off under Reduce Motion (`set`'s guard)
        move.fromValue = from
        move.toValue = to
        move.duration = pass
        let lap = CAAnimationGroup()
        lap.animations = [move]
        lap.duration = InkBotSkeleton.period
        lap.repeatCount = .infinity
        lap.timeOffset = fmod(CACurrentMediaTime(), InkBotSkeleton.period)
        lap.isRemovedOnCompletion = false
        lap.preferredFrameRateRange = InkBotMotion.pulseFrameRate
        layer.add(lap, forKey: name)
        return layer
    }

    /// How many snapshots `shape(of:)` has drawn (tests).
    private(set) static var snapshotCount = 0

    /// The view's own drawing, for the dark band to light up only the text.
    private static func shape(of view: UIView, without glow: CALayer?) -> CGImage? {
        snapshotCount += 1
        glow?.isHidden = true
        defer { glow?.isHidden = false }
        func draw(_ layer: CALayer) { layer.displayIfNeeded(); layer.sublayers?.forEach(draw) }   // this pass's text, not the last
        view.layoutIfNeeded()
        draw(view.layer)
        let format = UIGraphicsImageRendererFormat(for: view.traitCollection)
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { ctx in
            view.layer.render(in: ctx.cgContext)
        }.cgImage
    }
}

final class SandShimmerLabel: UILabel {
    private var shimmerActive = true
    private var style: UIFont.TextStyle = .footnote
    private var observers: [NSObjectProtocol] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        numberOfLines = 1
        lineBreakMode = .byTruncatingTail
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
        let center = NotificationCenter.default
        for name in [InkBotAccessibility.didChange, AppVisibility.didChange, UIApplication.willEnterForegroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncShimmer() }
            })
        }
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [ThemeGenerationTrait.self, UITraitPreferredContentSizeCategory.self]) { (self: SandShimmerLabel, _) in
            self.applyStyle()
            self.syncShimmer()
        }
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func configure(text: String, style: UIFont.TextStyle, active: Bool) {
        let changed = self.text != text || self.style != style || self.shimmerActive != active
        self.text = text
        self.style = style
        self.shimmerActive = active
        if changed {
            applyStyle()
            invalidateIntrinsicContentSize()
        }
        syncShimmer()
    }

    private func applyStyle() {
        let base = InkBotFont.preferred(style, compatibleWith: traitCollection)
        let descriptor = base.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.medium]])
        font = UIFont(descriptor: descriptor, size: base.pointSize)
        textColor = InkBotPalette.label2.resolvedColor(with: traitCollection)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncShimmer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncShimmer()
    }

    private func syncShimmer() {
        let on = shimmerActive && window != nil && !isHidden && AppVisibility.shared.isVisible
        Shimmer.set(on, on: self, font: font, contentToken: (text ?? "").hashValue)
    }
}

/// Session and project rings stay on Core Animation. Chat opts into the shared work ticker.
final class WorkProgressOrb: UIView {
    private var workGlyph: GlyphSpinner?
    func useBreathingMark() {
        guard workGlyph == nil else { return }
        let glyph = GlyphSpinner()
        glyph.mark = .breath
        glyph.frame = bounds
        glyph.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glyph)
        workGlyph = glyph
        trackLayer.isHidden = true
        arcLayer.isHidden = true
        centerDot.isHidden = true
        syncAnimation()
    }
    static let spinKey = "hq.project-pill-spin"
    static let pulseKey = "inkbot.identity-pulse"
    /// Before an action starts, the identity quietly breathes. The same mark spins for a tool.
    var pulses = false { didSet { if pulses != oldValue { syncAnimation() } } }
    static let lap: CFTimeInterval = 1.05
    /// ~108° rounded arc (30% of the circle) so the spin reads crisply at 20–22 pt.
    static let arcSweep: CGFloat = 0.30

    var picked = false { didSet { if picked != oldValue { paint() } } }
    var neutral = false { didSet { if neutral != oldValue { paint() } } }
    var softPaperPicked = false { didSet { if softPaperPicked != oldValue { paint() } } }
    var lineWidth: CGFloat = 1.75 { didSet { if lineWidth != oldValue { setNeedsLayout() } } }

    /// A project icon occupies the centre of its ring. Standalone activity marks use the dot.
    var showsCenter = true { didSet { centerDot.isHidden = !showsCenter } }
    private let centerDot = CALayer()
    private var active = true
    func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        syncAnimation()
    }

    override var isHidden: Bool {
        didSet { if oldValue != isHidden { syncAnimation() } }
    }

    let trackLayer = CAShapeLayer()
    let arcLayer = CAShapeLayer()
    private var observers: [NSObjectProtocol] = []
    private var lastLayoutKey: (size: CGSize, lineWidth: CGFloat)?

    var isSpinning: Bool { arcLayer.animation(forKey: Self.spinKey) != nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true

        trackLayer.fillColor = nil
        arcLayer.fillColor = nil
        arcLayer.lineCap = .round
        layer.addSublayer(centerDot)
        layer.addSublayer(trackLayer)
        layer.addSublayer(arcLayer)

        let center = NotificationCenter.default
        for name in [InkBotAccessibility.didChange, UIApplication.willEnterForegroundNotification, AppVisibility.didChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncAnimation() }
            })
        }
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [ThemeGenerationTrait.self]) { (self: WorkProgressOrb, _) in
            self.paint()
        }
        paint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        paint()
        syncAnimation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        guard side > 0 else { return }
        if let key = lastLayoutKey, key.size == bounds.size, key.lineWidth == lineWidth { return }
        lastLayoutKey = (bounds.size, lineWidth)

        let layerBounds = CGRect(origin: .zero, size: bounds.size)
        let localCenter = CGPoint(x: layerBounds.midX, y: layerBounds.midY)
        let position = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(0, (side - lineWidth) / 2)
        let start: CGFloat = -.pi / 2
        let end = start + 2 * .pi * Self.arcSweep

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Set bounds + position (never .frame) so an active rotation transform is never distorted during relayout.
        let dot = side * 0.28
        centerDot.bounds = CGRect(x: 0, y: 0, width: dot, height: dot)
        centerDot.position = position
        centerDot.cornerRadius = dot / 2
        trackLayer.bounds = layerBounds
        trackLayer.position = position
        trackLayer.lineWidth = lineWidth
        trackLayer.path = UIBezierPath(arcCenter: localCenter, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: true).cgPath

        arcLayer.bounds = layerBounds
        arcLayer.position = position
        arcLayer.lineWidth = lineWidth
        arcLayer.path = UIBezierPath(arcCenter: localCenter, radius: radius, startAngle: start, endAngle: end, clockwise: true).cgPath
        CATransaction.commit()
    }

    func paint() {
        let high = traitCollection.accessibilityContrast == .high
        let base: UIColor = picked ? (softPaperPicked ? InkBotPalette.label : InkBotPalette.onTint) : (neutral ? InkBotPalette.label2 : InkBotPalette.tint)
        let resolved = base.resolvedColor(with: traitCollection)
        let trackAlpha: CGFloat = picked ? (high ? 0.40 : 0.32) : (high ? 0.32 : 0.24)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.strokeColor = resolved.withAlphaComponent(trackAlpha).cgColor
        arcLayer.strokeColor = resolved.cgColor
        centerDot.backgroundColor = resolved.cgColor
        CATransaction.commit()
    }

    func syncAnimation(reduced: Bool = InkBotMotion.reduced) {
        let moving = active && !isHidden && window != nil && !reduced && AppVisibility.shared.isVisible
        if let workGlyph {
            arcLayer.removeAnimation(forKey: Self.spinKey)
            workGlyph.frozen = !moving
            return
        }
        if !moving || !pulses { layer.removeAnimation(forKey: Self.pulseKey) }
        guard moving, !pulses else {
            arcLayer.removeAnimation(forKey: Self.spinKey)
            if moving, layer.animation(forKey: Self.pulseKey) == nil {
                let pulse = CAKeyframeAnimation(keyPath: "opacity")   // motion-ok: syncAnimation guards reduced motion
                pulse.values = [1, 0.52, 1, 1]
                pulse.keyTimes = [0, 0.38, 0.76, 1]
                pulse.duration = 2.4
                pulse.repeatCount = .infinity
                pulse.preferredFrameRateRange = InkBotMotion.pulseFrameRate
                layer.add(pulse, forKey: Self.pulseKey)
            }
            return
        }
        guard arcLayer.animation(forKey: Self.spinKey) == nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * CGFloat.pi
        spin.duration = Self.lap
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        spin.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 30)
        arcLayer.add(spin, forKey: Self.spinKey)
    }
}
