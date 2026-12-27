import Observation
import UIKit

/// Share the active conversation's subscription state between More, the model picker
/// and the actionable limit notice. Quota refreshes never change the navigation bar.
@MainActor
final class ChatSubscriptions {
    private weak var screen: ChatViewController?
    private weak var sheet: UIViewController?
    private let store: SubscriptionStore
    var modelPickerStore: SubscriptionStore? { matchesChat ? store : nil }
    private var visible = false
    private(set) var exhaustedText: String?

    var matchesChat: Bool {
        guard let screen, let menus = screen.menus, !menus.isTaskChat,
              let live = menus.live, let services = menus.host as? any AppServices,
              services.account?.id == live.account.id
        else { return false }
        return store.services === services && store.chat === live && store.menus === menus
    }

    init?(screen: ChatViewController) {
        guard screen.traitCollection.userInterfaceIdiom == .phone,
              let menus = screen.menus, !menus.isTaskChat,
              let live = menus.live,
              let services = menus.host as? any AppServices, services.account?.id == live.account.id
        else { return nil }
        self.screen = screen
        store = SubscriptionStore(services: services, chat: live, menus: menus)
        observeReading()
    }

    func start() {
        guard !visible else { return }
        visible = true
        store.start()
        screen?.syncSubscriptionNotice()
    }

    func stop(unlessPresenting: Bool = false) {
        guard visible else { return }
        // In compact height the same sheet can cover the entire conversation.
        if unlessPresenting, let sheet, sheet.presentingViewController != nil { return }
        visible = false
        store.stop()
    }

    func chatChanged() {
        guard visible else { return }
        store.chatChanged()
        // The turn and connection state are not Observation properties.
        updateHint(switchHint())
    }

    /// A recoverable shortfall is useful above the keyboard. A stale reading,
    /// an unknown allowance or an unusable second account is not an action.
    private func switchHint() -> String? {
        guard !store.stale, let gauge = store.current?.tightest, gauge.left == 0,
              store.accounts.contains(where: { !$0.isCurrent && ($0.tightest?.left ?? 0) > 0 && store.canSwitch($0) })
        else { return nil }
        return gauge.title == String(localized: "Weekly allowance")
            ? String(localized: "Weekly allowance used up")
            : String(localized: "Allowance used up")
    }

    private func observeReading() {
        let hint = withObservationTracking {
            switchHint()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeReading() }
        }
        updateHint(hint)
    }

    private func updateHint(_ hint: String?) {
        guard exhaustedText != hint else { return }
        exhaustedText = hint
        if visible { screen?.syncSubscriptionNotice() }
    }

    func usageAction() -> UIAction {
        let quota = !store.accounts.isEmpty
        let title = quota ? String(localized: "Subscription quota") : String(localized: "Chat usage")
        let action = UIAction(title: title, image: ChatViewController.headerImage("chart.pie")) { [weak self] _ in
            self?.open(showUsage: !quota)
        }
        action.accessibilityIdentifier = quota ? "chat.more.subscription" : "chat.more.session-usage"
        return action
    }

    func open(showUsage: Bool = false) {
        guard visible, matchesChat, let screen, screen.presentedViewController == nil,
              screen.viewIfLoaded?.window != nil, !screen.isMovingFromParent,
              let menus = screen.menus else { return }
        menus.closeModelPanel()
        screen.stowKeys()
        let panel = SubscriptionSheet.make(store: store, openUsage: { [weak menus] in menus?.presentUsage() },
                                           showUsage: showUsage)
        sheet = panel
        screen.present(panel, animated: !InkBotMotion.reduced)
    }
}

/// Inline in the existing composer stack, never floating over a message.
/// Built only when an alternative account can actually be selected.
@MainActor
final class ChatSubscriptionNotice: UIStackView {
    let text: String

    init(text: String, open: @escaping @MainActor () -> Void) {
        self.text = text
        super.init(frame: .zero)
        alignment = .center
        spacing = 8
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = .init(top: 0, leading: 12, bottom: 0, trailing: 12)
        let label = UILabel()
        label.text = text
        label.textColor = ChatPalette.label2
        label.font = InkBotFont.preferred(.footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        addArrangedSubview(label)

        let action = UIButton(type: .system)
        action.accessibilityIdentifier = "chat.subscription.switch"
        action.setTitle(String(localized: "Switch account"), for: .normal)
        action.titleLabel?.font = InkBotFont.preferred(.footnote)
        action.titleLabel?.adjustsFontForContentSizeCategory = true
        action.titleLabel?.numberOfLines = 0
        action.tintColor = ChatPalette.tint
        action.addAction(UIAction { _ in open() }, for: .primaryActionTriggered)
        action.setContentHuggingPriority(.required, for: .horizontal)
        action.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        addArrangedSubview(action)
        let floor = action.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        floor.priority = .defaultHigh
        floor.isActive = true
        fitType()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (row: ChatSubscriptionNotice, _) in
            row.fitType()
        }
    }

    private func fitType() {
        axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
