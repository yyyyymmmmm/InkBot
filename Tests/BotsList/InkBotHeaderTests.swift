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

    @Test func phoneListMetricsRespectTypeAndToolbarSpace() {
        #expect(InkBotHeaderMetrics.height(compact: false) == 84)
        #expect(InkBotHeaderMetrics.height(compact: true) == 52)
        #expect(InkBotHeaderMetrics.chatHeight(compact: false, active: true) == 102)
        #expect(InkBotHeaderMetrics.chatHeight(compact: true, active: true) == 52)
        #expect(InkBotListStyle.usesCompactRows(requested: true, category: .large))
        #expect(!InkBotListStyle.usesCompactRows(requested: false, category: .large))
        #expect(!InkBotListStyle.usesCompactRows(requested: true, category: .accessibilityMedium))
        #expect(InkBotListStyle.slot >= InkBotListStyle.avatar)
        #expect(InkBotListStyle.minimumHeight >= InkBotListStyle.avatar + 2 * InkBotListStyle.verticalInset)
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

    @Test func phoneHeaderKeepsTheSameGlyphCentersWithPageOwnedActions() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let services = TabRecordingServices()
        let host = SessionsViewController(services: services) { _ in UIViewController() }
        let create = UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction { _ in })
        let more = UIBarButtonItem(image: nil, menu: UIMenu(children: []))
        let header = InkBotHeader(host: host, services: services, scrollView: nil,
                                  title: "Demo", search: {}, add: create, secondary: more)
        header.isHidden = false
        header.frame = CGRect(x: 0, y: 0, width: 375, height: InkBotHeaderMetrics.phoneListHeight)
        let expected = try #require(InkGlyph.barImage("plus"))
        #expect(header.addButton.image(for: .normal)?.pngData() == expected.pngData())
        let page = UIButton(type: .system)
        page.setImage(InkGlyph.barImage("line.3.horizontal.decrease"), for: .normal)
        for rtl in [false, true] {
            header.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
            for owned in [false, true] {
                page.isHidden = !owned
                if owned { header.installPageAction(page) }
                header.update(add: create, secondary: owned ? nil : more)
                header.layoutIfNeeded()
                let first = header.addButton
                let second = owned ? page : header.secondaryButton
                for button in [first, second] {
                    button.layoutIfNeeded()
                    let image = try #require(button.imageView)
                    #expect(button.bounds.size == CGSize(width: 44, height: 44))
                    #expect(abs(image.center.x - button.bounds.midX) < 1)
                }
                #expect(second.frame.midX - first.frame.midX == (rtl ? -44 : 44))
            }
        }
    }

    @Test func headingIsCenteredAndDoesNotCoverTheActions() throws {
        let services = TabRecordingServices()
        services.account = account()
        services.bots = [bot(String(repeating: "Wren", count: 16))]
        let host = UIViewController()
        let list = UIScrollView()
        let create = UIBarButtonItem(image: UIImage(systemName: "plus"), primaryAction: UIAction { _ in })
        var searches = 0
        let header = InkBotHeader(host: host, services: services, scrollView: list, title: "Demo",
                                   search: { searches += 1 }, add: create, secondary: nil)
        header.willAppear(false)
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let titleID = phone ? "inkbot.pageTitle" : "inkbot.identity"
        let identity = try #require(header.subviews.first { $0.accessibilityIdentifier == titleID })
        if phone {
            #expect(header.subviews.compactMap { $0 as? InkBotIdentityButton }.isEmpty)
            #expect((identity as? UILabel)?.text == "Demo")
            #expect(header.arrivalAvatar == nil)
            let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: []))
            header.update(add: create, secondary: more)
            #expect(header.secondaryButton.menu?.children.isEmpty == true)
        }
        for width: CGFloat in [320, 390, 430] {
            header.frame = CGRect(x: 0, y: 0, width: width, height: phone ? InkBotHeaderMetrics.phoneListHeight : 84)
            header.layoutIfNeeded()
            #expect(abs(identity.frame.midX - width / 2) <= 1)
            let add = header.addButton.convert(header.addButton.bounds, to: header)
            #expect(add.width == 44 && add.height == 44)
            #expect(add.midY == 22)
            if phone {
                let fields = header.subviews.filter { $0.accessibilityIdentifier == "inkbot.search" }
                #expect(fields.count == 1)
                let field = try #require(fields.first as? UIButton)
                #expect(header.addButton.superview?.subviews.contains { $0.accessibilityIdentifier == "inkbot.search" } == false)
                #expect(!identity.frame.intersects(add))
                #expect(field.frame.minY == identity.frame.maxY + InkBotHeaderMetrics.searchGap)
                #expect(field.frame.height == 44)
                #expect(field.frame.width == width - 2 * InkBotSpacing.inset(width))
                #expect(field.frame.maxY == header.bounds.height)
                field.sendActions(for: .primaryActionTriggered)
                continue
            }
            let button = try #require(identity as? InkBotIdentityButton)
            let face = try #require(button.avatar.subviews.first { $0 is HeadView })
            #expect(face.convert(face.bounds, to: header).maxX <= add.minX - 4)
            let search = try #require(header.addButton.superview?.subviews.first { $0.accessibilityIdentifier == "inkbot.search" })
            #expect(header.addButton.frame.maxX == search.frame.minX)
        }
        if phone { #expect(searches == 3) }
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
        #expect(phase() == String(localized: "Organizing context…"))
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
        #expect(phase() == String(localized: "Organizing context…"))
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
        #expect(ChatViewController.identityActivity(for: live, phase: nil, helpers: true) == .work(.waiting(.approval)))
    }

    @Test func scopedActivityNeverLeaksFromAWorkingSiblingIntoAnIdleChat() throws {
        let services = TabRecordingServices()
        services.account = account()
        var current = bot("ivy")
        current.isWorking = true
        let source = InkBotIdentityButton(listAccessories: InkBotListIdentityAccessories())
        let chat = InkBotChatIdentity(phone: false, onTap: {})
        chat.frame = CGRect(x: 0, y: 0, width: 320, height: 52)
        source.configure(bot: current, services: services)
        #expect(source.mark.activity == .work(.running))
        services.sessions = [SessionSummary(id: "other", profile: current.id, title: "Review", preview: nil,
                                            lastActive: nil, source: nil, unread: false, isRunning: true,
                                            status: .needsInput, inputKind: .reply)]
        source.configure(bot: current, services: services)
        #expect(source.mark.activity == .work(.waiting(.reply)))
        chat.update(bot: current, services: services, compact: true, menu: nil)
        let button = chat.identity
        let face = try #require(button.avatar.subviews.compactMap { $0 as? HeadView }.first)
        #expect(!face.working && button.mark.isHidden)
        let frame = button.frame
        chat.update(bot: current, services: services, compact: true, menu: nil, activity: .thinking)
        let orb = try #require(button.mark.subviews.compactMap { $0 as? WorkProgressOrb }.first)
        #expect(orb.pulses && !button.mark.isHidden)
        #expect(button.bounds.contains(button.mark.frame))
        #expect(button.accessibilityValue?.contains(String(localized: "Thinking…")) == true)
        chat.update(bot: current, services: services, compact: true, menu: nil, activity: .work(.running))
        #expect(!orb.pulses && !orb.isHidden)
        orb.syncAnimation(reduced: true)
        #expect(!orb.isSpinning && orb.layer.animation(forKey: WorkProgressOrb.pulseKey) == nil)
        chat.update(bot: current, services: services, compact: true, menu: nil, activity: .work(.failure))
        #expect(orb.isHidden && !button.mark.isHidden)
        #expect(frame == button.frame)
        chat.update(bot: current, services: services, compact: true, menu: nil)
        #expect(button.mark.isHidden && frame == button.frame)
        for link in [ConnectionState.connecting, .reconnecting(attempt: 1), .offline(reason: GatewayFailure.paused.code)] {
            services.connection = link
            source.configure(bot: current, services: services)
            #expect(source.mark.isHidden && source.accessibilityValue == nil)
        }
    }

    @Test func identityMarksOnlyTheLastSettledFailure() throws {
        let live = try ChatHarness().make()
        live.connection = .ready
        func mark() -> InkBotIdentityActivity? {
            ChatViewController.identityActivity(for: live, phase: nil, helpers: false)
        }
        live.messages = [ChatMessage(id: "question", role: .user, parts: [], timestamp: nil, rowId: nil, error: "test")]
        #expect(mark() == .work(.delivery))
        live.messages.append(ChatMessage(id: "reply", role: .assistant, parts: [], timestamp: nil, rowId: nil, error: "test"))
        #expect(mark() == .work(.failure))
        live.messages[1].interrupted = true
        #expect(mark() == nil)
        live.messages.append(ChatMessage(id: "next", role: .user, parts: [], timestamp: nil, rowId: nil))
        #expect(mark() == nil)
        #expect(ChatViewController.identityActivity(for: live, phase: nil, helpers: true) == .work(.running))
        live.connection = .reconnecting(attempt: 1)
        #expect(ChatViewController.identityActivity(for: live, phase: nil, helpers: true) == nil)
    }

    @Test func titleFaceUsesSharedMotionAndStopsWhenReused() throws {
        guard !DeviceWord.isMac else { return }
        let priorVisibility = AppVisibility.shared.visibleOverride
        AppVisibility.shared.visibleOverride = true
        defer { AppVisibility.shared.visibleOverride = priorVisibility }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 140))
        let title = ChatTitleView()
        title.title = "Ivy"
        let face = HeadView(side: 34)
        title.accessory = face
        title.identityActivity = .thinking
        title.frame = CGRect(origin: .zero, size: title.intrinsicContentSize)
        window.addSubview(title)
        title.layoutIfNeeded()
        let mark = title.identityMark
        let orb = try #require(mark.subviews.compactMap { $0 as? WorkProgressOrb }.first)
        #expect(face.bounds.width == InkBotHeaderMetrics.compactAvatar)
        #expect(face.frame.minX == InkBotHeaderMetrics.compactInset)
        orb.syncAnimation(reduced: false)
        #expect(!orb.isSpinning && orb.layer.animation(forKey: WorkProgressOrb.pulseKey) != nil)
        orb.syncAnimation(reduced: true)
        #expect(orb.layer.animation(forKey: WorkProgressOrb.pulseKey) == nil)
        title.identityActivity = .work(.running)
        title.layoutIfNeeded()
        orb.syncAnimation(reduced: false)
        #expect(orb.isSpinning)
        mark.finish()
        #expect(!orb.isSpinning && mark.activity == nil)
        title.identityActivity = .work(.waiting(.approval))
        title.layoutIfNeeded()
        #expect(mark.alpha == 1 && !mark.isHidden)
        title.accessory = UIView()
        title.layoutIfNeeded()
        #expect(mark.isHidden)
    }

    @Test func chatPhaseFitsOnePlateAndClearsOnReuse() throws {
        let services = TabRecordingServices()
        var taps = 0
        let detail = InkBotChatIdentity(phone: false) { taps += 1 }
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
                    #expect(height == 102)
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
        let detail = InkBotChatIdentity(phone: false, onTap: {})
        detail.frame = CGRect(x: 0, y: 0, width: 390, height: 84)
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
        let detail = InkBotChatIdentity(phone: false, onTap: {})
        for id in ["ink", "小赫", String(repeating: "Agent", count: 12)] {
            let current = bot(id)
            source.configure(bot: current, services: services)
            for width: CGFloat in [320, 390, 402, 430, 600] {
                for compact in [false, true] {
                    source.place(in: width, compact: compact)
                    detail.frame = CGRect(x: 0, y: 0, width: width, height: compact ? 52 : 84)
                    detail.update(bot: current, services: services, compact: compact, menu: nil)
                    #expect(source.frame.midX == width / 2)
                    #expect(detail.identity.frame.midX == source.frame.midX)
                    let phoneRow = compact && UIDevice.current.userInterfaceIdiom == .phone
                    if DeviceWord.isMac && compact {
                        // The Mac list reserves three actions. Chat only needs Back and More.
                        let room = min(220, width - 2 * (InkBotSpacing.inset(width) + 60))
                        #expect(detail.identity.frame.width >= source.frame.width)
                        #expect(detail.identity.frame.width <= room)
                        #expect(detail.identity.frame.minX >= InkBotSpacing.inset(width) + 60)
                    } else if !phoneRow {
                        #expect(detail.identity.frame.width == source.frame.width)
                    }
                    #expect(detail.identity.frame.height == source.frame.height)
                    #expect(detail.identity.avatar.frame.size == source.avatar.frame.size)
                    #expect(detail.identity.accessibilityLabel == current.name)
                    #expect(detail.identity.accessibilityValue == source.accessibilityValue)
                    #expect(detail.identity.frame.height == (compact ? 44 : 80))
                    let avatar = detail.identity.avatar
                    let face = try #require(avatar.subviews.first { $0 is HeadView })
                    #expect(face.frame == avatar.bounds)
                    #expect(face.frame.width == (compact ? 32 : 52))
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
                    let gap: CGFloat = phoneRow ? 8 : 6
                    #expect(name.frame.minX == (compact ? avatar.frame.maxX + gap : 12))
                    #expect(name.frame.width == max(0, plate.bounds.width - name.frame.minX - 12))
                    if phoneRow {
                        let natural = ceil(name.intrinsicContentSize.width)
                        let chatLimit = min(200, width - 2 * (InkBotSpacing.inset(width) + 60))
                        #expect(plate.frame.width == min(chatLimit, natural + 46 + 12))
                        let listLimit = min(200, width - 2 * (InkBotSpacing.inset(width) + 92))
                        #expect(listPlate.frame.width == min(listLimit, natural + 46 + 28))
                        detail.update(bot: current, services: services, compact: true, menu: nil, extraChatAction: true)
                        #expect(plate.frame.width == min(listLimit, natural + 46 + 12))
                    }
                    if !compact { #expect(avatar.frame.midX == plate.frame.midX) }
                }
            }
        }
    }
}

@MainActor
struct InkBotChatHeadingTests {
    @Test func compactTitlesRespectAvailableSpaceAndKeepDisambiguatingText() {
        #expect(InkTitleFit.maxWidth(in: 320, available: 220) == 160)
        #expect(InkTitleFit.maxWidth(in: 393, available: 240) == 184)
        #expect(InkTitleFit.maxWidth(in: 430, available: 108) == 108)
        let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        #expect(InkTitleFit.display("短标题", width: 138, font: font) == "短标题")
        let lead = "每周进展与下一轮验收安排｜"
        for suffix in ["0728", "0729", "正式版", "测试版", "v1.2.3"] {
            let shown = InkTitleFit.display(lead + suffix, width: 138, font: font)
            #expect(shown.hasPrefix("每"))
            #expect(shown.contains("…"))
            #expect(shown.hasSuffix(suffix))
            #expect((shown as NSString).size(withAttributes: [.font: font]).width <= 139)
        }
        let date = InkTitleFit.display(lead + "2026-12-23", width: 138, font: font)
        #expect(date.hasSuffix("12-23"))
        let peers = [lead + "海风", lead + "雪山"]
        let labels = peers.map { InkTitleFit.display($0, width: 138, font: font, peers: peers) }
        #expect(labels[0] != labels[1])
        for size: CGFloat in [15, 22] {
            let type = UIFont.systemFont(ofSize: size, weight: .semibold)
            let emoji = "👩🏽‍💻"
            let raw = String(repeating: emoji, count: 80) + " 0729"
            let shown = InkTitleFit.display(raw, width: 138, font: type)
            #expect(shown.hasSuffix("0729"))
            #expect(shown.hasPrefix(emoji))
            #expect(shown.allSatisfy { String($0) == emoji || " …0729".contains($0) })
            #expect((shown as NSString).size(withAttributes: [.font: type]).width <= 139)
        }
    }

    @Test func unchangedTitleDisablesOnlySave() {
        let page = InkTitleDetail(current: "Old", prefill: nil) { $0 }
        let nav = ChatSheet.wrap(page, title: "Edit")
        page.loadViewIfNeeded()
        let item = page.navigationItem
        #expect(item.leftBarButtonItem?.accessibilityIdentifier == "inkbot.title.close")
        #expect(item.leftBarButtonItem?.isEnabled == true)
        #expect(item.inkBotOwnRightItem?.accessibilityIdentifier == "inkbot.title.save")
        #expect(item.inkBotOwnRightItem?.isEnabled == false)
        #expect(page.keyCommands?.contains { $0.input == UIKeyCommand.inputEscape } == true)
        #expect(!nav.isModalInPresentation)
    }

    @Test func titleFailureRestoresSaveAndKeepsCancelAndDraft() async throws {
        var writes = 0
        let page = InkTitleDetail(current: "Old", prefill: "Draft") { _ in
            writes += 1
            throw MenusError("Rejected")
        }
        let nav = ChatSheet.wrap(page, title: "Edit")
        page.loadViewIfNeeded()
        let item = page.navigationItem
        let cancel = try #require(item.leftBarButtonItem)
        let save = try #require(item.inkBotOwnRightItem)
        #expect(cancel.isEnabled && save.isEnabled)
        let action = try #require(save.action)
        page.perform(action)
        page.perform(action)
        #expect(cancel.isEnabled && item.inkBotOwnRightItem?.customView is UIActivityIndicatorView)
        #expect(await waitUntil { item.inkBotOwnRightItem === save })
        #expect(writes == 1 && save.isEnabled && cancel.isEnabled)
        let field = try #require(page.view.subviews.flatMap(\.subviews).compactMap { $0 as? UITextView }.first)
        #expect(field.text == "Draft" && field.isUserInteractionEnabled)
        #if targetEnvironment(macCatalyst)
        #expect(nav.isModalInPresentation)
        #else
        #expect(!nav.isModalInPresentation)
        #endif
    }

    #if targetEnvironment(macCatalyst)
    @Test func nameProtectsOnlyMeaningfulChangesAndDefersToIME() throws {
        let page = InkTitleDetail(current: "原名", prefill: nil) { $0 }
        let nav = ChatSheet.wrap(page, title: "Edit")
        let field = try #require(page.view.subviews.flatMap(\.subviews).compactMap { $0 as? UITextView }.first)
        field.text = " 新名称 "
        page.textViewDidChange(field)
        #expect(nav.isModalInPresentation)
        field.text = " 原名 "
        page.textViewDidChange(field)
        #expect(!nav.isModalInPresentation)
        field.setMarkedText("ming", selectedRange: NSRange(location: 4, length: 0))
        page.textViewDidChange(field)
        try #require(field.markedTextRange != nil)
        #expect(nav.isModalInPresentation)
        #expect(page.keyCommands?.isEmpty == true)
        #expect(page.escapeCancel())
        #expect(nav.isModalInPresentation)
        #expect(page.navigationItem.inkBotOwnRightItem?.isEnabled == false)
        field.unmarkText()
        field.text = "新名称"
        page.textViewDidChange(field)
        #expect(page.navigationItem.inkBotOwnRightItem?.isEnabled == true)
    }
    #endif

    @Test func titleEscapeEndsPendingEditEvenIfSaveRepliesLate() async throws {
        var reply: CheckedContinuation<String, Never>?
        var writes = 0
        let page = InkTitleDetail(current: "Old", prefill: "Draft") { _ in
            writes += 1
            guard writes == 1 else { return "Draft" }
            return await withCheckedContinuation { reply = $0 }
        }
        let nav = ChatSheet.wrap(page, title: "Edit")
        page.loadViewIfNeeded()
        let action = try #require(page.navigationItem.inkBotOwnRightItem?.action)
        page.perform(action)
        try #require(await waitUntil { reply != nil })
        #expect(page.accessibilityPerformEscape())
        #expect(!nav.isModalInPresentation)
        reply?.resume(returning: "Mismatch")
        await Task.yield()
        page.perform(action)
        await Task.yield()
        #expect(writes == 1)
    }

    @Test func titleWritesAcceptWhitespaceNormalizationButRejectMissingText() {
        let title = String(repeating: "Quarterly review ", count: 10) + "\n0729"
        let flat = title.replacingOccurrences(of: "\n", with: " ")
        #expect(InkTitleDetail.matches(stored: flat, requested: title))
        #expect(!InkTitleDetail.matches(stored: String(flat.prefix(100)), requested: title))
        #expect(!InkTitleDetail.matches(stored: String(flat.dropLast()) + "8", requested: title))
        let hint = String(localized: "inkbot.title.tooLong", defaultValue: "This gateway accepts up to 100 characters")
        let refusal = MenusError("Title too long (101 chars, max 100)")
        #expect(InkTitleDetail.message(for: refusal, owner: nil) == hint)
        #expect(InkTitleDetail.message(for: MenusError("Title too long (401 chars, max 400)"), owner: nil) != hint)
    }

    #if targetEnvironment(macCatalyst)
    @Test func agentPaneClosesOnTheRightWithoutDismissingChat() throws {
        let inspector = MacInspector()
        inspector.loadViewIfNeeded()
        inspector.view.frame = CGRect(x: 0, y: 0, width: 360, height: 720)
        let page = InkAgentSpaceController()
        var closed = 0
        page.onClose = { closed += 1 }
        inspector.installAgentPage(page)
        #expect(inspector.hasAgentPage)
        #expect(page.navigationController?.parent === inspector)
        #expect(page.presentingViewController == nil)
        for width: CGFloat in [360, 480, 320] {
            page.view.frame = CGRect(x: 0, y: 0, width: width, height: 720)
            page.viewDidLayoutSubviews()
            let close = try #require(page.view.subviews.flatMap { $0.subviews }.first { $0.accessibilityIdentifier == "inkbot.space.close" } as? UIButton)
            #expect(abs(close.frame.midX - (width - 30)) < 1)
            #expect(close.bounds.width >= 28)
            if width == 320 { close.sendActions(for: .primaryActionTriggered) }
        }
        #expect(!inspector.hasAgentPage)
        #expect(closed == 1)
        #expect(!inspector.closeAgentPage())
        inspector.installAgentPage(InkAgentSpaceController())
        inspector.toggle()
        #expect(!inspector.hasAgentPage)
        let review = InkAgentSpaceController()
        inspector.installAgentPage(review)
        let stack = try #require(review.navigationController)
        stack.pushViewController(UIViewController(), animated: false)
        inspector.escapeAgentPage()
        #expect(stack.topViewController === review)
        #expect(inspector.hasAgentPage)
        inspector.escapeAgentPage()
        #expect(!inspector.hasAgentPage)
    }
    #endif

    @Test func agentNamePlateLeavesTheFullTouchTargetAndAccessibleName() throws {
        let space = InkAgentSpaceController()
        space.loadViewIfNeeded()
        space.view.traitOverrides.preferredContentSizeCategory = .large
        space.view.updateTraitsIfNeeded()
        space.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let name = String(repeating: "Weekly review ", count: 14) + "0729"
        space.update(name: name, raw: nil, profile: "ivy", accountId: nil, activity: nil)
        space.view.layoutIfNeeded()
        #if targetEnvironment(macCatalyst)
        // Catalyst doesn't always invoke its controller's layout callback off-window.
        space.viewDidLayoutSubviews()
        #endif
        let controls = space.view.subviews.flatMap { $0.subviews }
        let button = try #require(controls.first { $0.accessibilityIdentifier == "inkbot.space.name" })
        let plate = try #require(button.subviews.compactMap { $0 as? UIVisualEffectView }.first)
        #expect(button.accessibilityLabel == name)
        #expect(button.bounds.height >= 44)
        #expect(button.bounds.width <= 184)
        #expect(plate.bounds.height == 36)
        #expect(plate.frame.midY == button.bounds.midY)
    }

    @Test func spaceFilesSearchKeepsAllTypesInOrderAndMatchesOriginalNames() {
        let files = [
            ("Cover", "cover.png"), ("Summary", "Report.PDF"),
            ("Data", "report.csv"), ("Demo", "example.zip")
        ].map { title, name in
            InkSpaceItem(section: "", title: title, icon: "doc", fileName: name, id: name) {}
        }
        let all = InkSpaceItem(section: "", title: "Library", icon: "folder", id: "all") {}
        let items = files + [all]
        #expect(InkSpaceFiles.matching(items, query: "  ").map(\.id) == items.map(\.id))
        #expect(InkSpaceFiles.matching(items, query: " report ").map(\.id) == [files[1].id, files[2].id, all.id])
        #expect(InkSpaceFiles.matching(items, query: "summ").map(\.id) == [files[1].id, all.id])
        #expect(InkSpaceFiles.matching(files, query: "absent").isEmpty)
    }

    @Test func agentSpaceModelScopeFitsSmallPhonesAndKeepsTheFullName() throws {
        let space = InkAgentSpaceController()
        space.loadViewIfNeeded()
        space.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        space.update(name: "Ivy", raw: nil, profile: "ivy", accountId: nil, activity: nil)
        let name = String(repeating: "Example ", count: 14) + "Pro"
        let controls = space.view.subviews.flatMap { $0.subviews }
        let model = try #require(controls.first { $0.accessibilityIdentifier == "inkbot.space.model" } as? UIButton)
        var taps = 0
        space.onModel = { taps += 1 }
        space.setModel(name, inChat: true)
        space.view.layoutIfNeeded()
        #if targetEnvironment(macCatalyst)
        // Catalyst doesn't always invoke its controller's layout callback off-window.
        space.viewDidLayoutSubviews()
        #endif
        let chatLabel = model.accessibilityLabel
        #expect(chatLabel?.contains(name) == true)
        #expect(model.frame.width <= 320 && model.frame.height >= 44)
        #expect(!model.isHidden)
        model.sendActions(for: .primaryActionTriggered)
        #expect(taps == 1)
        space.setModel(name, inChat: false)
        #expect(model.accessibilityLabel != chatLabel)
        #expect(model.accessibilityLabel?.contains(name) == true)
        #expect(space.collapsedModelTitle == nil)
        space.view.frame = CGRect(x: 0, y: 0, width: 640, height: 320)
        space.view.layoutIfNeeded()
        #expect(space.collapsedModelTitle == model.accessibilityLabel)
        space.setModel(nil, inChat: false)
        #expect(model.isHidden)
        #expect(space.collapsedModelTitle == nil)
    }

    @Test func topicArtUsesStableColorsAndDistinctShapes() throws {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        var shapes = Set<Data>()
        for topic in InkSpaceTopic.allCases {
            let art = InkSpaceArt(topic: topic, icon: topic.icon, key: "fixture")
            let image = art.image(in: light)
            #expect(image.size == CGSize(width: 36, height: 36))
            #expect(image.renderingMode == .alwaysOriginal)
            shapes.insert(try #require(image.pngData()))
        }
        #expect(shapes.count == InkSpaceTopic.allCases.count)
        var statusArt = Set<Data>()
        for icon in ["questionmark.bubble", "exclamationmark.triangle", "waveform", "checkmark"] {
            let art = InkSpaceArt(topic: .mail, icon: icon, key: "fixture")
            let other = InkSpaceArt(topic: .code, icon: icon, key: "fixture")
            let png = try #require(art.image(in: light).pngData())
            #expect(png == other.image(in: light).pngData())
            #expect(!shapes.contains(png))
            statusArt.insert(png)
        }
        #expect(statusArt.count == 4)
        var colors = Set<Data>()
        for index in 0..<16 {
            let key = "fixture-\(index)"
            let art = InkSpaceArt(topic: .conversation, icon: "InkSpaceTalk", key: key)
            let repeated = InkSpaceArt(topic: .conversation, icon: "InkSpaceTalk", key: key)
            let png = try #require(art.image(in: light).pngData())
            #expect(repeated.image(in: light).pngData() == png)
            #expect(art.image(in: dark).pngData() != png)
            colors.insert(png)
        }
        #expect(colors.count >= 3)
    }

    @Test func spaceArtDescribesContentRatherThanCompletionState() throws {
        let examples: [(String, InkSpaceTopic)] = [
            ("日程安排", .calendar), ("邮件摘要", .mail), ("资料备份", .archive),
            ("Project notes", .notes), ("Website report", .web), ("路线规划", .route),
            ("旅行清单", .checklist), ("季度报告", .document), ("Ideas", .idea),
            ("图表", .chart), ("Reading list", .reading), ("Planet", .conversation)
        ]
        for (title, expected) in examples {
            #expect(InkSpaceTopic.resolve(title: title, detail: nil) == expected)
        }
        #expect(InkSpaceTopic.resolve(title: "邮件摘要", detail: "日历已更新") == .mail)
        #expect(InkSpaceTopic.resolve(title: "Update", detail: "gallery.png") == .image)
        #expect(InkSpaceTopic.resolve(title: "Update", detail: "新建文件夹") == .archive)
        for topic in InkSpaceTopic.allCases {
            let icon = topic.icon
            let image = icon.hasPrefix("InkSpace") ? UIImage(named: icon) : UIImage(systemName: icon)
            #expect(image != nil, "Missing activity glyph: \(icon)")
        }
        for name in ["sample.md", "sample.pdf", "sample.zip", "sample.png"] {
            let art = try #require(MediaKinds.icon(MediaKinds.kind(ofName: name), fileName: name))
            #expect(art.size == CGSize(width: 38, height: 48))
            #expect(art.renderingMode == .alwaysOriginal)
        }
    }

    private let bot = Bot(id: "ivy", name: "Ivy", role: nil, preview: nil, lastActive: nil, isWorking: false,
                          unread: false, pinned: false, pinOrder: nil, sectionName: nil, hidden: false,
                          canonicalSessionId: nil, head: nil)

    @Test func topicLeadsOnlyWhenTheSessionHasItsOwnName() throws {
        let services = TabRecordingServices()
        services.connection = .ready
        let header = InkBotChatIdentity(phone: true, onTap: {})
        header.frame = CGRect(x: 0, y: 0, width: 390, height: 52)
        let button = try #require(header.phoneTitle)
        for title in ["", "New Chat", "Untitled Chat", String(localized: "New Chat"), "  IVY  "] {
            header.update(bot: bot, services: services, compact: true, menu: nil, topic: title)
            #expect(button.accessibilityLabel == bot.name)
            #expect(button.accessibilityValue == nil)
        }
        header.update(bot: bot, services: services, compact: true, menu: nil, topic: " Project brief ")
        #expect(button.accessibilityIdentifier == "inkbot.chat.title")
        #expect(button.accessibilityLabel == "Project brief")
        #expect(button.accessibilityValue == bot.name)
        #expect(button.face.isDescendant(of: button))
        #expect(button.subviews.contains { $0 is UIVisualEffectView })
        header.update(bot: bot, services: services, compact: true, menu: nil, topic: "Project brief", botChat: true)
        #expect(button.accessibilityLabel == bot.name)
        #expect(button.accessibilityValue == nil)
    }

    #if DEBUG
    @Test func phoneRouteOpensSpaceFromOneStableNativeTitle() throws {
        guard DeviceWord.isMac || UIDevice.current.userInterfaceIdiom == .phone else { return }
        final class Chat: FakeChatSession {
            override var botName: String { "Ivy" }
        }
        let model = Chat(count: 1, title: "Project brief")
        let chat = ChatViewController(session: model)
        chat.loadViewIfNeeded()
        #if targetEnvironment(macCatalyst)
        chat.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 700)
        #endif
        var taps = 0
        chat.onInkAgentSpace = { taps += 1 }
        let title = try #require(chat.inkSpaceSourceView as? InkBotPhoneChatTitle)
        #if targetEnvironment(macCatalyst)
        #expect(title.available == 350)
        #expect(!SessionStripPref.isOn)
        #endif
        #expect(chat.navigationItem.titleView === title)
        #expect(title.face === chat.inkSpaceAvatarSource)
        #expect(!title.face.isHidden)
        #expect(title.accessibilityLabel == model.title)
        #expect(title.menu == nil)
        title.sendActions(for: .primaryActionTriggered)
        #expect(taps == 1)
        chat.inkSpaceUsesAgentName = true
        #expect(title.accessibilityLabel == model.botName)
        chat.inkSpaceUsesAgentName = false
        #expect(title.accessibilityLabel == model.title)
        #expect(chat.navigationItem.titleView === title)
    }
    #endif

    #if !targetEnvironment(macCatalyst)
    #if DEBUG
    @Test func emptyChatUsesVisibleWelcomeAvatarForSpace() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        final class Chat: FakeChatSession { override var botName: String { "Ivy" } }
        let chat = ChatViewController(session: Chat(count: 0, title: "Project brief"))
        chat.loadViewIfNeeded()
        var taps = 0
        chat.onInkAgentSpace = { taps += 1 }
        let title = try #require(chat.inkSpaceSourceView as? InkBotPhoneChatTitle)
        let welcome = try #require(chat.inkSpaceAvatarSource as? HeadView)
        #expect(title.face.isHidden && welcome !== title.face)
        #expect(!welcome.isHidden && welcome.isDescendant(of: chat.view))
        title.sendActions(for: .primaryActionTriggered)
        #expect(taps == 1)
    }
    #endif

    @Test func phoneCapsuleFitsBothLinesAndRefreshesInPlace() throws {
        let services = TabRecordingServices()
        let header = InkBotChatIdentity(phone: true, onTap: {})
        header.frame = CGRect(x: 0, y: 0, width: 402, height: 56)
        let button = try #require(header.phoneTitle)
        button.traitOverrides.preferredContentSizeCategory = .large
        button.updateTraitsIfNeeded()
        header.update(bot: bot, services: services, compact: true, menu: nil, topic: "A",
                      project: ChatProjectBadge(name: "Sample project"))
        button.layoutIfNeeded()
        let plate = try #require(button.subviews.compactMap { $0 as? UIVisualEffectView }.first)
        #expect(plate.effect is UIGlassEffect)
        let labels = plate.contentView.subviews.compactMap { $0 as? UILabel }
        let first = try #require(labels.first)
        let second = try #require(labels.last)
        #expect(first.text == "A" && second.text == "Sample project")
        #expect(first.font.pointSize == 16 && second.font.pointSize == 13)
        #expect(button.bounds.width == 100 + ceil(second.intrinsicContentSize.width))
        #expect(first.frame.midX == plate.bounds.midX && second.frame.midX == plate.bounds.midX)
        #expect(button.frame.midX == 201 && button.frame.minY == 6)
        #expect(plate.frame == button.bounds)
        let initial = button.bounds.width
        header.update(bot: bot, services: services, compact: true, menu: nil, topic: "A",
                      project: ChatProjectBadge(name: String(repeating: "Sample ", count: 12)))
        button.layoutIfNeeded()
        #expect(button.bounds.width == 244 && button.frame.midX == 201)
        #expect(first.frame.midX == plate.bounds.midX && second.frame.midX == plate.bounds.midX)
        #expect(second.lineBreakMode == .byTruncatingTail)
        header.semanticContentAttribute = .forceRightToLeft
        button.semanticContentAttribute = .forceRightToLeft
        header.update(bot: bot, services: services, compact: true, menu: nil, extraChatAction: true, topic: bot.name)
        button.layoutIfNeeded()
        #expect(button.bounds.width < initial && second.isHidden)
        #expect(button.frame.midX == 227)
        #expect(button.face.frame.maxX == plate.bounds.width - 10)
        #expect(first.frame.midX == plate.bounds.midX && first.frame.maxX == button.face.frame.minX - 8)
        #expect(first.textAlignment == .center && first.frame.midY == 22)
    }

    @Test func phoneTopicBorrowsOnlyNeededSpaceWithoutMovingSubtitle() throws {
        let services = TabRecordingServices()
        let header = InkBotChatIdentity(phone: true, onTap: {})
        let button = try #require(header.phoneTitle)
        button.traitOverrides.preferredContentSizeCategory = .large
        button.updateTraitsIfNeeded()
        let plate = try #require(button.subviews.compactMap { $0 as? UIVisualEffectView }.first)
        let labels = plate.contentView.subviews.compactMap { $0 as? UILabel }
        let title = try #require(labels.first)
        let subtitle = try #require(labels.last)
        for rtl in [false, true] {
            header.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
            button.semanticContentAttribute = header.semanticContentAttribute
            header.frame = CGRect(x: 0, y: 0, width: 402, height: 56)
            func update(_ topic: String, activity: InkBotIdentityActivity? = nil) {
                header.update(bot: bot, services: services, compact: true, menu: nil, activity: activity, topic: topic)
                button.layoutIfNeeded()
            }
            update("A")
            let initial = button.bounds.width
            #expect(title.frame.midX == plate.bounds.midX && subtitle.frame.midX == plate.bounds.midX)
            for count in [10, 11, 20, 10] {
                let topic = String(repeating: "图", count: count)
                update(topic, activity: count == 11 ? .thinking : nil)
                let measured = ceil(title.intrinsicContentSize.width)
                #expect(plate.bounds.width == 244 && title.text == topic)
                #expect(measured > 144 && (measured > 180) == (count == 20))
                #expect(title.frame.width == min(measured, 180))
                #expect(title.frame.minX == (rtl ? 194 - title.frame.width : 50))
                #expect(!subtitle.isHidden && subtitle.frame.midX == plate.bounds.midX)
                #expect(!title.frame.intersects(button.face.frame))
            }
            header.frame.size.width = 232
            update(String(repeating: "图", count: 20))
            #expect(plate.bounds.width == 92 && title.frame.width == 28)
            #expect(!title.frame.intersects(button.face.frame) && !subtitle.frame.intersects(button.face.frame))
            header.frame.size.width = 402
            update("A")
            #expect(button.bounds.width == initial)
            #expect(title.frame.midX == plate.bounds.midX && subtitle.frame.midX == plate.bounds.midX)
        }
    }

    @Test func phoneSlotMeasuresCountedBackAndTrailingActionsSeparately() {
        let item = UINavigationItem()
        let back = CountBackButton(pop: UIAction { _ in })
        back.update(count: "7", own: nil, flat: false)
        item.leftBarButtonItem = UIBarButtonItem(customView: back)
        let width = max(60, back.intrinsicContentSize.width)
        let slot = InkBotPhoneChatTitle.phoneSlot(in: 390, item: item, rtl: false)
        #expect(slot.minX == 26 + width && slot.maxX == 320)
        item.rightBarButtonItems = [UIBarButtonItem(systemItem: .action), UIBarButtonItem(systemItem: .edit)]
        let narrow = InkBotPhoneChatTitle.phoneSlot(in: 390, item: item, rtl: false)
        let mirrored = InkBotPhoneChatTitle.phoneSlot(in: 390, item: item, rtl: true)
        #expect(narrow.minX == slot.minX && narrow.maxX == 268)
        #expect(mirrored.minX == 122 && mirrored.width == narrow.width)
        #expect(mirrored.midX + narrow.midX == 390)
    }
    #endif

    @Test func titleFitsBetweenActionsAndKeepsTheMenuAndWorkStatus() throws {
        let services = TabRecordingServices()
        services.connection = .ready
        let menu = UIMenu(children: [UIAction(title: "Details") { _ in }])
        let topic = String(repeating: "周报", count: 20)
        var taps = 0
        let header = InkBotChatIdentity(phone: true) { taps += 1 }
        let button = try #require(header.phoneTitle)
        for width: CGFloat in [320, 390, 430] {
            header.frame = CGRect(x: 0, y: 0, width: width, height: 52)
            button.traitOverrides.preferredContentSizeCategory = width == 320 ? .accessibilityExtraExtraExtraLarge : .large
            button.updateTraitsIfNeeded()
            header.update(bot: bot, services: services, compact: true, menu: menu, activity: .thinking,
                          extraChatAction: width == 320, topic: topic)
            button.layoutIfNeeded()
            #if !targetEnvironment(macCatalyst)
            let right: CGFloat = width == 320 ? 122 : 70
            #expect(button.frame.midX == (70 + width - right) / 2)
            #expect(button.frame.width == min(244, width - 70 - right))
            #expect(button.frame.midY == header.bounds.midY)
            #endif
            #expect(button.frame.height == 44 && button.frame.width >= 44)
            #expect(button.fullTitle == topic)
            #expect(button.accessibilityLabel == topic)
            #expect(button.accessibilityValue?.contains(bot.name) == true)
            #expect(button.accessibilityValue?.contains(String(localized: "Thinking…")) == true)
            #expect(button.menu != nil && header.barTarget.menu != nil)
            #expect(button.showsMenuAsPrimaryAction && header.barTarget.showsMenuAsPrimaryAction)
            #expect(!header.barTarget.isAccessibilityElement && header.barTarget.bounds.size == button.bounds.size)
            #expect(!button.ring.isHidden && button.mark.isHidden)
            let plate = try #require(button.subviews.compactMap { $0 as? UIVisualEffectView }.first)
            #if targetEnvironment(macCatalyst)
            #expect(plate.bounds.height == 38)
            #expect(button.face.bounds.size == CGSize(width: 28, height: 28))
            #else
            #expect(plate.bounds.height == 44)
            #expect(button.face.bounds.size == CGSize(width: 32, height: 32))
            #expect(button.face.frame.minX == 10)
            #endif
            #expect(plate.frame.midY == button.bounds.midY)
            let content = try #require(button.face.superview)
            let labels = content.subviews.compactMap { $0 as? UILabel }
            let title = try #require(labels.first)
            #expect(title.numberOfLines == 1)
            #if targetEnvironment(macCatalyst)
            #expect(labels.count == 1)
            #expect(title.text != topic)
            #expect(title.text?.contains("…") == true)
            #else
            #expect(labels.count == 2)
            #expect(title.text == topic)
            #expect(title.lineBreakMode == .byTruncatingTail)
            #expect(title.frame.minX == button.face.frame.maxX + 8)
            #expect(title.frame.maxX == plate.bounds.width - 14)
            #expect(title.intrinsicContentSize.width > title.frame.width)
            let subtitle = try #require(labels.last)
            #expect(title.textAlignment == .center && subtitle.textAlignment == .center)
            if width != 320 {
                #expect(!subtitle.isHidden && subtitle.text == bot.name)
                #expect(title.frame.height == 20 && subtitle.frame.height == 16)
                #expect(subtitle.frame.midX == plate.bounds.midX)
                #expect(title.frame.maxY == subtitle.frame.minY)
            }
            #endif
            #expect(content.bounds.contains(title.frame))
            #expect(content.bounds.contains(button.ring.frame))
            #expect(button.ring.frame.contains(button.face.frame))
            #expect(!title.frame.intersects(button.ring.frame))
            let before = button.frame
            header.update(bot: bot, services: services, compact: true, menu: nil,
                          extraChatAction: width == 320, topic: topic)
            #expect(header.mark.isHidden && button.ring.isHidden && button.frame == before)
            header.update(bot: bot, services: services, compact: true, menu: nil,
                          activity: .work(.waiting(.approval)), extraChatAction: width == 320, topic: topic)
            #expect(!header.mark.isHidden && button.ring.isHidden && button.frame == before)
            #expect(button.menu == nil && header.barTarget.menu == nil)
        }
        button.sendActions(for: .primaryActionTriggered)
        header.barTarget.sendActions(for: .primaryActionTriggered)
        #expect(taps == 2)
    }
}
