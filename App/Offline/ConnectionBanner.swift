// Connection recovery belongs to the active gateway's menu. Foregrounding,
// switching tabs and changing retry counts must not compete with navigation.

import UIKit

@MainActor extension GatewayRecovery {
    static func action(for services: any AppServices) -> UIAction? {
        guard let model = services as? AppModel, let account = model.account?.id, let client = model.client,
              let recovery = current(in: model) else { return nil }
        let accounts = model.settingsHub.accounts
        let target: String?
        if accounts.count > 1, let active = accounts.first(where: { $0.id == account }) {
            let ambiguous = accounts.contains { $0.id != account && $0.title == active.title }
            target = ambiguous ? active.hostAndPort : active.title
        } else {
            target = nil
        }
        return recovery.menuItem(target: target) { [weak model, weak client] in
            // A menu can stay open across a new login, a gateway switch or a successful retry.
            guard let model, let client, model.client === client, model.account?.id == account,
                  current(in: model) == recovery else { return }
            switch recovery {
            case .reconnect: client.reconnectNow()
            case .signInAgain: model.offlineHub.signInAgain()
            }
        }
    }

    private static func current(in model: AppModel) -> Self? {
        guard model.settingsHub.switchingTo == nil else { return nil }
        let choice = Self.offered(for: model.connection)
        if choice == .signInAgain, !model.offlineHub.sessionEnded { return nil }
        return choice
    }

    func menuItem(target: String?, perform: @escaping @MainActor () -> Void) -> UIAction {
        let action = UIAction(title: title, image: UIImage(systemName: symbol)) { _ in perform() }
        action.subtitle = target
        action.accessibilityIdentifier = self == .reconnect ? "gateway-menu-reconnect" : "gateway-menu-sign-in"
        return action
    }
}
