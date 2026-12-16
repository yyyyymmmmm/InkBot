// InkBot developer preview only. Never schedule a release or rating prompt in a shipping build.
#if DEBUG
import StoreKit
import SwiftUI
import UIKit

@MainActor
final class WhatsNewCoordinator {
    static let shared = WhatsNewCoordinator()

    private var scheduledCheck: Task<Void, Never>?
    private weak var activeSheet: UIViewController?

    private init() {}

    func appShown(on root: MainTabController) {
        scheduledCheck?.cancel()

        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "InkBotDebugReview") {
            schedulePresentation(on: root, startStep: .review, chainsToReview: false)
            return
        }
        if defaults.bool(forKey: "InkBotDebugWhatsNew") {
            let includeReview = WhatsNewGate.supportsReviewScreen(isMac: DeviceWord.isMac)
            schedulePresentation(on: root, startStep: .whatsNew, chainsToReview: includeReview)
            return
        }
    }

    func showReview(from presenter: UIViewController?) {
        presentFlow(from: presenter, startStep: .review, chainsToReview: false)
    }

    /// DEBUG preview of the full connected What's New → Review flow (used with `-InkBotDemoLists -InkBotDebugWhatsNew YES`).
    func showWhatsNewFlowForDebug(from presenter: UIViewController?) {
        let includeReview = WhatsNewGate.supportsReviewScreen(isMac: DeviceWord.isMac)
        presentFlow(from: presenter, startStep: .whatsNew, chainsToReview: includeReview)
    }

    private func schedulePresentation(
        on root: MainTabController,
        startStep: WhatsNewFlowStep,
        chainsToReview: Bool
    ) {
        scheduledCheck = Task { @MainActor [weak self, weak root] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self, let root, root.viewIfLoaded?.window != nil else { return }
            let presenter = root.split ?? root
            guard presenter.presentedViewController == nil, self.activeSheet == nil else { return }
            self.presentFlow(from: presenter, startStep: startStep, chainsToReview: chainsToReview)
        }
    }

    private func presentFlow(
        from presenter: UIViewController?,
        startStep: WhatsNewFlowStep,
        chainsToReview: Bool
    ) {
        guard let presenter, presenter.viewIfLoaded?.window != nil else { return }
        let host = FailureAlert.topmost(presenter) ?? presenter
        guard activeSheet == nil else { return }

        AppLog.note("whats-new", "presenting step=\(startStep == .whatsNew ? "whatsNew" : "review") chainsToReview=\(chainsToReview)")

        weak var weakSheet: WhatsNewFlowController?
        let sheet = WhatsNewFlowController(
            release: .current,
            startStep: startStep,
            chainsToReview: chainsToReview,
            onRequestRating: { [weak self] in
                self?.requestStoreReview(from: weakSheet ?? host)
            },
            onSendFeedback: { [weak self] in
                self?.openFeedback()
            },
            onDismiss: {
                weakSheet?.dismiss(animated: true)
            }
        )
        weakSheet = sheet

        if SheetStyle.inTwoPanes(host) {
            sheet.modalPresentationStyle = .formSheet
            #if targetEnvironment(macCatalyst)
            SheetStyle.macTall(sheet, from: host)
            #else
            sheet.preferredContentSize = CGSize(width: dp(540), height: dp(740))
            #endif
        } else {
            sheet.modalPresentationStyle = .pageSheet
            if let presentation = sheet.sheetPresentationController {
                presentation.detents = [.large()]
                presentation.prefersGrabberVisible = true
            }
        }

        activeSheet = sheet
        host.present(sheet, animated: true)
    }

    private func requestStoreReview(from controller: UIViewController?) {
        WhatsNewGate.recordReviewAction()
        AppLog.note("whats-new", "requestReview triggered")
        let scene = controller?.viewIfLoaded?.window?.windowScene
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        guard let scene else { return }
        #if !targetEnvironment(macCatalyst)
        AppStore.requestReview(in: scene)
        #endif
    }

    private func openFeedback() {
        guard let sheet = activeSheet, sheet.presentedViewController == nil else { return }
        WhatsNewGate.recordReviewAction()
        sheet.present(UIHostingController(rootView: InkBotScaledRoot(FeedbackPreviewSheet())), animated: true)
    }
}

private struct FeedbackPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            InkBotFeedbackView()
                .navigationTitle(String(localized: "Feedback"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
        }
    }
}
#endif
