// [design-system] Unified form field wrapper (`InkBotField`) and container-width-adaptive row (`InkBotResponsiveRow`).
// `InkBotField` standardizes label, required marker, helper description, and inline error styling.
// `InkBotResponsiveRow` uses `ViewThatFits` (SwiftUI's native equivalent of CSS `@container` queries) so
// label + trailing controls sit side-by-side when wide and stack vertically in narrow panes or AX text sizes.

import SwiftUI

struct InkBotField<Control: View>: View {
    var label: String
    var description: String? = nil
    var error: String? = nil
    var required: Bool = false
    /// Grouped forms already render a section header for the control.
    var showsLabel = true
    @ViewBuilder var control: () -> Control

    var body: some View {
        let _ = Theme.touch()
        VStack(alignment: .leading, spacing: dp(InkBotSpace.s6)) {
            if showsLabel {
                HStack(alignment: .firstTextBaseline, spacing: dp(InkBotSpace.s4)) {
                    Text(label)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    if required {
                        Text("*")
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .foregroundStyle(Color.inkBotRed)
                            .accessibilityLabel("required")
                    }
                }
                .accessibilityElement(children: .combine)
            }

            control()
                .inkBotFieldValidity(invalid: error?.isEmpty == false, message: error)
                .onChange(of: error) { _, message in
                    InkBotAnnounce.say(message, priority: .high, coalesce: true)
                }

            if let error, !error.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: dp(InkBotSpace.s4)) {
                    Image(systemName: InkBotTone.danger.defaultSymbolName)
                        .font(Font.inkBot(.caption))
                        .accessibilityHidden(true)
                    Text(error)
                        .font(Font.inkBot(.footnote))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.inkBotRed)
                .padding(.horizontal, showsLabel ? 0 : dp(InkBotSpace.s16))
                .accessibilityAddTraits(.isStaticText)
            } else if let description, !description.isEmpty {
                Text(description)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Adapts between a horizontal leading/trailing row and a vertical stack based on actual available container width.
struct InkBotResponsiveRow<Leading: View, Trailing: View>: View {
    var spacing: CGFloat = dp(InkBotSpace.s12)
    var verticalSpacing: CGFloat = dp(InkBotSpace.s8)
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                // The spacer owns the gap. HStack spacing would add the gap twice more.
                HStack(alignment: .center, spacing: 0) {
                    leading()
                    Spacer(minLength: spacing)
                    trailing().fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(alignment: .leading, spacing: verticalSpacing) {
                leading().fixedSize(horizontal: false, vertical: true)
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
