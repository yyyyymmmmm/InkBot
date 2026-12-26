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
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 20

    var body: some View {
        if let plane = InkGlyph.image("paperplane.fill", size: min(23, side.rounded())) {
            Image(uiImage: plane).renderingMode(.template)
        } else {
            Image(systemName: "paperplane.fill")
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}

/// A decoration owned by exactly one bubble lift. Delivery state belongs to the session, even
/// when an acknowledgement beats the first frame or the lift is interrupted by another send.
@MainActor final class ComposerPlaneFlight {
    static let duration: CFTimeInterval = 0.31

    struct Pose {
        let center: CGPoint
        let scale: CGFloat
        let alpha: CGFloat
        let angle: CGFloat
    }

    /// A shallow bow toward the outside margin keeps the glyph away from the last line of text.
    /// Re-evaluate against the moving receipt, never against a guessed screen corner.
    static func pose(from origin: CGPoint, to target: CGPoint, elapsed: CFTimeInterval, width: CGFloat) -> Pose {
        let t = min(1, max(0, elapsed / duration))
        let u = CGFloat(1 - pow(1 - t, 1.6))
        let bow = min(dp(12), max(0, width - max(origin.x, target.x) - dp(12)))
        let center = CGPoint(x: origin.x + (target.x - origin.x) * u + sin(.pi * u) * bow,
                             y: origin.y + (target.y - origin.y) * u)
        return Pose(center: center, scale: 1 - 0.66 * u * u, alpha: min(1, (1 - t) * 4),
                    angle: (-30 - 19 * u) * .pi / 180)
    }

    private let origin: CGPoint
    private var lastTarget: CGPoint
    private let icon: UIImageView

    init?(origin: CGPoint?, target: CGPoint, above bubble: UIView) {
        guard let host = bubble.superview, let origin, !InkBotMotion.reduced,
              host.bounds.contains(origin), host.bounds.contains(target),
              target.y < origin.y - dp(16) else { return nil }
        self.origin = origin
        lastTarget = target
        let config = UIImage.SymbolConfiguration(pointSize: dp(19), weight: .semibold)
        let plane = InkGlyph.image("paperplane.fill", size: dp(23)) ?? UIImage(systemName: "paperplane.fill", withConfiguration: config)
        icon = UIImageView(image: plane)
        icon.accessibilityIdentifier = "composer.flight"
        icon.tintColor = ChatPalette.tint
        icon.isUserInteractionEnabled = false
        icon.accessibilityElementsHidden = true
        icon.contentMode = .scaleAspectFit
        icon.bounds.size = CGSize(width: dp(23), height: dp(23))
        host.insertSubview(icon, aboveSubview: bubble)
    }

    func render(target: CGPoint, elapsed: CFTimeInterval) {
        guard let host = icon.superview else { return }
        // A discontinuous jump (keyboard, rotation or a replaced row) is a cancellation,
        // not a reason to sweep the plane across the conversation or back onto Stop.
        guard elapsed < Self.duration, !InkBotMotion.reduced, host.bounds.contains(target),
              target.y < origin.y - dp(12), hypot(target.x - lastTarget.x, target.y - lastTarget.y) < dp(72)
        else { cancel(); return }
        lastTarget = target
        let pose = Self.pose(from: origin, to: target, elapsed: elapsed, width: host.bounds.width)
        icon.center = pose.center
        icon.transform = CGAffineTransform(rotationAngle: pose.angle).scaledBy(x: pose.scale, y: pose.scale)
        icon.alpha = pose.alpha
    }

    func cancel() { icon.removeFromSuperview() }
}
