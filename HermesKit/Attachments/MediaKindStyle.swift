#if canImport(UIKit)
import CoreText
import SwiftUI
import UIKit

extension MediaKinds {
    // Presentation only: e.g. zip and gz open the same way but have different colours.
    nonisolated enum IconPalette {
        case red, green, orange, blue

        init(suffix: String) {
            switch suffix {
            case "pdf", "ppt", "pptx", "key": self = .red
            case "xls", "xlsx", "csv": self = .green
            case "zip", "rar", "gzip", "ai": self = .orange
            default: self = .blue
            }
        }

        var stops: (Int, Int) {
            switch self {
            case .red: (0xff875f, 0xff5069)
            case .green: (0x99de6f, 0x5fb84f)
            case .orange: (0xffa24b, 0xed705c)
            case .blue: (0x72d5fd, 0x2a9ef1)
            }
        }
    }

    nonisolated static func iconLabel(_ kind: Kind, fileName: String?) -> String {
        if let fileName {
            let name = fileName.contains("://") ? URL(string: fileName)?.lastPathComponent ?? fileName : fileName
            let suffix = ext(name)
            if !suffix.isEmpty, suffix.utf8.count <= 64,
               suffix.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-_+".unicodeScalars.contains($0) }) {
                return suffix.count > 6 ? String(suffix.prefix(5)) + "…" : suffix
            }
            return "file"
        }
        switch kind {
        case .image: return "img"
        case .video: return "video"
        case .audio: return "audio"
        case .pdf: return "pdf"
        case .word: return "doc"
        case .slides: return "ppt"
        case .table: return "xls"
        case .text: return "txt"
        case .code: return "code"
        case .web: return "html"
        case .archive: return "zip"
        case .app: return "app"
        case .document: return "doc"
        case .folder, .other: return "file"
        }
    }

    // NSCache is thread-safe. Only retain bounded labels, never paths or signed URLs.
    nonisolated(unsafe) private static let iconCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 192
        return cache
    }()

    nonisolated static func icon(_ kind: Kind) -> UIImage? {
        icon(kind, fileName: nil)
    }

    nonisolated static func icon(_ kind: Kind, fileName: String?) -> UIImage? {
        if kind == .folder { return UIImage(systemName: "folder") }
        let label = iconLabel(kind, fileName: fileName)
        // The label uniquely determines the palette; shortened labels never match a special suffix.
        let key = label as NSString
        if let image = iconCache.object(forKey: key) { return image }
        guard let image = drawFileIcon(label) else { return nil }
        iconCache.setObject(image, forKey: key)
        return image
    }

    // Inline Markdown also renders off-main. Use a private, fixed-scale, y-up bitmap.
    nonisolated private static func drawFileIcon(_ label: String) -> UIImage? {
        let (top, bottom) = IconPalette(suffix: label).stops
        func rgb(_ value: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 120, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let fill = CGGradient(colorsSpace: space, colors: [rgb(top), rgb(bottom)] as CFArray, locations: nil)
        else { return nil }
        context.scaleBy(x: 3, y: 3)
        let page = CGRect(x: 0, y: 0, width: 40, height: 40)
        context.addPath(CGPath(roundedRect: page, cornerWidth: 13, cornerHeight: 13, transform: nil))
        context.clip()
        context.move(to: .zero)
        context.addLine(to: CGPoint(x: 0, y: 40))
        context.addArc(tangent1End: CGPoint(x: 28, y: 40), tangent2End: CGPoint(x: 40, y: 28), radius: 3)
        context.addArc(tangent1End: CGPoint(x: 40, y: 28), tangent2End: CGPoint(x: 40, y: 0), radius: 3)
        context.addLine(to: CGPoint(x: 40, y: 0))
        context.closePath()
        context.clip()
        context.drawLinearGradient(fill, start: CGPoint(x: 0, y: 40), end: .zero, options: [])
        context.saveGState()
        context.setBlendMode(.overlay)
        context.setFillColor(gray: 1, alpha: 0.5)
        context.addPath(CGPath(roundedRect: CGRect(x: 28, y: 28, width: 16, height: 16),
                               cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.fillPath()
        context.restoreGState()

        let text = NSAttributedString(string: label, attributes: [
            .font: CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 14, nil),
            .foregroundColor: CGColor(gray: 1, alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        if !bounds.isEmpty {
            let scale = min(1, 34 / bounds.width)
            context.translateBy(x: 20, y: 16)
            context.scaleBy(x: scale, y: scale)
            context.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
            CTLineDraw(line, context)
        }
        guard let bitmap = context.makeImage() else { return nil }
        return UIImage(cgImage: bitmap, scale: 3, orientation: .up).withRenderingMode(.alwaysOriginal)
    }
}

struct MediaKindIcon: View {
    let kind: MediaKinds.Kind
    let fileName: String
    let size: CGFloat

    var body: some View {
        if let icon = MediaKinds.icon(kind, fileName: fileName) {
            Image(uiImage: icon).renderingMode(kind == .folder ? .template : .original)
                .resizable().scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
#endif
