import SwiftUI
import UIKit

/// Resolves by identity so an approval that closes elsewhere immediately loses its actions.
struct AIInboxDetail: View {
    let inbox: AIInbox
    let id: String
    let canViewJob: Bool
    let onOpen: (AIInbox.Item) -> Void
    let onJob: (CronInboxItem) async -> Bool

    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var answer: String?
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var openingJob = false
    @State private var jobFailed = false

    var body: some View {
        let item = inbox.items.first { $0.id == id }
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                if let item {
                    phoneDetail(item)
                } else {
                    InkBotEmptyStateView(symbol: "tray", title: String(localized: "Notification Unavailable"), text: nil)
                }
            } else {
                groupedDetail(item).accessibilityIdentifier("ai-inbox.detail")
            }
        }
        .task(id: item?.run?.running == false ? attempt : -1) {
            guard let run = item?.run, !run.running else { return }
            if UIDevice.current.userInterfaceIdiom == .phone, answer != nil { return }
            loading = true
            failed = false
            do {
                let result = try await inbox.result(for: run)
                guard !Task.isCancelled else { return }
                answer = result
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                inbox.syncApprovals()
                guard let current = inbox.items.first(where: { $0.id == id }) else { return }
                if let run = current.run {
                    guard run.running else { return }
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                    await inbox.refresh(profile: run.profile)
                } else {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
        }
    }

    private func phoneDetail(_ item: AIInbox.Item) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: InkBotSpacing.cardInset) {
                VStack(alignment: .leading, spacing: InkBotSpacing.fieldGap) {
                    Text(verbatim: item.subject)
                        .font(Font.inkBot(.title2, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                        .accessibilityAddTraits(.isHeader)
                    let byline = metadata(item)
                    if !byline.isEmpty {
                        Text(verbatim: byline).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
                if inbox.failedReads[id] != nil { AIInboxReadError(inbox: inbox) }
                if let run = item.run {
                    // Replace the delivery preview in place when its original answer arrives.
                    if answer == nil && !item.preview.isEmpty { selectable(item.preview) }
                    result(run, phone: true)
                } else if !item.preview.isEmpty {
                    // Approval descriptions must remain literal, including commands and punctuation.
                    selectable(item.preview)
                }
                if jobFailed { Text("Scheduled Task Unavailable").foregroundStyle(Color.inkBotLabel2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(InkBotSpacing.sectionGap)
        }
        .accessibilityIdentifier("ai-inbox.detail")
        .safeAreaInset(edge: .bottom, spacing: 0) { phoneActions(item) }
        .background(Color.inkBotPage)
    }

    private func metadata(_ item: AIInbox.Item) -> String {
        var parts: [String] = []
        if !item.profile.isEmpty { parts.append(inbox.name(for: item.profile)) }
        if let date = item.date { parts.append(date.formatted(date: .abbreviated, time: .shortened)) }
        if item.archived { parts.append(String(localized: "Archived")) }
        else if item.needsAction && item.run != nil { parts.append(CronInboxView.Filter.action.phoneTitle) }
        return parts.joined(separator: " · ")
    }

    private func phoneActions(_ item: AIInbox.Item) -> some View {
        HStack(spacing: InkBotSpacing.itemGap) {
            if let run = item.run, !run.running {
                Button("Ask a Follow-Up") { onOpen(item) }
                    .buttonStyle(InkBotButtonStyle(.primary, size: .large, fullWidth: true))
                    .accessibilityIdentifier("ai-inbox.follow-up")
            } else if item.run == nil, item.storedSessionId?.isEmpty == false {
                Button("Open Chat") { onOpen(item) }
                    .buttonStyle(InkBotButtonStyle(.primary, size: .large, fullWidth: true))
                    .accessibilityIdentifier("ai-inbox.open-chat")
            } else {
                Spacer(minLength: 0)
            }
            Menu {
                if let run = item.run {
                    if canViewJob && !run.jobId.isEmpty {
                        Button("View Scheduled Task", systemImage: "calendar") { openJob(run) }
                            .disabled(openingJob)
                    }
                    Button(item.actionLabel, systemImage: item.needsAction ? "flag.slash" : "flag") {
                        inbox.toggleAction(item)
                    }
                }
                Button(item.readLabel, systemImage: item.unread ? "envelope.open" : "envelope.badge") {
                    Task { await inbox.setRead(item, read: item.unread) }
                }
                Button(item.archiveLabel, systemImage: item.archived ? "tray" : "archivebox") {
                    inbox.toggleArchive(item)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: InkBotSpacing.iconSlot, height: InkBotSpacing.iconSlot)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "More"))
            .accessibilityIdentifier("ai-inbox.more")
        }
        .padding(.horizontal, InkBotSpacing.sectionGap)
        .padding(.vertical, InkBotSpacing.controlGap)
        .background(Color.inkBotPage)
    }

    private func openJob(_ run: CronInboxItem) {
        guard !openingJob else { return }
        openingJob = true
        jobFailed = false
        Task {
            jobFailed = !(await onJob(run))
            openingJob = false
        }
    }

    @ViewBuilder private func result(_ run: CronInboxItem, phone: Bool) -> some View {
        if run.running {
            Text("Running").foregroundStyle(Color.inkBotLabel2)
            Button("Refresh") { Task { await inbox.refresh(profile: run.profile) } }
            if inbox.failed(profile: run.profile) { Text("Couldn’t Load Inbox") }
        } else if loading {
            ProgressView()
        } else if failed {
            InkBotBanner(tone: .danger, title: String(localized: "Couldn’t Load Result"),
                         actionTitle: String(localized: "Try Again"), onAction: { attempt += 1 })
        } else if let answer {
            if phone {
                AttributedTextView(text: PagesMarkdown.attributed(answer, category: UIContentSizeCategory(typeSize)))
            } else {
                selectable(answer)
            }
        } else {
            Text("No Result Available").foregroundStyle(Color.inkBotLabel2)
            Button("Try Again") { attempt += 1 }
        }
    }

    private func groupedDetail(_ item: AIInbox.Item?) -> some View {
        List {
            if let item {
                Section {
                    VStack(alignment: .leading, spacing: dp(6)) {
                        Text(item.run?.jobName ?? String(localized: "Approval needed"))
                            .font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel)
                        if !item.profile.isEmpty {
                            Text(inbox.name(for: item.profile)).font(Font.inkBot(.body))
                        }
                        if let date = item.date {
                            Text(date.formatted(date: .long, time: .shortened))
                                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    .padding(.vertical, dp(4))
                } header: { Text(item.run == nil ? String(localized: "Approvals") : String(localized: "Scheduled Run")) }

                if inbox.failedReads[id] != nil { AIInboxReadError(inbox: inbox) }
                if !item.preview.isEmpty && answer != item.preview {
                    Section("Summary") { selectable(item.preview) }
                }
                if let run = item.run {
                    Section("Result") { result(run, phone: false) }
                }

                Section {
                    if let run = item.run {
                        if !run.running {
                            Button("Ask a Follow-Up") { onOpen(item) }
                                .accessibilityIdentifier("ai-inbox.follow-up")
                        }
                        if canViewJob && !run.jobId.isEmpty {
                            Button("View Scheduled Task") { openJob(run) }
                                .disabled(openingJob)
                            if jobFailed { Text("Scheduled Task Unavailable").foregroundStyle(Color.inkBotLabel2) }
                        }
                    } else if item.storedSessionId?.isEmpty == false {
                        Button("Open Chat") { onOpen(item) }
                    }
                }
                Section {
                    if item.run != nil {
                        Button(item.actionLabel) { inbox.toggleAction(item) }
                    }
                    Button(item.archiveLabel) { inbox.toggleArchive(item) }
                }
            } else {
                Text("Notification Unavailable").foregroundStyle(Color.inkBotLabel2)
            }
        }
        .settingsList()
    }

    private func selectable(_ text: String) -> some View {
        Text(verbatim: text).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, dp(4))
    }
}
