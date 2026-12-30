import UIKit

/// The shelf header remains the only hit target and VoiceOver element. This layer only draws work.
final class WorkCapsule: UIView {
    enum Background: Equatable {
        case none, running(Int, String), finished, failed, offline

        var title: String? {
            switch self {
            case .none: return nil
            case .running(let count, let name): return count == 1 ? name : String(localized: "\(count) background jobs")
            case .finished: return String(localized: "Background task finished")
            case .failed: return String(localized: "Background task failed")
            case .offline: return String(localized: "Background connection lost")
            }
        }
    }

    // The detailed sheet and VoiceOver retain the task's original purpose.
    private var compactPhone: Bool { !DeviceWord.isMac && UIDevice.current.userInterfaceIdiom == .phone }
    private func foldedTitle(_ job: Background) -> String? {
        guard compactPhone, case let .running(count, name) = job, count == 1 else { return job.title }
        let chinese = Bundle.main.preferredLocalizations.first == "zh-Hans"
        let action = name.lowercased()
        if ["编译", "增量编译", "构建", "打包", "build ", "building ", "compile "].contains(where: { action.hasPrefix($0) }) {
            return chinese ? "正在编译…" : "Building…"
        }
        if ["搜索", "检索", "search ", "searching "].contains(where: { action.hasPrefix($0) }) {
            return chinese ? "正在搜索…" : "Searching…"
        }
        if ["处理文件", "整理文件", "processing files"].contains(where: { action.hasPrefix($0) }) {
            return chinese ? "正在处理文件…" : "Processing files…"
        }
        return name.count <= (chinese ? 10 : 20) ? name : (chinese ? "后台运行中…" : "Running in background…")
    }

    private var background: Background = .none
    private let jobs = UILabel()
    private let jobDivider = UIView()
    private let mist = CAGradientLayer()
    private static let clockSize = NativeDesign.Ring
    private static let clockGap = NativeDesign.Gap
    static let planColor = workColor(light: NativeDesign.PlanLight, dark: NativeDesign.PlanDark, system: .systemBlue)
    fileprivate static let jobColor = workColor(light: NativeDesign.JobLight, dark: NativeDesign.JobDark, system: .systemTeal)

    private static func workColor(light: UInt32, dark: UInt32, system: UIColor) -> UIColor {
        let day = UIColor(hex: light)
        let night = UIColor(hex: dark)
        return UIColor { @Sendable traits in
            if traits.accessibilityContrast == .high || InkBotAccessibility.overrides.contrast {
                return system.resolvedColor(with: traits)
            }
            return traits.userInterfaceStyle == .dark ? night : day
        }
    }

    let progress = UILabel()
    let divider = UIView()
    let clock = UIImageView()
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let sheen = CAGradientLayer()
    private let sheenMask = CAShapeLayer()
    private var planRunning = false
    private var sweepingRatio: CGFloat = 0
    private let meter = JobMeter()
    var measuredJob: String? { meter.isHidden ? nil : meter.percentage }
    private var ratio: CGFloat = 0
    private var leadingMeter: Bool { !meter.isHidden && jobs.isHidden }
    private var markerWidth: CGFloat { leadingMeter ? JobMeter.width : clock.isHidden ? 0 : Self.clockSize }
    private var paused = false
    private var completedAt: CFTimeInterval?
    private let extra = UILabel()
    private let other = UIImageView(image: UIImage(systemName: "ellipsis"))
    private var faces: [CapsuleRobot] = []
    private(set) var colors: [String: String] = [:]
    private var ids: [String] = []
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
        jobs.textColor = ChatPalette.label
        jobs.minimumScaleFactor = 0.8
        jobs.adjustsFontSizeToFitWidth = true
        jobDivider.backgroundColor = ChatPalette.separator
        mist.startPoint = CGPoint(x: 0, y: 0.5)
        mist.endPoint = CGPoint(x: 1, y: 0.5)
        let mistOpacity: CGFloat = 0.24
        mist.colors = [UIColor.clear.cgColor, UIColor(red: 0.78, green: 0.60, blue: 1, alpha: mistOpacity).cgColor,
                       UIColor(red: 0.34, green: 0.81, blue: 0.94, alpha: mistOpacity).cgColor, UIColor.clear.cgColor]
        mist.isHidden = true
        layer.insertSublayer(mist, at: 0)
        for view in [clock, progress, divider, extra, other, jobDivider, jobs] { addSubview(view); view.isHidden = true }

        addSubview(meter)
        meter.isHidden = true
        let center = CGPoint(x: Self.clockSize / 2, y: Self.clockSize / 2)
        let start = -CGFloat.pi / 2
        let circle = UIBezierPath(arcCenter: center, radius: Self.clockSize / 2 - 2, startAngle: start,
                                  endAngle: start + 2 * .pi, clockwise: true)
        for segment in [track, arc] {
            segment.path = circle.cgPath
            segment.fillColor = nil
            segment.lineWidth = 3
            clock.layer.addSublayer(segment)
        }
        arc.strokeEnd = 0
        if compactPhone {
            sheen.frame = CGRect(origin: .zero, size: CGSize(width: Self.clockSize, height: Self.clockSize))
            sheen.type = .conic
            sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
            sheen.endPoint = CGPoint(x: 0.5, y: 0)
            let light = UIColor(hex: 0xA5F6FF)
            let clear = light.withAlphaComponent(0).cgColor
            sheen.colors = [clear, light.cgColor, clear]
            sheenMask.frame = sheen.bounds
            sheenMask.path = arc.path
            sheenMask.fillColor = nil
            sheenMask.strokeColor = UIColor.black.cgColor
            sheenMask.lineWidth = arc.lineWidth
            sheen.mask = sheenMask
            sheen.isHidden = true
            clock.layer.addSublayer(sheen)
        }

        for name in [InkBotAccessibility.didChange, UIAccessibility.reduceMotionStatusDidChangeNotification,
                     AppVisibility.didChange, UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification,
                     UIScene.didEnterBackgroundNotification, UIScene.didActivateNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(syncMotion), name: name, object: nil)
        }
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [ThemeGenerationTrait.self, UITraitDisplayScale.self]) { (view: WorkCapsule, _) in
            view.paintMarker()
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(items: [TodoItem], helpers: [String], tasksRunning: Bool = true, paused: Bool = false,
                completed: Bool = false, background: Background = .none, jobFraction: Double? = nil) {
        let active = TodoRules.active(items)
        let planDone = completed && !items.isEmpty && items.allSatisfy { $0.status == .completed }
        ratio = CGFloat(items.filter { $0.status == .completed }.count) / CGFloat(max(1, items.count))
        self.background = background
        let mixed = active || !helpers.isEmpty
        let failure = background == .failed || background == .offline
        let runningJob: Bool
        if case .running(let count, _) = background {
            runningJob = true
            jobs.text = mixed ? NativeDesign.backgroundCount(count, chinese: Bundle.main.preferredLocalizations.first == "zh-Hans") : nil
        } else {
            runningJob = false
            jobs.text = nil
        }
        jobs.isHidden = jobs.text == nil
        jobDivider.isHidden = jobs.isHidden
        mist.isHidden = helpers.isEmpty || failure
        let finished = background == .finished || (planDone && background == .none)
        self.paused = failure || (paused && !runningJob && !finished)
        planRunning = compactPhone && active && tasksRunning && !paused && !finished && !failure
        completedAt = finished ? (completedAt ?? CACurrentMediaTime()) : nil
        clock.isHidden = !active && !finished && !failure
        if failure || background == .finished {
            progress.text = background.title
        } else if active || (planDone && !runningJob) {
            progress.text = TurnPlan.count(items)
        } else {
            progress.text = mixed ? nil : foldedTitle(background)
        }
        progress.isHidden = progress.text == nil
        progress.minimumScaleFactor = background == .none ? 0 : 0.85
        progress.textColor = failure ? ChatPalette.tintText : ChatPalette.label
        divider.isHidden = progress.isHidden || helpers.isEmpty || failure
        meter.isHidden = !runningJob
        meter.configure(jobFraction, running: runningJob)
        paintMarker()
        if ids != helpers {
            ids = helpers
            let remaining = Set(ids)
            colors = colors.filter { remaining.contains($0.key) }
            let palette = NativeDesign.Palette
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

    private func paintMarker() {
        guard !clock.isHidden else { return }
        let check = completedAt != nil
        let failed = background == .failed || background == .offline
        let symbol = failed ? "exclamationmark.circle" : "checkmark.circle.fill"
        clock.image = failed || check ? UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)) : nil
        clock.tintColor = failed ? ChatPalette.tintText : check ? ChatPalette.green : Self.planColor
        let old = arc.presentation()?.strokeEnd ?? arc.strokeEnd
        let animate = !track.isHidden && !check && !failed && !paused
            && window != nil && !isHidden && ratio > arc.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.isHidden = check || failed
        arc.isHidden = track.isHidden
        track.strokeColor = ChatPalette.label.withAlphaComponent(InkBotAlpha.border).resolvedColor(with: traitCollection).cgColor
        arc.strokeColor = Self.planColor.resolvedColor(with: traitCollection).cgColor
        if ratio != arc.strokeEnd || track.isHidden {
            arc.removeAnimation(forKey: "advance")
            arc.strokeEnd = ratio
            sheenMask.removeAnimation(forKey: "advance")
            sheenMask.strokeEnd = ratio
            if animate && !InkBotMotion.reduced {
                let advance = CABasicAnimation(keyPath: "strokeEnd")
                advance.fromValue = old
                advance.toValue = ratio
                advance.duration = Double(NativeDesign.AdvanceMilliseconds) / 1_000
                advance.timingFunction = CAMediaTimingFunction(name: .easeOut)
                arc.add(advance, forKey: "advance")
                if planRunning { sheenMask.add(advance, forKey: "advance") }
            }
        }
        CATransaction.commit()
    }

    func measure(maxWidth available: CGFloat, hasOtherActivity: Bool = false) -> CGSize {
        let maxWidth = compactPhone ? min(220, available) : available
        other.isHidden = !hasOtherActivity
        let font = compactPhone ? ShelfText.footnote : ShelfText.subheadline
        progress.font = InkBotFont.monoDigitFace(ofSize: font.pointSize, weight: .medium)
        jobs.font = progress.font
        extra.font = ShelfText.footnoteBold
        let clockWidth = markerWidth > 0 ? markerWidth + Self.clockGap : 0
        let padding: CGFloat = 28 + (hasOtherActivity ? 22 : 0) + clockWidth + (divider.isHidden ? 0 : 19)
        let width = maxWidth - padding - jobWidth(maxWidth)
        var count = min(NativeDesign.Limit, ids.count)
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
        return CGSize(width: min(maxWidth, max(44, padding + used + jobWidth(maxWidth))), height: max(44, ceil(font.lineHeight) + 18))
    }

    private func jobWidth(_ width: CGFloat) -> CGFloat {
        jobs.isHidden ? 0 : min(ceil(jobs.intrinsicContentSize.width) + 19 + JobMeter.width + Self.clockGap, max(0, width - 55) * 0.53)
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mist.frame = bounds.insetBy(dx: -bounds.width * 0.2, dy: 0)
        CATransaction.commit()
        var x: CGFloat = 14
        func place(_ view: UIView, _ w: CGFloat, _ h: CGFloat, gap: CGFloat = 0) {
            guard !view.isHidden else { return }
            view.frame = CGRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
            x += w + gap
        }
        place(clock, Self.clockSize, Self.clockSize, gap: Self.clockGap)
        if leadingMeter { place(meter, JobMeter.width, JobMeter.height, gap: Self.clockGap) }
        let jobSpace = jobWidth(bounds.width)
        let reserve = robotWidth(faces.count) + (other.isHidden ? 0 : 22) + (divider.isHidden ? 0 : 19) + jobSpace
        let textSpace = max(0, bounds.width - x - 14 - reserve)
        let suffix = extra.isHidden ? 0 : ceil(extra.intrinsicContentSize.width)
        let digits = progress.isHidden ? 0 : ceil(progress.intrinsicContentSize.width)
        let overflow = suffix * min(1, textSpace / max(1, digits + suffix))
        place(progress, textSpace - overflow, bounds.height)
        if !divider.isHidden { x += 9; place(divider, 1, 14, gap: 9) }
        for (id, face) in zip(ids, faces) {
            face.show(color: colors[id] ?? NativeDesign.Palette[0], traits: traitCollection)
            place(face, CapsuleRobot.side, CapsuleRobot.side, gap: 3)
        }
        if !faces.isEmpty { x += 2 }
        place(extra, overflow, bounds.height)
        if !jobs.isHidden {
            x = bounds.width - 14 - (other.isHidden ? 0 : 22) - jobSpace + 9
            place(jobDivider, 1, 14, gap: 9)
            let bar = min(JobMeter.width, max(0, jobSpace - 19) / 2)
            place(meter, bar, JobMeter.height, gap: Self.clockGap)
            place(jobs, max(0, jobSpace - 19 - bar - Self.clockGap), bounds.height)
        }
        x = bounds.width - 29
        place(other, 15, 15)
        syncMotion()
    }

    override func didMoveToWindow() { super.didMoveToWindow(); syncMotion() }

    // Move only the highlight. The mask follows the real progress, including its advance.
    private func syncSheen(_ moving: Bool) {
        guard sheen.superlayer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard moving, planRunning, !isHidden, !clock.isHidden, ratio > 0, ratio < 1 else {
            sheen.isHidden = true
            sheen.removeAnimation(forKey: "sweep")
            sheenMask.removeAnimation(forKey: "advance")
            return
        }
        guard sweepingRatio != ratio || sheen.animation(forKey: "sweep") == nil else { return }
        sweepingRatio = ratio
        let end = Double(ratio)
        let span = end / 4
        let loop = CAAnimationGroup()
        loop.preferredFrameRateRange = InkBotMotion.pulseFrameRate
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [0.0, span / 2, span]
        sweep.toValue = [end - span, end - span / 2, end]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.12, 0.88, 1]
        loop.duration = 2.4
        sweep.duration = loop.duration
        fade.duration = loop.duration
        loop.animations = [sweep, fade]
        loop.repeatCount = .infinity
        sheen.opacity = 0
        sheen.isHidden = false
        sheen.add(loop, forKey: "sweep")
    }

    @objc private func syncMotion() {
        let moving = !paused && !InkBotMotion.reduced && !bounds.isEmpty && AppVisibility.isViewVisiblyOnScreen(self)
            && window?.windowScene?.activationState != .background
        if moving && !mist.isHidden {
            if mist.animation(forKey: "drift") == nil {
                let drift = CABasicAnimation(keyPath: "transform.translation.x")
                drift.fromValue = -24
                drift.toValue = 24
                drift.duration = 4
                drift.autoreverses = true
                drift.repeatCount = .infinity
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                drift.preferredFrameRateRange = InkBotMotion.pulseFrameRate
                mist.add(drift, forKey: "drift")
            }
        } else { mist.removeAnimation(forKey: "drift") }
        if !moving { arc.removeAnimation(forKey: "advance") }
        syncSheen(moving)
        meter.syncMotion()
        syncCompletion(moving)
        for (index, face) in faces.enumerated() {
            face.syncMotion(moving && index < ids.count, index: index)
        }
    }

    /// The fade starts once per verified completion, not on each layout pass.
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
            fade.beginTime = layer.convertTime(completedAt + (background == .finished ? 0.65 : 1.05), from: nil)
            fade.duration = background == .finished ? 0.32 : 0.18
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: "completion")
        }
    }

}

/// The pixel theme normally paints a tile even for “none”. Only the body and eyes have clear backgrounds.
private final class CapsuleRobot: UIView {
    static let side = NativeDesign.Face
    // Frame the 16-cell sprite, not the entire 1024-unit avatar canvas (48 units per cell).
    static let artRect = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: -side / 6, dy: -side / 6)
    private let body = UIImageView()
    private let eyes = UIImageView()
    private var color: String?
    private var dark = false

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
        let dark = traits.userInterfaceStyle == .dark
        guard self.color != color || self.dark != dark || body.image?.scale != max(1, traits.displayScale) else { return }
        self.dark = dark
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
/// A moving segment indicates activity, never a synthetic completion percentage.
final class JobMeter: UIView {
    static let width = NativeDesign.MeterWidth
    static let height = NativeDesign.MeterHeight
    private let fill = UIView()
    private var fraction: CGFloat?
    var percentage: String? { fraction.map { Double($0).formatted(.percent) } }
    private var running = false
    private var travel: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = UIColor.label.withAlphaComponent(InkBotAlpha.border)
        fill.backgroundColor = WorkCapsule.jobColor
        addSubview(fill)
        for name in [InkBotAccessibility.didChange, UIAccessibility.reduceMotionStatusDidChangeNotification,
                     AppVisibility.didChange, UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification,
                     UIScene.didEnterBackgroundNotification, UIScene.didActivateNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(syncMotion), name: name, object: nil)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ value: Double?, running: Bool) {
        let next = value.flatMap { (0...1).contains($0) ? CGFloat($0) : nil }
        guard next != fraction || self.running != running else { return }
        fraction = next
        self.running = running
        setNeedsLayout()
        syncMotion()
    }

    override func didMoveToWindow() { super.didMoveToWindow(); syncMotion() }
    override func layoutSubviews() { super.layoutSubviews(); syncMotion() }

    @objc func syncMotion() {
        let length = bounds.width * (fraction ?? 0.38)
        let distance = bounds.width - length
        layer.cornerRadius = bounds.height / 2
        fill.layer.cornerRadius = min(length, bounds.height) / 2
        fill.frame = CGRect(x: fraction == nil ? distance / 2 : 0, y: 0, width: length, height: bounds.height)
        let moving = fraction == nil && running && distance > 0 && !isHidden && !InkBotMotion.reduced
            && window?.windowScene?.activationState != .background && AppVisibility.isViewVisiblyOnScreen(self)
        if !moving || travel != distance { fill.layer.removeAnimation(forKey: "sweep") }
        travel = distance
        guard moving, fill.layer.animation(forKey: "sweep") == nil else { return }
        let sweep = CABasicAnimation(keyPath: "transform.translation.x")
        sweep.fromValue = -distance / 2
        sweep.toValue = distance / 2
        sweep.duration = 1.65
        sweep.autoreverses = true
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.preferredFrameRateRange = InkBotMotion.pulseFrameRate
        fill.layer.add(sweep, forKey: "sweep")
    }
}
