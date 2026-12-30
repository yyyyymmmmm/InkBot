#if canImport(UIKit)
import UIKit

/// Presentation only: the app and share extension use the same artwork, not a file-opening policy.
nonisolated enum SharedFileIcon {
    nonisolated enum Artwork: Int, CaseIterable {
        case word, excel, pdf, archive, unknown, slides, text, image, video, audio
        case keynote, numbers, pages, dmg, pkg, exe, ipa, apk, code, markdown

        fileprivate static func resolve(_ name: String, fallback: Artwork) -> Artwork {
            let component = name.contains("://") ? URL(string: name)?.lastPathComponent ?? name : name
            switch (component as NSString).pathExtension.lowercased() {
            case "doc", "docx", "docm", "rtf", "odt": return .word
            case "csv", "tsv", "xls", "xlsx", "xlsm", "xlsb", "ods": return .excel
            case "pdf": return .pdf
            case "zip", "tar", "gz", "gzip", "tgz", "7z", "rar", "bz2", "xz": return .archive
            case "ppt", "pptx", "pptm", "odp": return .slides
            case "txt", "text", "log", "ini", "env", "conf", "cfg": return .text
            case "png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "heif", "tif", "tiff": return .image
            case "mp4", "mov", "m4v", "webm", "mkv", "avi", "3gp": return .video
            case "mp3", "m4a", "wav", "ogg", "opus", "flac", "aac", "aiff", "caf", "m2a": return .audio
            case "key": return .keynote
            case "numbers": return .numbers
            case "pages": return .pages
            case "dmg": return .dmg
            case "app", "pkg": return .pkg
            case "exe", "msi": return .exe
            case "ipa": return .ipa
            case "apk": return .apk
            case "swift", "py", "js", "ts", "jsx", "tsx", "json", "jsonl", "yaml", "yml", "toml", "xml",
                 "css", "scss", "c", "h", "m", "mm", "cpp", "cxx", "hpp", "java", "kt", "kts", "go", "rs",
                 "rb", "php", "sh", "bash", "zsh", "sql", "pl", "lua", "vue", "html", "htm": return .code
            case "md", "markdown", "mdx": return .markdown
            default: return fallback
            }
        }

        var colors: (paper: Int, fold: Int?) {
            switch self {
            case .word: (0x127ee1, 0x106ac0)
            case .excel: (0x06ae56, 0x06944a)
            case .pdf: (0xe14948, 0xc03e3e)
            case .archive: (0xe08c34, 0xbf772d)
            case .unknown: (0xdde1ea, 0xcbcfd8)
            case .slides: (0xeb653b, nil)
            case .text: (0x8293ac, nil)
            case .image: (0x36a9ab, nil)
            case .video: (0x546ed9, nil)
            case .audio: (0xe7608c, nil)
            case .keynote: (0x359de4, nil)
            case .numbers: (0x52b64f, nil)
            case .pages: (0xef922b, nil)
            case .dmg: (0x627b9c, nil)
            case .pkg: (0xb8824e, nil)
            case .exe: (0x257ace, nil)
            case .ipa: (0x5969df, nil)
            case .apk: (0x62aa43, nil)
            case .code: (0x7656c6, nil)
            case .markdown: (0x47566e, nil)
            }
        }
    }

    // NSCache is thread-safe. Keys are limited to the artwork variants, never filenames.
    nonisolated(unsafe) private static let iconCache: NSCache<NSNumber, UIImage> = {
        let cache = NSCache<NSNumber, UIImage>()
        cache.countLimit = Artwork.allCases.count
        return cache
    }()

    private static let insertionLock = NSLock()

    nonisolated static func image(for name: String) -> UIImage? {
        image(for: name, fallback: .unknown)
    }

    nonisolated static func image(for name: String, fallback: Artwork) -> UIImage? {
        let artwork = Artwork.resolve(name, fallback: fallback)
        let key = NSNumber(value: artwork.rawValue)
        if let image = iconCache.object(forKey: key) { return image }
        guard let image = drawFileIcon(artwork) else { return nil }
        // Concurrent first draws share the winning image without locking during drawing.
        return insertionLock.withLock {
            if let cached = iconCache.object(forKey: key) { return cached }
            iconCache.setObject(image, forKey: key)
            return image
        }
    }

    // Private y-down bitmap for off-main Markdown and 76 × 96 pt previews at 3x.
    nonisolated private static func drawFileIcon(_ artwork: Artwork) -> UIImage? {
        let scale = 6
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 38 * scale, height: 48 * scale, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(48 * scale))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        func rgb(_ value: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        func line(_ start: (CGFloat, CGFloat), _ points: (CGFloat, CGFloat)...) {
            ctx.move(to: CGPoint(x: start.0, y: start.1))
            for (x, y) in points { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        func quad(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            ctx.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
        }
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            ctx.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        func to(_ x: CGFloat, _ y: CGFloat) { ctx.addLine(to: CGPoint(x: x, y: y)) }
        func stroke(_ width: CGFloat = 2.2) {
            ctx.setLineWidth(width)
            ctx.strokePath()
        }

        let colors = artwork.colors
        ctx.setFillColor(rgb(colors.paper))
        line((3.5, 0), (24, 0))
        quad(25, 0, 26, 1)
        to(37, 12)
        quad(38, 13, 38, 14)
        to(38, 44.5)
        quad(38, 48, 34.5, 48)
        to(3.5, 48)
        quad(0, 48, 0, 44.5)
        to(0, 3.5)
        quad(0, 0, 3.5, 0)
        ctx.fillPath()
        ctx.setFillColor(colors.fold.map(rgb) ?? CGColor(gray: 0, alpha: 37.0 / 255))
        line((25, 0.25), (37.75, 13), (27, 13))
        quad(25, 13, 25, 11)
        ctx.fillPath()

        ctx.setFillColor(rgb(0xffffff))
        ctx.setStrokeColor(rgb(0xffffff))
        switch artwork {
        case .word:
            line((10.8, 23), (14, 23), (16.1, 31.3), (18, 23), (20, 23), (22, 31.3), (24, 23),
                 (27.2, 23), (23.6, 35.6), (20.7, 35.6), (19, 28.5), (17.1, 35.6), (14.2, 35.6))
            ctx.fillPath()
        case .excel:
            line((13.4, 23), (17, 23), (19.1, 26.9), (21.4, 23), (24.7, 23), (21, 29), (24.9, 35.6),
                 (21.3, 35.6), (19, 31.4), (16.6, 35.6), (13, 35.6), (17.1, 29.1))
            ctx.fillPath()
        case .pdf:
            line((8.3, 24.9), (11.8, 24.9))
            curve(16.1, 24.9, 16.1, 30.4, 11.8, 30.4)
            to(9.9, 30.4); to(9.9, 33.4); to(8.3, 33.4)
            line((10, 26.4), (10, 28.9), (11.7, 28.9))
            curve(13.7, 28.9, 13.7, 26.4, 11.7, 26.4)
            line((16.1, 24.9), (19, 24.9))
            curve(24.8, 24.9, 24.8, 33.4, 19, 33.4)
            to(16.1, 33.4)
            line((17.9, 26.4), (17.9, 31.9), (19, 31.9))
            curve(22.4, 31.9, 22.4, 26.4, 19, 26.4)
            line((24.6, 24.9), (30.2, 24.9), (30.2, 26.5), (26.4, 26.5), (26.4, 28.4),
                 (29.7, 28.4), (29.7, 30), (26.4, 30), (26.4, 33.4), (24.6, 33.4))
            ctx.fillPath(using: .evenOdd)
        case .archive:
            for i in 0..<6 {
                ctx.fill(CGRect(x: 9 + 4 * (i % 2), y: i * 4, width: 4, height: 4))
            }
            line((11, 26), (15, 26))
            quad(17, 26, 17, 28); to(17, 35)
            quad(17, 37, 15, 37); to(11, 37)
            quad(9, 37, 9, 35); to(9, 28)
            quad(9, 26, 11, 26)
            ctx.addRect(CGRect(x: 11, y: 31, width: 4, height: 4))
            ctx.fillPath(using: .evenOdd)
        case .unknown:
            ctx.setFillColor(rgb(0x7989aa))
            ctx.move(to: CGPoint(x: 15, y: 26.3))
            quad(15.2, 22.5, 19.4, 22.5)
            curve(23.8, 22.5, 25, 26.6, 21.9, 29.3)
            quad(20.1, 30.7, 20.2, 32.1)
            to(17.6, 32.1)
            quad(17.3, 30.1, 19.3, 28.1)
            curve(21.9, 25.8, 19.6, 24, 18.3, 25.1)
            quad(17.7, 25.5, 17.7, 26.3)
            ctx.fillPath()
            ctx.fillEllipse(in: CGRect(x: 17.55, y: 32.95, width: 2.9, height: 2.9))
        case .slides:
            line((14.5, 22.7), (19.9, 22.7))
            curve(26.5, 22.7, 26.5, 31.4, 19.9, 31.4)
            to(17.5, 31.4); to(17.5, 35.7); to(14.5, 35.7)
            line((17.5, 25.2), (17.5, 28.9), (19.8, 28.9))
            curve(22.6, 28.9, 22.6, 25.2, 19.8, 25.2)
            ctx.fillPath(using: .evenOdd)
        case .text:
            line((11, 22), (27, 22))
            line((11, 27), (27, 27))
            line((11, 32), (22, 32))
            stroke()
        case .image:
            ctx.addRect(CGRect(x: 10, y: 21, width: 18, height: 14))
            line((11, 33), (16, 28), (19, 31), (23, 26), (28, 32))
            line((15, 25), (15.4, 25))
            stroke(1.8)
        case .video:
            ctx.addRect(CGRect(x: 9, y: 21, width: 20, height: 15))
            line((10, 24), (28, 24))
            line((10, 33), (28, 33))
            for x: CGFloat in [14, 19, 24] {
                line((x, 21), (x, 24))
                line((x, 33), (x, 36))
            }
            stroke(1.5)
            line((17, 25.5), (22, 28.5), (17, 31.5))
            ctx.fillPath()
        case .audio:
            // Each note head is the long, clockwise arc of a 3.7 × 3.2 radius ellipse.
            func noteHead(_ x: CGFloat, _ y: CGFloat) {
                let arc = CGMutablePath()
                let transform = CGAffineTransform(translationX: x, y: y).scaledBy(x: 3.7, y: 3.2)
                arc.addArc(center: .zero, radius: 1, startAngle: 0.048708, endAngle: -1.094745,
                           clockwise: false, transform: transform)
                ctx.addPath(arc)
                ctx.closePath()
            }
            line((15, 21), (27, 18), (27, 31), (25, 28), (25, 22), (17, 24), (17, 33), (15, 30))
            noteHead(23.304388, 30.844196)
            noteHead(13.304388, 32.844196)
            ctx.fillPath()
        case .keynote:
            line((9, 20), (29, 20))
            line((11, 20), (11, 31), (27, 31), (27, 20))
            line((19, 31), (19, 36))
            line((15, 36), (23, 36))
            line((15, 27), (18, 24), (20, 26), (23, 23))
            stroke(1.9)
        case .numbers:
            ctx.fill(CGRect(x: 10, y: 28, width: 4, height: 7))
            ctx.fill(CGRect(x: 17, y: 24, width: 4, height: 11))
            ctx.fill(CGRect(x: 24, y: 19, width: 4, height: 16))
        case .pages:
            line((11, 33), (13, 28), (24, 17), (27, 20), (16, 31))
            ctx.closePath()
            line((22, 19), (25, 22))
            line((11, 36), (27, 36))
            stroke(2)
        case .dmg:
            line((9, 30), (12, 21), (26, 21), (29, 30), (29, 35), (9, 35))
            ctx.closePath()
            line((9, 30), (29, 30))
            line((25, 32.5), (25.4, 32.5))
            stroke(1.8)
        case .pkg:
            line((19, 18), (28, 23), (28, 33), (19, 38), (10, 33), (10, 23))
            ctx.closePath()
            line((10, 23), (19, 28), (28, 23))
            line((19, 28), (19, 38))
            line((15, 20), (24, 25), (24, 29))
            stroke(1.8)
        case .exe:
            ctx.addRect(CGRect(x: 9, y: 20, width: 20, height: 15))
            line((10, 24), (28, 24))
            line((13, 28), (15, 30), (13, 32))
            line((19, 32), (23, 32))
            stroke(1.8)
        case .ipa:
            line((15, 19), (23, 19))
            quad(25, 19, 25, 21); to(25, 36)
            quad(25, 38, 23, 38); to(15, 38)
            quad(13, 38, 13, 36); to(13, 21)
            quad(13, 19, 15, 19)
            ctx.closePath()
            line((18, 35), (20, 35))
            line((19, 23), (19, 31))
            line((16, 28), (19, 31), (22, 28))
            stroke(1.8)
        case .apk:
            ctx.addArc(center: CGPoint(x: 19, y: 29), radius: 8, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
            ctx.closePath()
            line((15, 23), (13, 19))
            line((23, 23), (25, 19))
            line((16, 26), (16.1, 26))
            line((22, 26), (22.1, 26))
            line((12, 33), (26, 33))
            stroke(2)
        case .code:
            line((13, 23), (7, 29), (13, 35))
            line((25, 23), (31, 29), (25, 35))
            line((21, 21), (17, 37))
            stroke()
        case .markdown:
            line((8, 34), (8, 23), (13, 29), (18, 23), (18, 34))
            line((26, 23), (26, 34))
            line((22, 30), (26, 34), (30, 30))
            stroke(2.4)
        }
        guard let bitmap = ctx.makeImage() else { return nil }
        return UIImage(cgImage: bitmap, scale: CGFloat(scale), orientation: .up).withRenderingMode(.alwaysOriginal)
    }
}
#endif
