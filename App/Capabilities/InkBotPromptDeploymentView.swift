import SwiftUI

nonisolated private struct PromptSnapshot: Decodable {
    let id, profile, current, proposed, digest, detail: String
    let canApply, canRestore: Bool
    let title, restoreContent, message, location: String?
    let managed: Bool?

    // A bounded line comparison. The full documents remain visible even for large profiles.
    func changes(restoring: Bool) -> String {
        let target = restoring ? restoreContent ?? "" : proposed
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
    private let account: String?
    private let clientID: ObjectIdentifier?
    private let path = "/api/plugins/inkbot-bridge/deployment/prompt"
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var snapshot: PromptSnapshot?
    @State private var progress = ""
    @State private var notice = ""
    @State private var page = 0
    @State private var restoring = false
    @State private var confirming = false

    init(services: any AppServices, profile: String, templateID: String, title: String) {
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
                    if !notice.isEmpty { Text(notice).font(.subheadline).textSelection(.enabled) }
                    if let item = snapshot {
                        if item.managed == true {
                            Label("当前文件已核对", systemImage: "checkmark.circle")
                        }
                        Text(item.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button { Task { await read() } } label: {
                        Label("重新读取", systemImage: "arrow.clockwise")
                    }.disabled(working)
                } footer: {
                    Text("写入后会重新读取目标文件。请在新会话中核实实际效果，已有对话可能继续使用原规则。")
                }
                if let item = snapshot, !item.digest.isEmpty {
                    Section {
                        if item.canRestore {
                            Picker("操作", selection: $restoring) {
                                Text("应用模板").tag(false)
                                Text("恢复备份").tag(true)
                            }.pickerStyle(.segmented).onChange(of: restoring) { _, _ in page = 0 }
                        }
                        Picker("查看", selection: $page) {
                            Text("变更").tag(0)
                            Text("当前全文").tag(1)
                            Text(restoring ? "备份全文" : "目标全文").tag(2)
                        }.pickerStyle(.segmented)
                        let content = page == 0 ? item.changes(restoring: restoring)
                            : page == 1 ? item.current : (restoring ? item.restoreContent ?? "" : item.proposed)
                        Text(verbatim: content.isEmpty ? "此位置没有内容" : content)
                            .font(page == 0 ? .system(.footnote, design: .monospaced) : .body)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .privacySensitive()
                    } header: { Text(page == 0 ? "− 原行号  /  + 目标行号" : "完整内容") }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.disabled(working)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let item = snapshot, restoring ? item.canRestore : item.canApply {
                    Button { confirming = true } label: {
                        Text(restoring ? "恢复上次备份" : "备份并应用").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                        .padding().background(.bar).disabled(!writable)
                }
            }
            .alert(restoring ? "确认恢复备份？" : "确认应用当前变更？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button(restoring ? "恢复" : "应用") { Task { await save() } }
            } message: {
                Text("\(services.account?.label ?? "") · \(agent)\n\(templateID)\n只处理本次预览的内容。若档案或文件已变化，操作会停止。")
            }
        }
        .interactiveDismissDisabled(working)
        .task { await read() }
        .onChange(of: phase) { _, newValue in
            if newValue == .background { confirming = false; snapshot = nil }
            if newValue == .active && snapshot == nil && !working { Task { await read() } }
        }
    }

    private func fetch(_ store: CapabilitiesStore) async throws -> PromptSnapshot {
        let data = try await PagesREST.send(store.client, "GET", path,
            query: query + [.init(name: "template", value: templateID)], timeout: 30)
        let item = try JSONDecoder().decode(PromptSnapshot.self, from: data)
        guard item.profile == profile, item.id == templateID, active === store,
              (!item.digest.isEmpty || (!item.canApply && !item.canRestore)) else { throw URLError(.badServerResponse) }
        return item
    }

    private func read() async {
        guard !working else { return }
        snapshot = nil; restoring = false; page = 0; notice = ""
        guard let store = active else { notice = "连接或档案已变化，请重新打开。"; return }
        progress = "核对当前档案与模板"
        defer { progress = "" }
        do { snapshot = try await fetch(store) }
        catch { notice = PagesREST.reason(error) }
    }

    private func save() async {
        guard writable, let store = active, let before = snapshot,
              restoring ? before.canRestore : before.canApply else {
            notice = "当前无法写入，请重新检查档案和权限。"; return
        }
        let action = restoring ? "restore" : "apply"
        let body: JSONValue = .object(["id": .string(templateID), "profile": .string(profile),
            "digest": .string(before.digest), "action": .string(action), "confirmed": .bool(true)])
        progress = "正在校验并保存"; notice = ""
        defer { progress = "" }
        do {
            let data = try await PagesREST.send(store.client, "POST", path, query: query, json: body, timeout: 60)
            let response = try JSONDecoder().decode(PromptSnapshot.self, from: data)
            guard active === store, response.id == templateID, response.profile == profile else {
                throw URLError(.badServerResponse)
            }
            progress = "正在回读目标文件"
            let checked = try await fetch(store)
            guard !checked.digest.isEmpty, checked.current == response.current,
                  checked.current == (action == "restore" ? before.restoreContent ?? "" : before.proposed)
            else { throw URLError(.cannotParseResponse) }
            snapshot = checked; page = 1; restoring = false
            notice = action == "restore" ? "备份已恢复，内容已回读。" : "已写入，回读内容与预览一致。"
        } catch {
            snapshot = nil
            notice = "未确认写入结果。\(PagesREST.reason(error)) 请重新读取后再决定是否重试。"
        }
    }
}
