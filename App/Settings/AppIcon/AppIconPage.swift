import SwiftUI

// Adapted from OneDay's AppIconPickerView and ArcFanPicker.
// Copyright (c) 2026 OneDay contributors. MIT License.

/// A fan of the installed app's fifteen icon choices. Scrolling changes only the
/// preview. The confirmation button is the single path to the system icon API.
struct AppIconPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let selection = InkBotIconSelection.shared
    @State private var progress: Double = 0
    @State private var dragStart: Double?
    @State private var errorText: String?
    @State private var appeared = false

    private var index: Int { IconFan.index(progress) }
    private var choice: AppIconChoice { AppIconChoice.all[index] }
    private var current: Bool { choice.alternateName == selection.installed }
    private var reduced: Bool { reduceMotion || InkBotMotion.reduced }
    private var snap: Animation {
        reduced ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.82)
    }
    private var fade: Animation { .timingCurve(0.23, 1, 0.32, 1, duration: 0.2) }

    var body: some View {
        GeometryReader { proxy in
            let fan = IconFan(width: proxy.size.width, height: proxy.size.height)
            ScrollView {
                VStack(spacing: 16) {
                    counter
                    carousel(fan)
                    Text(choice.displayName)
                        .font(Font.inkBot(.title3).weight(.semibold))
                        .foregroundStyle(Color.inkBotLabel)
                        .id(index)
                        .transition(.opacity)
                        .multilineTextAlignment(.center)
                    thumbnails(width: proxy.size.width)
                        .padding(.horizontal, InkBotSpacing.inset(proxy.size.width))
                    applyButton
                        .frame(maxWidth: 360)
                        .padding(.horizontal, InkBotSpacing.inset(proxy.size.width))
                    if let errorText {
                        Text(errorText)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotRed)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, InkBotSpacing.inset(proxy.size.width))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, dp(InkBotSpacing.itemGap))
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The edges are the system's scroll edge effects: automatic, shown as content passes under the bars.
        }
        .background(Color.inkBotGroupedPage.ignoresSafeArea())
        .navigationTitle(String(localized: "App Icon"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !appeared else { return }
            progress = Double(AppIconChoice.all.firstIndex(of: AppIcons.current) ?? 0)
            appeared = true
        }
        .onChange(of: index) { _, _ in
            errorText = nil
            Haptics.play(.selection)
        }
    }

    private var counter: some View {
        HStack(alignment: .bottom, spacing: 0) {
            RollingIconDigit(digit: (index + 1) / 10, reduced: reduced)
            RollingIconDigit(digit: (index + 1) % 10, reduced: reduced)
            Text(verbatim: String(format: "/ %02d", AppIconChoice.all.count))
                .font(Font.inkBot(.footnote).weight(.medium))
                .foregroundStyle(Color.inkBotLabel2)
                .padding(.leading, 4)
                .padding(.bottom, 4)
        }
        .accessibilityHidden(true)
    }

    private func carousel(_ fan: IconFan) -> some View {
        IconFanCards(geometry: fan, progress: progress, reduced: reduced)
            .frame(width: fan.width, height: fan.canvasHeight)
            .clipped()
            .contentShape(Rectangle())
            .gesture(drag(fan))
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                if let hit = fan.hit(at: event.location, progress: progress, reduced: reduced) { move(to: hit) }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "App Icon"))
            .accessibilityValue("\(choice.displayName), \(index + 1) / \(AppIconChoice.all.count)")
            .accessibilityIdentifier("appearance.iconCarousel")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(to: index + 1)
                case .decrement: move(to: index - 1)
                @unknown default: break
                }
            }
            .focusable(DeviceWord.isMac)
            .onKeyPress(.leftArrow) { move(to: index - 1); return .handled }
            .onKeyPress(.rightArrow) { move(to: index + 1); return .handled }
    }

    private func move(to target: Int) {
        withAnimation(reduced ? nil : snap) { progress = Double(IconFan.index(Double(target))) }
    }

    private func drag(_ fan: IconFan) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStart == nil { dragStart = progress }
                progress = IconFan.rubberBand((dragStart ?? progress) - Double(value.translation.width) / fan.stepWidth)
            }
            .onEnded { value in
                dragStart = nil
                let extra = value.predictedEndTranslation.width - value.translation.width
                move(to: fan.target(progress: progress, predictedExtra: extra))
            }
    }

    private func thumbnails(width: CGFloat) -> some View {
        let gap = InkBotSpacing.itemGap
        let available = max(0, min(340, width - 2 * InkBotSpacing.inset(width)))
        let count = min(5, max(1, Int((available + gap) / (44 + gap))))
        let column = GridItem(.flexible(minimum: 44), spacing: gap)
        return LazyVGrid(columns: Array(repeating: column, count: count), spacing: InkBotSpacing.controlGap) {
            ForEach(Array(AppIconChoice.all.enumerated()), id: \.element.id) { offset, option in
                let highlighted = offset == index
                Button {
                    move(to: offset)
                } label: {
                    Image(option.thumbnail)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                        .padding(4)
                        .overlay {
                            if highlighted {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.inkBotTint, lineWidth: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.displayName)
                .accessibilityAddTraits(highlighted ? .isSelected : [])
                .accessibilityIdentifier("appearance.icon." + option.themeID)
            }
        }
        .frame(maxWidth: 340)
    }

    private var applyButton: some View {
        Button {
            let requested = choice
            guard AppIcons.canChange, !selection.applying, !current else { return }
            errorText = nil
            Haptics.play(.soft)
            Task { @MainActor in
                do {
                    try await selection.apply(requested)
                } catch {
                    Haptics.play(.error)
                    errorText = String(localized: "iOS didn’t change the icon. Try again in a moment.")
                }
            }
        } label: {
            HStack(spacing: 8) {
                if selection.applying { ProgressView().controlSize(.small) }
                Text(current ? String(localized: "Current Icon") : String(localized: "Use This Icon"))
                    .font(Font.inkBot(.body).weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 24)
        }
        .inkBotButton(.primary, glass: true)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(Color.inkBotTintFill)
        .disabled(current || selection.applying || !AppIcons.canChange)
        .accessibilityIdentifier("appearance.applyIcon")
        .accessibilityValue(choice.displayName)
        .animation(reduced ? nil : fade, value: current)
    }
}

/// Animate the fan's continuous progress, so each card follows the arc throughout
/// the snap and lifts smoothly when it reaches the center.
private struct IconFanCards: View, Animatable {
    let geometry: IconFan
    var progress: Double
    let reduced: Bool
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(Array(AppIconChoice.all.enumerated()), id: \.element.id) { offset, option in
                let placement = geometry.placement(index: offset, progress: progress, reduced: reduced)
                Image(option.thumbnail)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size, height: geometry.size)
                    .clipShape(RoundedRectangle(cornerRadius: geometry.size * 0.225, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
                    .scaleEffect(placement.scale)
                    .rotationEffect(.radians(placement.angle))
                    .position(placement.center)
                    .opacity(placement.visible ? 1 : 0)
                    .zIndex(placement.z)
            }
        }
    }
}

private struct RollingIconDigit: View {
    let digit: Int
    let reduced: Bool
    @ScaledMetric(relativeTo: .title) private var digitHeight: CGFloat = 34
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0...9, id: \.self) { value in
                Text(verbatim: String(value))
                    .font(Font.inkBot(.title, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel)
                    .frame(height: digitHeight)
            }
        }
        .frame(height: digitHeight, alignment: .top)
        .offset(y: -CGFloat(digit) * digitHeight)
        .clipped()
        .animation(reduced ? nil : .spring(duration: 0.35, bounce: 0.1), value: digit)
    }
}

/// Shared by the rendering, hit testing, accessibility actions and motion tests.
nonisolated struct IconFan {
    struct Placement {
        let center: CGPoint
        let angle: Double
        let scale: CGFloat
        let visible: Bool
        let z: Double
    }

    let width: CGFloat
    let size: CGFloat
    static let last = Double(AppIconChoice.all.count - 1)
    private var radius: Double { Double(size) / 0.32 * 1.25 }
    var stepWidth: Double { max(1, radius * sin((1 + tanh(2.5)) * 0.1)) }
    var canvasHeight: CGFloat { size * 1.85 }

    init(width: CGFloat, height: CGFloat) {
        self.width = width
        size = max(0, min(width * 0.4, max(104, height * 0.20), 168))
    }

    static func index(_ progress: Double) -> Int { Int(min(last, max(0, progress.rounded()))) }

    func target(progress: Double, predictedExtra: CGFloat) -> Int {
        Self.index(progress - Double(predictedExtra) / stepWidth * 0.75)
    }

    static func rubberBand(_ value: Double) -> Double {
        func rubber(_ x: Double) -> Double { 1.6 * (1 - 1 / (x * 0.55 / 1.6 + 1)) }
        if value < 0 { return -rubber(-value) }
        if value > last { return last + rubber(value - last) }
        return value
    }

    func placement(index: Int, progress: Double, reduced: Bool = false) -> Placement {
        let distance = Double(index) - progress
        let angle = (distance + tanh(2.5 * distance)) * 0.1
        let t = min(1, max(0, (abs(distance) - 0.18) / 0.82))
        let lift = 1 - t * t * (3 - 2 * t)
        let r = radius + Double(size) * 0.47 * lift
        let point = CGPoint(x: Double(width) / 2 + r * sin(angle),
                            y: radius + Double(size) * 1.05 - r * cos(angle))
        return Placement(center: point, angle: reduced ? 0 : angle,
                         scale: reduced ? 1 : CGFloat(1 + 0.03 * lift),
                         visible: abs(angle) <= 0.8, z: 10 - abs(distance))
    }

    func hit(at point: CGPoint, progress: Double, reduced: Bool = false) -> Int? {
        var match: (index: Int, z: Double)?
        for index in AppIconChoice.all.indices {
            let card = placement(index: index, progress: progress, reduced: reduced)
            guard card.visible, card.z > (match?.z ?? -.infinity) else { continue }
            let dx = Double(point.x - card.center.x), dy = Double(point.y - card.center.y)
            let half = Double(size * card.scale) / 2
            if abs(dx * cos(card.angle) + dy * sin(card.angle)) <= half,
               abs(dy * cos(card.angle) - dx * sin(card.angle)) <= half {
                match = (index, card.z)
            }
        }
        return match?.index
    }
}
