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

struct FeatherPage: View {
    var engine: GatewayEngine?
    var guide: (() -> Void)?
    var waiting = false
    let action: () -> Void

    var body: some View {
        GeometryReader { bounds in
            let height = bounds.size.height
            let space = min(1, max(0.55, height / 742))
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
                    VStack(spacing: 14) {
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
                .padding(.horizontal, 28).padding(.bottom, engine == nil ? 22 : 54)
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

/// One scene-local cover spans the storage check and the first list. A slow connection always
/// yields to the launch gate's existing progress, recovery and gateway-switching controls.
@MainActor @Observable final class FeatherArrival {
    let accountID: String
    private let engine: GatewayEngine
    private var waiting = true
    private weak var sessions: SessionsViewController?
    private(set) var cover: UIView?
    private var leaving = false
    private weak var movingMark: FeatherImage?

    init(account: GatewayAccount) {
        accountID = account.id
        engine = account.engine
    }

    private struct ArrivalPage: View {
        weak var arrival: FeatherArrival?

        var body: some View {
            if let arrival {
                FeatherPage(engine: arrival.engine, waiting: arrival.waiting, action: { [weak arrival] in arrival?.enter() })
                    .animation(InkBotMotion.swiftUI(.easeOut(duration: InkBotMotion.move), fades: true), value: arrival.waiting)
            }
        }
    }

    func begin(in window: UIWindow) {
        window.endEditing(true)
        let source = window.rootViewController?.viewIfLoaded.flatMap { FeatherTransition.mark(in: $0) }
        let overlay = UIHostingConfiguration { ArrivalPage(arrival: self) }.margins(.all, 0).makeContentView()
        cover = overlay
        overlay.frame = window.bounds
        overlay.autoresizingMask = [.flexibleHeight, .flexibleWidth]
        overlay.accessibilityViewIsModal = true
        overlay.alpha = 0
        window.addSubview(overlay)
        overlay.layoutIfNeeded()
        movingMark = FeatherTransition.glide(in: window, source: source, target: FeatherTransition.mark(in: overlay),
                               duration: 0.51, changes: { overlay.alpha = 1 }, completion: {})
    }

    func restoreLayers(in window: UIWindow) {
        if let cover { window.addSubview(cover) }
        if let movingMark { window.addSubview(movingMark) }
    }

    func reveal(over tabs: MainTabController) {
        tabs.select(.sessions)
        sessions = tabs.sessionsViewController
        cover?.isHidden = false
        waiting = false
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func enter() {
        guard !waiting, !leaving, let cover, let window = cover.window else { return }
        leaving = true
        window.layoutIfNeeded()
        movingMark = FeatherTransition.glide(in: window, source: FeatherTransition.mark(in: cover),
                               target: sessions?.arrivalAvatar, duration: 0.62, changes: {
            cover.alpha = 0
        }, completion: { [weak self] in
            self?.remove()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        })
    }

    func remove() {
        cover?.removeFromSuperview()
        cover = nil
        if !leaving { movingMark?.removeFromSuperview() }
    }
}
