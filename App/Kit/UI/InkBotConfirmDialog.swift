// [design-system] Async-safe confirmation dialog primitive (`InkBotConfirmDialog`).
// Prevents double-submission while `onConfirm` is awaiting, blocks accidental dismissal while pending
// unless `dismissWhilePending` is enabled, uses `InkBotButtonStyle` + `InkBotAsyncButton`, and adapts cleanly
// across iPhone, iPad, and Mac Catalyst.

import SwiftUI

struct InkBotConfirmDialogSheet: View {
    var title: String
    var message: String
    var confirmTitle: String
    var pendingTitle: String? = nil
    var cancelTitle: String = String(localized: "Cancel")
    var tone: InkBotTone = .danger
    var dismissWhilePending: Bool = false
    var onConfirm: () async -> Bool
    var onDismiss: () -> Void

    @State private var pending = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var confirmRole: InkBotButtonRole {
        tone == .danger ? .destructive : .primary
    }

    var body: some View {
        let _ = Theme.touch()
        ScrollView {
            VStack(alignment: .leading, spacing: dp(InkBotSpace.s16)) {
                HStack(alignment: .top, spacing: dp(InkBotSpace.s12)) {
                    Image(systemName: tone.defaultSymbolName)
                        .font(Font.inkBot(.title3, weight: .semibold))
                        .foregroundStyle(tone.foregroundColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: dp(InkBotSpace.s6)) {
                        Text(title)
                            .font(Font.inkBot(.headline))
                            .accessibilityAddTraits(.isHeader)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Color.inkBotLabel)
                        Text(message)
                            .font(Font.inkBot(.subheadline))
                            .foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        HStack(spacing: dp(InkBotSpace.s8)) {
                            Spacer(minLength: 0)
                            cancelButton().fixedSize()
                            confirmButton().fixedSize()
                        }
                    }
                    VStack(spacing: dp(InkBotSpace.s8)) {
                        confirmButton(fullWidth: true)
                        cancelButton(fullWidth: true)
                    }
                }
            }
            .padding(dp(InkBotSpace.s20))
            .frame(maxWidth: InkBotContainerWidth.medium, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(uiColor: InkBotPalette.sheetPage))
        .inkBotGlassSheetPage()
        .interactiveDismissDisabled(pending && !dismissWhilePending)
    }

    private func cancelButton(fullWidth: Bool = false) -> some View {
        Button(cancelTitle) {
            Haptics.play(.selection)
            onDismiss()
        }
        .buttonStyle(InkBotButtonStyle(.secondary, size: .regular, fullWidth: fullWidth))
        .disabled(pending && !dismissWhilePending)
    }

    private func confirmButton(fullWidth: Bool = false) -> some View {
        InkBotAsyncButton(
            confirmTitle,
            role: confirmRole,
            size: .regular,
            fullWidth: fullWidth,
            isLoading: pending,
            loadingTitle: pendingTitle ?? String(localized: "\(confirmTitle)…")
        ) {
            guard !pending else { return }
            pending = true
            let shouldClose = await onConfirm()
            pending = false
            if shouldClose { onDismiss() }
        }
    }
}

extension View {
    /// Presents an async-safe confirmation sheet with built-in pending lock and stable button widths.
    func inkBotConfirmDialog(isPresented: Binding<Bool>,
                         title: String,
                         message: String,
                         confirmTitle: String,
                         pendingTitle: String? = nil,
                         cancelTitle: String = String(localized: "Cancel"),
                         tone: InkBotTone = .danger,
                         dismissWhilePending: Bool = false,
                         onConfirm: @escaping () async -> Bool) -> some View {
        sheet(isPresented: isPresented) {
            InkBotConfirmDialogSheet(
                title: title,
                message: message,
                confirmTitle: confirmTitle,
                pendingTitle: pendingTitle,
                cancelTitle: cancelTitle,
                tone: tone,
                dismissWhilePending: dismissWhilePending,
                onConfirm: onConfirm,
                onDismiss: { isPresented.wrappedValue = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
