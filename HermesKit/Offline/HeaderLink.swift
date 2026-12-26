// Navigation surfaces only account issues that require intervention. Detailed transport
// state and outage duration remain available to connection diagnostics.

import Foundation

nonisolated enum HeaderLink {
    /// Reconnecting this long reads "Offline".
    static let offlineAfter: TimeInterval = 120
    static let reconnecting = String(localized: "Reconnecting…")
    static let offline = String(localized: "Offline")
    static let signedOut = String(localized: "Signed Out")

    static func isOffline(_ state: ConnectionState, reconnectingFor: TimeInterval?) -> Bool {
        switch state.forDisplay {
        case .offline: true
        case .reconnecting: (reconnectingFor ?? 0) >= offlineAfter
        default: false
        }
    }

    /// Automatic recovery never changes a navigation title or displaces a cached list.
    /// Account settings can still inspect the underlying connection state.
    static func navigationWords(_ state: ConnectionState) -> String? {
        if case .signedOut = state { return signedOut }
        return nil
    }

    /// Detailed link status for connection diagnostics.
    static func words(_ state: ConnectionState, reconnectingFor: TimeInterval?) -> String? {
        switch state.forDisplay {
        case .signedOut: signedOut
        case .offline: offline
        case .reconnecting: isOffline(state, reconnectingFor: reconnectingFor) ? offline : reconnecting
        case .connecting, .ready: nil
        }
    }
}

/// How long the active gateway's link has been reconnecting (one per app: there is one active gateway).
@MainActor final class OutageClock {
    static let shared = OutageClock()

    private(set) var reconnectingSince: Date?
    private let now: () -> Date

    init(now: @escaping () -> Date = { Date() }) { self.now = now }

    /// The connection's new state. Returns true when a run of reconnecting just began (the caller arms the 120 s turn).
    @discardableResult func note(_ state: ConnectionState) -> Bool {
        if case .reconnecting = state {
            guard reconnectingSince == nil else { return false }
            reconnectingSince = now()
            return true
        }
        reconnectingSince = nil
        return false
    }

    func reset() { reconnectingSince = nil }

    private var reconnectingFor: TimeInterval? { reconnectingSince.map { now().timeIntervalSince($0) } }

    func isOffline(_ state: ConnectionState) -> Bool { HeaderLink.isOffline(state, reconnectingFor: reconnectingFor) }
    func words(_ state: ConnectionState) -> String? { HeaderLink.words(state, reconnectingFor: reconnectingFor) }
}

/// A brief recovery does not need a queued-delivery hint. A longer one can
/// explain why an active local outbox has not sent yet.
nonisolated struct ReconnectWordsGate: Sendable {
    static let delay: TimeInterval = 2
    private(set) var since: Date?

    /// Whether to show the reconnecting words now, and when to ask again if they are being held.
    mutating func note(reconnecting: Bool, now: Date = Date()) -> (show: Bool, recheckIn: TimeInterval?) {
        guard reconnecting else { since = nil; return (false, nil) }
        let started = since ?? now
        since = started
        let left = Self.delay - now.timeIntervalSince(started)
        return left <= 0 ? (true, nil) : (false, left)
    }
}
