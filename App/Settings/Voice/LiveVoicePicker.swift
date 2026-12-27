// [voice picker] Settings › Voice › Voice Conversation's voice list (under Voice Model) and the chat's Voice with … ›
// Voice submenu: GPT-Live's and Grok Live's voices, with recorded samples where available. Settings saves the pick for every bot;
// the chat's menu for that bot alone. A conversation reads the voice when it starts, so a change is heard on the next one.
// [bot voices] A bot's own voice is also a row of its Bot Info › Settings (`BotVoicePage`, the same list and samples),
// and a pick in Settings asks before it writes over a voice a bot was given (owner 2026-11-21).

import AVFoundation
import SwiftUI
import UIKit

// MARK: - The samples

@MainActor @Observable final class LiveVoiceSamples: NSObject, AVAudioPlayerDelegate {
    static let shared = LiveVoiceSamples()

    /// `engine/voice` of the sample playing.
    private(set) var playing: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var holds = false
    @ObservationIgnored private var backgroundObserver: NSObjectProtocol?

    override init() {
        super.init()
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    isolated deinit {
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        stop()
    }

    static func tag(_ engine: TalkEngine, _ id: String) -> String { "\(engine.rawValue)/\(id)" }

    func toggle(_ engine: TalkEngine, _ id: String) {
        if playing == Self.tag(engine, id) { stop() } else { play(engine, id) }
    }

    func play(_ engine: TalkEngine, _ id: String) {
        stop()
        guard let url = LiveVoices.sampleURL(engine, id) else {
            AppLog.note("voice", "voice sample missing: \(LiveVoices.sampleName(engine, id))")
            return
        }
        let tag = Self.tag(engine, id)
        playing = tag
        Task {
            let grant: Int
            do { grant = try await AudioSessionCoordinator.shared.acquire(.speech) } catch {
                if playing == tag { playing = nil }
                return
            }
            // Another tap while the session was coming up.
            guard playing == tag else { AudioSessionCoordinator.shared.releaseAbandoned(.speech, grant: grant); return }
            holds = true
            do {
                let made = try AVAudioPlayer(contentsOf: url)
                made.delegate = self
                player = made
                if made.play() {
                    AppLog.trace("voice", "voice sample playing: \(tag)")
                } else {
                    AppLog.note("voice", "voice sample failed to start playback: \(tag)")
                    stop()
                }
            } catch {
                AppLog.note("voice", "voice sample failed: \(AppLog.scrub(String(describing: error)))")
                stop()
            }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playing = nil
        if holds {
            holds = false
            AudioSessionCoordinator.shared.release(.speech)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player, ObjectIdentifier(current) == finished else { return }
            self.stop()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let failed = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player, ObjectIdentifier(current) == failed else { return }
            self.stop()
        }
    }
}

// MARK: - Saving

@MainActor enum LiveVoiceSaver {
    /// Every bot on the gateway: the default one through Settings' shared store (the page shows it at once), the rest on
    /// their own profiles. Answers the names of the bots it could not save for.
    /// [bot voices] `keeping`: bots left with the voice they have (the person chose to keep their own).
    static func saveForEveryBot(_ engine: TalkEngine, voice: String, keeping: Set<String> = [], unreadable: [BotVoice] = [], services: any AppServices) async -> [String] {
        let failure = [String(localized: "默认机器人")]
        guard let settings = services as? GatewaySettingsServices, !settings.isReadOnlyGateway,
              let api = settings.settingsAPI, let store = settings.configStore,
              let patch = LiveVoices.patch(engine, voice: voice) else { return failure }
        do {
            try await check(engine, voice, api, verifying: false)
            try await store.write(patch)
            try await check(engine, voice, api, verifying: true)
        } catch { return failure }
        let others = services.bots.filter {
            !BotModelPages.isDefault($0.id) && !keeping.contains($0.id) && !unreadable.map(\.id).contains($0.id)
        }
        // Verify each profile independently. Profiles can use different credentials.
        let saves = others.map { bot in
            Task { @MainActor () -> String? in
                do {
                    try await save(engine, voice: voice, client: api.client, profile: bot.id, independent: false)
                    return nil
                } catch {
                    AppLog.note("voice", "voice save failed for a bot: \(type(of: error))")
                    return bot.name
                }
            }
        }
        var failed: [String] = unreadable.map(\.name)
        for save in saves { if let name = await save.value { failed.append(name) } }
        AppLog.note("voice", "\(engine.rawValue) voice set to \(voice) for \(others.count + unreadable.count + 1 - failed.count) of \(others.count + unreadable.count + 1) bots, \(keeping.count) kept their own")
        return failed
    }

    /// Do not overwrite profiles whose current voice could not be read.
    static func otherBots(_ engine: TalkEngine, services: any AppServices) async -> [BotVoice] {
        guard let settings = services as? GatewaySettingsServices, let api = settings.settingsAPI else { return [] }
        let reads = services.bots.filter { !BotModelPages.isDefault($0.id) }.map { bot in
            Task { @MainActor () -> BotVoice in
                let config = try? await GatewaySettingsAPI(client: api.client, profile: bot.id).config()
                let voice = LiveVoices.written(engine, config: config)
                let own = UserDefaults.standard.string(forKey: overrideKey(engine, api.client, bot.id))
                return BotVoice(id: bot.id, name: bot.name, voice: voice, independent: own != nil && own == voice,
                                unreadable: config == nil)
            }
        }
        var bots: [BotVoice] = []
        for read in reads { bots.append(await read.value) }
        return bots
    }

    private static var unavailable: BotWriteError {
        BotWriteError(title: String(localized: "无法确认音色"), reason: String(localized: "请检查语音服务和当前机器人的可用音色。"))
    }

    // A successful configuration write alone does not mean the live provider accepts this voice.
    private static func check(_ engine: TalkEngine, _ voice: String, _ api: GatewaySettingsAPI, verifying: Bool) async throws {
        let query = VoiceWire.profileQuery(api.profile)
        let path = engine == .gptLive ? LiveVoiceWire.statusPath : GrokLiveWire.statusPath
        let data = try await api.client.rest("GET", path, query: query, body: nil)
        let json = try JSONValue.parse(data)
        let effective: String?
        if engine == .gptLive {
            let status = LiveVoiceStatus(json: json)
            guard LiveVoices.voices(engine, status: status).contains(where: { $0.id == voice }) else { throw unavailable }
            effective = status?.voice
        } else {
            guard let status = GrokLiveStatus(json: json), status.available,
                  LiveVoices.voices(engine).contains(where: { $0.id == voice }) else { throw unavailable }
            effective = status.voice
        }
        if verifying {
            guard effective?.lowercased() == voice,
                  LiveVoices.written(engine, config: try await api.config()) == voice else { throw unavailable }
        }
    }

    static func save(_ engine: TalkEngine, voice: String, client: any GatewayClient, profile: String?, independent: Bool = true) async throws {
        guard let patch = LiveVoices.patch(engine, voice: voice) else { throw unavailable }
        let own = profile.map(BotModelPages.isDefault) ?? true
        let api = GatewaySettingsAPI(client: client, profile: own ? nil : profile)
        try await check(engine, voice, api, verifying: false)
        try await api.saveConfig(patch)
        try await check(engine, voice, api, verifying: true)
        if let profile, !own {
            let key = overrideKey(engine, client, profile)
            if independent { UserDefaults.standard.set(voice, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    private static func overrideKey(_ engine: TalkEngine, _ client: any GatewayClient, _ profile: String) -> String {
        "hq.voice.override.\(client.account.id).\(engine.rawValue).\(profile)"
    }

    static func followDefault(_ engine: TalkEngine, client: any GatewayClient, profile: String?) async throws {
        guard let profile, !BotModelPages.isDefault(profile) else { throw unavailable }
        let config = try await GatewaySettingsAPI(client: client).config()
        guard let voice = LiveVoices.written(engine, config: config) else { throw unavailable }
        try await save(engine, voice: voice, client: client, profile: profile, independent: false)
    }

}

// MARK: - One voice's row

/// Only the explicit Use action commits. A swipe reveals actions without committing.
struct LiveVoiceRow: View {
    let engine: TalkEngine
    let voice: LiveVoice
    let selected: Bool
    let prefix: String
    var canSave = true
    let pick: () -> Void
    @State private var samples = LiveVoiceSamples.shared

    private var playing: Bool { samples.playing == LiveVoiceSamples.tag(engine, voice.id) }
    private var hasSample: Bool { LiveVoices.sampleURL(engine, voice.id) != nil }

    private func preview() {
        Haptics.play(.selection)
        samples.toggle(engine, voice.id)
    }

    private func useVoice() {
        guard canSave, !selected else { return }
        samples.stop()
        Haptics.play(.selection)
        pick()
    }

    var body: some View {
        let listen = playing ? String(localized: "Stop \(voice.name)") : String(localized: "Hear \(voice.name)")
        let use = VoicePickerCopy.text("使用", "Use")
        let missing = VoicePickerCopy.text("暂无试听样本", "No preview available")
        let description = [voice.feel, hasSample ? "" : missing].filter { !$0.isEmpty }.joined(separator: " · ")
        HStack(spacing: dp(InkBotSpacing.itemGap)) {
            Button(action: useVoice) {
                HStack {
                    InkBotOptionRowLabel(title: voice.name, selected: selected, detail: description)
                    if !selected && canSave {
                        Text(use).font(Font.inkBotDetail).foregroundStyle(Color.inkBotTint)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("\(prefix).\(voice.id)")
            if hasSample {
                Button(action: preview) {
                    Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: dp(SettingsListMetrics.iconSlot))) // a11y-font-ok: fixed control glyph
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.inkBotTint)
                        .frame(width: max(44, dp(44)), height: max(44, dp(44)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(listen)
                .accessibilityIdentifier("\(prefix).\(voice.id).play")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if canSave && !selected {
                Button(action: useVoice) { Label(use, systemImage: "checkmark") }
                    .tint(Color.inkBotTint)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if hasSample {
                Button(action: preview) {
                    Label(listen, systemImage: playing ? "stop.fill" : "play.fill")
                }
                .tint(Color.inkBotTint)
            }
        }
        .inkBotRowPadding(0)
        .inkBotRadioRow()
    }
}

/// A custom voice follows the same layout without an unavailable preview button.
private struct CustomLiveVoiceRow: View {
    let name: String

    var body: some View {
        InkBotOptionRowLabel(title: name, selected: true, detail: VoicePickerCopy.text("自定义音色 · 暂无试听样本", "Custom voice · No preview available"))
            .accessibilityHint(DeviceWord.isMac ? "" : String(localized: "Custom voice"))
            .frame(minHeight: DeviceWord.isMac ? nil : 44)
            .inkBotRowPadding(0)
            .inkBotRadioRow()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isSelected)
    }
}

/// Only flipping pages starts playback. Opening the sheet never changes settings.
private struct VoiceGallery: View {
    let engine: TalkEngine
    let voices: [LiveVoice]
    let current: String
    let canSave: Bool
    @Binding var selection: String
    let confirm: (LiveVoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var samples = LiveVoiceSamples.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TabView(selection: $selection) {
                    ForEach(voices) { voice in
                        let playing = samples.playing == LiveVoiceSamples.tag(engine, voice.id)
                        VStack(spacing: 16) {
                            Image(systemName: "waveform")
                                .font(Font.inkBot(.largeTitle))
                                .foregroundStyle(Color.inkBotTint)
                                .frame(width: 116, height: 116)
                                .background(Color.inkBotTint.opacity(playing ? 0.22 : 0.09), in: Circle())
                                .scaleEffect(playing && !reduceMotion ? 1.08 : 1)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: playing)
                                .accessibilityHidden(true)
                            Text(voice.name).font(Font.inkBot(.title, weight: .bold))
                            Text(voice.feel).foregroundStyle(Color.inkBotLabel2)
                            if LiveVoices.sampleURL(engine, voice.id) != nil {
                                Button { samples.toggle(engine, voice.id) } label: {
                                    Label(playing ? String(localized: "Stop") : VoicePickerCopy.text("试听", "Preview"),
                                          systemImage: playing ? "stop.fill" : "play.fill")
                                }.buttonStyle(.bordered)
                            } else {
                                Text(VoicePickerCopy.text("暂无试听样本", "No preview available")).foregroundStyle(Color.inkBotLabel2)
                            }
                        }
                        .padding(.bottom, 42)
                        .tag(voice.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
                .onChange(of: selection) { _, id in
                    samples.stop()
                    if LiveVoices.sampleURL(engine, id) != nil { samples.play(engine, id) }
                }
                if let selected = voices.first(where: { $0.id == selection }) {
                    Button {
                        samples.stop()
                        confirm(selected)
                        dismiss()
                    } label: {
                        Text(current == selection ? VoicePickerCopy.text("正在使用", "In use") : VoicePickerCopy.text("使用此声音", "Use this voice"))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave || current == selection)
                    .padding()
                }
            }
            .navigationTitle(VoicePickerCopy.text("选择通话声音", "Choose a call voice"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(String(localized: "Cancel")) { dismiss() } }
        }
        .onDisappear { samples.stop() }
    }
}

/// Scope the catalog to the actual profile, including when the gateway changes under an open page.
private struct LiveVoiceOptions: View {
    let engine: TalkEngine
    let store: GatewayConfigStore?
    let prefix: String
    let busy: Bool
    let revision: Int
    let pick: (LiveVoice) -> Void

    private struct Request: Equatable {
        let storeID: ObjectIdentifier?
        let engine: TalkEngine
        let revision: Int
    }

    @State private var loaded: Request?
    @State private var status: LiveVoiceStatus?
    @State private var retry = 0
    @State private var gallery = false
    @State private var selection = ""
    @State private var pendingChoice: LiveVoice?

    var body: some View {
        let request = Request(storeID: store.map { ObjectIdentifier($0) }, engine: engine, revision: revision + retry)
        let ready = loaded == request
        let effective = ready ? status : nil
        let voices = LiveVoices.voices(engine, status: effective)
        let configured = LiveVoices.written(engine, config: store?.config)
        let value = engine == .gptLive ? (effective?.voice.lowercased() ?? "") : (configured ?? LiveVoices.defaultVoice(engine))
        Group {
            if !ready && engine == .gptLive {
                ProgressView(String(localized: "Loading settings…"))
            } else if voices.isEmpty {
                VStack(alignment: .leading, spacing: dp(6)) {
                    Text(VoicePickerCopy.text("暂时无法获取通话音色。请检查连接和语音服务。", "Call voices unavailable. Check your connection and voice service."))
                    Button(String(localized: "Try Again")) {
                        VoiceGateway.forgetLiveStatus()
                        retry += 1
                    }
                    .accessibilityIdentifier("\(prefix).retry")
                }
            } else {
                if busy {
                    ProgressView(String(localized: "Saving…"))
                }
                if engine == .gptLive, let configured, configured != value {
                    Text(VoicePickerCopy.text("之前设置的音色未生效，请重新选择。", "Your previous voice is not active. Choose a new voice."))
                        .foregroundStyle(Color.inkBotLabel2)
                }
                Button {
                    selection = voices.first(where: { $0.id == value })?.id ?? voices.first?.id ?? ""
                    gallery = true
                } label: {
                    Label(VoicePickerCopy.text("滑动选择声音", "Browse voices"), systemImage: "waveform.circle")
                }
                .disabled(busy)
                .sheet(isPresented: $gallery, onDismiss: {
                    if let pendingChoice, loaded == request, !busy { pick(pendingChoice) }
                    pendingChoice = nil
                }) {
                    VoiceGallery(engine: engine, voices: voices, current: value,
                                 canSave: !busy && store?.config != nil && store?.readOnly == false,
                                 selection: $selection) { pendingChoice = $0 }
                }
                ForEach(voices) { voice in
                    LiveVoiceRow(engine: engine, voice: voice, selected: value == voice.id, prefix: prefix,
                                 canSave: !busy && store?.config != nil && store?.readOnly == false) { pick(voice) }
                }
                if !value.isEmpty && !voices.contains(where: { $0.id == value }) {
                    CustomLiveVoiceRow(name: LiveVoices.name(value, engine))
                        .accessibilityIdentifier("\(prefix).custom")
                }
            }
        }
        .task(id: request) {
            guard loaded != request else { return }
            let result: LiveVoiceStatus?
            if engine == .gptLive, let api = store?.api {
                result = await VoiceGateway.liveStatus(client: api.client, profile: api.profile)
            } else {
                result = nil
            }
            guard !Task.isCancelled else { return }
            status = result
            loaded = request
        }
    }
}

// MARK: - Settings' list

/// The section under Voice Model. Standard speaks with the Text to Speech voice, so it points there instead.
struct LiveVoiceSection: View {
    let engine: TalkEngine
    let router: SettingsRouter
    /// Keep the original gateway through the read, confirmation and save, even if Settings stays open.
    private final class Choice {
        let voice: String
        let accountID: String
        weak var store: GatewayConfigStore?
        var unreadable: [BotVoice] = []

        init(voice: String, accountID: String, store: GatewayConfigStore) {
            self.voice = voice
            self.accountID = accountID
            self.store = store
        }
    }
    @State private var chosen: Choice?
    @State private var failed: [String] = []
    @State private var samples = LiveVoiceSamples.shared
    @State private var revision = 0

    private var store: GatewayConfigStore? { router.gatewaySettings?.configStore }
    /// The voice as saved (the default bot's): what the other bots share unless they were given their own.
    private var saved: String { LiveVoices.current(engine, config: store?.config) }
    private var activeChoice: Choice? {
        guard let chosen, let original = chosen.store, router.services.account?.id == chosen.accountID,
              let settings = router.services as? GatewaySettingsServices,
              settings.configStore === original,
              settings.settingsAPI?.client === original.api.client else { return nil }
        return chosen
    }


    var body: some View {
        if engine.isLive {
            Section {
                LiveVoiceOptions(engine: engine, store: store, prefix: "voice.settings.voice",
                                 busy: activeChoice != nil, revision: revision, pick: pick)
            } header: { InkBotSectionLabel {
                Text("\(engine.title) Voice")
            } } footer: {
                InkBotSectionFooter {
                    Text(VoicePickerCopy.text("试听不会修改设置。点「使用」更改下次通话的默认音色，可保留智能体的独立音色。",
                                              "Preview without changing settings. Use sets the default for future calls. Individual voices can be kept."))
                }
                if !failed.isEmpty {
                    InkBotSectionFooter {
                        Text(String(localized: "Couldn’t save it for \(ListFormatter.localizedString(byJoining: failed))."))
                            .accessibilityIdentifier("voice.settings.voice.footer")
                    }
                }
            }
            .onChange(of: engine) { _, _ in chosen = nil; failed = []; samples.stop() }
            .onDisappear { samples.stop() }
        } else {
            let note = String(localized: "Standard speaks with your Text to Speech voice.")
            Section {
                ValueRow(title: String(localized: "Standard Voice"), value: nil) {
                    if let page = ConfigCatalog.page("voice.speech") { ConfigScreens.open(page: page, router: router) }
                }
                .accessibilityHint(note)
                .help(note)
                .accessibilityIdentifier("voice.settings.voice.standard")
            }
        }
    }

    /// Leave the checkmark on the stored choice while the change is pending.
    private func pick(_ voice: LiveVoice) {
        let services = router.services
        guard activeChoice == nil,
              let accountID = services.account?.id, let store = (services as? GatewaySettingsServices)?.configStore else { return }
        let before = saved
        let choice = Choice(voice: voice.id, accountID: accountID, store: store)
        chosen = choice
        failed = []
        let engine = engine
        Task {
            guard activeChoice === choice else { return }
            let others = await LiveVoiceSaver.otherBots(engine, services: services)
            guard activeChoice === choice else { return }
            choice.unreadable = others.filter(\.unreadable)
            let own = LiveVoices.ownVoices(shared: before, picking: voice.id, bots: others)
            // A matching voice needs no warning, but must keep its independent setting for future changes.
            let independent = Set(others.filter(\.independent).map(\.id))
            if own.isEmpty {
                save(choice, keeping: independent)
            } else {
                ask(choice, own: own, keeping: independent.union(own.map(\.id)))
            }
        }
    }

    /// [bot voices] The question before a bot's own voice is written over. A UIKit alert from the page, not a SwiftUI
    /// one on a row or footer that the list may not have built yet. Without a presenter nothing is saved.
    private func ask(_ choice: Choice, own: [BotVoice], keeping: Set<String>) {
        guard var top = router.presenter else { chosen = nil; return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let alert = UIAlertController(title: String(localized: "Change Every Bot’s Voice?"), message: LiveVoices.ownVoicesMessage(own, engine), preferredStyle: .alert)
        let keep = UIAlertAction(title: LiveVoices.keepOwnTitle(own.count), style: .default) { _ in
            save(choice, keeping: keeping)
        }
        alert.addAction(keep)
        alert.preferredAction = keep
        alert.addAction(UIAlertAction(title: String(localized: "Change All Bots"), style: .destructive) { _ in
            save(choice, keeping: [])
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in
            if chosen === choice { chosen = nil }
        })
        top.present(alert, animated: true)
    }

    private func save(_ choice: Choice, keeping: Set<String>) {
        guard chosen === choice else { return }
        let engine = engine, services = router.services
        Task {
            guard activeChoice === choice else { return }
            let missed = await LiveVoiceSaver.saveForEveryBot(engine, voice: choice.voice, keeping: keeping, unreadable: choice.unreadable, services: services)
            await choice.store?.load(force: true)
            if activeChoice === choice {
                if engine == .gptLive { VoiceGateway.forgetLiveStatus() }
                revision += 1
                chosen = nil
                failed = missed
                if !missed.isEmpty { Haptics.play(.error) }   // the footer names the bots it didn't reach
            }
        }
    }
}

// MARK: - [bot voices] One bot's own voice (Bot Info › Settings › Voice)

/// The same list and samples as Settings', on this bot's own config (`store` reads its `?profile=`; the default bot's
/// is Settings' shared store, so both show a change). A pick is saved for this bot alone.
struct BotVoicePage: View {
    let botName: String
    let engine: TalkEngine
    let store: GatewayConfigStore
    @State private var samples = LiveVoiceSamples.shared

    @State private var saving = false
    @State private var revision = 0
    @State private var saveError: String?
    @State private var restored = false

    private var canFollow: Bool {
        guard let profile = store.api.profile else { return false }
        return !BotModelPages.isDefault(profile) && !store.readOnly
    }

    var body: some View {
        InkBotSettingsList {
            ConfigFailureSection(store: store)
            if store.config == nil {
                LoadingSection(text: String(localized: "Loading settings…"))
            } else {
                Section {
                    LiveVoiceOptions(engine: engine, store: store, prefix: "bot-voice",
                                     busy: saving, revision: revision) { save($0) }
                } header: { InkBotSectionLabel {
                    Text("\(engine.title) Voice")
                } } footer: {
                    InkBotSectionFooter { Text(LiveVoices.botFooter(botName)) }
                }
                if canFollow {
                    Section {
                        Button {
                            save(nil)
                        } label: {
                            Label(VoicePickerCopy.text("跟随默认音色", "Follow Default Voice"),
                                  systemImage: restored ? "checkmark" : "arrow.counterclockwise")
                                .frame(minHeight: 44)
                        }
                            .disabled(saving)
                            .accessibilityValue(restored ? VoicePickerCopy.text("已恢复", "Restored") : "")
                            .accessibilityIdentifier("bot-voice.follow-default")
                    } footer: {
                        InkBotSectionFooter {
                            Text(VoicePickerCopy.text("只恢复 \(botName) 的通话音色，不影响其他智能体。",
                                                      "Restore the default call voice for \(botName) only."))
                        }
                    }
                }
            }
        }
        .alert(String(localized: "Couldn’t Save Settings"), isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button(String(localized: "OK")) { saveError = nil }
        } message: { Text(saveError ?? "") }
        .saveFailureFeedback(store.failure?.text)
        .task { await store.load() }
        .onDisappear { samples.stop() }
        .accessibilityIdentifier("bot-voice.list")
    }

    private func save(_ voice: LiveVoice?) {
        guard !saving, !store.readOnly, voice != nil || canFollow else { return }
        samples.stop()
        saving = true
        restored = false
        let client = store.api.client, profile = store.api.profile
        Task {
            defer { saving = false }
            do {
                if let voice {
                    try await LiveVoiceSaver.save(engine, voice: voice.id, client: client, profile: profile)
                } else {
                    try await LiveVoiceSaver.followDefault(engine, client: client, profile: profile)
                    restored = true
                }
            } catch {
                Haptics.play(.error)
                saveError = VoicePickerCopy.text("未能确认音色已保存。请检查连接后重试。",
                                                 "Could not verify the voice change. Check your connection and try again.")
            }
            if engine == .gptLive { VoiceGateway.forgetLiveStatus() }
            await store.load(force: true)
            revision += 1
        }
    }
}

extension BotModelPages {
    /// Bot Info › Settings › Voice, pushed inside the sheet: the live engine's voices for this bot, or, for a bot Talk
    /// uses Standard with, its own Text to Speech page (Standard speaks with that voice). On `store` when the row
    /// already read it.
    static func openVoice(_ bot: Bot, services: any AppServices, store: GatewayConfigStore? = nil, on navigation: UINavigationController?) {
        guard let navigation, let store = store ?? contextWindowStore(for: bot, services: services) else { return }
        Haptics.play(.selection)
        let router = SettingsRouter(services: services, navigation: navigation)
        let engine = LiveVoices.engine(chosen: TalkController.chosenEngine, config: store.config)
        let own = isDefault(bot.id)
        if engine.isLive {
            let page = SettingsPageController(title: String(localized: "Voice"), BotVoicePage(botName: bot.name, engine: engine, store: store)
                                                .inkBotMacFormSide(in: navigation))
            page.onDisappear = { store.flush() }
            router.push(page)
        } else if let speech = ConfigCatalog.page("voice.speech") {
            let page = SettingsPageController(title: speech.title,
                                              VoiceFieldsPage(page: speech, store: store, router: router, readsReplies: true, botName: own ? nil : bot.name)
                                                .inkBotMacFormSide(in: navigation))
            page.onDisappear = { store.flush() }
            router.push(page)
        }
    }
}
