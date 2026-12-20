// Shared content surfaces use the solid theme colour. Wallpaper cards are disabled.

import SwiftUI
import UIKit

/// Internal rendering variants only; no persisted or user-selectable style.
nonisolated enum SoftCardStyle: Sendable, Hashable {
    /// The skin's own grouped card colour, as a grouped page's rows draw it on a plain page: the picture shows only
    /// between the cards.
    case solid
    /// Liquid Glass with only a light veil of the theme's page colour (`SoftCard.glassTintAlpha`): the system reads the
    /// picture itself, so the glass stays see-through instead of carrying the 20–90 % the Tinted card needs.
    case glass
    /// iOS's plain blur of the picture under the theme's page colour at that density (the first Soft Cards).
    case tinted

    /// Independent surfaces keep the theme's solid content colour.
    static let standard = SoftCardStyle.solid
}

@MainActor enum SoftCard {
    /// The corners of every soft card.
    static var radius: CGFloat { InkBotShape.radius(InkBotRadius.card, .card) }
    /// The lightest and the densest a card gets.
    nonisolated static let densityRange = 0.2...0.9
    /// What the faintest words on a card must measure against it (WCAG).
    nonisolated static let contrast = 4.5

    /// A grouped row on a soft card: nothing of its own (the card is behind it), and the ink at `InkBotAlpha.pressed`
    /// (18 %) while pressed or selected — the same step the app's other fills use (was 8 %, which read as no feedback).
    static let rowClear = UIColor { @Sendable _ in .clear }
    static let rowPressed = UIColor { @Sendable traits in InkBotPalette.label.resolvedColor(with: traits).withAlphaComponent(InkBotAlpha.pressed) }
    /// [soft-card-type] The card's hairline rim: one step of ink, strong enough to give a card of the page's own tone
    /// a shape on a bright picture — `InkBotAlpha.borderStrong` (24 %) in light, `.border` (12 %) in dark.
    /// [contrast] Increase Contrast lifts the rim one stop of `InkBotAlpha.steps` (`heavier(_:)`): 0.24 → 0.32 in
    /// light, 0.12 → 0.18 in dark. The card keeps its light shadow there (`InkBotElevation`), so the heavier rim is
    /// what draws its outline.
    static let edge = UIColor { @Sendable traits in
        let base = traits.userInterfaceStyle == .dark ? InkBotAlpha.border : InkBotAlpha.borderStrong
        let high = traits.accessibilityContrast == .high || InkBotAccessibility.overrides.contrast
        return InkBotPalette.label.resolvedColor(with: traits).withAlphaComponent(high ? heavier(base) : base)
    }

    /// Liquid Glass supplies its own highlight; the opposite, ink-coloured hairline
    /// keeps a pale card legible on a pale wallpaper without a second bright rim.
    static let glassEdge = UIColor { @Sendable traits in
        let base = traits.userInterfaceStyle == .dark ? InkBotAlpha.selected : InkBotAlpha.border
        let high = traits.accessibilityContrast == .high || InkBotAccessibility.overrides.contrast
        return InkBotPalette.label.resolvedColor(with: traits).withAlphaComponent(high ? heavier(base) : base)
    }

    /// The next heavier stop of `InkBotAlpha.steps` above `alpha` (0.12 → 0.18, 0.24 → 0.32), for Increase Contrast.
    nonisolated static func heavier(_ alpha: CGFloat) -> CGFloat {
        InkBotAlpha.steps.first { $0 > alpha + 0.001 } ?? alpha
    }

    /// [soft-card-style] How much of the page colour a Glass card carries: only a light veil (10 %), not the 20–90 %
    /// the Tinted card needs for contrast — the system's Liquid Glass and the picture itself do the work.
    nonisolated static let glassTintAlpha: CGFloat = 0.10

    /// The light page-colour veil a Glass card carries, for `traits` (Light or Dark, the skin).
    static func glassTint(_ traits: UITraitCollection) -> UIColor {
        InkBotPalette.page.resolvedColor(with: traits).withAlphaComponent(glassTintAlpha)
    }

    /// The theme's page colour at the density this picture needs, for `traits` (Light or Dark, the skin).
    /// [bubble-card] `backdrop`: the picture the card stands on (a chat's reply stands on the chats').
    static func tint(_ traits: UITraitCollection, on backdrop: Backdrop = .app) -> UIColor {
        // On a plain grouped page use its card colour, not a veil tuned for a hypothetical photo.
        guard backdrop.shows else { return InkBotPalette.card.resolvedColor(with: traits).withAlphaComponent(1) }
        return InkBotPalette.page.resolvedColor(with: traits).withAlphaComponent(CGFloat(density(traits, on: backdrop)))
    }

    static let style: SoftCardStyle = .standard

    static func density(_ traits: UITraitCollection, on backdrop: Backdrop = .app) -> Double {
        let dark = traits.userInterfaceStyle == .dark
        let tone = backdrop.picture(for: traits).flatMap { picture in
            BackdropImages.shared.image(picture).map { SoftCardTone.of($0, picture: picture) }
        }
        let ink = InkBotPalette.label2.resolvedColor(with: traits)
        var alpha: CGFloat = 1
        ink.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        // No picture made yet: the worst one (white in the dark, black in the light).
        return density(picture: tone.map { dark ? $0.bright : $0.dark } ?? (dark ? 1 : 0), dim: Double(backdrop.shownDim) / 100,
                       page: luminance(InkBotPalette.page.resolvedColor(with: traits)), card: luminance(InkBotPalette.page.resolvedColor(with: traits)),
                       ink: luminance(ink.withAlphaComponent(1)), inkAlpha: Double(alpha))
    }

    /// The least density at which words in `ink` (at `inkAlpha` over the card) read at `contrast` on a card of
    /// luminance `card` over a picture whose hardest part for them is `picture`, under Dim's veil of the page colour.
    /// All luminances are linear (0…1); the layers are mixed as the screen mixes them, in sRGB.
    nonisolated static func density(picture: Double, dim: Double, page: Double, card: Double, ink: Double, inkAlpha: Double) -> Double {
        let under = dim * encoded(page) + (1 - dim) * encoded(picture)
        let cardTone = encoded(card), inkTone = encoded(ink)
        var density = densityRange.lowerBound
        while density < densityRange.upperBound {
            let surface = density * cardTone + (1 - density) * under
            let words = inkAlpha * inkTone + (1 - inkAlpha) * surface
            let a = decoded(words) + 0.05, b = decoded(surface) + 0.05
            if max(a, b) / min(a, b) >= contrast { return density }
            density += 0.02
        }
        return densityRange.upperBound
    }

    nonisolated static func encoded(_ linear: Double) -> Double {
        let value = min(max(linear, 0), 1)
        return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    nonisolated static func decoded(_ tone: Double) -> Double {
        let value = min(max(tone, 0), 1)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    static func luminance(_ color: UIColor) -> Double {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * decoded(Double(r)) + 0.7152 * decoded(Double(g)) + 0.0722 * decoded(Double(b))
    }
}

/// How bright and how dark a picture gets, as a card sees it: the picture drawn small (which evens out fine detail, as
/// the card's blur does), then its brightest and darkest tenths.
nonisolated struct SoftCardTone: Sendable, Equatable {
    var bright: Double
    var dark: Double

    @MainActor private static var known: [BackdropPicture: SoftCardTone] = [:]

    @MainActor static func of(_ image: UIImage, picture: BackdropPicture) -> SoftCardTone {
        if let tone = known[picture] { return tone }
        let tone = image.cgImage.map(measure) ?? SoftCardTone(bright: 1, dark: 0)
        if known.count > 8 { known.removeAll() }
        known[picture] = tone
        return tone
    }

    static func measure(_ image: CGImage) -> SoftCardTone {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return SoftCardTone(bright: 1, dark: 0) }
        var tones: [Double] = []
        tones.reserveCapacity(side * side)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = SoftCard.decoded(Double(pixels[index]) / 255), g = SoftCard.decoded(Double(pixels[index + 1]) / 255)
            let b = SoftCard.decoded(Double(pixels[index + 2]) / 255)
            tones.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
        }
        tones.sort()
        let tenth = max(1, tones.count / 10)
        return SoftCardTone(bright: tones.suffix(tenth).reduce(0, +) / Double(tenth), dark: tones.prefix(tenth).reduce(0, +) / Double(tenth))
    }
}

/// The surface itself. `shape` picks its corners; `open` sides run on into a neighbour (no corners, no edge there).
final class SoftCardSurface: UIView {
    enum Shape { case card, capsule }
    struct Sides: OptionSet { let rawValue: Int; static let top = Sides(rawValue: 1); static let bottom = Sides(rawValue: 2) }

    var shape: Shape = .card { didSet { setNeedsLayout() } }
    var open: Sides = [] { didSet { setNeedsLayout() } }
    /// [bubble-card] A chat bubble's own corner instead of the cards' (Chat Bubbles › Style › Card).
    var radius: CGFloat? { didSet { if radius != oldValue { setNeedsLayout() } } }
    /// [bubble-card] The picture this card stands on: the app's, or the chats' for a reply.
    var backdrop: Backdrop = .app { didSet { if backdrop !== oldValue { paint() } } }

    /// [soft-card-type] The card's own surface — its blur, colour, glass and hairline — cut to its corners. A view of
    /// its own, so the surface itself can carry `InkBotElevation.card`'s shadow outside those corners.
    private let body = UIView()
    private var blur: UIVisualEffectView?
    private let tint = UIView()
    private let rim = UIView()
    /// [soft-card-style] Glass: made the first time it is picked.
    private var glass: UIVisualEffectView?
    /// The glass's tint last painted: a new glass effect is only made when it changes.
    private var paintedGlassTint: UIColor?
    private var watches: [NSObjectProtocol] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        body.isUserInteractionEnabled = false
        body.clipsToBounds = true
        body.layer.cornerCurve = .continuous
        addSubview(body)
        rim.layer.cornerCurve = .continuous
        rim.isUserInteractionEnabled = false
        for view in [tint, rim] as [UIView] { body.addSubview(view) }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitAccessibilityContrast.self]) { (view: SoftCardSurface, _) in
            view.paint()
        }
        for name in [Backdrop.didChange, Backdrop.pictureReady, Theme.didChange, UIAccessibility.reduceTransparencyStatusDidChangeNotification] {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.paint() }
            })
        }
        paint()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit { watches.forEach(NotificationCenter.default.removeObserver) }

    /// [soft-card-style] What the surface is made of for each style (Theme › App Background › Soft Cards › Style):
    /// - Tinted: the blur, the page colour at the picture's density over it, the hairline.
    /// - Solid: the skin's grouped card colour, whole, and the hairline (a card on a picture of its own tone).
    /// - Glass: native Liquid Glass, a light theme tint, and a single pixel of ink at its edge.
    private func paint() {
        let style = SoftCard.style
        if style == .tinted {
            let b = blur ?? {
                let view = UIVisualEffectView(effect: DesktopFrost.blur())
                view.isUserInteractionEnabled = false
                body.insertSubview(view, at: 0)
                blur = view
                setNeedsLayout()
                return view
            }()
            if b.effect == nil { b.effect = DesktopFrost.blur() }
            b.isHidden = false
        } else if let blur {
            blur.isHidden = true
            if blur.effect != nil { blur.effect = nil }
        }
        tint.isHidden = style == .glass
        switch style {
        case .tinted: tint.backgroundColor = SoftCard.tint(traitCollection, on: backdrop)
        case .solid: tint.backgroundColor = InkBotPalette.card.resolvedColor(with: traitCollection).withAlphaComponent(1)
        case .glass: break
        }
        rim.layer.borderColor = (style == .glass ? SoftCard.glassEdge : SoftCard.edge).resolvedColor(with: traitCollection).cgColor
        let glassTint = style == .glass ? SoftCard.glassTint(traitCollection) : nil
        if style == .glass, glass == nil {
            let view = UIVisualEffectView(effect: nil)
            view.isUserInteractionEnabled = false
            body.insertSubview(view, at: 0)
            glass = view
            setNeedsLayout()
        }
        glass?.isHidden = style != .glass
        if let glass, let glassTint, paintedGlassTint != glassTint || glass.effect == nil {
            if glass.effect == nil { glass.effect = UIBlurEffect(style: .systemUltraThinMaterial) }
            glass.contentView.backgroundColor = glassTint
        }
        paintedGlassTint = glassTint
        // The shadow's depth (light or dark) is read when the card lays out again.
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { paint() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = shape == .capsule ? bounds.height / 2 : min(self.radius ?? SoftCard.radius, min(bounds.width, bounds.height) / 2)
        var corners: CACornerMask = []
        var rounded: UIRectCorner = []
        if !open.contains(.top) { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]); rounded.formUnion([.topLeft, .topRight]) }
        if !open.contains(.bottom) { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]); rounded.formUnion([.bottomLeft, .bottomRight]) }
        body.frame = bounds
        body.layer.cornerRadius = radius
        body.layer.maskedCorners = corners
        blur?.frame = body.bounds
        tint.frame = body.bounds
        // The edge runs off an open side, where the card's own clipping cuts it.
        let line = InkBotShape.line(1 / max(traitCollection.displayScale, 2))   // [Mac AAA 2026-11-16] one whole pixel on the Mac
        var frame = body.bounds
        if open.contains(.top) { frame.origin.y -= radius + 2; frame.size.height += radius + 2 }
        if open.contains(.bottom) { frame.size.height += radius + 2 }
        rim.frame = frame
        rim.layer.cornerRadius = radius
        rim.layer.borderWidth = SoftCard.style == .glass ? 0.5 : line
        if let glass {
            glass.frame = frame
        }
        // [soft-card-type] A card stands a step over the picture, as iOS's grouped cards do: a soft key shadow
        // (`InkBotElevation.card`), flat on the Desktop Look. [contrast] Under Increase Contrast it keeps that light
        // shadow, and `SoftCard.edge`'s heavier rim draws the outline.
        lift(radius: radius, rounded: rounded)
    }

    /// [soft-card-type] See `layoutSubviews`. The shadow follows the card's own corners: an open side is square.
    private func lift(radius: CGFloat, rounded: UIRectCorner) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        InkBotElevation.apply(.card, to: self, radius: radius)
        guard layer.shadowOpacity > 0 else { return }
        if SoftCard.style == .glass {
            layer.shadowOpacity = 0.15
            layer.shadowRadius = 15
            layer.shadowOffset = CGSize(width: 0, height: 4)
        }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, byRoundingCorners: rounded, cornerRadii: CGSize(width: radius, height: radius)).cgPath
    }
}

/// The surface behind a SwiftUI view (`inkBotPictureBacking`).
struct SoftCardBackground: UIViewRepresentable {
    var capsule = false
    /// [bubble-card] A chat bubble's corner, on the chats' picture (the Chat Bubbles preview).
    var bubbleRadius: CGFloat?
    func makeUIView(context: Context) -> SoftCardSurface {
        let surface = SoftCardSurface()
        updateUIView(surface, context: context)
        return surface
    }
    func updateUIView(_ surface: SoftCardSurface, context: Context) {
        surface.shape = capsule ? .capsule : .card
        surface.radius = bubbleRadius
        surface.backdrop = bubbleRadius == nil ? .app : .chats
    }
}
