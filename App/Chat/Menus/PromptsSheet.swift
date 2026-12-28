// ⋯ › Prompts: the prompt library (`PromptLibrary`, on this device, shared by every bot and chat). A tap puts a prompt in
// the message box and closes the sheet; + writes a new one; Edit deletes and reorders; the message being written can be
// saved from the top row. A prompt's hold menu: Put in Message Box, Edit…, Copy, Delete.

import SwiftUI
import UIKit

@MainActor
enum PromptsSheet {
    /// `draft`: the message box's text now (offered as "Save Current Message"); `insert` puts a prompt in it.
    static func make(library: PromptLibrary = .shared, draft: String, insert: @escaping (String) -> Void) -> UINavigationController {
        let model = PromptsPageModel(library: library, draft: draft, insert: insert)
        let page = MorePageController(title: String(localized: "Prompts"), identifier: "prompts.page", PromptsView(model: model))
        model.host = page
        page.retained = [model]
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak model] _ in model?.edit(nil) })
        add.accessibilityIdentifier = "prompts.add"
        add.accessibilityLabel = String(localized: "New Prompt")
        let edit = UIBarButtonItem(title: String(localized: "Edit"), primaryAction: UIAction(title: String(localized: "Edit")) { [weak model] _ in model?.editing.toggle() })
        edit.accessibilityIdentifier = "prompts.edit"
        page.navigationItem.rightBarButtonItems = [add, edit]
        followEdit(edit, add: add, model: model)
        let nav = ChatSheet.wrap(page, title: String(localized: "Prompts"))
        SheetStyle.prepareMacDismissal(nav)
        return nav
    }

    /// Edit shows only while there is something to edit, and reads Done (prominent) while editing; emptying the list in
    /// Edit ends it. Kept up to date for as long as the button and model live.
    static func followEdit(_ edit: UIBarButtonItem, add: UIBarButtonItem? = nil, model: PromptsPageModel) {
        withObservationTracking {
            model.endEditingIfEmpty()
            look(edit, model: model)
            // [Mac UI check 2026-11-13] V25: on the Mac the empty page's New Prompt… is the one way in while there are no
            // prompts; the bar's + comes with the first one (one place per action).
            if DeviceWord.isMac { add?.isHidden = model.prompts.isEmpty }
        } onChange: { [weak edit, weak add, weak model] in
            Task { @MainActor in
                guard let edit, let model else { return }
                followEdit(edit, add: add, model: model)
            }
        }
    }

    static func look(_ edit: UIBarButtonItem, model: PromptsPageModel) {
        edit.isHidden = !model.showsEdit
        edit.title = model.editing ? String(localized: "Done") : String(localized: "Edit")
        edit.style = model.editing ? .prominent : .plain
    }
}

@MainActor @Observable
final class PromptsPageModel {
    @ObservationIgnored let library: PromptLibrary
    @ObservationIgnored weak var host: UIViewController?
    @ObservationIgnored private let insertText: (String) -> Void
    let draft: String
    var editing = false

    init(library: PromptLibrary, draft: String, insert: @escaping (String) -> Void) {
        self.library = library
        self.draft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        self.insertText = insert
    }

    var prompts: [SavedPrompt] { library.prompts }
    var offersDraft: Bool { !draft.isEmpty && !library.contains(text: draft) }

    func use(_ prompt: SavedPrompt) {
        Haptics.play(.selection)
        let text = prompt.text
        guard let host else { insertText(text); return }
        MenusSheet.close(host) { [insertText] in insertText(text) }
    }

    func saveDraft() {
        library.add(text: draft)
        Haptics.play(.success)
        InkBotAnnounce.say(String(localized: "Saved to Prompts"))
    }

    /// The editor, for `prompt` or (nil) a new one.
    func edit(_ prompt: SavedPrompt?) {
        let editor = PromptEditorViewController(prompt: prompt) { [library] title, text in
            if let prompt { library.update(prompt.id, title: title, text: text) } else { library.add(title: title, text: text) }
        }
        host?.navigationController?.pushViewController(editor, animated: true)
    }

    func copy(_ prompt: SavedPrompt) {
        UIPasteboard.general.string = prompt.text
        Haptics.play(.success)
        InkBotToast.copied(over: host?.view)
    }

    /// Edit is offered only while there are prompts.
    var showsEdit: Bool { !prompts.isEmpty }

    /// The last prompt deleted in Edit ends Edit (there is nothing left to edit).
    func endEditingIfEmpty() {
        if prompts.isEmpty && editing { editing = false }
    }

    func delete(_ prompt: SavedPrompt) { delete(ids: [prompt.id]) }
    func delete(at offsets: IndexSet) { delete(ids: Set(offsets.map { prompts[$0].id })) }

    /// Every delete (hold menu, swipe, Edit) goes at once and offers "Deleted “Title” · Undo" for 8 s, which puts the
    /// prompts back where they were.
    private func delete(ids: Set<UUID>) {
        let gone = library.delete(ids)
        guard !gone.isEmpty else { return }
        UndoPill.show(label: Self.deletedLabel(gone), duration: 8, in: host?.navigationController ?? host) { [library] in
            library.restore(gone)
        }
    }

    static func deletedLabel(_ gone: [DeletedPrompt]) -> String {
        gone.count == 1 ? String(localized: "Deleted “\(gone[0].prompt.displayTitle)”") : String(localized: "Deleted \(gone.count) Prompts")
    }
    func move(from: IndexSet, to: Int) { library.move(from: from, to: to) }
}

struct PromptsView: View {
    @Bindable var model: PromptsPageModel

    var body: some View {
        List {
            if model.offersDraft && !model.editing {
                Section {
                    Button { model.saveDraft() } label: {
                        Label("Save Current Message", systemImage: "square.and.arrow.down").foregroundStyle(Color.inkBotTint)
                    }
                    .accessibilityIdentifier("prompts.saveDraft")
                } footer: { InkBotSectionFooter {
                    Text(model.draft).lineLimit(2).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                } }
                .inkBotSheetRows()
            }
            if model.prompts.isEmpty {
                if !centred {   // [mac] Stress test 2026-10-28 round 9: else drawn over the List, centred (below)
                    emptyState
                    .inkBotMacEmptyPlacement()   // [mac] Stress test 2026-10-28 #9: the one lift, centred in the sheet, no box
                    .inkBotMacListedEmptyState(above: model.offersDraft && !model.editing ? 140 : 40)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("prompts.empty")
                }
            } else {
                Section {
                    ForEach(model.prompts) { prompt in
                        promptRow(prompt)
                    }
                    .onDelete { model.delete(at: $0) }
                    .onMove { model.move(from: $0, to: $1) }
                } footer: { InkBotSectionFooter {
                    Text("A \(DeviceWord.tap) puts the prompt in the message box. Kept on this \(DeviceWord.name), for every bot and chat.")
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                } }
                .inkBotSheetRows()
            }
        }
        .environment(\.editMode, Binding(get: { model.editing ? .active : .inactive },
                                         set: { model.editing = $0.isEditing }))
        // [mac] Stress test 2026-10-31: with no sections the iOS look's List drew white, where every other sheet is the
        // grouped page's grey; the page colour itself while it is empty (the closest scroll background wins).
        // [mac-audit] Owner 2026-11-02 #8: otherwise, on the Mac, nothing is said here. An `.automatic` here was the
        // closest too, so it won over `inkBotGroupedPage`'s hidden one: the Desktop Look's sheet (and a dark or coloured
        // page's) was iOS's grey under its bar. The iPhone keeps its `.automatic`.
        .modifier(MacEmptyPromptsPage(on: macEmptyPage))
        .inkBotGroupedPage()
        .listStyle(.insetGrouped)
        .overlay {
            // [mac] Stress test 2026-10-28 round 9: with nothing else in the sheet the state stands over the empty List,
            // centred in the room under the bar (as a row it sat 53 pt under the bar with 165 pt under its button).
            if centred {
                emptyState.accessibilityIdentifier("prompts.empty")
            }
        }
        .accessibilityIdentifier("prompts.list")
    }

    @ViewBuilder private func promptRow(_ prompt: SavedPrompt) -> some View {
        let row = Button { model.use(prompt) } label: { SavedPromptRow(prompt: prompt) }
            .contextMenu {
                Button { model.use(prompt) } label: { Label("Put in Message Box", systemImage: "text.insert") }
                Button { model.edit(prompt) } label: { Label("Edit…", systemImage: "pencil") }
                Button { model.copy(prompt) } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button(role: .destructive) { model.delete(prompt) } label: { Label("Delete", systemImage: "trash") }
            }
            .accessibilityIdentifier("prompts.row.\(prompt.displayTitle)")
        let edit = SwipeCommand(String(localized: "Edit"), "pencil", InkBotPalette.actionBlue) { model.edit(prompt) }
        if UIDevice.current.userInterfaceIdiom != .phone {
            row.springSwipeActions(edge: .leading) { edit }
                .springDelete { model.delete(prompt) }
        } else if model.editing {
            row
        } else {
            row.buttonStyle(.plain).deleteDisabled(true)
                .springSwipeActions(receipt: String(localized: "Deleted")) {
                    SwipeCommand(String(localized: "Delete"), "trash", InkBotPalette.actionRed,
                                 role: .destructive) { model.delete(prompt) }
                    edit
                }
        }
    }

    /// [mac] Stress test 2026-10-28 round 9: the Mac's empty state is drawn over the List, centred, when the sheet has
    /// nothing else (no Save Current Message row above it).
    /// [glass-design] The iOS look's too (`SheetEmptyState`), so it sits in the middle of the sheet as Commands' does.
    private var macEmptyPage: Bool { DeviceWord.isMac && !Theme.isDesktop && model.prompts.isEmpty }

    private var centred: Bool {
        (DeviceWord.isMac || GlassSheetKit.designed) && model.prompts.isEmpty && !(model.offersDraft && !model.editing)
    }

    private var emptyWords: String {
        // [empty-tidy] Owner 2026-11-10 (design pick 9): what the page is for, in a line; New Prompt is the button under it.
        String(localized: "Keep the prompts you use often here. A \(DeviceWord.tap) puts one in the message box.")
    }

    /// [design-study step 2] The one empty state (`InkBotEmptyStateView`) in every look: symbol, title, line and New Prompt
    /// (the Mac's "New Prompt…" opens a form, as New Job… does). On the glass the button is the sheets' solid action.
    @ViewBuilder private var emptyState: some View {
        InkBotEmptyStateView(symbol: "text.book.closed", title: String(localized: "No Prompts Yet"), text: emptyWords, placement: .row) {
            if GlassSheetKit.designed {
                Button("New Prompt") { model.edit(nil) }.inkBotSheetActionButtonStyle()
            } else {
                Button(DeviceWord.isMac ? "New Prompt…" : "New Prompt") { model.edit(nil) }.inkBotBorderedButtonStyle()
            }
        }
    }
}

struct SavedPromptRow: View {
    var prompt: SavedPrompt
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(prompt.displayTitle)
                .font(Font.inkBot(.body, weight: .medium))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(size.isAccessibilitySize ? nil : 2)
            if !prompt.preview.isEmpty {
                Text(prompt.preview)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(size.isAccessibilitySize ? 4 : 2)
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, dp(4))
        .frame(maxWidth: .infinity, minHeight: dp(44), alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// New Prompt / Edit Prompt: an optional title and the prompt's words; Save once there are words. Typed changes hold the
/// sheet open; Cancel and Escape ask before throwing them away.
final class PromptEditorViewController: UIViewController, UITextViewDelegate, UITextFieldDelegate, EscapeCancelling {
    private var finished = false
    private var composing: Bool { titleField.markedTextRange != nil || textView.markedTextRange != nil }
    private let prompt: SavedPrompt?
    private let onSave: (String, String) -> Void
    private let card = UIView()
    private let titleField = UITextField()
    private let textView = UITextView()
    private let placeholder = UILabel()
    private var save: UIBarButtonItem?

    init(prompt: SavedPrompt?, onSave: @escaping (_ title: String, _ text: String) -> Void) {
        self.prompt = prompt
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = prompt == nil ? String(localized: "New Prompt") : String(localized: "Edit Prompt")
        view.backgroundColor = InkBotPalette.sheetPage   // [glass-design] the glass shows around the card at half height
        navigationItem.hidesBackButton = true
        let cancel = UIBarButtonItem.inkBotClose(.cancel, action: UIAction { [weak self] _ in self?.cancel() })
        cancel.accessibilityIdentifier = "prompt.cancel"
        navigationItem.inkBotPlaceFormClose(cancel)
        // [Mac UI check 2026-11-13] L5: a titled Save, so the bar's disabled stand-in can say "Save" as Edit Bot's does
        // (`setProminentEnabled`); the system's disabled prominent Save was white on pale grey in the light look.
        let save = UIBarButtonItem(title: String(localized: "Save"), primaryAction: UIAction(title: String(localized: "Save")) { [weak self] _ in self?.commit() })
        save.style = .prominent
        save.accessibilityIdentifier = "prompt.save"
        navigationItem.rightBarButtonItem = save
        self.save = save

        #if targetEnvironment(macCatalyst)
        // [mac] Mac polish #87: the sheets' solid card in the iOS look (white in light, as Tool Calls' rows), not the
        // grouped page's lavender-grey; the Desktop Look's outline and 4 pt corners (it had no box, only the rule).
        paintCard()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self]) { (editor: PromptEditorViewController, _) in editor.paintCard() }
        #else
        // [glass-design] The sheets' solid card in the iOS look (the grouped card it had matched the grouped page, so the
        // fields had no visible card at all); the Desktop Look keeps its card.
        card.backgroundColor = GlassSheetKit.designed ? InkBotPalette.sheetCard : InkBotPalette.groupedCard
        card.layer.cornerRadius = GlassSheetKit.designed ? GlassSheetKit.cardRadius : 12
        card.layer.cornerCurve = .continuous
        card.inkBotGlassEdge()
        #endif
        // [glass-design] Placeholders in the card's faintest readable ink (label 3 read 2.5:1 on the card).
        titleField.attributedPlaceholder = NSAttributedString(string: String(localized: "Title (optional)"), attributes: [.foregroundColor: InkBotPalette.cardNote])
        titleField.text = prompt?.title
        titleField.font = InkBotFont.preferred(.body)
        titleField.adjustsFontForContentSizeCategory = true
        titleField.textColor = InkBotPalette.label
        titleField.clearButtonMode = .whileEditing
        titleField.returnKeyType = .next
        titleField.accessibilityIdentifier = "prompt.title"
        titleField.delegate = self
        titleField.addAction(UIAction { [weak self] _ in self?.textChanged() }, for: .editingChanged)
        let rule = UIView()
        rule.backgroundColor = InkBotPalette.separator
        textView.text = prompt?.text
        textView.font = InkBotFont.preferred(.body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = InkBotPalette.label
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: dp(10), left: 0, bottom: dp(10), right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        textView.accessibilityIdentifier = "prompt.text"
        textView.accessibilityLabel = String(localized: "Prompt")
        placeholder.text = String(localized: "Write the prompt…")
        placeholder.font = InkBotFont.preferred(.body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = InkBotPalette.cardNote
        placeholder.isAccessibilityElement = false     // the look of a placeholder; the text view says "Prompt"

        for v in [card, titleField, rule, textView, placeholder] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(card)
        card.addSubview(titleField)
        card.addSubview(rule)
        card.addSubview(textView)
        card.addSubview(placeholder)
        let guide = view.keyboardLayoutGuide
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: dp(16)),
            card.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: guide.topAnchor, constant: -dp(16)),
            titleField.topAnchor.constraint(equalTo: card.topAnchor, constant: dp(6)),
            titleField.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: dp(16)),
            titleField.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -dp(16)),
            titleField.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            rule.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: dp(2)),
            rule.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: dp(16)),
            rule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: InkBotShape.pixel(traitCollection.displayScale)),
            textView.topAnchor.constraint(equalTo: rule.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: dp(16)),
            textView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -dp(16)),
            textView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -dp(4)),
            placeholder.topAnchor.constraint(equalTo: textView.topAnchor, constant: dp(10)),
            placeholder.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: textView.trailingAnchor),
        ])
        textChanged()
    }

    #if targetEnvironment(macCatalyst)
    private func paintCard() {
        let desktop = Theme.isDesktop
        card.backgroundColor = desktop ? .clear : InkBotPalette.sheetCard
        card.layer.cornerRadius = desktop ? DesktopRows.radius : GlassSheetKit.cardRadius
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = desktop ? InkBotShape.hairline : 0
        card.layer.borderColor = desktop ? InkBotPalette.stroke.resolvedColor(with: traitCollection).cgColor : nil
    }
    #endif

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SheetStyle.routeDismissal(of: self)
        if let sheet = navigationController?.sheetPresentationController, sheet.selectedDetentIdentifier != .large {
            sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
        }
        textView.becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent { navigationController?.isModalInPresentation = false }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if !composing { textView.becomeFirstResponder() }
        return false
    }

    func textFieldDidChangeSelection(_ textField: UITextField) { textChanged() }
    func textViewDidChangeSelection(_ textView: UITextView) { textChanged() }
    func textViewDidChange(_ textView: UITextView) { textChanged() }

    /// Anything typed that the saved prompt (or an empty new one) doesn't have.
    private var edited: Bool {
        (titleField.text ?? "") != (prompt?.title ?? "") || (textView.text ?? "") != (prompt?.text ?? "")
    }

    private func textChanged() {
        let empty = textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholder.isHidden = !textView.text.isEmpty
        guard !finished else { return }
        save?.setProminentEnabled(!empty && !composing)   // [Mac UI check 2026-11-13] L5: disabled reads as Edit Bot's Save does
        navigationController?.isModalInPresentation = edited || composing
    }

    private func cancel() {
        guard !finished, presentedViewController == nil, navigationController?.topViewController === self else { return }
        guard edited else { finish(); return }
        let alert = UIAlertController(title: String(localized: "Discard Changes?"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Discard Changes"), style: .destructive) { [weak self] _ in
            self?.finish()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Keep Editing"), style: .cancel))
        present(alert, animated: true)
    }

    private func finish() {
        guard !finished, navigationController?.topViewController === self else { return }
        finished = true
        navigationController?.isModalInPresentation = false
        navigationController?.popViewController(animated: true)
    }

    override var keyCommands: [UIKeyCommand]? {
        guard !finished, !composing, presentedViewController == nil else { return [] }
        var keys = [UIKeyCommand.inkBotSheetEscape(#selector(escapeKey))]
        if save?.isEnabled == true { keys.append(.save(String(localized: "Save"), #selector(saveFromKeyboard))) }
        return keys
    }
    @objc private func escapeKey() { _ = escapeCancel() }
    func escapeCancel() -> Bool {
        if !composing { cancel() }
        return true
    }
    override func accessibilityPerformEscape() -> Bool { escapeCancel() }
    override var canBecomeFirstResponder: Bool { true }
    @objc private func saveFromKeyboard() { commit() }

    private func commit() {
        let text = textView.text ?? ""
        guard !finished, !composing, presentedViewController == nil, navigationController?.topViewController === self,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let title = titleField.text ?? ""
        finish()
        onSave(title, text)
        Haptics.play(.success)
    }
}

/// [mac] The empty iOS-look sheet's page: the List's own background hidden and the sheet's page drawn (see the call);
/// on the Mac otherwise `inkBotGroupedPage` decides.
private struct MacEmptyPromptsPage: ViewModifier {
    let on: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if on {
            content
                .scrollContentBackground(.hidden)
                .background { Color(uiColor: InkBotPalette.sheetPage).ignoresSafeArea() }
        } else if DeviceWord.isMac {
            content
        } else {
            content.scrollContentBackground(.automatic)
        }
    }
}
