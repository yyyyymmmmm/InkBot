import UIKit

/// InkBot's space artwork. A topic keeps its silhouette across tabs. Untagged
/// chats share the speech mark and have a stable colour independent of row order.
@MainActor
struct InkSpaceArt: Hashable {
    private enum Glyph: String {
        case web, report, terminal, chat, calendar, mail, folder, map, notes, idea, tasks, book, chart, photo
        case person, heart, layers, create, current, waiting, failed, working, retry
    }

    private enum Ink: UInt32 {
        case blue = 0x3278fa, violet = 0x7559ee, jade = 0x0fae94, orange = 0xe87843, pink = 0xd95a9a
        case cyan = 0x138fae, green = 0x24a16e, amber = 0xdc8b19, iris = 0x5263d9, coral = 0xe44957
    }

    private let glyph: Glyph
    private let ink: Ink

    init(topic: InkSpaceTopic?, icon: String, key: String?) {
        let choice: (Glyph, Ink)
        // A row needing attention must retain its action even if a topic is known.
        switch icon {
        case "questionmark.bubble": choice = (.waiting, .amber)
        case "exclamationmark.triangle": choice = (.failed, .coral)
        case "waveform": choice = (.working, .cyan)
        case "checkmark": choice = (.current, .blue)
        case "plus": choice = (.create, .blue)
        case "arrow.clockwise": choice = (.retry, .orange)
        default:
            switch topic {
            case .web: choice = (.web, .blue)
            case .document: choice = (.report, .violet)
            case .code: choice = (.terminal, .jade)
            case .calendar: choice = (.calendar, .violet)
            case .mail: choice = (.mail, .amber)
            case .archive: choice = (.folder, .green)
            case .route: choice = (.map, .jade)
            case .notes: choice = (.notes, .iris)
            case .idea: choice = (.idea, .orange)
            case .checklist: choice = (.tasks, .orange)
            case .reading: choice = (.book, .cyan)
            case .chart: choice = (.chart, .green)
            case .image: choice = (.photo, .pink)
            case .conversation:
                let colours: [Ink] = [.orange, .blue, .pink, .jade, .iris, .violet, .cyan, .green]
                let index = Int(Head.nameHash(key ?? "")) % colours.count
                choice = (.chat, colours[index])
            case nil:
                switch icon {
                case "InkSpacePerson": choice = (.person, .blue)
                case "InkSpacePhoto": choice = (.photo, .jade)
                case "InkSpaceHeart": choice = (.heart, .pink)
                case "InkSpaceLayers": choice = (.layers, .violet)
                case "doc.text": choice = (.report, .violet)
                case "folder": choice = (.folder, .green)
                default: choice = (.chat, .orange)
                }
            }
        }
        glyph = choice.0
        ink = choice.1
    }

    // Cache only drawing variants. No session key, title or preview is retained.
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 96
        return cache
    }()

    func image(in traits: UITraitCollection) -> UIImage {
        let dark = traits.userInterfaceStyle == .dark
        let high = traits.accessibilityContrast == .high
        let scale = traits.displayScale
        let id = "\(glyph.rawValue)-\(ink.rawValue)-\(dark)-\(high)-\(scale)" as NSString
        if let image = Self.cache.object(forKey: id) { return image }
        let format = UIGraphicsImageRendererFormat()
        if scale > 0 { format.scale = scale }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36), format: format).image { renderer in
            UIColor(hex: ink.rawValue, alpha: dark ? 0.18 : 0.10).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 36, height: 36), cornerRadius: 12).fill()
            let context = renderer.cgContext
            // The prototype's 24-unit grid occupies the central 26 pt of the tile.
            context.translateBy(x: 5, y: 5)
            context.scaleBy(x: 26.0 / 24.0, y: 26.0 / 24.0)
            draw(context, dark: dark, high: high)
        }.withRenderingMode(.alwaysOriginal)
        Self.cache.setObject(image, forKey: id)
        return image
    }

    private func draw(_ c: CGContext, dark: Bool, high: Bool) {
        let white = UIColor(white: 1, alpha: 1)
        func tone(_ offset: CGFloat) -> UIColor {
            let rgb = ink.rawValue
            func channel(_ value: UInt32) -> CGFloat {
                let x = CGFloat(value & 255) / 255
                return offset > 0 ? x + (1 - x) * offset : x * (1 + offset)
            }
            return UIColor(red: channel(rgb >> 16), green: channel(rgb >> 8), blue: channel(rgb), alpha: 1)
        }
        let main = tone(dark ? (high ? 0.24 : 0.12) : (high ? -0.24 : 0))
        let deep = tone(dark ? -0.18 : -0.32)
        let soft = tone(0.56)
        let gold = UIColor(hex: 0xffd15b)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: UIColor) {
            color.setFill()
            UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r).fill()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: UIColor) {
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        func trace(_ points: [(CGFloat, CGFloat)]) {
            c.beginPath()
            for (index, p) in points.enumerated() {
                let point = CGPoint(x: p.0, y: p.1)
                if index == 0 { c.move(to: point) } else { c.addLine(to: point) }
            }
        }
        func shape(_ color: UIColor, _ points: (CGFloat, CGFloat)...) {
            trace(points)
            c.setFillColor(color.cgColor)
            c.fillPath()
        }
        func line(_ color: UIColor, _ width: CGFloat, _ points: (CGFloat, CGFloat)...) {
            trace(points)
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(width)
            c.strokePath()
        }
        switch glyph {
        case .web:
            dot(12, 12, 9.5, main)
            line(white, 1.4, (2.5, 12), (21.5, 12))
            c.strokeEllipse(in: CGRect(x: 8, y: 2.5, width: 8, height: 19))
            let lens = UIColor(hex: 0x0d9ea1)
            line(lens, 2, (20, 19), (23, 22))
            dot(18.6, 17.6, 4.6, white)
            dot(18.6, 17.6, 3.4, lens)
        case .report:
            c.saveGState()
            trace([(4, 2), (14, 2), (20, 8), (20, 22), (4, 22)])
            c.clip()
            box(4, 2, 16, 20, 2, main)
            shape(soft, (14, 2), (20, 8), (14, 8))
            c.restoreGState()
            line(white, 2, (8, 17), (8, 13))
            line(white, 2, (12, 17), (12, 9))
            line(white, 2, (16, 17), (16, 11))
        case .terminal:
            box(1.5, 3.5, 21, 17, 4, main)
            box(1.5, 3.5, 21, 5.5, 2, deep)
            dot(5.5, 6.2, 1, gold)
            line(white, 1.7, (6, 12), (8.5, 14.5), (6, 17))
            line(white, 1.7, (11, 17), (16, 17))
        case .chat, .waiting:
            box(2, 3, 20, 16, 8, main)
            shape(main, (5, 15), (4, 22), (13, 18))
            if glyph == .waiting {
                c.move(to: CGPoint(x: 9.5, y: 8.5))
                c.addCurve(to: CGPoint(x: 14.5, y: 9), control1: CGPoint(x: 10, y: 5.6), control2: CGPoint(x: 14.5, y: 6))
                c.addCurve(to: CGPoint(x: 12, y: 12.5), control1: CGPoint(x: 14.5, y: 11), control2: CGPoint(x: 12, y: 11))
                c.setStrokeColor(white.cgColor)
                c.setLineWidth(1.8)
                c.strokePath()
                dot(12, 15.5, 1, white)
            } else {
                line(white, 1.8, (8, 10), (16, 10))
                line(white, 1.8, (8, 14), (13, 14))
            }
        case .calendar:
            box(2, 4, 20, 18, 4, main)
            box(2, 4, 20, 6, 3, deep)
            for x: CGFloat in [7, 17] { line(soft, 2.4, (x, 2), (x, 6)) }
            line(white, 2, (8, 15), (11, 17.5), (16, 12.5))
        case .mail:
            box(1.5, 4, 21, 16, 3, main)
            shape(deep, (1.5, 7), (12, 16), (22.5, 7), (12, 5))
            line(white, 1.7, (3, 6.5), (12, 13), (21, 6.5))
        case .folder:
            box(2, 4, 10, 9, 2, deep)
            box(2, 6, 20, 14, 3, deep)
            box(4, 8, 16, 9, 1, white)
            box(2, 10, 20, 11, 3, main)
            line(white, 1.6, (10, 14), (14, 14))
        case .map:
            shape(main, (2, 6), (9, 3), (9, 18), (2, 21))
            shape(soft, (9, 3), (15, 6), (15, 21), (9, 18))
            shape(deep, (15, 6), (22, 3), (22, 18), (15, 21))
            line(white, 1.7, (5, 14), (9, 10), (14, 14), (19, 9))
            dot(19, 9, 2.4, gold)
        case .notes:
            box(4, 2, 16, 20, 3, main)
            box(4, 2, 4, 20, 2, deep)
            for y: CGFloat in [7, 12, 17] { line(soft, 1.8, (3, y), (6, y)) }
            line(white, 1.6, (11, 8), (17, 8))
            line(white, 1.6, (11, 12), (15, 12))
        case .idea:
            dot(12, 9, 7.5, main)
            box(8, 13, 8, 5, 2, main)
            line(white, 1.7, (9, 9), (12, 12), (15, 9))
            line(white, 1.7, (12, 12), (12, 16))
            line(deep, 2.4, (10, 20.5), (14, 20.5))
        case .tasks:
            for y: CGFloat in [7, 16.5] {
                box(1, y - 4, 8, 8, 2, y < 10 ? main : soft)
                line(white, 1.5, (3, y), (4.5, y + 1.5), (7, y - 1.5))
                line(deep, 2.4, (13, y), (21, y))
            }
        case .book:
            box(1.5, 6, 21, 15, 2, deep)
            shape(soft, (3, 3), (11, 5), (11, 19), (3, 17))
            shape(main, (13, 5), (21, 3), (21, 17), (13, 19))
            shape(gold, (16, 4), (19, 3.5), (19, 11), (17.5, 10), (16, 11))
        case .chart:
            box(2, 11, 5, 10, 2, soft)
            box(9.5, 6, 5, 15, 2, main)
            box(17, 2, 5, 19, 2, deep)
        case .photo:
            box(2, 3, 20, 18, 4, main)
            dot(16.5, 8, 2.2, gold)
            shape(white, (4, 17), (10, 10), (16, 18), (5, 18))
            shape(soft, (11, 18), (17, 12), (20, 16), (20, 18))
        case .person:
            dot(12, 7, 5, main)
            box(2.5, 13.5, 19, 8, 4, deep)
        case .heart:
            dot(8, 9, 6, main)
            dot(16, 9, 6, main)
            shape(main, (4, 13), (20, 13), (12, 21))
            line(white, 1.6, (5, 11), (9, 11), (11, 8), (13, 14), (15, 11), (19, 11))
        case .layers:
            for (y, color) in [(16, deep), (11, main), (6, soft)] {
                let h = CGFloat(y)
                shape(color, (1, h), (12, h - 5), (23, h), (12, h + 5))
            }
        case .create, .current, .retry:
            dot(12, 12, 10, main)
            if glyph == .create {
                line(white, 2, (7, 12), (17, 12))
                line(white, 2, (12, 7), (12, 17))
            } else if glyph == .current {
                line(white, 2, (7, 12), (11, 16), (17, 9))
            } else {
                c.addArc(center: CGPoint(x: 12, y: 12), radius: 5, startAngle: .pi / 4, endAngle: .pi * 1.87, clockwise: false)
                c.setStrokeColor(white.cgColor)
                c.setLineWidth(1.8)
                c.strokePath()
                shape(white, (13, 11), (18, 11), (18, 6))
            }
        case .failed:
            shape(main, (12, 2), (23, 21), (1, 21))
            line(white, 2, (12, 9), (12, 14))
            dot(12, 17.5, 1.1, white)
        case .working:
            for (index, h) in [4, 10, 17, 9, 5].enumerated() {
                let x = CGFloat(index) * 4.5 + 3
                let half = CGFloat(h) / 2
                line(index.isMultiple(of: 2) ? main : deep, 2.5, (x, 12 - half), (x, 12 + half))
            }
        }
    }
}
