import Testing
import UIKit
@testable import InkBot

@MainActor struct InkGlyphTests {
    @Test func smallAndBoldShapesHaveDistinctSilhouettes() throws {
        for size: CGFloat in [17, 24] {
            for bold in [true, false] {
                var seen = Set<Data>()
                let render = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
                for mark in InkMark.allCases {
                    let image = render.image { renderer in
                        let c = renderer.cgContext
                        c.scaleBy(x: size / 24, y: size / 24)
                        mark.draw(in: c, bold: bold, small: size < 19)
                    }
                    let data = try #require(image.pngData())
                    #expect(seen.insert(data).inserted, "Duplicate drawing for \(mark)")
                }
            }
        }
    }

    @Test func unknownActionsKeepTheSystemFallback() throws {
        #expect(InkGlyph.image("chevron.backward", size: 22) == nil)
        #expect(InkGlyph.barImage("chevron.backward")?.isSymbolImage == true)
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        #expect(InkMark("paperplane.fill") == InkMark("paperplane"))
        #expect(InkMark("pin.fill") != InkMark("pin"))
    }

    @Test func primaryBarActionsShareOneTemplateCanvas() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        for symbol in ["line.3.horizontal", "plus", "ellipsis", "line.3.horizontal.decrease",
                       "line.3.horizontal.decrease.circle.fill", "list.bullet", "rectangle.grid.2x2", "checkmark.circle"] {
            let glyph = try #require(InkGlyph.barImage(symbol))
            #expect(glyph.renderingMode == .alwaysTemplate)
            #expect(glyph.size == CGSize(width: 24, height: 24))
            #expect(glyph === InkGlyph.image(symbol, size: 24))
        }
    }

    @Test func explicitNavigationCancelsOnlyPendingRestoration() {
        let tabs = MainTabController(services: TabRecordingServices()) { _ in UIViewController() }
        let chat = RememberedChat(origin: .sessions, profile: "demo", storedId: "demo-result", botChat: false)
        tabs.launchChatWatch = .awaiting(chat, until: .distantFuture)
        tabs.cancelPendingChatRestore()
        #expect(tabs.launchChatWatch == nil)
        tabs.launchChatWatch = .starting(until: .distantFuture)
        tabs.cancelPendingChatRestore()
        #expect(tabs.launchChatWatch == nil)
        tabs.launchChatWatch = .verifying(chat, screen: WeakBox(tabs as UIViewController), until: .distantFuture)
        tabs.cancelPendingChatRestore()
        #expect(tabs.launchChatWatch != nil)
    }
}
