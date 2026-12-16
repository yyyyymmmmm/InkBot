// desktoplook: the live theme (spec 3x-desktoplook §3.3). One object on the main actor: it holds what the person
// chose, hands every window the theme's generation number (colours follow by themselves), and tells the screens that
// lay out by hand to rebuild (`Theme.didChange`).

import SwiftUI
import UIKit

@MainActor @Observable
final class Theme {
    static let shared = Theme()
    /// Posted on main after a change has been applied to every window.
    static let didChange = Notification.Name("hqn.theme.didChange")

    private(set) var state: ThemeState
    private(set) var generation: Int
    /// Bumped when iOS's text size changes: SwiftUI text in the look is drawn at fixed sizes worked out from it.
    private(set) var textSizeTick = 0
    @ObservationIgnored private let store: ThemeStore
    @ObservationIgnored private var textSizeWatch: NSObjectProtocol?
    @ObservationIgnored private var boldTextWatch: NSObjectProtocol?
    @ObservationIgnored private var boldTextDrawn = HQFont.portalBoldText
    @ObservationIgnored private var watchedWindows = Set<ObjectIdentifier>()
    #if !targetEnvironment(macCatalyst)
    @ObservationIgnored private var pendingRefresh: (link: UIUpdateLink, from: ThemeState)?
    #endif

    init(store: ThemeStore = ThemeStore(lookAllowed: ThemeFeature.desktopLook)) {
        self.store = store
        store.migrate()
        let loaded = store.loadAppearance()
        state = loaded
        generation = ThemeTable.install(ThemeResolver.resolve(loaded))
        if loaded.desktopLook { ThemeChrome.prepareSolidChrome() }
        if Self.solidChrome { ThemeChrome.preparePanelHook() }   // [paper-solid]
        textSizeWatch = NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil,
                                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // [density] The iOS look at a UI Scale makes its fonts at a fixed size too (`HQFont.preferred`).
                guard let self, self.state.desktopLook || self.state.scale != 1 else { return }
                self.textSizeTick &+= 1
            }
        }
        boldTextWatch = NotificationCenter.default.addObserver(forName: HQAccessibility.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.boldTextChanged() }
        }
    }

    /// [portal] Bold Text went on or off while text is set in Mona Sans. iOS does not make a bundled face heavier, so
    /// the app makes its fonts again a step up (`HQFont.portalWeight`) and lays the screens out as for any change of
    /// typeface. Every other state: nothing, the system's fonts are iOS's to change.
    private func boldTextChanged() {
        let bold = HQFont.portalBoldText
        guard bold != boldTextDrawn else { return }
        boldTextDrawn = bold
        guard HQFont.sansStepsItself else { return }
        textSizeTick &+= 1
        generation = ThemeTable.install(ThemeResolver.resolve(state))
        UIView.performWithoutAnimation {
            for window in windows {
                adopt(window)
                window.updateTraitsIfNeeded()
                ThemeChrome.restyle(window, layoutChanged: true)
            }
            NotificationCenter.default.post(name: Theme.didChange, object: self, userInfo: ["layout": true, "look": false])
            for window in windows { window.layoutIfNeeded() }
        }
    }

    /// Whether this state is the app as it was before themes: no skin picked, the look off. Nothing is overridden then.
    static func isStandard(_ state: ThemeState) -> Bool { SkinCatalog.usesNativeBase(state.skinID) && !state.desktopLook }

    /// [perf] A plain Bool beside the table's set: read per item by the list layouts and cell handlers.
    static var isDesktop: Bool { ThemeTable.desktopLook }
    /// [desktop-composer] The text box (and Talk's bar in its place) is the desktop's flat box: the Desktop Look with
    /// Text Box › Desktop picked. Otherwise it is the iOS look's glass bar, in either look.
    static var boxComposer: Bool { ThemeTable.current.state.boxComposer }

    /// [paper-icons] How a skin with ink icons (Paper) draws Settings' and More's row icons in the iOS look: the glyph
    /// alone in the theme's text (`plain`, the owner's pick of 2026-11-16 over ink on a soft tile, "most like Claude"),
    /// or on a tile of the theme's own (`tiles`). nil: iOS's coloured tiles (every other skin, and the Desktop Look,
    /// which draws its own glyphs). A DEBUG build draws the other with `-HQDebugInkIcons tiles`, to compare.
    enum InkIcons { case tiles, plain }

    /// [paper-ink] A switch that is on, in a skin whose switch tint is too bright for iOS's white thumb (Paper dark
    /// ivory, Cyberpunk neon green, Everforest dark sage, Catppuccin/Rosé Pine dark lavender, Mono grey): keeps the
    /// skin's tint when white already reads on it (>= 3:1), else darkens it until the white thumb clearly separates.
    /// Cached and `@Sendable`: SwiftUI resolves `Color(uiColor:)` off the main thread during animations and transitions.
    private nonisolated static let plainInkSwitchColor = UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x9C / 255, green: 0x9B / 255, blue: 0x93 / 255, alpha: 1)
            : HQPalette.tintText.resolvedColor(with: traits)
    }

    private nonisolated static let contrastInkSwitchColor = UIColor { @Sendable traits in
        let set = ThemeTable.set(generation: traits[ThemeGenerationTrait.self])
        let high = traits.accessibilityContrast == .high || HQAccessibility.overrides.contrast
        let tokens = set.tokens(dark: traits.userInterfaceStyle == .dark, increaseContrast: high)
        // Start from the brand `tint` (not lightened `tintText`) so switches stay rich in the skin's own hue.
        // [portal] The fill accent: the desktop's switch track is its brand fill in both modes (portal-controls.css:604).
        let raw = tokens.tintFill.over(tokens.page.over(.white))
        if RGBA.white.contrast(with: raw) >= 3.0 { return raw.uiColor }
        var track = raw
        var keep = 96.0
        while keep > 10, RGBA.white.contrast(with: track) < 3.2 {
            keep -= 4
            track = raw.mixOklab(keep, .black)
        }
        return track.uiColor
    }

    static var usesInkBotPalette: Bool {
        let id = ThemeTable.current.state.skinID
        return SkinCatalog.skin(id) != nil
    }

    static var inkSwitch: UIColor? {
        let desktop = isDesktop
        guard desktop || usesInkBotPalette || ThemeTable.current.light.ownLook?.iconTile != nil else { return nil }
        if !desktop, ThemeTable.current.light.ownLook?.plainIcons == true {
            return plainInkSwitchColor
        }
        return contrastInkSwitchColor
    }

    /// [paper-ink] A swipe action's or status colour that is only a hue (iOS's indigo, blue): in Paper the theme's
    /// graphite instead, a warm grey white reads on in both modes (7:1). Red and orange keep their meaning.
    static func inkSwipe(_ colour: UIColor) -> UIColor {
        !isDesktop && ThemeTable.current.light.ownLook?.plainIcons == true
            ? UIColor(red: 0x5A / 255, green: 0x59 / 255, blue: 0x55 / 255, alpha: 1)
            : colour
    }

    /// [paper-pills] How a flat-pill skin (`SkinOwnLook.flatPills`, Paper) draws the pills on pages in the iOS look.
    /// `outlined`: every pill on the card with a hairline, the picked one the solid ink. `solid`: no outlines, the picked
    /// one the solid ink. `soft`: no outlines, the picked one a soft grey pill with the ink's words (as Claude's filters).
    /// `glass`: iOS's Liquid Glass, as every other skin. nil: not a flat-pill skin, or the Desktop Look. A DEBUG build
    /// draws another with `-HQDebugPaperPills outlined|solid|soft|glass` (owner 2026-11-16: "Show me all options").
    enum PaperPills: String { case outlined, solid, soft, glass }
    static var paperPills: PaperPills? {
        guard !isDesktop, ThemeTable.current.light.ownLook?.flatPills == true else { return nil }
        #if DEBUG
        if let pick = UserDefaults.standard.string(forKey: "HQDebugPaperPills").flatMap(PaperPills.init(rawValue:)) { return pick }
        #endif
        // Owner 2026-11-17 ("The pills do [need to be glass]… TOO much like paper and not like a Claude mimic"): glass, as
        // Claude's own app. The flat styles stay for comparison in a DEBUG build.
        return .glass
    }
    /// [paper-solid] Paper without Liquid Glass of its own: plain bar glyphs and Back, solid sheets, a solid tab bar and
    /// text box. Off: build 1051 shipped it and the owner rejected it the next morning (2026-11-17: "We ruined the paper
    /// theme… The text input needs to be glass. The pills do, too… TOO much like paper and not like a Claude mimic").
    /// Claude's own app keeps iOS's glass chrome, so Paper does too. A DEBUG build still shows it with
    /// `-HQDebugPaperSolid YES`, to compare.
    static var solidChrome: Bool {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "HQDebugPaperSolid") else { return false }
        return !isDesktop && !DeviceWord.isMac && ThemeTable.current.light.ownLook?.flatPills == true
        #else
        return false
        #endif
    }
    /// The pills are drawn flat, not on glass.
    static var flatPills: Bool { paperPills.map { $0 != .glass } ?? false }
    /// A picked pill's words: the ink's own on a soft pill, the on-accent ink on the solid accent.
    static var pickedPillInk: Color { paperPills == .soft ? .hqLabel : .hqOnTint }
    static var inkIcons: InkIcons? {
        guard !isDesktop, let own = ThemeTable.current.light.ownLook, own.iconTile != nil else { return nil }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "HQDebugInkIcons") == "tiles" { return .tiles }
        #endif
        return own.plainIcons ? .plain : .tiles
    }

    /// SwiftUI bodies that pick a font, a shape or a colour call this (through `Font.hq`, `Color.hq…`), so they run
    /// again when the theme changes.
    static func touch() { _ = shared.generation; _ = shared.textSizeTick }

    // MARK: Windows

    /// Every window gets the generation and, for a skin with one look, the matching iOS appearance (so the keyboard,
    /// menus and the status bar agree with it). Called for the first window before its first frame.
    func adopt(_ window: UIWindow?) {
        guard let window else { return }
        window.traitOverrides[ThemeGenerationTrait.self] = generation
        window.overrideUserInterfaceStyle = style(for: AppearanceSetting.current.style)
        #if targetEnvironment(macCatalyst)
        if window.rootViewController is RootSplitController { MacGlassShell.apply(to: window) }
        #endif
        // Only legacy Nous inherits the system window tint.
        // Use readable `tintText` on themed skins so nav bar buttons and tinted text actions meet contrast on light pages.
        window.tintColor = state.skinID == "nous" && !state.desktopLook ? nil : HQPalette.tintText
        // [desktoplook] The look's outlines and borders are layer colours, resolved when drawn: light/dark or Increase
        // Contrast changing on its own (not through `reload`) repaints them too.
        if watchedWindows.insert(ObjectIdentifier(window)).inserted {
            window.registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (window: UIWindow, _) in
                if Theme.isDesktop { ThemeChrome.restyle(window, layoutChanged: false) }
            }
        }
    }

    /// The appearance the windows take: the person's own choice unless the skin has one look.
    func style(for chosen: UIUserInterfaceStyle) -> UIUserInterfaceStyle {
        guard let forced = ThemeTable.current.forcedDark else { return chosen }
        return forced ? .dark : .light
    }

    private var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }

    // MARK: Changes

    /// Apply the selected palette without rewriting legacy background or message preferences.
    func choosePalette(_ id: String) {
        guard SkinCatalog.inkBotThemes.contains(where: { $0.id == id }) else { return }
        store.pick(skin: id)
        reload(animated: false, interactive: true)
    }

    func pick(skin id: String) {
        store.pick(skin: id)
        reload()
    }

    func setDesktopLook(_ on: Bool) {
        store.setDesktopLook(on)
        reload()
    }

    /// [openclaw-themes] The active account's side: OpenClaw's themes and look name on an OpenClaw gateway, Hermes's
    /// otherwise (no account too). Saved, so the next launch opens on it before the account is back. A DEBUG build
    /// launched with `-HQDebugThemeSide openclaw` stays on OpenClaw whatever the account (ThemeDebugHooks).
    func follow(openClaw: Bool) {
        var side = ThemeSide(openClaw: openClaw)
        #if DEBUG
        if let forced = ThemeDebugHooks.forcedSide { side = forced }
        #endif
        guard store.side != side else { return }
        store.setSide(side)
        reload()
    }

    func setHighContrast(_ on: Bool) {
        store.setHighContrast(on)
        reload()
    }

    func setUIScale(_ percent: Int) {
        store.setUIScale(percent)
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        reload(animated: !phone, interactive: phone)
    }

    /// [density] Theme › Density. [desktop-density] The look in use's own: each look keeps the one picked in it.
    func setDensity(_ density: ListDensity) {
        store.setDensity(density, desktop: state.desktopLook)
        reload()
    }

    /// [desktop-radius] Appearance › Look › Corners (the Hermes Look's app-wide border radius).
    func setDesktopRadius(_ points: Int) {
        store.setDesktopRadius(points)
        reload()
    }

    func setPlainReplies(_ on: Bool) {
        store.setPlainReplies(on)
        reload()
    }

    /// Restore the local theme, layout, mode and chat wallpaper.
    func resetAppearance() {
        store.reset()
        AppearanceSetting.current = .system
        Backdrop.app.reset()
        Backdrop.chats.reset()
        reload()
    }

    /// Install the palette and font metrics immediately. On iPhone let the picker and preview
    /// reach the display before asking UIKit lists and open transcripts to rebuild their rows.
    func reload(animated: Bool = true, interactive: Bool = false) {
        let next = store.loadAppearance()
        guard next != state else { return }
        let targets = windows
        var previous = state
        #if !targetEnvironment(macCatalyst)
        if let pendingRefresh {
            // Multiple choices in a frame need one refresh relative to the last rendered layout.
            previous = pendingRefresh.from
            pendingRefresh.link.isEnabled = false
            self.pendingRefresh = nil
        }
        #endif
        let layoutChanged = next.layoutSignature != previous.layoutSignature
        let lookChanged = next.desktopLook != previous.desktopLook
        let solidBefore = Self.solidChrome   // [paper-solid] Paper's solid chrome came or went: restyle as a look change
        let apply = { [self] in
            state = next
            generation = ThemeTable.install(ThemeResolver.resolve(next))
            if next.desktopLook { ThemeChrome.prepareSolidChrome() }
            let solidChanged = Self.solidChrome != solidBefore
            if Self.solidChrome { ThemeChrome.preparePanelHook() }
            let restyle = lookChanged || next.desktopLook || layoutChanged || solidChanged
            #if !targetEnvironment(macCatalyst)
            if interactive, UIDevice.current.userInterfaceIdiom == .phone,
               let scene = targets.first(where: { $0.isKeyWindow && $0.windowScene?.activationState == .foregroundActive })?.windowScene {
                UIView.performWithoutAnimation { for window in targets { adopt(window) } }
                let link = UIUpdateLink(windowScene: scene)
                pendingRefresh = (link, previous)
                link.addAction(to: .afterCATransactionCommit) { [weak self] link, _ in
                    link.isEnabled = false
                    guard let self, self.pendingRefresh?.link === link else { return }
                    self.pendingRefresh = nil
                    self.refresh(self.windows, restyle: restyle, layout: layoutChanged, look: lookChanged, forceLayout: false)
                }
                link.requiresContinuousUpdates = true
                link.isEnabled = true
                return
            }
            #endif
            UIView.performWithoutAnimation {
                for window in targets {
                    adopt(window)
                    window.updateTraitsIfNeeded()
                }
            }
            refresh(targets, restyle: restyle, layout: layoutChanged, look: lookChanged, forceLayout: true)
        }
        let live = targets.filter { !$0.isHidden }
        guard animated, !HQMotion.reduced, let window = live.first(where: \.isKeyWindow) ?? live.first else {
            apply()
            return
        }
        UIView.transition(with: window, duration: HQMotion.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) { apply() }
    }

    private func refresh(_ targets: [UIWindow], restyle: Bool, layout: Bool, look: Bool, forceLayout: Bool) {
        UIView.performWithoutAnimation {
            if restyle {
                for window in targets { ThemeChrome.restyle(window, layoutChanged: layout) }
            }
            NotificationCenter.default.post(name: Theme.didChange, object: self, userInfo: ["layout": layout, "look": look])
            if forceLayout { for window in targets { window.layoutIfNeeded() } }
        }
        ListTrail.themeChanged(targets)
    }
}
