// [onboarding] The pieces the welcome and guide screens are built from (docs/spec/3x-onboarding.md §3.4, §4): the page
// scaffold, numbered steps, note and command cards, the disclosure, the status line and the choice row. Plain filled
// cards and system glass buttons; nothing here draws its own glass.

import SwiftUI
import UIKit

// MARK: - First connection

/// The same 200 × 160 drawing is used for the large illustration, picker and sign-in heading.
struct InkBotPartnerMark: View {
    let engine: GatewayEngine

    var body: some View {
        let blue = Color.inkBotTint
        let ink = Color.inkBotTintText
        let paper = Color.inkBotPage
        Canvas { context, size in
            let scale = min(size.width / 200, size.height / 160)
            context.translateBy(x: size.width / 2 - 100 * scale, y: size.height / 2 - 80 * scale)
            context.scaleBy(x: scale, y: scale)
            let fill = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [.init(color: blue, location: 0), .init(color: ink, location: 0.94)]),
                startPoint: CGPoint(x: 20, y: 12), endPoint: CGPoint(x: 87, y: 143))
            switch engine {
            case .hermes:
                context.fill(Self.wing, with: fill)
                context.fill(Self.bird, with: fill)
                context.fill(Self.quill, with: .color(paper.opacity(0.85))) // scale-ok: prototype vector highlight
                context.fill(Self.tail, with: .color(blue.opacity(0.53))) // scale-ok: prototype vector shadow
                context.fill(Path(ellipseIn: CGRect(x: 142, y: 37, width: 8, height: 8)), with: .color(paper))
            case .openclaw:
                context.fill(Self.shell, with: fill)
                context.fill(Self.pincer, with: fill)
                context.fill(Self.otherPincer, with: fill)
                context.stroke(Self.feelers, with: .color(blue), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                context.fill(Self.eyes, with: .color(paper))
            }
        }
        .accessibilityHidden(true)
    }

    private static let wing = Path { p in
        p.move(to: CGPoint(x: 23, y: 50))
        p.addQuadCurve(to: CGPoint(x: 65, y: 30), control: CGPoint(x: 36, y: 40))
        p.addQuadCurve(to: CGPoint(x: 110, y: 13), control: CGPoint(x: 92, y: 18))
        p.addQuadCurve(to: CGPoint(x: 115, y: 30), control: CGPoint(x: 130, y: 7))
        p.addLine(to: CGPoint(x: 92, y: 65))
        p.addQuadCurve(to: CGPoint(x: 60, y: 83), control: CGPoint(x: 81, y: 82))
        p.addLine(to: CGPoint(x: 32, y: 84))
        p.addLine(to: CGPoint(x: 65, y: 68))
        p.addQuadCurve(to: CGPoint(x: 23, y: 50), control: CGPoint(x: 33, y: 71))
        p.closeSubpath()
    }

    private static let bird = Path { p in
        p.move(to: CGPoint(x: 80, y: 79))
        p.addQuadCurve(to: CGPoint(x: 125, y: 36), control: CGPoint(x: 103, y: 64))
        p.addQuadCurve(to: CGPoint(x: 159, y: 33), control: CGPoint(x: 144, y: 24))
        p.addLine(to: CGPoint(x: 185, y: 45))
        p.addLine(to: CGPoint(x: 158, y: 54))
        p.addQuadCurve(to: CGPoint(x: 102, y: 109), control: CGPoint(x: 140, y: 90))
        p.addQuadCurve(to: CGPoint(x: 25, y: 125), control: CGPoint(x: 73, y: 124))
        p.addQuadCurve(to: CGPoint(x: 80, y: 79), control: CGPoint(x: 67, y: 105))
        p.closeSubpath()
    }

    private static let quill = Path { p in
        p.move(to: CGPoint(x: 28, y: 114))
        p.addQuadCurve(to: CGPoint(x: 128, y: 45), control: CGPoint(x: 94, y: 88))
        p.addQuadCurve(to: CGPoint(x: 28, y: 114), control: CGPoint(x: 111, y: 107))
        p.closeSubpath()
    }

    private static let tail = Path { p in
        p.move(to: CGPoint(x: 38, y: 135))
        p.addQuadCurve(to: CGPoint(x: 125, y: 106), control: CGPoint(x: 97, y: 127))
        p.addQuadCurve(to: CGPoint(x: 38, y: 135), control: CGPoint(x: 91, y: 148))
        p.closeSubpath()
    }

    private static let shell = Path { p in
        p.move(to: CGPoint(x: 64, y: 55))
        p.addQuadCurve(to: CGPoint(x: 135, y: 55), control: CGPoint(x: 97, y: 18))
        p.addQuadCurve(to: CGPoint(x: 148, y: 106), control: CGPoint(x: 153, y: 80))
        p.addQuadCurve(to: CGPoint(x: 102, y: 138), control: CGPoint(x: 142, y: 136))
        p.addQuadCurve(to: CGPoint(x: 51, y: 108), control: CGPoint(x: 55, y: 137))
        p.addQuadCurve(to: CGPoint(x: 64, y: 55), control: CGPoint(x: 46, y: 82))
        p.closeSubpath()
    }

    private static let pincer = Path { p in
        p.move(to: CGPoint(x: 41, y: 117))
        p.addQuadCurve(to: CGPoint(x: 14, y: 67), control: CGPoint(x: 8, y: 103))
        p.addQuadCurve(to: CGPoint(x: 34, y: 36), control: CGPoint(x: 16, y: 50))
        p.addLine(to: CGPoint(x: 35, y: 63))
        p.addLine(to: CGPoint(x: 54, y: 50))
        p.addQuadCurve(to: CGPoint(x: 43, y: 83), control: CGPoint(x: 60, y: 72))
        p.addQuadCurve(to: CGPoint(x: 57, y: 102), control: CGPoint(x: 39, y: 98))
        p.closeSubpath()
    }

    private static let otherPincer = pincer.applying(CGAffineTransform(translationX: 200, y: 0).scaledBy(x: -1, y: 1))

    private static let feelers = Path { p in
        p.move(to: CGPoint(x: 81, y: 47))
        p.addQuadCurve(to: CGPoint(x: 61, y: 23), control: CGPoint(x: 77, y: 30))
        p.move(to: CGPoint(x: 119, y: 47))
        p.addQuadCurve(to: CGPoint(x: 139, y: 23), control: CGPoint(x: 123, y: 30))
        p.move(to: CGPoint(x: 74, y: 127))
        p.addLine(to: CGPoint(x: 64, y: 143))
        p.move(to: CGPoint(x: 126, y: 127))
        p.addLine(to: CGPoint(x: 136, y: 143))
    }

    private static let eyes = Path { p in
        for x: CGFloat in [78, 113] {
            p.addRoundedRect(in: CGRect(x: x, y: 75, width: 9, height: 18), cornerSize: CGSize(width: 4.5, height: 4.5))
        }
    }
}

/// Reveal the existing text layout in place. This avoids changing line breaks as a letter lands,
/// keeps the form below still, and leaves one complete heading in the accessibility tree.
struct InkBotTypedHeading: View {
    let title: String
    let busy: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var cursorSpace: CGFloat = 12

    var body: some View {
        PrintedTitle(title: title, busy: busy, still: reduced || InkBotMotion.reduced || voiceOver || typeSize.isAccessibilitySize)
            .id(title)
            .font(Font.inkBot(.title, weight: .semibold))
            .foregroundStyle(Color.inkBotLabel)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, cursorSpace)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityAddTraits(.isHeader)
    }

    private struct PrintedTitle: View {
        let title: String
        let busy: Bool
        let still: Bool
        @State private var elapsed = 0.0

        var body: some View {
            Text(verbatim: title)
                .textRenderer(HeadingPress(elapsed: elapsed, length: title.count, tint: .inkBotTint, paused: still || busy))
                .onAppear {
                    // Stop after three blinks. Changing the title creates a new press via .id above.
                    let duration = max(3.75, Double(title.count) * 0.041 + 0.19)
                    withAnimation(still || busy ? nil : .linear(duration: duration)) { elapsed = duration } // motion-ok: still includes Reduce Motion
                }
        }
    }
}

private nonisolated struct HeadingPress: TextRenderer {
    var elapsed: Double
    let length: Int
    let tint: Color
    let paused: Bool

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    var displayPadding: EdgeInsets { EdgeInsets(top: 4, leading: 4, bottom: 10, trailing: 32) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard !paused else {
            for line in layout { context.draw(line) }
            return
        }
        var last: CGRect?
        var lastAge = 0.0
        var index = 0
        reveal: for line in layout {
            for run in line {
                for glyph in run {
                    let strike = Double(index) * 0.041 + 0.003 * sin(Double(index * 37 + length))
                    let age = elapsed - strike
                    guard age >= 0 else { break reveal }
                    let bounds = glyph.typographicBounds.rect
                    if age >= 0.155 {
                        context.draw(glyph)
                    } else {
                        let p = max(0, min(1, (age - 0.10) / 0.055))
                        let rebound = 1 - IntroMotion.spring(age, decay: 27, frequency: 43).value
                        let d = CGFloat(rebound * (1 - p * p * (3 - 2 * p)))
                        let anchor = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.75)
                        var pressed = context
                        pressed.translateBy(x: anchor.x, y: anchor.y + 6.2 * d)
                        pressed.scaleBy(x: 1 + 0.14 * d, y: 1 - 0.25 * d)
                        pressed.translateBy(x: -anchor.x, y: -anchor.y)
                        pressed.draw(glyph)
                    }
                    last = bounds
                    lastAge = age
                    index += 1
                }
            }
        }
        guard let last, last.height > 0 else { return }
        let scale = IntroMotion.spring(elapsed, decay: 18, frequency: 20).value * (1 - 0.16 * exp(-40 * lastAge))
        let height = last.height * 0.72 * CGFloat(scale)
        let cursor = CGRect(x: last.maxX + last.height * 0.11, y: last.midY - height / 2,
                            width: last.height * 0.15, height: height)
        let cycle = min(elapsed, 3.75).truncatingRemainder(dividingBy: 1.25) / 1.25
        let phase = cycle < 0.55 ? cycle / 0.55 : (1 - cycle) / 0.45
        let opacity = 1 - 0.85 * phase * phase * (3 - 2 * phase)
        context.fill(Path(roundedRect: cursor, cornerRadius: 2), with: .color(tint.opacity(opacity)))
    }
}

/// Inherits the button's foreground. Keep the anchor stationary while the cursor contracts.
struct InkBotWaitingCursor: View {
    @ScaledMetric(relativeTo: .headline) private var height: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var origin = Date.now

    var body: some View {
        let still = reduced || InkBotMotion.reduced
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: still)) { tick in
            let time = max(0, tick.date.timeIntervalSince(origin))
            let phase = still ? 0 : time.truncatingRemainder(dividingBy: 0.78) / 0.78
            let p = phase < 0.45 ? phase / 0.45 : (1 - phase) / 0.55
            let pulse = p * p * (3 - 2 * p)
            Capsule()
                .scaleEffect(x: 1, y: 1 - 0.7 * pulse)
                .opacity(1 - 0.45 * pulse)
        }
        .frame(width: height * 0.215, height: height)
        .background(InkBotCursorAnchor())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Rich text

/// The copy's small markup (OnboardingCopy.swift): `**bold**`, `[[key cap]]`, `` `code` ``, `<<text|address>>`.
nonisolated enum GuideText {
    enum Piece: Equatable, Sendable {
        case text(String), bold(String), key(String), code(String), link(String, String)
    }

    static func pieces(_ markup: String) -> [Piece] {
        var pieces: [Piece] = []
        var rest = Substring(markup)
        var plain = ""
        func flush() { if !plain.isEmpty { pieces.append(.text(plain)); plain = "" } }
        let marks: [(open: String, close: String)] = [("**", "**"), ("[[", "]]"), ("`", "`"), ("<<", ">>")]
        outer: while !rest.isEmpty {
            for (index, mark) in marks.enumerated() where rest.hasPrefix(mark.open) {
                let body = rest.dropFirst(mark.open.count)
                guard let end = body.range(of: mark.close) else { continue }
                let inner = String(body[..<end.lowerBound])
                flush()
                switch index {
                case 0: pieces.append(.bold(inner))
                case 1: pieces.append(.key(inner))
                case 2: pieces.append(.code(inner))
                default:
                    let parts = inner.split(separator: "|", maxSplits: 1).map(String.init)
                    pieces.append(parts.count == 2 ? .link(parts[0], parts[1]) : .text(inner))
                }
                rest = body[end.upperBound...]
                continue outer
            }
            plain.append(rest.removeFirst())
        }
        flush()
        return pieces
    }

    /// The words alone: what the web shows.
    static func plain(_ markup: String) -> String {
        pieces(markup).map { piece in
            switch piece {
            case .text(let s), .bold(let s), .key(let s), .code(let s), .link(let s, _): s
            }
        }.joined()
    }

    /// The words as VoiceOver should say them: key caps by name ("⌘ Space" → "Command Space").
    static func spoken(_ markup: String) -> String {
        pieces(markup).map { piece in
            switch piece {
            case .key(let s): s.replacingOccurrences(of: "⌘", with: "Command")
            case .text(let s), .bold(let s), .code(let s), .link(let s, _): s
            }
        }.joined()
    }

    static func hasKeys(_ markup: String) -> Bool { pieces(markup).contains { if case .key = $0 { true } else { false } } }
    static func hasLinks(_ markup: String) -> Bool { pieces(markup).contains { if case .link = $0 { true } else { false } } }

    /// DECISION D5: key caps are semibold text on a quiet fill (SwiftUI text cannot border a run).
    @MainActor static func attributed(_ markup: String) -> AttributedString {
        var result = AttributedString()
        for piece in pieces(markup) {
            switch piece {
            case .text(let s):
                result += AttributedString(s)
            case .bold(let s):
                var run = AttributedString(s)
                run.inlinePresentationIntent = .stronglyEmphasized
                run.foregroundColor = Color(uiColor: InkBotPalette.label)
                result += run
            case .key(let s):
                var run = AttributedString("\u{200A}" + s.replacingOccurrences(of: " ", with: "\u{00A0}") + "\u{200A}")
                run.inlinePresentationIntent = .stronglyEmphasized
                run.foregroundColor = Color(uiColor: InkBotPalette.label)
                run.backgroundColor = Color(uiColor: InkBotPalette.fill3)
                result += run
            case .code(let s):
                var run = AttributedString(s.replacingOccurrences(of: " ", with: "\u{00A0}"))
                run.inlinePresentationIntent = .code
                run.foregroundColor = Color(uiColor: InkBotPalette.label)
                run.backgroundColor = Color(uiColor: InkBotPalette.fill3)
                result += run
            case .link(let s, let address):
                var run = AttributedString(s)
                run.link = URL(string: address)
                run.foregroundColor = Color(uiColor: InkBotPalette.tintText)
                result += run
            }
        }
        return result
    }
}

/// A paragraph of guide copy. Links go to `open` (the screen's `GuideLinkOpener`), never straight to the system.
struct GuideParagraph: View {
    let markup: String
    var font: Font = .body
    var color: Color = .inkBotLabel2
    var open: ((String) -> Void)?

    init(_ markup: String, font: Font = .body, color: Color = .inkBotLabel2, open: ((String) -> Void)? = nil) {
        self.markup = markup; self.font = font; self.color = color; self.open = open
    }

    var body: some View {
        let text = Text(GuideText.attributed(markup))
            .font(font)
            .foregroundStyle(color)
            .tint(Color.inkBotTint)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                open?(url.absoluteString)
                return .handled
            })
        if GuideText.hasKeys(markup) && !GuideText.hasLinks(markup) {
            text.accessibilityLabel(GuideText.spoken(markup))
        } else {
            text
        }
    }
}

// MARK: - Middle of the window (Mac first run)

/// [Mac calls 2026-11-17] Owner's call (Q19, "Middle of the window"): on the Mac's first-run screens the block (icon,
/// heading, words, buttons) sits in the middle of the window's visible area (under the bar), top to bottom as well as
/// side to side. Set per screen by `OnboardingFlow` (the Mac's first-run window only; not the Add Gateway sheet).
@MainActor @Observable final class FirstRunLayout {
    var centred = false
}

/// A first-run screen's scroll view: when its screen is centred and the block fits, the block sits in the middle of the
/// visible area and follows the window as it resizes; a block taller than the window scrolls from the top, as before.
struct FirstRunScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(FirstRunLayout.self) private var layout: FirstRunLayout?
    @State private var visible: CGFloat = 0

    var body: some View {
        let centred = layout?.centred == true
        ScrollView {
            content
                .frame(maxWidth: .infinity, minHeight: centred ? visible : nil, alignment: centred ? .center : .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visible = $0 }
    }
}

extension View {
    /// The block's own padding above and below: even when centred (so the middle is the block's), else as given.
    func firstRunVerticalPadding(top: CGFloat, bottom: CGFloat, centred: Bool, even: CGFloat = 24) -> some View {
        padding(.top, centred ? even : top).padding(.bottom, centred ? even : bottom)
    }
}

// MARK: - Page

/// Measure the available column before applying the side insets. A narrow sheet
/// or a split pane can have the same size class as a full-width iPad page.
private struct ConnectionPageMargins: ViewModifier {
    let mac: CGFloat
    @State private var inset = InkBotSpacing.inset(InkBotSpacing.narrowWidth)

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content.padding(.horizontal, mac)
        #else
        content.padding(.horizontal, inset)
            .settingsColumnInset($inset)
        #endif
    }
}

extension View {
    func connectionPageMargins(mac: CGFloat = dp(24)) -> some View {
        modifier(ConnectionPageMargins(mac: mac))
    }
}

/// One guide screen: the heading (content, not the bar: DECISION D4), the screen's parts, and its error line. The way
/// on (`footer`: Next, Sign In) is pinned under the words on the page colour, as on the welcome (UX study #123), so the
/// next thing to tap is in the same place on every screen and never below the fold. At the accessibility text sizes
/// two pinned buttons would take half the screen, so there the way on ends the page instead.
/// [Mac calls 2026-11-17] Owner's call (Q19): on the Mac the way on always ends the page, right under the words, as
/// the sign-in screen's Continue does. Compact-height windows also scroll the footer with the content.
struct GuidePage<Content: View, Footer: View>: View {
    let id: String
    let heading: String
    var error: String = ""
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(FirstRunLayout.self) private var layout: FirstRunLayout?

    @Environment(\.verticalSizeClass) private var heightClass

    private var pinsFooter: Bool {
        Footer.self != EmptyView.self && !typeSize.isAccessibilitySize && heightClass != .compact && !DeviceWord.isMac
    }

    var body: some View {
        FirstRunScroll {
            VStack(alignment: .leading, spacing: dp(20)) {
                Text(heading)
                    .font(Font.inkBot(.title, weight: .inkBotBold))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(id)
                content
                if !error.isEmpty {
                    Label { Text(error) } icon: { Image(systemName: "exclamationmark.circle.fill") }
                        .font(Font.inkBot(.callout))
                        .foregroundStyle(Color.inkBotRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(id + ".error")
                        .transition(.opacity)
                }
                if Footer.self != EmptyView.self, !pinsFooter {
                    VStack(spacing: dp(12)) { footer }.padding(.top, dp(8))
                }
            }
            .frame(maxWidth: dp(440), alignment: .leading)
            .connectionPageMargins()
            .firstRunVerticalPadding(top: 8, bottom: 32, centred: layout?.centred == true)
            .frame(maxWidth: .infinity)
            .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.fade), fades: true), value: error)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pinsFooter {
                VStack(spacing: dp(12)) { footer }
                    .frame(maxWidth: dp(440))
                    .connectionPageMargins()
                    .padding(.vertical, dp(12))
                    .frame(maxWidth: .infinity)
                    .background(Color.inkBotPage.ignoresSafeArea(edges: .bottom))
            }
        }
        .background(Color.inkBotPage.ignoresSafeArea())
    }
}

extension GuidePage where Footer == EmptyView {
    init(id: String, heading: String, error: String = "", @ViewBuilder content: () -> Content) {
        self.init(id: id, heading: heading, error: error, content: content) { EmptyView() }
    }
}

// MARK: - Steps, notes, cards

struct GuideSteps: View {
    let steps: [String]
    @ScaledMetric(relativeTo: .body) private var badge: CGFloat = dp(28)

    var body: some View {
        VStack(alignment: .leading, spacing: dp(20)) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                GuideStepRow(number: index + 1, badge: badge) {
                    GuideParagraph(step, color: .inkBotLabel).accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(index + 1). \(GuideText.spoken(step))")
            }
        }
    }
}

/// A numbered row: the filled circle with its digit and whatever stands beside it.
struct GuideStepRow<Content: View>: View {
    let number: Int
    let badge: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(12)) {
            Text("\(number)")
                .font(Font.inkBot(.subheadline, weight: .inkBotBold))
                .foregroundStyle(Color.inkBotOnTintFill)   // [paper-ink]
                .frame(width: badge, height: badge)
                .background(Circle().fill(Color.inkBotTintFill))
                .accessibilityHidden(true)
            content
        }
    }
}

/// A filled card: wrapping text gets 14 pt above and below (the owner's row-padding rule).
struct GuideCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: dp(12)) { content }
            .padding(.vertical, dp(14))
            .padding(.horizontal, dp(16))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: InkBotShape.radius(14, .card), style: .continuous).fill(Color(uiColor: InkBotPalette.groupedCard)))
    }
}

struct GuideNote: View {
    let text: String
    var body: some View {
        GuideCard { GuideParagraph(text, font: .subheadline, color: .inkBotLabel) }
    }
}

/// A command or message as text to select: monospaced, wrapping anywhere.
struct GuideBlock: View {
    let text: String
    var id: String?

    var body: some View {
        Text(text)
            .font(Font.inkBotSystem(.footnote, design: .monospaced))
            .foregroundStyle(Color.inkBotLabel)
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(dp(12))
            .background(RoundedRectangle(cornerRadius: InkBotShape.radius(10, .control), style: .continuous).fill(Color(uiColor: InkBotPalette.fill3)))
            .accessibilityIdentifier(id ?? "")
    }
}

/// The `role="status"` line under a card's buttons; nothing while empty.
struct GuideStatusLine: View {
    let text: String
    let id: String

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color.inkBotLabel2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(id)
                .transition(.opacity)
        }
    }
}

/// A closed-at-first section (the web's `<details>`); its state lives as long as the screen is on the stack.
struct GuideDisclosure<Content: View>: View {
    let title: String
    let id: String
    @State private var open = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: dp(12)) {
            Button {
                Haptics.play(.selection)   // a fold, as folds elsewhere
                InkBotMotion.withAnimation(.smooth(duration: InkBotMotion.pane)) { open.toggle() }
            } label: {
                HStack(spacing: dp(8)) {
                    Text(title).font(Font.inkBot(.body)).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.inkBotTint)
                .frame(minHeight: dp(44))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            .accessibilityIdentifier(id)
            if open { content.transition(.opacity) }
        }
    }
}

/// The card with Copy and Send…: an optional command to read, one or two glass buttons of equal width (stacked when
/// they do not fit), the status line, and an optional "Show the message".
struct CommandCard<Extra: View>: View {
    let id: String
    var block: String?
    let copyTitle: String
    var shareTitle: String?
    let feedback: GuideFeedback
    @ViewBuilder var extra: Extra
    /// The Send… button's frame in the window: where an iPad's share popover points.
    @State private var shareFrame: CGRect = .zero

    var body: some View {
        GuideCard {
            if let block { GuideBlock(text: block, id: id + ".command") }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: dp(InkBotSpacing.controlGap)) { buttons }
                VStack(spacing: dp(InkBotSpacing.controlGap)) { buttons }
            }
            GuideStatusLine(text: feedback.status, id: id + ".status")
            extra
        }
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.fade), fades: true), value: feedback.status)
    }

    @ViewBuilder private var buttons: some View {
        GuideTintedButton(title: copyTitle, id: id + ".copy", fill: true) { feedback.copy() }
        if let shareTitle {
            GuideTintedButton(title: shareTitle, id: id + ".share", fill: true) { feedback.share(from: shareFrame) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { shareFrame = $0 }
        }
    }
}

extension CommandCard where Extra == EmptyView {
    init(id: String, block: String? = nil, copyTitle: String, shareTitle: String? = nil, feedback: GuideFeedback) {
        self.init(id: id, block: block, copyTitle: copyTitle, shareTitle: shareTitle, feedback: feedback) { EmptyView() }
    }
}

// MARK: - Buttons

/// A regular-size system glass button (Copy, Send…, Get Tailscale, Copy All Steps).
struct GuideTintedButton: View {
    let title: String
    let id: String
    var fill = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            // UX study #124: the words wrap rather than run off the card at the accessibility sizes. CommandCard's
            // ViewThatFits still measures them on one line, so they sit side by side only when both fit unwrapped.
            // There the label is at least 44 pt tall too; the default sizes keep 30, so no setup screen moves.
            Text(title)
                .font(Font.inkBot(.body, weight: .medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fill ? .infinity : nil, minHeight: typeSize.isAccessibilitySize ? dp(44) : dp(30))
                .padding(.horizontal, dp(4))
        }
        .inkBotGlassButtonStyle()
        .tint(Color.inkBotTint)
        .accessibilityIdentifier(id)
    }
}

/// The large action at the end of a screen: prominent glass for the way on, plain glass for the other way.
struct GuideActionButton: View {
    let title: String
    let id: String
    var prominent = true
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = dp(34)

    var body: some View {
        let button = Button(action: action) {
            Text(title).font(Font.inkBot(.headline)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: height)
        }
        .controlSize(.large)
        .accessibilityIdentifier(id)
        if prominent {
            button.inkBotGlassProminentButtonStyle().tint(Color.inkBotTint)
        } else if DeviceWord.isMac {
            // [macpass-settings2] The Mac's plain push button, as the prominent one above is its default push button:
            // iOS's glass capsule stood 48 pt tall under a 32 pt Get Started, and sat 14 pt off the bottom at 600 pt.
            button.inkBotBorderedButtonStyle()
        } else {
            button.inkBotGlassButtonStyle()
        }
    }
}

/// "This iPhone already uses Tailscale": turns the setup command and message into their `--private` kind (only on the
/// person's own Tailscale network, never on the internet). The choice carries to the screens after it.
struct GuideTailnetToggle: View {
    let reach: SetupReach
    let id: String
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let isOn = Binding(get: { reach.tailnetOnly }, set: { reach.tailnetOnly = $0 })
        // At the accessibility sizes the switch goes under the words: beside them it pushes the page past the screen.
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(10))) : AnyLayout(HStackLayout(spacing: dp(12)))
        GuideCard {
            layout {
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(OnboardingCopy.Tailnet.toggleTitle).font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel)
                    Text(OnboardingCopy.Tailnet.toggleText).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { isOn.wrappedValue.toggle() }
                // The switch says it all to VoiceOver: its label and hint are these words.
                .accessibilityHidden(true)
                Toggle(OnboardingCopy.Tailnet.toggleTitle, isOn: isOn)
                    .labelsHidden()
                    .accessibilityHint(OnboardingCopy.Tailnet.toggleText)
                    .accessibilityIdentifier(id)
            }
        }
    }
}

/// A row of the chooser: symbol, bold title, a line under it, a chevron; 76 pt at least, 14 pt above and below.
struct GuideChoiceRow: View {
    let symbol: String
    let title: String
    let text: String
    let id: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var icon: CGFloat = dp(36)

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(InkBotSpacing.itemGap)) {
                Image(systemName: symbol)
                    .font(Font.inkBot(.title2))
                    .foregroundStyle(Color.inkBotTint)
                    .frame(width: min(icon, 58))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(title).font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel)
                    Text(text).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingsChevron()
            }
            .padding(.vertical, dp(14))
            .padding(.horizontal, dp(16))
            .frame(maxWidth: .infinity, minHeight: dp(76), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle(rest: Color(uiColor: InkBotPalette.groupedCard), pressedFill: Color(uiColor: InkBotPalette.cellPressed), radius: InkBotShape.radius(14, .card)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

