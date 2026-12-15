// A skin's own paint for the iOS look and its own code colours, where the general rule (the desktop's chrome mix for
// the page, cards a step of ink, iOS's greys, your message the solid accent, GitHub's code colours) doesn't draw the
// theme as the theme draws itself. Rosé Pine: the owner's mockup of 2026-11-02 (the page its base, replies on its
// surface inside a faint line, your message a soft iris box with the theme's own text, tables with only their header
// row shaded, Rosé Pine code colours). Paper (owner 2026-11-16): Claude's ivory page exactly, not pulled toward grey,
// warm greys in place of iOS's cool ones, replies on the page with no bubble and your message a soft paper box, as
// Claude draws them.

import Foundation

/// One mode of a skin's own iOS look. Colours from the theme's own palette; nothing here is mixed at run time.
nonisolated struct SkinOwnLook: Sendable, Hashable {
    /// The chat's page and every page's background (instead of `ThemeResolver.chrome`).
    var page: RGBA
    /// Replies, cards, sheets' cards and the composer's box.
    var card: RGBA
    /// A row while pressed.
    var pressed: RGBA
    /// Your message's box; its words are the theme's text.
    var meBubble: RGBA
    /// A code card, opaque, in a reply.
    var codeFill: RGBA
    /// The grey of iOS's fills (120,120,128), separators and search fields, in the theme's own hue. Its alpha is
    /// ignored: the fills keep iOS's own shares.
    var grey: RGBA
    var fillAlphas: [Double]
    var separator: RGBA
    /// The faint line round a reply's bubble, as round its code and tables (owner 2026-11-02: "the chat bubbles have
    /// like a little faint line around them").
    var replyEdge: RGBA
    /// A table's header row; its other rows are the bubble's own colour.
    var tableHead: RGBA
    /// How much of the reply's colour lies over glass (replies otherwise take 55 %, which lifted Main's surface a step
    /// toward grey).
    var replyGlassTint: Double
    /// Secondary and tertiary words.
    var subtle: RGBA
    var muted: RGBA
    /// A reply's bubble, where it isn't `card`: Paper's replies lie on the page itself, as Claude's do.
    var reply: RGBA? = nil
    /// Explicit grouped canvas background behind grouped cards when the seed sidebar equals the page (e.g. Everforest).
    var grouped: RGBA? = nil
    /// Explicit text color on `meBubble` (nil uses the theme's `label`, as Paper and Rosé Pine do).
    var meText: RGBA? = nil
    /// [paper-icons] The tile behind a Settings or More row's glyph, the glyph in the theme's own text, instead of iOS's
    /// coloured tiles with white glyphs (owner 2026-11-16, Paper "needs a lot of work"). nil: iOS's tiles.
    var iconTile: RGBA? = nil
    /// True for skins that draw bare monochrome glyphs without a tile (Paper); false draws harmonized `iconTile` pills.
    var plainIcons = false
    /// [paper-pills] Pills and chips on pages (Sessions' bots, Tasks' views, Kanban's statuses, New Job's
    /// picks) are drawn flat in this skin: unpicked on the card with a hairline, picked in the solid accent with its own
    /// ink, the same on every page. Otherwise iOS's Liquid Glass.
    var flatPills = false
    /// [Mac AAA 2026-11-16] What the Mac's chosen row is tinted with (`ThemeTokens.chosenRow`, drawn see-through by
    /// `MacSelection.accent`), where the skin's accent would shout: Paper's accent is its ink, so in dark the chosen row
    /// (sidebar, Settings' column, every list) was a light grey slab. nil: the accent, as every other skin.
    var chosenRow: RGBA? = nil

    nonisolated struct Pair: Sendable, Hashable {
        var light: SkinOwnLook
        var dark: SkinOwnLook
        func pick(_ dark: Bool) -> SkinOwnLook { dark ? self.dark : light }
    }
}

/// A skin's code colours by highlighter kind (`SyntaxPalette`), before they are made readable on the code card.
nonisolated struct SyntaxColours: Sendable, Hashable {
    var comment: RGBA
    var keyword: RGBA
    var string: RGBA
    var constant: RGBA
    var entity: RGBA
    var function: RGBA
    var tag: RGBA
    var invalid: RGBA

    func map(_ change: (RGBA) -> RGBA) -> SyntaxColours {
        SyntaxColours(comment: change(comment), keyword: change(keyword), string: change(string), constant: change(constant),
                      entity: change(entity), function: change(function), tag: change(tag), invalid: change(invalid))
    }

    nonisolated struct Pair: Sendable, Hashable {
        var light: SyntaxColours
        var dark: SyntaxColours
        func pick(_ dark: Bool) -> SyntaxColours { dark ? self.dark : light }
    }
}
