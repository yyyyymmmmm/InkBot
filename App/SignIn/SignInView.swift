// The sign-in screen (spec 01 §4): the Hermes address first; a quiet probe 600 ms after typing stops shows the ways
// in it offers — "Sign in with Nous" (the prominent glass button) and/or a username and password.

import Observation
import SwiftUI
import UIKit

enum SignInScreen {
    /// The sign-in screen as a view controller. `onSignedIn` runs once a sign-in succeeds (the host swaps the root).
    /// `notice`: why the form is back (an ended session), shown under the fields until the next attempt.
    static func make(driver: any SignInDriving, initialAddress: String = "", initialUsername: String = "",
                     notice: String? = nil, onSignedIn: @escaping () -> Void) -> UIViewController {
        let model = SignInModel(driver: driver, address: initialAddress, onSignedIn: onSignedIn)
        model.username = initialUsername
        if let notice { model.showNotice(notice) }
        let controller = SignInHostController(rootView: SignInView(model: model))
        controller.view.backgroundColor = InkBotPalette.page
        return controller
    }

    /// [onboarding] The form's model for `OnboardingFlow`, which hosts the form as one step of its stack.
    static func model(driver: any SignInDriving, initialAddress: String = "", initialUsername: String = "",
                      notice: String? = nil, onOutcome: @escaping (SignInOutcome) -> Void) -> SignInModel {
        let model = SignInModel(driver: driver, address: initialAddress, onOutcome: onOutcome)
        model.username = initialUsername
        if let notice { model.showNotice(notice) }
        return model
    }
}

@Observable
final class SignInModel {
    enum Busy: Equatable { case nous, password, ssh }
    enum Field: Hashable { case address, username, password, name, accessId, accessSecret }
    var address: String { didSet { if address != oldValue { addressChanged() } } }
    var username = ""
    var password = "" { didSet { if password != oldValue { passwordInvalid = false } } }
    // [cf-access] The address's Cloudflare Access service token (public issue #37): its two fields show once asked
    // for ("Behind Cloudflare Access?"), when the address answers with Access's own sign-in, or when a gateway saved
    // at this address already has one.
    var accessOpen = false
    var accessId = "" { didSet { if accessId != oldValue { accessChanged() } } }
    var accessSecret = "" { didSet { if accessSecret != oldValue { accessChanged() } } }
    /// The address answered with Cloudflare Access's sign-in (no token yet, or one it did not take).
    private(set) var behindAccess = false
    var access: CloudflareAccess? { CloudflareAccess(clientId: accessId, clientSecret: accessSecret) }
    @ObservationIgnored private var fillingAccess = false
    /// Normalized address key for which `accessId`/`accessSecret`/`behindAccess` were entered or loaded.
    @ObservationIgnored private var lastNormalizedAddress = ""
    /// nil until the address has been asked about (only the field shows).
    private(set) var ways: SignInWays?
    /// [autofill] The normalized origin URL of the asked gateway address, given to `LoginWebFields` on iOS/iPadOS so
    /// password managers (Bitwarden, 1Password, Passwords) match saved logins for this gateway automatically.
    private(set) var autofillOrigin: URL?
    /// [own-login] The browser button's words when this Hermes signs in with its own login provider (self-hosted
    /// OIDC), not Nous; nil for Nous.
    private(set) var ownLoginTitle: String?
    var browserTitle: String { ownLoginTitle ?? String(localized: "Sign in with Nous") }
    private(set) var checking = false { didSet { if checking && !oldValue { InkBotAnnounce.say(String(localized: "Checking the address"), priority: .low, coalesce: true) } } }   // [a11y]
    /// The probe could not reach the address: the form stays (the probe can be wrong) and this says so under the field.
    private(set) var note: String?
    /// [first-run] The latest probe found Hermes answering at the address (`SignInOptions.reachable`): the first run's
    /// "Found your Hermes." says "Reachable" beside the address only then. Nothing else reads it.
    private(set) var reachable = false
    /// Why the form is here (an ended session, a sign-in needed before a switch): information, not a failure, so it is
    /// drawn calmly and marks no field (UX study #127). Cleared by the next attempt.
    private(set) var notice: String? {
        didSet { if notice != oldValue, !viewMovesVoiceOverFocus { InkBotAnnounce.say(notice, priority: .high, coalesce: true) } }
    }
    /// [a11y] Spoken once when it appears or changes (the web's role="alert" line, main.ts:187). When the form is on
    /// screen it moves VoiceOver to the field at fault instead, whose hint carries the same words: announcing as well
    /// would say it twice, and the focus move would cut the announcement off.
    private(set) var error: String? {
        didSet { if error != oldValue, !viewMovesVoiceOverFocus { InkBotAnnounce.say(error, priority: .high, coalesce: true) } }
    }
    /// Set by `SignInView` while it is on screen.
    @ObservationIgnored var viewMovesVoiceOverFocus = false
    private(set) var addressInvalid = false
    /// The gateway turned the password down (`invalidField`, `connection-startup.ts:90-97`); cleared on typing.
    private(set) var passwordInvalid = false
    private(set) var busy: Busy? { didSet { if (busy != nil) != (oldValue != nil) { onBusyChanged?(busy != nil) } } }
    /// [onboarding] The optional Name (docs/spec/3x-onboarding.md §5.13): at most 60 characters, counted as people
    /// count them (an emoji is never cut in half). It names the gateway on this phone; it is never sent anywhere.
    var name = "" { didSet { if name.count > OnboardingCopy.nameLimit { name = String(name.prefix(OnboardingCopy.nameLimit)) } } }
    /// [onboarding] The form's heading where the onboarding flow hosts it: the web's "Sign in to Hermes." or
    /// "Add another Hermes." (`W:src/connection-onboarding.ts:97`, `W:src/main.ts:206`). nil: the app's name.
    @ObservationIgnored var heading: String?
    // This form is cached across visits, including a return through the guide.
    var fromPartnerPicker = false

    var manualLogin = false
    var reviewing = false
    func reviewAddress() {
        guard busy == nil else { return }
        guard SignInAddress.looksLikeAddress(address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            addressInvalid = true
            error = SignInCopy.messages["invalid-url"]
            return
        }
        manualLogin = false
        reviewing = true
        if !reachable && !checking { asked = "" }
        ask()
    }

    var onCloud: (() -> Void)?
    @ObservationIgnored var onAccess: (() -> Void)?
    var onSSH: (() -> Void)?
    @ObservationIgnored var onHelp: (() -> Void)?
    /// [onboarding] A sign-in (and the version check after it) started or ended: the flow holds navigation meanwhile.
    @ObservationIgnored var onBusyChanged: ((Bool) -> Void)?
    /// [onboarding] The cap on the version check after a sign-in (§5.14).
    @ObservationIgnored var compatibilityCap: Duration = CompatibilityCap.standard
    @ObservationIgnored var successHaptic: () -> Void = { Haptics.play(.success) }

    /// [ssh] Where the SSH screen's sign-in reports a failure.
    @ObservationIgnored private var sshFailed: ((String, String) -> Void)?
    @ObservationIgnored private let driver: any SignInDriving
    @ObservationIgnored private let onOutcome: (SignInOutcome) -> Void
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var asked = ""
    /// The latest probe and sign-in attempt (tests await them instead of sleeping).
    @ObservationIgnored private(set) var probeTask: Task<Void, Never>?
    @ObservationIgnored private(set) var attemptTask: Task<Void, Never>?
    /// How long typing must pause before the address is asked about (`watchSignInWays`, 600 ms).
    @ObservationIgnored var delay: Duration = .milliseconds(600)

    convenience init(driver: any SignInDriving, address: String = "", onSignedIn: @escaping () -> Void) {
        self.init(driver: driver, address: address, onOutcome: { _ in onSignedIn() })
    }

    /// [onboarding] `onOutcome`: into the app, or to "Update Hermes on Your Gateway" first (§5.14).
    init(driver: any SignInDriving, address: String = "", onOutcome: @escaping (SignInOutcome) -> Void) {
        self.driver = driver
        self.address = address
        self.lastNormalizedAddress = Self.normalizedAddressKey(address)
        self.onOutcome = onOutcome
        if !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reviewing = true
            ask()
        }
        #if DEBUG
        Self.debugLast = self
        #endif
    }

    #if DEBUG
    /// [Mac AAA 2026-11-16] The form made last, for the Mac tours (`SettingsWindowTour`, `SheetsTour`): they press Sign
    /// In through the same action the button runs (an accessibility press on the SwiftUI button did not land).
    static weak var debugLast: SignInModel?
    var debugError: String? { error }
    #endif

    private static func normalizedAddressKey(_ raw: String) -> String {
        // Host names are case-insensitive, paths can identify different gateways.
        let normalized = SignInAddress.normalize(raw)
        return (try? GatewayAddress.validated(normalized))?.absoluteString ?? normalized
    }

    func closeAccess() {
        guard busy == nil else { return }
        invalidateDiscovery()
        clearAccess()
        ways = nil
        reviewing = false
        manualLogin = false
        password = ""
        note = nil
        error = nil
    }

    private func clearAccess() {
        fillingAccess = true
        accessId = ""
        accessSecret = ""
        accessOpen = false
        behindAccess = false
        fillingAccess = false
        driver.useAccess(nil)
    }

    /// [onboarding] An address handed to the form (a connect link, the guide's kept address): filled in and asked about.
    func fill(address new: String) {
        guard busy == nil else { return }
        // A typed password and Cloudflare Access token belong to the address they were entered for: another address
        // never inherits them.
        if Self.normalizedAddressKey(new) != Self.normalizedAddressKey(address) {
            password = ""
            passwordInvalid = false
            clearAccess()
        }
        address = new
        ask()
    }

    /// [onboarding] The form left the screen for the guide: what was typed stays, except secrets.
    func leftForGuide() {
        password = ""
    }

    /// [onboarding] Return in the Name field signs in the way the form offers (`enterkeyhint="go"`, `W:src/main.ts:254-258`).
    func submitFromName() {
        guard let ways else { return }
        if ways == .nous { signInWithNous() } else { signInWithPassword() }
    }

    private var label: String? { SignInService.accountLabel(name) }

    /// A message the form opens with (an ended session): shown as a notice, cleared by the next attempt.
    func showNotice(_ text: String) {
        notice = text
    }

    /// Whether `ways` answers the address in the field now (not an older one, nor one still being asked about).
    var waysAreCurrent: Bool {
        ways != nil && !checking && asked == address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // TextField does not distinguish Edit > Paste / Command-V from typing. Flush a bulk
    // insertion or replacement, never a deletion, or an incomplete service token.
    nonisolated static func bulkEdit(_ before: String, _ after: String) -> Bool {
        let prefix = zip(before, after).prefix { $0 == $1 }.count
        let oldTail = before.dropFirst(prefix), newTail = after.dropFirst(prefix)
        let suffix = zip(oldTail.reversed(), newTail.reversed()).prefix { $0 == $1 }.count
        return newTail.count - suffix > 1
    }

    func editAddress(_ value: String) {
        guard Self.bulkEdit(address, value) else { address = value; return }
        fill(address: SignInAddress.pasted(value))
    }

    func editAccess(_ value: String, secret: Bool) {
        let flush = Self.bulkEdit(secret ? accessSecret : accessId, value)
        if secret { accessSecret = value } else { accessId = value }
        if flush, access != nil { ask() }
    }

    private func invalidateDiscovery(continuingCheck: Bool = false) {
        debounce?.cancel()
        probeTask?.cancel()
        asked = ""
        if !continuingCheck { checking = false }
        reachable = false
    }

    /// [cf-access] The token changed: the next probe and sign-in carry it, and the address is asked about again
    /// (after the same pause as typing an address), since what it offers shows only with the right token.
    private func accessChanged() {
        guard !fillingAccess else { return }
        invalidateDiscovery()
        driver.useAccess(access)
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, busy == nil else { return }
        debounce = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.ask()
        }
    }

    private func addressChanged() {
        reviewing = false
        manualLogin = false
        if addressInvalid { error = nil }
        addressInvalid = false
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep an existing spinner through a replacement probe's debounce, without
        // allowing the cancelled answer to publish or announcing each keystroke.
        invalidateDiscovery(continuingCheck: checking && busy == nil && SignInAddress.looksLikeAddress(text))
        if text.isEmpty {
            lastNormalizedAddress = ""
            clearAccess()
            asked = ""; ways = nil; autofillOrigin = nil; ownLoginTitle = nil; note = nil; checking = false; behindAccess = false; reachable = false
            return
        }
        // [mac] A pasted setup link (hermes://connect?url=…, what the setup's QR code holds) becomes the address in it.
        if let url = URL(string: text), case .connect(let inner)? = NotificationRules.link(url, scheme: AppIdentity.current.urlScheme) {
            address = inner
            return
        }
        let normalized = Self.normalizedAddressKey(text)
        if normalized != lastNormalizedAddress {
            password = ""
            lastNormalizedAddress = normalized
            let keepAccess = accessOpen && accessId.isEmpty && accessSecret.isEmpty
            clearAccess()
            accessOpen = keepAccess
        }
        debounce = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.ask()
        }
    }

    private func prepareAccess(for normalized: String) {
        if accessId.isEmpty, accessSecret.isEmpty, let saved = driver.savedAccess(for: normalized) {
            fillingAccess = true
            accessId = saved.clientId; accessSecret = saved.clientSecret; accessOpen = true
            fillingAccess = false
        }
        driver.useAccess(access)
    }

    /// Asks about the address now (after the pause, on Return, or when the field is left). An answer is applied only
    /// while the field still holds the text it was asked about.
    func ask() {
        debounce?.cancel()
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard busy == nil, !text.isEmpty, text != asked else { return }
        asked = text
        autofillOrigin = LoginWebFields.gatewayAddress(text)
        guard SignInAddress.looksLikeAddress(text) else {
            ways = .both; ownLoginTitle = nil; note = nil; checking = false; behindAccess = false; reachable = false
            return
        }
        checking = true
        reachable = false
        let normalized = SignInAddress.normalize(text)
        // [cf-access] A gateway saved at this address already has a token: the form starts from it.
        prepareAccess(for: normalized)
        probeTask?.cancel()
        probeTask = Task { [weak self, driver] in
            guard !Task.isCancelled else { return }
            let options = await driver.probe(normalized)
            // A newer ask is in flight: it owns `checking`.
            guard !Task.isCancelled, let self, self.asked == text else { return }
            // The field moved on while this was asked: drop the answer and forget the ask, so the pending pause asks
            // about the field's text afresh (even when it is back to this one) instead of leaving the spinner on.
            guard self.address.trimmingCharacters(in: .whitespacesAndNewlines) == text else {
                self.asked = ""
                return
            }
            self.checking = false
            self.ways = SignInWays(options)
            self.reachable = options.reachable
            self.ownLoginTitle = options.reachable && !options.offersNous ? options.ownLoginTitle : nil
            // [cf-access] Cloudflare Access answered instead of Hermes: the token's fields open and the note says why.
            self.behindAccess = options.behindAccess
            if options.behindAccess { self.accessOpen = true }
            self.note = SignInCopy.probeNote(options, hasAccess: self.access != nil)
            AppLog.trace("signin", "address probe settled: reachable=\(options.reachable) answered=\(options.answered)")
        }
    }

    var displayHeading: String {
        heading ?? "InkBot"
    }

    /// Until the address has been asked about, the hosted form says the web's first lead (`connection-onboarding.ts:98`).
    var subtitle: String {
        return ways == nil && heading != nil ? OnboardingCopy.formLead : SignInCopy.subtitle(ways, ownLogin: ownLoginTitle != nil)
    }
    var footnote: String {
        return SignInCopy.footnote(ways, ownLogin: ownLoginTitle != nil)
    }

    func signInWithNous() {
        guard busy == nil else { return }
        error = nil; notice = nil; addressInvalid = false
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            addressInvalid = true
            error = String(localized: "Enter the address, then \(DeviceWord.tap) \(browserTitle).")
            return
        }
        busy = .nous
        run(method: "nous") { [driver, label] in try await driver.signInWithNous(address: SignInAddress.normalize(text), label: label) }
    }

    /// [nous-different-account] Sign in with Nous in a private sheet: Safari's saved Nous login can't pick the account.
    func signInWithOtherNousAccount() {
        guard busy == nil else { return }
        NousSheetLogin.chooseAccount()
        signInWithNous()
    }

    /// [autofill] The origin URL for `LoginWebFields` when gateway-URL AutoFill is active; nil falls back to native fields.
    func webFieldsOrigin(enabled: Bool = SignInView.gatewayWebFieldsEnabled) -> URL? {
        enabled ? autofillOrigin : nil
    }

    /// [autofill] Applies username and password from `LoginWebFields`, and signs in at once when a password manager
    /// filled the login in one tap + Face ID.
    func applyWebFill(username: String, password: String, filled: Bool) {
        self.username = username
        self.password = password
        guard filled, busy == nil,
              !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !password.isEmpty else { return }
        signInWithPassword()
    }

    func signInWithPassword() {
        guard busy == nil else { return }
        error = nil; notice = nil; addressInvalid = false; passwordInvalid = false
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !user.isEmpty, !password.isEmpty else {
            addressInvalid = text.isEmpty
            error = SignInCopy.messages["missing-fields"]
            return
        }
        busy = .password
        let secret = password
        run(method: "password") { [driver, label] in
            try await driver.signInWithPassword(address: SignInAddress.normalize(text), username: user, password: secret, label: label)
        }
    }

    // MARK: [ssh]

    /// [ssh] What the SSH screen needs from the driver before a sign-in (its key line, a computer's identity).
    var sshPublicKey: String? { driver.sshPublicKey() }
    func sshHostKey(_ target: SSHTarget) async throws -> (key: String, known: Bool) { try await driver.sshHostKey(target) }

    /// [ssh] The SSH screen's sign-in (App/Onboarding/SSHSetupView.swift), run as the form's own are: one attempt,
    /// the flow held busy, the version check after it, then the same way on. A failure goes back to that screen
    /// (`failed`: the stable code and the words), never onto the form.
    func signInOverSSH(_ target: SSHTarget, hostKey: String, password: String?, label: String?, failed: @escaping (String, String) -> Void) {
        guard busy == nil else { return }
        error = nil; notice = nil
        sshFailed = failed
        busy = .ssh
        run(method: "ssh") { [driver] in
            try await driver.signInOverSSH(target, hostKey: hostKey, password: password, label: label)
        }
    }

    /// One attempt per tap; never retried in a loop (the gateway rate-limits sign-ins per address).
    private func run(method: String, _ attempt: @escaping () async throws -> Void) {
        let start = ContinuousClock.now
        AppLog.trace("signin", "sign-in started: method=\(method)")
        attemptTask = Task { [weak self] in
            do {
                try await attempt()
                guard let self else { return }
                // [onboarding] The form stays busy while the gateway's version is read (one capped read; DECISION D10).
                let driver = self.driver
                let answer = await CompatibilityCap.run(self.compatibilityCap) { await driver.compatibility() }
                self.password = ""
                if let outdated = answer.outdated {
                    AppLog.note("signin", "sign-in (\(method)) ok in \(AppLog.ms(since: start)) ms, gateway needs an update")
                    self.onOutcome(.update(outdated))      // no success tap: the web taps only when the app starts
                } else {
                    AppLog.trace("signin", "sign-in (\(method)) ok in \(AppLog.ms(since: start)) ms")
                    self.successHaptic()
                    self.onOutcome(.enter)
                }
            } catch {
                guard let self else { return }
                let code = SignInCopy.code(for: error)
                self.busy = nil
                if code == "nous-cancelled" {
                    AppLog.trace("signin", "sign-in (\(method)) cancelled by the user")
                    return
                }
                AppLog.note("signin", "sign-in (\(method)) failed after \(AppLog.ms(since: start)) ms: \(code)")
                Haptics.play(.error)
                if method == "ssh" {
                    // [ssh] Its own screen says it; the form behind it stays as it was.
                    let detail = (error as? SignInError)?.detail ?? ""
                    self.sshFailed?((error as? SignInError)?.code ?? code, detail.isEmpty ? SignInCopy.message(for: error) : detail)
                    self.sshFailed = nil
                    return
                }
                self.error = SignInCopy.message(for: error, ownLogin: self.ownLoginTitle != nil)
                self.addressInvalid = SignInCopy.marksAddress(code)
                self.passwordInvalid = SignInCopy.marksPassword(code)
            }
        }
    }
}

struct SignInView: View {
    @Bindable var model: SignInModel
    @Environment(\.dynamicTypeSize) private var signInTypeSize
    var accessPage = false
    @FocusState private var focus: SignInModel.Field?
    @State private var nameText = ""
    @State private var qrScanner: GatewayQRMode?
    @State private var advanced = false
    private enum OtherMethod { case cloud, access, ssh }
    @State private var showOtherMethods = false
    @State private var selectedMethod: OtherMethod?
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var showName = false
    @State private var showPasswordLogin = false
    /// Return in the address before its answer came: the answer moves on to the username (`addressSubmitted`).
    @State private var awaitingWays = false
    /// [autofill] Bumped to move focus into `LoginWebFields` after Return in the address field.
    @State private var webFocusToken = 0
    @State private var webFocusPassword = false
    @AccessibilityFocusState private var spoken: SignInModel.Field?   // [a11y]

    /// [autofill] On a real iPhone or iPad, password sign-in renders username and password inside a local
    /// `LoginWebFields` page whose base URL is the gateway's own origin, so iOS shares that exact URL with Bitwarden,
    /// 1Password and Passwords even for self-hosted hosts. Mac Catalyst keeps native fields (for Tab navigation), and
    /// the Simulator keeps native fields by default so existing UI tests can type into `sign-in-username` and
    /// `sign-in-password` (`-InkBotDebugSignInWebFields YES` turns them on in Simulator for visual checks).
    static var gatewayWebFieldsEnabled: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #elseif targetEnvironment(simulator)
        #if DEBUG
        UserDefaults.standard.bool(forKey: "InkBotDebugSignInWebFields")
        #else
        false
        #endif
        #else
        !DeviceWord.isMac
        #endif
    }
    @AccessibilityFocusState private var errorSpoken: Bool
    @ScaledMetric(relativeTo: .body) private var fieldHeight: CGFloat = dp(50)
    @Environment(FirstRunLayout.self) private var layout: FirstRunLayout?

    var body: some View {
        // [Mac calls 2026-11-17] In the Mac's first-run window the form sits in the middle of the window (owner's call
        // Q19); elsewhere (Add Gateway, the iPhone) as before.
        let centred = layout?.centred == true
        ScrollViewReader { proxy in
            FirstRunScroll {
                formContent(centred: centred)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                guard confirming, let ways = model.ways, ways.showsPassword,
                      ways != .both || showPasswordLogin, focus != .name else { return }
                proxy.scrollTo("login-credentials", anchor: .center)
            }
        }
        .background(Color.inkBotPage.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showOtherMethods, onDismiss: openSelectedMethod) {
            otherMethodsSheet
        }
        .sheet(item: $qrScanner) { mode in
            GatewayQRScannerSheet(
                mode: mode,
                onAddress: { address in
                    qrScanner = nil
                    guard model.busy == nil else { return }
                    model.fill(address: address)
                },
                onEnterAddress: {
                    qrScanner = nil
                    focus = .address
                },
                onDismiss: { qrScanner = nil }
            )
        }
        .onChange(of: model.address) { _, _ in
            showPasswordLogin = false
        }
        // [macpass-settings2] Return in the address before the address had been asked about left no field focused when
        // the answer came: the username typed next went nowhere, and Tab then selected the address.
        .onChange(of: model.ways) { _, ways in
            guard awaitingWays, ways != nil else { return }
            awaitingWays = false
            if confirming, ways == .password, model.username.isEmpty { focusPasswordEntry() }
        }
        // [a11y] After a failure VoiceOver lands on the field at fault, or on the message when no field is.
        .onChange(of: model.error) { _, error in
            guard let error, !error.isEmpty else { return }
            if model.addressInvalid { spoken = .address }
            else if model.passwordInvalid { spoken = .password }
            else { errorSpoken = true }
            // The focused element speaks the message. If the move did not take (the element is not on screen yet, or
            // no assistive technology took it), say it instead: once either way.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard model.error == error else { return }
                if spoken != nil || errorSpoken { InkBotAnnounce.noteFocusSpoke(error) }
                else { InkBotAnnounce.say(error, priority: .high, coalesce: true) }
            }
        }
        .onAppear { model.viewMovesVoiceOverFocus = true }
        .onDisappear { model.viewMovesVoiceOverFocus = false }
        .background(Color.inkBotPage.ignoresSafeArea())
        .onChange(of: focus) { old, new in
            if old == .address, new != .address { model.ask() }
        }
    }

    /// Show errors beside the offending field, including the paired AutoFill fields.
    private var errorAtField: Bool {
        model.addressInvalid || (model.passwordInvalid && model.ways?.showsPassword == true)
    }

    private func errorLine(_ error: String) -> some View {
        // Selectable: some errors name a setting to type on the computer running Hermes.
        Label { Text(error).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.circle.fill") }
            .font(Font.inkBot(.callout))
            .foregroundStyle(Color.inkBotRed)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)   // the field's width (it wrapped at two-thirds of it)
            .accessibilityElement(children: .combine)
            .accessibilityFocused($errorSpoken)
            .accessibilityIdentifier("sign-in-error")
            .transition(.opacity)
    }

    private var partnerForm: Bool { model.fromPartnerPicker && !DeviceWord.isMac && !accessPage }

    private var headerInset: CGFloat {
        guard partnerForm, heightClass != .compact, !signInTypeSize.isAccessibilitySize else { return dp(4) }
        return dp(InkBotSpace.s48 + InkBotSpace.s24)
    }

    private func formContent(centred: Bool) -> some View {
        VStack(spacing: 0) {
            header
                .padding(.top, centred ? 0 : headerInset)
                .padding(.bottom, dp(InkBotSpacing.regionGap))
            VStack(alignment: .leading, spacing: dp(16)) {
                if confirming {
                    serverSummary
                } else {
                    addressField
                }
                // [Mac AAA 2026-11-16] Not under the red line that says the same about the address (the Mac's
                // failure at the field): "Can't reach this address" twice, in two colours.
                if let note = model.note, !(errorAtField && model.addressInvalid) {
                    // UX study #130: said where it is seen, before a password is typed for a host that isn't there.
                    Label { Text(note) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.inkBotOrange) }
                        .font(Font.inkBot(.callout))
                        .foregroundStyle(Color.inkBotLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("sign-in-note")
                        .transition(.opacity)
                }
                if (accessPage || model.accessOpen) && !confirming {
                    accessFields
                        .transition(.inkBotMotion(.opacity.combined(with: .move(edge: .top))))
                }
                // [cf-access] Until Cloudflare Access lets the address through there is nothing to sign in to yet.
                if confirming, let ways = model.ways {
                    options(ways)
                        .transition(.inkBotMotion(.opacity.combined(with: .move(edge: .top))))
                } else {
                    continueButton
                    if model.reviewing && model.waysAreCurrent && !model.reachable && !model.behindAccess {
                        Button(String(localized: "I checked the address. Sign in manually")) {
                            model.manualLogin = true
                        }.frame(minHeight: 44)
                    }
                    if !accessPage { connectionMethods }
                }
                #if targetEnvironment(macCatalyst)
                if confirming, AccountVault.app.isSessionOnly {
                    Text(SignInCopy.sessionNote)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .accessibilityIdentifier("sign-in-session-only")
                }
                #endif
                if let notice = model.notice, !notice.isEmpty {
                    Label { Text(notice) } icon: { Image(systemName: "info.circle") }
                        .font(Font.inkBot(.callout))
                        .foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("sign-in-notice")
                        .transition(.opacity)
                }
                if let error = model.error, !error.isEmpty, !errorAtField {
                    errorLine(error)
                }
                if !partnerForm, let help = model.onHelp {
                    // [onboarding] §5.12: always there, also before the address has been asked about.
                    Button(String(localized: "Where can I find connection details?")) { focus = nil; help() }
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotTint)
                        .frame(maxWidth: .infinity, minHeight: dp(44))
                        .disabled(model.busy != nil)
                        .accessibilityIdentifier("sign-in-help")
                }
            }
            .frame(maxWidth: dp(440))
            #if targetEnvironment(macCatalyst)
            // [macpass-settings r2] Tab and Shift-Tab go down and up the form's fields in order. The Mac's own Tab
            // went from Username back to the address (and selected it, so the password typed next replaced it).
            .onKeyPress(keys: [.tab], phases: .down) { press in
                guard let next = tabTarget(back: press.modifiers.contains(.shift)) else { return .ignored }
                focus = next
                return .handled
            }
            // [macpass-settings2] The handler above never hears Tab from inside a field (the field's own key loop
            // takes it first, and went from Username back to the address): the controller's Tab key does it.
            .onAppear {
                SignInTabKeys.mover = { back in
                    if let next = tabTarget(back: back, from: SignInTabKeys.currentField()) { focus = next }
                }
                // [macpass-settings2] Add Gateway… and the first run opened with no field focused: typing the
                // address went nowhere until the field was clicked. A Mac form starts in its first field.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    if focus == nil, model.ways == nil { focus = .address }
                }
            }
            #endif
        }
        .padding(.horizontal, partnerForm ? dp(12) : 0)
        .connectionPageMargins(mac: dp(20))
        .firstRunVerticalPadding(top: 0, bottom: 32, centred: centred)
        .frame(maxWidth: .infinity)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.move), fades: true), value: confirming)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.move), fades: true), value: showPasswordLogin)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.move), fades: true), value: model.accessOpen)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.fade), fades: true), value: model.error)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.fade), fades: true), value: model.note)
        .animation(InkBotMotion.swiftUI(.smooth(duration: InkBotMotion.fade), fades: true), value: model.notice)
    }

    private var confirming: Bool {
        model.reviewing && model.waysAreCurrent && (model.reachable || model.manualLogin) && !model.behindAccess
    }

    private var partnerTitle: String {
        if model.behindAccess || model.accessOpen && !confirming { return "Cloudflare Access" }
        guard confirming else { return String(localized: "inkbot.signIn.server", defaultValue: "Connect to server") }
        if showPasswordLogin || model.ways == .password {
            return String(localized: "inkbot.signIn.password", defaultValue: "Sign in with password")
        }
        if model.ways == .both { return String(localized: "inkbot.signIn.choose", defaultValue: "Choose how to sign in") }
        return String(localized: "Sign in to Hermes")
    }

    @ViewBuilder private var header: some View {
        if partnerForm {
            VStack(alignment: .leading, spacing: dp(16)) {
                HStack(spacing: dp(8)) {
                    InkBotPartnerAnchor()
                        .frame(width: dp(48), height: dp(48))
                        .accessibilityHidden(true)
                    Text(verbatim: "Hermes")
                        .font(Font.inkBot(.subheadline, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                }
                InkBotTypedHeading(title: partnerTitle, busy: model.busy != nil || model.checking)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("sign-in-heading")
            }
            .frame(maxWidth: dp(440), alignment: .leading)
        } else {
            standardHeader
        }
    }

    private var standardHeader: some View {
        VStack(spacing: dp(10)) {
            InkBotConnectionMark(side: 68)
                .background { FeatherHalo(compact: true) }
                .padding(.bottom, dp(12))
            Text(confirming ? String(localized: "Sign in to Hermes") : (accessPage ? "Cloudflare Access" : String(localized: "Connect an agent")))
                .font(Font.inkBot(.title, weight: .inkBotBold)).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("sign-in-heading")
            if !accessPage || confirming {
                Text(confirming ? String(localized: "Check the server address before signing in.") :
                        String(localized: "Choose where your agent runs"))
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: dp(440))
    }

    private var serverAddress: some View {
        Text(verbatim: model.address)
            .font(Font.inkBot(.subheadline))
            .foregroundStyle(Color.inkBotLabel2)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private var serverSummary: some View {
        let address = VStack(alignment: .leading, spacing: dp(InkBotSpacing.titleGap)) {
            serverAddress
        }
        let actions = HStack(spacing: dp(InkBotSpacing.controlGap)) {
            Button(String(localized: "Change")) {
                model.leftForGuide()
                model.reviewing = false
                model.manualLogin = false
                showPasswordLogin = false
                focus = .address
            }.frame(minHeight: 44)
            if model.ways?.showsNous == true, model.ownLoginTitle == nil, !showPasswordLogin {
                NousAccountMenu(id: "sign-in-nous-other") { focus = nil; model.signInWithOtherNousAccount() }
            }
        }
        // Keep the entire destination visible when a long host competes with account actions.
        return ViewThatFits(in: .horizontal) {
            if !signInTypeSize.isAccessibilitySize {
                HStack(spacing: dp(InkBotSpacing.itemGap)) {
                    address
                    Spacer(minLength: 0)
                    actions
                }
            }
            VStack(alignment: .leading, spacing: dp(InkBotSpacing.controlGap)) {
                address
                actions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(partnerForm ? 0 : dp(InkBotSpacing.cardInset))
        .background(partnerForm ? Color.clear : Color(uiColor: InkBotPalette.card),
                    in: RoundedRectangle(cornerRadius: InkBotShape.radius(16, .card)))
        .disabled(model.busy != nil)
    }

    private func method(_ title: String, _ symbol: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Color.inkBotTintText).frame(width: 24)
                    .accessibilityHidden(true)
                Text(title).font(Font.inkBot(.body))
                    .foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: "chevron.right").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    .accessibilityHidden(true)
            }.padding(.vertical, dp(InkBotSpacing.controlGap)).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }

    @ViewBuilder private var connectionMethods: some View {
        if partnerForm {
            let layout = signInTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: dp(8)))
                : AnyLayout(HStackLayout(spacing: dp(16)))
            layout {
                if !model.behindAccess {
                    Button {
                        focus = nil
                        qrScanner = .hermes
                    } label: {
                        Label(String(localized: "inkbot.signIn.scan", defaultValue: "Scan to connect"), systemImage: "qrcode.viewfinder")
                            .frame(minHeight: dp(44))
                    }
                    .accessibilityIdentifier("sign-in-hermes-scan-qr")
                    if !signInTypeSize.isAccessibilitySize { Divider().frame(height: dp(16)) }
                }
                Button {
                    focus = nil
                    selectedMethod = nil
                    showOtherMethods = true
                } label: {
                    Label(String(localized: "inkbot.signIn.more", defaultValue: "More options"), systemImage: "ellipsis")
                        .frame(minHeight: dp(44))
                }
                .accessibilityIdentifier("sign-in-advanced")
            }
            .font(Font.inkBot(.subheadline, weight: .medium))
            .foregroundStyle(Color.inkBotLabel)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .disabled(model.busy != nil)
        } else {
            standardConnectionMethods
        }
    }

    /// Wait until UIKit has dismissed the sheet before pushing a controller or presenting Cloud.
    private func openSelectedMethod() {
        let choice = selectedMethod
        selectedMethod = nil
        guard model.busy == nil, !confirming, let choice else { return }
        switch choice {
        case .cloud: model.onCloud?()
        case .ssh: model.onSSH?()
        case .access:
            if let open = model.onAccess { open() } else { model.accessOpen = true }
        }
    }

    private func chooseMethod(_ method: OtherMethod) {
        selectedMethod = method
        showOtherMethods = false
    }

    private var otherMethodsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(String(localized: "Other connection methods"))
                        .font(Font.inkBot(.title3, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { showOtherMethods = false } label: {
                        Image(systemName: "xmark").frame(width: dp(44), height: dp(44))
                    }
                    .foregroundStyle(Color.inkBotLabel)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("sign-in-advanced-close")
                }
                .padding(.bottom, dp(12))
                if model.onCloud != nil {
                    method(String(localized: "Sign in to Hermes Cloud"), "cloud", "sign-in-cloud") { chooseMethod(.cloud) }
                    Divider()
                }
                if !model.accessOpen {
                    method("Cloudflare Access", "lock.shield", "sign-in-access-open") { chooseMethod(.access) }
                    if model.onSSH != nil { Divider() }
                }
                if model.onSSH != nil {
                    method("SSH", "terminal", "sign-in-ssh") { chooseMethod(.ssh) }
                }
            }
            .padding(dp(24))
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.inkBotPage.ignoresSafeArea())
        .presentationDetents(signInTypeSize.isAccessibilitySize ? [.large] : [.height(dp(288)), .large])
        .presentationDragIndicator(.visible)
    }

    private var standardConnectionMethods: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.behindAccess {
                method(DeviceWord.isMac ? String(localized: "Choose QR Image") : String(localized: "Scan QR code"),
                       "qrcode.viewfinder", "sign-in-hermes-scan-qr") {
                    focus = nil
                    qrScanner = .hermes
                }
                Divider()
            }
            if let cloud = model.onCloud {
                method(String(localized: "Sign in to Hermes Cloud"), "cloud", "sign-in-cloud", action: cloud)
                Divider()
            }
            DisclosureGroup(isExpanded: $advanced) {
                if !model.accessOpen {
                    method("Cloudflare Access", "lock.shield", "sign-in-access-open") {
                        focus = nil
                        if let open = model.onAccess { open() } else { model.accessOpen = true }
                    }
                }
                if let ssh = model.onSSH { method("SSH", "terminal", "sign-in-ssh", action: ssh) }
            } label: {
                Label(String(localized: "Advanced connection"), systemImage: "slider.horizontal.3").foregroundStyle(Color.inkBotLabel)
                    .frame(minHeight: 52)
                    .accessibilityIdentifier("sign-in-advanced")
            }
        }
        .padding(.horizontal, 16)
        .background(Color(uiColor: InkBotPalette.card), in: RoundedRectangle(cornerRadius: 18))
        .disabled(model.busy != nil)
    }

    private var addressField: some View {
        let label = String(localized: "Server address")
        let placeholder = "https://"
        return VStack(alignment: .leading, spacing: dp(6)) {
            Text(label).font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
            HStack(spacing: dp(12)) {
                Image(systemName: partnerForm ? "link" : "globe")
                    .font(Font.inkBot(.body))
                    .foregroundStyle(Color.inkBotLabel2)
                    .accessibilityHidden(true)
                TextField(placeholder, text: Binding(get: { model.address }, set: { model.editAddress($0) }),
                          prompt: Text(verbatim: placeholder).foregroundColor(.inkBotLabel2))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .address)
                    .onSubmit(addressSubmitted)
                    .accessibilityLabel(label)
                    .inkBotFieldValidity(invalid: model.addressInvalid, message: model.error)
                    .accessibilityFocused($spoken, equals: .address)
                    .accessibilityIdentifier("sign-in-address")
                if model.checking && !partnerForm {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking the address")
                } else if model.address.isEmpty {
                    // One tap for the address Hermes (or the setup) sent: the system's own Paste, so nothing asks for
                    // permission, and a whole pasted message gives up the address in it.
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in
                            focus = nil
                            model.fill(address: SignInAddress.pasted(text))
                        }
                    }
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .inkBotGlassButtonStyle()
                    .tint(partnerForm ? Color.inkBotTintText : Color.inkBotLabel)
                    .accessibilityIdentifier("sign-in-paste")
                } else if partnerForm {
                    Button {
                        model.editAddress("")
                        focus = .address
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.inkBotLabel2)
                            .frame(width: dp(44), height: dp(44))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                    .accessibilityIdentifier("sign-in-clear")
                }
            }
            .fieldStyle(height: max(fieldHeight, dp(56)), invalid: model.addressInvalid)
            if !partnerForm && !model.addressInvalid {
                Text(String(localized: "Use the remote access address from Hermes on your computer."))
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).padding(.top, 4)
            }
            if model.addressInvalid, let error = model.error, !error.isEmpty {
                errorLine(error).padding(.top, dp(4))
            }
        }
        .disabled(model.busy != nil)
    }

    /// [cf-access] The Cloudflare Access service token for this address, right under it (public issue #37).
    private var accessFields: some View {
        VStack(alignment: .leading, spacing: dp(12)) {
            if !accessPage {
                Button(String(localized: "Close")) { focus = nil; model.closeAccess() }
                    .frame(minHeight: 44).accessibilityIdentifier("sign-in-access-close")
            }
            VStack(alignment: .leading, spacing: dp(6)) {
                Text("\(SignInCopy.Access.title) \(SignInCopy.Access.clientId)").font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                TextField(SignInCopy.Access.clientId, text: Binding(get: { model.accessId }, set: { model.editAccess($0, secret: false) }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .accessId)
                    .onSubmit { if model.access != nil { model.ask() }; focus = .accessSecret }
                    .fieldStyle(height: fieldHeight, invalid: false)
                    .accessibilityIdentifier("sign-in-access-id")
            }
            VStack(alignment: .leading, spacing: dp(6)) {
                Text(SignInCopy.Access.clientSecret).font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                SecureField(SignInCopy.Access.clientSecret, text: Binding(get: { model.accessSecret }, set: { model.editAccess($0, secret: true) }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .accessSecret)
                    // [Mac UI check 2026-11-13] Return goes on, as Return in the address does (it only left the field).
                    .onSubmit(addressSubmitted)
                    .fieldStyle(height: fieldHeight, invalid: false)
                    .accessibilityIdentifier("sign-in-access-secret")
            }
            Text(SignInCopy.Access.footnote)
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color.inkBotLabel2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(model.busy != nil)
    }

    /// UX study #73: a next step from the start. It asks about the address now (as Return does) and shows the check;
    /// the sign-in controls take its place when the answer comes.
    private var continueButton: some View {
        let empty = model.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button(action: addressSubmitted) {
            HStack(spacing: dp(8)) {
                if partnerForm && model.checking { InkBotWaitingCursor().accessibilityHidden(true) }
                if model.checking {
                    Text(String(localized: "Checking…"))
                } else if partnerForm && model.reviewing && model.waysAreCurrent && !model.reachable && !model.behindAccess {
                    Text(String(localized: "inkbot.signIn.retry", defaultValue: "Retry"))
                } else {
                    Text(String(localized: "Continue"))
                }
                if !model.checking && !partnerForm { Image(systemName: "arrow.right").accessibilityHidden(true) }
            }
        }
        .buttonStyle(FeatherButtonStyle())
        .disabled(empty || model.checking || model.busy != nil)
        .accessibilityIdentifier("sign-in-continue")
    }

    @ViewBuilder private var waitingIndicator: some View {
        if partnerForm {
            InkBotWaitingCursor().accessibilityHidden(true)
        } else {
            ProgressView().tint(Color.inkBotOnTintFill)
        }
    }

    @ViewBuilder private func options(_ ways: SignInWays) -> some View {
        VStack(alignment: .leading, spacing: dp(16)) {
            if ways == .nous && !partnerForm { optionalName }
            if ways.showsNous && (ways != .both || !showPasswordLogin) {
                Button(action: { focus = nil; model.signInWithNous() }) {
                    HStack(spacing: dp(8)) {
                        if model.busy == .nous { waitingIndicator }
                        Text(model.busy == .nous ? String(localized: "Signing In…") : model.browserTitle)
                    }
                }
                .buttonStyle(FeatherButtonStyle())
                .disabled(model.busy != nil)
                .accessibilityIdentifier("sign-in-nous")
                if ways == .nous && partnerForm { optionalName }
                if ways == .both {
                    Button(String(localized: "Use username and password")) {
                        showPasswordLogin = true
                    }
                    .frame(maxWidth: .infinity, minHeight: dp(44))
                    .disabled(model.busy != nil)
                    .accessibilityIdentifier("sign-in-use-password")
                }
            }
            if ways.showsPassword && (ways != .both || showPasswordLogin) {
                passwordFields.id("login-credentials")
                if !partnerForm { optionalName }
                Button(action: { focus = nil; model.signInWithPassword() }) {
                    HStack(spacing: dp(8)) {
                        if model.busy == .password { waitingIndicator }
                        Text(model.busy == .password ? String(localized: "Signing In…") : String(localized: "Sign In")).font(Font.inkBot(.headline))
                    }
                    .frame(maxWidth: .infinity, minHeight: fieldHeight - dp(16))
                }
                .buttonStyle(FeatherButtonStyle())
                .disabled(model.busy != nil)
                .accessibilityIdentifier("sign-in-password-button")
                if partnerForm { optionalName }
                if ways == .both {
                    Button(String(localized: "Back")) {
                        focus = nil
                        model.password = ""
                        showPasswordLogin = false
                    }
                    .frame(maxWidth: .infinity, minHeight: dp(44))
                    .disabled(model.busy != nil)
                    .accessibilityIdentifier("sign-in-back-to-methods")
                }
            }
        }
    }

    @ViewBuilder private var passwordFields: some View {
        if let webOrigin = model.webFieldsOrigin() {
            VStack(alignment: .leading, spacing: dp(6)) {
                Text("Username & Password").font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                SignInWebFieldsRepresentable(
                    origin: webOrigin,
                    username: model.username,
                    password: model.password,
                    rowHeight: fieldHeight,
                    disabled: model.busy != nil,
                    focusToken: webFocusToken,
                    focusPassword: webFocusPassword,
                    onChange: { username, password, filled in
                        if filled { focus = nil }
                        model.applyWebFill(username: username, password: password, filled: filled)
                    },
                    onGo: {
                        focus = nil
                        model.signInWithPassword()
                    }
                )
                .frame(height: LoginWebFields.totalHeight(rowHeight: fieldHeight))
                .background(RoundedRectangle(cornerRadius: InkBotShape.radius(12, .card), style: .continuous).fill(Color(uiColor: InkBotPalette.searchFill)))
                .clipShape(RoundedRectangle(cornerRadius: InkBotShape.radius(12, .card), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: InkBotShape.radius(12, .card), style: .continuous)
                    .strokeBorder(Color.inkBotRed, lineWidth: model.passwordInvalid ? 1.5 : 0))
                .inkBotFieldValidity(invalid: model.passwordInvalid, message: model.error)
                .accessibilityFocused($spoken, equals: .password)
                .opacity(model.busy != nil ? 0.5 : 1)
                if model.passwordInvalid, !model.addressInvalid, let error = model.error, !error.isEmpty {
                    errorLine(error).padding(.top, dp(4))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: dp(12)) {
                VStack(alignment: .leading, spacing: dp(6)) {
                    Text("Username").font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                    TextField(String(localized: "Username"), text: $model.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .username)
                        .onSubmit { focus = .password }
                        .fieldStyle(height: fieldHeight, invalid: false)
                        .accessibilityIdentifier("sign-in-username")
                }
                VStack(alignment: .leading, spacing: dp(6)) {
                    Text("Password").font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
                    SecureField(String(localized: "Password"), text: $model.password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focus, equals: .password)
                        .onSubmit { focus = nil; model.signInWithPassword() }
                        .fieldStyle(height: fieldHeight, invalid: model.passwordInvalid)
                        .inkBotFieldValidity(invalid: model.passwordInvalid, message: model.error)
                        .accessibilityFocused($spoken, equals: .password)
                        .accessibilityIdentifier("sign-in-password")
                    if errorAtField, model.passwordInvalid, !model.addressInvalid, let error = model.error, !error.isEmpty {
                        errorLine(error).padding(.top, dp(4))
                    }
                }
            }
            .disabled(model.busy != nil)
        }
    }

    /// [onboarding] The optional Name (§5.13; `W:src/main.ts:187`): under Password, or under the address for Nous only.
    private var optionalName: some View {
        DisclosureGroup(String(localized: "Custom name (optional)"), isExpanded: $showName) { nameField }
            .font(Font.inkBot(.subheadline))
            .foregroundStyle(Color.inkBotLabel2)
            .tint(Color.inkBotTintText)
            .disabled(model.busy != nil)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            Text(OnboardingCopy.nameLabel).font(Font.inkBot(.footnote, weight: .medium)).foregroundStyle(Color.inkBotLabel2)
            // The field keeps its own text: a binding that shortens what was just typed leaves the extra characters on
            // show, so the cap is applied here, a turn later, and the model gets the capped text.
            TextField(OnboardingCopy.namePlaceholder, text: $nameText)
                .onChange(of: nameText) { _, typed in
                    let capped = String(typed.prefix(OnboardingCopy.nameLimit))
                    if capped != typed { nameText = capped }
                    if model.name != capped { model.name = capped }
                }
                .onChange(of: model.name, initial: true) { _, kept in if nameText != kept { nameText = kept } }
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focus, equals: .name)
                .onSubmit { focus = nil; model.submitFromName() }
                .fieldStyle(height: fieldHeight, invalid: false)
                .accessibilityIdentifier("sign-in-name")
        }
        .disabled(model.busy != nil)
    }

    /// [macpass-settings r2] The fields on show, top to bottom: where Tab (Shift-Tab: `back`) goes from the focused one.
    /// `from`: the field being typed in, when known (`SignInTabKeys.currentField`); else the form’s focus.
    private func tabTarget(back: Bool, from: SignInModel.Field? = nil) -> SignInModel.Field? {
        var order: [SignInModel.Field] = []
        if !confirming {
            order.append(.address)
            if accessPage || model.accessOpen { order += [.accessId, .accessSecret] }
        } else if let ways = model.ways {
            if ways.showsPassword && (ways != .both || showPasswordLogin) { order += [.username, .password] }
            if showName { order.append(.name) }
        }
        // Not knowing where Tab came from, it goes nowhere: going to the address selected it, so what was typed next
        // (a password) replaced the address, on show.
        guard let current = from ?? focus, let index = order.firstIndex(of: current) else { return nil }
        let next = back ? index - 1 : index + 1
        return order.indices.contains(next) ? order[next] : order[back ? order.count - 1 : 0]
    }

    private func focusPasswordEntry() {
        if model.webFieldsOrigin() != nil {
            focus = nil
            webFocusPassword = !model.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            webFocusToken += 1
        } else {
            focus = model.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .username : .password
        }
    }

    private func addressSubmitted() {
        focus = nil
        awaitingWays = true
        model.reviewAddress()
        if !model.checking { awaitingWays = false }
    }
}

/// [autofill] Hosts `LoginWebFields` inside SwiftUI's `SignInView`, reloading the local origin URL only when the
/// gateway address changes and syncing password clears and keyboard focus transitions.
private struct SignInWebFieldsRepresentable: UIViewRepresentable {
    let origin: URL
    let username: String
    let password: String
    let rowHeight: CGFloat
    let disabled: Bool
    let focusToken: Int
    let focusPassword: Bool
    let onChange: (_ username: String, _ password: String, _ filled: Bool) -> Void
    let onGo: () -> Void

    final class Coordinator {
        var lastKnownPassword = ""
        var lastFocusToken = 0
        var onChange: (_ username: String, _ password: String, _ filled: Bool) -> Void
        var onGo: () -> Void

        init(onChange: @escaping (_ username: String, _ password: String, _ filled: Bool) -> Void, onGo: @escaping () -> Void) {
            self.onChange = onChange
            self.onGo = onGo
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange, onGo: onGo)
    }

    func makeUIView(context: Context) -> LoginWebFields {
        let view = LoginWebFields(address: origin, style: .gateway, rowHeight: rowHeight, initialUsername: username)
        let coordinator = context.coordinator
        coordinator.lastKnownPassword = password
        coordinator.lastFocusToken = focusToken
        view.onChange = { u, p, filled in
            coordinator.lastKnownPassword = p
            coordinator.onChange(u, p, filled)
        }
        view.onGo = { coordinator.onGo() }
        view.isUserInteractionEnabled = !disabled
        return view
    }

    func updateUIView(_ view: LoginWebFields, context: Context) {
        let coordinator = context.coordinator
        coordinator.onChange = onChange
        coordinator.onGo = onGo
        view.reloadIfNeeded(address: origin, username: username, rowHeight: rowHeight)
        if password.isEmpty && !coordinator.lastKnownPassword.isEmpty {
            coordinator.lastKnownPassword = ""
            view.clearPassword()
        }
        view.isUserInteractionEnabled = !disabled
        if disabled {
            view.endEditing(true)
        } else if focusToken != coordinator.lastFocusToken {
            coordinator.lastFocusToken = focusToken
            view.focusField(password: focusPassword)
        }
    }
}

struct NousAccountMenu: View {
    let id: String
    let action: () -> Void

    var body: some View {
        Menu {
            Button(SignInCopy.otherNousAccount, action: action).accessibilityIdentifier(id)
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: dp(44), height: dp(44))
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("sign-in-account-menu")
    }
}

private extension View {
    /// A calm, native field: the search-fill rounded rectangle, a red edge only on a wrong address.
    func fieldStyle(height: CGFloat, invalid: Bool) -> some View {
        self
            .font(Font.inkBot(.body))
            .foregroundStyle(Color.inkBotLabel)
            .tint(Color.inkBotTint)
            .padding(.horizontal, dp(14))
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: InkBotShape.radius(16, .card), style: .continuous).fill(Color(uiColor: InkBotPalette.searchFill)))
            .overlay(RoundedRectangle(cornerRadius: InkBotShape.radius(16, .card), style: .continuous)
                .strokeBorder(Color.inkBotRed, lineWidth: invalid ? 1.5 : 0))
    }
}

/// [nous-different-account] Use Another Nous Account, under a Sign in with Nous button: the sheet opens private, so the
/// Nous login Safari remembers can't pick the account (`NousSheetLogin`).
struct NousOtherAccountLink: View {
    let id: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(SignInCopy.otherNousAccount)
                .font(Font.inkBot(.subheadline))
                .frame(maxWidth: .infinity, minHeight: dp(44))   // [ui-sizing] iOS's 44 pt touch (was 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        // [Mac AAA 2026-11-16] Dimmed with the button above it while a sign-in runs (it stayed full blue, looking live).
        .foregroundStyle(isEnabled ? Color.inkBotTintText : Color.inkBotLabel3)
        .accessibilityHint("Signs in to Nous without the login your browser remembers.")
        .accessibilityIdentifier(id)
    }
}

#if targetEnvironment(macCatalyst)
/// [macpass-settings2] Tab and Shift-Tab in the sign-in form on the Mac. The fields' own key loop went from Username back
/// to the address and selected it, so the password typed next replaced the address, on show. The controller hosting
/// the form takes Tab first (`wantsPriorityOverSystemBehavior`) and the form moves its focus down or up its fields.
@MainActor enum SignInTabKeys {
    /// Set by the form on show: moves the focus from the field being typed in.
    static var mover: ((_ back: Bool) -> Void)?

    static let commands: [UIKeyCommand] = [false, true].map { back in
        let command = UIKeyCommand(input: "\t", modifierFlags: back ? .shift : [],
                                   action: back ? #selector(OnboardingStepController.inkBotSignInTabBack)
                                                : #selector(OnboardingStepController.inkBotSignInTab))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    static func move(back: Bool) { mover?(back) }

    /// The field being typed in, from the first responder's placeholder (the fields' words are all different).
    static func currentField() -> SignInModel.Field? {
        FirstResponderFinder.found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.inkBotSignInFindFirstResponder), to: nil, from: nil, for: nil)
        guard let field = FirstResponderFinder.found as? UITextField, let placeholder = field.placeholder else { return nil }
        switch placeholder {
        case SignInCopy.Access.clientId: return .accessId
        case SignInCopy.Access.clientSecret: return .accessSecret
        case "Username": return .username
        case "Password": return .password
        case OnboardingCopy.namePlaceholder: return .name
        case "my-mac.tail1234.ts.net", "https://": return .address
        default: return nil
        }
    }
}

@MainActor private enum FirstResponderFinder { static weak var found: UIResponder? }

extension UIResponder {
    @objc fileprivate func inkBotSignInFindFirstResponder() { FirstResponderFinder.found = self }
}

/// The standalone sign-in screen's host, with the form's Tab keys.
final class SignInHostController<Content: View>: UIHostingController<Content> {
    override var keyCommands: [UIKeyCommand]? { SignInTabKeys.commands }
    @objc func inkBotSignInTab() { SignInTabKeys.move(back: false) }
    @objc func inkBotSignInTabBack() { SignInTabKeys.move(back: true) }
}
#else
final class SignInHostController<Content: View>: UIHostingController<Content> {}
#endif
