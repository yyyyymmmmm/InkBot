// [jobs] New Job / Edit Job (docs/spec/3x-jobs.md §4.3-§4.6): one large sheet for both, the bar every native sheet has
// (✕ leading, the title, a prominent checkmark that becomes a spinner while the gateway answers), a discard
// question for a changed form, and the model picker. The form
// itself is `JobEditorView` (JobEditorView.swift); what it holds and sends is `JobEditorModel` (HermesKit).

import SwiftUI
import UIKit

@MainActor
enum JobEditorSheet {
    nonisolated(unsafe) private static var guardKey: UInt8 = 0

    static func make(model: JobEditorModel, results: JobEditorResults? = nil, head: @escaping (String) -> JSONValue? = { _ in nil },
                     onDone: @escaping (JobEditorModel.Outcome) -> Void) -> UINavigationController {
        let host = JobEditorHostController(model: model, results: results, head: head, onDone: onDone)
        let navigation = ChatSheet.wrap(host, title: model.title, detents: [.large()])
        // On glass at full height too, its pieces glass on it (owner 2026-10-31); the Desktop Look stays solid.
        navigation.sheetPresentationController?.inkBotGlassPage(everyHeight: true)
        host.installClose()
        // A changed form asks before a swipe down closes it (D-J5).
        let guardian = SheetEditGuard(navigation: navigation)
        navigation.presentationController?.delegate = guardian
        objc_setAssociatedObject(navigation, &guardKey, guardian, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return navigation
    }
}

final class JobEditorHostController: UIHostingController<InkBotScaledRoot<JobEditorView>>, EditingPage {
    let model: JobEditorModel
    private let results: JobEditorResults?
    private lazy var moreItem: UIBarButtonItem = {
        let actions = UIDeferredMenuElement.uncached { [weak self] resolve in
            resolve(self?.editorActions() ?? [])
        }
        let item = UIBarButtonItem(image: InkGlyph.barImage("ellipsis"), menu: UIMenu(children: [actions]))
        item.accessibilityLabel = String(localized: "More")
        item.accessibilityIdentifier = "job.editor.more"
        return item
    }()
    private let onDone: (JobEditorModel.Outcome) -> Void
    private var saveItem: UIBarButtonItem!
    private var loaded = false

    init(model: JobEditorModel, results: JobEditorResults? = nil, head: @escaping (String) -> JSONValue?, onDone: @escaping (JobEditorModel.Outcome) -> Void) {
        self.model = model
        self.results = results
        self.onDone = onDone
        super.init(rootView: InkBotScaledRoot(JobEditorView(model: model, pickModel: {})))
        results?.controller = self
        rootView = InkBotScaledRoot(JobEditorView(model: model,
                                 pickModel: { [weak self] in self?.pushModelPicker() },
                                 head: head, results: results))
        title = model.title
        let save = UIAction { [weak self] _ in self?.save() }
        saveItem = DeviceWord.isMac
            ? UIBarButtonItem(title: model.actionTitle, primaryAction: save)
            : UIBarButtonItem(image: UIImage(systemName: "checkmark"), primaryAction: save)
        saveItem.accessibilityLabel = model.actionTitle
        saveItem.style = .prominent
        saveItem.accessibilityIdentifier = "job.editor.save"
        navigationItem.rightBarButtonItem = saveItem
        navigationItem.backButtonDisplayMode = .minimal
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var hasChanges: Bool { model.isDirty }
    var isSaving: Bool { model.saving }

    /// ✕ (after `ChatSheet.wrap`): a pristine form closes at once, a changed one asks, a saving one holds.
    func installClose() {
        // [mac] Stress test 2026-10-28 #55: a form beside Save closes with Cancel on the leading edge on the Mac.
        let close = UIBarButtonItem.inkBotClose(DeviceWord.isMac ? .cancel : .close, action: UIAction { [weak self] _ in
            guard let self else { return }
            self.view.endEditing(true)
            self.confirmLeaving { [weak self] in self?.dismiss(animated: true) }
        })
        close.accessibilityIdentifier = "sheet.close"
        navigationItem.inkBotPlaceFormClose(close)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "job.editor"
        view.backgroundColor = InkBotPalette.sheetPage
        observeForm()
        observeJobs()
        refreshBar()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !loaded {
            loaded = true
            Task { await model.load() }
        }
    }

    // MARK: Bar

    private func editorActions() -> [UIMenuElement] {
        guard let detail = results?.detail, let job = detail.job, detail.actions.canEdit,
              !model.saving, !model.isDirty, !detail.store.isBusy(job) else { return [] }
        let paused = JobActions.isPaused(job)
        let running = detail.store.showsRunning(job) || JobWords.runIsOut(job)
        let run = UIAction(title: String(localized: "Run Now"), image: UIImage(systemName: "bolt"),
                           attributes: running ? .disabled : []) { [weak detail] _ in detail?.run() }
        run.accessibilityIdentifier = "job.editor.run"
        let toggle = UIAction(title: paused ? String(localized: "Resume") : String(localized: "Pause"),
                              image: UIImage(systemName: paused ? "play" : "pause")) { [weak detail] _ in detail?.togglePause() }
        toggle.accessibilityIdentifier = "job.editor.pause"
        let delete = UIAction(title: String(localized: "Delete Job"), image: UIImage(systemName: "trash"),
                              attributes: .destructive) { [weak detail] _ in detail?.delete() }
        delete.accessibilityIdentifier = "job.editor.delete"
        return [run, toggle, UIMenu(options: .displayInline, children: [delete])]
    }

    private var allowsChange: Bool {
        guard let detail = results?.detail else { return true }
        guard let job = detail.job, detail.actions.canEdit else { return false }
        return !detail.store.isBusy(job)
    }

    private func observeForm() {
        withObservationTracking {
            _ = allowsChange
            _ = model.canSave
            _ = model.saving
            _ = model.isDirty
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.refreshBar()
                self.observeForm()
            }
        }
    }

    /// The job changed elsewhere (`cron.changed`, a refresh): an untouched form takes the new values (D-J12).
    private func observeJobs() {
        guard model.isEdit else { return }
        withObservationTracking {
            _ = model.store.jobs
            if results != nil { _ = model.store.listReads }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let job = self.model.job, let fresh = self.model.store.job(key: job.key), fresh != job { self.model.absorb(fresh) }
                self.observeJobs()
                // A scope change can hide a job. Only the gateway can confirm it was removed.
                if let detail = self.results?.detail, detail.leftTheList, let job = detail.lastJob,
                   case .some(.none) = await detail.store.reload(job) {
                    self.closeRemovedJob()
                }
            }
        }
    }

    private func closeRemovedJob() {
        guard let navigation = navigationController, !navigation.isBeingDismissed,
              let presenter = navigation.presentingViewController else { return }
        results?.detail.removed = true
        presenter.dismiss(animated: true) {
            PagesHUD.show(String(localized: "Job Removed"), symbol: "trash", from: presenter)
        }
    }

    private func refreshBar() {
        if model.saving {
            if navigationItem.rightBarButtonItem === saveItem {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                let item = UIBarButtonItem(customView: spinner)
                item.accessibilityIdentifier = "job.editor.saving"
                item.accessibilityLabel = String(localized: "Saving")
                navigationItem.rightBarButtonItem = item
            }
        } else if results != nil && !model.isDirty {
            if navigationItem.rightBarButtonItem !== moreItem { navigationItem.rightBarButtonItem = moreItem }
            moreItem.isEnabled = allowsChange
        } else {
            if navigationItem.rightBarButtonItem !== saveItem { navigationItem.rightBarButtonItem = saveItem }
            if DeviceWord.isMac {
                saveItem.setProminentEnabled(model.canSave)
            } else {
                // setProminentEnabled replaces disabled items with their title. This item has only an image.
                saveItem.isEnabled = model.canSave && allowsChange
                saveItem.style = saveItem.isEnabled ? .prominent : .plain
            }
        }
        navigationItem.leftBarButtonItem?.isEnabled = !model.saving
        if let navigation = navigationController {
            EditingGuard.refreshLock(navigation)
            if model.saving { EditingGuard.dropQuestion() }
        }
    }

    // MARK: Save

    override var keyCommands: [UIKeyCommand]? {
        let command = UIKeyCommand(title: model.actionTitle, action: #selector(saveFromKeyboard), input: "\r", modifierFlags: .command)
        command.wantsPriorityOverSystemBehavior = true
        return [command]
    }

    override var canBecomeFirstResponder: Bool { true }

    @objc private func saveFromKeyboard() { save() }

    /// One write for any number of taps. An unchanged edit sends nothing; an incomplete form says what is missing.
    private func save() {
        guard !model.saving, allowsChange else { return }
        if model.isEdit && model.isComplete && model.updates() == nil { return }
        view.endEditing(true)
        Task { [weak self] in
            guard let self else { return }
            guard !self.model.saving, self.allowsChange else { return }
            let outcome = await self.model.save()
            switch outcome {
            case .failed:
                PagesHaptics.error()
                if let navigation = self.navigationController, navigation.topViewController !== self {
                    navigation.popToViewController(self, animated: true)
                }
                if let reason = self.model.failure {
                    _ = InkBotAnnounce.say(String(localized: "Couldn’t save the job. \(reason)"))
                }
            case .created, .saved:
                let done = self.onDone
                self.refreshBar()
                (self.navigationController ?? self).dismiss(animated: true) { done(outcome) }
            }
        }
    }

    // MARK: Pickers

    private func pushModelPicker() {
        guard !model.saving, navigationController?.topViewController === self else { return }
        view.endEditing(true)
        if model.modelsState == .failed { Task { await model.reloadModels() } }
        navigationController?.pushViewController(JobModelPickerViewController(model: model), animated: true)
    }

}

// MARK: - Pushed pickers

@MainActor @Observable
final class JobPickerQuery {
    var text = ""
}

/// A picker pushed inside the sheet: small title, the system back button, a search field when the list is long.
class JobPickerController: UIHostingController<InkBotScaledRoot<AnyView>>, UISearchResultsUpdating {
    let query = JobPickerQuery()

    init(title: String, root: AnyView) {
        super.init(rootView: InkBotScaledRoot(root))
        self.title = title
        navigationItem.largeTitleDisplayMode = .never
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.sheetPage
    }

    func setSearch(_ shown: Bool, placeholder: String) {
        guard shown != (navigationItem.searchController != nil) else { return }
        if shown {
            let search = UISearchController(searchResultsController: nil)
            search.obscuresBackgroundDuringPresentation = false
            search.searchResultsUpdater = self
            search.searchBar.placeholder = placeholder
            navigationItem.searchController = search
            navigationItem.hidesSearchBarWhenScrolling = false
        } else {
            navigationItem.searchController = nil
            query.text = ""
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        if text != query.text { query.text = text }
    }

    func picked() {
        PagesHaptics.selection()
        navigationItem.searchController?.isActive = false
        navigationController?.popViewController(animated: true)
    }
}

final class JobModelPickerViewController: JobPickerController {
    private let model: JobEditorModel

    init(model: JobEditorModel) {
        self.model = model
        super.init(title: String(localized: "Model"), root: AnyView(EmptyView()))
        rootView = InkBotScaledRoot(AnyView(JobModelPickerView(model: model, query: query) { [weak self] in self?.picked() }))
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "job.editor.models"
        observe()
    }

    /// The mobile selector searches all available providers, even in a small catalog.
    private func observe() {
        let count = withObservationTracking { model.providers.reduce(0) { $0 + $1.models.count } } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        setSearch(count > (DeviceWord.isMac ? 20 : 0), placeholder: String(localized: "Search Models"))
    }
}

/// A row with a trailing checkmark, the whole row the button.
struct JobCheckRow: View {
    var title: String
    var note: String?
    var checked: Bool
    var enabled = true
    /// A mark before the words (a platform, a bot's face, a template's symbol).
    var icon: AnyView?
    var identifier: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(12)) {
                if let icon { icon.opacity(enabled ? 1 : 0.5) }
                VStack(alignment: .leading, spacing: dp(2)) {
                    Text(title)
                        .foregroundStyle(enabled ? Color.inkBotLabel : Color.inkBotLabel3)
                        .multilineTextAlignment(.leading)
                    if let note, !note.isEmpty {
                        Text(note).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if checked {
                    Image(systemName: "checkmark")
                        .font(Font.inkBot(.body, weight: .semibold))
                        .foregroundStyle(Color.inkBotTint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, note?.isEmpty == false ? dp(4) : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(checked ? String(localized: "selected") : (note ?? ""))
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
        .disabled(!enabled)   // after the accessibility element, so VoiceOver says "dimmed"
    }
}

/// Projects and scheduled jobs share the gateway's signed-in, explicit-only directory.
/// Their pick closures remain separate so a project preference cannot change a job.
struct ScopedModelRows: View {
    let providers: [JobModelProvider]
    let query: String
    let current: JobModelChoice?
    let prefix: String
    let choose: (JobModelChoice) -> Void
    @State private var provider = ""

    var body: some View {
        let groups = providers.map { source in
            ModelSourceGroup(id: source.slug,
                             name: ProviderPrefs.active.providerName(source.slug) ?? ModelNames.plainProviderName(source.name),
                             models: source.models)
        }
        let names = providers.flatMap { source in source.models.map { ModelNames.displayModelName($0, provider: source.slug) } }
        let repeated = Set(Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys)
        ModelSourceGroups(groups: groups, query: query, provider: $provider,
                          displayName: { ModelNames.displayModelName($1, provider: $0) }) { slug, id in
            let name = ModelNames.displayModelName(id, provider: slug)
            let choice = JobModelChoice(provider: slug, model: id)
            return JobCheckRow(title: name, note: repeated.contains(name) ? id : nil, checked: current == choice,
                               icon: DeviceWord.isMac ? nil : AnyView(ModelSettingsIcon(provider: slug)),
                               identifier: "\(prefix).\(slug).\(id)") { choose(choice) }
        }
        .onChange(of: providers.map(\.slug), initial: true) { _, slugs in
            guard !slugs.contains(provider) else { return }
            let initial = current?.provider ?? ""
            provider = slugs.contains(initial) ? initial : slugs.first ?? ""
        }
    }
}

struct JobModelPickerView: View {
    var model: JobEditorModel
    var query: JobPickerQuery
    var done: () -> Void

    private func choose(_ choice: JobModelChoice?) {
        model.form.model = choice
        done()
    }

    var body: some View {
        let words = query.text.pgTrim.lowercased()
        let providers = model.providers
        List {
            if words.isEmpty {
                Section {
                    JobCheckRow(title: String(localized: "Default (global model)"), checked: model.form.model == nil, identifier: "job.editor.model.default") { choose(nil) }
                } footer: { InkBotSectionFooter {
                    Text("Uses whatever model this bot is set to.")
                } }
                if let pinned = model.unlistedModel {
                    Section {
                        JobCheckRow(title: ModelNames.displayModelName(pinned.model, provider: pinned.provider), note: pinned.model, checked: true,
                                    identifier: "job.editor.model.current") { choose(pinned) }
                    } header: { InkBotSectionLabel { Text("Current") } }
                }
            }
            switch model.modelsState {
            case .loading:
                Section { HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, dp(6)) }
            case .failed:
                Section {
                    Text("Couldn’t load the models.").foregroundStyle(Color.inkBotLabel2)
                    Button("Try Again") { Task { await model.reloadModels() } }
                        .accessibilityIdentifier("job.editor.models.retry")
                }
            case .loaded:
                ScopedModelRows(providers: providers, query: query.text, current: model.form.model, prefix: "job.editor.model") { choose($0) }
            }
        }
        .listStyle(.insetGrouped)
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
    }
}
