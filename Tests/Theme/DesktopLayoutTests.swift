// desktoplook2: the Desktop Look's layout helpers. Each test runs in its own theme through `ThemeTable.$testSet`.

import Foundation
import Testing
import UIKit
@testable import InkBot

private func set(look: Bool, scale: Int = 100) -> ThemeSet {
    ThemeResolver.resolve(ThemeState(skinID: "github", desktopLook: look, highContrast: false, uiScalePercent: scale))
}

@MainActor @Suite struct DesktopLayoutTests {
    @Test func rowsAreSixtyWithThirtyTwoFacesAndFollowUIScale() {
        ThemeTable.$testSet.withValue(set(look: true)) {
            #expect(DesktopRows.height == 60)
            #expect(DesktopRows.face == 32)
        }
        ThemeTable.$testSet.withValue(set(look: true, scale: 150)) {
            #expect(DesktopRows.height == 90)
            #expect(DesktopRows.face == 48)
        }
    }

    /// [desktop-density] Density › Standard in the look: taller rows, larger faces and type, two lines of preview.
    /// Compact, the look's default, is the rows above.
    @Test func standardDensityGivesTheLookRoomierRows() {
        var state = ThemeState(skinID: "github", desktopLook: true, highContrast: false, uiScalePercent: 100)
        state.desktopDensity = .standard
        ThemeTable.$testSet.withValue(ThemeResolver.resolve(state)) {
            #expect(DesktopRows.roomy && DesktopRows.height == 74 && DesktopRows.face == 42 && DesktopRows.gap == 12)
            #expect(DesktopRows.titleStyle == .body && DesktopRows.previewStyle == .subheadline && DesktopRows.previewLines == 2)
        }
        ThemeTable.$testSet.withValue(set(look: true)) {
            #expect(!DesktopRows.roomy && DesktopRows.gap == 10)
            #expect(DesktopRows.titleStyle == .callout && DesktopRows.previewStyle == .footnote && DesktopRows.previewLines == 1)
        }
        state.desktopLook = false
        ThemeTable.$testSet.withValue(ThemeResolver.resolve(state)) { #expect(!DesktopRows.roomy) }
    }

    @Test func aPressIsAFlatRoundedInsetBoxAndRestIsClear() {
        ThemeTable.$testSet.withValue(set(look: true)) {
            var state = UICellConfigurationState(traitCollection: UITraitCollection())
            let rest = DesktopLayout.rowBackground(state)
            #expect(rest.backgroundColor == .clear || rest.backgroundColor == nil)
            state.isHighlighted = true
            let pressed = DesktopLayout.rowBackground(state)
            #expect(pressed.cornerRadius == 4)
            #expect(pressed.backgroundInsets == NSDirectionalEdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
            #expect(pressed.backgroundColor != nil && pressed.backgroundColor != .clear)
        }
    }

    @Test func theLiftHasNoShadow() {
        let parameters = DesktopLayout.liftParameters(for: CGRect(x: 0, y: 0, width: 300, height: 60))
        #expect(parameters.shadowPath?.isEmpty == true)
        #expect(parameters.visiblePath?.bounds == CGRect(x: 8, y: 0, width: 284, height: 60))
    }

    @Test func theLabelIsTrackedSemibold() {
        ThemeTable.$testSet.withValue(set(look: true)) {
            let attributes = DesktopLayout.labelAttributes(size: 11)
            let font = attributes[.font] as? UIFont
            let kern = attributes[.kern] as? CGFloat
            #expect(font != nil)
            #expect(abs((kern ?? 0) - (font?.pointSize ?? 0) * 0.08) < 0.001)
        }
    }

    @Test func uikitButtonsAreGlassWithTheLookOffAndOutlinedWithItOn() {
        ThemeTable.$testSet.withValue(set(look: false)) {
            #expect(UIButton.Configuration.inkBotGlass().background.strokeWidth == UIButton.Configuration.glass().background.strokeWidth)
            #expect(UIButton.Configuration.inkBotGlass().cornerStyle == UIButton.Configuration.glass().cornerStyle)
        }
        ThemeTable.$testSet.withValue(set(look: true)) {
            let outlined = UIButton.Configuration.inkBotGlass()
            #expect(outlined.background.strokeWidth == 1)
            #expect(outlined.background.cornerRadius == 4)
            #expect(UIButton.Configuration.inkBotProminentGlass().background.cornerRadius == 4)
        }
    }

    @Test func segmentsAreOutlinedOnlyInTheLook() {
        let control = UISegmentedControl(items: ["Head", "Upload"])
        InkBotSegmentStyle.apply(control, desktop: true)
        #expect(control.backgroundImage(for: .normal, barMetrics: .default) != nil)
        #expect(control.backgroundImage(for: .selected, barMetrics: .default) != nil)
        InkBotSegmentStyle.apply(control, desktop: false)
        #expect(control.backgroundImage(for: .normal, barMetrics: .default) == nil)
        #expect(control.dividerImage(forLeftSegmentState: .normal, rightSegmentState: .normal, barMetrics: .default) == nil)
    }

    // A skin with one look pins the windows to it and the Appearance row says so; other skins give the choice back.
    /// Every current theme has Light and Dark, so Appearance always follows the person's choice.
    @Test func everyCurrentThemeLeavesAppearanceToThePerson() {
        for skin in SkinCatalog.all {
            let set = ThemeResolver.resolve(ThemeState(skinID: skin.id, desktopLook: true))
            #expect(set.forcedDark == nil, "\(skin.id)")
            ThemeTable.$testSet.withValue(set) {
                #expect(AppearanceSetting.forcedBySkin == nil, "\(skin.id)")
                #expect(Theme.shared.style(for: .light) == .light, "\(skin.id)")
                #expect(Theme.shared.style(for: .dark) == .dark, "\(skin.id)")
                #expect(Theme.shared.style(for: .unspecified) == .unspecified, "\(skin.id)")
            }
        }
        #expect(AppearanceSetting.forced(by: false) == .light)
        #expect(AppearanceSetting.forced(by: true) == .dark)
        #expect(AppearanceSetting.forced(by: nil) == nil)
    }
}
