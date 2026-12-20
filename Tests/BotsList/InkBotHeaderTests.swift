import Testing
import UIKit
@testable import InkBot

@MainActor
struct InkBotHeaderTests {
    private func account() -> GatewayAccount {
        GatewayAccount(id: UUID().uuidString, baseURL: URL(string: "https://example.com")!,
                       kind: .password, username: nil, label: "Demo")
    }

    private func bot(_ id: String, hidden: Bool = false) -> Bot {
        Bot(id: id, name: id.capitalized, role: nil, preview: nil, lastActive: nil, isWorking: false,
            unread: false, pinned: false, pinOrder: nil, sectionName: nil, hidden: hidden,
            canonicalSessionId: nil, head: nil)
    }

    @Test func agentTitleKeepsLongNamesAccessibleAtLargeSizes() throws {
        let button = UIButton(type: .system)
        let title = String(repeating: "Messaging ", count: 6)
        let name = String(repeating: "智能体", count: 12) + " · Wren"
        let menu = UIMenu(children: [UIAction(title: name) { _ in }])
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            button.traitOverrides.preferredContentSizeCategory = category
            button.updateTraitsIfNeeded()
            AgentScopeTitle.update(button, title: title, name: name, menu: menu)
            button.frame = CGRect(x: 0, y: 0, width: 120, height: InkBotHeaderMetrics.action)
            button.layoutIfNeeded()
            let style = try #require(button.configuration)
            let heading = try #require(style.attributedTitle?.uiKit.font)
            let detail = try #require(style.attributedSubtitle?.runs.first?.uiKit.font)
            let height = ceil(heading.lineHeight) + ceil(detail.lineHeight) + style.titlePadding
            #expect(height + style.contentInsets.top + style.contentInsets.bottom <= InkBotHeaderMetrics.action)
            #expect(style.subtitleLineBreakMode == .byTruncatingMiddle)
            #expect(button.accessibilityLabel == title)
            #expect(button.accessibilityValue == name)
            #expect(button.largeContentTitle?.contains(name) == true)
            #expect(button.accessibilityTraits.contains(.button))
            #expect(button.showsMenuAsPrimaryAction)
        }
        AgentScopeTitle.update(button, title: title, name: name, menu: nil)
        #expect(button.accessibilityTraits.contains(.staticText))
        #expect(!button.accessibilityTraits.contains(.button))
        #expect(button.accessibilityHint == nil)
        #expect(button.interactions.filter { $0 is UILargeContentViewerInteraction }.count == 1)
    }

    @Test func identityTracksTheAccountAndFreshRoster() {
        let services = TabRecordingServices()
        let first = account()
        services.account = first
        services.bots = [bot("ivy"), bot("default")]
        #expect(InkBotHeader.currentBot(in: services)?.id == "default")
        InkBotHeader.note(profile: "ivy", in: services)
        #expect(InkBotHeader.currentBot(in: services)?.id == "ivy")
        services.account = account()
        #expect(InkBotHeader.currentBot(in: services)?.id == "default")
        services.account = first
        services.bots[0].name = "Wren"
        #expect(InkBotHeader.currentBot(in: services)?.name == "Wren")
        services.bots[0].hidden = true
        #expect(InkBotHeader.currentBot(in: services)?.id == "default")
        services.bots = []
        #expect(InkBotHeader.currentBot(in: services) == nil)
        services.bots = [bot("herald")]
        services.account = nil
        #expect(InkBotHeader.currentBot(in: services) == nil)
    }

    @Test func bottomEdgeTracksOnlyTheVisiblePhoneList() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let services = TabRecordingServices()
        services.account = account()
        let tabs = MainTabController(services: services) { _ in UIViewController() }
        tabs.loadViewIfNeeded()
        let bar: UIView = DesktopTabBar.wanted == nil ? tabs.tabBar : tabs.desktopTabBar
        let lists = [UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()),
                     UITableView(), UIScrollView(), UITableView()] as [UIScrollView]
        func bindings() -> [UIScrollEdgeElementContainerInteraction] {
            bar.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.filter { edge in
                edge.edge == .bottom && lists.contains { $0 === edge.scrollView }
            }
        }
        var previous: UIScrollView?
        for list in lists {
            InkBotScrollEdges.prepare(list)
            tabs.updateBottomEdge(for: list)
            tabs.updateBottomEdge(for: list)
            if let previous { tabs.clearBottomEdge(for: previous) }
            #expect(!list.bottomEdgeEffect.isHidden)
            #expect(list.bottomEdgeEffect.style == .soft)
            #expect(bindings().count == 1)
            #expect(bindings().first?.scrollView === list)
            previous = list
        }
        if let previous { tabs.clearBottomEdge(for: previous) }
        #expect(bindings().isEmpty)
    }

    @Test func followsNativeActionsAndPermissions() {
        let host = UIViewController()
        let services = TabRecordingServices()
        let list = UIScrollView()
        var calls = 0
        let create = UIBarButtonItem(image: UIImage(systemName: "plus"), primaryAction: UIAction { _ in calls += 1 })
        let options = UIBarButtonItem(image: UIImage(systemName: "person.2"), menu: UIMenu(children: []))
        let header = InkBotHeader(host: host, services: services, scrollView: list, title: "Demo",
                                   search: {}, add: create, secondary: options)
        header.addButton.sendActions(for: .primaryActionTriggered)
        #expect(calls == 1)
        #expect(header.secondaryButton.showsMenuAsPrimaryAction)
        create.isEnabled = false
        header.update(add: create, secondary: options)
        #expect(!header.addButton.isEnabled)
        header.update(add: nil, secondary: nil)
        #expect(header.addButton.isHidden)
        #expect(header.secondaryButton.isHidden)
    }

    @Test func identityIsCenteredAndDoesNotCoverTheActions() throws {
        let services = TabRecordingServices()
        services.account = account()
        services.bots = [bot(String(repeating: "Wren", count: 16))]
        let host = UIViewController()
        let list = UIScrollView()
        let create = UIBarButtonItem(image: UIImage(systemName: "plus"), primaryAction: UIAction { _ in })
        let header = InkBotHeader(host: host, services: services, scrollView: list, title: "Demo",
                                   search: {}, add: create, secondary: nil)
        header.willAppear(false)
        let identity = try #require(header.subviews.first { $0.accessibilityIdentifier == "inkbot.identity" })
        for width: CGFloat in [320, 390, 430] {
            header.frame = CGRect(x: 0, y: 0, width: width, height: 100)
            header.layoutIfNeeded()
            #expect(abs(identity.frame.midX - width / 2) <= 1)
            let add = header.addButton.convert(header.addButton.bounds, to: header)
            #expect(add.width == 44 && add.height == 44)
            #expect(add.midY == 22)
            let button = try #require(identity as? InkBotIdentityButton)
            let face = try #require(button.avatar.subviews.first { $0 is HeadView })
            #expect(face.convert(face.bounds, to: header).maxX <= add.minX - 4)
            let search = try #require(header.addButton.superview?.subviews.first { $0.accessibilityIdentifier == "inkbot.search" })
            #expect(header.addButton.frame.maxX == search.frame.minX)
        }
    }

    @Test func phaseFollowsOnlyTheCurrentTurn() throws {
        let harness = try ChatHarness()
        let live = harness.make()
        live.connection = .ready
        func phase() -> String? {
            live.flushChanges()
            return ChatViewController.identityPhase(for: live)
        }
        #expect(phase() == nil)
        live.turn.busy = true
        live.turn.awaitingResponse = true
        #expect(phase() == String(localized: "Thinking…"))
        live.statusText = String(localized: "Writing…")
        #expect(ChatViewController.identityPhase(for: live) == String(localized: "Replying…"))
        live.statusText = "Run a command ›"
        #expect(ChatViewController.identityPhase(for: live) == String(localized: "Working…"))
        let other = try ChatHarness(stored: "another").make()
        #expect(ChatViewController.identityPhase(for: other) == nil)
        live.turn.compacting = true
        #expect(phase() == String(localized: "Summarizing…"))
        #expect(!live.statusIsWork())
        live.connection = .offline(reason: "Test")
        #expect(phase() == nil)
        live.connection = .ready
        live.turn = TurnState()
        #expect(phase() == nil)
        live.externalWork = .ledger
        #expect(phase() == String(localized: "Working…"))
        live.externalWork = nil
        #expect(phase() == nil)
    }

    @Test func phaseShowsOnlySafeCurrentRunningToolActions() throws {
        let live = try ChatHarness().make()
        live.connection = .ready
        live.turn.busy = true
        live.turn.awaitingResponse = true
        live.turn.userAnchorId = "prompt"
        live.messages = [
            ChatMessage(id: "prompt", role: .user, parts: [.text("question")], timestamp: Date(), rowId: nil),
            ChatMessage(id: "reply", role: .assistant, parts: [], timestamp: Date(), rowId: nil, isStreaming: true),
        ]
        live.rebuildIndex()
        func appendTool(_ name: String, state: ToolCall.State = .running, args: String? = #"{"command":"secret command --token abc","path":"/private/secret.txt"}"#) {
            let tool = ToolCall(id: "tool-\(name)", name: name, title: "Sensitive title", argsText: args,
                                summary: nil, state: state, durationSeconds: nil)
            live.messages[1].parts = [.tool(tool)]
            live.statusText = live.computeStatus()
        }
        func phase() -> String? { ChatViewController.identityPhase(for: live) }
        appendTool("web_search")
        #expect(phase() == String(localized: "Searching the web…"))
        appendTool("read_file")
        #expect(phase() == String(localized: "Reading a file…"))
        appendTool("execute_code")
        #expect(phase() == String(localized: "Running code…"))
        appendTool("web_search", state: .done)
        #expect(phase() == String(localized: "Thinking…"))
        appendTool("unmapped_sensitive_tool")
        live.statusText = "Sensitive title private-path"
        #expect(phase() == String(localized: "Working…"))
        appendTool("web_search")
        live.turn.compacting = true
        #expect(phase() == String(localized: "Summarizing…"))
        live.turn.compacting = false
        live.turn.waitingForOwner = .runningReply
        #expect(phase() == nil)
        live.turn.waitingForOwner = nil
        live.connection = .offline(reason: "Test")
        #expect(phase() == nil)
        live.connection = .ready
        live.turn = TurnState()
        #expect(phase() == nil)
        live.turn.busy = true
        live.turn.userAnchorId = "prompt"
        let center = ServerRequestCenter(client: PromptFakeClient(), timing: ServerRequestCenterTests.timing, autoStart: true, enabled: true)
        live.attachPrompts(center)
        live.bindRuntime(["session_id": "rt-header"])
        center.receive(GatewayEvent(type: LocalEvent.serverRequest, sessionId: "rt-header", seq: nil,
            payload: ["id": "header-1", "method": "approval", "epoch": 1,
                      "params": ["session_id": "rt-header", "command": "ls", "description": "list", "request_id": "q1"]]))
        #expect(live.promptStatusText != nil)
        #expect(phase() == nil)
    }

    @Test func chatPhaseFitsOnePlateAndClearsOnReuse() throws {
        let services = TabRecordingServices()
        var taps = 0
        let detail = InkBotChatIdentity { taps += 1 }
        let phase = String(repeating: "正在思考", count: 12)
        for compact in [false, true] {
            for width: CGFloat in [320, 402] {
                let height = InkBotHeaderMetrics.chatHeight(compact: compact, active: true)
                detail.frame = CGRect(x: 0, y: 0, width: width, height: height)
                detail.identity.traitOverrides.preferredContentSizeCategory = width == 320 ? .accessibilityExtraExtraExtraLarge : .large
                detail.identity.updateTraitsIfNeeded()
                let current = bot(String(repeating: "Agent", count: 8))
                detail.update(bot: current, services: services, compact: compact, menu: nil, phase: phase)
                let button = detail.identity
                let plate = try #require(button.subviews.compactMap { $0 as? UIVisualEffectView }.first)
                let labels = plate.contentView.subviews.compactMap { $0 as? UILabel }
                let name = try #require(labels.first)
                let status = try #require(labels.last)
                #expect(plate.contentView.subviews.count == 2)
                #expect(name.text == current.name && status.text == phase)
                #expect(status.font.pointSize < name.font.pointSize)
                #expect(status.textAlignment == .center && name.textAlignment == .center)
                #expect(name.frame.midX == status.frame.midX)
                #expect(name.frame.maxY <= status.frame.minY)
                #expect(plate.bounds.contains(name.frame) && plate.bounds.contains(status.frame))
                #expect(status.frame.width > 0 && status.lineBreakMode == .byTruncatingTail)
                #expect(button.frame.maxY <= height && plate.frame.maxY <= button.bounds.height)
                #expect(button.accessibilityValue?.contains(phase) == true)
                #expect(button.point(inside: CGPoint(x: button.bounds.midX, y: plate.frame.maxY - 2), with: nil))
                if compact {
                    #expect(name.frame.minX > button.avatar.frame.maxX)
                    #expect(button.frame.height == 44)
                } else {
                    #expect(name.frame.midX + plate.frame.minX == button.avatar.frame.midX)
                    #expect(height == 118)
                }
                detail.update(bot: bot("ivy"), services: services, compact: compact, menu: nil)
                #expect(status.superview == nil)
                #expect(button.accessibilityValue?.contains(phase) == false)
                #expect(plate.frame.height == (compact ? 44 : 30))
            }
        }
        detail.identity.sendActions(for: .primaryActionTriggered)
        detail.barTarget.sendActions(for: .primaryActionTriggered)
        #expect(taps == 2)
    }

    @Test func chatIdentityKeepsMenuAndGatewayAnnouncement() {
        let services = TabRecordingServices()
        let current = bot("ivy")
        let menu = UIMenu(children: [UIAction(title: current.name) { _ in }])
        let detail = InkBotChatIdentity(onTap: {})
        detail.frame = CGRect(x: 0, y: 0, width: 390, height: 100)
        for compact in [false, true] {
            services.connection = compact ? .signedOut(reason: "Test") : .ready
            detail.update(bot: current, services: services, compact: compact, menu: menu)
            let state = compact ? String(localized: "Offline") : String(localized: "Connected")
            #expect(detail.identity.accessibilityValue == String(localized: "Gateway") + " " + state)
            #expect(!detail.barTarget.isAccessibilityElement)
            for button in [detail.identity, detail.barTarget] {
                #expect(button.showsMenuAsPrimaryAction)
                #expect(button.menu != nil)
                #expect(button.bounds.height >= 44)
            }
        }
    }

    @Test func listAndChatKeepAvatarAndPlateCentered() throws {
        let services = TabRecordingServices()
        services.account = account()
        let source = InkBotIdentityButton(listAccessories: InkBotListIdentityAccessories())
        let detail = InkBotChatIdentity(onTap: {})
        for id in ["ink", "小赫", String(repeating: "Agent", count: 12)] {
            let current = bot(id)
            source.configure(bot: current, services: services)
            for width: CGFloat in [320, 390, 402, 430, 600] {
                for compact in [false, true] {
                    source.place(in: width, compact: compact)
                    detail.frame = CGRect(x: 0, y: 0, width: width, height: compact ? 52 : 100)
                    detail.update(bot: current, services: services, compact: compact, menu: nil)
                    #expect(source.frame.midX == width / 2)
                    #expect(detail.identity.frame.midX == source.frame.midX)
                    #expect(detail.identity.frame.height == source.frame.height)
                    #expect(detail.identity.avatar.frame.size == source.avatar.frame.size)
                    #expect(detail.identity.accessibilityLabel == current.name)
                    #expect(detail.identity.accessibilityValue == source.accessibilityValue)
                    #expect(detail.identity.frame.height == (compact ? 44 : 96))
                    let avatar = detail.identity.avatar
                    let face = try #require(avatar.subviews.first { $0 is HeadView })
                    #expect(face.frame == avatar.bounds)
                    #expect(face.frame.width == (compact ? 32 : 68))
                    let plate = try #require(detail.identity.subviews.compactMap { $0 as? UIVisualEffectView }.first)
                    let listPlate = try #require(source.subviews.first { $0 is UIVisualEffectView })
                    #expect(plate.frame.height == (compact ? 44 : 30))
                    #expect(plate.frame.height == listPlate.frame.height)
                    #expect(plate.frame.midX == detail.identity.bounds.midX)
                    #expect(listPlate.frame.midX == source.bounds.midX)
                    #expect(plate.contentView.subviews.count == 1)
                    let name = try #require(plate.contentView.subviews.first as? UILabel)
                    #expect(name.text == current.name)
                    #expect(name.textAlignment == .center)
                    #expect(name.frame.minX == (compact ? avatar.frame.maxX + 6 : 12))
                    #expect(name.frame.width == max(0, plate.bounds.width - name.frame.minX - 12))
                    if !compact { #expect(avatar.frame.midX == plate.frame.midX) }
                }
            }
        }
    }
}
