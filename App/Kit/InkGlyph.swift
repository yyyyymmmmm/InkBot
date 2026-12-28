import SwiftUI
import UIKit

/// Original button silhouettes on the same 24-unit grid as InkTabArt. The
/// taper, split tail and open corners come from the swift in the app mark.
/// Only opt in at action surfaces. Status symbols, OS controls and unfamiliar
/// actions keep their system artwork and platform behavior.
@MainActor enum InkGlyph {
    private static let cache = NSCache<NSString, UIImage>()

    /// Navigation actions share the drawing's native 24 pt canvas. Inline controls can opt into a smaller size.
    nonisolated static let barSize: CGFloat = 24

    static func barImage(_ symbol: String, size: CGFloat = barSize) -> UIImage? {
        image(symbol, size: size) ?? UIImage(systemName: symbol)
    }

    static func image(_ symbol: String, size: CGFloat) -> UIImage? {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return nil }
        return render(symbol, size: size)
    }

    /// Only chat controls opt into the shared artwork on Mac. Keep platform
    /// symbols on the iPad and everywhere else in the desktop app.
    static func chatImage(_ symbol: String, size: CGFloat) -> UIImage? {
        guard DeviceWord.isMac || UIDevice.current.userInterfaceIdiom == .phone else { return nil }
        return render(symbol, size: size)
    }

    private static func render(_ symbol: String, size: CGFloat) -> UIImage? {
        guard let mark = InkMark(symbol), size.isFinite, size > 0, size <= 128 else { return nil }
        let traits = UITraitCollection.current
        let bold = traits.accessibilityContrast == .high || InkBotAccessibility.boldText
        let key = "\(mark.rawValue):\(size):\(traits.displayScale):\(bold)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let format = UIGraphicsImageRendererFormat.preferred()
        if traits.displayScale > 0 { format.scale = traits.displayScale }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let result = renderer.image { value in
            let c = value.cgContext
            c.scaleBy(x: size / 24, y: size / 24)
            mark.draw(in: c, bold: bold, small: size < 19)
        }.withRenderingMode(.alwaysTemplate)
        cache.countLimit = 180
        cache.setObject(result, forKey: key)
        return result
    }
}

struct InkActionIcon: View {
    let symbol: String
    let size: CGFloat

    init(_ symbol: String, size: CGFloat) {
        self.symbol = symbol
        self.size = size
    }

    var body: some View {
        if let image = InkGlyph.image(symbol, size: size) {
            Image(uiImage: image).renderingMode(.template)
        } else {
            Image(systemName: symbol)
        }
    }
}

nonisolated enum InkMark: String, CaseIterable {
    case sidebar, search, options, compose, add, mic, audio, send, down, copy, share, edit, remove
    case folder, photo, camera, magic, settings, close, done, star, pin, pinned, refresh, bolt, list, archive
    case filter, filtering, tools, inbox, external, sort, speaker, sliders, document, chat, chats, select
    case usage, screen, abilities, gauge, terminal, grid, layers, link, clock, server, download, upload

    case palette, globe, bell, key, info

    init?(_ symbol: String) {
        switch symbol {
        case "line.3.horizontal", "sidebar.left", "sidebar.leading": self = .sidebar
        case "magnifyingglass": self = .search
        case "ellipsis": self = .options
        case "square.and.pencil", "square.and.pencil.circle": self = .compose
        case "plus", "plus.circle": self = .add
        case "mic", "mic.fill": self = .mic
        case "waveform": self = .audio
        case "paperplane.fill", "paperplane": self = .send
        case "arrow.down": self = .down
        case "doc.on.doc": self = .copy
        case "square.and.arrow.up": self = .share
        case "pencil": self = .edit
        case "trash": self = .remove
        case "folder", "folder.fill": self = .folder
        case "photo", "photo.on.rectangle": self = .photo
        case "camera": self = .camera
        case "sparkles": self = .magic
        case "gearshape", "gear": self = .settings
        case "xmark": self = .close
        case "checkmark": self = .done
        case "star": self = .star
        case "pin": self = .pin
        case "pin.fill": self = .pinned
        case "arrow.clockwise": self = .refresh
        case "bolt": self = .bolt
        case "list.bullet", "list.dash": self = .list
        case "archivebox": self = .archive
        case "filter", "line.3.horizontal.decrease", "line.3.horizontal.decrease.circle": self = .filter
        case "line.3.horizontal.decrease.circle.fill": self = .filtering
        case "square.grid.2x2": self = .tools
        case "tray", "inbox": self = .inbox
        case "arrow.up.right": self = .external
        case "arrow.up.arrow.down": self = .sort
        case "speaker.wave.2", "speaker.wave.2.fill": self = .speaker
        case "slider.horizontal.3": self = .sliders
        case "doc", "doc.text": self = .document
        case "bubble.left": self = .chat
        case "bubble.left.and.text.bubble.right", "bubble.left.and.bubble.right": self = .chats
        case "checkmark.circle": self = .select
        case "chart.bar", "chart.bar.xaxis": self = .usage
        case "desktopcomputer", "display": self = .screen
        case "puzzlepiece.extension", "square.grid.2x2.fill": self = .abilities
        case "gauge.with.dots.needle.50percent": self = .gauge
        case "terminal", "terminal.fill": self = .terminal
        case "square.grid.3x3", "rectangle.grid.2x2": self = .grid
        case "square.stack.3d.up": self = .layers
        case "link": self = .link
        case "clock": self = .clock
        case "server.rack": self = .server
        case "arrow.down.to.line", "arrow.down.circle": self = .download
        case "arrow.up.to.line": self = .upload
        case "paintpalette", "paintpalette.fill": self = .palette
        case "globe": self = .globe
        case "bell.badge", "bell.badge.fill", "bell": self = .bell
        case "key", "key.fill": self = .key
        case "info.circle", "info.circle.fill": self = .info
        default: return nil
        }
    }

    func draw(in c: CGContext, bold: Bool, small: Bool) {
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setFillColor(gray: 0, alpha: 1)
        c.setStrokeColor(gray: 0, alpha: 1)
        let weight: CGFloat = (bold ? 2.18 : 1.9) + (small ? 0.14 : 0)
        func line(_ path: String) {
            c.addPath(SVGPathData.path(path))
            c.setLineWidth(weight)
            c.strokePath()
        }
        func ink(_ path: String) {
            c.addPath(SVGPathData.path(path))
            c.drawPath(using: .eoFill)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            c.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
        }
        func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            c.setLineWidth(weight)
            c.strokeEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) {
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                             cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.setLineWidth(weight)
            c.strokePath()
        }
        switch self {
        case .sidebar:
            // Two staggered strokes and a short split vane.
            line("M3 5.6 H20.8 M3 12 H13 M3 18.4 H10")
            ink("M12.6 19 Q14 12.5 22 10.1 Q20.7 15.1 17.1 16 L18.6 14.1 Z M14.6 19.1 Q18.2 16.4 20.7 16.6 Q18 19.1 14.6 19.1Z")
        case .search:
            ring(10, 10, 7.25)
            ink("M14 16.1 L16.2 14.1 Q22.8 19 22 21.1 Q21 23.8 14 16.1Z")
            if !small { line("M6.6 10 Q6.9 7.7 9 6.9") }
        case .options:
            dot(4.4, 12.3, 2.08)
            dot(11.8, 12.3, 2.08)
            ink("M17.6 13.9 C15.5 10.6 20.2 10 22.3 8.7 C22.2 12.9 19.5 16.3 17.6 13.9Z")
        case .compose:
            line("M12 3.4 H8 Q3 3.4 3 8.4 V16 Q3 21 8 21 H15.8 Q20.8 21 20.8 16 V12.6")
            ink("M7 17 Q9.6 6.3 22.6 1.7 Q21.7 9 14.6 12.2 L17.7 8 Z M9.5 17 Q12.8 13.8 17.3 13 Q15.5 16.5 9.5 17Z")
        case .add:
            line("M3 12 H21 M12 3 V21")
            ink("M15.5 8.6 Q16 4.2 20.2 3.5 Q19.7 7.9 15.5 8.6Z")
        case .mic:
            box(8, 2, 8, 13, 4)
            line("M4.2 10.7 C4.2 21.3 19.8 21.3 19.8 10.7 M12 18.8 V22")
            ink("M10.5 10.7 Q10.4 7 13.5 6.1 Q13.6 9.5 10.5 10.7Z")
        case .audio:
            line("M2.7 10 V14 M7 6.2 V17 M11.3 3 V21 M15.6 9 V17.8 M20 11.2 V14")
            ink("M14.6 7 Q15.7 2.9 21.9 2.5 Q19.4 7.1 14.6 7Z")
        case .send:
            ink("M1.2 10.8 Q11.1 5 22.2 1.7 Q21.4 10.3 15.1 22.5 L10.6 14.7 L18.9 5.4 L8.2 12.7 Z M8.7 15.3 L10.7 18.6 L7.3 21.5Z")
        case .down:
            line("M12 3 V20.7 M4.6 13.5 L12 21 L19.4 13.5")
            ink("M14.5 9 Q14.7 4.1 19.5 3.4 Q18.8 7.8 14.5 9Z")
        case .copy:
            line("M4.5 15.5 Q2.4 15 2.4 12 V6 Q2.4 2.3 6.2 2.3 H12.5 Q14.9 2.3 15.8 4.2")
            line("M13 7 H10.8 Q7 7 7 10.8 V17.8 Q7 21.5 10.8 21.5 H17.5 Q21.5 21.5 21.5 17.6 V13")
            ink("M14.5 14.1 Q14.5 7.4 21.8 6.6 Q20.5 12.8 14.5 14.1Z")
        case .share:
            line("M5.7 9.7 Q3.1 10.1 3.1 13.2 V17 Q3.1 21.3 7.4 21.3 H16.6 Q21 21.3 21 17 V13 Q21 10.8 18.9 10")
            line("M12 14.3 V2.3 M6.9 7.3 L12 2.3 L17.1 7.3")
        case .edit:
            line("M3 21 L5.1 14 L16.9 2.9 Q18.5 1.6 20.4 3.5 Q22.4 5.5 20.8 7.1 L10 18.7 Z M13.9 6 L17.7 9.9")
            ink("M13 21 Q18 17.8 22 18.2 Q19.3 21.5 13 21Z")
        case .remove:
            line("M2.8 6 H21.2 M8.1 5.8 L9.6 2.9 H14.5 L16 5.8 M5 9 L6.1 18.6 Q6.5 21.4 9.5 21.4 H14.6 Q17.8 21.4 18 18.6 L19.1 9 M10 10.9 L10.5 17 M14 10.9 L13.5 17")
        case .folder:
            line("M2.1 9 V7.4 Q2.1 4 5.4 4 H9.5 L12.1 6.8 H18.2 Q22 6.8 22 10.4 V16 Q22 20.3 17.7 20.3 H6.3 Q2.1 20.3 2.1 16 Z M2.3 10.6 H12")
            ink("M12.4 17.8 Q13.3 12.6 19.5 11.4 Q18 16.2 12.4 17.8Z")
        case .photo:
            box(2.3, 3, 19.4, 18, 4.5)
            line("M3.1 17 L8.3 11.3 L12 15 L16.8 9.7 L21.3 14")
            dot(8.2, 7.7, 1.55)
        case .camera:
            line("M5 7 L7.1 6.9 L9 4 H15 L17.1 7 H18.6 Q22 7 22 10.5 V16 Q22 20.5 17.5 20.5 H6.5 Q2 20.5 2 16 V10.5 Q2 7 5 7 Z")
            ring(12, 13.3, 4)
            dot(18.5, 10.1, 0.95)
        case .magic:
            ink("M10.6 3 Q10.6 11.4 19 12.7 Q11 13.7 9 22.1 Q8.8 14.1 1.3 12.6 Q9 11.5 10.6 3Z M15.1 8.8 Q15.5 3.2 22.1 1.6 Q21.3 6.8 15.1 8.8Z")
            dot(19.3, 18.3, 1.6)
        case .settings:
            line("M10.2 2.2 H13.8 L14.9 4.7 L16.8 5.5 L19.2 4.6 L21.6 8.5 L20.1 10.4 V13.6 L21.6 15.6 L19.2 19.4 L16.8 18.6 L14.9 19.4 L13.8 21.8 H10.2 L9.1 19.4 L7.2 18.6 L4.8 19.4 L2.4 15.6 L3.9 13.6 V10.4 L2.4 8.5 L4.8 4.6 L7.2 5.5 L9.1 4.7 Z")
            ink("M8.4 15.5 Q8.4 9.6 15.8 8.1 Q15 14.4 8.4 15.5Z")
        case .close: line("M5 5 L19 19 M5 19 L19 5")
        case .done: line("M3 12 L9.5 18.8 L21.5 5")
        case .star: line("M12 2 L15.3 8.3 L22 9.4 L17.2 14.4 L18.3 21.5 L12 18 L5.7 21.5 L6.8 14.4 L2 9.4 L8.7 8.3Z")
        case .pin, .pinned:
            let outline = "M10.1 5.1 L15.2 2.5 L21.5 8.8 L18.9 13.9 L16.9 12.8 L13.5 17.9 L6.2 10.6 L11.3 7.2Z"
            if self == .pinned { ink(outline) }
            line(outline)
            line("M9.6 14.4 L2.8 21.2")
        case .refresh:
            line("M20.5 10 Q19.1 3.1 11.8 3.1 C0.4 3.1 0.4 20.9 11.8 20.9 Q18.4 20.9 20.7 14.8 M20.6 4.1 V10.1 H14.6")
            ink("M8.5 15.5 Q9.2 10.5 14.4 9.5 Q13.8 14.3 8.5 15.5Z")
        case .bolt:
            line("M14.4 2 L3.8 13.2 H10.7 L9.4 22 L20.3 10.5 H13Z")
        case .list:
            line("M9 5 H21 M9 12 H21 M9 19 H16")
            for y: CGFloat in [5,12,19] { dot(4,y,1.45) }
        case .archive:
            box(2, 3, 20, 5.5, 2)
            line("M4 9 V16 Q4 21 9 21 H15 Q20 21 20 16 V9 M9.1 12.6 H14.9")
        case .filter:
            line("M2.6 5.6 H21.4 M5.9 12 H17.5 M9 18.4 H12.4")
            ink("M15 20.4 Q15 16.2 20.4 15.1 Q19.4 19.4 15 20.4Z")
        case .filtering:
            dot(12,12,11)
            c.setBlendMode(.clear)
            line("M5.6 7.6 H18.4 M8 12 H16 M10.6 16.4 H13.4")
        case .tools:
            box(2.3, 3.4, 7.2, 7, 2.2)
            box(2.3, 14.1, 7.2, 7.1, 2.2)
            box(13.6, 14.1, 7.2, 7.1, 2.2)
            ink("M12.2 11.1 Q12.3 3.2 22 1.9 Q21.1 9.6 12.2 11.1Z")
        case .inbox:
            line("M2 12.3 L5.3 5.9 Q6.4 3.9 9 3.9 H13.1 M21.9 12.3 L20.5 9.4 M2 12.3 H7.3 C8.2 18 15.8 18 16.7 12.3 H22 V16 Q22 20.5 17.5 20.5 H6.5 Q2 20.5 2 16Z")
            ink("M11.5 11 Q12.8 3.5 21.6 2 Q19.8 8.5 11.5 11Z")
        case .external: line("M4.3 19.9 L19.6 4.6 M7 4.6 H19.6 V17")
        case .sort: line("M6.7 20.7 V3.3 L2 8 M6.7 3.3 L11.4 8 M17.3 3.3 V20.7 L12.6 16 M17.3 20.7 L22 16")
        case .speaker:
            line("M2 9 H5.9 L11.4 4 V20 L5.9 15 H2Z M15.5 8.5 Q18.6 12 15.5 15.5 M18.9 5.1 Q25 12 18.9 18.9")
        case .sliders:
            line("M2.5 6 H6 M11.2 6 H21.5 M2.5 12 H14 M19 12 H21.5 M2.5 18 H7.8 M13 18 H21.5")
            ring(8.5,6,2.1)
            ring(16.5,12,2.1)
            ring(10.4,18,2.1)
        case .document:
            line("M13.5 2.5 H8.6 Q4.2 2.5 4.2 6.9 V17 Q4.2 21.5 8.7 21.5 H15.5 Q20 21.5 20 17 V9 L13.5 2.5 V6 Q13.5 9 16.5 9 H20 M8.3 13 H15.5 M8.3 17 H12")
        case .chat:
            line("M4.3 15.4 C-0.6 7.8 6.4 1 14.7 2.9 C25 5.4 23.8 19 12 19 H9 L2.7 21.6 Z")
            ink("M8 15 Q9.3 7.8 17.3 6.7 Q16.3 12.9 8 15Z")
        case .chats:
            line("M3.8 12.2 C-2 1.5 17 0.5 16.5 8.6 C16.3 13.4 11.1 15.9 7.1 14.8 L2.6 16.8 Z M10 18 Q11.9 20.4 16.6 19.5 L21.4 21.2 L20.3 17.5 Q23.8 12.9 20.1 9.8")
        case .select:
            ring(12,12,9.5)
            line("M7.6 12 L10.8 15.1 L16.5 8.7")
        case .usage:
            line("M3 5 V16 Q3 21 8 21 H21 M8 15.9 V12.2 M12.7 15.9 V9 M17.4 15.9 V11.4")
            ink("M14.8 8.6 Q15.6 2.6 22.4 1.6 Q21.9 7.2 14.8 8.6Z")
        case .screen:
            box(1.9,3.6,20.2,13.7,4)
            line("M12 17.5 V21 M7.7 21 H16.3")
            ink("M10.5 15.2 L8.5 7 L16.4 9.8 L12.5 11.3Z")
        case .abilities:
            line("M10.3 6.5 V4.3 Q10.3 2 8 2 Q5.7 2 5.7 4.3 V6.5 H2.4 V18 Q2.4 21.5 6 21.5 H17.6 Q21.1 21.5 21.1 18 V15.4 H18.4 Q15.7 15.4 15.7 12.8 Q15.7 10.2 18.4 10.2 H21.1 V6.5 Z")
        case .gauge:
            line("M4 18 C-3 1 27 1 20 18 Z M12 14 L16.7 8.6")
            dot(12,14,1.75)
        case .terminal:
            box(2,3.5,20,17,4)
            line("M6.4 8.7 L10 12 L6.4 15.3 M12.7 15.4 H17.5")
        case .grid:
            for x: CGFloat in [2.5,13.5] {
                box(x,3.3,8,6.7,2.1)
                box(x,14,8,6.7,2.1)
            }
        case .layers:
            line("M2.2 8 L12 2.6 L21.8 8 L12 13.4 Z M2.2 12.5 L12 17.9 L21.8 12.5 M2.2 17 L12 22 L21.8 17")
        case .link:
            line("M13.8 14.9 C20.1 8 9.5 4.8 6.6 10 L3.8 13 C-1 18 6.1 24.3 10.1 20.5 L12 18.6 M10.2 9.1 C4 15.4 14.3 19.1 17.6 14 L20.3 11 C24.5 6.1 18.2 0.4 14.1 3.5 L12 5.5")
        case .clock:
            ring(12,12,9.6)
            line("M12 6 V12 L16.2 14.7")
        case .server:
            box(2.2,3.5,19.6,7,2.4)
            box(2.2,13.5,19.6,7,2.4)
            dot(6.4,7,1.1)
            dot(6.4,17,1.1)
        case .palette:
            line("M21.5 10.6 C20.7 0 4.4 -0.5 2.5 10.7 C1.3 18 7.5 22.6 12.6 21.6 Q15 21.3 13.9 18.7 C11.5 13 22 17 21.5 10.6Z")
            dot(7,10.6,1.35)
            dot(11.7,7.1,1.45)
            dot(16.6,9.8,1.35)
        case .globe:
            ring(12,12,9.65)
            line("M2.6 12 H21.4 M12 2.5 C6.2 5.7 6.2 18.3 12 21.5 C17.8 18.3 17.8 5.7 12 2.5Z")
        case .bell:
            line("M13.3 4.4 C6 2.8 5 9.8 5 12.5 L3.1 16.1 Q2.2 18 5.1 18 H18.9 Q21.8 18 20.9 16.1 L19 12.5 V10.3 M9.8 21 Q12 22.7 14.2 21")
            ink("M15.5 8.9 Q15.5 3.4 21.7 1.8 Q21.2 7.4 15.5 8.9Z")
        case .key:
            line("M10 10 C8.7 0.8 21.6 -0.4 21.6 8.2 C21.6 12 18 15.2 14 13.7 L11.2 16.5 H8.4 V19 H5.8 V21.2 H2.5 V17.5Z")
            dot(16.9,7.4,1.55)
        case .info:
            ring(12,12,9.6)
            line("M10.5 11.1 H12.3 V16.8 H13.9")
            dot(12,7.2,1.35)
        case .download: line("M12 2.6 V15.8 M6.7 10.7 L12 15.8 L17.3 10.7 M4 20.4 H20")
        case .upload: line("M12 16 V3 M6.7 8.3 L12 3 L17.3 8.3 M4 20.4 H20")
        }
    }
}
