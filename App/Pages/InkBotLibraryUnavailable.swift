import UIKit

/// OpenClaw has no Hermes artifact index. Avoid creating an ArtifactsStore for that account.
final class InkBotLibraryUnavailable: UIViewController {
    private let services: any AppServices
    private var header: InkBotHeader?

    init(services: any AppServices) {
        self.services = services
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Work Library")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.page
        if UIDevice.current.userInterfaceIdiom != .phone {
            navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "sidebar.left"), primaryAction: UIAction { [weak self] _ in
                (self?.tabBarController as? MainTabController)?.openInkBotNavigation()
            })
            navigationItem.leftBarButtonItem?.accessibilityLabel = String(localized: "Show Sidebar")
        }
        var unavailable = UIContentUnavailableConfiguration.empty()
        unavailable.image = UIImage(systemName: "folder")
        unavailable.text = String(localized: "Library unavailable on this gateway")
        unavailable.secondaryText = String(localized: "OpenClaw does not provide a shared file library. Find attachments in their original chats.")
        contentUnavailableConfiguration = unavailable
        header = InkBotHeader(host: self, services: services, scrollView: nil,
                               title: String(localized: "Work Library"), search: { [weak self] in
            (self?.tabBarController as? MainTabController)?.openGlobalSearch()
        }, add: nil, secondary: nil, phoneTitleID: "inkbot.library.heading")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        header?.bindGateways((tabBarController as? MainTabController)?.pages?.inkBotSwitcher(for: self))
        header?.willAppear(animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        header?.willDisappear(animated)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        header?.layout()
    }
}
