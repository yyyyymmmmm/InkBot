// desktoplook: DEBUG launch hooks for UI tests and the screenshot tour (spec 3x-desktoplook §11.3). They write the
// stored theme state before the first frame, exactly as the Theme page would.
//
// - `-InkBotDebugThemeSide openclaw|hermes`   [openclaw-themes] that side's themes and look names whatever the account
//                                   (screenshots without an OpenClaw gateway); comes before -InkBotDebugSkin, so an `oc-` id
//                                   is picked on OpenClaw's side
// - `-InkBotDebugSkin <id>`             the skin (as if picked)
// - `-InkBotDebugDesktopLook YES|NO`    Desktop Look
// - `-InkBotDebugHighContrast YES|NO`   High Contrast
// - `-InkBotDebugUIScale <percent>`     UI Scale
// - `-InkBotDebugDensity standard|compact`   [density] Density (the iOS look)
// - `-InkBotDebugDesktopDensity standard|compact`   [desktop-density] the Desktop Look's own Density
// - `-InkBotDebugAppearanceReveal row:<id>`   [appearance-groups] Appearance scrolled to that row (row:density, row:ui-scale…)
// - `-InkBotDebugBubbleCorners <pt>`    Bubble Corners (the iOS look's chat bubbles)
// - `-InkBotDebugDesktopRadius <pt>`    [desktop-radius] the Hermes Look's app-wide Corners (0–20 pt)
// - `-InkBotDebugDesktopCorners <pt>`   [desktop-corners] the Desktop Look's own Corners
// - `-InkBotDebugDesktopComposer glass|box`   [desktop-composer] the Desktop Look's Text Box
// - `-InkBotDebugGlassBubbles YES|NO`   [glass-bubbles] Chat Bubbles › Glass
// - `-InkBotDebugBubbleStyle solid|glass|tinted|card`   [tinted-bubbles] [bubble-card] Chat Bubbles › Style
// - `-InkBotDebugMessageColour <name | #RRGGBB | theme>`   [message-colour] Chat Bubbles › Colour
// - `-InkBotDebugPlainReplies YES|NO`   [plain-replies] Chat Bubbles › Reply Bubbles off
// - `-InkBotDebugBotMessageColour <bot>=<face | name | #RRGGBB>[,…]`   [bot-colour] Bot Info › Settings › Colour, by bot
// - `-InkBotDebugResetTheme YES`        forget all the `hqn.theme.*` keys first (`-InkBotDebugResetAccounts YES` does too),
//                                   and both backgrounds
// - `-InkBotDebugChatBackground <path | id>` [backdrop] Theme › Chat Background set to that photo (read as a pick reads it)
//                                   or one of the app's own pictures (`BackdropPreset` id: aurora, sunset…)
// - `-InkBotDebugAppBackground <path | id>` the same for Theme › App Background (`none` for either: as never chosen)
// - `-InkBotDebugChatBackgroundDim <percent>`, `-InkBotDebugChatBackgroundBlur YES|NO`  its Dim and Blur (and `…AppBackground…`)
// - `-InkBotDebugChatBackgroundSame YES|NO` Chat Background's Use App Background
// - `-InkBotDebugChatBackgroundLines YES|NO` [openclaw-chat] the OpenClaw Look's contour lines behind chats (on until set)
// - `-InkBotDebugAppBackgroundCards YES|NO` [backdrop-cards] App Background's Soft Cards
// - `-InkBotDebugFlipCardsAt <seconds>`  [backdrop-cards] Soft Cards flips that long after launch (live relayout)
// - `-InkBotDebugAppBackgroundCardStyle solid|glass|tinted` [soft-card-style] Soft Cards › Style
// - `-InkBotDebugChatBackgroundPick <path>` Your Own Photo takes that file instead of opening a system picker (UI tests)
// - `-InkBotDebugThemeBackground YES`   with -InkBotDebugOpenTheme, Backgrounds opens instead ([theme-pages] its own page)
// - `-InkBotDebugNoThemeFile YES`       the installer behaves as if the bundled theme file were missing (stress item 11)
// - `-InkBotDebugOpenTheme YES`         open Settings › Theme once the app is up (screenshots)
// - `-InkBotDebugThemeBubbles YES`      with it, Chat Bubbles opens instead ([theme-pages] its own page)
// - `-InkBotDebugThemeTab chats|backgrounds`   with it, Chat Bubbles or Backgrounds opens instead (they were Theme's tabs)
// - `-InkBotDebugOpenBackground app|chats`   with Backgrounds open, that background's page pushed over it
// - `-InkBotDebugThemeShot <path>`     [mac] with -InkBotDebugOwnerPath: the window as a PNG once Theme is up, POSTed to <url>
// - `-InkBotDebugCycleScale YES`        with -InkBotDebugCycleSkins: step UI Scale instead of the skin
// - `-InkBotDebugFlipLook YES`          with -InkBotDebugCycleSkins: flip Desktop Look as its switch does instead
// - `-InkBotDebugCycleSkins YES`        with it, pick the next skin every 1.5 s, as a click on the grid does (Mac 479 crash)
// - `-InkBotDebugOpenMore YES`         show the More tab once the app is up (screenshots: its cards on a skin)
// - `-InkBotDebugOpenTab <key>`         show that tab (bots, sessions, jobs, workspace, more)
// - `-InkBotDebugOpenSettings YES`      More › Settings pushed once the app is up
// - `-InkBotDebugOpenAppearance YES`    [appearance-groups] Appearance's page: over Settings with -InkBotDemoLists and
//                                   -InkBotDebugOpenSettings; with -InkBotDebugOpenTheme, alone in the sheet (no Theme over it)
// - `-InkBotDebugOpenDeviceAccess health[.<group>]`   [health-all-types] with -InkBotDemoLists and -InkBotDebugOpenSettings:
//                                   Device Access › Health (and that group's page) pushed over Settings (screenshots);
//                                   `-InkBotDebugHealthOn <group or type key>,…` switches those on first, without asking iOS
// - `-InkBotDebugOpenNotifications YES` open Settings › Notifications once the app is up (screenshots)
// - `-InkBotDebugOpenVoice conversation|speech|transcription`   [voice picker] open that Settings › Voice page (screenshots)
// - `-InkBotDebugOwnerPath <w>`         [mac] a window <w> wide (screen points), the sidebar opened and folded, then
//                                   More › Settings › Appearance pushed, as the Mac download 447 crash was reached

#if DEBUG
import SwiftUI
import UIKit

enum ThemeDebugHooks {
    /// [openclaw-themes] `-InkBotDebugThemeSide`: the side `Theme.follow` keeps whatever the account.
    static var forcedSide: ThemeSide? {
        switch UserDefaults.standard.string(forKey: "InkBotDebugThemeSide")?.lowercased() {
        case "openclaw": .openClaw
        case "hermes": .hermes
        default: nil
        }
    }

    static func applyBeforeLaunch() {
        let defaults = UserDefaults.standard
        let store = ThemeStore()
        // Hosting the unit tests: they start from the standard look whatever a UI test left stored on this simulator
        // (repair round 1: a stored Midnight made settledCodeIsHighlightedWithTheGitHubColours read Midnight's ink).
        let hostsUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if hostsUnitTests || defaults.bool(forKey: "InkBotDebugResetTheme") || defaults.bool(forKey: "InkBotDebugResetAccounts") {
            store.reset()
            store.setSide(.hermes)   // [openclaw-themes] Reset keeps the side (it follows the account); these start on Hermes
            defaults.removeObject(forKey: AppearanceSetting.key)
        }
        if let side = forcedSide { store.setSide(side) }
        if let skin = defaults.string(forKey: "InkBotDebugSkin"), !skin.isEmpty { store.pick(skin: skin) }
        if defaults.object(forKey: "InkBotDebugDesktopLook") != nil { store.setDesktopLook(defaults.bool(forKey: "InkBotDebugDesktopLook")) }
        if defaults.object(forKey: "InkBotDebugHighContrast") != nil { store.setHighContrast(defaults.bool(forKey: "InkBotDebugHighContrast")) }
        if defaults.object(forKey: "InkBotDebugUIScale") != nil { store.setUIScale(defaults.integer(forKey: "InkBotDebugUIScale")) }
        if let density = defaults.string(forKey: "InkBotDebugDensity").flatMap(ListDensity.init(rawValue:)) { store.setDensity(density) }
        if let density = defaults.string(forKey: "InkBotDebugDesktopDensity").flatMap(ListDensity.init(rawValue:)) { store.setDensity(density, desktop: true) }
        if defaults.object(forKey: "InkBotDebugBubbleCorners") != nil { store.setBubbleCorners(defaults.integer(forKey: "InkBotDebugBubbleCorners")) }
        if defaults.object(forKey: "InkBotDebugDesktopRadius") != nil { store.setDesktopRadius(defaults.integer(forKey: "InkBotDebugDesktopRadius")) }
        if defaults.object(forKey: "InkBotDebugDesktopCorners") != nil { store.setBubbleCorners(defaults.integer(forKey: "InkBotDebugDesktopCorners"), desktop: true) }
        if let composer = defaults.string(forKey: "InkBotDebugDesktopComposer").flatMap(DesktopComposer.init(rawValue:)) { store.setDesktopComposer(composer) }
        if defaults.object(forKey: "InkBotDebugGlassBubbles") != nil { store.setGlassBubbles(defaults.bool(forKey: "InkBotDebugGlassBubbles")) }
        if let style = defaults.string(forKey: "InkBotDebugBubbleStyle").flatMap(BubbleStyle.init(rawValue:)) { store.setBubbleStyle(style) }
        if let colour = defaults.string(forKey: "InkBotDebugMessageColour") { store.setMessageColour(MessageColour(stored: colour)) }
        if defaults.object(forKey: "InkBotDebugPlainReplies") != nil { store.setPlainReplies(defaults.bool(forKey: "InkBotDebugPlainReplies")) }
        // [bot-colour] -InkBotDebugBotMessageColour sam=face,default=green
        if let picks = defaults.string(forKey: "InkBotDebugBotMessageColour") {
            for pick in picks.split(separator: ",") {
                let parts = pick.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2 { BotMessageColour.debugChoices[parts[0]] = BotMessageColour.Choice(stored: parts[1]) }
            }
        }
        applyChatBackground(defaults, reset: hostsUnitTests || defaults.bool(forKey: "InkBotDebugResetTheme") || defaults.bool(forKey: "InkBotDebugResetAccounts"))
    }

    /// [backdrop] Before `Backdrop.app` and `Backdrop.chats` first read their keys.
    private static func applyChatBackground(_ defaults: UserDefaults, reset: Bool) {
        for (place, name) in [(Backdrop.Place.app, "AppBackground"), (.chats, "ChatBackground")] {
            let keys = Backdrop.keys(place)
            if reset { keys.all.forEach(defaults.removeObject(forKey:)) }
            if defaults.string(forKey: "InkBotDebug" + name) == "none" {   // put back as nothing was ever chosen
                keys.all.forEach(defaults.removeObject(forKey:))
                continue
            }
            if let value = defaults.string(forKey: "InkBotDebug" + name), !value.isEmpty {
                if let preset = BackdropPreset(rawValue: value) {
                    defaults.set(preset.rawValue, forKey: keys.preset)
                    defaults.removeObject(forKey: keys.photo)
                    defaults.removeObject(forKey: keys.color)
                } else if let hex = Backdrop.parseHex(value) {
                    defaults.set(Backdrop.hexString(hex), forKey: keys.color)
                    defaults.removeObject(forKey: keys.photo)
                    defaults.removeObject(forKey: keys.preset)
                } else {
                    switch PhotoLoad.read(URL(fileURLWithPath: value), maxPixel: Backdrop.maxPixel) {
                    case .success(let photo):
                        if let file = try? Backdrop.write(photo.image, into: Backdrop.defaultFolder(place)) {
                            defaults.set(file, forKey: keys.photo)
                            defaults.removeObject(forKey: keys.preset)
                            defaults.removeObject(forKey: keys.color)
                        }
                    case .failure(let error): print("[backdrop] -InkBotDebug\(name) \(value): \(error)")
                    }
                }
                if place == .chats { defaults.set(false, forKey: keys.sameAsApp) }
            }
            if defaults.object(forKey: "InkBotDebug\(name)Dim") != nil { defaults.set(defaults.integer(forKey: "InkBotDebug\(name)Dim"), forKey: keys.dim) }
            if defaults.object(forKey: "InkBotDebug\(name)Blur") != nil { defaults.set(defaults.bool(forKey: "InkBotDebug\(name)Blur"), forKey: keys.blur) }
            // [backdrop-cards] `-InkBotDebugAppBackgroundCards YES|NO`: Soft Cards.
            if defaults.object(forKey: "InkBotDebug\(name)Cards") != nil { defaults.set(defaults.bool(forKey: "InkBotDebug\(name)Cards"), forKey: keys.cards) }
            // [soft-card-style] `-InkBotDebugAppBackgroundCardStyle solid|glass|tinted`: Soft Cards › Style.
            if let style = defaults.string(forKey: "InkBotDebug\(name)CardStyle").flatMap(SoftCardStyle.init(rawValue:)) {
                if style == .standard { defaults.removeObject(forKey: keys.cardStyle) } else { defaults.set(style.rawValue, forKey: keys.cardStyle) }
            }
        }
        if defaults.object(forKey: "InkBotDebugChatBackgroundSame") != nil {
            defaults.set(defaults.bool(forKey: "InkBotDebugChatBackgroundSame"), forKey: Backdrop.keys(.chats).sameAsApp)
        }
        // [openclaw-chat] `-InkBotDebugChatBackgroundLines YES|NO`: the OpenClaw Look's contour lines behind chats.
        if defaults.object(forKey: "InkBotDebugChatBackgroundLines") != nil {
            let keys = Backdrop.keys(.chats)
            if defaults.bool(forKey: "InkBotDebugChatBackgroundLines") { defaults.removeObject(forKey: keys.lookLines) } else { defaults.set(false, forKey: keys.lookLines) }
        }
    }

    static func applyAfterLaunch(_ root: MainTabController) {
        #if targetEnvironment(macCatalyst)
        let width = UserDefaults.standard.integer(forKey: "InkBotDebugOwnerPath")
        if width > 0 { ownerPath(root, width: CGFloat(width)); return }
        #endif
        if UserDefaults.standard.bool(forKey: "InkBotDebugOpenMore") { DispatchQueue.main.async { root.select(.more) } }
        if let key = UserDefaults.standard.string(forKey: "InkBotDebugOpenTab"), let tab = InkBotTab(key: key) {
            DispatchQueue.main.async { root.select(tab) }
        }
        if UserDefaults.standard.bool(forKey: "InkBotDebugOpenSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                root.select(.more)
                root.listStack(.more)?.pushViewController(SettingsRootController(services: root.services), animated: false)
            }
        }
        if let id = UserDefaults.standard.string(forKey: "InkBotDebugOpenVoice"), let page = ConfigCatalog.page("voice.\(id)") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                SettingsScreens.presentSettings(from: root, services: root.services) { navigation in
                    guard let settings = navigation.viewControllers.first as? SettingsRootController else { return }
                    let router = settings.router
                    router.push([VoiceSettingsScreens.makeSection(router: router)] + [VoiceSettingsScreens.makePage(page, router: router)].compactMap { $0 })
                }
            }
            return
        }
        // [backdrop-cards] `-InkBotDebugFlipCardsAt <seconds>`: Soft Cards flips then, as its switch does (pages update live).
        let flipAt = UserDefaults.standard.double(forKey: "InkBotDebugFlipCardsAt")
        if flipAt > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + flipAt) { Backdrop.app.setCards(!Backdrop.app.cards) } }
        let notifications = UserDefaults.standard.bool(forKey: "InkBotDebugOpenNotifications")
        guard notifications || UserDefaults.standard.bool(forKey: "InkBotDebugOpenTheme") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (notifications ? 4.0 : 1.0)) {
            let page: UIViewController = notifications ? NotificationsSettingsController(app: root.services as? AppModel)
                : themePage(services: root.services)
            let navigation = UINavigationController(rootViewController: page)
            let done = { UIBarButtonItem.inkBotClose(.done, action: UIAction { [weak navigation] _ in
                navigation?.dismiss(animated: true)
            }) }
            page.navigationItem.rightBarButtonItem = done()
            // [appearance-groups] Theme opens over Appearance, as in Settings: Back reaches the Desktop Look switch, UI
            // Scale and the other rows that were on the Theme page. `-InkBotDebugOpenAppearance YES`: Appearance alone.
            if page is ThemeSettingsController {
                let settings = SettingsRootController(services: root.services)
                settings.router.navigation = navigation
                let appearance = AppearancePage.make(model: settings.model, router: settings.router,
                                                     reveal: UserDefaults.standard.string(forKey: "InkBotDebugAppearanceReveal"))
                appearance.navigationItem.rightBarButtonItem = done()
                page.navigationItem.largeTitleDisplayMode = .never
                navigation.setViewControllers(UserDefaults.standard.bool(forKey: "InkBotDebugOpenAppearance") ? [appearance] : [appearance, page], animated: false)
            }
            root.present(navigation, animated: false)
            if UserDefaults.standard.bool(forKey: "InkBotDebugCycleSkins") { cycleSkins(from: 0) }
        }
    }

    /// [health-all-types] `-InkBotDebugOpenDeviceAccess health[.<group>]`: Device Access, then Health (and a group's page).
    private static func openDeviceAccess(on stack: UINavigationController?) {
        guard let stack, let target = UserDefaults.standard.string(forKey: "InkBotDebugOpenDeviceAccess"),
              let kind = DeviceAccess.Kind(rawValue: String(target.split(separator: ".").first ?? "")) else { return }
        for name in (UserDefaults.standard.string(forKey: "InkBotDebugHealthOn") ?? "").split(separator: ",").map(String.init) {
            let keys = HealthCatalog.Category(rawValue: name).map(DeviceAccess.Settings.healthKeys) ?? [name]
            DeviceAccessCenter.shared.set(.health, Set(keys), on: true)
        }
        let access = DeviceAccessSettingsController()
        stack.pushViewController(access, animated: false)
        stack.pushViewController(DeviceAccessKindController(kind: kind, model: access.model), animated: false)
        let group = target.split(separator: ".").dropFirst().first.flatMap { HealthCatalog.Category(rawValue: String($0)) }
        if kind == .health, let group {
            stack.pushViewController(DeviceAccessHealthCategoryController(category: group, model: access.model), animated: false)
        }
    }

    /// [backdrop] `-InkBotDemoChat` with `-InkBotDebugOpenTheme YES`: the Theme page over the demo list, so its chat options
    /// (Chat Bubbles, Chat Background) can be checked on a simulator that isn't signed in.
    /// With `-InkBotDemoLists` it's pushed on the Bots tab's stack instead, as Settings sits on More's: the app's
    /// background shows behind it there (sheets keep their own look).
    static func openThemeOverDemo(_ root: UIViewController?) {
        // [settings-lines] `-InkBotDebugOpenSettings YES` over the demo lists: Settings' root page on the Bots stack.
        if let root, UserDefaults.standard.bool(forKey: "InkBotDebugOpenSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                func tabs(in controller: UIViewController) -> MainTabController? {
                    if let tabs = controller as? MainTabController { return tabs }
                    return controller.children.lazy.compactMap(tabs(in:)).first
                }
                guard let tabs = tabs(in: root) else { return }
                let settings = SettingsRootController(services: tabs.services)
                tabs.botsViewController.navigationController?.pushViewController(settings, animated: false)
                openDeviceAccess(on: tabs.botsViewController.navigationController)
                // Shared Chat settings, with demo-only services, for shortcut UI approval captures.
                if UserDefaults.standard.bool(forKey: "InkBotDebugOpenChatSettings"), let stack = tabs.botsViewController.navigationController {
                    settings.router.navigation = stack
                    stack.pushViewController(ChatSettingsPage.make(model: settings.model, router: settings.router,
                        actions: SettingsFileActions(router: settings.router), reveal: ChatSettingsRows.dictationShortcut), animated: false)
                }
                // [appearance-groups] `-InkBotDebugOpenAppearance YES`: Appearance's page over Settings (pictures), scrolled
                // to `-InkBotDebugAppearanceReveal row:<id>` when given.
                if UserDefaults.standard.bool(forKey: "InkBotDebugOpenAppearance"), let stack = tabs.botsViewController.navigationController {
                    settings.router.navigation = stack
                    stack.pushViewController(AppearancePage.make(model: settings.model, router: settings.router,
                                                                 reveal: UserDefaults.standard.string(forKey: "InkBotDebugAppearanceReveal")), animated: false)
                }
            }
        }
        guard let root, UserDefaults.standard.bool(forKey: "InkBotDebugOpenTheme") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let tabs = root as? MainTabController, let stack = tabs.botsViewController.navigationController {
                let page = themePage(services: tabs.services)
                page.navigationItem.largeTitleDisplayMode = .never
                stack.pushViewController(page, animated: false)
                return
            }
            let navigation = UINavigationController(rootViewController: themePage(services: nil))
            navigation.topViewController?.navigationItem.rightBarButtonItem = UIBarButtonItem.inkBotClose(.done, action: UIAction { [weak navigation] _ in
                navigation?.dismiss(animated: true)
            })
            root.present(navigation, animated: false)
        }
    }

    /// [theme-pages] The page `-InkBotDebugOpenTheme` opens: Theme, or Chat Bubbles or Backgrounds where an argument asks
    /// for them (`name`: a tour's item, "chats" or "backgrounds").
    static func themePage(services: (any AppServices)?, name: String? = nil) -> UIViewController {
        let defaults = UserDefaults.standard
        let name = name ?? defaults.string(forKey: "InkBotDebugThemeTab")

        if name == "backgrounds" || defaults.bool(forKey: "InkBotDebugThemeBackground")
            || defaults.string(forKey: "InkBotDebugOpenBackground") != nil { return BackgroundPageController.make(.chats) }
        return ThemeSettingsController(services: services)
    }

    /// Mac 479 crash (2026-10-30): a skin picked on the open Theme page sent its List into a layout loop.
    private static func cycleSkins(from index: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let all = Theme.shared.state.side.skins   // [openclaw-themes] the grid's own list
            let skin = all[index % all.count]
            if UserDefaults.standard.bool(forKey: "InkBotDebugCycleScale") {
                let presets = ThemeState.scalePresets
                let percent = presets[index % presets.count]
                print("[cycle-skins] \(index): UI Scale \(percent)")
                Theme.shared.setUIScale(percent)
            } else if UserDefaults.standard.bool(forKey: "InkBotDebugFlipLook") {
                print("[cycle-skins] \(index): flip look (was \(Theme.shared.state.desktopLook))")
                NotificationCenter.default.post(name: .init("InkBotDebugFlipLook"), object: nil)
            } else {
                print("[cycle-skins] \(index): \(skin.id)")
                Theme.shared.pick(skin: skin.id)
            }
            cycleSkins(from: index + 1)
        }
    }

    #if targetEnvironment(macCatalyst)
    private static func ownerPath(_ root: MainTabController, width: CGFloat) {
        Task { @MainActor in
            guard let window = root.view.window else { return }
            window.windowScene?.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 40, y: 40, width: width, height: width * 0.548))) { _ in }
            try? await Task.sleep(for: .seconds(6))
            UIApplication.shared.sendAction(KeyCommands.toggleSidebar, to: UIApplication.shared.delegate, from: nil, for: nil)
            try? await Task.sleep(for: .seconds(3))
            UIApplication.shared.sendAction(KeyCommands.toggleSidebar, to: UIApplication.shared.delegate, from: nil, for: nil)
            try? await Task.sleep(for: .seconds(1))
            let names = (root.viewControllers ?? []).map { $0.tabBarItem.title ?? "?" }
            guard let index = names.firstIndex(of: "More"), let nav = root.viewControllers?[index] as? UINavigationController,
                  let more = nav.viewControllers.first as? MoreViewController else { return }
            root.selectedIndex = index
            try? await Task.sleep(for: .seconds(1))
            more.open(rowId: "settings")
            try? await Task.sleep(for: .seconds(2))
            func find(_ vc: UIViewController?) -> SettingsRootController? {
                guard let vc else { return nil }
                if let hit = vc as? SettingsRootController { return hit }
                for child in vc.children + [vc.presentedViewController].compactMap({ $0 }) { if let hit = find(child) { return hit } }
                return nil
            }
            guard let settings = find(window.rootViewController) else { NSLog("InkBotOwnerPath: no settings"); return }
            SettingsNavigator.openRoot("theme", router: settings.router)
            NSLog("InkBotOwnerPath: theme pushed")
            if UserDefaults.standard.bool(forKey: "InkBotDebugCycleSkins") { try? await Task.sleep(for: .seconds(2)); cycleSkins(from: 0) }
            if let path = UserDefaults.standard.string(forKey: "InkBotDebugThemeShot") {
                try? await Task.sleep(for: .seconds(2))
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                // The app is sandboxed: the picture goes to a local listener (`http://127.0.0.1:<port>/<name>.png`).
                guard let url = URL(string: path), let data = image.pngData() else { return }
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                _ = try? await URLSession.shared.upload(for: request, from: data)
                NSLog("InkBotThemeShot: sent \(data.count) bytes")
            }
        }
    }
    #endif
}
#endif
