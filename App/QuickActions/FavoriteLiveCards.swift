// [quick-actions] Native live widget cards, Mini action tiles, and collapsible Section Headers for Favorites.
// Reuses InkBot's own card grammar (`GoalRing`, `GoalTeamFaces`, `HeadImage`, `GroupAvatar`, `TasksWidgetFrame`,
// `BotList.secondLine`, `KanbanModel`, Swift Charts) with theme-aware colors and Dynamic Type scaling.

import Charts
import SwiftUI
import UIKit

// MARK: - Section Header

struct FavoriteSectionHeaderView: View {
    var title: String
    var collapsed: Bool
    var itemCount: Int
    var editing: Bool

    var body: some View {
        HStack(spacing: dp(8)) {
            // [design-study step 2] The one section header's words (`InkBotSectionTitle`): mixed case in the Native look,
            // capitals only in the Desktop Look (it forced capitals in every look); a folded section's count after it.
            InkBotSectionTitle(title.isEmpty ? "Section" : title, count: collapsed && itemCount > 0 ? itemCount : nil)
            Spacer(minLength: 8)
            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                .font(Font.inkBot(.caption, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel3)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, dp(4))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Mini Action Tile (compact 4-across launcher strip)

struct QuickTileMiniFace: View {
    var name: String
    var symbol: String
    var color: UIColor
    var dimmed = false
    var botAvatar: (profile: String, head: JSONValue?)? = nil
    var badge: FavoritesLiveModel.PageBadge? = nil
    var running = false
    var feedback: FavoritesLiveModel.ActionFeedback? = nil

    var body: some View {
        let iconSide = InkBotFont.scaled(32)
        VStack(spacing: dp(6)) {
            ZStack(alignment: .topTrailing) {
                if let botAvatar {
                    HeadImage(raw: botAvatar.head, profile: botAvatar.profile, size: iconSide)
                        .frame(width: iconSide, height: iconSide)
                } else {
                    QuickTileIcon(symbol: symbol, color: color, side: iconSide)
                }
                if running {
                    ProgressView().controlSize(.mini)
                        .padding(dp(4))
                        .background(Circle().fill(Color(uiColor: InkBotPalette.card)))
                        .offset(x: dp(6), y: -4)
                } else if let feedback {
                    Image(systemName: feedback.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(Font.inkBot(.caption2, weight: .bold))
                        .foregroundStyle(feedback.ok ? Color.inkBotGreen : Color.inkBotRed)
                        .background(Circle().fill(Color(uiColor: InkBotPalette.card)))
                        .offset(x: dp(5), y: -4)
                } else if let badge {
                    TileBadgePill(badge: badge)
                        .offset(x: dp(6), y: -4)
                }
            }
            Text(name.isEmpty ? " " : name)
                .font(Font.inkBot(.caption, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, dp(6))
        .padding(.vertical, dp(8))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - Shared Card Chrome Helpers

struct TileBadgePill: View {
    var badge: FavoritesLiveModel.PageBadge

    private var fill: Color {
        switch badge.tone {
        case .tint: Color.inkBotTint
        case .orange: Color.inkBotOrange
        case .red: Color.inkBotRed
        case .spinner: Color.inkBotFill3
        }
    }

    var body: some View {
        if badge.tone == .spinner {
            ProgressView().controlSize(.mini)
                .padding(dp(4))
                .background(Circle().fill(Color.inkBotFill3))
        } else if let text = badge.text, !text.isEmpty {
            Text(text)
                .font(Font.inkBot(.caption2, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, dp(6))
                .padding(.vertical, dp(2))
                .background(Capsule().fill(fill))
                .accessibilityHidden(true)
        } else {
            Circle().fill(fill).frame(width: dp(8), height: dp(8))
                .accessibilityHidden(true)
        }
    }
}

private struct LiveCardHeader<Trailing: View>: View {
    var symbol: String
    var tint: Color
    var title: String
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: dp(8)) {
            Image(systemName: symbol)
                .font(Font.inkBot(.footnote, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(1)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(Font.inkBot(.caption))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing()
        }
    }
}

private extension LiveCardHeader where Trailing == EmptyView {
    init(symbol: String, tint: Color, title: String, detail: String? = nil) {
        self.init(symbol: symbol, tint: tint, title: title, detail: detail, trailing: { EmptyView() })
    }
}

// MARK: - 1. Live Tasks Card

struct FavoriteTasksCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool
    var siblingNeedsYouSize: QuickTileSize? = nil
    var onOpenTask: (String) -> Void
    var onAddTask: () -> Void

    private var viewKey: String { tile.taskView?.nilIfEmpty ?? "today" }

    /// Packs as many task rows as cleanly fit inside the card's vertical budget, accounting for 1-line vs 2-line (note)
    /// rows and the optional "+N more" footer so 1-line lists fill the card while 2-line lists never overflow.
    static func visibleRowCount(hasNotes: [Bool], total: Int, size: QuickTileSize) -> Int {
        guard !hasNotes.isEmpty else { return 0 }
        switch size {
        case .mini: return 1
        case .small: return min(hasNotes.count, 2)
        case .wide, .banner, .tallCard, .large, .extraLarge:
            let budget = size.rowSpan > 1 ? 300 : 158
            var best = 1
            var used = 0
            for (index, hasNote) in hasNotes.enumerated() {
                let rowH = hasNote ? 34 : 22
                used += (index == 0 ? 0 : 6) + rowH
                let count = index + 1
                let footerH = total > count ? 24 : 0
                if used + footerH <= budget {
                    best = count
                } else {
                    break
                }
            }
            return best
        }
    }

    var body: some View {
        let _ = Theme.touch()
        let snapshot = model.tasksFrame(viewKey: viewKey)
        let title = tile.name.isEmpty ? (snapshot?.name ?? String(localized: "Today")) : tile.name
        let tint = Color(uiColor: QuickTileLook.color(tile.tint))
        let symbol = snapshot.map { TasksNavigationLayout.symbol(for: $0.view, sections: TasksHub.current?.sections ?? []) } ?? "checklist"
        let excludedTaskIds: Set<String> = {
            guard let nySize = siblingNeedsYouSize else { return [] }
            let attention = model.attentionItems(hasTodayTasksCard: viewKey == "today")
            let nyLimit = FavoriteNeedsYouCard.visibleLimit(for: attention.count, size: nySize)
            return Set(attention.prefix(nyLimit).compactMap { item -> String? in
                if case .taskWaiting(let taskId) = item.kind { return taskId }
                return nil
            })
        }()

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: symbol, tint: tint, title: title) {
                if let frame = snapshot?.frame {
                    HStack(spacing: dp(6)) {
                        if !model.isGatewayOnline {
                            Text("Cached")
                                .font(Font.inkBot(.caption2, weight: .medium))
                                .foregroundStyle(Color.inkBotLabel2)
                                .padding(.horizontal, dp(6))
                                .padding(.vertical, dp(2))
                                .background(Capsule().fill(Color.inkBotFill3))
                        }
                        if frame.total > 0 {
                            Text("\(frame.total)")
                                .font(Font.inkBot(.caption, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(frame.waiting > 0 ? Color.inkBotOrange : Color.inkBotLabel2)
                                .padding(.horizontal, dp(8))
                                .padding(.vertical, dp(2))
                                .background(Capsule().fill(frame.waiting > 0 ? Color.inkBotOrange.opacity(0.12) : Color.inkBotFill3))
                        }
                        if size != .small {
                            Button { onAddTask() } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(Font.inkBot(.body))
                                    .foregroundStyle(Color.inkBotTint)
                                    .contentShape(Rectangle().inset(by: -6))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Add Task"))
                        }
                    }
                }
            }

            if let frame = snapshot?.frame {
                let allRows = frame.sections.flatMap(\.rows)
                let preferred = excludedTaskIds.isEmpty ? allRows : allRows.filter { !excludedTaskIds.contains($0.id) }
                let rows = preferred.isEmpty ? allRows : preferred
                if rows.isEmpty {
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(Font.inkBot(.title3))
                            .foregroundStyle(Color.inkBotGreen)
                            .accessibilityHidden(true)
                        Text(frame.empty)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                } else if size == .small {
                    let headline = TasksWidgetLayout.headline(frame, view: title)
                    HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                        Text("\(headline.number)")
                            .font(Font.inkBot(.title2, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(headline.waiting ? Color.inkBotOrange : Color.inkBotLabel)
                        Text(headline.waiting ? "waiting" : "open")
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(headline.waiting ? Color.inkBotOrange : Color.inkBotLabel2)
                    }
                    let limit = Self.visibleRowCount(
                        hasNotes: rows.map { !($0.note ?? "").isEmpty },
                        total: frame.total,
                        size: size
                    )
                    VStack(alignment: .leading, spacing: dp(6)) {
                        ForEach(Array(rows.prefix(limit))) { row in
                            taskRow(row, compact: true)
                        }
                    }
                    Spacer(minLength: 0)
                } else {
                    let limit = Self.visibleRowCount(
                        hasNotes: rows.map { !($0.note ?? "").isEmpty },
                        total: frame.total,
                        size: size
                    )
                    VStack(alignment: .leading, spacing: dp(6)) {
                        ForEach(Array(rows.prefix(limit))) { row in
                            taskRow(row, compact: false)
                        }
                    }
                    let overflow = max(0, frame.total - min(rows.count, limit))
                    if overflow > 0 {
                        Text("+\(overflow) more")
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                            .padding(.top, dp(2))
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Spacer(minLength: 0)
                Text("Open Tasks to connect your list.")
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }

    @ViewBuilder
    private func taskRow(_ row: TasksWidgetRow, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: dp(8)) {
            Button { model.toggleTaskDone(row.id) } label: {
                Image(systemName: row.done ? "checkmark.circle.fill" : "circle")
                    .font(Font.inkBot(compact ? .footnote : .callout))
                    .foregroundStyle(row.done ? Color.inkBotTint : (row.late ? Color.inkBotRed : Color.inkBotLabel3))
                    .frame(width: compact ? nil : InkBotFont.scaled(22), height: compact ? nil : InkBotFont.scaled(22))
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark \(row.title) Done")

            Button { onOpenTask(row.id) } label: {
                HStack(spacing: dp(6)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title)
                            .font(Font.inkBot(compact ? .caption : .footnote, weight: .semibold))
                            .foregroundStyle(row.done ? Color.inkBotLabel2 : Color.inkBotLabel)
                            .strikethrough(row.done, color: Color.inkBotLabel3)
                            .lineLimit(1)
                        if !compact, let note = row.note, !note.isEmpty {
                            Text(note)
                                .font(Font.inkBot(.caption2))
                                .foregroundStyle(row.tone == "needsYou" ? Color.inkBotOrange : Color.inkBotLabel2)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 2)
                    if !compact, let when = row.when, !when.isEmpty {
                        Text(when)
                            .font(Font.inkBot(.caption2))
                            .foregroundStyle(row.late ? Color.inkBotRed : Color.inkBotLabel2)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 2. Live Goal Card

struct FavoriteGoalCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool

    var body: some View {
        let _ = Theme.touch()
        let goal = model.goalModel(tile.goalId)
        VStack(alignment: .leading, spacing: dp(10)) {
            if let goal {
                HStack(alignment: .center, spacing: dp(10)) {
                    GoalRing(fraction: goal.fraction, color: goal.color, size: InkBotFont.scaled(size == .small ? 32 : 38), quiet: goal.greyRing)
                    VStack(alignment: .leading, spacing: dp(2)) {
                        Text(tile.name.isEmpty ? goal.title : tile.name)
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .foregroundStyle(goal.quiet ? Color.inkBotLabel2 : Color.inkBotLabel)
                            .lineLimit(size == .small ? 2 : 1)
                        HStack(spacing: dp(4)) {
                            Text(goal.line)
                                .font(Font.inkBot(.caption))
                                .foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(1)
                            if let pace = goal.pace {
                                Text("· \(pace.words)")
                                    .font(Font.inkBot(.caption, weight: .medium))
                                    .foregroundStyle(pace.tone.ink)
                                    .lineLimit(1)
                            }
                        }
                        if let stall = goal.stall, size != .small {
                            Text(stall)
                                .font(Font.inkBot(.caption2))
                                .foregroundStyle(Color.inkBotOrange)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if size != .small, !goal.team.isEmpty {
                        GoalTeamFaces(team: goal.team, look: goal.look, waits: goal.waits, size: InkBotFont.scaled(22))
                    }
                }

                Spacer(minLength: 0)

                if let next = goal.next {
                    Divider().overlay(Color.inkBotStroke)
                    HStack(spacing: dp(8)) {
                        Button { model.toggleTaskDone(next.id) } label: {
                            Image(systemName: goal.ticking ? "checkmark.circle.fill" : "circle")
                                .font(Font.inkBot(.callout))
                                .foregroundStyle(goal.ticking ? Color.inkBotTint : Color.inkBotLabel3)
                                .contentShape(Rectangle().inset(by: -8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mark \(next.title) Done")
                        Text(next.title)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(goal.ticking ? Color.inkBotLabel2 : Color.inkBotLabel)
                            .strikethrough(goal.ticking, color: Color.inkBotLabel3)
                            .lineLimit(size == .small ? 2 : 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if goal.planWaits {
                    Divider().overlay(Color.inkBotStroke)
                    Label(GoalShelfNext.planWords, systemImage: "list.bullet.rectangle")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotOrange)
                        .lineLimit(1)
                }
            } else {
                LiveCardHeader(symbol: "target", tint: Color.inkBotGreen, title: tile.name.isEmpty ? "Goal" : tile.name)
                Spacer(minLength: 0)
                Text("Choose an active goal in Edit.")
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - 3. Dynamic "Needs You / Active Now" Card

struct FavoriteNeedsYouCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var hasTodayTasksCard: Bool = false
    var onSelect: (FavoritesLiveModel.AttentionItem) -> Void
    var onRetryJob: ((String, String) -> Void)? = nil

    static func visibleLimit(for total: Int, size: QuickTileSize) -> Int {
        switch size {
        case .small: 2
        case .wide, .banner: total == 4 ? 4 : 3
        case .tallCard: 6
        case .large, .extraLarge: 7
        case .mini: 1
        }
    }

    var body: some View {
        let _ = Theme.touch()
        let items = model.attentionItems(hasTodayTasksCard: hasTodayTasksCard)
        let shownLimit = Self.visibleLimit(for: items.count, size: size)
        let urgentCount = items.count(where: \.urgent)
        let title = tile.name.isEmpty ? String(localized: "Needs You") : tile.name

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(
                symbol: urgentCount > 0 ? "bell.badge.fill" : "checkmark.seal.fill",
                tint: urgentCount > 0 ? Color.inkBotOrange : Color.inkBotGreen,
                title: title
            ) {
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(Font.inkBot(.caption, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(urgentCount > 0 ? Color.inkBotOrange : Color.inkBotLabel2)
                        .padding(.horizontal, dp(8))
                        .padding(.vertical, dp(2))
                        .background(Capsule().fill(urgentCount > 0 ? Color.inkBotOrange.opacity(0.12) : Color.inkBotFill3))
                } else if let subs = model.activeSubagents, subs > 0 {
                    Text("\(subs) active")
                        .font(Font.inkBot(.caption2, weight: .semibold))
                        .foregroundStyle(Color.inkBotTintText)
                }
            }

            if items.isEmpty {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(String(localized: "All Caught Up"))
                        .font(Font.inkBot(.headline))
                        .foregroundStyle(Color.inkBotLabel)
                    Text("Approvals, waiting tasks, failed jobs, and active bots appear here.")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: dp(6)) {
                    ForEach(Array(items.prefix(shownLimit))) { item in
                        HStack(spacing: dp(8)) {
                            if case .taskWaiting(let taskId) = item.kind {
                                Button { model.toggleTaskDone(taskId) } label: {
                                    Image(systemName: model.tickingTasks.contains(taskId) ? "checkmark.circle.fill" : "circle")
                                        .font(Font.inkBot(.callout))
                                        .foregroundStyle(model.tickingTasks.contains(taskId) ? Color.inkBotTint : Color.inkBotLabel3)
                                        .frame(width: InkBotFont.scaled(22), height: InkBotFont.scaled(22))
                                        .contentShape(Rectangle().inset(by: -6))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Mark \(item.title) Done")
                            } else if let profile = item.profile {
                                HeadImage(raw: item.head, profile: profile, size: InkBotFont.scaled(22))
                                    .frame(width: InkBotFont.scaled(22), height: InkBotFont.scaled(22))
                            } else {
                                Image(systemName: item.symbol)
                                    .font(Font.inkBot(.footnote, weight: .semibold))
                                    .foregroundStyle(item.urgent ? Color.inkBotRed : Color.inkBotTint)
                                    .frame(width: InkBotFont.scaled(22), height: InkBotFont.scaled(22))
                            }
                            Button { onSelect(item) } label: {
                                HStack(spacing: dp(4)) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(Font.inkBot(.footnote, weight: .semibold))
                                            .foregroundStyle(Color.inkBotLabel)
                                            .lineLimit(1)
                                        Text(item.detail)
                                            .font(Font.inkBot(.caption2))
                                            .foregroundStyle(detailColor(for: item))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 2)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if case .jobAttention(let key) = item.kind, let onRetryJob, size != .small {
                                Button { onRetryJob(key, item.title) } label: {
                                    Text("Retry")
                                        .font(Font.inkBot(.caption2, weight: .semibold))
                                        .foregroundStyle(Color.inkBotTintText)
                                        .padding(.horizontal, dp(8))
                                        .padding(.vertical, dp(4))
                                        .background(Capsule().fill(Color.inkBotFill3))
                                }
                                .buttonStyle(.plain)
                            } else {
                                Image(systemName: "chevron.right")
                                    .font(Font.inkBot(.caption2, weight: .semibold))
                                    .foregroundStyle(Color.inkBotLabel3)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
                if items.count > shownLimit {
                    Text("+\(items.count - shownLimit) more")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .padding(.top, dp(2))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func detailColor(for item: FavoritesLiveModel.AttentionItem) -> Color {
        switch item.kind {
        case .jobAttention: Color.inkBotRed
        case .botInput, .botAttention: Color.inkBotOrange
        case .taskWaiting: item.urgent ? Color.inkBotOrange : Color.inkBotLabel2
        case .botWorking: Color.inkBotTintText
        }
    }
}

// MARK: - 4. Live Bot Card (with Avatar, Live Status & Quick Actions)

struct FavoriteBotCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool
    var onMemo: () -> Void
    var onTalk: () -> Void
    var onNewChat: () -> Void

    var body: some View {
        let _ = Theme.touch()
        let bot = model.bot(tile.bot)
        let name = tile.name.isEmpty ? (bot?.name ?? tile.botName ?? String(localized: "Bot")) : tile.name
        let fallbackTone: BotList.Tone = .secondary
        let line = bot.map(BotList.secondLine) ?? (text: dimmed ? String(localized: "Not on this gateway") : String(localized: "Tap to open chat"), tone: fallbackTone)
        let lineColor: Color = switch line.tone {
        case .attention: Color.inkBotOrange
        case .tint: Color.inkBotTintText
        case .secondary: Color.inkBotLabel2
        }
        let faceSize = InkBotFont.scaled(size == .small ? 42 : 46)

        VStack(alignment: .leading, spacing: dp(10)) {
            HStack(alignment: .top, spacing: dp(10)) {
                ZStack(alignment: .topTrailing) {
                    HeadImage(raw: bot?.head, profile: bot?.id ?? tile.bot ?? "default", size: faceSize)
                        .frame(width: faceSize, height: faceSize)
                    if bot?.needsInput != nil || bot?.attention != nil {
                        Circle().fill(Color.inkBotOrange).frame(width: dp(11), height: dp(11))
                            .overlay(Circle().stroke(Color(uiColor: InkBotPalette.card), lineWidth: dp(2)))
                    } else if bot?.unread == true {
                        Circle().fill(Color.inkBotTint).frame(width: dp(10), height: dp(10))
                            .overlay(Circle().stroke(Color(uiColor: InkBotPalette.card), lineWidth: dp(2)))
                    }
                }
                VStack(alignment: .leading, spacing: dp(4)) {
                    HStack(spacing: dp(6)) {
                        Text(name)
                            .font(Font.inkBot(.headline))
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(1)
                        if bot?.isWorking == true {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    Text(line.text)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(lineColor)
                        .lineLimit(size == .small ? 3 : 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            if size != .small && !dimmed {
                HStack(spacing: dp(8)) {
                    quickPill(String(localized: "Memo"), symbol: "mic.fill", tint: Color.inkBotRed, action: onMemo)
                    quickPill(String(localized: "Talk"), symbol: "waveform", tint: Color.inkBotGreen, action: onTalk)
                    quickPill(String(localized: "New"), symbol: "square.and.pencil", tint: Color.inkBotTint, action: onNewChat)
                }
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }

    private func quickPill(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: dp(4)) {
                Image(systemName: symbol)
                    .font(Font.inkBot(.caption2, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(Font.inkBot(.caption, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(1)
            }
            .padding(.horizontal, dp(10))
            .padding(.vertical, dp(6))
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 5. Live Group Chat Card

struct FavoriteGroupChatCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool

    var body: some View {
        let _ = Theme.touch()
        let room = model.room(tile.roomKey)
        let title = tile.name.isEmpty ? (room?.name ?? tile.roomName ?? String(localized: "Group Chat")) : tile.name
        let faceSize = InkBotFont.scaled(size == .small ? 40 : 44)

        VStack(alignment: .leading, spacing: dp(8)) {
            HStack(alignment: .top, spacing: dp(10)) {
                ZStack(alignment: .topTrailing) {
                    GroupAvatar(image: room?.image, faces: room?.faces ?? [], size: faceSize)
                    if room?.unread == true {
                        Circle().fill(Color.inkBotTint).frame(width: dp(10), height: dp(10))
                            .overlay(Circle().stroke(Color(uiColor: InkBotPalette.card), lineWidth: dp(2)))
                    }
                }
                VStack(alignment: .leading, spacing: dp(2)) {
                    HStack(spacing: dp(6)) {
                        Text(title)
                            .font(Font.inkBot(.headline))
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(size == .small ? 2 : 1)
                        if room?.running == true { ProgressView().controlSize(.mini) }
                    }
                    if let room {
                        Text("\(room.memberCount) \(room.memberCount == 1 ? "bot" : "bots")")
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                    } else {
                        Text("Group Chat")
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            if let line = room?.line, !line.isEmpty {
                Text(line)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(size == .small ? 2 : 3)
            } else {
                Text("Tap to open group chat")
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(1)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - 6. Pinned Chat Session Card

struct FavoriteChatSessionCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool

    var body: some View {
        let _ = Theme.touch()
        let session = model.session(id: tile.sessionId, profile: tile.bot)
        let bot = model.bot(session?.profile ?? tile.bot)
        let title = tile.name.isEmpty ? (session?.title ?? tile.sessionTitle ?? String(localized: "Chat")) : tile.name
        let botLabel = bot?.name ?? tile.botName ?? "Hermes"
        let snippet: String = {
            if let input = session?.inputDetail, !input.isEmpty { return input }
            if let step = session?.step, !step.isEmpty { return LiveSteps.line(step) }
            if let preview = session?.preview, !preview.isEmpty { return preview }
            if let meta = session?.metadata, !meta.isEmpty { return meta }
            return String(localized: "Chat with \(botLabel)")
        }()

        VStack(alignment: .leading, spacing: dp(8)) {
            HStack(spacing: dp(8)) {
                HeadImage(raw: bot?.head, profile: bot?.id ?? tile.bot ?? "default", size: InkBotFont.scaled(28))
                    .frame(width: InkBotFont.scaled(28), height: InkBotFont.scaled(28))
                VStack(alignment: .leading, spacing: 1) {
                    Text(botLabel)
                        .font(Font.inkBot(.caption, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                    if let branch = session?.branch, !branch.isEmpty {
                        Text(branch)
                            .font(Font.inkBot(.caption2))
                            .foregroundStyle(Color.inkBotLabel3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if session?.isRunning == true {
                    ProgressView().controlSize(.mini)
                } else if session?.unread == true {
                    Circle().fill(Color.inkBotTint).frame(width: dp(9), height: dp(9))
                }
            }
            Text(title)
                .font(Font.inkBot(.headline))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(2)
            Spacer(minLength: 0)
            Text(snippet)
                .font(Font.inkBot(.footnote))
                .foregroundStyle(session?.inputDetail != nil ? Color.inkBotOrange : Color.inkBotLabel2)
                .lineLimit(size == .small ? 2 : 3)
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - 7. Live Job Status / Upcoming Jobs Card

struct FavoriteJobCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool
    var onRunNow: (String, String) -> Void

    var body: some View {
        let _ = Theme.touch()
        if let jobKey = tile.job, !jobKey.isEmpty {
            singleJobBody(jobKey: jobKey)
        } else {
            upcomingBody
        }
    }

    private func singleJobBody(jobKey: String) -> some View {
        let info = model.job(jobKey)
        let title = tile.name.isEmpty ? (info?.title ?? tile.jobName ?? String(localized: "Job")) : tile.name
        let running = info?.running ?? model.runningTiles.contains(tile.id)
        let failed = info?.attention.failed ?? false
        let dismissed = info?.attention.dismissed ?? false
        let paused = info.map { JobActions.isPaused($0.job) } ?? false
        let dotColor: Color = running ? Color.inkBotTint : failed ? Color.inkBotRed : paused || dismissed ? Color.inkBotLabel3 : Color.inkBotGreen
        let statusText: String = {
            if running { return String(localized: "Running…") }
            if failed { return String(localized: "Last run failed") }
            if paused { return String(localized: "Paused") }
            if dismissed { return info?.attention.overdue == nil ? "Scheduled" : "Overdue" }
            if let job = info?.job, let note = JobWords.lastRunNote(job) { return note }
            return String(localized: "Scheduled")
        }()
        let scheduleLine = info.map { JobWords.rowSubtitle($0.job, running: running) } ?? "Open Jobs to sync"

        return VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: "bolt.fill", tint: Color.inkBotOrange, title: title) {
                if running {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(dotColor).frame(width: dp(9), height: dp(9))
                }
            }
            let compactLines = (size.isWideSpan && size.rowSpan == 1) ? 1 : 2
            Text(statusText)
                .font(Font.inkBot(.footnote, weight: .medium))
                .foregroundStyle(failed ? Color.inkBotRed : Color.inkBotLabel)
                .lineLimit(compactLines)
            Text(scheduleLine)
                .font(Font.inkBot(.caption))
                .foregroundStyle(Color.inkBotLabel2)
                .lineLimit(compactLines)
            Spacer(minLength: 0)
            if !dimmed {
                Button { onRunNow(jobKey, title) } label: {
                    Label(running ? String(localized: "Running…") : String(localized: "Run Now"), systemImage: "play.fill")
                        .font(Font.inkBot(.caption, weight: .semibold))
                        .foregroundStyle(Color.inkBotTintText)
                        .padding(.horizontal, dp(10))
                        .padding(.vertical, dp(6))
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
                }
                .buttonStyle(.plain)
                .disabled(running)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }

    private var upcomingBody: some View {
        let limit = size == .small ? 2 : (size.rowSpan > 1 ? 6 : 4)
        let items = model.upcomingJobs(limit: limit)
        let title = tile.name.isEmpty ? String(localized: "Upcoming Jobs") : tile.name

        return VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: "calendar.badge.clock", tint: Color.inkBotOrange, title: title) {
                let running = items.count(where: \.running)
                if running > 0 {
                    ProgressView().controlSize(.mini)
                }
            }
            if items.isEmpty {
                Spacer(minLength: 0)
                Text("No scheduled jobs yet.")
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: dp(6)) {
                    ForEach(items, id: \.job.key) { entry in
                        let dot: Color = entry.running ? Color.inkBotTint : entry.failed ? Color.inkBotRed : entry.overdue ? Color.inkBotOrange : Color.inkBotGreen
                        let schedule = JobWords.rowSubtitle(entry.job, running: false)
                        let subtitle: String = {
                            if entry.running { return String(localized: "Running…") }
                            if let reason = entry.reason { return "\(reason) · \(schedule)" }
                            return schedule
                        }()
                        HStack(spacing: dp(8)) {
                            Circle()
                                .fill(dot)
                                .frame(width: dp(7), height: dp(7))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title)
                                    .font(Font.inkBot(.footnote, weight: .semibold))
                                    .foregroundStyle(Color.inkBotLabel)
                                    .lineLimit(1)
                                Text(subtitle)
                                    .font(Font.inkBot(.caption2))
                                    .foregroundStyle(entry.failed ? Color.inkBotRed : entry.overdue ? Color.inkBotOrange : Color.inkBotLabel2)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if (entry.failed || entry.overdue) && !entry.running && size != .small && !dimmed {
                                Button { onRunNow(entry.job.key, entry.title) } label: {
                                    Text("Retry")
                                        .font(Font.inkBot(.caption2, weight: .semibold))
                                        .foregroundStyle(Color.inkBotTintText)
                                        .padding(.horizontal, dp(8))
                                        .padding(.vertical, dp(4))
                                        .background(Capsule().fill(Color.inkBotFill3))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - 8. Live Kanban Board / Column Card

struct FavoriteKanbanCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool

    var body: some View {
        let _ = Theme.touch()
        let snap = model.kanbanSnapshot(boardSlug: tile.boardSlug, columnStatus: tile.columnStatus)
        let title = tile.name.isEmpty ? (snap?.title ?? tile.boardName ?? String(localized: "Kanban")) : tile.name
        let maxCards = size == .small ? 2 : (size.rowSpan > 1 ? 6 : 3)

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(
                symbol: "rectangle.split.3x1.fill",
                tint: Color.inkBotOrange,
                title: title,
                detail: tile.columnStatus.map(KanbanModel.label)
            )

            if let snap {
                if size != .small, tile.columnStatus == nil {
                    HStack(spacing: dp(6)) {
                        ForEach(["blocked", "running", "review", "ready"], id: \.self) { col in
                            let count = snap.counts[col] ?? 0
                            if count > 0 {
                                Text("\(KanbanModel.label(col)) \(count)")
                                    .font(Font.inkBot(.caption2, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(col == "blocked" ? Color.inkBotOrange : Color.inkBotLabel2)
                                    .padding(.horizontal, dp(8))
                                    .padding(.vertical, dp(2))
                                    .background(Capsule().fill(Color.inkBotFill3))
                            }
                        }
                    }
                }
                if snap.tasks.isEmpty {
                    Spacer(minLength: 0)
                    Text("No active cards.")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: dp(6)) {
                        ForEach(Array(snap.tasks.prefix(maxCards))) { task in
                            HStack(spacing: dp(6)) {
                                Circle()
                                    .fill(task.status == "blocked" ? Color.inkBotOrange : task.status == "running" ? Color.inkBotTint : Color.inkBotLabel3)
                                    .frame(width: dp(6), height: dp(6))
                                Text(task.title)
                                    .font(Font.inkBot(.footnote))
                                    .foregroundStyle(Color.inkBotLabel)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if size != .small {
                                    Text(KanbanModel.label(task.status))
                                        .font(Font.inkBot(.caption2))
                                        .foregroundStyle(Color.inkBotLabel2)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Spacer(minLength: 0)
                Text("Open Kanban to load your board.")
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - 9. Live Gateway Status & Maintenance Glance Card

struct FavoriteGatewayStatusCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize

    var body: some View {
        let _ = Theme.touch()
        let status = model.gatewayStatus
        let online = model.isGatewayOnline
        let up = (status?.gatewayRunning ?? online) && online
        let downCount = status?.platforms.count(where: \.isDown) ?? 0
        let degraded = up && downCount > 0
        let statusDot: Color = !up ? Color.inkBotRed : degraded ? Color.inkBotOrange : Color.inkBotGreen
        let title = tile.name.isEmpty ? "Gateway" : tile.name

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: "gauge.with.dots.needle.67percent", tint: statusDot, title: title) {
                HStack(spacing: dp(6)) {
                    if degraded && size != .small {
                        Text("\(downCount) down")
                            .font(Font.inkBot(.caption2, weight: .semibold))
                            .foregroundStyle(Color.inkBotOrange)
                    } else if !online && status != nil {
                        Text("Offline")
                            .font(Font.inkBot(.caption2, weight: .semibold))
                            .foregroundStyle(Color.inkBotRed)
                    }
                    Circle().fill(statusDot).frame(width: dp(9), height: dp(9))
                }
            }

            if let status {
                HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                    Text(degraded ? "Degraded" : status.gatewayWords)
                        .font(Font.inkBot(.title3, weight: .semibold))
                        .foregroundStyle(degraded ? Color.inkBotOrange : Color.inkBotLabel)
                        .lineLimit(1)
                    if size != .small {
                        Text(status.versionWords)
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: dp(12)) {
                    statChip(label: String(localized: "Active"), value: status.sessionsWords)
                    if let subs = model.activeSubagents {
                        statChip(label: String(localized: "Helpers"), value: "\(subs)")
                    }
                }

                Spacer(minLength: 0)

                if !status.platforms.isEmpty {
                    HStack(spacing: dp(6)) {
                        ForEach(Array(status.platforms.prefix(size == .small ? 2 : 4))) { platform in
                            HStack(spacing: dp(4)) {
                                Circle()
                                    .fill(platform.isUp ? Color.inkBotGreen : platform.isDown ? Color.inkBotRed : Color.inkBotLabel3)
                                    .frame(width: dp(6), height: dp(6))
                                Text(platform.name)
                                    .font(Font.inkBot(.caption2))
                                    .foregroundStyle(Color.inkBotLabel2)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, dp(6))
                            .padding(.vertical, dp(4))
                            .background(Capsule().fill(Color.inkBotFill3))
                        }
                    }
                } else if let version = status.version, !version.isEmpty {
                    Text(status.versionWords)
                        .font(Font.inkBot(.caption2))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                        .padding(.horizontal, dp(8))
                        .padding(.vertical, dp(4))
                        .background(Capsule().fill(Color.inkBotFill3))
                }
            } else {
                Spacer(minLength: 0)
                if model.statusLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Text(up ? String(localized: "Connected") : String(localized: "Offline"))
                        .font(Font.inkBot(.headline))
                        .foregroundStyle(Color.inkBotLabel2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func statChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.inkBotLabel)
            Text(label)
                .font(Font.inkBot(.caption2))
                .foregroundStyle(Color.inkBotLabel2)
        }
    }
}

// MARK: - 10. Live Usage Overview Card (with Swift Charts sparkline)

struct FavoriteUsageCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize

    private var days: Int { tile.days ?? 7 }

    var body: some View {
        let _ = Theme.touch()
        let report = model.usageByDays[days]
        let title = tile.name.isEmpty ? "Usage" : tile.name

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: "chart.bar.fill", tint: Color.inkBotTint, title: title) {
                Text("\(days)d")
                    .font(Font.inkBot(.caption2, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel2)
                    .padding(.horizontal, dp(6))
                    .padding(.vertical, dp(2))
                    .background(Capsule().fill(Color.inkBotFill3))
            }

            if let report {
                let hasCost = (report.cost ?? 0) > 0.004
                HStack(alignment: .firstTextBaseline, spacing: size == .small ? dp(10) : dp(14)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(UsageFormat.compact(report.tokens))
                            .font(Font.inkBot(.title3, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("tokens")
                            .font(Font.inkBot(.caption2))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                    if hasCost, let cost = report.cost {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(UsageFormat.cost(cost))
                                .font(Font.inkBot(.subheadline, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.inkBotLabel)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text("est. cost")
                                .font(Font.inkBot(.caption2))
                                .foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    if (!hasCost || size != .small), let sessions = report.sessions, sessions > 0 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(UsageFormat.compact(sessions))
                                .font(Font.inkBot(.subheadline, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.inkBotLabel)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text("chats")
                                .font(Font.inkBot(.caption2))
                                .foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                }

                Spacer(minLength: 0)

                if !report.daily.isEmpty {
                    let bars = Array(report.daily.suffix(size == .small ? 7 : 14))
                    Chart(bars) { day in
                        BarMark(x: .value(String(localized: "Day"), day.id), y: .value(String(localized: "Tokens"), day.tokens))
                            .foregroundStyle(Color.inkBotTint.gradient)
                            .cornerRadius(dp(4))
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(height: size.rowSpan > 1 ? dp(90) : dp(42))
                    .accessibilityHidden(true)
                }
            } else {
                Spacer(minLength: 0)
                if model.usageLoadingDays.contains(days) {
                    ProgressView().controlSize(.small)
                } else {
                    Text(model.isGatewayOnline ? String(localized: "No usage data yet.") : String(localized: "Offline"))
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 11. Live Approvals & Questions Card

struct FavoriteApprovalsCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var onOpenBot: (String) -> Void

    var body: some View {
        let _ = Theme.touch()
        let items = model.openApprovals()
        let title = tile.name.isEmpty ? "Approvals" : tile.name

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(
                symbol: items.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                tint: items.isEmpty ? Color.inkBotGreen : Color.inkBotOrange,
                title: title
            ) {
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(Font.inkBot(.caption, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkBotOrange)
                        .padding(.horizontal, dp(8))
                        .padding(.vertical, dp(2))
                        .background(Capsule().fill(Color.inkBotOrange.opacity(0.12)))
                }
            }

            if let first = items.first {
                VStack(alignment: .leading, spacing: dp(6)) {
                    HStack(spacing: dp(8)) {
                        if let profile = first.profile {
                            HeadImage(raw: first.head, profile: profile, size: InkBotFont.scaled(22))
                                .frame(width: InkBotFont.scaled(22), height: InkBotFont.scaled(22))
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(first.title)
                                .font(Font.inkBot(.footnote, weight: .semibold))
                                .foregroundStyle(Color.inkBotLabel)
                                .lineLimit(size == .small ? 2 : 1)
                            Text(first.detail)
                                .font(Font.inkBot(.caption2))
                                .foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)

                    if first.isApproval {
                        HStack(spacing: dp(8)) {
                            Button { model.answerApproval(first.id, choice: .once, expectedDigest: first.approvalDigest) } label: {
                                Label("Allow", systemImage: "checkmark")
                                    .font(Font.inkBot(.caption, weight: .semibold))
                                    .foregroundStyle(Color.inkBotOnTintFill)
                                    .padding(.horizontal, dp(10))
                                    .padding(.vertical, dp(6))
                                    .frame(maxWidth: .infinity)
                                    .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotTintFill))
                            }
                            .buttonStyle(.plain)
                            .disabled(first.answering)

                            Button { model.answerApproval(first.id, choice: .deny, expectedDigest: first.approvalDigest) } label: {
                                Text("Deny")
                                    .font(Font.inkBot(.caption, weight: .semibold))
                                    .foregroundStyle(Color.inkBotRed)
                                    .padding(.horizontal, dp(10))
                                    .padding(.vertical, dp(6))
                                    .frame(maxWidth: .infinity)
                                    .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
                            }
                            .buttonStyle(.plain)
                            .disabled(first.answering)
                        }
                    } else if let profile = first.profile {
                        Button { onOpenBot(profile) } label: {
                            Label("Answer Question", systemImage: "bubble.left.fill")
                                .font(Font.inkBot(.caption, weight: .semibold))
                                .foregroundStyle(Color.inkBotTintText)
                                .padding(.horizontal, dp(10))
                                .padding(.vertical, dp(6))
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text("No Approvals Waiting")
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    Text("Tool permissions and bot questions show here for one-tap answers.")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 12. Live Active Runs & Subagents Card

struct FavoriteActiveRunsCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var onOpenBot: (String) -> Void

    private var maxItems: Int {
        switch size {
        case .small: 2
        case .wide, .banner: 4
        case .tallCard: 6
        case .large, .extraLarge: 8
        case .mini: 1
        }
    }

    var body: some View {
        let _ = Theme.touch()
        let runs = model.activeRunItems()
        let title = tile.name.isEmpty ? String(localized: "Active Now") : tile.name

        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: "bolt.horizontal.circle.fill", tint: runs.isEmpty ? Color.inkBotLabel2 : Color.inkBotTint, title: title) {
                if !runs.isEmpty {
                    HStack(spacing: dp(6)) {
                        ProgressView().controlSize(.mini)
                        Text("\(runs.count)")
                            .font(Font.inkBot(.caption, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.inkBotTintText)
                    }
                }
            }

            if runs.isEmpty {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text("All Quiet")
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    Text("Running bots and background helpers stream live here.")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: dp(6)) {
                    ForEach(Array(runs.prefix(maxItems))) { run in
                        Button { onOpenBot(run.profile) } label: {
                            HStack(spacing: dp(8)) {
                                HeadImage(raw: run.head, profile: run.profile, size: InkBotFont.scaled(22))
                                    .frame(width: InkBotFont.scaled(22), height: InkBotFont.scaled(22))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(run.title)
                                        .font(Font.inkBot(.footnote, weight: .semibold))
                                        .foregroundStyle(Color.inkBotLabel)
                                        .lineLimit(1)
                                    Text(run.detail)
                                        .font(Font.inkBot(.caption2))
                                        .foregroundStyle(Color.inkBotTintText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 2)
                                if run.isSubagent && size != .small {
                                    Text("Helper")
                                        .font(Font.inkBot(.caption2, weight: .medium))
                                        .foregroundStyle(Color.inkBotLabel2)
                                        .padding(.horizontal, dp(6))
                                        .padding(.vertical, dp(2))
                                        .background(Capsule().fill(Color.inkBotFill3))
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 13. Live Inline Ask / Quick Chat Card

struct FavoriteInlineAskCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var dimmed: Bool
    var onOpenChat: (String) -> Void
    @State private var draft = ""

    var body: some View {
        let _ = Theme.touch()
        let profile = tile.bot ?? model.bots.first?.id ?? "default"
        let bot = model.bot(profile)
        let botName = bot?.name ?? tile.botName ?? "Hermes"
        let title = tile.name.isEmpty ? String(localized: "Ask \(botName)") : tile.name
        let state = model.inlineAskByTile[tile.id]

        VStack(alignment: .leading, spacing: dp(8)) {
            HStack(spacing: dp(8)) {
                HeadImage(raw: bot?.head, profile: profile, size: InkBotFont.scaled(24))
                    .frame(width: InkBotFont.scaled(24), height: InkBotFont.scaled(24))
                Text(title)
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(1)
                if state == nil && size != .small {
                    Text("· replies inline")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if state?.sending == true {
                    ProgressView().controlSize(.mini)
                } else if state != nil {
                    Button { model.clearInlineAsk(tileId: tile.id) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Reply")
                }
            }

            if let state {
                if state.sending {
                    Text("“\(state.prompt)”")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                    Text("\(botName) is thinking…")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotTintText)
                } else if let error = state.error {
                    Text(error)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotRed)
                        .lineLimit(2)
                } else if let reply = state.reply {
                    Text(reply)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(size.rowSpan > 1 ? 6 : 2)
                }
                Spacer(minLength: 0)
                HStack(spacing: dp(8)) {
                    Button { onOpenChat(profile) } label: {
                        Label("Open Chat", systemImage: "arrow.up.forward")
                            .font(Font.inkBot(.caption, weight: .semibold))
                            .foregroundStyle(Color.inkBotTintText)
                            .padding(.horizontal, dp(10))
                            .padding(.vertical, dp(6))
                            .background(Capsule().fill(Color.inkBotFill3))
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            } else {
                Spacer(minLength: 0)
                HStack(spacing: dp(6)) {
                    TextField("Ask \(botName) anything…", text: $draft)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel)
                        .submitLabel(.send)
                        .onSubmit { submit(profile: profile, botName: botName) }
                        .padding(.horizontal, dp(10))
                        .padding(.vertical, dp(8))
                        .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
                        .disabled(dimmed)
                    Button { submit(profile: profile, botName: botName) } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(Font.inkBot(.title3))
                            .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.inkBotLabel3 : Color.inkBotTint)
                    }
                    .buttonStyle(.plain)
                    .disabled(dimmed || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send to \(botName)")
                }
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(dimmed ? 0.4 : 1)
    }

    private func submit(profile: String, botName: String) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        draft = ""
        model.sendInlineAsk(tileId: tile.id, profile: profile, botName: botName, prompt: prompt)
    }
}

// MARK: - 14. Live Browser & Screen Peek Card

struct FavoriteLivePeekCard: View {
    var tile: QuickTile
    var model: FavoritesLiveModel
    var size: QuickTileSize
    var onOpenBrowser: (String) -> Void
    var onOpenScreen: (String) -> Void

    var body: some View {
        let _ = Theme.touch()
        let active = model.livePeekItems()
        let lead = tile.bot.flatMap { model.bot($0) } ?? model.bots.first
        let title = tile.name.isEmpty ? String(localized: "Browser & Screen") : tile.name

        let tealTint = Color(uiColor: QuickTileLook.color(.teal))
        VStack(alignment: .leading, spacing: dp(8)) {
            LiveCardHeader(symbol: "display", tint: active.isEmpty ? Color.inkBotLabel2 : tealTint, title: title) {
                if !active.isEmpty {
                    Text("Live")
                        .font(Font.inkBot(.caption2, weight: .bold))
                        .foregroundStyle(tealTint)
                        .padding(.horizontal, dp(8))
                        .padding(.vertical, dp(2))
                        .background(Capsule().fill(tealTint.opacity(0.12)))
                } else if let lead, size != .small {
                    Text(lead.name)
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(1)
                }
            }

            if let first = active.first {
                HStack(spacing: dp(8)) {
                    HeadImage(raw: first.head, profile: first.profile, size: InkBotFont.scaled(24))
                        .frame(width: InkBotFont.scaled(24), height: InkBotFont.scaled(24))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(first.botName)
                            .font(Font.inkBot(.footnote, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(1)
                        Text(first.browserLine ?? String(localized: "Using its screen"))
                            .font(Font.inkBot(.caption2))
                            .foregroundStyle(Color.inkBotLabel2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        if first.usingComputer { onOpenScreen(first.profile) } else { onOpenBrowser(first.profile) }
                    } label: {
                        Text("Watch")
                            .font(Font.inkBot(.caption, weight: .semibold))
                            .foregroundStyle(Color.inkBotOnTintFill)
                            .padding(.horizontal, dp(10))
                            .padding(.vertical, dp(6))
                            .background(Capsule().fill(Color.inkBotTintFill))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                if let lead, size != .small {
                    HStack(spacing: dp(8)) {
                        Button { onOpenBrowser(lead.id) } label: {
                            Label("Watch Browser", systemImage: "safari.fill")
                                .font(Font.inkBot(.caption, weight: .semibold))
                                .foregroundStyle(Color.inkBotLabel)
                                .padding(.horizontal, dp(10))
                                .padding(.vertical, dp(6))
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
                        }
                        .buttonStyle(.plain)
                        Button { onOpenScreen(lead.id) } label: {
                            Label("Bot Screen", systemImage: "display")
                                .font(Font.inkBot(.caption, weight: .semibold))
                                .foregroundStyle(Color.inkBotLabel)
                                .padding(.horizontal, dp(10))
                                .padding(.vertical, dp(6))
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotFill3))
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("No active browser or screen sessions.")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(2)
                }
            }
        }
        .padding(dp(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
