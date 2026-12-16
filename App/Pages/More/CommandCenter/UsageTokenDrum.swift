import SwiftUI

// Adapted from https://stringers.io/motion/code/swiftui/3d-drum-balance-pop-in.swift
// Keep the report's locale, digit grouping and full accessibility value.
struct UsageTokenDrum: View {
    let total: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var positions: [Int: Double] = [:]
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    var body: some View {
        let label = total?.formatted() ?? "—"
        Group {
            if let total, !reduced, !InkBotMotion.reduced, !typeSize.isAccessibilitySize,
               label.allSatisfy({ !$0.isNumber || $0.isASCII }) {
                ViewThatFits(in: .horizontal) {
                    DrumBalance(amount: label, positions: positions, fontSize: size)
                    staticLabel(label)
                }
                .environment(\.layoutDirection, .leftToRight)
                .onChange(of: total, initial: true) { old, new in
                    positions = TokenRoll.advance(positions, to: label, rising: new >= old)
                }
            } else {
                staticLabel(label)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
    }

    private func staticLabel(_ label: String) -> some View {
        Text(verbatim: label)
            .font(Font.inkBot(.largeTitle, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(Color.inkBotLabel)
            .lineLimit(1).minimumScaleFactor(0.6)
    }
}

private enum TokenRoll {
    static func mod10(_ n: Int) -> Int { ((n % 10) + 10) % 10 }
    /// Rolls each drum along the shortest way round to its new digit.
    static func advance(_ positions: [Int: Double], to value: String, rising: Bool) -> [Int: Double] {
        let chars = Array(value)
        var out = positions
        for (i, ch) in chars.enumerated() {
            guard let d = ch.wholeNumberValue else { continue }
            let key = chars.count - 1 - i
            let current = (out[key] ?? 0).rounded()
            let currentDigit = mod10(Int(current))
            var step = mod10(d - currentDigit)
            if step > 5 || (step == 5 && !rising) { step -= 10 }
            out[key] = current + Double(step)
        }
        return out
    }
}

private struct DrumDigit: View, Animatable {
    nonisolated var value: Double
    let fontSize: CGFloat
    let cell: CGSize

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    private static let faceStep = 80.0 * Double.pi / 180.0

    var body: some View {
        let base = Int(floor(value))
        return ZStack {
            ForEach((base - 1)...(base + 2), id: \.self) { n in
                face(n)
            }
        }
        .frame(width: cell.width, height: cell.height)
        .mask(edgeFade)
    }

    private func face(_ n: Int) -> some View {
        let delta = Double(n) - value
        let theta = delta * DrumDigit.faceStep
        let visible = abs(delta) < 1.12
        let c = max(cos(theta), 0)
        let radius = Double(cell.height) * 0.60
        return Text("\(TokenRoll.mod10(n))")
            .font(Font.inkBotSystem(size: fontSize, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.inkBotLabel)
            .rotation3DEffect(.radians(-theta), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
            .scaleEffect(0.86 + 0.14 * c)
            .offset(y: CGFloat(sin(theta) * radius))
            .opacity(visible ? pow(c, 1.6) : 0)
    }

    private var edgeFade: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.24),
                .init(color: .black, location: 0.76),
                .init(color: .clear, location: 1)
            ],
            startPoint: .top, endPoint: .bottom)
    }
}

private struct DrumSlot: Identifiable {
    let id: Int          // index from the right, stable across length changes
    let char: Character
    let digit: Int?
    let order: Int       // left-to-right order, used for cascade delay
}

private struct DrumBalance: View {
    let amount: String
    let positions: [Int: Double]
    let fontSize: CGFloat

    private var slots: [DrumSlot] {
        let chars = Array(amount)

        var out: [DrumSlot] = []
        for (i, ch) in chars.enumerated() {
            out.append(DrumSlot(id: chars.count - 1 - i, char: ch, digit: ch.wholeNumberValue,
                                order: i))
        }
        return out
    }

    // Match the theme scale applied by inkBotSystem to the dynamically sized digits.
    private var unit: CGFloat { InkBotFont.scaled(fontSize) / 42 }
    private var cell: CGSize { CGSize(width: 26.5 * unit, height: 56 * unit) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(slots) { slot in
                slotView(slot)
            }
        }
        .frame(height: cell.height)
    }

    @ViewBuilder
    private func slotView(_ slot: DrumSlot) -> some View {
        if slot.digit != nil {
            let pos = positions[slot.id] ?? 0
            DrumDigit(value: pos, fontSize: fontSize, cell: cell)
                .animation(InkBotMotion.swiftUI(rollAnimation(order: slot.order)), value: pos)
        } else {
            symbol(slot.char)
        }
    }

    private func symbol(_ ch: Character) -> some View {
        return Text(String(ch))
            .font(Font.inkBotSystem(size: fontSize, weight: .medium, design: .rounded))
            .foregroundStyle(Color.inkBotLabel.opacity(0.68))
            .frame(width: 11 * unit, height: cell.height)
    }

    private func rollAnimation(order: Int) -> Animation {
        return .spring(response: 0.66, dampingFraction: 0.58).delay(Double(order) * 0.045)
    }
}
