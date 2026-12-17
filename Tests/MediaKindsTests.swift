// [file-kinds] The shared file-family taxonomy: every extension the app lists lands in exactly one family, the
// families cover InkBot's and oneday-app's tables together, and each kind has one glyph, color and badge word used by
// chat attachments, the resource library and the Files lists.

import Testing
import UIKit
@testable import InkBot

struct MediaKindsTests {
    private func ext(of kind: MediaKinds.Kind) -> Set<String> {
        switch kind {
        case .image: return MediaKinds.imageExtensions
        case .video: return MediaKinds.videoExtensions
        case .audio: return MediaKinds.audioExtensions
        case .pdf: return ["pdf"]
        case .word: return MediaKinds.wordExtensions
        case .slides: return MediaKinds.slidesExtensions
        case .table: return MediaKinds.tableExtensions
        case .code: return MediaKinds.codeExtensions
        case .web: return MediaKinds.webExtensions
        case .text: return MediaKinds.textExtensions
        case .archive: return MediaKinds.archiveExtensions
        case .app: return MediaKinds.appExtensions
        case .document: return MediaKinds.documentExtensions
        case .folder, .other: return []
        }
    }

    @Test func everyListedExtensionHasExactlyOneFamily() {
        var seen: [String: MediaKinds.Kind] = [:]
        for kind in MediaKinds.Kind.allCases {
            for e in ext(of: kind) {
                #expect(seen[e] == nil, "\(e) is in both \(String(describing: seen[e])) and \(kind)")
                seen[e] = kind
            }
        }
        #expect(Set(seen.keys) == MediaKinds.allExtensions)
        #expect(seen.count == 110, "union of InkBot's old table and oneday-app's families")
    }

    @Test func familiesMatchTheExpectedExtensions() {
        let kind = { (name: String) in MediaKinds.kind(ofName: name) }
        #expect(kind("report.docx") == .word)
        #expect(kind("slides.pptx") == .slides)
        #expect(kind("budget.xlsx") == .table)
        #expect(kind("budget.csv") == .table)
        #expect(kind("notes.rtf") == .word)
        #expect(kind("book.epub") == .document)
        #expect(kind("installer.ipa") == .app)
        #expect(kind("package.dmg") == .app)
        #expect(kind("page.html") == .web)
        #expect(kind("main.swift") == .code)
        #expect(kind("config.yaml") == .code)
        #expect(kind("readme.md") == .text)
        #expect(kind("photo.heic") == .image)
        #expect(kind("clip.webm") == .video)
        #expect(kind("sound.opus") == .audio)
        #expect(kind("bundle.tar.gz") == .archive)
        #expect(kind("paper.pdf") == .pdf)
        #expect(kind("mystery.xyz") == .other)
        #expect(kind("noextension") == .other)
    }

    @Test func everyKindHasOneGlyphColorAndBadgeWord() {
        let glyphs = MediaKinds.Kind.allCases.map { MediaKinds.glyph($0) }
        #expect(Set(glyphs).count == MediaKinds.Kind.allCases.count)
        #expect(glyphs.allSatisfy { !$0.isEmpty })
        let colors = MediaKinds.Kind.allCases.map { MediaKinds.color($0) }
        #expect(colors.allSatisfy { $0.cgColor.alpha == 1 })
        let tags = MediaKinds.Kind.allCases.map { MediaKinds.badgeWord(fileName: "file", kind: $0) }
        #expect(tags.allSatisfy { !$0.isEmpty && $0.count <= 4 })
    }

    @Test func badgeWordKeepsShortRealExtensions() {
        #expect(MediaKinds.badgeWord(fileName: "report.docx", kind: .word) == "DOCX")
        #expect(MediaKinds.badgeWord(fileName: "photo.jpeg", kind: .image) == "JPEG")
        // A long extension falls back to the family's word instead of squeezing the badge.
        #expect(MediaKinds.badgeWord(fileName: "doc.pages", kind: .word) == "DOC")
        #expect(MediaKinds.badgeWord(fileName: "noextension", kind: .pdf) == "PDF")
    }
}
