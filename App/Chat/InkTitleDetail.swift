import UIKit

/// The compact label never participates in copying, editing or saving. A preview
/// stays bound to the item that opened it, even if the active account changes.
@MainActor final class InkTitleDetail: UIViewController, UITextViewDelegate {
    typealias Save = @MainActor (String) async throws -> String

    private struct Edit {
        let current: String
        var prefill: String?
        let identifier: String
        var owner: String?
        var isAgent = false
        let save: Save

        var unnamed: Bool { !isAgent && ChatMenus.isUnnamed(current) }
        var initial: String { prefill ?? (unnamed ? "" : current) }

        func accepts(_ value: String) -> Bool {
            guard value != current.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            if isAgent { return !value.isEmpty }
            return !unnamed || !ChatMenus.isUnnamed(value)
        }
    }

    private static var agentCaption: String { String(localized: "inkbot.space.rename", defaultValue: "Agent name") }
    private static var chatCaption: String { String(localized: "inkbot.title.chat", defaultValue: "Chat name") }

    static func present(app: AppModel, screen: ChatViewController) {
        guard let live = screen.session as? LiveChatSession, app.account?.id == live.account.id,
              screen.presentedViewController == nil, screen.inkSpaceSourceView != nil else { return }
        var edit: Edit?
        if screen.inkSpaceUsesAgentName {
            let profile = live.profile.isEmpty ? "default" : live.profile
            if let bot = app.botStore?.bot(named: profile) {
                edit = agentEdit(app: app, bot: bot, onSaved: {})
            }
        } else if let menus = screen.menus {
            edit = chatEdit(menus)
        }
        let page = InkTitleDetail(preview: screen.inkSpaceFullTitle, edit: edit)
        page.title = screen.inkSpaceDisplaysAgent ? agentCaption : chatCaption
        page.show(from: screen)
    }

    static func renameAgent(app: AppModel, bot: Bot, from host: UIViewController, onSaved: @escaping () -> Void) {
        guard let edit = agentEdit(app: app, bot: bot, onSaved: onSaved) else { return }
        InkTitleDetail(preview: nil, edit: edit).show(from: host)
    }

    private static func agentEdit(app: AppModel, bot: Bot, onSaved: @escaping () -> Void) -> Edit? {
        guard let account = app.account, !account.isOpenClaw, app.botEditing?.isReadOnly == false else { return nil }
        let accountID = account.id
        return Edit(current: bot.name, identifier: "inkbot.space.rename", isAgent: true) { [weak app] name in
            guard let app, app.account?.id == accountID, let current = app.botStore?.bot(named: bot.id),
                  let editing = app.botEditing, !editing.isReadOnly else { throw MenusError.offline }
            let result = try await editing.saveEdit(current, title: name, description: nil)
            guard result.titleApplied != false else { throw MenusError(result.reason ?? BotWriteError.notSavedReason) }
            if app.account?.id == accountID { onSaved() }
            return name
        }
    }

    private static func chatEdit(_ menus: ChatMenus, prefill: String? = nil) -> Edit? {
        guard menus.menuBarRow(.rename) != nil, let actions = menus.session as? ChatSessionActions else { return nil }
        let accountID = menus.live?.account.id
        let app = menus.host as? AppModel
        guard app?.readOnlyGateway != true else { return nil }
        return Edit(current: menus.session.title, prefill: prefill, identifier: "rename.field",
                    owner: menus.menuState().owner) { [weak menus, weak app] value in
            guard let menus, menus.menuBarRow(.rename) != nil, app?.readOnlyGateway != true,
                  app == nil || app?.account?.id == accountID else { throw MenusError.offline }
            return try await actions.rename(to: value)
        }
    }

    static func editChat(menus: ChatMenus, from host: UIViewController, prefill: String?) {
        guard let edit = chatEdit(menus, prefill: prefill) else { return }
        InkTitleDetail(preview: nil, edit: edit).show(from: host)
    }

    static func editChat(from host: UIViewController, current: String, prefill: String? = nil,
                         identifier: String = "rename.field", owner: String? = nil, save: @escaping Save) {
        let edit = Edit(current: current, prefill: prefill, identifier: identifier, owner: owner, save: save)
        InkTitleDetail(preview: nil, edit: edit).show(from: host)
    }

    private let preview: String?
    private let edit: Edit?
    private let text = UITextView()
    private let actions = UIStackView()
    private let errorLabel = UILabel()
    private var saving = false
    private var previewTitle: String?

    private init(preview: String?, edit: Edit?) {
        self.preview = preview
        self.edit = edit
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(from host: UIViewController) {
        guard host.presentedViewController == nil else { return }
        (host as? ChatViewController)?.stowKeys()
        let nav: UINavigationController
        if let preview {
            // A single line shouldn't leave half a screen of empty space above
            // Copy and Rename. Cap long previews and let the text view scroll.
            let initialWidth = host.view.bounds.width
            let count = edit == nil ? 1 : 2
            let fit = UISheetPresentationController.Detent.custom(identifier: Self.previewHeight) { [weak self] context in
                let width = self?.viewIfLoaded?.bounds.width ?? initialWidth
                let font = self?.text.font ?? InkBotFont.preferred(.body)
                let textWidth = max(1, width - 64)
                let box = (preview as NSString).boundingRect(
                    with: CGSize(width: textWidth, height: context.maximumDetentValue),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
                let natural = ceil(box.height) + 140 + CGFloat(count * 48)
                let cap = max(300, context.maximumDetentValue * 0.58)
                return min(natural, cap, context.maximumDetentValue)
            }
            nav = ChatSheet.wrap(self, title: title ?? Self.chatCaption, detents: [fit, .large()])
        } else {
            nav = ChatSheet.wrap(self, title: title ?? Self.chatCaption)
        }
        nav.sheetPresentationController?.prefersScrollingExpandsWhenScrolledToEdge = false
        host.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        previewTitle = title
        view.backgroundColor = InkBotPalette.page
        text.font = InkBotFont.preferred(.body)
        text.adjustsFontForContentSizeCategory = true
        text.textColor = InkBotPalette.label
        text.delegate = self
        text.layer.cornerCurve = .continuous
        text.layer.cornerRadius = 16
        text.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        text.textContainer.lineFragmentPadding = 0
        text.dataDetectorTypes = []
        text.keyboardDismissMode = .interactive
        text.alwaysBounceVertical = true
        text.contentInsetAdjustmentBehavior = .never
        errorLabel.font = InkBotFont.preferred(.footnote)
        errorLabel.adjustsFontForContentSizeCategory = true
        errorLabel.textColor = InkBotPalette.red
        errorLabel.accessibilityIdentifier = "inkbot.title.error"
        errorLabel.numberOfLines = 3
        errorLabel.isHidden = true
        actions.axis = .vertical
        actions.spacing = 4
        actions.addArrangedSubview(action(String(localized: "inkbot.title.copy", defaultValue: "Copy Name"),
                                         icon: "doc.on.doc", id: "inkbot.title.copy") { [weak self] in self?.copyTitle() })
        if let edit {
            let label = edit.unnamed ? String(localized: "Name Chat") : String(localized: "Rename")
            actions.addArrangedSubview(action(label, icon: "pencil", id: "inkbot.title.rename") { [weak self] in self?.startEditing() })
        }
        let stack = UIStackView(arrangedSubviews: [text, errorLabel, actions])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -16)
        ])
        if preview == nil { startEditing() } else { showPreview() }
    }

    private func action(_ title: String, icon: String, id: String, perform: @escaping () -> Void) -> UIButton {
        var style = UIButton.Configuration.inkBot(.plain, size: .large)
        style.title = title
        style.image = InkGlyph.image(icon, size: 21) ?? UIImage(systemName: icon)
        style.imagePadding = 12
        style.baseForegroundColor = InkBotPalette.label
        let button = UIButton(configuration: style)
        button.addAction(UIAction { _ in perform() }, for: .primaryActionTriggered)
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = id
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private static let previewHeight = UISheetPresentationController.Detent.Identifier("inkbot.title.fit")

    private func resizeForEditor(_ editing: Bool) {
        guard preview != nil, viewIfLoaded?.window != nil, let sheet = navigationController?.sheetPresentationController,
              !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return }
        let change = { sheet.selectedDetentIdentifier = editing ? .large : Self.previewHeight }
        if InkBotMotion.reduced { change() } else { sheet.animateChanges(change) }
    }

    private func showPreview() {
        text.resignFirstResponder()
        resizeForEditor(false)
        title = previewTitle
        text.isEditable = false
        text.isSelectable = true
        text.backgroundColor = .clear
        text.accessibilityIdentifier = "inkbot.title.full"
        text.text = preview
        text.selectedRange = NSRange(location: 0, length: 0)
        text.setContentOffset(.zero, animated: false)
        actions.isHidden = false
        errorLabel.isHidden = true
        navigationItem.rightBarButtonItem = nil
        installClose(.close)
        navigationController?.isModalInPresentation = false
    }

    private func copyTitle() {
        guard let preview else { return }
        UIPasteboard.general.string = preview
        let host = navigationController?.presentingViewController
        dismiss(animated: true) { [weak host] in InkBotToast.copied(in: host) }
    }

    private func startEditing() {
        guard let edit else { return }
        title = edit.isAgent ? Self.agentCaption : Self.chatCaption
        actions.isHidden = true
        text.isEditable = true
        text.backgroundColor = InkBotPalette.label2.withAlphaComponent(0.08)
        text.accessibilityIdentifier = edit.identifier
        text.text = edit.initial
        text.selectedRange = NSRange(location: 0, length: 0)
        installClose(.cancel)
        let save = UIBarButtonItem(title: String(localized: "Save"), style: .prominent, target: self, action: #selector(submit))
        save.accessibilityIdentifier = "inkbot.title.save"
        navigationItem.rightBarButtonItem = save
        refreshSave()
        resizeForEditor(true)
        if view.window != nil { text.becomeFirstResponder() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if text.isEditable { text.becomeFirstResponder() }
    }

    private func installClose(_ kind: UIBarButtonItem.SystemItem) {
        let item = UIBarButtonItem.inkBotClose(kind, action: UIAction { [weak self] _ in self?.close() })
        item.accessibilityIdentifier = "inkbot.title.close"
        navigationItem.inkBotPlaceClose(item)
    }

    private func close() {
        guard !saving else { return }
        if text.isEditable && preview != nil { showPreview() }
        else { dismiss(animated: true) }
    }

    override func accessibilityPerformEscape() -> Bool { close(); return true }

    func textViewDidChange(_ textView: UITextView) {
        errorLabel.isHidden = true
        refreshSave()
    }

    private var value: String { text.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func refreshSave() {
        guard let edit else { return }
        navigationItem.rightBarButtonItem?.isEnabled = !saving && text.markedTextRange == nil && edit.accepts(value)
        navigationController?.isModalInPresentation = saving || text.text != edit.initial
    }

    @objc private func submit() {
        let typed = value
        guard let edit, !saving, text.markedTextRange == nil, edit.accepts(typed) else { return }
        saving = true
        refreshSave()
        text.isUserInteractionEnabled = false
        navigationItem.leftBarButtonItem?.isEnabled = false
        let spinning = UIActivityIndicatorView(style: .medium)
        spinning.startAnimating()
        let saveButton = navigationItem.rightBarButtonItem
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinning)
        Task { [weak self] in
            do {
                let stored = try await edit.save(typed)
                guard typed.isEmpty || Self.matches(stored: stored, requested: typed) else {
                    throw MenusError(String(localized: "inkbot.title.mismatch", defaultValue: "Title wasn’t saved in full"))
                }
                guard let self, self.viewIfLoaded?.window != nil else { return }
                Haptics.play(.success)
                self.dismiss(animated: true)
            } catch {
                guard let self, self.viewIfLoaded?.window != nil else { return }
                self.saving = false
                self.text.isUserInteractionEnabled = true
                self.navigationItem.leftBarButtonItem?.isEnabled = true
                self.navigationItem.rightBarButtonItem = saveButton
                self.refreshSave()
                self.errorLabel.text = Self.message(for: error, owner: edit.owner)
                self.errorLabel.isHidden = false
                self.text.becomeFirstResponder()
                Haptics.play(.error)
                InkBotAnnounce.say(self.errorLabel.text, priority: .high)
            }
        }
    }

    /// A gateway can normalize whitespace. It must not silently shorten a manual name.
    static func matches(stored: String, requested: String) -> Bool {
        stored == requested || stored.split(whereSeparator: \.isWhitespace) == requested.split(whereSeparator: \.isWhitespace)
    }

    static func message(for error: Error, owner: String?) -> String {
        let words = (error as? BotWriteError)?.reason ?? MenusError.text(error)
        if words.range(of: #"\btitle too long\b.{0,90}\bmax\s+100\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return String(localized: "inkbot.title.tooLong", defaultValue: "This gateway accepts up to 100 characters")
        }
        if words.localizedCaseInsensitiveContains("invalid label: too long (max 512)") {
            return String(localized: "inkbot.title.tooLong512", defaultValue: "This gateway accepts up to 512 characters")
        }
        return FailureAlert.twoLines(PageStates.scrubbed(SessionActionText.plain(words, owner: owner)))
    }
}
