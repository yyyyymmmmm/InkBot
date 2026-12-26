import SwiftUI
import UIKit

extension ToolCallSettings {
    /// The screenshot harness hosts a standalone sheet. The regular settings page embeds these sections directly.
    @MainActor static func makeScreen(inSheet: Bool = false) -> UIViewController {
        let host = UIHostingController(rootView: InkBotScaledRoot(ToolCallsSettingsView(inSheet: inSheet)))
        host.title = String(localized: "Work Activity")
        host.navigationItem.largeTitleDisplayMode = .never
        return host
    }
}

struct ToolCallsSettingsView: View {
    var inSheet = false

    var body: some View {
        Form { WorkActivitySections().inkBotMacSettingsRowInsets() }
            .inkBotSettingsSpacing()
            .inkBotMacForm(settings: !inSheet)
            .inkBotGroupedPage()
            .navigationTitle("Work Activity")
    }
}

struct WorkActivitySections: View {
    var revealed: String?
    // Observe changes from other windows and preference sync. Write via the original setter so existing chats
    // receive the same notification, and returning to the default removes the stored override.
    @AppStorage(ToolCallSettings.afterReplyKey) private var savedVisibility = ToolCallsAfterReply.keep.rawValue

    private var showsSummary: Bool { savedVisibility != ToolCallsAfterReply.hide.rawValue }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { showsSummary }, set: { enabled in
                guard enabled != showsSummary else { return }
                ToolCallSettings.showsSummary = enabled
                Haptics.play(.selection)
            })) {
                SettingsRowLabel(title: SettingsSearch.workSummaryLabel, systemImage: "square.3.layers.3d")
            }
            .accessibilityIdentifier("settings.work-summary")
            .revealRow(ChatSettingsRows.workSummary, revealed)
        } header: {
            InkBotSectionLabel { Text("Work Activity") }
        } footer: {
            InkBotSectionFooter {
                Text("You can still review steps in More. Approvals and errors stay visible.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Section {
            VStack(alignment: .leading, spacing: dp(8)) {
                if showsSummary {
                    WorkSummaryExample()
                        .transition(.opacity)
                }
                Text("Weekly report sent to the product group.")
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, dp(12))
                    .padding(.vertical, dp(8))
                    .background(Color.inkBotBotBubble, in: RoundedRectangle(cornerRadius: dp(14), style: .continuous))
                    .accessibilityIdentifier("settings.work-example.reply")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, dp(6))
            .animation(InkBotMotion.sandEase(), value: showsSummary)
        } header: {
            InkBotSectionLabel { Text("After completion") }
        }
    }
}

/// An illustrative, local disclosure. Never reads from a real chat, runs a tool, or sends a message.
private struct WorkSummaryExample: View {
    @State private var expanded = false
    private static let steps = [
        String(localized: "Reviewed the request"),
        String(localized: "Read the feedback sheet"),
        String(localized: "Merged duplicate feedback"),
        String(localized: "Created the weekly report"),
        String(localized: "Confirmed sending"),
        String(localized: "Sent the report"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded = true
            } label: {
                HStack(spacing: dp(8)) {
                    Image(systemName: "list.bullet")
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityHidden(true)
                    Text("Work process")
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    SettingsChevron()
                }
                .foregroundStyle(Color.inkBotLabel2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: "Shows every step"))
            .accessibilityIdentifier("settings.work-example")
            .sheet(isPresented: $expanded) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: dp(16)) {
                            ForEach(Self.steps.indices, id: \.self) { index in
                                HStack(alignment: .firstTextBaseline, spacing: dp(12)) {
                                    Image(systemName: "checkmark.circle")
                                        .foregroundStyle(Color.inkBotGreen)
                                        .accessibilityHidden(true)
                                    Text(Self.steps[index])
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("settings.work-example.steps")
                    }
                    .navigationTitle("Work process")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { expanded = false } label: { Label("Close", systemImage: "xmark") }
                                .accessibilityIdentifier("settings.work-example.close")
                        }
                    }
                }
                .inkBotGlassSheetPage()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }
}

/// Whether segment labels fit a row on this screen at the current text size (each segment equal width, 12 pt padding).
enum SegmentFit {
    @MainActor static func fits(_ labels: [String]) -> Bool {
        let font = InkBotFont.preferred(.subheadline)
        // [m9/ipad] In a pane or a resized window: the pane's width, not the screen's.
        let width = (ChatViewController.openingSize?.width ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }.first ?? 390) - 72
        let segment = width / CGFloat(max(1, labels.count))
        return labels.allSatisfy { ($0 as NSString).size(withAttributes: [.font: font]).width + dp(24) <= segment }
    }
}
