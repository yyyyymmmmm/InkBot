// Detail & editor sheets for OpenClaw Skills (Overview + Skill Card + API key/Remove Key + per-skill env,
// ClawHub Detail, and multi-file Skill Library Editor with lifecycle mutations & rollback).
// [openclaw-look] Each sheet is a column of the look kit's cards under section names; a wide sheet (the Mac, an
// iPad) lays the skill's cards out in two columns with SKILL.md in the second.

import SwiftUI

// MARK: - Installed skill

struct OpenClawSkillDetailSheet: View {
    @Bindable var model: OpenClawSkillsModel
    let skill: OpenClawSkillsModel.SkillItem
    @Environment(\.dismiss) private var dismiss

    @State private var detailTab = 0 // 0 Overview, 1 Skill Card
    @State private var apiKeyDraft = ""
    @State private var envKeyDraft = ""
    @State private var envValDraft = ""
    @State private var confirmRemoveKey = false
    @State private var width: CGFloat = 0

    /// The skill as the page holds it now (the switch and a save change it under the open sheet).
    private var current: OpenClawSkillsModel.SkillItem { model.skills.first(where: { $0.id == skill.id }) ?? skill }
    private var wide: Bool { width >= 700 }
    private var verdict: OpenClawSkillsModel.SecurityVerdict? { current.clawhubSlug.flatMap { model.securityVerdictsBySlug[$0] } }

    var body: some View {
        NavigationStack {
            OCPage(maxWidth: 1100) {
                OCSkillsNotices(model: model)
                if let error = model.inventoryError {
                    OCNotice(error, tone: .warn) {
                        Button("Try Again") { Task { await model.loadAll() } }.ocButton()
                    }
                } else if !model.inventoryVerified && model.inventoryLoading {
                    OCHint(String(localized: "Refreshing…"))
                }
                if wide {
                    HStack(alignment: .top, spacing: dp(16)) {
                        VStack(alignment: .leading, spacing: dp(14)) {
                            headCard
                            example
                            requirements
                            installSection
                            apiKeySection
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: dp(14)) {
                            packageSection
                            lifecycleSection
                            envSection
                            if current.hasSkillCard { skillCardSection }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                } else {
                    headCard
                    example
                    if current.hasSkillCard {
                        OCSeg(String(localized: "View"), options: [(title: String(localized: "Overview"), value: 0), (title: String(localized: "Skill card"), value: 1)], selection: $detailTab)
                    }
                    if detailTab == 1, current.hasSkillCard {
                        skillCardSection
                    } else {
                        requirements
                        installSection
                        packageSection
                        lifecycleSection
                        apiKeySection
                        envSection
                    }
                }
            }
            .navigationTitle(current.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Remove stored key for \(current.name)?", isPresented: $confirmRemoveKey, titleVisibility: .visible) {
                Button("Remove Key", role: .destructive) {
                    Task { await model.saveSkillConfig(for: current, apiKey: "", env: nil) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .presentationSizing(.page)
    }

    @ViewBuilder private var example: some View {
        if let prompt = current.example, model.exampleAgent(for: current) != nil {
            ConnectorExamples(examples: [prompt], identifier: "openclaw.skills.example") { text in
                model.prepareExample(for: current, prompt: text)
            }
            .disabled(model.busyKey != nil)
        }
    }

    // MARK: Head card

    private var sourceLine: String {
        [current.sourceTitle, current.clawhubVersion.map { "v\($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private var headCard: some View {
        OCCard {
            HStack(alignment: .center, spacing: dp(12)) {
                SkillIcon(name: current.name, category: nil, size: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(2)) {
                    Text(current.displayTitle)
                        .font(Font.inkBot(.body, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    OCHint(sourceLine)
                    if current.displayTitle != current.skillKey { OCHint(current.skillKey) }
                }
                Spacer(minLength: 0)
                Toggle("Enabled", isOn: Binding(
                    get: { current.enabled },
                    set: { newValue in Task { await model.toggle(current, enabled: newValue) } }
                ))
                .labelsHidden()
                .ocSwitch()
                .disabled(model.busyKey != nil || !model.canManageInstalled)
                .accessibilityIdentifier("openclaw.skills.detail.enabled")
            }
            if !current.purpose.isEmpty { OCHint(current.purpose) }
            OCChipFlow {
                OCChip(current.stateWord, tone: current.isReady ? .ok : (current.enabled ? .warn : .neutral))
                if current.always { OCChip(String(localized: "Always on")) }
                if let verdict {
                    OCChip(String(localized: "Audit: \(verdict.decision)"), tone: verdict.securityPassed == false ? .bad : .ok)
                }
                if current.clawhubSlug != nil { OCChip("ClawHub") }
            }
        }
    }

    // MARK: Requirements, install

    private var statusText: String {
        if let missing = current.missing.summary { return String(localized: "Missing \(missing)") }
        return current.eligible ? "Ready" : "Needs setup"
    }

    private var requirements: some View {
        OCSection(String(localized: "Requirements & eligibility")) {
            OCRows {
                if current.blockedByAllowlist {
                    OCSkillsWarnLine(text: String(localized: "Blocked by gateway skill allowlist."), systemImage: "hand.raised")
                }
                if current.blockedByAgentFilter {
                    OCSkillsWarnLine(text: String(localized: "Excluded by this agent's skill filter."), systemImage: "line.3.horizontal.decrease.circle")
                }
                if current.platformIncompatible {
                    OCSkillsWarnLine(text: String(localized: "Incompatible with gateway host OS."), systemImage: "desktopcomputer.trianglebadge.exclamationmark",
                                     tone: .bad)
                }
                OCRow(String(localized: "Status"), value: statusText, titleTone: nil)
                OCRow(String(localized: "Key"), value: current.skillKey, monoValue: true)
                OCRow(String(localized: "Source"), value: current.source)
                if let path = current.filePath { OCRow(String(localized: "File"), value: path, monoValue: true) }
            }
        }
    }

    @ViewBuilder private var installSection: some View {
        let options = current.matchingInstallOptions
        if model.canManageInstalled, !options.isEmpty {
            OCSection(String(localized: "Install")) {
                OCRows {
                    ForEach(options) { option in
                        OCRow(String(localized: "Install dependency"), subtitle: installLine(option), trailing: {
                            Button {
                                Task { await model.runLocalInstall(skill: current, option: option) }
                            } label: { Label("Install", systemImage: "arrow.down.to.line") }
                            .ocButton(.outline)
                            .disabled(model.busyKey != nil)
                            .accessibilityLabel("Install dependency: \(option.label)")
                        })
                    }
                }
            }
        }
    }

    private func installLine(_ option: OpenClawSkillsSupport.InstallOption) -> String {
        let bins = option.bins.joined(separator: ", ")
        return [option.kind, bins.isEmpty ? option.label : bins].joined(separator: " · ")
    }

    // MARK: ClawHub package, lifecycle

    @ViewBuilder private var packageSection: some View {
        if let slug = current.clawhubSlug {
            OCSection(String(localized: "ClawHub package")) {
                OCRows {
                    OCRow(String(localized: "Slug"), value: slug, monoValue: true)
                    if let version = current.clawhubVersion { OCRow(String(localized: "Installed version"), value: "v\(version)") }
                    if let status = current.clawhubStatus { OCRow(String(localized: "Link status"), value: status) }
                    if let verdict {
                        OCRow(String(localized: "Security verdict"), value: verdict.decision)
                        if !verdict.reasons.isEmpty {
                            OCHint(verdict.reasons.joined(separator: " • "))
                                .padding(.horizontal, dp(16))
                                .padding(.vertical, dp(10))
                        }
                    }
                }
            }
        }
    }

    private var canUpdate: Bool { model.canManageInstalled && current.clawhubSlug != nil }

    @ViewBuilder private var lifecycleSection: some View {
        if canUpdate || verdict?.auditUrl != nil || current.homepage != nil {
            OCSection(String(localized: "Lifecycle")) {
                OCCard {
                    OCFlowLayout(spacing: dp(8)) {
                        if canUpdate, let slug = current.clawhubSlug {
                            Button { Task { await model.updateClawHubSkills(slug: slug) } } label: {
                                Label("Update from ClawHub", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .ocButton()
                            .disabled(model.busyKey != nil)
                        }
                        if let audit = verdict?.auditUrl {
                            Button { model.openExternalURL(audit) } label: { Label("Security Audit", systemImage: "shield") }
                                .ocButton()
                                .accessibilityLabel("Open Security Audit")
                        }
                        if let homepage = current.homepage {
                            Button { model.openExternalURL(homepage) } label: { Label("Homepage", systemImage: "arrow.up.right.square") }
                                .ocButton()
                                .accessibilityLabel("Open Homepage")
                        }
                    }
                }
            }
        }
    }

    // MARK: API key, environment

    @ViewBuilder private var apiKeySection: some View {
        if model.canManageInstalled, let envName = current.primaryEnv {
            OCSection(String(localized: "API key (\(envName))")) {
                OCCard {
                    SecureField("Enter new \(envName)…", text: $apiKeyDraft)
                        .ocField()
                    HStack(spacing: dp(8)) {
                        Button("Save Key") {
                            let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !key.isEmpty else { return }
                            apiKeyDraft = ""
                            Task { await model.saveSkillConfig(for: current, apiKey: key, env: nil) }
                        }
                        .ocButton(.primary)
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busyKey != nil)

                        // Explicit removal sends `apiKey: ""` intentionally (never triggered by blank Save!).
                        Button("Remove Key") { confirmRemoveKey = true }
                            .ocButton(.ghost)
                            .disabled(model.busyKey != nil)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    @ViewBuilder private var envSection: some View {
        if model.canManageInstalled {
            OCSection(String(localized: "Skill environment override")) {
                OCCard {
                    envFields
                    HStack {
                        Button("Save Env Variable") {
                            let key = envKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !key.isEmpty else { return }
                            let value = envValDraft
                            envKeyDraft = ""; envValDraft = ""
                            Task { await model.saveSkillConfig(for: current, apiKey: nil, env: [key: value]) }
                        }
                        .ocButton()
                        .disabled(envKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busyKey != nil)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    @ViewBuilder private var envFields: some View {
        let name = TextField("ENV_VAR_NAME", text: $envKeyDraft)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .ocField(mono: true)
        let value = SecureField("Value", text: $envValDraft)
            .ocField(mono: true)
        if wide {
            HStack(spacing: dp(8)) { name; value }
        } else {
            name
            value
        }
    }

    // MARK: SKILL.md

    private var skillCardSection: some View {
        OCSection("SKILL.md") {
            if let markdown = model.detailSkillCardMarkdown {
                OCCode(markdown)
            } else if let error = model.detailSkillCardError {
                OCNotice(error, tone: .bad) {
                    Button("Retry") { Task { await model.loadSkillCard(for: current) } }.ocButton()
                }
            } else {
                OCSkillsLoading(text: String(localized: "Loading skill card…")).ocCardBack()
            }
        }
    }
}

// MARK: - ClawHub package

struct OpenClawClawHubDetailSheet: View {
    @Bindable var model: OpenClawSkillsModel
    let item: OpenClawSkillsModel.HubItem
    @Environment(\.dismiss) private var dismiss
    @State private var fetched: OpenClawSkillsModel.ClawHubDetail?
    @State private var detailError: String?
    @State private var attempt = 0

    /// The card already carries the name, summary and publisher. Installation can wait for
    /// the gateway's actual release, security verdict and warnings.
    private var detail: OpenClawSkillsModel.ClawHubDetail {
        fetched ?? .init(installRef: item.installRef, slug: item.slug, displayName: item.displayName,
                         summary: item.summary, ownerHandle: item.ownerHandle, latestVersion: item.version,
                         changelog: nil, securitySummary: nil, warnings: [])
    }

    private var sourceLine: String {
        [item.registry ?? (item.installRef.hasPrefix("skills-sh:") ? "skills.sh" : "ClawHub"), detail.ownerHandle.map { "@\($0)" }, detail.latestVersion.map { "v\($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            OCPage {
                OCSkillsNotices(model: model)
                headCard
                if item.trustState == "not-scanned-by-clawhub" {
                    OCNotice(String(localized: "Not scanned by ClawHub — review carefully before installing."), tone: .warn)
                }
                ForEach(detail.warnings, id: \.self) { warning in
                    OCNotice(warning, tone: .warn)
                }
                OCSection(String(localized: "Package")) {
                    OCRows {
                        OCRow(String(localized: "Ref"), value: detail.installRef, monoValue: true)
                        if let owner = detail.ownerHandle { OCRow(String(localized: "Owner"), value: "@\(owner)") }
                        if let version = detail.latestVersion { OCRow(String(localized: "Version"), value: "v\(version)") }
                        if let security = detail.securitySummary { OCRow(String(localized: "Security verdict"), value: security) }
                    }
                }
                if fetched != nil || !item.canFetchDetail {
                    OCSection(String(localized: "Install")) {
                        OCCard {
                            if !item.canFetchDetail {
                                OCHint(String(localized: "This source only provides a summary. Check the publisher and package before installing."))
                            }
                            installButtons
                        }
                    }
                } else if let detailError {
                    OCNotice(detailError, tone: .warn) {
                        Button("Try Again") { attempt += 1 }.ocButton()
                    }
                } else {
                    OCSkillsLoading(text: String(localized: "Loading details…"))
                }
                if let changelog = detail.changelog, !changelog.isEmpty {
                    OCSection(String(localized: "Changelog")) {
                        OCCard {
                            Text(LocalizedStringKey(changelog))
                                .font(Font.inkBot(.footnote))
                                .foregroundStyle(Color.inkBotLabel)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .task(id: attempt) {
                guard item.canFetchDetail, fetched == nil else { return }
                detailError = nil
                do {
                    let result = try await model.fetchClawHubDetail(item)
                    guard !Task.isCancelled else { return }
                    fetched = result
                } catch {
                    guard !Task.isCancelled else { return }
                    detailError = OpenClawErrors.message(for: error)
                }
            }
            .navigationTitle(detail.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var headCard: some View {
        OCCard {
            HStack(alignment: .center, spacing: dp(12)) {
                SkillIcon(name: item.slug, category: nil, size: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(2)) {
                    Text(detail.displayName)
                        .font(Font.inkBot(.body, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    OCHint(sourceLine)
                }
                Spacer(minLength: 0)
            }
            if !detail.summary.isEmpty { OCHint(detail.summary) }
            if let security = detail.securitySummary {
                OCChipFlow { OCChip(String(localized: "Audit: \(security)")) }
            }
        }
    }

    private var hubItem: OpenClawSkillsSupport.HubItem {
        guard item.canFetchDetail else { return item }
        return OpenClawSkillsSupport.HubItem(
            installRef: detail.installRef,
            slug: detail.slug,
            displayName: detail.displayName,
            summary: detail.summary,
            version: detail.latestVersion,
            ownerHandle: detail.ownerHandle,
            trustState: nil,
            installOnly: false,
            registry: nil
        )
    }

    @ViewBuilder private var installButtons: some View {
        if model.isAdmin {
            let target = model.selectedAgentId.isEmpty ? String(localized: "Default agent") : model.selectedAgentId
            Label(target, systemImage: "person.crop.circle")
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
            Button(model.busyKey == detail.installRef ? String(localized: "Working…") : String(localized: "Install to Workspace")) {
                Task { await model.installFromClawHub(hubItem) }
            }
            .ocButton(.primary, fullWidth: true)
            .disabled(model.busyKey != nil)
        }
        if model.canWrite && item.canFetchDetail {
            Button("Import to Personal Skill Library") {
                Task { await model.importClawHubToLibrary(installRef: detail.installRef, slug: detail.slug, version: detail.latestVersion) }
            }
            .ocButton(.secondary, fullWidth: true)
            .disabled(model.busyKey != nil)
        }
        if !model.isAdmin && (!model.canWrite || !item.canFetchDetail) {
            OCHint(String(localized: "This device may read ClawHub but not install from it."))
        }
    }
}

// MARK: - Library editor

/// The Library editor as a sheet (a phone); a wide page shows `OpenClawLibraryEditorContent` beside its list instead.
struct OpenClawLibraryEditorSheet: View {
    @Bindable var model: OpenClawSkillsModel
    var detail: OpenClawSkillsModel.LibraryDetail

    var body: some View {
        NavigationStack {
            OCPage {
                OCSkillsNotices(model: model)
                OpenClawLibraryEditorContent(model: model, detail: detail, inSheet: true)
            }
        }
    }
}

struct OpenClawLibraryEditorContent: View {
    @Bindable var model: OpenClawSkillsModel
    @State var detail: OpenClawSkillsModel.LibraryDetail
    var inSheet: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var newFilePath = ""
    @State private var newFileContent = ""
    @State private var newFileExec = false
    @State private var addingFile = false
    @State private var openFiles: Set<String> = []
    @State private var confirmRemove = false
    @State private var confirmTransfer = false

    private var canSave: Bool {
        model.busyKey == nil && !detail.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var headLine: String {
        [detail.shared ? String(localized: "Team") : String(localized: "Personal"), "revision \(detail.revision.prefix(12))", detail.enabled ? nil : "disabled"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        // Beside the list on a wide page the editor must not rename the page or add to its bar; only the sheet does.
        if inSheet {
            column
                .navigationTitle(detail.slug)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if detail.canEdit {
                            Button("Save") { Task { await model.saveLibrarySkill(detail) } }
                                .disabled(!canSave)
                        }
                    }
                }
        } else {
            column
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: dp(14)) {
            head
            OCRows {
                OCRow(String(localized: "Slug"), value: detail.slug, monoValue: true)
                OCRow(String(localized: "Revision"), value: String(detail.revision.prefix(12)), monoValue: true)
                OCRow(String(localized: "Visibility"), value: detail.shared ? String(localized: "Team") : String(localized: "Personal"))
                OCRow(String(localized: "State"), value: detail.enabled ? String(localized: "Enabled") : String(localized: "Disabled"))
            }
            OCSection(String(localized: "SKILL.md content")) {
                OCSkillsEditor(text: $detail.content, minHeight: 180, label: String(localized: "SKILL.md content"))
                    .disabled(!detail.canEdit)
            }
            filesSection
            if detail.canEdit { lifecycle }
        }
        .confirmationDialog("Remove \"\(detail.slug)\" from Skill Library?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task { await model.mutateLibrarySkill(skillId: detail.skillId, expectedRevision: detail.revision, action: "remove") }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Transfer \"\(detail.slug)\" to Team ownership?", isPresented: $confirmTransfer, titleVisibility: .visible) {
            Button("Transfer") {
                Task { await model.mutateLibrarySkill(skillId: detail.skillId, expectedRevision: detail.revision, action: "transfer") }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Head

    private var olderRevisions: [String] { detail.revisions.filter { $0 != detail.revision } }

    private var head: some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(detail.slug)
                    .font(Font.inkBotSystem(.body, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(1)
                OCHint(headLine)
            }
            OCFlowLayout(spacing: dp(8)) {
                if detail.canEdit, detail.revisions.count > 1 {
                    Menu {
                        ForEach(olderRevisions, id: \.self) { revision in
                            Button(String(revision.prefix(12))) {
                                Task {
                                    await model.mutateLibrarySkill(skillId: detail.skillId, expectedRevision: detail.revision,
                                                                   action: "rollback", targetRevision: revision)
                                }
                            }
                        }
                    } label: {
                        OCMenuLabel(text: String(localized: "Rollback to Revision"))
                    }
                    .disabled(model.busyKey != nil)
                }
                if !inSheet {
                    if detail.canEdit {
                        Button("Save") { Task { await model.saveLibrarySkill(detail) } }
                            .ocButton(.primary)
                            .disabled(!canSave)
                    }
                    Button("Close") { model.editingLibraryDetail = nil }
                        .ocButton(.ghost)
                }
            }
        }
    }

    // MARK: Support files

    private var filesSection: some View {
        OCSection(String(localized: "Support files"), count: detail.files.count) {
            if detail.canEdit {
                Button(addingFile ? String(localized: "Cancel") : String(localized: "Add Support File")) { addingFile.toggle() }
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(OCColor.accentText)
                    .buttonStyle(.plain)
            }
        } content: {
            if !detail.files.isEmpty {
                OCRows {
                    ForEach($detail.files) { $file in
                        fileRow($file)
                    }
                }
            } else if !addingFile {
                OCHint(String(localized: "No support files."))
            }
            if addingFile, detail.canEdit { addFileCard }
        }
    }

    private func fileRow(_ file: Binding<OpenClawSkillsModel.LibraryFileDraft>) -> some View {
        let path = file.wrappedValue.path
        let isOpen = openFiles.contains(path)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: dp(8)) {
                Button {
                    if isOpen { openFiles.remove(path) } else { openFiles.insert(path) }
                } label: {
                    HStack(spacing: dp(8)) {
                        Image(systemName: "doc").foregroundStyle(Color.inkBotLabel2).accessibilityHidden(true)
                        Text(path)
                            .font(OCLook.mono)
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Open" : "Closed")
                if file.wrappedValue.executable { OCChip(String(localized: "Executable")) }
                if detail.canEdit {
                    Button("Remove File") {
                        openFiles.remove(path)
                        detail.files.removeAll { $0.path == path }
                    }
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotRed)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, dp(16))
            .padding(.vertical, dp(12))
            if isOpen {
                VStack(alignment: .leading, spacing: dp(8)) {
                    OCSkillsEditor(text: file.content, minHeight: 90, label: String(localized: "File content"))
                        .onChange(of: file.wrappedValue.content) { _, _ in file.wrappedValue.isExistingUnchanged = false }
                    Toggle("Executable", isOn: file.executable)
                        .font(OCLook.rowTitle)
                        .foregroundStyle(Color.inkBotLabel)
                        .ocSwitch()
                        .onChange(of: file.wrappedValue.executable) { _, _ in file.wrappedValue.isExistingUnchanged = false }
                }
                .disabled(!detail.canEdit)
                .padding(.horizontal, dp(16))
                .padding(.bottom, dp(12))
            }
        }
    }

    private var addFileCard: some View {
        OCCard {
            OCFieldGroup(String(localized: "File path")) {
                TextField("scripts/run.sh", text: $newFilePath)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .ocField(mono: true)
            }
            OCFieldGroup(String(localized: "File content")) {
                OCSkillsEditor(text: $newFileContent, minHeight: 80, label: String(localized: "File content"))
            }
            Toggle("Executable", isOn: $newFileExec)
                .font(OCLook.rowTitle)
                .foregroundStyle(Color.inkBotLabel)
                .ocSwitch()
            HStack {
                Button("Add Support File") {
                    let path = newFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !path.isEmpty else { return }
                    detail.files.append(.init(path: path, content: newFileContent, executable: newFileExec, isExistingUnchanged: false))
                    newFilePath = ""; newFileContent = ""; newFileExec = false
                    addingFile = false
                }
                .ocButton(.outline)
                .disabled(newFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Lifecycle

    private var lifecycle: some View {
        OCFlowLayout(spacing: dp(8)) {
            Button(detail.enabled ? String(localized: "Disable Skill") : String(localized: "Enable Skill")) {
                Task {
                    await model.mutateLibrarySkill(skillId: detail.skillId, expectedRevision: detail.revision,
                                                   action: detail.enabled ? "disable" : "enable")
                }
            }
            .ocButton()
            Button(detail.shared ? String(localized: "Unshare from Team") : String(localized: "Share with Team")) {
                Task {
                    await model.mutateLibrarySkill(skillId: detail.skillId, expectedRevision: detail.revision,
                                                   action: detail.shared ? "unshare" : "share")
                }
            }
            .ocButton()
            if model.isAdmin {
                Button("Transfer Ownership to Team") { confirmTransfer = true }
                    .ocButton()
            }
            Button { confirmRemove = true } label: { Label("Remove Skill", systemImage: "trash") }
                .ocButton(.danger)
        }
        .disabled(model.busyKey != nil)
    }
}
