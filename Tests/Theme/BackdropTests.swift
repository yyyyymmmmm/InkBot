// [backdrop] Theme › App Background and Chat Background: the stored choice (a picture of the app's, a photo's file,
// None, Dim, Blur, Use App Background), what reads as garbage, and the app's own pictures.

import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import InkBot

@MainActor @Suite struct BackdropTests {
    private func fresh() -> (UserDefaults, URL) {
        let name = "hqn.backdrop.tests.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        return (suite, FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory))
    }

    /// The two places on one store, as the app has them.
    private func pair() -> (app: Backdrop, chats: Backdrop, suite: UserDefaults, folder: URL) {
        let (suite, folder) = fresh()
        let app = Backdrop(place: .app, defaults: suite, folder: folder.appending(path: "app"))
        return (app, Backdrop(place: .chats, app: app, defaults: suite, folder: folder.appending(path: "chats")), suite, folder)
    }

    private func picture(width: Int = 40, height: Int = 30) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func files(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func selectingCardsWithoutWallpaperPublishesOnce() {
        let (app, _, suite, folder) = pair()
        let before = app.revision
        app.setCards(true, style: .glass)
        #expect(app.revision == before + 1)
        app.setCards(true, style: .glass)
        #expect(app.revision == before + 1)
        let restored = Backdrop(place: .app, defaults: suite, folder: folder, restoreWallpaper: false)
        #expect(restored.cards && restored.cardStyle == .glass && restored.drawn == nil)
    }

    @Test func dateHeadingStaysOutsideTheCard() {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44))
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
        BackdropCards.card(section, on: true, header: true, excludingHeader: 38)
        #expect(section.decorationItems.count == 1)
        #expect(section.decorationItems.first?.contentInsets.top == 38)
        // [soft-card-type] Without a named height the card leaves the section's header its own absolute height.
        let sized = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
        sized.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(32)),
            elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
        BackdropCards.card(sized, on: true, header: true)
        #expect(sized.decorationItems.first?.contentInsets.top == 32)
        // [soft-card-type] Page margin and narrow-page margin per docs/InkBot-视觉设计规范.md §01/§02.
        #expect(BackdropCards.side == 20 && BackdropCards.gap == 12 && BackdropCards.topGap == 12)
        #expect(BackdropCards.side(for: 390) == 20 && BackdropCards.side(for: 320) == 12)
    }

    @Test func ordinaryListsRequireAnInstalledPage() {
        let controller = UIViewController()
        #expect(!BackdropCards.on(controller))
        let list = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        controller.view.addSubview(list)
        PageBackdrop.install(in: controller, clearing: [list])
        #expect(BackdropCards.on(controller) == BackdropCards.live)
        #expect(BackdropCards.isCarded(list) == BackdropCards.live)
    }

    #if !targetEnvironment(macCatalyst)
    @Test func fixedHeaderClipIsOptInAndTracksTheLiveSafeArea() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        defer { window.isHidden = true; window.rootViewController = nil }
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        let list = UIScrollView(frame: controller.view.bounds)
        let wallpaper = UIView(frame: controller.view.bounds)
        controller.view.addSubview(wallpaper)
        controller.view.addSubview(list)
        ListBarAppearance.pinTitle(in: controller, softEdgeAround: list)
        let host = try #require(list.superview)

        // All other tabs keep their existing scroll edge unless they opt into clipping.
        #expect(host.mask == nil)
        let originalFrame = list.frame
        let originalInset = list.contentInset
        let bottomHidden = list.bottomEdgeEffect.isHidden
        ListBarAppearance.clipListBelowFixedHeader(list)
        let clip = try #require(host.mask)
        let scrollHost = try #require(host as? UIScrollView)
        #expect(scrollHost.topEdgeEffect.isHidden)
        #expect(list.frame == originalFrame && list.contentInset == originalInset)
        #expect(list.bottomEdgeEffect.isHidden == bottomHidden)
        #expect(host !== wallpaper.superview, "the stationary wallpaper remains outside the clipping host")

        func setHeaderHeight(_ height: CGFloat) -> CGFloat {
            controller.additionalSafeAreaInsets.top = height
            controller.view.layoutIfNeeded()
            host.setNeedsLayout()
            host.layoutIfNeeded()
            #expect(clip.frame.minY == host.bounds.minY + host.safeAreaInsets.top)
            #expect(clip.frame.maxY == host.bounds.maxY)
            return clip.frame.minY
        }
        let expanded = setHeaderHeight(170)
        let collapsed = setHeaderHeight(138)
        #expect(abs(expanded - collapsed - 32) < 0.5)
        #expect(!host.point(inside: CGPoint(x: 30, y: collapsed - 1), with: nil))
        #expect(host.point(inside: CGPoint(x: 30, y: collapsed + 1), with: nil))
        list.contentOffset.y = 160
        #expect(host.mask === clip && clip.frame.minY == collapsed)
        ListBarAppearance.clipListBelowFixedHeader(list)
        #expect(host.mask === clip, "reinstalling does not add another mask")
    }
    #endif

    @Test func groupedCardsRespectPresentation() {
        for picture in [false, true] {
            for settings in [false, true] {
                for presented in [false, true] {
                    for desktop in [false, true] {
                        for enabled in [false, true] {
                            let allowed = GroupedCardPolicy.allowsPage(presented: presented, settings: settings)
                            let active = GroupedCardPolicy.active(enabled: enabled, desktop: desktop, allowed: allowed)
                            #expect(active == (enabled && !desktop && (!presented || settings)))
                            #expect(GroupedCardPolicy.usesPictureInk(active: active, picture: picture && allowed && !desktop) == (picture && allowed && !desktop && !enabled))
                        }
                    }
                }
            }
        }
    }

    @Test func offUntilAPictureIsChosen() {
        let (app, chats, _, _) = pair()
        for backdrop in [app, chats] {
            #expect(backdrop.source == nil && backdrop.drawn == nil && !backdrop.shows)
            #expect(!backdrop.blur)
            #expect(backdrop.image(for: UITraitCollection(userInterfaceStyle: .light)) == nil)
        }
        #expect(app.dim == 45 && chats.dim == 30, "pages' rows stand on the picture; chats' messages have bubbles")
        #expect(chats.sameAsApp && !chats.followsApp, "chats use the app's background once there is one")
        #expect(!app.sameAsApp)
    }

    @Test func chatsIgnoreLegacyWallpaperAndFollowGlobalChanges() {
        let (app, _, suite, folder) = pair()
        suite.set("A.jpg", forKey: "hqn.chatBackground.photo")
        suite.set(false, forKey: "hqn.chatBackground.sameAsApp")
        let chat = Backdrop(place: .chats, app: app, defaults: suite, folder: folder)
        #expect(chat.drawn == nil)
        app.setPreset(.ocean)
        app.setDim(24)
        #expect(chat.drawn?.source == .preset(.ocean) && chat.shownDim == 24)
        app.clear()
        #expect(chat.drawn == nil)
    }

    @Test func aPresetIsStoredAndSurvivesAReload() {
        let (app, _, suite, folder) = pair()
        app.setPreset(.contours)
        #expect(suite.string(forKey: "hqn.appBackground.preset") == "contours")
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).source == .preset(.contours))
        suite.set("nonsense", forKey: "hqn.appBackground.preset")
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).source == nil, "an unknown picture reads as None")
    }

    @Test func aPhotoIsKeptAsOneJPEGAndSurvivesAReload() async throws {
        let (suite, folder) = fresh()
        let backdrop = Backdrop(place: .chats, defaults: suite, folder: folder)
        try await backdrop.setPhoto(PickedPhoto(image: picture()))
        guard case .photo(let first) = backdrop.source else { Issue.record("no photo"); return }
        #expect(files(folder) == [first] && first.hasSuffix(".jpg"))
        #expect(backdrop.image(for: UITraitCollection(userInterfaceStyle: .light)) != nil, "the picked photo is drawn at once, not read back")
        try await backdrop.setPhoto(PickedPhoto(image: picture(width: 30, height: 40)))
        guard case .photo(let second) = backdrop.source else { Issue.record("no photo"); return }
        #expect(second != first && files(folder) == [second], "the older photo goes")
        #expect(Backdrop(place: .chats, defaults: suite, folder: folder).source == .photo(second))
        backdrop.setPreset(.paper)
        try await Task.sleep(for: .milliseconds(300))
        #expect(files(folder).isEmpty && suite.string(forKey: "hqn.chatBackground.photo") == nil, "a picture of the app's deletes the photo")
    }

    /// [backdrop-cards] Soft Cards: off until turned on, kept on the app's background only, gone with Reset.
    @Test func softCardsAreOffUntilTurnedOn() {
        let (suite, folder) = fresh()
        let app = Backdrop(place: .app, defaults: suite, folder: folder)
        #expect(!app.cards, "off for everyone who never turned it on")
        app.setCards(true)
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).cards)
        let chats = Backdrop(place: .chats, defaults: suite, folder: folder)
        chats.setCards(true)
        #expect(!chats.cards && suite.object(forKey: "hqn.chatBackground.cards") == nil, "chats have no Soft Cards")
        app.setCards(false)
        #expect(suite.object(forKey: "hqn.appBackground.cards") == nil, "off is not stored")
        app.setCards(true)
        app.reset()
        #expect(!app.cards && suite.object(forKey: "hqn.appBackground.cards") == nil, "Reset turns it off")
    }

    /// [soft-card-type] Soft Cards › Style: Solid (the theme's card colour, on the card's rim and shadow) is the
    /// standard; Tinted and Glass are stored picks; the standard is not stored, kept on the app's background only,
    /// gone with Reset; a value this build doesn't know reads as the standard.
    @Test func softCardStyleIsSolidUntilPicked() {
        let (suite, folder) = fresh()
        let app = Backdrop(place: .app, defaults: suite, folder: folder)
        #expect(app.cardStyle == .solid, "the theme's card colour is the standard card")
        app.setCardStyle(.tinted)
        #expect(suite.string(forKey: "hqn.appBackground.cardStyle") == "tinted")
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).cardStyle == .tinted)
        app.setCardStyle(.glass)
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).cardStyle == .glass)
        #expect(suite.string(forKey: "hqn.appBackground.cardStyle") == "glass")
        app.setCardStyle(.solid)
        #expect(suite.object(forKey: "hqn.appBackground.cardStyle") == nil, "the standard is not stored")
        let chats = Backdrop(place: .chats, defaults: suite, folder: folder)
        chats.setCardStyle(.tinted)
        #expect(chats.cardStyle == .solid && suite.object(forKey: "hqn.chatBackground.cardStyle") == nil, "chats have no Soft Cards")
        suite.set("velvet", forKey: "hqn.appBackground.cardStyle")
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).cardStyle == .solid, "an unknown style is the standard")
        app.setCardStyle(.tinted)
        app.reset()
        #expect(app.cardStyle == .solid && suite.object(forKey: "hqn.appBackground.cardStyle") == nil, "Reset puts Solid back")
    }

    /// [soft-card-style] Glass cards are solid under Reduce Transparency, as Glass bubbles are; the others draw as picked.
    @Test func glassCardsAreSolidUnderReduceTransparency() {
        #expect(SoftCardStyle.glass.shown(reduceTransparency: true) == .solid)
        #expect(SoftCardStyle.glass.shown(reduceTransparency: false) == .glass)
        for style in [SoftCardStyle.solid, .tinted] {
            #expect(style.shown(reduceTransparency: true) == style && style.shown(reduceTransparency: false) == style)
        }
        #expect(SoftCardStyle.allCases.map(\.title) == [String(localized: "Solid"), String(localized: "Glass"), String(localized: "Tinted")], "in Chat Bubbles' order")
    }

    @Test func dimAndBlurAreStoredOnlyWhenNotStandard() {
        let (suite, folder) = fresh()
        let backdrop = Backdrop(place: .app, defaults: suite, folder: folder)
        backdrop.setDim(55)
        backdrop.setBlur(true)
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).dim == 55)
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).blur)
        backdrop.setDim(45)
        backdrop.setBlur(false)
        #expect(suite.object(forKey: "hqn.appBackground.dim") == nil && suite.object(forKey: "hqn.appBackground.blur") == nil)
        backdrop.setDim(200)
        #expect(backdrop.dim == 80, "set clamps to the slider's range")
        backdrop.setDim(-5)
        #expect(backdrop.dim == 0, "no dim is a choice")
    }

    @Test func garbageReadsAsStandard() {
        for bad: Any in ["40", Double.nan, 81, -1] {
            #expect(Backdrop.clampedDim(bad) == 30, "\(bad)")
            #expect(Backdrop.clampedDim(bad, place: .app) == 45, "\(bad)")
        }
        #expect(Backdrop.clampedDim(nil) == 30)
        #expect(Backdrop.clampedDim(44.6) == 45)
        for bad in ["", "../secret.jpg", ".hidden.jpg", "photo.png", "a/b.jpg"] {
            #expect(!Backdrop.isFileName(bad), "\(bad)")
        }
        let (suite, folder) = fresh()
        suite.set("../../Library/Preferences/x.jpg", forKey: "hqn.chatBackground.photo")
        #expect(Backdrop(place: .chats, defaults: suite, folder: folder).source == nil, "a stored path never leaves the folder")
    }

    @Test func noneKeepsDimAndBlurAndResetForgetsEverything() async throws {
        let (app, chats, suite, _) = pair()
        try await chats.setPhoto(PickedPhoto(image: picture()))
        chats.setDim(10)
        chats.setBlur(true)
        chats.clear()
        #expect(chats.source == nil && chats.dim == 10 && chats.blur, "None keeps the sliders for the next picture")
        app.setPreset(.dunes)
        chats.reset()
        app.reset()
        #expect(chats.source == nil && chats.dim == 30 && !chats.blur && chats.sameAsApp)
        #expect(app.source == nil && app.dim == 45)
        #expect((Backdrop.keys(.chats).all + Backdrop.keys(.app).all).allSatisfy { suite.object(forKey: $0) == nil })
    }

    @Test func blurKeepsThePicturesSize() throws {
        let blurred = try #require(BackdropPicture.blurred(picture(width: 64, height: 48)))
        #expect(blurred.width == 64 && blurred.height == 48)
    }

    @Test func everyPictureOfTheAppsDrawsInBothLooks() {
        #expect(BackdropPreset.allCases.count == 62, "nine Tech, ten Classic, 11 Solids, then 8 each of Photographic, Illustrated, Painted and Doodles")
        #expect(Set(BackdropPreset.allCases.map(\.label)).count == 62)
        #expect(BackdropPreset.Group.allCases.map(\.presets.count) == [9, 10, 11, 8, 8, 8, 8])
        let accent = BackdropPreset.Ink(r: 0.04, g: 0.52, b: 1)
        for preset in BackdropPreset.allCases {
            for dark in [false, true] {
                let image = preset.render(width: 90, height: 160, dark: dark, accent: accent)
                #expect(image?.width == 90 && image?.height == 160, "\(preset) dark: \(dark)")
            }
        }
    }

    @Test func replacedPicturesMoveToTheNearestNewOne() {
        #expect(BackdropPreset(stored: "doodleMint") == .doodleForest)
        #expect(BackdropPreset(stored: "doodlePeach") == .doodleRose)
        #expect(BackdropPreset(stored: "cityLights") == .cityDusk)
        #expect(BackdropPreset(stored: "terrazzo") == .rollingHills)
        #expect(BackdropPreset(stored: "alpine") == .photoAlpenglow, "build 723's Mountains")
        #expect(BackdropPreset(stored: "desert") == .photoDunes, "build 723's Scenes")
        #expect(BackdropPreset(stored: "cityDusk") == .cityDusk, "kept under its own name")
        #expect(BackdropPreset(stored: "nonsense") == nil)
        for gone in ["alpine", "alpenglow", "mistyRidges", "pinePeaks", "mountainLake", "canyon", "lonePeak", "starlitPeaks", "oceanSunset", "desert", "seaOfClouds", "mistyForest"] {
            #expect(BackdropPreset(stored: gone) != nil, "\(gone) must not read as None")
        }
    }

    @Test func aSlowPictureIsKeptAndComesBackTheSame() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hqn.wallpapers.\(UUID().uuidString)/v1", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(BackdropPictureCache.read(.photoLake, dark: true, width: 40, height: 30, in: folder) == nil)
        let image = picture()
        BackdropPictureCache.write(image, .photoLake, dark: true, width: 40, height: 30, in: folder)
        let kept = try #require(BackdropPictureCache.read(.photoLake, dark: true, width: 40, height: 30, in: folder))
        #expect(kept.width == 40 && kept.height == 30)
        #expect(BackdropPictureCache.read(.photoLake, dark: false, width: 40, height: 30, in: folder) == nil, "Light is its own picture")
        #expect(files(folder).count == 1, "no draft left behind")
    }

    @Test func onlyTheSlowStylesAreKept() {
        #expect(BackdropPreset.photoLake.keptOnDisk && BackdropPreset.posterMesa.keptOnDisk && BackdropPreset.paintHarbor.keptOnDisk)
        #expect(!BackdropPreset.doodleRose.keptOnDisk && !BackdropPreset.aurora.keptOnDisk)
        #expect(!BackdropPreset.solidSage.keptOnDisk && !BackdropPreset.solidTint.keptOnDisk)
    }

    @Test func blurredPicturesAreDrawnSmall() throws {
        let picture = BackdropPicture(kind: .preset(.aurora, dark: false, accent: .init(r: 0, g: 0, b: 0), width: 1179, height: 2556), blur: true)
        let image = try #require(picture.make())
        #expect(max(image.size.width, image.size.height) * image.scale <= CGFloat(Backdrop.blurPixel) + 1)
    }

    @Test func onlyThemeGlowAndThemeTintFollowTheTint() {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        let zero = BackdropPreset.Ink(r: 0, g: 0, b: 0)
        for preset in BackdropPreset.allCases {
            if preset == .glow || preset == .solidTint {
                #expect(BackdropPicture.accent(preset, traits) != zero, "\(preset) should follow the theme tint")
            } else {
                #expect(BackdropPicture.accent(preset, traits) == zero, "\(preset) should not depend on the theme tint")
            }
        }
    }

    @Test func aCustomSolidColorIsStoredAdaptsAndSkipsBlur() throws {
        let (app, chats, suite, folder) = pair()
        app.setBlur(true)
        app.setColor(0x1E3A6E)
        #expect(suite.string(forKey: "hqn.appBackground.color") == "#1E3A6E")
        #expect(app.source == .color(0x1E3A6E) && app.drawnIsSolid)
        #expect(BackdropWords.value(of: app) == String(localized: "Custom Color"))
        #expect(chats.followsApp && chats.drawn?.source == .color(0x1E3A6E) && chats.drawnIsSolid)
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).source == .color(0x1E3A6E))
        // Blur stays stored for photos, but solid pictures are made unblurred.
        let pic = try #require(app.picture(for: UITraitCollection(userInterfaceStyle: .dark)))
        #expect(!pic.blur && app.blur)

        // Switching to a preset clears the color key; garbage color reads as None; reset clears color.
        app.setPreset(.solidSage)
        #expect(suite.object(forKey: "hqn.appBackground.color") == nil && app.drawnIsSolid)
        suite.removeObject(forKey: "hqn.appBackground.preset")
        suite.set("#ZZZZZZ", forKey: "hqn.appBackground.color")
        #expect(Backdrop(place: .app, defaults: suite, folder: folder).source == nil)
        app.setColor(0xA5C59F)
        app.reset()
        #expect(app.source == nil && suite.object(forKey: "hqn.appBackground.color") == nil)
    }

    @Test func customSolidColorsAdaptForLightAndDarkInGamut() throws {
        let samples: [UInt32] = [0x1E3A6E, 0x0053FD, 0xA5C59F, 0xFF5500, 0xFFD43B, 0x000000, 0xFFFFFF, 0x7A7E85]
        for hex in samples {
            let light = BackdropPreset.Ink(hex: hex).adaptedSolid(dark: false)
            let dark = BackdropPreset.Ink(hex: hex).adaptedSolid(dark: true)
            for ink in [light, dark] {
                #expect((0...1).contains(ink.r) && (0...1).contains(ink.g) && (0...1).contains(ink.b))
            }
            #expect(light.oklab.L >= 0.70, "Light mode solid for #\(String(format: "%06X", hex)) stays airy (\(light.oklab.L))")
            #expect(dark.oklab.L <= 0.42, "Dark mode solid for #\(String(format: "%06X", hex)) stays deep (\(dark.oklab.L))")
            let imgLight = try #require(BackdropPreset.renderCustomColor(hex, width: 64, height: 112, dark: false))
            let imgDark = try #require(BackdropPreset.renderCustomColor(hex, width: 64, height: 112, dark: true))
            #expect(imgLight.width == 64 && imgLight.height == 112 && imgDark.width == 64 && imgDark.height == 112)
        }
    }

    @Test func theViewIsHiddenWithNoPicture() {
        let view = BackdropView(place: .chats, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        if Backdrop.chats.drawn == nil { #expect(!view.showsPicture) }
        #expect(!view.isUserInteractionEnabled && view.accessibilityElementsHidden)
    }

    /// The first switch to the other mode has to draw that copy: the picture on show stays up until it's made, so the
    /// page never drops to its plain colour. Taking the picture away still takes it away at once.
    @Test func aPictureStaysUpWhileItsOtherModeIsMade() async throws {
        let (app, _, _, _) = pair()
        try #require(!Theme.isDesktop)
        app.setPreset(.aurora)
        let view = BackdropView(place: .app, frame: CGRect(x: 0, y: 0, width: 100, height: 100), backdrop: app)
        view.overrideUserInterfaceStyle = .light
        view.refresh()
        for _ in 0..<400 where !view.showsPicture { try await Task.sleep(for: .milliseconds(25)) }
        try #require(view.showsPicture)

        // Nothing is made in memory now, so the other mode's copy can't already be there.
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        view.overrideUserInterfaceStyle = .dark
        view.refresh()
        #expect(view.showsPicture, "the old picture stays up while the new one is made")

        app.reset()
        view.refresh()
        #expect(!view.showsPicture)
    }

    /// [soft-card-type] Owner 2026-12-17 (Settings › Personalization & Memory): a SwiftUI grouped page's cards hug its
    /// rows' cell frames by `rim`. The room a footer note takes in the list's section spacing stays outside the cards;
    /// the single-row last card is one row tall plus `rim` at each end; and the first card starts `topGap` under the bar.
    @Test func groupedSubpageCardsHugTheirRowsAndStartUnderTheBar() async throws {
        struct Subpage: View {
            var body: some View {
                List {
                    Group {
                        Section {
                            ForEach(0..<4, id: \.self) { index in
                                HStack { Text("Row \(index)"); Spacer() }
                            }
                        } footer: {
                            InkBotSectionFooter { Text("Saved on the machine. A footer note that wraps to a second line below the card it belongs to.") }
                        }
                        Section {
                            HStack { Text("Star Map"); Spacer() }
                        }
                    }.inkBotMacSettingsRowInsets()
                }
                .inkBotGroupedPage()
                .inkBotSettingsList()
            }
        }
        let previousCards = Backdrop.app.cards
        Backdrop.app.setCards(true)
        defer { Backdrop.app.setCards(previousCards) }
        let host = UIHostingController(rootView: Subpage())
        host.title = String(localized: "Personalization & Memory")
        let nav = PageChrome.navigation(UIViewController())
        nav.navigationBar.prefersLargeTitles = false
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        nav.pushViewController(host, animated: false)
        nav.view.layoutIfNeeded()
        func findList(in view: UIView) -> UICollectionView? {
            if let found = view as? UICollectionView { return found }
            for child in view.subviews { if let found = findList(in: child) { return found } }
            return nil
        }
        let list = try #require(findList(in: nav.view))
        // The plates are placed on the turn after the list is attached, and again as its layout settles.
        var cards: [SoftCardSurface] = []
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(40))
            nav.view.layoutIfNeeded()
            cards = list.subviews.compactMap { $0 as? SoftCardSurface }.filter { !$0.isHidden }.sorted { $0.frame.minY < $1.frame.minY }
            if cards.count == 2 { break }
        }
        let attributes = list.collectionViewLayout.layoutAttributesForElements(in: list.bounds) ?? []
        let cells = attributes.filter { $0.representedElementCategory == .cell }
        let firstRows = cells.filter { $0.indexPath.section == 0 }.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let lastRow = try #require(cells.first { $0.indexPath.section == 1 }?.frame)
        let rim = BackdropPlates.rim
        #expect(cards.count == 2)
        let first = try #require(cards.first), last = try #require(cards.last)
        // The first card hugs the four rows by `rim`, not the note's room under them.
        #expect(abs(first.frame.minY - (firstRows.minY - rim)) < 0.5, "first card top \(first.frame.minY) vs rows \(firstRows.minY)")
        #expect(abs(first.frame.maxY - (firstRows.maxY + rim)) < 0.5, "first card foot \(first.frame.maxY) vs rows \(firstRows.maxY)")
        // The single-row last card is its row plus `rim` at each end.
        #expect(abs(last.frame.minY - (lastRow.minY - rim)) < 0.5, "last card top \(last.frame.minY) vs row \(lastRow.minY)")
        #expect(abs(last.frame.maxY - (lastRow.maxY + rim)) < 0.5, "last card foot \(last.frame.maxY) vs row \(lastRow.maxY)")
        #expect(abs(last.frame.height - (lastRow.height + 2 * rim)) < 0.5, "single-row card is \(last.frame.height) for a \(lastRow.height) row")
        // The first card stands `topGap` under the bar (the bar's foot is `adjustedContentInset.top` less the room `lift` moved the list).
        let bar = list.adjustedContentInset.top - list.contentInset.top
        #expect(abs((first.frame.minY - list.bounds.minY) - bar - BackdropCards.topGap) < 0.75,
                "first card stands \((first.frame.minY - list.bounds.minY) - bar) under the bar")
    }

    /// [soft-card-type] A group's card never fades in or out. A fold adds the card of a group that opens and takes away
    /// the card of the one that closes, and UIKit's own animation for a decoration view it adds or takes away is a fade
    /// of its alpha (its `initialLayoutAttributesForAppearingDecorationElement` comes back with alpha 0): under full
    /// alpha a card's tint, blur or glass draws as a dark grey veil of its shape over the list (owner 2026-12-17, a
    /// folded "Today > 8" opening). So the card is whole from its first frame as it appears, and closing it stays in the
    /// layout at the folded group's size (what `SessionsViewController` does while a group folds), the change taking it
    /// up under the header on the spring: its frame moves, its opacity stays 1.
    @Test func aCardNeverFadesWhenAGroupOpensOrCloses() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var count = 0, folding = false
        let layout = BackdropCardLayout { _, environment in
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.headerMode = .supplementary
            let list = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            BackdropCards.card(list, on: true, header: true, width: environment.container.effectiveContentSize.width)
            if count == 0, !folding { list.decorationItems.removeAll() }
            return list
        }
        let list = UICollectionView(frame: window.bounds, collectionViewLayout: layout)
        list.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        list.register(UICollectionReusableView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
        BackdropCards.register(in: layout)
        window.addSubview(list)
        let source = UICollectionViewDiffableDataSource<String, String>(collectionView: list) { view, path, _ in
            view.dequeueReusableCell(withReuseIdentifier: "cell", for: path)
        }
        source.supplementaryViewProvider = { view, kind, path in
            view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header", for: path)
        }
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        snapshot.appendSections(["today"])
        let reload: () -> Void = { source.apply(snapshot, animatingDifferences: false) }
        reload()
        list.layoutIfNeeded()
        func cards() -> [BackdropCardView] { list.subviews.compactMap { $0 as? BackdropCardView }.filter { !$0.isHidden } }
        func change(_ update: () -> Void) {
            UIView.animate(springDuration: SessionsViewController.unfoldDuration, bounce: 0, options: [.allowUserInteraction]) {
                update()
                list.layoutIfNeeded()
            }
        }
        // A folded group draws no card of its own.
        #expect(cards().isEmpty)
        // Opening: the card arrives whole at its place, never faded.
        count = 8
        snapshot.appendItems((0..<8).map { "row\($0)" })
        change { source.apply(snapshot, animatingDifferences: true) }
        let opened = try #require(cards().first)
        #expect(opened.alpha == 1)
        #expect(opened.layer.animation(forKey: "opacity") == nil, "the opening card was faded in")
        let height = opened.frame.height
        #expect(height > 100)
        // Closing: the card stays in the layout at the folded group's size, whole, its frame taken up on the spring.
        count = 0
        folding = true
        snapshot.deleteItems(snapshot.itemIdentifiers)
        change { source.apply(snapshot, animatingDifferences: true) }
        let closing = try #require(cards().first)
        #expect(closing.alpha == 1)
        #expect(closing.layer.animation(forKey: "opacity") == nil, "the closing card was faded out")
        #expect(closing.frame.height < height)
        #expect((closing.layer.animationKeys() ?? []).contains { $0.hasPrefix("position") || $0.hasPrefix("bounds") },
                "the closing card's frame did not move on the spring")
        // Settled: the folded group draws no card again.
        folding = false
        list.collectionViewLayout.invalidateLayout()
        list.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        list.layoutIfNeeded()
        #expect(cards().isEmpty)
    }

    /// [soft-card-type] A card's own layer takes no implicit animation of its opacity (nor a transform): only its frame
    /// and height move (see `BackdropCardView`).
    @Test func aCardLayerNeverAnimatesItsOpacity() {
        let card = BackdropCardView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        #expect(card.action(for: card.layer, forKey: "opacity") is NSNull)
        #expect(card.action(for: card.layer, forKey: "transform") is NSNull)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        window.addSubview(card)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        UIView.animate(withDuration: 0.3) {
            card.alpha = 0
            card.frame.origin.y += 40
        }
        // Its frame moves on the animation; its opacity does not animate (it is at 0 at once).
        #expect(card.layer.animation(forKey: "opacity") == nil)
        #expect(card.alpha == 0)
        #expect((card.layer.animationKeys() ?? []).contains { $0.hasPrefix("position") || $0.hasPrefix("bounds") })
    }
}