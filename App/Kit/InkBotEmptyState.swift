// [design-study step 2] Owner 2026-12-05 (Grok Bot design study): one empty state. The app had six ways to draw one
// (`PageStates.empty`, about twenty hand-built `UIContentUnavailableConfiguration`s, SwiftUI's `ContentUnavailableView`,
// `SheetEmptyState`, `MoreEmptyState`, `InkBotStackedEmptyStateView`) and nine one-off views, each with its own symbol size,
// title weight and gaps. Grok Bot draws one: a symbol, a Title Case title, one instruction line, and at most two
// buttons. Here is that one spec, in two forms that draw the same sizes:
//
//   UIKit    `InkBotEmptyState.configuration(…)` (a `UIContentUnavailableConfiguration`), `.search`, `.error`, `.loading`;
//            `UIContentUnavailableConfiguration.inkBotScaled()` applies the same metrics to a state built by hand.
//   SwiftUI  `InkBotEmptyStateView` (a full page, or `.inline` for a state that is a row in a list).
//
// The look of the parts comes from one table (`InkBotEmptyState.Metrics`): the title and line are InkBotFont text styles (the
// Mac's MacType roles there), one symbol size, gaps on the scale (`InkBotSpace`). The buttons keep each look's own kind
// (the Mac's push button, the Desktop Look's outlined one, the iOS look's capsule), as before.

import SwiftUI
import UIKit

/// A button under an empty state.
struct InkBotEmptyAction {
    var title: String
    var identifier: String? = nil
    var run: () -> Void

    init(_ title: String, identifier: String? = nil, run: @escaping () -> Void) {
        self.title = title
        self.identifier = identifier
        self.run = run
    }
}

@MainActor
enum InkBotEmptyState {
    /// The one set of sizes. In design points (through `dp()` for the Mac).
    enum Metrics {
        /// The symbol's point size before Dynamic Type (iOS, relative to Title 1) and UI Scale. The Mac keeps its
        /// one symbol size (`MacType.emptySymbol`), which every Mac pane already matches.
        static let symbolPoints: CGFloat = 40
        static var symbolGap: CGFloat { dp(InkBotSpace.s12) }
        static var lineGap: CGFloat { dp(InkBotSpace.s6) }
        static var buttonGap: CGFloat { dp(InkBotSpace.s20) }
        static var buttonsGap: CGFloat { dp(InkBotSpacing.controlGap) }
        /// The side margin of a state that fills a page (the Mac narrows it further to `MacInset.emptyMeasure`).
        static var side: CGFloat { MacIdiom.pt(InkBotSpace.s32) }

        static var titleFont: UIFont {
            DeviceWord.isMac ? MacType.emptyTitle : InkBotFont.preferred(.title3).pagesWeight(.inkBotBold)
        }
        static var textFont: UIFont { DeviceWord.isMac ? MacType.emptyBody : InkBotFont.preferred(.subheadline) }
        static var symbolConfiguration: UIImage.SymbolConfiguration {
            if DeviceWord.isMac { return MacType.emptySymbol }
            return UIImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .regular)
        }
        /// The symbol's size as a SwiftUI font (the same point size as `symbolConfiguration`).
        static var symbolFont: Font { Font.system(size: symbolPointSize) }   // a11y-font-ok: scaled in symbolPointSize
        /// The symbol's point size as drawn (after Dynamic Type and UI Scale).
        static var symbolPointSize: CGFloat {
            if DeviceWord.isMac { return InkBotFont.scaled(34) }   // `MacType.emptySymbol`
            return UIFontMetrics(forTextStyle: .title1).scaledValue(for: InkBotFont.scaled(symbolPoints))
        }
    }

    // MARK: UIKit

    /// Applies the one look to a state (fonts, colours, symbol, gaps). `glass`: the state stands on a sheet's Liquid
    /// Glass, where its line takes the primary ink (`InkBotPalette.glassInk2`) to stay readable over the chat.
    static func style(_ config: UIContentUnavailableConfiguration, glass: Bool = false) -> UIContentUnavailableConfiguration {
        var copy = config
        copy.textProperties.font = Metrics.titleFont
        copy.textProperties.color = InkBotPalette.label
        copy.secondaryTextProperties.font = Metrics.textFont
        copy.secondaryTextProperties.color = glass ? InkBotPalette.glassInk2 : InkBotPalette.label2
        copy.imageProperties.preferredSymbolConfiguration = Metrics.symbolConfiguration
        copy.imageProperties.tintColor = InkBotPalette.label2
        copy.imageToTextPadding = Metrics.symbolGap
        copy.textToSecondaryTextPadding = Metrics.lineGap
        copy.textToButtonPadding = Metrics.buttonGap
        copy.buttonToSecondaryButtonPadding = Metrics.buttonsGap
        #if targetEnvironment(macCatalyst)
        // [mac] Stress test 2026-10-28 round 9: one symbol height on the Mac (the detail pane's).
        copy.imageProperties.maximumSize = CGSize(width: 0, height: MacType.emptySymbolHeight)
        // [mac-idiom] The system's own margins in design points: drawn at 100 % under the Mac idiom where the iPad
        // idiom drew them at 77 %.
        if MacIdiom.on {
            let m = copy.directionalLayoutMargins
            copy.directionalLayoutMargins = NSDirectionalEdgeInsets(top: dp(m.top), leading: dp(m.leading), bottom: dp(m.bottom),
                                                                    trailing: dp(m.trailing))
        }
        // [mac] #9: every state sits `MacInset.emptyLift` above the middle of its space.
        copy.directionalLayoutMargins.bottom += 2 * MacInset.emptyLift
        #else
        copy.directionalLayoutMargins.leading = max(copy.directionalLayoutMargins.leading, Metrics.side)
        copy.directionalLayoutMargins.trailing = max(copy.directionalLayoutMargins.trailing, Metrics.side)
        #endif
        return copy
    }

    /// The primary button under a state, in the look's kind: the Mac's push button, the Desktop Look's outlined
    /// button, the iOS look's glass capsule (`inkBotPush`); on a sheet's glass, the sheet's action capsule.
    static func primaryButton(_ title: String, glass: Bool = false) -> UIButton.Configuration {
        var button = glass ? UIButton.Configuration.inkBotSheetAction() : .inkBotPush()
        button.title = title
        return button
    }

    /// The second button: the Mac's push button, a plain word elsewhere (Copy Details, Show Details).
    static func secondaryButton(_ title: String, glass: Bool = false) -> UIButton.Configuration {
        var button = glass ? UIButton.Configuration.inkBotSheetAction() : .inkBotMacPush(or: .plain())
        button.title = title
        return button
    }

    /// The one empty state: a symbol, a Title Case title, one instruction line, and up to two buttons.
    /// `primaryButton`: a button kind of the caller's own in place of the standard one (Try Again's filled capsule).
    static func configuration(symbol: String?, title: String, text: String?, primary: InkBotEmptyAction? = nil,
                              secondary: InkBotEmptyAction? = nil, primaryButton: UIButton.Configuration? = nil,
                              glass: Bool = false) -> UIContentUnavailableConfiguration {
        var config = style(.empty(), glass: glass)
        config.image = symbol.flatMap { UIImage(systemName: $0) }
        config.text = title
        config.secondaryText = text
        if let primary {
            var button = primaryButton ?? Self.primaryButton(primary.title, glass: glass)
            button.title = primary.title
            config.button = button
            config.buttonProperties.primaryAction = UIAction(title: primary.title) { _ in primary.run() }
        }
        if let secondary {
            config.secondaryButton = Self.secondaryButton(secondary.title, glass: glass)
            config.secondaryButtonProperties.primaryAction = UIAction(title: secondary.title) { _ in secondary.run() }
        }
        return config
    }

    /// A search with no matches.
    static func search(_ words: String, text: String = String(localized: "Check the spelling, or try another word.")) -> UIContentUnavailableConfiguration {
        var config = style(.search())
        config.text = String(localized: "No Results for “\(words)”")
        config.secondaryText = text
        return config
    }

    /// A first read that failed with nothing to show: the reason in words, Try Again and Copy Details.
    static func error(title: String, reason: String, retry: @escaping () -> Void) -> UIContentUnavailableConfiguration {
        var tryAgain = UIButton.Configuration.inkBotEmptyAction()   // [mac] Stress test 2026-10-28 #55 (round 6)
        tryAgain.title = String(localized: "Try Again")
        return configuration(symbol: "exclamationmark.triangle", title: title, text: reason,
                             primary: InkBotEmptyAction(String(localized: "Try Again"), run: retry),
                             secondary: InkBotEmptyAction(String(localized: "Copy Details")) {
                                 UIPasteboard.general.string = "\(title)\n\(PageStates.scrubbed(reason))"
                                 PagesHaptics.success()
                             },
                             primaryButton: tryAgain)
    }

    /// Loading, with an optional line.
    static func loading(_ text: String? = nil) -> UIContentUnavailableConfiguration {
        var config = style(.loading())
        if let text { config.text = text }
        return config
    }

    // MARK: UIKit parts, for a state laid out by hand

    /// A state that must lay itself out (the inspector's narrow tabs, a group room's intro, the Browser page's stage,
    /// the detail pane) styles its parts here, so it draws the same symbol, title, line and gaps as the rest.
    static func styleSymbol(_ view: UIImageView, symbol: String?) {
        view.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: Metrics.symbolConfiguration) }
        view.tintColor = InkBotPalette.label2
        view.contentMode = .scaleAspectFit
    }

    static func styleTitle(_ label: UILabel) {
        label.font = Metrics.titleFont
        label.textColor = InkBotPalette.label
        styleWords(label)
    }

    static func styleText(_ label: UILabel) {
        label.font = Metrics.textFont
        label.textColor = InkBotPalette.label2
        styleWords(label)
    }

    /// The stack's gaps: the line gap between the words, the symbol gap under the symbol.
    static func styleStack(_ stack: UIStackView, symbol: UIView?) {
        stack.axis = .vertical
        stack.spacing = Metrics.lineGap
        if let symbol { stack.setCustomSpacing(Metrics.symbolGap, after: symbol) }
    }

    private static func styleWords(_ label: UILabel) {
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 0
    }
}

// MARK: - SwiftUI

/// The one empty state in SwiftUI: the same symbol, title, line, gaps and buttons as `InkBotEmptyState.configuration`.
/// `placement`: `.page` fills its space and sits where every page's state sits (a little above the middle on the Mac);
/// `.inline` is as tall as its words (a sheet's state, or one placed by its container); `.row` is a state that is a
/// row in a list (No Tools under the tab rows), with the room a list row's state has above and below.
struct InkBotEmptyStateView<Actions: View>: View {
    enum Placement { case page, inline, row }

    var symbol: String?
    var title: String
    var text: String?
    var placement: Placement = .page
    /// The page's background behind a `.page` state; nil leaves it clear.
    var background: Color? = nil
    /// A picture of the app's own in place of the symbol (Kanban's board), drawn as a template at the symbol's size.
    var picture: UIImage? = nil
    /// The line's own accessibility identifier, for a test that reads it.
    var textIdentifier: String? = nil
    @ViewBuilder var actions: () -> Actions
    @Environment(\.inkBotGlassSheet) private var glass
    @Environment(\.dynamicTypeSize) private var typeSize   // the fonts are read again when the text size changes

    init(symbol: String?, title: String, text: String?, placement: Placement = .page, background: Color? = nil,
         @ViewBuilder actions: @escaping () -> Actions) {
        self.symbol = symbol
        self.title = title
        self.text = text
        self.placement = placement
        self.background = background
        self.actions = actions
    }

    var body: some View {
        let _ = Theme.touch()
        let _ = typeSize
        switch placement {
        case .page:
            // Keep the centred placement in roomy panes. With a keyboard or very large
            // type, allow the entire message and its actions to scroll together.
            ViewThatFits(in: .vertical) {
                pageColumn
                ScrollView {
                    pageColumn.padding(.vertical, dp(InkBotSpace.s16))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background ?? .clear)
        case .inline:
            column.frame(maxWidth: .infinity)
        case .row:
            column.frame(maxWidth: .infinity).padding(.vertical, dp(InkBotSpace.s24))
        }
    }

    private var pageColumn: some View {
        column
            .frame(maxWidth: DeviceWord.isMac ? MacInset.emptyMeasure : .infinity)
            .inkBotMacEmptyPlacement()
    }

    private var column: some View {
        VStack(spacing: 0) {
            if let picture {
                let side = InkBotEmptyState.Metrics.symbolPointSize
                Image(uiImage: picture).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: side, height: side)
                    .foregroundStyle(Color.inkBotLabel2)
                    .accessibilityHidden(true)
                    .padding(.bottom, InkBotEmptyState.Metrics.symbolGap)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(InkBotEmptyState.Metrics.symbolFont)
                    .foregroundStyle(Color.inkBotLabel2)
                    .accessibilityHidden(true)
                    .padding(.bottom, InkBotEmptyState.Metrics.symbolGap)
            }
            // A state that is only its line (an empty day in Tasks) leaves the title out.
            if !title.isEmpty {
                Text(title)
                    .font(Font(InkBotEmptyState.Metrics.titleFont))
                    .foregroundStyle(Color.inkBotLabel)
                    .accessibilityAddTraits(.isHeader)
            }
            if let text, !text.isEmpty {
                Text(text)
                    .font(Font(InkBotEmptyState.Metrics.textFont))
                    .foregroundStyle(glass && !Theme.isDesktop && !DeviceWord.isMac ? Color.inkBotLabel : Color.inkBotLabel2)
                    .padding(.top, title.isEmpty ? 0 : InkBotEmptyState.Metrics.lineGap)
                    .modifier(OptionalIdentifier(id: textIdentifier))
            }
            VStack(spacing: InkBotEmptyState.Metrics.buttonsGap) { actions() }
                .padding(.top, Actions.self == EmptyView.self ? 0 : InkBotEmptyState.Metrics.buttonGap)
        }
        .lineLimit(nil)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, placement == .inline ? 0 : InkBotEmptyState.Metrics.side)
    }
}

extension InkBotEmptyStateView {
    /// The state with a picture of the app's own in place of its symbol.
    func picture(_ image: UIImage?) -> Self { var copy = self; copy.picture = image; return copy }
    /// The line's accessibility identifier.
    func textIdentifier(_ id: String) -> Self { var copy = self; copy.textIdentifier = id; return copy }
}

private struct OptionalIdentifier: ViewModifier {
    var id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

extension InkBotEmptyStateView where Actions == EmptyView {
    init(symbol: String?, title: String, text: String?, placement: Placement = .page, background: Color? = nil) {
        self.init(symbol: symbol, title: title, text: text, placement: placement, background: background) { EmptyView() }
    }
}

/// The standard buttons, for a SwiftUI state that has the spec's primary and secondary actions.
struct InkBotEmptyActionsView: View {
    var primary: InkBotEmptyAction?
    var secondary: InkBotEmptyAction?
    @Environment(\.inkBotGlassSheet) private var glass

    var body: some View {
        if let primary {
            Button(primary.title, action: primary.run)
                .inkBotEmptyActionButtonStyle(glass: glass)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier(primary.identifier ?? "hq.empty-state.primary")
        }
        if let secondary {
            Button(secondary.title, action: secondary.run)
                .inkBotMacPushOnly()
                .accessibilityIdentifier(secondary.identifier ?? "hq.empty-state.secondary")
        }
    }
}

extension InkBotEmptyStateView where Actions == InkBotEmptyActionsView {
    init(symbol: String?, title: String, text: String?, primary: InkBotEmptyAction?, secondary: InkBotEmptyAction? = nil,
         placement: Placement = .page, background: Color? = nil) {
        self.init(symbol: symbol, title: title, text: text, placement: placement, background: background) {
            InkBotEmptyActionsView(primary: primary, secondary: secondary)
        }
    }

}

extension InkBotEmptyState {
    /// A search with no matches in SwiftUI (`ContentUnavailableView.search(text:)`, in the one look).
    static func searchView(_ words: String, placement: InkBotEmptyStateView<EmptyView>.Placement = .row) -> InkBotEmptyStateView<EmptyView> {
        let words = words.trimmingCharacters(in: .whitespaces)
        return InkBotEmptyStateView(symbol: "magnifyingglass", title: words.isEmpty ? String(localized: "No Results") : String(localized: "No Results for “\(words)”"),
                                text: String(localized: "Check the spelling, or try another word."), placement: placement)
    }
}
