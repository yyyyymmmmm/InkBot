// Where a chat came from, drawn: the platform's mark on a soft tint of its colour (the desktop's `PlatformAvatar`),
// and the Sessions list's Other Apps row (`OtherAppsRowView`). The page it opens is `OtherAppsViewController`.

import SwiftUI

/// A platform's mark: its brand glyph (or symbol, or letter) in its colour on a 15% tint, corners like the desktop's.
struct PlatformMark: View {
    var source: String
    var size: CGFloat = 16
    @Environment(\.colorScheme) private var scheme

    private var color: Color {
        let value = ChatSource.mark(source).color
        // Matrix's mark is black: it reads as the label colour instead (white in dark mode).
        if value == 0x000000 { return Color.inkBotLabel }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(color.opacity(scheme == .dark ? 0.22 : 0.14))
            .frame(width: size, height: size)
            .overlay { glyph.foregroundStyle(color) }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch ChatSource.mark(source).mark {
        case .brand(let name):
            Image("Platforms/" + name).renderingMode(.template).resizable().scaledToFit().frame(width: size * 0.62, height: size * 0.62)
        case .symbol(let name):
            Image(systemName: name).resizable().scaledToFit().fontWeight(.semibold).frame(width: size * 0.58, height: size * 0.58)
        case .letter(let letter):
            Text(letter).font(.system(size: size * 0.6, weight: .bold, design: .rounded))   // a11y-font-ok: letter mark sized to its square icon
        }
    }
}

/// The Sessions list's Other Apps row: the platforms' marks overlapping, "Other Apps", which platforms, and when the
/// newest of their chats was. It opens the Other Apps page (`OtherAppsViewController`). It is drawn as the chat rows
/// around it are in each look (the face's size, the fonts, the row's height), and wears their orange needs-you dot
/// while one of its chats waits on the user.
struct OtherAppsRowView: View {
    var platforms: [String]
    var total: Int
    var time: String
    var waiting = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private var large: Bool { typeSize.isAccessibilitySize }
    /// [desktoplook2] Keep the desktop look independent of the phone row style.
    private var desk: Bool { Theme.isDesktop && !large }
    private var face: CGFloat { desk ? DesktopRows.face : InkBotListStyle.avatar }

    private var names: String {
        let labels = platforms.map(ChatSource.folderLabel)
        return labels.count <= 3 ? labels.joined(separator: ", ") : labels.prefix(3).joined(separator: ", ") + String(localized: " and \(labels.count - 3) more")
    }

    private var count: String { total == 1 ? "1 chat" : "\(total) chats" }

    var body: some View {
        let compact = InkBotListStyle.compact && !large
        let stamp = Text(time)
            .font(Font.inkBot(desk ? .caption2 : .footnote))
            .foregroundStyle(Color.inkBotLabel2)
            .monospacedDigit()
            .fixedSize()
        HStack(alignment: large ? .top : .center, spacing: desk ? DesktopRows.gap : InkBotListStyle.gap) {
            marks.frame(width: desk ? DesktopRows.face : InkBotListStyle.slot)
            VStack(alignment: .leading, spacing: desk ? 1 : InkBotListStyle.textGap) {
                HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                    Text("Other Apps")
                        // [mac-polish-1209] Mac Desktop Look: regular, medium while a chat waits for input; the iPhone keeps semibold.
                        .font(desk ? Font.inkBot(DesktopRows.titleStyle, weight: DeviceWord.isMac ? (waiting ? .medium : .regular) : .semibold)
                                   : Font.inkBot(compact ? .subheadline : .body, weight: waiting ? .semibold : .medium))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(large ? 3 : 1)
                    Spacer(minLength: 4)
                    if !large { stamp }
                }
                secondLine
                    .font(Font.inkBot(desk ? DesktopRows.previewStyle : compact ? .footnote : .subheadline))
                    .lineLimit(large ? 3 : 1)
                if large, !time.isEmpty { stamp }
            }
            SettingsChevron()
                .frame(width: dp(24))
        }
        .inkBotColumn(fallback: ProjectCard.gutter)
        .padding(.vertical, desk ? 0 : InkBotListStyle.verticalInset)
        .frame(minHeight: desk ? DesktopRows.height : InkBotListStyle.minimumHeight)
        .frame(height: desk ? DesktopRows.height : nil)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Other Apps. \(names). \(count). \(waiting ? "Needs your input. " : "")\(time)")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var secondLine: some View {
        if waiting {
            Text("\(Text("Needs Your Input").foregroundStyle(Color.inkBotOrange))\(Text(" · \(names) · \(count)").foregroundStyle(Color.inkBotLabel2))")
        } else {
            Text("\(names) · \(count)").foregroundStyle(Color.inkBotLabel2)
        }
    }

    /// Up to four marks, stacked in the face's square, each ringed in the page colour where they overlap.
    private var marks: some View {
        let shown = Array(platforms.prefix(4))
        let scale = face / 40
        return ZStack {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, platform in
                PlatformMark(source: platform, size: shown.count == 1 ? face : 22 * scale)
                    .background(RoundedRectangle(cornerRadius: 6 * scale, style: .continuous).fill(Color.inkBotPage).padding(-2))
                    .offset(Self.offset(index, of: shown.count, scale: scale))
            }
        }
        .frame(width: face, height: face)
        .overlay(alignment: .topTrailing) {
            if waiting {
                // The chat rows' needs-you badge (`SessionRowView.face`).
                Circle().fill(Color.inkBotOrange)
                    .frame(width: desk ? dp(10) : dp(17), height: desk ? dp(10) : dp(17))
                    .background(Circle().fill(Color.inkBotPage).padding(-dp(2)))
                    .offset(x: dp(3), y: -3)
            }
        }
    }

    /// Two marks on a diagonal; three in a triangle; four in a square.
    private static func offset(_ index: Int, of count: Int, scale: CGFloat) -> CGSize {
        let base: CGSize
        switch count {
        case 2: base = index == 0 ? CGSize(width: -dp(7), height: -dp(7)) : CGSize(width: dp(7), height: dp(7))
        case 3: base = [CGSize(width: 0, height: -dp(8)), CGSize(width: -dp(9), height: dp(8)), CGSize(width: dp(9), height: dp(8))][index]
        case 4: base = [CGSize(width: -dp(9), height: -dp(9)), CGSize(width: dp(9), height: -dp(9)), CGSize(width: -dp(9), height: dp(9)), CGSize(width: dp(9), height: dp(9))][index]
        default: base = .zero
        }
        return CGSize(width: base.width * scale, height: base.height * scale)
    }
}
