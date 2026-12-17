// Chat wallpaper editor, opened directly from Appearance.

import SwiftUI
import UIKit

enum BackdropWords {
    static func title(_ place: Backdrop.Place) -> String { place == .app ? String(localized: "App Background") : String(localized: "Chat Background") }

    /// The value a background's row shows: what the place draws.
    @MainActor static func value(_ place: Backdrop.Place) -> String {
        value(of: place == .app ? Backdrop.app : Backdrop.chats)
    }

    @MainActor static func value(of backdrop: Backdrop) -> String {
        if backdrop.place == .chats, BackdropLines.offered { return BackdropLines.name(backdrop.lookLines) }
        if backdrop.followsApp { return String(localized: "Same as App") }
        return name(backdrop.chosen)
    }

    static func name(_ source: Backdrop.Source?) -> String {
        switch source {
        case nil: String(localized: "None")
        case .preset(let preset): preset.label
        case .photo: String(localized: "Your Photo")
        case .color: String(localized: "Custom Color")
        }
    }

    static var appNote: String { String(localized: "Behind Sessions, Bots, Jobs, More, Settings and the pages they open. Wash blends the page color over it so rows stay readable. Set on this \(DeviceWord.name) only.") }
    static var chatNote: String { String(localized: "Behind every chat. Wash blends the page color over it so text and dividers stay readable. Set on this \(DeviceWord.name) only.") }
    /// [backdrop-cards]
    static var cardsNote: String { String(localized: "Cards lay a theme-matched backing behind each list so text stays readable. With Reduce Transparency on, Glass cards are solid.") }
    static var sameNote: String { String(localized: "Chats show the app’s picture, with their own Wash and Blur.") }
    /// Added under the preview while the Hermes Look is on, which keeps its plain pages.
    // [openclaw-themes] The look's name follows the side.
    static var desktopNote: String { String(localized: "The \(ThemeSide.current == .openClaw ? String(localized: "OpenClaw Look") : String(localized: "Hermes Look")) is on, so it shows once you switch back to Native.") }
}

// MARK: - The page

enum BackgroundPageController {
    static func make(_ place: Backdrop.Place) -> UIViewController {
        let page = SettingsPageController(title: BackdropWords.title(place), BackgroundPage(place: place))
        page.view.accessibilityIdentifier = "settings.background.\(place.rawValue)"
        return page
    }
}

/// Unified 4-way Soft Cards mode (`Off | Tinted | Glass | Solid`) for App Background.
private enum CardChoice: String, Hashable, CaseIterable {
    case off, tinted, glass, solid

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .tinted: String(localized: "Tinted")
        case .glass: String(localized: "Glass")
        case .solid: String(localized: "Solid")
        }
    }

    var caption: String {
        switch self {
        case .off: String(localized: "Text straight on wallpaper")
        case .tinted: String(localized: "Soft theme-tinted blur")
        case .glass: String(localized: "Liquid Glass cards")
        case .solid: String(localized: "Opaque theme cards")
        }
    }

    static func current(for backdrop: Backdrop) -> CardChoice {
        guard backdrop.cards else { return .off }
        return switch backdrop.cardStyle {
        case .tinted: .tinted
        case .glass: .glass
        case .solid: .solid
        }
    }
}

/// The OpenClaw Look and the Chat Background deep link share this choice. The saved Native
/// picture remains independent, and an existing Contour lines preference still applies.
struct OpenClawChatBackgroundRow: View {
    private let title = BackdropWords.title(.chats)

    private var picker: some View {
        InkBotSegmentedPicker(title, options: [(BackdropLines.name(false), false), (BackdropLines.name(true), true)],
                          selection: Binding(get: { Backdrop.chats.lookLines }, set: { Backdrop.chats.setLookLines($0) }),
                          wholeLabels: true, segmentIdentifier: { $0 ? "theme.backgroundLines" : "theme.backgroundPlain" })
            .labelsHidden()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: dp(12)) {
                SettingsRowLabel(title: title, systemImage: "map").fixedSize()
                Spacer(minLength: 0)
                picker.fixedSize()
            }
            VStack(alignment: .leading, spacing: dp(10)) {
                SettingsRowLabel(title: title, systemImage: "map")
                picker
            }
            .inkBotRowPadding(4)
        }
        .accessibilityElement(children: .contain)
    }
}

struct BackgroundPage: View {
    var place: Backdrop.Place
    @State private var busy = false
    @State private var draftDim: Double?
    @State private var dragging = false
    @State private var selectedGroup: BackdropPreset.Group = .tech
    @State private var syncedInitialGroup = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var backdrop: Backdrop { place == .app ? .app : .chats }

    var body: some View {
        if place == .chats, BackdropLines.offered {
            List {
                Section {
                    OpenClawChatBackgroundRow()
                } footer: { InkBotSectionFooter { Text(BackdropLines.note) } }
            }
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .inkBotSettingsList()
        } else {
            pictureSettings
        }
    }

    @State private var columnInset = InkBotSpace.s20

    @ViewBuilder private var pictureSettings: some View {
        let _ = (backdrop.revision, Backdrop.app.revision)
        let dim = Int((draftDim ?? Double(backdrop.dim)).rounded())
        let side = DeviceWord.isMac ? dp(20) : dp(columnInset)
        VStack(spacing: 0) {
            // Pinned preview + live Wash / Blur / Cards strip so every adjustment is visible in real time.
            VStack(spacing: dp(10)) {
                BackdropPreview(place: place, dim: dim)
                    .clipShape(RoundedRectangle(cornerRadius: dp(16), style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: dp(16), style: .continuous).strokeBorder(Color.inkBotStroke, lineWidth: InkBotShape.hairline))
                    .accessibilityIdentifier("theme.backgroundPreview")

                if place == .app || backdrop.drawn != nil {
                    controlsCard(dim: dim)
                }

                categoryChips
            }
            .padding(.horizontal, side)
            .padding(.top, DeviceWord.isMac ? dp(8) : dp(InkBotSpacing.itemGap))
            .padding(.bottom, dp(10))

            ScrollView {
                VStack(alignment: .leading, spacing: dp(12)) {
                    BackdropGrid(place: place, group: selectedGroup, busy: busy, columns: columns) { source in
                        pick(source)
                    } pickPhoto: { from in
                        BackdropPicker.pick(from, for: place) { busy = $0 }
                    } pickColor: { current in
                        BackdropColorPicker.present(for: place, initial: current)
                    }
                    .padding(dp(12))
                    .background(Color(uiColor: InkBotPalette.card), in: RoundedRectangle(cornerRadius: dp(16), style: .continuous))
                    if Theme.isDesktop {
                        Text(BackdropWords.desktopNote)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                            .padding(.horizontal, dp(4))
                    }
                }
                .padding(.horizontal, side)
                .padding(.bottom, dp(20))
            }
        }
        .background(Color(uiColor: InkBotPalette.groupedPage).ignoresSafeArea())
        .settingsColumnInset($columnInset)
        .inkBotMacForm(settings: true)
        .onAppear {
            guard !syncedInitialGroup else { return }
            syncedInitialGroup = true
            #if DEBUG
            if let name = UserDefaults.standard.string(forKey: "InkBotDebugBackgroundGroup"),
               let group = BackdropPreset.Group.allCases.first(where: { "\($0)" == name }) {
                selectedGroup = group
                return
            }
            #endif
            if case .preset(let preset) = backdrop.chosen,
               let group = BackdropPreset.Group.allCases.first(where: { $0.presets.contains(preset) }) {
                selectedGroup = group
            } else if case .color = backdrop.chosen {
                selectedGroup = .solids
            }
        }
    }

    private func controlsCard(dim: Int) -> some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            if backdrop.drawn != nil {
                // Compact Wash slider + Blur pill in one row.
                HStack(spacing: dp(10)) {
                    Text("Wash")
                        .font(Font.inkBot(.subheadline, weight: .medium))
                        .foregroundStyle(Color.inkBotLabel)
                    Slider(value: Binding(get: { draftDim ?? Double(backdrop.dim) }, set: { value in
                        if Int(value.rounded()) / 10 != dim / 10 { Haptics.play(.selection) }
                        draftDim = value
                        if !dragging { finishDim() }
                    }), in: Double(Backdrop.dimRange.lowerBound)...Double(Backdrop.dimRange.upperBound)) {
                        Text("Wash")
                    } onEditingChanged: { editing in
                        dragging = editing
                        if !editing { finishDim() }
                    }
                    .tint(Color.inkBotTintFill)
                    .accessibilityLabel("Wash")
                    .accessibilityValue("\(dim) percent")
                    .accessibilityIdentifier("theme.backgroundDim")

                    Text("\(dim)%")
                        .font(Font.inkBot(.footnote))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(minWidth: dp(34), alignment: .trailing)
                        .accessibilityHidden(true)

                    if !backdrop.drawnIsSolid {
                        Button {
                            Haptics.play(.selection)
                            backdrop.setBlur(!backdrop.blur)
                        } label: {
                            Text("Blur")
                                .font(Font.inkBot(.footnote, weight: .semibold))
                                .foregroundStyle(backdrop.blur ? Color.inkBotOnTintFill : Color.inkBotLabel)
                                .padding(.horizontal, dp(12))
                                .padding(.vertical, dp(6))
                                .background(backdrop.blur ? Color.inkBotTintFill : Color.inkBotFill3, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Blur")
                        .accessibilityAddTraits(backdrop.blur ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("theme.backgroundBlur")
                    }
                }
            }

            // Unified 1-row Cards picker (Off | Tinted | Glass | Solid) on App Background.
            if place == .app {
                let choice = CardChoice.current(for: backdrop)
                VStack(alignment: .leading, spacing: dp(6)) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Cards")
                            .font(Font.inkBot(.subheadline, weight: .medium))
                            .foregroundStyle(Color.inkBotLabel)
                        Spacer(minLength: 8)
                        Text(choice == .off && backdrop.drawn == nil ? choice.title : choice.caption)
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                            .accessibilityIdentifier("theme.backgroundCardStyleLine")
                    }
                    InkBotSegmentedPicker(String(localized: "Cards"), options: CardChoice.allCases.map { ($0.title, $0) },
                                      selection: Binding(get: { CardChoice.current(for: backdrop) }, set: { next in
                                          guard next != CardChoice.current(for: backdrop) else { return }
                                          Haptics.play(.selection)
                                          switch next {
                                          case .off: backdrop.setCards(false)
                                          case .tinted: backdrop.setCards(true, style: .tinted)
                                          case .glass: backdrop.setCards(true, style: .glass)
                                          case .solid: backdrop.setCards(true, style: .solid)
                                          }
                                      }), ticks: false, wholeLabels: true)
                        .labelsHidden()
                        .accessibilityIdentifier("theme.backgroundCards")
                }
            }
        }
        .padding(.horizontal, dp(14))
        .padding(.vertical, dp(12))
        .background(Color(uiColor: InkBotPalette.card), in: RoundedRectangle(cornerRadius: dp(14), style: .continuous))
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: dp(6)) {
                ForEach(BackdropPreset.Group.allCases, id: \.self) { group in
                    let on = group == selectedGroup
                    Button {
                        guard !on else { return }
                        Haptics.play(.selection)
                        selectedGroup = group
                    } label: {
                        Text(group.shortTitle)
                            .font(Font.inkBot(.footnote, weight: .semibold))
                            .foregroundStyle(on ? Color.inkBotOnTintFill : Color.inkBotLabel2)
                            .padding(.horizontal, dp(12))
                            .padding(.vertical, dp(6))
                            .background(on ? Color.inkBotTintFill : Color(uiColor: InkBotPalette.card), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(group.title)
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("theme.backgroundCategory.\(group)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var columns: Int {
        if typeSize.isAccessibilitySize { return 3 }
        return DeviceWord.isMac ? 6 : 4
    }

    private func pick(_ source: Backdrop.Source?) {
        Haptics.play(.selection)
        switch source {
        case nil: backdrop.clear()
        case .preset(let preset): backdrop.setPreset(preset)
        case .photo: break   // a photo is chosen through its menu
        case .color(let hex): backdrop.setColor(hex)
        }
        InkBotAnnounce.say(String(localized: "\(BackdropWords.title(place)): \(BackdropWords.name(source))."))
    }

    private func finishDim() {
        guard let draftDim else { return }
        self.draftDim = nil
        backdrop.setDim(Int(draftDim.rounded()))
    }
}

private extension BackdropPreset.Group {
    var shortTitle: String {
        switch self {
        case .tech: title
        case .classic: String(localized: "Classic")
        case .solids: String(localized: "Solids")
        case .photographic: String(localized: "Photo")
        case .illustrated: String(localized: "Illustrated")
        case .painted: String(localized: "Painted")
        case .doodles: String(localized: "Doodles")
        }
    }
}

// MARK: - The pictures to pick from

/// One group of the app's pictures in rows of `columns`, the first group between None and Your Photo. Not a LazyVGrid:
/// in a List row a lazy grid's height can differ from pass to pass (the Mac 479 layout loop on this same page).
private struct BackdropGrid: View {
    var place: Backdrop.Place
    var group: BackdropPreset.Group
    var busy: Bool
    var columns: Int
    var pick: (Backdrop.Source?) -> Void
    var pickPhoto: (BackdropPicker.Source) -> Void
    var pickColor: (UInt32?) -> Void
    @Environment(\.colorScheme) private var scheme

    private enum Item: Hashable { case none, preset(BackdropPreset), photo, color }
    private var items: [Item] {
        let pictures = group.presets.map(Item.preset)
        switch group {
        case .tech, .classic: return [.none] + pictures + [.photo]
        case .solids: return pictures + [.color]
        default: return pictures
        }
    }

    var body: some View {
        let backdrop = place == .app ? Backdrop.app : Backdrop.chats
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let items = self.items
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                GridRow(alignment: .top) {
                    ForEach(start..<start + columns, id: \.self) { index in
                        if index < items.count {
                            tile(items[index], backdrop: backdrop, traits: traits)
                        } else {
                            Color.clear.frame(height: 0)   // a short last row keeps its tiles one column wide
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ item: Item, backdrop: Backdrop, traits: UITraitCollection) -> some View {
        switch item {
        case .none:
            Button { pick(nil) } label: {
                BackdropTile(name: String(localized: "None"), selected: backdrop.chosen == nil) {
                    ZStack {
                        Color.inkBotPage
                        Image(systemName: "circle.slash").font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
            }
            .buttonStyle(.plain)
            .modifier(TileTraits(name: String(localized: "None"), selected: backdrop.chosen == nil, id: "\(place.rawValue).none"))
        case .preset(let preset):
            let selected = backdrop.chosen == .preset(preset)
            Button { pick(.preset(preset)) } label: {
                BackdropTile(name: preset.label, selected: selected) {
                    ZStack {
                        BackdropTilePicture(source: .preset(preset), folder: nil, traits: traits)
                        if preset == .solidTint {
                            Image(systemName: "paintpalette.fill")
                                .font(Font.inkBot(.title3))
                                .foregroundStyle(scheme == .dark ? Color.white.opacity(0.68) : Color.black.opacity(0.4))
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .modifier(TileTraits(name: preset.label, selected: selected, id: "\(place.rawValue).\(preset.rawValue)"))
        case .color:
            let customHex: UInt32? = if case .color(let hex) = backdrop.chosen { hex } else { nil }
            Button {
                Haptics.play(.selection)
                pickColor(customHex)
            } label: {
                BackdropTile(name: String(localized: "Custom"), selected: customHex != nil) {
                    ZStack {
                        if let customHex {
                            BackdropTilePicture(source: .color(customHex), folder: nil, traits: traits)
                        } else {
                            AngularGradient(
                                colors: [
                                    Color(red: 0.88, green: 0.48, blue: 0.48),
                                    Color(red: 0.89, green: 0.72, blue: 0.45),
                                    Color(red: 0.53, green: 0.77, blue: 0.55),
                                    Color(red: 0.42, green: 0.71, blue: 0.81),
                                    Color(red: 0.60, green: 0.53, blue: 0.85),
                                    Color(red: 0.85, green: 0.49, blue: 0.70),
                                    Color(red: 0.88, green: 0.48, blue: 0.48),
                                ],
                                center: .center
                            )
                            Circle()
                                .fill(Color.black.opacity(0.4))
                                .frame(width: dp(28), height: dp(28))
                                .overlay {
                                    Image(systemName: "plus")
                                        .font(Font.inkBot(.callout, weight: .semibold))
                                        .foregroundStyle(Color.white)
                                }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .modifier(TileTraits(name: customHex == nil ? String(localized: "Custom") : String(localized: "Custom Color, choose another"), selected: customHex != nil,
                                 id: "\(place.rawValue).color"))
        case .photo:
            let photo: Backdrop.Source? = if case .photo = backdrop.chosen { backdrop.chosen } else { nil }
            Menu {
                Button { pickPhoto(.library) } label: { Label("Photo Library", systemImage: "photo.on.rectangle") }
                    .accessibilityIdentifier("theme.backgroundLibrary")
                Button { pickPhoto(.file) } label: { Label("Choose File", systemImage: "folder") }
                    .accessibilityIdentifier("theme.backgroundFile")
            } label: {
                BackdropTile(name: String(localized: "Your Photo"), selected: photo != nil) {
                    ZStack {
                        if let photo {
                            BackdropTilePicture(source: photo, folder: backdrop.folder, traits: traits)
                        } else {
                            Color.inkBotPage
                            Image(systemName: "photo.badge.plus").font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotTintText)
                        }
                        if busy { ProgressView().accessibilityLabel("Reading the picture") }
                    }
                }
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .disabled(busy)
            .modifier(TileTraits(name: photo == nil ? String(localized: "Your Photo") : String(localized: "Your Photo, choose another"), selected: photo != nil,
                                 id: "\(place.rawValue).photo"))
        }
    }
}

private struct TileTraits: ViewModifier {
    var name: String
    var selected: Bool
    var id: String

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("theme.backgroundTile.\(id)")
    }
}

/// A phone-shaped picture with its name under it; the chosen one ringed in the accent with a check.
private struct BackdropTile<Face: View>: View {
    var name: String
    var selected: Bool
    @ViewBuilder var face: Face
    private static var radius: CGFloat { InkBotShape.radius(10, .card) }

    var body: some View {
        VStack(spacing: dp(6)) {
            Color.clear
                .aspectRatio(9 / 16, contentMode: .fit)
                .overlay { face }
                .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Color.inkBotStroke, lineWidth: InkBotShape.line(0.5)))
                .padding(dp(4))
                .overlay(RoundedRectangle(cornerRadius: Self.radius + 3, style: .continuous)
                    .strokeBorder(selected ? Color.inkBotSelectionRing : Color.clear, lineWidth: dp(2)))
                .overlay(alignment: .bottomTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(Font.inkBot(.body))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.inkBotOnTintFill, Color.inkBotSelectionRing)
                            .padding(dp(8))
                    }
                }
            Text(name)
                .font(Font.inkBot(.caption))
                .foregroundStyle(selected ? Color.inkBotLabel : Color.inkBotLabel2)
                .lineLimit(1)
                .minimumScaleFactor(DeviceWord.isMac ? 1 : 0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// A source's picture filling its box: the app's own drawn small for a tile, a photo from the drawn copy.
private struct BackdropTilePicture: View {
    var source: Backdrop.Source
    var folder: URL?
    var traits: UITraitCollection

    var body: some View {
        let image: UIImage? = switch source {
        case .preset(let preset): BackdropThumbs.shared.image(preset, traits: traits)
        case .photo(let name): folder.flatMap { BackdropImages.shared.image(BackdropPicture(kind: .photo($0.appending(path: name)), blur: false)) }
        case .color(let hex): BackdropThumbs.shared.image(color: hex, traits: traits)
        }
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipped()
        } else {
            Color.inkBotFill3
        }
    }
}

/// The app's own pictures drawn small (a tile, a row's thumbnail), made off the main thread the first time.
@MainActor @Observable final class BackdropThumbs {
    static let shared = BackdropThumbs()
    private(set) var made: [BackdropPicture: UIImage] = [:]
    @ObservationIgnored private var making: Set<BackdropPicture> = []
    @ObservationIgnored private var pending: [BackdropPicture] = []
    @ObservationIgnored private var runningWorkers = 0
    @ObservationIgnored private var memoryObserver: NSObjectProtocol?
    /// Cap concurrent procedural wallpaper renders so opening Wallpaper settings doesn't peg all CPU cores at once.
    private static let maxConcurrent = 2
    /// 9:16, about a tile's size in pixels on a 3× screen.
    private static let size = (width: 240, height: 426)   // pixels, not points

    init() {
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.made.removeAll() }
        }
    }

    func image(_ preset: BackdropPreset, traits: UITraitCollection) -> UIImage? {
        load(BackdropPicture(kind: .preset(preset, dark: traits.userInterfaceStyle == .dark, accent: BackdropPicture.accent(preset, traits),
                                           width: Self.size.width, height: Self.size.height), blur: false))
    }

    func image(color hex: UInt32, traits: UITraitCollection) -> UIImage? {
        load(BackdropPicture(kind: .color(hex, dark: traits.userInterfaceStyle == .dark, width: Self.size.width, height: Self.size.height), blur: false))
    }

    private func load(_ picture: BackdropPicture) -> UIImage? {
        if let image = made[picture] { return image }
        guard !making.contains(picture) else { return nil }
        making.insert(picture)
        pending.append(picture)
        drain()
        return nil
    }

    private func drain() {
        while runningWorkers < Self.maxConcurrent, !pending.isEmpty {
            let picture = pending.removeFirst()
            runningWorkers += 1
            Task {
                let image = await Task.detached(priority: .utility) { picture.make() }.value
                runningWorkers -= 1
                making.remove(picture)
                if let image {
                    if case .color = picture.kind {
                        let oldColors = made.keys.filter { if case .color = $0.kind { true } else { false } }
                        if oldColors.count > 8 { oldColors.forEach { made[$0] = nil } }
                    }
                    made[picture] = image
                }
                drain()
            }
        }
    }
}

// MARK: - Previews

/// The page's preview: what the place draws, the page colour over it at Dim, and a list's rows (App) or a chat's
/// messages (Chats) on it.
private struct BackdropPreview: View {
    var place: Backdrop.Place
    var dim: Int
    @Environment(\.colorScheme) private var scheme
    @State private var ready = 0
    @State private var size = CGSize.zero

    var body: some View {
        let backdrop = place == .app ? Backdrop.app : Backdrop.chats
        let _ = (backdrop.revision, Backdrop.app.revision, ready)
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let image = backdrop.image(for: traits)
        // The sample sets the height (240 at least): at the largest text sizes its rows and bubbles grow past 240 and
        // were cut off. The picture fills whatever that is.
        Group {
            if place == .app {
                // [soft-cards] The sample rows on their soft card while Soft Cards is on, as the lists draw them.
                if backdrop.cards, image != nil {
                    AppRowsPreview()
                        .padding(.vertical, BackdropCards.pad)
                        .background(SoftCardBackground())
                        .padding(.horizontal, BackdropCards.side)
                        .padding(.vertical, dp(12))
                } else {
                    AppRowsPreview()
                }
            } else {
                let state = Theme.shared.state
                VStack(spacing: dp(10)) {
                    // On its frosted pill, as a chat on a background draws a day (`ChatBaseCell.placeBacking`).
                    Text("Today")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel)
                        .padding(.horizontal, dp(8))
                        .padding(.vertical, dp(4))
                        .background(.thinMaterial, in: .capsule)
                    BubbleCornersPreview(radius: CGFloat(state.appliedBubbleCorners),
                                         style: BubbleStyles.shown(state.appliedBubbleStyle),
                                         ground: image == nil || size == .zero ? nil : ChatGround(size: size),
                                         plainReply: state.appliedPlainReplies)
                }
                .padding(.horizontal, dp(16))
                .padding(.vertical, dp(12))
            }
        }
        .frame(maxWidth: .infinity, minHeight: dp(196))
        .background {
            ZStack {
                Color.inkBotPage
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                    if !backdrop.drawsLines { Color.inkBotPage.opacity(Double(dim) / 100) }
                }
            }
        }
        // [tinted-bubbles] Tinted bubbles show their slice of the picture as it fills this preview.
        .coordinateSpace(.named(ChatGround.space))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .clipped()
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: Backdrop.pictureReady)) { _ in ready &+= 1 }
    }
}

/// Three rows as the Bots list draws them, with real Hermes bot faces (demo bots Otto, Ivy, Wren).
private struct AppRowsPreview: View {
    private static var rows: [(profile: String, name: String, line: String, time: String)] = [
        ("otto", "Otto", String(localized: "Drafted release notes for build 1275."), "9:41"),
        ("ivy", "Ivy", String(localized: "Weekly metrics are saved in Files."), "9:12"),
        ("wren", "Wren", String(localized: "Here’s the revised onboarding copy."), "8:05"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.rows, id: \.profile) { row in
                HStack(spacing: dp(12)) {
                    HeadImage(head: Head.defaultHead(profile: row.profile), size: dp(36))
                    VStack(alignment: .leading, spacing: dp(2)) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.name).font(Font.inkBot(.headline)).foregroundStyle(Color.inkBotLabel)
                            Spacer(minLength: 8)
                            Text(row.time).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        }
                        Text(row.line).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
                    }
                }
                .padding(.horizontal, dp(14))
                .padding(.vertical, dp(8))
            }
        }
    }
}
