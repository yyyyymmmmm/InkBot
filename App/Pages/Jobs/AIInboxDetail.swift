import SwiftUI

/// Resolves by identity so an approval that closes elsewhere immediately loses its actions.
struct AIInboxDetail: View {
    let inbox: AIInbox
    let id: String
    let canViewJob: Bool
    let onOpen: (AIInbox.Item) -> Void
    let onJob: (CronInboxItem) async -> Bool

    @Environment(\.scenePhase) private var phase
    @State private var answer: String?
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var openingJob = false
    @State private var jobFailed = false

    var body: some View {
        let item = inbox.items.first { $0.id == id }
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
                    Section("Result") {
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
                            selectable(answer)
                        } else {
                            Text("No Result Available").foregroundStyle(Color.inkBotLabel2)
                            Button("Try Again") { attempt += 1 }
                        }
                    }
                    .task(id: run.running ? -1 : attempt) {
                        guard !run.running else { return }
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
                }

                Section {
                    if let run = item.run {
                        if !run.running {
                            Button("Ask a Follow-Up") { onOpen(item) }
                                .accessibilityIdentifier("ai-inbox.follow-up")
                        }
                        if canViewJob && !run.jobId.isEmpty {
                            Button("View Scheduled Task") {
                                openingJob = true
                                Task {
                                    jobFailed = !(await onJob(run))
                                    openingJob = false
                                }
                            }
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
        .accessibilityIdentifier("ai-inbox.detail")
    }

    private func selectable(_ text: String) -> some View {
        Text(verbatim: text).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, dp(4))
    }
}