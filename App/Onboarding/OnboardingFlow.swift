// [onboarding] The welcome, the connection guide and the sign-in form as one navigation stack (docs/spec/3x-onboarding.md
// §3.1, §5.2): the signed-out root (rooted at the welcome) and the Add Gateway sheet (rooted at the form, with Cancel).
// `go` is the web's (`W:src/connection-onboarding.ts:18-25`): the step on show is a no-op, a step already on the stack
// pops to it, anything else pushes; nothing moves while a sign-in runs.

import SwiftUI
import UIKit

/// One screen of the flow. It carries its step (the Mac and Linux screens share classes).
final class OnboardingStepController: UIHostingController<InkBotScaledRoot<AnyView>> {
    let step: OnboardingStep
    /// [Mac calls 2026-11-17] Whether the screen centres its block top to bottom (the Mac's first-run window).
    let layout = FirstRunLayout()

    init<Content: View>(step: OnboardingStep, title: String = "", @ViewBuilder content: () -> Content) {
        self.step = step
        let layout = self.layout
        super.init(rootView: InkBotScaledRoot(AnyView(content().environment(layout))))
        view.backgroundColor = InkBotPalette.page
        // DECISION D4: the web's eyebrow is the small title on the bar row; the heading is content.
        navigationItem.title = title
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
    }

    var onRemoval: (() -> Void)?

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { onRemoval?() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(step == .welcome, animated: animated)
    }

    @available(*, unavailable) required dynamic init?(coder: NSCoder) { fatalError("not from a storyboard") }

    #if targetEnvironment(macCatalyst)
    // [macpass-settings2] The sign-in form's own Tab and Shift-Tab (SignInTabKeys).
    override var keyCommands: [UIKeyCommand]? { (step == .connect || step == .access) ? SignInTabKeys.commands : super.keyCommands }
    @objc func inkBotSignInTab() { SignInTabKeys.move(back: false) }
    @objc func inkBotSignInTabBack() { SignInTabKeys.move(back: true) }
    #endif
}

/// The flow's stack. As a sheet it keeps its flow alive until the sheet is closed (nothing else holds it there).
final class OnboardingNavigationController: UINavigationController {
    fileprivate var owner: OnboardingFlow?
    fileprivate weak var flow: OnboardingFlow?
    private weak var systemPopDelegate: (any UIGestureRecognizerDelegate)?

    override func viewDidLoad() {
        super.viewDidLoad()
        #if !targetEnvironment(macCatalyst)
        systemPopDelegate = interactivePopGestureRecognizer?.delegate
        interactivePopGestureRecognizer?.delegate = self
        #endif
    }
    /// The flow this sheet shows (nil for the signed-out root, whose flow the scene holds).
    var onboardingFlow: OnboardingFlow? { owner }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        releaseFlowIfGone()
    }

    /// The cloud setup replaces the form inside the existing sheet. A busy or
    /// locked connection, and the signed-out root, must never be replaced.
    func replaceFormWithCloud(_ root: UIViewController) {
        guard let owner, !owner.isBusy, !owner.isLocked, topViewController is OnboardingStepController,
              transitionCoordinator == nil, presentedViewController == nil, !isBeingDismissed else { return }
        delegate = nil
        interactivePopGestureRecognizer?.delegate = systemPopDelegate
        self.owner = nil
        flow = nil
        setViewControllers([root], animated: owner.animated && !InkBotMotion.reduced)
        NavigationFeedback.install(on: self)
    }

    /// The sheet was closed, or went with its presenter (the window's root was replaced under it): let the flow go.
    /// A browser or share sheet over it keeps it presented, so the flow lives through that.
    func releaseFlowIfGone() {
        if isBeingDismissed || presentingViewController == nil || (view.window == nil && presentedViewController == nil) {
            owner = nil
        }
    }
}

@MainActor final class OnboardingFlow {
    enum Mode {
        /// The signed-out root: the stack is rooted at the welcome.
        case root
        /// A sheet over the app (Add Gateway…, signing a saved gateway back in): rooted at the form, with Cancel.
        case sheet(title: String, cancelIdentifier: String)
    }

    let navigationController: UINavigationController
    let formModel: SignInModel
    private final class Lifetime {}
    private let lifetime = Lifetime()
    private let mode: Mode
    private let startsAtWelcome: Bool
    private let actions: GuideActions
    /// "This iPhone already uses Tailscale", chosen on the first setup screen and kept for the ones after it.
    private let reach = SetupReach()
    private var form: OnboardingStepController?
    private let cancels = NSHashTable<UIBarButtonItem>.weakObjects()
    /// Tests turn the push and pop animations off.
    var animated = true
    /// Opens Hermes Cloud over this flow. Set before the guide is shown; nil hides the Hermes Cloud rows.
    var openCloud: (() -> Void)? { didSet { formModel.onCloud = openCloud } }

    /// Set while a sign-in or the version check after it runs: every step change is ignored, Back and Cancel are off.
    private(set) var isBusy = false { didSet { if isBusy != oldValue { applyBusy() } } }
    /// Set once a locked screen (the Update screen in the sheet) is on top: nothing pops it, busy or not.
    private(set) var isLocked = false
    /// - Parameters:
    ///   - entry: `.welcome` shows `[welcome]`; `.form` shows `[welcome, connect]` (the form, one Back from the welcome).
    ///   - actions: copy, share and links; nil for the real ones, presenting over this flow.
    init(mode: Mode, driver: any SignInDriving, entry: OnboardingEntry = .form, address: String = "", username: String = "",
         notice: String? = nil, actions: GuideActions? = nil, onOutcome: @escaping (SignInOutcome) -> Void) {
        self.mode = mode
        startsAtWelcome = entry == .welcome
        let navigation = OnboardingNavigationController()
        navigation.view.backgroundColor = InkBotPalette.page
        navigationController = navigation
        navigation.delegate = navigation
        self.actions = actions ?? .live { [weak navigation] in navigation }
        formModel = SignInScreen.model(driver: driver, initialAddress: address, initialUsername: username, notice: notice) { [weak lifetime] outcome in
            // The compatibility read can outlive the scene's original sign-in flow. A sheet still
            // needs to hand off the account its driver already saved, even if its presenter left.
            if case .root = mode, lifetime == nil { return }
            onOutcome(outcome)
        }
        navigation.flow = self
        formModel.onHelp = { [weak self] in self?.go(.start) }
        formModel.onAccess = { [weak self] in self?.go(.access) }
        formModel.onSSH = { [weak self] in self?.go(.ssh) }
        // The headings: "Add another Hermes." when adding one (UX study #24; the web says "Add a gateway."), "Sign in to Hermes." everywhere else (D36).
        if case .sheet(let title, _) = mode, title == "Add Gateway" { formModel.heading = OnboardingCopy.addHeading }
        else { formModel.heading = OnboardingCopy.formHeading }
        formModel.onBusyChanged = { [weak self] busy in self?.isBusy = busy }
        switch mode {
        case .root:
            navigation.viewControllers = entry == .welcome ? [make(.welcome)] : [make(.welcome), make(.connect)]
        case .sheet:
            navigation.viewControllers = [make(.connect)]
            navigation.owner = self
        }
    }

    /// The steps on the stack, bottom first.
    var steps: [OnboardingStep] {
        navigationController.viewControllers.compactMap { ($0 as? OnboardingStepController)?.step }
    }

    var current: OnboardingStep? { (navigationController.topViewController as? OnboardingStepController)?.step }

    func go(_ step: OnboardingStep) {
        guard !isBusy, step != current, navigationController.topViewController is OnboardingStepController else { return }
        let leavingForm = current == .connect || current == .access
        AppLog.trace("onboard", "onboarding step reached: \(step)")
        if leavingForm { formModel.leftForGuide() }
        if let existing = navigationController.viewControllers.first(where: { ($0 as? OnboardingStepController)?.step == step }) {
            // The form popped off for the guide keeps what was typed, except the password (DECISION D7).
            navigationController.popToViewController(existing, animated: animated)
        } else {
            navigationController.pushViewController(make(step), animated: animated)
        }
    }

    func back() {
        guard !isBusy, navigationController.viewControllers.count > 1,
              navigationController.topViewController is OnboardingStepController else { return }   // never off a locked screen
        navigationController.popViewController(animated: animated)
    }

    /// The web's `showConnect`: the form, from wherever the flow is, with this address in the field (a connect link).
    /// False while busy (nothing changed).
    @discardableResult func showForm(address: String) -> Bool {
        // Not under a locked screen either: the form is hidden there, and a link must not rewrite it unseen.
        guard !isBusy, navigationController.topViewController is OnboardingStepController else { return false }
        navigationController.presentedViewController?.dismiss(animated: false)   // a share sheet or browser over the guide
        // A link or a guide can change the destination even while the picker is on screen.
        formModel.fromPartnerPicker = false
        go(.connect)
        formModel.fill(address: address)
        return true
    }

    /// Another screen takes over the stack's top (the Update screen in the sheet): no Back, no Cancel, no swipe down.
    func push(locked controller: UIViewController) {
        controller.navigationItem.hidesBackButton = true
        controller.navigationItem.leftBarButtonItem = nil
        controller.navigationItem.rightBarButtonItem = nil
        isLocked = true
        navigationController.isModalInPresentation = true
        applyPopGestures()
        // The bar goes whole: a hosting controller on a stack can bring its Back button back whatever the item says.
        navigationController.setNavigationBarHidden(true, animated: animated)
        navigationController.pushViewController(controller, animated: animated)
    }

    /// Audit 06-13: the prefilled form after a gateway ended this phone's session, while other saved gateways still have
    /// theirs. The form's bar offers them ("Switch to <name>"), so that one gateway's sign-in never hides the rest.
    func offerOtherGateways(_ gateways: [(id: String, title: String)], switchTo: @escaping (String) -> Void) {
        guard !gateways.isEmpty else { return }
        let actions = gateways.map { gateway in
            UIAction(title: OfflineCopy.switchTo(gateway.title), image: UIImage(systemName: "arrow.left.arrow.right")) { [weak self] _ in
                guard let self, !self.isBusy else { return }
                switchTo(gateway.id)
            }
        }
        let item = UIBarButtonItem(title: String(localized: "Gateways"), image: UIImage(systemName: "server.rack"),
                                   menu: UIMenu(title: String(localized: "Other Gateways"), children: actions))
        item.accessibilityIdentifier = "sign-in.other-gateways"
        makeForm().navigationItem.rightBarButtonItem = item
    }

    // MARK: Screens

    private func make(_ step: OnboardingStep) -> UIViewController {
        let controller = build(step)
        // [Mac calls 2026-11-17] Owner's call (Q19, "Middle of the window"): in the Mac's first-run window every screen's
        // block sits in the middle of the window, top to bottom. Not in the Add Gateway sheet, nor off the Mac.
        if case .root = mode, DeviceWord.isMac { (controller as? OnboardingStepController)?.layout.centred = true }
        // In the sheet, Cancel closes it from any depth: leading on the form, trailing beside Back on a guide screen.
        if case .sheet(_, let identifier) = mode, controller.navigationItem.leftBarButtonItem == nil,
           controller.navigationItem.rightBarButtonItem == nil {
            let item = UIBarButtonItem.inkBotClose(.cancel, action: UIAction { [weak self] _ in
                self?.navigationController.dismiss(animated: true)
            })
            item.accessibilityIdentifier = identifier
            item.isEnabled = !isBusy
            if step == .connect { controller.navigationItem.leftBarButtonItem = item } else { controller.navigationItem.rightBarButtonItem = item }
            cancels.add(item)
        }
        return controller
    }

    private func build(_ step: OnboardingStep) -> UIViewController {
        let go: (OnboardingStep) -> Void = { [weak self] next in self?.go(next) }
        let actions = self.actions, reach = self.reach
        let cloud: (() -> Void)? = openCloud == nil ? nil : { [weak self] in
            guard let self, !self.isBusy else { return }
            self.openCloud?()
        }
        switch step {
        case .welcome:
            #if targetEnvironment(macCatalyst)
            return OnboardingStepController(step: step) { WelcomeView(go: go) }
            #else
            let model = formModel
            let choice = InkBotPartnerPicker(
                engine: Binding(get: { model.engine }, set: { model.choosePartner($0) }),
                connect: {
                    model.fromPartnerPicker = true
                    go(.connect)
                },
                guide: { go(.start) }
            )
            if startsAtWelcome {
                return OnboardingStepController(step: step) { WarmTypewriterWelcome { choice } }
            }
            // Returning to the picker from a prefilled form must never start the intro.
            return OnboardingStepController(step: step) { choice }
            #endif
        case .start:
            let fill: (String) -> Void = { [weak self] address in self?.showForm(address: address) }
            let access: () -> Void = { go(.access) }
            let openClaw: () -> Void = { [weak self] in
                guard let self, !self.isBusy else { return }
                if case .root = self.mode, !DeviceWord.isMac { self.formModel.fromPartnerPicker = true }
                self.formModel.choosePartner(.openclaw)
                self.formModel.selectOpenClawEntry(.setupCode)
                self.go(.connect)
            }
            return OnboardingStepController(step: step) { StartView(go: go, fill: fill, cloud: cloud, access: access, openClaw: openClaw) }
        case .getHermes:
            return OnboardingStepController(step: step) { GetHermesView(actions: actions, go: go, cloud: cloud) }
        case .hermes:
            return OnboardingStepController(step: step) { LetHermesView(actions: actions, reach: reach, go: go) }
        case .where:
            return OnboardingStepController(step: step, title: OnboardingCopy.Where.eyebrow) { WhereView(go: go) }
        case .mac1, .linux1:
            let kind: OnboardingCopy.QuickKind = step == .mac1 ? .mac : .linux
            return OnboardingStepController(step: step, title: OnboardingCopy.quick(kind).eyebrow1) {
                QuickSetupCommandView(kind: kind, actions: actions, reach: reach, go: go)
            }
        case .mac2, .linux2:
            let kind: OnboardingCopy.QuickKind = step == .mac2 ? .mac : .linux
            return OnboardingStepController(step: step, title: OnboardingCopy.quick(kind).eyebrow2) {
                QuickSetupRunView(kind: kind, actions: actions, reach: reach, go: go)
            }
        case .mac3, .linux3:
            let kind: OnboardingCopy.QuickKind = step == .mac3 ? .mac : .linux
            return OnboardingStepController(step: step, title: OnboardingCopy.quick(kind).eyebrow3) {
                QuickSetupScanView(kind: kind, reach: reach, go: go)
            }
        case .other1:
            return OnboardingStepController(step: step, title: OnboardingCopy.Windows.eyebrow1) { WindowsTailscaleView(actions: actions, go: go) }
        case .other2:
            return OnboardingStepController(step: step, title: OnboardingCopy.Windows.eyebrow2) { WindowsMessageView(actions: actions, go: go) }
        case .manual:
            return OnboardingStepController(step: step, title: OnboardingCopy.Manual.eyebrow) { ManualSetupView(actions: actions, go: go) }
        case .ssh:
            // [ssh] Its sign-in runs through the form's model, so the flow is held busy and ends the same way.
            let model = SSHSetupModel(form: formModel, actions: actions)
            return OnboardingStepController(step: step) { SSHSetupView(model: model) }
        case .access:
            let model = formModel
            model.reviewing = false
            let page = OnboardingStepController(step: .access) {
                SignInView(model: model, accessPage: true)
            }
            // UIKit removes the child only once an interactive pop finishes.
            page.onRemoval = { [weak model] in model?.closeAccess() }
            return page
        case .connect:
            return makeForm()
        }
    }

    private func makeForm() -> UIViewController {
        if let form { return form }
        let model = formModel
        let controller = OnboardingStepController(step: .connect) {
            SignInView(model: model)
        }
        if case .root = mode {
            controller.onRemoval = { [weak model] in
                // A cancelled interactive pop does not detach the controller.
                model?.leftForGuide()
                model?.fromPartnerPicker = false
            }
            let help = UIBarButtonItem(title: String(localized: "Connection guide"), primaryAction: UIAction { [weak self] _ in
                self?.go(.start)
            })
            help.accessibilityLabel = String(localized: "Connection guide")
            help.accessibilityIdentifier = "sign-in.guide"
            controller.navigationItem.rightBarButtonItem = help
        }
        form = controller
        return controller
    }

    private func applyBusy() {
        navigationController.topViewController?.navigationItem.hidesBackButton = isBusy
        if let guide = form?.navigationItem.rightBarButtonItem, guide.accessibilityIdentifier == "sign-in.guide" {
            guide.isEnabled = !isBusy
        }
        applyPopGestures()
        for item in cancels.allObjects { item.isEnabled = !isBusy }
        if case .sheet = mode { navigationController.isModalInPresentation = isBusy || isLocked }
    }

    /// Both swipes back (from the edge, and iOS 26's from anywhere in the content) are off while busy or locked.
    private func applyPopGestures() {
        let enabled = !isBusy && !isLocked
        navigationController.interactivePopGestureRecognizer?.isEnabled = enabled
        navigationController.interactiveContentPopGestureRecognizer?.isEnabled = enabled
    }

    /// Whether a swipe back can start (tests read it).
    var popGesturesEnabled: Bool {
        navigationController.interactivePopGestureRecognizer?.isEnabled != false
            && navigationController.interactiveContentPopGestureRecognizer?.isEnabled != false
    }
}

extension OnboardingNavigationController: UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let flow, !flow.isBusy, !flow.isLocked, viewControllers.count > 1,
              transitionCoordinator == nil, topViewController is OnboardingStepController else { return false }
        return true
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        guard let flow, !flow.isBusy, !flow.isLocked, viewController is OnboardingStepController else { return }
        NavigationFeedback.willShow(viewController, in: navigationController, animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        NavigationFeedback.didShow(viewController, in: navigationController)
        guard let flow, !flow.isBusy, !flow.isLocked, viewControllers.count > 1,
              viewController is OnboardingStepController else { return }
        interactivePopGestureRecognizer?.isEnabled = true
        interactiveContentPopGestureRecognizer?.isEnabled = true
    }

    func navigationController(_ navigationController: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController, to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        guard operation == .push, let source = fromVC as? OnboardingStepController,
              let target = toVC as? OnboardingStepController,
              source.step == .welcome, target.step == .connect else { return nil }
        return FeatherTransition()
    }
}

/// Move one high-resolution copy between live anchors. Leave native back gestures and guide pushes to UIKit.
final class FeatherTransition: NSObject, UIViewControllerAnimatedTransitioning {
    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        InkBotMotion.reduced ? InkBotMotion.fade : 0.51
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        guard let from = context.view(forKey: .from), let to = context.view(forKey: .to),
              let next = context.viewController(forKey: .to) else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        to.frame = context.finalFrame(for: next)
        container.addSubview(to)
        to.layoutIfNeeded()
        // motion-ok: transitionDuration uses only a short fade with Reduce Motion. Only the mark moves.
        let duration = transitionDuration(using: context)
        let animator = UIViewPropertyAnimator(duration: duration, controlPoint1: CGPoint(x: 0.18, y: 0.72),
                                              controlPoint2: CGPoint(x: 0.22, y: 1))
        animator.addAnimations { to.alpha = 1 }
        // Only the mark travels. Both the fields and the native back gesture stay live.
        if !InkBotMotion.reduced,
           let source = from.onboardingAnchor(PartnerArtwork.self),
           let target = to.onboardingAnchor(PartnerArtwork.self),
           let engine = source.engine, engine == target.engine {
            let start = source.convert(source.bounds, to: container)
            let end = target.convert(target.bounds, to: container)
            if container.bounds.contains(start.centerPoint), container.bounds.contains(end.centerPoint) {
                let copy = PartnerArtwork(frame: start)
                copy.render(engine)
                container.addSubview(copy)
                copy.layoutIfNeeded()
                source.isHidden = true
                target.isHidden = true
                animator.addAnimations {
                    copy.center = end.centerPoint
                    copy.transform = CGAffineTransform(scaleX: end.width / start.width, y: end.height / start.height)
                }
                animator.addCompletion { _ in
                    source.isHidden = false
                    target.isHidden = false
                    copy.removeFromSuperview()
                }
            }
        }
        animator.addCompletion { _ in
            if context.transitionWasCancelled { to.removeFromSuperview() }
            context.completeTransition(!context.transitionWasCancelled)
        }
        to.alpha = 0
        animator.startAnimation()
    }
}

private extension CGRect {
    var centerPoint: CGPoint { CGPoint(x: midX, y: midY) }
}

extension UIView {
    func onboardingAnchor<Anchor: UIView>(_ kind: Anchor.Type) -> Anchor? {
        guard !isHidden, alpha > 0, !bounds.isEmpty else { return nil }
        if let anchor = self as? Anchor { return anchor }
        for child in subviews.reversed() {
            if let match = child.onboardingAnchor(kind) { return match }
        }
        return nil
    }
}

/// The same vector drawing is hosted at both ends of the navigation transition.
final class PartnerArtwork: UIView {
    private(set) var engine: GatewayEngine?

    func render(_ value: GatewayEngine) {
        guard value != engine else { return }
        let changing = engine != nil && window != nil && !InkBotMotion.reduced
        engine = value
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        subviews.forEach { $0.removeFromSuperview() }
        let artwork = UIHostingConfiguration { InkBotPartnerMark(engine: value) }
            .margins(.all, 0).makeContentView()
        artwork.frame = bounds
        artwork.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(artwork)
        guard changing else { return }
        artwork.alpha = 0
        artwork.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        UIView.animate(withDuration: InkBotMotion.move, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) { // motion-ok: changing excludes reduced motion
            artwork.alpha = 1
            artwork.transform = .identity
        }
    }
}

struct InkBotPartnerAnchor: UIViewRepresentable {
    let engine: GatewayEngine
    func makeUIView(context: Context) -> PartnerArtwork { PartnerArtwork() }
    func updateUIView(_ view: PartnerArtwork, context: Context) { view.render(engine) }
}

final class WaitingCursorPosition: UIView {}

struct InkBotCursorAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> WaitingCursorPosition {
        let point = WaitingCursorPosition()
        point.isUserInteractionEnabled = false
        point.accessibilityElementsHidden = true
        return point
    }
    func updateUIView(_ view: WaitingCursorPosition, context: Context) {}
}
