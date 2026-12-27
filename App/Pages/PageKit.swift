// Shared pieces of the Jobs, Kanban and Artifacts pages (docs/spec/1x-pages.md §2): the header treatment the Bots
// and Sessions tabs use, the HUD and Undo pill (native glass capsules above the tab bar, never a tab-bar accessory),
// the notice under the bar, page states (skeleton, error with Try Again / Copy Details, empty, search miss), haptics.

import SwiftUI
import UIKit

// MARK: - Section heads

extension Color {
    /// [Mac AAA 2026-11-16] One ink for the count beside a section head's name on the Mac ("Scheduled 4", "Today 6",
    /// a folded group's "3"): the owner's softer project tally (label 2 at three-quarters, full under Increase
    /// Contrast; ProjectCard, owner 2026-11-01). Jobs drew theirs in label 2, Tasks too, Sessions' folded groups in
    /// label 3: three greys for one thing. iPhone and iPad keep `phone`.
    static func inkBotHeadCount(_ contrast: ColorSchemeContrast, phone: Color = .inkBotLabel2) -> Color {
        guard DeviceWord.isMac else { return phone }
        return Color.inkBotLabel2.opacity(contrast == .increased ? 1 : 0.75)
    }
}

extension InkBotPalette {
    /// [Mac AAA 2026-11-16] `Color.inkBotHeadCount` for UIKit heads (Kanban's columns, Artifacts' Unavailable).
    @MainActor static func headCount(phone: UIColor = InkBotPalette.label2) -> UIColor {
        guard DeviceWord.isMac else { return phone }
        return InkBotAccessibility.increaseContrast ? label2 : label2.withAlphaComponent(0.8)
    }
}

// MARK: - Header

enum PageChrome {
    /// The Bots/Sessions title treatment (build 2, owner 2026-10-10: the large title on the bar row, inline, so the list
    /// starts high) and their bar (clear at rest, the page colour once rows scroll under it). One helper for all pages.
    static func applyListHeader(to controller: UIViewController, title: String) {
        controller.title = title
        controller.navigationItem.largeTitleDisplayMode = .inline
        ListBarAppearance.apply(to: controller.navigationItem)
    }

    /// The page's search behind the bar's magnifier (D-P11: the field "takes up so much space").
    static func installSearch(on controller: UIViewController, placeholder: String, updater: UISearchResultsUpdating)
        -> UISearchController {
        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = updater
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = placeholder
        controller.navigationItem.searchController = search
        controller.navigationItem.preferredSearchBarPlacement = .integratedButton
        controller.navigationItem.searchBarPlacementAllowsToolbarIntegration = false
        controller.navigationItem.hidesSearchBarWhenScrolling = false
        return search
    }

    /// A navigation stack for a page tab, set up like the Bots and Sessions tabs'.
    static func navigation(_ root: UIViewController) -> UINavigationController {
        let navigation = PaneNavigationController(rootViewController: root)   // [m9/ipad] routes opens to the right pane
        navigation.navigationBar.prefersLargeTitles = true
        navigation.delegate = PushedPageTitles.shared
        return navigation
    }
}

/// One state per stack, including when multiple tabs share the same navigation delegate.
/// Keep UIKit in charge of both pop gestures. willShow is the start of the transition,
/// didShow tells us which controller actually landed, including on cancellation.
@MainActor final class NavigationFeedback: NSObject, UINavigationControllerDelegate {
    private static var feedbackKey: UInt8 = 0
    private static var silentKey: UInt8 = 0
    private weak var shown: UIViewController?
    private weak var pending: UIViewController?

    private static func state(in navigation: UINavigationController) -> NavigationFeedback {
        if let existing = objc_getAssociatedObject(navigation, &feedbackKey) as? NavigationFeedback { return existing }
        let feedback = NavigationFeedback()
        objc_setAssociatedObject(navigation, &feedbackKey, feedback, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return feedback
    }

    /// A sheet can be configured before its first controller or a shortcut stack is in place.
    /// Only a visible, already-presented stack should seed its source page at install time.
    static func install(on navigation: UINavigationController) {
        guard UIDevice.current.userInterfaceIdiom == .phone, navigation.delegate == nil else { return }
        let feedback = state(in: navigation)
        if navigation.viewIfLoaded?.window != nil { feedback.shown = navigation.topViewController }
        navigation.delegate = feedback
    }

    /// For non-user transitions, e.g. closing a restored session after a server-side deletion.
    /// Suppression belongs to this destination only, never to the next unrelated gesture.
    static func silenceNextTransition(to destination: UIViewController) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        objc_setAssociatedObject(destination, &silentKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// Existing delegates forward here without giving up routing, titles or transition animations.
    static func willShow(_ page: UIViewController, in navigation: UINavigationController, animated: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        state(in: navigation).navigationController(navigation, willShow: page, animated: animated)
    }

    static func didShow(_ page: UIViewController, in navigation: UINavigationController) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        state(in: navigation).landed(page)
    }

    func navigationController(_ navigation: UINavigationController, willShow page: UIViewController, animated: Bool) {
        let silent = objc_getAssociatedObject(page, &Self.silentKey) != nil
        if silent { objc_setAssociatedObject(page, &Self.silentKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
        guard let shown, shown !== page, pending == nil else { return }
        pending = page
        guard !silent, let window = navigation.viewIfLoaded?.window, !window.isHidden,
              !navigation.isBeingPresented, !navigation.isBeingDismissed,
              navigation.presentedViewController == nil || navigation.presentedViewController is UISearchController,
              (navigation.tabBarController as? MainTabController)?.inkBotDrawer.routing != true,
              animated || InkBotMotion.reduced || navigation.transitionCoordinator?.isInteractive == true else { return }
        // The lists give immediate feedback before preparing the conversation. That preparation
        // may outlast a short coalescing interval. A return from the chat remains tactile.
        let listToChat = (shown is SessionsViewController || shown is BotsViewController) && page is ChatViewController
        Haptics.navigationTransition(alreadySignalled: listToChat)
    }

    func navigationController(_ navigation: UINavigationController, didShow page: UIViewController, animated: Bool) {
        landed(page)
    }

    private func landed(_ page: UIViewController) {
        shown = page
        pending = nil
        // A staged destination can arrive directly at didShow during restoration.
        if objc_getAssociatedObject(page, &Self.silentKey) != nil {
            objc_setAssociatedObject(page, &Self.silentKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

/// Pages pushed onto a tab's stack (Artifacts or Settings from More, a job, a skill…) get the standard small centred
/// title. Only a tab's root keeps the large title, inline on the bar row: beside a Back button UIKit drops a large
/// title onto its own row, which put every pushed page low on the screen (owner 2026-10-10, "header too far from the top").
final class PushedPageTitles: NSObject, UINavigationControllerDelegate {
    static let shared = PushedPageTitles()

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController,
                              animated: Bool) {
        AppLog.note("screen", "show \(String(describing: type(of: viewController))) (depth \(navigationController.viewControllers.count))")
        NavigationFeedback.willShow(viewController, in: navigationController, animated: animated)
        InkBotHeader.prepareDestination(viewController, in: navigationController, animated: animated)
        SpringRowPan.dismissAll(animated: false)
        FrameMeter.shared.navigation(navigationController, to: viewController, animated: animated, chat: viewController is ChatViewController)   // [diagnostics]
        // [desktoplook] The docked tab bar leaves under a page that hides the bottom bar (a chat), as the system bar does.
        if let wanted = DesktopTabBar.wanted, wanted != .sidebar { MainTabController.current?.desktopTabBar.navigationWillShow(viewController, in: navigationController, animated: animated) }
        HeldSwipeTabBar.willShow(viewController, in: navigationController)   // the tab bar waits for the finger to let go
        PoppedPageRelease.watch(navigationController, animated: animated)   // [perf] build 300
        #if targetEnvironment(macCatalyst)
        MacBackTitle.name(under: viewController, in: navigationController)   // [mac] stress test #104
        #endif
        #if targetEnvironment(macCatalyst)
        MacPlaceTitle.leadInSettingsPane(viewController, in: navigationController)   // [mac-ui-issues]
        MacPlaceTitle.leadPage(viewController, in: navigationController)   // [Mac UI check 2026-11-13] V17
        #endif
        guard viewController !== navigationController.viewControllers.first else {
            #if targetEnvironment(macCatalyst)
            MacPlaceTitle.leadIfMarked(viewController)
            #endif
            return
        }
        viewController.navigationItem.largeTitleDisplayMode = .never
    }

    /// [restore] A push or a pop landed (a held chat push included): the screen the next cold launch reopens.
    /// [perf] Build 300: after an animated push or pop it is noted a moment later, not in the turn that ends the
    /// transition (its preferences write landed in the pop's last frames). Going to the background notes it at once
    /// anyway (AppDelegate).
    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController,
                              animated: Bool) {
        NavigationFeedback.didShow(viewController, in: navigationController)
        (navigationController.tabBarController as? MainTabController)?.inkBotDrawer.didShow(viewController, in: navigationController)
        if animated { noteLaunchScreenSoon() } else { MainTabController.current?.noteLaunchScreen() }
        ListTrail.page(viewController)   // [diagnostics] Mac 479: a loop crash names a SwiftUI list by address only
        // [desktoplook] The docked tab bar matches the stack that landed (a slide that went astray can't leave it drawn).
        if let wanted = DesktopTabBar.wanted, wanted != .sidebar { MainTabController.current?.desktopTabBar.navigationDidShow(in: navigationController) }
        PointerEffects.install(in: viewController)   // [m9/ipad] rows and round buttons answer a trackpad's pointer
        #if targetEnvironment(macCatalyst)
        MacWindow.pageBar(viewController)            // [mac] rows don't show through the page's title
        #endif
    }

    private var launchNotePending = false

    private func noteLaunchScreenSoon() {
        guard !launchNotePending else { return }
        launchNotePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + PoppedPageRelease.delay) { [weak self] in
            self?.launchNotePending = false
            MainTabController.current?.noteLaunchScreen()
        }
    }
}

#if targetEnvironment(macCatalyst)
/// [mac] Stress test 2026-10-28 #104: the Back button names the page it goes back to on the Mac, in both looks (a bare
/// chevron in the Desktop Look, a glass circle in the iOS look). The page under the one shown keeps a title of its own
/// for Back (a list's count stays: it set one); the Desktop Look's stand-in reads the same title (`DesktopBack`).
@MainActor enum MacBackTitle {
    static func name(under page: UIViewController, in navigation: UINavigationController) {
        let stack = navigation.viewControllers
        guard let index = stack.firstIndex(of: page), index > 0 else { return }
        let item = stack[index - 1].navigationItem
        // A page that asked for a bare chevron (`.minimal`, a sheet's flow) keeps it.
        guard item.backButtonTitle == nil, item.backButtonDisplayMode == .default else { return }
        let title = stack[index - 1].title ?? item.title
        if let title, !title.isEmpty { item.backButtonTitle = title }
    }
}
#endif

/// [perf] Build 300, "Smooth back to Bots": a popped page (a chat, mostly) is let go of a moment after the pop, not in
/// the turn that ends it. UIKit drops its last hold on the page there, and taking down a chat's views (its table, its
/// cells, the composer) cost the pop's last frames ~5 ms on a simulator. Held here, it is released once no transition
/// is running (`delay` after the pop, later if another push or pop has started by then). The page has already left:
/// its `viewDidDisappear` / `didMove(toParent: nil)` ran on time (a chat detaches from its session there), only its
/// memory waits.
@MainActor
enum PoppedPageRelease {
    static let delay: TimeInterval = 0.35
    private(set) static var held: [UIViewController] = []
    private static var running = 0
    private static var scheduled = false

    /// Called as a navigation controller is about to show a page: a pop's outgoing page is held from its end.
    static func watch(_ navigationController: UINavigationController, animated: Bool) {
        guard animated, let coordinator = navigationController.transitionCoordinator else { return }
        running += 1
        let from = coordinator.viewController(forKey: .from)
        coordinator.animate(alongsideTransition: nil) { context in
            running -= 1
            // A pop that went through (an edge swipe can be called off): the outgoing page is no longer on the stack.
            if !context.isCancelled, let from, from.navigationController == nil,
               !navigationController.viewControllers.contains(where: { $0 === from }) {
                hold(from)
            }
        }
    }

    static func hold(_ page: UIViewController) {
        held.append(page)
        schedule()
    }

    private static func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            scheduled = false
            // Another push or pop under way: after it, so its frames don't pay for this one.
            guard running == 0 else { schedule(); return }
            held.removeAll()
        }
    }
}

// MARK: - Haptics

@MainActor
enum PagesHaptics {
    static func selection() { Haptics.play(.selection) }
    static func success() { Haptics.play(.success) }
    static func error() { Haptics.play(.error) }
}

// MARK: - HUD, Undo pill, notice

/// A short result out of sight ("Run Started"): the app's one toast (`InkBotToast`) over the tab bar, a thin forwarder
/// kept for its callers. `lift`: points more above the foot (a sheet's own button row, which it would sit on).
enum PagesHUD {
    @discardableResult
    static func show(_ text: String, detail: String? = nil, symbol: String? = nil, from controller: UIViewController,
                     duration: TimeInterval? = nil, lift: CGFloat = 0) -> InkBotToast? {
        InkBotToast.show(text, symbol: symbol, detail: detail, duration: duration.map { .seconds($0) } ?? .auto, in: controller,
                     lift: lift, identifier: "pages.hud")
    }
}

/// A notice about the page ("Couldn't refresh. Showing what was saved."): the app's one toast, over the screen `view`
/// belongs to. A long one stays long enough to read (the toast's clock).
@MainActor
final class PageNoticeHost {
    private weak var view: UIView?

    init(in view: UIView) {
        self.view = view
    }

    func show(_ text: String, seconds: TimeInterval? = nil) {
        InkBotToast.show(text, duration: seconds.map { .seconds(max($0, InkBotToast.seconds(for: text, action: false))) } ?? .auto,
                     over: view, identifier: "pages.notice")
    }

    /// [task-ideas] With a move ("Added … · Show"): tappable, held while touched, as every toast with an action.
    func show(_ text: String, seconds: TimeInterval = 5, action: (title: String, handler: () -> Void)) {
        InkBotToast.show(text, action: (action.title, action.handler), duration: .seconds(max(seconds, 5)), over: view,
                     identifier: "pages.notice")
    }
}

/// One persistent error per list, owned by that page. Keep its last row reachable, even in
/// selection mode. A retry belongs to this exact presentation and can only run once.
@MainActor final class PageActionFailure {
    private weak var container: UIScrollView?
    private weak var banner: UIView?
    private var presentation: UUID?

    var isShowing: Bool { container != nil }
    var identifier: String? { container?.accessibilityIdentifier }

    func show(_ title: String, message: String? = nil, in page: UIViewController, identifier: String,
              tone: InkBotTone = .danger, actionTitle: String = String(localized: "Try Again"), retry: (() -> Void)? = nil) {
        clear()
        let token = UUID()
        presentation = token
        let dismiss = { [weak self] in
            guard let self, self.presentation == token else { return }
            self.clear()
        }
        let action: (() -> Void)? = retry.map { retry in
            { [weak self] in
                guard let self, self.presentation == token else { return }
                self.clear()
                retry()
            }
        }
        let view = UIHostingConfiguration {
            InkBotBanner(tone: tone, title: title, message: message, recordError: false,
                         actionTitle: action == nil ? nil : actionTitle,
                         actionIdentifier: identifier + ".retry", onAction: action, onDismiss: dismiss)
        }.inkBotMargins().margins(.all, 0).makeContentView()
        let scroll = UIScrollView()
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.accessibilityIdentifier = identifier
        scroll.backgroundColor = InkBotPalette.page
        scroll.layer.cornerCurve = .continuous
        scroll.layer.cornerRadius = InkBotShape.radius(dp(InkBotRadius.card), .card)
        scroll.addSubview(view)
        page.view.addSubview(scroll)
        container = scroll
        banner = view
        page.view.setNeedsLayout()
        InkBotAnnounce.say([title, message].compactMap { $0 }.joined(separator: " "), priority: .high, coalesce: true)
    }

    func clear() {
        presentation = nil
        let parent = container?.superview
        container?.removeFromSuperview()
        container = nil
        banner = nil
        parent?.setNeedsLayout()
    }

    /// The caller owns the list's normal bottom inset, including any selection toolbar.
    func layout(list: UIScrollView, above toolbar: CGFloat = 0) {
        var bottom = toolbar
        if let container, let banner, let parent = container.superview {
            let area = parent.safeAreaLayoutGuide.layoutFrame
            let gap = dp(8)
            let width = min(dp(600), max(1, area.width - dp(24)))
            let size = banner.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                      withHorizontalFittingPriority: .required,
                                                      verticalFittingPriority: .fittingSizeLevel)
            let keyboard = parent.keyboardLayoutGuide.layoutFrame
            let keyboardTop = keyboard.isEmpty ? area.maxY : keyboard.minY
            let foot = min(area.maxY - toolbar, keyboardTop) - gap
            let height = min(ceil(size.height), max(0, (foot - area.minY) * 0.5))
            let frame = CGRect(x: area.midX - width / 2, y: foot - height, width: width, height: height)
            if container.frame != frame { container.frame = frame }
            let content = CGRect(x: 0, y: 0, width: width, height: ceil(size.height))
            if banner.frame != content { banner.frame = content }
            if container.contentSize != content.size { container.contentSize = content.size }
            bottom = area.maxY - container.frame.minY + gap
        }
        if list.contentInset.bottom != bottom {
            list.contentInset.bottom = bottom
            list.verticalScrollIndicatorInsets.bottom = bottom
        }
    }
}

// MARK: - States

enum PageStates {
    /// Jobs and Tasks can both receive a search before their first read finishes. A miss requires a real list.
    enum ListState: Equatable { case pending, failed(String), content, searchMiss(String), empty }

    static func listState(hasList: Bool, loading: Bool, error: String?, query: String, matches: Bool) -> ListState {
        guard hasList else {
            if !loading, let error { return .failed(error) }
            return .pending
        }
        if matches { return .content }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? .empty : .searchMiss(words)
    }

    /// Load failed with nothing cached: the reason in words, Try Again and Copy Details (`InkBotEmptyState.error`).
    static func error(title: String, reason: String, retry: @escaping () -> Void) -> UIContentUnavailableConfiguration {
        InkBotEmptyState.error(title: title, reason: reason, retry: retry)
    }

    /// Details never carry a token or cookie.
    static func scrubbed(_ text: String) -> String {
        // Key=value forms only ("token=…", "Authorization: Bearer …", "session_id=…"); words like "Session not found" stay.
        let pairs = RX.c(#"(?i)\b(token|ticket|cookie|authorization|session_id|sessionid)\s*[=:]\s*(?:bearer\s+)?[^\s&;]+"#).replace(text, with: "$1=…")
        return RX.c(#"(?i)\bbearer\s+[A-Za-z0-9._~+/=-]{8,}"#).replace(pairs, with: "Bearer …")
    }

    /// [design-study step 2] The one empty state (`InkBotEmptyState.configuration`). `titleFont`: a lighter title for a
    /// sheet that asks for one (item 10: Commands beside Capabilities).
    static func empty(symbol: String, title: String, text: String, titleFont: UIFont? = nil) -> UIContentUnavailableConfiguration {
        var config = InkBotEmptyState.configuration(symbol: symbol, title: title, text: text)
        if let titleFont { config.textProperties.font = titleFont }
        return config
    }

    static func searchMiss(_ words: String, text: String = String(localized: "Check the spelling, or try another word.")) -> UIContentUnavailableConfiguration {
        InkBotEmptyState.search(words, text: text)
    }
}

/// UX study #206: a UIKit list's first read gets `RosterStateCopy.slowAfter` (15 s), then it says the gateway is slow
/// (MoreSkeleton's line). `update` on every reload: while loading it arms once; otherwise it resets.
@MainActor
final class SlowLoadClock {
    private lazy var delay = InkBotDelayedShow(after: RosterStateCopy.slowAfter, onShow: { [weak self] in
        InkBotAnnounce.say(RosterStateCopy.slowPage)
        self?.onSlow?()
    })
    var slow: Bool { delay.isShown }
    /// The 15 s have passed: the list redraws with the slow line.
    var onSlow: (() -> Void)?

    func update(loading: Bool) { delay.update(waiting: loading) }

    /// Try Again (or the read ended): the line goes and the 15 s start over.
    func restart() { delay.reset() }
}

/// UX study #206: the slow line over a shortened skeleton, with Try Again (MoreSkeleton's, and the Jobs list's).
struct PageSlowNote: View {
    var retry: (() -> Void)?
    var identifier = "more.page.slow"

    var body: some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            Text(RosterStateCopy.slowPage)
                .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                Button(action: retry) {
                    Text(RosterStateCopy.tryAgain)
                        .font(Font.inkBot(.subheadline, weight: .medium))
                        .frame(minHeight: InkBotButtonMetrics.touchHeight)
                        .contentShape(Rectangle())
                }
                    .accessibilityIdentifier(identifier + ".retry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkBotPictureBacking()   // [backdrop-cards]
        .padding(.horizontal, Backdrop.app.cards && Backdrop.app.shows ? BackdropCards.side : ListGutter.side)   // [backdrop-cards] as wide as a card
        .padding(.vertical, dp(12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

/// Skeleton rows shaped like the page's rows (title bar + shorter subtitle bar; a leading tile on Artifacts), drawn
/// with the one placeholder (`InkBotSkeleton`) and its light, which every row shows in step.
struct PageSkeletonRow: View {
    var tile: Bool = false

    var body: some View {
        let native = !DeviceWord.isMac && !Theme.isDesktop
        let icon = native ? InkBotListStyle.avatar : dp(36)
        HStack(spacing: native ? InkBotListStyle.gap : dp(14)) {
            if tile {
                InkBotSkeletonBar(width: icon, height: icon, radius: InkBotSkeleton.blockRadius)
                    .frame(width: native ? InkBotListStyle.slot : icon)
            }
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: dp(6)) {
                    InkBotSkeletonBar(width: geo.size.width * 0.55, height: dp(15))
                    InkBotSkeletonBar(width: geo.size.width * 0.8, height: dp(12))
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: native ? InkBotListStyle.minimumHeight : (tile ? dp(36) : dp(33)) + dp(20))
        .inkBotColumn()
        .accessibilityHidden(true)
        .inkBotSkeletonShine()
    }
}

/// The trailing ⋯ of a row: horizontal `ellipsis` in a 44 pt button (owner decision 4).
struct RowMoreButton<Items: View>: View {
    var label: String
    @ViewBuilder var items: () -> Items
    var body: some View {
        Menu(content: items) {
            InkActionIcon("ellipsis", size: InkBotFont.symbolSize(20, cap: 28))
                .inkBotSymbolFont(20, weight: .semibold, cap: 28)
                .frame(width: InkBotButtonMetrics.touchHeight, height: InkBotButtonMetrics.touchHeight)
                .contentShape(Rectangle())
        }
        .foregroundStyle(Color.inkBotLabel2)
        .accessibilityLabel(label)
    }
}

/// [header-menus] A header's ⋯: its hold menu one tap away (owner 2026-11-03, menu review "Actions you can only reach by
/// long-press": renaming or deleting a section or project was only a hold on its header away). Smaller than a row's ⋯,
/// in label-2, so a list of headers stays quiet; the touch is 44 pt across and `height` down, reaching `above` into the
/// break over the header as the header's own tap does. The plain button style keeps the Mac's pop-up look away.
struct HeaderMoreButton<Items: View>: View {
    var label: String
    var identifier: String
    /// The glyph at the default text size; it grows with the text up to `cap`, so it never crowds the name.
    var glyph: CGFloat = 15
    var cap: CGFloat = dp(22)
    /// The touch's width: 44 pt; the Mac's project header takes a pointer's smaller frame.
    var width: CGFloat = dp(44)
    var height: CGFloat = dp(44)
    var above: CGFloat = 0
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu(content: items) {
            InkActionIcon("ellipsis", size: InkBotFont.symbolSize(glyph, cap: cap))
                .inkBotSymbolFont(glyph, weight: .semibold, cap: cap)
                .foregroundStyle(Color.inkBotLabel2)
                .frame(width: width, height: height)
                .contentShape(.interaction, RaisedHitShape(above: above))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

nonisolated extension UIFont {
    func pagesWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// MARK: - The bar's tips

#if targetEnvironment(macCatalyst)
/// [Mac UI check 2026-11-13] An icon-only bar button names itself when the pointer rests on it ("New Job", "Search
/// Sessions"), as the sidebar's buttons do. The window's tip (`MacToolTips`) reads the label off the view under the
/// pointer, and a plain bar item's view doesn't carry its item's label, so the tip found nothing over the bars' "+",
/// magnifiers and ⋯. One tip on each place's bar finds the item under the pointer by its frame and says its label.
@MainActor final class BarItemTips: NSObject, UIToolTipInteractionDelegate {
    static let shared = BarItemTips()

    static func install(on bar: UINavigationBar?) {
        guard let bar, !bar.interactions.contains(where: { ($0 as? UIToolTipInteraction)?.delegate === shared }) else { return }
        let interaction = UIToolTipInteraction()
        interaction.delegate = shared
        bar.addInteraction(interaction)
    }

    func toolTipInteraction(_ interaction: UIToolTipInteraction, configurationAt point: CGPoint) -> UIToolTipConfiguration? {
        guard let bar = interaction.view as? UINavigationBar, let top = bar.topItem else { return nil }
        for item in (top.leftBarButtonItems ?? []) + (top.rightBarButtonItems ?? []) {
            // Words of its own (Edit, Done) or its own view (a pop-up with its title) need no tip.
            guard item.customView == nil, !item.isHidden, item.image != nil, (item.title ?? "").isEmpty,
                  let label = item.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty,
                  let frame = item.frame(in: bar), frame.contains(point) else { continue }
            return UIToolTipConfiguration(toolTip: label, in: frame)
        }
        // Anything else on the bar (a pop-up, a button of the page's own) keeps the window's tip.
        var view = bar.hitTest(point, with: nil)
        while let current = view, current !== bar {
            if let tip = MacToolTips.tip(for: current) { return UIToolTipConfiguration(toolTip: tip, in: current.convert(current.bounds, to: bar)) }
            view = current.superview
        }
        return nil
    }
}
#endif

extension UIViewController {
    /// [Mac UI check 2026-11-13] The tips for this page's bar buttons (`BarItemTips`); nothing off the Mac.
    func installBarItemTips() {
        #if targetEnvironment(macCatalyst)
        BarItemTips.install(on: navigationController?.navigationBar)
        #endif
    }
}
