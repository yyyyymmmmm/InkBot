import Testing
import UIKit
@testable import InkBot

struct ArtifactLibrarySelectionTests {
    @Test func sweepUsesDisplayOrderAndRestoresMarksOnReversal() {
        let baseline = ArtifactLibrarySelection(loaded: ["pin", "b", "a", "c"], marked: ["pin", "c"])
        #expect(baseline.swept(from: "b", to: "c") == Set(["pin", "b", "a", "c"]))
        #expect(baseline.swept(from: "b", to: "b") == Set(["pin", "b", "c"]))
        #expect(baseline.swept(from: "c", to: "a") == Set(["pin"]))
        #expect(baseline.swept(from: "c", to: "pin").isEmpty)
        #expect(baseline.swept(from: "b", to: "gone") == Set(["pin", "c"]))
    }

    @Test func equalCountsDoNotMakeDifferentFilesSelected() {
        let selection = ArtifactLibrarySelection(loaded: ["b", "c"], marked: ["a", "b"])
        #expect(selection.selected == ["b"])
        #expect(!selection.allSelected)
        #expect(selection.toggledAll == Set(["b", "c"]))
    }

    @Test func onlyLoadedRowsAreProcessedInDisplayOrder() {
        let selection = ArtifactLibrarySelection(loaded: ["pinned", "new", "other"],
                                                 marked: ["new", "pinned", "outside"])
        #expect(selection.selected == ["pinned", "new"])
        let all = ArtifactLibrarySelection(loaded: ["pinned", "new", "other"], marked: selection.toggledAll)
        #expect(all.allSelected && all.toggledAll.isEmpty)
        let empty = ArtifactLibrarySelection(loaded: [], marked: Set(all.selected))
        #expect(empty.selected.isEmpty && !empty.allSelected && empty.toggledAll.isEmpty)
    }
}

@MainActor struct ArtifactDraftTests {
    private final class LibraryServices: PagesServices {
        let client = PagesFakeClient()
        var account: GatewayAccount? { client.account }
        var gateway: (any GatewayClient)? { client }
        var bots: [Bot] { [] }
        var readOnlyGateway = true
        var onSignOutPages: (() -> Void)?
        var opened: [String] = []
        func chat(for session: SessionSummary) -> ChatSessionModel {
            opened.append(session.id)
            return SpyChatSession()
        }
    }

    @Test func sourceChatStagesOnceAndBackKeepsTheLibrary() {
        guard InkFilePage.enabled else { return }
        let services = LibraryServices()
        let client = services.client
        let store = ArtifactsStore(client: client, account: client.account, directory: nil)
        let library = ArtifactsViewController(store: store, scope: PagesScope(account: client.account),
                                               services: services) { _ in UIViewController() }
        let nav = UINavigationController(rootViewController: library)
        #expect(!library.stageSourceChat(file("empty.md", session: "")))
        #expect(library.stageSourceChat(file("notes.md")))
        #expect(!library.stageSourceChat(file("notes.md")))
        #expect(services.opened == ["s1"])
        #expect(nav.viewControllers.count == 2)
        #expect(nav.transitionCoordinator?.isAnimated != true)
        nav.popViewController(animated: false)
        #expect(nav.topViewController === library)
    }

    @Test func linkedNoteUsesTheExistingSheetAndDoesNotStackSecondTap() {
        guard InkFilePage.enabled else { return }
        let client = PagesFakeClient()
        let source = InkFilePage(name: "start.md", origin: "Notes") { throw CancellationError() }
        let nav = UINavigationController(rootViewController: source)
        let text = ArtifactTextViewController(title: "start.md", markdown: true, language: nil) { "" }
        source.addChild(text)
        text.didMove(toParent: source)
        ArtifactLinkedNotes.wire(text, record: file("start.md"), client: client, account: client.account)
        text.linkOpener?("next.md", nil, text)
        text.linkOpener?("next.md", nil, text)
        #expect(nav.viewControllers.count == 2)
        #expect(nav.topViewController is InkFilePage)
        #expect(source.presentedViewController == nil)
        nav.popViewController(animated: false)
        #expect(nav.topViewController === source)
    }

    private func file(_ path: String, session: String = "s1", profile: String? = nil) -> ArtifactRecord {
        ArtifactRecord(id: "\(session):\(path)", kind: .file, value: path, href: path, label: path, sessionId: session,
                       profile: profile, sessionTitle: "Notes", timestamp: 1000)
    }

    @Test func oldPinsAndDefaultProfileShareTheirSource() throws {
        let files = [file("a"), file("b", profile: "default"), file("c", profile: " ")]
        let source = try #require(ArtifactDraftTarget.sourceChat(files))
        #expect(source.profile == "default")
        #expect(source.id == "s1")
        #expect(ArtifactDraftTarget.resolve(files, agent: nil, bots: []) == .source(source))
    }

    @Test func mixedOrMissingSourcesNeverUseTheFirstFile() {
        for other in [file("b", session: "s2"), file("b", profile: "ivy"), file("b", session: " ")] {
            #expect(ArtifactDraftTarget.resolve([file("a"), other], agent: nil, bots: []) == nil)
            #expect(ArtifactDraftTarget.resolve([other, file("a")], agent: nil, bots: []) == nil)
        }
        #expect(ArtifactDraftTarget.sourceChat([file("a", session: "")]) == nil)
    }

    @Test func explicitAgentMustStillBeVisibleEvenForOneSource() {
        let files = [file("a"), file("b", session: "s2")]
        var bot = Bot(id: "ivy", name: "Ivy", role: nil, preview: nil, lastActive: nil, isWorking: false,
                      unread: false, pinned: false, pinOrder: nil, sectionName: nil, hidden: false,
                      canonicalSessionId: nil, head: nil)
        #expect(ArtifactDraftTarget.resolve(files, agent: bot.id, bots: [bot]) == .agent(bot))
        #expect(ArtifactDraftTarget.resolve([files[0]], agent: bot.id, bots: []) == nil)
        bot.hidden = true
        #expect(ArtifactDraftTarget.resolve([files[0]], agent: bot.id, bots: [bot]) == nil)
    }

    @Test func rejectedLibraryQuestionIsKeptForRetry() throws {
        let viewer = ArtifactTextViewController(title: "notes.md", markdown: true, language: nil) { "# Notes" }
        var attempts = 0
        viewer.libraryAsk = { _, _ in
            attempts += 1
            return attempts > 1
        }
        viewer.loadViewIfNeeded()
        let bar = try #require(viewer.view.subviews.compactMap { $0 as? ArtifactAskBar }.first)
        let failure = try #require(bar.subviews.first { $0.accessibilityIdentifier == "artifact.ask.failure" })
        let send = try #require(bar.subviews.first { $0.accessibilityIdentifier == "artifact.ask.send" })
        let field = try #require(bar.subviews.compactMap { $0 as? UITextView }.first)
        bar.text = "  Summarize  "
        field.selectedRange = NSRange(location: 3, length: 2)
        bar.submit()
        #expect(bar.text == "  Summarize  ")
        #expect(field.selectedRange == NSRange(location: 3, length: 2))
        #expect(!failure.isHidden)
        #expect(send.accessibilityLabel == String(localized: "Try Again"))
        #expect(attempts == 1)
        bar.submit()
        #expect(attempts == 2)
        #expect(bar.text.isEmpty)
        #expect(failure.isHidden)
        #expect(send.accessibilityLabel == String(localized: "Send"))
    }
}

@Suite("Artifact Ask Bar & Duo layout")
struct ArtifactAskBarTests {
    @Test func messageFormatsPageAndTextArtifactPrompts() {
        let page = ArtifactAskBar.message("  Switch chart to weekly  ", file: "revenue.html", path: "reports/revenue.html", isPage: true)
        #expect(page.display == "On revenue.html:\nSwitch chart to weekly")
        #expect(page.text.contains("On revenue.html:\nSwitch chart to weekly"))
        #expect(page.text.contains("(File path: reports/revenue.html)"))
        #expect(page.text.contains("update the file in place"))

        let note = ArtifactAskBar.message("Summarize section 2", file: "plan.md", path: "plan.md", isPage: false)
        #expect(note.display == "On plan.md:\nSummarize section 2")
        #expect(note.text == note.display, "redundant path equal to file name and page-only instruction are omitted")
    }

    @Test func placeholderAdaptsToBotName() {
        #expect(ArtifactAskBar.placeholderText(for: "Otto") == "Ask Otto…")
        #expect(ArtifactAskBar.placeholderText(for: "  Ivy  ") == "Ask Ivy…")
        #expect(ArtifactAskBar.placeholderText(for: "the bot") == "Ask about this artifact…")
        #expect(ArtifactAskBar.placeholderText(for: nil) == "Ask about this artifact…")
    }

    @MainActor @Test func askBarSubmitsTrimmedTextAndClearsField() {
        let bar = ArtifactAskBar(botName: "Wren")
        var sent: [String] = []
        bar.onSend = { sent.append($0) }

        bar.text = "   "
        bar.submit()
        #expect(sent.isEmpty)

        bar.text = "  Make the header smaller  "
        bar.submit()
        #expect(sent == ["Make the header smaller"])
        #expect(bar.text.isEmpty)
    }

    @MainActor @Test func editingClearsRejectionWithoutSubmitting() throws {
        let bar = ArtifactAskBar(botName: "Ivy")
        let failure = try #require(bar.subviews.first { $0.accessibilityIdentifier == "artifact.ask.failure" })
        var attempts = 0
        bar.attemptSend = { _ in attempts += 1; return false }
        bar.onSend = { _ in Issue.record("Rejected question was sent twice") }
        bar.text = "Original"
        bar.submit()
        #expect(!failure.isHidden)
        bar.text = "Revised"
        #expect(failure.isHidden)
        #expect(attempts == 1)
        #expect(bar.text == "Revised")
    }

    @MainActor @Test func htmlPageSheetShowsAskBarWhenTalkableAndHidesWhenReadOnly() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ask-test-\(UUID().uuidString).html")
        try "<!doctype html><html><body><h1>Demo</h1></body></html>".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let readOnly = HTMLPageSheet(file: tmp, source: nil)
        readOnly.loadViewIfNeeded()
        #expect(findView("artifact.ask.bar", in: readOnly.view) == nil)

        var received: [(String, String)] = []
        let source = HTMLPageSheet.Source(
            path: "demo.html",
            context: MediaContext(accountId: "acc", profile: "otto", storedSessionId: "s1"),
            send: nil,
            botName: "Otto",
            comment: { text, display in received.append((text, display)) }
        )
        let talkable = HTMLPageSheet(file: tmp, source: source)
        talkable.loadViewIfNeeded()
        let bar = try #require(findView("artifact.ask.bar", in: talkable.view) as? ArtifactAskBar)
        bar.text = "Add a total row"
        bar.submit()
        #expect(received.count == 1)
        #expect(received[0].1.contains("Add a total row"))
    }

    @MainActor @Test func textViewerInstallsAskBarOnlyWhenHandlerProvided() throws {
        let plain = ArtifactTextViewController(title: "notes.md", markdown: true, language: nil) { "# Notes" }
        plain.loadViewIfNeeded()
        #expect(findView("artifact.ask.bar", in: plain.view) == nil)

        var received: [(String, String)] = []
        let interactive = ArtifactTextViewController(title: "notes.md", markdown: true, language: nil) { "# Notes" }
        interactive.askBotName = "Herald"
        interactive.askFilePath = "docs/notes.md"
        interactive.askHandler = { text, display in received.append((text, display)) }
        interactive.loadViewIfNeeded()
        let bar = try #require(findView("artifact.ask.bar", in: interactive.view) as? ArtifactAskBar)
        bar.text = "List open questions"
        bar.submit()
        #expect(received.count == 1)
        #expect(received[0].0.contains("docs/notes.md"))
        #expect(received[0].1 == "On notes.md:\nList open questions")
    }

    @MainActor @Test func openedArtifactsRespectIPhoneDuoSideSafeArea() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("duo-page-\(UUID().uuidString).html")
        try "<!doctype html><html><body><h1>Duo</h1></body></html>".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // iPhone Duo front screen: 466 × 678 pt with an 84 pt right vertical status/bar column.
        let duoFrame = CGRect(x: 0, y: 0, width: 466, height: 678)
        let duoSafe = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84)
        let usableWidth: CGFloat = 466 - 84

        let window: UIWindow = if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            UIWindow(windowScene: scene)
        } else {
            UIWindow(frame: duoFrame)
        }
        window.frame = duoFrame
        window.isHidden = false
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        let source = HTMLPageSheet.Source(
            path: "duo.html",
            context: MediaContext(accountId: "acc", profile: "otto", storedSessionId: "s1"),
            send: nil,
            botName: "Otto",
            comment: { _, _ in }
        )
        let page = HTMLPageSheet(file: tmp, source: source)
        page.additionalSafeAreaInsets = duoSafe
        window.rootViewController = page
        window.frame = duoFrame
        window.layoutIfNeeded()
        page.view.frame = duoFrame
        page.view.layoutIfNeeded()
        #expect(page.view.safeAreaInsets.right >= 84)
        let pageAsk = try #require(findView("artifact.ask.bar", in: page.view))
        #expect(pageAsk.frame.maxX <= usableWidth, "HTMLPageSheet Ask bar stays clear of the Duo's 84 pt side column")
        let web = try #require(findView("html.page", in: page.view))
        let webFrame = web.convert(web.bounds, to: page.view)
        #expect(webFrame.maxX <= usableWidth, "HTMLPageSheet web view stays clear of the Duo's 84 pt side column")
        #expect(webFrame.maxY <= pageAsk.frame.minY, "HTMLPageSheet web view sits above the Ask bar")

        let textVC = ArtifactTextViewController(title: "plan.md", markdown: true, language: nil) { "# Plan" }
        textVC.askBotName = "Otto"
        textVC.askHandler = { _, _ in }
        textVC.additionalSafeAreaInsets = duoSafe
        window.rootViewController = textVC
        window.frame = duoFrame
        window.layoutIfNeeded()
        textVC.view.frame = duoFrame
        textVC.view.layoutIfNeeded()
        #expect(textVC.view.safeAreaInsets.right >= 84)
        let textAsk = try #require(findView("artifact.ask.bar", in: textVC.view))
        let textBody = try #require(findView("artifact.text.body", in: textVC.view))
        #expect(textAsk.frame.maxX <= usableWidth, "ArtifactTextViewController Ask bar stays clear of the Duo's 84 pt side column")
        #expect(textBody.frame.maxX <= usableWidth, "ArtifactTextViewController body stays clear of the Duo's 84 pt side column")
        #expect(textBody.frame.maxY <= textAsk.frame.minY, "ArtifactTextViewController body sits above the Ask bar")
    }

    @MainActor private func findView(_ id: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == id { return root }
        for sub in root.subviews {
            if let hit = findView(id, in: sub) { return hit }
        }
        return nil
    }
}
