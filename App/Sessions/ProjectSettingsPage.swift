// [project-settings] Owner 2026-11-20/21: a project's page had its choices in the ⋯, which was getting long; they are
// one page now (⋯ › Project Settings…), a sheet titled with the project's name. Every change is kept at once (no
// Save): the page behind it redraws as a switch moves. Each setting is per project and follows the owner to their
// other devices in the "sessions" document (`SessionStore+Sync.swift`).
//
//   Look            Icon & Color [project-look] (pushes visual Emoji/Symbol/Color picker); a coding project: Show Branch on Rows
//   Chats           Keep Chats in This Project [project-keep] · Pins Stay in Project [project-pins] ·
//                   Move Quiet Chats to Done [project-auto-done]
//   Coding          Coding Project · Repository
//   Notifications   All, Only When It Needs Me, Mute [project-mute]
//   New Chats       Model, Reasoning [project-new-chat-model]
//   (last)          Icon Guide [coding-pr-review]: the marks the page draws (it was the header's ⓘ)
//
// Home (the chats in no project) has a page too: it keeps what makes sense there (its pins, Done, notifications).

import SwiftUI

/// Shared tick so edits pushed inside the Project Settings sheet (e.g. Icon & Color) refresh the summary row live.
@MainActor @Observable final class ProjectSettingsRefresh {
    var tick = 0
}

struct ProjectSettingsPage: View {
    let project: String
    let projectName: String
    let store: SessionStore
    /// The bot the project's New Chat starts with (its models are the ones offered), and its name.
    var bot: (id: String, name: String)? = nil
    /// The page behind redraws.
    var onChange: () -> Void = {}
    /// Pushes the visual Icon & Color picker inside this settings sheet.
    var onLook: (() -> Void)? = nil
    /// Pushes the project's Repository… configuration page inside this settings sheet.
    var onRepository: (() -> Void)? = nil
    /// [coding-pr-review] Icon Guide: the sheet pushes the project's icon guide (nil: no row).
    var onIconGuide: (() -> Void)? = nil
    /// Push the model directory inside the current project sheet.
    var onModel: (([JobModelProvider]) -> Void)? = nil
    var refresh = ProjectSettingsRefresh()

    /// Bumped by every change: the page reads the store again.
    @State private var tick = 0
    @State private var providers: [JobModelProvider] = []
    @State private var modelsLoaded = false
    @State private var loaded = false

    private var isHome: Bool { project == SessionProjects.homeKey }
    private var coding: Bool { store.isCodingProject(project) }
    private static let botsDefault = ""
    private static let join = "\u{1F}"

    private func bound<Value>(_ get: @escaping () -> Value, _ set: @escaping (Value) -> Void) -> Binding<Value> {
        Binding(get: get, set: { value in
            Haptics.play(.selection)
            set(value)
            tick += 1
            onChange()
        })
    }

    var body: some View {
        let _ = (tick, refresh.tick)
        return InkBotSettingsList {
            if !isHome { look }
            chats
            if !isHome { codingSection }
            notifications
            if !isHome { newChats }
            iconGuide
        }
        .inkBotMacSettingsRows()
        .accessibilityIdentifier("sessions.projectSettings")
        .onAppear { tick += 1 }
        .task {
            guard !loaded else { return }
            loaded = true
            guard !isHome, let bot else { modelsLoaded = true; return }
            let found = await Result.of { try await store.projectModelProviders(profile: bot.id) }
            providers = (try? found.get()) ?? []
            modelsLoaded = true
        }
    }

    // MARK: Chats

    @ViewBuilder private var chats: some View {
        if !isHome {
            Section {
                Toggle("Keep Chats in This Project", isOn: bound({ store.isProjectKept(project) }) { store.setProjectKept(project, $0) })
                    .accessibilityIdentifier("sessions.projectSettings.keep")
            } header: { InkBotSectionLabel { Text("Chats") } } footer: { InkBotSectionFooter {
                Text("Its chats leave Recent and Pinned. Chats that need you still show in New for You. To keep a shortcut under a bot, choose Show Under in the chat’s menu.")
            } }
        }
        Section {
            Toggle("Pins Stay in Project", isOn: bound({ store.isProjectPinsLocal(project) }) { store.setProjectPinsLocal(project, $0) })
                .accessibilityHint("Pinning a chat here pins it in this project only, not in your other lists")
                .accessibilityIdentifier("sessions.projectPage.localPins")
        } header: { if isHome { InkBotSectionLabel { Text("Chats") } } }
        Section {
            Picker("Move Quiet Chats to Done", selection: bound({ store.projectAutoDone(project).days ?? 0 }) { days in
                var rule = store.projectAutoDone(project)
                rule.days = days == 0 ? nil : days
                store.setProjectAutoDone(project, rule)
            }) {
                Text(ProjectAutoDone.title(days: nil)).tag(0)
                ForEach(ProjectAutoDone.dayChoices, id: \.self) { Text(ProjectAutoDone.title(days: $0)).tag($0) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("sessions.projectSettings.autoDone")
            if coding {
                Toggle("When the Pull Request Merges", isOn: bound({ store.projectAutoDone(project).onMerge }) { on in
                    var rule = store.projectAutoDone(project)
                    rule.onMerge = on
                    store.setProjectAutoDone(project, rule)
                })
                .accessibilityIdentifier("sessions.projectSettings.autoDoneMerged")
            }
        } footer: { InkBotSectionFooter { Text("Only on this page. Nothing is archived.") } }
    }

    // MARK: Coding

    @ViewBuilder private var codingSection: some View {
        Section {
            Toggle("Coding Project", isOn: bound({ store.isCodingProject(project) }) { store.setCodingProject(project, $0) })
                .accessibilityIdentifier("sessions.projectSettings.coding")
            if coding, let onRepository {
                let repo = store.prRepo(forProject: project)
                let needsLink = repo == nil && store.prAutoLinkFailed.contains(project)
                Button(action: onRepository) {
                    HStack(spacing: dp(8)) {
                        Text("Repository").foregroundStyle(Color.inkBotLabel)
                        Spacer(minLength: 12)
                        Text(repo.map { SessionStore.folderName($0.path) } ?? String(localized: "Not Linked"))
                            .foregroundStyle(needsLink ? Color.inkBotOrange : Color.inkBotLabel2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        SettingsChevron()
                    }
                    .contentShape(Rectangle())
                    .inkBotMacRowHover()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("sessions.projectSettings.repository")
            }
        } header: { InkBotSectionLabel { Text("Coding") } } footer: { InkBotSectionFooter {
            Text("Shows pull request status, checks, and diff size on this project’s chats.")
        } }
    }

    // MARK: Notifications

    private var notifications: some View {
        Section {
            Picker("Notifications", selection: bound({ store.projectNotify(project) }) { store.setProjectNotify(project, $0) }) {
                ForEach(ProjectNotify.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("sessions.projectSettings.notify")
        } header: { InkBotSectionLabel { Text("Notifications") } } footer: { InkBotSectionFooter {
            Text("Approval requests and questions always notify you. New chats are included once this \(DeviceWord.name) has seen them.")
        } }
    }

    // MARK: New Chats

    /// The picker's tag for a model: its provider and id; "" for the bot's own.
    private static func tag(_ provider: String?, _ model: String?) -> String {
        guard let model, !model.isEmpty else { return botsDefault }
        return (provider ?? "") + join + model
    }

    private var chosenModel: String {
        let choice = store.projectNewChat(project)
        return Self.tag(choice.provider, choice.model)
    }

    /// The chosen model when the list doesn't name it (not loaded yet, or the bot no longer has it): still shown.
    private var strayModel: ProjectNewChat? {
        let choice = store.projectNewChat(project)
        guard let model = choice.model else { return nil }
        let listed = providers.contains { $0.slug == choice.provider && $0.models.contains(model) }
        return listed ? nil : choice
    }

    private var newChats: some View {
        Section {
            if !DeviceWord.isMac, let onModel {
                let current = store.projectNewChat(project)
                let name = current.model.map { ModelNames.displayModelName($0, provider: current.provider ?? "") }
                    ?? String(localized: "Bot’s Default")
                Button {
                    Haptics.play(.selection)
                    onModel(providers)
                } label: {
                    HStack(spacing: dp(8)) {
                        Text("Model").foregroundStyle(Color.inkBotLabel)
                        Spacer(minLength: dp(12))
                        Text(verbatim: name).foregroundStyle(Color.inkBotTintText).lineLimit(1).truncationMode(.middle)
                        SettingsChevron()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!modelsLoaded)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sessions.projectSettings.model")
            } else {
                Picker("Model", selection: bound({ chosenModel }) { tag in
                    var choice = store.projectNewChat(project)
                    let parts = tag.components(separatedBy: Self.join)
                    if tag == Self.botsDefault || parts.count != 2 {
                        choice.provider = nil
                        choice.model = nil
                    } else {
                        choice.provider = parts[0].isEmpty ? nil : parts[0]
                        choice.model = parts[1]
                    }
                    store.setProjectNewChat(project, choice)
                }) {
                    Text("Bot’s Default").tag(Self.botsDefault)
                    if let stray = strayModel, let model = stray.model {
                        Text(ModelNames.displayModelName(model, provider: stray.provider ?? "")).tag(Self.tag(stray.provider, model))
                    }
                    ForEach(providers) { provider in
                        Section(provider.name) {
                            ForEach(provider.models, id: \.self) { model in
                                Text(ModelNames.displayModelName(model, provider: provider.slug)).tag(Self.tag(provider.slug, model))
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("sessions.projectSettings.model")
            }
            Picker("Reasoning", selection: bound({ store.projectNewChat(project).reasoning ?? Self.botsDefault }) { level in
                var choice = store.projectNewChat(project)
                choice.reasoning = level == Self.botsDefault ? nil : level
                store.setProjectNewChat(project, choice)
            }) {
                Text("Bot’s Default").tag(Self.botsDefault)
                ForEach(ConfigCopy.reasoningEfforts, id: \.self) { level in
                    Text(Self.reasoningTitle(level)).tag(level)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("sessions.projectSettings.reasoning")
        } header: { InkBotSectionLabel { Text("New Chats") } } footer: { InkBotSectionFooter {
            Text(Self.newChatsFooter(bot: bot?.name, loaded: modelsLoaded, any: !providers.isEmpty))
        } }
    }

    /// A reasoning level as Settings › Models names it ("Off", "Extra High", "Medium").
    nonisolated static func reasoningTitle(_ level: String) -> String {
        ConfigCopy.optionLabels["agent.reasoning_effort"]?[level] ?? level.prefix(1).uppercased() + level.dropFirst()
    }

    nonisolated static func newChatsFooter(bot: String?, loaded: Bool, any: Bool) -> String {
        let start = String(localized: "New chats you start in this project use these.")
        guard let bot else { return start }
        if loaded, !any { return start + String(localized: " \(bot)’s models couldn’t be listed.") }
        return start + String(localized: " The models are \(bot)’s.")
    }

    // MARK: Icon Guide

    /// [coding-pr-review] Owner 2026-11-21 (option B): the page's marks explained, one row in a last section (Home's
    /// page too). It was the project header's ⓘ.
    @ViewBuilder private var iconGuide: some View {
        if let onIconGuide {
            Section {
                NavRow(title: String(localized: "Icon Guide"), action: onIconGuide)
                    .accessibilityIdentifier("sessions.projectSettings.iconGuide")
            }
        }
    }

    // MARK: Look

    private var look: some View {
        let current = store.projectLook(project)
        return Section {
            if let onLook {
                Button(action: onLook) {
                    ProjectLookLinkLabel(look: current)
                    .inkBotMacRowHover()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("sessions.projectSettings.look")
            }
            if coding {
                Toggle("Show Branch on Rows", isOn: bound({ store.isProjectBranchRows(project) }) { store.setProjectBranchRows(project, $0) })
                    .accessibilityIdentifier("sessions.projectSettings.branchRows")
            }
        } header: { InkBotSectionLabel { Text("Look") } }
    }
}

/// Selecting a model never writes the other New Chats preferences.
struct ProjectModelPicker: View {
    let providers: [JobModelProvider]
    let current: ProjectNewChat
    let query: JobPickerQuery
    let pick: (JobModelChoice?) -> Void

    var body: some View {
        let active = current.model.map { JobModelChoice(provider: current.provider ?? "", model: $0) }
        InkBotSettingsList {
            if query.text.pgTrim.isEmpty {
                Section {
                    JobCheckRow(title: String(localized: "Bot’s Default"), checked: active == nil,
                                identifier: "sessions.projectSettings.model.default") { pick(nil) }
                }
                if let active, !providers.contains(where: { $0.slug == active.provider && $0.models.contains(active.model) }) {
                    Section {
                        JobCheckRow(title: ModelNames.displayModelName(active.model, provider: active.provider),
                                    note: active.model, checked: true,
                                    identifier: "sessions.projectSettings.model.current") { pick(active) }
                    } header: { InkBotSectionLabel { Text("Current") } }
                }
            }
            ScopedModelRows(providers: providers, query: query.text, current: active,
                            prefix: "sessions.projectSettings.model") { pick($0) }
        }
    }
}
