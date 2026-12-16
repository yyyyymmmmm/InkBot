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
        if current == target { return "内容一致" }
        let old = current.components(separatedBy: "\n")
        let next = target.components(separatedBy: "\n")
        guard old.count + next.count < 2500, current.utf8.count + target.utf8.count < 250_000 else {
            return "内容较长，请切换到当前和目标全文逐项核对。"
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
    private let path = "/api/plugins/inkbot-bridge/deployment/prompt"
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
            return choice == .replace ? "修改这条记忆" : choice == .restore ? "恢复记忆备份" : "新增记忆"
        }
        return switch choice {
        case .keep: "保留我的"
        case .apply: "备份并合并"
        case .replace: "备份并覆盖"
        case .restore: "恢复上次备份"
        }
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
    private var query: [URLQueryItem] { [.init(name: "profile", value: profile)] }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("智能体", value: agent)
                    LabeledContent("位置", value: snapshot?.location ?? templateID)
                    if working { HStack { ProgressView(); Text(progress) } }
                    if !notice.isEmpty { Text(notice).font(Font.inkBot(.subheadline)).textSelection(.enabled) }
                    if let item = snapshot {
                        if item.managed == true {
                            Label("当前文件已核对", systemImage: "checkmark.circle")
                        }
                        Text(item.detail).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    Button { Task { await read() } } label: {
                        Label("重新读取", systemImage: "arrow.clockwise")
                    }.disabled(working)
                } footer: {
                    Text("写入后会重新读取目标文件。请在新会话中核实实际效果，已有对话可能继续使用原规则。")
                }
                if let item = snapshot, !item.digest.isEmpty {
                    if item.isMemory {
                        memoryOptions(item)
                    } else {
                        options(item)
                    }
                }
            }
            .inkBotGroupedPage()
            .listStyle(.insetGrouped)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        if drafts.isEmpty { dismiss() } else { discard = true }
                    }.disabled(working)
                    .confirmationDialog("放弃未保存的记忆草稿？", isPresented: $discard, titleVisibility: .visible) {
                        Button("放弃草稿", role: .destructive) { dismiss() }
                        Button("继续编辑", role: .cancel) {}
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let item = snapshot, !item.digest.isEmpty, !item.isMemory || item.memoryEntries != nil {
                    Button {
                        if choice == .keep { dismiss() } else { confirming = true }
                    } label: {
                        Text(buttonTitle).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                        .padding().background(.bar)
                        .disabled(working || (choice != .keep && (!writable || item.target(choice, text: memoryText, index: entryIndex) == nil)))
                        .accessibilityIdentifier("inkbot.template.submit")
                }
            }
            .alert("确认\(buttonTitle)？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button(buttonTitle, role: choice == .apply ? nil : .destructive) { Task { await save(confirmed: true) } }
            } message: {
                Text("\(services.account?.label ?? "") · \(agent)\n\(snapshot?.location ?? templateID)\n只处理本次预览的内容。若档案或文件已变化，操作会停止。")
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
            let options: [(title: String, value: InkBotTemplateChoice)] = [("新增", .apply)]
                + (!entries.isEmpty && item.canReplace == true ? [("修改一条", .replace)] : [])
                + (item.canRestore ? [("恢复", .restore)] : [])
            Section {
                InkBotSegmentedPicker("操作", options: options, selection: $choice)
                if choice == .restore {
                    Text("将当前记忆恢复至上次保存之前，请先核对以下变更。")
                    Text(verbatim: item.changes(to: item.restoreContent ?? "")).font(Font.inkBotMono(.footnote))
                } else {
                    if choice == .replace {
                        Picker("选择记忆", selection: $entryIndex) {
                            Text("请选择").tag(-1)
                            ForEach(entries.indices, id: \.self) { index in
                                Text(verbatim: entries[index]).lineLimit(2).tag(index)
                            }
                        }
                    }
                    if choice == .apply || entries.indices.contains(entryIndex) {
                        TextField("输入希望智能体记住的真实信息", text: draftBinding, axis: .vertical)
                            .lineLimit(3...10)
                        if let limit = item.memoryLimit {
                            let used = item.current.unicodeScalars.count + memoryText.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
                            let total = used + (choice == .replace ? -entries[entryIndex].unicodeScalars.count : entries.isEmpty ? 0 : 3)
                            Text("\(total) / \(limit) 字").font(Font.inkBot(.caption)).foregroundStyle(total > limit ? Color.inkBotRed : Color.inkBotLabel2)
                        }
                    }
                }
            }.disabled(working).privacySensitive()
            Section {
                DisclosureGroup("现有记忆（\(entries.count)）") {
                    ForEach(entries.indices, id: \.self) { index in Text(verbatim: entries[index]) }
                }
                DisclosureGroup("参考模板 · 不会自动写入") {
                    Picker("模板", selection: $referenceID) {
                        Text("记忆索引").tag("MEMORY.md")
                        Text("待整理记录").tag("INBOX.md")
                        Text("人物索引").tag("memory/people/INDEX.md")
                        Text("人物记录").tag("memory/people/_template.md")
                        Text("工作场景").tag("memory/scenes/work.md")
                    }
                    if let template = references[referenceID] {
                        Text(verbatim: template).font(Font.inkBot(.footnote)).textSelection(.enabled)
                    } else if !referenceError.isEmpty {
                        Button("读取失败，点此重试") { Task { await loadReference(referenceID) } }
                    } else { ProgressView() }
                }.task(id: referenceID) { await loadReference(referenceID) }
            }.privacySensitive()
        } else {
            Text("请先更新 InkBot Bridge，当前版本不支持原生记忆编辑。")
        }
    }

    private func loadReference(_ key: String) async {
        referenceError = ""
        guard references[key] == nil, let store = active else { return }
        struct Reference: Decodable { let content: String }
        do {
            let data = try await PagesREST.send(store.client, "GET", "/api/plugins/inkbot-bridge/deployment",
                query: query + [.init(name: "preview", value: key)], timeout: 30)
            guard !Task.isCancelled, active === store else { return }
            references[key] = try JSONDecoder().decode(Reference.self, from: data).content
        } catch {
            if !Task.isCancelled, key == referenceID { referenceError = PagesREST.reason(error) }
        }
    }

    @ViewBuilder private func options(_ item: InkBotPromptSnapshot) -> some View {
        Section {
            Picker("处理方式", selection: $choice) {
                Text("保留我的").tag(InkBotTemplateChoice.keep)
                if item.target(.apply) != nil { Text("合并新版").tag(InkBotTemplateChoice.apply) }
                if item.target(.replace) != nil { Text("使用新版覆盖").tag(InkBotTemplateChoice.replace) }
                if item.target(.restore) != nil { Text("恢复备份").tag(InkBotTemplateChoice.restore) }
            }
            .disabled(working)
            .onChange(of: choice) { _, _ in
                page = 0
            }
            .accessibilityIdentifier("inkbot.template.choice")
            switch choice {
            case .keep:
                Text("不会修改当前内容。下方可对照新版。")
            case .apply:
                Text("保留个人内容，合并模板规则。请核对是否有重复或冲突。")
            case .replace:
                Text("新版将替换此处的全部内容，包括你的自定义修改。").foregroundStyle(Color.inkBotRed)
            case .restore:
                Text("将此项还原到上次写入前的状态。原先不存在的内容会被移除。")
            }
        }
        Section {
            InkBotSegmentedPicker("查看", options: [("变更", 0), ("当前全文", 1),
                                                 (choice == .restore ? "备份全文" : choice == .keep ? "新版全文" : "目标全文", 2)],
                              selection: $page)
            let target = item.target(choice) ?? item.replacement ?? item.proposed
            let content = page == 0 ? item.changes(to: target) : page == 1 ? item.current : target
            Text(verbatim: content.isEmpty ? "此位置没有内容" : content)
                .font(page == 0 ? Font.inkBotMono(.footnote) : Font.inkBot(.body))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .privacySensitive()
        } header: { Text(page == 0 ? "− 原行号  /  + 目标行号" : "完整内容") }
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
        guard let store = active else { notice = "连接或档案已变化，请重新打开。"; return }
        progress = "核对当前档案与模板"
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
            notice = "当前无法写入，请重新检查档案和权限。"; return
        }
        let savedDraft = draftKey
        let action = choice.rawValue
        let operation = before.isMemory ? buttonTitle : choice == .restore ? "恢复模板" : (choice == .replace ? "覆盖模板" : "合并模板")
        progress = "正在校验并保存"; notice = ""
        defer { progress = "" }
        do {
            let data = try await PagesREST.send(store.client, "POST", path, query: query, json: body, timeout: 60)
            let response = try JSONDecoder().decode(InkBotPromptSnapshot.self, from: data)
            guard active === store, response.id == templateID, response.profile == profile else {
                throw URLError(.badServerResponse)
            }
            progress = "正在回读目标文件"
            let checked = try await fetch(store)
            guard !checked.digest.isEmpty, checked.current == response.current,
                  checked.current == target, action == "restore" || (checked.canRestore && checked.restoreContent == before.current)
            else { throw URLError(.cannotParseResponse) }
            snapshot = phase == .background ? nil : checked
            if action != "restore" { drafts[savedDraft] = nil }
            entryIndex = -1
            choice = checked.isMemory ? .apply : .keep
            page = 1
            notice = action == "restore" ? "备份已恢复，内容已回读。" : "已核对备份，回读内容与预览一致。"
            onResult(operation, true)
            InkBotExtensionNotice.send(before.isMemory ? "记忆已保存并核对" : action == "restore" ? "模板已恢复" : "模板已写入并核对", success: true)
        } catch {
            snapshot = nil
            onResult(operation, false)
            InkBotExtensionNotice.send(before.isMemory ? "记忆写入待核实，请重新读取" : "模板写入待核实，请重新读取", success: false)
            notice = "未确认写入结果。\(PagesREST.reason(error)) 请重新读取后再决定是否重试。"
        }
    }
}
