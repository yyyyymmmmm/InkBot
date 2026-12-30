// One model-panel anchor: a provider icon at rest, a model and effort summary while
// editing, or a fitted name-only capsule when used outside the adaptive bar.

import UIKit

final class ModelChip: UIControl {
    /// The standalone bubble speaks the effort; the editing toolbar also draws it.
    struct Title: Equatable {
        var name: String
        var effort: String?
        /// The name without its tag ("Gemini 3 Pro" for "Gemini 3 Pro Preview"), for when even the name alone doesn't fit.
        var bareName: String? = nil
        var provider: String = ""
        var modelID: String = ""
    }

    var title: Title? { didSet { if title != oldValue { relabel(); setNeedsLayout() } } }
    var onTap: (() -> Void)?

    enum Presentation { case bubble, icon, toolbar }
    var presentation: Presentation = .bubble {
        didSet { if presentation != oldValue { setNeedsLayout() } }
    }
    private var logoSide: CGFloat { ComposerView.phoneBar ? 15 : 19 }
    private weak var fadingContent: UIView?

    /// Keep the live control as the panel anchor. Only its old pixels remain at the
    /// former slot while the keyboard moves the whole row vertically.
    func place(_ next: Presentation, in target: CGRect) {
        guard ComposerView.phoneBar, presentation != next else {
            presentation = next
            frame = target
            return
        }
        fadingContent?.removeFromSuperview()
        let animate = presentation != .bubble && !isHidden && window != nil
            && UIView.areAnimationsEnabled && !InkBotMotion.reduced
        let outgoing = animate ? snapshotView(afterScreenUpdates: false) : nil
        let oldFrame = frame
        UIView.performWithoutAnimation {
            if let outgoing {
                outgoing.frame = oldFrame
                outgoing.isUserInteractionEnabled = false
                outgoing.accessibilityElementsHidden = true
                superview?.insertSubview(outgoing, belowSubview: self)
                fadingContent = outgoing
            }
            presentation = next
            frame = CGRect(x: target.minX, y: oldFrame.minY, width: target.width, height: target.height)
            layoutIfNeeded()
            alpha = animate ? 0 : 1
        }
        center.y = target.midY
        guard animate else { return }
        // Do not inherit the enclosing keyboard / row resize duration.
        let options: UIView.AnimationOptions = [.overrideInheritedDuration, .overrideInheritedCurve, .allowUserInteraction]
        if let outgoing {
            outgoing.center.y = target.midY
            UIView.animate(withDuration: 0.08, delay: 0, options: options.union(.curveEaseIn)) { // motion-ok: opacity only
                outgoing.alpha = 0
            } completion: { _ in outgoing.removeFromSuperview() }
        }
        UIView.animate(withDuration: 0.15, delay: 0, options: options.union(.curveEaseOut)) { // motion-ok: opacity only
            self.alpha = 1
        }
    }

    private let logo = UIImageView()
    private let summary = UILabel()

    private let fill = ComposerGlassDisc()
    private let label = FitLabel()
    /// [mac] In the one bordered box (`ComposerView.oneBox`) the bubble is a quiet capsule of the look's fill:
    /// glass on the box's solid surface drew nothing (owner 2026-11-08: "work in the model selector").
    /// [refine 2026-12-08] On the Mac the name is plain words on the box's own fill, with no grey plate behind it at
    /// rest: it read without one, and the reference chat apps show the model that way. The pointer still lights its
    /// shape (`PointerEffects.surface`) and a click deepens that. The iPhone's Desktop text box keeps the capsule.
    var plain = false { didSet { if plain != oldValue { setNeedsLayout() } } }
    private let plainFill = UIView()
    private static let size: CGFloat = 15
    private var wordsFont: UIFont { InkBotFont.system(ofSize: Self.size) }
    /// Room either side of the words in a bubble fitted to them (its label sits 12 pt in, so the words get 10 more).
    private static let fittedPad: CGFloat = MacIdiom.pt(22)
    private var horizontalPad: CGFloat { Self.fittedPad }
    private var labelInset: CGFloat { dp(12) }

    /// The bubble's width in `room` at `height`: the name plus padding either side, never narrower than a capsule twice
    /// as long as it is high, never wider than the room.
    /// A name that doesn't fit takes the whole room and its shorter forms (`relabel`).
    func fittedWidth(in room: CGFloat, height: CGFloat) -> CGFloat {
        guard let title, room > 0 else { return 0 }
        let words = ceil(TextFit.oneLineWidth(attributed(title.name, wordsFont)))
        let floor = 2 * height
        return min(room, max(floor, words + 2 * horizontalPad)).rounded()
    }

    /// [Mac AAA 2026-11-16] The narrowest bubble whose words keep their full size: the shortest of the name's forms
    /// (`relabel`) and the label's padding either side. The Mac's box hides the bubble when it has less room (a narrow chat
    /// pane beside an open task drew the name at a fraction of its size), rather than shrinking or cutting the words.
    func fullSizeWidth() -> CGFloat {
        guard let title else { return 0 }
        let font = wordsFont
        var names = [title.name]
        if let bare = title.bareName, !bare.isEmpty { names.append(bare) }
        names.append(ModelNames.compactModelName(title.bareName.flatMap { $0.isEmpty ? nil : $0 } ?? title.name))
        let narrowest = names.map { ceil(TextFit.oneLineWidth(attributed($0, font))) }.min() ?? 0
        return narrowest + 2 * labelInset + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        plainFill.isUserInteractionEnabled = false
        plainFill.isHidden = true
        addSubview(plainFill)
        addSubview(fill)
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(label)
        logo.contentMode = .scaleAspectFit
        addSubview(logo)
        summary.lineBreakMode = .byTruncatingMiddle
        addSubview(summary)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Model")
        accessibilityIdentifier = "composer.model"
        showsLargeContentViewer = true
        addInteraction(UILargeContentViewerInteraction())
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        // [mac] Feel list B: the bubble is wider than the app's hover reaches (72 pt); its own capsule, lit.
        // [Mac AAA 2026-11-17] Q21: a pill, so the Desktop Look's pill corner.
        PointerEffects.surface(self, pill: true, above: fill)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitPreferredContentSizeCategory.self]) { (chip: ModelChip, _) in
            chip.relabel()
            chip.setNeedsLayout()   // Q21: the fill's corners follow the look
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            if presentation != .bubble {
                logo.alpha = PointerEffects.dim(isHighlighted, to: 0.6)
                summary.alpha = logo.alpha
                return
            }
            if plain { plainFill.alpha = PointerEffects.dim(isHighlighted, to: 0.6); return }
            fill.press(isHighlighted)
        }
    }

    /// While the model panel is open its words take the tint, as the thing the panel came out of. The glass stays
    /// as it is: filled with the tint it was a second blue mass beside Send (owner 2026-10-31: "too visually heavy").
    override var isSelected: Bool { didSet { if isSelected != oldValue { recolor() } } }

    private func recolor() {
        UIView.transition(with: label, duration: InkBotMotion.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) {   // motion-ok: a cross-fade
            self.relabel()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fill.bounds = CGRect(origin: .zero, size: bounds.size)
        fill.center = CGPoint(x: bounds.midX, y: bounds.midY)
        fill.isHidden = plain || presentation != .bubble
        plainFill.isHidden = !plain || DeviceWord.isMac || presentation != .bubble
        label.isHidden = presentation != .bubble
        logo.isHidden = presentation == .bubble
        summary.isHidden = presentation != .toolbar
        if presentation != .bubble {
            let side = logoSide
            let x = presentation == .icon ? (bounds.width - side) / 2 : (ComposerView.phoneBar ? 7 : 3)
            let rect = CGRect(x: x, y: (bounds.height - side) / 2, width: side, height: side)
            logo.frame = ComposerView.phoneBar ? rect : rect.integral
            let start = logo.frame.maxX + (ComposerView.phoneBar ? 6 : 7)
            summary.frame = CGRect(x: start, y: 0, width: max(0, bounds.width - start - 3), height: bounds.height)
            relabel()
            return
        }
        if !plainFill.isHidden {
            plainFill.frame = bounds
            // [Mac AAA 2026-11-17] Q21, owner: the Desktop Look's box corner, not a round pill (`InkBotShape.radius`), as
            // its hover.
            plainFill.layer.cornerRadius = InkBotShape.radius(bounds.height / 2, .pill)
            plainFill.layer.cornerCurve = .continuous
            plainFill.backgroundColor = ChatPalette.fill3
        }
        let inset = labelInset
        label.frame = bounds.insetBy(dx: inset, dy: 0)
        relabel()
    }

    /// The first of these that fits on one line, each shrinking to 86 % at most: the name, the name without its tag,
    /// the name without its filler words. Failing all, the last shrinks as far as it must.
    private func relabel() {
        guard let title else {
            label.attributedText = nil
            logo.image = nil
            summary.text = nil
            accessibilityValue = nil
            largeContentTitle = nil
            return
        }
        let words = [title.name, title.effort].compactMap { $0 }.filter { !$0.isEmpty }
        accessibilityValue = words.joined(separator: ", ")
        largeContentTitle = words.joined(separator: " ")
        if presentation != .bubble {
            logo.image = ProviderLogo.image(provider: title.provider, modelId: title.modelID.isEmpty ? title.name : title.modelID,
                                            size: logoSide, traits: traitCollection)
            summary.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: InkBotFont.system(ofSize: ComposerView.phoneBar ? 13 : 14),
                                                                                 maximumPointSize: 22, compatibleWith: traitCollection)
            summary.textColor = isSelected ? ChatPalette.tint : ChatPalette.label2
            summary.text = words.joined(separator: " · ")
            return
        }
        let font = wordsFont
        let room = max(0, bounds.width - 2 * labelInset)
        var tries: [NSAttributedString] = [attributed(title.name, font)]
        if let bare = title.bareName, !bare.isEmpty, bare != title.name { tries.append(attributed(bare, font)) }
        let plain = title.bareName.flatMap { $0.isEmpty ? nil : $0 } ?? title.name
        let compact = ModelNames.compactModelName(plain)
        if compact != plain { tries.append(attributed(compact, font)) }
        var text = tries[tries.count - 1]
        // [Mac AAA 2026-11-16] The Mac's box takes the first form that fits at full size (its bubble is never narrower).
        let floor = self.plain ? 1 : TextFit.oneLineFloor
        if room > 0, let fits = tries.first(where: { TextFit.oneLineWidth($0) * floor <= room }) { text = fits }
        label.attributedText = text
    }

    private func attributed(_ name: String, _ font: UIFont) -> NSAttributedString {
        NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: isSelected ? ChatPalette.tint : ChatPalette.label])
    }

    #if DEBUG
    /// Tests: the words as drawn.
    var debugLabel: FitLabel { label }

    /// [Mac AAA 2026-11-17] `-InkBotDebugHoverModelChip YES`: the chip drawn hovered once it has been on screen 5 s (tours
    /// can't move the pointer), to photograph its hover's shape.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if targetEnvironment(macCatalyst)
        guard window != nil, UserDefaults.standard.bool(forKey: "InkBotDebugHoverModelChip") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.window != nil else { return }
            MacHover.debugHoverSurface(self)
        }
        #endif
    }
    #endif

    @objc private func tapped() {
        Haptics.play(.selection)
        onTap?()
    }
}
