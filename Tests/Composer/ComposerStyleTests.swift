import Foundation
import Testing
import UIKit
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct ComposerStyleTests {
    @Test func adaptiveBarSharesOneTrailingSlotAndExpandsForText() {
        guard !ComposerView.oneBox else { return }
        let composer = ComposerView(frame: CGRect(x: 0, y: 0, width: 390, height: 120))
        let plus = ComposerPlusButton()
        composer.leadingAccessories = [plus]
        composer.showsCommands = true
        composer.micAvailable = true
        #expect(composer.mic.mode == .dictate)
        composer.onDictate = {}
        composer.modelChipTitle = { ModelChip.Title(name: "Opus 5.5", effort: "High") }
        composer.layoutIfNeeded()

        let compactHeight = composer.intrinsicContentSize.height
        #expect(abs(compactHeight - composer.minFieldHeight) < 0.5, "Compact bar uses its single-row pill height at rest (\(compactHeight) vs \(composer.minFieldHeight))")
        #expect(compactHeight > ChatMetrics.control, "Compact pill leaves vertical breathing room around its controls (\(compactHeight))")
        composer.frame = CGRect(x: 0, y: 0, width: 390, height: compactHeight)
        composer.layoutIfNeeded()
        #expect(abs(plus.center.y - compactHeight / 2) < 0.5, "+ stays vertically centred inside the taller Compact pill")
        #expect(abs(composer.primaryView.center.y - compactHeight / 2) < 0.5, "Primary button stays vertically centred inside the taller Compact pill")
        #expect(abs(composer.micCenter.y - compactHeight / 2) < 0.5, "Mic stays vertically centred inside the taller Compact pill")
        #expect(composer.commandsButton.isHidden, "Compact bar moves ☰ Commands into +")
        #expect(composer.modelChip.isHidden, "Compact bar moves the model pill into +")
        #expect(!plus.isHidden)

        #expect(!composer.mic.isHidden && composer.primaryView.isHidden)
        #expect(composer.micCenter.x == composer.primaryView.frame.midX)
        let narrow = composer.textView.frame.width
        composer.text = "Hello"
        composer.layoutIfNeeded()
        #expect(composer.primary == .send && !composer.primaryView.isHidden)
        #expect(composer.mic.isHidden && composer.dictateButton.isHidden)
        #expect(composer.textView.frame.width == narrow)
        composer.text = String(repeating: "Draft ", count: 12)
        composer.layoutIfNeeded()
        #expect(composer.toolbarHeight > 0 && composer.textView.frame.width > narrow)
        composer.text = "One\nTwo"
        composer.layoutIfNeeded()
        #expect(composer.toolbarHeight > 0)
        composer.text = ""
        composer.isRunning = true
        composer.layoutIfNeeded()
        #expect(composer.toolbarHeight == 0)
        #expect(composer.primary == .stop && composer.mic.isHidden && !composer.primaryView.isHidden)
        composer.attachmentCount = 1
        #expect(composer.primary == .send)
        composer.attachmentCount = 0
        composer.isRunning = false
        #expect(!composer.mic.isHidden && composer.primaryView.isHidden)
    }

    @Test func macCompactBoxDoesNotReserveHiddenModelChipWidth() {
        // Compact mode hides the inline model chip into + outside Portal, so Mac's one-box text span must not
        // reserve trailing width for it.
        #expect(!ComposerView.showsMacBoxChip(mac: true, oneBox: true, portalCard: false,
                                              hasRecorder: false, hasMemoChip: false))
        // Portal card on Mac keeps its inline model pill.
        #expect(ComposerView.showsMacBoxChip(mac: true, oneBox: true, portalCard: true,
                                             hasRecorder: false, hasMemoChip: false))
        // Active recorder, draft memo chip, or non-Mac never reserves Mac box chip width.
        #expect(!ComposerView.showsMacBoxChip(mac: true, oneBox: true, portalCard: true,
                                              hasRecorder: true, hasMemoChip: false))
        #expect(!ComposerView.showsMacBoxChip(mac: true, oneBox: true, portalCard: true,
                                              hasRecorder: false, hasMemoChip: true))
        #expect(!ComposerView.showsMacBoxChip(mac: false, oneBox: true, portalCard: true,
                                              hasRecorder: false, hasMemoChip: false))
    }

    @Test func plusMenuKeepsAttachmentTilesAndShowsOnlyRelevantShortcuts() {
        let menu = ComposerPlusMenu()
        menu.register(.pickers) {
            [ComposerPlusMenu.pickers(count: 0, camera: {}, photos: {}, files: {}, hasCamera: true)]
        }
        menu.register(.memo) {
            let item = UIAction(title: "Voice Memo") { _ in }
            item.accessibilityIdentifier = "composer.plus.memo"
            return [item]
        }
        menu.register(.talk) {
            let item = UIAction(title: "Talk with Hermes") { _ in }
            item.accessibilityIdentifier = "composer.plus.talk"
            return [item]
        }
        menu.register(.link) {
            let item = UIAction(title: "Link…") { _ in }
            item.accessibilityIdentifier = "composer.plus.link"
            return [item]
        }
        menu.register(.commands) {
            let item = UIAction(title: "Commands") { _ in }
            item.accessibilityIdentifier = "composer.plus.commands"
            return [item]
        }

        menu.register(.tools) {
            let item = UIAction(title: "Phone", attributes: .disabled) { _ in }
            item.accessibilityIdentifier = "phone"
            let hidden = UIAction(title: "Hidden", attributes: .hidden) { _ in }
            return [UIMenu(children: [UIMenu(children: [item, hidden])])]
        }
        menu.register(.prompts) {
            let item = UIAction(title: "Prompts") { _ in }
            item.accessibilityIdentifier = "composer.plus.prompts"
            return [item]
        }

        let attachments = ["composer.plus.camera", "composer.plus.photos", "composer.plus.files"]
        let shared = ["phone"]
        let compact = menu.makeSheetParts()
        #expect(compact.tiles.compactMap(\.accessibilityIdentifier) == attachments)
        #expect(compact.rows.compactMap(\.accessibilityIdentifier) == shared)
        #expect(compact.rows.first { $0.accessibilityIdentifier == "phone" }?.attributes.contains(.disabled) == true)

    }

    @Test func fullTrayDisablesPickersAndOmitsPromptLibrary() {
        let menu = ComposerPlusMenu()
        menu.register(.pickers) {
            [ComposerPlusMenu.pickers(count: AttachmentStaging.maxPerMessage,
                                      camera: {}, photos: {}, files: {}, hasCamera: true)]
        }
        menu.register(.prompts) { [UIAction(title: "Prompts") { _ in }] }
        let parts = menu.makeSheetParts()
        #expect(parts.tiles.count == 3)
        #expect(parts.tiles.allSatisfy { $0.attributes.contains(.disabled) && $0.accessibilityHint == ComposerPlusMenu.limitNote })
        #expect(parts.rows.isEmpty)
    }

    @Test func modelCardFormatsSubtitlesAndOfflineState() {
        let online = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", thinkingLabel: "High",
                                       fastOn: true, yoloOn: true, contextSummary: "18% context",
                                       weeklySummary: "62% left", headRaw: nil, profile: "default", offline: false)
        #expect(online.subtitleText == "Anthropic · 18% context · 62% left")
        #expect(online.controlsSummary == "High · Fast · YOLO · 18% context")
        #expect(online.spokenLabel == "Model, Opus 5.5, High, Fast, YOLO")

        let bare = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", thinkingLabel: nil,
                                     fastOn: false, yoloOn: false, contextSummary: nil,
                                     weeklySummary: nil, headRaw: nil, profile: "default", offline: false)
        #expect(bare.controlsSummary == "Opus 5.5")

        var offline = online
        offline.offline = true
        #expect(offline.subtitleText == "Offline")
        #expect(offline.controlsSummary == "Offline")
        #expect(offline.spokenLabel.contains("Offline"))
    }

    @Test func modelCardPushesInsidePlusSheetNavigationWithBackAndRefreshesOnPop() async throws {

        let presenter = UIViewController()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let initialCard = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", thinkingLabel: "High",
                                            fastOn: false, yoloOn: false, contextSummary: "18% context",
                                            weeklySummary: "62% left", headRaw: nil, profile: "default", offline: false)
        let updatedCard = ComposerModelCard(name: "Sonnet 5", provider: "Anthropic", thinkingLabel: "Medium",
                                            fastOn: true, yoloOn: false, contextSummary: "18% context",
                                            weeklySummary: "62% left", headRaw: nil, profile: "default", offline: false)
        var currentCard = initialCard

        let context = ComposerContextSheet(tiles: [], rows: [], canAttach: false, modelCard: initialCard) { _ in }
        context.bridge.modelCardProvider = { currentCard }
        let navigation = ComposerContextNavigation(context: context)

        var closedCount = 0
        context.bridge.onModel = { [weak navigation] in
            guard let navigation else { return }
            let actions = ModelPanelActions(
                state: { ModelPanelModel.debugSample },
                pick: { _ in },
                setEffort: { _ in },
                setFast: { _ in },
                setApprovalMode: { _ in },
                setYolo: { _ in },
                loadApprovals: {},
                openAll: {},
                closed: { _ in closedCount += 1 }
            )
            if let built = ModelPanelView.makeEmbeddedSheet(from: nil, face: (nil, "default"), actions: actions, onBack: { [weak navigation] in
                navigation?.popViewController(animated: true)
            }) {
                navigation.pushViewController(built.sheet, animated: true)
            }
        }

        presenter.present(navigation, animated: false)
        try await Task.sleep(for: .milliseconds(500))

        context.bridge.openModel()
        try await Task.sleep(for: .milliseconds(500))

        #expect(navigation.viewControllers.count == 2)
        let pushed = try #require(navigation.topViewController as? ModelCardSheet)
        #expect(navigation.sheetPresentationController?.selectedDetentIdentifier?.rawValue == "model-fit")

        func allButtons(in view: UIView) -> [UIButton] {
            ((view as? UIButton).map { [$0] } ?? []) + view.subviews.flatMap { allButtons(in: $0) }
        }
        let back = try #require(allButtons(in: pushed.view).first { $0.accessibilityIdentifier == "model.panel.back" })
        #expect(back.accessibilityLabel == "Back")

        // Simulate a model change before popping back to +; the card refreshes automatically.
        currentCard = updatedCard
        back.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(500))

        #expect(navigation.topViewController === context)
        #expect(navigation.sheetPresentationController?.selectedDetentIdentifier?.rawValue == "context-fit")
        #expect(context.bridge.modelCard == updatedCard)
        #expect(closedCount == 1)
    }

    @Test func favoriteLabelsDisambiguateDuplicateNamesAndFormatCompactSummary() {
        let opusStd = ModelChoice(id: "claude-opus-5-5", name: "Opus 5.5", provider: "anthropic", providerName: "Anthropic")
        let opus1M = ModelChoice(id: "claude-opus-5-5[1m]", name: "Opus 5.5", provider: "anthropic", providerName: "Anthropic")
        let sonnetDirect = ModelChoice(id: "claude-sonnet-5", name: "Sonnet 5", provider: "anthropic", providerName: "Anthropic")
        let sonnetOR = ModelChoice(id: "anthropic/claude-sonnet-5", name: "Sonnet 5", provider: "openrouter", providerName: "OpenRouter")
        let gpt = ModelChoice(id: "gpt-5.4", name: "GPT 5.4", provider: "openai", providerName: "OpenAI")

        let rows = [
            ModelPanelState.Row(model: opusStd, name: "Opus 5.5", tag: nil, provider: "Anthropic", current: true),
            ModelPanelState.Row(model: opus1M, name: "Opus 5.5", tag: "1M", provider: "Anthropic", current: false),
            ModelPanelState.Row(model: sonnetDirect, name: "Sonnet 5", tag: nil, provider: "Anthropic", current: false),
            ModelPanelState.Row(model: sonnetOR, name: "Sonnet 5", tag: nil, provider: "OpenRouter", current: false),
            ModelPanelState.Row(model: gpt, name: "GPT 5.4", tag: "400K", provider: "OpenAI", current: false),
        ]
        let favorites = ComposerModelCard.makeFavorites(from: rows)
        #expect(favorites.map(\.label) == [
            "Opus 5.5",
            "Opus 5.5 1M",
            "Sonnet 5 · Anthropic",
            "Sonnet 5 · OpenRouter",
            "GPT 5.4",
        ])

        let card = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", thinkingLabel: "High",
                                     fastOn: false, yoloOn: true, contextSummary: "18% context",
                                     weeklySummary: "62% left", headRaw: nil, profile: "default", offline: false,
                                     favorites: [favorites[0], favorites[4]])
        #expect(card.compactStatusSummary == "Opus 5.5 · High · YOLO")
    }

    @Test func plusSheetStaysSlimSingleRowWithoutDuplicateFavoriteDock() async throws {

        let opus = ModelChoice(id: "claude-opus-5-5", name: "Opus 5.5", provider: "anthropic", providerName: "Anthropic")
        let sonnet = ModelChoice(id: "claude-sonnet-5", name: "Sonnet 5", provider: "anthropic", providerName: "Anthropic")
        let favOpus = ComposerModelCard.Favorite(model: opus, label: "Opus 5.5", provider: "Anthropic", current: true)
        let favSonnet = ComposerModelCard.Favorite(model: sonnet, label: "Sonnet 5", provider: "Anthropic", current: false)

        let cardNoFavs = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", providerSlug: "anthropic",
                                           modelId: opus.id, thinkingLabel: "High", fastOn: false, yoloOn: false,
                                           contextSummary: "14% context", weeklySummary: nil, headRaw: nil,
                                           profile: "default", offline: false, favorites: [])
        let cardWithFavs = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", providerSlug: "anthropic",
                                             modelId: opus.id, thinkingLabel: "High", fastOn: false, yoloOn: false,
                                             contextSummary: "14% context", weeklySummary: nil, headRaw: nil,
                                             profile: "default", offline: false, favorites: [favOpus, favSonnet])

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }

        let sheetA = ComposerContextSheet(tiles: [], rows: [], canAttach: false, modelCard: cardNoFavs) { _ in }
        window.rootViewController = sheetA
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(250))
        let heightWithoutFavs = sheetA.bridge.fittedHeight

        let sheetB = ComposerContextSheet(tiles: [], rows: [], canAttach: false, modelCard: cardWithFavs) { _ in }
        window.rootViewController = sheetB
        try await Task.sleep(for: .milliseconds(250))
        let heightWithFavs = sheetB.bridge.fittedHeight

        #expect(abs(heightWithFavs - heightWithoutFavs) < 2,
                "Favorites no longer expand the + sheet with a duplicate pills dock (lives in the top pill menu)")
    }

    @Test func macPlusMenuCapsFavoritesWithoutOverflowSubmenu() throws {
        func makeFav(_ i: Int, current: Bool = false) -> ComposerModelCard.Favorite {
            let choice = ModelChoice(id: "model-\(i)", name: "Model \(i)", provider: "anthropic", providerName: "Anthropic")
            return ComposerModelCard.Favorite(model: choice, label: "Model \(i)", provider: "Anthropic", current: current)
        }

        let noFavCard = ComposerModelCard(name: "Opus 5.5", provider: "Anthropic", thinkingLabel: "High",
                                          fastOn: false, yoloOn: false, contextSummary: nil, weeklySummary: nil,
                                          headRaw: nil, profile: "default", offline: false, favorites: [])
        let emptyItems = ComposerPlusMenu.macModelMenuItems(card: noFavCard, pick: { _ in }, openPanel: {})
        #expect(emptyItems.count == 1)
        #expect((emptyItems.first as? UIAction)?.title == "Opus 5.5")

        let eightFavs = (1...8).map { makeFav($0, current: $0 == 8) }
        let manyCard = ComposerModelCard(name: "Model 8", provider: "Anthropic", thinkingLabel: "Medium",
                                         fastOn: true, yoloOn: false, contextSummary: nil, weeklySummary: nil,
                                         headRaw: nil, profile: "default", offline: false, favorites: eightFavs)
        let items = ComposerPlusMenu.macModelMenuItems(card: manyCard, inlineLimit: 6, pick: { _ in }, openPanel: {})
        #expect(items.count == 2)
        let favGroup = try #require(items[0] as? UIMenu)
        #expect(favGroup.title == "Favorite Models")
        let topActions = favGroup.children.compactMap { $0 as? UIAction }
        #expect(topActions.count == 6)
        #expect(topActions.contains { $0.title == "Model 8" && $0.state == .on }, "Active favorite stays visible at top level")
        #expect(favGroup.children.count == topActions.count)

        let allRow = try #require(items[1] as? UIAction)
        #expect(allRow.title == "All Models & Thinking…")
        #expect(allRow.subtitle == nil)
        #expect(allRow.accessibilityHint == "Model 8 · Medium · Fast")
        #expect(topActions.allSatisfy { $0.subtitle == nil })
    }

    @Test func everyHermesProviderResolvesAndRendersAVectorLogo() {
        for slug in ModelNames.hermesProviderNames.keys where slug != "custom" {
            let brand = ProviderBrand.resolve(provider: slug)
            #expect(brand != .custom, "Expected a dedicated logo for Hermes provider '\(slug)'")
            let lightImg = ProviderLogo.image(provider: slug, size: 14, dark: false)
            let darkImg = ProviderLogo.image(provider: slug, size: 14, dark: true)
            #expect(lightImg.size == CGSize(width: 14, height: 14))
            #expect(darkImg.size == CGSize(width: 14, height: 14))
        }
        // Every brand but Mixture of Agents and custom draws its real mark from the asset catalog in both modes.
        for brand in ProviderBrand.allCases {
            guard let asset = brand.assetName else { continue }
            for style in [UIUserInterfaceStyle.light, .dark] {
                #expect(UIImage(named: "ProviderLogos/\(asset)", in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: style)) != nil,
                        "Missing ProviderLogos/\(asset) asset")
            }
        }
        // Fallback inference when provider slug is empty.
        #expect(ProviderBrand.resolve(provider: "", modelId: "claude-opus-5-5") == .anthropic)
        #expect(ProviderBrand.resolve(provider: "", modelId: "gpt-5.4") == .openai)
        #expect(ProviderBrand.resolve(provider: "", modelId: "gemini-3-pro") == .google)
        #expect(ProviderBrand.resolve(provider: "", modelId: "grok-4") == .xai)
        #expect(ProviderBrand.resolve(provider: "custom", modelId: "my-local-model") == .custom)
    }

    @Test func titleViewDrawsProviderLogoUnderBotNameAndTopMenuCombinesFavoritesModelAndInfo() throws {
        let title = ChatTitleView()
        title.title = "Hermes"
        title.subtitleModel = ChatModelBadge(providerSlug: "anthropic", modelId: "claude-opus-5-5", name: "Opus 5.5")
        #expect(title.subtitleHasAttachment, "Model subtitle draws the vector provider logo inline")
        #expect(title.shownSubtitleText?.contains("Opus 5.5") == true)
        #expect(title.accessibilityLabel == "Hermes, Opus 5.5")

        let opus = ModelChoice(id: "claude-opus-5-5", name: "Opus 5.5", provider: "anthropic", providerName: "Anthropic")
        let gpt = ModelChoice(id: "gpt-5.4", name: "GPT 5.4", provider: "openai", providerName: "OpenAI")
        let gemini = ModelChoice(id: "gemini-3-pro", name: "Gemini 3 Pro", provider: "gemini", providerName: "Google AI Studio")
        let card = ComposerModelCard(
            name: "Opus 5.5", provider: "Anthropic", providerSlug: "anthropic", modelId: "claude-opus-5-5",
            thinkingLabel: "High", fastOn: false, yoloOn: true,
            contextSummary: "18% context", weeklySummary: "62% left",
            headRaw: nil, profile: "default", offline: false,
            favorites: [
                .init(model: opus, label: "Opus 5.5", provider: "Anthropic", current: true),
                .init(model: gpt, label: "GPT 5.4", provider: "OpenAI", current: false),
                .init(model: gemini, label: "Gemini 3 Pro", provider: "Google AI Studio", current: false),
            ]
        )

        var openedAllModels = 0
        let items = ComposerPlusMenu.titleMenuItems(
            card: card,
            infoTitle: "Bot Info",
            pick: { _ in },
            openAllModels: { openedAllModels += 1 },
            openModel: {},
            openInfo: {}
        )
        #expect(items.count == 2)
        let favGroup = try #require(items[0] as? UIMenu)
        #expect(favGroup.title == "Favorite Models")
        let favGroupActions = favGroup.children.compactMap { $0 as? UIAction }
        #expect(favGroupActions.count == 4, "3 favorites + All Models… directly inside the top menu")
        let favActions = Array(favGroupActions.prefix(3))
        #expect(favActions.allSatisfy { $0.image != nil }, "Every favorite action carries its provider logo")
        #expect(favActions[0].state == .on)

        let allModelsAction = favGroupActions[3]
        #expect(allModelsAction.title == "All Models…")
        #expect(allModelsAction.subtitle == nil)
        #expect(allModelsAction.accessibilityHint == "Browse & search every provider")
        #expect(favActions.allSatisfy { $0.subtitle == nil })
        #expect(allModelsAction.image != nil)
        #expect(allModelsAction.accessibilityIdentifier == "chat.title.allModels")
        let trigger = UIButton(type: .system)
        trigger.addAction(allModelsAction, for: .touchUpInside)
        trigger.sendActions(for: .touchUpInside)
        #expect(openedAllModels == 1)

        let footer = try #require(items[1] as? UIMenu)
        let footerActions = footer.children.compactMap { $0 as? UIAction }
        #expect(footerActions.map(\.title) == ["Thinking & Controls…", "Bot Info"])
        #expect(footerActions.allSatisfy { $0.subtitle == nil })
        #expect(footerActions[0].accessibilityHint == "High · YOLO · 18% context")
        #expect(footerActions[0].image != nil)
        #expect(footerActions[0].accessibilityIdentifier == "chat.title.model")

        // Even with no favorites starred yet, All Models… stays directly in the top menu (2 taps).
        var noFavsCard = card
        noFavsCard.favorites = []
        let noFavItems = ComposerPlusMenu.titleMenuItems(
            card: noFavsCard,
            infoTitle: "Bot Info",
            pick: { _ in },
            openAllModels: {},
            openModel: {},
            openInfo: {}
        )
        #expect(noFavItems.count == 2)
        let noFavFirstGroup = try #require(noFavItems[0] as? UIMenu)
        let noFavFirstActions = noFavFirstGroup.children.compactMap { $0 as? UIAction }
        #expect(noFavFirstActions.map(\.title) == ["All Models…"])

        // Bot chats include "Chats with <Bot>" right above Thinking & Controls… and Bot Info.
        func chat(_ id: String, status: SessionStatus = .idle, running: Bool = false, unread: Bool = false) -> SessionSummary {
            var row = SessionSummary(id: id, profile: "otto", title: id, preview: nil, lastActive: Date(),
                                     source: "hq", unread: unread, isRunning: running)
            row.status = status
            return row
        }
        let emptySummary = ComposerPlusMenu.BotChatsItem.summary(botName: "Otto", chats: [])
        #expect(emptySummary == .init(title: "Chats with Otto", subtitle: nil))
        let idleSummary = ComposerPlusMenu.BotChatsItem.summary(botName: "Otto", chats: [chat("a")])
        #expect(idleSummary == .init(title: "Chats with Otto", subtitle: "1 chat"))
        let mixedSummary = ComposerPlusMenu.BotChatsItem.summary(botName: "Otto", chats: [
            chat("a", status: .needsInput, running: true, unread: true),
            chat("b", status: .working, running: true, unread: true),
            chat("c", unread: true),
            chat("d"),
        ])
        #expect(mixedSummary == .init(title: "Chats with Otto", subtitle: "1 needs input · 1 working · 1 unread · 4 chats"))
        #expect(ComposerPlusMenu.BotChatsItem.summary(botName: "  ", chats: [chat("a"), chat("b")]) == .init(title: "Chats", subtitle: "2 chats"))

        var openedBotChats = 0
        let botItems = ComposerPlusMenu.titleMenuItems(
            card: card,
            infoTitle: "Bot Info",
            botChats: mixedSummary,
            pick: { _ in },
            openAllModels: {},
            openBotChats: { openedBotChats += 1 },
            openModel: {},
            openInfo: {}
        )
        let botFooter = try #require(botItems[1] as? UIMenu)
        let botFooterActions = botFooter.children.compactMap { $0 as? UIAction }
        #expect(botFooterActions.map(\.title) == ["Chats with Otto", "Thinking & Controls…", "Bot Info"])
        #expect(botFooterActions.allSatisfy { $0.subtitle == nil })
        #expect(botFooterActions[0].accessibilityHint == "1 needs input · 1 working · 1 unread · 4 chats")
        #expect(botFooterActions[0].accessibilityIdentifier == "chat.title.botChats")
        let chatsTrigger = UIButton(type: .system)
        chatsTrigger.addAction(botFooterActions[0], for: .touchUpInside)
        chatsTrigger.sendActions(for: .touchUpInside)
        #expect(openedBotChats == 1)

        title.showsMenuChevron = false
        title.menu = UIMenu(children: items)
        #expect(title.menu != nil)
    }

    @Test func twoTapAllModelsWorksFromPlusBridgeAndModelPanelHeader() {

        // + sheet Bridge routes its All Models pill action directly.
        let sheet = ComposerContextSheet(tiles: [], rows: [], canAttach: false, modelCard: nil) { _ in }
        var plusAllModelsOpened = 0
        sheet.bridge.onAllModels = { plusAllModelsOpened += 1 }
        sheet.bridge.openAllModels()
        #expect(plusAllModelsOpened == 1)

        // Compact mode: tapping ModelPanel's model header opens All Models directly instead of a nested dropdown menu.
        var panelAllModelsOpened = 0
        var panelHandedOff = false
        let (compactPanel, _) = ModelPanelView.debugSheet(ModelPanelModel.debugSample, width: 402) {
            $0.openAll = { panelAllModelsOpened += 1 }
            $0.closed = { handingOff in panelHandedOff = handingOff }
        }
        #expect(compactPanel.debugSwitchButton.menu == nil)
        #expect(!compactPanel.debugSwitchButton.showsMenuAsPrimaryAction)
        compactPanel.debugSwitchButton.sendActions(for: .touchUpInside)
        #expect(panelAllModelsOpened == 1)
        #expect(panelHandedOff)

    }

    @Test func headerBadgeNameCompactsLongAndNoisyModelIdsAndTitleViewCapsSubtitleWidth() {
        #expect(ModelNames.headerBadgeName("claude-opus-4-6[1m]", provider: "anthropic") == "Opus 4.6")
        #expect(ModelNames.headerBadgeName("gpt-5.4", provider: "openai") == "GPT 5.4")
        #expect(ModelNames.headerBadgeName("gpt-5.4-mini", provider: "openai") == "GPT 5.4 Mini")
        #expect(ModelNames.headerBadgeName("gpt-5.3-codex", provider: "openai-codex") == "GPT 5.3 Codex")
        #expect(ModelNames.headerBadgeName("gpt-5.4-nano-preview-20260731-abliterated", provider: "openai") == "GPT 5.4 Nano")
        #expect(ModelNames.headerBadgeName("gpt-4o-mini", provider: "openai") == "GPT 4o Mini")
        #expect(ModelNames.headerBadgeName("openai/gpt-oss-20b:free", provider: "openrouter") == "GPT OSS 20B")
        // Gemini leads with its line too, and never loses Flash.
        #expect(ModelNames.headerBadgeName("gemini-2.5-pro", provider: "gemini") == "Pro 2.5")
        #expect(ModelNames.headerBadgeName("gemini-2.5-flash", provider: "gemini") == "Flash 2.5")
        #expect(ModelNames.headerBadgeName("gemini-3-flash-preview", provider: "gemini") == "Flash 3")
        #expect(ModelNames.headerBadgeName("google/gemini-3-pro-preview", provider: "openrouter") == "Pro 3")
        #expect(ModelNames.headerBadgeName("gemini-2.5-flash-lite", provider: "gemini") == "Flash Lite 2.5")
        #expect(ModelNames.headerBadgeName("gemini-2.5-pro-preview-tts", provider: "gemini") == "Pro 2.5")
        #expect(ModelNames.headerBadgeName("gemini-3", provider: "gemini") == "Gemini 3")
        #expect(ModelNames.headerBadgeName("gemini-4-neon", provider: "gemini") == "Neon 4")
        #expect(ModelNames.headerBadgeName("gemini-4-carbon", provider: "gemini") == "Carbon 4")
        #expect(ModelNames.headerBadgeName("google/gemini-4-argon-preview", provider: "openrouter") == "Argon 4")
        #expect(ModelNames.headerBadgeName("gemini-4.5-neon-fast", provider: "gemini") == "Neon 4.5")
        #expect(ModelNames.headerBadgeName("gemini-flash-latest", provider: "gemini") == "Gemini Flash")
        // A GPT model with its own name shows the name, not just "GPT 6": the logo beside it already says GPT.
        #expect(ModelNames.headerBadgeName("gpt-6.2-sol", provider: "openai-codex") == "Sol 6.2")
        #expect(ModelNames.headerBadgeName("gpt-6.1-terra", provider: "openai-codex") == "Terra 6.1")
        #expect(ModelNames.headerBadgeName("gpt-6-luna", provider: "openai") == "Luna 6")
        #expect(ModelNames.headerBadgeName("openai/gpt-6.2-astra", provider: "openrouter") == "Astra 6.2")
        #expect(ModelNames.headerBadgeName("gpt-6.2-sol-fast", provider: "openai-codex") == "Sol 6.2")
        #expect(ModelNames.headerBadgeName("gpt-6.2-sol-mini", provider: "openai") == "Sol 6.2 Mini")
        #expect(ModelNames.headerBadgeName("gpt-6", provider: "openai") == "GPT 6")
        #expect(ModelNames.headerBadgeName("gpt-6-mini", provider: "openai") == "GPT 6 Mini")
        #expect(ModelNames.headerBadgeName("gpt-4-vision-preview", provider: "openai") == "GPT 4")
        #expect(ModelNames.headerBadgeName("gpt-4o-realtime-preview", provider: "openai") == "GPT 4o")
        #expect(ModelNames.headerBadgeName("deepseek-v4.1-flash-0731-abliterated", provider: "deepseek") == "DeepSeek V4.1")
        #expect(ModelNames.headerBadgeName("deepseek-4.1-flash-0731-obliterated", provider: "deepseek") == "DeepSeek 4.1")
        #expect(ModelNames.headerBadgeName("deepseek-chat", provider: "deepseek") == "DeepSeek Chat")
        #expect(ModelNames.headerBadgeName("Qwen/Qwen3-235B-A22B-Instruct-2507-FP8", provider: "openrouter") == "Qwen3 235B")
        #expect(ModelNames.headerBadgeName("meta-llama/Llama-3.3-70B-Instruct-Turbo", provider: "openrouter") == "Llama 3.3 70B")
        #expect(ModelNames.headerBadgeName("nvidia/Llama-3.1-Nemotron-Ultra-253B-Instruct-Abliterated", provider: "nvidia") == "Nemotron Ultra")
        #expect(ModelNames.headerBadgeName("z-ai/GLM-4.7-Flash-UD-Q4_K_XL", provider: "zai") == "GLM 4.7")
        #expect(ModelNames.headerBadgeName("mistralai/Mistral-Small-3.2-24B-Instruct-2506", provider: "openrouter") == "Mistral Small")
        #expect(ModelNames.headerBadgeName("minimax/MiniMax-M2.5-Highspeed", provider: "minimax") == "MiniMax M2.5")

        // Any dashed badge name passed directly to ChatModelBadge is also forced to clean spaces in the top pill.
        let dashedBadge = ChatModelBadge(providerSlug: "openai", modelId: "gpt-5.4", name: "GPT-5.4—Codex")
        #expect(dashedBadge.name == "GPT 5.4 Codex")

        // Even an unusually long custom model name never stretches a short bot name into a wide sausage, while a long
        // chat title still keeps its normal width room.
        let shortBot = ChatTitleView()
        let face = UIView()
        shortBot.accessory = face
        shortBot.title = "Hermes"
        shortBot.subtitleModel = ChatModelBadge(
            providerSlug: "custom",
            modelId: "custom-model",
            name: "My Super Long Experimental Local Finetuned Research Model v4"
        )
        let shortSize = shortBot.intrinsicContentSize
        #expect(shortSize.width <= 195, "Model subtitle width contribution stays capped cleanly")
        shortBot.frame = CGRect(origin: .zero, size: shortSize)
        shortBot.layoutIfNeeded()
        #expect(face.frame == CGRect(x: 11, y: 8, width: 28, height: 28),
                "Rounded-square bot face sits 28 pt @ x=11 inside the 44 pt full capsule with clear corner breathing room")

        let longChat = ChatTitleView()
        longChat.accessory = UIView()
        longChat.title = "Quarterly Product Launch Checklist"
        longChat.subtitleModel = ChatModelBadge(providerSlug: "anthropic", modelId: "claude-opus-4-6", name: "Opus 4.6")
        #expect(longChat.intrinsicContentSize.width > shortBot.intrinsicContentSize.width,
                "Long session titles are still allowed to grow past the model-subtitle cap")
    }

    @Test func plusSheetShowsThinkingSliderUnderModelInfoAndCommitsEffort() async throws {

        func findThinkingBar(in view: UIView) -> ThinkingBar? {
            if let bar = view as? ThinkingBar { return bar }
            for sub in view.subviews {
                if let found = findThinkingBar(in: sub) { return found }
            }
            return nil
        }

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }

        let withoutEfforts = ComposerModelCard(name: "GPT 6.2 Sol", provider: "ChatGPT or Codex Subscription",
                                               providerSlug: "openai-codex", modelId: "gpt-6.2-sol",
                                               thinkingLabel: nil, fastOn: false, yoloOn: false,
                                               contextSummary: nil, weeklySummary: nil, headRaw: nil,
                                               profile: "default", offline: false, efforts: [], effort: "")
        #expect(!withoutEfforts.showsThinkingSlider)

        let sheetNoSlider = ComposerContextSheet(tiles: [], rows: [], canAttach: false, modelCard: withoutEfforts) { _ in }
        window.rootViewController = sheetNoSlider
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(250))
        #expect(findThinkingBar(in: sheetNoSlider.view) == nil)
        let heightWithoutSlider = sheetNoSlider.bridge.fittedHeight

        var cardWithEfforts = withoutEfforts
        cardWithEfforts.thinkingLabel = "Medium"
        cardWithEfforts.efforts = ["none", "low", "medium", "high", "xhigh"]
        cardWithEfforts.effort = "medium"
        #expect(cardWithEfforts.showsThinkingSlider)

        var committed: [String] = []
        let sheet = ComposerContextSheet(tiles: [], rows: [], canAttach: false, modelCard: cardWithEfforts) { _ in }
        sheet.bridge.onSetEffort = { level in committed.append(level) }
        window.rootViewController = sheet
        try await Task.sleep(for: .milliseconds(250))

        let bar = try #require(findThinkingBar(in: sheet.view))
        #expect(bar.accessibilityIdentifier == "composer.plus.thinking")
        #expect(bar.stops == ["none", "low", "medium", "high", "xhigh"])
        #expect(bar.level == "medium")
        #expect(bar.isEnabled)
        #expect(sheet.bridge.fittedHeight > heightWithoutSlider + 40,
                "Adding the thinking slider expands the fitted sheet height")

        // Stepping up updates both the live badge on the model card and commits the new effort.
        bar.accessibilityIncrement()
        try await Task.sleep(for: .milliseconds(150))
        #expect(bar.level == "high")
        #expect(sheet.bridge.modelCard?.effort == "high")
        #expect(sheet.bridge.modelCard?.thinkingLabel == "High")
        #expect(committed == ["high"])

        // Previewing "none" clears the thinking badge; committing the same level again does not duplicate calls.
        sheet.bridge.previewEffort("none")
        #expect(sheet.bridge.modelCard?.thinkingLabel == nil)
        sheet.bridge.commitEffort("high")
        try await Task.sleep(for: .milliseconds(100))
        #expect(committed == ["high"])

        // Offline disables the inline thinking bar.
        var offlineCard = cardWithEfforts
        offlineCard.offline = true
        sheet.bridge.modelCard = offlineCard
        try await Task.sleep(for: .milliseconds(150))
        #expect(!bar.isEnabled)
    }

    @Test func plusSheetExpandsBeyondDefaultDetentWithPasteRowLongModelInfoAndThinkingSlider() async throws {

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }

        let card = ComposerModelCard(
            name: "Gemini 4 Neon",
            provider: "Google AI Ultra plan",
            providerSlug: "gemini",
            modelId: "gemini-4-neon",
            thinkingLabel: "Medium",
            fastOn: false,
            yoloOn: false,
            contextSummary: "10% context",
            weeklySummary: "62% left",
            headRaw: nil,
            profile: "default",
            offline: false,
            efforts: ["none", "low", "medium", "high", "xhigh"],
            effort: "medium"
        )
        let menu = ComposerPlusMenu()
        menu.register(.pickers) {
            [ComposerPlusMenu.pickers(count: 0, camera: {}, photos: {}, files: {}, hasCamera: true)]
        }
        let sheet = ComposerContextSheet(
            tiles: menu.makeSheetParts().tiles,
            rows: ["Paste Image", "Link…", "Prompts", "Commands"].map { UIAction(title: $0) { _ in } },
            canAttach: true,
            modelCard: card
        ) { _ in }
        let navigation = ComposerContextNavigation(context: sheet)
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        presenter.present(navigation, animated: false)
        try await Task.sleep(for: .milliseconds(350))

        #expect(sheet.bridge.fittedHeight > 540,
                "Sheet grows past the 500 pt initial detent instead of compressing the model info (got \(sheet.bridge.fittedHeight))")
    }
}
