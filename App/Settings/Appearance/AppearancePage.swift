// Shared Appearance sections for iPhone, iPad and Mac.

import SwiftUI
import UIKit

/// The rows a search result can land on that Appearance draws (`row:<id>`).
enum AppearanceRows {
    static let lightOrDark = "row:appearance"
    static let desktopLook = "row:desktop-look"
    static let highContrast = "row:high-contrast"
    static let desktopRadius = "row:desktop-radius"
    static let windowTransparency = "row:window-transparency"
    static let uiScale = "row:ui-scale"
    static let chatBackground = "row:chat-background"

    static func contains(_ row: String) -> Bool {
        switch row {
        case lightOrDark, uiScale, chatBackground: true
        case desktopLook, highContrast, desktopRadius, windowTransparency: DeviceWord.isMac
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
        page.view.backgroundColor = HQPalette.paneGroupedPage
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
            List { Group {
                AppearanceSections(model: model, router: router, revealed: revealed)
            }.hqMacSettingsRowInsets() }
            .inkBotSettingsList()
            .accessibilityIdentifier("settings.appearance-list")
            .onAppear { model.refresh() }   // App Icon's value, back from its page
            .task {
                // A beat for the push to land before the list scrolls, then the mark for a moment.
                guard let reveal else { return }
                try? await Task.sleep(for: .milliseconds(350))
                revealed = reveal
                try? await Task.sleep(for: .milliseconds(60))
                HQMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
                try? await Task.sleep(for: .seconds(1.4))
                revealed = nil
            }
        }
    }
}

/// Appearance's groups, as list sections.
struct AppearanceSections: View {
    enum Part: String {
        case look, size, chats

        var title: String {
            switch self {
            case .look: String(localized: "Interface Style")
            case .size: String(localized: "Text Size")
            case .chats: String(localized: "Chats")
            }
        }
    }

    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    /// The row a search result marks.
    var revealed: String?
    // A gateway pull or a change in another window can update the mode while Settings is open.
    @AppStorage(AppearanceSetting.key) private var appearance: AppearanceSetting = .system
    @State private var previewScale: Int?
    #if targetEnvironment(macCatalyst)
    @AppStorage(MacGlassShell.transparencyKey) private var windowTransparency = true
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    #endif
    @Environment(\.colorSchemeContrast) private var systemContrast

    private var increaseContrast: Bool { systemContrast == .increased || HQAccessibility.overrides.contrast }

    var body: some View {
        let _ = Theme.touch()
        let _ = Backdrop.chats.revision
        let state = Theme.shared.state
        #if targetEnvironment(macCatalyst)
        look(state)
        #endif
        InkBotThemeSection(state: state)
        Section {
            lightOrDark
        } header: { HQSectionLabel { Text("Appearance Mode") } } footer: {
            if let forced = AppearanceSetting.forcedBySkin {
                HQSectionFooter {
                    Text(forced == .dark ? String(localized: "\(state.skin.label) has only a dark look.") : String(localized: "\(state.skin.label) has only a light look."))
                }
            }
        }
        size(state)
        if !state.desktopLook || BackdropLines.offered {
            Section {
                if !state.desktopLook {
                    NavRow(title: BackdropWords.title(.chats), systemImage: "photo.on.rectangle", value: BackdropWords.value(.chats)) {
                        router.push(BackgroundPageController.make(.chats))
                    }
                    .accessibilityIdentifier("settings.backgrounds-row")
                }
                if BackdropLines.offered {
                    OpenClawChatBackgroundRow()
                        .revealRow(AppearanceRows.chatBackground, revealed)
                }
            } header: { header(.chats) }
        }
        if AppIcons.canChange {
            Section {
                NavRow(title: String(localized: "App Icon"), systemImage: "app.badge", value: model.appIconTitle) {
                    SettingsNavigator.openRoot("app-icon", router: router)
                }
                .accessibilityIdentifier("settings.app-icon")
            }
        }
    }

    private func header(_ part: Part) -> some View { HQSectionLabel { Text(part.title) } }

    // MARK: Notes

    private func lookNote(_ state: ThemeState) -> String? {
        #if targetEnvironment(macCatalyst)
        let macTransparencyNote: String? = (systemReduceTransparency || HQAccessibility.overrides.reduceTransparency)
            ? String(localized: "Window Transparency is off while Reduce Transparency is enabled in System Settings.")
            : PortalChrome.solidFrame(state)
                // [portal] The frame is the desktop app's solid canvas (`MacGlassShell.glassVeilColor`).
                ? String(localized: "Window Transparency lets your desktop show faintly through the chat. The window’s frame stays solid, as the Hermes desktop app’s.")
                : String(localized: "Window Transparency lets your desktop show softly through the window.")
        #else
        let macTransparencyNote: String? = nil
        #endif
        // The Mac's note goes last: ahead of High Contrast's "Sets your messages…", that line read as Window
        // Transparency's doing.
        let parts = [
            state.portalLookNote,
            state.desktopLook ? ThemeContrast.switchNote(state, increaseContrast: increaseContrast) ?? ThemeSettingsView.contrastNote : nil,
            state.desktopLook ? ThemeSettingsView.cornersNote(state) : nil,
            macTransparencyNote,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Look

    @ViewBuilder private func look(_ state: ThemeState) -> some View {
        Section {
            if ThemeFeature.desktopLook {
                LookModePicker(state: state) { on in
                    guard on != state.desktopLook else { return }
                    Haptics.play(.selection)
                    Theme.shared.setDesktopLook(on)
                }
                .revealRow(AppearanceRows.desktopLook, revealed)
            }
            #if targetEnvironment(macCatalyst)
            windowTransparencyRow(state)
            #endif
            if state.desktopLook {
                highContrastRow(state)
                HermesCornersRow(stored: state.desktopRadius, symbol: "rectangle.roundedtop") { points in
                    Theme.shared.setDesktopRadius(points)
                    AppLog.trace("settings", "hermes corners \(points) pt")
                }
                .revealRow(AppearanceRows.desktopRadius, revealed)
            }
        } header: { header(.look) } footer: {
            if let note = lookNote(state) { HQSectionFooter { Text(note) } }
        }
    }

    #if targetEnvironment(macCatalyst)
    private func windowTransparencyRow(_ state: ThemeState) -> some View {
        let forcedOff = systemReduceTransparency || HQAccessibility.overrides.reduceTransparency
        return Toggle(isOn: Binding(get: { !forcedOff && windowTransparency }, set: { on in
            windowTransparency = on
            MacGlassShell.setUserTransparencyEnabled(on)
            AppLog.trace("settings", "mac window transparency \(on ? "on" : "off")")
        })) {
            SettingsRowLabel(title: String(localized: "Window Transparency"), systemImage: "square.on.square")
        }
        .tint(state.desktopLook ? Color.hqTintText : nil)
        .disabled(forcedOff)
        .accessibilityIdentifier("settings.window-transparency")
        .revealRow(AppearanceRows.windowTransparency, revealed)
    }
    #endif

    private func highContrastRow(_ state: ThemeState) -> some View {
        Toggle(isOn: Binding(get: { ThemeContrast.switchOn(state, increaseContrast: increaseContrast) }, set: { on in
            Haptics.play(.selection)
            Theme.shared.setHighContrast(on)
        })) {
            SettingsRowLabel(title: String(localized: "High Contrast"), systemImage: "circle.righthalf.filled")
        }
        .tint(Color.hqTintText)
        .disabled(increaseContrast)
        .accessibilityIdentifier("theme.highContrast")
        .revealRow(AppearanceRows.highContrast, revealed)
    }

    private var appearanceSelection: Binding<AppearanceSetting> {
        Binding(get: { appearance }, set: { mode in
            guard mode != appearance else { return }
            if !DeviceWord.isMac { Haptics.play(.selection) }
            AppearanceSetting.current = mode
        })
    }

    /// Preserve the saved choice while a theme forces a single appearance.
    @ViewBuilder private var lightOrDark: some View {
        if let forced = AppearanceSetting.forcedBySkin {
            // [desktoplook2] A skin with one look: the row says so instead of offering a choice that does nothing.
            LabeledContent {
                Text(forced.title).foregroundStyle(Color.hqLabel2)
            } label: {
                SettingsRowLabel(title: String(localized: "Light or Dark"), systemImage: "circle.lefthalf.filled")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.appearance")
            .revealRow(AppearanceRows.lightOrDark, revealed)
        } else if DeviceWord.isMac {
            // [mac] Stress test 2026-10-28 round 6: the form's bordered pop-up (`MacPopUp`), as on every Settings page.
            HStack(spacing: dp(12)) {
                SettingsRowLabel(title: String(localized: "Light or Dark"), macSymbol: "circle.lefthalf.filled")
                Spacer(minLength: 16)
                MacPopUp(label: String(localized: "Light or Dark"), selection: appearanceSelection, options: AppearanceSetting.allCases) { $0.title }
                    .accessibilityIdentifier("settings.appearance")
                    .hqMacSettingsControl()
            }
            .revealRow(AppearanceRows.lightOrDark, revealed)
        } else {
            HQSegmentedPicker(String(localized: "Appearance Mode"), options: AppearanceSetting.allCases.map {
                ($0 == .system ? String(localized: "Follow System") : $0.title, $0)
            }, selection: appearanceSelection, ticks: false)
            .labelsHidden()
            .accessibilityIdentifier("settings.appearance")
            .revealRow(AppearanceRows.lightOrDark, revealed)
        }
    }

    // MARK: Text Size

    @ViewBuilder private func size(_ state: ThemeState) -> some View {
        Section {
            UIScaleRow(state: state, symbol: "textformat.size", previewScale: $previewScale)
                .revealRow(AppearanceRows.uiScale, revealed)
        } header: {
            HStack {
                header(.size)
                Spacer()
                Text(verbatim: "\(previewScale ?? state.uiScalePercent)%")
                    .font(Font.hq(.footnote)).monospacedDigit().foregroundStyle(Color.hqLabel2)
                    .accessibilityIdentifier("appearance.scalePercent")
            }
        } footer: {
            HQSectionFooter {
                if let previewScale {
                    // Preview below the thumb so the slider stays under the finger as the text wraps.
                    Text(ThemeSettingsView.conciseScaleNote)
                        .font(Font(HQFont.previewFootnote(at: previewScale)))
                } else {
                    Text(ThemeSettingsView.conciseScaleNote)
                }
            }
        }
    }


}

/// Visual two-card Look switcher (`Native` | `Hermes`) in Settings › Appearance. [openclaw-themes]
/// `Native` | `OpenClaw` on OpenClaw's side.
private struct LookModePicker: View {
    var state: ThemeState
    var pick: (Bool) -> Void
    // Explicitly choosing Nous can clear the return to iOS System without changing the active palette.
    @AppStorage(ThemeStore.Key.skinBeforeLook) private var skinBeforeLook: String?
    @Environment(\.fontResolutionContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The card behind each look's picture. [mac-ui-audit 2026-12-04] On the Mac's see-through card the grouped page
    /// drew two solid near-black slabs over the glass: there it is a faint lit sheet, as the rows' cards are.
    static let cardFill = UIColor { @Sendable traits in
        #if targetEnvironment(macCatalyst)
        if MacGlassShell.clearCanvas(traits) {
            return traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.06) : UIColor(white: 1, alpha: 0.56)
        }
        #endif
        return HQPalette.groupedPage.resolvedColor(with: traits)
    }

    var body: some View {
        let font = Font.hq(.subheadline, weight: .semibold).resolve(in: context).ctFont as UIFont
        let width = (state.side.lookShortName as NSString).size(withAttributes: [.font: font]).width
        let minimum = max(dp(112), ceil(width + font.pointSize * 1.2) + dp(20))
        ThemeCardLayout(minimumWidth: minimum, maxColumns: typeSize.isAccessibilitySize ? 1 : 2, spacing: dp(10)) {
            card(title: String(localized: "Native"), isDesktop: false)
            card(title: state.side.lookShortName, isDesktop: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .hqRowPadding(4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("theme.desktopLook")
    }

    private func card(title: String, isDesktop: Bool) -> some View {
        let selected = state.desktopLook == isDesktop
        let preview = ThemeStore.previewLook(isDesktop, from: state, skinBeforeLook: skinBeforeLook)
        let cardPad = dp(7)
        let corner = HQShape.radius(dp(12), .card)
        let miniCorner = max(dp(3), HQShape.concentric(outer: corner, inset: cardPad))
        return Button { pick(isDesktop) } label: {
            VStack(alignment: .leading, spacing: dp(8)) {
                ThemeCardPreview(state: preview, split: false, radius: miniCorner)
                    .frame(height: dp(54))
                HStack(spacing: dp(4)) {
                    Text(title)
                        .font(Font.hq(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.hqLabel)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(Font.hq(.caption, weight: .bold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(Color.hqLabel)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: Self.cardFill), in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(selected ? Color.hqSelectionRing : Color.hqStroke, lineWidth: selected ? HQShape.line(2) : HQShape.hairline))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) Look")
        .accessibilityValue(preview.skin.label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(isDesktop ? "theme.desktopLook.desktop" : "theme.desktopLook.ios")
    }
}

// MARK: - Controls (they were the Theme page's)

/// UI Scale's presets: the app's text size, in both looks.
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

    /// [segments] The one segmented control in both looks (the desktop strip draws the Desktop Look's presets).
    private var picker: some View {
        HQSegmentedPicker(String(localized: "UI Scale"), options: ThemeState.scalePresets.map { ("\($0)%", $0) },
                          selection: Binding(get: { state.uiScalePercent }, set: { percent in
                              guard percent != state.uiScalePercent else { return }
                              Haptics.play(.selection)
                              Theme.shared.setUIScale(percent)
                          }), ticks: false, wholeLabels: DeviceWord.isMac,
                          segmentIdentifier: { "theme.uiScale.\($0)" })
            .labelsHidden()
            .accessibilityIdentifier("theme.uiScale")
    }

    var body: some View {
        if DeviceWord.isMac {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: dp(12)) {
                    AppearanceControlTitle(title: String(localized: "UI Scale"), symbol: symbol)
                    Spacer(minLength: dp(8))
                    picker.frame(minWidth: HQFont.scaled(276)).fixedSize()
                }
                VStack(alignment: .leading, spacing: dp(10)) {
                    HStack(spacing: 0) {
                        AppearanceControlTitle(title: String(localized: "UI Scale"), symbol: symbol)
                        Spacer(minLength: 0)
                    }
                    picker
                }
                .hqRowPadding(4)
            }
        } else if state.desktopLook {
            picker.hqRowPadding(4)
        } else {
            Slider(value: sliderIndex, in: 0...Double(ThemeState.scalePresets.count - 1), step: 1) {
                Text("Text Size")
            } minimumValueLabel: {
                Text(verbatim: "A").font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
            } maximumValueLabel: {
                Text(verbatim: "A").font(Font.hq(.title3)).foregroundStyle(Color.hqLabel2)
            } onEditingChanged: { editing in
                dragging = editing
                if !editing { finishScale() }
            }
            .onDisappear { dragging = false; finishScale() }
            .accessibilityValue(Text(verbatim: "\(previewScale ?? state.uiScalePercent)%"))
            .accessibilityIdentifier("theme.uiScale")
        }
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

/// [desktop-radius] Appearance › Look › Corners: edits the Hermes Look's app-wide border radius with a live preview
/// strip, continuous slider (0–20 pt), Reset back to 4 pt, and tappable preset ticks.
struct HermesCornersRow: View {
    var stored: Int
    var symbol: String?
    var commit: (Int) -> Void
    @State private var draft: Double?
    @State private var dragging = false

    private static let range = ThemeState.desktopRadiusRange
    private static let ticks = [0, 4, 8, 12, 16, 20]

    var body: some View {
        let points = Int((draft ?? Double(stored)).rounded())
        let cardR = HQShape.desktopRadius(.card, base: CGFloat(points))
        let controlR = HQShape.desktopRadius(.control, base: CGFloat(points))
        let pillR = HQShape.desktopRadius(.capsule, base: CGFloat(points))
        VStack(alignment: .leading, spacing: dp(10)) {
            HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                AppearanceControlTitle(title: String(localized: "Corners"), symbol: symbol)
                Spacer(minLength: 8)
                Text("\(points) pt").monospacedDigit().foregroundStyle(Color.hqLabel2)
                if points != ThemeState.defaultDesktopRadius {
                    Button("Reset") {
                        Haptics.play(.selection)
                        draft = nil
                        commit(ThemeState.defaultDesktopRadius)
                    }
                    .font(Font.hq(.footnote, weight: .medium))
                    .foregroundStyle(Color.hqTintText)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("theme.desktopRadiusReset")
                }
            }

            // Live miniature showing a Hermes card, primary + outlined button, pill chip, and bubble morphing together.
            HStack(spacing: dp(8)) {
                Text("Primary")
                    .font(Font.hq(.caption, weight: .semibold))
                    .foregroundStyle(Color.hqOnTintFill)
                    .padding(.horizontal, dp(10))
                    .padding(.vertical, dp(6))
                    .background(Color.hqTintFill, in: RoundedRectangle(cornerRadius: min(controlR, 13), style: .continuous))
                Text("Button")
                    .font(Font.hq(.caption))
                    .foregroundStyle(Color.hqLabel)
                    .padding(.horizontal, dp(10))
                    .padding(.vertical, dp(6))
                    .background(Color(uiColor: HQPalette.card), in: RoundedRectangle(cornerRadius: min(controlR, 13), style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: min(controlR, 13), style: .continuous)
                        .strokeBorder(Color.hqStroke, lineWidth: HQShape.hairline))
                Text("Tag")
                    .font(Font.hq(.caption2, weight: .medium))
                    .foregroundStyle(Color.hqLabel2)
                    .padding(.horizontal, dp(8))
                    .padding(.vertical, dp(4))
                    .background(Color.hqFill3, in: RoundedRectangle(cornerRadius: min(pillR, 11), style: .continuous))
                Spacer(minLength: 0)
                Text("Hi!")
                    .font(Font.hq(.caption))
                    .foregroundStyle(Color.hqMeText)
                    .padding(.horizontal, dp(10))
                    .padding(.vertical, dp(4))
                    .background(Color.hqMeBubble, in: RoundedRectangle(cornerRadius: min(cardR, 13), style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: min(cardR, 13), style: .continuous)
                        .strokeBorder(Color(uiColor: ChatPalette.meBorder), lineWidth: HQShape.hairline))
            }
            .padding(dp(10))
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: HQPalette.groupedPage), in: RoundedRectangle(cornerRadius: cardR, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cardR, style: .continuous)
                .strokeBorder(Color.hqStroke, lineWidth: HQShape.hairline))
            .accessibilityHidden(true)

            VStack(spacing: dp(2)) {
                Slider(value: Binding(get: { draft ?? Double(stored) }, set: { value in
                    if Int(value.rounded()) != points { Haptics.play(.selection) }
                    draft = value
                    if !dragging { finish() }
                }), in: Double(Self.range.lowerBound)...Double(Self.range.upperBound)) {
                    Text("\(Theme.shared.state.side.lookShortName) Corners")   // [openclaw-themes]
                } minimumValueLabel: {
                    Image(systemName: "square").foregroundStyle(Color.hqLabel2).accessibilityHidden(true)
                } maximumValueLabel: {
                    Image(systemName: "capsule").foregroundStyle(Color.hqLabel2).accessibilityHidden(true)
                } onEditingChanged: { editing in
                    dragging = editing
                    if !editing { finish() }
                }
                .tint(Color.hqTintFill)   // [portal] a slider's track is a fill
                .accessibilityValue("\(points) points")
                .accessibilityIdentifier("theme.desktopRadius")

                HStack {
                    ForEach(Self.ticks, id: \.self) { tick in
                        Button {
                            guard tick != points else { return }
                            Haptics.play(.selection)
                            draft = nil
                            commit(tick)
                        } label: {
                            Text("\(tick)")
                                .font(Font.hq(.caption2, weight: tick == points ? .semibold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(tick == points ? Color.hqLabel : Color.hqLabel3)
                                .padding(.vertical, dp(2))
                                .padding(.horizontal, dp(4))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(tick) points")
                        .accessibilityIdentifier("theme.desktopRadius.\(tick)")
                        if tick != Self.ticks.last { Spacer(minLength: 0) }
                    }
                }
                .padding(.horizontal, dp(24))
            }
        }
        .hqRowPadding(4)
    }

    private func finish() {
        guard let draft else { return }
        self.draft = nil
        let points = Int(draft.rounded())
        if points != stored { commit(points) }
    }
}

/// A control row's title: with the row's symbol in a card whose rows have one, else the words alone.
private struct AppearanceControlTitle: View {
    var title: String
    var symbol: String?

    var body: some View {
        if let symbol {
            SettingsRowLabel(title: title, systemImage: symbol)
        } else {
            Text(title).foregroundStyle(Color.hqLabel).fixedSize()
        }
    }
}

// MARK: - Theme

private struct InkBotThemeSection: View {
    let state: ThemeState

    var body: some View {
        Section {
            LiveChatSample(state: state)
                .listRowInsets(EdgeInsets())
            InkBotThemeGrid(state: state, identifierPrefix: "appearance.theme.") { id in
                Theme.shared.choosePalette(id)
            }
        } header: {
            HStack {
                HQSectionLabel { Text("Theme") }
                Spacer()
                Text(NSLocalizedString(state.skin.label, comment: "Theme name"))
                    .font(Font.hq(.subheadline)).foregroundStyle(Color.hqLabel2)
                    .textCase(nil)
            }
        }
    }
}

private struct LiveChatSample: View {
    let state: ThemeState

    var body: some View {
        ChatGroundPanel { ground in
            BubbleCornersPreview(radius: CGFloat(state.appliedBubbleCorners),
                                 style: BubbleStyles.shown(state.appliedBubbleStyle),
                                 ground: ground, plainReply: state.appliedPlainReplies,
                                 previewBotFace: state.appliedMessageColour == .botFace, compactSample: true)
                .padding(.horizontal, dp(14))
                .padding(.vertical, dp(10))
        }
        .background(Color.hqPage)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chat Preview")
        .accessibilityIdentifier("appearance.themePreview")
    }
}
