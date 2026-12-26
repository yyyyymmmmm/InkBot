import SwiftUI

/// A real view in the layout gives the transition its endpoints, including in split view and at large text sizes.
final class FeatherImage: UIImageView {
    init() {
        super.init(image: UIImage(named: "AppIcon-Preview"))
        clipsToBounds = true
        layer.cornerCurve = .circular
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.68).cgColor
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
    }
}

private struct FeatherAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> FeatherImage { FeatherImage() }
    func updateUIView(_ view: FeatherImage, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FeatherImage, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

struct InkBotConnectionMark: View {
    let side: CGFloat

    var body: some View {
        FeatherAnchor()
            .frame(width: side, height: side)
            .shadow(color: Color.inkBotTint.opacity(0.18), radius: side * 0.13, y: side * 0.06)
            .accessibilityHidden(true)
    }
}

/// Static artwork. Only its container moves, with no timer or idle animation.
struct FeatherHalo: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var compact = false

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let blue = Color.inkBotTint
            let white = Color.white.opacity(scheme == .dark ? 0.22 : 0.72)
            let glow = Gradient(colors: [blue.opacity(0.4), Color.cyan.opacity(0.08), .clear])
            context.fill(Path(ellipseIn: CGRect(x: -245, y: -245, width: 490, height: 490)),
                         with: .radialGradient(glow, center: .zero, startRadius: 32, endRadius: 242))
            for i in 0..<4 {
                let r = CGFloat(93 + 22 * i)
                let ring = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
                context.stroke(ring, with: .color(i.isMultiple(of: 2) ? blue.opacity(0.18) : white), lineWidth: 0.8)
            }
            for i in 0..<2 {
                var lines = Path()
                for j in 0..<32 {
                    let f = CGFloat(j) / 31
                    lines.move(to: CGPoint(x: -315, y: 95 - f * 155))
                    lines.addCurve(to: CGPoint(x: 315, y: -125 + f * 120),
                                   control1: CGPoint(x: -103, y: -150 + f * 229),
                                   control2: CGPoint(x: 106, y: 130 - f * 190))
                }
                let angle: CGFloat = i == 0 ? -0.26 : -0.22
                context.stroke(lines.applying(CGAffineTransform(rotationAngle: angle)),
                               with: .color(i == 0 ? blue.opacity(0.18) : white), lineWidth: 0.6)
            }
            for j in 0..<238 {
                let a = CGFloat(j) * 2.399963
                let r = CGFloat(81 + (j * 919) % 163)
                let d = 0.8 + CGFloat(j % 4) * 0.3
                let dot = CGRect(x: cos(a) * r, y: sin(a) * r * 0.85, width: d, height: d)
                context.fill(Path(ellipseIn: dot), with: .color(blue.opacity(0.35 * (244 - r) / 163)))
            }
        }
        .frame(width: 600, height: 500)
        .mask(LinearGradient(colors: [.clear, .black, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
        .scaleEffect(compact ? 0.51 : 1)
        .opacity(reduceTransparency ? 0 : compact ? 0.42 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct FeatherButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Font.inkBot(.headline))
            .foregroundStyle(Color.inkBotOnTintFill)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 55)
            .background(Color.inkBotTint, in: Capsule())
            .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .shadow(color: Color.inkBotTint.opacity(0.18), radius: 12, y: 6)
            .opacity(enabled ? configuration.isPressed ? 0.84 : 1 : 0.5)
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct WelcomeView: View {
    let go: (OnboardingStep) -> Void

    var body: some View {
        FeatherPage(guide: { go(.start) }, action: { go(.connect) })
    }
}

/// Selection stays in the existing onboarding stack. The flow owns the binding
/// so a return from the guide or sign-in form keeps the user's choice.
struct InkBotPartnerPicker: View {
    @Binding var engine: GatewayEngine
    let connect: () -> Void
    let guide: () -> Void
    @Environment(\.inkBotIntroActive) private var introActive
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize

    private var hint: String {
        engine == .hermes
            ? String(localized: "inkbot.partner.hermesHint", defaultValue: "Use a server address or scan a QR code.")
            : String(localized: "inkbot.partner.openClawHint", defaultValue: "Scan a QR code or enter a device code.")
    }

    private var actionTitle: String {
        engine == .hermes
            ? String(localized: "inkbot.partner.connectHermes", defaultValue: "Connect Hermes")
            : String(localized: "Connect OpenClaw")
    }

    private var branding: some View {
        HStack(spacing: 8) {
            Image("AppIcon-Preview")
                .resizable()
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(verbatim: "InkBot")
                .font(Font.inkBot(.headline))
                .accessibilityIdentifier("onboarding.welcome")
        }
    }

    private var guideButton: some View {
        Button(action: guide) {
            HStack(spacing: 12) {
                Text(String(localized: "Connection guide"))
                    .font(Font.inkBot(.subheadline, weight: .medium))
                Circle().fill(Color.inkBotTint).frame(width: 11, height: 11).accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("onboarding.welcome.guide")
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                branding.fixedSize()
                Spacer(minLength: 0)
                guideButton.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                branding
                guideButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hero(side: CGFloat) -> some View {
        InkBotPartnerAnchor(engine: engine)
            .frame(width: side, height: side)
            .background {
                if !reduceTransparency {
                    Ellipse()
                        .fill(RadialGradient(colors: [.inkBotMeBubble, .clear], center: .center,
                                             startRadius: 0, endRadius: side * 0.49))
                        .scaleEffect(x: 1.6, y: 1)
                }
            }
            .accessibilityHidden(true)
    }

    private var question: some View {
        let title = String(localized: "inkbot.partner.choose", defaultValue: "Who would you like to connect to?")
        return VStack(alignment: .leading, spacing: 8) {
            if introActive {
                Text(title).font(Font.inkBot(.title, weight: .semibold)).hidden()
            } else {
                InkBotTypedHeading(title: title, busy: false)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(hint)
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotLabel2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width, 470)
            let inset = min(40, width * 0.085)
            let height = proxy.size.height
            let side = min(width * 0.48, height * (typeSize.isAccessibilitySize ? 0.15 : 0.26))
            ScrollView {
                VStack(spacing: 0) {
                    header.padding(.horizontal, width * 0.06)
                    Spacer(minLength: 12)
                    hero(side: side)
                    Spacer(minLength: 12)
                    question.padding(.horizontal, inset)
                    Spacer(minLength: 20)
                    InkBotPartnerRail(engine: $engine)
                        .padding(.horizontal, InkBotSpacing.inset(width))
                    Spacer(minLength: 24)
                    Button(action: connect) {
                        HStack(spacing: 8) {
                            Text(actionTitle).fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.forward")
                                .font(Font.inkBot(.subheadline, weight: .medium))
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(FeatherButtonStyle())
                    .accessibilityIdentifier("onboarding.welcome.start")
                    .padding(.horizontal, inset)
                    .padding(.bottom, height > 680 ? 32 : 16)
                }
                .frame(width: width)
                .frame(minHeight: height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.inkBotPage.ignoresSafeArea())
        .foregroundStyle(Color.inkBotLabel)
        .tint(Color.inkBotTintText)
    }
}

/// The two marks are real buttons even when the lens is in motion. Only the
/// lens and its contents move, never their tap targets or accessibility frames.
struct InkBotPartnerRail: View {
    @Binding var engine: GatewayEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth: CGFloat = 112
    @GestureState private var drag: CGFloat? = nil
    @State private var slide: Slide?

    private var reduced: Bool { reduceMotion || InkBotMotion.reduced }
    private var target: CGFloat { engine == .hermes ? 0 : 1 }
    private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }
    private var side: CGFloat { max(96, InkBotFont.scaled(tileWidth)) }
    private var pitch: CGFloat { side + 20 }

    // Same analytical timing as the prototype. Each switch starts at the
    // current presentation position, including a reversal mid-flight.
    private struct Slide {
        let start = ProcessInfo.processInfo.systemUptime
        let from: CGFloat
        let to: CGFloat

        func sample() -> Pose {
            let age = ProcessInfo.processInfo.systemUptime - start - 0.115
            let pull = IntroMotion.ease((age + 0.21) / 0.135)
            let spring = IntroMotion.spring(age + 0.075, decay: 12.6, frequency: 15.4)
            let settle = IntroMotion.ease((age - 0.42) / 0.18)
            let progress = (1 - settle) * (1.052 * spring.value - 0.052 * pull) + settle
            let lift = min(1, abs(spring.speed) / 10) * (1 - settle)
            let speed = min(1, max(0, spring.speed / 10)) * (1 - settle)
            return Pose(position: from + (to - from) * CGFloat(progress), lift: CGFloat(lift), speed: speed,
                        age: age, motion: 1 - settle)
        }
    }

    private struct Pose {
        let position: CGFloat
        var lift: CGFloat = 0
        var speed: Double = 0
        var age: Double = 0
        var motion: Double = 0
    }

    private func pose() -> Pose {
        if let drag { return Pose(position: drag, lift: reduced ? 0 : 0.52) }
        if let slide, !reduced { return slide.sample() }
        return Pose(position: target)
    }

    private func choose(_ choice: GatewayEngine, from: CGFloat? = nil) {
        let source = from ?? pose().position
        let destination: CGFloat = choice == .hermes ? 0 : 1
        slide = reduced || source == destination ? nil : Slide(from: source, to: destination)
        if choice != engine {
            engine = choice
            Haptics.play(.selection)
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, state, _ in
                let delta = value.translation
                guard abs(delta.width) > abs(delta.height) else { return }
                state = min(1, max(0, target + sign * delta.width / pitch))
            }
            .onEnded { value in
                let delta = value.translation
                guard abs(delta.width) > abs(delta.height) else { return }
                let position = min(1, max(0, target + sign * delta.width / pitch))
                choose(position >= 0.5 ? .openclaw : .hermes, from: position)
            }
    }

    private func lensLight(_ pose: Pose) -> some View {
        let displacement: CGFloat = (pose.position - 0.5) * side * sign
        let glint = LinearGradient(colors: [Color.clear, Color.white.opacity(0.32), Color.clear],
                                   startPoint: .leading, endPoint: .trailing)
        return LinearGradient(colors: [Color.inkBotTint.opacity(0.08), Color.inkBotPage, Color.clear],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(glint.offset(x: displacement).opacity(Double(pose.lift)))
    }

    private func lens(_ pose: Pose) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
        let horizontal: CGFloat = (pose.position - 0.5) * pitch * sign
        let vertical: CGFloat = -side * 0.043 * pose.lift
        return shape.fill(Color.inkBotBotBubble)
            .overlay {
                if !reduceTransparency { lensLight(pose).clipShape(shape) }
            }
            .overlay(shape.strokeBorder(Color.inkBotTint, lineWidth: 1))
            .shadow(color: Color.inkBotTint.opacity(0.08), radius: 10, y: 6)
            .frame(width: side, height: side)
            .scaleEffect(x: 1 + pose.lift * 0.43, y: 1 - pose.lift * 0.15)
            .offset(x: horizontal, y: vertical)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func tile(_ choice: GatewayEngine, _ pose: Pose) -> some View {
        let selected = choice == engine
        let index: Double = choice == .hermes ? 0 : 1
        let near = IntroMotion.ease(1 - abs(Double(pose.position) - index))
        let age = pose.age - (selected ? 0 : 0.029)
        let wave = IntroMotion.spring(age, decay: 13, frequency: 21).speed / 15 * pose.motion
        let lag = IntroMotion.spring(age - 0.045, decay: 14, frequency: 20).speed * pose.motion
        let degrees = (engine == .hermes ? -9.0 : 9.0) * pose.speed * near * Double(sign)
        return Button { choose(choice) } label: {
            VStack(spacing: 6) {
                InkBotPartnerMark(engine: choice)
                    .frame(width: side * 0.32, height: side * 0.32)
                    .grayscale(selected ? 0 : 1)
                    .opacity(selected ? 1 : 0.8)
                    .scaleEffect(CGFloat(1 + 0.1 * near))
                    .rotationEffect(.degrees(degrees))
                    .offset(y: CGFloat(-near * 2 - wave * (2 + 3 * near)))
                    .accessibilityHidden(true)
                Text(verbatim: choice.displayName)
                    .font(Font.inkBotMono(.subheadline, weight: .medium))
                    .foregroundStyle(selected ? Color.inkBotTintText : Color.inkBotLabel2)
                    .offset(y: CGFloat(-near - lag * 0.13))
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.partner." + choice.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rail: some View {
        let paused = reduced || slide == nil || drag != nil
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { _ in
            let state = pose()
            ZStack {
                lens(state)
                HStack(spacing: 20) {
                    tile(.hermes, state)
                    tile(.openclaw, state)
                }
            }
        }
        .frame(width: side + pitch, height: side)
        .contentShape(Rectangle())
        .simultaneousGesture(swipe)
        .task(id: slide?.start) {
            guard let slide else { return }
            try? await Task.sleep(for: .milliseconds(720))
            guard !Task.isCancelled, self.slide?.start == slide.start else { return }
            self.slide = nil
        }
        .onChange(of: reduced) { _, still in if still { slide = nil } }
    }

    private var stacked: some View {
        VStack(spacing: 8) {
            ForEach([GatewayEngine.hermes, .openclaw], id: \.self) { choice in
                let selected = choice == engine
                Button { choose(choice) } label: {
                    HStack(spacing: 12) {
                        InkBotPartnerMark(engine: choice).frame(width: 32, height: 32).accessibilityHidden(true)
                        Text(verbatim: choice.displayName)
                            .font(Font.inkBot(.body, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .padding(12)
                    .background(selected ? Color.inkBotMeBubble : Color.inkBotBotBubble,
                                in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.partner." + choice.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                rail
                stacked
            }
        }
    }
}

struct FeatherPage: View {
    var engine: GatewayEngine?
    var guide: (() -> Void)?
    var waiting = false
    let action: () -> Void

    var body: some View {
        GeometryReader { bounds in
            let height = bounds.size.height
            let space = min(1, max(0.55, height / 742))
            let width = bounds.size.width - bounds.safeAreaInsets.leading - bounds.safeAreaInsets.trailing
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        if let guide {
                            Button(action: guide) {
                                Label(String(localized: "Connection guide"), systemImage: "book")
                                    .font(Font.inkBot(.subheadline, weight: .medium))
                                    .frame(minHeight: 44)
                            }.accessibilityIdentifier("onboarding.welcome.guide")
                        }
                    }.frame(minHeight: 44)
                    InkBotConnectionMark(side: 156 * space)
                        .background { FeatherHalo().scaleEffect(space) }
                        .padding(.top, max(12, 114 * space - 44))
                    VStack(spacing: InkBotSpacing.controlGap) {
                        if let engine {
                            Text(engine == .hermes ? String(localized: "Hermes is ready") : String(localized: "OpenClaw is ready"))
                                .font(Font.inkBot(.title, weight: .inkBotBold))
                                .accessibilityIdentifier("onboarding.ready")
                        } else {
                            Text(verbatim: "InkBot").font(Font.inkBot(.largeTitle, weight: .inkBotBold))
                                .accessibilityIdentifier("onboarding.welcome")
                            Text(String(localized: "Connect your AI agent"))
                                .font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(waiting ? 0 : 1).accessibilityHidden(waiting)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, (engine == nil ? 80 : 44) * space)
                    Spacer(minLength: 40)
                    Button(action: action) {
                        HStack(spacing: 12) {
                            Text(engine == nil ? String(localized: "Get Started") : String(localized: "Enter InkBot"))
                            Image(systemName: "arrow.right").accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(FeatherButtonStyle())
                    .disabled(waiting).opacity(waiting ? 0 : 1).accessibilityHidden(waiting)
                    .accessibilityIdentifier(engine == nil ? "onboarding.welcome.start" : "onboarding.enter")
                    if engine == nil {
                        Text(String(localized: "Supports Hermes and OpenClaw"))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).padding(.top, 16)
                    }
                }
                .padding(.horizontal, DeviceWord.isMac ? 28 : InkBotSpacing.inset(width))
                .padding(.bottom, engine == nil ? 22 : 54)
                .frame(maxWidth: 470, minHeight: height)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color.inkBotLabel)
        .tint(Color.inkBotTintText)
        .background(LinearGradient(colors: [Color.inkBotTint.opacity(0.04), .clear, .clear],
                                   startPoint: .top, endPoint: .bottom).background(Color.inkBotPage).ignoresSafeArea())
    }
}

/// Keep the authenticated form in place until the real list is ready. The launch
/// coordinator can hide this cover at any time to expose recovery controls.
@MainActor final class FeatherArrival {
    let accountID: String
    private(set) var cover: UIView?
    private var origin = CGPoint.zero

    init(account: GatewayAccount) { accountID = account.id }

    func begin(in window: UIWindow) {
        guard let root = window.rootViewController?.viewIfLoaded, !window.bounds.isEmpty else { return }
        window.endEditing(true)
        let cursor = root.onboardingAnchor(WaitingCursorPosition.self)
        let frame = cursor.map { $0.convert($0.bounds, to: window) }
        if let frame, window.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) {
            origin = CGPoint(x: frame.midX, y: frame.midY)
        } else {
            origin = CGPoint(x: window.bounds.midX, y: window.bounds.height * 0.72)
        }
        // Never retain the outgoing controller or serialize any part of its contents.
        let overlay = UIView(frame: window.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.backgroundColor = InkBotPalette.page
        overlay.accessibilityElementsHidden = true
        if let snapshot = root.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = overlay.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(snapshot)
        }
        cover = overlay
        window.addSubview(overlay)
    }

    func restoreLayers(in window: UIWindow) {
        if let cover { window.addSubview(cover) }
    }

    func reveal(over tabs: MainTabController) {
        tabs.select(.sessions)
        guard let cover, !cover.isHidden, cover.window != nil, !cover.bounds.isEmpty else { remove(); return }
        guard !InkBotMotion.reduced, !InkBotAccessibility.assistiveTouching else {
            remove()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            return
        }
        let rect = cover.bounds
        let center = rect.contains(origin) ? origin : CGPoint(x: rect.midX, y: rect.midY)
        let distance = hypot(max(center.x, rect.width - center.x), max(center.y, rect.height - center.y)) + 4
        let disk = CALayer()
        disk.frame = CGRect(x: center.x - distance, y: center.y - distance, width: 2 * distance, height: 2 * distance)
        disk.cornerRadius = distance
        disk.backgroundColor = InkBotPalette.tint.resolvedColor(with: cover.traitCollection).cgColor
        cover.layer.addSublayer(disk)
        let mask = CAShapeLayer()
        mask.frame = rect
        mask.fillRule = .evenOdd
        func aperture(_ radius: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addRect(rect)
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
            return path
        }
        mask.path = aperture(distance)
        cover.layer.mask = mask
        // motion-ok: reveal returns above when Reduce Motion is on.
        // Sample the same paper sweep used by the intro. Core Animation interpolates
        // the two edges without per-frame SwiftUI invalidation or a display link.
        let sweep = CAKeyframeAnimation(keyPath: "transform.scale")
        let opening = CAKeyframeAnimation(keyPath: "path")
        let phases = (0...38).map { Double($0) / 38 }
        sweep.values = phases.map { time in
            let arch = time * (1 - time)
            return max(0.004, IntroMotion.ease(time) + 1.5 * arch * arch)
        }
        opening.values = phases.map { aperture(max(0.01, distance * IntroMotion.ease(($0 - 0.35) / 0.65))) }
        sweep.duration = IntroMotion.period - IntroMotion.turn
        opening.duration = sweep.duration
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak cover] in
            MainActor.assumeIsolated {
                guard let self, let cover, self.cover === cover else { return }
                self.remove()
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
        }
        disk.add(sweep, forKey: "inkbot.arrival.blue") // motion-ok: guarded by InkBotMotion.reduced
        mask.add(opening, forKey: "inkbot.arrival.reveal") // motion-ok: guarded by InkBotMotion.reduced
        CATransaction.commit()
    }

    func remove() {
        cover?.removeFromSuperview()
        cover = nil
    }
}
