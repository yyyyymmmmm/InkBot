// InkBot developer preview only. Never schedule a release or rating prompt in a shipping build.
#if DEBUG
import SwiftUI

struct AppReviewView: View {
    let onRequestRating: () -> Void
    let onSendFeedback: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var laurelSize: CGFloat = 46
    @ScaledMetric(relativeTo: .title2) private var heroStarSize: CGFloat = 24
    @State private var hasRequestedReview = false
    @State private var appeared = false

    private static let starAmber = Color(red: 0.96, green: 0.65, blue: 0.14)
    private static let glowWarm = Color(red: 0.85, green: 0.44, blue: 0.11)

    var body: some View {
        let _ = Theme.touch()
        ZStack {
            Color.inkBotPage.ignoresSafeArea()
            ambientGlow

            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 26)

                    laurelHero
                        .padding(.top, dp(20))
                        .padding(.bottom, dp(20))

                    VStack(spacing: dp(10)) {
                        Text("Help Us Grow")
                            .font(Font.inkBot(.largeTitle, weight: .inkBotBold))
                            .foregroundStyle(Color.inkBotLabel)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("review.title")

                        Text("Enjoying InkBot? A quick rating on the App Store helps more people discover it.")
                            .font(Font.inkBot(.subheadline))
                            .foregroundStyle(Color.inkBotLabel2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: dp(320))
                            .accessibilityIdentifier("review.subtitle")
                    }
                    .padding(.horizontal, dp(24))
                    .padding(.bottom, dp(24))

                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActions
        }
        .overlay(alignment: .topTrailing) {
            WhatsNewCloseButton(action: onClose)
                .padding(.top, dp(16))
                .padding(.trailing, dp(16))
        }
        .opacity(appeared || InkBotMotion.reduced ? 1 : 0)
        .onAppear {
            guard !appeared else { return }
            InkBotMotion.withAnimation(.easeOut(duration: InkBotMotion.move), fades: true) {
                appeared = true
            }
        }
    }

    private var ambientGlow: some View {
        GeometryReader { proxy in
            let dark = colorScheme == .dark
            RadialGradient(
                stops: [
                    .init(color: Self.glowWarm.opacity(dark ? 0.50 : 0.16), location: 0),
                    .init(color: Self.starAmber.opacity(dark ? 0.20 : 0.06), location: 0.45),
                    .init(color: Color.clear, location: 1),
                ],
                center: UnitPoint(x: 0.5, y: 1.04),
                startRadius: 16,
                endRadius: min(proxy.size.width * 0.85, 340)
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    private var laurelHero: some View {
        HStack(spacing: dp(10)) {
            Image(systemName: "laurel.leading")
                .font(Font.inkBotSystem(size: min(laurelSize, 58), weight: .regular))
                .foregroundStyle(Color.inkBotLabel)

            HStack(spacing: dp(6)) {
                ForEach(0..<5, id: \.self) { _ in
                    Image(systemName: "star.fill")
                        .font(Font.inkBotSystem(size: min(heroStarSize, 32), weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                }
            }

            Image(systemName: "laurel.trailing")
                .font(Font.inkBotSystem(size: min(laurelSize, 58), weight: .regular))
                .foregroundStyle(Color.inkBotLabel)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("5 out of 5 stars")
        .accessibilityIdentifier("review.hero-stars")
    }

    private var bottomActions: some View {
        VStack(spacing: dp(12)) {
            Button {
                Haptics.play(.light)
                onSendFeedback()
            } label: {
                Text("Not happy? Send feedback")
                    .font(Font.inkBot(.footnote, weight: .medium))
                    .foregroundStyle(Color.inkBotLabel2)
                    .padding(.vertical, dp(4))
                    .padding(.horizontal, dp(8))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("review.feedback")

            Button {
                Haptics.play(.light)
                if hasRequestedReview {
                    onClose()
                } else {
                    onRequestRating()
                    InkBotMotion.withAnimation(.easeInOut(duration: InkBotMotion.fade), fades: true) {
                        hasRequestedReview = true
                    }
                }
            } label: {
                Text(hasRequestedReview ? String(localized: "Done") : String(localized: "Continue"))
                    .font(Font.inkBot(.headline))
                    .foregroundStyle(Color.inkBotPage)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, dp(16))
                    .background(Color.inkBotLabel, in: InkBotPill())
                    .contentShape(InkBotPill())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(hasRequestedReview ? "review.write" : "review.continue")
        }
        .frame(maxWidth: dp(460))
        .padding(.horizontal, dp(24))
        .padding(.top, dp(10))
        .padding(.bottom, dp(16))
        .frame(maxWidth: .infinity)
    }
}
#endif
