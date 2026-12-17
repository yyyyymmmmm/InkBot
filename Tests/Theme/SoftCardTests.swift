// [soft-cards] The Soft Cards material: how dense a card must be for the faintest words on it to read, and how a
// picture's tone is measured.

import CoreGraphics
import Testing
import UIKit
@testable import InkBot

@Suite struct SoftCardTests {
    /// The contrast the rule itself promises, worked out the same way.
    private func contrast(density: Double, picture: Double, dim: Double, page: Double, ink: Double, inkAlpha: Double) -> Double {
        let under = dim * SoftCard.encoded(page) + (1 - dim) * SoftCard.encoded(picture)
        let surface = density * SoftCard.encoded(page) + (1 - density) * under
        let words = inkAlpha * SoftCard.encoded(ink) + (1 - inkAlpha) * surface
        let a = SoftCard.decoded(words) + 0.05, b = SoftCard.decoded(surface) + 0.05
        return max(a, b) / min(a, b)
    }

    /// [soft-card-type] The standard card is the theme's own card colour (a standard material for the content layer,
    /// per Apple's HIG on Liquid Glass); its hairline rim is a visible step of ink. Glass stays a pick and keeps its
    /// light veil; Reduce Transparency still turns it solid.
    @Test @MainActor func standardCardIsTheThemesCardColourNotGlass() {
        #expect(SoftCardStyle.standard == .solid)
        #expect(SoftCardStyle(stored: nil) == .solid)
        #expect(SoftCardStyle(stored: "glass") == .glass)
        for style in [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(userInterfaceStyle: .dark)] {
            var ink: CGFloat = 0
            SoftCard.edge.resolvedColor(with: style).getRed(nil, green: nil, blue: nil, alpha: &ink)
            #expect(Double(ink) >= Double(InkBotAlpha.border), "the rim is a visible step of ink")
            var alpha: CGFloat = 0
            SoftCard.glassTint(style).getRed(nil, green: nil, blue: nil, alpha: &alpha)
            #expect(abs(Double(alpha) - Double(SoftCard.glassTintAlpha)) < 0.001)
            #expect(Double(alpha) <= 0.15, "Glass carries only a light veil")
        }
        #expect(SoftCardStyle.glass.shown(reduceTransparency: true) == .solid)
        #expect(SoftCardStyle.solid.shown(reduceTransparency: true) == .solid)
    }

    @MainActor @Test func glassHairlineResolvesAgainstBothThemesAndStrengthensForContrast() {
        for mode in [UIUserInterfaceStyle.light, .dark] {
            func alpha(_ contrast: UIAccessibilityContrast) -> CGFloat {
                let traits = UITraitCollection { $0.userInterfaceStyle = mode; $0.accessibilityContrast = contrast }
                return SoftCard.glassEdge.resolvedColor(with: traits).cgColor.alpha
            }
            #expect(alpha(.normal) > 0)
            #expect(alpha(.normal) <= InkBotAlpha.border)
            #expect(alpha(.high) > alpha(.normal))
        }
    }

    @MainActor @Test func liveGlassSelectionDropsOnlyTheExtraShadow() throws {
        let backdrop = Backdrop.app
        let previous = (backdrop.cards, backdrop.cardStyle)
        defer { backdrop.setCards(previous.0, style: previous.1) }
        let surface = SoftCardSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        func visibleEffects(in view: UIView) -> [UIVisualEffectView] {
            guard !view.isHidden else { return [] }
            if let effect = view as? UIVisualEffectView { return [effect] }
            return view.subviews.flatMap { visibleEffects(in: $0) }
        }
        for pick: SoftCardStyle in [.solid, .glass, .tinted, .glass, .solid] {
            backdrop.setCards(true, style: pick)
            surface.setNeedsLayout()
            surface.layoutIfNeeded()
            let isGlass = pick.shown(reduceTransparency: InkBotAccessibility.reduceTransparency) == .glass
            #expect(visibleEffects(in: surface).contains { $0.effect is UIGlassEffect } == isGlass)
            #expect(surface.alpha == 1)
            if isGlass {
                #expect(surface.layer.shadowOpacity == 0)
                #expect(surface.layer.shadowPath == nil)
            } else if !Theme.isDesktop {
                #expect(surface.layer.shadowOpacity > 0)
                #expect(surface.layer.shadowPath != nil)
            }
        }
    }

    @Test func aCalmPictureGetsTheLightestCard() {
        // Dark: a dark picture under the standard Dim, near-white words at 60 %.
        let density = SoftCard.density(picture: 0.02, dim: 0.45, page: 0.004, card: 0.004, ink: 0.9, inkAlpha: 0.6)
        #expect(density == SoftCard.densityRange.lowerBound)
    }

    @Test func aBrightPhotoInTheDarkGetsADenserCardThatStillReads() {
        let light = SoftCard.density(picture: 0.05, dim: 0.45, page: 0.004, card: 0.004, ink: 0.9, inkAlpha: 0.6)
        let bright = SoftCard.density(picture: 0.9, dim: 0.45, page: 0.004, card: 0.004, ink: 0.9, inkAlpha: 0.6)
        #expect(bright > light)
        #expect(contrast(density: bright, picture: 0.9, dim: 0.45, page: 0.004, ink: 0.9, inkAlpha: 0.6) >= SoftCard.contrast)
    }

    @Test func lessDimMeansADenserCard() {
        let dimmed = SoftCard.density(picture: 0.6, dim: 0.8, page: 0.004, card: 0.004, ink: 0.9, inkAlpha: 0.6)
        let bare = SoftCard.density(picture: 0.6, dim: 0, page: 0.004, card: 0.004, ink: 0.9, inkAlpha: 0.6)
        #expect(bare > dimmed)
    }

    @Test func everyPictureAndDimReadsOrIsAsDenseAsACardGets() {
        // Light (dark words on a near-white page) and dark, every picture tone and Dim.
        for (page, ink, inkAlpha) in [(0.98, 0.03, 0.6), (0.004, 0.9, 0.6), (0.03, 0.75, 1.0)] {
            for picture in stride(from: 0.0, through: 1.0, by: 0.1) {
                for dim in stride(from: 0.0, through: 0.8, by: 0.2) {
                    let density = SoftCard.density(picture: picture, dim: dim, page: page, card: page, ink: ink, inkAlpha: inkAlpha)
                    #expect(SoftCard.densityRange.contains(density))
                    let reads = contrast(density: density, picture: picture, dim: dim, page: page, ink: ink, inkAlpha: inkAlpha) >= SoftCard.contrast
                    #expect(reads || density >= SoftCard.densityRange.upperBound - 0.001, "picture \(picture), Dim \(dim), page \(page)")
                }
            }
        }
    }

    @Test func aPicturesToneIsItsBrightestAndDarkestTenths() throws {
        // Left nine tenths black, the right tenth white.
        let width = 200, height = 100
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 170, y: 0, width: 30, height: height))
        let tone = SoftCardTone.measure(try #require(context.makeImage()))
        #expect(tone.bright > 0.9 && tone.dark < 0.01)
        // One flat grey: both the same.
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let flat = SoftCardTone.measure(try #require(context.makeImage()))
        #expect(abs(flat.bright - flat.dark) < 0.01)
    }

    // Owner 2026-11-13 (a screenshot of Bots on build 972): "Look at the padding on top and bottom of these. It's not
    // even." A card's two ends are tuned apart: what stands at one end (a name, faces, a foot row) brings other room
    // of its own than a row does.
    @MainActor @Test func aCardTakesMoreRoomAtOneEndOnly() {
        func insets(extraTop: CGFloat = 0, extraBottom: CGFloat = 0, header: Bool = false, join: BackdropCards.Join = []) -> NSDirectionalEdgeInsets {
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44)))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44)), subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            BackdropCards.card(section, on: true, header: header, join: join, extraTop: extraTop, extraBottom: extraBottom)
            return section.contentInsets
        }
        let plain = insets()
        #expect(plain.top == BackdropCards.pad)
        #expect(plain.top == 6 && BackdropCards.pad == 6)
        #expect(plain.bottom == BackdropCards.pad + BackdropCards.gap)
        #expect(BackdropCards.gap == 12 && BackdropCards.topGap == 12)
        #expect(insets(extraTop: 7).top == plain.top + 7)
        #expect(insets(extraTop: 7).bottom == plain.bottom)
        #expect(insets(extraBottom: 10).bottom == plain.bottom + 10)
        #expect(insets(extraBottom: -3).bottom == plain.bottom - 3)
        // Under a header the card adds no room of its own at the top (the header brings it), and still takes more if asked.
        #expect(insets(header: true).top == 0)
        // A card joined to the one below keeps no gap and no foot; one that takes its foot's room back ends at the row.
        #expect(insets(join: .below).bottom == 0)
        #expect(insets(extraBottom: -BackdropCards.pad, join: .above).bottom == BackdropCards.gap)
    }

    // [soft-card-type] Cards hug their rows and nothing else: `rim` past the rows' frames. A section's title and its
    // note stand outside the card, and the room a grouped list leaves for them between two sections' cells belongs to
    // the list, never to the cards. Owner 2026-12-17 (a screenshot of Settings › Personalization & Memory): sharing
    // that room out between neighbours swelled the single-row last card ("Star Map") to 120 pt for one 58 pt row, and
    // its unshared top mirrored the same reach onto the first card (54 pt above its first word).
    @MainActor @Test func groupedCardsHugTheirRowsOnly() {
        typealias End = BackdropPlates.End
        let rim = BackdropPlates.rim
        // A four-row section with a footer note in the gap before a single-row last section (measured on the page:
        // rows 12...221.33, note 221.33...283, next row 307...359.33).
        let measured = BackdropPlates.edges(of: [((End.rows, 12), (End.rows, 221.333)), ((End.rows, 307), (End.rows, 359.333))])
        #expect(measured[0].top == 12 - rim && measured[0].bottom == 221.333 + rim, "no title first section: the card stands `rim` over its first row")
        #expect(measured[1].top == 307 - rim && measured[1].bottom == 359.333 + rim, "the note's room stays outside both cards")
        // The single-row last card is one row tall plus `rim` at each end, never more.
        #expect(abs((measured[1].bottom - measured[1].top) - (359.333 - 307 + 2 * rim)) < 0.001)
        // A section with a note: its card still ends `rim` past its last row; the note stands under the card.
        let noted = BackdropPlates.edges(of: [((End.rows, 100), (End.rows, 200)), ((End.rows, 300), (End.rows, 352))])
        #expect(noted[0].bottom == 200 + rim && noted[1].top == 300 - rim)
        // Moving sections apart (the list's own room for a note or a title) never swells either card.
        let apart = BackdropPlates.edges(of: [((End.rows, 0), (End.rows, 100)), ((End.rows, 300), (End.rows, 352))])
        #expect(apart[0].top == -rim && apart[0].bottom == 100 + rim && apart[1].top == 300 - rim && apart[1].bottom == 352 + rim)
        // An end that stands a title or a note keeps that end's own slack, and still takes nothing from its neighbour.
        let mixed = BackdropPlates.edges(of: [((End.title, 100), (End.rows, 200)), ((End.rows, 300), (End.note, 400))], noteExtra: 4)
        #expect(mixed[0].top == 100 - max(0, rim - BackdropPlates.slack(.title)))
        #expect(mixed[0].bottom == 200 + rim && mixed[1].top == 300 - rim)
        #expect(mixed[1].bottom == 400 + max(0, rim - BackdropPlates.slack(.note)) + 4)
    }

    // [soft-card-type] Owner 2026-12-17 (Settings › Personalization & Memory: a four-row card with a footer note, a
    // titled group under it, and "Star Map" alone at the foot): the frames SwiftUI's grouped `List` gave (measured at
    // 393 pt: 52.33 pt rows, a 38 pt title frame whose foot is the first row's top, a footer note's frame starting at
    // the last row's bottom) leave each card `rim` past its own rows and nothing more.
    @MainActor @Test func groupedCardsHugTheirRowsWithTitlesAndNotes() {
        typealias Section = BackdropPlates.Section
        let rim = BackdropPlates.rim
        let row: CGFloat = 52.333333333333336
        let sections = [
            // Untitled first section: four rows, then its footer note below them.
            Section(cards: CGRect(x: 20, y: 12, width: 353, height: 4 * row),
                    title: nil, note: CGRect(x: 20, y: 12 + 4 * row, width: 353, height: 61.67)),
            Section(cards: CGRect(x: 20, y: 345, width: 353, height: 2 * row),
                    title: CGRect(x: 20, y: 307, width: 353, height: 38), note: nil),
            // The single-row last section.
            Section(cards: CGRect(x: 20, y: 473.67, width: 353, height: row), title: nil, note: nil),
        ]
        let cards = BackdropPlates.cards(of: sections)
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }
        // Untitled first section: the card starts `rim` over its first row, never above it.
        #expect(near(cards[0].top, 12 - rim) && near(cards[0].bottom - cards[0].top, 4 * row + 2 * rim))
        // A section with a note: its card still ends `rim` past its last row; the note stands outside, under the card.
        #expect(near(cards[0].bottom, 12 + 4 * row + rim) && cards[0].bottom < sections[0].note!.maxY)
        // A title stands outside its card: its words stand `underTitle` over the card, and the card above moves no
        // further down for the title than its own `rim`.
        #expect(near(cards[1].top, sections[1].title!.maxY - BackdropPlates.titleFoot + BackdropPlates.underTitle))
        #expect(near(cards[1].bottom, 345 + 2 * row + rim))
        // The single-row last card is its row's frame plus `rim` at each end (a 58 pt row makes a 70 pt card, not 120).
        #expect(near(cards[2].top, 473.67 - rim) && near(cards[2].bottom, 473.67 + row + rim))
        #expect(near(cards[2].bottom - cards[2].top, row + 2 * rim))
    }

    // A tester, 2026-11-18 (More › Files, a long folder): a section's card as tall as its 200 rows was not drawn whole, so
    // the rows under where it stopped stood on the bare picture. Only the part near the screen is drawn, open where cut.
    @MainActor @Test func longCardIsDrawnNearTheScreenOnly() {
        let past = BackdropPlates.drawnPast
        let screen = CGRect(x: 0, y: 5_000, width: 402, height: 874)
        // A 10,600 pt card scrolled into its middle: cut at both ends, no corners there, never taller than the screen
        // and the room each side.
        let middle = BackdropPlates.drawn(top: 20, bottom: 10_620, near: screen)
        #expect(middle.top == screen.minY - past && middle.bottom == screen.maxY + past)
        #expect(middle.open == [.top, .bottom])
        // Its top on screen: its own top and corners, cut below.
        let head = BackdropPlates.drawn(top: 20, bottom: 10_620, near: CGRect(x: 0, y: -104, width: 402, height: 874))
        #expect(head.top == 20 && head.bottom == 770 + past && head.open == [.bottom])
        // Its foot on screen: cut above, its own foot and corners.
        let foot = BackdropPlates.drawn(top: 20, bottom: 10_620, near: CGRect(x: 0, y: 10_000, width: 402, height: 874))
        #expect(foot.top == 10_000 - past && foot.bottom == 10_620 && foot.open == [.top])
        // A card that fits is drawn whole, as before.
        let whole = BackdropPlates.drawn(top: 100, bottom: 400, near: CGRect(x: 0, y: 0, width: 402, height: 874))
        #expect(whole.top == 100 && whole.bottom == 400 && whole.open.isEmpty)
        // Wholly past the screen: nothing drawn.
        let gone = BackdropPlates.drawn(top: 20, bottom: 300, near: screen)
        #expect(gone.bottom - gone.top == 0)
    }

    // Owner 2026-11-13 (a screenshot of Sessions on build 974): three projects on one card showed as three bands, one
    // piece of frosted glass per section. A run of joined sections has one card behind all of it.
    @MainActor @Test func joinedSectionsShareOneCard() throws {
        final class Rows: NSObject, UICollectionViewDataSource {
            func numberOfSections(in collectionView: UICollectionView) -> Int { 4 }
            func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 3 }
            func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
                collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath)
            }
        }
        // Sections 0, 1 and 2 are joined (top, middle, foot); section 3 is a card of its own.
        let layout = BackdropCardLayout { index, _ in
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(50))
            let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
            var join: BackdropCards.Join = []
            if index == 1 || index == 2 { join.insert(.above) }
            if index == 0 || index == 1 { join.insert(.below) }
            BackdropCards.card(section, on: true, join: join)
            return section
        }
        BackdropCards.register(in: layout)
        let rows = Rows()
        let list = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), collectionViewLayout: layout)
        list.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "row")
        list.dataSource = rows
        list.layoutIfNeeded()

        func cards(in rect: CGRect) -> (runs: [UICollectionViewLayoutAttributes], pieces: [UICollectionViewLayoutAttributes], alone: [UICollectionViewLayoutAttributes]) {
            let decorations = (layout.layoutAttributesForElements(in: rect) ?? []).filter { $0.representedElementCategory == .decorationView }
            return (decorations.filter { $0.representedElementKind == BackdropCards.runKind },
                    decorations.filter { ($0.representedElementKind ?? "").hasPrefix(BackdropCards.kind + ".") && $0.representedElementKind != BackdropCards.runKind },
                    decorations.filter { $0.representedElementKind == BackdropCards.kind })
        }
        let all = cards(in: list.bounds)
        #expect(all.pieces.count == 3)
        #expect(all.alone.count == 1)
        let run = try #require(all.runs.first)
        #expect(all.runs.count == 1)
        #expect(run.indexPath.section == 0)
        #expect(run.frame == all.pieces.reduce(CGRect.null) { $0.union($1.frame) })
        // The card ends where the run does: the next section's own card starts a gap further down.
        #expect(run.frame.maxY + BackdropCards.gap == all.alone.first?.frame.minY)

        // With only the run's foot on the screen the card is still the whole run's (its other pieces are read from
        // above), and asking for the card by its place gives the same one.
        let foot = try #require(all.pieces.max { $0.frame.minY < $1.frame.minY })
        let part = cards(in: foot.frame.insetBy(dx: 0, dy: 4))
        #expect(part.pieces.count == 1)
        #expect(part.runs.first?.frame == run.frame)
        #expect(layout.layoutAttributesForDecorationView(ofKind: BackdropCards.runKind, at: run.indexPath)?.frame == run.frame)
        #expect(layout.layoutAttributesForDecorationView(ofKind: BackdropCards.runKind, at: IndexPath(item: 0, section: 1)) == nil)
    }
}
