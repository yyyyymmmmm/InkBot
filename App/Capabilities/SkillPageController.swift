// A skill's page (spec 1x-settings §9.1): its SKILL.md drawn with the chat's markdown renderer (front matter removed),
// a "Turned On" switch, and Uninstall for a skill installed from the hub.

import SwiftUI
import UIKit

final class SkillPageController: UIHostingController<InkBotScaledRoot<SkillPageView>> {
    /// `settingsPage`: opened under Settings, so on the Mac its rows are Settings' rows (as the list it came from).
    init(model: CapabilitiesModel, skill: SkillInfo, settingsPage: Bool = false) {
        let page = SkillPageModel(model: model, skill: skill)
        super.init(rootView: InkBotScaledRoot(SkillPageView(page: page, settingsPage: settingsPage)))
        title = SkillPresentation.title(skill.name)
        navigationItem.largeTitleDisplayMode = .never
        page.host = self
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        rootView.page.model.presenter = self
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

@MainActor @Observable
final class SkillPageModel {
    let model: CapabilitiesModel
    let name: String
    let scope: CapabilitiesModel.MarketScope
    var current: Bool { model.marketScope == scope && model.isMarketAccount }
    var content: NSAttributedString?
    var error: String?
    @ObservationIgnored weak var host: UIViewController?

    init(model: CapabilitiesModel, skill: SkillInfo) {
        self.model = model
        self.name = skill.name
        scope = model.marketScope
    }

    var skill: SkillInfo? { current ? model.skills?.first { $0.name == name } : nil }

    func load() {
        guard current, let service = model.service, model.isConnected else {
            error = String(localized: "Waiting for the gateway…")
            return
        }
        error = nil
        let profile = model.profile, name = self.name
        let start = ContinuousClock.now
        Task {
            do {
                let text = try await service.skillContent(name, profile: profile)
                guard current else { return }
                content = Self.render(Self.stripFrontMatter(text))
                AppLog.trace("capabilities", "skill \(name) content loaded in \(AppLog.ms(since: start)) ms, \(text.utf8.count) bytes")
            } catch {
                guard current else { return }
                self.error = CapabilitiesStore.detail(error)
                AppLog.note("capabilities", "skill \(name) content load failed after \(AppLog.ms(since: start)) ms: \(self.error ?? "")")
            }
        }
    }

    /// The text between a leading `---` line and the next `---` line goes.
    nonisolated static func stripFrontMatter(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return text }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func render(_ markdown: String) -> NSAttributedString {
        let style = ChatStyleCache.shared.style(for: UIApplication.shared.preferredContentSizeCategory)
        let rendered = MarkdownRenderer.render(markdown, style: style, theme: .bot)
        let out = NSMutableAttributedString()
        for block in rendered.blocks {
            if out.length > 0 { out.append(NSAttributedString(string: "\n\n")) }
            switch block {
            case .text(let text), .quote(let text, _): out.append(text)
            case .code(_, _, let text, _): out.append(text)
            case .table(let table): out.append(table.flat)
            case .mermaid(let diagram): out.append(NSAttributedString(string: diagram.source))
            case .spacer, .linkChip, .pageCard, .videoCard, .phoneProposal: break
            case .media(let refs): out.append(NSAttributedString(string: refs.map(\.label).joined(separator: ", ")))   // [attachments]
            }
        }
        return out
    }

    func openChat(_ prompt: String) {
        guard current, model.canEditSkills, skill?.enabled == true, !model.toggling.contains(name),
              !model.running.contains(name), let navigation = host?.navigationController else { return }
        SettingsRouter(services: model.services, navigation: navigation)
            .tryConnectorInChat(profile: scope.profile, prompt: prompt)
    }

    func uninstall() {
        guard current, model.canEditSkills, skill?.provenance == "hub" else { return }
        TextPrompt.confirm(title: String(localized: "Uninstall \(SkillPresentation.title(name))?"), message: nil, action: String(localized: "Uninstall"), from: host) { [weak self] in
            guard let self, current, model.canEditSkills, skill?.provenance == "hub" else { return }
            model.uninstall(name) { [weak self] in
                guard let self, current, let host, let nav = host.navigationController, nav.topViewController === host else { return }
                nav.popViewController(animated: true)
            }
        }
    }
}

struct SkillPageView: View {
    @Bindable var page: SkillPageModel
    var settingsPage = false

    var body: some View {
        List { Group {
            if let skill = page.skill {
                let usage = skill.usage.map { $0 == 1 ? String(localized: "Used 1 time") : String(localized: "Used \($0) times") }
                ConnectorHeader(title: SkillPresentation.title(skill.name), state: (page.model.botName, .quiet),
                                kind: usage ?? skill.category.map { SkillPresentation.category($0) },
                                description: SkillPresentation.purpose(skill.name, description: skill.description)) {
                    SkillIcon(name: skill.name, category: skill.category, size: 54)
                }
                if !DeviceWord.isMac, skill.enabled, page.model.canEditSkills, let example = SkillPresentation.example(skill.name) {
                    Section {
                        ConnectorExamples(examples: [example], identifier: "skills.example", action: page.openChat)
                            .disabled(page.model.toggling.contains(skill.name) || page.model.running.contains(skill.name))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    Toggle("Turned On", isOn: Binding(get: { skill.enabled }, set: { if page.current { page.model.setSkill(skill, enabled: $0) } }))
                        .disabled(!page.model.canEditSkills || page.model.toggling.contains(skill.name))
                    if !page.model.readOnly, skill.supportsLock {
                        Toggle("Lock Against Agent Edits", isOn: Binding(get: { skill.locked }, set: { if page.current { page.model.setSkillLocked(skill, locked: $0) } }))
                            .disabled(!page.model.canEditSkills || page.model.locking.contains(skill.name))
                            .accessibilityIdentifier("skill.lock")
                    }
                } footer: {
                    if !page.model.readOnly, skill.supportsLock {
                        InkBotSectionFooter {
                            Text("Locking prevents the agent from editing this skill. You can still edit it yourself.")
                        }
                    }
                }
            }
            Section {
                if !page.current {
                    Text("The agent changed. Reopen this skill from the list.").foregroundStyle(Color.inkBotLabel2)
                } else if let content = page.content, content.length == 0 {
                    Text("No instructions to display.").foregroundStyle(Color.inkBotLabel2)
                } else if let content = page.content {
                    AttributedTextView(text: content).padding(.vertical, dp(8))
                } else if let error = page.error {
                    VStack(alignment: .leading, spacing: dp(8)) {
                        Text("Couldn’t load this skill").font(Font.inkBot(.headline))
                        Text(error).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        Button("Try Again") { page.load() }.inkBotBorderedButtonStyle()
                    }
                    .padding(.vertical, dp(12))
                } else {
                    InkBotDelayedProgressView(label: String(localized: "Loading skill…"), labelFont: Font.inkBot(.body))
                        .padding(.vertical, dp(InkBotSpace.s12))
                }
            } header: { InkBotSectionLabel { Text("Instructions") } }
            if page.skill?.provenance == "hub", !page.model.readOnly {
                Section {
                    // [macpass-settings2] While the gateway removes it (some seconds) the page says so: a greyed button
                    // alone read as a dead click.
                    if page.model.running.contains(page.name) {
                        let busy = HStack(spacing: dp(8)) { ProgressView().controlSize(.small); Text("Uninstalling…").foregroundStyle(Color.inkBotLabel2) }
                        if DeviceWord.isMac {   // where the push button stood, not in a card of its own
                            busy.listRowBackground(Color.clear).listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 0, leading: MacInset.side, bottom: 0, trailing: 0)).inkBotDesktopBareRow()
                        } else {
                            busy
                        }
                    } else {
                    Button("Uninstall", role: .destructive) { page.uninstall() }
                        .disabled(!page.model.canEditSkills)
                        .inkBotMacFormButton(destructive: true)   // [macpass-settings2] a red push button under the form, as Delete Bot
                    }
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        // [macpass-settings2] The readable column and small switch of the list it opens from: the skill's page ran the
        // pane's whole width, its cards 60 pt further left than Skills' own.
        .inkBotSettingsSpacing()
        .inkBotMacForm(settings: settingsPage)
        .listStyle(.insetGrouped)
        .onAppear { if page.content == nil { page.load() } }
        .onChange(of: page.model.isConnected) { _, connected in
            if connected, page.content == nil, page.error != nil { page.load() }
        }
    }
}

// AttributedTextView: App/Pages/PagesMarkdown.swift (integration: the pages and settings streams each wrote one).

/// A gateway result already carries enough information to open its details. Keep its original
/// source and trust level through both the preview and the existing install confirmation.
enum SkillPreview {
    case official(OfficialSkill)
    case hub(HubSkill)

    var name: String {
        switch self {
        case .official(let skill): skill.name
        case .hub(let skill): skill.name
        }
    }

    var identifier: String {
        switch self {
        case .official(let skill): skill.identifier
        case .hub(let skill): skill.identifier
        }
    }
}

final class SkillPreviewController: UIHostingController<InkBotScaledRoot<SkillPreviewView>> {
    init(model: CapabilitiesModel, item: SkillPreview) {
        super.init(rootView: InkBotScaledRoot(SkillPreviewView(model: model, item: item, scope: model.marketScope)))
        title = SkillPresentation.title(item.name)
        navigationItem.largeTitleDisplayMode = .never
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        rootView.model.presenter = self
    }
}

struct SkillPreviewView: View {
    @Bindable var model: CapabilitiesModel
    let item: SkillPreview
    let scope: CapabilitiesModel.MarketScope

    private var current: Bool { model.marketScope == scope && model.isMarketAccount }
    private var installed: Bool {
        if model.skills?.contains(where: { $0.name == item.name }) == true { return true }
        if model.hubInstalled.contains(item.identifier) { return true }
        return model.official?.contains { $0.identifier == item.identifier && $0.installed } == true
    }

    var body: some View {
        List { Group {
            if !current {
                Text("The agent changed. Reopen this skill from the list.").foregroundStyle(Color.inkBotLabel2)
            } else {
                details
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()
        .inkBotMacForm(settings: model.settingsPage)
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("skill.preview")
    }

    @ViewBuilder private var details: some View {
            switch item {
            case .official(let skill):
                ConnectorHeader(title: SkillPresentation.title(skill.name), state: (String(localized: "Official"), .quiet),
                                kind: skill.category.map { SkillPresentation.category($0) }, description: SkillPresentation.purpose(skill.name, description: skill.description),
                                stateID: "skill.preview.official") {
                    SkillIcon(name: skill.name, category: skill.category, size: 54)
                }
            case .hub(let skill):
                ConnectorHeader(title: SkillPresentation.title(skill.name),
                                state: (skill.trustWord, skill.isCommunity ? .warn : .quiet),
                                kind: skill.sourceWord, description: SkillPresentation.purpose(skill.name, description: skill.description), stateID: "skill.preview.source") {
                    SkillIcon(name: skill.name, category: nil, size: 54)
                }
                if let repo = skill.repo, !repo.isEmpty {
                    Section {
                        LabeledContent("Comes from", value: repo)
                    }
                }
            }
            if !DeviceWord.isMac, let example = SkillPresentation.example(item.name) {
                Section {
                    if current, model.canEditSkills, installed,
                       model.skills?.contains(where: { $0.name == item.name && $0.enabled }) == true {
                        ConnectorExamples(examples: [example], identifier: "skills.preview.example") { prompt in
                            guard current, model.canEditSkills, !model.toggling.contains(item.name) else { return }
                            SettingsRouter(services: model.services, navigation: model.presenter?.navigationController)
                                .tryConnectorInChat(profile: scope.profile, prompt: prompt)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } else {
                        VStack(alignment: .leading, spacing: dp(8)) {
                            Text("Example request").font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                            Text(example).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel).textSelection(.enabled)
                        }
                        .padding(.vertical, dp(6))
                    }
                }
            }
            Section {
                if installed {
                    Label("Installed for \(model.botName)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.inkBotGreen)
                } else if model.running.contains(item.identifier) {
                    HStack { ProgressView(); Text("Installing…") }
                } else if model.readOnly {
                    Text("This gateway is read-only. Install from a gateway you can change.")
                } else if !model.isConnected {
                    Text("Waiting for the gateway…")
                } else if let error = model.skillsError, model.skills == nil {
                    Text(error).foregroundStyle(Color.inkBotLabel2)
                    Button("Try Again") { Task { await model.reloadSkills() } }
                } else if model.skills == nil {
                    InkBotDelayedProgressView(label: String(localized: "Loading skills…"), labelFont: Font.inkBot(.body))
                } else {
                    Button("Install for \(model.botName)") {
                        guard current else { return }
                        switch item {
                        case .official(let skill): model.install(skill)
                        case .hub(let skill): model.install(skill)
                        }
                    }
                    .buttonStyle(InkBotButtonStyle(.primary, size: .large, fullWidth: true))
                    .disabled(!model.canEditSkills)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("skill.preview.install")
                }
            } footer: { InkBotSectionFooter {
                if case let .hub(skill) = item, skill.isCommunity {
                    Text("Community skills come from outside Nous. The gateway checks each one before it is installed.")
                } else {
                    Text("Changes apply to new chats.")
                }
            } }
    }
}

// MARK: - Skill names, tasks and artwork

/// Only display labels change. The gateway's name and install identifier remain the routing keys.
nonisolated enum SkillPresentation {
    static func title(_ name: String) -> String {
        switch name.lowercased() {
        case "web-search": String(localized: "Web Search")
        case "pdf-reader": String(localized: "PDF Reader")
        case "pdf-tools": String(localized: "PDF Tools")
        case "notes-helper": String(localized: "Notes Helper")
        case "calendar": String(localized: "Calendar")
        case "apple-notes": String(localized: "Apple Notes")
        case "apple-reminders": String(localized: "Apple Reminders")
        case "findmy": String(localized: "Find My")
        case "github-pr": String(localized: "GitHub PR")
        default: DisplayName.title(name)
        }
    }

    static func category(_ category: String?) -> String {
        let raw = category ?? ""
        switch raw.lowercased() {
        case "dev", "development", "software-development", "software": return String(localized: "Development")
        case "creative", "design": return String(localized: "Creative")
        case "research", "web": return String(localized: "Research")
        case "documents", "document": return String(localized: "Documents")
        case "productivity": return String(localized: "Productivity")
        case "data", "data-science": return String(localized: "Data")
        case "media": return String(localized: "Media")
        case "communication": return String(localized: "Communication")
        case "other", "": return String(localized: "Other")
        default: return DisplayName.title(raw)
        }
    }

    /// Keep custom descriptions intact. A locally authored skill may reuse a built-in name.
    static func purpose(_ name: String, description: String) -> String {
        switch description.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "Search the web and read pages": String(localized: "Search the web and read pages")
        case "Search and read arXiv papers": String(localized: "Search and read arXiv papers")
        case "Review and open pull requests": String(localized: "Review and open pull requests")
        case "Read PDF files": String(localized: "Read PDF files")
        case "A skill this bot learned": String(localized: "A skill this bot learned")
        case "Read and add calendar events": String(localized: "Read and add calendar events")
        case "Drive Blender from chat": String(localized: "Drive Blender from chat")
        case "Private web search": String(localized: "Private web search")
        case "Split, merge and read PDFs": String(localized: "Split, merge and read PDFs")
        case "Fill in and flatten PDF forms": String(localized: "Fill in and flatten PDF forms")
        case "Black out names and numbers in PDFs before you share them":
            String(localized: "Black out names and numbers in PDFs before you share them")
        default: description
        }
    }

    /// An example starts an editable draft. Never insert remote descriptions into a prompt.
    static func example(_ name: String) -> String? {
        switch name.lowercased() {
        case "web-search", "duckduckgo": String(localized: "Find three recent space discoveries and link to the original reports.")
        case "arxiv": String(localized: "Find three arXiv papers on small language models and compare their findings.")
        case "github-pr": String(localized: "Review this pull request and list the tests I should add.")
        case "pdf-reader", "pdf": String(localized: "Summarize this PDF in five points with page numbers.")
        case "pdf-tools": String(localized: "Merge these PDFs in the order I attached them.")
        case "pdf-forms": String(localized: "Which fields in this PDF form still need an answer?")
        case "calendar", "google-calendar": String(localized: "Find a free hour in my calendar tomorrow afternoon.")
        case "notes-helper", "apple-notes": String(localized: "Turn these meeting notes into a checklist with owners.")
        case "apple-reminders": String(localized: "Group my reminders for this week by due date.")
        case "blender-mcp": String(localized: "Create a simple 3D scene with a desk and a reading lamp in Blender.")
        case "xlsx": String(localized: "Group the expenses in this spreadsheet by month and show the totals.")
        case "pptx": String(localized: "Turn this project update into a five-slide presentation.")
        case "docx": String(localized: "Format this text as a one-page project brief.")
        default: nil
        }
    }
}

/// Use a service's own mark only when the skill names it. Generic tasks have offline artwork.
struct SkillIcon: View {
    let name: String
    let category: String?
    var size: CGFloat = 42

    private var brand: String? {
        switch name.lowercased() {
        case "arxiv": "arxiv"
        case "blender", "blender-mcp": "blender"
        case "duckduckgo": "duckduckgo"
        case "apple-notes": "applenotes"
        case "apple-reminders": "applereminders"
        case "findmy", "find-my": "findmy"
        default: nil
        }
    }

    private var connector: String? {
        switch name.lowercased() {
        case "github-pr", "github-issues", "github-actions": return "github"
        default: return ConnectorBrand.resolve(name: name, slugs: [])?.rawValue
        }
    }

    private var artwork: (symbol: String, tint: Color) {
        let key = name.lowercased()
        switch key {
        case "web-search": return ("globe", .blue)
        case "calendar": return ("calendar", .pink)
        case "git-helper": return ("arrow.triangle.branch", .indigo)
        case "weather": return ("cloud.sun.fill", .cyan)
        case "release-notes": return ("megaphone.fill", .purple)
        case "meeting-minutes": return ("person.2.fill", .teal)
        case "trip-planner": return ("airplane", .blue)
        case "image-resize": return ("crop", .purple)
        case "xlsx", "spreadsheet": return ("tablecells", .green)
        case "pptx": return ("rectangle.on.rectangle.angled", .orange)
        case "docx": return ("doc.richtext.fill", .blue)
        default: break
        }
        if key.contains("pdf") { return ("doc.text.fill", .red) }
        if key.contains("note") { return ("note.text", .orange) }
        if key.contains("video") { return ("video.fill", .pink) }
        if key.contains("image") { return ("photo", .teal) }
        let category = category ?? ""
        switch category.lowercased() {
        case "documents": return ("doc.text.fill", .indigo)
        case "dev", "development": return ("chevron.left.forwardslash.chevron.right", .blue)
        default:
            let symbol = SkillCatalogRow.symbol(category: category)
            let guess = symbol == "sparkles" ? ConnectorSymbol.of(name) : symbol
            return (guess == "powerplug" ? "sparkles" : guess,
                    MarketplaceTile.color(for: category.isEmpty ? name : category))
        }
    }

    var body: some View {
        let side = InkBotFont.scaled(size)
        let tile = RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
        Group {
            if let brand {
                let backed = brand == "arxiv" || brand == "blender"
                Image("SkillLogos/\(brand)").renderingMode(.original).resizable().scaledToFit()
                    .padding(backed ? side * 0.11 : 0)
                    .frame(width: side, height: side)
                    .background(backed ? Color.white : Color.clear, in: tile)
                    .clipShape(tile)
                    .overlay {
                        if brand.hasPrefix("apple") || brand == "findmy" { tile.strokeBorder(Color.inkBotStroke, lineWidth: 0.5) }
                    }
            } else if let connector {
                CatalogLogo(name: connector, slugs: [connector], size: size)
            } else {
                let art = artwork
                ZStack {
                    tile.fill(art.tint.gradient)
                    switch name.lowercased() {
                    case "calendar":
                        calendar(side)
                    case "web-search":
                        glyph("globe", side * 0.63).offset(x: -side * 0.05, y: -side * 0.04)
                        glyph("magnifyingglass", side * 0.32, weight: .bold)
                            .padding(side * 0.035).background(Color.indigo, in: Circle())
                            .offset(x: side * 0.19, y: side * 0.19)
                    case "notes-helper":
                        glyph("note.text", side * 0.62)
                        glyph("sparkles", side * 0.33, weight: .bold)
                            .padding(side * 0.025).background(.orange, in: Circle())
                            .offset(x: side * 0.23, y: -side * 0.21)
                    case let slug where slug.contains("pdf"):
                        glyph(slug == "pdf-tools" ? "doc.on.doc.fill" : "doc.fill", side * 0.67)
                        Text(verbatim: "PDF")
                            .font(.system(size: side * 0.20, weight: .black, design: .rounded))  // a11y-font-ok: format mark
                            .foregroundStyle(.white)
                            .padding(.horizontal, side * 0.05)
                            .background(Color(uiColor: UIColor(hex: 0xBF2533)), in: RoundedRectangle(cornerRadius: side * 0.045))
                            .offset(x: -side * 0.07, y: side * 0.08)
                    case "weather":
                        Image(systemName: art.symbol).symbolRenderingMode(.multicolor)
                            .font(.system(size: side * 0.55))   // a11y-font-ok: glyph sized to icon
                    default: glyph(art.symbol, side * 0.52)
                    }
                }
                .frame(width: side, height: side)
            }
        }
        .accessibilityHidden(true)
    }

    private func glyph(_ symbol: String, _ pointSize: CGFloat, weight: Font.Weight = .medium) -> some View {
        Image(systemName: symbol)
            .font(.system(size: pointSize, weight: weight))   // a11y-font-ok: scales with the icon
            .foregroundStyle(.white)
    }

    private func calendar(_ side: CGFloat) -> some View {
        let red = Color(uiColor: UIColor(hex: 0xD7264F))
        return ZStack {
            RoundedRectangle(cornerRadius: side * 0.1).fill(.white)
                .frame(width: side * 0.71, height: side * 0.61)
            ForEach(0..<2, id: \.self) { i in
                Capsule().fill(.white)
                    .frame(width: side * 0.07, height: side * 0.18)
                    .offset(x: side * (i == 0 ? -0.19 : 0.19), y: -side * 0.30)
            }
            VStack(spacing: side * 0.06) {
                Capsule().fill(red).frame(width: side * 0.5, height: side * 0.045)
                ForEach(0..<2, id: \.self) { i in
                    HStack(spacing: side * 0.075) {
                        ForEach(0..<3, id: \.self) { j in
                            Circle().fill(i == 0 && j == 1 ? red : Color.black.opacity(0.68))
                                .frame(width: side * 0.09, height: side * 0.09)
                        }
                    }
                }
            }
        }
        .offset(y: side * 0.03)
    }
}
