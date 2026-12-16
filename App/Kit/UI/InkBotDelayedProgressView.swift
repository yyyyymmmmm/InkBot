// [design-system] Anti-flicker loading spinner (`InkBotDelayedProgressView`).
// Delays revealing an indeterminate `ProgressView` by `InkBotMotion.loadingRevealDelay` (350 ms) so quick
// reads never flash a spinner, while holding its layout footprint so surrounding rows never jump.

import SwiftUI

struct InkBotDelayedProgressView: View {
    var delay: TimeInterval = InkBotMotion.loadingRevealDelay
    var label: String? = nil
    var controlSize: ControlSize = .regular
    var labelFont: Font? = nil

    @State private var visible = false

    private var resolvedLabelFont: Font {
        labelFont ?? Font.inkBot(.subheadline)
    }

    var body: some View {
        let _ = Theme.touch()
        HStack(spacing: dp(InkBotSpace.s8)) {
            ProgressView()
                .controlSize(controlSize)
                .tint(Color.inkBotLabel2)
            if let label, !label.isEmpty {
                Text(label)
                    .font(resolvedLabelFont)
                    .foregroundStyle(Color.inkBotLabel2)
            }
        }
        .opacity(visible ? 1 : 0)
        .task(id: delay) {
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled else { return }
            InkBotMotion.withAnimation(.easeOut(duration: InkBotMotion.quick), fades: true) {
                visible = true
            }
        }
        .accessibilityElement(children: .combine)
    }
}
