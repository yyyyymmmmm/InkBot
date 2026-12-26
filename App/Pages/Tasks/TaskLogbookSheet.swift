// Unified Completed Logbook for Tasks: all completed work across lists, grouped by Today, Yesterday,
// This Week, Earlier This Month, and month headings, searchable with quick open or reopen.

import SwiftUI
import UIKit

enum TaskLogbookSheet {
    static func make(store: TasksStore, bots: [Bot], onOpen: @escaping (String) -> Void) -> UIViewController {
        let host = UIHostingController(rootView: InkBotScaledRoot(TaskLogbookView(store: store, bots: bots, onOpen: onOpen)))
        let nav = ChatSheet.wrap(host, title: String(localized: "Completed Logbook"), detents: [.large()])
        nav.sheetPresentationController?.selectedDetentIdentifier = .large
        return nav
    }
}

struct TaskLogbookView: View {
    let store: TasksStore
    let bots: [Bot]
    var onOpen: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var groups: [TodoLogbookGroup] {
        TodoViews.logbook(store.tasks, query: query)
    }

    private func listName(_ id: String?) -> String? {
        id.flatMap { id in store.sections.first { $0.id == id }?.name }
    }

    private func botName(_ profile: String?) -> String {
        PagesNames.botName(profile ?? "default", bots: bots)
    }

    private func finishedLabel(_ task: TodoTask) -> String {
        let stamp = task.doneAt ?? task.updatedAt ?? task.createdAt
        guard let at = TodoDates.moment(stamp) else { return "" }
        let day = TodoWords.day(at, now: Date())
        if day == "Today" || day == "Yesterday" { return TodoWords.clock(at) }
        return day
    }

    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return List {
            if groups.isEmpty {
                Section {
                    VStack(spacing: dp(8)) {
                        Image(systemName: searching ? "magnifyingglass" : "checkmark.circle")
                            .font(Font.inkBot(.largeTitle))
                            .foregroundStyle(Color.inkBotLabel3)
                        Text(searching ? String(localized: "No Matching Tasks") : String(localized: "No Completed Tasks"))
                            .font(Font.inkBot(.headline))
                            .foregroundStyle(Color.inkBotLabel)
                        Text(!searching
                             ? String(localized: "Tasks you and your bots finish show up here, grouped by when they were done.")
                             : String(localized: "Try a different word or clear your search."))
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, dp(36))
                    .listRowBackground(Color.clear)
                }
            } else {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.tasks) { task in
                            row(task)
                        }
                    } header: {
                        InkBotSectionLabel { Text("\(group.title)  \(group.tasks.count)") }
                    }
                    .inkBotSheetRows()
                }
            }
        }
        .inkBotGroupedPage()
        .searchable(text: $query, prompt: String(localized: "Search Completed Tasks"))
        .accessibilityIdentifier("tasks.logbook")
    }

    private func row(_ task: TodoTask) -> some View {
        let compact = !DeviceWord.isMac && InkBotListStyle.compact
        let when = finishedLabel(task)
        return HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
            Button {
                PagesHaptics.selection()
                Task { if await !store.setDone(task.id, false) { PagesHaptics.error() } }
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(Font.inkBot(.title3, weight: .light))
                    .foregroundStyle(Color.inkBotTint)
                    .frame(minWidth: DeviceWord.isMac ? dp(24) : 44, minHeight: DeviceWord.isMac ? dp(24) : 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reopen \(task.title)")
            .accessibilityIdentifier("tasks.logbook.reopen.\(task.id)")

            Button {
                PagesHaptics.selection()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onOpen(task.id) }
            } label: {
                VStack(alignment: .leading, spacing: InkBotListStyle.textGap) {
                    Text(task.title.isEmpty ? String(localized: "Untitled Task") : task.title)
                        .font(Font.inkBot(compact ? .subheadline : .body, weight: .medium))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    let meta = metadataLine(task)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(Font.inkBot(compact ? .footnote : .subheadline))
                            .foregroundStyle(Color.inkBotLabel2)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    if typeSize.isAccessibilitySize, !when.isEmpty {
                        Text(when).font(Font.inkBot(.footnote)).monospacedDigit().foregroundStyle(Color.inkBotLabel2)
                    }
                }
                .frame(minHeight: DeviceWord.isMac ? dp(24) : 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !typeSize.isAccessibilitySize, !when.isEmpty {
                Text(when)
                    .font(Font.inkBot(.footnote))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, dp(2))
        .accessibilityIdentifier("tasks.logbook.row.\(task.id)")
    }

    private func metadataLine(_ task: TodoTask) -> String {
        var parts: [String] = []
        if let list = listName(task.section) { parts.append(list) }
        if let goalID = task.goal, let goal = store.goal(goalID), !goal.title.isEmpty { parts.append(goal.title) }
        if task.helper != nil { parts.append(TodoViews.who(task, botName: botName)) }
        return parts.joined(separator: " · ")
    }
}
