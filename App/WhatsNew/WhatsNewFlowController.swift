// InkBot developer preview only. Never schedule a release or rating prompt in a shipping build.
#if DEBUG
import SwiftUI
import UIKit

enum WhatsNewFlowStep: Equatable {
    case whatsNew
    case review
}

struct WhatsNewFlowView: View {
    let release: WhatsNewRelease
    let chainsToReview: Bool
    let onRequestRating: () -> Void
    let onSendFeedback: () -> Void
    let onDismiss: () -> Void

    @State private var step: WhatsNewFlowStep

    init(
        release: WhatsNewRelease,
        startStep: WhatsNewFlowStep,
        chainsToReview: Bool,
        onRequestRating: @escaping () -> Void,
        onSendFeedback: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.release = release
        self.chainsToReview = chainsToReview
        self.onRequestRating = onRequestRating
        self.onSendFeedback = onSendFeedback
        self.onDismiss = onDismiss
        _step = State(initialValue: startStep)
    }

    var body: some View {
        ZStack {
            switch step {
            case .whatsNew:
                WhatsNewView(
                    release: release,
                    continueTitle: chainsToReview ? String(localized: "Continue") : String(localized: "Done"),
                    onContinue: {
                        if chainsToReview {
                            InkBotMotion.withAnimation(.easeInOut(duration: InkBotMotion.move), fades: true) {
                                step = .review
                            }
                        } else {
                            onDismiss()
                        }
                    },
                    onClose: onDismiss
                )
                .transition(.inkBotMotion(
                    .asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    )
                ))

            case .review:
                AppReviewView(
                    onRequestRating: onRequestRating,
                    onSendFeedback: onSendFeedback,
                    onClose: onDismiss
                )
                .transition(.inkBotMotion(
                    .asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .opacity
                    )
                ))
            }
        }
        .background(Color.inkBotPage.ignoresSafeArea())
    }
}

@MainActor
final class WhatsNewFlowController: UIHostingController<InkBotScaledRoot<WhatsNewFlowView>> {
    init(
        release: WhatsNewRelease = .current,
        startStep: WhatsNewFlowStep = .whatsNew,
        chainsToReview: Bool,
        onRequestRating: @escaping () -> Void,
        onSendFeedback: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        let content = WhatsNewFlowView(
            release: release,
            startStep: startStep,
            chainsToReview: chainsToReview,
            onRequestRating: onRequestRating,
            onSendFeedback: onSendFeedback,
            onDismiss: onDismiss
        )
        super.init(rootView: InkBotScaledRoot(content))
        view.backgroundColor = InkBotPalette.page
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
