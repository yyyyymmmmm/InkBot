import SwiftUI
import UIKit

/// Keep the phone drawer's controls aligned even when an inbox count or a longer
/// gateway name arrives. All content mirrors with the system reading direction.
@MainActor enum DrawerPhoneStyle {
    // Resolve the scrim once per appearance. Gestures adjust only its opacity.
    static let scrim = UIColor { @Sendable traits in
        if traits.userInterfaceStyle == .dark { return UIColor(white: 0, alpha: 0.32) }
        return UIColor(red: 12 / 255, green: 15 / 255, blue: 20 / 255, alpha: 0.17) // scale-ok: day overlay from the drawer palette
    }
    static let highlightInset = NSDirectionalEdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8)
    static let highlightRadius: CGFloat = 12
    static let inset = InkBotSpacing.sectionGap
    static let glyphWidth: CGFloat = 28
    static let gap = InkBotSpacing.itemGap

    static func rowFont(_ traits: UITraitCollection) -> UIFont {
        InkBotFont.scaled(16, weight: .regular, like: .body, cap: 26,
                          category: traits.preferredContentSizeCategory)
    }

    static func rowHeight(_ traits: UITraitCollection) -> CGFloat {
        max(51, ceil(rowFont(traits).lineHeight) + InkBotSpacing.regionGap)
    }

    static func glyphFrame(in bounds: CGRect, rtl: Bool) -> CGRect {
        CGRect(x: rtl ? bounds.maxX - inset - glyphWidth : inset, y: 0, width: glyphWidth, height: bounds.height)
    }
}

/// The same section marker is used above the fixed management rows and
/// above both groups in the scrolling list. Only the rows are interactive.
final class DrawerPhoneSection: UIView {
    private let title = UILabel()
    private let divider = UIView()

    static func height(in traits: UITraitCollection) -> CGFloat {
        ceil(font(in: traits).lineHeight) + InkBotSpacing.cardInset + InkBotSpacing.fieldGap
    }

    private static func font(in traits: UITraitCollection) -> UIFont {
        InkBotFont.scaled(13, weight: .medium, like: .footnote, cap: 20,
                          category: traits.preferredContentSizeCategory)
    }

    init(_ id: String, title text: String) {
        super.init(frame: .zero)
        // Expose the label itself. UITableView wraps section header views
        // and can replace the container's spoken label with an empty title.
        isAccessibilityElement = false
        isUserInteractionEnabled = false
        title.text = text
        title.textColor = InkBotPalette.settingsHint
        title.isAccessibilityElement = true
        title.accessibilityIdentifier = "inkbot.drawer.group." + id
        title.accessibilityTraits.insert(.header)
        title.font = Self.font(in: traitCollection)
        divider.backgroundColor = InkBotPalette.settingsHair
        addSubview(divider)
        addSubview(title)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self,
                                 ThemeGenerationTrait.self]) { (section: DrawerPhoneSection, _) in
            section.title.font = Self.font(in: section.traitCollection)
            section.invalidateIntrinsicContentSize()
            section.setNeedsLayout()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height(in: traitCollection))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let content = bounds.insetBy(dx: DrawerPhoneStyle.inset, dy: 0)
        divider.frame = CGRect(x: content.minX, y: 0, width: content.width,
                               height: min(1, 2 / max(1, traitCollection.displayScale)))
        title.frame = CGRect(x: content.minX, y: InkBotSpacing.cardInset,
                             width: content.width, height: ceil(title.font.lineHeight))
    }
}

/// Fixed and scrolling actions share a pressed surface. Preserve the contrast
/// of text, badges and icons while a finger is resting on the row.
class DrawerMenuButton: UIButton {
    private let pressedSurface = UIView()
    var pressedInset: CGFloat { DrawerPhoneStyle.highlightInset.leading }

    override init(frame: CGRect) {
        super.init(frame: frame)
        pressedSurface.isUserInteractionEnabled = false
        pressedSurface.isHidden = true
        pressedSurface.backgroundColor = InkBotPalette.cellPressed
        pressedSurface.layer.cornerCurve = .continuous
        pressedSurface.layer.cornerRadius = DrawerPhoneStyle.highlightRadius
        addSubview(pressedSurface)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { pressedSurface.isHidden = !isHighlighted }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pressedSurface.frame = bounds.insetBy(dx: pressedInset, dy: DrawerPhoneStyle.highlightInset.top)
    }
}

/// The identity is a single menu target. The gateway is secondary context, never
/// a traffic light for transient connection changes.
final class DrawerAgentButton: DrawerMenuButton {
    // The header itself is already inset relative to the list.
    override var pressedInset: CGFloat { super.pressedInset - DrawerPhoneStyle.inset }
    private let face = HeadView(frame: .zero)
    private let name = UILabel()
    private let gateway = UILabel()
    private let arrow = UIImageView(image: UIImage(systemName: "chevron.down",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        isPointerInteractionEnabled = true
        isAccessibilityElement = true
        for child in [face, name, gateway, arrow] as [UIView] {
            child.isUserInteractionEnabled = false
            child.isAccessibilityElement = false
            addSubview(child)
        }
        name.textColor = InkBotPalette.label
        gateway.textColor = InkBotPalette.settingsHint
        arrow.tintColor = InkBotPalette.settingsChevron
        arrow.contentMode = .center
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ bot: Bot?, account: GatewayAccount?) {
        let label = bot?.name ?? "InkBot"
        let subtitle = account?.label.trimmingCharacters(in: .whitespacesAndNewlines)
        name.text = label
        gateway.text = subtitle == label ? nil : subtitle
        accessibilityLabel = label
        accessibilityValue = gateway.text
        face.isHidden = bot == nil
        if let bot {
            face.configure(raw: bot.head, profile: bot.id, accountId: account?.id)
        }
        updateFonts()
    }

    func updateFonts() {
        let category = traitCollection.preferredContentSizeCategory
        name.font = InkBotFont.scaled(18, weight: .semibold, like: .headline, cap: 28, category: category)
        gateway.font = InkBotFont.scaled(13, like: .footnote, cap: 20, category: category)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private var subtitleHeight: CGFloat {
        (gateway.text ?? "").isEmpty ? 0 : ceil(gateway.font.lineHeight) + InkBotSpacing.titleGap
    }
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: max(56, ceil(name.font.lineHeight) + subtitleHeight + 12))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let side: CGFloat = 46
        let lead = face.isHidden ? 0 : side + DrawerPhoneStyle.gap
        let available = max(0, bounds.width - lead)
        let nameWidth = min(ceil(name.intrinsicContentSize.width), max(0, available - 24))
        let line = ceil(name.font.lineHeight)
        let y = floor((bounds.height - line - subtitleHeight) / 2)
        face.frame = CGRect(x: rtl ? bounds.width - side : 0, y: (bounds.height - side) / 2, width: side, height: side)
        name.frame = CGRect(x: rtl ? available - nameWidth : lead, y: y, width: nameWidth, height: line)
        arrow.frame = CGRect(x: rtl ? name.frame.minX - 24 : name.frame.maxX + 4, y: y, width: 20, height: line)
        gateway.frame = CGRect(x: rtl ? 0 : lead, y: y + line + InkBotSpacing.titleGap,
                               width: available, height: max(0, subtitleHeight - InkBotSpacing.titleGap))
    }
}

final class DrawerPhoneAction: DrawerMenuButton {
    private let glyph: UIImageView
    private let caption = UILabel()
    private var accessory: (any UIView & UIContentView)?
    private var accessoryWidth: CGFloat = 0

    init(_ id: String, symbol: String, title: String, run: @escaping @MainActor () -> Void) {
        glyph = UIImageView(image: InkGlyph.image(symbol, size: 23) ?? UIImage(systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)))
        super.init(frame: .zero)
        isPointerInteractionEnabled = true
        accessibilityIdentifier = "inkbot.drawer." + id
        accessibilityLabel = title
        isAccessibilityElement = true
        glyph.contentMode = .center
        glyph.tintColor = InkBotPalette.navIcon
        caption.textColor = InkBotPalette.label
        caption.text = title
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.8
        for view in [glyph, caption] as [UIView] {
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            addSubview(view)
        }
        addAction(UIAction { _ in run() }, for: .primaryActionTriggered)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The whole row stays a single target, including the rings and their overflow count.
    func showSubscriptions(_ accounts: [SubscriptionAccount], stale: Bool) {
        let title = accounts.isEmpty
            ? String(localized: "inkbot.drawer.usage", defaultValue: "Usage Statistics")
            : String(localized: "Usage & Quota")
        caption.text = title
        accessibilityLabel = title
        accessibilityValue = accounts.isEmpty ? nil : SubscriptionPair.accessibilityText(accounts, stale: stale)
        defer { setNeedsLayout() }
        guard !accounts.isEmpty else {
            accessory?.removeFromSuperview()
            accessory = nil
            return
        }
        // Leave the label as much room as possible at larger Dynamic Type sizes.
        accessoryWidth = accounts.count == 1 ? 30 : accounts.count == 2 ? 60 : 92
        let configuration = UIHostingConfiguration {
            SubscriptionPair(accounts: accounts, stale: stale)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.margins(.all, 0)
        if let accessory {
            accessory.configuration = configuration
        } else {
            let pair = configuration.makeContentView()
            pair.isUserInteractionEnabled = false
            pair.accessibilityElementsHidden = true
            addSubview(pair)
            accessory = pair
        }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: DrawerPhoneStyle.rowHeight(traitCollection))
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        glyph.frame = DrawerPhoneStyle.glyphFrame(in: bounds, rtl: rtl)
        caption.font = DrawerPhoneStyle.rowFont(traitCollection)
        var start = rtl ? DrawerPhoneStyle.inset : glyph.frame.maxX + DrawerPhoneStyle.gap
        var end = rtl ? glyph.frame.minX - DrawerPhoneStyle.gap : bounds.width - DrawerPhoneStyle.inset
        if let accessory {
            let width = min(accessoryWidth, max(0, floor((end - start) * 0.46)))
            accessory.frame = CGRect(x: rtl ? start : end - width, y: 0, width: width, height: bounds.height)
            if rtl { start += width + InkBotSpacing.fieldGap }
            else { end -= width + InkBotSpacing.fieldGap }
        }
        caption.frame = CGRect(x: start, y: 0, width: max(0, end - start), height: bounds.height)
    }
}
