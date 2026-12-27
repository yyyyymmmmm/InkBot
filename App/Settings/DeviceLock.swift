import LocalAuthentication
import Security
import SwiftUI
import UIKit

/// A local UI gate. It never signs out a gateway or suspends a call to hide a scene.
nonisolated enum DeviceLockDelay: Int, CaseIterable {
    case immediately = 0, minute = 60, quarterHour = 900, hour = 3600

    var label: String {
        switch self {
        case .immediately: String(localized: "Immediately")
        case .minute: String(localized: "After 1 minute")
        case .quarterHour: String(localized: "After 15 minutes")
        case .hour: String(localized: "After 1 hour")
        }
    }
}

/// Inactive includes a biometric prompt, Control Center, and permission dialogs.
/// Only a real background transition starts the grace period.
nonisolated struct DeviceLockSession {
    private(set) var delay: DeviceLockDelay?
    private(set) var locked: Bool
    private(set) var active = false
    private var left: ContinuousClock.Instant?
    private var offerUnlock: Bool
    private(set) var generation = 0

    init(delay: DeviceLockDelay?) {
        self.delay = delay
        locked = delay != nil
        offerUnlock = locked
    }

    var covered: Bool { delay != nil && (!active || locked) }

    mutating func setAuthenticated(_ value: DeviceLockDelay?) {
        delay = value
        locked = false
        offerUnlock = false
        left = nil
    }

    mutating func resign() { active = false }

    mutating func background(at now: ContinuousClock.Instant = .now) {
        active = false
        generation += 1
        guard let delay else { return }
        if left == nil { left = now }
        if delay == .immediately { locked = true }
        offerUnlock = true
    }

    mutating func activate(at now: ContinuousClock.Instant = .now) -> Bool {
        if let delay, let left, now - left >= .seconds(delay.rawValue) { locked = true }
        active = true
        left = nil
        defer { offerUnlock = false }
        return locked && offerUnlock
    }

    mutating func unlock(generation challenge: Int) -> Bool {
        guard generation == challenge, locked else { return false }
        locked = false
        return true
    }
}

/// One record for this installation's device, separate from account credentials and exports.
/// Readable after first unlock so background notification handlers also know the policy.
nonisolated enum DeviceLockStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.inkbot.app.device-lock",
         kSecAttrAccount as String: "delay"]
    }

    static func read() throws -> DeviceLockDelay? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &raw)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = raw as? Data,
              let seconds = Int(String(decoding: data, as: UTF8.self)),
              let delay = DeviceLockDelay(rawValue: seconds) else { throw CocoaError(.fileReadUnknown) }
        return delay
    }

    static func save(_ delay: DeviceLockDelay?) -> Bool {
        guard let delay else {
            let result = SecItemDelete(query as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(String(delay.rawValue).utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            return SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess
        }
        return result == errSecSuccess
    }
}

@MainActor @Observable final class DeviceLock {
    static let shared = DeviceLock()
    private(set) var session: DeviceLockSession
    private(set) var busy = false
    private(set) var message: String?
    @ObservationIgnored private var context: LAContext?
    @ObservationIgnored private weak var content: UIWindow?
    @ObservationIgnored private var shield: UIWindow?
    @ObservationIgnored private var pending: (() -> Void)?
    @ObservationIgnored private var readFailed = false

    var enabled: Bool { session.delay != nil }
    var summary: String { enabled ? String(localized: "On") : String(localized: "Off") }

    private init() {
        do { session = DeviceLockSession(delay: DeviceWord.isMac ? nil : try DeviceLockStore.read()) }
        catch {
            session = DeviceLockSession(delay: .immediately)
            readFailed = true
        }
    }

    func attach(to window: UIWindow) {
        guard !DeviceWord.isMac else { return }
        content = window
        render()
    }

    func resign() {
        session.resign()
        render()
    }

    func background() {
        session.background()
        context?.invalidate()
        context = nil
        busy = false
        message = nil
        render()
    }

    func disconnect(_ window: UIWindow?) {
        guard let window, content === window else { return }
        background()
        shield?.isHidden = true
        shield = nil
        content = nil
        pending = nil
    }

    func activate() {
        if readFailed {
            do {
                session = DeviceLockSession(delay: try DeviceLockStore.read())
                readFailed = false
                NotificationHub.shared.refreshLockActions()
            } catch {
                // Keep the stricter policy until protected storage is accessible again.
            }
        }
        let prompt = session.activate()
        render()
        if prompt { retry() }
    }

    /// Keep only the most recent navigation request. No sensitive command is queued.
    func afterUnlock(_ action: @escaping () -> Void) {
        if session.covered { pending = action } else { action() }
    }

    func retry() {
        guard session.locked else { return }
        authenticate(String(localized: "Unlock InkBot")) { [weak self] generation in
            guard let self, self.session.unlock(generation: generation) else { return }
            self.render()
        }
    }

    func configure(_ next: DeviceLockDelay?) {
        guard next != session.delay, !session.locked, session.active, !busy else { return }
        if let next, let current = session.delay, next.rawValue < current.rawValue {
            persist(next)
            return
        }
        let reason = next == nil ? String(localized: "Turn off Device Lock") :
            (enabled ? String(localized: "Change the lock delay") : String(localized: "Enable Device Lock"))
        authenticate(reason) { [weak self] _ in self?.persist(next) }
    }

    private func persist(_ delay: DeviceLockDelay?) {
        guard DeviceLockStore.save(delay) else {
            message = String(localized: "Couldn’t save Device Lock. Try again.")
            return
        }
        readFailed = false
        message = nil
        session.setAuthenticated(delay)
        NotificationHub.shared.refreshLockActions()
        Haptics.play(.selection)
        render()
    }

    private func authenticate(_ reason: String, success: @escaping @MainActor (Int) -> Void) {
        guard !busy, session.active else { return }
        let attempt = LAContext()
        var error: NSError?
        guard attempt.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            message = error?.code == LAError.passcodeNotSet.rawValue
                ? String(localized: "Set a device passcode in Settings first.")
                : String(localized: "Authentication unavailable. Try again.")
            return
        }
        let generation = session.generation
        busy = true
        context = attempt
        message = nil
        Task { [weak self] in
            guard self?.context === attempt else { return }
            let result: Bool
            do { result = try await attempt.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) }
            catch { result = false }
            guard let self, self.context === attempt, generation == self.session.generation else { return }
            self.context = nil
            self.busy = false
            if result { success(generation) }
        }
    }

    /// A separate, opaque scene window also covers sheets, Quick Look and navigation transitions.
    private func render() {
        guard let content, let scene = content.windowScene else { return }
        if session.covered {
            if shield == nil {
                let overlay = UIWindow(windowScene: scene)
                overlay.windowLevel = .alert + 1
                overlay.backgroundColor = .systemBackground
                let host = UIHostingController(rootView: DeviceLockCover(lock: self))
                host.view.accessibilityViewIsModal = true
                overlay.rootViewController = host
                overlay.overrideUserInterfaceStyle = content.overrideUserInterfaceStyle
                content.accessibilityElementsHidden = true
                overlay.isHidden = false
                shield = overlay
            }
            if session.active && session.locked {
                content.endEditing(true)
                shield?.makeKey()
            }
        } else {
            if let shield {
                let restoreKey = shield.isKeyWindow
                shield.isHidden = true
                self.shield = nil
                content.accessibilityElementsHidden = false
                if restoreKey { content.makeKey() }
            }
            if session.active, let action = pending {
                pending = nil
                action()
            }
        }
    }
}

struct DeviceLockPage: View {
    private let lock = DeviceLock.shared

    var body: some View {
        InkBotSettingsList {
            Section {
                Toggle(isOn: Binding(get: { lock.enabled }, set: { lock.configure($0 ? .minute : nil) })) {
                    SettingsRowLabel(title: String(localized: "Require \(TerminalUnlock.name)"), systemImage: TerminalUnlock.symbol)
                }
                .tint(Color.inkBotTint)
                .accessibilityIdentifier("device-lock.enabled")
                if lock.enabled {
                    Picker(selection: Binding(get: { lock.session.delay ?? .minute }, set: { lock.configure($0) })) {
                        ForEach(DeviceLockDelay.allCases, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        SettingsRowLabel(title: String(localized: "Lock After Leaving"), systemImage: "clock")
                    }
                    .tint(Color.inkBotTint)
                    .accessibilityIdentifier("device-lock.delay")
                }
            } footer: {
                InkBotSectionFooter {
                    if let message = lock.message {
                        Text(message).foregroundStyle(Color.inkBotRed)
                    } else if lock.enabled {
                        Text("App previews are hidden in the app switcher. Notification previews follow system settings.")
                    } else {
                        Text("Unlock InkBot with \(TerminalUnlock.means). Only on this device.")
                    }
                }
            }
            .disabled(lock.busy)
        }
    }
}

private struct DeviceLockCover: View {
    let lock: DeviceLock

    var body: some View {
        ZStack {
            Color.inkBotPage.ignoresSafeArea()
            if lock.session.active && lock.session.locked {
                VStack(spacing: 20) {
                    Image(systemName: TerminalUnlock.symbol)
                        .font(Font.inkBotSystem(size: 50, weight: .light))
                        .foregroundStyle(Color.inkBotTint)
                        .accessibilityHidden(true)
                    Text("InkBot is locked")
                        .font(Font.inkBot(.title2, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    if let message = lock.message {
                        Text(message).foregroundStyle(Color.inkBotLabel2)
                    }
                    Button("Unlock InkBot") { lock.retry() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(Color.inkBotTint)
                        .disabled(lock.busy)
                        .accessibilityIdentifier("device-lock.unlock")
                }
                .multilineTextAlignment(.center)
                .padding(24)
            }
        }
        .accessibilityIdentifier("device-lock.cover")
    }
}
