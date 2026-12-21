import SwiftUI

// Adapted from https://stringers.io/motion/code/swiftui/send-paper-plane-micro-flight.swift
// The existing composer owns touch tracking, menus and message status.
final class ComposerPlaneIcon: UIView {
    @Observable fileprivate final class State {
        var pressed = false
    }

    private struct Icon: View {
        let state: State
        @Environment(\.accessibilityReduceMotion) private var reduced

        var body: some View {
            let charge: CGFloat = state.pressed && !reduced ? 1 : 0
            let spring: Animation = state.pressed ? .interactiveSpring(response: 0.22, dampingFraction: 0.7)
                                                  : .spring(response: 0.3, dampingFraction: 0.55)
            PlaneGlyph()
                .foregroundStyle(.tint)
                .rotationEffect(.degrees(Double(-4 * charge)))
                .scaleEffect(1 - 0.1 * charge)
                .offset(x: -1 - 3.4 * charge, y: 1 + 3.4 * charge)
                .animation(reduced ? nil : InkBotMotion.swiftUI(spring), value: charge)
        }
    }

    private let state = State()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        let hosted = UIHostingConfiguration { Icon(state: state) }
            .margins(.all, 0).makeContentView()
        hosted.frame = bounds
        hosted.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(hosted)
    }

    required init?(coder: NSCoder) { fatalError() }

    func press(_ down: Bool) {
        state.pressed = down && !InkBotMotion.reduced
    }
}

private struct PlaneGlyph: View {
    var body: some View {
        Image(systemName: "paperplane.fill")
            .font(Font.inkBot(.subheadline, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

struct ComposerPlaneFlight: View {
    private let epoch = Desk.now
    private static let preparation = 0.26
    @Environment(\.accessibilityReduceMotion) private var reduced

    static func launch(from origin: CGPoint, in parent: UIViewController) {
        guard !InkBotMotion.reduced, parent.traitCollection.userInterfaceIdiom == .phone else { return }
        let host = UIHostingController(rootView: ComposerPlaneFlight())
        host.safeAreaRegions = []
        parent.addChild(host)
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.accessibilityElementsHidden = true
        let bounds = parent.view.bounds
        let scale = min(min(bounds.width, bounds.height) / 400, 1.24)
        host.view.bounds.size = CGSize(width: 400, height: 400)
        host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
        // The canvas adds (20, 25) to the card's send key, placing it at (346, 344).
        host.view.center = CGPoint(x: origin.x - (Desk.key.x + 20 - 200) * scale,
                                   y: origin.y - (Desk.key.y + 25 - 200) * scale)
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        Task { @MainActor [weak host] in
            try? await Task.sleep(for: .seconds(Desk.period - Desk.launch + preparation))
            host?.willMove(toParent: nil)
            host?.view.removeFromSuperview()
            host?.removeFromParent()
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduced)) { _ in
            if !reduced {
                let windUp = Desk.now - epoch
                let phase = Phase(time: Desk.launch - Self.preparation + windUp, pull: Pull(),
                                  charge: DampedStep(windUp, 23, 0.81).position,
                                  releaseCharge: DampedStep(Self.preparation, 23, 0.81).position)
                PaperFlight(phase: phase)
                    .frame(width: 400, height: 400)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }
}

// All distances are in the same 360 × 350 card coordinate system.
private enum Desk {
    static let key = Vector(x: 326, y: 319)
    static let period = 327.0 / 60.0
    static let launch = 1.86
    static var now: Double { ProcessInfo.processInfo.systemUptime }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: 1)
    }
}

private func unit(_ x: Double) -> Double { min(1, max(0, x)) }

// Bounded envelopes for light, focus and ink coverage.
private func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double {
    let u = unit((x - a) / (b - a))
    return u * u * (3 - 2 * u)
}

private struct DampedStep {
    let position: Double
    let speed: Double

    // Unit step response of a mass on an underdamped spring, and its derivative.
    init(_ time: Double, _ frequency: Double, _ damping: Double) {
        let t = max(0, time)
        let decay = frequency * damping
        let w = frequency * sqrt(1 - damping * damping)
        let envelope = exp(-decay * t)
        let s = sin(w * t) / w
        position = 1 - envelope * (cos(w * t) + decay * s)
        speed = envelope * frequency * frequency * s
    }
}

private struct Vector {
    var x: Double
    var y: Double
    var point: CGPoint { CGPoint(x: x, y: y) }
    var length: Double { hypot(x, y) }
    var normal: Self {
        let d = max(0.0001, length)
        return Self(x: -y / d, y: x / d)
    }
    static func + (a: Self, b: Self) -> Self { Self(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Self, b: Self) -> Self { Self(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: Self, b: Double) -> Self { Self(x: a.x * b, y: a.y * b) }
}

// The composer owns touch tracking; use the automatic launch profile.
private struct Pull {
    var tension = 0.0
    var steer = 0.0
    var flick = 0.0
    var duration: Double { 1.48 - 0.18 * tension - 0.12 * flick }
}

private struct Phase {
    let time: Double
    let pull: Pull
    let charge: Double
    let releaseCharge: Double
    var age: Double { time - Desk.launch }
    var flight: Double { unit(age / pull.duration) }
    var firstKey: Double { 0.22 }
    var arm: Double { DampedStep(time - firstKey, 22, 0.69).position }
    var ready: Double { unit(arm) * (1 - ramp(age, 0.02, 0.25)) }
    var press: Double { age < 0 ? charge * (1 + 0.70 * pull.tension) : 0 }
    var dock: Double { time - 4.24 }
}

// MARK: - Flight geometry

private struct Pose {
    let center: Vector
    let velocity: Vector
    var heading: Double { atan2(velocity.y, velocity.x) }

    init(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double) {
        center = Vector(x: x, y: y)
        velocity = Vector(x: dx, y: dy)
    }
    init(center: Vector, velocity: Vector) {
        self.center = center
        self.velocity = velocity
    }
}

private struct Route {
    let start: Pose

    init(_ phase: Phase) {
        let pressure = phase.age < 0 ? phase.charge : phase.releaseCharge
        let load = pressure * (1 + phase.pull.tension * 0.70)
        let angle = -0.74 - 0.14 * pressure + phase.pull.steer
        let axis = Vector(x: cos(angle), y: sin(angle))
        let origin = Desk.key - axis * (9.0 * load)
        start = Pose(center: origin, velocity: axis * (156 + 70 * phase.pull.tension))
    }

    // Cubic Hermite segments share both position and time derivative at each knot.
    // The first bend skirts the previous reply, the second banks into clear space.
    func pose(_ u: Double) -> Pose {
        let rim = Pose(346, 259, 72, -670)
        let shoulder = Pose(334, 166, -190, -510)
        let turn = Pose(258, 83, -490, -97)
        let glide = Pose(105, 78, -518, -12)
        let end = Pose(32, 26.5, -106, -396)
        if u < 0.14 { return segment(start, rim, u, 0.14) }
        if u < 0.30 { return segment(rim, shoulder, u - 0.14, 0.16) }
        if u < 0.54 { return segment(shoulder, turn, u - 0.30, 0.24) }
        if u < 0.80 { return segment(turn, glide, u - 0.54, 0.26) }
        return segment(glide, end, u - 0.80, 0.20)
    }

    private func segment(_ a: Pose, _ b: Pose, _ time: Double, _ duration: Double) -> Pose {
        let u = time / duration
        let delta = b.center - a.center
        let quadratic = delta * 3 - (a.velocity * 2 + b.velocity) * duration
        let cubic = (a.velocity + b.velocity) * duration - delta * 2
        let p = a.center + a.velocity * time + (quadratic + cubic * u) * (u * u)
        let v = a.velocity + (quadratic * 2 + cubic * (3 * u)) * (u / duration)
        return Pose(center: p, velocity: v)
    }
}

private struct PaperFlight: View {
    let phase: Phase

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
            // Include the card margins in the drawing surface for the outside wing.
            context.translateBy(x: 20, y: 25)
            let route = Route(phase)
            let t = phase.age
            if t < 0 {
                let scale = 1 + 0.06 * (phase.arm - unit(phase.arm))
                paper(&context, at: route.start, size: scale, stretch: -0.105 * phase.press,
                      bank: -0.12 * phase.press, height: 0, alpha: 0.61 + 0.39 * phase.ready)
            } else if t < phase.pull.duration + 0.25 {
                fly(&context, route: route)
            } else if phase.dock > 0 {
                let rest = DampedStep(phase.dock, 17, 0.69)
                let growth = rest.position + (1 - rest.position) * ramp(phase.dock, 0.65, 0.9)
                let angle = -0.74 - 0.42 * (1 - growth)
                let p = Desk.key + Vector(x: -6, y: 6) * (1 - growth)
                let pose = Pose(center: p, velocity: Vector(x: cos(angle), y: sin(angle)))
                paper(&context, at: pose, size: 0.32 + 0.68 * growth, stretch: 0,
                      bank: 0, height: 0, alpha: 0.61 * ramp(phase.dock, 0, 0.2))
            }
        }
        .accessibilityHidden(true)
    }

    private func fly(_ context: inout GraphicsContext, route: Route) {
        let u = phase.flight
        let pose = route.pose(u)
        let height = ramp(u, 0, 0.28) * (1 - ramp(u, 0.72, 1))
        let speed = pose.velocity.length / phase.pull.duration
        let delta = route.pose(min(1, u + 0.045)).heading - route.pose(max(0, u - 0.045)).heading
        let turn = atan2(sin(delta), cos(delta))
        let strain = phase.releaseCharge * (1 + 0.70 * phase.pull.tension)
        let release = 1 - ramp(u, 0, 0.095)
        let stretch = 0.135 * unit(speed / 440) * (1 - release) - 0.105 * strain * release
        let bank = 0.59 * tanh(turn * 2.8) * (1 - release) - 0.12 * strain * release
        let size = (1 + 1.06 * ramp(u, 0.045, 0.34) - 0.62 * ramp(u, 0.39, 0.68))
            * (1 - 0.86 * ramp(u, 0.80, 1))
        let alpha = 1 - ramp(u, 0.93, 1)
        wake(&context, route: route)
        if alpha > 0 {
            paper(&context, at: pose, size: size, stretch: stretch,
                  bank: bank, height: height, alpha: alpha)
        }
    }

    // Sample past positions in time. Both edges taper, so the tip follows the
    // keel even when the plane slows down or the user changes launch velocity.
    private func wake(_ context: inout GraphicsContext, route: Route) {
        let clock = phase.age / phase.pull.duration
        let head = min(1, clock - 0.021)
        let tail = max(0, clock - 0.23)
        let alpha = ramp(clock, 0.025, 0.155) * (1 - ramp(clock, 0.94, 1.15))
        guard head > tail, alpha > 0 else { return }
        let start = route.pose(tail).center.point
        let end = route.pose(head).center.point
        var samples = [(Vector, Vector)]()
        samples.reserveCapacity(27)
        for i in 0...26 {
            let f = Double(i) / 26
            let pose = route.pose(tail + (head - tail) * f)
            let offset = pose.velocity.normal * (f * (1.35 - 0.35 * f))
            samples.append((pose.center, offset))
        }

        for width in [5.0, 1.25] {
            var path = Path()
            path.move(to: start)
            for (p, n) in samples { path.addLine(to: (p + n * width).point) }
            for (p, n) in samples.reversed() { path.addLine(to: (p - n * width).point) }
            path.closeSubpath()
            let opacity = alpha * (width > 2 ? 0.31 : 0.96)
            let colors = [Color(rgb: 0x6284FF).opacity(0), Color(rgb: 0x6B9DFF).opacity(0.56 * opacity),
                          Color(rgb: 0xE4F4FF).opacity(opacity)]
            var layer = context
            if width > 2 { layer.addFilter(.blur(radius: 3.4)) }
            layer.fill(path, with: .linearGradient(Gradient(colors: colors),
                                                   startPoint: start, endPoint: end))
        }
    }

    private func paper(_ context: inout GraphicsContext, at pose: Pose, size: Double,
                       stretch: Double, bank: Double, height: Double, alpha: Double) {
        var ctx = context
        ctx.opacity = alpha
        ctx.translateBy(x: pose.center.x, y: pose.center.y)
        if height > 0 {
            var shade = ctx
            shade.translateBy(x: -4 * height, y: 3 + 10 * height)
            shade.scaleBy(x: 1, y: 0.77)
            let radius = 13 + 16 * height
            let bounds = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
            let shadow = Gradient(colors: [.black.opacity(0.49 * height), .black.opacity(0)])
            shade.fill(Path(ellipseIn: bounds), with: .radialGradient(shadow, center: .zero,
                                                                      startRadius: 0, endRadius: radius))
        }
        ctx.rotate(by: .radians(pose.heading))
        ctx.scaleBy(x: size * (1 + stretch), y: size * (1 - 0.55 * stretch))

        // Opposed wing foreshortening exposes the inner fold on the bank.
        let nose = CGPoint(x: 15, y: 0)
        let left = CGPoint(x: -8, y: -10.6 * (1 + 0.58 * bank))
        let right = CGPoint(x: -8, y: 10.6 * (1 - 0.58 * bank))
        let valley = CGPoint(x: -4.5, y: -1.18 + bank * 2.1)
        let keel = CGPoint(x: -10.4, y: 3.4 + bank * 3.2)
        let ridge = CGPoint(x: -4.7, y: 1.32 + bank * 1.7)
        let frost = Color(rgb: 0xBED8FF)
        let light = Color(rgb: 0xF1F8FF)
        let edge = Color(rgb: 0x78A3F2)
        let glint = CGPoint(x: -3 + bank * 11, y: -11)

        func face(_ a: CGPoint, _ b: CGPoint) -> Path {
            var p = Path()
            p.move(to: nose)
            p.addLine(to: a)
            p.addLine(to: b)
            p.closeSubpath()
            return p
        }
        ctx.fill(face(keel, ridge), with: .color(Color(rgb: 0x6892DF)))
        ctx.fill(face(valley, keel), with: .linearGradient(Gradient(colors: [edge, .white]),
                                                         startPoint: keel, endPoint: nose))
        ctx.fill(face(left, valley), with: .linearGradient(Gradient(colors: [.white, light, frost]),
                                                          startPoint: glint, endPoint: ridge))
        ctx.fill(face(ridge, right), with: .linearGradient(Gradient(colors: [edge, frost, .white]),
                                                          startPoint: ridge, endPoint: right))
        var crease = Path()
        crease.move(to: ridge)
        crease.addLine(to: nose)
        ctx.stroke(crease, with: .color(.white.opacity(0.83)),
                   style: StrokeStyle(lineWidth: 0.53, lineCap: .round))
    }
}
