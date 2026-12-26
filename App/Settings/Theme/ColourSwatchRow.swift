import SwiftUI

/// The automatic switch and its two manual choices share one persisted value across all windows.
struct AppearanceModeSection: View {
    var revealed: String?
    @AppStorage(AppearanceSetting.key) private var appearance: AppearanceSetting = .system
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Section {
            Toggle(isOn: followsSystem) {
                SettingsRowLabel(title: AppearanceSetting.system.title, keepsColumn: false)
            }
            .tint(Color(uiColor: InkBotPalette.toggleOn))
            .accessibilityIdentifier("settings.appearance")
            .revealRow(AppearanceRows.lightOrDark, revealed)

            if appearance != .system {
                choice(.light, icon: "sun.max")
                choice(.dark, icon: "moon")
            }
        } header: {
            InkBotSectionLabel { Text("Appearance Mode") }
        }
    }

    /// Turning off automatic mode locks the appearance currently on screen, avoiding a flash.
    private var followsSystem: Binding<Bool> {
        Binding(get: { appearance == .system }, set: { automatic in
            guard automatic != (appearance == .system) else { return }
            AppearanceSetting.current = automatic ? .system : (scheme == .dark ? .dark : .light)
        })
    }

    private func choice(_ mode: AppearanceSetting, icon: String) -> some View {
        let selected = appearance == mode
        return Button {
            guard !selected else { return }
            if !DeviceWord.isMac { Haptics.play(.selection) }
            AppearanceSetting.current = mode
        } label: {
            HStack(spacing: dp(12)) {
                SettingsRowLabel(title: mode.title, systemImage: icon)
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(Font.inkBot(.body, weight: .semibold))
                    .foregroundStyle(Color.inkBotTint)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings.appearance.\(mode.rawValue)")
    }
}
