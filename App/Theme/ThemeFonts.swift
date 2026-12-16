// desktoplook: the one place fonts are made (spec 3x-desktoplook §3.4, §5.1, §7). With the Desktop Look off every
// call returns exactly the system font it replaced. With it on: the desktop's sizes × the Dynamic Type ratio × UI Scale,
// in the skin's own typeface (`ThemeState.effectiveSansFamily`).

import CoreText
import os
import SwiftUI
import UIKit

nonisolated enum InkBotFont {
    private struct PreferredKey: Hashable {
        var generation: Int
        var bold: Bool
        var style: String
        var category: String
    }
    private struct SizedKey: Hashable {
        var generation: Int
        var bold: Bool
        var kind: UInt8   // 0=system, 1=mono, 2=monoDigit, 3=face, 4=monoFace, 5=monoDigitFace
        var sizeQ: Int    // size * 100 rounded
        var weightQ: Int  // weight.rawValue * 1000 rounded
    }
    private struct FontCacheStorage {
        var generation: Int = -1
        var preferred: [PreferredKey: UIFont] = [:]
        var sized: [SizedKey: UIFont] = [:]
    }
    private static let fontCache = OSAllocatedUnfairLock(initialState: FontCacheStorage())

    private static var canUseFontCache: Bool {
        #if DEBUG
        if ThemeTable.testSet != nil { return false }
        #endif
        return true
    }

    private static func cachedSized(kind: UInt8, size: CGFloat, weight: UIFont.Weight, build: () -> UIFont) -> UIFont {
        guard canUseFontCache else { return build() }
        let gen = ThemeTable.generation
        let key = SizedKey(generation: gen, bold: false, kind: kind, sizeQ: Int((size * 100).rounded()), weightQ: Int((weight.rawValue * 1000).rounded()))
        if let hit = fontCache.withLock({ s -> UIFont? in
            if s.generation != gen { s.generation = gen; s.preferred.removeAll(keepingCapacity: true); s.sized.removeAll(keepingCapacity: true); return nil }
            return s.sized[key]
        }) { return hit }
        let font = build()
        fontCache.withLock { s in
            if s.generation != gen { s.generation = gen; s.preferred.removeAll(keepingCapacity: true); s.sized.removeAll(keepingCapacity: true) }
            if s.sized.count > 256 { s.sized.removeAll(keepingCapacity: true) }
            s.sized[key] = font
        }
        return font
    }
    /// iOS's largest text setting over its default (AX5 body 53 pt / 17 pt): Dynamic Type × UI Scale never goes past it.
    static let ratioCap: CGFloat = 53.0 / 17.0

    /// The desktop's size and weight for a text style (phone-ui-desktop.css:67-113).
    static func desktopSpec(_ style: UIFont.TextStyle) -> (size: CGFloat, weight: UIFont.Weight) {
        switch style {
        case .largeTitle, .extraLargeTitle, .extraLargeTitle2: (22, .semibold)
        case .title1: (20, .semibold)
        case .title2: (18, .semibold)
        case .title3: (16, .semibold)
        case .headline: (15, .semibold)
        case .body: (15, .regular)
        case .callout: (14, .regular)
        case .subheadline: (13.5, .regular)
        case .footnote: (12.5, .regular)
        case .caption1: (12, .regular)
        case .caption2: (11, .regular)
        default: (15, .regular)
        }
    }

    /// Dynamic Type's ratio (the web's `--ios-s`): body at this size over body at the default size.
    static func dynamicRatio(_ traits: UITraitCollection?) -> CGFloat {
        // [mac-idiom] The Mac idiom's text styles are the Mac's (body 13) and it has no Dynamic Type: 1.
        if ThemeState.macIdiom { return 1 }
        return UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize / 17
    }

    /// [mac-idiom] The iPad's text style sizes and weights (iOS's Large, the default), which the rest of the app
    /// was tuned on. Under the Mac idiom `preferredFont` answers the Mac's own (body 13), so the iOS look makes its
    /// fonts from these instead and UI Scale (× 0.77 there, `ThemeState.macBase`) puts them on the same screen sizes.
    static func iPadStyle(_ style: UIFont.TextStyle) -> (size: CGFloat, weight: UIFont.Weight) {
        switch style {
        case .extraLargeTitle: (36, .bold)
        case .extraLargeTitle2: (28, .bold)
        case .largeTitle: (34, .regular)
        case .title1: (28, .regular)
        case .title2: (22, .regular)
        case .title3: (20, .regular)
        case .headline: (17, .semibold)
        case .body: (17, .regular)
        case .callout: (16, .regular)
        case .subheadline: (15, .regular)
        case .footnote: (13, .regular)
        case .caption1: (12, .regular)
        case .caption2: (11, .regular)
        default: (17, .regular)
        }
    }

    /// The system font for a text style: iOS's own, or under the Mac idiom the iPad's size for it.
    static func systemPreferred(_ style: UIFont.TextStyle, compatibleWith traits: UITraitCollection?) -> UIFont {
        guard ThemeState.macIdiom else { return UIFont.preferredFont(forTextStyle: style, compatibleWith: traits) }
        let spec = iPadStyle(style)
        return UIFont.systemFont(ofSize: spec.size, weight: spec.weight)
    }

    /// Dynamic Type × UI Scale, capped (§7 DECISION).
    static func factor(_ traits: UITraitCollection?, state: ThemeState = ThemeTable.current.state) -> CGFloat {
        min(dynamicRatio(traits) * CGFloat(state.scale), max(ratioCap, dynamicRatio(traits)))
    }

    /// [density] The iOS look's UI Scale over a system font Dynamic Type already sized: capped like `factor`, so
    /// iOS's largest text at 150 % stays iOS's largest text.
    static func iosFactor(_ traits: UITraitCollection?, state: ThemeState = ThemeTable.current.state) -> CGFloat {
        min(CGFloat(state.scale), max(1, ratioCap / dynamicRatio(traits)))
    }

    /// UI Scale alone, for sizes that Dynamic Type already scaled (`UIFontMetrics`) and for faces and icons.
    static var scale: CGFloat { CGFloat(ThemeTable.current.state.scale) }

    /// [mac] The Mac draws the app at 77 % (Catalyst's iPad scaling), so a caption's 11 pt came out at 8.5 pt on its
    /// screen. There no text style is smaller than Footnote's 13 pt, 10 pt on the Mac (owner 2026-10-23: "no text
    /// under about 10 pt"). Captions take Footnote's style rather than a fixed size, so they still follow the text size.
    /// 15 since 2026-11-16 (11.5 pt on the Mac's screen, the Mac's own small text): at 10 pt times, counts and
    /// captions were "so tiny … that it's hard to see" (owner).
    static let macSmallest: CGFloat = 15 * MacIdiom.design   // [mac-idiom] design points: 11.5 pt on the screen

    static func legibleStyle(_ style: UIFont.TextStyle) -> UIFont.TextStyle {
        #if targetEnvironment(macCatalyst)
        style == .caption1 || style == .caption2 ? .footnote : style
        #else
        style
        #endif
    }

    /// A size made from a text style, kept at the Mac's smallest.
    static func legible(_ size: CGFloat) -> CGFloat {
        #if targetEnvironment(macCatalyst)
        max(size, macSmallest)
        #else
        size
        #endif
    }

    /// [type-body] A literal size (before UI Scale, for `system`, `Font.inkBotSystem`) that lands on the Mac's screen no
    /// smaller than `legible`'s floor once UI Scale and the Mac's 13 pt body (`ThemeState.macBody`) are applied:
    /// 12 pt in the iOS look came out at 9.2 pt. The size itself wherever it already lands above the floor.
    static func legibleLiteral(_ size: CGFloat) -> CGFloat {
        #if targetEnvironment(macCatalyst)
        max(size, macSmallest / max(scale, 0.01))
        #else
        size
        #endif
    }

    /// [mac] The tab bar's labels (`MacWindow.tabLabels`): the Mac has no text size setting for bars.
    static let macTabLabel = UIFont.systemFont(ofSize: macSmallest, weight: .medium)

    /// The font `InkBotAccessibility` asks whether the system has already made its fonts heavier: the app's 17 pt text.
    static var boldProbe: UIFont { system(ofSize: 17) }

    /// The font was made with figures of one width.
    static func hasFixedFigures(_ font: UIFont) -> Bool {
        let settings = CTFontCopyFeatureSettings(font as CTFont) as? [[String: Any]] ?? []
        return settings.contains { setting in
            (setting[kCTFontFeatureTypeIdentifierKey as String] as? Int) == kNumberSpacingType
                && (setting[kCTFontFeatureSelectorIdentifierKey as String] as? Int) == kMonospacedNumbersSelector
        }
    }

    /// The font is italic: by its trait, or by a slant of its own.
    static func isItalic(_ font: UIFont) -> Bool {
        font.fontDescriptor.symbolicTraits.contains(.traitItalic) || CTFontGetMatrix(font as CTFont).c != 0
    }

    /// The system monospace. `size` as given.
    static func monoBase(ofSize size: CGFloat, weight: UIFont.Weight) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// A typeface by family: nil is the system font, `Skin.monospacedFamily` the system monospace. A family
    /// iOS ships is asked for by name and takes what it gives.
    static func face(size: CGFloat, weight: UIFont.Weight, family: String?, tabular: Bool = false) -> UIFont {
        guard let family else { return UIFont.systemFont(ofSize: size, weight: weight) }
        if family == Skin.monospacedFamily { return UIFont.monospacedSystemFont(ofSize: size, weight: weight) }
        let bold = weight.rawValue >= UIFont.Weight.semibold.rawValue
        var descriptor = UIFontDescriptor(fontAttributes: [.family: family])
        if bold, let heavier = descriptor.withSymbolicTraits(.traitBold) { descriptor = heavier }
        let font = UIFont(descriptor: descriptor, size: size)
        return font.familyName == family ? font : UIFont.systemFont(ofSize: size, weight: weight)
    }

    /// `UIFont.preferredFont(forTextStyle:compatibleWith:)` when the look is off.
    static func preferred(_ style: UIFont.TextStyle, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        let useCache = canUseFontCache && (traits == nil || traits?.preferredContentSizeCategory != .unspecified)
        let gen = useCache ? ThemeTable.generation : -1
        let category = traits?.preferredContentSizeCategory.rawValue ?? ""
        if useCache {
            let key = PreferredKey(generation: gen, bold: false, style: style.rawValue, category: category)
            if let hit = fontCache.withLock({ s -> UIFont? in
                if s.generation != gen { s.generation = gen; s.preferred.removeAll(keepingCapacity: true); s.sized.removeAll(keepingCapacity: true); return nil }
                return s.preferred[key]
            }) { return hit }
            let built = buildPreferred(style, compatibleWith: traits)
            fontCache.withLock { s in
                if s.generation != gen { s.generation = gen; s.preferred.removeAll(keepingCapacity: true); s.sized.removeAll(keepingCapacity: true) }
                if s.preferred.count > 128 { s.preferred.removeAll(keepingCapacity: true) }
                s.preferred[key] = built
            }
            return built
        }
        return buildPreferred(style, compatibleWith: traits)
    }

    /// Resolve a slider sample without replacing the app-wide font cache for every intermediate step.
    static func previewFootnote(at percent: Int) -> UIFont {
        var state = ThemeTable.current.state
        state.uiScalePercent = percent
        return buildPreferred(.footnote, compatibleWith: nil, state: state)
    }

    private static func buildPreferred(_ style: UIFont.TextStyle, compatibleWith traits: UITraitCollection?,
                                       state: ThemeState = ThemeTable.current.state) -> UIFont {
        guard state.desktopLook else {
            let font = systemPreferred(legibleStyle(style), compatibleWith: traits)
            // UI Scale in the iOS look too: the Mac's text size, and [density] on the iPhone and iPad on top of iOS's.
            let factor = iosFactor(traits, state: state)
            let scaled = factor == 1 ? font.pointSize : (font.pointSize * factor * 2).rounded() / 2
            let size = factor == 1 ? scaled : MacTypeSteps.style(legibleStyle(style), size: DeviceWord.isMac ? legible(scaled) : scaled, state: state)
            if state.skin.usesMonospacedUI {
                let weight: UIFont.Weight = style == .headline || style == .largeTitle || style == .title1 || style == .title2 || style == .title3 ? .semibold : .regular
                return UIFont.monospacedSystemFont(ofSize: size, weight: weight)
            }
            return factor == 1 ? font : font.withSize(size)
        }
        let spec = desktopSpec(style)
        let size = MacTypeSteps.style(style, size: legible((spec.size * factor(traits, state: state) * 2).rounded() / 2), state: state)
        return face(size: size, weight: spec.weight, family: state.effectiveSansFamily)
    }

    /// [page-tabs] What a UISegmentedControl draws its titles in when none is set: 13 pt, the chosen one semibold (the
    /// widest). Neither UI Scale nor the text size changes it, so segments are measured in it as drawn.
    static let segmentedDefault = UIFont.systemFont(ofSize: dp(13), weight: .semibold)   // a11y-font-ok: measures iOS's own segments

    /// `UIFont.systemFont(ofSize:weight:)` when the look is off; × UI Scale in the look's typeface when it is on.
    static func system(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        cachedSized(kind: 0, size: size, weight: weight) {
            let state = ThemeTable.current.state
            let size = MacTypeSteps.whole(size * CGFloat(state.scale))
            guard state.desktopLook else {
                if state.skin.usesMonospacedUI { return UIFont.monospacedSystemFont(ofSize: size, weight: weight) }
                return UIFont.systemFont(ofSize: size, weight: weight)
            }
            let capped = weight.rawValue > UIFont.Weight.semibold.rawValue ? UIFont.Weight.semibold : weight
            return face(size: size, weight: capped, family: state.effectiveSansFamily)
        }
    }

    /// Code is the system monospace in every skin (§3.4 DECISION) and follows UI Scale.
    static func mono(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        cachedSized(kind: 1, size: size, weight: weight) {
            monoBase(ofSize: MacTypeSteps.whole(size * scale), weight: weight)
        }
    }

    static func monoDigit(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        cachedSized(kind: 2, size: size, weight: weight) {
            let state = ThemeTable.current.state
            let size = MacTypeSteps.whole(size * CGFloat(state.scale))
            let family = state.effectiveSansFamily
            guard (state.desktopLook && family != nil) || state.skin.usesMonospacedUI else {
                return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            }
            return face(size: size, weight: weight, family: family, tabular: true)
        }
    }

    // Sizes read back from a font this file already made (`InkBotFont.preferred(...).pointSize` and anything derived
    // from it) carry Dynamic Type and UI Scale already: these three apply the look's typeface and nothing else.
    // `system` / `mono` / `monoDigit` are for literal sizes only.
    static func face(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        cachedSized(kind: 3, size: size, weight: weight) {
            let state = ThemeTable.current.state
            let size = MacTypeSteps.whole(size)
            guard state.desktopLook else {
                if state.skin.usesMonospacedUI { return UIFont.monospacedSystemFont(ofSize: size, weight: weight) }
                return UIFont.systemFont(ofSize: size, weight: weight)
            }
            let capped = weight.rawValue > UIFont.Weight.semibold.rawValue ? UIFont.Weight.semibold : weight
            return face(size: size, weight: capped, family: state.effectiveSansFamily)
        }
    }

    static func monoFace(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        cachedSized(kind: 4, size: size, weight: weight) {
            monoBase(ofSize: MacTypeSteps.whole(size), weight: weight)
        }
    }

    static func monoDigitFace(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        cachedSized(kind: 5, size: size, weight: weight) {
            let state = ThemeTable.current.state
            let size = MacTypeSteps.whole(size)
            let family = state.effectiveSansFamily
            guard (state.desktopLook && family != nil) || state.skin.usesMonospacedUI else {
                return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            }
            return face(size: size, weight: weight, family: family, tabular: true)
        }
    }

    /// A length that follows UI Scale (faces, icons, the roster's row height). Gutters, hairlines and radii do not.
    static func scaled(_ length: CGFloat) -> CGFloat { (length * scale * 2).rounded() / 2 }
}

extension Font {
    private static func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }

    /// [mac] Captions take Footnote's style on the Mac (`InkBotFont.legibleStyle`).
    private static func legible(_ style: Font.TextStyle) -> Font.TextStyle {
        #if targetEnvironment(macCatalyst)
        style == .caption || style == .caption2 ? .footnote : style
        #else
        style
        #endif
    }

    private static func plain(_ style: Font.TextStyle) -> Font {
        switch legible(style) {
        case .largeTitle: .largeTitle
        case .title: .title
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption
        case .caption2: .caption2
        default: .body
        }
    }

    /// `.font(.body)` when the Desktop Look is off (the very same font); the desktop's size, the look's typeface and
    /// UI Scale when it is on.
    static func inkBot(_ style: Font.TextStyle) -> Font {
        Theme.touch()
        let state = ThemeTable.current.state
        guard state.desktopLook else {
            if state.skin.usesMonospacedUI {
                return state.scale == 1
                    ? Font.system(legible(style), design: .monospaced)
                    : Font(InkBotFont.preferred(uiStyle(style)) as CTFont)
            }
            // [mac] The iOS look at a UI Scale (the Mac's text size): the very font UIKit text gets.
            return state.scale == 1 ? plain(style) : Font(InkBotFont.preferred(uiStyle(style)) as CTFont)
        }
        let spec = InkBotFont.desktopSpec(uiStyle(style))
        let size = MacTypeSteps.style(uiStyle(style), size: InkBotFont.legible((spec.size * InkBotFont.factor(nil, state: state) * 2).rounded() / 2), state: state)
        let weight: Font.Weight = spec.weight == .semibold ? .semibold : .regular
        if state.skin.usesMonospacedUI { return Font.system(size: size, weight: weight, design: .monospaced) }
        if let family = state.skin.sansFamily { return Font.custom(family, fixedSize: size).weight(weight) }
        return Font.system(size: size, weight: weight)
    }

    /// A style at a weight: `Font.inkBot(style).weight(weight)`.
    static func inkBot(_ style: Font.TextStyle, weight: Font.Weight) -> Font {
        inkBot(style).weight(weight)
    }

    /// A row's line under its title, a help line under a control, a section's footer: Subheadline on iOS, Footnote on Mac.
    /// Its ink is `Color.inkBotDetail`.
    static var inkBotDetail: Font {
        inkBot(DeviceWord.isMac ? .footnote : .subheadline)
    }

    /// Keys, commands and ids: `Font.inkBot(style).monospaced()` at `weight`.
    static func inkBotMono(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        guard let weight else { return inkBot(style).monospaced() }
        return inkBot(style).monospaced().weight(weight)
    }

    /// A font the app made (`InkBotFont`) at a weight: `Font(font).weight(weight)`.
    static func inkBotWeighted(_ font: UIFont, _ weight: Font.Weight) -> Font {
        Theme.touch()
        return Font(font as CTFont).weight(weight)
    }

    /// `UIFont.Weight` for a SwiftUI weight.
    fileprivate static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }

    /// `.font(.system(size:weight:design:))` when the look is off; × UI Scale when it is on.
    static func inkBotSystem(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        Theme.touch()
        let state = ThemeTable.current.state
        let size = MacTypeSteps.whole(size * CGFloat(state.scale))
        let effectiveDesign: Font.Design = design == .default && state.skin.usesMonospacedUI ? .monospaced : design
        guard state.desktopLook else { return Font.system(size: size, weight: weight, design: effectiveDesign) }
        if design == .default, !state.skin.usesMonospacedUI, let family = state.skin.sansFamily {
            return Font.custom(family, fixedSize: size).weight(weight)
        }
        return Font.system(size: size, weight: weight, design: effectiveDesign)
    }

    static func inkBotSystem(_ style: Font.TextStyle, design: Font.Design? = nil, weight: Font.Weight? = nil) -> Font {
        Theme.touch()
        let state = ThemeTable.current.state
        let effectiveDesign = design ?? (state.skin.usesMonospacedUI ? .monospaced : .default)
        guard state.desktopLook else {
            guard state.scale != 1 else { return Font.system(legible(style), design: design ?? (state.skin.usesMonospacedUI ? .monospaced : nil), weight: weight) }
            // [mac] The iOS look at a UI Scale: the style's own size, scaled.
            let size = InkBotFont.preferred(uiStyle(style)).pointSize
            return Font.system(size: size, weight: weight ?? (style == .headline ? .semibold : .regular), design: effectiveDesign)
        }
        let spec = InkBotFont.desktopSpec(uiStyle(style))
        let size = MacTypeSteps.style(uiStyle(style), size: InkBotFont.legible((spec.size * InkBotFont.factor(nil, state: state) * 2).rounded() / 2), state: state)
        return Font.system(size: size, weight: weight ?? (spec.weight == .semibold ? .semibold : .regular), design: effectiveDesign)
    }
}

extension Text {
    /// Words at a weight inside a line set in `style`: `.fontWeight(weight)`.
    func inkBotWeight(_ weight: Font.Weight, in style: Font.TextStyle) -> Text {
        fontWeight(weight)
    }

    /// As `inkBotWeight(_:in:)` for a line whose font is not a text style.
    func inkBotWeight(_ weight: Font.Weight, font: @autoclosure () -> Font) -> Text {
        fontWeight(weight)
    }

    /// Italic words.
    func inkBotItalic(_ base: UIFont? = nil) -> Text {
        italic()
    }
}

extension View {
    /// `.fontWeight(weight)` for a view that takes its font from the views around it.
    func inkBotWeight(_ weight: Font.Weight) -> some View { fontWeight(weight) }
}

/// [ui-sizing 2026-11-09] A SwiftUI list's own texts on the iPhone and iPad when the page's default font is set
/// (`InkBotScaledRoot`): iOS's header and footer at the UI Scale in use, so they don't take the rows' body size.
@MainActor enum InkBotListText {
    /// The page's default font is the scaled body: the Desktop Look, or the iOS look at a UI Scale other than 100 %.
    static var scaledRoot: Bool {
        Theme.touch()
        let state = ThemeTable.current.state
        return state.desktopLook || state.scale != 1
    }

    /// iOS's list header and footer, × UI Scale (the iOS look; nil when nothing is set and iOS draws its own).
    static var header: Font? {
        if DeviceWord.isMac || Theme.isDesktop { return iosLook(UIListContentConfiguration.header().textProperties.font) }
        return Font.inkBot(.subheadline, weight: .semibold)
    }
    static var footer: Font? { iosLook(UIListContentConfiguration.footer().textProperties.font) }

    private static func iosLook(_ font: UIFont) -> Font? {
        guard scaledRoot, !Theme.isDesktop else { return nil }
        let scale = InkBotFont.iosFactor(nil)
        return Font(font.withSize(MacTypeSteps.whole((font.pointSize * scale * 2).rounded() / 2)) as CTFont)
    }
}

/// [mac-idiom] SwiftUI's Label sets its title 5 pt closer to its icon under the Mac idiom than the iPad idiom did (on the
/// screen): every hosted page (`InkBotScaledRoot`) puts the 5 back. The inner Label takes the automatic style, so a toolbar
/// or menu still picks icon or title as it would. Nothing on the iPhone and iPad.
struct InkBotMacLabelGap: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title.padding(.leading, 6) } icon: { configuration.icon }
            .labelStyle(.automatic)
    }

    struct Applied: ViewModifier {
        func body(content: Content) -> some View {
            if MacIdiom.on { content.labelStyle(InkBotMacLabelGap()) } else { content }
        }
    }
}

/// [mac-idiom] A SwiftUI Menu as the iPad idiom drew it: its own label, as given, that opens the menu. Under the Mac
/// idiom a Menu became an AppKit pop-up button that drew the label's words inside its own bezel and chevron ("◇ Install
/// To ⌄" for a row that reads "Install To … Hermes ◇"). Nothing on the iPhone and iPad.
struct InkBotPadMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
    }

    struct Applied: ViewModifier {
        func body(content: Content) -> some View {
            if MacIdiom.on { content.menuStyle(InkBotPadMenuStyle()) } else { content }
        }
    }
}

/// [mac] The root of a hosted SwiftUI page. Text that names no font of its own (a Form row's label) is the system's
/// body, which carries no UI Scale, the Mac's text size: such rows came out smaller than the scaled text beside them
/// (stress test 2026-10-28: Settings and More pages at 150 %). On the Mac the page's default font is the scaled body;
/// elsewhere the content is as it was. Members read and write through, so `rootView.router` keeps working.
@dynamicMemberLookup
struct InkBotScaledRoot<Content: View>: View {
    var content: Content
    /// [mac-layout] The page's soft top edge only once it's scrolled (Settings window pages; sweep 2026-11-03). Mac polish
    /// #2: every Mac page by default; the pages that left it out (Device Access, Notifications, Theme, Gateway, About,
    /// Capabilities, Tool Calls) opened with a frosted band over their first rows.
    var softEdgeOnlyScrolled = DeviceWord.isMac

    init(_ content: Content, softEdgeOnlyScrolled: Bool = DeviceWord.isMac) {
        self.content = content
        self.softEdgeOnlyScrolled = softEdgeOnlyScrolled
    }

    var body: some View {
        #if targetEnvironment(macCatalyst)
        content.font(.inkBot(.body)).scrollIndicators(.hidden).modifier(SoftEdgeOnlyScrolled(on: softEdgeOnlyScrolled)).modifier(InkBotMacLabelGap.Applied()).modifier(InkBotPadMenuStyle.Applied())
        #else
        // [ui-sizing 2026-11-09] The iPhone and iPad too, now that UI Scale reaches the iOS look there: at 150 % a row's
        // own title stayed 17 pt under a 25 pt subtitle (Providers, Bot Info, Settings), and in the Desktop Look it was
        // 17 pt beside the look's 15. At 100 % in the iOS look nothing is set, so every page is as it was.
        content.font(InkBotListText.scaledRoot ? .inkBot(.body) : nil).scrollIndicators(.hidden)
        #endif
    }

    subscript<T>(dynamicMember path: KeyPath<Content, T>) -> T { content[keyPath: path] }

    subscript<T>(dynamicMember path: WritableKeyPath<Content, T>) -> T {
        get { content[keyPath: path] }
        set { content[keyPath: path] = newValue }
    }
}

extension UIListContentConfiguration {
    /// [mac] A list row's own fonts are the system's, with no UI Scale, so More's rows came out smaller than the card
    /// above them (stress test 2026-10-28). Scaled like the rest of the text; [density] on the iPhone and iPad too
    /// since UI Scale reaches the iOS look there (capped as `InkBotFont.iosFactor`). Fonts a row sets afterwards (`InkBotFont`)
    /// are already scaled.
    /// [mac-idiom] A list cell's own font is the Mac's (body 13 pt) under the Mac idiom, but UI Scale here carries the
    /// 77 % design factor, so start from the iPad's size for the same text style (body 17 pt), as `InkBotFont` does.
    private static func iPadPointSize(_ font: UIFont) -> CGFloat {
        guard ThemeState.macIdiom,
              let style = font.fontDescriptor.object(forKey: .textStyle) as? String else { return font.pointSize }
        return InkBotFont.iPadStyle(UIFont.TextStyle(rawValue: style)).size
    }

    func inkBotScaled() -> UIListContentConfiguration {
        let scale = InkBotFont.iosFactor(nil)
        guard scale != 1 else { return self }
        var copy = self
        let text = copy.textProperties.font, secondary = copy.secondaryTextProperties.font
        copy.textProperties.font = text.withSize(MacTypeSteps.whole((Self.iPadPointSize(text) * scale * 2).rounded() / 2))
        copy.secondaryTextProperties.font = secondary.withSize(MacTypeSteps.whole((Self.iPadPointSize(secondary) * scale * 2).rounded() / 2))
        return copy
    }
}

extension UIContentUnavailableConfiguration {
    /// [mac] An empty or error state's own fonts carry no UI Scale (see `UIListContentConfiguration.inkBotScaled`).
    /// [design-study step 2] Owner 2026-12-05: every state, on every device and in both looks, takes the one empty
    /// state's look (`InkBotEmptyState.style`): its title, line and symbol sizes, gaps, and the Mac's lift.
    @MainActor func inkBotScaled() -> UIContentUnavailableConfiguration {
        InkBotEmptyState.style(self)
    }
}

extension View {
    /// [mac] A font for text whose container picks its own (ContentUnavailableView), on the Mac only, where that
    /// font carries no UI Scale; elsewhere the view as it was.
    @ViewBuilder func inkBotMacFont(_ font: @autoclosure () -> Font) -> some View {
        #if targetEnvironment(macCatalyst)
        self.font(font())
        #else
        self
        #endif
    }
}

// [mac] One heading weight on the Mac. The Mac's own scale stops at semibold for titles and section heads (MacType,
// and the Desktop Look's cap in InkBotFont.face), but SwiftUI `.weight(.bold)` slipped past that cap, so a few heroes and
// heads drew bold beside semibold siblings of the same role. `.inkBotBold` is bold on iPhone and semibold on the Mac.
extension Font.Weight {
    static var inkBotBold: Font.Weight { DeviceWord.isMac ? .semibold : .bold }
}

extension UIFont.Weight {
    static var inkBotBold: UIFont.Weight { DeviceWord.isMac ? .semibold : .bold }
}
