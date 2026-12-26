// [offline] The offline screen (docs/spec/3x-offline.md §3.5–§3.7), the web app's `showOffline` (`src/main.ts:285-388`)
// built like the sign-in screen so the icon, type and buttons match: icon, cause title, recovery words, a card naming
// the gateway, Try Again / Change Address or Sign In / Sign In Again / Switch to another saved gateway, and the status line. Centred when it fits;
// at large text sizes it scrolls from the top. Dynamic colours only (§3.3).

import SwiftUI
import UIKit

struct OfflineView: View {
    let model: OfflineScreenModel
    var onTryAgain: () -> Void = {}
    var onDifferentGateway: () -> Void = {}
    var onSignInAgain: () -> Void = {}
    var onSwitch: (String) -> Void = { _ in }
    /// DEBUG: UI tests read the visible countdown (VoiceOver never hears the number).
    var exposesStatus = false
    @ScaledMetric(relativeTo: .body) private var buttonHeight: CGFloat = dp(34)
    @AccessibilityFocusState private var statusFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                        .padding(.bottom, dp(InkBotSpacing.sectionGap))
                    if let card = model.card {
                        cardView(card)
                            .padding(.bottom, dp(InkBotSpacing.sectionGap))
                    }
                    buttons
                    status
                        .padding(.top, dp(20))
                }
                .frame(maxWidth: dp(440))
                .padding(.horizontal, dp(InkBotSpacing.inset(proxy.size.width - proxy.safeAreaInsets.leading - proxy.safeAreaInsets.trailing)))
                .padding(.vertical, dp(32))
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.inkBotPage.ignoresSafeArea())
    }

    private var header: some View {
        VStack(spacing: dp(InkBotSpacing.fieldGap)) {
            InkBotConnectionMark(side: dp(86))
                .padding(.bottom, dp(6))
            Text(model.screen.title)
                .font(Font.inkBot(.title2, weight: .inkBotBold))
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("offline.title")
            Text(model.screen.recovery)
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotLabel2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: dp(360))
                .textSelection(.enabled)   // a setting's exact name (HERMES_DASHBOARD_PUBLIC_URL) can be copied
                .accessibilityIdentifier("offline.recovery")
        }
    }

    private func cardView(_ card: OfflineCopy.Card) -> some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(card.name)
                .font(Font.inkBot(.headline))
                .foregroundStyle(Color.inkBotLabel)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("offline.card.name")
            if !card.detail.isEmpty {
                Text(card.detail)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("offline.card.detail")
            }
        }
        .lineSpacing(2)
        .padding(dp(InkBotSpacing.cardInset))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: InkBotPalette.groupedCard), in: RoundedRectangle(cornerRadius: InkBotShape.radius(16, .card), style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("offline.card")
    }

    private var buttons: some View {
        VStack(spacing: dp(12)) {
            Button(action: onTryAgain) { buttonLabel(OfflineCopy.tryAgain) }
                .inkBotGlassProminentButtonStyle()
                .tint(Color.inkBotTint)
                .disabled(!model.tryAgainEnabled)
                .accessibilityIdentifier("offline.try-again")
            if model.showsDifferentGateway {
                Button(action: onDifferentGateway) { buttonLabel(OfflineCopy.differentGateway) }
                    .inkBotGlassButtonStyle()
                    .accessibilityIdentifier("offline.different-gateway")
            }
            if model.showsSignInAgain {
                Button(action: onSignInAgain) { buttonLabel(OfflineCopy.signInAgain) }
                    .inkBotGlassButtonStyle()
                    .accessibilityIdentifier("offline.sign-in-again")
            }
            ForEach(model.otherGateways) { other in
                Button { onSwitch(other.id) } label: { buttonLabel(OfflineCopy.switchTo(other.title)) }
                    .inkBotGlassButtonStyle()
                    .accessibilityIdentifier("offline.switch")
            }
        }
        .controlSize(.large)
    }

    private func buttonLabel(_ title: String) -> some View {
        Text(title)
            .font(Font.inkBot(.headline))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: buttonHeight)
    }

    /// The countdown is redrawn from the due date; VoiceOver gets the fixed words and never a number that would be
    /// wrong by the time it is read.
    private var status: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let words = model.statusText(now: context.date)
            HStack(spacing: dp(8)) {
                if model.connecting, model.problem == nil { ProgressView().controlSize(.small) }
                Text(words)
                    .font(Font.inkBot(.footnote))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: dp(22))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spokenStatus)
            .accessibilityValue(exposesStatus ? words : "")
            .accessibilityHidden(model.spokenStatus.isEmpty)
            .accessibilityIdentifier("offline.status")
            .accessibilityFocused($statusFocused)
        }
        .onChange(of: model.focusRequests) { _, _ in statusFocused = true }
    }
}
