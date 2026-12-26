// [density] Theme › Density in the iOS look: the Bots and Sessions pages' faces and rows at Standard or Compact, both
// × UI Scale (a tester 2026-11-08, who used the Desktop Look at 90 % to fit more; owner: "UI scaling everywhere that
// makes sense"). The Desktop Look keeps its own rows (`DesktopRows`), already compact.

import UIKit

enum Density {
    /// Compact, in the iOS look.
    static var compact: Bool { ThemeTable.current.state.compact }

    /// An iOS-look length at the density in use, × UI Scale. Gutters stay as they are: they line the rows up with the
    /// bars and headers, which don't change.
    static func ios(_ standard: CGFloat, _ compact: CGFloat) -> CGFloat { InkBotFont.scaled(Self.compact ? compact : standard) }
}

/// Shared metrics for two-line phone rows. These are minimums, not clipping
/// bounds. Accessibility categories always get the roomier layout.
@MainActor enum InkBotListStyle {
    static func usesCompactRows(requested: Bool, category: UIContentSizeCategory) -> Bool {
        requested && !category.isAccessibilityCategory
    }

    static var compact: Bool {
        usesCompactRows(requested: Density.compact, category: UIApplication.shared.preferredContentSizeCategory)
    }
    static var avatar: CGFloat { compact ? 30 : 36 }
    static var slot: CGFloat { compact ? 36 : 40 }
    static var gap: CGFloat { compact ? InkBotSpace.s8 : InkBotSpace.s10 }
    static var minimumHeight: CGFloat { compact ? 56 : InkBotSpacing.rowHeight }
    static var verticalInset: CGFloat { compact ? InkBotSpace.s6 : InkBotSpace.s8 }
    static var textGap: CGFloat { compact ? InkBotSpace.s2 : InkBotSpacing.titleGap }
}
