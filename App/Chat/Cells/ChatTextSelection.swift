import UIKit

// [mac] Mac audit 2026-11-02 #11 (docs/mac.md, "Selecting part of a message"): on the Mac, press and drag across a
// message's text to select part of it, ⌘C or right-click › Copy Selection copies the plain words, ⌘A selects the whole message,
// and a click anywhere else puts the selection away. The text is drawn by the app (`TextKitLayout` pieces), not a text
// view, so the selection is the app's own: `MessageSelection` (App/Chat/Render/MessageSelection.swift) holds two spots in the
// message's pieces, the surfaces (a bubble's `BlockView`s, a folded reply's `TextDrawView`) draw them, and this file
// turns the mouse into spots.
//
// Rebuilt on today's renderer from F18 (fix/n20-macselect, shipped in Mac build 400, never merged); the stress test's
// simpler drag (2026-10-28 #3, `ChatBubbleCell`) lost the selection whenever a piece was redrawn, copied the drawing's
// own marks (word joiners, a code span's padding), and fought the chat's scroll for the drag.
//
// What it leaves alone: a trackpad or wheel scroll (no touches; the chat scrolls as before), a drag that starts off the
// text (scrolls), a drag in a code card or table that scrolls sideways (scrolls it), a click (links, one-click copy of
// code), the right-click menus (the message's own, with Copy for the selection first) and dragging the selection out.
// The keyboard rule: the selection never takes the keyboard from a text field (the composer). With the composer
// focused, ⌘C comes up its responder chain to the chat (`ChatViewController.copy`); with nothing holding the keyboard,
// the message's cell takes it so ⌘C and ⌘A reach it.
//
// DECISION (F18, 2026-10-26, kept): the Mac only. On the iPad a pointer's press reaches the app as a finger's (the app
// doesn't set `UIApplicationSupportsIndirectInputEvents`), so a drag on a bubble couldn't be told from a scroll.

#if targetEnvironment(macCatalyst)

/// A view that draws selectable text in pieces: a bubble's block, or a folded reply's words.
@MainActor
protocol TextSelectionSurface: UIView {
    /// The laid-out pieces, in reading order (frames in the surface's own content).
    var selectionPieces: [TextPiece] { get }
    /// Where the text is drawn, in the surface's coordinates (null without text).
    var selectionTextBounds: CGRect { get }
    var selectedTextRects: [CGRect] { get }
    /// The caret spot nearest a point in the surface's coordinates.
    func selectionSpot(at point: CGPoint) -> (piece: Int, offset: Int)?
    /// Draws each piece's selected range (by piece index); empty clears it.
    func showSelection(_ marks: [Int: NSRange], color: UIColor)
    func isOnSelection(_ point: CGPoint) -> Bool
}

extension BlockView: TextSelectionSurface {
    var selectionPieces: [TextPiece] { pieceTexts }
}

/// A folded reply's opened words: one piece, the whole view.
extension TextDrawView: TextSelectionSurface {
    var selectionPieces: [TextPiece] {
        guard !isHidden, let textKit, textKit.text.length > 0 else { return [] }
        return [TextPiece(text: textKit.text, frame: bounds)]
    }

    var selectionTextBounds: CGRect { selectionPieces.isEmpty ? .null : bounds }
    var selectedTextRects: [CGRect] {
        guard let textKit, let selection else { return [] }
        return textKit.rects(for: selection)
    }

    func selectionSpot(at point: CGPoint) -> (piece: Int, offset: Int)? {
        guard let textKit else { return nil }
        return (0, textKit.insertionIndex(at: point))
    }

    func showSelection(_ marks: [Int: NSRange], color: UIColor) {
        selectionColor = color
        selection = marks[0]
    }

    func isOnSelection(_ point: CGPoint) -> Bool {
        guard let textKit, let selection else { return false }
        return textKit.rects(for: selection).contains { $0.insetBy(dx: -dp(2), dy: -dp(2)).contains(point) }
    }
}

/// One message's selection: the drag on its host view (the bubble, a folded reply's card), the spots, Copy and Select
/// All. One message at a time has one: a new press elsewhere puts the old one away.
@MainActor
final class ChatTextSelector: NSObject, UIGestureRecognizerDelegate {
    /// The message whose selection (or click, for ⌘A) is current.
    private(set) static weak var active: ChatTextSelector?

    private weak var host: UIView?
    /// The cell: it takes the keyboard so ⌘C and ⌘A reach it.
    private weak var owner: UIResponder?
    private let surfaces: () -> [any TextSelectionSurface]
    private let color: () -> UIColor
    /// Whether a press may start a selection (a code card or table that scrolls sideways keeps its drag).
    var canReceive: (UITouch) -> Bool = { _ in true }
    let pan = UIPanGestureRecognizer()
    /// [macpass 2026-11-14] FEEL-LIST #19: a double-click on a word selects it, as in every Mac text view.
    let doubleClick = UITapGestureRecognizer()
    /// [rest-hands 2026-11-17] A triple-click selects the paragraph, as in every Mac text view (the third click used to
    /// put the double-click's word away).
    let tripleClick = UITapGestureRecognizer()
    /// [rest-hands 2026-11-17] Where the button went down (host coordinates). The pan's translation only counts from
    /// where it began, after the pointer had already moved a few points, so a drag-select started two letters late.
    private var downPoint: CGPoint?
    private(set) var selection: MessageSelection?
    private var clearing = false

    init(host: UIView, owner: UIResponder, surfaces: @escaping () -> [any TextSelectionSurface], color: @escaping () -> UIColor) {
        self.host = host
        self.owner = owner
        self.surfaces = surfaces
        self.color = color
        super.init()
        pan.addTarget(self, action: #selector(dragged(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        host.addGestureRecognizer(pan)
        doubleClick.numberOfTapsRequired = 2
        doubleClick.cancelsTouchesInView = false
        doubleClick.addTarget(self, action: #selector(doubleClicked(_:)))
        doubleClick.delegate = self
        host.addGestureRecognizer(doubleClick)
        tripleClick.numberOfTapsRequired = 3
        tripleClick.cancelsTouchesInView = false
        tripleClick.addTarget(self, action: #selector(tripleClicked(_:)))
        tripleClick.delegate = self
        host.addGestureRecognizer(tripleClick)
    }

    var hasSelection: Bool { selection.map { !$0.isEmpty } ?? false }
    var isActive: Bool { Self.active === self }

    /// [Mac UI check 2026-11-13] V21: a click into the message box puts a bubble's selection away, as a click anywhere
    /// else does; two highlighted selections read as two places ⌘C could copy from. The keyboard stays where it is.
    static func putAwayActive() {
        guard let active, active.hasSelection else { return }
        active.clear(resign: false)
    }

    static func selectedText(in root: UIView?) -> String? {
        guard let root, let active, let host = active.host, host.isDescendant(of: root) else { return nil }
        return active.selectedText
    }

    /// The selection's words as plain text (nil when nothing is selected).
    var selectedText: String? {
        guard let selection, hasSelection else { return nil }
        let text = SelectionText.plain(selection, blocks: surfaces().map(\.selectionPieces))
        return text.isEmpty ? nil : text
    }

    // MARK: The drag

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let takes = canReceive(touch)
        if gestureRecognizer === pan { downPoint = takes ? host.map { touch.location(in: $0) } : nil }
        return takes
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === doubleClick, let host { return hit(doubleClick.location(in: host)) != nil }
        if gestureRecognizer === tripleClick, let host { return hit(tripleClick.location(in: host)) != nil }
        return startsSelection(at: pressPoint())
    }

    /// The double-click never takes the message's own click (links, one-click copy, a table's page, ⌘A's focus).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === doubleClick || gestureRecognizer === tripleClick
    }

    @objc private func doubleClicked(_ gr: UITapGestureRecognizer) {
        guard gr.state == .ended, let host else { return }
        let point = gr.location(in: host)
        // After the second click's own handling (which puts any selection away), not before it.
        DispatchQueue.main.async { [weak self] in self?.selectWord(at: point) }
    }

    @objc private func tripleClicked(_ gr: UITapGestureRecognizer) {
        guard gr.state == .ended, let host else { return }
        let point = gr.location(in: host)
        // After the third click's own handling (which puts the double-click's word away).
        DispatchQueue.main.async { [weak self] in self?.selectParagraph(at: point) }
    }

    /// Where the press was, before the pointer moved far enough to make a drag (host coordinates).
    private func pressPoint() -> CGPoint {
        guard let host else { return .zero }
        if let downPoint { return downPoint }
        let now = pan.location(in: host), moved = pan.translation(in: host)
        return CGPoint(x: now.x - moved.x, y: now.y - moved.y)
    }

    /// A press here (host coordinates) selects: it is on the text, and not on the selection (that drags it out).
    func startsSelection(at point: CGPoint) -> Bool {
        !isOnSelection(point) && hit(point) != nil
    }

    /// The chat's own scroll asks before it takes a drag: a press on a message's text (selected or not) is the
    /// selection's or the drag-out's, not a scroll.
    func claimsPress(at point: CGPoint) -> Bool {
        isOnSelection(point) || hit(point) != nil
    }

    @objc private func dragged(_ gr: UIPanGestureRecognizer) {
        guard let host else { return }
        switch gr.state {
        case .began:
            guard begin(at: pressPoint()) else { return }
            move(to: gr.location(in: host))
        case .changed:
            move(to: gr.location(in: host))
        case .ended:
            move(to: gr.location(in: host))
            end()
        default:
            clear()
        }
    }

    // MARK: Selecting (host coordinates; the drag and MacShots come through here)

    /// A press on the text: the selection starts there, empty. Returns whether it was on text.
    @discardableResult
    func begin(at point: CGPoint) -> Bool {
        guard let spot = hit(point) else { return false }
        becomeActive()
        selection = MessageSelection(anchor: spot, focus: spot)
        apply()
        return true
    }

    /// The drag is here: the selection runs from where it began to the nearest spot in the message.
    func move(to point: CGPoint) {
        guard let host, let current = selection else { return }
        let all = surfaces()
        let candidates = all.indices.filter { !all[$0].selectionPieces.isEmpty }
        let frames = candidates.map { all[$0].convert(all[$0].bounds, to: host) }
        guard let k = SelectionGeometry.nearest(point, in: frames) else { return }
        let surface = all[candidates[k]]
        guard let spot = surface.selectionSpot(at: host.convert(point, to: surface)) else { return }
        let next = current.extended(to: TextSpot(block: candidates[k], piece: spot.piece, offset: spot.offset))
        guard next != current else { return }
        selection = next
        apply()
    }

    /// The drag let go: a selection takes the keyboard (for ⌘C, ⌘A), an empty one is put away.
    func end() {
        if hasSelection { takeKeyboard() } else { clear() }
    }

    /// A double-click (host coordinates): the word under it is selected and takes the keyboard for ⌘C.
    func selectWord(at point: CGPoint) {
        guard let spot = hit(point) else { return }
        let all = surfaces()
        guard all.indices.contains(spot.block) else { return }
        let pieces = all[spot.block].selectionPieces
        guard pieces.indices.contains(spot.piece),
              let word = MessageSelection.word(in: pieces[spot.piece].text.string, at: spot.offset) else { return }
        becomeActive()
        selection = MessageSelection(anchor: TextSpot(block: spot.block, piece: spot.piece, offset: word.location),
                                     focus: TextSpot(block: spot.block, piece: spot.piece, offset: NSMaxRange(word)))
        apply()
        takeKeyboard(at: point)
    }

    /// A triple-click (host coordinates): the paragraph under it, without its line break.
    func selectParagraph(at point: CGPoint) {
        guard let spot = hit(point) else { return }
        let all = surfaces()
        guard all.indices.contains(spot.block) else { return }
        let pieces = all[spot.block].selectionPieces
        guard pieces.indices.contains(spot.piece),
              let range = MessageSelection.paragraph(in: pieces[spot.piece].text.string, at: spot.offset) else { return }
        becomeActive()
        selection = MessageSelection(anchor: TextSpot(block: spot.block, piece: spot.piece, offset: range.location),
                                     focus: TextSpot(block: spot.block, piece: spot.piece, offset: NSMaxRange(range)))
        apply()
        takeKeyboard(at: point)
    }

    /// ⌘A: the whole message.
    func selectAll() {
        guard let all = MessageSelection.all(lengths: surfaces().map { $0.selectionPieces.map(\.text.length) }) else { return }
        becomeActive()
        selection = all
        apply()
        takeKeyboard()
    }

    /// A plain click on the text: this message is the one ⌘A selects (nothing is selected yet).
    func focus() {
        becomeActive()
        takeKeyboard()
    }

    /// Puts the selection away; `resign` lets the cell give up the keyboard (not while it is already resigning).
    func clear(resign: Bool = true) {
        guard !clearing else { return }
        clearing = true
        defer { clearing = false }
        selection = nil
        apply()
        SelectionQuoteBar.current?.dismiss()
        if Self.active === self { Self.active = nil }
        if resign, let owner, owner.isFirstResponder { owner.resignFirstResponder() }
    }

    func copySelection() {
        guard let text = selectedText else { return }
        UIPasteboard.general.string = text
        Haptics.play(.success)
        AppLog.trace("chatui", "selection copied (\(text.count) chars)")
    }

    /// Whether a point (host coordinates) is on the selected words.
    func isOnSelection(_ point: CGPoint) -> Bool {
        guard hasSelection, let host else { return false }
        return surfaces().contains { $0.isOnSelection(host.convert(point, to: $0)) }
    }

    /// The cell was configured again (streaming, a new width, reuse for the same row): its surfaces draw the selection
    /// again. A selection whose text went away is put away.
    func refresh() {
        guard selection != nil else { return }
        if surfaces().allSatisfy({ $0.selectionPieces.isEmpty }) { clear(); return }
        apply()
    }

    private func apply() {
        let all = surfaces()
        let tint = color()
        let marks = selection?.marks(lengths: all.map { $0.selectionPieces.map(\.text.length) })
        for (i, surface) in all.enumerated() { surface.showSelection(marks?[i] ?? [:], color: tint) }
    }

    private func becomeActive() {
        // Dismiss before assigning the next range: the old bar's dismissal clears its selection.
        SelectionQuoteBar.current?.dismiss()
        if let other = Self.active, other !== self { other.clear() }
        Self.active = self
        if let window = host?.window { ChatClickAway.watch(window) }
    }

    /// The caret spot a point (host coordinates) is on, when it is on a surface's text.
    private func hit(_ point: CGPoint) -> TextSpot? {
        guard let host, host.bounds.contains(point) else { return nil }
        for (i, surface) in surfaces().enumerated() where !surface.selectionPieces.isEmpty {
            let q = host.convert(point, to: surface)
            guard surface.bounds.contains(q), surface.selectionTextBounds.insetBy(dx: -dp(8), dy: -dp(4)).contains(q),
                  let spot = surface.selectionSpot(at: q) else { continue }
            return TextSpot(block: i, piece: spot.piece, offset: spot.offset)
        }
        return nil
    }

    /// ⌘C and ⌘A: the cell takes the keyboard unless a text field (the composer) has it; then ⌘C comes up that
    /// field's responder chain to the chat instead.
    private func takeKeyboard(at point: CGPoint? = nil) {
        if let text = selectedText, let host {
            var responder: UIResponder? = host
            while let next = responder {
                if let screen = next as? ChatViewController {
                    let lines = surfaces().flatMap { surface in
                        surface.selectedTextRects.map { surface.convert($0, to: screen.view) }
                    }
                    guard !lines.isEmpty else { break }
                    SelectionQuoteBar.show(fragment: text, lines: lines, in: screen, anchorView: host)
                    SelectionQuoteBar.current?.onDismiss = { [weak self] in self?.clear(resign: false) }
                    break
                }
                responder = next.next
            }
        }
        guard let owner, !owner.isFirstResponder, !(ChatFirstResponder.current()?.inkBotTypingInput is UITextInput) else { return }
        owner.becomeFirstResponder()
    }

    /// With a selection, the right-click menu leads with Copy Selection; the message's own Copy (the whole message)
    /// is named "Copy Message" beside it, so the two never read the same (coordinator, 2026-11-02).
    static func nameWholeCopy(in menu: UIMenu) {
        for child in menu.children {
            if let action = child as? UIAction, action.title == "Copy" { action.title = String(localized: "Copy Message") }
            if let sub = child as? UIMenu { nameWholeCopy(in: sub) }
        }
    }

    /// The selector whose host a view is in (walking up from `view`), if any.
    static func owning(_ view: UIView?) -> ChatTextSelector? {
        var next = view
        while let v = next {
            if let selector = v.gestureRecognizers?.lazy.compactMap({ $0.delegate as? ChatTextSelector }).first { return selector }
            next = v.superview
        }
        return nil
    }

    /// Whether a view (walking up to the host) scrolls sideways: a code card or table that keeps its own drag.
    static func scrollsSideways(_ view: UIView?, upTo host: UIView?) -> Bool {
        var next = view
        while let v = next, v !== host {
            if let scroll = v as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return true }
            next = v.superview
        }
        return false
    }
}

/// A click anywhere in the window but on a message (which handles its own click) puts the selection away.
@MainActor
enum ChatClickAway {
    private static let watched = NSHashTable<UIWindow>.weakObjects()
    private static let gate = Gate()

    static func watch(_ window: UIWindow) {
        guard !watched.contains(window) else { return }
        watched.add(window)
        let tap = UITapGestureRecognizer(target: gate, action: #selector(Gate.clicked(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = gate
        window.addGestureRecognizer(tap)
    }

    /// A click at `point` (window coordinates); MacShots calls it as the click would.
    static func clicked(at point: CGPoint, in window: UIView) {
        guard let active = ChatTextSelector.active else { return }
        let hit = window.hitTest(point, with: nil)
        if let bar = SelectionQuoteBar.current, hit?.isDescendant(of: bar) == true { return }
        if ChatTextSelector.owning(hit) != nil { return }   // a message's own click (`ChatBubbleCell.tapped`)
        active.clear()
    }

    private final class Gate: NSObject, UIGestureRecognizerDelegate {
        @objc func clicked(_ gr: UITapGestureRecognizer) {
            guard let window = gr.view else { return }
            ChatClickAway.clicked(at: gr.location(in: window), in: window)
        }

        // The click that clears never takes a click from anything.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// The app's first responder, by asking the responder chain (`sendAction` to nil reaches it first).
@MainActor
enum ChatFirstResponder {
    fileprivate static weak var found: UIResponder?

    static func current() -> UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.inkBotNoteFirstResponder(_:)), to: nil, from: nil, for: nil)
        return found
    }
}

extension UIResponder {
    @objc fileprivate func inkBotNoteFirstResponder(_ sender: Any?) { ChatFirstResponder.found = self }
}

// ⌘C and Edit › Copy with the composer holding the keyboard: the chat copies the selected words. The composer's own
// selection comes first, as it is earlier in the chain.
extension ChatViewController {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // [Mac AAA 2026-11-16] No selected words, no Copy: `super` said yes because this class has `copy(_:)`, so Edit ›
        // Copy was lit with an empty message box (or Find's field) holding the keyboard and copied nothing.
        if action == #selector(copy(_:)) { return ChatTextSelector.active?.hasSelection == true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func copy(_ sender: Any?) {
        ChatTextSelector.active?.copySelection()
    }
}

extension ChatTableView {
    /// A press-and-drag that starts on a message's text selects it (or drags the selection out) instead of scrolling
    /// the chat. A trackpad or wheel scroll brings no touches and always scrolls.
    func textSelectionClaims(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === panGestureRecognizer, gesture.numberOfTouches > 0 else { return false }
        let now = gesture.location(in: self)
        let moved = (gesture as? UIPanGestureRecognizer)?.translation(in: self) ?? .zero
        let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
        let hit = hitTest(start, with: nil)
        guard let selector = ChatTextSelector.owning(hit), let host = selector.pan.view,
              !ChatTextSelector.scrollsSideways(hit, upTo: host) else { return false }
        return selector.claimsPress(at: convert(start, to: host))
    }
}

#endif

#if !targetEnvironment(macCatalyst)
/// The existing TextKit pieces keep drawing, including formulas and inline code. A
/// single read-only text view contributes UIKit's highlight, handles and magnifier
/// only while a piece is selected. Never add a text view to every scrolling row.
nonisolated private final class SelectionLayoutManager: NSLayoutManager, @unchecked Sendable {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {}
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {}
}

@MainActor
final class PhoneBubbleSelection: NSObject, UIGestureRecognizerDelegate, UITextViewDelegate, UIEditMenuInteractionDelegate {
    struct Target {
        let block: BlockView
        let piece: Int
        let frame: CGRect
        let text: NSAttributedString
        let word: NSRange?
    }

    private weak var cell: ChatBubbleCell?
    private weak var bubble: UIView?
    private weak var outside: UITapGestureRecognizer?
    private var target: Target?
    private var field: UITextView?
    private var owner: (row: String, scope: String)?
    private var accessibility: (wasElement: Bool, elements: [Any]?)?
    private var updating = false
    private var scope = ""
    var menuLocation: CGPoint?
    var isSelecting: Bool { field != nil }
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    private static weak var active: PhoneBubbleSelection?

    init(cell: ChatBubbleCell, bubble: UIView, tap: UITapGestureRecognizer) {
        self.cell = cell
        self.bubble = bubble
        super.init()
        let twice = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        twice.numberOfTapsRequired = 2
        twice.delegate = self
        bubble.addGestureRecognizer(twice)
        tap.require(toFail: twice)
    }

    static func word(in layout: TextKitLayout, at point: CGPoint) -> NSRange? {
        guard layout.text.length > 0 else { return nil }
        let i = layout.manager.characterIndex(for: point, in: layout.container, fractionOfDistanceBetweenInsertionPoints: nil)
        guard i < layout.text.length,
              layout.text.attribute(.chatCopy, at: i, effectiveRange: nil) == nil,
              layout.text.attribute(.chatLink, at: i, effectiveRange: nil) == nil else { return nil }
        let ns = layout.text.string as NSString
        let glyph = ns.rangeOfComposedCharacterSequence(at: i)
        guard !ns.substring(with: glyph).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              layout.rects(for: glyph).contains(where: { $0.insetBy(dx: -1, dy: -1).contains(point) }) else { return nil }
        if let word = MessageSelection.word(in: layout.text.string, at: i), NSLocationInRange(i, word) { return word }
        return glyph
    }

    private func hit(_ point: CGPoint) -> Target? {
        guard let bubble, let cell else { return nil }
        for block in cell.blockViewsOnShow where block.frame.contains(point) {
            if let location = block.phoneSelection(at: bubble.convert(point, to: block)) { return location }
        }
        return nil
    }

    func contains(_ point: CGPoint) -> Bool {
        guard let field, let bubble, let block = target?.block else { return false }
        return block.frame.contains(point) && field.bounds.contains(bubble.convert(point, to: field))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === outside {
            guard let field else { return false }
            return touch.view?.isDescendant(of: field) != true
        }
        guard !isSelecting, let bubble else { return false }
        var view = touch.view
        while let current = view, current !== bubble {
            if current is UIControl || current is UITextView { return false }
            if let block = current as? BlockView { return block.acceptsTextTap(at: touch.location(in: block)) }
            view = current.superview
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === outside
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        guard let bubble, let target = hit(tap.location(in: bubble)) else { return }
        _ = begin(target)
    }

    func selectFromMenu() -> Bool {
        if let menuLocation, let target = hit(menuLocation) { return begin(target) }
        guard let cell else { return false }
        for block in cell.blockViewsOnShow {
            if let target = block.phoneSelection() { return begin(target) }
        }
        return false
    }

    private func begin(_ target: Target) -> Bool {
        guard let cell, let window = cell.window, target.block.window === window else { return false }
        let range = target.word ?? NSRange(location: 0, length: target.text.length)
        guard range.length > 0, NSMaxRange(range) <= target.text.length else { return false }
        Self.active?.reset()
        let storage = NSTextStorage(attributedString: target.text)
        let manager = SelectionLayoutManager()
        let container = NSTextContainer(size: CGSize(width: target.frame.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let field = UITextView(frame: target.frame, textContainer: container)
        field.backgroundColor = .clear
        field.tintColor = ChatPalette.tint
        field.isEditable = false
        field.isSelectable = true
        field.isScrollEnabled = false
        field.scrollsToTop = false
        field.contentInsetAdjustmentBehavior = .never
        field.textContainerInset = .zero
        field.dataDetectorTypes = []
        field.accessibilityIdentifier = "message.inline-selection"
        field.addInteraction(menu)
        target.block.addSubview(field)
        self.field = field
        self.target = target
        owner = (cell.rowId, scope)
        Self.active = self
        guard field.becomeFirstResponder() else { reset(); return false }
        field.selectedRange = range
        field.delegate = self
        expose(field)
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: field) }
        let dismiss = UITapGestureRecognizer(target: self, action: #selector(tappedOutside))
        dismiss.cancelsTouchesInView = false
        dismiss.delegate = self
        window.addGestureRecognizer(dismiss)
        outside = dismiss
        Haptics.play(.selection)
        presentMenu(field)
        return true
    }

    private func presentMenu(_ view: UITextView) {
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.field === view, view.isFirstResponder,
                  let selection = view.selectedTextRange, !selection.isEmpty else { return }
            view.layoutIfNeeded()
            let box = view.firstRect(for: selection)
            guard !box.isNull, !box.isInfinite else { return }
            self.menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: box.midX, y: box.minY)))
        }
    }

    @objc private func tappedOutside() { reset() }

    private func expose(_ field: UITextView) {
        guard let bubble else { return }
        accessibility = (bubble.isAccessibilityElement, bubble.accessibilityElements)
        bubble.isAccessibilityElement = false
        bubble.accessibilityElements = [field]
    }

    func restoreAccessibility() {
        guard let accessibility else { return }
        bubble?.isAccessibilityElement = accessibility.wasElement
        bubble?.accessibilityElements = accessibility.elements
        self.accessibility = nil
    }

    func reset() {
        restoreAccessibility()
        menuLocation = nil
        guard let field else { return }
        self.field = nil
        owner = nil
        target = nil
        if Self.active === self { Self.active = nil }
        if let outside { outside.view?.removeGestureRecognizer(outside) }
        field.delegate = nil
        menu.dismissMenu()
        field.removeInteraction(menu)
        field.resignFirstResponder()
        field.removeFromSuperview()
    }

    /// A delta may extend the piece while its handles are being dragged. Retain the
    /// UTF-16 range only when it still points at the very same words in the same row.
    func refresh(scope: String) {
        self.scope = scope
        guard let field, let target else { return }
        guard owner?.row == cell?.rowId, owner?.scope == scope,
              let next = target.block.phoneSelection(keeping: target.piece) else { reset(); return }
        let selection = field.selectedRange
        guard Self.retains(selection, from: target.text, to: next.text) else { reset(); return }
        expose(field)
        updating = true
        defer { updating = false }
        self.target = next
        if field.frame != next.frame { field.frame = next.frame }
        if target.text !== next.text, !target.text.isEqual(to: next.text) {
            field.textStorage.setAttributedString(next.text)
            field.selectedRange = selection
        }
    }

    static func retains(_ range: NSRange, from old: NSAttributedString, to new: NSAttributedString) -> Bool {
        guard range.location != NSNotFound, range.length > 0,
              NSMaxRange(range) <= min(old.length, new.length) else { return false }
        return old === new || (Range(range, in: new.string) != nil &&
            SelectionText.plain(old, range: range) == SelectionText.plain(new, range: range))
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard field === textView, !updating else { return }
        menu.dismissMenu()
        if textView.selectedRange.length == 0 {
            DispatchQueue.main.async { [weak self, weak textView] in
                if let textView, self?.field === textView, textView.selectedRange.length == 0 { self?.reset() }
            }
        }
    }

    func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue], suggestedActions: [UIMenuElement]) -> UIMenu? {
        field === textView ? actions() : nil
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? { actions() }

    private func actions() -> UIMenu? {
        guard let cell, let field, let owner, cell.rowId == owner.row, field.selectedRange.length > 0 else { return nil }
        var items = [UIAction(title: String(localized: "Copy")) { [weak self, weak field] _ in
            self?.finish(field, quote: false)
        }]
        if cell.delegate?.chatCellCanReply(rowId: owner.row) == true {
            items.append(UIAction(title: String(localized: "Quote")) { [weak self, weak field] _ in
                self?.finish(field, quote: true)
            })
        }
        if field.selectedRange.length != field.textStorage.length {
            items.append(UIAction(title: String(localized: "Select All")) { [weak self, weak field] _ in
                guard let self, let field, self.field === field else { return }
                field.selectedRange = NSRange(location: 0, length: field.textStorage.length)
                self.presentMenu(field)
            })
        }
        return UIMenu(children: items)
    }

    private func finish(_ source: UITextView?, quote: Bool) {
        guard let field, field === source, let cell, let owner, owner.row == cell.rowId,
              owner.scope == scope, let target else { return }
        let words = SelectionText.plain(target.text, range: field.selectedRange)
        reset()
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if quote {
            guard cell.delegate?.chatCellCanReply(rowId: owner.row) == true else { return }
            cell.delegate?.chatCellQuote(rowId: owner.row, text: words)
        } else {
            UIPasteboard.general.string = words
            Haptics.play(.success)
        }
    }
}
#endif
