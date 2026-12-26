#if targetEnvironment(macCatalyst)
import UIKit

/// The first row aligns the original search and compose controls with the window. The brand lives below
/// them and is separate from the live agent photos on the message and agent lists.
@MainActor
final class MacSidebarHeader: UIView {
    static var totalHeight: CGFloat { MacGlassShell.topBarHeight + max(52, (60 * MacSidebar.chrome).rounded()) }
    private let brand = UILabel()
    private let mark = UIImageView(image: UIImage(named: "AppIcon-Preview"))

    private let searchButton = HeaderIconButton(symbol: "magnifyingglass", label: String(localized: "Search"), tip: KeyCommands.tooltip(String(localized: "Search or jump to…"), for: KeyCommands.openQuickly), id: "mac-sidebar.search")
    private let composeButton = HeaderIconButton(symbol: "square.and.pencil", label: String(localized: "New Chat"), tip: KeyCommands.tooltip(String(localized: "New Chat"), for: KeyCommands.newChat), id: "mac-sidebar.compose")

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "mac-sidebar.tools"
        backgroundColor = .clear
        isOpaque = false

        searchButton.addAction(UIAction { _ in
            UIApplication.shared.sendAction(KeyCommands.openQuickly, to: UIApplication.shared.delegate, from: nil, for: nil)
        }, for: .touchUpInside)
        composeButton.addAction(UIAction { _ in
            UIApplication.shared.sendAction(KeyCommands.newChat, to: UIApplication.shared.delegate, from: nil, for: nil)
        }, for: .touchUpInside)

        brand.text = "InkBot"
        brand.adjustsFontSizeToFitWidth = true
        brand.accessibilityTraits = .header
        mark.contentMode = .scaleAspectFit
        mark.clipsToBounds = true
        mark.layer.cornerCurve = .continuous
        addSubview(mark)
        addSubview(brand)
        addSubview(searchButton)
        addSubview(composeButton)
        // [mac-crisp] Follow the window buttons' middle once the NSWindow is found.
        NotificationCenter.default.addObserver(self, selector: #selector(chromeWindowAttached), name: MacGlassShell.didAttachWindow, object: nil)

        let drag = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
        drag.delegate = self
        addGestureRecognizer(drag)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self]) { (view: MacSidebarHeader, _) in
            view.recolor()
        }
        recolor()
    }

    @objc private func chromeWindowAttached() { setNeedsLayout() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let topH = MacGlassShell.topBarHeight
        let btnSize = min(topH - dp(8), (34 * MacSidebar.chrome).rounded())
        let midY = MacGlassShell.chromeMidY(in: self, height: topH)
        let inset = MacSidebar.inset

        let row = max(0, bounds.height - topH)
        let side = min(max(0, row - 8), max(32, (44 * MacSidebar.chrome).rounded()))
        let leading = max(inset, 14)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let gap = InkBotSpacing.itemGap
        mark.frame = CGRect(x: rtl ? bounds.width - leading - side : leading, y: topH + ((row - side) / 2).rounded(), width: side, height: side)
        mark.layer.cornerRadius = side * 0.24
        brand.textAlignment = rtl ? .right : .left
        brand.frame = CGRect(x: rtl ? leading : mark.frame.maxX + gap, y: topH,
                             width: max(0, bounds.width - side - gap - 2 * leading), height: row)
        let composeX = bounds.width - inset - btnSize
        let searchX = composeX - MacSpacing.xs - btnSize
        composeButton.frame = CGRect(x: composeX, y: (midY - btnSize / 2).rounded(), width: btnSize, height: btnSize)
        searchButton.frame = CGRect(x: searchX, y: (midY - btnSize / 2).rounded(), width: btnSize, height: btnSize)
    }

    func recolor() {
        brand.font = MacSidebar.font(24, weight: .semibold)
        brand.minimumScaleFactor = MacSidebar.shrink(brand.font, least: 0.85)
        brand.textColor = InkBotPalette.label
        searchButton.recolor()
        composeButton.recolor()
        setNeedsLayout()
    }

    @objc private func handleDrag(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began {
            MacGlassShell.beginWindowDrag(for: window)
        }
    }
}

extension MacSidebarHeader: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v = touch.view
        while let current = v, current !== self {
            if current is UIControl { return false }
            v = current.superview
        }
        return true
    }
}

// MARK: - Top Row Icon Button

@MainActor
private final class HeaderIconButton: UIControl {
    private let bg = UIView()
    private let icon = UIImageView()
    private let symbolName: String
    private var isPointerOver = false

    init(symbol: String, label: String, tip: String, id: String) {
        self.symbolName = symbol
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = id
        accessibilityLabel = label
        toolTip = tip
        MacTitleBarClick.markInteractive(self)
        MacHover.drawsOwnHover(self)

        bg.isUserInteractionEnabled = false
        bg.layer.cornerRadius = dp(8)
        bg.layer.cornerCurve = .continuous
        addSubview(bg)

        icon.isUserInteractionEnabled = false
        icon.contentMode = .center
        icon.image = UIImage(systemName: symbol, withConfiguration: MacGlyph.bar(weight: .medium))
        addSubview(icon)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover(_:))))
        recolor()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        bg.frame = bounds
        icon.frame = bounds
    }

    override var isHighlighted: Bool { didSet { recolor() } }

    @objc private func hover(_ g: UIHoverGestureRecognizer) {
        let next = g.state == .began || g.state == .changed
        guard next != isPointerOver else { return }
        isPointerOver = next
        recolor()
    }

    func recolor() {
        bg.layer.cornerRadius = InkBotShape.radius(MacRadius.control, .control)
        icon.image = UIImage(systemName: symbolName, withConfiguration: MacGlyph.bar(weight: .medium))
        let dark = traitCollection.userInterfaceStyle == .dark
        icon.tintColor = isPointerOver ? InkBotPalette.label : InkBotPalette.label.withAlphaComponent(dark ? 0.68 : 0.60)
        if isHighlighted {
            bg.backgroundColor = InkBotPalette.label.withAlphaComponent(dark ? 0.14 : 0.09)
        } else if isPointerOver {
            bg.backgroundColor = InkBotPalette.label.withAlphaComponent(dark ? 0.08 : 0.055)
        } else {
            bg.backgroundColor = .clear
        }
    }
}
#endif
