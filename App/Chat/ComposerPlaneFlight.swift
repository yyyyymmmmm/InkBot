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
    @State private var flight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduced

    static func launch(from origin: CGPoint, in parent: UIViewController) {
        guard !InkBotMotion.reduced, parent.traitCollection.userInterfaceIdiom == .phone else { return }
        let host = UIHostingController(rootView: ComposerPlaneFlight())
        host.safeAreaRegions = []
        parent.addChild(host)
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.accessibilityElementsHidden = true
        host.view.bounds.size = CGSize(width: 160, height: 380)
        host.view.center = origin
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        Task { @MainActor [weak host] in
            try? await Task.sleep(for: .seconds(0.85))
            host?.willMove(toParent: nil)
            host?.view.removeFromSuperview()
            host?.removeFromParent()
        }
    }

    var body: some View {
        ZStack {
            LaunchRipple(progress: flight)
            FlightTrail(progress: flight)
            PlaneGlyph()
                .foregroundStyle(Color(uiColor: ChatPalette.tintText))
                .shadow(color: Color(uiColor: ChatPalette.tint).opacity(0.92), radius: 6)
                .offset(x: -1, y: 1)
                .modifier(PlaneFlight(progress: flight))
        }
        .frame(width: 36, height: 36)
        // Keep the full arc visible beside the trailing screen edge.
        .rotationEffect(.degrees(-22))
        .opacity(reduced ? 0 : 1)
        .task {
            await Task.yield()
            guard !Task.isCancelled, !reduced else { return }
            InkBotMotion.withAnimation(.timingCurve(0.32, 0.04, 0.24, 1, duration: 0.72)) { flight = 1 }
        }
    }
}

nonisolated private enum FlightPath {
    static let control = CGPoint(x: 40, y: -46)
    static let end = CGPoint(x: 52, y: -158)

    static func point(_ t: CGFloat) -> CGPoint {
        let a = 2 * (1 - t) * t
        let b = t * t
        return CGPoint(x: a * control.x + b * end.x, y: a * control.y + b * end.y)
    }

    static func heading(_ t: CGFloat) -> CGFloat {
        let dx = 2 * (1 - t) * control.x + 2 * t * (end.x - control.x)
        let dy = 2 * (1 - t) * control.y + 2 * t * (end.y - control.y)
        return atan2(dy, dx)
    }
}

private struct PlaneFlight: ViewModifier, Animatable {
    nonisolated var progress: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1)
        let point = FlightPath.point(p)
        let turn = FlightPath.heading(p) + .pi / 4
        let lift = 1 + 0.2 * sin(p * .pi) - 0.38 * p
        let fade: CGFloat = p <= 0.001 ? 0 : (p < 0.6 ? 1 : max(0, 1 - (p - 0.6) / 0.4))
        return content
            .rotationEffect(.radians(Double(turn)))
            .scaleEffect(lift)
            .offset(x: point.x, y: point.y)
            .opacity(Double(fade))
    }
}

nonisolated private struct TrailShape: Shape {
    func path(in rect: CGRect) -> Path {
        let origin = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: origin)
        path.addQuadCurve(
            to: CGPoint(x: origin.x + FlightPath.end.x, y: origin.y + FlightPath.end.y),
            control: CGPoint(x: origin.x + FlightPath.control.x, y: origin.y + FlightPath.control.y)
        )
        return path
    }
}

private struct FlightTrail: View, Animatable {
    nonisolated var progress: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = min(max(progress, 0), 1)
        let head = max(0, p - 0.07)
        let tail = max(0, p - 0.46)
        let alpha: CGFloat = p <= 0.001 ? 0 : min(1, (1 - p) * 2.4)
        return TrailShape()
            .trim(from: tail, to: head)
            .stroke(
                Color(uiColor: ChatPalette.tint).opacity(0.80),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.5, 5])
            )
            .opacity(Double(alpha))
            .allowsHitTesting(false)
    }
}

private struct LaunchRipple: View, Animatable {
    nonisolated var progress: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = min(max(progress, 0), 1)
        let alpha: CGFloat = p <= 0.001 ? 0 : (1 - p) * 0.55
        return Circle()
            .stroke(Color(uiColor: ChatPalette.tint), lineWidth: 1.2)
            .scaleEffect(1 + 0.85 * p)
            .opacity(Double(alpha))
            .allowsHitTesting(false)
    }
}
