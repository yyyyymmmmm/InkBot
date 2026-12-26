#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// A second view of the tools already in this window's sidebar. Keep the route ID even for
/// plug-ins, which have a place tag for the current run but no entry in the tab editor.
struct MacTool: Identifiable {
    let id: String
    let title: String
    let group: String
    let symbol: UIImage?
    let tint: UIColor
    let status: MoreRowStatus?
    let dimmed: Bool
    let movable: Bool
    let current: Bool
    let keywords: [String]

    static func tools(ids: [String], sections: [MoreSection], details: [String: String],
                      movable: Set<String>, current: Int?, openClaw: Bool = false) -> [Self] {
        var available: [String: Self] = [:]
        let wanted = Set(ids)
        for section in sections {
            for row in section.rows() where wanted.contains(row.id) && row.card == nil && available[row.id] == nil {
                let detail = details[row.id].map { MoreRowStatus(text: $0, isIssue: false, spoken: $0) }
                let aliases = openClaw ? SettingsSearch.openClawMoreKeywords[row.id] ?? [] : []
                available[row.id] = Self(id: row.id, title: row.title, group: section.header ?? String(localized: "Tools"),
                    symbol: MoreLauncher.symbol(row), tint: InkBotPalette.label,
                    status: row.status?() ?? detail, dimmed: row.dimmed, movable: movable.contains(row.id),
                    current: current == PagesTabs.placeTag(row.id),
                    keywords: MorePages.keywords(for: row.id) + (MoreSearch.pageKeywords[row.id] ?? []) + aliases)
            }
        }
        return ids.compactMap { available.removeValue(forKey: $0) }
    }

    static func matching(_ tools: [Self], query: String) -> [Self] {
        guard !MoreSearch.normalize(query).isEmpty else { return tools }
        let items = tools.map { tool in
            MoreSearch.Item(id: tool.id, title: tool.title, detail: tool.group, keywords: tool.keywords)
        }
        let byID = Dictionary(uniqueKeysWithValues: tools.map { ($0.id, $0) })
        return MoreSearch.rank(items, query: query).compactMap { byID[$0.id] }
    }
}

struct MacToolsPanel: View {
    enum Action { case close, open(String), move(String) }
    let tools: [MacTool]
    let perform: (Action) -> Void

    @AppStorage("InkBotMacToolsList") private var list = false
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var filtering: Bool

    static func present(tools: [MacTool], from host: UIViewController, choose: @escaping (Action) -> Void) {
        guard !tools.isEmpty, host.presentedViewController == nil else { return }
        let panel = UIHostingController(rootView: MacToolsPanel(tools: tools, perform: { _ in }))
        panel.rootView = MacToolsPanel(tools: tools) { [weak panel] action in
            guard let panel, panel.presentingViewController != nil, !panel.isBeingDismissed else { return }
            if case .close = action { panel.inkBotHidePanel(); return }
            panel.dismiss(animated: false) { choose(action) }
        }
        panel.modalPresentationStyle = .overFullScreen
        panel.view.backgroundColor = .clear
        panel.view.accessibilityViewIsModal = true
        host.inkBotShowPanel(panel)
    }

    var body: some View {
        let results = MacTool.matching(tools, query: query)
        let chosen = results.first(where: { $0.id == selection })?.id ?? (query.isEmpty ? nil : results.first?.id)
        GeometryReader { geometry in
            let narrow = geometry.size.width < dp(705)
            ZStack {
                Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { perform(.close) }.accessibilityHidden(true)
                VStack(spacing: dp(20)) {
                    header(narrow: narrow)
                    ScrollViewReader { scroll in
                        search(results, selection: chosen, scroll: scroll)
                        ScrollView {
                            if results.isEmpty {
                                ContentUnavailableView.search(text: query)
                            } else {
                                content(results, selected: chosen, list: list || narrow).id(0)
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .onChange(of: query) {
                            selection = nil
                            scroll.scrollTo(0, anchor: .top)
                        }
                    }
                }
                .padding(dp(28))
                .frame(width: min(dp(812), max(1, geometry.size.width - dp(48))),
                       height: min(dp(774), max(1, geometry.size.height - dp(68))))
                .background(Color(uiColor: InkBotPalette.lifted), in: RoundedRectangle(cornerRadius: dp(28)))
                .shadow(color: .black.opacity(0.18), radius: dp(32), y: dp(12))
                .accessibilityIdentifier("mac-tools.panel")
            }
        }
        .foregroundStyle(Color.inkBotLabel)
        .buttonStyle(.plain)
        .onAppear { filtering = true }
        .accessibilityAction(.escape) { perform(.close) }
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: dp(12)) {
            Text("All Tools").font(Font.inkBot(.title2, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if !narrow {
                InkBotSegmentedPicker(String(localized: "View"), options: [(String(localized: "Grid"), false), (String(localized: "List"), true)], selection: $list, keepsLabelsWhole: true)
                    .frame(width: dp(132))
                    .accessibilityIdentifier("mac-tools.layout")
            }
            Button { perform(.close) } label: {
                Image(systemName: "xmark").font(Font.inkBot(.subheadline, weight: .semibold))
                    .frame(width: dp(34), height: dp(34)).background(Color.inkBotFill3, in: Circle())
            }
            .keyboardShortcut(.cancelAction).help("Close").accessibilityLabel("Close")
        }
    }

    private func search(_ results: [MacTool], selection chosen: String?, scroll: ScrollViewProxy) -> some View {
        HStack(spacing: dp(10)) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.inkBotLabel2)
            TextField("Filter tools", text: $query)
                .textFieldStyle(.plain).focused($filtering)
                .accessibilityIdentifier("mac-tools.search")
                .onSubmit { if let id = chosen ?? results.first?.id { perform(.open(id)) } }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard !results.isEmpty else { return .ignored }
                    let step = press.key == .upArrow ? -1 : 1
                    let start = results.firstIndex { $0.id == chosen } ?? (step > 0 ? -1 : 0)
                    let id = results[(start + step + results.count) % results.count].id
                    selection = id
                    scroll.scrollTo(id)
                    return .handled
                }
            if !query.isEmpty {
                Button { query = ""; filtering = true } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: dp(32), height: dp(32)).contentShape(Rectangle())
                }
                    .foregroundStyle(Color.inkBotLabel2).accessibilityLabel("Clear search")
            }
        }
        .font(Font.inkBot(.body))
        .padding(.horizontal, dp(16)).frame(minHeight: dp(46))
        .background(Color.inkBotFill3, in: RoundedRectangle(cornerRadius: dp(14)))
    }

    private func content(_ results: [MacTool], selected: String?, list: Bool) -> some View {
        let grouped = MoreSearch.normalize(query).isEmpty
        let groups = grouped ? results.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } } : [""]
        let columns = list ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: dp(208)), spacing: dp(12))]
        return VStack(alignment: .leading, spacing: dp(24)) {
            ForEach(groups, id: \.self) { name in
                VStack(alignment: .leading, spacing: dp(10)) {
                    if grouped {
                        Text(name).font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
                            .accessibilityAddTraits(.isHeader)
                    }
                    LazyVGrid(columns: columns, spacing: list ? dp(4) : dp(12)) {
                        ForEach(results.filter { !grouped || $0.group == name }) { tool in
                            Tile(tool: tool, list: list, selected: selected == tool.id, perform: perform)
                        }
                    }
                }
            }
        }
        .padding(dp(2))
    }

    private struct Tile: View {
        let tool: MacTool
        let list: Bool
        let selected: Bool
        let perform: (Action) -> Void
        @State private var hovering = false

        private var title: some View {
            HStack(alignment: .firstTextBaseline, spacing: InkBotSpacing.fieldGap) {
                Text(tool.title).font(Font.inkBot(.body, weight: .medium)).multilineTextAlignment(.leading)
                if tool.current { Image(systemName: "checkmark").foregroundStyle(Color.inkBotTint) }
            }
        }

        @ViewBuilder private var status: some View {
            if let status = tool.status {
                Text(status.text).font(Font.inkBot(.footnote)).multilineTextAlignment(.leading)
                    .foregroundStyle(status.isIssue ? Color.inkBotRed : Color.inkBotLabel2)
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: dp(list ? 10 : 17))
            ZStack(alignment: list ? .trailing : .topTrailing) {
                Button { perform(.open(tool.id)) } label: {
                    let layout = list ? AnyLayout(HStackLayout(spacing: dp(14))) : AnyLayout(VStackLayout(alignment: .leading, spacing: dp(14)))
                    layout {
                        if let symbol = tool.symbol {
                            Image(uiImage: symbol).resizable().scaledToFit()
                                .frame(width: dp(list ? 23 : 28), height: dp(list ? 23 : 28))
                                .foregroundStyle(Color(uiColor: tool.tint)).accessibilityHidden(true)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: dp(8)) {
                                title.fixedSize()
                                Spacer(minLength: 0)
                                status.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: InkBotSpacing.titleGap) {
                                title
                                status
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, (list || tool.symbol == nil) && tool.movable ? dp(36) : 0)
                    }
                    .foregroundStyle(tool.dimmed ? Color.inkBotLabel2 : Color.inkBotLabel)
                    .padding(.horizontal, dp(list ? 12 : 17))
                    .padding(.vertical, dp(list ? 9 : 17))
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityIdentifier("mac-tools.open." + tool.id)
                .accessibilityLabel(tool.title).accessibilityValue(tool.status?.spoken ?? "")
                .accessibilityAddTraits(tool.current ? .isSelected : [])
                if tool.movable {
                    let hint = String(localized: "Move \(tool.title) to Places")
                    Button { perform(.move(tool.id)) } label: {
                        Image(systemName: "pin").font(Font.inkBot(.callout))
                            .frame(width: dp(36), height: dp(36)).contentShape(Rectangle())
                    }
                    .foregroundStyle(Color.inkBotLabel2).padding(dp(list ? 3 : 6))
                    .help(hint).accessibilityLabel(hint).accessibilityIdentifier("mac-tools.move." + tool.id)
                }
            }
            .background(selected ? Color.inkBotAccentSoft : hovering ? Color.inkBotControlHover : list ? Color.clear : Color.inkBotFill3, in: shape)
            .overlay(shape.strokeBorder(selected ? Color.inkBotSelectionRing : list ? .clear : Color.inkBotStroke, lineWidth: InkBotShape.hairline).allowsHitTesting(false))
            .onHover { hovering = $0 }
        }
    }
}
#endif
