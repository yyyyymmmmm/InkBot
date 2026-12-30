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

    @Test func paperAndFoldMatchEachFileDesign() throws {
        let designs: [(String, Int, Int?)] = [
            ("docx", 0x127ee1, 0x106ac0), ("xlsx", 0x06ae56, 0x06944a), ("pdf", 0xe14948, 0xc03e3e),
            ("zip", 0xe08c34, 0xbf772d), ("xyz", 0xdde1ea, 0xcbcfd8), ("pptx", 0xeb653b, nil),
            ("txt", 0x8293ac, nil), ("png", 0x36a9ab, nil), ("mov", 0x546ed9, nil), ("m4a", 0xe7608c, nil),
            ("key", 0x359de4, nil), ("numbers", 0x52b64f, nil), ("pages", 0xef922b, nil), ("dmg", 0x627b9c, nil),
            ("pkg", 0xb8824e, nil), ("exe", 0x257ace, nil), ("ipa", 0x5969df, nil), ("apk", 0x62aa43, nil),
            ("swift", 0x7656c6, nil), ("md", 0x47566e, nil)
        ]
        for (suffix, paper, fold) in designs {
            let name = "sample." + suffix
            let image = try #require(MediaKinds.icon(MediaKinds.kind(ofName: name), fileName: name))
            let shared = try #require(SharedFileIcon.image(for: name))
            #expect(image === shared)
            let bitmap = try #require(image.cgImage)
            let data = try #require(bitmap.dataProvider?.data)
            let bytes = data as Data
            func pixel(_ x: Int, _ y: Int) -> Int {
                let offset = (y * bitmap.height / 48) * bitmap.bytesPerRow + (x * bitmap.width / 38) * 4
                return (0..<4).reduce(0) { ($0 << 8) | Int(bytes[offset + $1]) }
            }
            #expect(pixel(36, 2) == 0)
            #expect(pixel(5, 5) == (paper << 8 | 255))
            #expect(pixel(5, 42) == pixel(5, 5))
            if let fold {
                #expect(pixel(28, 10) == (fold << 8 | 255))
            } else {
                #expect(pixel(28, 10) < pixel(5, 5))
            }
            if suffix == "zip" {
                #expect(pixel(11, 2) == 0xffffffff)
                #expect(pixel(15, 6) == 0xffffffff)
                #expect(pixel(13, 28) == 0xffffffff)
                #expect(pixel(13, 33) == pixel(5, 5))
            }
            if suffix == "xyz" { #expect(pixel(19, 34) == 0x7989aaff) }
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
            #expect(image.size == CGSize(width: 38, height: 48))
            #expect(image.scale >= 6)
            #expect(image.renderingMode == .alwaysOriginal)
            #expect(!image.isSymbolImage)
        }
        #expect(MediaKinds.icon(.folder, fileName: "folder.pdf")?.isSymbolImage == true)
    }

    @Test func backgroundRenderingCachesByArtworkNotFileName() async throws {
        let first = await Task.detached { MediaKinds.icon(.code, fileName: "a.SWIFT") }.value
        let image = try #require(first)
        #expect(image === MediaKinds.icon(.code, fileName: "b.json"))
        #expect(image === MediaKinds.icon(.code, fileName: "source"))
        #expect(image === MediaKinds.icon(.web, fileName: "page.html"))
        let markdown = try #require(MediaKinds.icon(.text, fileName: "notes.markdown"))
        #expect(markdown === MediaKinds.icon(.text, fileName: "sample.mdx"))
        #expect(markdown === MediaKinds.icon(.other, fileName: "https://example.org/file.MD?q=.pdf"))
        #expect(markdown.pngData() != MediaKinds.icon(.text)?.pngData())
        #expect(MediaKinds.icon(.archive) === MediaKinds.icon(.archive, fileName: "bundle.tar.GZ"))
        #expect(MediaKinds.icon(.app, fileName: "setup.msi") === MediaKinds.icon(.app, fileName: "setup.exe"))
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