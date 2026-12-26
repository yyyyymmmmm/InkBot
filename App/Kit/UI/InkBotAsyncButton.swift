// [design-system] Async-safe button wrapper built on top of `InkBotButtonStyle` (`.inkBotButton(...)`).
// Adds automatic in-flight double-tap locking, width-stable loading labels (`InkBotStableLabel`),
// and default semantic `Haptics` mapped from `InkBotButtonRole`.

import SwiftUI

extension InkBotButtonRole {
    /// Default semantic haptic for this button role (firm for primary/destructive, subtle for quiet roles).
    var defaultHaptic: Haptics.Kind {
        switch self {
        case .primary: .light
        case .destructive: .warning
        case .secondary, .plain, .icon: .selection
        }
    }
}

/// Button built on `.inkBotButton(...)` with built-in async in-flight lock, `InkBotStableLabel`, and automatic haptic cue.
struct InkBotAsyncButton: View {
    var title: String
    var loadingTitle: String? = nil
    var symbol: String? = nil
    var role: InkBotButtonRole = .primary
    var size: InkBotButtonSize = .regular
    var fullWidth: Bool = false
    var isLoading: Bool = false
    var haptic: Haptics.Kind?
    private let action: () async -> Void

    @State private var running = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String,
         symbol: String? = nil,
         role: InkBotButtonRole = .primary,
         size: InkBotButtonSize = .regular,
         fullWidth: Bool = false,
         isLoading: Bool = false,
         loadingTitle: String? = nil,
         haptic: Haptics.Kind? = nil,
         customHaptic: Bool = false,
         action: @escaping () async -> Void) {
        self.title = title
        self.symbol = symbol
        self.role = role
        self.size = size
        self.fullWidth = fullWidth
        self.isLoading = isLoading
        self.loadingTitle = loadingTitle
        self.haptic = customHaptic ? haptic : (haptic ?? role.defaultHaptic)
        self.action = action
    }

    private var busy: Bool { isLoading || running }

    var body: some View {
        Button {
            guard isEnabled, !busy else { return }
            if let haptic { Haptics.play(haptic) }
            running = true
            Task { @MainActor in
                defer { running = false }
                await action()
            }
        } label: {
            // Size from both states, without running a hidden spinner or leaving an empty icon slot.
            ZStack {
                HStack(spacing: dp(InkBotSpace.s6)) {
                    if let symbol { InkActionIcon(symbol, size: InkBotFont.symbolSize(16, cap: 22)) }
                    Text(title)
                }
                .opacity(busy ? 0 : 1)
                HStack(spacing: dp(InkBotSpace.s6)) {
                    Color.clear.frame(width: dp(InkBotSpace.s16), height: dp(InkBotSpace.s16))
                        .overlay { if busy { ProgressView().controlSize(.mini) } }
                    Text(loadingTitle ?? title)
                }
                .opacity(busy ? 1 : 0)
            }
            .accessibilityHidden(true)
        }
        .buttonStyle(InkBotButtonStyle(role, size: size, fullWidth: fullWidth))
        .disabled(busy)
        .onChange(of: busy) { _, active in
            if active { InkBotAnnounce.say(loadingTitle ?? title, coalesce: true) }
        }
        .accessibilityLabel(busy ? (loadingTitle ?? title) : title)
        .accessibilityAddTraits(busy ? .updatesFrequently : [])
    }
}
