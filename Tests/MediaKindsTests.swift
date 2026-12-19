// The shared extension taxonomy and its rendered artwork.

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

    @Test func paletteDependsOnSuffixNotFamily() {
        let groups: [(MediaKinds.IconPalette, [String])] = [
            (.red, ["pdf", "ppt", "pptx", "key"]), (.green, ["xls", "xlsx", "csv"]),
            (.orange, ["zip", "rar", "gzip", "ai"]), (.blue, ["gz", "ods", "docx", "xyz", "file"])
        ]
        for (expected, suffixes) in groups {
            for suffix in suffixes {
                #expect(MediaKinds.IconPalette(suffix: suffix) == expected)
            }
        }
    }

    @Test func iconLabelsUseTheLastSuffix() {
        #expect(MediaKinds.iconLabel(.word, fileName: "report.DOCX") == "docx")
        #expect(MediaKinds.iconLabel(.archive, fileName: "bundle.tar.GZ") == "gz")
        #expect(MediaKinds.iconLabel(.other, fileName: "https://example.org/a.XYZ?q=.pdf") == "xyz")
        #expect(MediaKinds.iconLabel(.text, fileName: "notes.markdown") == "markd…")
        #expect(MediaKinds.iconLabel(.slides, fileName: nil) == "ppt")
        for name in ["README", ".env", "empty.", "", "dir.pdf/file", "x." + String(repeating: "x", count: 100)] {
            #expect(MediaKinds.iconLabel(.other, fileName: name) == "file")
        }
    }

    @MainActor @Test func fileArtworkIsOriginalAndFoldersStaySymbols() throws {
        for kind in MediaKinds.Kind.allCases where kind != .folder {
            let image = try #require(MediaKinds.icon(kind))
            #expect(image.size == CGSize(width: 40, height: 40))
            #expect(image.renderingMode == .alwaysOriginal)
            #expect(!image.isSymbolImage)
        }
        #expect(MediaKinds.icon(.folder, fileName: "folder.pdf")?.isSymbolImage == true)
    }

    @Test func backgroundRenderingCachesByNormalizedLabel() async throws {
        let first = await Task.detached { MediaKinds.icon(.code, fileName: "a.SWIFT") }.value
        let image = try #require(first)
        let same = MediaKinds.icon(.code, fileName: "b.swift")
        let other = try #require(MediaKinds.icon(.code, fileName: "a.json"))
        #expect(image === same)
        #expect(image.pngData() != other.pngData())
    }

    @MainActor @Test func libraryPrefersPictureThenQuickLookThenFallback() {
        let picture = UIImage(), thumbnail = UIImage()
        var requested = false
        func quickLook() -> UIImage { requested = true; return thumbnail }
        let first = InkBotLibraryMetadata.preview(picture, quickLook: quickLook())
        #expect(first === picture)
        #expect(!requested)
        let second = InkBotLibraryMetadata.preview(nil, quickLook: quickLook())
        #expect(second === thumbnail)
        #expect(requested)
        #expect(InkBotLibraryMetadata.preview(nil, quickLook: nil) == nil)
    }
}