// [design-system] Unified inline status/error banner (`InkBotBanner`) and copyable error reference codes (`InkBotErrorReference`).
// Renders scrubbed plain-word errors, attaches a deterministic copyable reference code (`ERR-XXXXXX`) when detail
// exists, adapts to narrow panes via `ViewThatFits`, copies via `InkBotToast.copied()`, and automatically records shown
// warning/danger banners into `KeptErrors`.

import CryptoKit
import SwiftUI
import UIKit

/// Produces a short, deterministic, scrubbed reference code (e.g. `ERR-A4F9C2`) from raw error detail
/// so support/diagnostics logs can correlate a user-visible banner without dumping secrets into the UI.
nonisolated enum InkBotErrorReference {
    static func code(for detail: String) -> String? {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(trimmed.utf8))
        let hex = digest.prefix(3).map { String(format: "%02X", $0) }.joined()
        return "ERR-\(hex)"
    }
}

struct InkBotBanner: View {
    var tone: InkBotTone
    var title: String
    var message: String? = nil
    var symbol: String? = nil
    /// Optional raw diagnostics detail; scrubbed and collapsed into a compact copyable reference code.
    var detail: String? = nil
    /// Screen/feature route recorded alongside warning/danger diagnostics in `KeptErrors`.
    var route: String? = nil
    var recordError: Bool = true
    var actionTitle: String? = nil
    var actionRole: InkBotButtonRole = .secondary
    var actionIdentifier: String? = nil
    var onAction: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @State private var recorded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var supportingMessage: String? {
        guard let line = message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !line.isEmpty, line != title.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return line
    }

    private var scrubbedDetail: String? {
        detail.map { PageStates.scrubbed($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private var referenceCode: String? {
        scrubbedDetail.flatMap(InkBotErrorReference.code(for:))
    }

    private var radius: CGFloat {
        InkBotShape.radius(dp(InkBotRadius.card), .card)
    }

    var body: some View {
        let _ = Theme.touch()
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize { horizontalLayout }
            verticalLayout
        }
        .padding(dp(InkBotSpace.s12))
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tone.softFillColor))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(tone.borderColor, lineWidth: InkBotShape.hairline))
        .onAppear(perform: recordIfNeeded)
        .accessibilityElement(children: .contain)
    }

    private var horizontalLayout: some View {
        HStack(alignment: .top, spacing: dp(InkBotSpace.s12)) {
            leadingIcon
            copyBlock
            Spacer(minLength: dp(InkBotSpace.s4))
            trailingControls
        }
    }

    private var verticalLayout: some View {
        VStack(alignment: .leading, spacing: dp(InkBotSpace.s8)) {
            HStack(alignment: .top, spacing: dp(InkBotSpace.s12)) {
                if !typeSize.isAccessibilitySize { leadingIcon }
                copyBlock
                if let onDismiss {
                    Spacer(minLength: dp(InkBotSpace.s4))
                    dismissButton(onDismiss)
                }
            }
            if let actionTitle, let onAction {
                actionButton(actionTitle, fullWidth: true, action: onAction)
            }
        }
    }

    private var leadingIcon: some View {
        Image(systemName: symbol ?? tone.defaultSymbolName)
            .font(Font.inkBot(.body, weight: .semibold))
            .foregroundStyle(tone.foregroundColor)
            .accessibilityHidden(true)
    }

    private var copyBlock: some View {
        VStack(alignment: .leading, spacing: dp(InkBotSpace.s4)) {
            Text(title)
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
                .fixedSize(horizontal: false, vertical: true)
            if let message = supportingMessage {
                Text(message)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let code = referenceCode {
                Button {
                    UIPasteboard.general.string = code
                    Haptics.play(.selection)
                    InkBotToast.copied()
                } label: {
                    HStack(spacing: dp(InkBotSpace.s4)) {
                        Image(systemName: "doc.on.doc")
                            .font(Font.inkBot(.caption2))
                            .accessibilityHidden(true)
                        Text(code)
                            .font(Font.inkBotMono(.caption2))
                    }
                    .foregroundStyle(Color.inkBotLabel2)
                    .frame(minWidth: target, minHeight: target)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy error reference \(code)")
            }
        }
    }

    @ViewBuilder private var trailingControls: some View {
        HStack(spacing: dp(InkBotSpace.s4)) {
            if let actionTitle, let onAction {
                actionButton(actionTitle, fullWidth: false, action: onAction)
            }
            if let onDismiss {
                dismissButton(onDismiss)
            }
        }
    }

    private func actionButton(_ title: String, fullWidth: Bool, action: @escaping () -> Void) -> some View {
        Button(title) {
            Haptics.play(actionRole.defaultHaptic)
            action()
        }
        .buttonStyle(InkBotButtonStyle(actionRole, size: .small, fullWidth: fullWidth))
        .accessibilityIdentifier(actionIdentifier ?? "")
    }

    private var target: CGFloat {
        DeviceWord.isMac ? MacCanvas.accessoryTargetSize : InkBotButtonMetrics.touchHeight
    }

    private func dismissButton(_ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            Image(systemName: "xmark")
                .font(Font.inkBot(.caption, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
                .frame(minWidth: target,
                       minHeight: target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
    }

    private func recordIfNeeded() {
        guard recordError, !recorded, tone == .danger || tone == .warning else { return }
        recorded = true
        let summary = [referenceCode, title, supportingMessage].compactMap { $0 }.joined(separator: " — ")
        KeptErrors.shared.keep(message: PageStates.scrubbed(summary), route: route)
    }
}
