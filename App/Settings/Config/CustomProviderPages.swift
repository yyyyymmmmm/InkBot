// [custom-providers] Settings › Providers › Your Providers: the OpenAI-compatible services added by hand (a local model
// server, Together, a company proxy), each with its own page to rename it, change its address, key, connection and
// default model, test it, make it the default, or delete it. Saved on the gateway through the calls the Hermes desktop
// app's Custom Endpoints page makes (`CustomProviders.swift`), so both apps show the same names. Keys are typed, never
// shown or kept here.

import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class CustomProvidersModel {
    var providers: [CustomProvider] = []
    var loaded = false
    var loadError: String?
    /// [provider-add] A delete from the list (swipe or menu) that failed, shown on the Providers page.
    var listFailure: String?
    @ObservationIgnored let api: GatewaySettingsAPI?
    @ObservationIgnored let readOnly: Bool
    @ObservationIgnored let account: String?
    /// The app's own names and short lists for this account (`ProviderPrefs`); tests give their own.
    @ObservationIgnored var prefsStore: ProviderPrefsStore?

    init(api: GatewaySettingsAPI?, readOnly: Bool, account: String?) {
        self.api = api
        self.readOnly = readOnly
        self.account = account
    }

    func load() async {
        guard let api else { return }
        do {
            providers = try await api.customProviders()
            loaded = true
            loadError = nil
        } catch {
            AppLog.note("settings", "custom providers load failed: \(type(of: error))")
            loadError = SettingsErrorText.load(error)
        }
    }

    func provider(_ id: String) -> CustomProvider? { providers.first { $0.id == id } }

    /// Adds or edits one. The chat menus read the catalogue again on their next open, so a new name shows there too.
    func save(_ draft: CustomProviderDraft) async throws {
        guard !readOnly else { throw CustomProviderFailure(BotWriteError.readOnlyReason) }
        guard let api else { throw CustomProviderFailure(SettingsErrorText.offline) }
        providers = try await api.saveCustomProvider(draft)
        changed()
        AppLog.note("settings", "custom provider \(draft.isNew ? "added" : "saved")")
    }

    func delete(_ id: String) async throws {
        guard !readOnly else { throw CustomProviderFailure(BotWriteError.readOnlyReason) }
        guard let api else { throw CustomProviderFailure(SettingsErrorText.offline) }
        providers = try await api.deleteCustomProvider(id)
        changed()
        // [provider-manager] Its names, hidden models and added models go with it (adding it again starts fresh).
        if provider(id) == nil, let store = prefsStore ?? ProviderPrefsStore.current ?? account.map({ ProviderPrefsStore.of(accountId: $0) }) {
            // [provider-off] Under both ids Hermes lists one by (`custom:<key>`, or the bare key).
            let slug = ProviderPrefs.endpointSlug(id)
            store.update { $0.forget(provider: slug); $0.forget(provider: String(slug.dropFirst("custom:".count))) }
        }
        if provider(id) == nil, let account { ModelPrefs(accountId: account).removeKnownProvider(ProviderPrefs.endpointSlug(id)) }
        AppLog.note("settings", "custom provider deleted")
    }

    func makeDefault(_ id: String) async throws {
        guard !readOnly else { throw CustomProviderFailure(BotWriteError.readOnlyReason) }
        guard let api else { throw CustomProviderFailure(SettingsErrorText.offline) }
        try await api.activateCustomProvider(id)
        changed()
        await load()
        AppLog.note("settings", "custom provider made default")
    }

    /// [provider-manager] A rename from the provider's page: the saved entry under a new name (the id, and so its
    /// chats, kept; no key sent).
    func rename(_ provider: CustomProvider, to name: String) async throws {
        var draft = CustomProviderDraft(provider)
        draft.name = name
        try await save(draft)
    }

    /// [provider-manager] Add Model…: the model id joins the endpoint's saved models on the gateway.
    func addModel(_ model: String, to provider: CustomProvider) async throws {
        var draft = CustomProviderDraft(provider)
        draft.addModels = [model]
        try await save(draft)
    }

    func test(_ draft: CustomProviderDraft) async throws -> CustomProviderTest {
        guard let api else { throw CustomProviderFailure(SettingsErrorText.offline) }
        return try await api.testCustomProvider(draft)
    }

    private func changed() {
        if let account { ModelCatalogCache.shared.markStale(account: account) }
    }
}

/// A refusal in words, shown as it is.
struct CustomProviderFailure: Error, LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

private extension SettingsErrorText {
    static var offline: String { String(localized: "InkBot can’t reach your gateway right now. Try again when it’s back.") }
}

// MARK: - Pushes

@MainActor
enum CustomProviderPages {
    /// A provider's page, or an empty one (nil) to add one.
    static func open(_ provider: CustomProvider?, model: CustomProvidersModel, router: SettingsRouter) {
        let draft = provider.map(CustomProviderDraft.init) ?? CustomProviderDraft()
        router.push(provider?.name ?? String(localized: "New Provider"), CustomProviderEditor(model: model, router: router, original: draft))
    }

    /// Delete, after asking (the provider's page and, [provider-add], its row in the list). `done` gets the failure in
    /// words, or nil once it is gone. Worded Remove, as the list's swipe and the provider's page say it.
    static func confirmDelete(_ provider: CustomProvider, model: CustomProvidersModel, from presenter: UIViewController?,
                              started: @escaping () -> Void = {}, done: @escaping (String?) -> Void) {
        TextPrompt.confirm(title: String(localized: "Remove \(provider.name)?"),
                           message: String(localized: "It and its saved key are removed from \(HostWord.localizedPhrase). This can’t be undone."),
                           action: String(localized: "Remove"), from: presenter) {
            started()
            Task {
                do {
                    try await model.delete(provider.id)
                    Haptics.play(.success)
                    done(nil)
                } catch {
                    AppLog.note("settings", "custom provider delete failed: \(type(of: error))")
                    Haptics.play(.error)
                    done((error as? CustomProviderFailure)?.text ?? SettingsErrorText.save(error))
                }
            }
        }
    }
}

/// The form and the saved provider share one connection test and result layout.
struct ProviderTestRows: View {
    let testing: Bool
    let result: CustomProviderTest?
    let identifier: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(12)) {
                Group {
                    if testing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "network")
                    }
                }
                .frame(width: dp(28))
                .accessibilityHidden(true)
                Text(testing ? String(localized: "Testing…") : String(localized: "Test Connection"))
            }
        }
        .disabled(testing || disabled)
        .inkBotMacPushButton(leading: true)
        .accessibilityIdentifier("\(identifier).test")
        if let result {
            HStack(alignment: .firstTextBaseline, spacing: dp(12)) {
                Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(result.ok ? Color.green : Color.inkBotRed)
                    .frame(width: dp(28))
                    .accessibilityHidden(true)
                Text(result.summary)
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .inkBotRowPadding(4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(identifier).test-result")
        }
    }
}

// MARK: - A provider's page

struct CustomProviderEditor: View {
    let model: CustomProvidersModel
    let router: SettingsRouter
    let original: CustomProviderDraft
    @State private var draft: CustomProviderDraft
    @State private var advanced = false
    @State private var saving = false
    @State private var testing = false
    @State private var busy = false
    @State private var test: CustomProviderTest?
    /// What the shown test was for (address, key, connection): changing any of them hides it.
    @State private var testedFor: [String] = []
    @State private var failure: String?

    init(model: CustomProvidersModel, router: SettingsRouter, original: CustomProviderDraft) {
        self.model = model
        self.router = router
        self.original = original
        _draft = State(initialValue: original)
    }

    private var saved: CustomProvider? { original.isNew ? nil : model.provider(original.id) }
    private var testSignature: [String] { [draft.baseURL, draft.key, draft.mode.rawValue, String(draft.removeKey)] }
    /// The test result, while the fields it tested are unchanged.
    private var shownTest: CustomProviderTest? { testedFor == testSignature ? test : nil }
    private var locked: Bool { model.readOnly || saving || busy || testing }
    private var canSave: Bool { draft.canSave && (original.isNew || draft.differs(from: original)) && !locked }

    var body: some View {
        ScrollViewReader { proxy in
            list.onChange(of: failure) { _, now in
                if now != nil { InkBotMotion.withAnimation { proxy.scrollTo(SaveFailureSection.anchor, anchor: .top) } }
            }
        }
    }

    private var list: some View {
        List { Group {
            if let failure {
                SaveFailureSection(text: failure, detail: nil, retry: nil, dismiss: { self.failure = nil })
            }
            connectionSection
            modelSection
            advancedSection
            if let saved {
                if saved.isCurrent {
                    Section {
                        // [model-scope] Owner 2026-11-03: it is the default bot's (activate writes the default profile).
                        Text(SettingsWords.customProviderIsDefault(defaultBot: router.defaultBotName))
                            .foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                            .inkBotRowPadding(4)
                            .accessibilityIdentifier("custom-provider.is-default")
                    }
                } else if !model.readOnly {
                    Section {
                        Button(busy ? String(localized: "Working…") : String(localized: "Make Default")) { makeDefault(saved) }
                            .disabled(locked || draft.differs(from: original))
                            .inkBotMacFormButton()
                            .accessibilityIdentifier("custom-provider.make-default")
                    } footer: { InkBotSectionFooter {
                        // [model-scope] Owner 2026-11-03: whose default it becomes (the default bot's alone).
                        Text(draft.differs(from: original) ? String(localized: "Save your changes first.")
                             : SettingsWords.customProviderDefaultFooter(model: saved.model.isEmpty ? nil : ModelNames.displayModelName(saved.model),
                                                                         provider: saved.name, defaultBot: router.defaultBotName))
                            .accessibilityIdentifier("custom-provider.make-default-footer")
                    } }
                }
                if saved.canDelete, !model.readOnly {
                    Section {
                        Button("Remove Provider", role: .destructive) { askDelete(saved) }
                            .disabled(locked)
                            .inkBotMacFormButton(destructive: true)
                            .accessibilityIdentifier("custom-provider.delete")
                    } footer: { InkBotSectionFooter {
                        Text("Removes it and its saved key from \(HostWord.localizedPhrase).")
                    } }
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .scrollDismissesKeyboard(.interactively)
        .saveFailureFeedback(failure)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else if !model.readOnly {
                    Button(original.isNew ? String(localized: "Add") : String(localized: "Save")) { save() }
                        .keyboardShortcut(.return, modifiers: .command)   // ⌘Return saves, as in New Job
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                        .accessibilityIdentifier("custom-provider.save")
                }
            }
        }
        .accessibilityIdentifier("custom-provider.page")
    }

    // MARK: Sections

    private var connectionSection: some View {
        Section {
            ProviderFieldRow(label: String(localized: "Name"), placeholder: String(localized: "e.g. Home Server"), text: $draft.name,
                             capitalize: true, provider: original.name, identifier: "custom-provider.name")
                .disabled(locked)
            ProviderFieldRow(label: String(localized: "Address"), placeholder: "http://127.0.0.1:8080/v1", text: $draft.baseURL,
                             keyboard: .URL, symbol: "link", identifier: "custom-provider.address")
                .disabled(locked)
            ProviderFieldRow(label: String(localized: "API Key"), placeholder: keyPlaceholder, text: $draft.key,
                             secure: true, symbol: "key", identifier: "custom-provider.key")
                .disabled(locked)
            if saved?.hasKey == true, draft.key.isEmpty {
                if draft.removeKey {
                    Button("Keep Saved Key") { draft.removeKey = false }
                        .disabled(locked)
                        .inkBotMacPushButton(leading: true)
                        .accessibilityIdentifier("custom-provider.keep-key")
                } else if !model.readOnly {
                    Button("Remove Key", role: .destructive) { draft.removeKey = true }
                        .disabled(locked)
                        .inkBotMacPushButton(leading: true, destructive: true)
                        .accessibilityIdentifier("custom-provider.remove-key")
                }
            }
            ProviderTestRows(testing: testing, result: shownTest, identifier: "custom-provider",
                             disabled: saving || busy || draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.addressProblem != nil,
                             action: runTest)
        } footer: { InkBotSectionFooter {
            if let problem = draft.addressProblem {
                Text(problem).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("custom-provider.address-problem")
            } else {
                Text(keyFooter)
            }
        } }
    }

    private var keyPlaceholder: String {
        if draft.removeKey { return String(localized: "Removed when you save") }
        return saved?.hasKey == true ? String(localized: "Saved · type to replace") : String(localized: "Optional")
    }

    private var keyFooter: String {
        if draft.removeKey { return String(localized: "The saved key is removed when you save.") }
        return String(localized: "Saved on \(HostWord.localizedPhrase), never in InkBot. Leave it empty if the service needs none.")
    }

    private var modelSection: some View {
        Section {
            ChooserRow(title: String(localized: "Default Model"), value: draft.model.isEmpty ? String(localized: "Choose…") : ModelNames.displayModelName(draft.model),
                       alone: true) {
                router.push(String(localized: "Default Model"), CustomProviderModelChooser(choices: choices, current: draft.model) { picked in
                    draft.choose(picked)
                    router.navigation?.popViewController(animated: true)
                })
            }
            .disabled(locked)
            .accessibilityIdentifier("custom-provider.model")
        }
    }

    private var advancedSection: some View {
        Section {
            if !DeviceWord.isMac {
                Button {
                    InkBotMotion.withAnimation { advanced.toggle() }
                } label: {
                    HStack(spacing: dp(12)) {
                        ModelSettingsIcon(symbol: "slider.horizontal.3")
                        Text("Advanced").foregroundStyle(Color.inkBotLabel)
                        Spacer()
                        Image(systemName: advanced ? "chevron.up" : "chevron.down")
                            .font(Font.inkBot(.footnote, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel2)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityValue(advanced ? String(localized: "Expanded") : String(localized: "Collapsed"))
                .accessibilityIdentifier("custom-provider.advanced")
            }
            if DeviceWord.isMac || advanced {
                if DeviceWord.isMac {
                    MacFormRow(label: String(localized: "Connection")) {
                        MacPopUp(label: String(localized: "Connection"), selection: $draft.mode, options: CustomProviderMode.allCases) { $0.title }
                    }
                    .disabled(locked)
                    .accessibilityIdentifier("custom-provider.mode")
                } else {
                    Picker("Connection", selection: $draft.mode) {
                        ForEach(CustomProviderMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .inkBotMenuPicker()
                    .disabled(locked)
                    .accessibilityIdentifier("custom-provider.mode")
                }
                SwitchRow(title: String(localized: "Find Models Automatically"), isOn: $draft.discoverModels, disabled: locked)
                    .accessibilityIdentifier("custom-provider.discover")
                ProviderFieldRow(label: String(localized: "Context Window"), placeholder: String(localized: "Automatic"),
                                 text: $draft.contextLength, keyboard: .numberPad, identifier: "custom-provider.context")
                    .disabled(locked)
            }
        } footer: { InkBotSectionFooter {
            if let problem = draft.contextProblem {
                Text(problem).foregroundStyle(Color.inkBotRed)
            } else if DeviceWord.isMac || advanced {
                Text(modelsFooter)
            }
        } }
    }

    private var modelsFooter: String {
        let discover = draft.discoverModels ? String(localized: "Hermes asks the service which models it has.") : String(localized: "Only the models saved for it are offered.")
        let context = original.contextLength.isEmpty
            ? String(localized: "Context Window is the most a chat can hold, in tokens; empty lets Hermes work it out.")
            : String(localized: "Context Window is the most a chat can hold, in tokens.")
        return "\(discover) \(context)"
    }

    /// The default model's choices: saved, found by Test Connection, and the one chosen.
    private var choices: [String] {
        var all = draft.models
        if let test = shownTest, test.ok { for name in test.models where !all.contains(name) { all.append(name) } }
        if !draft.model.isEmpty, !all.contains(draft.model) { all.insert(draft.model, at: 0) }
        return all
    }

    // MARK: Actions

    private func runTest() {
        guard !testing else { return }
        testing = true
        test = nil
        // The keyboard steps aside so the result and the models found show.
        if !DeviceWord.isMac { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        let sent = draft
        Task {
            defer { testing = false }
            do {
                let answer = try await model.test(sent)
                test = answer
                draft.apply(answer)
                testedFor = testSignature   // after a resolved address replaced the typed root
                Haptics.play(answer.ok ? .success : .error)
            } catch {
                AppLog.note("settings", "custom provider test failed: \(type(of: error))")
                test = CustomProviderTest(ok: false, reachable: false, message: SettingsErrorText.save(error))
                testedFor = testSignature
                Haptics.play(.error)
            }
        }
    }

    private func save() {
        guard canSave else { return }
        saving = true
        failure = nil
        let sent = draft
        Task {
            defer { saving = false }
            do {
                try await model.save(sent)
                Haptics.play(.success)
                router.navigation?.popViewController(animated: true)
            } catch {
                AppLog.note("settings", "custom provider save failed: \(type(of: error))")
                failure = (error as? CustomProviderFailure)?.text ?? SettingsErrorText.save(error)
                Haptics.play(.error)
            }
        }
    }

    private func makeDefault(_ provider: CustomProvider) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                try await model.makeDefault(provider.id)
                Haptics.play(.success)
            } catch {
                AppLog.note("settings", "custom provider make default failed: \(type(of: error))")
                failure = (error as? CustomProviderFailure)?.text ?? SettingsErrorText.save(error)
                Haptics.play(.error)
            }
        }
    }

    private func askDelete(_ provider: CustomProvider) {
        CustomProviderPages.confirmDelete(provider, model: model, from: router.presenter, started: {
            busy = true
            failure = nil
        }) { problem in
            busy = false
            if let problem { failure = problem } else { router.navigation?.popViewController(animated: true) }
        }
    }
}

// MARK: - A labelled field

/// One field of the page: the label beside it on the iPhone (as Settings' own forms), the Mac form's label column and
/// field box on the Mac.
private struct ProviderFieldRow: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var secure = false
    var capitalize = false
    var provider: String?
    var symbol: String?
    let identifier: String

    var body: some View {
        if DeviceWord.isMac {
            MacFormRow(label: label) { field.inkBotMacFieldBox() }
        } else {
            LabeledContent {
                field.multilineTextAlignment(.trailing)
            } label: {
                HStack(spacing: dp(12)) {
                    if let provider {
                        ModelSettingsIcon(provider: provider)
                    } else if let symbol {
                        ModelSettingsIcon(symbol: symbol)
                    }
                    Text(label).foregroundStyle(Color.inkBotLabel)
                }
            }
            .inkBotRowPadding(4)
        }
    }

    @ViewBuilder private var field: some View {
        let prompt = DeviceWord.isMac ? MacField.prompt(placeholder) : Text(placeholder)
        Group {
            if secure {
                SecureField(label, text: $text, prompt: prompt)
            } else {
                TextField(label, text: $text, prompt: prompt)
            }
        }
        .textInputAutocapitalization(capitalize ? .words : .never)
        .autocorrectionDisabled()
        .keyboardType(keyboard)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Default Model

/// The provider's models to pick its default from, with a search once there are many and a field for one not listed.
struct CustomProviderModelChooser: View {
    let choices: [String]
    let current: String
    let pick: (String) -> Void
    @State private var query = ""
    @State private var typed = ""

    private var shown: [String] {
        query.isEmpty ? choices : choices.filter {
            $0.localizedCaseInsensitiveContains(query) || ModelNames.displayModelName($0).localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List { Group {
            if choices.count > 8 {
                Section {
                    TextField("Search Models", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .inkBotRowPadding(4)
                        .accessibilityIdentifier("custom-provider.models.search")
                }
            }
            if !choices.isEmpty {
                Section {
                    ForEach(shown, id: \.self) { name in
                        Button {
                            Haptics.play(.selection)
                            pick(name)
                        } label: {
                            HStack(alignment: DeviceWord.isMac ? .firstTextBaseline : .center, spacing: DeviceWord.isMac ? MacForm.radioGap : nil) {
                                InkBotRadioMark(selected: name == current)
                                VStack(alignment: .leading, spacing: dp(2)) {
                                    Text(ModelNames.displayModelName(name)).foregroundStyle(Color.inkBotLabel)
                                    if ModelNames.displayModelName(name) != name {
                                        Text(name).font(Font.inkBotDetail).foregroundStyle(Color.inkBotDetail)
                                    }
                                }
                                Spacer()
                                InkBotCheckMark(selected: name == current)
                            }
                            .inkBotRowPadding(4)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("custom-provider.models.\(name)")
                        .inkBotRadioRow()
                    }
                } footer: { InkBotSectionFooter {
                    if shown.isEmpty { Text("No model matches “\(query)”.") }
                } }
            }
            Section {
                TextField("Model name", text: $typed)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(useTyped)
                    .inkBotRowPadding(4)
                    .accessibilityIdentifier("custom-provider.models.typed")
                Button("Use This Model", action: useTyped)
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    .inkBotMacPushButton(leading: true)
                    .accessibilityIdentifier("custom-provider.models.use")
            } header: { InkBotSectionLabel {
                Text(choices.isEmpty ? String(localized: "Model") : String(localized: "Another Model"))
            } } footer: { InkBotSectionFooter {
                Text(choices.isEmpty ? String(localized: "Type the model’s name as the service spells it, or go back and use Test Connection to list its models.")
                     : String(localized: "Type the model’s name as the service spells it."))
            } }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .accessibilityIdentifier("custom-provider.models.page")
    }

    private func useTyped() {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        pick(name)
    }
}
