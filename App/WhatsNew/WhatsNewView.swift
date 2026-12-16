// InkBot developer preview only. Never schedule a release or rating prompt in a shipping build.
#if DEBUG
import SwiftUI

struct WhatsNewView: View {
    let release: WhatsNewRelease
    let continueTitle: String
    let onContinue: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var iconSide: CGFloat = dp(60)
    @ScaledMetric(relativeTo: .headline) private var badgeSide: CGFloat = dp(40)
    @State private var appeared = false

    var body: some View {
        let _ = Theme.touch()
        ScrollView {
            VStack(spacing: 0) {
                header
                    .padding(.top, dp(24))
                    .padding(.bottom, dp(24))

                VStack(alignment: .leading, spacing: dp(16)) {
                    ForEach(Array(release.features.enumerated()), id: \.element.id) { index, feature in
                        featureRow(feature)
                            .opacity(appeared || InkBotMotion.reduced ? 1 : 0)
                            .offset(y: appeared || InkBotMotion.reduced ? 0 : dp(12))
                            .animation(
                                InkBotMotion.swiftUI(.easeOut(duration: InkBotMotion.move).delay(Double(index) * 0.055), fades: true),
                                value: appeared
                            )
                    }
                }
                .padding(.bottom, dp(20))
            }
            .frame(maxWidth: dp(460))
            .padding(.horizontal, dp(24))
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
        .overlay(alignment: .topTrailing) {
            WhatsNewCloseButton(action: onClose)
                .padding(.top, dp(16))
                .padding(.trailing, dp(16))
        }
        .background(Color.inkBotPage.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .onAppear {
            guard !appeared else { return }
            InkBotMotion.withAnimation(.easeOut(duration: InkBotMotion.move), fades: true) {
                appeared = true
            }
        }
    }

    private var header: some View {
        VStack(spacing: dp(10)) {
            if !typeSize.isAccessibilitySize {
                let side = min(iconSide, 76)
                InkBotAppMark(side: side)
                    .overlay {
                        RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous)
                            .strokeBorder(Color(uiColor: InkBotPalette.cardEdge), lineWidth: InkBotShape.hairline)
                    }
                    .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
                    .padding(.bottom, dp(4))
            }

            Text("Version \(release.versionLabel)")
                .font(Font.inkBot(.caption, weight: .semibold))
                .foregroundStyle(Color.inkBotTintText)
                .padding(.horizontal, dp(12))
                .padding(.vertical, dp(4))
                .background(Color.inkBotTint.opacity(0.12), in: InkBotPill())
                .accessibilityIdentifier("whats-new.version")

            Text(release.title)
                .font(Font.inkBot(.largeTitle, weight: .inkBotBold))
                .foregroundStyle(Color.inkBotLabel)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("whats-new.title")

            Text(release.subtitle)
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotLabel2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, dp(8))
                .accessibilityIdentifier("whats-new.subtitle")
        }
        .frame(maxWidth: .infinity)
    }

    private func featureRow(_ feature: WhatsNewFeature) -> some View {
        let accentColor = color(for: feature.accent)
        let corner = InkBotShape.radius(12, .tile)
        return HStack(alignment: .top, spacing: dp(14)) {
            if !typeSize.isAccessibilitySize {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(accentColor.opacity(0.12))
                    .frame(width: min(badgeSide, 52), height: min(badgeSide, 52))
                    .overlay {
                        Image(systemName: feature.symbol)
                            .inkBotSymbolFont(19, weight: .semibold, cap: 24)
                            .foregroundStyle(accentColor)
                    }
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: dp(4)) {
                Text(feature.title)
                    .font(Font.inkBot(.headline))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                Text(feature.detail)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("whats-new.feature.\(feature.id)")
    }

    private var footer: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [Color.inkBotPage.opacity(0), Color.inkBotPage],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: dp(18))
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                Button {
                    Haptics.play(.light)
                    onContinue()
                } label: {
                    Text(continueTitle)
                        .font(Font.inkBot(.headline))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, dp(10))
                }
                .inkBotGlassProminentButtonStyle()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("whats-new.continue")
                .frame(maxWidth: dp(460))
                .padding(.horizontal, dp(24))
                .padding(.top, dp(6))
                .padding(.bottom, dp(14))
            }
            .frame(maxWidth: .infinity)
            .background(Color.inkBotPage.ignoresSafeArea(edges: .bottom))
        }
    }

    private func color(for accent: WhatsNewFeature.Accent) -> Color {
        switch accent {
        case .tint: Color.inkBotTint
        case .emerald: Color.inkBotGreen
        case .amber: Color.inkBotOrange
        case .indigo: Color(red: 0.36, green: 0.45, blue: 0.95)
        case .violet: Color(red: 0.65, green: 0.40, blue: 0.95)
        }
    }
}

/// Shared circular dismiss button for the What's New and Review screens.
struct WhatsNewCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            Image(systemName: "xmark")
                .inkBotSymbolFont(14, weight: .semibold, cap: 18)
                .foregroundStyle(Color.inkBotLabel2)
                .frame(width: dp(32), height: dp(32))
                .background(Color.inkBotFill3, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("whats-new.close")
    }
}
#endif
