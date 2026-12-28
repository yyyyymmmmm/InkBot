import SwiftUI

extension InkBotTheme {
    var cover: String { "theme-" + id }

    func titleFont(_ style: Font.TextStyle, weight: Font.Weight) -> Font {
        switch heading {
        case .standard: Font.inkBot(style, weight: weight)
        case .serif: Font.inkBotSystem(style, design: .serif, weight: weight)
        case .rounded: Font.inkBotSystem(style, design: .rounded, weight: weight)
        case .bold: Font.inkBot(style, weight: weight == .semibold ? .bold : .semibold)
        }
    }
}

struct InkBotThemePicker: View {
    let inline: Bool

    init(inline: Bool = false) { self.inline = inline }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @State private var group = InkBotThemeGroup.category(of: Theme.shared.state.skinID)
    @State private var offsets: [InkBotThemeGroup: CGFloat] = [:]
    @State private var position = ScrollPosition(idType: String.self)

    private let gallery = InkBotThemeGroup.gallery
    private var palette: InkBotTonePalette { .mode(dark: scheme == .dark) }
    private var accent: Color { Color(uiColor: palette.seeds.primary.uiColor) }
    private var selected: String { Theme.shared.state.skinID }
    private var index: Int { gallery.firstIndex { $0.id == selected } ?? 0 }
    private var name: String { label(gallery[index]) }

    private func label(_ skin: Skin) -> String {
        skin.id == SkinCatalog.defaultID ? String(localized: "InkBot Default") : skin.label
    }

    private func select(_ id: String) {
        guard id != selected else { return }
        let target = InkBotThemeGroup.category(of: id)
        if group != target { group = target }
        if !DeviceWord.isMac { Haptics.play(.selection) }
        Theme.shared.choosePalette(id)
    }

    private func step(_ delta: Int) {
        select(gallery[(index + gallery.count + delta) % gallery.count].id)
    }

    var body: some View {
        let _ = Theme.touch()
        #if targetEnvironment(macCatalyst)
        if inline {
            inlineGallery
        } else {
            fullGallery
        }
        #else
        fullGallery
        #endif
    }

    #if targetEnvironment(macCatalyst)
    /// The surrounding Settings list owns scrolling. Keep the preview, controls
    /// and all swatches in one row so changing category never nests two lists.
    private var inlineGallery: some View {
        VStack(spacing: 10) {
            chatPreview(height: 134)
                .focusable()
                .onKeyPress(.leftArrow) { step(direction == .leftToRight ? -1 : 1); return .handled }
                .onKeyPress(.rightArrow) { step(direction == .leftToRight ? 1 : -1); return .handled }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    categories.fixedSize()
                    Spacer(minLength: 6)
                    selectionTitle.fixedSize()
                }
                VStack(spacing: 6) {
                    categories
                    selectionTitle
                }
            }
            ThemeCardLayout(minimumWidth: typeSize.isAccessibilitySize ? 172 : 98, maxColumns: 5, spacing: 12) {
                ForEach(gallery.filter { InkBotThemeGroup.category(of: $0.id) == group }) { skin in
                    card(skin)
                }
            }
            .accessibilityIdentifier("themes.grid")
        }
        .padding(.vertical, 10)
        .tint(accent)
        .onChange(of: selected) { _, id in group = InkBotThemeGroup.category(of: id) }
    }

    private var categories: some View {
        InkBotSegmentedPicker(String(localized: "Theme"), options: InkBotThemeGroup.allCases.map { ($0.title, $0) },
                              selection: $group, ticks: false, keepsLabelsWhole: true)
            .labelsHidden()
            .accessibilityIdentifier("themes.categories")
    }
    #endif

    private var fullGallery: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 640 && !typeSize.isAccessibilitySize
            let height = proxy.size.height
            let inset: CGFloat = proxy.size.width < 360 ? 14 : 20
            let layout = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 6))
            layout {
                if height > 330 || wide {
                    preview(height: wide ? min(234, height * 0.65) : min(238, max(145, height * 0.32)))
                        .frame(maxWidth: wide ? 360 : .infinity)
                }
                VStack(spacing: 0) {
                    InkBotSegmentedPicker(String(localized: "Theme"),
                                          options: InkBotThemeGroup.allCases.map { ($0.title, $0) }, selection: $group)
                        .accessibilityIdentifier("themes.categories")
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                    cards
                }
            }
            .padding(.top, 8)
            .padding(.horizontal, inset - 4)
            .frame(maxWidth: 1080)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color(uiColor: palette.seeds.foreground.uiColor))
        .tint(accent)
        .background(Color(uiColor: palette.seeds.background.uiColor).ignoresSafeArea())
    }

    private func preview(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            chatPreview(height: height)
            selectionTitle
        }
        .padding(.horizontal, 4)
    }

    private func chatPreview(height: CGFloat) -> some View {
        ThemePager(ids: gallery.map(\.id), index: index, step: step)
            .frame(height: height)
            .clipShape(.rect(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color(uiColor: palette.line.uiColor),
                                                                     lineWidth: InkBotShape.hairline))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Chat Preview"))
            .accessibilityValue(name)
            .accessibilityIdentifier("themes.preview")
            .accessibilityAdjustableAction { change in
                switch change {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
    }

    private var selectionTitle: some View {
        HStack(spacing: 0) {
            arrow(forward: false)
            HStack(spacing: 8) {
                Text(name)
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                if !inline && !typeSize.isAccessibilitySize {
                    Text(verbatim: "\(index + 1) / \(gallery.count)")
                        .font(Font.inkBot(.footnote))
                        .monospacedDigit()
                        .foregroundStyle(Color(uiColor: palette.settingsHint.uiColor))
                        .fixedSize()
                }
            }
            .frame(maxWidth: 190)
            .contentTransition(.opacity)
            .animation(InkBotMotion.sandEase(), value: selected)
            arrow(forward: true)
        }
    }

    private func arrow(forward: Bool) -> some View {
        Button { step(forward ? 1 : -1) } label: {
            Image(systemName: forward ? "chevron.forward" : "chevron.backward")
                .font(Font.inkBot(.footnote, weight: .semibold))
                .foregroundStyle(Color(uiColor: palette.settingsHint.uiColor))
                .frame(width: 44, height: DeviceWord.isMac && !typeSize.isAccessibilitySize ? MacForm.settingsRowHeight : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(forward ? String(localized: "Next Theme") : String(localized: "Previous Theme"))
        .accessibilityIdentifier(forward ? "themes.next" : "themes.previous")
    }

    private var cards: some View {
        let section = group
        return ScrollView {
            ThemeCardLayout(minimumWidth: typeSize.isAccessibilitySize ? 275 : 130, maxColumns: 3, spacing: 16) {
                ForEach(gallery.filter { InkBotThemeGroup.category(of: $0.id) == section }) { skin in
                    card(skin).id(skin.id)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 4)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            max(0, (geo.contentOffset.y + geo.contentInsets.top).rounded())
        } action: { _, y in
            offsets[section] = y
        }
        .onAppear {
            if section == InkBotThemeGroup.category(of: selected) {
                position.scrollTo(id: selected)
            } else {
                position.scrollTo(y: offsets[section] ?? 0)
            }
        }
        .onChange(of: selected) { _, id in
            if InkBotThemeGroup.category(of: id) == section {
                InkBotMotion.withAnimation(.easeOut(duration: InkBotMotion.pane)) { position.scrollTo(id: id) }
            }
        }
        .accessibilityIdentifier("themes.grid")
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard value.startLocation.x > 12, abs(value.translation.width) > max(48, abs(value.translation.height) * 1.6) else { return }
            let groups = InkBotThemeGroup.allCases
            let delta = (value.translation.width < 0) == (direction == .leftToRight) ? 1 : -1
            guard let i = groups.firstIndex(of: group), groups.indices.contains(i + delta) else { return }
            Haptics.play(.selection)
            group = groups[i + delta]
        })
        .id(section)
        .transition(.opacity.animation(InkBotMotion.sandEase()))
    }

    private func card(_ skin: Skin) -> some View {
        let picked = selected == skin.id
        let shape = RoundedRectangle(cornerRadius: inline ? 11 : 18, style: .continuous)
        return Button {
            select(skin.id)
        } label: {
            VStack(spacing: 8) {
                Color.clear
                    .aspectRatio(inline ? 2.0 : 1.32, contentMode: .fit)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay { InkBotThemeSample(id: skin.id, miniature: true) }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(picked ? accent : Color(uiColor: palette.line.uiColor),
                                                lineWidth: picked ? 2 : InkBotShape.hairline))
                    .overlay(alignment: .topTrailing) {
                        if picked && !inline {
                            Image(systemName: "checkmark")
                                .font(Font.inkBotSystem(size: 12, weight: .bold))
                                .foregroundStyle(Color(uiColor: palette.onAccent.uiColor))
                                .frame(width: 22, height: 22)
                                .background(accent, in: Circle())
                                .overlay(Circle().stroke(Color(uiColor: palette.seeds.background.uiColor), lineWidth: 2))
                                .padding(10)
                                .transition(InkBotMotion.reduced ? .identity : .scale.combined(with: .opacity))
                        }
                    }
                Text(label(skin))
                    .font(Font.inkBot(inline ? .footnote : .subheadline, weight: picked ? .semibold : .medium))
                    .foregroundStyle(picked ? accent : Color(uiColor: palette.seeds.foreground.uiColor))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            .animation(InkBotMotion.Spring.snappy.animation(), value: picked)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(skin))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier(skin.id == SkinCatalog.defaultID ? "themes.default" : "themes." + skin.id)
    }
}

/// Only the current sample and its neighbours participate in a drag. Never persist in-flight values.
private struct ThemePager: View {
    let ids: [String]
    let index: Int
    let step: (Int) -> Void
    @Environment(\.layoutDirection) private var direction
    @GestureState(resetTransaction: Transaction(animation: InkBotMotion.Spring.snappy.animation())) private var drag: CGFloat = 0

    var body: some View {
        let sign: CGFloat = direction == .leftToRight ? 1 : -1
        let pages = [-1, 0, 1].map { ids[(index + $0 + ids.count) % ids.count] }
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                ForEach(pages, id: \.self) { id in
                    let slot = (pages.firstIndex(of: id) ?? 1) - 1
                    InkBotThemeSample(id: id, miniature: false)
                        .offset(x: CGFloat(slot) * width * sign)
                        .transition(.opacity)
                }
            }
            .animation(InkBotMotion.Spring.snappy.animation(), value: index)
            .offset(x: InkBotMotion.reduced ? 0 : min(width, max(-width, drag)))
            .frame(width: width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 10)
                .updating($drag) { value, amount, _ in
                    if abs(value.translation.width) > abs(value.translation.height) { amount = value.translation.width }
                }
                .onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > max(18, abs(value.translation.height)),
                          abs(dx) > width * 0.2 || abs(value.predictedEndTranslation.width) > width * 0.45 else { return }
                    step(dx * sign < 0 ? 1 : -1)
                })
        }
    }
}
