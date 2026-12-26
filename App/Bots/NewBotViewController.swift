// New Bot (spec 1x-settings §8): Name, Title, Description in a sheet; Create makes the profile, its meta and its Bot
// Chat, closes the sheet, opens the chat and lets the bot introduce itself (or says it has no model provider yet).

import SwiftUI
import UIKit

@MainActor enum NewBotFlow {
    static func present(from presenter: UIViewController, services: any AppServices) {
        guard let settings = services as? SettingsServices, settings.botEditing != nil else { return }
        let page = NewBotController(services: services, settings: settings)
        // A Catalyst sheet can have its own window. Keep the presenting tabs before that happens.
        page.origin = AppRoot.tabs(presenter.viewIfLoaded?.window)
        let navigation = UINavigationController(rootViewController: page)
        SheetStyle.apply(navigation, from: presenter)   // [m9/ipad] a centred form sheet in two panes (§4.8)
        // [macpass-chat r5] Typed words held the sheet (`isModalInPresentation`) with nothing to ask, so Escape and a
        // pull down did nothing at all. They ask Discard Changes? as New Task does.
        SheetEditGuard.install(on: navigation)
        presenter.present(navigation, animated: true)
    }

    /// Steps 6–8: the chat opens from Bots, then the intro (or the no-model notice), and a success haptic.
    static func openChat(_ result: NewBotResult, in root: MainTabController, accountId: String, settings: any SettingsServices,
                         animated: Bool = true) {
        guard let window = root.viewIfLoaded?.window, AppRoot.tabs(window) === root,
              root.services.account?.id == accountId else { return }
        root.select(.bots)
        let bots = root.botsViewController
        bots.navigationController?.popToRootViewController(animated: false)
        bots.reload(animated: false)
        bots.open(result.bot.id, animated: animated)

        // A push may still be in flight, especially when the second pane already shows a different chat.
        func visibleTarget() -> ChatViewController? {
            #if targetEnvironment(macCatalyst)
            guard window.inkBotIsAppKitKey, root.split?.isShowingMacSettings != true else { return nil }
            #else
            guard window.isKeyWindow else { return nil }
            #endif
            guard AppRoot.tabs(window) === root, root.services.account?.id == accountId,
                  root.botsViewController === bots, window.windowScene?.activationState == .foregroundActive,
                  window.rootViewController?.presentedViewController == nil,
                  let chat = bots.navigationController?.paneChat, root.topChatScreen === chat,
                  chat.viewIfLoaded?.window === window, !chat.isMovingFromParent, !chat.isBeingDismissed,
                  matches(chat.session, bot: result.bot, accountId: accountId) else { return nil }
            return chat
        }
        Task { @MainActor in
            for _ in 0...30 {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard root.services.account?.id == accountId, root.botsViewController === bots else { return }
                guard let chat = visibleTarget() else { continue }
                Haptics.play(.success)
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard visibleTarget() === chat else { return }
                if result.needsModel {
                    let text = String(localized: "Bot “\(result.displayName)” created. No model provider is ready for it yet, so it skipped its introduction. ")
                        + String(localized: "Pick a provider and model for it on \(HostWord.phrase).")
                    chat.showLongNotice(text)
                } else {
                    settings.startIntro(in: chat.session, result: result)
                }
                return
            }
        }
    }

    static func matches(_ session: any ChatSessionModel, bot: Bot, accountId: String) -> Bool {
        guard session.profile == bot.id else { return false }
        guard let live = session as? LiveChatSession else { return true }
        return live.account.id == accountId && live.menus.isBotChat &&
            (bot.canonicalSessionId == nil || live.storedSessionId == bot.canonicalSessionId)
    }
}

@MainActor @Observable
final class NewBotModel {
    var name = ""
    var title = ""
    var description = ""
    var creating = false
    var inlineError: String?
    @ObservationIgnored let editing: any BotEditing
    /// [macpass-chat r5] Set by the form on show: Tab (back: Shift-Tab) moves to the next field (`NewBotController`).
    @ObservationIgnored var tabMover: ((_ back: Bool) -> Void)?
    /// The field last typed in (the form's focus read from the mover is always empty, as on the sign-in form).
    @ObservationIgnored var lastField: NewBotView.Field = .name

    var typed: Bool { !name.isEmpty || !title.isEmpty || !description.isEmpty }

    init(editing: any BotEditing) { self.editing = editing }

    var identity: (slug: String, title: String) { BotIdentity.profileIdentity(name: name, title: title) }
    var slug: String { identity.slug }
    var valid: Bool { BotIdentity.isValidProfileId(slug) }
    var taken: Bool { valid && editing.isTaken(profileName: slug) }
    var canCreate: Bool { valid && !taken && !creating }
}

final class NewBotController: UIHostingController<InkBotScaledRoot<NewBotView>>, EditingPage {
    let model: NewBotModel
    let services: any AppServices
    let settings: any SettingsServices
    fileprivate weak var origin: MainTabController?
    private let formAccountId: String?
    private var createItem: UIBarButtonItem!

    init(services: any AppServices, settings: any SettingsServices) {
        let model = NewBotModel(editing: settings.botEditing!)
        self.model = model
        self.services = services
        self.settings = settings
        formAccountId = services.account?.id
        super.init(rootView: InkBotScaledRoot(NewBotView(model: model)))
        title = String(localized: "New Bot")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem.inkBotClose(.cancel, action: UIAction { [weak self] _ in
            guard let self else { return }
            self.view.endEditing(true)
            self.confirmLeaving { [weak self] in self?.dismiss(animated: true) }
        })
        createItem = UIBarButtonItem(title: String(localized: "Create"), style: .prominent, target: self, action: #selector(create))
        createItem.accessibilityIdentifier = "new-bot.create"
        navigationItem.rightBarButtonItem = createItem
        for name in [Notification.Name.inkBotGatewayDidSwitch, .inkBotGatewayDidFocus] {
            NotificationCenter.default.addObserver(self, selector: #selector(gatewayChanged(_:)), name: name, object: nil)
        }
        observe()
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var hasChanges: Bool { model.typed }
    var isSaving: Bool { model.creating }

    private func observe() {
        withObservationTracking {
            _ = model.canCreate
            _ = model.creating
            _ = model.name
            _ = model.title
            _ = model.description
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.refreshBar()
                self.observe()
            }
        }
        refreshBar()
    }

    @objc private func gatewayChanged(_ notification: Notification) { refreshBar() }

    private func refreshBar() {
        createItem.title = model.creating ? String(localized: "Creating…") : String(localized: "Create")
        createItem.setProminentEnabled(model.canCreate && formAccountId != nil && services.account?.id == formAccountId)
        navigationItem.leftBarButtonItem?.isEnabled = !model.creating
        if let navigation = navigationController { EditingGuard.refreshLock(navigation) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshBar()   // the lock is set on the sheet's own navigation, there only once it is on screen
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = (super.keyCommands ?? []) + (createItem?.isEnabled == true ? [.save(String(localized: "Create"), #selector(create))] : [])
        #if targetEnvironment(macCatalyst)
        // [macpass-chat r5] The Mac's own Tab never left Display Name for Description (a many-line field), so a
        // second Tab stayed put and the next words joined the display name. The form moves the focus itself.
        for back in [false, true] {
            let tab = UIKeyCommand(input: "\t", modifierFlags: back ? .shift : [],
                                   action: back ? #selector(tabBack) : #selector(tabForward))
            tab.wantsPriorityOverSystemBehavior = true
            commands.append(tab)
        }
        #endif
        return commands
    }
    @objc private func tabForward() { model.tabMover?(false) }
    @objc private func tabBack() { model.tabMover?(true) }
    override var canBecomeFirstResponder: Bool { true }

    @objc private func create() {
        // The sheet and a retry action can outlive the gateway whose roster validated this name.
        guard model.canCreate, let accountId = formAccountId, self.services.account?.id == accountId,
              let editing = self.settings.botEditing else { return }
        view.endEditing(true)
        model.creating = true
        model.inlineError = nil
        let name = model.name, title = model.title, description = model.description
        let root = origin ?? AppRoot.tabs(view.window) ?? AppRoot.tabs(presentingViewController?.viewIfLoaded?.window)
        let services = self.services, settings = self.settings
        Task { [weak root] in
            guard services.account?.id == accountId else { model.creating = false; return }
            do {
                let result = try await editing.createBot(name: name, title: title, description: description)
                model.creating = false
                guard let sheet = navigationController, sheet.presentingViewController != nil, !sheet.isBeingDismissed else { return }
                if let root, root.services === services, ListChatTransition.phone(root) {
                    NewBotFlow.openChat(result, in: root, accountId: accountId, settings: settings, animated: false)
                    sheet.dismiss(animated: !InkBotMotion.reduced)
                } else {
                    sheet.dismiss(animated: true) { [weak root] in
                        guard let root, root.services === services else { return }
                        NewBotFlow.openChat(result, in: root, accountId: accountId, settings: settings)
                    }
                }
            } catch let error as NewBotError {
                model.creating = false
                guard services.account?.id == accountId else { return }
                model.inlineError = error.errorDescription
                Haptics.play(.error)
            } catch {
                model.creating = false
                guard services.account?.id == accountId else { return }
                let display = BotIdentity.displayName(name: model.slug, title: model.identity.title)
                FailureAlert.present(error, fallbackTitle: String(localized: "Couldn’t Create \(display)"), from: self) { self.create() }
            }
        }
    }
}

struct NewBotView: View {
    @Bindable var model: NewBotModel
    @FocusState private var focused: Field?
    enum Field: CaseIterable { case name, title, description }

    var body: some View {
        Form {
            Section {
                VStack(spacing: dp(12)) {
                    Text("A named teammate with its own memory, skills, and chat. It can message your other bots.")
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HeadImage(head: Head.defaultHead(profile: model.slug.isEmpty ? "new-bot" : model.slug), size: dp(72))
                    Text("The bot gets a shape from its name. You can change it once the bot is created.")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, dp(4))
                .listRowBackground(Color.clear)
            }
            .listSectionSpacing(.compact)
            Section {
                TextField("inbox-triage", text: $model.name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(Color.inkBotLabel)   // [theme review] the skin's ink, not the system's black
                    .submitLabel(.next)
                    .onSubmit { focused = .title }
                    .focused($focused, equals: .name)
                    .accessibilityIdentifier("new-bot.name")
                if model.taken {
                    Text("A bot named “\(model.slug)” already exists.")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotRed)
                        .accessibilityIdentifier("new-bot.taken")
                } else if let error = model.inlineError {
                    Text(error).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotRed).accessibilityIdentifier("new-bot.error")
                }
            } header: { InkBotSectionLabel {
                Text("Name")
            } } footer: { InkBotSectionFooter {
                Text("Lowercase letters, numbers and dashes. Spaces become dashes.")
            } }
            Section {
                TextField(String(localized: "Inbox Triage"), text: $model.title)
                    .textInputAutocapitalization(.words)
                    .foregroundStyle(Color.inkBotLabel)   // [theme review] the skin's ink, not the system's black
                    .submitLabel(.next)
                    .onSubmit { focused = .description }
                    .focused($focused, equals: .title)
                    .accessibilityIdentifier("new-bot.title")
            } header: { InkBotSectionLabel { Text("Display Name") } } footer: { InkBotSectionFooter {   // Edit Bot's word for the same field (UX study #184)
                Text("The name shown in lists. Leave it blank to use the Name.")
            } }
            Section {
                TextField("What should this bot help with?", text: $model.description, axis: .vertical)
                    .lineLimit(3...8)
                    .foregroundStyle(Color.inkBotLabel)   // [theme review] the skin's ink, not the system's black
                    .focused($focused, equals: .description)
                    .accessibilityIdentifier("new-bot.description")
            } header: { InkBotSectionLabel { Text("Description") } }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .contentMargins(.top, 0, for: .scrollContent)
        .disabled(model.creating)
        .onAppear {
            focused = .name
            model.tabMover = { back in
                let all = Field.allCases
                let at = all.firstIndex(of: model.lastField) ?? 0
                focused = all[(at + (back ? all.count - 1 : 1)) % all.count]
            }
        }
        .onChange(of: focused) { _, field in if let field { model.lastField = field } }
    }
}
