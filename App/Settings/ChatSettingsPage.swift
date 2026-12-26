// Mobile keeps common chat controls. Mac also offers desktop and keyboard preferences.
import SwiftUI
import UIKit

/// Root-style row IDs rendered inside Chat (`row:<id>`).
enum ChatSettingsRows {
    static let dictationShortcut = "row:dictation-shortcut"
    static let workSummary = "row:work-summary"
    static let showFileChanges = "row:show-file-changes"
    static let showTaskProgress = "row:show-task-progress"
    static let newChatAsksProject = "row:new-chat-asks-project"
    static let desktopModelSync = "row:desktop-model-sync"
    static let attachmentLimit = "row:attachment-limit"
    static let sendWhileBusy = "row:send-while-busy"
    static let openLinksIn = "row:open-links-in"
    static let newChatMode = "row:new-chat-mode"
    static let newChatKey = "row:new-chat-key"
    static let newChatProject = "row:new-chat-project"
    static let shortcutDefaultBot = "row:shortcut-default-bot"
    static let resumeLastChat = "row:resume-last-chat"
    static let tips = "row:tips"
    static let sessionStrip = "row:session-strip"
    static let messageReactions = "row:message-reactions"
    static let swipeLeft = "row:swipe-left"

    static func isDisplayOption(_ row: String?) -> Bool {
        row == showFileChanges || row == showTaskProgress || row == messageReactions
    }

    static func contains(_ row: String) -> Bool {
        switch row {
        case dictationShortcut, workSummary, showFileChanges, showTaskProgress, newChatAsksProject, desktopModelSync, attachmentLimit,
             sendWhileBusy, openLinksIn, newChatMode, newChatKey, newChatProject, shortcutDefaultBot,
             resumeLastChat, tips, sessionStrip, messageReactions, swipeLeft:
            true
        default:
            false
        }
    }
}

enum ChatSettingsPage {
    static var title: String { String(localized: "Chat") }

    static func make(model: SettingsRootModel, router: SettingsRouter, actions: SettingsFileActions, reveal: String? = nil) -> UIViewController {
        let page = SettingsPageController(title: title, ChatSettingsPageView(model: model, router: router, actions: actions, reveal: reveal))
        page.view.accessibilityIdentifier = "settings.chat-page"
        return page
    }
}

struct ChatSettingsPageView: View {
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    let actions: SettingsFileActions
    var reveal: String?
    @State private var revealed: String?

    var body: some View {
        ScrollViewReader { proxy in
            InkBotSettingsList {
                ChatSections(model: model, router: router, actions: actions, revealed: revealed,
                             displayExpanded: ChatSettingsRows.isDisplayOption(reveal))
            }
            .accessibilityIdentifier("settings.chat-list")
            .onAppear { model.refresh() }
            .task {
                guard let reveal else { return }
                try? await Task.sleep(for: .milliseconds(350))
                InkBotMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
                revealed = reveal
                try? await Task.sleep(for: .seconds(1.4))
                revealed = nil
            }
        }
    }
}

/// Chat's grouped sections, shared by iPhone's ChatSettingsPage and Mac's Chat category pane.
struct ChatSections: View {
    @Bindable var model: SettingsRootModel
    let router: SettingsRouter
    let actions: SettingsFileActions
    var revealed: String?
    /// True on iPhone/iPad (where Reopen Last Chat & In-App Tips live under Chat › Startup & Models);
    /// false in Mac two-column mode (where they live under General › App & Sharing).
    var includeAppStartup = true

    @State var displayExpanded = false
    @AppStorage(ChatProgressPreference.key) private var showTaskProgress = true
    @AppStorage(SendWhileBusy.key) private var savedSendMode: SendWhileBusy?

    private var notes: Bool { DeviceWord.isMac }

    var body: some View {
        WorkActivitySections(revealed: revealed)
        toolbarAndNavigationSection
        #if targetEnvironment(macCatalyst)
        sendWhileReplyingSection
        sendingAndNewChatsSection
        startupAndModelsSection
        #else
        if model.configStore != nil {
            Section {
                Toggle(isOn: Binding(get: { model.resumeLastSession }, set: { model.setResumeLastSession($0) })) {
                    SettingsRowLabel(title: String(localized: "Resume Last Chat"), systemImage: "arrow.counterclockwise")
                }
                .accessibilityIdentifier("settings.resume-last-chat")
                .revealRow(ChatSettingsRows.resumeLastChat, revealed)
            } header: { InkBotSectionLabel { Text("Startup") } }
        } else {
            Section {
                NavRow(title: String(localized: "Largest Attachment"), systemImage: "paperclip", value: String(localized: "\(model.attachmentLimit) MB")) {
                    router.push(String(localized: "Largest Attachment"), AttachmentLimitPage { model.attachmentLimit = $0 })
                }
                .accessibilityIdentifier("settings.attachment-limit")
                .revealRow(ChatSettingsRows.attachmentLimit, revealed)
            } header: { InkBotSectionLabel { Text("Attachments") } }
        }
        #endif
        moreDisplayOptions
            .onChange(of: revealed, initial: true) { _, id in
                if ChatSettingsRows.isDisplayOption(id) { displayExpanded = true }
            }
    }

    // These control independent cards and reactions. Search can still open them directly.
    private var moreDisplayOptions: some View {
        Section {
            Button {
                if UIDevice.current.userInterfaceIdiom == .phone { Haptics.play(.selection) }
                InkBotMotion.withAnimation { displayExpanded.toggle() }
            } label: {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "More display options"), systemImage: "slider.horizontal.3")
                    Spacer(minLength: 0)
                    Image(systemName: displayExpanded ? "chevron.down" : "chevron.forward")
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .foregroundStyle(Color(uiColor: InkBotPalette.settingsChevron))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(displayExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
            .accessibilityIdentifier("settings.more-display-options")
            if displayExpanded { displayOptions }
        }
    }

    // MARK: Additional display options

    @ViewBuilder private var displayOptions: some View {
        if model.isOpenClaw {
            let hint = DeviceWord.isMac ? String(localized: "Show the task plan in the Info panel.") : String(localized: "Show active task progress above the message bar.")
            Toggle(isOn: Binding(get: { showTaskProgress }, set: { ChatProgressPreference.isEnabled = $0 })) {
                SettingsRowLabel(title: SettingsSearch.showTaskProgressLabel, systemImage: "checklist")
            }
            .help(hint)
            .accessibilityHint(Text(hint))
            .accessibilityIdentifier("settings.show-task-progress")
            .revealRow(ChatSettingsRows.showTaskProgress, revealed)
        } else {
            let fileChanges = Binding(get: { model.fileChanges }, set: { (value: FileChangesLook) in
                Haptics.play(.selection)
                model.fileChanges = value
                ToolCallSettings.fileChanges = value
                AppLog.note("settings", "File Changes set to \(value.rawValue)")
            })
            if DeviceWord.isMac {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "File Changes"), systemImage: "doc.badge.ellipsis")
                    Spacer(minLength: 16)
                    MacPopUp(label: String(localized: "File Changes"), selection: fileChanges, options: FileChangesLook.allCases) { $0.title }
                        .accessibilityIdentifier("settings.show-file-changes")
                        .inkBotMacSettingsControl()
                }
                .help(ChatRowNotes.showFileChanges)
                .revealRow(ChatSettingsRows.showFileChanges, revealed)
            } else {
                SettingsMenuRowFace(title: String(localized: "File Changes"), systemImage: "doc.badge.ellipsis", value: model.fileChanges.title)
                .overlay {
                    Menu {
                        Picker("File Changes", selection: fileChanges) {
                            ForEach(FileChangesLook.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Color.clear.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("File Changes")
                    .accessibilityValue(model.fileChanges.title)
                    .accessibilityIdentifier("settings.show-file-changes")
                }
                .revealRow(ChatSettingsRows.showFileChanges, revealed)
            }
            #if targetEnvironment(macCatalyst)
            Toggle(isOn: Binding(get: { model.messageReactions }, set: { on in
                model.messageReactions = on
                MessageReactionsPref.isOn = on
            })) {
                SettingsRowLabel(title: String(localized: "Message Reactions"), systemImage: "face.smiling")
            }
            .help(ChatRowNotes.messageReactions)
            .accessibilityIdentifier("settings.message-reactions")
            .revealRow(ChatSettingsRows.messageReactions, revealed)
            #endif
        }
    }

    // MARK: 2. Toolbar & Navigation

    private var toolbarAndNavigationSection: some View {
        Section {
            #if targetEnvironment(macCatalyst)
            Toggle(isOn: Binding(get: { model.sessionStrip }, set: { on in
                model.sessionStrip = on
                SessionStripPref.isOn = on
            })) {
                SettingsRowLabel(title: String(localized: "Other Chats at the Top"), systemImage: "capsule")
            }
            .accessibilityIdentifier("settings.session-strip")
            .revealRow(ChatSettingsRows.sessionStrip, revealed)
            #else
            sendMenu
            #endif
            let linkChoice = Binding(get: { model.linkChoice }, set: { (value: LinkBrowserChoice) in
                Haptics.play(.selection)
                model.linkChoice = value
                LinkBrowserChoice.stored = value
                AppLog.note("settings", "Open Links In set to \(value.saved)")
            })
            let linkChoices = LinkOpener.choices(installed: model.linkBrowsers)
            if DeviceWord.isMac {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: SettingsSearch.openLinksInLabel, systemImage: "safari")
                    Spacer(minLength: 16)
                    MacPopUp(label: SettingsSearch.openLinksInLabel, selection: linkChoice, options: linkChoices) {
                        $0.title(installed: model.linkBrowsers)
                    }
                    .accessibilityIdentifier("settings.open-links-in")
                    .inkBotMacSettingsControl()
                }
                .help("Web links without an installed app of their own open in this browser. Pages and files your bots make always open in the app.")
                .revealRow(ChatSettingsRows.openLinksIn, revealed)
            } else {
                SettingsMenuRowFace(title: String(localized: "Open Links Using"), systemImage: "safari", value: model.linkChoice.title(installed: model.linkBrowsers))
                .overlay {
                    Menu {
                        Picker(SettingsSearch.openLinksInLabel, selection: linkChoice) {
                            ForEach(linkChoices, id: \.self) { Text($0.title(installed: model.linkBrowsers)).tag($0) }
                        }
                    } label: {
                        Color.clear.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(String(localized: "Open Links Using"))
                    .accessibilityValue(model.linkChoice.title(installed: model.linkBrowsers))
                    .accessibilityIdentifier("settings.open-links-in")
                }
                .revealRow(ChatSettingsRows.openLinksIn, revealed)
            }
        } header: { InkBotSectionLabel { Text(DeviceWord.isMac ? String(localized: "Toolbar & Navigation") : String(localized: "Messages & Interaction")) } }
        .inkBotFormGroup([
            (SettingsSearch.openLinksInLabel, model.linkChoice.title(installed: model.linkBrowsers))
        ])
    }

    private var sendMenu: some View {
        let automatic = !model.isOpenClaw
        let chosen = (savedSendMode ?? SendWhileBusy.chosen).available(allowAuto: automatic)
        let title = String(localized: "Send During Reply")
        return SettingsMenuRowFace(title: title, systemImage: "paperplane", value: chosen.pickerTitle)
            .overlay {
                Menu {
                    Picker(title, selection: Binding(get: { chosen }, set: { SendWhileBusy.chosen = $0 })) {
                        ForEach(SendWhileBusy.options(running: true, allowAuto: automatic)) { mode in
                            Label(mode.pickerTitle, systemImage: mode.symbol).tag(mode)
                        }
                    }
                } label: { Color.clear.frame(minHeight: 44).contentShape(Rectangle()) }
                .accessibilityLabel(title)
                .accessibilityValue(chosen.pickerTitle)
                .accessibilityHint(chosen.explanation)
                .accessibilityIdentifier("settings.send-while-busy")
            }
            .revealRow(ChatSettingsRows.sendWhileBusy, revealed)
    }

    #if targetEnvironment(macCatalyst)
    // MARK: 3. Sending & New Chats

    private var sendWhileReplyingSection: some View {
        let modes = SendWhileBusy.options(running: true, allowAuto: !model.isOpenClaw)
        let chosen = (savedSendMode ?? SendWhileBusy.chosen).available(allowAuto: !model.isOpenClaw)
        return Section {
            ForEach(modes) { mode in
                ChatChoiceRow(title: mode.pickerTitle, symbol: mode.symbol, subtitle: mode.explanation, selected: mode == chosen) {
                    guard mode != chosen else { return }
                    Haptics.play(.selection)
                    SendWhileBusy.chosen = mode
                }
                .accessibilityIdentifier("settings.send-while-busy.\(mode.rawValue)")
                .modifier(RevealMark(on: revealed == ChatSettingsRows.sendWhileBusy))
                // Keep the original search target even where Auto is unavailable.
                .id(mode == modes.first ? ChatSettingsRows.sendWhileBusy : "send-while-busy.\(mode.rawValue)")
            }
        } header: {
            InkBotSectionLabel { Text(SettingsSearch.sendWhileBusyLabel) }
                .accessibilityIdentifier("settings.send-while-busy")
        } footer: {
            Text(ChatRowNotes.sendOverride())
        }
    }

    private var sendingAndNewChatsSection: some View {
        Section {
            if !model.isOpenClaw {
                Toggle(isOn: Binding(get: { model.newChatAsksProject }, set: { on in
                    model.newChatAsksProject = on
                    NewChatProjectChoice.isOn = on
                })) {
                    SettingsRowLabel(title: String(localized: "New Chat Asks for a Project"), systemImage: "folder")
                }
                .help(ChatRowNotes.newChatAsksProject)
                .accessibilityIdentifier("settings.new-chat-asks-project")
                .revealRow(ChatSettingsRows.newChatAsksProject, revealed)
            }
            // With a gateway connected, Largest Attachment lives in Chat Behavior › Attachments on both iOS and Mac.
            if model.configStore == nil {
                if DeviceWord.isMac {
                    HStack(spacing: dp(12)) {
                        SettingsRowLabel(title: String(localized: "Largest Attachment"), systemImage: "paperclip")
                        Spacer(minLength: 16)
                        MacIntField(value: Binding(get: { model.attachmentLimit }, set: { value in
                            AttachmentLimit.megabytes = value
                            model.attachmentLimit = value
                        }), range: AttachmentLimit.range, unit: "MB", label: String(localized: "Largest Attachment"))
                    }
                    .help(AttachmentLimit.footer())
                    .accessibilityIdentifier("settings.attachment-limit")
                    .revealRow(ChatSettingsRows.attachmentLimit, revealed)
                } else {
                    NavRow(title: String(localized: "Largest Attachment"), systemImage: "paperclip", value: String(localized: "\(model.attachmentLimit) MB")) {
                        router.push(String(localized: "Largest Attachment"), AttachmentLimitPage { model.attachmentLimit = $0 })
                    }
                    .accessibilityIdentifier("settings.attachment-limit")
                    .revealRow(ChatSettingsRows.attachmentLimit, revealed)
                }
            }
            if DeviceWord.isMac {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "⌘N Opens"), systemImage: "command")
                    Spacer(minLength: 16)
                    MacPopUp(label: String(localized: "⌘N Opens"), selection: Binding(get: { model.newChatKeyMode }, set: { mode in
                        NewChatKeyBot.mode = mode
                        model.newChatKeyMode = mode
                    }), options: NewChatKeyBot.Mode.allCases) { $0.title }
                        .accessibilityIdentifier("settings.new-chat-mode")
                        .inkBotMacSettingsControl()
                }
                .help(ChatRowNotes.newChatMode(botChat: model.newChatKeyMode == .botChat))
                .revealRow(ChatSettingsRows.newChatMode, revealed)
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "⌘N Bot"), systemImage: "square.and.pencil")
                    Spacer(minLength: 16)
                    MacPopUp(label: String(localized: "⌘N Bot"), selection: Binding(get: { model.newChatKeyBot }, set: { id in
                        NewChatKeyBot.chosen = id
                        model.newChatKeyBot = id
                    }), options: model.newChatKeyOptions, title: model.newChatKeyTitle)
                        .accessibilityIdentifier("settings.new-chat-key")
                        .inkBotMacSettingsControl()
                }
                .revealRow(ChatSettingsRows.newChatKey, revealed)
                if !model.isOpenClaw, model.newChatKeyMode == .session, model.newChatKeyProjects.count > 1 {
                    HStack(spacing: dp(12)) {
                        SettingsRowLabel(title: String(localized: "⌘N Project"), systemImage: "folder.badge.plus")
                        Spacer(minLength: 16)
                        MacPopUp(label: String(localized: "⌘N Project"), selection: Binding(get: { model.newChatKeyProject }, set: { key in
                            NewChatKeyBot.project = key.isEmpty ? nil : key
                            model.newChatKeyProject = key
                        }), options: model.newChatKeyProjects, title: model.newChatKeyProjectTitle)
                            .accessibilityIdentifier("settings.new-chat-project")
                            .inkBotMacSettingsControl()
                    }
                    .revealRow(ChatSettingsRows.newChatProject, revealed)
                }
            } else {
                Picker(selection: Binding(get: { model.shortcutDefaultBot }, set: { id in
                    Haptics.play(.selection)
                    ShortcutDefaultBot.setProfile(id.isEmpty ? nil : id)
                    model.shortcutDefaultBot = id
                })) {
                    ForEach(model.shortcutDefaultBotOptions, id: \.self) { id in
                        Text(model.shortcutDefaultBotTitle(id)).tag(id)
                    }
                } label: {
                    SettingsRowLabel(title: String(localized: "Side Button Bot"), systemImage: "button.programmable",
                                     subtitle: notes ? String(localized: "Default bot for Action Button and Shortcuts. Ask Every Time keeps the picker.") : nil)
                }
                .accessibilityIdentifier("settings.shortcut-default-bot")
                .revealRow(ChatSettingsRows.shortcutDefaultBot, revealed)
            }
        } header: { InkBotSectionLabel { Text("Sending & New Chats") } }
        .inkBotFormGroup([
            (String(localized: "Largest Attachment"), model.configStore == nil ? String(localized: "\(model.attachmentLimit) MB") : nil)
        ])
    }

    // MARK: 4. Startup & Models

    @ViewBuilder private var startupAndModelsSection: some View {
        DictationShortcutSection().id(ChatSettingsRows.dictationShortcut)
        Section {
            if includeAppStartup {
                // [start-page] The Mac opens on a new chat; off, the last chat reopens as the switch under it says.
                if DeviceWord.isMac {
                    Toggle(isOn: Binding(get: { model.launchStartPage }, set: { on in
                        Haptics.play(.selection)
                        model.launchStartPage = on
                        LaunchStartPage.chosen = on
                    })) {
                        SettingsRowLabel(title: String(localized: "Open on a New Chat"), systemImage: "square.and.pencil")
                    }
                    .help("The app opens ready for a message. Off, it reopens the last chat if the switch below is on.")
                    .accessibilityIdentifier("settings.launch-start-page")
                }
                if model.configStore != nil {
                    Toggle(isOn: Binding(get: { model.resumeLastSession }, set: { model.setResumeLastSession($0) })) {
                        SettingsRowLabel(title: String(localized: "Reopen Last Chat on Launch"), systemImage: "arrow.counterclockwise")
                    }
                    .help(ChatRowNotes.resumeLastChat)
                    .disabled(DeviceWord.isMac && model.launchStartPage)
                    .accessibilityIdentifier("settings.resume-last-chat")
                    .revealRow(ChatSettingsRows.resumeLastChat, revealed)
                }
                Toggle(isOn: Binding(get: { model.inAppTips }, set: { on in
                    Haptics.play(.selection)
                    model.inAppTips = on
                    InAppTips.isOn = on
                })) {
                    SettingsRowLabel(title: String(localized: "In-App Tips"), systemImage: "lightbulb")
                }
                .accessibilityIdentifier("settings.tips")
                .revealRow(ChatSettingsRows.tips, revealed)
                #if targetEnvironment(macCatalyst)
                let shareHelp = String(localized: "To send files, links and text to a bot from other apps' Share menus, switch on InkBot in System Settings › General › Login Items & Extensions › Sharing.")
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "Share Menu"), systemImage: "square.and.arrow.up")
                    Spacer(minLength: 16)
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.share-services") {
                            UIApplication.shared.open(url)
                        }
                    }
                    .inkBotMacPushButton()
                    .fixedSize()
                    .accessibilityIdentifier("settings.share-menu")
                }
                .help(shareHelp)
                .inkBotMacFormRowHeight()
                .revealRow("row:share-menu", revealed)
                #endif
            }
            #if targetEnvironment(macCatalyst)
            if !model.isOpenClaw {
                let desktopSyncHelp = model.desktopSyncFolder.map {
                    String(localized: "Syncing model lists and favorites with \($0) (and to your other InkBot devices).")
                } ?? String(localized: "Choose your ~/.hermes folder to sync model lists and favorites with Hermes Desktop on this Mac. Hermes Cloud and Webapp gateways sync automatically.")
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "Sync with Hermes Desktop"), systemImage: "arrow.triangle.2.circlepath")
                    Spacer(minLength: 16)
                    if model.desktopSyncFolder != nil {
                        Button("Disconnect") { actions.disconnectDesktopHermesFolder() }
                            .inkBotMacPushButton()
                            .fixedSize()
                            .accessibilityIdentifier("settings.desktop-model-sync.disconnect")
                    }
                    Button(model.desktopSyncFolder == nil ? "Choose Folder…" : "Change…") { actions.pickDesktopHermesFolder() }
                        .inkBotMacPushButton()
                        .fixedSize()
                        .accessibilityIdentifier("settings.desktop-model-sync.choose")
                }
                .help(desktopSyncHelp)
                .inkBotMacFormRowHeight()
                .revealRow(ChatSettingsRows.desktopModelSync, revealed)
            }
            #endif
            if model.services.account != nil {
                if DeviceWord.isMac {
                    HStack(spacing: dp(12)) {
                        SettingsRowLabel(title: String(localized: "Favorite & Recent Models"), systemImage: "star")
                        Spacer(minLength: 16)
                        Button("Clear Model Favorites…") { actions.confirmClearModels() }
                            .inkBotMacPushButton()
                            .fixedSize()
                            .accessibilityIdentifier("settings.clear-models")
                    }
                    .inkBotMacFormRowHeight()
                } else {
                    Button("Clear Favorite & Recent Models…", role: .destructive) { actions.confirmClearModels() }
                        .accessibilityIdentifier("settings.clear-models")
                }
            }
        } header: { InkBotSectionLabel { Text(includeAppStartup ? String(localized: "Startup & Models") : String(localized: "Models")) } }
    }
    #endif
}

private struct ChatChoiceRow: View {
    let title: String
    let symbol: String
    let subtitle: String
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: dp(12)) {
                SettingsRowLabel(title: title, systemImage: symbol, subtitle: subtitle)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Keep the available text width stable when the checkmark moves.
                Image(systemName: "checkmark")
                    .font(Font.inkBot(.body, weight: .semibold))
                    .foregroundStyle(Color.inkBotTint)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
        .accessibilityValue(selected ? String(localized: "Selected") : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
