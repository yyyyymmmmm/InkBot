// The Bots tab's cells, drawn in SwiftUI inside UIKit list cells (UIHostingConfiguration). Metrics: spec 06 §6.

import SwiftUI

extension ListWork {
    @MainActor var ink: Color {
        switch self {
        case .failure: .inkBotRed
        case .waiting, .delivery: .inkBotOrange
        case .running, .waking: .inkBotTintText
        }
    }

    var symbol: String {
        switch self {
        case .waiting(.reply): "questionmark.bubble"
        case .waiting, .failure: "exclamationmark.circle"
        case .delivery: "clock"
        case .running, .waking: "circle.dotted"
        }
    }
}

/// One animation per working row. The ring stops on detachment and under Reduce Motion.
struct ListWorkMark: View {
    let state: ListWork
    var size: CGFloat = dp(12)

    var body: some View {
        Group {
            if state.moving {
                StatusWorkingRing(size: size, lineWidth: max(dp(1.5), size * 0.14))
            } else {
                Image(systemName: state.symbol)
                    .font(Font.inkBotSystem(size: size, weight: .medium))
                    .foregroundStyle(state.ink)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Shares the same baseline and inset on both phone lists. The badge is an
/// overlay, so receiving a new turn never moves the avatar or the preview.
struct AvatarWorkBubble: View {
    let face: CGFloat
    @Environment(\.layoutDirection) private var direction
    @Environment(\.inkBotBadgeRing) private var ring

    static func size(for face: CGFloat) -> CGSize {
        let height = min(19, max(12, (face * 0.37).rounded()))
        return CGSize(width: (height * 1.8).rounded(), height: height)
    }

    var body: some View {
        let size = Self.size(for: face)
        let dot = size.height * 0.36
        WorkingBadgeDotsView(dot: dot, gap: dot * 0.32, bubble: true)
            .frame(width: size.width, height: size.height)
            .background(Color.inkBotGroupedCard, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.inkBotStroke, lineWidth: 0.5))
            .background(Capsule().fill(ring ?? Color.inkBotPage).padding(-2))
            .offset(x: direction == .rightToLeft ? -4 : 4, y: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A bot's head with its status badge (bottom-right, 2 pt outside, ringed in the page colour; spec 06 §6.1).
struct BotAvatar: View {
    @Environment(\.inkBotBadgeRing) private var ring
    var bot: Bot
    var size: CGFloat
    /// [all-gateways] Optional gateway account id scoping photo & mood lookups when rendering bots from multiple gateways.
    var accountId: String? = nil
    /// A tile has no subtitle. Its one mark belongs on the face, including the Mac rail.
    var focus: ListWork.Focus? = nil
    // Retain the existing tile and rail initializer labels across the two layouts.
    var tile = false
    var faceArc = false
    /// Only an isolated face (the Mac rail) needs its own unread dot. A row or tile marks the name instead.
    var presence = false
    private var work: ListWork? { ListWork.agent(bot, focus: focus) }

    var body: some View {
        let state = work
        let badge = Self.badgeSize(size)
        HeadImage(raw: bot.head, profile: bot.id, accountId: accountId, size: size)
            .modifier(BadgeCutout(spot: DeviceWord.isMac ? badgeSpot : nil))
            .overlay(alignment: .bottomTrailing) {
                if let state {
                    if state == .running, BotRowMetrics.phone {
                        AvatarWorkBubble(face: size)
                    } else if state == .running, BotList.rowBadge(bot) == .computer {
                        ComputerBadge(height: badge).offset(x: dp(2), y: 2)
                    } else {
                        ListWorkMark(state: state, size: badge - dp(2))
                            .frame(width: badge, height: badge)
                            .background(Circle().fill(ring ?? Color.inkBotPage).padding(-dp(2)))
                            .offset(x: dp(2), y: 2)
                    }
                } else if presence, bot.unread {
                    PresenceDot(height: Self.presenceSize(size)).offset(x: 1, y: 1)
                }
            }
            .environment(\.inkBotBadgeRing, DeviceWord.isMac ? Color.clear : ring)
    }

    private var badgeSpot: BadgeSpot? {
        if work != nil { return BadgeSpot(side: Self.badgeSize(size), x: dp(2), y: 2) }
        return presence && bot.unread ? BadgeSpot(side: Self.presenceSize(size), x: 1, y: 1) : nil
    }

    /// `clamp(14, 0.36 × head, 22)`: 20 pt on a 56 pt head.
    static func badgeSize(_ size: CGFloat) -> CGFloat { (min(22, max(14, size * 0.36))).rounded() }

    /// `clamp(8, 0.24 × head, 16)`: 12 pt on a 50 pt head.
    static func presenceSize(_ size: CGFloat) -> CGFloat { (min(16, max(8, size * 0.24))).rounded() }
}

/// [heads] Unread: a small round dot on the face's corner (the dot-matrix head's presence badge), white on a dark
/// page and black on a light one, with the other badges' 2 pt page-colour ring. Rows and tiles draw their own mark instead.
struct PresenceDot: View {
    var height: CGFloat
    @Environment(\.inkBotBadgeRing) private var ring
    var body: some View {
        Circle()
            .fill(Color.inkBotLabel)
            .frame(width: height, height: height)
            .background(Circle().fill(ring ?? Color.inkBotPage).padding(-dp(2)))
            .accessibilityHidden(true)
    }
}

/// Working: a tint circle with three white dots and a 2 pt page-colour ring (`bot-avatar.css`; spec 06 §6.1: 20 pt on
/// a 56 pt head, not the 32 pt capsule round 2 found). The dots brighten in turn, as the chat's typing dots do (0.2 s
/// apart, every 1.2 s, on the same clock); they stood still, so a working bot read as stuck (owner, 2026-10-28; the web
/// pulses them, `bot-avatar.css:17`). Still under Reduce Motion: typing dots aren't decoration.
struct WorkingBadge: View {
    var height: CGFloat
    @Environment(\.inkBotBadgeRing) private var ring
    var body: some View {
        let dot = max(2, (height * 0.15).rounded())
        let gap = max(1, (height * 0.1).rounded())
        // Keep the pure SwiftUI Circle as the layout root and draw the UIKit dot layers in an overlay: a direct
        // UIViewRepresentable exports a zero firstTextBaseline, which pushes trailing HStacks down inside baseline-
        // aligned rows such as SessionTitleLine.
        Circle()
            .fill(Color.inkBotTintFill)
            .frame(width: height, height: height)
            .overlay {
                if InkBotMotion.reduced {
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.inkBotOnTintFill).frame(width: dot, height: dot) }
                    }
                } else {
                    WorkingBadgeDotsView(dot: dot, gap: gap)
                }
            }
            .background(Circle().fill(ring ?? Color.inkBotPage).padding(-dp(2)))
            .accessibilityHidden(true)
    }

    /// The chat's typing wave (`ChatWaitingCell.animate`): 30 % → 100 % over the first quarter, back by half, then rest.
    static func wave(_ time: TimeInterval) -> Double {
        let t = (time.truncatingRemainder(dividingBy: 1.2) + 1.2).truncatingRemainder(dividingBy: 1.2) / 1.2
        guard t < 0.5 else { return 0.3 }
        let half = t < 0.25 ? t / 0.25 : 1 - (t - 0.25) / 0.25
        return 0.3 + 0.7 * (0.5 - cos(half * .pi) / 2)
    }
}

/// [perf] GPU-driven `CAKeyframeAnimation` opacity wave for `WorkingBadge`'s 3 dots, replacing a 30 FPS SwiftUI
/// `TimelineView` so active bots burn ~0% MainActor CPU across sidebar, rail, and list rows.
private struct WorkingBadgeDotsView: UIViewRepresentable {
    var dot: CGFloat
    var gap: CGFloat

    var bubble = false
    func makeUIView(context: Context) -> WorkingDotsLayerView { WorkingDotsLayerView(dot: dot, gap: gap, bubble: bubble) }
    func updateUIView(_ view: WorkingDotsLayerView, context: Context) { view.update(dot: dot, gap: gap) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WorkingDotsLayerView, context: Context) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: dot * 3 + gap * 2, height: dot))
    }
}

/// Shared typing wave for the agent badge and a restored turn awaiting its first row.
final class WorkingDotsLayerView: UIView {
    private var dot: CGFloat
    private var gap: CGFloat
    private let dotLayers = [CALayer(), CALayer(), CALayer()]
    private var animationObservers: [NSObjectProtocol] = []
    private let bubble: Bool
    private let chatWave: Bool

    private let ink: UIColor

    init(dot: CGFloat, gap: CGFloat, ink: UIColor = InkBotPalette.onTintFill, bubble: Bool = false, chatWave: Bool = false) {
        self.chatWave = chatWave
        self.bubble = bubble || chatWave
        self.ink = ink
        self.dot = dot
        self.gap = gap
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        for d in dotLayers {
            d.opacity = 0.3
            layer.addSublayer(d)
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self]) { (v: WorkingDotsLayerView, _) in
            v.applyColor()
        }
        let notifications = [AppVisibility.didChange, InkBotAccessibility.didChange, PowerState.changed,
                             UIAccessibility.reduceMotionStatusDidChangeNotification]
        animationObservers = notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncAnimation() }
            }
        }
        applyColor()
    }

    isolated deinit {
        for token in animationObservers { NotificationCenter.default.removeObserver(token) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(dot: CGFloat, gap: CGFloat) {
        guard self.dot != dot || self.gap != gap else { return }
        self.dot = dot
        self.gap = gap
        setNeedsLayout()
    }

    private func applyColor() {
        for (i, d) in dotLayers.enumerated() {
            let color = bubble ? InkBotPalette.workDots[i] : ink
            d.backgroundColor = color.resolvedColor(with: traitCollection).cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let totalW = dot * 3 + gap * 2
        let startX = (bounds.width - totalW) * 0.5
        let y = (bounds.height - dot) * 0.5
        let r = dot * 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, d) in dotLayers.enumerated() {
            d.frame = CGRect(x: startX + CGFloat(i) * (dot + gap), y: y, width: dot, height: dot)
            d.cornerRadius = r
        }
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncAnimation()
    }

    private func syncAnimation() {
        guard window != nil, !InkBotMotion.reduced, AppVisibility.shared.isVisible,
              (chatWave ? !AppVisibility.shared.isOccludedOrAway : (!bubble || !InkBotMotion.decorativeStill)) else {
            for d in dotLayers { d.removeAnimation(forKey: "wave"); d.opacity = bubble ? 1 : 0.65 }
            return
        }
        let now = CACurrentMediaTime()
        let duration: CFTimeInterval = bubble && !chatWave ? 2.05 : 1.2
        let stagger: CFTimeInterval = chatWave ? 0.15 : (bubble ? 0.13 : 0.2)
        let cycle = now.truncatingRemainder(dividingBy: duration)
        let ease = CAMediaTimingFunction(name: .easeInEaseOut)
        for (i, d) in dotLayers.enumerated() {
            guard d.animation(forKey: "wave") == nil else { continue }
            d.opacity = bubble ? 1 : 0.3
            let anim = CAKeyframeAnimation(keyPath: bubble ? "transform.translation.y" : "opacity") // motion-ok: syncAnimation guards reduced motion
            if chatWave {
                // Rise for 320 ms, settle by 700 ms. The last dot rests for 200 ms.
                anim.values = [0, -4, 0, 0]
                anim.keyTimes = [0, NSNumber(value: 0.32 / duration), NSNumber(value: 0.70 / duration), 1]
            } else if bubble {
                anim.values = [0, -1.8, 0, 0]
                anim.keyTimes = [0.0, 0.095, 0.21, 1.0]
            } else {
                anim.values = [0.3, 1.0, 0.3, 0.3]
                anim.keyTimes = [0.0, 0.25, 0.5, 1.0]
            }
            anim.timingFunctions = [ease, ease, CAMediaTimingFunction(name: .linear)]
            anim.duration = duration
            anim.repeatCount = .infinity
            anim.beginTime = now - cycle + Double(i) * stagger - duration
            anim.preferredFrameRateRange = InkBotMotion.pulseFrameRate
            d.add(anim, forKey: "wave")
        }
    }
}

/// [presence] Using its computer: a tint circle with a white display and the working badge's 2 pt page-colour ring
/// (R:src/ui-kit/bot-avatar.tsx:14-29; spec 3x-presence §4.2).
struct ComputerBadge: View {
    var height: CGFloat
    @Environment(\.inkBotBadgeRing) private var ring
    var body: some View {
        Image(systemName: "display")
            .font(Font.inkBotSystem(size: height * 0.5, weight: .bold))
            .foregroundStyle(Color.inkBotOnTintFill)   // [paper-ink] the tint's own ink: white on blue, dark on Paper's ivory
            .frame(width: height, height: height)
            .background(Circle().fill(Color.inkBotTintFill))
            .background(Circle().fill(ring ?? Color.inkBotPage).padding(-dp(2)))
            .accessibilityHidden(true)
    }
}

/// [mac-polish-1209] A face badge's circle: its side and its offset from the face's bottom-trailing corner.
struct BadgeSpot: Equatable {
    var side: CGFloat
    var x: CGFloat
    var y: CGFloat
}

/// [mac-polish-1209] Cuts a badge's ring out of the face under it (a reverse mask), so whatever is behind the face
/// shows round the badge: the badges' own rings were painted in one fixed colour and read as stickers on a chosen or
/// hovered Mac row. The ring is a whole point wide. No spot: the face as it is.
struct BadgeCutout: ViewModifier {
    var spot: BadgeSpot?
    func body(content: Content) -> some View {
        if let spot {
            let ring = MacIdiom.pt(2)
            content.mask {
                Rectangle()
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .frame(width: spot.side + 2 * ring, height: spot.side + 2 * ring)
                            .offset(x: spot.x + ring, y: spot.y + ring)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
        } else {
            content
        }
    }
}

private struct BadgeRingKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    /// What a face's badges (the unread dot, working dots, attention, computer) are ringed in: the page by default
    /// (nil). [mac] Mac polish #55: the Mac's sidebar gives its panel's, where a page-white ring showed on the iOS look's
    /// grey panel as a halo round every unread dot.
    var inkBotBadgeRing: Color? {
        get { self[BadgeRingKey.self] }
        set { self[BadgeRingKey.self] = newValue }
    }
}

/// The row's ⋯ menu actions (M1: open and mark read; the rest needs gateway writes that come later).
struct BotRowActions {
    var open: () -> Void
    var markRead: () -> Void
    var focus: ListWork.Focus? = nil
    var showActivity: (() -> Void)? = nil
    /// [a11y] Named actions on the row (a pinned bot's Move Earlier / Move Later at accessibility sizes).
    var moves: [BotAccessibilityAction] = []
}

/// [a11y] A named accessibility action: what a drag does, for VoiceOver and Switch Control.
struct BotAccessibilityAction {
    var name: String
    var run: () -> Void
}

extension View {
    func botAccessibilityActions(_ actions: [BotAccessibilityAction]) -> some View {
        accessibilityActions {
            ForEach(actions.indices, id: \.self) { index in
                Button(actions[index].name, action: actions[index].run)
            }
        }
    }
}

/// Keep the avatar column, group chats, loading rows and nested-chat guides on the same axis.
@MainActor enum BotRowMetrics {
    static var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private static var macFactor: CGFloat { DeviceWord.isMac ? MacGlyph.chromeScale : 1 }
    static var face: CGFloat {
        if phone { return InkBotListStyle.compact ? InkBotListStyle.avatar : 44 }
        return (Density.ios(44, 34) * macFactor).rounded()
    }
    static var slot: CGFloat { phone ? max(face, InkBotListStyle.slot) : face }
    static var gap: CGFloat { phone ? InkBotListStyle.gap : Density.ios(12, 10) }
    static var textGap: CGFloat { phone ? InkBotListStyle.textGap : (Density.compact ? dp(1) : dp(4)) }
    static var leading: CGFloat { ListGutter.side }
    static var padV: CGFloat { phone ? InkBotListStyle.verticalInset : Density.ios(10, 6) }
    static var minHeight: CGFloat { phone ? InkBotListStyle.minimumHeight : (Density.ios(74, 50) * macFactor).rounded() }
    static var title: Font.TextStyle {
        if phone { return InkBotListStyle.compact ? .subheadline : .body }
        return Density.compact ? .callout : .body
    }
    static var detail: Font.TextStyle {
        (phone ? InkBotListStyle.compact : Density.compact) ? .footnote : .subheadline
    }

    static func weight(unread: Bool) -> Font.Weight {
        if DeviceWord.isMac { return unread ? .medium : .regular }
        return phone && !unread ? .medium : .semibold
    }
}

extension View {
    @ViewBuilder func rosterColumn() -> some View {
        if BotRowMetrics.phone { inkBotColumn() }
        else { padding(.horizontal, BotRowMetrics.leading) }
    }
}

struct BotRowView: View {
    var bot: Bot
    var time: String
    var actions: BotRowActions
    /// Muted on this iPhone: a bell.slash beside the pin (parity §3).
    var muted = false
    /// [all-gateways] Optional gateway account id for multi-gateway avatar/mood scoping.
    var accountId: String? = nil
    /// [all-gateways] Optional qualifier for global sections and names shared across gateways.
    var gatewayTag: String? = nil
    var isCurrent = false
    var gatewayState: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var rawPreviewLine: CGFloat = 20
    @ScaledMetric(relativeTo: .footnote) private var rawGlyph: CGFloat = dp(13)
    private var previewLine: CGFloat { DeviceWord.isMac ? (rawPreviewLine * MacGlyph.chromeScale).rounded() : rawPreviewLine }
    private var glyph: CGFloat { DeviceWord.isMac ? MacGlyph.accessorySize : rawGlyph }

    private var large: Bool { typeSize.isAccessibilitySize }
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var phoneRow: Bool { isPhone && !large }
    private var nameWeight: Font.Weight { BotRowMetrics.weight(unread: bot.unread || (DeviceWord.isMac && bot.isWorking)) }
    /// The live mute, so VoiceOver reads a timed one's end ("Muted until 6:30 PM").
    private var muteForVoiceOver: BotMute? { muted ? BotMuteCenter.shared.mute(of: bot.id) : nil }

    var body: some View {
        if Theme.isDesktop && !large && !phoneRow { desktopBody } else { iosBody }
    }

    @ViewBuilder private var currentBadge: some View {
        if isCurrent {
            if isPhone {
                // Selection belongs to the identity even when the activity button opens a different chat.
                Image(systemName: "checkmark")
                    .font(Font.inkBot(.footnote, weight: .semibold))
                    .foregroundStyle(Color.inkBotTintText)
                    .fixedSize()
                    .accessibilityHidden(true) // The row announces "Current" as its value.
            } else {
                Text(String(localized: "Current"))
                    .font(Font.inkBot(.caption2, weight: .medium))
                    .foregroundStyle(Color.inkBotTintText)
                    .padding(.horizontal, dp(6)).padding(.vertical, dp(2))
                    .background(Color.inkBotTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// Preserve both ends of long names. Keep the gateway separate so a long name cannot push it off screen.
    @ViewBuilder private func identity(_ style: Font.TextStyle) -> some View {
        let name = Text(bot.name)
            .font(Font.inkBot(style, weight: nameWeight))
            .foregroundStyle(Color.inkBotLabel)
            .lineLimit(large ? nil : 1)
            .truncationMode(.middle)
        if let gatewayTag, !gatewayTag.isEmpty {
            let gateway = Text(gatewayTag)
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color.inkBotLabel2)
                .lineLimit(large ? nil : 1)
                .truncationMode(.middle)
            if large {
                VStack(alignment: .leading, spacing: dp(2)) { name; gateway }
            } else if phoneRow {
                // Never squeeze the gateway to a single character alongside a long name or status.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: InkBotSpace.s4) {
                        name
                        Text("·").foregroundStyle(Color.inkBotLabel2)
                        gateway
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: InkBotSpace.s2) { name; gateway }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: dp(4)) {
                    name
                    Text("·").foregroundStyle(Color.inkBotLabel2)
                    // Both labels can yield space in a narrow pane, even at the largest Mac UI scale.
                    gateway.frame(maxWidth: InkBotFont.scaled(96), alignment: .leading)
                }
            }
        } else {
            name
        }
    }

    /// [desktoplook2] The desktop roster's row (phone-ui-desktop.css:193-203, 272-276): a 32 pt face, the name and its
    /// time on one line, one line of preview, 60 pt tall. No separators (the list hides them in the look); the press is
    /// the list's inset box. At the accessibility sizes the iOS row is kept (it grows).
    private var desktopBody: some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: DesktopRows.gap) {
                HeadImage(raw: bot.head, profile: bot.id, accountId: accountId, size: DesktopRows.face)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                        HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                            identity(DesktopRows.titleStyle)
                            currentBadge
                            if bot.hidden {
                                Image(systemName: "eye.slash").font(Font.inkBot(.caption2)).foregroundStyle(Color.inkBotLabel2)
                            }
                        }
                        Spacer(minLength: 0)
                        Text(time)
                            .font(Font.inkBot(.caption2))
                            .monospacedDigit()
                            .foregroundStyle(BotList.showsUnread(bot) ? Color.inkBotTintText : Color.inkBotLabel2)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    let line = expandedDetail
                    HStack(alignment: .center, spacing: dp(6)) {
                        if let work { ListWorkMark(state: work) }
                        previewText(line, in: DesktopRows.previewStyle)
                            .font(Font.inkBot(DesktopRows.previewStyle))
                            .foregroundStyle(detailInk(line.tone))
                            .lineLimit(bot.step != nil && BotList.rowStatus(bot) == .working ? 1 : DesktopRows.previewLines)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if muted { Image(systemName: "bell.slash.fill").font(Font.inkBot(.caption2)).foregroundStyle(Color.inkBotLabel2).accessibilityHidden(true) }
                        if bot.pinned { Image(systemName: "pin.fill").font(Font.inkBot(.caption2)).foregroundStyle(Color.inkBotLabel2) }
                        if BotList.showsUnread(bot) { Circle().fill(muted ? Color.inkBotLabel3 : Color.inkBotTint).frame(width: dp(8), height: dp(8)) }
                    }
                }
            }
            .padding(.vertical, DesktopRows.padV)
            .padding(.horizontal, DesktopRows.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rowLabel)
            .accessibilityValue(isCurrent ? String(localized: "Current") : "")
            .accessibilityAddTraits(.isButton)
            .botAccessibilityActions(actions.moves)
        }
        .frame(minHeight: DesktopRows.height)
        .frame(height: DesktopRows.fixedHeight)
    }

    private var iosBody: some View {
        return HStack(alignment: large ? .top : .center, spacing: 0) {
            HStack(alignment: large ? .top : .center, spacing: BotRowMetrics.gap) {
                HeadImage(raw: bot.head, profile: bot.id, accountId: accountId, size: BotRowMetrics.face)
                    .frame(width: BotRowMetrics.face, height: BotRowMetrics.face)
                    .overlay(alignment: .bottomTrailing) {
                        if hasWorkingBubble { AvatarWorkBubble(face: BotRowMetrics.face) }
                    }
                    .overlay {
                        if hasWorkingBubble, let show = actions.showActivity {
                            Button(action: show) {
                                Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Working"))
                        }
                    }
                    .frame(width: BotRowMetrics.slot)
                    .padding(.top, large ? dp(4) : 0)
                VStack(alignment: .leading, spacing: BotRowMetrics.textGap) {
                    topLine
                    if phoneRow || hasWorkingBubble {
                        if let detail = phoneDetail { bottomLine(detail) }
                    } else {
                        bottomLine(expandedDetail)
                    }
                    // [a11y] At accessibility sizes the pin, bell and unread dot sit on the time's line, so the
                    // preview keeps the row's whole width (stress round 1: it was squeezed into a narrow column).
                    if large {
                        HStack(alignment: .center, spacing: dp(8)) {
                            if !isPhone { timeText }
                            Spacer(minLength: 0)
                            marks(topPadded: false)
                            if isPhone {
                                if bot.unread { phoneUnreadColumn } else { timeText }
                            }
                        }
                    }
                }
                .frame(minHeight: isPhone ? 0 : Density.ios(52, 34))
                if phoneRow {
                    phoneAccessories
                        .font(Font.inkBot(.footnote))
                        .lineLimit(1)
                        .foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.vertical, BotRowMetrics.padV)
            .inkBotColumn(fallback: BotRowMetrics.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rowLabel)
            .accessibilityActions {
                if isPhone, let show = actions.showActivity, let activity { Button(activity.label, action: show) }
            }
            .accessibilityValue(isCurrent ? String(localized: "Current") : "")
            .accessibilityAddTraits(.isButton)
            .botAccessibilityActions(actions.moves)
        }
        .frame(minHeight: large ? 0 : BotRowMetrics.minHeight)
    }

    private var rowLabel: String {
        // The badge may represent another chat. Do not append stale activity from the default chat.
        let spoken: String?
        if let work {
            spoken = (phoneRow || hasWorkingBubble) ? BotList.spoken([work.label, phoneDetail?.text ?? ""]) : expandedDetail.text
        } else {
            spoken = nil
        }
        let base = BotList.accessibilityLabel(bot, time: phoneRow && !bot.unread ? "" : time, muted: muted,
                                              mute: muteForVoiceOver, gatewayTag: gatewayTag, speaksUnread: !isPhone,
                                              visibleLine: spoken)
        guard isPhone else { return base }
        let extra = [phoneRole, work == nil ? activity?.label : nil, PhoneBotUnreadBadge.spoken(bot)]
        return ([base] + extra.compactMap { $0 }.filter { !base.contains($0) }).joined(separator: ", ")
    }

    private var work: ListWork? { ListWork.agent(bot, focus: actions.focus) }

    private var hasWorkingBubble: Bool { isPhone && work == .running }

    private var phoneDetail: (text: String, tone: BotList.Tone)? {
        guard let work else { return BotList.phoneDetail(bot) }
        if work == .failure, let attention = bot.attention { return (attention, .attention) }
        if work == .running {
            // Keep the activity attached to its own chat, including when the
            // main chat has a newer but unrelated preview.
            let step = actions.focus == nil ? bot.step : actions.focus?.session.step
            if let step { return (LiveSteps.line(step), .secondary) }
            let preview = actions.focus == nil ? bot.preview : actions.focus?.session.preview
            let words = RosterPreview.cleanPreviewText(preview)
            if !words.isEmpty, words != bot.name {
                return (words, .secondary)
            }
            // A different conversation can own this activity. Never borrow the default chat's status.
            if actions.focus == nil, BotList.rowStatus(bot) == .browser || BotList.rowStatus(bot) == .computer {
                return BotList.secondLine(bot)
            }
        }
        if let role = phoneRole { return (role, .secondary) }
        return nil
    }

    private var expandedDetail: (text: String, tone: BotList.Tone) {
        if let work {
            if work == .delivery { return (String(localized: "Delivery unconfirmed"), .attention) }
            if work == .failure { return (bot.attention ?? work.label, .attention) }
            if case .waiting = work { return (work.label, .attention) }
            if work == .running, let chat = actions.focus?.session {
                return (chat.step.map(LiveSteps.line) ?? String(localized: "Working…"), .secondary)
            }
        }
        if let role = phoneRole { return (role, .secondary) }
        return BotList.secondLine(bot)
    }

    private var phoneRole: String? {
        guard isPhone, !large || BotList.rowStatus(bot) == .idle else { return nil }
        return BotList.phoneRole(bot)
    }

    private var activity: (label: String, symbol: String, color: Color)? {
        if let work { return (work.label, work.symbol, work.ink) }
        guard let gatewayState, !gatewayState.isEmpty else { return nil }
        let label = switch gatewayState {
        case "Sleeping": String(localized: "Sleeping")
        case "Connecting…": String(localized: "Connecting…")
        case "Offline": String(localized: "Offline")
        case "Signed Out": String(localized: "Signed Out")
        default: gatewayState
        }
        return (label, label == String(localized: "Sleeping") ? "moon" : "network", .inkBotLabel2)
    }

    /// A live activity can open a different chat. Keep its hit target separate from the bot's unread count.
    @ViewBuilder private var phoneAccessories: some View {
        let hasMarks = muted || (bot.pinned && BotPinnedLook.saved != .rows)
        if (activity != nil && !hasWorkingBubble) || hasMarks || bot.unread {
            VStack(alignment: .trailing, spacing: InkBotSpace.s2) {
                if !hasWorkingBubble {
                    if let show = actions.showActivity, activity != nil {
                        Button(action: show) {
                            phoneActivity
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        phoneActivity
                    }
                }
                if hasMarks || bot.unread {
                    HStack(spacing: InkBotSpace.s4) {
                        marks(topPadded: false)
                        if bot.unread {
                            if !time.isEmpty { timeText }
                            PhoneBotUnreadBadge(bot: bot)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var phoneActivity: some View {
        if let activity {
            HStack(spacing: dp(4)) {
                if let work {
                    ListWorkMark(state: work)
                } else {
                    Image(systemName: activity.symbol).font(Font.inkBotSystem(size: dp(12)))
                }
                Text(activity.label)
                    .font(Font.inkBot(.caption, weight: .medium))
            }
            .foregroundStyle(activity.color == Color.inkBotTint ? Color.inkBotTintText : activity.color)
            .padding(.horizontal, dp(8))
            .padding(.vertical, dp(4))
            .background(activity.color.opacity(0.10), in: Capsule())
        }
    }

    private var topLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
            HStack(alignment: .firstTextBaseline, spacing: phoneRow ? 8 : dp(6)) {
                identity(BotRowMetrics.title)
                currentBadge
                if bot.hidden {
                    Image(systemName: "eye.slash")
                        .font(Font.inkBotSystem(size: min(glyph, 26)))
                        .foregroundStyle(Color.inkBotLabel2)
                }
            }
            Spacer(minLength: 0)
            if !large && !phoneRow { timeText }
        }
    }

    private var phoneUnreadColumn: some View {
        VStack(alignment: .trailing, spacing: dp(4)) {
            if !time.isEmpty { timeText.foregroundStyle(Color.inkBotLabel2) }
            PhoneBotUnreadBadge(bot: bot)
        }
    }

    private var timeText: some View {
        Text(time)
            .font(Font.inkBot(phoneRow ? .footnote : .caption))
            .monospacedDigit()
            .foregroundStyle(BotList.showsUnread(bot) ? Color.inkBotTintText : (DeviceWord.isMac ? Color.inkBotLabel3 : Color.inkBotLabel2))
            .lineLimit(1)
            .fixedSize()
    }

    /// The preview with its lead ("Draft:", "From Inbox:") in the label colour (spec 02 §6.4 item 4; verify round 3).
    /// `style`: the style the line is set in (its lead is that font at a weight, `Text.inkBotWeight`).
    private func previewText(_ line: (text: String, tone: BotList.Tone), in style: Font.TextStyle) -> Text {
        guard BotList.rowStatus(bot) == .idle, let prefix = bot.previewPrefix, line.text.hasPrefix(prefix + " ") else { return Text(line.text) }
        let rest = String(line.text.dropFirst(prefix.count))
        // [botslist] "Not Delivered:" is red and semibold, as the Sessions row draws it (parity §3 L189).
        if prefix == RosterPreview.notDeliveredPrefix {
            return Text("\(Text(prefix).inkBotWeight(.semibold, in: style).foregroundStyle(Color.inkBotRed))\(rest)")
        }
        return Text("\(Text(prefix).foregroundStyle(Color.inkBotLabel))\(rest)")
    }

    private func detailInk(_ tone: BotList.Tone) -> Color {
        switch tone {
        case .secondary: .inkBotLabel2
        case .tint: .inkBotTintText
        case .attention: work?.ink ?? .inkBotOrange
        }
    }

    private func bottomLine(_ line: (text: String, tone: BotList.Tone)) -> some View {
        return HStack(alignment: .top, spacing: dp(6)) {
            if !phoneRow, !hasWorkingBubble, let work { ListWorkMark(state: work).frame(height: previewLine) }
            previewText(line, in: BotRowMetrics.detail)
                .font(Font.inkBot(BotRowMetrics.detail))
                .foregroundStyle(detailInk(line.tone))
                // [mac] Stress test 2026-10-28: one line in both looks. [toolnow] A step's line too: the row keeps its
                // height as the steps change.
                .lineLimit(large ? 3 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !large && !phoneRow { marks(topPadded: true) }
        }
    }

    /// The bell (muted here), the pin and the unread dot (grey when muted, as a muted group chat's).
    @ViewBuilder private func marks(topPadded: Bool) -> some View {
        if muted {
            Image(systemName: "bell.slash.fill")
                .font(Font.inkBotSystem(size: min(glyph, 26) * 0.9))
                .foregroundStyle(Color.inkBotLabel2)
                .padding(.top, topPadded ? max(0, (previewLine - min(glyph, 26)) / 2) : 0)
                .accessibilityHidden(true)
        }
        if bot.pinned && (!phoneRow || BotPinnedLook.saved != .rows) {
            Image(systemName: "pin.fill")
                .font(Font.inkBotSystem(size: min(glyph, 26) * 0.9))
                .foregroundStyle(Color.inkBotLabel2)
                .padding(.top, topPadded ? max(0, (previewLine - min(glyph, 26)) / 2) : 0)
        }
        if !isPhone && BotList.showsUnread(bot) {
            let dot: CGFloat = Density.ios(16, 10)   // [density] the one-line preview's size in Compact
            Circle()
                .fill(muted ? Color.inkBotLabel3 : Color.inkBotTint)
                .frame(width: dot, height: dot)
                .padding(.top, topPadded ? max(0, (previewLine - dot) / 2) : 0)
        }
    }
}

/// The phone roster, including pinned cards, uses the canonical chat's count, not unread conversations.
private struct PhoneBotUnreadBadge: View {
    let bot: Bot

    var body: some View {
        Group {
            if let count = ConversationUnreadBadge.label(unread: bot.unread, count: bot.unreadMessageCount) {
                Text(count)
                    .font(Font.inkBot(.caption2, weight: .semibold))
                    .foregroundStyle(Color.inkBotPage)
                    .padding(.horizontal, dp(6))
                    .padding(.vertical, dp(2))
                    .frame(minWidth: dp(17), minHeight: dp(17))
                    .background(Color.inkBotRed, in: Capsule())
            } else if bot.unread {
                Circle().fill(Color.inkBotRed).frame(width: dp(7), height: dp(7))
            }
        }
        .accessibilityHidden(true)
    }

    static func spoken(_ bot: Bot) -> String? {
        guard bot.unread else { return nil }
        if let count = ConversationUnreadBadge.label(unread: true, count: bot.unreadMessageCount) {
            return String(localized: "Unread messages: \(count)")
        }
        return String(localized: "Unread")
    }
}

/// A pinned tile: 60 pt head over the name (Footnote medium, two lines), 10 pt unread circle beside the name.
/// A press dims the head to 72 % (not a row rectangle).
struct PinnedTileView: View {
    var bot: Bot
    var press: TilePress
    var muted = false
    /// [a11y] Move Earlier / Move Later: the tile drag's path for VoiceOver and Switch Control.
    var moves: [BotAccessibilityAction] = []
    /// [all-gateways] Optional gateway account id for multi-gateway avatar/mood scoping.
    var accountId: String? = nil
    /// [all-gateways] Optional gateway subtitle under the name when pinned bots span multiple gateways.
    var gatewayTag: String? = nil
    var focus: ListWork.Focus? = nil
    /// [compact] 60 pt (was 72): the pinned row was the tallest thing on the Bots tab (owner 2026-10-17: too big).
    /// On Mac, compact 42 pt heads keep 4 pinned bots cleanly aligned in a single horizontal strip.
    static var face: CGFloat { DeviceWord.isMac ? InkBotFont.scaled(42) : Density.ios(60, 44) }
    static let gap: CGFloat = MacIdiom.pt(6)

    var body: some View {
        let faceSide = DeviceWord.isMac ? Self.face : (Theme.isDesktop ? InkBotFont.scaled(48) : Self.face)
        VStack(spacing: DeviceWord.isMac ? dp(4) : (Theme.isDesktop ? dp(8) : Self.gap)) {
            // Unread shows once, as the circle beside the name: the face's corner dot made it two (owner, 2026-10-28).
            BotAvatar(bot: bot, size: faceSide, accountId: accountId, focus: focus, tile: true, faceArc: true, presence: false)
                .modifier(TileHalo(press: press, shape: WorkingArc.faceShape(raw: bot.head, profile: bot.id,
                                                       size: faceSide)))
            VStack(spacing: dp(1)) {
                HStack(alignment: .center, spacing: dp(4)) {
                    Text(bot.name)
                        .font(Font.inkBot(DeviceWord.isMac ? .caption : .footnote, weight: .medium))
                        .foregroundStyle(Color.inkBotLabel)
                        .multilineTextAlignment(.center)
                        .lineLimit(DeviceWord.isMac ? 1 : (gatewayTag == nil ? 2 : 1))
                        .truncationMode(.middle)
                        .minimumScaleFactor(DeviceWord.isMac ? 0.82 : 1)
                    if muted {
                        Image(systemName: "bell.slash.fill")
                            .font(Font.inkBot(.caption2))
                            .foregroundStyle(Color.inkBotLabel2)
                            .accessibilityHidden(true)
                    }
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        PhoneBotUnreadBadge(bot: bot)
                    } else if BotList.showsUnread(bot) {
                        Circle().fill(muted ? Color.inkBotLabel3 : Color.inkBotTint).frame(width: DeviceWord.isMac ? dp(6) : dp(10), height: DeviceWord.isMac ? dp(6) : dp(10))
                    }
                }
                if let gatewayTag, !gatewayTag.isEmpty {
                    Text(gatewayTag)
                        .font(Font.inkBot(.caption2))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .allowsTightening(true)
                        .minimumScaleFactor(DeviceWord.isMac ? 1 : 0.85)
                }
            }
        }
        .padding(.vertical, dp(4))
        .padding(.horizontal, DeviceWord.isMac ? dp(1) : dp(4))
        .frame(maxWidth: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tileLabel)
        .accessibilityAddTraits(.isButton)
        .botAccessibilityActions(moves)
    }

    private var tileLabel: String {
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let base = BotList.accessibilityLabel(bot, time: "", muted: muted, mute: muted ? BotMuteCenter.shared.mute(of: bot.id) : nil,
                                              gatewayTag: gatewayTag, speaksUnread: !isPhone,
                                              visibleLine: ListWork.agent(bot, focus: focus)?.label)
        guard isPhone, let unread = PhoneBotUnreadBadge.spoken(bot) else { return base }
        return [base, unread].joined(separator: ", ")
    }
}

/// [perf] A tile's pressed state, flipped by its cell's `configurationUpdateHandler`, so a press dims the face without
/// building the tile's hosting content again. One per registration pass: a reused cell starts from its own state.
@Observable final class TilePress {
    private(set) var pressed: Bool
    /// [mac] Stress test 2026-10-28 #6: the tile of the chat open beside the list (two panes). Dimmed like a press it
    /// read as an offline bot (and a dot-matrix head barely changed), so it gets a mark of its own (`TileHalo`).
    private(set) var marked = false
    /// [mac] The pointer is over the tile (`MacHover.ownsHover`): the halo, never the rows' square fill.
    private(set) var hovered = false

    init(_ state: UICellConfigurationState, marks: Bool = false) {
        pressed = state.isHighlighted || (state.isSelected && !marks)
        marked = marks && state.isSelected && !state.isHighlighted
    }

    /// `marks`: the list keeps the open chat's row selected (two panes); a selection is then a mark, not a press.
    func update(_ state: UICellConfigurationState, marks: Bool = false) {
        let now = state.isHighlighted || (state.isSelected && !marks)
        if now != pressed { pressed = now }
        let mark = marks && state.isSelected && !state.isHighlighted
        if mark != marked { marked = mark }
        #if targetEnvironment(macCatalyst)
        let accent = MacSelection.emphasized(.list)
        if accent != focused { focused = accent }
        #endif
    }

    func hover(_ on: Bool) { if on != hovered { hovered = on } }

    #if targetEnvironment(macCatalyst)
    /// [mac] Stress test 2026-10-28 #54: the list has the focus, so the mark is the accent (`MacSelection`).
    private(set) var focused = MacSelection.emphasized(.list)
    #endif
}

/// The tile's face answers for the whole tile (owner 2026-10-28: "only the bot itself" shows hover and press, no square
/// behind the tile): a soft round halo the shape of the head, 5 pt round it. On the Mac hover, press and "this bot's
/// chat is open" are all that halo: faint under the pointer, the selection grey on a press, and the rows' mark (the
/// accent while the list has the focus, grey otherwise) for the open chat. On the iPhone and iPad a press still dims
/// the face to 72 %, and the open chat (iPad, two panes) gets the halo in the rows' pressed grey.
/// Its own view, so only it reads `press` and runs again when it flips.
struct TileHalo: ViewModifier {
    var press: TilePress
    /// [mac] Stress test 2026-10-28 round 2: the face's own edge: a tile's rounded square gets a rounded ring, every other
    /// head (round, dot-matrix, shaped) a round one.
    var shape: WorkingArc.Shape = .circle
    /// [mac] Stress test 2026-10-28 round 6: 2 pt further out on the Mac, where the ring is the open chat's mark. On a
    /// dot-matrix face (Inbox) the ring sat about 1 pt from the outer dots; now about 3.
    static let spread: CGFloat = DeviceWord.isMac ? MacIdiom.pt(7) : 5
    /// The ring's width: wide enough to read as the mark, outside the face so nothing fills behind it.
    static let ring: CGFloat = MacIdiom.half(2.5)

    func body(content: Content) -> some View {
        content
            .opacity(dims ? 0.72 : 1)
            // [mac] Stress test 2026-10-28 round 2: a ring round the face, not a disc behind it: the disc filled the gaps of
            // a dot-matrix head and showed through it as a coloured face.
            .overlay {
                GeometryReader { box in
                    ringShape(side: max(box.size.width, box.size.height) + Self.spread * 2)
                        .padding(-Self.spread)
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: InkBotMotion.fade), value: press.pressed)   // motion-ok: opacity and colour only
            .animation(.easeOut(duration: InkBotMotion.hover), value: press.hovered)   // motion-ok: colour only
    }

    @ViewBuilder private func ringShape(side: CGFloat) -> some View {
        let color = halo.map { Color(uiColor: $0) } ?? Color.clear
        if case .rounded = shape {
            RoundedRectangle(cornerRadius: side * BotFaces.cornerShare, style: .continuous).strokeBorder(color, lineWidth: Self.ring)
        } else {
            Circle().strokeBorder(color, lineWidth: Self.ring)
        }
    }

    private var dims: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return press.pressed
        #endif
    }

    private var halo: UIColor? {
        #if targetEnvironment(macCatalyst)
        // A thin ring needs more colour than the disc had: the accent itself while its pane has the focus.
        if press.marked { return press.focused ? InkBotPalette.tint : InkBotPalette.label3 }
        if press.pressed { return InkBotPalette.label3 }
        return press.hovered ? MacHover.buttonFill : nil
        #else
        return press.marked ? InkBotPalette.cellPressed : nil
        #endif
    }
}

/// A section header: the name in Subheadline semibold label-2 (the Desktop Look's tracked capitals), and at the trailing
/// edge a caret, down while the section is open and right while it's folded. [botscaret] A folded section shows its
/// count just before the caret; an open one drops it. Both sit softer than the name (owner, 2026-10-27; reverses the
/// [botsminimal] no-chevron call and its fade of a folded name). A tap anywhere on the header still folds it.
struct BotSectionHeaderView: View {
    /// [botsminimal] One of the hold menu's items, offered to VoiceOver as an action.
    struct Action {
        var name: String
        var run: () -> Void
    }

    /// [soft-card-type] On Soft Cards a section title stands outside its card: 20 pt under the card above (the
    /// card's own 12 pt gap plus 8 pt here) and 6 pt over its own card. The header's cell is given exactly this
    /// height, so the card's top edge can leave the title its full room.
    struct CardMetrics: Equatable {
        var top: CGFloat
        var bottom: CGFloat
        var lineHeight: CGFloat
        var lines: Int
        var contentHeight: CGFloat { lineHeight * CGFloat(lines) }
        var height: CGFloat { top + contentHeight + bottom }
    }

    var title: String
    var count: Int
    var collapsed: Bool
    var first = true
    /// [soft-card-type] Card spacing for this header; nil when the list is not on Soft Cards.
    var cardMetrics: CardMetrics? = nil
    /// [groups] What the count counts, for VoiceOver ("Group Chats, 2 group chats").
    var unit: (one: String, many: String) = ("bot", "bots")
    /// [botsminimal] A user section's menu items (Rename…, Move Up, Move Down, Delete Section).
    var actions: [Action] = []
    /// [all-gateways] Optional 3-tone gateway status dot (green / orange / grey).
    var gatewayTone: GatewayConnectionTone? = nil
    /// [all-gateways] Optional inline gateway status word ("Connecting…", "Offline", "Signed Out", "Sleeping").
    var gatewayStatus: String? = nil
    /// [all-gateways] Optional SF Symbol identifying Cloud gateways.
    var gatewaySymbol: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize   // [groups]
    @State private var headerHovered = false

    /// [botscaret] The count and caret: label-3, faded further so they fall behind the name and the rows.
    private static let softOpacity = 0.6

    private var dotColor: Color {
        switch gatewayTone {
        case .online: Color.inkBotGreen
        case .pending: Color.inkBotOrange
        case .offline, nil: Color.inkBotLabel3
        }
    }

    @ViewBuilder private var leadingGatewayChrome: some View {
        if gatewayTone != nil {
            Circle()
                .fill(dotColor)
                .frame(width: dp(7), height: dp(7))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var trailingGatewayGlyph: some View {
        if let gatewaySymbol {
            Image(systemName: gatewaySymbol)
                .font(Font.inkBot(.caption2))
                .foregroundStyle(Color.inkBotLabel3)
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone && !typeSize.isAccessibilitySize {
            phoneBody
        } else if Theme.isDesktop {
            desktopBody
        } else {
            iosBody
        }
    }

    private var phoneBody: some View {
        HStack(spacing: 6) {
            leadingGatewayChrome
            Text(title)
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
                .lineLimit(1)
            trailingGatewayGlyph
            Spacer(minLength: 0)
            if let gatewayStatus, !gatewayStatus.isEmpty {
                Text(gatewayStatus)
                    .font(Font.inkBot(.caption))
                    .foregroundStyle(gatewayTone == .pending ? Color.inkBotOrange : Color.inkBotLabel2)
                    .lineLimit(1)
            }
            trailing(font: Font.inkBot(.footnote), chevron: Font.inkBot(.footnote, weight: .semibold))
        }
        .frame(minHeight: cardMetrics == nil ? 44 : nil)
        .frame(height: cardMetrics?.lineHeight)
        .padding(.top, cardMetrics?.top ?? (first ? 0 : 8))
        .padding(.bottom, cardMetrics?.bottom ?? 0)
        .overlay(alignment: .top) {
            if !first && !BackdropCards.live { Divider() }
        }
        .inkBotColumn()
        .contentShape(Rectangle())
        .modifier(SectionHeaderAccessibility(label: spokenLabel, collapsed: collapsed, actions: actions))
    }

    /// [desktoplook2] The desktop's section label (WORK): tracked capitals, 36 pt, 10 pt above
    /// (phone-ui-desktop.css:277-281).
    private var desktopBody: some View {
        HStack(spacing: dp(6)) {
            leadingGatewayChrome
            InkBotSectionTitle(title)   // [design-study step 2] the one section header's words
            trailingGatewayGlyph
            Spacer(minLength: 0)
            if let gatewayStatus, !gatewayStatus.isEmpty {
                Text(gatewayStatus)
                    .font(Font.inkBot(.caption2))
                    .foregroundStyle(gatewayTone == .pending ? Color.inkBotOrange : Color.inkBotLabel3)
                    .lineLimit(1)
            }
            trailing(font: Font.inkBotSystem(size: InkBotFont.legibleLiteral(DesktopRows.labelSize * InkBotFont.dynamicRatio(nil))),
                     chevron: Font.inkBotSystem(size: InkBotFont.legibleLiteral(DesktopRows.labelSize * InkBotFont.dynamicRatio(nil)), weight: .semibold))
        }
        .padding(.horizontal, DesktopRows.gutter)
        .frame(minHeight: cardMetrics == nil ? dp(36) : nil)
        .frame(height: cardMetrics.map { $0.lineHeight * CGFloat($0.lines) })
        .padding(.top, cardMetrics?.top ?? dp(10))
        .padding(.bottom, cardMetrics?.bottom ?? 0)
        .contentShape(Rectangle())
        .onHover { headerHovered = $0 }
        .modifier(SectionHeaderAccessibility(label: spokenLabel, collapsed: collapsed, actions: actions))
    }

    private var spokenLabel: String {
        let base = "\(title), \(count) \(count == 1 ? unit.one : unit.many)"
        if let gatewayStatus, !gatewayStatus.isEmpty { return "\(base), \(gatewayStatus)" }
        return base
    }

    private var iosBody: some View {
        HStack(spacing: dp(6)) {
            leadingGatewayChrome
            InkBotSectionTitle(title)   // [design-study step 2] the one section header's words
            trailingGatewayGlyph
            Spacer(minLength: 0)
            if let gatewayStatus, !gatewayStatus.isEmpty {
                Text(gatewayStatus)
                    .font(Font.inkBot(.caption))
                    .foregroundStyle(gatewayTone == .pending ? Color.inkBotOrange : Color.inkBotLabel3)
                    .lineLimit(1)
            }
            trailing(font: Font.inkBot(.subheadline), chevron: Font.inkBot(.subheadline, weight: .semibold))
        }
        .inkBotColumn()
        // [soft-cards] On a card the name stands as far under the card's top as the last row's words over its foot:
        // no room above for parting it from the group before (the card's own edge does that).
        .frame(minHeight: cardMetrics == nil ? (BackdropCards.live ? Density.ios(34, 28) : Density.ios(44, 34)) : nil)   // [density]
        .frame(height: cardMetrics.map { $0.lineHeight * CGFloat($0.lines) })
        .padding(.top, cardMetrics?.top ?? (BackdropCards.live || (first && UIDevice.current.userInterfaceIdiom == .phone)
            ? 0 : Density.compact ? dp(4) : dp(8)))
        .padding(.bottom, cardMetrics?.bottom ?? 0)
        .contentShape(Rectangle())
        .onHover { headerHovered = $0 }
        .modifier(SectionHeaderAccessibility(label: spokenLabel, collapsed: collapsed, actions: actions))
    }

    /// [botscaret] "4 ›" while folded, "⌄" while open: one chevron that turns, the count fading in beside it.
    /// On Mac, open section chevrons stay quiet at rest (`opacity: 0`) and fade in on hover (Sand progressive disclosure).
    /// `chevron`: `font` at semibold, made at that weight.
    private func trailing(font: Font, chevron: Font) -> some View {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let restOpacity: Double = phone ? 1 : (DeviceWord.isMac && !collapsed && !headerHovered) ? 0 : Self.softOpacity
        return HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
            if collapsed || phone {
                Text("\(count)")
                    .font(font)
                    .monospacedDigit()
                    .fixedSize()   // [groups] the count keeps its width at the largest text sizes
                    .transition(.opacity)
            }
            Image(systemName: "chevron.right")
                .font(chevron)
                .imageScale(.small)
                .rotationEffect(.degrees(collapsed ? 0 : 90))
        }
        .foregroundStyle(phone ? Color.inkBotLabel2 : Color.inkBotLabel3)
        .opacity(restOpacity)
        .animation(InkBotMotion.sandEase(InkBotMotion.micro, fades: true), value: headerHovered)
        .animation(InkBotMotion.sandEase(InkBotMotion.fade, fades: true), value: collapsed)
        .accessibilityHidden(true)
    }
}

/// One VoiceOver element for a section header: a button that folds it, with the hold menu's items as actions.
private struct SectionHeaderAccessibility: ViewModifier {
    var label: String
    var collapsed: Bool
    var actions: [BotSectionHeaderView.Action]

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(collapsed ? String(localized: "Collapsed") : String(localized: "Expanded"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions {
                ForEach(actions.indices, id: \.self) { index in
                    Button(actions[index].name, action: actions[index].run)
                }
            }
    }
}

/// The loading placeholders use the same inset and minimum height as the loaded rows.
struct BotSkeletonRowView: View {
    var body: some View {
        HStack(spacing: BotRowMetrics.gap) {
            InkBotSkeletonCircle(size: BotRowMetrics.face)
                .frame(width: BotRowMetrics.slot)
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: dp(8)) {
                    InkBotSkeletonBar(width: geo.size.width * 0.4, height: dp(15))
                    InkBotSkeletonBar(width: geo.size.width * 0.78, height: dp(12))
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: BotRowMetrics.phone ? BotRowMetrics.minHeight - 2 * BotRowMetrics.padV : BotRowMetrics.face)
        .padding(.vertical, BotRowMetrics.padV)
        .rosterColumn()
        .frame(minHeight: BotRowMetrics.minHeight)
        .inkBotSkeletonShine()   // [skeleton] the one light, in step with every other placeholder (was a pulse)
    }
}
