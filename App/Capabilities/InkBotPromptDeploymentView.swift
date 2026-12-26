import SwiftUI

nonisolated enum InkBotTemplateChoice: String, Hashable {
    case keep, apply, replace, restore
}

nonisolated struct InkBotPromptSnapshot: Decodable {
    let id, profile, current, proposed, digest, detail: String
    let canApply, canRestore: Bool
    let title, restoreContent, message, location: String?
    let managed, canReplace: Bool?
    let replacement: String?
    let memoryEntries: [String]?
    let memoryTemplate: String?
    let memoryLimit: Int?

    var isMemory: Bool {
        id == "MEMORY.md" || id == "INBOX.md" || id.hasPrefix("memory/")
    }

    func target(_ choice: InkBotTemplateChoice, text: String = "", index: Int = -1) -> String? {
        guard !digest.isEmpty else { return nil }
        if isMemory {
            let separator = "\n§\n"
            guard var entries = memoryEntries, entries.joined(separator: separator) == current else { return nil }
            if choice == .restore { return canRestore ? restoreContent : nil }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.contains("§"),
                  value != memoryTemplate?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            if choice == .apply && canApply {
                entries.append(value)
            } else if choice == .replace && canReplace == true && entries.indices.contains(index) {
                entries[index] = value
            } else { return nil }
            let result = entries.joined(separator: separator)
            guard result != current, result.unicodeScalars.count <= (memoryLimit ?? Int.max) else { return nil }
            return result
        }
        switch choice {
        case .keep: return nil
        case .apply: return canApply ? proposed : nil
        case .replace: return canReplace == true ? replacement : nil
        case .restore: return canRestore ? restoreContent : nil
        }
    }

    func request(_ choice: InkBotTemplateChoice, memoryConfirmed: Bool, text: String = "", index: Int = -1) -> JSONValue? {
        guard target(choice, text: text, index: index) != nil else { return nil }
        var fields: [String: JSONValue] = ["id": .string(id), "profile": .string(profile),
            "digest": .string(digest), "action": .string(choice.rawValue), "confirmed": .bool(true)]
        if isMemory && choice != .restore {
            fields["memoryText"] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines))
            if choice == .replace { fields["entryIndex"] = .number(Double(index)) }
        }
        if isMemory && (choice == .replace || choice == .restore) {
            guard memoryConfirmed else { return nil }
            fields["confirmMemory"] = .bool(true)
        }
        return .object(fields)
    }

    var initialChoice: InkBotTemplateChoice {
        if isMemory { return memoryEntries != nil ? .apply : .keep }
        if canApply && current.isEmpty { return .apply }
        return .keep
    }

    // A bounded line comparison. The full documents remain visible even for large profiles.
    func changes(to target: String) -> String {
        if current == target { return String(localized: "Content is identical") }
        let old = current.components(separatedBy: "\n")
        let next = target.components(separatedBy: "\n")
        guard old.count + next.count < 2500, current.utf8.count + target.utf8.count < 250_000 else {
            return String(localized: "The content is long; switch to the current and target full text to compare item by item.")
        }
        let diff = next.difference(from: old)
        return diff.map { change in
            switch change {
            case let .remove(index, line, _): return "− \(index + 1)  \(line)"
            case let .insert(index, line, _): return "+ \(index + 1)  \(line)"
            }
        }.joined(separator: "\n")
    }
}

@MainActor struct InkBotPromptDeploymentView: View {
    let services: any AppServices
    let profile: String
    let templateID: String
    let title: String
    private let onResult: (String, Bool) -> Void
    private let account: String?
    private let clientID: ObjectIdentifier?
    private let path = AppPagesPath.deploymentPrompt
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var snapshot: InkBotPromptSnapshot?
    @State private var progress = ""
    @State private var notice = ""
    @State private var page = 0
    @State private var choice = InkBotTemplateChoice.keep
    @State private var drafts: [String: String] = [:]
    @State private var discard = false
    @State private var referenceID = "MEMORY.md"
    @State private var references: [String: String] = [:]
    @State private var referenceError = ""
    private var originalEntry: String? {
        guard choice == .replace, let entries = snapshot?.memoryEntries,
              entries.indices.contains(entryIndex) else { return nil }
        return entries[entryIndex]
    }
    private var draftKey: String { originalEntry.map { "edit:" + $0 } ?? "add" }
    private var memoryText: String { drafts[draftKey] ?? originalEntry ?? "" }
    private var draftBinding: Binding<String> {
        let key = draftKey
        let original = originalEntry ?? ""
        return Binding(get: { drafts[key] ?? original }, set: { drafts[key] = $0 == original ? nil : $0 })
    }
    @State private var entryIndex = -1

    private var buttonTitle: String {
        if snapshot?.isMemory == true {
            return choice == .replace ? String(localized: "Edit this memory") : choice == .restore ? String(localized: "Restore memory backup") : String(localized: "Add memory")
        }
        return switch choice {
        case .keep: String(localized: "Keep mine")
        case .apply: String(localized: "Back up & merge")
        case .replace: String(localized: "Back up & overwrite")
        case .restore: String(localized: "Restore last backup")
        }
    }

    private var memoryTrimmed: String { memoryText.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Adding a memory that already exists, or editing one to its own text, writes nothing: keep the action off.
    private var memoryDuplicate: Bool {
        guard choice == .apply, let entries = snapshot?.memoryEntries, !entries.isEmpty, !memoryTrimmed.isEmpty else { return false }
        return entries.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == memoryTrimmed }
    }

    private var memoryUnchanged: Bool {
        guard choice == .replace, let entries = snapshot?.memoryEntries, entries.indices.contains(entryIndex) else { return false }
        return memoryTrimmed == entries[entryIndex].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A prompt choice whose target equals the current text changes nothing.
    private var templateUnchanged: Bool {
        guard let item = snapshot, !item.isMemory, choice != .keep, let target = item.target(choice) else { return false }
        return target == item.current
    }

    private var noChangeHint: String? {
        if memoryDuplicate { return String(localized: "This memory already exists; no need to add it again.") }
        if memoryUnchanged { return String(localized: "Nothing changed; no need to save.") }
        if templateUnchanged { return String(localized: "Content already matches; nothing to write.") }
        return nil
    }

    @State private var confirming = false

    init(services: any AppServices, profile: String, templateID: String, title: String,
         onResult: @escaping (String, Bool) -> Void = { _, _ in }) {
        self.onResult = onResult
        self.services = services
        self.profile = profile
        self.templateID = templateID
        self.title = title
        account = services.account?.id
        let store = (services as? SettingsServices)?.capabilities as? CapabilitiesStore
        clientID = store.map { ObjectIdentifier($0.client) }
    }

    private var active: CapabilitiesStore? {
        guard let account, services.account?.id == account, services.connection == .ready,
              services.bots.contains(where: { $0.id == profile && !$0.hidden }),
              let store = (services as? SettingsServices)?.capabilities as? CapabilitiesStore,
              ObjectIdentifier(store.client) == clientID, store.client.account.id == account else { return nil }
        return store
    }
    private var writable: Bool {
        active?.readOnlyGateway == false && (services as? AppModel)?.isReadOnlyGateway != true &&
            !AddOnUpdate.shared.busy && !working
    }
    private var working: Bool { !progress.isEmpty }
    private var agent: String { services.bots.first { $0.id == profile }?.name ?? profile }
    private var query: [URLQueryItem] {
        [.init(name: "profile", value: profile),
         .init(name: "locale", value: InkBotPluginNames.localeParameter)]
    }

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    LabeledContent("Agent", value: agent)
                    LabeledContent("Location", value: snapshot?.location ?? templateID)
                    if working { HStack { ProgressView(); Text(progress) } }
                    if !notice.isEmpty { Text(notice).font(Font.inkBot(.subheadline)).textSelection(.enabled) }
                    if let item = snapshot {
                        if item.managed == true {
                            Label("Current file verified", systemImage: "checkmark.circle")
                        }
                        Text(item.detail).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    Button { Task { await read() } } label: {
                        Label("Read again", systemImage: "arrow.clockwise")
                    }.disabled(working)
                } footer: {
                    Text("After writing, the target file is read back. Verify the effect in a new session; existing chats may keep using the old rules.")
                }
                if let item = snapshot, !item.digest.isEmpty {
                    if item.isMemory {
                        memoryOptions(item)
                    } else {
                        options(item)
                    }
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotSettingsSpacing()
            .inkBotGroupedPage()
            .listStyle(.insetGrouped)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        if drafts.isEmpty { dismiss() } else { discard = true }
                    }.disabled(working)
                    .confirmationDialog("Discard the unsaved memory draft?", isPresented: $discard, titleVisibility: .visible) {
                        Button("Discard draft", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let item = snapshot, !item.digest.isEmpty, !item.isMemory || item.memoryEntries != nil {
                    Button {
                        if choice == .keep { dismiss() } else { confirming = true }
                    } label: {
                        Text(buttonTitle).frame(maxWidth: .infinity)
                    }.inkBotProminentButtonStyle().controlSize(.large)
                        .padding().background(.bar)
                        .disabled(working || noChangeHint != nil || (choice != .keep && (!writable || item.target(choice, text: memoryText, index: entryIndex) == nil)))
                        .accessibilityIdentifier("inkbot.template.submit")
                }
            }
            .alert("Confirm \(buttonTitle)?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button(buttonTitle, role: choice == .apply ? nil : .destructive) { Task { await save(confirmed: true) } }
            } message: {
                Text("\(services.account?.label ?? "") · \(agent)\n\(snapshot?.location ?? templateID)\nOnly the content previewed this time is handled. If the profile or file changed, it stops.")
            }
        }
        .interactiveDismissDisabled(working || !drafts.isEmpty)
        .task { await read() }
        .onChange(of: phase) { _, newValue in
            if newValue == .background { confirming = false; snapshot = nil; entryIndex = -1 }
            if newValue == .active && snapshot == nil && !working { Task { await read() } }
        }
    }

    @ViewBuilder private func memoryOptions(_ item: InkBotPromptSnapshot) -> some View {
        if let entries = item.memoryEntries {
            let options: [(title: String, value: InkBotTemplateChoice)] = [(String(localized: "Add"), .apply)]
                + (!entries.isEmpty && item.canReplace == true ? [(String(localized: "Edit one"), .replace)] : [])
                + (item.canRestore ? [(String(localized: "Restore"), .restore)] : [])
            Section {
                InkBotSegmentedPicker("Action", options: options, selection: $choice)
                if choice == .restore {
                    Text("Restores the current memory to before the last save; check the changes below first.")
                    Text(verbatim: item.changes(to: item.restoreContent ?? "")).font(Font.inkBotMono(.footnote))
                } else {
                    if choice == .replace {
                        Picker("Choose a memory", selection: $entryIndex) {
                            Text("Please choose").tag(-1)
                            ForEach(entries.indices, id: \.self) { index in
                                Text(verbatim: entries[index]).lineLimit(2).tag(index)
                            }
                        }
                    }
                    if choice == .apply || entries.indices.contains(entryIndex) {
                        TextField("Enter real information for the agent to remember", text: draftBinding, axis: .vertical)
                            .lineLimit(3...10)
                        if let limit = item.memoryLimit {
                            let used = item.current.unicodeScalars.count + memoryText.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
                            let total = used + (choice == .replace ? -entries[entryIndex].unicodeScalars.count : entries.isEmpty ? 0 : 3)
                            Text("\(total) / \(limit) characters").font(Font.inkBot(.footnote)).monospacedDigit().foregroundStyle(total > limit ? Color.inkBotRed : Color.inkBotLabel2)
                        }
                        if let hint = noChangeHint {
                            Text(hint).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }.disabled(working).privacySensitive()
            Section {
                DisclosureGroup("Existing memories (\(entries.count))") {
                    ForEach(entries.indices, id: \.self) { index in Text(verbatim: entries[index]) }
                }
                DisclosureGroup("Reference templates · never written automatically") {
                    Picker("Template", selection: $referenceID) {
                        Text("Memory index").tag("MEMORY.md")
                        Text("Inbox notes").tag("INBOX.md")
                        Text("People index").tag("memory/people/INDEX.md")
                        Text("Person record").tag("memory/people/_template.md")
                        Text("Work scenes").tag("memory/scenes/work.md")
                    }
                    if let template = references[referenceID] {
                        Text(verbatim: template).font(Font.inkBot(.footnote)).textSelection(.enabled)
                    } else if !referenceError.isEmpty {
                        Button("Read failed; tap to retry") { Task { await loadReference(referenceID) } }
                    } else { ProgressView() }
                }.task(id: referenceID) { await loadReference(referenceID) }
            }.privacySensitive()
        } else {
            Text("Update Mobile Link first; this version does not support native memory editing.")
        }
    }

    private func loadReference(_ key: String) async {
        referenceError = ""
        guard references[key] == nil, let store = active else { return }
        struct Reference: Decodable { let content: String }
        do {
            let data = try await PagesREST.send(store.client, "GET", AppPagesPath.deployment,
                query: query + [.init(name: "preview", value: key)], timeout: 30)
            guard !Task.isCancelled, active === store else { return }
            references[key] = try JSONDecoder().decode(Reference.self, from: data).content
        } catch {
            if !Task.isCancelled, key == referenceID { referenceError = PagesREST.reason(error) }
        }
    }

    @ViewBuilder private func options(_ item: InkBotPromptSnapshot) -> some View {
        Section {
            Picker("How to handle", selection: $choice) {
                Text("Keep mine").tag(InkBotTemplateChoice.keep)
                if item.target(.apply) != nil { Text("Merge the new version").tag(InkBotTemplateChoice.apply) }
                if item.target(.replace) != nil { Text("Overwrite with the new version").tag(InkBotTemplateChoice.replace) }
                if item.target(.restore) != nil { Text("Restore backup").tag(InkBotTemplateChoice.restore) }
            }
            .disabled(working)
            .onChange(of: choice) { _, _ in
                page = 0
            }
            .accessibilityIdentifier("inkbot.template.choice")
            switch choice {
            case .keep:
                Text("The current content will not change. Compare with the new version below.")
            case .apply:
                Text("Keeps your content and merges the template rules. Check for duplicates or conflicts.")
            case .replace:
                Text("The new version will replace everything here, including your custom changes.").foregroundStyle(Color.inkBotRed)
            case .restore:
                Text("Restores this item to before the last write. Content that did not exist before will be removed.")
            }
            if let hint = noChangeHint {
                Text(hint).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
        }
        Section {
            InkBotSegmentedPicker("View", options: [(String(localized: "Changes"), 0), (String(localized: "Current in full"), 1),
                                                 (choice == .restore ? String(localized: "Backup in full") : choice == .keep ? String(localized: "New version in full") : String(localized: "Target in full"), 2)],
                              selection: $page)
            let target = item.target(choice) ?? item.replacement ?? item.proposed
            let content = page == 0 ? item.changes(to: target) : page == 1 ? item.current : target
            Text(verbatim: content.isEmpty ? String(localized: "There is no content here") : content)
                .font(page == 0 ? Font.inkBotMono(.footnote) : Font.inkBot(.body))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .privacySensitive()
        } header: { Text(page == 0 ? String(localized: "− original line  /  + target line") : String(localized: "Full content")) }
    }

    private func fetch(_ store: CapabilitiesStore) async throws -> InkBotPromptSnapshot {
        let data = try await PagesREST.send(store.client, "GET", path,
            query: query + [.init(name: "template", value: templateID)], timeout: 30)
        let item = try JSONDecoder().decode(InkBotPromptSnapshot.self, from: data)
        guard item.profile == profile, item.id == templateID, active === store,
              (!item.digest.isEmpty || (!item.canApply && !item.canRestore && item.canReplace != true)) else { throw URLError(.badServerResponse) }
        return item
    }

    private func read() async {
        guard !working else { return }
        snapshot = nil; entryIndex = -1; page = 0; notice = ""
        guard let store = active else { notice = String(localized: "The connection or profile changed; please reopen."); return }
        progress = String(localized: "Checking the current profile and template")
        defer { progress = "" }
        do {
            let item = try await fetch(store)
            guard phase != .background else { return }
            if item.isMemory { references[item.id] = item.memoryTemplate }
            choice = item.initialChoice
            snapshot = item
        }
        catch { notice = PagesREST.reason(error) }
    }

    private func save(confirmed: Bool) async {
        guard writable, let store = active, let before = snapshot,
              let target = before.target(choice, text: memoryText, index: entryIndex),
              let body = before.request(choice, memoryConfirmed: confirmed, text: memoryText, index: entryIndex) else {
            notice = String(localized: "Cannot write right now; check the profile and permissions again."); return
        }
        let savedDraft = draftKey
        let action = choice.rawValue
        let operation = before.isMemory ? buttonTitle : choice == .restore ? String(localized: "Restore template") : (choice == .replace ? String(localized: "Overwrite template") : String(localized: "Merge template"))
        progress = String(localized: "Verifying and saving"); notice = ""
        defer { progress = "" }
        do {
            let data = try await PagesREST.send(store.client, "POST", path, query: query, json: body, timeout: 60)
            let response = try JSONDecoder().decode(InkBotPromptSnapshot.self, from: data)
            guard active === store, response.id == templateID, response.profile == profile else {
                throw URLError(.badServerResponse)
            }
            progress = String(localized: "Reading back the target file")
            let checked = try await fetch(store)
            guard !checked.digest.isEmpty, checked.current == response.current,
                  checked.current == target, action == "restore" || (checked.canRestore && checked.restoreContent == before.current)
            else { throw URLError(.cannotParseResponse) }
            snapshot = phase == .background ? nil : checked
            if action != "restore" { drafts[savedDraft] = nil }
            entryIndex = -1
            choice = checked.isMemory ? .apply : .keep
            page = 1
            notice = action == "restore" ? String(localized: "Backup restored and read back.") : String(localized: "Backup checked; the read-back content matches the preview.")
            onResult(operation, true)
            InkBotExtensionNotice.send(before.isMemory ? String(localized: "Memory saved and verified") : action == "restore" ? String(localized: "Template restored") : String(localized: "Template written and verified"), success: true)
        } catch {
            snapshot = nil
            onResult(operation, false)
            InkBotExtensionNotice.send(before.isMemory ? String(localized: "Memory write to verify; please read again") : String(localized: "Template write to verify; please read again"), success: false)
            notice = String(localized: "The write result was not confirmed. \(PagesREST.reason(error)) Read again before deciding whether to retry.")
        }
    }
}
