// Motion adapted from https://stringers.io/motion/code/swiftui/warm-typewriter-editorial-intro.swift
import CoreText
import SwiftUI
import UIKit

private struct IntroActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The welcome screen is already mounted below the paper. Start its type only after the reveal.
    var inkBotIntroActive: Bool {
        get { self[IntroActiveKey.self] }
        set { self[IntroActiveKey.self] = newValue }
    }
}

nonisolated enum IntroMotion {
    static let seenKey = "hq.onboarding.warmIntroSeen"
    static let period = 165.0 / 60.0
    static let turn = 2.12

    static func ease(_ x: Double) -> Double {
        let p = min(1, max(0, x))
        return p * p * (3 - 2 * p)
    }

    /// Analytic position and speed keep the keystrokes and reveal on time even when a frame is skipped.
    static func spring(_ age: Double, decay a: Double, frequency b: Double) -> (value: Double, speed: Double) {
        let t = max(0, age)
        let e = exp(-a * t)
        return (1 - e * (cos(b * t) + a / b * sin(b * t)), e * (b + a * a / b) * sin(b * t))
    }
}

/// Only the first signed-out welcome mounts the 165-frame greeting. It never owns navigation.
struct WarmTypewriterWelcome<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var seen = UserDefaults.standard.bool(forKey: IntroMotion.seenKey)
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    private func finish() {
        guard !seen else { return }
        seen = true
        UserDefaults.standard.set(true, forKey: IntroMotion.seenKey)
    }

    var body: some View {
        let active = !seen && !reduceMotion && !voiceOver && !typeSize.isAccessibilitySize
            && !InkBotMotion.reduced && !InkBotAccessibility.assistiveTouching
        content
            .environment(\.inkBotIntroActive, active)
            .allowsHitTesting(!active)
            .accessibilityHidden(active)
            .overlay {
                if active {
                    IntroPaper(finish: finish)
                        .ignoresSafeArea()
                }
            }
            .onChange(of: active, initial: true) { _, playing in
                if !playing { finish() }
            }
    }
}

private struct IntroPaper: View {
    let finish: () -> Void
    @State private var started = ProcessInfo.processInfo.systemUptime
    private let greeting = IntroGreeting()

    var body: some View {
        GeometryReader { proxy in
            let sheet = IntroSheet(size: proxy.size)
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in // motion-ok: first run only, guarded by WarmTypewriterWelcome
                let t = max(0, ProcessInfo.processInfo.systemUptime - started)
                Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
                    sheet.draw(context, greeting, time: t)
                }
                .accessibilityHidden(true)
                .overlay(alignment: .topLeading) {
                    if t < IntroMotion.turn {
                        Button(action: finish) {
                            Text("Skip")
                                .font(.inkBot(.callout, weight: .medium))
                                .foregroundStyle(Color.inkBotLabel2)
                                .frame(minWidth: 64, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("onboarding.intro.skip")
                        .position(x: sheet.dot.x - 56, y: sheet.dot.y)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: finish)
            }
        }
        // This is a UIKit-hosted scene. Mounting starts the clock, independent of
        // SwiftUI scenePhase. Even if rendering stalls, the welcome screen unlocks on time.
        .task {
            started = ProcessInfo.processInfo.systemUptime
            do { try await Task.sleep(for: .seconds(IntroMotion.period)) }
            catch { return }
            finish()
        }
    }
}

private struct IntroSheet {
    let scale: Double
    let bounds: CGRect
    let dot: CGPoint

    init(size: CGSize) {
        // Bound the illustration on tablets, and keep the action clear of the sensor housing.
        scale = max(0.01, min(1.25, size.width / 420, size.height / 770))
        bounds = CGRect(origin: .zero, size: size)
        dot = CGPoint(x: size.width / 2 + 166 * scale,
                      y: max(72, size.height / 2 - min(size.height, 940 * scale) / 2 + 84 * scale))
    }

    func draw(_ g: GraphicsContext, _ greeting: IntroGreeting, time: Double) {
        g.fill(Path(bounds), with: .color(.inkBotPage))
        let age = time - IntroMotion.turn
        let finish = IntroMotion.ease((age - 0.47) / 0.12)
        let roll = IntroMotion.spring(age - 0.155, decay: 15, frequency: 13).value * (1 - finish) + finish
        var label = g
        label.opacity = 1 - IntroMotion.ease(abs(roll) / 0.64)
        let masthead = Text(verbatim: "InkBot").font(greeting.masthead).foregroundColor(.inkBotLabel)
        label.translateBy(x: bounds.midX - 166 * scale, y: dot.y - 19 * roll * scale)
        label.scaleBy(x: scale, y: scale)
        label.draw(masthead, at: .zero, anchor: .leading)

        var text = g
        text.translateBy(x: bounds.midX - 166 * scale, y: bounds.midY + 0.079 * min(bounds.height, 940 * scale))
        text.scaleBy(x: scale, y: scale)
        greeting.draw(text, time: time, spacing: min(33.5, bounds.height / scale * 0.0368))

        let prep = IntroMotion.ease((age + 0.165) / 0.165)
        let pop = IntroMotion.spring(age, decay: 12, frequency: 21).value
        let r = 5.6 * scale * (1 + prep * (pop - 1) * 0.48 * (1 - IntroMotion.ease((age - 0.35) / 0.19)))
        g.fill(circle(r), with: .color(.inkBotTint))
        guard age > 0 else { return }

        // Cut through this canvas to the live welcome screen. The blue lip widens at peak speed.
        let duration = IntroMotion.period - IntroMotion.turn
        let p = min(1, age / duration)
        let arch = p * (1 - p)
        let progress = IntroMotion.ease(p) + 1.5 * arch * arch
        let velocity = arch * (9 - 6 * p) / duration
        let radius = 2.5 * scale + (hypot(dot.x, bounds.maxY - dot.y) + 6 * scale) * progress
        let lift = min(1, velocity / 2.52) * IntroMotion.ease(radius / (95 * scale))
        let shadow = Gradient(colors: [Color.inkBotLabel.opacity(0.26 * lift), .clear])
        g.fill(Path(bounds), with: .radialGradient(shadow, center: dot, startRadius: radius,
                                                   endRadius: radius + (5 + 39 * lift) * scale))
        g.fill(circle(radius), with: .color(.inkBotTint))
        var reveal = g
        reveal.blendMode = .destinationOut
        reveal.fill(circle(max(0, radius - (4 + 38 * lift) * scale)), with: .color(.black))
    }

    private func circle(_ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: dot.x - radius, y: dot.y - radius, width: 2 * radius, height: 2 * radius))
    }
}

/// Precompute advances once so the caret follows actual CJK, punctuation and Latin widths.
private struct IntroGreeting {
    private struct Line {
        let text: String
        let letters: [Character]
        let row: Double
        let strikes: [Double]
        let offsets: [Double]

        init(_ text: String, row: Double, strikes: [Double], font: UIFont) {
            self.text = text
            self.letters = Array(text)
            self.row = row
            self.strikes = strikes
            let run = NSAttributedString(string: text, attributes: [.font: font])
            let line = CTLineCreateWithAttributedString(run)
            var index = 0
            var stops = [0.0]
            for letter in letters {
                index += String(letter).utf16.count
                stops.append(Double(CTLineGetOffsetForStringIndex(line, index, nil)))
            }
            offsets = stops
        }
    }

    // Both faces belong to the scaled 420-point illustration, not the surrounding controls.
    let masthead = Font(InkBotFont.monoBase(ofSize: 16, weight: .medium) as CTFont) // scale-ok: reference masthead
    private let font: Font
    private let lines: [Line]

    init() {
        let face = InkBotFont.monoBase(ofSize: 21.5, weight: .medium) // scale-ok: reference strike geometry
        font = Font(face as CTFont)
        let copy = String(localized: "inkbot.intro.hello",
                          defaultValue: "Hello,\nIt's nice to meet you.\nWhat shall we talk\nabout today?")
            .split(separator: "\n").map(String.init)
        var beat = 0.0
        let score = copy.map { line in
            var marks = [Double]()
            for (i, ch) in line.enumerated() {
                marks.append(beat)
                beat += 1 + 0.18 * sin(Double(i * 37 + line.count))
                if ch == "." || ch == "。" { beat += 2.6 }
                if ch == "," || ch == "，" { beat += 1.4 }
            }
            beat += 6.5
            return marks
        }
        let scale = 1.37 / max(1, score.last?.last ?? 1)
        var rows = copy.indices.map { i in
            Line(copy[i], row: Double(i), strikes: score[i].map { 0.105 + $0 * scale }, font: face)
        }
        let signature = "— InkBot"
        let stamps = signature.indices.enumerated().map { 1.655 + Double($0.offset) * 0.031 }
        rows.append(Line(signature, row: 5.08, strikes: stamps, font: face))
        lines = rows
    }

    func draw(_ g: GraphicsContext, time: Double, spacing: Double) {
        let ease = IntroMotion.ease
        var x = 0.0, y = 0.0
        var impulse = 0.0, returning = 0.0
        var cursorAlpha = ease((time + 0.15) / 0.14)

        for (i, line) in lines.enumerated() {
            let departure = ease((time - IntroMotion.turn - 0.122 - 0.014 * line.row) / 0.125)
            if departure >= 1 { continue }
            let baseline = line.row * spacing
            var row = g
            row.opacity = 1 - departure
            row.translateBy(x: -11 * departure, y: 13 * departure)
            var count = 0, set = 0
            for stamp in line.strikes {
                if stamp > time { break }
                count += 1
                if time - stamp >= 0.155 { set += 1 }
            }
            guard count > 0 else { break }

            // Only the last few glyphs move. Render settled text as a single run.
            if set > 0 {
                let run = set == line.letters.count ? line.text : String(line.letters.prefix(set))
                row.draw(Text(verbatim: run).font(font).foregroundColor(.inkBotLabel),
                         at: CGPoint(x: 0, y: baseline), anchor: .leading)
            }
            for j in set..<count where line.letters[j] != " " {
                let age = time - line.strikes[j]
                let press = IntroMotion.spring(age, decay: 27, frequency: 43)
                let d = (1 - press.value) * (1 - ease((age - 0.10) / 0.055))
                let heat = exp(-age * 38)
                var slug = row
                slug.translateBy(x: (line.offsets[j] + line.offsets[j + 1]) / 2, y: baseline + 6.2 * d)
                slug.scaleBy(x: 1 + 0.14 * d, y: 1 - 0.25 * d)
                let glyph = Text(verbatim: String(line.letters[j])).font(font).foregroundColor(.inkBotLabel)
                slug.draw(glyph, at: .zero)
                if heat > 0.025 {
                    slug.opacity *= 0.4 * heat
                    slug.draw(glyph, at: CGPoint(x: 0.8, y: 0.7))
                }
            }
            x = line.offsets[count]
            y = baseline
            let age = time - line.strikes[count - 1]
            impulse = exp(-age * 40)
            if count == line.strikes.count && i + 1 < lines.count {
                let following = lines[i + 1]
                let gap = following.strikes[0] - line.strikes[count - 1]
                let p = ease((age - 0.012) / (gap - 0.02))
                returning = sin(.pi * p)
                x *= 1 - ease((age - 0.028) / (gap - 0.038))
                let drop = 0.48 * ease(p / 0.24) + 0.52 * ease((p - 0.24) / 0.76)
                y += (following.row - line.row) * spacing * drop
                cursorAlpha *= 1 - 0.27 * returning
            }
            if i == lines.count - 1 { cursorAlpha *= 1 - ease((age - 0.048) / 0.19) }
        }
        guard cursorAlpha > 0 && time < IntroMotion.turn + 0.08 else { return }
        let arrival = IntroMotion.spring(time + 0.15, decay: 18, frequency: 20)
        let w = 7.5 + 1.6 * impulse + 14 * returning
        let h = (22 - 3.2 * impulse - 14 * returning) * max(0, arrival.value)
        let rect = CGRect(x: x + 5.5 - w / 2, y: y - h / 2 + impulse * 2, width: w, height: h)
        g.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Color.inkBotTint.opacity(0.95 * cursorAlpha))) // scale-ok: illustrated caret
    }
}
