// [jobs] Keep the essentials visible. Templates enter from the jobs list, with their own fields.

import SwiftUI
import UIKit

struct JobEditorView: View {
    @Bindable var model: JobEditorModel
    @State private var showsIcons = false
    @State private var advanced = false
    @Environment(\.inkBotGlassSheet) private var onGlass
    @State private var pageWidth: CGFloat = 0
    @State private var sideInset: CGFloat = 0
    var pickModel: () -> Void
    /// A bot's head (the Bot row).
    var head: (String) -> JSONValue? = { _ in nil }
    var results: JobEditorResults? = nil

    enum Field: Hashable { case name, prompt, custom, slot(String) }
    @FocusState private var focus: Field?

    /// The device's clock style, for the summary sentence ("9:00 AM" or "09:00").
    private static var uses24Hour: Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
    }

    var body: some View {
        let _ = Theme.touch()   // follows a live toggle of the look
        ScrollViewReader { proxy in
            Form {
                if let failure = model.failure { failureSection(failure) }
                if model.isOpenClawReadOnly {
                    Section {
                        Label("Admin scope (`operator.admin`) is required to save OpenClaw cron changes.", systemImage: "lock.shield")
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotOrange)
                    }
                    .jobCard(cardGutter)
                }
                if let blueprint = model.blueprint {
                    Section {
                        Text(blueprint.displayTitle).font(Font.inkBot(.headline))
                            .accessibilityIdentifier("job.editor.top")
                        Text(blueprint.displayDescription)
                            .foregroundStyle(Color.inkBotLabel2)
                            .accessibilityIdentifier("job.editor.start.description")
                    }.jobCard(cardGutter)
                    ForEach(blueprint.fields) { field in slotSection(field) }
                    if model.showsBotRow { botSection }
                    runNowSection.id("job.editor.end")
                } else {
                    promptSection
                    if !model.alternatives.isEmpty {
                        Section {
                            if let suggestion = model.alternatives.first(where: { option in
                                option.hints.contains(where: { model.form.prompt.localizedCaseInsensitiveContains($0) })
                            }) {
                                Button(suggestion.title) { suggestion.open() }
                                    .accessibilityIdentifier("job.editor.suggestedType")
                            }
                            Menu("Other Task Types") {
                                ForEach(model.alternatives.indices, id: \.self) { index in
                                    Button(model.alternatives[index].title) { model.alternatives[index].open() }
                                }
                            }
                        }.jobCard(cardGutter)
                    }
                    scheduleSection.id("job.editor.when")
                    if model.showsBotRow { botSection }
                    if results != nil, model.bots.count > 1 {
                        Section {
                            LabeledContent("Bot", value: model.botNames[model.form.profile] ?? model.form.profile)
                                .accessibilityIdentifier("job.editor.owner")
                        }
                        .jobCard(cardGutter)
                    }
                    deliverySection.id("job.editor.deliver")
                    advancedSection
                    if advanced {
                        if model.showsModelRow { modelSection }
                        if model.isOpenClaw { openClawOptionsSection }
                        if !model.isEdit { runNowSection.id("job.editor.end") }
                    }
                    if let results { historySection(results) }
                }
            }
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let results, let title = results.actionTitle, focus == nil {
                    resultButton(title, results: results)
                }
            }
            .task { await results?.observe() }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { sideInset = $0 }
            .scrollDismissesKeyboard(.interactively)
            .disabled(model.saving)
            .refreshable {
                await model.reloadTargets()
                if model.modelsState == .failed { await model.reloadModels() }
            }
            .onChange(of: model.failureTick) {
                InkBotMotion.withAnimation(.snappy) { proxy.scrollTo("job.editor.failure", anchor: .top) }
            }
            #if DEBUG
            .task {
                // Screenshots: -InkBotPagesJobScroll when|deliver|end (PagesDebug).
                guard let place = UserDefaults.standard.string(forKey: "InkBotPagesJobScroll") else { return }
                if place == "end" { advanced = true }
                try? await Task.sleep(for: .seconds(1.5))
                proxy.scrollTo("job.editor.\(place)", anchor: place == "end" ? .bottom : .top)
            }
            #endif
        }
    }

    @ViewBuilder private var openClawOptionsSection: some View {
        Section {
            Picker("Session Target", selection: $model.form.ocSessionTarget) {
                Text("Isolated").tag("isolated")
                Text("Main Session").tag("main")
                Text("Current").tag("current")
            }
            Picker("Wake Mode", selection: $model.form.ocWakeMode) {
                Text("Now").tag("now")
                Text("Next Heartbeat").tag("next-heartbeat")
            }
            TextField("Timezone (IANA, e.g. America/Chicago)", text: $model.form.ocScheduleTz)
                .font(Font.inkBot(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if model.form.ocSessionTarget != "main" {
                Picker("Thinking", selection: $model.form.ocThinking) {
                    Text("Default").tag("")
                    Text("Off").tag("off")
                    Text("Low").tag("low")
                    Text("Medium").tag("medium")
                    Text("High").tag("high")
                }
                TextField("Timeout seconds (optional)", text: $model.form.ocTimeoutSeconds)
                    .keyboardType(.numberPad)
            }
            TextField("Delivery Target / Peer (optional)", text: $model.form.ocDeliveryTo)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Delivery Thread ID (optional)", text: $model.form.ocDeliveryThreadId)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("Best-effort delivery", isOn: $model.form.ocDeliveryBestEffort)
            Toggle("Delete job after run", isOn: $model.form.ocDeleteAfterRun)
        } header: {
            InkBotSectionLabel { Text("OpenClaw Options") }
        }
        .jobCard(cardGutter)
    }

    private var gutter: CGFloat {
        #if targetEnvironment(macCatalyst)
        Theme.isDesktop ? 20 : 16
        #else
        Theme.isDesktop || pageWidth >= dp(414) ? dp(20) : dp(16)
        #endif
    }
    private var cardGutter: CGFloat {
        #if targetEnvironment(macCatalyst)
        gutter + sideInset
        #else
        gutter
        #endif
    }
    /// A field's placeholder: `InkBotPalette.cardNote`, label 2 on the solid card (the system's placeholder read 1.7:1).
    private static var placeholderInk: Color { Color(uiColor: InkBotPalette.cardNote) }

    private func historySection(_ results: JobEditorResults) -> some View {
        Section {
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(results.lastRun)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .accessibilityIdentifier("job.editor.lastRun")
                if let failure = results.failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(Font.inkBot(.footnote))
                        .lineLimit(2)
                        .foregroundStyle(Color.inkBotRed)
                        .accessibilityIdentifier("job.editor.runFailure")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Button {
                focus = nil
                results.showHistory()
            } label: {
                HStack {
                    Text("Run History").foregroundStyle(Color.inkBotLabel)
                    Spacer(minLength: 8)
                    SettingsChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("job.editor.history")
        }
        .jobCard(cardGutter)
    }

    private func resultButton(_ title: String, results: JobEditorResults) -> some View {
        Button {
            results.performAction()
        } label: {
            Text(title)
                .font(Font.inkBot(.body, weight: .semibold))
                .foregroundStyle(Color.inkBotOnTintFill)
                .padding(.horizontal, dp(16))
                .padding(.vertical, dp(10))
                .frame(maxWidth: .infinity, minHeight: max(44, dp(48)))
                .background(Color.inkBotTintFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!results.actionEnabled)
        .opacity(results.actionEnabled ? 1 : 0.5)
        .accessibilityIdentifier("job.editor.result")
        .padding(.horizontal, gutter)
        .padding(.vertical, dp(8))
    }

    // MARK: Top

    private func failureSection(_ failure: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: dp(4)) {
                Label("Couldn’t save the job", systemImage: "exclamationmark.triangle.fill")
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                Text(failure)
                    .font(Font.inkBot(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.inkBotRed)
            .padding(.vertical, dp(4))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("job.editor.failure")
            .listRowBackground(Color(uiColor: InkBotPalette.sheetCard).overlay(Color.inkBotRed.opacity(0.12)))
        }
        .jobCard(cardGutter)
        .id("job.editor.failure")
    }


    private var botSection: some View {
        Section {
            Picker("Bot", selection: Binding(get: { model.form.profile }, set: { model.chooseProfile($0) })) {
                ForEach(model.bots, id: \.id) { bot in
                    Text(bot.name).tag(bot.id)
                }
            }
            .inkBotMenuPicker()
            .accessibilityIdentifier("job.editor.bot")
        }
        .jobCard(cardGutter)
    }

    private var advancedSection: some View {
        Section {
            Button {
                focus = nil
                InkBotMotion.withAnimation(.snappy) { advanced.toggle() }
            } label: {
                HStack {
                    Text("Advanced").foregroundStyle(Color.inkBotLabel)
                    Spacer()
                    Image(systemName: advanced ? "chevron.up" : "chevron.down")
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("job.editor.advanced")
            .accessibilityValue(advanced ? String(localized: "Expanded") : String(localized: "Collapsed"))
        }
        .jobCard(cardGutter)
    }

    private var iconButton: some View {
        Button {
            focus = nil
            showsIcons = true
        } label: {
            Group {
                if model.taskEmoji.isEmpty, UIDevice.current.userInterfaceIdiom == .phone {
                    ScheduleMark(icon: model.scriptOnly ? .script : .subject(model.taskName), size: 36)
                } else if model.taskEmoji.isEmpty {
                    Image(systemName: "face.smiling").foregroundStyle(Color.inkBotLabel2)
                } else {
                    Text(model.taskEmoji)
                }
            }
            .font(Font.inkBot(.title2))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Task icon")
        .accessibilityValue(model.taskEmoji.isEmpty ? String(localized: "Automatic") : model.taskEmoji)
        .accessibilityIdentifier("job.editor.icon")
        .popover(isPresented: $showsIcons) {
            VStack {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(48)), count: 4)) {
                    ForEach(["🌅", "📰", "📬", "📊", "📁", "📝", "📚", "💡", "🔔", "🗓️", "💼", "💻", "🌱", "🏃", "💧", "🌙"], id: \.self) { icon in
                        Button {
                            model.taskEmoji = icon
                            showsIcons = false
                        } label: {
                            Text(icon).font(Font.inkBot(.title2)).frame(width: 48, height: 48)
                                .background(icon == model.taskEmoji ? Color.inkBotFill3 : .clear, in: Circle())
                        }
                        .accessibilityAddTraits(icon == model.taskEmoji ? .isSelected : [])
                    }
                }
                Button("Automatic") {
                    model.taskEmoji = ""
                    showsIcons = false
                }.frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .padding()
            .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder private var promptSection: some View {
        Section {
            HStack(spacing: dp(8)) {
                iconButton
                TextField(String(localized: "Name"), text: $model.taskName,
                          prompt: Text(model.suggestedName ?? String(localized: "Job name (optional)")).foregroundStyle(Self.placeholderInk))
                    .textInputAutocapitalization(.words)
                    .focused($focus, equals: .name)
                    .submitLabel(model.scriptOnly ? .done : .next)
                    .onSubmit { focus = model.scriptOnly ? nil : .prompt }
                    .accessibilityLabel(String(localized: "Name"))
                    .accessibilityIdentifier("job.editor.name")
            }
        }
        .jobCard(cardGutter)
        Section {
            if model.scriptOnly {
                Text("This job runs a script on \(HostWord.localizedPhrase). It has no AI prompt.")
                    .foregroundStyle(Color.inkBotLabel2)
                    .padding(.vertical, dp(4))
                    .accessibilityIdentifier("job.editor.script-note")
            } else {
                TextField(String(localized: "Prompt"), text: $model.form.prompt,
                          prompt: Text("Task instructions").foregroundStyle(Self.placeholderInk), axis: .vertical)
                    .lineLimit(results != nil && focus != .prompt ? 3...6 : 6...12)
                    .textInputAutocapitalization(.sentences)
                    .focused($focus, equals: .prompt)
                    .padding(.vertical, dp(6))
                    .accessibilityLabel(String(localized: "Prompt"))
                    .accessibilityIdentifier("job.editor.prompt")
                if !model.isEdit, model.blueprint == nil, let expr = Self.recurringPlan(model.form.prompt) {
                    let matches = model.bots.filter { !$0.name.isEmpty && model.form.prompt.localizedCaseInsensitiveContains($0.name) }
                    let bot = matches.count == 1 ? matches.first : nil
                    let summary = JobSchedule.summary(JobSchedule.frequency(for: expr), expr: expr, uses24Hour: Self.uses24Hour)
                    Button {
                        focus = nil
                        if let bot { model.chooseProfile(bot.id) }
                        model.form.frequency = JobSchedule.frequency(for: expr)
                        model.form.schedule = expr
                    } label: {
                        Label([String(localized: "Apply schedule"), bot?.name, summary].compactMap { $0 }.joined(separator: " · "),
                              systemImage: model.form.schedule == expr && (bot == nil || model.form.profile == bot?.id) ? "checkmark.circle" : "clock")
                            .font(Font.inkBot(.subheadline))
                    }
                    .accessibilityIdentifier("job.editor.interpret")
                }
            }
        }
        .jobCard(cardGutter)
    }

    // Local suggestions never submit a job or send the prompt for parsing.
    static func recurringPlan(_ input: String) -> String? {
        var text = input.lowercased().replacingOccurrences(of: "：", with: ":")
        let numbers = Array("零一二三四五六七八九")
        let week = Array("日一二三四五六")
        var days = "*", monthDay = "*"
        if text.contains("工作日") || text.contains("weekdays") { days = "1-5" }
        else if let day = week.firstIndex(where: { text.contains("每周\($0)") || text.contains("每星期\($0)") }) { days = String(day) }
        else if text.contains("每周天") { days = "0" }
        else if text.contains("每小时") || text.contains("hourly") { return "0 * * * *" }
        else if !["每天","每日","daily","every day","每月"].contains(where: { text.contains($0) }) { return nil }
        for i in (1...31).reversed() {
            let chinese = (i >= 20 ? String(numbers[i/10]) : "") + (i >= 10 ? "十" : "") + (i % 10 == 0 ? "" : String(numbers[i%10]))
            for suffix in ["点","时","日","号"] { text = text.replacingOccurrences(of: chinese + suffix, with: String(i) + suffix) }
        }
        text = text.replacingOccurrences(of: "两点", with: "2点").replacingOccurrences(of: "点半", with: ":30")
        if text.contains("每月") {
            guard let match = text.firstMatch(of: /每月\s*(\d{1,2})[日号]/), let day = Int(match.1), (1...31).contains(day) else { return nil }
            monthDay = String(day)
        }
        let found = text.matches(of: /(\d+)\s*(?:[:点时]\s*(\d{1,2})?|(?:am|pm))/)
        guard found.count == 1, let m = found.first, var h = Int(m.1), h <= 23 else { return nil }
        let minute = m.2.flatMap { Int($0) } ?? 0
        guard minute < 60 else { return nil }
        if h < 12 && ["下午","晚上","中午","pm"].contains(where: { text.contains($0) }) { h += 12 }
        if h == 12 && (text.contains("凌晨") || text.contains("12am")) { h = 0 }
        return "\(minute) \(h) \(monthDay) * \(days)"
    }

    // MARK: Schedule

    /// The time wheel's date: hour and minute on a fixed day with no clock change (Jan 1, 2001), in the device's own
    /// zone, so daylight saving never moves the stored hour. Mac pass 2026-11-14: it was a UTC date shown with the
    /// picker's zone set to UTC; the Mac's picker drew 9:00 AM but read itself to VoiceOver in the Mac's zone
    /// ("3:00 AM" in Chicago), since the system picker's spoken value ignores SwiftUI's zone.
    private static let wheelDay: Date = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1)) ?? Date(timeIntervalSinceReferenceDate: 0)

    private static func wheelDate(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: wheelDay)
            ?? wheelDay.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    private static func wheelTime(_ date: Date) -> (hour: Int, minute: Int) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0, parts.minute ?? 0)
    }

    private var timeBinding: Binding<Date> {
        Binding(get: {
            let fields = model.fields
            return Self.wheelDate(hour: fields.hour, minute: fields.minute)
        }, set: { date in
            var fields = model.fields
            (fields.hour, fields.minute) = Self.wheelTime(date)
            model.setFields(fields)
        })
    }

    private func fieldBinding(_ key: WritableKeyPath<JobTimeFields, Int>) -> Binding<Int> {
        Binding(get: { model.fields[keyPath: key] }, set: { next in
            var fields = model.fields
            fields[keyPath: key] = next
            PagesHaptics.selection()
            model.setFields(fields)
        })
    }

    /// Whether the phone keeps the gateway's clock (then "times follow the computer's clock" says nothing).
    private var sameClockAsHost: Bool { model.hostClock() == .shared }
    private var scheduleSection: some View {
        let frequency = model.form.frequency
        let fields = model.fields
        return Section {
            Picker("Repeat", selection: Binding(get: { model.form.frequency }, set: { next in
                PagesHaptics.selection()
                model.setFrequency(next)
                focus = next == .custom ? .custom : nil
            })) {
                ForEach(JobFrequency.allCases) { option in Text(option.title).tag(option) }
            }
            .inkBotMenuPicker()
            .accessibilityIdentifier("job.editor.frequency")
            switch frequency {
            case .weekly:
                JobWeekdayPicker(days: fields.weekdays) { day in
                    if model.toggleWeekday(day) { PagesHaptics.selection() } else { Haptics.play(.warning) }
                }
                .accessibilityIdentifier("job.editor.day")
            case .monthly:
                Picker("Day of the Month", selection: fieldBinding(\.day)) {
                    ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
                }
                .inkBotMenuPicker()
                .accessibilityIdentifier("job.editor.monthday")
            case .hourly:
                Picker("Minutes Past the Hour", selection: fieldBinding(\.minute)) {
                    ForEach(JobSchedule.minuteChoices(current: fields.minute), id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                }
                .inkBotMenuPicker()
                .accessibilityIdentifier("job.editor.minute")
            default:
                EmptyView()
            }
            if frequency.isTimed && frequency != .hourly {
                InkBotDatePicker(String(localized: "Time"), selection: timeBinding)
                    .accessibilityIdentifier("job.editor.time")
            }
            if frequency == .custom {
                TextField("Custom Schedule", text: Binding(get: { model.form.schedule }, set: { model.setCustomSchedule($0) }),
                          prompt: Text(JobSchedule.customPlaceholder).foregroundStyle(Self.placeholderInk))
                    .font(Font.inkBotSystem(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    .environment(\.layoutDirection, .leftToRight)
                    .focused($focus, equals: .custom)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .padding(.vertical, dp(4))
                    .accessibilityLabel(String(localized: "Custom Schedule"))
                    .accessibilityIdentifier("job.editor.custom")
            }
        } footer: { InkBotSectionFooter {
            VStack(alignment: .leading, spacing: dp(4)) {
                if frequency == .custom {
                    if model.scheduleRejected, let failure = model.failure {
                        Text(failure).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("job.editor.custom.rejected")
                    } else if let preview = JobSchedule.customPreview(model.form.schedule), !preview.isEmpty {
                        Text(preview).foregroundStyle(Color.inkBotLabel).accessibilityIdentifier("job.editor.summary")
                    }
                    if let next = model.nextRunWords() { Text(next).accessibilityIdentifier("job.editor.next-run") }
                    Text(JobSchedule.customHint)
                } else {
                    Text(JobSchedule.summary(frequency, expr: model.form.schedule, uses24Hour: Self.uses24Hour))
                        .foregroundStyle(Color.inkBotLabel)
                        .accessibilityIdentifier("job.editor.summary")
                    if let next = model.nextRunWords() { Text(next).accessibilityIdentifier("job.editor.next-run") }
                    if let skip = JobSchedule.skipNote(frequency, fields) {
                        Text(skip).accessibilityIdentifier("job.editor.skip-note")
                    }
                    if frequency.isTimed && !sameClockAsHost { Text(JobSchedule.clockNote) }
                }
            }
        }.jobGlassInk() }
        .jobCard(cardGutter)
    }

    // MARK: Delivery, model, run once

    /// A row's mark: Run History's clock, a platform's own mark, a bot's face.
    private func deliveryIcon(_ id: String) -> AnyView {
        if id == JobDelivery.inbox { return AnyView(JobSymbolTile(symbol: "tray", size: 28)) }
        if id == JobDelivery.fallback {
            return AnyView(JobSymbolTile(symbol: "clock.arrow.circlepath", size: 28))
        }
        if id.hasPrefix("bot-chat:") {
            let profile = String(id.dropFirst("bot-chat:".count))
            return AnyView(HeadImage(raw: head(profile), profile: profile, size: dp(28)).frame(width: dp(28), height: dp(28)))
        }
        if id == "origin" { return AnyView(JobSymbolTile(symbol: "arrow.uturn.backward", size: 28)) }
        let platform = id.split(separator: ":").first.map(String.init) ?? id
        return AnyView(PlatformMark(source: platform, size: 28))
    }

    private func deliveryTitle(_ row: DeliveryRow) -> String {
        if row.id.hasPrefix("bot-chat:"), let name = model.botNames[String(row.id.dropFirst("bot-chat:".count))], !name.isEmpty {
            return name
        }
        return row.title
    }

    private func deliveryRow(_ row: DeliveryRow) -> some View {
        JobCheckRow(title: row.title, note: row.note, checked: row.checked, enabled: row.selectable,
                    icon: deliveryIcon(row.id), identifier: "job.editor.deliver.\(row.id)") {
            if model.toggleDelivery(row.id) { PagesHaptics.selection() }
        }
    }

    @ViewBuilder
    private var deliverySection: some View {
        let groups = model.deliveryGroups
        Section {
            ForEach(groups.places.filter { $0.id == JobDelivery.inbox }) { deliveryRow($0) }
            ForEach(groups.bots) { deliveryRow($0) }
            ForEach(groups.places.filter { $0.id != JobDelivery.inbox }) { deliveryRow($0) }
            if model.targetsState == .loading { loadingRow }
        } header: { JobHeader {
            Text(String(localized: "Send Results To"))
        } } footer: { InkBotSectionFooter {
            VStack(alignment: .leading, spacing: dp(4)) {
                if model.targetsState == .failed {
                    placesFailed.accessibilityIdentifier("job.editor.deliver.failed")
                } else if model.targetsState == .loaded {
                    if model.isOpenClaw {
                        Text("OpenClaw doesn’t support Inbox or bot chat delivery.")
                    } else {
                        if !model.canDeliverToInbox {
                            Text("This gateway doesn’t offer Inbox delivery for this bot.")
                                .accessibilityIdentifier("job.editor.deliver.no-inbox")
                        }
                        if !model.offersBotChats {
                            Text("This gateway lists no bot chats for delivery.")
                        }
                    }
                }
                if let note = JobDelivery.needsHomeNote(groups.needsHome) {
                    Text(note).accessibilityIdentifier("job.editor.deliver.needs-home")
                }
                Text(String(localized: "Every result is also kept in the job’s Run History."))
            }
        }.jobGlassInk() }
        .jobCard(cardGutter)
    }

    /// The places to deliver to didn't load. [mac] There is no pull to refresh with a mouse: a Try Again button instead.
    @ViewBuilder private var placesFailed: some View {
        if DeviceWord.isMac {
            HStack(spacing: dp(6)) {
                Text(String(localized: "Couldn’t load the other places."))
                Button("Try Again") { Task { await model.reloadTargets() } }.buttonStyle(.borderless)
            }
        } else {
            Text("Couldn’t load the other places. Pull down to try again.")
        }
    }

    private var loadingRow: some View {
        HStack(spacing: dp(10)) {
            ProgressView().controlSize(.small)
            Text("Loading other places…").foregroundStyle(Color.inkBotLabel2)
        }
        .accessibilityElement(children: .combine)
    }

    private var modelSection: some View {
        Section {
            Button(action: pickModel) {
                HStack(spacing: dp(8)) {
                    Text("Model").foregroundStyle(Color.inkBotLabel)
                    Spacer(minLength: 8)
                    Text(model.modelWords).foregroundStyle(Color.inkBotLabel2).multilineTextAlignment(.trailing)
                    SettingsChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Model"))
            .accessibilityValue(model.modelWords)
            .accessibilityAddTraits(.isButton)
            // With its children ignored, the row's own press never reached the button: VoiceOver (and an
            // accessibility press on the Mac) did nothing. The default action opens the picker as a click does.
            .accessibilityAction { pickModel() }
            .accessibilityIdentifier("job.editor.model")
        } footer: { InkBotSectionFooter {
            // [model-scope] Owner 2026-11-03: a job's model is its own; Default is its bot's.
            Text(JobWords.modelScope(bot: model.botNames[model.form.profile])).accessibilityIdentifier("job.editor.model-scope")
        }.jobGlassInk() }
        .jobCard(cardGutter)
    }

    /// Create only: the first run starts as soon as the job exists, so its result can be checked right away.
    private var runNowSection: some View {
        Section {
            Toggle("Run Once Now", isOn: Binding(get: { model.form.runNow }, set: { on in
                PagesHaptics.selection()
                model.form.runNow = on
            }))
                .accessibilityIdentifier("job.editor.run-now")
        } footer: { InkBotSectionFooter {
            Text("Runs it as soon as it’s created, so you can check the result.")
        }.jobGlassInk() }
        .jobCard(cardGutter)
    }

    // MARK: Blueprint fields

    private func optionalHeader(_ title: String, optional: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            if optional {
                Spacer(minLength: 8)
                // On the glass in full ink, regular against the semibold title (label 3 read under 2:1 over the blur).
                Text(String(localized: "Optional")).textCase(nil).inkBotWeight(.regular)
                    .foregroundStyle(onGlass ? Color(uiColor: InkBotPalette.glassInk2) : Color.inkBotLabel3)
            }
        }
    }

    private func slotBinding(_ field: BlueprintField) -> Binding<String> {
        Binding(get: { model.form.slots[field.name] ?? "" }, set: { model.setSlot(field.name, $0) })
    }

    @ViewBuilder
    private func slotSection(_ field: BlueprintField) -> some View {
        let control = JobBlueprints.control(field)
        let value = model.form.slots[field.name] ?? ""
        Section {
            switch control {
            case .time:
                InkBotDatePicker(field.displayTitle, selection: Binding(get: {
                    let time = JobBlueprints.time(value) ?? (hour: 9, minute: 0)
                    return Self.wheelDate(hour: time.hour, minute: time.minute)
                }, set: { date in
                    let time = Self.wheelTime(date)
                    model.setSlot(field.name, JobBlueprints.timeValue(hour: time.hour, minute: time.minute))
                }), displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("job.editor.slot.\(field.name)")
            case .choice:
                Picker(field.displayTitle, selection: Binding(get: { value }, set: { next in
                    PagesHaptics.selection()
                    model.setSlot(field.name, next)
                })) {
                    if !field.options.contains(value) {
                        Text(value.isEmpty ? (field.optional ? String(localized: "None") : String(localized: "Choose")) : JobBlueprints.optionLabel(field, value)).tag(value)
                    } else if field.optional {
                        Text("None").tag("")
                    }
                    ForEach(field.options, id: \.self) { Text(JobBlueprints.optionLabel(field, $0)).tag($0) }
                }
                .inkBotMenuPicker()
                .accessibilityIdentifier("job.editor.slot.\(field.name)")
            case .deliver:
                ForEach(model.slotDeliveryRows(value).filter { $0.selectable || $0.checked }) { row in
                    JobCheckRow(title: deliveryTitle(row), note: row.note, checked: row.checked, enabled: row.selectable,
                                icon: deliveryIcon(row.id), identifier: "job.editor.slot.\(field.name).\(row.id)") {
                        guard !row.checked else { return }
                        PagesHaptics.selection()
                        model.setSlot(field.name, row.id)
                    }
                }
                if model.targetsState == .loading { loadingRow }
            case .text:
                TextField(field.displayTitle, text: slotBinding(field),
                          prompt: Text(JobBlueprints.placeholder(field)).foregroundStyle(Self.placeholderInk), axis: .vertical)
                    .lineLimit(1...6)
                    .focused($focus, equals: .slot(field.name))
                    .padding(.vertical, dp(2))
                    .accessibilityLabel(field.displayTitle)
                    .accessibilityIdentifier("job.editor.slot.\(field.name)")
            }
        } header: { JobHeader {
            if control == .text || control == .deliver {
                optionalHeader(field.displayTitle, optional: field.optional).textCase(nil)
            }
        } } footer: { InkBotSectionFooter {
            if model.failedField == field.name, let failure = model.failure {
                Text(failure).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("job.editor.slot.\(field.name).error")
            } else if control == .deliver, model.targetsState == .failed {
                placesFailed
            } else if control == .deliver {
                VStack(alignment: .leading, spacing: dp(4)) {
                    if let note = JobDelivery.needsHomeNote(JobDelivery.groups(model.slotDeliveryRows(value)).needsHome) { Text(note) }
                    Text(String(localized: "Every result is also kept in the job’s Run History."))
                }
            } else if let help = JobBlueprints.fieldHelp(field) {
                Text(help)
            }
        }.jobGlassInk() }
        .jobCard(cardGutter)
    }
}

// MARK: - Pieces

/// A section header on the sheet's glass: the primary label, semibold (the system grey read 3.2:1 over the blur). The
/// Desktop Look keeps its own label.
private struct JobHeader<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if Theme.isDesktop {
            InkBotSectionLabel { content }
        } else {
            InkBotSectionLabel { content }.foregroundStyle(Color(uiColor: InkBotPalette.glassInk2)).fontWeight(.semibold)
        }
    }
}

private extension View {
    /// A section of rows people read: a solid card on the glass (`inkBotSheetRows`), `gutter` in from the sheet's edges.
    func jobCard(_ gutter: CGFloat) -> some View {
        listSectionMargins(.horizontal, gutter).inkBotSheetRows()
    }

    /// Words standing on the sheet's glass (a footer): `InkBotPalette.glassInk2`, the primary label there (the footer's grey
    /// read about 3:1 over the blur), the secondary label off the glass. Words that bring their own colour keep it.
    func jobGlassInk() -> some View {
        foregroundStyle(Color(uiColor: InkBotPalette.glassInk2))
    }
}

/// Weekly's days, one button each in the week's order for the phone's region; any number of them can be on, never none.
struct JobWeekdayPicker: View {
    /// Cron days, 0 = Sunday.
    var days: [Int]
    var toggle: (Int) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 38

    private var order: [Int] {
        let first = Calendar.current.firstWeekday - 1
        return (0..<7).map { (first + $0) % 7 }
    }

    var body: some View {
        let calendar = Calendar.autoupdatingCurrent
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        let names = calendar.shortStandaloneWeekdaySymbols
        Group {
            if DeviceWord.isMac {
                weekdayRow(names, fallback: letters)
            } else {
                ViewThatFits(in: .horizontal) {
                    weekdayRow(names, wide: true)
                    weekdayRow(letters)
                }
            }
        }
        .padding(.vertical, dp(4))
        .accessibilityElement(children: .contain)
    }

    /// The wider mobile row must fit all seven localized names and preserve their touch targets.
    private func weekdayRow(_ names: [String], fallback: [String]? = nil, wide: Bool = false) -> some View {
        let desk = Theme.isDesktop
        let side = InkBotFont.scaled(min(size, 46)).rounded()
        let shape = RoundedRectangle(cornerRadius: desk ? DesktopRows.radius : side / 2, style: .continuous)
        let accessibilityNames = Calendar.autoupdatingCurrent.standaloneWeekdaySymbols
        return HStack(spacing: 0) {
            ForEach(order, id: \.self) { day in
                let on = days.contains(day)
                Button { toggle(day) } label: {
                    Group {
                        if let fallback {
                            ViewThatFits(in: .horizontal) {
                                Text(names[day]).fixedSize()
                                Text(fallback[day])
                            }
                            .padding(.horizontal, dp(2))
                        } else {
                            Text(names[day]).fixedSize()
                                .padding(.horizontal, wide ? dp(4) : 0)
                        }
                    }
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(on && !desk ? Color.inkBotOnTintFill : (on ? Color.inkBotLabel : Color.inkBotLabel2))
                    .frame(width: wide ? nil : side, height: side)
                    .frame(minWidth: side)
                    .background(shape.fill(on ? (desk ? Color(uiColor: InkBotPalette.cellPressed) : Color.inkBotTintFill) : (desk ? Color.clear : Color.inkBotFill3)))
                    .overlay(shape.strokeBorder(desk ? (on ? Color.inkBotLabel3 : Color.inkBotStroke) : Color.clear, lineWidth: InkBotShape.hairline))
                    .frame(minWidth: wide ? 44 : nil, maxWidth: .infinity, minHeight: dp(44))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityNames[day])
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("job.editor.weekday.\(day)")
            }
        }
    }
}

/// A symbol on a soft grey tile, the size and corners of `PlatformMark` (Run History's row, a template's list row).
struct JobSymbolTile: View {
    var symbol: String
    var size: CGFloat = 28
    var tint: Color = .inkBotLabel2

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(tint.opacity(0.18))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol).resizable().scaledToFit().fontWeight(.semibold)
                    .frame(width: size * 0.56, height: size * 0.56)
                    .foregroundStyle(tint)
            }
            .accessibilityHidden(true)
    }
}
