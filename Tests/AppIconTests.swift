import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
@testable import HermesHQNative

struct AppIconTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let catalog = repo.appending(path: "App/Resources/Assets.xcassets")

    @Test func installedNamesAndPreviewOrder() {
        let alternatives = ["InkDot", "WingBot", "Glow", "InkSwift", "StarMatrix", "PixelBird", "PaperKite", "FeatherTrail", "BlueSwift", "PenNib", "Tides", "Letter", "Orbit", "NightFlight"]
        #expect(AppIconChoice.all.count == 15)
        #expect(AppIconChoice.inkBot.themeID == "chatWing")
        #expect(AppIconChoice.all.map(\.id) == ["AppIcon"] + alternatives.map { "AppIcon-" + $0 })
        #expect(AppIconChoice.all.map(\.thumbnail) == ["IconThumb-Default"] + alternatives.map { "IconThumb-" + $0 })
        #expect(AppIconChoice.choice(named: nil) == .inkBot)
        #expect(AppIconChoice.choice(named: "AppIcon-Retired") == .inkBot)
        #expect(AppIconChoice.inkBot.alternateName == nil)
        #expect(AppIconChoice.inkBot.preview == "AppIcon-Preview")
        for choice in AppIconChoice.all {
            #expect(AppIconChoice.choice(named: choice.alternateName) == choice)
            #expect(AppIconChoice.worn(named: choice.alternateName).choice == choice)
        }
    }

    @Test func previousPaletteMapsToPreviewOnly() {
        let oldName = "AppIcon-DuskPurple"
        let preview = AppIconChoice.choice(named: oldName)
        #expect(preview == .inkBot)
        #expect(AppIconChoice.choice(named: "AppIcon-Terracotta") == .inkBot)
        #expect(preview.alternateName != oldName)
    }

    @Test func onlySupportedIconSetsAreInstalled() throws {
        let entries = try FileManager.default.contentsOfDirectory(atPath: Self.catalog.path)
        let sets = Set(entries.filter { $0.hasSuffix(".appiconset") })
        let thumbs = Set(entries.filter { $0.hasPrefix("IconThumb-") && $0.hasSuffix(".imageset") })
        #expect(sets == Set(AppIconChoice.all.map { $0.id + ".appiconset" }))
        #expect(thumbs == Set(AppIconChoice.all.map { $0.thumbnail + ".imageset" }))
    }

    @Test(arguments: AppIconChoice.all)
    func eachChoiceHasArtwork(_ choice: AppIconChoice) throws {
        for (folder, side) in [(choice.id + ".appiconset", 1024), (choice.thumbnail + ".imageset", 504)] {
            let directory = Self.catalog.appending(path: folder)
            let data = try Data(contentsOf: directory.appending(path: "Contents.json"))
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let entries = try #require(json["images"] as? [[String: Any]])
            let names = entries.compactMap { $0["filename"] as? String }
            let dark = entries.first { entry in
                (entry["appearances"] as? [[String: String]])?.contains { $0["value"] == "dark" } == true
            }
            #expect(dark?["filename"] as? String != nil)
            #expect(names.count == (side == 1024 ? 3 : 2))
            for name in names {
                let image = try #require(CGImageSourceCreateWithURL(directory.appending(path: name) as CFURL, nil))
                let info = try #require(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
                #expect(info[kCGImagePropertyPixelWidth] as? Int == side)
                #expect(info[kCGImagePropertyPixelHeight] as? Int == side)
            }
        }
    }

    #if !targetEnvironment(macCatalyst)
    @Test func buildCarriesEveryAlternate() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = icons["CFBundleAlternateIcons"] as? [String: Any] ?? [:]
        #expect(Set(alternates.keys) == Set(AppIconChoice.all.compactMap { $0.alternateName }))
        let primary = icons["CFBundlePrimaryIcon"] as? [String: Any]
        #expect(primary?["CFBundleIconName"] as? String == AppIconChoice.primary)
    }
    #endif

    @Test func defaultIconIsLocked() throws {
        let data = try Data(contentsOf: Self.repo.appending(path: "scripts/default-app-icon.lock"))
        let lock = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(lock["icon"] as? String == AppIconChoice.inkBot.title)
        let files = try #require(lock["files"] as? [String: String])
        for folder in ["AppIcon.appiconset", "AppIcon-Preview.imageset", "LaunchIcon.imageset"] {
            let names = try FileManager.default.contentsOfDirectory(atPath: Self.catalog.appending(path: folder).path)
            let pngs = names.filter { $0.hasSuffix(".png") }
            #expect(!pngs.isEmpty)
            for name in pngs { #expect(files["App/Resources/Assets.xcassets/\(folder)/\(name)"] != nil) }
        }
        for (path, expected) in files {
            let contents = try Data(contentsOf: Self.repo.appending(path: path))
            let actual = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
            #expect(actual == expected, "Unexpected change to \(path)")
        }
    }

    @Test func liftedCardFitsAndReceivesTapsAcrossWindowSizes() {
        for size in [CGSize(width: 320, height: 420), CGSize(width: 390, height: 720),
                     CGSize(width: 768, height: 350), CGSize(width: 1024, height: 800)] {
            let fan = IconFan(width: size.width, height: size.height)
            #expect(fan.size <= 168)
            for index in AppIconChoice.all.indices {
                let progress = Double(index)
                let card = fan.placement(index: index, progress: progress)
                #expect(card.center.x == size.width / 2)
                #expect(card.center.y > fan.size * card.scale / 2)
                #expect(card.center.y + fan.size * card.scale / 2 < fan.canvasHeight)
                #expect(fan.hit(at: card.center, progress: progress) == index)
                let neighbor = index == 0 ? 1 : index - 1
                let next = fan.placement(index: neighbor, progress: progress)
                #expect(next.center.y > card.center.y)
                #expect(fan.hit(at: next.center, progress: progress) == neighbor)
                #expect(fan.placement(index: neighbor, progress: progress, reduced: true).angle == 0)
            }
        }
    }

    @Test func projectedDragSnapsAndBoundsStayWithinTheFifteenChoices() {
        let fan = IconFan(width: 390, height: 720)
        #expect(IconFan.rubberBand(-100) > -1.6)
        #expect(IconFan.rubberBand(100) < IconFan.last + 1.6)
        #expect(IconFan.rubberBand(2.5) == 2.5)
        #expect(fan.target(progress: 2, predictedExtra: -CGFloat(fan.stepWidth)) == 3)
        #expect(fan.target(progress: 2, predictedExtra: CGFloat(fan.stepWidth)) == 1)
        #expect(fan.target(progress: 2, predictedExtra: -10000) == AppIconChoice.all.count - 1)
        #expect(fan.target(progress: 2, predictedExtra: 10000) == 0)
    }
}
