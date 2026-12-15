// Theme preview components, the inline reply setting, and the debug theme gallery.
// OpenClaw gateways can also exchange their active palette with the client.

import SwiftUI
import UIKit

final class ThemeSettingsController: UIHostingController<HQScaledRoot<ThemeSettingsView>> {
    init(services: (any AppServices)?) {
        super.init(rootView: HQScaledRoot(ThemeSettingsView(
            openClawThemeSync: OpenClawThemeSyncViewModel(services: services)
        )))
        title = String(localized: "Theme")
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "settings.theme"
        view.backgroundColor = HQPalette.page
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct ThemeSettingsView: View {
    @State var openClawThemeSync: OpenClawThemeSyncViewModel = OpenClawThemeSyncViewModel(services: nil)
    @Environment(\.colorSchemeContrast) private var systemContrast
    private var theme: Theme { Theme.shared }

    static var contrastNote: String { String(localized: "High Contrast deepens borders, boxes, and secondary text.") }
    /// [density] Both looks on the iPhone and iPad too (it was the Desktop Look's only, the iOS look staying at 100 %).
    static var scaleNote: String { DeviceWord.isMac ? macScaleNote : String(localized: "Makes text, faces and rows larger or smaller, in both looks, on top of the text size set in \(DeviceWord.settingsApp). Set on this \(DeviceWord.name) only.") }
    /// Concise note for Appearance › Text Size (device scope lives once in Appearance's bottom footer).
    static var conciseScaleNote: String {
        DeviceWord.isMac
            ? String(localized: "Makes text, faces and rows larger or smaller, in both looks. View › Make Text Bigger (⌘+) and Make Text Smaller (⌘−) change it too.")
            : String(localized: "Adjusts text, avatars and rows alongside the system text size.")
    }
    /// [density] The iOS look's Density and UI Scale share one group, so its footer names each.
    static var densityNote: String {
        let scale = DeviceWord.isMac
            ? String(localized: "UI Scale makes text, faces and rows larger or smaller, in both looks. View › Make Text Bigger (⌘+) and Make Text Smaller (⌘−) change it too. Set on this Mac only.")
            : String(localized: "UI Scale makes text, faces and rows larger or smaller, in both looks, on top of the text size set in \(DeviceWord.settingsApp). Set on this \(DeviceWord.name) only.")
        // [mac] The Mac's bots are in the sidebar, and its rows have one line of preview whatever the density.
        let compact = DeviceWord.isMac
            ? String(localized: "Compact fits more in the sidebar's bots and on the Sessions page: smaller faces and shorter rows.")
            : String(localized: "Compact fits more on the Bots and Sessions pages: smaller faces, shorter rows and one line of preview.")
        return "\(compact) \(scale)"
    }
    /// [mac] The Mac has no text size setting for this app, so UI Scale is its text size, in both looks.
    static var macScaleNote: String { String(localized: "Makes text, faces and rows larger or smaller, in both looks. View › Make Text Bigger (⌘+) and Make Text Smaller (⌘−) change it too. Set on this Mac only.") }
    static func gridNote(_ side: ThemeSide) -> String {
        let source = side == .hermes ? String(localized: "Hermes desktop and HQ themes") : String(localized: "OpenClaw Control UI themes")
        return String(localized: "Choose from \(source). Set Light or Dark in Appearance for themes that support both. HQ remembers a separate theme for each service.")
    }

    var body: some View {
        page(theme.state)
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .init("HQDebugFlipLook"))) { _ in
                theme.setDesktopLook(!theme.state.desktopLook)
            }
            #endif
    }

    private func page(_ state: ThemeState) -> some View {
        Group {
            if state.desktopLook {
                // The Desktop Look's page: plain rows on the page colour, each group in a 4 pt outlined box
                // (phone-ui-desktop.css:139-148). Not a List: iOS's grouped cards keep their own round corners.
                ScrollView {
                    // UX #118: no "Theme" label over the grid, under a bar already titled Theme.
                    VStack(alignment: .leading, spacing: dp(24)) {
                        VStack(alignment: .leading, spacing: dp(8)) {
                            grid(state)
                            gridFooter(state).font(Font.hqDetail).foregroundStyle(Color.hqDetail)
                        }
                        if state.side == .openClaw {
                            OpenClawThemeSyncSection(model: openClawThemeSync)
                        }
                    }
                    // [mac] Stress test 2026-10-28 round 6: the Mac form's readable width and inset (`hqMacForm`), as on
                    // every other Settings page; the grid spanned the whole pane.
                    .padding(.horizontal, DeviceWord.isMac ? 0 : HQShape.gutter(16))
                    .padding(.top, DeviceWord.isMac ? 0 : dp(16))
                    .padding(.bottom, dp(16))
                }
                .hqMacForm(settings: true)
                .font(Font.hq(.body))
            } else {
                List { Group {
                    Section {
                        grid(state)
                            .padding(.bottom, dp(4))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .hqDesktopBareRow()
                    } footer: { HQSectionFooter {
                        gridFooter(state)
                    } }
                    if state.side == .openClaw {
                        OpenClawThemeSyncSection(model: openClawThemeSync)
                    }
                }.hqMacSettingsRowInsets() }
                .hqMacForm(settings: true)   // [mac] Stress test 2026-10-28 #8, #53: the readable width, one inset, small switches
                .hqGroupedPage()   // [desktoplook] the page follows the skin
                .listStyle(.insetGrouped)
            }
        }
        // The look's page is drawn by hand on the page colour; the iOS look is an ordinary grouped Settings page
        // (iOS's cards on the grouped page, which follows the skin like every other Settings page).
        .background(state.desktopLook ? Color.hqPage : Color.clear)
        // [compact] The body font is the look's page only: on the List it also made iOS's footers and headers body-sized.
        .task(id: openClawThemeSync.connectionID) { await openClawThemeSync.observe() }
    }

    /// Appearance › Look's note on Corners. [portal] As Portal the default is not one radius everywhere: it keeps the
    /// desktop app's own corners (`ThemeState.portalOwnShape`), and any other value is the look's scale again.
    static func cornersNote(_ state: ThemeState) -> String {
        let look = state.side == .openClaw ? String(localized: "OpenClaw Look") : String(localized: "Hermes Look")   // [openclaw-themes]
        let standard = ThemeState.defaultDesktopRadius
        guard state.isPortalDesktop else { return String(localized: "Corners sets the border radius across \(look) (\(standard) pt is the default).") }
        return String(localized: "Corners adjusts roundness (\(standard) pt uses the Hermes desktop app’s defaults).")
    }

    static func desktopChatsNote(_ state: ThemeState) -> String {
        let look = state.side == .openClaw ? String(localized: "OpenClaw Look") : String(localized: "Hermes Look")   // [openclaw-themes]
        // [portal] With Corners left alone, messages and the text box keep the desktop app's own two corners. Keyed
        // as the text box is drawn (`ThemeState.portalOwnCorners`, `appliedComposerCorners`): a corner picked here,
        // the desktop's own 6 pt included, rounds both alike until Reset.
        let own = String(localized: "the Hermes desktop app’s own \(ThemeState.portalSurfaceRadius) pt for messages and \(ThemeState.portalComposerRadius) pt for the text box")
        let follows = state.portalOwnCorners ? String(localized: "Uses \(own) unless changed here.")
            : state.portalOwnShape ? String(localized: "Set here to \(state.appliedDesktopCorners) pt for messages and the text box alike. Reset goes back to \(own).")
            : String(localized: "Follows \(look)’s Corners (\(state.desktopRadius) pt) unless changed here.")
        let base = String(localized: "How round your messages and the text box are. \(follows)")
        let flat = state.side == .openClaw ? String(localized: "OpenClaw is the Control UI’s flat box") : String(localized: "Hermes is the desktop app’s flat box")
        return ThemeState.textBoxIsFixed ? base
            : String(localized: "\(base) Liquid Glass is the \(DeviceWord.name)’s own text box, rounded to match; \(flat).")
    }

    /// [portal] What Chat Bubbles › Corners shows in the Hermes Look with its slider at `points`: the text box's corner
    /// in the preview, and whether Reset is offered. The same test the text box is drawn by
    /// (`ThemeState.appliedComposerCorners`): the desktop app's own 12 pt only while no corner is picked here. A stored
    /// pick that equals the desktop's own 6 pt (kept from before Portal, or synced from an older build) is still a
    /// pick: the text box is 6 pt in the chat and in the preview, and Reset is offered so it can be cleared. A drag
    /// that lands on 6 pt from another pick is let go as "nothing picked", so it previews the 12 pt it will draw.
    static func chatCorners(_ state: ThemeState, points: Int) -> (composer: Int, reset: Bool) {
        let standard = state.desktopCornersStandard
        let pickedAtStandard = state.portalOwnShape && state.cornersChosen && state.appliedDesktopCorners == standard
        let own = state.portalOwnShape && points == standard && !pickedAtStandard
        return (own ? ThemeState.portalComposerRadius : points, points != standard || pickedAtStandard)
    }

    /// [a11y] iOS Increase Contrast (the debug override too) turns High Contrast on: the switch shows it, and is held.
    private var increaseContrast: Bool { systemContrast == .increased || HQAccessibility.overrides.contrast }

    private func grid(_ state: ThemeState) -> some View {
        InkBotThemeGrid(state: state, identifierPrefix: "theme.skin.") { id in
            theme.pick(skin: id)
        }
    }

    private func gridFooter(_ state: ThemeState) -> some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            Text(Self.gridNote(state.side))
            if state.skin.hasOneLook {
                Text("\(state.skin.label) has one look, so Light and Dark draw the same.")
                    .accessibilityIdentifier("theme.oneLookNote")
            }
            if let note = ThemeContrast.skinGridNote(state, increaseContrast: increaseContrast) {
                Text(note).accessibilityIdentifier("theme.contrastNote")
            }
        }
    }
}

/// [glass-bubbles] [tinted-bubbles] [bubble-card] The four bubble style choices (`Solid | Glass | Tinted | Card`) and their names.
@MainActor enum BubbleStyles {
    /// Solid, Glass, Tinted and Card; the Mac has no glass (`GlassBubbles.offered`).
    static var offered: [BubbleStyle] { GlassBubbles.offered ? [.solid, .glass, .tinted, .card] : [.solid, .tinted] }
    /// A stored style as it draws here: Glass and Card are solid where they aren't offered.
    static func shown(_ stored: BubbleStyle) -> BubbleStyle { offered.contains(stored) ? stored : .solid }
}

extension BubbleStyle {
    var title: String {
        switch self {
        case .solid: String(localized: "Solid")
        case .glass: String(localized: "Glass")
        case .tinted: String(localized: "Tinted")
        case .card: String(localized: "Card Bubble")
        }
    }
}

/// [tinted-bubbles] The space a preview's chat background fills: a Tinted bubble shows its slice of the soft copy laid
/// over it (`TintedBubbles`).
struct ChatGround {
    static let space = "hq.chatGround"
    var size: CGSize
}

/// [tinted-bubbles] The Chat Background as a chat draws it (the picture filling the panel from its centre, Dim over it)
/// behind `content`, in a rounded panel; with no Chat Background, `content` alone.
struct ChatGroundPanel<Content: View>: View {
    @ViewBuilder var content: (ChatGround?) -> Content
    @Environment(\.colorScheme) private var scheme
    @State private var size = CGSize.zero
    @State private var ready = 0

    var body: some View {
        let _ = (Backdrop.chats.revision, Backdrop.app.revision, ready)
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        if let image = Backdrop.chats.drawn != nil ? Backdrop.chats.image(for: traits) : nil {
            content(size == .zero ? nil : ChatGround(size: size))
                .padding(.horizontal, dp(10))
                .padding(.vertical, dp(10))
                .frame(maxWidth: .infinity)
                .background {
                    ZStack {
                        Color.hqPage
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .clipped()
                        Color.hqPage.opacity(Double(Backdrop.chats.dim) / 100)
                    }
                    .accessibilityHidden(true)
                }
                .coordinateSpace(.named(ChatGround.space))
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .clipShape(.rect(cornerRadius: dp(12)))
                .onReceive(NotificationCenter.default.publisher(for: Backdrop.pictureReady)) { _ in ready &+= 1 }
        } else {
            content(nil)
                .onReceive(NotificationCenter.default.publisher(for: Backdrop.pictureReady)) { _ in ready &+= 1 }
        }
    }
}

/// A reply and your message with inline timestamps (and an honest Bot's Face preview chip when Bot's Face is active).
struct BubbleCornersPreview: View {
    var radius: CGFloat
    /// [glass-bubbles] [tinted-bubbles] Theme › Chat Bubbles › Style: drawn as the chat draws it (`GlassBubbles`,
    /// `TintedBubbles`), solid under Reduce Transparency.
    var style: BubbleStyle
    /// [tinted-bubbles] The chat background the preview stands on, in `ChatGround.space`; nil on a plain row.
    var ground: ChatGround?
    /// [plain-replies] Reply Bubbles off: the reply's words straight on the page, no bubble or tail.
    var plainReply = false
    /// When `MessageColour.botFace` is active, preview a real bot face's tint with an explanatory chip.
    var previewBotFace = false
    var compactSample = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    private static let sampleHead = Head.defaultHead(profile: "otto")

    /// Resolved user bubble & ink colors for the preview (showing Otto's real face color when `previewBotFace` is true).
    private var meColors: (uiFill: UIColor, fill: Color, uiInk: UIColor, ink: Color) {
        guard previewBotFace else {
            return (ChatPalette.meBubble, Color.hqMeBubble, ChatPalette.meText, Color.hqMeText)
        }
        var probe = Theme.shared.state
        probe.desktopLook = false
        probe.messageColour = Self.sampleHead.messageColour
        let resolved = ThemeResolver.resolve(probe)
        let uiFill = UIColor { @Sendable traits in resolved.tokens(dark: traits.userInterfaceStyle == .dark).meBubble.uiColor }
        let uiInk = UIColor { @Sendable traits in resolved.tokens(dark: traits.userInterfaceStyle == .dark).meText.uiColor }
        return (uiFill, Color(uiColor: uiFill), uiInk, Color(uiColor: uiInk))
    }

    var body: some View {
        VStack(spacing: ChatMetrics.turnGap) {
            if previewBotFace {
                HStack(spacing: dp(6)) {
                    HeadImage(head: Self.sampleHead, size: dp(18))
                    Text("Previewing Otto’s face color")
                        .font(Font.hq(.caption))
                        .foregroundStyle(Color.hqLabel2)
                }
                .padding(.horizontal, dp(10))
                .padding(.vertical, dp(4))
                .background(Color.hqFill3, in: Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
            }
            if compactSample {
                bubble(String(localized: "What’s on my list today?"), time: "09:41", mine: true)
                bubble(String(localized: "Two things. Let’s start with this morning."), time: "09:42", mine: false)
            } else {
                bubble(String(localized: "Your report is ready. It’s in Files, and I can send it to Ivy too."), time: String(localized: "2:45 PM"), mine: false)
                bubble(String(localized: "Thanks!"), time: String(localized: "2:46 PM"), mine: true)
            }
        }
        .padding(.vertical, dp(4))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func bubble(_ text: String, time: String, mine: Bool, joinsAbove: Bool = false, joinsBelow: Bool = false) -> some View {
        if plainReply && !mine {
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(text)
                    .font(Font.hq(.body))
                    .foregroundStyle(Color(uiColor: ChatPalette.replyText))
                Text(time)
                    .font(Font.hq(.caption2))
                    .foregroundStyle(Color.hqLabel2)
            }
            .padding(.vertical, ChatMetrics.bubblePadV)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            solidBubble(text, time: time, mine: mine, joinsAbove: joinsAbove, joinsBelow: joinsBelow)
        }
    }

    private func solidBubble(_ text: String, time: String, mine: Bool, joinsAbove: Bool, joinsBelow: Bool) -> some View {
        let glassy = style == .glass && GlassBubbles.offered && !reduceTransparency
        // [bubble-card] A reply on Soft Cards' surface, where a chat draws one.
        let cardy = style == .card && !mine && !Theme.isDesktop && ground != nil
        let outline = BubbleOutline(radius: radius, mine: mine, joinsAbove: joinsAbove, joinsBelow: joinsBelow, tail: false)
        let me = meColors
        let colour = mine ? me.fill : Color.hqBotBubble
        let ink = mine ? me.ink : Color(uiColor: ChatPalette.replyText)
        let timeInk = mine ? me.ink.opacity(0.8) : Color.hqLabel2
        let uiBubble = mine ? me.uiFill : ChatPalette.botBubble
        let uiInk = mine ? me.uiInk : ChatPalette.replyText
        let increased = contrast == .increased, overPicture = ground != nil
        let glassColour = Color(uiColor: UIColor { @Sendable traits in
            GlassBubbles.tint(uiBubble.resolvedColor(with: traits), mine: mine,
                              increaseContrast: increased,
                              ink: uiInk.resolvedColor(with: traits),
                              page: HQPalette.page.resolvedColor(with: traits), overPicture: overPicture)
        })
        let shift = ChatMetrics.timeShift(corner: radius)
        return Text("\(Text(text).font(Font.hq(.body)).foregroundStyle(ink))  \(Text(time).font(Font.hq(.caption2)).foregroundStyle(timeInk))")
            .padding(.leading, ChatMetrics.bubblePadH)
            .padding(.trailing, ChatMetrics.bubblePadH + shift)
            .padding(.vertical, ChatMetrics.bubblePadV)
            .background { if cardy { SoftCardBackground(bubbleRadius: radius) } else { tinted(mine: mine, uiBubble: uiBubble, in: outline) } }
            .hqChatBubble(glassy ? glassColour : nil, solid: cardy || tint(mine: mine, uiBubble: uiBubble) != nil ? .clear : colour, in: outline)
            // As wide as the chat lets each side go (`TextLayout.maxBubbleWidth`): a reply the row, yours a short column.
            .frame(maxWidth: mine ? ChatMetrics.userMaxWidth : ChatMetrics.replyMaxWidth, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

extension BubbleCornersPreview {
    /// [tinted-bubbles] The bubble's own copy of the picture, as a chat's bubble draws it (`BubbleShapeView`): nil
    /// unless Tinted is picked (or Card for your own message), Reduce Transparency is off and the preview stands on the chat background.
    private func tint(mine: Bool, uiBubble: UIColor) -> (image: CGImage, aspect: CGSize)? {
        guard style == .tinted || (style == .card && mine), !reduceTransparency, !Theme.isDesktop, ground != nil else { return nil }
        let traits = UITraitCollection { traits in
            traits.userInterfaceStyle = scheme == .dark ? .dark : .light
            traits.accessibilityContrast = contrast == .increased ? .high : .normal
        }
        guard let soft = TintedBubbles.soft(for: traits),
              let image = TintedBubbles.image(soft, picture: Backdrop.chats.picture(for: traits),
                                              bubble: uiBubble, mine: mine,
                                              increaseContrast: contrast == .increased, traits: traits) else { return nil }
        return (image, soft.aspect)
    }

    @ViewBuilder private func tinted(mine: Bool, uiBubble: UIColor, in outline: BubbleOutline) -> some View {
        if let ground, let tint = tint(mine: mine, uiBubble: uiBubble) {
            GeometryReader { proxy in
                let at = proxy.frame(in: .named(ChatGround.space))
                let fill = TintedBubbles.fillRect(tint.aspect, in: CGRect(origin: .zero, size: ground.size))
                // The whole picture, so the tail (outside the frame) shows its slice too.
                Image(decorative: tint.image, scale: 1)
                    .resizable()
                    .frame(width: fill.width, height: fill.height)
                    .offset(x: fill.minX - at.minX, y: fill.minY - at.minY)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .clipShape(outline)
        }
    }
}

nonisolated private struct BubbleOutline: Shape {
    var radius: CGFloat
    var mine: Bool
    var joinsAbove: Bool
    var joinsBelow: Bool
    var tail: Bool

    func path(in rect: CGRect) -> Path {
        let key = BubbleShape.Key(width: rect.width, height: rect.height, mine: mine, joinsAbove: joinsAbove, joinsBelow: joinsBelow, tail: tail)
        return Path(BubbleShape.path(key, radius: radius)).offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// The desktop's section label: 12 pt semibold capitals, tracked, in the secondary colour (phone-ui-desktop.css:96-104).
struct DesktopLabel: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Font.hqSystem(size: HQFont.legibleLiteral(12 * HQFont.dynamicRatio(nil)), weight: .semibold))
            .tracking(12 * 0.08)
            .foregroundStyle(Color.hqLabel2)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One group of the Desktop Look: rows on the page inside an outlined box (`DesktopRows.groupRadius`: 4 pt, [portal]
/// the desktop's 15 pt settings card in Portal), its note under it.
struct DesktopGroup<Content: View>: View {
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: dp(8)) {
            // [mac] Mac polish #94: the form's row inset and one-row height, as every other Settings page's boxes (this
            // one was 11 pt shorter, its words 6 pt further left), and the note under the words, not the box's edge.
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, DeviceWord.isMac ? MacInset.side : 14)
                .padding(.vertical, dp(12))
                .frame(maxWidth: .infinity, minHeight: DeviceWord.isMac ? MacForm.settingsRowHeight : nil, alignment: .leading)
                // [portal] A Portal card is its fill with no line round it, so it takes the card's fill, not the page's.
                .background(ThemeTable.portalDesktop ? Color.hqGroupedCard : Color.hqPage, in: RoundedRectangle(cornerRadius: DesktopRows.groupRadius))
                .overlay(RoundedRectangle(cornerRadius: DesktopRows.groupRadius).strokeBorder(Color.hqGroupStroke, lineWidth: HQShape.hairline))
            if let footer {
                Text(footer).font(Font.hqDetail).foregroundStyle(Color.hqDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DeviceWord.isMac ? MacInset.side : 0)
            }
        }
    }
}

// MARK: - Theme colors

/// Shared by Appearance and the standalone picker. The two swatches match OneDay's
/// AppearanceThemePackSection (e11e106). The full chat preview sits above the grid.
struct InkBotThemeGrid: View {
    let state: ThemeState
    let identifierPrefix: String
    let pick: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let minimum = dp(typeSize.isAccessibilitySize ? 120 : 82)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum))], spacing: dp(12)) {
            ForEach(SkinCatalog.offered(in: state)) { skin in
                option(skin)
            }
        }
        .padding(.vertical, dp(6))
    }

    private func option(_ skin: Skin) -> some View {
        let selected = state.skinID == skin.id
        let title = NSLocalizedString(skin.label, comment: "Theme name")
        let colors = skin.seeds(dark: scheme == .dark)
        let bubble = colors.userBubble ?? colors.secondary
        // The miniature uses half the chat bubble radius for both its inset and corners.
        let inset = dp(HQRadius.bubble / 2)
        let shape = RoundedRectangle(cornerRadius: inset, style: .continuous)
        let bubbleHeight = HQSpace.s10
        return Button {
            guard !selected, state.side == Theme.shared.state.side else { return }
            Haptics.play(.selection)
            pick(skin.id)
        } label: {
            VStack(alignment: .leading, spacing: dp(6)) {
                VStack(spacing: dp(bubbleHeight / 2)) {
                    Capsule().fill(Color(uiColor: bubble.uiColor))
                        .frame(width: dp(34), height: dp(bubbleHeight))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Capsule().fill(Color(uiColor: colors.primary.uiColor))
                        .frame(width: dp(25), height: dp(7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(inset)
                .background(Color(uiColor: colors.background.uiColor), in: shape)
                .overlay {
                    shape.strokeBorder(selected ? Color.hqTint : Color(uiColor: .separator),
                                       lineWidth: selected ? 2 : 0.5)
                }
                HStack(spacing: dp(InkBotSpacing.fieldGap / 2)) {
                    Text(title)
                        .font(Font.hq(.footnote, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color.hqLabel)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(Font.hq(.caption, weight: .bold))
                            .foregroundStyle(Color.hqTint)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifierPrefix + skin.id)
    }
}
