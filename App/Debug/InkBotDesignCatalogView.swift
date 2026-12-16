// [design-system] DEBUG-only interactive Design System Catalog (Storybook equivalent for native SwiftUI/UIKit).
// Open with `-InkBotDebugDesignCatalog YES` to inspect all shared primitives (`InkBotButton`, `InkBotBadge`, `InkBotBanner`,
// `InkBotDelayedProgressView`, `InkBotSkeleton`, `InkBotField`, `InkBotConfirmDialog`, `InkBotStableLabel`) across live Skin /
// Desktop Look / High Contrast combinations. Compiled out of Release.

#if DEBUG
import SwiftUI
import UIKit

struct InkBotDesignCatalogView: View {
    @State private var originalSide: ThemeSide?
    @State private var scopeActive = true
    @State private var refreshFailed = true
    @State private var showConfirm = false
    @State private var demoText = "https://example.com"
    @State private var stableSwapped = false
    @State private var asyncCount = 0

    private var theme: Theme { Theme.shared }

    var body: some View {
        let _ = Theme.touch()
        List {
            themeControlsSection
            examplesSection
            badgesSection
            buttonsSection
            bannersSection
            fieldsSection
            loadingSection
        }
        .inkBotGroupedPage()
        .listStyle(.insetGrouped)
        .navigationTitle("Design System")
        .onAppear { if originalSide == nil { originalSide = theme.state.side } }
        .onDisappear {
            if let originalSide, originalSide != theme.state.side {
                theme.follow(openClaw: originalSide == .openClaw)
            }
        }
        .inkBotConfirmDialog(
            isPresented: $showConfirm,
            title: "Reset Demo Workspace?",
            message: "This clears temporary items for Ivy on example.com. You can run it again anytime.",
            confirmTitle: "Reset",
            pendingTitle: "Resetting…",
            tone: .danger
        ) {
            try? await Task.sleep(for: .milliseconds(700))
            return true
        }
    }

    private var themeControlsSection: some View {
        Section {
            Picker("Gateway family", selection: Binding(
                get: { theme.state.side },
                set: { theme.follow(openClaw: $0 == .openClaw) }
            )) {
                Text("Hermes").tag(ThemeSide.hermes)
                Text("OpenClaw").tag(ThemeSide.openClaw)
            }
            .inkBotMenuPicker()
            Toggle(theme.state.side.lookName, isOn: Binding(
                get: { theme.state.desktopLook },
                set: { theme.setDesktopLook($0) }
            ))
            Toggle("High Contrast", isOn: Binding(
                get: { theme.state.highContrast },
                set: { theme.setHighContrast($0) }
            ))
            Picker("Skin", selection: Binding(
                get: { theme.state.skinID },
                set: { theme.pick(skin: $0) }
            )) {
                ForEach(theme.state.side.skins, id: \.id) { skin in
                    Text(skin.label).tag(skin.id)
                }
            }
            .inkBotMenuPicker()
        } header: {
            InkBotSectionLabel { Text("Live Theme Matrix") }
        } footer: {
            InkBotSectionFooter { Text("Flip looks, skins, and contrast to verify every primitive updates cleanly.") }
        }
    }

    private var examplesSection: some View {
        Section {
            if refreshFailed {
                InkBotBanner(tone: .danger, title: "Couldn’t refresh", message: "Showing your last saved list.",
                         recordError: false, actionTitle: "Try Again", onAction: { refreshFailed = false })
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            } else {
                Button("Show refresh error") { refreshFailed = true }
            }
            if scopeActive {
                VStack(alignment: .leading, spacing: dp(InkBotSpace.s8)) {
                    PageFilterButton(text: "Ivy", identifier: "catalog.filter.bot", clearWords: "Clear bot filter") {
                        scopeActive = false
                    }
                    Text("No results for “invoice”").font(Font.inkBot(.headline))
                    Text("Try removing a filter.").foregroundStyle(Color.inkBotLabel2)
                }
            } else {
                InkBotResponsiveRow {
                    Text("Review invoice").font(Font.inkBot(.body))
                } trailing: {
                    InkBotBadge(text: "Otto", tone: .accent)
                }
                Button("Restore Ivy filter") { scopeActive = true }
            }
        } header: {
            InkBotSectionLabel { Text("Recovery and filters") }
        }
    }

    private var buttonsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: dp(InkBotSpace.s8)) {
                InkBotResponsiveRow {
                    InkBotAsyncButton("Async Save (\(asyncCount))", symbol: "checkmark", role: .primary, size: .regular, loadingTitle: "Saving…") {
                        try? await Task.sleep(for: .milliseconds(800))
                        asyncCount += 1
                    }
                } trailing: {
                    Button {
                        stableSwapped.toggle()
                    } label: {
                        InkBotStableLabel(active: stableSwapped ? "Subscribed" : "Subscribe", candidates: ["Subscribe", "Subscribed"])
                    }
                    .buttonStyle(InkBotButtonStyle(.secondary, size: .regular))
                }
                Button("Confirm Dialog…") { showConfirm = true }
                    .buttonStyle(InkBotButtonStyle(.destructive, size: .small))
            }
            .padding(.vertical, dp(InkBotSpace.s4))
        } header: {
            InkBotSectionLabel { Text("Buttons & Stable Labels") }
        }
    }

    private var badgesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: dp(InkBotSpace.s8)) {
                ForEach(InkBotBadgeStyle.allCases, id: \.self) { style in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: dp(InkBotSpace.s6)) {
                            ForEach(InkBotTone.allCases, id: \.self) { tone in
                                InkBotBadge(text: tone.rawValue.capitalized, tone: tone, style: style, showsDot: true)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, dp(InkBotSpace.s4))
        } header: {
            InkBotSectionLabel { Text("Badges & Tones") }
        }
    }

    private var bannersSection: some View {
        Section {
            VStack(spacing: dp(InkBotSpace.s8)) {
                InkBotBanner(tone: .accent, title: "Ready for Ivy", message: "Connected cleanly to example.com.", recordError: false)
                InkBotBanner(tone: .success, title: "Backup Saved", message: "All workspace settings synced.", recordError: false)
                InkBotBanner(tone: .warning, title: "Slow Gateway", message: "Responses are taking longer than usual.", recordError: false)
                InkBotBanner(
                    tone: .danger,
                    title: "Couldn’t Sync",
                    message: "The gateway timed out.",
                    detail: "HTTP 504 on https://example.com/api/sync?token=secret123",
                    recordError: false
                )
            }
            .padding(.vertical, dp(InkBotSpace.s4))
        } header: {
            InkBotSectionLabel { Text("Banners & Error References") }
        }
    }

    private var fieldsSection: some View {
        Section {
            VStack(spacing: dp(InkBotSpace.s12)) {
                InkBotField(label: "Gateway Address", description: "Always uses HTTPS for remote hosts.", required: true) {
                    TextField("https://example.com", text: $demoText)
                        .font(Font.inkBotMono(.body))
                        .padding(dp(InkBotSpace.s8))
                        .background(Color.inkBotControl, in: RoundedRectangle(cornerRadius: InkBotShape.radius(dp(InkBotRadius.control), .field)))
                }
                InkBotField(label: "Access Token", error: "Token expired. Sign in again to refresh.") {
                    Text("••••••••••••")
                        .font(Font.inkBotMono(.body))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(dp(InkBotSpace.s8))
                        .background(Color.inkBotControl, in: RoundedRectangle(cornerRadius: InkBotShape.radius(dp(InkBotRadius.control), .field)))
                }
                InkBotResponsiveRow {
                    VStack(alignment: .leading, spacing: dp(InkBotSpace.s2)) {
                        Text("Otto Gateway")
                            .font(Font.inkBot(.body, weight: .semibold))
                        Text("Adapts to narrow panes automatically")
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                } trailing: {
                    InkBotBadge(text: "Connected", tone: .success, showsDot: true)
                }
            }
            .padding(.vertical, dp(InkBotSpace.s4))
        } header: {
            InkBotSectionLabel { Text("Fields & Responsive Rows") }
        }
    }

    private var loadingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: dp(InkBotSpace.s12)) {
                InkBotDelayedProgressView(label: "Delayed reveal (350 ms)")
                VStack(alignment: .leading, spacing: dp(InkBotSpace.s6)) {
                    InkBotSkeletonBar(width: 160, height: dp(InkBotSpace.s14))
                    InkBotSkeletonBar(width: 240, height: dp(InkBotSpace.s12))
                }
                .inkBotSkeletonShine()
            }
            .padding(.vertical, dp(InkBotSpace.s4))
        } header: {
            InkBotSectionLabel { Text("Delayed Loaders & Skeletons") }
        }
    }
}

@MainActor enum DesignCatalogDebugHook {
    static func presentIfAsked(over presenter: UIViewController?) {
        guard UserDefaults.standard.bool(forKey: "InkBotDebugDesignCatalog"), let presenter else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let page = UIHostingController(rootView: InkBotScaledRoot(InkBotDesignCatalogView()))
            let nav = ChatSheet.wrap(page, title: "Design System")
            nav.sheetPresentationController?.selectedDetentIdentifier = .large
            var top = presenter
            while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
            top.present(nav, animated: true)
        }
    }
}
#endif
