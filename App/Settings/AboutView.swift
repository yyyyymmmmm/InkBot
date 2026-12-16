import SwiftUI
import UIKit

final class AboutController: UIHostingController<InkBotScaledRoot<AboutView>> {
    init(services: any AppServices, router: SettingsRouter) {
        super.init(rootView: InkBotScaledRoot(AboutView(services: services, router: router)))
        title = String(localized: "About InkBot")
        navigationItem.largeTitleDisplayMode = .never
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct AboutView: View {
    let services: any AppServices
    let router: SettingsRouter

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return String(localized: "\(short) (\(build))")
    }

    var body: some View {
        List { Group {
            Section {
                VStack(spacing: dp(6)) {
                    WornAppIcon(side: dp(76)).padding(.bottom, dp(6))
                    Text(verbatim: AppIconChoice.inkBot.title)
                        .font(Font.inkBot(.title2, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                    Text(verbatim: Self.appVersion)
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .accessibilityLabel(Text("Version"))
                        .accessibilityValue(Text(verbatim: Self.appVersion))
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, dp(16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                if let version = (services as? SettingsServices)?.gatewayVersion, !version.isEmpty {
                    SettingsRowLabel(title: String(localized: "Gateway version"), systemImage: "server.rack", value: version)
                }
                projectLink("Official Website", symbol: "globe", url: InkBotLinks.website, id: "website")
                NavRow(title: String(localized: "Open-Source Acknowledgements"), systemImage: "chevron.left.forwardslash.chevron.right") {
                    router.push(String(localized: "Open-Source Acknowledgements"), InkBotCreditsView(router: router))
                }
                .accessibilityIdentifier("about.credits")
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .environment(\.openURL, LinkOpener.openURLAction)
    }
}

private struct InkBotCreditsView: View {
    let router: SettingsRouter

    var body: some View {
        List { Group {
            Section {
                projectLink("Project Repository", symbol: "chevron.left.forwardslash.chevron.right", url: InkBotLinks.repository, id: "repository")
                projectLink("Hermes Agent", symbol: "chevron.left.forwardslash.chevron.right", url: InkBotLinks.hermesAgent, id: "hermes-agent")
                NavRow(title: String(localized: "Open-Source Licenses"), systemImage: "doc.text") {
                    router.push(String(localized: "Open-Source Licenses"), LicensesView(router: router))
                }
                .accessibilityIdentifier("about.licenses")
            } footer: { InkBotSectionFooter {
                Text("InkBot is based on Hermes HQ and connects to Hermes Agent by Nous Research. We thank the authors and contributors of both projects.")
            } }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .environment(\.openURL, LinkOpener.openURLAction)
    }
}

struct InkBotHelpView: View {
    let services: any AppServices
    let router: SettingsRouter
    var reveal: String? = nil
    @State private var revealed: String?
    @State private var revealDone = false
    @State private var perfLog = LogUploader.isEnabled
    @State private var detailed = AppLog.detailed

    @State private var logsExpanded = false
    @State private var expandedTopic: String?

    @Environment(\.layoutDirection) private var direction

    private func expansionRow(_ title: String, symbol: String, expanded: Bool, action: @escaping () -> Void) -> some View {
        Button {
            InkBotMotion.withAnimation { action() }
        } label: {
            HStack(spacing: dp(8)) {
                SettingsRowLabel(title: title, systemImage: symbol)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsChevron()
                    .rotationEffect(.degrees(expanded ? (direction == .rightToLeft ? -90 : 90) : 0))
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .inkBotMacFormRowHeight()
        .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
    }

    @ViewBuilder
    private func answer(_ symbol: String, _ question: String.LocalizationValue, _ explanation: LocalizedStringKey) -> some View {
        let expanded = expandedTopic == symbol
        expansionRow(String(localized: question), symbol: symbol, expanded: expanded) {
            expandedTopic = expanded ? nil : symbol
        }
        if expanded {
            Text(explanation)
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotLabel2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.vertical, dp(6))
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
        List { Group {
            Section {
                answer("server.rack", "How do I connect to a server?",
                       "Open Manage Connections below, add your gateway and enter the address and credentials supplied by its administrator. If it is on a private network, connect to that network first.")
                answer("person.badge.plus", "How do I create an agent?",
                       "Open Agents and tap the plus button. Give the agent a name, then follow the setup steps. If the button is missing, check whether your gateway allows creating agents.")
                answer("cpu", "How do I choose a model?",
                       "Select your agent, then search Settings for Model. Choose a model available on the current gateway. If the list is empty, check that a provider has been configured.")
            } header: { InkBotSectionLabel { Text("Getting Started") } }
            Section {
                answer("wifi.exclamationmark", "Why can’t I connect?",
                       "Check the gateway address and port in Manage Connections. For a timeout, check the network and server status. If sign-in is rejected, verify your credentials with the administrator.")
                answer("bubble.left", "Why won’t my message send?",
                       "Check the current connection and the selected model. After reconnecting, check whether the message arrived before retrying, especially if it starts a task.")
                answer("clock", "Why didn’t my scheduled task run?",
                       "Check whether the task is enabled and confirm the next run time. Review its run history. If it finished but no message arrived, check where the result was sent.")
            } header: { InkBotSectionLabel { Text("Frequently Asked Questions") } }
            let isOpenClaw = services.account?.isOpenClaw == true
            Section {
                NavRow(title: String(localized: "Manage Connections"), systemImage: "network") {
                    SettingsNavigator.openRoot("gateway", router: router)
                }
                .accessibilityIdentifier("help.connections")
                NavRow(title: String(localized: "Diagnostics"), systemImage: "stethoscope") {
                    router.push(String(localized: "Diagnostics"), DiagnosticsView(services: services, router: router))
                }
                .accessibilityIdentifier("about.diagnostics")
                expansionRow(String(localized: "Log settings"), symbol: "doc.text.magnifyingglass", expanded: logsExpanded) {
                    logsExpanded.toggle()
                }
                .accessibilityIdentifier("help.logs")
                if logsExpanded {
                    if !isOpenClaw {
                        Toggle(isOn: Binding(get: { perfLog }, set: { on in
                            Haptics.play(.selection)
                            perfLog = on
                            LogUploader.shared.setEnabled(on)
                            AppLog.note("settings", "performance logs \(on ? "on" : "off")")
                        })) {
                            Text("Send Performance Logs to Hermes").foregroundStyle(Color.inkBotLabel)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // [mac] Stress test 2026-10-28 round 8: the form's one row height (this one-line switch row was 67 pt
                        // against Diagnostics' 53).
                        .padding(.vertical, DeviceWord.isMac ? 0 : dp(4))
                        .inkBotMacFormRowHeight()
                        .accessibilityIdentifier("about.perf-log")
                        .revealRow("about.perf-log", revealed)
                    }
                    // Detailed Logging writes this device's own log (Diagnostics' Share Logs), whether or not anything is sent,
                    // so it is always here (it was hidden, and still on, while Send Performance Logs was off).
                    // Uniform 1-line rows in Troubleshooting: explanations live in the section footer and Mac tooltips.
                    let detailedHelp = String(localized: "Every request, reply step and send, in this \(DeviceWord.name)’s log, so problems can be traced afterwards.")
                    Toggle(isOn: Binding(get: { detailed }, set: { on in
                        Haptics.play(.selection)
                        detailed = on
                        AppLog.setDetailed(on)
                    })) {
                        Text("Detailed Logging").foregroundStyle(Color.inkBotLabel)
                    }
                    .padding(.vertical, DeviceWord.isMac ? 0 : dp(4))
                    .inkBotMacFormRowHeight()
                    .accessibilityHint(detailedHelp)
                    .help(detailedHelp)
                    .accessibilityIdentifier("about.detailed-log")
                    .revealRow("about.detailed-log", revealed)
                }
            } header: { InkBotSectionLabel {
                // Stress test 2026-10-28 round 7 (both): the header said "Diagnostics" right above the Diagnostics row.
                Text("Troubleshooting")
            } } footer: { InkBotSectionFooter {
                if logsExpanded && isOpenClaw {
                    Text("Detailed logs stay on this \(DeviceWord.name) until you share them from Diagnostics.")
                } else if logsExpanded {
                    Text(String(localized: "Timings and connection events go only to \(HostWord.localizedPhrase), never anyone else, with no message content. Detailed Logging records requests and replies in this \(DeviceWord.name)’s own log."))
                }
            } }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .environment(\.openURL, LinkOpener.openURLAction)
        .onChange(of: logsExpanded) { _, expanded in
            // The final section can open below the fold. Keep both switches visible.
            guard expanded, revealed == nil else { return }
            InkBotMotion.withAnimation { proxy.scrollTo("about.detailed-log", anchor: .center) }
        }
        .task {
            guard let reveal, !revealDone else { return }
            revealDone = true
            revealed = reveal
            logsExpanded = true
            try? await Task.sleep(for: .milliseconds(250))   // the page in place before it scrolls
            InkBotMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
            try? await Task.sleep(for: .seconds(1.4))
            revealed = nil
        }
        }
    }
}

@MainActor
private func projectLink(_ title: String.LocalizationValue, symbol: String, url: URL, id: String) -> some View {
    Link(destination: url) {
        HStack(spacing: dp(12)) {
            SettingsRowLabel(title: String(localized: title), systemImage: symbol)
            Spacer()
            Image(systemName: "arrow.up.right").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel3)
        }
        .accessibilityElement(children: .combine)
    }
    .inkBotMacFormRowHeight()
    .accessibilityIdentifier("about." + id)
}

enum InkBotDocument: String, CaseIterable {
    case privacy, terms

    var title: String {
        switch self {
        case .privacy: String(localized: "Privacy Policy")
        case .terms: String(localized: "User Agreement")
        }
    }

    var symbol: String { self == .privacy ? "lock.shield" : "doc.text" }

    var sections: [(heading: String, body: String)] {
        switch self {
        case .privacy: [
            (String(localized: "Your connection"),
             String(localized: "InkBot connects to the gateway you choose. It remembers the gateway address and uses the system keychain to store sign-in credentials for reconnection.")),
            (String(localized: "Messages and files"),
             String(localized: "When you send messages, files or tasks, your gateway receives them and may pass them to the models and tools you configure. Local drafts and cached content may remain on this device.")),
            (String(localized: "Permissions and voice"),
             String(localized: "Voice input uses the microphone. Depending on your setup, audio may be sent to a transcription service. You can manage microphone, camera, photo and notification permissions in system settings.")),
            (String(localized: "Logs and diagnostics"),
             String(localized: "Detailed logging can record requests and replies on this device. When performance logging is available and enabled, timings and connection events go to your gateway. Manage both options in Help Center. Review diagnostic files before sharing them.")),
            (String(localized: "Managing your data"),
             String(localized: "Signing out does not delete data held by the gateway or other providers. To manage or delete remote records, use the relevant service or contact its administrator.")),
        ]
        case .terms: [
            (String(localized: "Using InkBot"),
             String(localized: "InkBot is a client for working with your configured gateway. Use only accounts, servers and resources you are authorized to access. Keep your credentials secure.")),
            (String(localized: "Content and permissions"),
             String(localized: "Before sending content, make sure you have permission to share it with the gateway and any connected services. Do not use InkBot to access other people’s data without permission or disrupt their services.")),
            (String(localized: "AI responses and actions"),
             String(localized: "AI responses can be inaccurate. Verify important information. Before authorizing an agent to run commands, change files or send messages, check the target, permissions and expected result.")),
            (String(localized: "Connected services"),
             String(localized: "Gateways, model providers and tools may have their own terms, privacy policies and fees. Check them before connecting. Service availability depends on your network and provider.")),
            (String(localized: "Open-source software"),
             String(localized: "InkBot includes open-source components. See Open-Source Licenses in About for the applicable notices and licenses.")),
        ]
        }
    }
}

struct InkBotDocumentView: View {
    let document: InkBotDocument

    @State private var columnInset = InkBotSpace.s20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: dp(24)) {
                ForEach(document.sections, id: \.heading) { section in
                    VStack(alignment: .leading, spacing: dp(8)) {
                        Text(section.heading)
                            .font(Font.inkBot(.headline))
                            .accessibilityAddTraits(.isHeader)
                        Text(section.body)
                            .font(Font.inkBot(.body))
                            .lineSpacing(dp(4))
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(Color.inkBotLabel)
            .frame(maxWidth: 680)
            .padding(.horizontal, DeviceWord.isMac ? dp(20) : dp(columnInset))
            .padding(.top, DeviceWord.isMac ? dp(20) : dp(InkBotSpacing.itemGap))
            .padding(.bottom, dp(20))
            .frame(maxWidth: .infinity)
        }
        .settingsColumnInset($columnInset)
        .inkBotGroupedPage()
        .accessibilityIdentifier("about.document." + document.rawValue)
    }
}

/// Settings › About › Open-Source Licenses ([morepages] docs/spec/3x-morepages.md §7): the intro, then one row per
/// notice (name over "version · license"); a row pushes its text. The list is `licenses.json`, generated by
/// scripts/licenses.py, read when the page opens.
struct LicensesView: View {
    let router: SettingsRouter
    @State private var notices: [LicenseNotice]?
    @State private var failed = false

    static func reflow(_ text: String) -> String { LicenseNotices.reflow(text) }

    var body: some View {
        List { Group {
            Section {
                if let notices {
                    ForEach(notices) { notice in
                        Button {
                            router.push(notice.name, LicenseTextView(notice: notice))
                        } label: {
                            HStack(spacing: dp(12)) {
                                VStack(alignment: .leading, spacing: dp(2)) {
                                    Text(notice.name).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel)
                                    if !notice.meta.isEmpty {
                                        Text(notice.meta).font(Font.inkBotDetail).foregroundStyle(Color.inkBotDetail)
                                    }
                                }
                                Spacer(minLength: 12)
                                SettingsChevron()  // [mac] Stress test 2026-10-28 #51: no › on the Mac
                            }
                            .inkBotRowPadding(4)   // [mac] Stress test 2026-10-28 round 9: the list's one room on the Mac
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("license-row-\(notice.name)")
                    }
                } else if failed {
                    Text(LicenseNotices.failure).foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12))
                        .accessibilityIdentifier("licenses.failed")
                } else {
                    InkBotDelayedProgressView(label: String(localized: "Loading…"), labelFont: Font.inkBot(.body))
                        .inkBotRowPadding(4)   // [mac] Stress test 2026-10-28 round 9: the list's one room on the Mac
                }
            } header: { InkBotSectionLabel {
                Text(LicenseNotices.intro)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .textCase(nil)
                    .padding(.bottom, dp(8))
                    .accessibilityIdentifier("licenses.intro")
            } }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .accessibilityIdentifier("licenses.list")
        .task {
            guard notices == nil else { return }
            if let loaded = await LicenseNotices.load() { notices = loaded } else { failed = true }
        }
    }
}

/// One notice's text, re-flowed so the system wraps it.
struct LicenseTextView: View {
    let notice: LicenseNotice
    @State private var text: String?

    @State private var columnInset = InkBotSpace.s20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: dp(12)) {
                if !notice.meta.isEmpty {
                    Text(notice.meta).font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                }
                Text(text ?? "")
                    .font(Font.inkBot(DeviceWord.isMac ? .footnote : .body))
                    .foregroundStyle(Color.inkBotLabel)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("license.text")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DeviceWord.isMac ? 0 : dp(columnInset))
            .padding(.top, DeviceWord.isMac ? dp(16) : dp(InkBotSpacing.itemGap))
            .padding(.bottom, dp(16))
        }
        .settingsColumnInset($columnInset)
        // [macpass-settings2] On the Mac the text ran the whole pane (~760 pt lines, from the sidebar's edge) while the
        // list it opened from is the centred readable column: the same column now.
        .inkBotMacReadableColumn()
        .background(Color.inkBotGroupedPage)
        .task {
            let raw = notice.text
            text = await Task.detached { LicenseNotices.reflow(raw) }.value
        }
    }
}

/// Settings › About › Share Logs: the Logs folder (app log, crash records, iOS crash reports) as one zip.
enum LogSharing {
    static func summary() -> String {
        let records = DiagnosticLog.shared.crashRecords()
        guard let last = records.first else {
            return String(localized: "The app keeps a log of what it did and any crashes, on this \(DeviceWord.name) only. No messages or passwords are in it.")
        }
        let date = (try? last.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(localized: "recently")
        return records.count == 1
            ? String(localized: "1 crash record; latest \(date). Share it with the developer. No messages or passwords are in the log.")
            : String(localized: "\(records.count) crash records; latest \(date). Share them with the developer. No messages or passwords are in the log.")
    }

    /// A zip still being made: a second tap waits for it rather than making another.
    @MainActor private static var making = false

    /// `anchor`: the tapped button's frame in window coordinates, where the iPad's and the Mac's popover points (the
    /// middle of the page when it isn't known; it had sat in the page's top-left corner).
    @MainActor static func share(from presenter: UIViewController?, anchor: CGRect = .zero) {
        guard let presenter, !making else { return }
        AppLog.note("screen", "share logs")
        making = true
        let folder = DiagnosticLog.shared.directory
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "logs-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        let out = tempDir
            .appendingPathComponent("\(AppIdentity.current.displayName) Logs \(DiagnosticLog.fileStamp(Date())).zip")
        Task { @MainActor [weak presenter] in
            // Zipped off the main thread (the folder holds a few megabytes; the app froze while it was made).
            let zip = await Task.detached(priority: .userInitiated) { () -> URL? in
                DiagnosticLog.shared.flush()
                try? FileManager.default.createDirectory(
                    at: tempDir,
                    withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.complete]
                )
                return zipped(folder, to: out)
            }.value
            making = false
            guard let presenter, presenter.view.window != nil else {
                try? FileManager.default.removeItem(at: tempDir)
                return
            }
            if zip == nil { try? FileManager.default.removeItem(at: tempDir) }
            let items: [Any] = zip.map { [$0] } ?? [DiagnosticLog.shared.tail()]
            let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if zip != nil {
                sheet.completionWithItemsHandler = { _, _, _, _ in
                    try? FileManager.default.removeItem(at: tempDir)
                }
            }
            if let popover = sheet.popoverPresentationController, let view = presenter.view {
                popover.sourceView = view
                let button = anchor.isEmpty ? .null : view.convert(anchor, from: nil)
                if button.isNull || !view.bounds.intersects(button) {
                    popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                    popover.permittedArrowDirections = []
                } else {
                    popover.sourceRect = button
                }
            }
            presenter.present(sheet, animated: true)
        }
    }

    /// The Logs folder as one zip at `out`, or nil when it couldn't be made.
    nonisolated private static func zipped(_ folder: URL, to out: URL) -> URL? {
        var zip: URL?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &error) { url in
            try? FileManager.default.removeItem(at: out)
            if (try? FileManager.default.copyItem(at: url, to: out)) != nil {
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: out.path)
                zip = out
            }
        }
        return zip
    }
}
