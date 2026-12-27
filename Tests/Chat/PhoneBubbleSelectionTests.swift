#if !targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import InkBot

@Suite("Inline message selection")
@MainActor
struct PhoneBubbleSelectionTests {
    private func hit(_ text: NSAttributedString, token: String) throws -> NSRange? {
        let layout = TextKitLayout(text, width: 280)
        let ns = text.string as NSString
        let range = ns.range(of: token)
        let glyph = try #require(layout.rects(for: range).first)
        return PhoneBubbleSelection.word(in: layout, at: CGPoint(x: glyph.midX, y: glyph.midY))
    }

    @Test func wordHitsFollowDrawnUTF16Offsets() throws {
        let words = NSAttributedString(string: "👩🏽‍💻 orange 苹果", attributes: [.font: ChatStyle.make(category: .large).body])
        let english = try #require(try hit(words, token: "orange"))
        #expect(SelectionText.plain(words, range: english) == "orange")
        let chinese = try #require(try hit(words, token: "苹"))
        #expect(SelectionText.plain(words, range: chinese).contains("苹"))
        let emoji = try #require(try hit(words, token: "👩🏽‍💻"))
        #expect(SelectionText.plain(words, range: emoji) == "👩🏽‍💻")
    }

    @Test func blankSpaceLinksAndInlineCodeNeverStartSelection() throws {
        let text = NSMutableAttributedString(string: "open snippet", attributes: [.font: ChatStyle.make(category: .large).body])
        text.addAttribute(.chatLink, value: "https://example.com", range: NSRange(location: 0, length: 4))
        text.addAttribute(.chatCopy, value: "snippet", range: NSRange(location: 5, length: 7))
        #expect(try hit(text, token: "open") == nil)
        #expect(try hit(text, token: "snippet") == nil)
        let plain = TextKitLayout(NSAttributedString(string: "short"), width: 280)
        #expect(PhoneBubbleSelection.word(in: plain, at: CGPoint(x: 260, y: 4)) == nil)
    }

    @Test func streamingPreservesOnlyUnchangedWords() {
        let old = NSAttributedString(string: "one two")
        let selection = NSRange(location: 4, length: 3)
        #expect(PhoneBubbleSelection.retains(selection, from: old, to: NSAttributedString(string: "one two three")))
        #expect(!PhoneBubbleSelection.retains(selection, from: old, to: NSAttributedString(string: "one six")))
        #expect(!PhoneBubbleSelection.retains(selection, from: old, to: NSAttributedString(string: "one")))
        #expect(!PhoneBubbleSelection.retains(NSRange(location: NSNotFound, length: 0), from: old, to: old))
    }

    @Test func incomingAndOutgoingTextAreSelectableButCodeCardsAreNot() throws {
        for mine in [false, true] {
            let message = ChatMessage(id: "sample", role: mine ? .user : .assistant,
                                      parts: [.text("A **sample** answer.")], timestamp: Date())
            let row = try #require(ChatRowBuilder.build(.init(messages: [message], isRunning: false, botName: "Ivy",
                                                             expanded: [], scope: "demo")).first { $0.isBubble })
            let layout = TextLayout.layout(row, width: 402, style: ChatStyle.make(category: .large))
            let cell = ChatBubbleCell(style: .default, reuseIdentifier: nil)
            cell.configure(row, layout: layout)
            let block = try #require(cell.blockViewsOnShow.first)
            let target = try #require(block.phoneSelection())
            #expect(target.text.string.contains("sample"))
            #expect(!cell.selectBubbleText(), "Detached cells cannot present an edit menu")
            block.isHidden = true
            #expect(block.phoneSelection() == nil)
        }
        let code = NSAttributedString(string: "echo")
        let frame = CGRect(x: 0, y: 0, width: 140, height: 50)
        let view = BlockView()
        view.configure(PlacedBlock(block: .code(label: nil, code: "echo", text: code, lineCount: 1), frame: frame,
                                   textFrame: frame, contentWidth: 140, contentHeight: 50, layoutWidth: 140,
                                   pieces: [TextPiece(text: code, frame: frame)], codeOpen: nil), mine: false)
        #expect(view.phoneSelection() == nil)
    }
}
#endif
