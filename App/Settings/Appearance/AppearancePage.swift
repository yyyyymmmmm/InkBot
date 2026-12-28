// Shared Appearance sections for iPhone, iPad and Mac.

import SwiftUI
import UIKit

/// The rows a search result can land on that Appearance draws (`row:<id>`).
enum AppearanceRows {
    static let lightOrDark = "row:appearance"
    static let windowTransparency = "row:window-transparency"
    static let palette = "row:color-theme"
    static let uiScale = "row:ui-scale"

    static func contains(_ row: String) -> Bool {
        switch row {
        case lightOrDark, palette, uiScale: true
        case windowTransparency: DeviceWord.isMac
        default: false
        }
    }
}

enum AppearancePage {
    static var title: String { String(localized: "Appearance") }

    /// `reveal`: a row (`AppearanceRows`) the page scrolls to and marks a moment, as the Settings list marks its own.
    static func make(model: SettingsRootModel, router: SettingsRouter, reveal: String? = nil) -> UIViewController {
        let page = SettingsPageController(title: title, AppearancePageView(model: model, router: router, reveal: reveal))
        page.view.accessibilityIdentifier = "settings.appearance-page"
        return page
    }

    static func themeGallery(style: UIUserInterfaceStyle) -> UIViewController {
        let page = SettingsPageController(title: String(localized: "Theme"), InkBotThemePicker())
        page.hidesBottomBarWhenPushed = UIDevice.current.userInterfaceIdiom == .phone
        let mode = UIBarButtonItem(image: nil, primaryAction: UIAction { [weak page] _ in
            guard let page else { return }
            if !DeviceWord.isMac { Haptics.play(.selection) }
            AppearanceSetting.current = page.traitCollection.userInterfaceStyle == .dark ? .light : .dark
        })
        mode.accessibilityIdentifier = "themes.mode"
        page.navigationItem.rightBarButtonItem = mode

        // The system or another window can change the effective mode while the gallery is visible.
        func update(_ style: UIUserInterfaceStyle) {
            let dark = style == .dark
            mode.image = InkGlyph.barImage(dark ? "sun.max" : "moon")
            mode.accessibilityLabel = dark ? String(localized: "Switch to Daytime") : String(localized: "Switch to Nighttime")
        }
        update(style)
        page.registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self]) { (controller: SettingsPageController<InkBotThemePicker>, _) in
            update(controller.traitCollection.userInterfaceStyle)
        }
        return page
    }
}

struct AppearancePageView: View {
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    var reveal: String?
    @State private var revealed: String?

    var body: some View {
        ScrollViewReader { proxy in
            InkBotSettingsList {
                AppearanceSections(model: model, router: router, revealed: revealed)
            }
            .accessibilityIdentifier("settings.appearance-list")
            .onAppear { model.refresh() }   // App Icon's value, back from its page
            .task {
                // A beat for the push to land before the list scrolls, then the mark for a moment.
                guard let reveal else { return }
                try? await Task.sleep(for: .milliseconds(350))
                revealed = reveal
                try? await Task.sleep(for: .milliseconds(60))
                InkBotMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
                try? await Task.sleep(for: .seconds(1.4))
                revealed = nil
            }
        }
    }
}

/// Appearance's groups, as list sections.
struct AppearanceSections: View {
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    /// The row a search result marks.
    var revealed: String?
    @State private var previewScale: Int?
    #if targetEnvironment(macCatalyst)
    @AppStorage(MacGlassShell.transparencyKey) private var windowTransparency = true
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    #endif
    var body: some View {
        let _ = Theme.touch()
        let _ = Backdrop.app.revision
        let state = Theme.shared.state
        #if targetEnvironment(macCatalyst)
        Section {
            AppearanceModeSection(revealed: revealed)
        }
        Section {
            InkBotThemePicker(inline: true)
                .accessibilityIdentifier("settings.palette-row")
                .revealRow(AppearanceRows.palette, revealed)
        }
        #else
        AppearanceModeSection(revealed: revealed)
        #endif
        Section {
            #if !targetEnvironment(macCatalyst)
            NavRow(title: String(localized: "Theme"), systemImage: "paintpalette", value: state.skin.label) {
                router.push(AppearancePage.themeGallery(style: router.navigation?.traitCollection.userInterfaceStyle ?? .unspecified))
            }
            .accessibilityIdentifier("settings.palette-row")
            .revealRow(AppearanceRows.palette, revealed)
            #endif
            textSize(state)
                .revealRow(AppearanceRows.uiScale, revealed)
            #if targetEnvironment(macCatalyst)
            windowTransparencyRow
            #endif
            if AppIcons.canChange {
                NavRow(title: String(localized: "App Icon"), systemImage: "app.badge", value: model.appIconTitle) {
                    SettingsNavigator.openRoot("app-icon", router: router)
                }
                .accessibilityIdentifier("settings.app-icon")
            }
            NavRow(title: BackdropWords.title(.app), systemImage: "photo.on.rectangle", value: BackdropWords.value(.app)) {
                router.push(BackgroundPageController.make(.app))
            }
            .accessibilityIdentifier("settings.backgrounds-row")
        } header: {
            #if !targetEnvironment(macCatalyst)
            InkBotSectionLabel { Text("Display") }
            #endif
        } footer: {
            #if targetEnvironment(macCatalyst)
            if systemReduceTransparency || InkBotAccessibility.overrides.reduceTransparency {
                InkBotSectionFooter { Text("Window Transparency is off while Reduce Transparency is enabled in System Settings.") }
            }
            #endif
        }
    }

    #if targetEnvironment(macCatalyst)
    private var windowTransparencyRow: some View {
        let forcedOff = systemReduceTransparency || InkBotAccessibility.overrides.reduceTransparency
        return Toggle(isOn: Binding(get: { !forcedOff && windowTransparency }, set: { on in
            windowTransparency = on
            MacGlassShell.setUserTransparencyEnabled(on)
            AppLog.trace("settings", "mac window transparency \(on ? "on" : "off")")
        })) {
            SettingsRowLabel(title: String(localized: "Window Transparency"), systemImage: "square.on.square")
        }
        .tint(Color(uiColor: InkBotPalette.toggleOn))
        .disabled(forcedOff)
        .accessibilityIdentifier("settings.window-transparency")
        .revealRow(AppearanceRows.windowTransparency, revealed)
    }
    #endif

    @ViewBuilder private func textSize(_ state: ThemeState) -> some View {
        if DeviceWord.isMac {
            UIScaleRow(state: state, symbol: "textformat.size", previewScale: $previewScale)
        } else {
            VStack(spacing: dp(8)) {
                HStack {
                    SettingsRowLabel(title: String(localized: "Text Size"), systemImage: "textformat.size")
                    Spacer()
                    Text(verbatim: "\(previewScale ?? state.uiScalePercent)%")
                        .font(Font.inkBot(.subheadline)).monospacedDigit()
                        .foregroundStyle(Color(uiColor: InkBotPalette.settingsHint))
                        .accessibilityIdentifier("appearance.scalePercent")
                }
                UIScaleRow(state: state, symbol: nil, previewScale: $previewScale)
            }
            .inkBotRowPadding(4)
        }
    }
}

/// Shared scale presets, committed once at the end of a drag.
struct UIScaleRow: View {
    var state: ThemeState
    var symbol: String?
    @Binding var previewScale: Int?
    @State private var dragging = false

    init(state: ThemeState, symbol: String?, previewScale: Binding<Int?> = .constant(nil)) {
        self.state = state
        self.symbol = symbol
        _previewScale = previewScale
    }

    var body: some View {
        if let symbol {
            HStack(spacing: dp(12)) {
                SettingsRowLabel(title: String(localized: "Text Size"), systemImage: symbol)
                Spacer(minLength: dp(6))
                slider.frame(maxWidth: dp(200))
                    .inkBotMacSettingsControl()
                Text(verbatim: "\(previewScale ?? state.uiScalePercent)%")
                    .font(Font.inkBot(.subheadline)).monospacedDigit()
                    .foregroundStyle(Color(uiColor: InkBotPalette.settingsHint))
                    .fixedSize()
                    .accessibilityIdentifier("appearance.scalePercent")
            }
        } else {
            slider
        }
    }

    private var slider: some View {
        Slider(value: sliderIndex, in: 0...Double(ThemeState.scalePresets.count - 1), step: 1) {
            Text("Text Size")
        } minimumValueLabel: {
            Text(verbatim: "A").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
        } maximumValueLabel: {
            Text(verbatim: "A").font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotLabel2)
        } onEditingChanged: { editing in
            dragging = editing
            if !editing { finishScale() }
        }
        .onDisappear { dragging = false; finishScale() }
        .accessibilityValue(Text(verbatim: "\(previewScale ?? state.uiScalePercent)%"))
        .accessibilityIdentifier("theme.uiScale")
    }

    /// Use the app's original percent presets so the desktop picker and slider always agree.
    private var sliderIndex: Binding<Double> {
        let steps = ThemeState.scalePresets
        return Binding(get: {
            let percent = previewScale ?? state.uiScalePercent
            let index = steps.indices.min {
                abs(steps[$0] - percent) < abs(steps[$1] - percent)
            }
            return Double(index ?? 0)
        }, set: { value in
            let index = Int(value.rounded())
            guard steps.indices.contains(index), steps[index] != (previewScale ?? Theme.shared.state.uiScalePercent) else { return }
            Haptics.play(.selection)
            if dragging {
                previewScale = steps[index]
            } else {
                // Accessibility adjustments and keyboard steps can arrive without a drag.
                Theme.shared.setUIScale(steps[index])
            }
        })
    }

    private func finishScale() {
        guard let percent = previewScale else { return }
        previewScale = nil
        if percent != Theme.shared.state.uiScalePercent { Theme.shared.setUIScale(percent) }
    }
}
