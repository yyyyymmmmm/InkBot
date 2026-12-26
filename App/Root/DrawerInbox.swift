import Observation
import UIKit

/// One refresh loop per visible tab controller, not one per list header or drawer presentation.
@MainActor final class DrawerInboxMonitor: NSObject {
    private weak var pages: (any PagesServices)?
    private let dots = NSHashTable<DrawerInboxDot>.weakObjects()
    private var timer: Timer?
    private var profiles = Set<String>()
    private var nextRefresh = Date.distantPast
    private(set) var inbox: AIInbox?
    private var observation = UUID()
    private var needsAction = false
    var sourceChanged: (() -> Void)?

    func attach(_ dot: DrawerInboxDot) {
        dots.add(dot)
        dot.display(needsAction: needsAction)
    }

    func start(_ pages: any PagesServices) {
        self.pages = pages
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                name: UIApplication.didBecomeActiveNotification, object: nil)
        }
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        pages = nil
        guard inbox != nil else { return }
        inbox = nil
        display(false)
        sourceChanged?()
    }

    isolated deinit { timer?.invalidate() }

    @objc private func refresh() { update(force: true) }

    func update(force: Bool = false) {
        guard let pages else { return }
        let source = AIInbox.shared(for: pages)
        let owners = Set(pages.bots.map(\.id))
        let changed = source !== inbox || owners != profiles
        profiles = owners
        if source !== inbox {
            inbox = source
            if let source { observe(source) } else { display(false) }
            sourceChanged?()
        }
        guard let source else { return }
        guard force || changed || Date() >= nextRefresh else {
            // Approval requests are local and don't publish a change callback.
            source.syncApprovals()
            return
        }
        nextRefresh = Date().addingTimeInterval(60)
        Task { await source.refresh(passive: true) }
    }

    private func observe(_ source: AIInbox) {
        let token = UUID()
        observation = token
        let pending = withObservationTracking {
            source.needsActionCount > 0
        } onChange: { [weak self, weak source] in
            Task { @MainActor in
                guard let self, let source, self.inbox === source else { return }
                guard self.observation == token else { return }
                self.observe(source)
            }
        }
        display(pending)
    }

    private func display(_ pending: Bool) {
        guard needsAction != pending else { return }
        needsAction = pending
        for dot in dots.allObjects { dot.display(needsAction: pending) }
    }
}

/// Decorative only: the sidebar button owns the single hit target and VoiceOver value.
@MainActor final class DrawerInboxDot: UIView {
    init(button: UIButton) {
        super.init(frame: .zero)
        isHidden = true
        isAccessibilityElement = false
        isUserInteractionEnabled = false
        backgroundColor = InkBotPalette.red
        layer.cornerRadius = 4
        translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(self)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 8), heightAnchor.constraint(equalToConstant: 8),
            topAnchor.constraint(equalTo: button.topAnchor, constant: 5),
            trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -5)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func display(needsAction: Bool) {
        isHidden = !needsAction
        superview?.accessibilityValue = needsAction ? String(localized: "Needs Action") : nil
    }
}

@MainActor final class DrawerInboxRow: DrawerMenuButton {
    private let tray = UIImageView(image: InkGlyph.image("tray", size: 23) ?? UIImage(systemName: "tray", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)))
    let caption = UILabel()
    let badge = UILabel()

    private let phoneWorkspace: Bool

    init(unread: Int = 0, phoneWorkspace: Bool = false, onOpen: @escaping @MainActor () -> Void) {
        self.phoneWorkspace = phoneWorkspace
        super.init(frame: .zero)
        accessibilityIdentifier = "inkbot.drawer.inbox"
        accessibilityLabel = String(localized: "Inbox")
        isAccessibilityElement = true
        isPointerInteractionEnabled = true
        tray.tintColor = InkBotPalette.navIcon
        tray.contentMode = .center
        tray.isAccessibilityElement = false
        addSubview(tray)
        caption.text = accessibilityLabel
        caption.textColor = InkBotPalette.label
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.65
        caption.isAccessibilityElement = false
        addSubview(caption)
        badge.isAccessibilityElement = false
        badge.isUserInteractionEnabled = false
        badge.textAlignment = .center
        // Counts are informational. Reserve the red dot for an actionable request.
        badge.textColor = InkBotPalette.settingsHint
        badge.backgroundColor = InkBotPalette.searchFill
        badge.clipsToBounds = true
        addSubview(badge)
        addAction(UIAction { _ in onOpen() }, for: .primaryActionTriggered)
        display(unread: unread)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private(set) var inbox: AIInbox?

    func bind(_ source: AIInbox?) {
        isHidden = source == nil
        guard inbox !== source else { return }
        inbox = source
        guard let source else { display(unread: 0); return }
        observeUnread(source)
    }

    private var observation = UUID()

    private func observeUnread(_ source: AIInbox) {
        let token = UUID()
        observation = token
        let count = withObservationTracking {
            source.unreadCount
        } onChange: { [weak self, weak source] in
            Task { @MainActor in
                guard let self, let source, self.inbox === source else { return }
                guard self.observation == token else { return }
                self.observeUnread(source)
            }
        }
        display(unread: count)
    }

    func display(unread: Int) {
        badge.isHidden = unread <= 0
        badge.text = unread <= 0 ? nil : (unread > 99 ? "99+" : String(unread))
        accessibilityValue = unread > 0 ? String(localized: "\(unread) unread") : nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let content = bounds.insetBy(dx: 20, dy: 0)
        if phoneWorkspace {
            tray.frame = DrawerPhoneStyle.glyphFrame(in: bounds, rtl: rtl)
            caption.font = DrawerPhoneStyle.rowFont(traitCollection)
        } else {
            tray.frame = CGRect(x: rtl ? content.maxX - 30 : content.minX, y: 0, width: 30, height: bounds.height)
            caption.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: InkBotFont.system(ofSize: 17, weight: .medium),
                                                                       compatibleWith: traitCollection)
        }
        badge.font = InkBotFont.scaled(13, weight: .semibold, like: .caption1, cap: 14,
                                      category: traitCollection.preferredContentSizeCategory)
        let size = badge.intrinsicContentSize
        let height = max(20, ceil(size.height) + 2)
        let width = badge.isHidden ? 0 : max(height, ceil(size.width) + 8)
        badge.frame = CGRect(x: rtl ? content.minX : content.maxX - width, y: bounds.midY - height / 2,
                             width: width, height: height)
        badge.layer.cornerRadius = height / 2
        let gap = InkBotSpacing.itemGap
        let leading = rtl ? badge.frame.maxX + gap : tray.frame.maxX + gap
        let trailing = rtl ? tray.frame.minX - gap : badge.frame.minX - gap
        caption.frame = CGRect(x: leading, y: 0, width: max(0, trailing - leading), height: bounds.height)
    }
}
