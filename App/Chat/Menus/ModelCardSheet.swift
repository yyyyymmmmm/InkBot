// [model-sheet] The model panel as a bottom sheet (owner 2026-11-18: "rebuilt as a pop-up from the bottom, just like
// when you click on the plus icon. But then I want like all the same kind of like animations and functionality and fun
// of it too. But it needs to be designed very cleanly"; of three mockups he said "Build A", the quick tiles).
//
// The sheet is the system's, set up as the Add context sheet is (`ComposerContextSheet`): the app's plain glass as
// Commands has it ([popup-consistency] owner 2026-11-19), the screen's own corners, fitted to its page so nothing sits under its bottom
// edge. The page is `ModelPanelView` in its `.sheet` style: the same name button, face, thinking bar, facts and rows
// as the card, so the menus, the drive and its haptics are the card's own. The drive's sky sits over the chat, behind
// the sheet.

import UIKit

@MainActor final class ModelCardSheet: UIViewController, UISheetPresentationControllerDelegate {
    /// The sheet's cards (Thinking, the rows) and tiles (the facts) share the Add context sheet's corners.
    static let cardRadius: CGFloat = MacIdiom.pt(26)
    static let tileRadius: CGFloat = MacIdiom.pt(24)
    /// About the sheet's own top corners, for the sky's cut-out behind it.
    static let radius: CGFloat = MacIdiom.pt(38)

    /// The cards' and tiles' fill: the sheets' frosted card (`InkBotPalette.sheetCard`), as Commands' rows have it, with
    /// its thin edge (`inkBotGlassEdge`). [popup-consistency] Owner 2026-11-19, of + / the model sheet / Commands in Dark:
    /// every pop-up is the lighter grey glass of Commands, so the page-colour wash and its white-lift cards are gone.
    static let cardFill = InkBotPalette.sheetCard

    private let panel: ModelPanelView
    private var watchesStyle = false
    private var shown = false
    /// [compact-composer] Set when pushed inside `ComposerContextNavigation`: resizes the shared navigation sheet's
    /// custom detent instead of this controller's own sheet presentation controller.
    var embeddedFitHandler: ((CGFloat) -> Void)?

    init(panel: ModelPanelView) {
        self.panel = panel
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = DeviceWord.isMac ? .formSheet : .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = false   // [popup-consistency] none, as Commands and every ChatSheet
            sheet.delegate = self
        }
    }

    #if targetEnvironment(macCatalyst)
    func fitMacWindow(of presenter: UIViewController) {
        guard let window = presenter.viewIfLoaded?.window else { return }
        let width = min(510, max(320, window.bounds.width - 64))
        preferredContentSize = CGSize(width: width, height: min(SheetStyle.macTallHeight(window),
                                                                ceil(estimatedHeight(width: width))))
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelPanel))]
    }

    @objc private func cancelPanel() {
        if presentedViewController == nil { panel.close() }
    }
    #endif

    func estimatedHeight(width: CGFloat) -> CGFloat {
        panel.sheetHeight(width: width > 0 ? width : 390)
    }

    @objc required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        view = panel
        panel.backgroundColor = .clear
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        panel.onHeight = { [weak self] height in self?.fit(height) }
    }

    /// The sheet sizes to its page (up to the large detent, where the page scrolls).
    private func fit(_ height: CGFloat) {
        guard height > 0 else { return }
        if let embeddedFitHandler {
            embeddedFitHandler(height)
            return
        }
        #if targetEnvironment(macCatalyst)
        if let window = viewIfLoaded?.window, preferredContentSize.width > 0 {
            let next = min(SheetStyle.macTallHeight(window), ceil(height))
            if abs(preferredContentSize.height - next) > 0.5 { preferredContentSize.height = next }
        }
        #else
        guard let sheet = sheetPresentationController else { return }
        let fitted = UISheetPresentationController.Detent.custom(identifier: .init("fit")) { context in
            min(height, context.maximumDetentValue)
        }
        if shown { sheet.animateChanges { sheet.detents = [fitted] } } else { sheet.detents = [fitted] }
        #endif
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        let activeSheet = navigationController?.sheetPresentationController ?? sheetPresentationController
        if !watchesStyle {
            watchesStyle = true
            registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, GlassSheetTrait.self]) { (page: ModelCardSheet, _) in
                (page.navigationController?.sheetPresentationController ?? page.sheetPresentationController)?.inkBotGlassPage()
            }
            // Its height before it rises, so it comes up at its own size.
            let width = view.bounds.width > 0 ? view.bounds.width : (navigationController?.view.bounds.width ?? presentingViewController?.view.bounds.width ?? 390)
            fit(panel.sheetHeight(width: width))
            placeSky()
            panel.sheetAppearing()
        }
        // On the app's glass, plain as Commands' ([popup-consistency] owner 2026-11-19: no page-colour wash in Dark).
        activeSheet?.inkBotGlassPage()
    }

    /// The drive's sky goes in the sheet's own container: over the dimmed chat, right behind the sheet, as it sat right
    /// behind the card. (In the chat's view, under the system's dim, it was the arrangement build 1124 shipped with.)
    private func placeSky() {
        let activeSheet = navigationController?.sheetPresentationController ?? sheetPresentationController
        guard let sky = panel.sheetBackdrop, let container = activeSheet?.containerView else { return }
        var top: UIView = navigationController?.view ?? view
        while let above = top.superview, above !== container { top = above }
        guard top.superview === container else {
            AppLog.trace("thinking", "sky: the sheet is not in its container yet, not placed")
            return
        }
        sky.frame = container.bounds
        sky.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(sky, belowSubview: top)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        shown = true
        panel.sheetAppeared()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed || (navigationController?.isBeingDismissed ?? false) || (navigationController == nil && presentingViewController == nil) {
            panel.sheetDismissed()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { panel.sheetDismissed() }

    override func accessibilityPerformEscape() -> Bool {
        panel.close()
        return true
    }
}

/// The bar owns its decoration so the idle card has no ambient animation.
final class ThinkingCard: UIView {
    static let inset = UIEdgeInsets(top: dp(14), left: dp(16), bottom: dp(16), right: dp(16))

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = ModelCardSheet.cardFill
        layer.cornerRadius = ModelCardSheet.cardRadius
        layer.cornerCurve = .continuous
        inkBotGlassEdge()
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
