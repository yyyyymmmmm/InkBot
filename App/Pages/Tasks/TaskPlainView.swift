// [tasks-first] Owner 2026-11-12 ("every task is pure task management first, agent stuff second … THEN agent stuff
// built along side it so it feels more like you have a teammate in there"; mockups 3-task-your-own and
// 4-task-with-a-bot, "I love all of this"): the same view for every task. The title, then one line each for when it's
// due, how it repeats and who has it (step 3 adds its alert, start day, priority and tags, TaskFields.swift); notes;
// steps; files. A task of your own stops there: no bot's name, no message
// box. A bot on the task is named on the who row with what it is doing, its face is on its steps and files, and its
// conversation is the page's last section with a one-line message box under it. Only a question for you moves up,
// as one card under the who row with its answers as taps. "Assign" on the who row is the one way a bot comes in.
//
// [tasks] The task's view, organized the way the task apps organize a task (owner 2026-11-09: the plain page "doesn't
// feel well organized … like we just threw everything on there. Go look at how task management tools organize
// everything and let's just copy them", then "Yeah do that" to the recommendation; references and mockups in
// share/2026-11-09-task-organized/compare). From Todoist: one icon column and one text column from top to bottom, a
// band between sections, bold headings with a count, open steps first, then Add step, then the finished ones crossed
// out, and what the bot made attached to the message it came with. From TickTick: few rows (the top bar already names
// the bot, so there is no Who row; when the bot looks again is a quiet line under its message). Ours alone: the bot's
// latest message comes second, above the steps, because it is where the task stands and why you opened it; its
// answers are one button and plain words (option A).

import SwiftUI

struct TaskPlainView: View {
    @Bindable var model: TodoSheetModel
    let task: TodoTask
    @FocusState private var focus: Field?
    /// Long notes are open (More on the Notes heading); they start folded each time the page opens.
    @State private var notesOpen = false
    @State private var notesWidth: CGFloat = 0
    /// The lines long notes fold to.
    static let notesFold = 3
    enum Field: Hashable { case title, step, editStep(String), notes }
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The page has a bot's conversation (a bot is on the task, or it had one): its section, card and message box show.
    private var teammate: Bool { model.chatAtHand }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleRow
                    suggestedTitleRow
                    completedRow
                    dueRow
                    startRow
                    repeatRow
                    priorityRow
                    tagsRow
                    whoRow
                    goalRow
                    sourceRow
                    closeOffer
                    if model.gone {
                        TaskGridRow(last: true, topLine: true) { Image(systemName: "trash") } text: {
                            Text("This task was deleted.").foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    addFieldsRow
                    if teammate {
                        TaskTeammate(model: model, task: task, part: .ask)
                    }
                    notes
                    steps(proxy)
                    files
                    // Beside its chat (the Mac's pane) the task needs no copy of the conversation at its foot.
                    if teammate, !model.split {
                        TaskTeammate(model: model, task: task, part: .foot)
                    }
                }
                .padding(.trailing, ScrollBarLane.listTrailing)
                .padding(.bottom, 16 + (showsMessageLine ? model.shelfRoom : 0))   // clear of the chat's chips
                .frame(maxWidth: .infinity, alignment: .leading)
                // What the page draws, said at once and on every change (the scroll view's own geometry said nothing
                // until something changed, so a page that drew right the first time kept its starting height). Not once
                // the task is tucked to its bar: fading out beside the bar, this view still reported its whole height,
                // and on iOS 27.2 that came last, so a reply's alert opened the chat under a task-tall inset with the
                // reply out of sight (testTasks_ChatAlertOpensTask).
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    if !model.tucked { model.onLeadHeight?($0 + (showsMessageLine ? TaskMessageLine.height : 0)) }
                }
            }
            // On a chat's page the view scrolls only once it is taller than its panel; standing alone it is the page.
            .scrollDisabled(model.embedded && !model.briefScrolls)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.editingNotes) { _, editing in
                if editing { DispatchQueue.main.async { InkBotMotion.withAnimation(.snappy) { proxy.scrollTo("task.notes", anchor: .bottom) } } }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsMessageLine {
                TaskMessageLine(name: model.botName(model.chatBot(task)), draft: model.draft) { model.writeMessage() }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focus != nil {
                    Spacer()
                    Button("Done") { PagesHaptics.selection(); focus = nil }
                        .font(Font.inkBot(.body, weight: .semibold))
                        .accessibilityIdentifier("task.edit-done")
                }
            }
        }
        .onChange(of: task.rev) { _, rev in model.taskChanged(rev) }
        // The bar's title is the task's list: a move (or a rename) shows there at once.
        .onChange(of: model.listTitle) { _, _ in model.onBriefLayoutChange?() }
        .onDisappear { model.flushUnsavedEdits() }
    }

    /// The one-line message box: on a task with a bot's conversation, while no field of the view has the keys.
    private var showsMessageLine: Bool { model.embedded && !model.gone && !model.editingBrief }

    // MARK: Top

    @ViewBuilder private var suggestedTitleRow: some View {
        if let suggestion = task.currentSuggestedTitle, !model.gone {
            TaskGridRow {
                Image(systemName: "sparkles").foregroundStyle(Color.inkBotLabel2)
            } text: {
                VStack(alignment: .leading, spacing: dp(6)) {
                    Text("Suggested Title").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    Text(suggestion).textSelection(.enabled)
                    Button("Use Suggested Title") {
                        let original = task.title
                        Task { if await !model.store.acceptSuggestedTitle(task.id, suggestion: suggestion, forTitle: original) { PagesHaptics.error() } }
                    }
                    .font(Font.inkBot(.footnote, weight: .semibold))
                    .accessibilityIdentifier("task.accept-suggested-title")
                }.padding(.vertical, dp(6))
            }
            .accessibilityIdentifier("task.suggested-title")
        } else if !model.gone, task.suggestedForTitle == task.title, task.suggestedTitle == task.title {
            TaskGridRow {
                Image(systemName: "sparkles").foregroundStyle(Color.inkBotLabel2)
            } text: {
                Text("Suggested title: keep your current title.")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
        }
    }

    /// The circle (finishes it, or opens it again) and the title, tap-to-edit like GoalPlainView.
    private var titleRow: some View {
        TaskGridRow(last: true, minHeight: dp(46)) {
            Button { task.isDone ? model.reopen() : model.markDone() } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(Font.inkBot(.title2, weight: .light))
                    // An open task's circle is its priority's colour.
                    .foregroundStyle(task.isDone ? Color.inkBotTint : (TodoPriorityLook.color(task.priority) ?? Color.inkBotLabel3))
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .disabled(model.gone)
            .inkBotIconLabel(task.isDone ? String(localized: "Done. Open it again") : String(localized: "Mark Done"))
            .accessibilityIdentifier("task.check")
        } text: {
            if model.editingTitle {
                TextField("Task title", text: $model.titleDraft, axis: .vertical)
                    .font(Font.inkBotSystem(.title3, design: .default, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(1...4)
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
                    .onSubmit { model.saveTitle() }
                    .onAppear { focus = .title }
                    .onChange(of: focus) { old, new in if old == .title, new != .title { model.saveTitle() } }
                    .padding(.vertical, dp(4))
                    .accessibilityIdentifier("task.title.field")
            } else {
                Text(task.title.isEmpty ? String(localized: "Untitled Task") : task.title)
                    .font(Font.inkBotSystem(.title3, design: .default, weight: .semibold))
                    .foregroundStyle(task.isDone ? Color.inkBotLabel2 : Color.inkBotLabel)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.vertical, dp(4))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { if !model.gone { model.editTitle() } }
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint(model.gone ? "" : "Edits the title.")
                    .accessibilityAction(named: String(localized: "Rename Task")) { model.editTitle() }
                    .accessibilityIdentifier("task.title")
            }
        }
    }

    /// A finished task says when: "Completed today, 11:40 AM". A tap shows its History.
    @ViewBuilder private var completedRow: some View {
        if task.isDone {
            Button { model.showHistory() } label: {
                TaskGridRow {
                    Image(systemName: "checkmark").foregroundStyle(Color.inkBotLabel2)
                } text: {
                    Text(TaskBarView.completed(task)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the task’s history")
            .accessibilityIdentifier("task.completed")
        }
    }

    /// When it's due: a menu. Red once it's late, orange on its day.
    private var dueRow: some View {
        let now = Date()
        let due = TodoDates.due(task.due)
        let color: Color = {
            guard let due, !task.isDone else { return Color.inkBotLabel }
            if due.hasTime ? due.date < now : Calendar.current.startOfDay(for: due.date) < Calendar.current.startOfDay(for: now) { return Color.inkBotRed }
            return Calendar.current.isDate(due.date, inSameDayAs: now) ? Color.inkBotOrange : Color.inkBotLabel
        }()
        let words = due == nil ? String(localized: "No Date") : TodoWords.dueTile(task, now: now)
        // Its alert, when it has one of its own and this phone rings for it (not a bot's own task).
        let rings = model.hasFields && due != nil && task.whoKind != .bot
        let alert = rings && !task.isDone ? task.alert.flatMap { $0 > 0 ? TodoReminder.alertWords($0) : nil } : nil
        return Menu {
            Button("Today") { model.setDue(now, hasTime: false) }
            Button("Tomorrow") { model.setDue(Calendar.current.date(byAdding: .day, value: 1, to: now), hasTime: false) }
            Button("Next Week") { model.setDue(Calendar.current.date(byAdding: .day, value: 7, to: now), hasTime: false) }
            Button("Choose Date…") { pickDate() }
            if rings {
                Menu("Alert") {
                    Button { model.setAlert(nil) } label: {
                        if (task.alert ?? 0) == 0 { Label("At Its Time", systemImage: "checkmark") } else { Text("At Its Time") }
                    }
                    ForEach(TodoReminder.alerts.filter { $0 > 0 }, id: \.self) { minutes in
                        Button { model.setAlert(minutes) } label: {
                            if task.alert == minutes { Label(TodoReminder.alertWords(minutes), systemImage: "checkmark") } else { Text(TodoReminder.alertWords(minutes)) }
                        }
                    }
                }
            }
            if due != nil { Button("No Due Date", role: .destructive) { model.setDue(nil, hasTime: false) } }
        } label: {
            TaskGridRow {
                Image(systemName: "calendar").foregroundStyle(due == nil || color == Color.inkBotLabel ? Color.inkBotLabel2 : color)
            } text: {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4)))
                    : AnyLayout(HStackLayout(spacing: dp(8)))
                layout {
                    Text(words).foregroundStyle(due == nil ? Color.inkBotLabel2 : color).fixedSize(horizontal: false, vertical: true)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                    if let alert {
                        HStack(spacing: dp(4)) {
                            Image(systemName: "bell").imageScale(.small).accessibilityHidden(true)
                            Text(alert).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityIdentifier("task.alert")
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(model.gone)
        .accessibilityLabel("Due: \(words)\(alert.map { ", alert \($0)" } ?? ""). Change")
        .accessibilityIdentifier("task.due")
    }

    /// The day it starts, once it has one: until then it waits under Upcoming, from then on it is in Today.
    @ViewBuilder private var startRow: some View {
        if model.hasFields, let words = TodoViews.startWords(task, now: Date()) {
            Menu { startChoices } label: {
                TaskGridRow {
                    Image(systemName: "calendar.badge.clock").foregroundStyle(Color.inkBotLabel2)
                } text: {
                    Text(words).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.gone)
            .accessibilityLabel("\(words). Change")
            .accessibilityIdentifier("task.start")
        }
    }

    @ViewBuilder private var startChoices: some View {
        let now = Date()
        Button("Today") { model.setStart(now) }
        Button("Tomorrow") { model.setStart(Calendar.current.date(byAdding: .day, value: 1, to: now)) }
        Button("Next Week") { model.setStart(Calendar.current.date(byAdding: .day, value: 7, to: now)) }
        Button("Choose Date…") { model.pickStart() }
        if task.starts != nil { Button("No Start Date", role: .destructive) { model.setStart(nil) } }
    }

    /// Its priority, once it has one: a flag in the circle's colour.
    @ViewBuilder private var priorityRow: some View {
        if model.hasFields, task.priority > 0 {
            let words = "\(TodoViews.priorityWord(task.priority)) priority"
            Menu { priorityChoices } label: {
                TaskGridRow {
                    Image(systemName: "flag.fill").foregroundStyle(TodoPriorityLook.color(task.priority) ?? Color.inkBotLabel2)
                } text: {
                    Text(words).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.gone)
            .accessibilityLabel("\(words). Change")
            .accessibilityIdentifier("task.priority")
        }
    }

    @ViewBuilder private var priorityChoices: some View {
        ForEach([1, 2, 3], id: \.self) { level in
            Button { model.setPriority(level) } label: {
                if task.priority == level { Label(TodoViews.priorityWord(level), systemImage: "checkmark") } else { Text(TodoViews.priorityWord(level)) }
            }
        }
        if task.priority > 0 { Button("No Priority", role: .destructive) { model.setPriority(0) } }
    }

    /// Its tags, once it has any. A tap changes them.
    @ViewBuilder private var tagsRow: some View {
        if model.hasFields, !task.tags.isEmpty {
            Button { model.editTags() } label: {
                TaskGridRow {
                    Image(systemName: "tag").foregroundStyle(Color.inkBotLabel2)
                } text: {
                    PagesFlowLayout(spacing: dp(6), lineSpacing: 4) {
                        ForEach(task.tags, id: \.self) { tag in TaskTagPill(tag: tag) }
                    }
                    .padding(.vertical, dp(6))
                }
            }
            .buttonStyle(.plain)
            .disabled(model.gone)
            .accessibilityLabel("Tags: \(task.tags.joined(separator: ", ")). Change")
            .accessibilityIdentifier("task.tags")
        }
    }

    private func pickDate() {
        guard let controller = model.controller else { return }
        let due = TodoDates.due(task.due)
        let picker = TodoDatePicker.make(date: due?.date, hasTime: due?.hasTime ?? false, rings: task.whoKind != .bot) { [weak model] date, hasTime in
            model?.setDue(date, hasTime: hasTime)
        }
        controller.present(picker, animated: true)
    }

    /// How it repeats, once it does: a menu ("Every Week"). A task that doesn't has "+ Repeat" under the who row.
    @ViewBuilder private var repeatRow: some View {
        if let rule = task.repeatRule {
            Menu { repeatChoices } label: {
                TaskGridRow {
                    Image(systemName: "repeat").foregroundStyle(Color.inkBotLabel2)
                } text: {
                    Text(TodoWords.repeatLabel(rule)).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.gone)
            .accessibilityLabel("Repeats: \(TodoWords.repeatLabel(rule)). Change")
            .accessibilityIdentifier("task.repeat")
        }
    }

    @ViewBuilder private var repeatChoices: some View {
        ForEach(TodoWords.repeatRules, id: \.self) { rule in
            Button { model.setRepeat(rule) } label: {
                if task.repeatRule == rule { Label(TodoWords.repeatLabel(rule), systemImage: "checkmark") } else { Text(TodoWords.repeatLabel(rule)) }
            }
        }
        if model.store.customRepeatSupported {
            Section("Custom") {
                ForEach(["every:2:weeks", "every:3:months", "after:1:weeks", "after:2:weeks", "after:1:months"], id: \.self) { rule in
                    Button { model.setRepeat(rule) } label: {
                        if task.repeatRule == rule { Label(TodoWords.repeatLabel(rule), systemImage: "checkmark") } else { Text(TodoWords.repeatLabel(rule)) }
                    }
                }
            }
        }
        if task.repeatRule != nil { Button("Don’t Repeat", role: .destructive) { model.setRepeat(nil) } }
    }

    /// Who has it: "You", "You & Hermes", "Finance", with the bot's face, and at the row's end what the bot is doing
    /// ("Working", "Has a question", "Finished its part"); on a task of your own, "Assign". A menu: Just Me, a bot
    /// with you, a bot by itself.
    private var whoRow: some View {
        let bots = PagesNames.scopeChoices(model.context.bots)
        let words = TodoViews.who(task, botName: model.botName)
        return Menu {
            Button { model.assign(.me, bot: nil) } label: {
                if task.whoKind == .me { Label("Just Me", systemImage: "checkmark") } else { Text("Just Me") }
            }
            if !bots.isEmpty {
                Section("With Me") {
                    ForEach(bots, id: \.id) { bot in
                        Button { model.assign(.together, bot: bot.id) } label: {
                            if task.whoKind == .together, task.helper == bot.id { Label(bot.name, systemImage: "checkmark") } else { Text(bot.name) }
                        }
                    }
                }
                Section("By Itself") {
                    ForEach(bots, id: \.id) { bot in
                        Button { model.assign(.bot, bot: bot.id) } label: {
                            if task.whoKind == .bot, task.helper == bot.id { Label(bot.name, systemImage: "checkmark") } else { Text(bot.name) }
                        }
                    }
                }
            }
        } label: {
            TaskGridRow(last: sourceLine == nil && goalShown == nil) {
                Image(systemName: task.whoKind == .together ? "person.2" : "person").foregroundStyle(Color.inkBotLabel2)
            } text: {
                HStack(spacing: dp(6)) {
                    // [Mac UI check 2026-11-13] "You", as the list and the Task Page say it (the pane said "Me").
                    if task.whoKind == .together { Text("You &").foregroundStyle(Color.inkBotLabel) }
                    if let helper = task.helper {
                        HeadImage(raw: model.head(helper), profile: helper, size: dp(18)).frame(width: dp(18), height: dp(18)).accessibilityHidden(true)
                        Text(model.botName(helper)).foregroundStyle(Color.inkBotLabel).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    } else {
                        Text("You").foregroundStyle(Color.inkBotLabel)
                        // [task-lists] The list's bot looks after this task without being on it: said in words, not
                        // with a face (a face means the bot has the task; owner 2026-11-14).
                        if let watched {
                            Text("· \(watched)").foregroundStyle(Color.inkBotLabel2).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                .accessibilityIdentifier("task.watched-by")
                        }
                    }
                    Spacer(minLength: 8)
                    if task.helper != nil {
                        if let state = TodoViews.botState(task, running: model.chatRunning || model.chat?.session.isRunning == true) {
                            Text(state.words)
                                .font(Font.inkBot(.footnote, weight: .medium))
                                .foregroundStyle(TodoInk.color(state.tone))
                                .lineLimit(1)
                                .accessibilityIdentifier("task.bot-state")
                        }
                    } else if task.whoKind == .me, !task.isDone {
                        HStack(spacing: dp(4)) {
                            Text("Assign")
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(model.gone || bots.isEmpty)
        .accessibilityLabel("Who: \(words)\(watched.map { ", \($0)" } ?? "")\(TodoViews.botState(task, running: model.chat?.session.isRunning == true).map { ", \($0.words)" } ?? ""). Change")
        .accessibilityIdentifier("task.who")
    }

    // MARK: [goals] The goal it serves (docs/goals.md "A task in a goal", board 2's right phone)

    /// The task's goal, on an add-on that keeps goals.
    private var goalShown: Goal? {
        guard model.store.goalsSupported, let id = task.goal else { return nil }
        return model.store.goal(id)
    }

    /// The goal's mark in its colour, its name, and at the end its milestone with ›. Its menu: each active goal (then
    /// that goal's milestones), No Goal, and Open Goal.
    @ViewBuilder private var goalRow: some View {
        if let goal = goalShown {
            let milestone = goal.milestone(task.milestone)?.title
            Menu {
                GoalChoiceItems(task: task, store: model.store) { id in openGoal(id) }
            } label: {
                TaskGridRow(last: sourceLine == nil) {
                    GoalMark(color: goal.tint)
                } text: {
                    HStack(spacing: dp(6)) {
                        Text(goal.title).foregroundStyle(Color.inkBotLabel).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                        Spacer(minLength: 8)
                        if let milestone {
                            HStack(spacing: dp(4)) {
                                Text(milestone).lineLimit(1)
                                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                            }
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                            .layoutPriority(-1)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(model.gone || model.store.readOnlyGateway)
            .accessibilityLabel("Goal: \(goal.title)\(milestone.map { ", \($0)" } ?? ""). Change")
            .accessibilityIdentifier("task.goal")
        }
    }

    /// Open Goal: the goal's page over this one.
    private func openGoal(_ id: String) {
        guard let controller = model.controller, model.store.goal(id) != nil else { return }
        controller.present(GoalPage.make(goalID: id, store: model.store, context: model.context), animated: true)
    }

    /// "+ Goal" waits with the quiet words once you have an active goal.
    private var offersGoal: Bool {
        model.store.goalsSupported && task.goal == nil && !model.store.readOnlyGateway
            && model.store.goals.contains { $0.state == .active }
    }

    // MARK: [task-lists] Where it came from, and a bot's offer to close it

    private var watched: String? { TodoLists.watchedBy(task, sections: model.store.sections, botName: model.botName) }
    private var sourceLine: String? { TodoLists.sourceLine(task, now: Date()) }

    /// "Email · Ivy · Nov 13": where the bot found a task it added. A tap opens the link, when it gave one.
    @ViewBuilder private var sourceRow: some View {
        if let line = sourceLine {
            let url = TodoLists.sourceURL(task)
            Button {
                guard let url else { return }
                PagesHaptics.selection()
                UIApplication.shared.open(url)
            } label: {
                TaskGridRow(last: true) {
                    Image(systemName: "tray.and.arrow.down").foregroundStyle(Color.inkBotLabel2)
                } text: {
                    HStack(spacing: dp(6)) {
                        Text(line).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
                        Spacer(minLength: 8)
                        if url != nil {
                            Image(systemName: "arrow.up.right").imageScale(.small).foregroundStyle(Color.inkBotLabel3).accessibilityHidden(true)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(url == nil)
            .accessibilityLabel("From \(line)")
            .accessibilityHint(url == nil ? "" : "Opens it")
            .accessibilityIdentifier("task.source")
        }
    }

    /// A bot thinks the task is done and says why: Mark Done, or Keep Open (and it doesn't ask again).
    @ViewBuilder private var closeOffer: some View {
        if let offer = TodoLists.closeOffer(task), !model.gone {
            TaskCloseOfferCard(line: TodoLists.closeLine(offer, botName: model.botName), enabled: !model.store.readOnlyGateway,
                               done: { model.markDone() },
                               keep: {
                                   PagesHaptics.selection()
                                   Task { if await !model.store.keepOpen(task.id) { PagesHaptics.error() } }
                               })
                .padding(.horizontal, dp(16))
                .padding(.top, dp(8))
                .padding(.bottom, dp(4))
        }
    }

    /// Each optional field has a direct shortcut until it has its own row.
    enum Unset: Hashable { case notes, goal, repeats, priority, tags, start, file }

    private var unset: [Unset] {
        guard !task.isDone, !model.gone else { return [] }
        var out: [Unset] = []
        if task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !model.editingNotes { out.append(.notes) }
        if offersGoal { out.append(.goal) }   // [goals]
        // Your own task repeats; one you share does on an add-on that keeps it (0.1.0). A bot's own never does.
        if task.repeatRule == nil, task.whoKind == .me || (task.whoKind == .together && model.hasFields) { out.append(.repeats) }
        if model.hasFields {
            if task.priority == 0 { out.append(.priority) }
            if task.tags.isEmpty { out.append(.tags) }
            if task.starts == nil { out.append(.start) }
        }
        if model.canAttach, TodoWords.shownMade(task).isEmpty { out.append(.file) }
        return out
    }

    @ViewBuilder private var addFieldsRow: some View {
        let items = unset
        if !items.isEmpty {
            PagesFlowLayout(spacing: dp(16), lineSpacing: 0) {
                ForEach(items, id: \.self) { item in fieldShortcut(item) }
            }
            .buttonStyle(.plain)
            .padding(.leading, TaskGrid.text).padding(.trailing, TaskGrid.edge)
            .padding(.vertical, dp(2))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func fieldShortcut(_ item: Unset) -> some View {
        switch item {
        case .notes:
            Button { model.editNotes() } label: { fieldLabel("+ " + String(localized: "Notes")) }
                .accessibilityLabel("Add Notes")
                .accessibilityIdentifier("task.notes.add")
        case .goal:
            Menu { GoalChoiceItems(task: task, store: model.store) { id in openGoal(id) } } label: { fieldLabel(String(localized: "+ Goal")) }
                .accessibilityLabel("Add to Goal")
                .accessibilityIdentifier("task.goal.add")
        case .repeats:
            Menu { repeatChoices } label: { fieldLabel("+ " + String(localized: "Repeat")) }
                .accessibilityLabel("Repeat")
                .accessibilityIdentifier("task.repeat.add")
        case .priority:
            Menu { priorityChoices } label: { fieldLabel("+ " + String(localized: "Priority")) }
                .accessibilityLabel("Priority")
                .accessibilityIdentifier("task.priority.add")
        case .tags:
            Button { model.editTags() } label: { fieldLabel("+ " + String(localized: "Tags")) }
                .accessibilityLabel("Add Tags")
                .accessibilityIdentifier("task.tags.add")
        case .start:
            Menu { startChoices } label: { fieldLabel("+ " + String(localized: "Start Date")) }
                .accessibilityLabel("Start Date")
                .accessibilityIdentifier("task.start.add")
        case .file:
            Menu { fileChoices } label: { fieldLabel(model.attaching ? String(localized: "Adding…") : String(localized: "+ File")) }
                .disabled(model.attaching)
                .accessibilityLabel("Add a File, Photo or Link")
                .accessibilityIdentifier("task.file.add")
        }
    }

    private func fieldLabel(_ words: String) -> some View {
        Text(words)
            .font(Font.inkBot(.footnote))
            .foregroundStyle(Color.inkBotLabel2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: dp(44), minHeight: dp(44))
            .contentShape(Rectangle())
    }

    @ViewBuilder private var fileChoices: some View {
        Button { model.choosePhoto() } label: { Label("Photo", systemImage: "photo") }
        Button { model.chooseFile() } label: { Label("File", systemImage: "folder") }
        Button { model.addLink() } label: { Label("Link", systemImage: "link") }
    }

    // MARK: Notes

    /// The notes: whole while they are short; longer than three lines they fold to three, with More at the heading's
    /// end (owner 2026-11-12, a bot's twenty-line brief filling the page above the steps: "The notes section takes up
    /// WAY too much space"). A tap on them starts writing (they are whole then); a tap on a link in them opens it.
    @ViewBuilder private var notes: some View {
        let filled = !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if model.editingNotes || filled {
            let long = !model.editingNotes && AttributedTextView.exceeds(
                TodoRich.attributed(task.notes, style: .callout, category: UIContentSizeCategory(typeSize)), lines: Self.notesFold, width: notesWidth)
            TaskBand()
            TaskSectionHead(title: String(localized: "Notes"), count: nil) {
                if long {
                    Button {
                        PagesHaptics.selection()
                        InkBotMotion.withAnimation(.snappy) { notesOpen.toggle() }
                    } label: {
                        HStack(spacing: dp(4)) {
                            Text(notesOpen ? String(localized: "Less") : String(localized: "More"))
                            Image(systemName: notesOpen ? "chevron.up" : "chevron.down").imageScale(.small)
                        }
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(minHeight: dp(32))
                        .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(notesOpen ? String(localized: "Show Less of the Notes") : String(localized: "Show All the Notes"))
                    .accessibilityIdentifier("task.notes.more")
                }
            }
            Group {
                if model.editingNotes {
                    TextField("Notes", text: $model.notes, axis: .vertical)
                        .lineLimit(2...14)
                        .font(Font.inkBot(.callout))
                        .focused($focus, equals: .notes)
                        .onAppear { focus = .notes }
                        .onChange(of: focus) { old, new in if old == .notes, new != .notes { model.saveNotes() } }
                        .id("task.notes")
                        .accessibilityIdentifier("task.notes")
                } else {
                    TodoRichTextView(text: task.notes, style: .callout, maxLines: long && !notesOpen ? Self.notesFold : 0,
                                     identifier: "task.notes.text",
                                     onTap: model.gone || task.isDone ? nil : { model.editNotes() }, open: model.openPath)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { notesWidth = $0 }
                        .accessibilityHint("Edits the notes.")   // Mac pass 2026-11-14: no phone gesture in the words
                    .accessibilityAction(named: String(localized: "Edit Notes")) { model.editNotes() }
                }
            }
            .padding(.horizontal, TaskGrid.edge).padding(.bottom, dp(10))
        }
    }

    // MARK: Steps

    /// Open steps first, then Add step, then the finished ones crossed out (Todoist's order).
    @ViewBuilder private func steps(_ proxy: ScrollViewProxy) -> some View {
        if !(task.isDone && task.steps.isEmpty) {
            let open = task.steps.filter { !$0.done }, done = task.steps.filter(\.done)
            // Your next open step on a task you share: its "You" in the accent.
            let yours = task.whoKind == .me ? nil : open.first { $0.who != "bot" }?.id
            TaskBand()
            TaskSectionHead(title: String(localized: "Steps"), count: task.steps.isEmpty ? nil : "\(done.count)/\(task.steps.count)") { EmptyView() }
            ForEach(Array(open.enumerated()), id: \.element.id) { index, step in
                stepRow(step, yours: step.id == yours, last: false, openIndex: index, openCount: open.count)
            }
            if !model.gone, !task.isDone {
                if model.addingStep {
                    TaskGridRow(last: done.isEmpty) {
                        Image(systemName: "circle").font(Font.inkBot(.title3, weight: .light)).foregroundStyle(Color.inkBotLabel3)
                    } text: {
                        TextField("Add Step", text: $model.newStep)
                            .focused($focus, equals: .step)
                            .submitLabel(.done)
                            .onSubmit { model.addStep(); focus = .step }
                            .onAppear { focus = .step }
                            .onChange(of: focus) { old, new in
                                if old == .step, new != .step {
                                    if !model.newStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.addStep() }
                                    model.addingStep = false
                                }
                            }
                            .accessibilityIdentifier("task.add-step")
                    }
                    .id("task.add-step")
                    .onAppear { DispatchQueue.main.async { InkBotMotion.withAnimation(.snappy) { proxy.scrollTo("task.add-step", anchor: .bottom) } } }
                } else {
                    Button { PagesHaptics.selection(); model.addingStep = true } label: {
                        TaskGridRow(last: done.isEmpty) {
                            Image(systemName: "plus").foregroundStyle(Color.inkBotTintText)
                        } text: {
                            Text("Add Step").foregroundStyle(Color.inkBotTintText)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a Step")
                    .accessibilityIdentifier("task.steps.add")
                }
            }
            ForEach(Array(done.enumerated()), id: \.element.id) { index, step in
                stepRow(step, yours: false, last: index == done.count - 1, openIndex: nil, openCount: 0)
            }
        }
    }

    private func stepRow(_ step: TodoStep, yours: Bool, last: Bool, openIndex: Int?, openCount: Int) -> some View {
        let bot = step.who == "bot"
        let shared = task.whoKind != .me || bot
        let long = step.title.count > TodoSheetView.stepFold
        let editing = model.editingStepID == step.id
        let canReorder = !step.done && openCount > 1 && !model.gone && !task.isDone
        let row = TaskGridRow(last: last) {
            Button { model.toggleStep(step) } label: {
                Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                    .font(Font.inkBot(.title3, weight: .light))
                    .foregroundStyle(Color.inkBotLabel3)
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .inkBotIconLabel(step.done ? String(localized: "Done") : String(localized: "Not done"))
        } text: {
            HStack(alignment: .center, spacing: dp(8)) {
                if editing {
                    TextField("Step", text: $model.stepDraft, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focus, equals: .editStep(step.id))
                        .submitLabel(.done)
                        .onSubmit { model.saveStep() }
                        .onAppear { focus = .editStep(step.id) }
                        .onChange(of: focus) { old, new in
                            if old == .editStep(step.id), new != .editStep(step.id) { model.saveStep() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("task.step.field")
                } else {
                    Text(step.title)
                        .foregroundStyle(step.done ? Color.inkBotLabel3 : Color.inkBotLabel)
                        .strikethrough(step.done, color: Color.inkBotLabel3)
                        .lineLimit(long && !model.openSteps.contains(step.id) ? 2 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if long, !model.openSteps.contains(step.id) {
                                InkBotMotion.withAnimation(.snappy) { model.toggleOpen(step) }
                            } else if !step.done, !model.gone, !task.isDone {
                                model.editStep(step)
                            } else if long {
                                InkBotMotion.withAnimation(.snappy) { model.toggleOpen(step) }
                            }
                        }
                        .accessibilityIdentifier("task.step.title")
                }
                // Whose it is, on a task you share: the bot's face on its steps, "You" on yours.
                if shared {
                    if bot, let helper = task.helper {
                        HeadImage(raw: model.head(helper), profile: helper, size: dp(16)).frame(width: dp(16), height: dp(16))
                            .opacity(step.done ? 0.6 : 1)
                            .accessibilityLabel("\(model.botName(helper))’s")
                    } else {
                        Text("You")
                            .font(Font.inkBot(.footnote, weight: yours ? .semibold : .regular))
                            .foregroundStyle(yours ? Color.inkBotTintText : Color.inkBotLabel2)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel(yours ? String(localized: "Yours, next") : String(localized: "Yours"))
                    }
                }
                if canReorder, !editing {
                    Image(systemName: "line.3.horizontal")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotLabel3)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, dp(6))
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button(step.done ? String(localized: "Mark Not Done") : String(localized: "Mark Done"), systemImage: step.done ? "circle" : "checkmark.circle") { model.toggleStep(step) }
            if !step.done, !model.gone, !task.isDone {
                Button("Edit Step", systemImage: "pencil") { model.editStep(step) }
            }
            if let openIndex, canReorder {
                if openIndex > 0 { Button("Move Up", systemImage: "arrow.up") { model.moveStep(step.id, by: -1) } }
                if openIndex < openCount - 1 { Button("Move Down", systemImage: "arrow.down") { model.moveStep(step.id, by: 1) } }
            }
            if task.whoKind != .me {
                if bot {
                    Button("Take It Myself", systemImage: "person") { model.setStepWho(step, "me") }
                } else {
                    Button("Give to \(model.botName(task.helper))", systemImage: "sparkles") { model.setStepWho(step, "bot") }
                }
            }
            if !step.done, !model.gone, !model.store.readOnlyGateway {
                Button("Turn into Task", systemImage: "arrow.up.right.square") { model.promoteStep(step) }
            }
            Button("Delete Step", systemImage: "trash", role: .destructive) { model.deleteStep(step) }
        }
        return Group {
            if canReorder, !editing {
                row
                    .draggable(step.id)
                    .dropDestination(for: String.self) { items, _ in
                        guard let source = items.first, source != step.id else { return false }
                        model.reorderStep(from: source, to: step.id)
                        return true
                    }
            } else {
                row
            }
        }
    }

    // MARK: Files

    /// What is attached to the task: your own files, photos and links, and what its bot made for it (each of those
    /// with the bot's face at its end). The last row adds one; with nothing attached the section isn't there, and
    /// "+ File" waits with the quiet words under the who row.
    @ViewBuilder private var files: some View {
        let made = TodoWords.shownMade(task)
        if !made.isEmpty {
            let adds = model.canAttach
            TaskBand()
            TaskSectionHead(title: String(localized: "Files"), count: "\(made.count)") { EmptyView() }
            ForEach(Array(made.enumerated()), id: \.element.id) { index, item in
                Button { model.open(item) } label: {
                    TaskGridRow(last: index == made.count - 1 && !adds) {
                        if item.kind == "file" {
                            MediaKindIcon(kind: MediaKinds.kind(ofName: item.ref), fileName: item.ref, size: dp(22))
                        } else {
                            Image(systemName: item.kind == "link" ? "link" : "note.text").foregroundStyle(Color.inkBotLabel2)
                        }
                    } text: {
                        HStack(spacing: dp(8)) {
                            Text(TaskPlainView.fileName(item)).foregroundStyle(Color.inkBotLabel).lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                            Spacer(minLength: 4)
                            if !item.isYours, let helper = task.helper {
                                HeadImage(raw: model.head(helper), profile: helper, size: dp(16)).frame(width: dp(16), height: dp(16))
                                    .accessibilityLabel("From \(model.botName(helper))")
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Share…", systemImage: "square.and.arrow.up") { model.share(item) }
                    if model.store.filesSupported, !model.gone {
                        Button("Remove", systemImage: "trash", role: .destructive) { model.remove(item) }
                    }
                }
                .accessibilityIdentifier("task.made.\(item.kind)")
            }
            if adds {
                Menu { fileChoices } label: {
                    TaskGridRow(last: true) {
                        if model.attaching { ProgressView().controlSize(.small) } else { Image(systemName: "plus").foregroundStyle(Color.inkBotTintText) }
                    } text: {
                        Text(model.attaching ? String(localized: "Adding…") : String(localized: "Add a file, photo or link")).foregroundStyle(model.attaching ? Color.inkBotLabel2 : Color.inkBotTintText)
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.attaching)
                .accessibilityLabel("Add a File, Photo or Link")
                .accessibilityIdentifier("task.files.add")
            }
        }
    }
}

extension TaskPlainView {
    /// What a file, link or note is called on the page: its title; a link with no name of its own shows its address
    /// without "https://" ("irs.gov/forms").
    static func fileName(_ item: TodoMade) -> String {
        let title = item.title.isEmpty ? item.ref : item.title
        guard item.kind == "link", title == item.ref else { return title }
        for scheme in ["https://", "http://"] where title.lowercased().hasPrefix(scheme) {
            let bare = String(title.dropFirst(scheme.count))
            return bare.hasSuffix("/") ? String(bare.dropLast()) : bare
        }
        return title
    }
}

/// [tasks-first] A tag on the task's page: a small soft pill.
struct TaskTagPill: View {
    var tag: String
    var body: some View {
        Text(tag)
            .font(Font.inkBot(.footnote))
            .foregroundStyle(Color.inkBotLabel)
            .lineLimit(1)
            .padding(.horizontal, dp(10)).padding(.vertical, dp(4))
            .background(Capsule().fill(Color(uiColor: TaskPanel.band)))
    }
}

/// [tasks-first] The task view's one-line message box (owner 2026-11-12, mockup 4: "One-line message box, only on a
/// task with a bot. It grows into the full box … when you tap it"): the whole line is one button that gives the chat
/// the screen with its own box and the keys up.
struct TaskMessageLine: View {
    var name: String
    /// What you had started to write in the chat's box: it shows here, so it isn't forgotten.
    var draft: String? = nil
    var action: () -> Void
    static var height: CGFloat {
        if DeviceWord.isMac { return MacIdiom.pt(62) }
        let line = max(InkBotFont.preferred(.callout).lineHeight, InkBotFont.preferred(.title2).lineHeight)
        return max(dp(46), ceil(line) + dp(8)) + dp(16)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(10)) {
                Text(draft ?? String(localized: "Message \(name)"))
                    .font(Font.inkBot(.callout))
                    .foregroundStyle(draft == nil ? Color.inkBotLabel2 : Color.inkBotLabel)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.circle.fill")
                    .font(Font.inkBot(.title2))
                    .foregroundStyle(Color.inkBotLabel3)
                    .accessibilityHidden(true)
            }
            .padding(.leading, dp(16)).padding(.trailing, dp(8))
            .frame(maxWidth: .infinity, minHeight: dp(46))
            .background {
                if Theme.isDesktop {
                    RoundedRectangle(cornerRadius: DesktopRows.radius, style: .continuous).fill(Color.inkBotFill3)
                } else {
                    Capsule().fill(Color(uiColor: TaskPanel.card))
                        .overlay { Capsule().strokeBorder(Color(uiColor: TaskPanel.edge), lineWidth: InkBotShape.hairline) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, dp(12))
        .padding(.top, dp(8)).padding(.bottom, dp(8))
        .frame(height: Self.height)
        .background(Color(uiColor: TaskPanel.fill))
        .accessibilityLabel("Message \(name)")
        .accessibilityValue(draft ?? "")
        .accessibilityHint("Opens the chat")
        .accessibilityIdentifier("task.message")
    }
}

/// [tasks-first] The bot on the task, in its two places. `.ask`: under the who row, only while it waits on an answer
/// from you: who asks and since when, its words, and its answers across the page's width (the best filled, the others
/// tinted; owner 2026-11-09). `.foot`: the page's last section, like the comments under a task in Asana: the bot's
/// name and face, when it spoke, the way into the whole chat, then its latest word, what it just changed and when it
/// looks again. Redrawn every second (the chat's turn has no observation of its own).
struct TaskTeammate: View {
    enum Part { case ask, foot }
    @Bindable var model: TodoSheetModel
    let task: TodoTask
    var part: Part

    var body: some View {
        let _ = model.chatVersion   // subscribe to reactive chat updates without 1 Hz TimelineView polling
        let running = model.chatRunning || model.chat?.session.isRunning == true
        let profile = model.chatBot(task)
        let name = model.botName(profile)
        let summary = task.page?.summary.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = task.statusNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let asks = TodoViews.asksYou(task) && !running
        // Its question (the line it wrote with needs_you), unless its page already says the same. A ready task's line
        // only restates its page ("No reply yet; a nudge is drafted"), so it stands only where there is no page.
        let question = task.status == "needs_you" && !note.isEmpty && !summary.contains(note) ? note : nil
        let latest = model.glimpse()
        let count = model.chat?.session.messages.filter {
            ($0.role == .user || $0.role == .assistant) && !ChatText.trimmed($0.plainText).isEmpty
        }.count ?? 0
        // Its words: its Task Page's summary, else its line; with neither, the chat's newest message.
        let words: String? = {
            if !summary.isEmpty { return summary }
            if question == nil, !note.isEmpty { return note }
            if question == nil, let latest { return latest.mine ? "You: \(latest.words)" : latest.words }
            return nil
        }()
        let answer = model.sentAnswer.flatMap { running || $0.rev == task.rev ? $0.words : nil }
        let choices = asks ? Array(task.choices.prefix(3)) : []
        let actionLinks = asks ? TodoViews.askActionLinks(for: task) : []
        let browserAsk = model.liveBrowserAsk
        Group {
            switch part {
            case .ask:
                if let browserAsk {
                    browserAskCard(name: name, profile: profile, words: browserAsk)
                }
                if asks, words != nil || question != nil || !choices.isEmpty || !actionLinks.isEmpty {
                    askCard(name: name, profile: profile, words: words, question: question, choices: choices, links: actionLinks)
                }
            case .foot:
                foot(name: name, profile: profile, running: running, asks: asks, words: words, question: question,
                     answer: answer, latest: latest, count: count)
            }
        }
    }

    /// Live `browser_ask_user` handoff surfaced at the top of the task even while the bot's turn is still running.
    private func browserAskCard(name: String, profile: String, words: String) -> some View {
        let ink = TodoInk.color(.needsYou)
        return VStack(alignment: .leading, spacing: dp(8)) {
            HStack(spacing: dp(8)) {
                HeadImage(raw: model.head(profile), profile: profile, size: dp(18)).frame(width: dp(18), height: dp(18)).accessibilityHidden(true)
                Text("\(name) needs you in its browser")
                    .font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(ink)
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(words)
                .font(Font.inkBot(.callout, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
                .fixedSize(horizontal: false, vertical: true)
            Button { model.openWatchBrowser() } label: {
                Label("Watch Browser", systemImage: "safari")
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.inkBotOnTintFill)
                    .padding(.horizontal, dp(12))
                    .padding(.vertical, dp(8))
                    .frame(maxWidth: .infinity, minHeight: DeviceWord.isMac ? dp(40) : 44)
                    .background(Capsule().fill(Color.inkBotTintFill))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("task.browser-ask.open")
        }
        .padding(dp(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Theme.isDesktop ? DesktopRows.radius : 14, style: .continuous)
                .fill(ink.opacity(0.12))
        }
        .padding(.horizontal, dp(12))
        .padding(.top, dp(6)).padding(.bottom, dp(10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task.browser-ask")
    }

    /// The bot's question, set off as one soft card in its state's colour, under the who row.
    private func askCard(name: String, profile: String, words: String?, question: String?, choices: [String], links: [TodoMade]) -> some View {
        let tone: TodoTone = task.status == "needs_you" ? .needsYou : .ready
        let ink = TodoInk.color(tone)
        let since = TodoWords.stateTime(task, now: Date())
        return VStack(alignment: .leading, spacing: dp(8)) {
            HStack(spacing: dp(8)) {
                HeadImage(raw: model.head(profile), profile: profile, size: dp(18)).frame(width: dp(18), height: dp(18)).accessibilityHidden(true)
                Text(task.status == "needs_you" ? "\(name) asks" : "\(name) finished its part")
                    .font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(ink)
                if let since { Text("· \(since)").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let words { TodoRichTextView(text: words, style: .callout, identifier: "task.words", open: model.openPath) }
            if let question {
                Text(question)
                    .font(Font.inkBot(.callout, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("task.question")
            }
            if !links.isEmpty {
                VStack(spacing: dp(6)) {
                    ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                        let primary = choices.isEmpty && index == 0
                        Button { model.open(link) } label: {
                            HStack(spacing: dp(6)) {
                                Text(TaskPlainView.fileName(link))
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .fixedSize(horizontal: false, vertical: true)
                                Image(systemName: "arrow.up.right")
                                    .font(Font.inkBot(.caption, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                            .font(Font.inkBot(.subheadline, weight: primary ? .semibold : .medium))
                            .foregroundStyle(primary ? Color.inkBotOnTintFill : Color.inkBotTintText)
                            .padding(.horizontal, dp(12))
                            .padding(.vertical, dp(8))
                            .frame(maxWidth: .infinity, minHeight: DeviceWord.isMac ? dp(40) : 44)
                            .background(Capsule().fill(primary ? Color.inkBotTintFill : Color(uiColor: TaskPanel.fill)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("task.ask.link.\(index)")
                    }
                }
                .padding(.top, dp(2))
            }
            if !choices.isEmpty { answers(choices, name: name).padding(.top, dp(2)) }
        }
        .padding(dp(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Theme.isDesktop ? DesktopRows.radius : 14, style: .continuous)
                .fill(ink.opacity(0.10))
        }
        .padding(.horizontal, dp(12))
        .padding(.top, dp(6)).padding(.bottom, dp(10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task.ask")
    }

    /// The bot's section at the page's foot.
    @ViewBuilder private func foot(name: String, profile: String, running: Bool, asks: Bool, words: String?, question: String?,
                                   answer: String?, latest: TodoSheetModel.Glimpse?, count: Int) -> some View {
        // What it changed, while it is news (ten minutes): the steps and the date already show where things stand.
        let changes = TodoWords.recentChanges(task, within: 600)
        let next = task.isDone ? nil : TodoWords.nextLine(task)?.text
        let later = TodoWords.nextCheckLine(task)
        let unread = latest.map { model.isUnread($0) } ?? false
        // Its words stand here unless they are already in its card under the who row.
        let said = asks ? nil : words
        let says = said != nil || (!asks && question != nil) || answer != nil
        TaskBand()
        HStack(alignment: .center, spacing: dp(8)) {
            HeadImage(raw: model.head(profile), profile: profile, size: dp(20)).frame(width: dp(20), height: dp(20)).accessibilityHidden(true)
            Text(name).font(DeviceWord.isMac ? Font.inkBot(.subheadline, weight: .semibold) : Font.inkBot(.callout, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel).lineLimit(1)
            if let since = task.isDone ? nil : TodoWords.stateTime(task, now: Date()) {
                Text(since).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { model.showChat() } label: {
                HStack(spacing: dp(4)) {
                    if unread { Circle().fill(Color.inkBotTint).frame(width: dp(7), height: dp(7)).accessibilityHidden(true) }
                    Text(unread ? String(localized: "New reply") : (count > 0 ? "\(count) \(count == 1 ? "message" : "messages")" : "Open chat"))
                    Image(systemName: "chevron.right").font(Font.inkBot(.caption2, weight: .semibold))
                }
                .font(Font.inkBot(.subheadline, weight: unread ? .semibold : .regular))
                .foregroundStyle(unread ? Color.inkBotTintText : Color.inkBotLabel2)
                .frame(minHeight: dp(32))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the chat")
            .accessibilityIdentifier("task.chat-line")
        }
        .padding(.horizontal, TaskGrid.edge)
        .frame(minHeight: dp(40))
        .accessibilityElement(children: .contain)
        VStack(alignment: .leading, spacing: dp(6)) {
            if let answer {
                Text("You: \(answer)").foregroundStyle(Color.inkBotLabel2)
                    .accessibilityIdentifier("task.answered")
            }
            if running, answer != nil {
                Text("\(name) is on it…").foregroundStyle(Color.inkBotLabel2)
                    .accessibilityIdentifier("task.working")
            } else if says {
                if let said { TodoRichTextView(text: said, style: .callout, identifier: "task.words", open: model.openPath) }
                if !asks, let question {
                    Text(question).inkBotWeight(.semibold).foregroundStyle(Color.inkBotLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("task.question")
                }
            } else if !asks, count == 0, !task.isDone {
                Text("Ask anything about this task.").foregroundStyle(Color.inkBotLabel2)
            }
            if let next {
                Text(next).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("task.next")
            }
            ForEach(Array(changes.enumerated()), id: \.offset) { _, line in
                Label { Text(line).lineLimit(2) } icon: { Image(systemName: "checkmark").foregroundStyle(Color(uiColor: TodoInk.ready)) }
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    .accessibilityIdentifier("task.change")
            }
            if let later {
                Label(later, systemImage: "clock")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("task.next-check")
            }
        }
        .font(Font.inkBot(.callout))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, TaskGrid.edge).padding(.bottom, dp(10))
    }

    /// The bot's answers, edge to edge (owner 2026-11-09, on the small left-aligned button with words under it: "have
    /// this section fill the entire width of the screen and always be able to fill the width … a primary button and
    /// only two secondary buttons … designed a little bit differently"): the best answer filled, the others tinted, all
    /// equal height within a row, sharing the card's width (`TaskAnswerRow`).
    private func answers(_ choices: [String], name: String) -> some View {
        TaskAnswerRow(spacing: dp(8)) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                Button { model.answer(choice) } label: {
                    Text(choice)
                        .font(Font.inkBot(.subheadline, weight: index == 0 ? .semibold : .medium))
                        .lineLimit(nil)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(index == 0 ? Color.inkBotOnTintFill : Color.inkBotTintText)
                        .padding(.horizontal, dp(10))
                        .padding(.vertical, dp(8))
                        .frame(maxWidth: .infinity, minHeight: DeviceWord.isMac ? dp(40) : 44)
                        .background(RoundedRectangle(cornerRadius: InkBotShape.radius(16, .control), style: .continuous)
                            .fill(index == 0 ? Color.inkBotTintFill : Color(uiColor: TaskPanel.fill)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Sends “\(choice)” to \(name)")
                .accessibilityIdentifier("task.choice.\(index)")
            }
        }
    }
}

/// [tasks] The answers' row: it always fills the width it is given. All on one row when their words fit, what's left
/// over shared between them; else the first (the best answer) across the whole width with the others sharing the row
/// under it; else one under another.
struct TaskAnswerRow: Layout {
    var spacing: CGFloat = dp(8)

    private func rows(_ ideal: [CGFloat], width: CGFloat) -> [[Int]] {
        let all = Array(ideal.indices)
        guard ideal.count > 1 else { return [all] }
        if ideal.reduce(0, +) + spacing * CGFloat(ideal.count - 1) <= width + 0.5 { return [all] }
        let rest = Array(all.dropFirst())
        let share = (width - spacing * CGFloat(rest.count - 1)) / CGFloat(rest.count)
        if rest.allSatisfy({ ideal[$0] <= share + 0.5 }) { return [[0], rest] }
        return all.map { [$0] }
    }

    /// A long reply can be wider than a row on its own. Re-measure at the assigned
    /// width so wrapped words reserve the same height during layout and placement.
    private func measure(_ subviews: Subviews, width proposed: CGFloat?) -> (width: CGFloat, frames: [CGRect]) {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let width = max(0, proposed ?? (ideal.reduce(0, +) + spacing * CGFloat(max(ideal.count - 1, 0))))
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for line in rows(ideal, width: width) where !line.isEmpty {
            let free = max(0, width - spacing * CGFloat(line.count - 1))
            let wanted = line.reduce(CGFloat.zero) { $0 + ideal[$1] }
            let extra = line.count == subviews.count && wanted <= free ? (free - wanted) / CGFloat(line.count) : nil
            let widths = line.map { index in extra.map { ideal[index] + $0 } ?? free / CGFloat(line.count) }
            let height = zip(line, widths).map { index, assigned in
                subviews[index].sizeThatFits(ProposedViewSize(width: assigned, height: nil)).height
            }.max() ?? 0
            var x: CGFloat = 0
            for assigned in widths {
                frames.append(CGRect(x: x, y: y, width: assigned, height: height))
                x += assigned + spacing
            }
            y += height + spacing
        }
        return (width, frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = measure(subviews, width: proposal.width)
        return CGSize(width: result.width, height: result.frames.last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, measure(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The page's two left edges (Todoist's): an icon column, then one text column all the way down.
enum TaskGrid {
    static let edge: CGFloat = MacIdiom.pt(20)
    static let icon: CGFloat = MacIdiom.pt(24)
    static let gap: CGFloat = MacIdiom.pt(14)
    /// Where the text column starts.
    static var text: CGFloat { edge + icon + gap }
}

/// One row on the grid: its icon centred in the icon column, its words in the text column, a thin line under the words
/// unless it is the last of its group.
struct TaskGridRow<Icon: View, Words: View>: View {
    var last = false
    var topLine = false
    var minHeight: CGFloat = DeviceWord.isMac ? dp(40) : 44
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var text: () -> Words

    var body: some View {
        HStack(alignment: .center, spacing: TaskGrid.gap) {
            icon()
                .font(Font.inkBot(.callout))
                .frame(width: TaskGrid.icon)
            text()
                .font(Font.inkBot(DeviceWord.isMac ? .callout : .body))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, DeviceWord.isMac ? 0 : dp(6))
        }
        .padding(.horizontal, TaskGrid.edge)
        .frame(minHeight: minHeight)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { if topLine { TaskPlainHairline().padding(.leading, TaskGrid.text).padding(.trailing, TaskGrid.edge) } }
        .overlay(alignment: .bottom) { if !last { TaskPlainHairline().padding(.leading, TaskGrid.text).padding(.trailing, TaskGrid.edge) } }
    }
}

/// A section's heading: bold, with its count (or when) in grey beside it, and one quiet thing at its end.
struct TaskSectionHead<Trailing: View>: View {
    var title: String
    var count: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
            // [goals step 2] Side by side while they fit; at the largest sizes the count goes under the name, never
            // "Mile… 2 of 5".
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: dp(8)) { name; countText }
                VStack(alignment: .leading, spacing: 0) { name; countText }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, TaskGrid.edge)
        .frame(minHeight: dp(40))
        .accessibilityElement(children: .contain)
    }

    private var name: some View {
        Text(title).font(DeviceWord.isMac ? Font.inkBot(.subheadline, weight: .semibold) : Font.inkBot(.callout, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel).lineLimit(1)
    }
    @ViewBuilder private var countText: some View {
        if let count { Text(count).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(1) }
    }
}

/// The band between two sections, edge to edge.
struct TaskBand: View {
    var body: some View {
        Rectangle().fill(Color(uiColor: TaskPanel.band)).frame(height: dp(8)).padding(.top, dp(2)).accessibilityHidden(true)
    }
}

/// A thin rule on the task's page.
struct TaskPlainHairline: View {
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(Color(uiColor: TaskPanel.edge)).frame(height: InkBotShape.pixel(scale)).accessibilityHidden(true)
    }
}
