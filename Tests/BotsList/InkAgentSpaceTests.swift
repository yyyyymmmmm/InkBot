#if targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import InkBot

@MainActor
struct InkAgentSpaceTests {
    @Test func activityUsesTintableTopicsAndOriginalFileArtwork() throws {
        for topic in InkSpaceTopic.allCases {
            let row = InkSpaceItem(section: "", title: "Demo", icon: topic.icon, topic: topic, id: "activity.chat.0") {}
            #expect(row.activityGlyph?.renderingMode == .alwaysTemplate)
        }
        let file = InkSpaceItem(section: "", title: "Demo", icon: "doc.text", fileName: "demo.pdf", id: "activity.file") {}
        #expect(file.activityGlyph == nil)
        let paper = try #require(file.fileImage)
        #expect(paper.size == CGSize(width: 38, height: 48))
        #expect(paper.renderingMode == .alwaysOriginal)
        let browser = InkSpaceItem(section: "", title: "Demo", icon: "doc.text", fileName: "demo.pdf", id: "file.0") {}
        #expect(browser.activityGlyph == nil)
        #expect(browser.fileImage?.pngData() == paper.pngData())
        let poster = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 12)).image { _ in }
        let clip = InkSpaceItem(section: "", title: "Demo", icon: "doc.text", fileName: "demo.mp4",
                                thumbnail: { poster }, id: "activity.file") {}
        #expect(clip.fileImage?.size == poster.size)
    }

    @Test func expandedAvatarLeavesRoomForActivityWithoutShrinkingControls() throws {
        let page = InkAgentSpaceController()
        page.view.frame = CGRect(x: 0, y: 0, width: 360, height: 720)
        page.viewDidLayoutSubviews()
        let controls = page.view.subviews.flatMap { $0.subviews }
        let photo = try #require(controls.first { $0.accessibilityIdentifier == "inkbot.space.photo" })
        let name = try #require(controls.first { $0.accessibilityIdentifier == "inkbot.space.name" })
        #expect((44...76).contains(photo.bounds.width))
        #expect(photo.frame.maxY <= name.frame.minY)
        #expect(name.bounds.height >= 44)
        #expect(name.frame.minY <= page.view.safeAreaInsets.top + 84)
    }

    @Test func inspectorCoversUnderlyingContentWithTheWorkspaceColor() throws {
        let page = InkAgentSpaceController()
        page.loadViewIfNeeded()
        let banner = try #require(page.view.subviews.first { $0.subviews.contains { $0.accessibilityIdentifier == "inkbot.space.photo" } })
        for style in [UIUserInterfaceStyle.light, .dark] {
            for glass in [false, true] {
                let traits = UITraitCollection { traits in
                    traits.userInterfaceStyle = style
                    traits[MacGlassCanvasTrait.self] = glass
                }
                let base = glass && MacGlassShell.isTransparencyEnabled ? MacGlassShell.canvasBaseColor : InkBotPalette.page
                for layer in [page.view!, page.tableView, banner] {
                    let color = try #require(layer.backgroundColor?.resolvedColor(with: traits))
                    #expect(color == base.resolvedColor(with: traits))
                    #expect(color.cgColor.alpha == 1)
                }
            }
        }
    }
}
#endif