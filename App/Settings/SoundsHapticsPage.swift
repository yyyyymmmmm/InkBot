// Standalone feedback page for connections without a notifications page.

import SwiftUI
import UIKit

enum SoundsHapticsRows {
    static let completionSound = "row:completion-sound"
    static let sound = "row:sound"
    static let haptics = "row:haptics"

    static func contains(_ row: String) -> Bool {
        row == completionSound || row == sound || row == haptics
    }
}

enum SoundsHapticsPage {
    static var title: String {
        !SettingsSearch.hasHaptics ? String(localized: "Sounds") : SettingsHooks.completionCueWired ? String(localized: "Sounds & Haptics") : String(localized: "Haptics")
    }

    static func summary(model: SettingsRootModel) -> String {
        if SettingsHooks.completionCueWired, model.completionSound {
            return model.soundName
        }
        if SettingsSearch.hasHaptics, model.haptics {
            return SettingsHooks.completionCueWired ? String(localized: "Haptics") : String(localized: "On")
        }
        return String(localized: "Off")
    }

    static func make(model: SettingsRootModel, router: SettingsRouter, reveal: String? = nil) -> UIViewController {
        let page = SettingsPageController(title: title, SoundsHapticsPageView(model: model, router: router, reveal: reveal))
        page.view.accessibilityIdentifier = "settings.sounds-page"
        #if targetEnvironment(macCatalyst)
        page.view.backgroundColor = InkBotPalette.paneGroupedPage
        #else
        page.view.backgroundColor = InkBotPalette.page
        #endif
        return page
    }
}

struct SoundsHapticsPageView: View {
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    var reveal: String?
    @State private var revealed: String?

    var body: some View {
        ScrollViewReader { proxy in
            List { Group {
                Section {
                    SoundsHapticsRowsContent(revealed: revealed)
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .inkBotSettingsList()
            .accessibilityIdentifier("settings.sounds-list")
            .onAppear { model.refresh() }
            .task {
                guard let reveal else { return }
                try? await Task.sleep(for: .milliseconds(350))
                InkBotMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
                revealed = reveal
                try? await Task.sleep(for: .seconds(1.4))
                revealed = nil
            }
        }
    }
}

/// Shared with Notifications & Sounds. The picker stays on the same page on every platform.
struct SoundsHapticsRowsContent: View {
    var revealed: String?
    var showsIcons = true

    @ViewBuilder private func rowLabel(_ title: String, symbol: String) -> some View {
        if showsIcons {
            SettingsRowLabel(title: title, systemImage: symbol)
        } else {
            Text(title)
        }
    }

    @State private var completionSound = CompletionCue.isOn
    @State private var sound = CompletionCue.variant
    @State private var haptics = Haptics.isOn

    private var selection: Binding<Int> {
        Binding(get: { sound }, set: { id in
            sound = id
            CompletionCue.variant = id
            CompletionCue.preview(id)
        })
    }

    var body: some View {
        if SettingsHooks.completionCueWired {
            Toggle(isOn: Binding(get: { completionSound }, set: { value in
                Haptics.play(.selection)
                CompletionCue.isOn = value
                completionSound = value
            })) {
                rowLabel(String(localized: "Completion Sound"), symbol: "speaker.wave.2")
            }
            .accessibilityIdentifier("settings.completion-sound")
            .revealRow(SoundsHapticsRows.completionSound, revealed)
            if completionSound {
                HStack(spacing: dp(12)) {
                    rowLabel(String(localized: "Sound"), symbol: "music.note")
                    Spacer(minLength: 8)
                    Button { CompletionCue.preview(sound) } label: {
                        Image(systemName: "play.circle")
                            .font(DeviceWord.isMac ? MacIcon.rowFont : Font.inkBot(.title3))
                            .foregroundStyle(Color.inkBotTintText)
                            .frame(minWidth: DeviceWord.isMac ? MacIcon.rowColumn : 44, minHeight: DeviceWord.isMac ? MacIcon.rowColumn : 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Play \(CompletionSoundVariant.preset(sound).name)")
                    .accessibilityLabel("Play \(CompletionSoundVariant.preset(sound).name)")
                    if DeviceWord.isMac {
                        MacPopUp(label: String(localized: "Sound"), selection: selection, options: CompletionSoundVariant.presets.map(\.id)) {
                            CompletionSoundVariant.preset($0).name
                        }
                        .accessibilityIdentifier("settings.sound")
                        .inkBotMacSettingsControl()
                    } else {
                        Picker("Sound", selection: selection) {
                            ForEach(CompletionSoundVariant.presets) { preset in
                                Text(preset.name).tag(preset.id)
                                    .accessibilityIdentifier("sound.\(preset.id)")
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("settings.sound")
                    }
                }
                .revealRow(SoundsHapticsRows.sound, revealed)
            }
        }
        if SettingsSearch.hasHaptics {
            Toggle(isOn: Binding(get: { haptics }, set: { on in
                haptics = on
                Haptics.isOn = on
            })) {
                rowLabel(String(localized: "Haptics"), symbol: "hand.tap")
            }
            .accessibilityIdentifier("settings.haptics")
            .revealRow(SoundsHapticsRows.haptics, revealed)
        }
    }
}
