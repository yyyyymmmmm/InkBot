// [design-study step 2] Owner 2026-12-05 (Grok Bot design study): one section header. Bots, Sessions, Jobs, Tasks,
// Tasks' Overview, Favorites, the chat's menus and More each drew their own: Subheadline or Footnote, label 2 or 3,
// capitals always in some (Tasks' Overview, Favorites) and only in the Desktop Look in others. Here is the one header:
//
//   Native look   the name as typed (mixed case), Subheadline semibold, label 2; a count after it in the count ink.
//   Desktop Look  the desktop's label: tracked capitals, semibold, label 2 ("WORK · 4").
//
// SwiftUI: `InkBotSectionTitle` (the words alone, for a header that draws its own row, as Bots' fold caret does) and
// `InkBotSectionHeader` (the words with an optional leading mark and trailing control, padded as a list's header).
// UIKit: `InkBotSectionHeader.content(_:)` (a list header's content configuration) and `InkBotSectionHeaderView`.

import SwiftUI
import UIKit

/// The header's words: its name and an optional count, in the one style for the look in use.
struct InkBotSectionTitle: View {
    var title: String
    var count: Int? = nil
    /// Words after the name, softer than it ("Tomorrow  Fri, Nov 13").
    var detail: String? = nil
    /// Lines at ordinary sizes. At accessibility sizes let the whole heading wrap.
    var lines: Int? = 1
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, count: Int? = nil, detail: String? = nil, lines: Int? = 1) {
        self.title = title
        self.count = count
        self.detail = detail
        self.lines = lines
    }

    var body: some View {
        let _ = Theme.touch()
        let limit = typeSize.isAccessibilitySize ? nil : lines
        let rest = [detail, count.map { "\($0)" }].compactMap { $0 }
        Group {
            if Theme.isDesktop {
                Text(([title] + rest).joined(separator: " · "))
                    .monospacedDigit()
                    .inkBotDesktopLabel()
            } else if !rest.isEmpty {
                let after = Text(rest.joined(separator: "  ")).font(InkBotSectionHeaderStyle.countFont).monospacedDigit()
                    .foregroundStyle(Color.inkBotHeadCount(contrast))   // [Mac AAA 2026-11-16] one count ink (L17)
                Text("\(Text(title).font(InkBotSectionHeaderStyle.titleFont))\(detail == nil ? " " : "  ")\(after)")
                    .foregroundStyle(Color.inkBotLabel2)
            } else {
                Text(title).font(InkBotSectionHeaderStyle.titleFont).foregroundStyle(Color.inkBotLabel2)
            }
        }
        .lineLimit(limit)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A list's section header: an optional mark before the name (a spinner, a warning, a face), the name and count, and
/// an optional control at the trailing edge (Hide, + New List, a caret). One font, colour and padding everywhere.
struct InkBotSectionHeader<Leading: View, Trailing: View>: View {
    var title: String
    var count: Int? = nil
    /// The side inset; a header on a soft card passes the card's.
    var inset: CGFloat
    /// The room above the name (a header that follows a card passes less).
    var top: CGFloat
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, count: Int? = nil, inset: CGFloat = ListGutter.side,
         top: CGFloat = InkBotSectionHeaderStyle.top,
         @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.count = count
        self.inset = inset
        self.top = top
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: dp(InkBotSpace.s6)) {
            leading()
            InkBotSectionTitle(title, count: count)
            Spacer(minLength: dp(InkBotSpace.s8))
            trailing()
        }
        .modifier(SectionSideInset(inset: inset))
        .padding(.top, top)
        .padding(.bottom, InkBotSectionHeaderStyle.bottom)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SectionSideInset: ViewModifier {
    let inset: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        if inset == ListGutter.side {
            content.inkBotColumn(fallback: inset)
        } else {
            content.padding(.horizontal, inset)
        }
    }
}

extension InkBotSectionHeader where Leading == EmptyView, Trailing == EmptyView {
    init(_ title: String, count: Int? = nil, inset: CGFloat = ListGutter.side, top: CGFloat = InkBotSectionHeaderStyle.top) {
        self.init(title, count: count, inset: inset, top: top, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

extension InkBotSectionHeader where Leading == EmptyView {
    init(_ title: String, count: Int? = nil, inset: CGFloat = ListGutter.side, top: CGFloat = InkBotSectionHeaderStyle.top,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(title, count: count, inset: inset, top: top, leading: { EmptyView() }, trailing: trailing)
    }
}

@MainActor
enum InkBotSectionHeaderStyle {
    /// The room above a header's name, and under it.
    static var top: CGFloat { dp(InkBotSpacing.sectionGap) }
    static var bottom: CGFloat { dp(InkBotSpace.s6) }
    /// The Native look's name: Subheadline semibold (the Mac's section header token there).
    static var titleFont: Font { DeviceWord.isMac ? MacType.sectionHeaderFont : Font.inkBot(.subheadline, weight: .semibold) }
    static var countFont: Font { Font.inkBot(.subheadline) }

    // MARK: UIKit

    /// The Native look's name in UIKit: Subheadline semibold (the Mac's section header token there).
    static var uiFont: UIFont { DeviceWord.isMac ? MacType.sectionHeader : InkBotFont.preferred(.subheadline).pagesWeight(.semibold) }

    /// A list header's content in the one style: the name as typed in Subheadline semibold label 2, or the Desktop
    /// Look's tracked capitals.
    static func content(_ text: String?, base: UIListContentConfiguration = .header()) -> UIListContentConfiguration {
        var content = base
        content.text = text
        content.textProperties.font = uiFont
        content.textProperties.color = InkBotPalette.label2
        content.textProperties.transform = .none
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.textProperties.numberOfLines = UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        if Theme.isDesktop, let text {   // [desktoplook2] the desktop's label
            content.attributedText = NSAttributedString(string: DesktopLayout.labelText(text), attributes: DesktopLayout.labelAttributes())
        }
        return content
    }
}

/// A table's section header in the one style (`InkBotSectionHeaderStyle.content`).
class InkBotSectionHeaderView: UITableViewHeaderFooterView {
    func configure(_ title: String) {
        contentConfiguration = InkBotSectionHeaderStyle.content(title)
        accessibilityTraits = .header
    }
}
