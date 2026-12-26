// The transport retries silently. A manual action is offered only when the user
// opens the gateway menu. No timer or transport event can present a window overlay.

import Foundation

nonisolated enum GatewayRecovery: Sendable, Equatable {
    case reconnect
    case signInAgain

    static func offered(for state: ConnectionState) -> Self? {
        switch state.forDisplay {
        case .ready, .connecting: nil
        case .reconnecting(let attempt): attempt > 0 ? .reconnect : nil
        case .offline: .reconnect
        case .signedOut: .signInAgain
        }
    }

    var title: String {
        switch self {
        case .reconnect: String(localized: "Reconnect")
        case .signInAgain: OfflineNotices.signInAgainAction
        }
    }

    var symbol: String {
        switch self {
        case .reconnect: "arrow.clockwise"
        case .signInAgain: "person.badge.key"
        }
    }
}
