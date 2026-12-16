// Pure OpenClaw 2026.10.2 Themes RPC client (`themes.list`, `themes.get`, `themes.set`, `themes.import`).
// Sync is strictly opt-in (`isSyncEnabled` defaults to `false`) so InkBot never unexpectedly overwrites the owner's
// Control UI theme on other devices.

import Foundation

nonisolated struct OpenClawThemeDescriptor: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var source: String // "builtin" | "plugin" | "user"
    var description: String?
}

nonisolated struct OpenClawThemeCatalog: Equatable, Sendable {
    var currentId: String?
    var currentMode: String?
    var themes: [OpenClawThemeDescriptor]
    var readOnly: Bool

    /// A mutation returns the active selection in `current`. Its `theme` describes the saved
    /// theme, which can be different when importing without applying. Keep the rest of the list.
    init(response: JSONValue, updating previous: Self? = nil) {
        func descriptor(_ row: JSONValue) -> OpenClawThemeDescriptor? {
            guard let id = RosterText.trimmed(row["id"]) else { return nil }
            let source = RosterText.trimmed(row["source"])
                ?? (id.hasPrefix("user/") ? "user" : id.contains("/") ? "plugin" : "builtin")
            return OpenClawThemeDescriptor(
                id: id, name: RosterText.trimmed(row["name"] ?? row["label"]) ?? id,
                source: source, description: RosterText.trimmed(row["description"])
            )
        }
        let current = response["current"]
        currentId = RosterText.trimmed(current?["id"]) ?? previous?.currentId
        currentMode = RosterText.trimmed(current?["mode"]) ?? previous?.currentMode
        readOnly = RosterText.trimmed(current?["scope"]).map { $0 == "gateway" } ?? previous?.readOnly ?? false
        var seen = Set<String>()
        themes = response["themes"]?.array?.compactMap(descriptor).filter { seen.insert($0.id).inserted }
            ?? previous?.themes ?? []
        if let saved = response["theme"].flatMap(descriptor) {
            if previous == nil, currentId == nil { currentId = saved.id }
            if let index = themes.firstIndex(where: { $0.id == saved.id }) {
                themes[index] = saved
            } else {
                themes.append(saved)
            }
        }
    }

    var localSkin: Skin? {
        guard let currentId,
              !themes.contains(where: { $0.id == currentId && $0.source != "builtin" }),
              let id = OpenClawThemeSync.matchingLocalSkinId(forGatewayThemeId: currentId) else { return nil }
        return SkinCatalog.skin(id, on: .openClaw)
    }

    var currentName: String? {
        // An imported theme can exist only on the gateway. A mapped built-in is displayed
        // using the same localized name as the local palette picker.
        localSkin?.label ?? themes.first { $0.id == currentId }?.name ?? currentId
    }
}

nonisolated enum OpenClawThemeSync {
    static let enabledDefaultsKey = "InkBotOpenClawThemeSyncEnabled"

    static var isSyncEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledDefaultsKey) }
    }

    static func list(client: any GatewayClient, timeout: Duration = .seconds(15)) async throws -> OpenClawThemeCatalog {
        let res = try await client.openClawNativeRequest("themes.list", params: .object([:]), timeout: timeout)
        return OpenClawThemeCatalog(response: res)
    }

    static func get(client: any GatewayClient, id: String, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await client.openClawNativeRequest("themes.get", params: .object(["id": .string(id)]), timeout: timeout)
    }

    static func set(
        client: any GatewayClient,
        id: String? = nil,
        mode: String? = nil,
        accent: String? = nil,
        fontUi: String? = nil,
        fontChat: String? = nil,
        timeout: Duration = .seconds(15)
    ) async throws -> JSONValue {
        var params: [String: JSONValue] = [:]
        if let id, !id.isEmpty { params["id"] = .string(id) }
        if let mode, ["system", "light", "dark"].contains(mode) { params["mode"] = .string(mode) }
        var appearance: [String: JSONValue] = [:]
        if let accent { appearance["accent"] = accent.isEmpty ? .null : .string(accent) }
        if let fontUi { appearance["fontUi"] = fontUi.isEmpty ? .null : .string(fontUi) }
        if let fontChat { appearance["fontChat"] = fontChat.isEmpty ? .null : .string(fontChat) }
        if !appearance.isEmpty { params["appearance"] = .object(appearance) }
        return try await client.openClawNativeRequest("themes.set", params: .object(params), timeout: timeout)
    }

    static func importID(_ value: String) -> String? {
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return id.range(of: #"^[a-z0-9][a-z0-9_-]{0,63}$"#, options: .regularExpression) == nil ? nil : id
    }

    static func importTheme(
        client: any GatewayClient,
        localId: String,
        definition: JSONValue,
        apply: Bool = true,
        mode: String? = nil,
        timeout: Duration = .seconds(20)
    ) async throws -> JSONValue {
        guard let cleaned = importID(localId) else {
            throw RPCError(code: -32602, message: String(localized: "Use 1–64 letters or digits, with optional hyphens or underscores after the first character."), data: nil)
        }
        var params: [String: JSONValue] = [
            "id": .string(cleaned),
            "definition": definition,
            "apply": .bool(apply),
        ]
        // The gateway rejects a mode on a save-only import. Omit a mismatched mode on
        // one-palette imports so OpenClaw can choose the supported mode itself.
        if apply, let mode, mode == "system" || (["light", "dark"].contains(mode) && definition[mode]?.object != nil) {
            params["mode"] = .string(mode)
        }
        return try await client.openClawNativeRequest("themes.import", params: .object(params), timeout: timeout)
    }

    /// Wire names belong to the Control UI. Keep the mapping independent of the local skin
    /// catalog so a legacy preference can be resolved before the catalog finishes loading.
    /// The first match for a local theme is its preferred outbound ID. Additional names
    /// remain valid on older gateways without expanding the local picker.
    private static let builtIns: [(wire: String, local: String)] = [
        ("claw", "ios"), ("knot", "notion"), ("tide", "github"), ("beacon", "codex"),
        ("absolutely", "claude"), ("phosphor", "vscode"), ("miami", "deepseek"), ("manuscript", "paper"),
        ("dash", "paper"), ("rose", "claude"), ("crt", "vscode"),
    ]

    /// Only a known built-in can be sent by the local picker. Older clients also pass
    /// the prefixed storage ID directly, which must preserve its original wire name.
    static func gatewayThemeId(fromLocalSkinId skinId: String) -> String? {
        if skinId.hasPrefix("oc-") {
            let wire = String(skinId.dropFirst(3))
            return builtIns.first { $0.wire == wire }?.wire
        }
        return builtIns.first { $0.local == skinId }?.wire
    }

    /// A profile change can also be a language, sound or notification preference.
    static func affectsTheme(_ event: OpenClawServerEvent) -> Bool {
        guard let keys = event.payload["keys"]?.array else { return true }
        return keys.compactMap(\.string).contains {
            $0 == "ui.theme" || $0 == "ui.themeMode" || $0.hasPrefix("ui.themeDefinition.")
        }
    }

    /// Accept the built-in ID, its older prefixed spelling, or its display name.
    /// A plugin or user theme with the same trailing name stays gateway-only.
    static func matchingLocalSkinId(forGatewayThemeId gatewayId: String) -> String? {
        let id = gatewayId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let bare = id.hasPrefix("oc-") ? String(id.dropFirst(3)) : id
        let wire = bare == "rosé" ? "rose" : bare
        return builtIns.first { $0.wire == wire }?.local
    }
}
