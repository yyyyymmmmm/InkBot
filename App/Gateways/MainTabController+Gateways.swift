// A gateway switch keeps the tab controller and its selected tab (spec 1x-settings §4.4 step 4) but makes every
// per-account tab owner again for the new account: the list screens (an open chat belonged to the old gateway; search
// and collapsed sections reset; both lists paint from the new gateway's caches) and anything another stream built for
// the old account in `MainTabController.installTabs` (the pages stream's Jobs / Kanban / More hold the old client).
// Presented sheets (Settings) stay. `.inkBotGatewayDidSwitch` tells owners that live outside the tabs.

import UIKit

extension Notification.Name {
    /// Posted on the main thread after a gateway switch (or Add Gateway…) made the new account current and the tabs were
    /// rebuilt. `object` is the new `GatewayAccount`.
    static let inkBotGatewayDidSwitch = Notification.Name("hq.gatewayDidSwitch")
    /// [all-gateways] Posted after focusing another pooled gateway without tearing down the unified Bots list.
    /// `object` is the newly focused `GatewayAccount`.
    static let inkBotGatewayDidFocus = Notification.Name("hq.gatewayDidFocus")
}

extension MainTabController {
    /// Global commands may originate in an auxiliary window. Never use scene enumeration
    /// order to choose between equally eligible main windows.
    static var current: MainTabController? { resolveTabs(for: nil) }

    static func current(for services: any AppServices) -> MainTabController? {
        resolveTabs(for: services)
    }

    private static func resolveTabs(for services: (any AppServices)?) -> MainTabController? {
        var best: MainTabController?
        var bestRank = -1
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                guard let root = AppRoot.tabs(window) else { continue }
                if let services, root.services !== services { continue }
                let rank: Int
                if window.isHidden {
                    rank = 0
                } else if scene.activationState == .foregroundActive {
                    #if targetEnvironment(macCatalyst)
                    rank = window.inkBotIsAppKitKey ? 4 : 3
                    #else
                    rank = window.isKeyWindow ? 4 : 3
                    #endif
                } else {
                    rank = scene.activationState == .foregroundInactive ? 2 : 1
                }
                if rank > bestRank {
                    best = root
                    bestRank = rank
                } else if rank == bestRank, best !== root {
                    best = nil
                }
            }
        }
        return best
    }

    func gatewayDidSwitch() {
        // A search in progress belongs to the screens about to go.
        for controller in [botsViewController, sessionsViewController] as [UIViewController] {
            if let search = controller.navigationItem.searchController, search.isActive { search.isActive = false }
        }
        installTabs(fresh: true)
        connectionDidChange()
        updateBadges()
        NotificationCenter.default.post(name: .inkBotGatewayDidSwitch, object: services.account)
    }

    /// [all-gateways] Refreshes connection state, Sessions, and badges after promoting a pooled gateway without
    /// rebuilding the unified Bots list. Non-Bots tabs listening to `.inkBotGatewayDidFocus` refresh for the focused gateway.
    func gatewayDidFocus() {
        refreshToolTabsForFocusedGateway()
        sessionsViewController.setNeedsReload(animated: false)
        connectionDidChange()
        updateBadges()
        #if targetEnvironment(macCatalyst)
        if let split, split.isViewLoaded { split.macWorkspaceBar.sync() }
        #endif
        NotificationCenter.default.post(name: .inkBotGatewayDidFocus, object: services.account)
    }

    /// The chat on top of the selected tab, if one is open.
    var topChatScreen: ChatViewController? {
        chatOnShow   // [m9/ipad] either layout
    }
}
