import SwiftUI

struct StartView: View {
    let go: (OnboardingStep) -> Void
    /// [mac] "On this Mac": the form, with this Mac's own Hermes address filled in (the flow's `showForm`).
    let fill: (String) -> Void
    /// Hermes Cloud: opens its sheet; nil hides the row (the flow has nowhere to open it).
    let cloud: (() -> Void)?
    /// [cf-access] Behind Cloudflare Access: the form with the token's fields open; nil hides the row.
    let access: (() -> Void)?
    /// [openclaw] Connect to an OpenClaw gateway: opens the OpenClaw pairing flow; nil hides the row.
    let openClaw: (() -> Void)?
    /// [ssh] Over SSH: its own screen; false hides the row.
    let ssh: Bool

    init(go: @escaping (OnboardingStep) -> Void, fill: @escaping (String) -> Void = { _ in }, cloud: (() -> Void)? = nil,
         access: (() -> Void)? = nil, openClaw: (() -> Void)? = nil, ssh: Bool = true) {
        self.go = go; self.fill = fill; self.cloud = cloud; self.access = access; self.openClaw = openClaw; self.ssh = ssh
    }

    @State private var preview = false

    var body: some View {
        GuidePage(id: "onboarding.start", heading: String(localized: "Connection guide")) {
            GuideParagraph(String(localized: "InkBot connects to an assistant you run or have access to. Choose the situation that matches yours."))
            topic("sparkles", String(localized: "I don’t have an assistant yet"), "setup") {
                step(1, String(localized: "Choose Hermes or OpenClaw. For a shared assistant, ask its owner for a server address or a device setup code."))
                step(2, String(localized: "For your own assistant, open the installation guide on your computer. Finish setup and send a test message there first."))
                docs("Hermes", "https://hermesagent.com/docs/")
                docs("OpenClaw", "https://docs.openclaw.ai/start/getting-started")
                step(3, String(localized: "Once it replies, follow the Hermes or OpenClaw steps below."))
                if let cloud { action(String(localized: "I have Hermes Cloud"), cloud) }
            }
            topic("desktopcomputer", String(localized: "Find my Hermes address"), "hermes") {
                step(1, String(localized: "On the computer running Hermes, open Web Access in Hermes Desktop. In Terminal, you can also check with hermes webapp --status."))
                step(2, String(localized: "Use a server address reachable from this device with remote sign-in enabled. A localhost address only works on the same computer. Don’t copy a one-time browser login link."))
                step(3, String(localized: "Paste the address into InkBot and tap Continue. Check the server name, then use the sign-in method it offers. Existing Dashboard addresses can also be checked here."))
                docs(String(localized: "Set up remote sign-in"), "https://hermesagent.com/docs/user-guide/features/webapp-auth")
                if DeviceWord.isMac {
                    action(String(localized: "Use the local Dashboard")) { fill(OnboardingCopy.Start.localAddress) }
                }
                if let cloud { action(String(localized: "Sign in to Hermes Cloud"), cloud) }
            }
            topic("qrcode", String(localized: "Pair an OpenClaw device"), "openclaw") {
                step(1, String(localized: "On your computer, open the OpenClaw control panel. Go to Settings → Devices → Connect a device → Create setup code. Or run openclaw qr on the gateway."))
                step(2, String(localized: "Scan the QR code from the connection screen or paste the device setup code. Check the address and tap Connect. Keep the code private."))
                step(3, String(localized: "If approval is requested, match this device in Devices and approve its request. Return to InkBot to check the result. If the code expired, generate a new one."))
                if let openClaw { action(String(localized: "Enter device setup code"), openClaw) }
                docs(String(localized: "OpenClaw pairing guide"), "https://docs.openclaw.ai/channels/pairing")
            }
            topic("wrench.and.screwdriver", String(localized: "Can’t connect or sign in?"), "repair") {
                Text(String(localized: "Server unreachable")).bold()
                Text(String(localized: "Open the address in a browser on this device. Check the port and network. For private servers, join the same Wi-Fi or VPN and try again."))
                Text(String(localized: "No nearby devices")).bold()
                Text(String(localized: "Check local network permission in system settings. If discovery is unavailable, use a setup code or enter the address."))
                Text(String(localized: "Sign-in failed")).bold()
                Text(String(localized: "Confirm the server and use its account. If the web page opens but InkBot can’t sign in, ask the owner to check API compatibility and access restrictions."))
                if let access { action(String(localized: "Use Cloudflare Access"), access) }
                if ssh { action(String(localized: "Connect over SSH")) { go(.ssh) } }
            }
            action(String(localized: "Try an offline example")) { preview = true }
        } footer: {
            GuideActionButton(title: String(localized: "Go to connection"), id: "onboarding.start.connect") { go(.connect) }
        }
        .sheet(isPresented: $preview) { DemoTask() }
    }

    private func topic<Body: View>(_ icon: String, _ title: String, _ id: String, @ViewBuilder body: @escaping () -> Body) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 14, content: body)
                .font(Font.hq(.body)).lineSpacing(3).padding(.vertical, 12)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            Label(title, systemImage: icon).font(Font.hq(.headline)).frame(minHeight: 44)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color(uiColor: HQPalette.card), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("guide." + id)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: "\(number).").bold().foregroundStyle(Color.hqTintText)
            Text(text)
        }.accessibilityElement(children: .combine)
    }

    private func docs(_ title: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            Label(title, systemImage: "arrow.up.right.square").frame(minHeight: 44)
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Text(title).frame(minHeight: 44) }
    }
}

struct GetHermesView: View {
    let go: (OnboardingStep) -> Void
    let cloud: (() -> Void)?
    @State private var links: GuideLinkOpener

    init(actions: GuideActions, go: @escaping (OnboardingStep) -> Void = { _ in }, cloud: (() -> Void)? = nil) {
        self.go = go; self.cloud = cloud
        _links = State(initialValue: GuideLinkOpener(actions: actions, failure: OnboardingCopy.couldNotOpenGuide))
    }

    var body: some View {
        let copy = OnboardingCopy.GetHermes.self
        GuidePage(id: "onboarding.get-hermes", heading: copy.heading, error: links.error) {
            GuideParagraph(copy.lead)
            VStack(spacing: dp(10)) {
                if let cloud {
                    GuideChoiceRow(symbol: OnboardingCopy.Cloud.symbol, title: copy.cloudTitle, text: copy.cloudText,
                                   id: "onboarding.get-hermes.cloud", action: cloud)
                }
                GuideChoiceRow(symbol: copy.installSymbol, title: copy.installTitle, text: copy.installText,
                               id: "onboarding.get-hermes.install") { links.open(OnboardingCopy.Links.hermes) }
            }
            GuideParagraph(copy.after, font: .subheadline)
        } footer: {
            // Nobody is left on the docs: installed, the way on is here. [mac] Back to the question, where a Hermes on
            // this Mac has its own row.
            GuideActionButton(title: copy.installed, id: "onboarding.get-hermes.installed", prominent: false) {
                go(DeviceWord.isMac ? .start : .hermes)
            }
        }
    }
}
