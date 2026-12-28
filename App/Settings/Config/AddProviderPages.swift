// [provider-add] Owner 2026-11-04: "i need to be able to more easily add them adn i need to remove them" (Settings ›
// Providers). Add Provider: one page that lists what can be added, opened from the Providers page's +, Your Providers'
// Add Provider… row, and the model list's Add Provider… (iPhone sheet and Mac pop-over). A pick opens the page that
// adds it, in the chooser's place, so saving lands back on Providers:
//   - Popular / On Your Network: presets (`ProviderPreset`) that fill in a new Your Providers entry's name and address,
//     or open Hermes' own key when the gateway has one for that service (OpenRouter, DeepSeek, Fireworks);
//   - Other: the empty Your Providers form, for any OpenAI-compatible service;
//   - Built Into Hermes: every provider the gateway lists a key for (the API Keys cards), opening that key's page.
// Removing is on the Providers page itself: swipe a row, or touch and hold / Control-click it.

import SwiftUI
import UIKit

struct AddProviderChooser: View {
    let model: ProvidersModel
    let router: SettingsRouter
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    private var env: EnvKeysModel { model.env }
    private var custom: CustomProvidersModel { model.custom }
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ name: String) -> Bool { search.isEmpty || name.localizedStandardContains(search) }

    var body: some View {
        let vars = env.vars
        let mine = custom.providers
        let popular = ProviderPreset.online.filter { matches($0.name) }
        let local = ProviderPreset.local.filter { matches($0.name) }
        let builtIns = ProviderAdding.builtIns(vars).filter { matches($0.name) || matches($0.detail ?? "") }
        let signIns = model.accounts.filter { $0.isPKCE && !$0.isSavedModelCompletion && !$0.connected && matches($0.name) }
        let other = String(localized: "Custom Provider")
        let showCustom = matches(other) || matches(String(localized: "Use an OpenAI-compatible address"))
        InkBotSettingsList {
            Section {
                HStack(spacing: dp(SettingsListMetrics.iconGap)) {
                    ModelSettingsIcon(symbol: "magnifyingglass")
                    TextField("Search Providers", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("add-provider.search")
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.inkBotLabel2)
                                .frame(minWidth: dp(44), minHeight: DeviceWord.isMac && !typeSize.isAccessibilitySize ? MacForm.controlHeight : dp(44))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear")
                    }
                }
            }
            if !popular.isEmpty {
                Section {
                    ForEach(popular) { presetRow($0, vars: vars, mine: mine) }
                } header: { ModelDirectoryHeader(title: String(localized: "Popular")) }
            }
            if !signIns.isEmpty {
                Section {
                    ForEach(signIns) { account in
                        ModelSettingsRow(title: account.name, provider: account.id, value: String(localized: "Sign In")) {
                            ProviderAdd.openSignIn(account, model: model, router: router)
                        }
                        .accessibilityIdentifier("add-provider.sign-in.\(account.id)")
                    }
                } header: { ModelDirectoryHeader(title: String(localized: "settings.add-provider.sign-in-group", defaultValue: "Account Sign-In")) }
            }
            if !local.isEmpty {
                Section {
                    ForEach(local) { presetRow($0, vars: vars, mine: mine) }
                } header: { ModelDirectoryHeader(title: String(localized: "On Your Network")) }
            }
            if showCustom {
                Section {
                    ModelSettingsRow(title: other, symbol: "server.rack") {
                        ProviderAdd.open(.custom(CustomProviderDraft()), title: other, env: env, custom: custom, router: router)
                    }
                    .accessibilityHint("Any OpenAI-compatible address")
                    .accessibilityIdentifier("add-provider.other")
                }
            }
            if let error = env.loadError, !env.loaded {
                LoadFailureSection(title: String(localized: "Couldn’t Load Hermes’s Providers"), text: error) { Task { await env.load() } }
            } else if !env.loaded {
                LoadingSection()
            } else if !builtIns.isEmpty {
                Section {
                    ForEach(builtIns) { choice in
                        let slug = ProviderList.slug(forKeys: [choice.key], catalog: model.catalog.raw)
                        ModelSettingsRow(title: choice.name, provider: slug, value: choice.key.isSet ? String(localized: "Added") : nil) {
                            ProviderAdd.open(.key(choice.key), title: choice.name, env: env, custom: custom, router: router)
                        }
                        .accessibilityHint(choice.detail ?? String(localized: "API Key"))
                        .accessibilityIdentifier("add-provider.builtin.\(choice.key.key)")
                    }
                } header: { ModelDirectoryHeader(title: String(localized: "Built Into Hermes")) }
            }
            if let error = model.accountsError, !model.accountsLoaded {
                LoadFailureSection(title: String(localized: "Couldn’t Load Your Sign-Ins"), text: error) { Task { await model.loadAccounts() } }
            }
            if let error = custom.loadError, !custom.loaded {
                LoadFailureSection(title: String(localized: "Couldn’t Load Providers"), text: SettingsPageErrorWords.map(error)) {
                    Task { await custom.load() }
                }
            }
            if !search.isEmpty, popular.isEmpty, local.isEmpty, !showCustom, builtIns.isEmpty, signIns.isEmpty,
               env.loaded, model.accountsLoaded {
                Section {
                    InkBotEmptyStateView(symbol: "magnifyingglass", title: String(localized: "No Results"),
                                     text: String(localized: "No providers match “\(search)”."), placement: .row) {
                        Button("Clear Search") { query = "" }
                            .inkBotBorderedButtonStyle()
                            .accessibilityIdentifier("add-provider.clear-search")
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            // A push can cancel the parent page's reads. Only request the missing parts, independently.
            for attempt in 0..<2 where !env.loaded || !custom.loaded || !model.accountsLoaded {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                async let keys: Void = env.loaded ? () : env.load()
                async let endpoints: Void = custom.loaded ? () : custom.load()
                async let accounts: Void = model.accountsLoaded ? () : model.loadAccounts()
                _ = await (keys, endpoints, accounts)
            }
        }
        .accessibilityIdentifier("add-provider.page")
    }

    private func presetRow(_ preset: ProviderPreset, vars: [EnvVarInfo], mine: [CustomProvider]) -> some View {
        let added = ProviderAdding.isAdded(preset, vars: vars, custom: mine)
        return ModelSettingsRow(title: preset.name, provider: preset.id, value: added ? String(localized: "Added") : nil) {
            let route = ProviderAdding.route(preset, vars: env.vars)
            let matches = custom.providers.filter { ProviderAdding.matches(preset, endpoint: $0) }
            if case .custom = route, added, matches.count == 1, let existing = matches.first {
                ProviderAdd.open(.custom(CustomProviderDraft(existing)), title: existing.name, env: env, custom: custom, router: router)
            } else {
                ProviderAdd.open(route, title: preset.name, env: env, custom: custom, router: router)
            }
        }
        .disabled(!env.loaded && env.loadError == nil && preset.envKey != nil)
        .accessibilityHint(preset.detail)
        .accessibilityIdentifier("add-provider.preset.\(preset.id)")
    }

    private func sentence(_ text: String) -> String { text.hasSuffix("。") ? text : DeviceWord.isMac ? ConfigUnits.sentence(text) : text + "." }
}

private extension ProviderAddRoute {
    /// What the log says (never a key's value).
    var logWord: String {
        switch self {
        case .key(let info): "key \(info.key)"
        case .custom(let draft): draft.name.isEmpty ? "other" : "preset"
        }
    }
}

@MainActor enum ProviderAdd {
    static let title = String(localized: "Add Provider")

    /// The chooser, pushed over the Providers page.
    static func openChooser(model: ProvidersModel, router: SettingsRouter) {
        guard !model.readOnly, !(router.navigation?.topViewController is SettingsPageController<AddProviderChooser>) else { return }
        router.push(title, AddProviderChooser(model: model, router: router))
    }

    /// Recommended providers and the full directory open the same form.
    static func open(_ route: ProviderAddRoute, title: String, env: EnvKeysModel, custom: CustomProvidersModel, router: SettingsRouter) {
        guard !env.readOnly, !custom.readOnly else { return }
        AppLog.note("settings", "add provider: \(route.logWord)")
        let page: UIViewController
        switch route {
        case .key(let info):
            let label = EnvKeys.title(info) == info.key ? title : EnvKeys.title(info)
            page = SettingsPageController(title: title, EnvKeyEditor(key: info.key, label: label, model: env))
        case .custom(let draft):
            page = SettingsPageController(title: title, CustomProviderEditor(model: custom, router: router, original: draft))
        }
        ProviderAdd.replaceChooser(with: page, router: router)
    }

    static func openSignIn(_ account: OAuthProviderRow, model: ProvidersModel, router: SettingsRouter) {
        guard !model.readOnly, account.isPKCE, !account.isSavedModelCompletion, !account.connected,
              let api = model.api, let host = FailureAlert.topmost(router.presenter) else { return }
        let sheet = OAuthPKCESignInSheet.make(account: account, api: api) {
            if router.navigation?.topViewController is SettingsPageController<AddProviderChooser> {
                router.navigation?.popViewController(animated: true)
            } else {
                Task { await model.refreshPoolsAndCatalog() }
            }
        }
        host.present(sheet, animated: true)
    }

    static func replaceChooser(with page: UIViewController, router: SettingsRouter) {
        guard let navigation = router.navigation else { return }
        page.navigationItem.largeTitleDisplayMode = .never
        var stack = navigation.viewControllers
        if stack.last is SettingsPageController<AddProviderChooser> { stack.removeLast() }
        navigation.setViewControllers(stack + [page], animated: true)
    }

    /// The model list's Add Provider…: Settings › Providers with the chooser open over it. The Settings window on the
    /// Mac, a sheet over the chat on the iPhone.
    static func openFromChat(from presenter: UIViewController) {
        AppLog.note("settings", "add provider: from the model list")
        #if targetEnvironment(macCatalyst)
        if MacSettingsWindow.open(section: .providers, rootOverride: { router in
            SettingsPageController(title: String(localized: "Providers"), ProvidersPageView(router: router, startAdding: true))
        }) { return }
        #endif
        guard let services = MainTabController.current?.services else { return }
        var top = presenter
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        SettingsScreens.presentDestination(from: top, services: services) { navigation in
            guard let root = navigation.viewControllers.first as? SettingsRootController else { return }
            let router = root.router
            guard UIDevice.current.userInterfaceIdiom == .phone else {
                router.push(String(localized: "Providers"), ProvidersPageView(router: router, startAdding: true))
                return
            }
            // Build both screens against one model before showing the sheet.
            let model = ProvidersModel(router: router)
            let list = SettingsPageController(title: String(localized: "Providers"), ProvidersPageView(router: router, model: model))
            guard !model.readOnly else { router.push(list); return }
            let chooser = SettingsPageController(title: title, AddProviderChooser(model: model, router: router))
            router.push([list, chooser])
        }
    }
}
