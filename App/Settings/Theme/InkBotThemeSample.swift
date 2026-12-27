import SwiftUI

/// The picker owns the selection and paging gestures. A sample only reads its own palette,
/// so the neighbouring pages keep their colours while a swipe is in progress.
struct InkBotThemeSample: View {
    let id: String
    let miniature: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var theme: InkBotTheme? { InkBotTheme.byID[id] }
    private var radius: CGFloat { CGFloat(theme?.corners ?? ThemeState.defaultBubbleCorners) }
    private var palette: InkBotTonePalette { .mode(dark: scheme == .dark, skinID: id) }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = proxy.size.width
            let coverHeight = height * (miniature ? 0.46 : 0.54)
            VStack(spacing: 0) {
                artwork
                    .frame(width: width, height: coverHeight)
                    .clipped()
                    .mask {
                        if miniature {
                            Rectangle()
                        } else {
                            LinearGradient(stops: [.init(color: .black, location: 0.4),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    }
                if miniature { thumbnail }
            }
            .frame(width: width, height: height, alignment: .top)
            .background(Color(uiColor: palette.seeds.background.uiColor))
            .overlay(alignment: .bottom) {
                if !miniature { conversation(height: height) }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var artwork: some View {
        if let theme {
            Image(theme.cover)
                .resizable()
                .scaledToFill()
                .saturation(scheme == .dark ? 0.87 : 1)
                .opacity(scheme == .dark ? 0.58 : 1)
        } else {
            feather
        }
    }

    /// The original blue theme has no bundled landscape. Keep its mark and waves
    /// in the theme colours, using the same 360 × 160 drawing for both scales.
    private var feather: some View {
        let accent = Color(uiColor: palette.seeds.primary.uiColor)
        return Canvas { context, size in
            let scale = min(size.width / 360, size.height / 160)
            guard scale > 0 else { return }
            context.translateBy(x: (size.width - scale * 360) / 2, y: (size.height - scale * 160) / 2)
            context.scaleBy(x: scale, y: scale)
            for i in 0..<2 {
                let left = -size.width / scale
                let right = 360 - left
                let y: CGFloat = i == 0 ? 95 : 130
                var wave = Path()
                wave.move(to: CGPoint(x: left, y: y))
                wave.addLine(to: CGPoint(x: 0, y: y))
                wave.addCurve(to: CGPoint(x: 360, y: y - 40),
                              control1: CGPoint(x: 110, y: y - 60),
                              control2: CGPoint(x: 115, y: y + 112))
                wave.addLine(to: CGPoint(x: right, y: y - 40))
                wave.addLine(to: CGPoint(x: right, y: 160))
                wave.addLine(to: CGPoint(x: left, y: 160))
                wave.closeSubpath()
                context.fill(wave, with: .color(accent.opacity(i == 0 ? 0.09 : 0.13)))
            }
            var mark = Path()
            mark.move(to: CGPoint(x: 138, y: 106))
            mark.addCurve(to: CGPoint(x: 222, y: 27), control1: CGPoint(x: 160, y: 53), control2: CGPoint(x: 197, y: 65))
            mark.addQuadCurve(to: CGPoint(x: 149, y: 105), control: CGPoint(x: 214, y: 101))
            mark.addQuadCurve(to: CGPoint(x: 198, y: 64), control: CGPoint(x: 181, y: 87))
            mark.addQuadCurve(to: CGPoint(x: 138, y: 106), control: CGPoint(x: 168, y: 89))
            mark.move(to: CGPoint(x: 158, y: 110))
            mark.addQuadCurve(to: CGPoint(x: 202, y: 95), control: CGPoint(x: 186, y: 104))
            mark.addQuadCurve(to: CGPoint(x: 158, y: 110), control: CGPoint(x: 182, y: 114))
            context.fill(mark, with: .color(accent))
        }
        .background(Color(uiColor: palette.seeds.secondary.uiColor))
    }

    private var thumbnail: some View {
        let seeds = palette.seeds
        let corner = radius * 0.41
        return Canvas { context, size in
            let w = size.width, h = size.height
            let ink = Color(uiColor: seeds.foreground.uiColor)
            func bubble(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: RGBA) {
                let box = CGRect(x: x * w, y: y * h, width: width * w, height: height * h)
                let path = Path(roundedRect: box, cornerRadius: corner, style: .continuous)
                context.fill(path, with: .color(Color(uiColor: fill.uiColor)))
                context.stroke(path, with: .color(ink.opacity(0.08)), lineWidth: 0.6)
            }
            func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, opacity: Double) {
                let box = CGRect(x: x * w, y: y * h, width: width * w, height: 0.047 * h)
                context.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(ink.opacity(opacity)))
            }
            bubble(0.07, 0.13, 0.61, 0.33, seeds.card)
            line(0.124, 0.21, 0.50, opacity: 0.74)
            line(0.124, 0.33, 0.32, opacity: 0.4)
            bubble(0.51, 0.56, 0.42, 0.21, seeds.userBubble ?? seeds.card)
            line(0.564, 0.64, 0.31, opacity: 0.74)
        }
    }

    private func conversation(height: CGFloat) -> some View {
        let compact = height < 196
        return VStack(spacing: compact ? 7 : 9) {
            bubble("Let’s see the snow this weekend.", mine: true)
            bubble("I’ll plan the route.", mine: false)
            if !compact {
                composer.padding(.top, 4)
            }
        }
        .font(Font.inkBotSystem(size: compact ? 14 : 15))
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .padding(.horizontal, 14)
        .padding(.bottom, compact ? 15 : 12)
    }

    private func bubble(_ message: LocalizedStringKey, mine: Bool) -> some View {
        let seeds = palette.seeds
        let fill = mine ? seeds.secondary : seeds.card
        let ink = ThemeMath.readable(seeds.foreground, text: scheme == .dark ? .white : .black,
                                     on: fill, ratio: contrast == .increased ? 7 : 4.5)
        let tip = min(6, radius / 2)
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: mine ? radius : tip,
                                           bottomTrailingRadius: mine ? tip : radius, topTrailingRadius: radius)
        return Text(message)
            .foregroundStyle(Color(uiColor: ink.uiColor))
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(Color(uiColor: fill.uiColor), in: shape)
            .overlay(shape.strokeBorder(Color(uiColor: ink.uiColor).opacity(0.08), lineWidth: 0.6))
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private var composer: some View {
        HStack(spacing: 12) {
            InkActionIcon("plus", size: 19)
            Text("Write a message…")
                .font(Font.inkBotSystem(size: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
            InkActionIcon("mic", size: 19)
            InkActionIcon("waveform", size: 19)
                .foregroundStyle(Color(uiColor: palette.onAccent.uiColor))
                .frame(width: 28, height: 28)
                .background(Color(uiColor: palette.seeds.primary.uiColor), in: Circle())
        }
        .foregroundStyle(Color(uiColor: palette.settingsHint.uiColor))
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Color(uiColor: palette.card.uiColor), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(uiColor: palette.line.uiColor), lineWidth: InkBotShape.hairline))
    }
}
