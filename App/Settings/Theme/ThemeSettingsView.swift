// Standalone appearance controls used by the debug gallery and shared wallpaper previews.

import SwiftUI
import UIKit

final class ThemeSettingsController: UIHostingController<InkBotScaledRoot<ThemeSettingsView>> {
    init(services: (any AppServices)?) {
        super.init(rootView: InkBotScaledRoot(ThemeSettingsView()))
        title = AppearancePage.title
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "settings.theme"
        view.backgroundColor = InkBotPalette.paneGroupedPage
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct ThemeSettingsView: View {
    var body: some View {
        List {
            AppearanceModeSection().inkBotMacSettingsRowInsets()
        }
        .inkBotGroupedPage()
        .inkBotSettingsList()
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("InkBotDebugFlipLook"))) { _ in
            Theme.shared.setDesktopLook(!Theme.shared.state.desktopLook)
        }
        #endif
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

/// A reply and outgoing message for the wallpaper preview.
struct BubbleCornersPreview: View {
    var radius: CGFloat
    /// [glass-bubbles] [tinted-bubbles] Theme › Chat Bubbles › Style: drawn as the chat draws it (`GlassBubbles`,
    /// `TintedBubbles`), solid under Reduce Transparency.
    var style: BubbleStyle
    /// [tinted-bubbles] The chat background the preview stands on, in `ChatGround.space`; nil on a plain row.
    var ground: ChatGround?
    /// [plain-replies] Reply Bubbles off: the reply's words straight on the page, no bubble or tail.
    var plainReply = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: ChatMetrics.turnGap) {
            bubble(String(localized: "Your report is ready. It’s in Files, and I can send it to Ivy too."), time: String(localized: "2:45 PM"), mine: false)
            bubble(String(localized: "Thanks!"), time: String(localized: "2:46 PM"), mine: true)
        }
        .padding(.vertical, dp(4))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func bubble(_ text: String, time: String, mine: Bool, joinsAbove: Bool = false, joinsBelow: Bool = false) -> some View {
        if plainReply && !mine {
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(text)
                    .font(Font.inkBot(.body))
                    .foregroundStyle(Color(uiColor: ChatPalette.replyText))
                Text(time)
                    .font(Font.inkBot(.caption2))
                    .foregroundStyle(Color.inkBotLabel2)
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
        let colour = mine ? Color.inkBotMeBubble : Color.inkBotBotBubble
        let ink = mine ? Color.inkBotMeText : Color(uiColor: ChatPalette.replyText)
        let timeInk = mine ? Color.inkBotMeText.opacity(0.8) : Color.inkBotLabel2
        let uiBubble = mine ? ChatPalette.meBubble : ChatPalette.botBubble
        let uiInk = mine ? ChatPalette.meText : ChatPalette.replyText
        let increased = contrast == .increased, overPicture = ground != nil
        let glassColour = Color(uiColor: UIColor { @Sendable traits in
            GlassBubbles.tint(uiBubble.resolvedColor(with: traits), mine: mine,
                              increaseContrast: increased,
                              ink: uiInk.resolvedColor(with: traits),
                              page: InkBotPalette.page.resolvedColor(with: traits), overPicture: overPicture)
        })
        let shift = ChatMetrics.timeShift(corner: radius)
        return Text("\(Text(text).font(Font.inkBot(.body)).foregroundStyle(ink))  \(Text(time).font(Font.inkBot(.caption2)).foregroundStyle(timeInk))")
            .padding(.leading, ChatMetrics.bubblePadH)
            .padding(.trailing, ChatMetrics.bubblePadH + shift)
            .padding(.vertical, ChatMetrics.bubblePadV)
            .background { if cardy { SoftCardBackground(bubbleRadius: radius) } else { tinted(mine: mine, uiBubble: uiBubble, in: outline) } }
            .inkBotChatBubble(glassy ? glassColour : nil, solid: cardy || tint(mine: mine, uiBubble: uiBubble) != nil ? .clear : colour, in: outline)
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
            .font(Font.inkBotSystem(size: InkBotFont.legibleLiteral(12 * InkBotFont.dynamicRatio(nil)), weight: .semibold))
            .tracking(12 * 0.08)
            .foregroundStyle(Color.inkBotLabel2)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One group of the Desktop Look: rows on the page inside an outlined box (`DesktopRows.groupRadius`: 4 pt),
/// its note under it.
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
                .background(Color.inkBotPage, in: RoundedRectangle(cornerRadius: DesktopRows.groupRadius))
                .overlay(RoundedRectangle(cornerRadius: DesktopRows.groupRadius).strokeBorder(Color.inkBotGroupStroke, lineWidth: InkBotShape.hairline))
            if let footer {
                Text(footer).font(Font.inkBotDetail).foregroundStyle(Color.inkBotDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DeviceWord.isMac ? MacInset.side : 0)
            }
        }
    }
}
