// Gateway protocol adapter retained for compatibility tests. Local appearance never follows a gateway.

import SwiftUI

@MainActor @Observable
final class OpenClawThemeSyncViewModel {
    private let gateway: () -> (any GatewayClient)?
    private let readOnly: Bool
    private let apply: (String, AppearanceSetting?) -> Void
    @ObservationIgnored private var session = 0
    @ObservationIgnored private weak var catalogClient: (any GatewayClient)?
    private var gatewayID: ObjectIdentifier?

    var syncEnabled: Bool {
        didSet { OpenClawThemeSync.isSyncEnabled = syncEnabled }
    }
    private(set) var catalog: OpenClawThemeCatalog?
    private(set) var busy = false
    private(set) var unavailable = false
    private(set) var errorMessage: String? {
        didSet { InkBotAnnounce.say(errorMessage, priority: .high, coalesce: true) }
    }
    private(set) var noticeMessage: String? {
        didSet { InkBotAnnounce.say(noticeMessage, coalesce: true) }
    }

    var showingImport = false
    var importId = ""
    var importJson = ""
    var importApply = true
    var importError: String? {
        didSet { InkBotAnnounce.say(importError, priority: .high, coalesce: true) }
    }

    init(gateway: @escaping () -> (any GatewayClient)?, readOnly: Bool = false, follow: Bool = false,
         apply: @escaping (String, AppearanceSetting?) -> Void) {
        self.gateway = gateway
        self.gatewayID = gateway().map { ObjectIdentifier($0) }
        self.readOnly = readOnly
        self.syncEnabled = follow
        self.apply = apply
    }

    // All Gateways Together can show an OpenClaw account while keeping the Hermes appearance.
    private var client: (any GatewayClient)? {
        guard ThemeTable.current.state.side == .openClaw, let client = gateway(), client.account.isOpenClaw else { return nil }
        return client
    }

    var connectionID: ObjectIdentifier? { ThemeTable.current.state.side == .openClaw ? gatewayID : nil }

    private func canWrite(_ method: String) -> Bool {
        guard !readOnly, let catalog, !catalog.readOnly, let client, client === catalogClient else { return false }
        guard let info = client.openClawHandshakeInfo else { return true }
        return info.supportsMethod(method) && info.hasScope("operator.write", method: method)
    }

    var canSave: Bool { canWrite("themes.set") }
    var canImport: Bool { canWrite("themes.import") }

    /// The page owns this task. Register before the first read to avoid missing an update
    /// while it is in flight, and ignore unrelated preferences such as notification settings.
    func observe() async {
        session &+= 1
        let page = session
        busy = false
        unavailable = false
        catalog = nil
        errorMessage = nil
        noticeMessage = nil
        if client !== catalogClient {
            showingImport = false
            importId = ""
            importJson = ""
            importError = nil
        }
        catalogClient = nil
        guard let client else { return }
        guard client.openClawHandshakeInfo?.supportsMethod("themes.list") != false else {
            unavailable = true
            return
        }
        let events = (client as? any OpenClawNativeRPC)?.openClawEvents(matching: ["users.prefs.changed"])
        await perform(syncEnabled ? .follow : .refresh)
        guard let events, !unavailable else { return }
        for await event in events {
            guard session == page, !Task.isCancelled, client === self.client else { break }
            guard syncEnabled, OpenClawThemeSync.affectsTheme(event) else { continue }
            // A preference update can arrive during a manual request. Wait for the request to
            // settle so we compare against the acknowledged selection and never drop the update.
            if busy {
                for await updating in Observations({ self.busy }) {
                    if !updating { break }
                }
                guard session == page, !Task.isCancelled, client === self.client else { break }
                guard syncEnabled else { continue }
            }
            await perform(.change)
        }
        if session == page { session &+= 1 }
    }

    enum Action: Equatable {
        case refresh, follow, change, pull, push, select(OpenClawThemeDescriptor), importTheme
    }

    /// All operations share a single in-flight gate. Apply only the reply to this request,
    /// and only if the same OpenClaw account and local selection are still in use.
    func perform(_ action: Action) async {
        guard let client, !busy, !Task.isCancelled else { return }
        let page = session
        let skinID = ThemeTable.current.state.skinID
        let mode = AppearanceSetting.current
        func isCurrent() -> Bool { session == page && client === self.client && !Task.isCancelled }

        busy = true
        errorMessage = nil
        if action != .change { noticeMessage = nil }
        defer { if session == page { busy = false } }
        do {
            switch action {
            case .refresh, .follow, .change, .pull:
                let fresh = try await OpenClawThemeSync.list(client: client)
                guard isCurrent() else { return }
                let previous = catalog
                catalogClient = client
                catalog = fresh
                guard action != .refresh, action == .pull || syncEnabled else { return }
                // Events also arrive for our own writes and save-only imports. Merely updating
                // the catalog must not overwrite a newer local pick with an unchanged selection.
                if action == .change, previous?.currentId == fresh.currentId,
                   previous?.currentMode == fresh.currentMode { return }
                applySelection(fresh, replacing: skinID, mode: mode, manual: action == .pull)

            case .push, .select:
                guard canSave else { return }
                let response: JSONValue
                if case .select(let item) = action {
                    guard catalog?.themes.contains(item) == true else { return }
                    response = try await OpenClawThemeSync.set(client: client, id: item.id)
                } else {
                    guard let id = OpenClawThemeSync.gatewayThemeId(fromLocalSkinId: skinID) else { return }
                    response = try await OpenClawThemeSync.set(client: client, id: id, mode: mode.rawValue)
                }
                guard isCurrent() else { return }
                catalog = OpenClawThemeCatalog(response: response, updating: catalog)
                noticeMessage = String(localized: "Saved the theme to the OpenClaw Control UI.")

            case .importTheme:
                guard canImport else { return }
                importError = nil
                guard let definition = try? JSONValue.parseFast(Data(importJson.utf8)),
                      RosterText.nonBlank(definition["name"]?.string) != nil,
                      RosterText.nonBlank(definition["description"]?.string) != nil,
                      definition["light"]?.object != nil || definition["dark"]?.object != nil else {
                    importError = String(localized: "Paste a JSON object with a name, description and at least one light or dark palette.")
                    return
                }
                let response = try await OpenClawThemeSync.importTheme(
                    client: client, localId: importId, definition: definition, apply: importApply, mode: mode.rawValue
                )
                guard isCurrent() else { return }
                catalog = OpenClawThemeCatalog(response: response, updating: catalog)
                showingImport = false
                importId = ""
                importJson = ""
                noticeMessage = importApply ? String(localized: "Imported and selected the theme in the Control UI.") : String(localized: "Imported the theme into the Control UI.")
            }
        } catch {
            guard isCurrent() else { return }
            if case .importTheme = action {
                importError = OpenClawErrors.message(for: error)
            } else if OpenClawErrors.isUnknownMethod(error), catalog == nil {
                unavailable = true
            } else {
                errorMessage = OpenClawErrors.message(for: error)
            }
        }
    }

    private func applySelection(_ fresh: OpenClawThemeCatalog, replacing skinID: String, mode: AppearanceSetting, manual: Bool) {
        guard let skin = fresh.localSkin else {
            noticeMessage = fresh.currentId == nil
                ? String(localized: "The gateway didn’t return a theme.")
                : String(localized: "This theme is available only in the Control UI. InkBot kept its current theme.")
            return
        }
        guard skinID == ThemeTable.current.state.skinID, mode == AppearanceSetting.current else { return }
        apply(skin.id, fresh.currentMode.flatMap(AppearanceSetting.init(rawValue:)))
        if manual { InkBotAnnounce.say(String(localized: "Applied \(skin.label) in InkBot.")) }
    }
}
