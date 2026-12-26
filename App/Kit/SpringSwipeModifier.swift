// SwiftUI adapter for the same finger-space spring and action geometry as SpringRowPan.
// The live row stays mounted while its available width changes. Reuse and scroll cancel
// the interaction without dispatching a button.
import SwiftUI
import UIKit

/// A single source for the native accessibility actions and the interactive rail.
/// A List may resolve the style of a Button before Group(subviews:) can decorate
/// it, so keep the intent separate from the live Button view.
struct SwipeCommand {
    let title: String
    let icon: String
    let color: UIColor
    let role: ButtonRole?
    let id: String?
    let run: () -> Void

    init(_ title: String, _ icon: String, _ color: UIColor, role: ButtonRole? = nil,
         id: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.color = color
        self.role = role
        self.id = id
        self.run = action
    }
}

@resultBuilder enum SwipeCommands {
    static func buildExpression(_ action: SwipeCommand) -> [SwipeCommand] { [action] }
    static func buildBlock(_ parts: [SwipeCommand]...) -> [SwipeCommand] { parts.flatMap { $0 } }
    static func buildOptional(_ actions: [SwipeCommand]?) -> [SwipeCommand] { actions ?? [] }
}

extension View {
    /// The first action sits on the outside. A receipt is only for actions with a real
    /// undo operation, never for a button that opens a confirmation or starts a request.
    func springSwipeActions(
        edge: HorizontalEdge = .trailing,
        receipt: String? = nil,
        @SwipeCommands actions: () -> [SwipeCommand]
    ) -> some View {
        modifier(SpringSwipeModifier(edge: edge, receipt: receipt, actions: actions()))
    }

    /// Keep ForEach.onDelete in edit mode, including multi-selection and keyboard commands.
    func springDelete(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        modifier(SpringDelete(enabled: enabled, action: action))
    }
}

private struct SpringDelete: ViewModifier {
    @Environment(\.editMode) private var editMode
    let enabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled && editMode?.wrappedValue.isEditing != true {
            content.deleteDisabled(true).springSwipeActions {
                SwipeCommand(String(localized: "Delete"), "trash", InkBotPalette.actionRed, role: .destructive, action: action)
            }
        } else {
            content.deleteDisabled(!enabled)
        }
    }
}

private struct SpringSwipeModifier: ViewModifier {
    let edge: HorizontalEdge
    let receipt: String?
    let actions: [SwipeCommand]
    @Environment(\.layoutDirection) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.editMode) private var editMode

    @ViewBuilder func body(content: Content) -> some View {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let right: HorizontalEdge = layout == .leftToRight ? .trailing : .leading
        if actions.isEmpty {
            content
        } else if !SwipeMotion.enabled || reduced || voiceOver || typeSize.isAccessibilitySize || editMode?.wrappedValue.isEditing == true {
            content.swipeActions(edge: phone ? right : edge, allowsFullSwipe: false) {
                ForEach(actions.indices, id: \.self) { index in
                    let command = actions[index]
                    Button(role: command.role) { command.run() } label: {
                        Label(command.title, systemImage: command.icon)
                    }
                    .tint(Color(uiColor: command.color))
                    .accessibilityLabel(command.title)
                    .accessibilityIdentifier(command.id ?? command.title)
                }
            }
        } else {
            SwipeSurface(buttons: actions, right: right, receipt: receipt, row: content)
        }
    }
}

private struct SwipeSurface<Row: View>: View {
    let buttons: [SwipeCommand]
    let right: HorizontalEdge
    let receipt: String?
    let row: Row
    @State private var player = SwipePlayer()
    @State private var owner = SwipeOwner()
    @State private var width: CGFloat = 0

    private var stop: CGFloat { SwipeMotion.width(buttons.count, in: width) }
    private var rightEdges: Edge.Set { right == .trailing ? .trailing : .leading }
    private var rightAlignment: Alignment { right == .trailing ? .trailing : .leading }

    var body: some View {
        let frame = player.frame
        let distance = frame.distance(stop: stop)
        let lift = CGFloat(frame.lift)
        let compact = SwipeMotion.gate(frame.travel, 0, SwipeMotion.open)
        let strain = SwipeMotion.unit((frame.travel - SwipeMotion.open) / SwipeMotion.limit)
        let compression: Double = 1 - 0.065 * compact - 0.115 * strain
        let scale = CGFloat(compression * (1 - 0.017 * frame.touch))
        SwipeFaceLayout(reserved: max(0, distance), inset: 8 * lift, scale: scale, right: right) {
            row
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .scaleEffect(scale, anchor: right == .trailing ? .leading : .trailing)
        }
        .mask {
            Rectangle().padding(rightEdges, max(0, distance))
        }
        .background {
            if lift > 0 {
                let plate = RoundedRectangle(cornerRadius: 26, style: .continuous)
                plate.fill(Color.inkBotGroupedCard)
                    .overlay(plate.strokeBorder(Color.inkBotLabel.opacity(0.06), lineWidth: 0.6))
                    .shadow(color: Color.black.opacity(0.105 * lift), radius: 7, y: 3 * lift)
                    .padding(rightEdges, max(0, distance + lift * 10))
                    .padding(.vertical, CGFloat(frame.touch))
                    .opacity(lift)
            }
        }
        .offset(x: max(0, -distance))
        .allowsHitTesting(!player.isOpen)
        .accessibilityHidden(player.isOpen)
        .background(SwipeAnchor(owner: owner))
        .overlay(alignment: rightAlignment) {
            if player.isOpen {
                ZStack(alignment: rightAlignment) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { player.settle(false) }
                        .padding(rightEdges, max(0, distance))
                    rail(frame)
                }
            }
        }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { size in
            if width != size && player.isOpen { cancel() }
            width = size
        }
        .gesture(RowDrag(open: player.isOpen, move: drag))
        .onChange(of: buttons.count) { _, _ in cancel() }
        .onDisappear { cancel() }
    }

    @ViewBuilder private func rail(_ frame: SwipeMotion.Frame) -> some View {
        let pills = frame.pills(count: buttons.count, stop: stop)
        ForEach(pills.indices, id: \.self) { index in
            let pill = pills[index]
            if pill.width > 0 {
                let command = buttons[index]
                Button(role: command.role) {
                    activate(index, pill: pill) { command.run() }
                } label: {
                    Label(SwipeTitle.short(command.title), systemImage: command.icon)
                        .labelStyle(SwipePillLabel(pill: pill))
                }
                .buttonStyle(SwipePillFace(pill: pill))
                .tint(Color(uiColor: command.color))
                .frame(width: CGFloat(pill.width), height: 46)
                .contentShape(Rectangle())
                .opacity(pill.alpha)
                .allowsHitTesting(pill.width >= 44)
                .accessibilityHidden(pill.width < 44)
                .accessibilityLabel(command.title)
                .accessibilityIdentifier(command.id ?? command.title)
                .offset(x: -CGFloat(pill.offset))
            }
        }
    }

    private func drag(_ state: UIGestureRecognizer.State, _ delta: CGFloat, _ velocity: CGFloat) {
        guard stop > 0 else { return }
        if state == .began {
            owner.claim(owner.anchor) { [weak player, weak owner] animated in
                if animated { player?.settle(false) }
                else {
                    owner?.release()
                    player?.reset()
                }
            }
            player.didClose = { [weak owner] in owner?.release() }
            player.begin(stop: stop)
        }
        guard SwipeOwner.current === owner else { return }
        switch state {
        case .began, .changed, .ended:
            player.drag(delta, velocity: velocity, ended: state == .ended)
        default:
            player.settle(player.frame.travel > SwipeMotion.open / 2)
        }
    }

    private func cancel() {
        owner.release()
        player.reset()
    }

    private func activate(_ index: Int, pill: SwipeMotion.Pill, invoke: () -> Void) {
        guard player.isOpen, SwipeOwner.current === owner else { return }
        owner.release()
        if index == 0, let receipt, let anchor = owner.anchor {
            let height = CGFloat(pill.height(0))
            let box = CGRect(x: anchor.bounds.maxX - CGFloat(pill.offset + pill.width),
                             y: anchor.bounds.midY - height / 2, width: CGFloat(pill.width), height: height)
            SwipeReceipt.perform(from: anchor, title: receipt, color: buttons[index].color, buttonFrame: box,
                                 index: index, count: buttons.count) {
                invoke()
                player.reset()
            }
        } else {
            player.settle(false)
            invoke()
        }
    }
}

/// Measure at the original width so a two-line message never pushes the next
/// row down during a drag. Place only the visible content in the narrower slot.
private struct SwipeFaceLayout: Layout {
    let reserved: CGFloat
    let inset: CGFloat
    let scale: CGFloat
    let right: HorizontalEdge

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let space = max(0, bounds.width - reserved - inset * 3)
        let origin = CGPoint(x: right == .trailing ? bounds.minX + inset : bounds.maxX - inset, y: bounds.midY)
        subviews.first?.place(at: origin, anchor: right == .trailing ? .leading : .trailing,
                              proposal: ProposedViewSize(width: space / scale, height: bounds.height))
    }
}

private struct SwipePillFace: ButtonStyle {
    let pill: SwipeMotion.Pill

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed ? 1.0 : 0.0
        let size = CGFloat(pill.width * (1 - 0.092 * down))
        let depth = pill.depth * (1 - 0.77 * down)
        let shape = Capsule(style: .continuous)
        let sheen = LinearGradient(colors: [.clear, .white.opacity(0.27 * pill.highlight), .clear],
                                   startPoint: UnitPoint(x: pill.sweep - 0.20, y: 0.38),
                                   endPoint: UnitPoint(x: pill.sweep + 0.18, y: 0.62))
        let rim = LinearGradient(colors: [.white.opacity(0.56), .white.opacity(0.04), .black.opacity(0.08)],
                                 startPoint: .top, endPoint: .bottom)
        let gradient = LinearGradient(colors: [.white.opacity(0.18), .clear, .black.opacity(0.08)],
                                      startPoint: .top, endPoint: .bottom)
        let press = Animation.spring(response: 0.21, dampingFraction: 0.78)
        let release = Animation.spring(response: 0.24, dampingFraction: 0.68)
        configuration.label
            .font(Font.inkBot(.footnote, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.72)
            .foregroundStyle(.white)
            .scaleEffect(1 - 0.066 * down)
            .frame(width: size, height: CGFloat(pill.height(down)))
            .background(shape.fill(.tint).overlay(shape.fill(gradient)).overlay(shape.fill(sheen)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(rim, lineWidth: 0.85))
            .shadow(color: .black.opacity(0.12), radius: 5 * depth, y: 3.8 * depth)
            .animation(InkBotMotion.reduced ? nil : configuration.isPressed ? press : release,
                       value: configuration.isPressed)
            .frame(width: CGFloat(pill.width), height: 46)
            .contentShape(Rectangle())
    }
}

private struct SwipePillLabel: LabelStyle {
    let pill: SwipeMotion.Pill

    func makeBody(configuration: Configuration) -> some View {
        SwipeTitleLayout(progress: CGFloat(pill.reveal)) {
            configuration.icon
                .rotationEffect(.degrees((pill.inner ? -14 : 12) * (1 - pill.icon)))
                .scaleEffect(0.52 + 0.48 * pill.icon)
                .opacity(pill.icon)
            configuration.title
                .scaleEffect(0.85 + 0.15 * pill.text, anchor: .trailing)
                .offset(y: 3.5 * (1 - pill.text))
                .opacity(pill.text)
        }
    }
}

/// Center the disk's icon before introducing the measured localized title.
private struct SwipeTitleLayout: Layout {
    let progress: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 80, height: 46))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let title = min(subviews[1].sizeThatFits(.unspecified).width, max(0, bounds.width - 31))
        let x = bounds.midX - (title + 4.5) * progress / 2
        subviews[0].place(at: CGPoint(x: x, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: 15, height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.midX + 9.75, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: title, height: bounds.height))
    }
}

// Use actual bounds even when a SwiftUI host contains several rows.
private struct SwipeAnchor: UIViewRepresentable {
    let owner: SwipeOwner

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        owner.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { owner.anchor = view }
}

private struct RowDrag: UIGestureRecognizerRepresentable {
    let open: Bool
    let move: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var leftward = false

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let window = pan.view?.window else { return false }
            let velocity = pan.velocity(in: window)
            // Translation may still be zero on .began. Remember the initial velocity
            // so a closed row absorbs a right drag without opening or selecting.
            leftward = velocity.x < 0
            let x = pan.location(in: window).x - pan.translation(in: window).x
            return x > 20 && x < window.bounds.width - 20 && abs(velocity.x) > 1.3 * abs(velocity.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard open || context.coordinator.leftward else { return }
        let window = recognizer.view?.window
        move(recognizer.state, -recognizer.translation(in: window).x, -recognizer.velocity(in: window).x)
    }
}
