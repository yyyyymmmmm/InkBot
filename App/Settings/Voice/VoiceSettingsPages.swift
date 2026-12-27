// Settings › Voice (docs/spec/3x-talk.md §9.1–§9.3): the section's page list and its three pages. Voice Conversation
// holds this iPhone's own rows (Voice Model, How Voice Works, Send Memo on Release, Voice Diagnostics); Speech to Text and Text to
// Speech draw the gateway's fields with the generic renderer, one provider's fields at a time, with Read Replies Aloud
// (this iPhone) first on Text to Speech. The pages open with or without the gateway's settings.

import SwiftUI
import UIKit

@MainActor enum VoiceSettingsScreens {
    static func openSection(router: SettingsRouter) {
        router.jump?(.gateway)   // [Mac UI check 2026-11-13] Voice is a row of Hermes in the Mac's category column
        router.push(makeSection(router: router))
    }

    /// The Voice & Calls page list (also where "Voice Settings…" lands).
    static func makeSection(router: SettingsRouter) -> UIViewController {
        let title = (router.services as? AppModel)?.client != nil ? String(localized: "Voice & Calls") : String(localized: "Voice")
        return SettingsPageController(title: title, VoiceSectionView(router: router))
    }

    static func makePage(_ page: ConfigPage, router: SettingsRouter) -> UIViewController? {
        guard page.section == "voice" else { return nil }
        let store = router.gatewaySettings?.configStore
        let controller: UIViewController
        switch page.id {
        case "conversation":
            controller = SettingsPageController(title: page.title, VoiceConversationPage(router: router))
        case "transcription":
            let made = SettingsPageController(title: page.title, VoiceFieldsPage(page: page, store: store, router: router, readsReplies: false))
            made.onDisappear = { store?.flush() }
            controller = made
        case "speech":
            let made = SettingsPageController(title: page.title, VoiceFieldsPage(page: page, store: store, router: router, readsReplies: true))
            made.onDisappear = { store?.flush() }
            controller = made
        default:
            return nil
        }
        return controller
    }

    /// The iPhone-voice notice's Fix… (§7.7): Settings opens on this bot's Text to Speech page with its provider picker
    /// on top. A bot with its own profile edits that profile's settings (`?profile=`); the default bot the gateway's.
    static func openTextToSpeech(profile: String, client: any GatewayClient, botName: String, from presenter: UIViewController) {
        guard let model = TalkWiring.model, let page = ConfigCatalog.page("voice.speech") else { return }
        #if targetEnvironment(macCatalyst)
        if MacSettingsWindow.open(section: .config("voice"), then: { router in
            let own = profile.isEmpty || profile == "default"
            let store = own ? router.gatewaySettings?.configStore
                : GatewayConfigStore(api: GatewaySettingsAPI(client: client, profile: profile), readOnly: model.readOnlyGateway)
            let made = SettingsPageController(title: page.title, VoiceFieldsPage(page: page, store: store, router: router, readsReplies: true,
                                                                                  botName: own ? nil : botName))
            made.onDisappear = { store?.flush() }
            var controllers: [UIViewController] = [made]
            if let store, let editor = ConfigScreens.makeField("tts.provider", store: store, router: router) {
                controllers.append(editor)
                Task { await store.load() }
            }
            router.push(controllers)
        }) { return }
        #endif
        var top = presenter
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        SettingsScreens.presentDestination(from: top, services: model) { navigation in
            guard let root = navigation.viewControllers.first as? SettingsRootController else { return }
            let router = root.router
            let own = profile.isEmpty || profile == "default"
            let store = own ? router.gatewaySettings?.configStore
                : GatewayConfigStore(api: GatewaySettingsAPI(client: client, profile: profile), readOnly: model.readOnlyGateway)
            let made = SettingsPageController(title: page.title, VoiceFieldsPage(page: page, store: store, router: router, readsReplies: true,
                                                                                  botName: own ? nil : botName))
            made.onDisappear = { store?.flush() }
            var controllers: [UIViewController] = [makeSection(router: router), made]
            if let store, let editor = ConfigScreens.makeField("tts.provider", store: store, router: router) {
                controllers.append(editor)
                Task { await store.load() }
            }
            router.push(controllers)
        }
    }

    static func openDictationShortcut(router: SettingsRouter) {
        router.push(String(localized: "Dictation Shortcut"), DictationShortcutPage())
    }

    static func openDiagnostics(router: SettingsRouter) {
        let model = VoiceDiagnosticsModel(services: router.services)
        let page = SettingsPageController(title: String(localized: "Voice Diagnostics"), VoiceDiagnosticsView(model: model))
        page.onDisappear = { model.pageLeft() }
        router.push(page)
    }
}

// MARK: - The section

struct VoiceSectionView: View {
    let router: SettingsRouter

    var body: some View {
        InkBotSettingsList {
            Section {
                ForEach(VoiceSettingsCatalog.section.pages.filter { !Self.empty($0, store: router.gatewaySettings?.configStore) }) { page in
                    ValueRow(title: page.title, value: nil, systemImage: page.symbol) { ConfigScreens.open(page: page, router: router) }
                        .accessibilityIdentifier("config-page.\(page.key)")
                }
            } footer: {
                InkBotSectionFooter { Text(VoicePickerCopy.scope) }
            }
            if !DeviceWord.isMac || (router.services as? AppModel)?.client != nil {
                Section {
                    if !DeviceWord.isMac { DictationShortcutRow(router: router) }
                    if let client = (router.services as? AppModel)?.client {
                        ValueRow(title: String(localized: "Phone Calls (Beta)"), value: nil, systemImage: "phone") {
                            router.push(String(localized: "Phone Calls (Beta)"), PhoneSettingsView(accountID: client.account.id))
                        }
                        .accessibilityIdentifier("settings.phone-calls")
                    }
                }
            }
        }
        #if targetEnvironment(macCatalyst)
        .contentMargins(.top, MacInset.top, for: .scrollContent)
        #endif
        .task { await router.gatewaySettings?.configStore?.load() }
        .accessibilityIdentifier("config-section.voice")
    }

    /// [Mac UI check 2026-11-13] Speech to Text holds only the gateway's fields: once they're read and there are none,
    /// its row goes, rather than leading to "Nothing to Change".
    static func empty(_ page: ConfigPage, store: GatewayConfigStore?) -> Bool {
        guard page.id == "transcription", let store, store.config != nil else { return false }
        let hidden = VoiceSettingsCatalog.hiddenNow(on: page, config: store.config)
        return store.fields(page).allSatisfy { hidden.contains($0.key) }
    }
}

// MARK: - Voice Conversation

struct VoiceConversationPage: View {
    let router: SettingsRouter
    @State private var sendOnRelease = MemoController.shared.sendOnRelease
    @State private var engine = TalkController.chosenEngine
    @State private var automaticMode: TalkEngine?
    @State private var liveWords = LiveWords.isOn   // [live words]
    @State private var liveWordsReadiness = LiveWords.readiness
    @State private var wordsFrom = LiveWords.source   // [words from Hermes]
    /// This device's words: the language picked ("" is Automatic) and the person's languages to pick from.
    @State private var wordsLanguage = LiveWords.language ?? ""
    @State private var wordsLanguages = LiveWordsEngine.choices(preferred: Locale.preferredLanguages, keyboards: LiveWords.keyboardLanguages)
    @State private var betterWords = ParakeetWords.isOn   // [more accurate words]
    @State private var betterWordsReadiness = ParakeetWords.readiness
    @State private var wordFixes = WordFixes.all.count

    /// [gpt-live] This device's choice, else the gateway's `voice.voice_chat_mode`.
    private var shownEngine: TalkEngine? {
        if let engine { return engine }
        guard let config = router.gatewaySettings?.configStore?.config else { return .standard }
        let raw = ConfigText.text(ConfigPath.get(config, "voice.voice_chat_mode"))
        if raw.lowercased() == "auto" { return automaticMode }
        return TalkEngine(mode: raw)
    }

    /// [words from Hermes] What the gateway's settings say about its live speech to text (nil: not read yet).
    private var hermesWordsOffered: Bool? {
        GatewayWordsWire.offered(config: router.gatewaySettings?.configStore?.config)
    }

    /// Keep remote transcription, download and fallback notices visible. A working local
    /// recognizer already identifies itself in the source picker.
    static func transcriptionNotice(on: Bool, source: LiveWordsSource, gatewayOffered: Bool?,
                                    local: LiveWords.Readiness, better: Bool, highAccuracy: ParakeetWords.Readiness) -> String? {
        if !on { return VoiceSettingsCatalog.liveWordsNote(on: false, readiness: local) }
        if source == .hermes { return VoiceSettingsCatalog.wordsFromHermesNote(offered: gatewayOffered) }
        if better && highAccuracy == .ready { return nil }
        let download = VoiceSettingsCatalog.betterWordsNote(on: better, readiness: highAccuracy)
        switch local {
        case .downloading, .unavailable:
            let fallback = VoiceSettingsCatalog.liveWordsNote(on: true, readiness: local)
            return [fallback, download].compactMap { $0 }.joined(separator: " ")
        default: return download
        }
    }

    private var wordsFromBinding: Binding<LiveWordsSource> {
        Binding(get: { wordsFrom }, set: { source in
            Haptics.play(.selection)
            wordsFrom = source
            LiveWordsSource.chosen = source
            LiveWords.prepare()
        })
    }

    private var wordsLanguageBinding: Binding<String> {
        Binding(get: { wordsLanguage }, set: { tag in
            Haptics.play(.selection)
            wordsLanguage = tag
            LiveWords.setLanguage(tag.isEmpty ? nil : tag)
        })
    }

    /// Automatic says which language it means now ("Automatic (English)"), so a wrong guess shows before it is heard.
    private func wordsLanguageName(_ tag: String) -> String {
        guard tag.isEmpty else { return wordsLanguages.first { $0.id == tag }?.name ?? Locale.current.localizedString(forIdentifier: tag) ?? tag }
        let now = LiveWordsEngine.automaticName(preferred: Locale.preferredLanguages, keyboards: LiveWords.keyboardLanguages, current: .current)
        return VoiceSettingsCatalog.wordsLanguageAutomatic(now)
    }

    /// Automatic, the person's languages, and a language picked earlier that is no longer among them.
    private var wordsLanguageTags: [String] {
        let tags = [""] + wordsLanguages.map(\.id)
        return tags.contains(wordsLanguage) ? tags : tags + [wordsLanguage]
    }

    @ViewBuilder private func engineLabel(_ choice: TalkEngine) -> some View {
        if DeviceWord.isMac {
            InkBotOptionRowLabel(title: VoiceSettingsCatalog.engineTitle(choice), selected: engine == choice,
                                 detail: VoiceSettingsCatalog.engineHint(choice))
        } else {
            HStack(spacing: dp(InkBotSpacing.itemGap)) {
                InkBotFormRow(value: nil) {
                    Text(VoiceSettingsCatalog.engineTitle(choice))
                        .font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                }
                InkBotCheckMark(selected: engine == choice, reservesSpace: true)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .accessibilityHint(VoiceSettingsCatalog.engineHint(choice))
        }
    }

    var body: some View {
        InkBotSettingsList {
            Section {
                Button {
                    engine = nil
                    TalkController.chosenEngine = nil
                } label: {
                    InkBotOptionRowLabel(title: VoicePickerCopy.text("跟随网关", "Follow gateway"), selected: engine == nil,
                                         detail: engine == nil ? shownEngine.map { VoiceSettingsCatalog.engineTitle($0) } : nil)
                }
                .accessibilityIdentifier("voice.settings.engine.auto")
                .inkBotRadioRow()
                ForEach(TalkEngine.allCases, id: \.self) { choice in
                    Button {
                        Haptics.play(.selection)
                        engine = choice
                        TalkController.chosenEngine = choice
                    } label: {
                        engineLabel(choice)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(engine == choice ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("voice.settings.engine.\(choice.rawValue)")
                    .inkBotRadioRow()   // [mac] Stress test 2026-10-28 #51 (round 6)
                }
            } header: { InkBotSectionLabel {
                Text("Voice Model")
            } } footer: {
                if DeviceWord.isMac || shownEngine?.isLive == true {
                    InkBotSectionFooter { Text(VoiceSettingsCatalog.engineNote) }
                }
            }
            if let shownEngine {
                LiveVoiceSection(engine: shownEngine, router: router)
            } else {
                Text(VoicePickerCopy.text("暂未确认可用的自动语音模式，可在上方手动选择。",
                                          "No supported automatic voice mode confirmed. Choose a mode above."))
                    .foregroundStyle(Color.inkBotLabel2)
            }
            Section {
                // Uniform 1-line rows in Live Words: details live in the section footer, accessibility hints, and Mac tooltips.
                SwitchRow(title: VoiceSettingsCatalog.liveWordsTitle, isOn: Binding(
                    get: { liveWords },
                    set: { on in
                        Haptics.play(.selection)
                        liveWords = on
                        UserDefaults.standard.set(on, forKey: LiveWords.settingKey)
                        LiveWords.prepare()
                    }))
                    .accessibilityHint(VoiceSettingsCatalog.liveWordsHint)
                    .help(VoiceSettingsCatalog.liveWordsHint)
                    .accessibilityIdentifier("voice.settings.live-words")
                if liveWords {
                    // [words from Hermes] One row: this device, or Hermes' live speech to text.
                    if DeviceWord.isMac {
                        MacFormRow(label: VoiceSettingsCatalog.wordsFromTitle) {
                            MacPopUp(label: VoiceSettingsCatalog.wordsFromTitle, selection: wordsFromBinding, options: LiveWordsSource.allCases) {
                                VoiceSettingsCatalog.wordsFromChoice($0)
                            }
                        }
                        .accessibilityIdentifier("voice.settings.words-from")
                    } else {
                        Picker(VoiceSettingsCatalog.wordsFromTitle, selection: wordsFromBinding) {
                            ForEach(LiveWordsSource.allCases, id: \.self) { Text(VoiceSettingsCatalog.wordsFromChoice($0)).tag($0) }
                        }
                        .inkBotMenuPicker()
                        .accessibilityIdentifier("voice.settings.words-from")
                    }
                }
                // The language and the larger model are this device's: no rows while Hermes writes the words.
                // [language list] Always there, with every language the device's speech models offer (loaded below): a
                // person who speaks a language their phone isn't set to had no row at all (a tester 2026-11-18).
                if liveWords, wordsFrom == .device {
                    if DeviceWord.isMac {
                        MacFormRow(label: VoiceSettingsCatalog.wordsLanguageTitle) {
                            MacPopUp(label: VoiceSettingsCatalog.wordsLanguageTitle, selection: wordsLanguageBinding, options: wordsLanguageTags) {
                                wordsLanguageName($0)
                            }
                        }
                        .accessibilityIdentifier("voice.settings.words-language")
                    } else {
                        Picker(VoiceSettingsCatalog.wordsLanguageTitle, selection: wordsLanguageBinding) {
                            ForEach(wordsLanguageTags, id: \.self) { Text(wordsLanguageName($0)).tag($0) }
                        }
                        .inkBotMenuPicker()
                        .accessibilityIdentifier("voice.settings.words-language")
                    }
                }
                if liveWords, wordsFrom == .device {
                    SwitchRow(title: VoiceSettingsCatalog.betterWordsTitle, isOn: Binding(
                        get: { betterWords },
                        set: { on in
                            Haptics.play(.selection)
                            betterWords = on
                            ParakeetWords.setOn(on)
                        }))
                        .accessibilityHint(VoiceSettingsCatalog.betterWordsHint)
                        .help(VoiceSettingsCatalog.betterWordsHint)
                        .accessibilityIdentifier("voice.settings.better-words")
                }
                ValueRow(title: VoiceSettingsCatalog.wordFixesTitle, value: VoiceSettingsCatalog.wordFixesValue(wordFixes)) {
                    router.push(VoiceSettingsCatalog.wordFixesTitle, WordFixesPage(router: router))
                }
                .accessibilityIdentifier("voice.settings.word-fixes")
            } header: { InkBotSectionLabel {
                Text("Live Words")
            } } footer: {
                if let note = Self.transcriptionNotice(on: liveWords, source: wordsFrom, gatewayOffered: hermesWordsOffered,
                                                       local: liveWordsReadiness, better: betterWords, highAccuracy: betterWordsReadiness) {
                    InkBotSectionFooter { Text(note).accessibilityIdentifier("voice.settings.live-words-note") }
                }
            }
            .task {
                let offered = await LiveWordsEngine.offeredLocales()
                let mine = LiveWordsEngine.choices(preferred: Locale.preferredLanguages, keyboards: LiveWords.keyboardLanguages)
                wordsLanguages = LiveWordsEngine.allChoices(mine: mine, offered: offered)
            }
            .onReceive(NotificationCenter.default.publisher(for: LiveWords.readinessChanged)) { _ in
                liveWordsReadiness = LiveWords.readiness
                betterWordsReadiness = ParakeetWords.readiness
            }
            .onReceive(NotificationCenter.default.publisher(for: WordFixes.changed)) { _ in wordFixes = WordFixes.all.count }
            Section {
                let sendHint = VoiceSettingsCatalog.sendOnReleaseHint(mode: .dictate)
                SwitchRow(title: VoiceSettingsCatalog.sendOnReleaseTitle, isOn: Binding(
                    get: { sendOnRelease },
                    set: { on in
                        Haptics.play(.selection)
                        sendOnRelease = on
                        UserDefaults.standard.set(on, forKey: MemoController.sendOnReleaseKey)
                    }))
                    .accessibilityHint(sendHint)
                    .help(sendHint)
                    .accessibilityIdentifier("voice.settings.send-on-release")
            }
            Section {
                ValueRow(title: String(localized: "settings.voice.how-works", defaultValue: "How Voice Works"), value: nil) {
                    guard let presenter = router.presenter else { return }
                    TalkIntroSheet.present(.info, name: String(localized: "your bot"), from: presenter)
                }
                .accessibilityHint(VoiceSettingsCatalog.howHint)
                .help(VoiceSettingsCatalog.howHint)
                .accessibilityIdentifier("voice.settings.how")
                ValueRow(title: String(localized: "Voice Diagnostics"), value: nil) {
                    VoiceSettingsScreens.openDiagnostics(router: router)
                }
                .accessibilityHint(VoiceSettingsCatalog.diagnosticsHint)
                .help(VoiceSettingsCatalog.diagnosticsHint)
                .accessibilityIdentifier("voice.settings.diagnostics")
            } header: { InkBotSectionLabel {
                Text("Help")
            } }
        }
        #if targetEnvironment(macCatalyst)
        .contentMargins(.top, MacInset.top, for: .scrollContent)
        #endif
        .task(id: router.gatewaySettings?.configStore.map { ObjectIdentifier($0) }) {
            automaticMode = nil
            guard let store = router.gatewaySettings?.configStore else { return }
            await store.load()
            if store.value("voice.voice_chat_mode")?.string?.lowercased() == "auto" {
                let status = await VoiceGateway.liveStatus(client: store.api.client, profile: store.api.profile)
                if !Task.isCancelled { automaticMode = status?.mode }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: TalkController.engineChanged)) { _ in
            engine = TalkController.chosenEngine
        }
        .accessibilityIdentifier("config-page.voice.conversation.list")
    }
}

// MARK: - Speech to Text, Text to Speech

struct VoiceFieldsPage: View {
    let page: ConfigPage
    let store: GatewayConfigStore?
    let router: SettingsRouter
    /// Text to Speech starts with this iPhone's Read Replies Aloud.
    let readsReplies: Bool
    /// A bot's own profile (Fix… on the iPhone-voice notice): its name says whose voice this is.
    var botName: String? = nil
    @State private var readRepliesAloud = TalkController.readsRepliesAloud
    @State private var replyVoice = PhoneVoiceChoice.current()
    /// Only compact voices are installed for this person's language. Filled by the page's task: reading the voices
    /// here froze the app for most of a second the first time (Mac polish #34).
    @State private var suggestsBetterVoice = false
    /// The Voice row's value: Automatic, or the installed voice picked for the iPhone's voice (tester).
    @State private var phoneVoiceLabel = PhoneVoicePreference.automatic

    var body: some View {
        InkBotSettingsList {
            if readsReplies {
                Section {
                    SwitchRow(title: String(localized: "Read Replies Aloud"), isOn: Binding(
                        get: { readRepliesAloud },
                        set: { on in
                            Haptics.play(.selection)
                            readRepliesAloud = on
                            TalkController.readsRepliesAloud = on
                        }))
                        .accessibilityIdentifier("voice.settings.read-replies")
                    // This device's reading voice is independent of the gateway's tts.provider.
                    ForEach(PhoneVoiceChoice.allCases, id: \.self) { choice in
                        Button {
                            Haptics.play(.selection)
                            replyVoice = choice
                            PhoneVoiceChoice.set(choice)
                        } label: {
                            InkBotOptionRowLabel(title: choice.title, selected: replyVoice == choice)
                        }
                        .accessibilityAddTraits(replyVoice == choice ? .isSelected : [])
                        .accessibilityIdentifier("voice.settings.reply-voice.\(choice.rawValue)")
                        .inkBotRadioRow()   // [mac] Stress test 2026-10-28 #51 (round 6)
                    }
                } header: { InkBotSectionLabel {
                    Text("Read Aloud")
                } } footer: {
                    InkBotSectionFooter {
                        Text(VoicePickerCopy.text("仅设置这台设备如何朗读回复。实时通话音色请在「语音对话」中选择。",
                                                  "These settings control read-aloud replies on this device. Choose live call voices in Voice Conversation."))
                    }
                    if suggestsBetterVoice {
                        InkBotSectionFooter {
                            Text(PhoneVoiceWords.enhancedHint)
                                .accessibilityIdentifier("voice.settings.enhanced-hint")
                        }
                    }
                }
                // Which installed voice the iPhone's voice reads with: Automatic follows Spoken Content (as Speak does).
                Section {
                    ValueRow(title: String(localized: "Voice"), value: phoneVoiceLabel) {
                        router.push(PhoneVoicePage.title, PhoneVoicePage())
                    }
                    .accessibilityIdentifier("voice.settings.phone-voice")
                } header: { InkBotSectionLabel {
                    Text(PhoneVoiceChoice.phone.title)
                } }
            }
            if let botName, !botName.isEmpty {
                Section {
                    Text("These Text to Speech settings are \(SettingsWords.possessive(botName)) own.")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityIdentifier("voice.settings.bot-scope")
                }
            }
            if let store {
                VoiceGatewayFields(page: page, store: store, router: router, alone: !readsReplies && botName == nil,
                                   firstHeader: readsReplies ? PhoneVoiceChoice.computer.title : nil)
            } else {
                Section {
                    Text("Connect to your gateway to change these settings.")
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityIdentifier("voice.settings.no-gateway")
                }
            }
        }
        .inkBotMacListHeight()   // [mac] Stress test 2026-10-31 (#9 again): Speech to Text's empty state centred, not near the top
        #if targetEnvironment(macCatalyst)
        .contentMargins(.top, MacInset.top, for: .scrollContent)
        #endif
        .saveFailureFeedback(store?.failure?.text)
        .task { await store?.load() }
        .task {
            guard readsReplies else { return }
            let candidates = await PhoneVoiceList.load()
            suggestsBetterVoice = PhoneVoicePicker.suggestsBetterVoice(candidates: candidates)
            phoneVoiceLabel = PhoneVoicePreference.label(PhoneVoicePreference.current(), candidates: candidates)
        }
        .onReceive(NotificationCenter.default.publisher(for: PhoneVoicePreference.changed)) { _ in
            phoneVoiceLabel = PhoneVoicePreference.label(PhoneVoicePreference.current(), candidates: PhoneVoiceList.ifRead() ?? [])
        }
        .refreshable { await store?.load(force: true) }
        .onReceive(NotificationCenter.default.publisher(for: TalkController.readRepliesAloudChanged)) { _ in
            readRepliesAloud = TalkController.readsRepliesAloud
        }
        .onReceive(NotificationCenter.default.publisher(for: PhoneVoiceChoice.changed)) { _ in
            replyVoice = PhoneVoiceChoice.current()
        }
        .accessibilityIdentifier("config-page.\(page.key).list")
    }
}

/// The gateway's fields of one voice page: the failure banner, the load state, then the fields in a few sections. A
/// provider's fields show only while that provider is selected; the ElevenLabs voice has its own picker.
struct VoiceGatewayFields: View {
    let page: ConfigPage
    let store: GatewayConfigStore
    let router: SettingsRouter
    /// The gateway's fields are all the page has (Speech to Text): with none, the page's empty state.
    var alone = false
    /// Stress test 2026-10-28 #98, round 2 (both): under this device's named sections (Text to Speech), the first of
    /// the gateway's sections is named too.
    var firstHeader: String? = nil

    var body: some View {
        ConfigFailureSection(store: store)
        if store.config == nil {
            if case .failed(let text) = store.phase {
                LoadFailureSection(title: String(localized: "Couldn’t Load Settings"), text: text) { Task { await store.load(force: true) } }
            } else {
                LoadingSection(text: String(localized: "Loading settings…"))
            }
        } else {
            let hidden = VoiceSettingsCatalog.hiddenNow(on: page, config: store.config)
            let fields = store.fields(page).filter { !hidden.contains($0.key) }
            // Stress test 2026-10-28 #96 (both): a row card stood in for an empty state. Alone on its page (Speech to
            // Text) it is the app's empty state. Round 2: under this device's rows (Text to Speech) nothing is said —
            // the page has content, and the Voice footer already says where the voice comes from.
            if fields.isEmpty, alone {
                Section {
                    InkBotEmptyStateView(symbol: "waveform", title: String(localized: "Nothing to Change"), text: String(localized: "Hermes has no \(page.title) settings to change."), placement: .row)
                    .listRowBackground(Color.clear)
                    // [mac] Stress test 2026-10-28 round 6: the page's empty state as every other, in both looks:
                    // centred a little above the middle with no card (a bordered card near the top in the Desktop
                    // Look, floating in the iOS look).
                    .inkBotMacEmptyPlacement()
                    .inkBotMacListedEmptyState(above: 40)
                    .accessibilityIdentifier("voice.settings.empty")
                }
            }
            // Descriptions are hints, not visible footers. Group only by provider boundaries.
            let sections = Self.groups(fields)
            ForEach(sections, id: \.first?.key) { section in
                Section {
                    ForEach(section) { field in row(field) }
                } header: {
                    if let firstHeader, section.first?.key == sections.first?.first?.key { InkBotSectionLabel { Text(firstHeader) } }
                }
            }
        }
    }

    static func groups(_ fields: [ConfigFieldModel]) -> [[ConfigFieldModel]] {
        VoiceSettingsCatalog.sections(fields, key: \.key) { _ in false }
    }

    @ViewBuilder private func row(_ field: ConfigFieldModel) -> some View {
        if field.key == "tts.elevenlabs.voice_id" {
            ValueRow(title: field.label, value: ElevenLabsVoices.shared.label(for: ConfigText.text(field.value))) {
                let editor = SettingsPageController(title: field.label, ElevenLabsVoicePage(store: store, services: router.services))
                editor.onDisappear = { store.flush() }
                router.push(editor)
            }
            .accessibilityIdentifier("config-field.\(field.key)")
        } else {
            ConfigFieldRow(field: field, store: store, router: router, subtitle: nil)
                .accessibilityHint(field.description ?? "")
                .help(field.description ?? "")
        }
    }
}

// MARK: - The ElevenLabs voice (labels shown, ids stored)

/// The voices of the gateway's ElevenLabs account, read once per Settings visit.
@MainActor @Observable final class ElevenLabsVoices {
    static let shared = ElevenLabsVoices()

    enum Phase: Equatable { case idle, loading, loaded, unavailable }
    private(set) var phase = Phase.idle
    private(set) var voices: [VoiceGateway.Voice] = []

    func label(for id: String) -> String {
        if id.isEmpty { return String(localized: "Not Set") }
        return voices.first { $0.id == id }?.label ?? id
    }

    func load(client: (any GatewayClient)?, force: Bool = false) async {
        guard let client, phase != .loading, force || phase == .idle else { return }
        phase = .loading
        if let list = await VoiceGateway.elevenLabsVoices(client: client) {
            voices = list
            phase = .loaded
            AppLog.trace("settings", "ElevenLabs voices loaded: \(list.count)")
        } else {
            voices = []
            phase = .unavailable
            AppLog.note("settings", "ElevenLabs voices unavailable")
        }
    }

    func reset() {
        voices = []
        phase = .idle
    }
}

struct ElevenLabsVoicePage: View {
    static let key = "tts.elevenlabs.voice_id"
    let store: GatewayConfigStore
    let services: any AppServices
    @State private var text = ""
    @State private var started = false
    private var voices: ElevenLabsVoices { ElevenLabsVoices.shared }

    private var current: String { ConfigText.text(store.field(Self.key)?.value) }
    private var client: (any GatewayClient)? { (services as? AppModel)?.client }

    var body: some View {
        InkBotSettingsList {
            ConfigFailureSection(store: store)
            // Your named voices first; a custom voice's ID below them (UX study #49).
            if voices.phase == .loading {
                LoadingSection(text: String(localized: "Loading your voices…"))
            } else if !voices.voices.isEmpty {
                Section {
                    ForEach(voices.voices, id: \.id) { voice in
                        Button {
                            Haptics.play(.selection)
                            store.set(Self.key, .string(voice.id))
                            text = voice.id
                        } label: {
                            InkBotOptionRowLabel(title: voice.label, selected: voice.id == current)
                        }
                        .accessibilityAddTraits(voice.id == current ? .isSelected : [])
                        .accessibilityIdentifier("config-option.\(voice.id)")
                        .inkBotRadioRow()   // [mac] Stress test 2026-10-28 #51 (round 6)
                    }
                }
            }
            Section {
                TextField("Voice ID", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(commit)
                    .submitLabel(.done)
                    .accessibilityIdentifier("config-editor.field")
            } header: { InkBotSectionLabel {
                Text("Custom Voice ID")
            } } footer: {
                switch voices.phase {
                case .unavailable:
                    InkBotSectionFooter { Text("Your gateway couldn’t list your ElevenLabs voices. Type a voice ID.") }
                case .loaded where voices.voices.isEmpty:
                    InkBotSectionFooter { Text("Your ElevenLabs account has no voices yet. Type a voice ID.") }
                default:
                    EmptyView()
                }
            }
        }
        .saveFailureFeedback(store.failure?.text)
        .onAppear {
            guard !started else { return }
            started = true
            text = current
        }
        .task { await voices.load(client: client) }
        .refreshable { await voices.load(client: client, force: true) }
        .onDisappear(perform: commit)
        .accessibilityIdentifier("config-editor.\(Self.key)")
    }

    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard typed != current else { return }
        store.set(Self.key, .string(typed))
    }
}

// MARK: - Word Fixes [live words]

/// Settings › Voice › Voice Conversation › Word Fixes (spec 3x-live-words §5): what this device writes instead of what
/// it heard. Fixes come from memos fixed in review (`WordFixes.learn`) or Add Word Fix; a swipe, a right-click or the
/// Mac's red minus removes one.
struct WordFixesPage: View {
    let router: SettingsRouter
    @State private var fixes = WordFixes.all
    @State private var confirmingRemoveAll = false

    var body: some View {
        InkBotSettingsList {
            Section {
                ForEach(fixes, id: \.heard) { fix in
                    HStack(alignment: .center, spacing: dp(12)) {
                        InkBotFormRow(value: VoiceSettingsCatalog.wordFixHeard(fix.heard)) {
                            Text(fix.meant).foregroundStyle(Color.inkBotLabel)
                        }
                        MacRemoveButton(identifier: "voice.word-fixes.remove.\(fix.heard)") { remove(fix) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("voice.word-fixes.\(fix.heard)")
                    // A mouse has no swipe: the same Delete on a right-click (and a touch and hold).
                    .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { remove(fix) } }
                    .springDelete { remove(fix) }
                }
                .onDelete { offsets in
                    for fix in offsets.map({ fixes[$0] }) { remove(fix) }
                }
                Button {
                    router.push(VoiceSettingsCatalog.addWordFixTitle, AddWordFixPage { router.navigation?.popViewController(animated: true) })
                } label: {
                    MacAddRowLabel(title: VoiceSettingsCatalog.addWordFixTitle + "…")
                }
                .accessibilityIdentifier("voice.word-fixes.add")
            } footer: {
                if fixes.isEmpty {
                    InkBotSectionFooter {
                        Text(VoiceSettingsCatalog.wordFixesEmpty)
                            .accessibilityIdentifier("voice.word-fixes.note")
                    }
                }
            }
            if !fixes.isEmpty {
                Section {
                    Button("Remove All Word Fixes…", role: .destructive) { confirmingRemoveAll = true }
                        .accessibilityIdentifier("voice.word-fixes.remove-all")
                }
            }
        }
        #if targetEnvironment(macCatalyst)
        .contentMargins(.top, MacInset.top, for: .scrollContent)
        #endif
        .onReceive(NotificationCenter.default.publisher(for: WordFixes.changed)) { _ in fixes = WordFixes.all }
        .confirmationDialog("Remove all \(fixes.count) word fixes?", isPresented: $confirmingRemoveAll, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) {
                Haptics.play(.selection)
                WordFixes.removeAll()
            }
        } message: {
            Text("Words you say are written as this \(DeviceWord.name) hears them until you fix them again.")
        }
        .accessibilityIdentifier("voice.word-fixes")
    }

    private func remove(_ fix: WordFix) {
        Haptics.play(.selection)
        WordFixes.remove(heard: fix.heard)
    }
}

/// Add Word Fix: what this device hears, and what to write instead.
struct AddWordFixPage: View {
    var done: () -> Void
    @State private var heard = ""
    @State private var meant = ""
    @FocusState private var focused: Bool

    private var canSave: Bool {
        let h = heard.trimmingCharacters(in: .whitespacesAndNewlines), m = meant.trimmingCharacters(in: .whitespacesAndNewlines)
        return !h.isEmpty && !m.isEmpty && h != m
    }

    var body: some View {
        Form { Group {
            Section {
                TextField("Heard as (e.g. clawed code)", text: $heard)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityIdentifier("voice.word-fix.heard")
                TextField("Write it as (e.g. Claude Code)", text: $meant)
                    .autocorrectionDisabled()
                    .onSubmit { if canSave { save() } }
                    .accessibilityIdentifier("voice.word-fix.meant")
            }
            Section {
                Button("Save") { save() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
                    .accessibilityIdentifier("voice.word-fix.save")
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()
        .onAppear { focused = true }
    }

    private func save() {
        guard canSave else { return }
        Haptics.play(.selection)
        WordFixes.add(WordFix(heard: heard, meant: meant))
        AppLog.trace("talk", "word fix added in Settings (\(WordFixes.all.count) kept)")
        done()
    }
}
