import SwiftUI

// https://stringers.io/motion/code/swiftui/swipe-to-action-spring-row.swift
// Interactive geometry only. The demo's scripted destructive actions never drive app data.
// Only the visible action changes. Keep longer descriptions for VoiceOver, menus and confirmations.
enum SwipeTitle {
    private static let chinese = [
        "历史会话": "历史", "新建聊天": "新建", "立即运行": "运行", "已读取": "已读",
        "标为已读": "已读", "标为未读": "未读", "取消固定": "取消", "取消收藏": "取消",
        "取消静音": "响铃", "取消归档": "恢复", "会话工具…": "工具", "智能体信息": "详情",
        "群聊信息": "详情", "重命名": "改名", "未完成": "重开", "安排日期": "安排",
        "退出登录": "退出", "复制 URL": "复制", "修复 CI": "修复", "解除阻止": "解除",
        "标记为就绪": "就绪", "重新打开": "重开"
    ]

    static func short(_ title: String) -> String {
        chinese[title] ?? title
    }
}

private enum SwipeMotion {
    static let open = Animation.spring(response: 0.36, dampingFraction: 0.80)
    static let close = Animation.spring(response: 0.36, dampingFraction: 0.84)
    static let commit = Animation.spring(response: 0.40, dampingFraction: 0.86)
    static let threshold: CGFloat = 72
    static func width(_ count: Int, in available: CGFloat) -> CGFloat {
        min(available * 0.80, 18 + CGFloat(count) * 66 + CGFloat(count - 1) * 6)
    }
    static func shouldOpen(distance: CGFloat, base: CGFloat, width: CGFloat) -> Bool {
        distance > (base > 0 ? width * 0.7 : min(threshold, width * 0.55))
    }
    static func rubber(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        if x < 0 { return x * 0.15 }
        return x <= limit ? x : limit + (x - limit) * 0.5
    }
    static func full(_ x: CGFloat, open: CGFloat, width: CGFloat) -> Bool {
        x > max(open + 44, width * 0.8)
    }
    static var enabled: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && !InkBotMotion.reduced && !InkBotAccessibility.assistiveTouching
    }
}

extension UISwipeActionsConfiguration {
    @MainActor func shortTitles() -> Self {
        if !InkBotAccessibility.assistiveTouching {
            for action in actions { action.title = action.title.map(SwipeTitle.short) }
        }
        return self
    }
}

extension UICollectionLayoutListConfiguration {
    @MainActor mutating func springRows(in list: UICollectionView?) {
        guard let list, let leading = leadingSwipeActionsConfigurationProvider,
              let trailing = trailingSwipeActionsConfigurationProvider else { return }
        guard SwipeMotion.enabled else {
            leadingSwipeActionsConfigurationProvider = { leading($0)?.shortTitles() }
            trailingSwipeActionsConfigurationProvider = { trailing($0)?.shortTitles() }
            return
        }
        SpringRowPan.install(on: list) { path, start in
            start ? leading(path) : trailing(path)
        }
        leadingSwipeActionsConfigurationProvider = nil
        trailingSwipeActionsConfigurationProvider = nil
    }
}

@MainActor
final class SpringRowPan: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    typealias Provider = (IndexPath, Bool) -> UISwipeActionsConfiguration?
    private var provider: Provider?
    private var row: Row?
    private let owner = SwipeOwner()

    static func dismissAll(animated: Bool = true) {
        SwipeOwner.current?.close?(animated)
    }
    private weak var pendingCell: UIView?
    private var pendingConfig: UISwipeActionsConfiguration?
    private var sign: CGFloat = 1
    private var base: CGFloat = 0
    private var raw: CGFloat = 0

    static func install(on list: UIScrollView, provider: @escaping Provider) {
        guard SwipeMotion.enabled else { return }
        if let existing = list.gestureRecognizers?.compactMap({ $0 as? SpringRowPan }).first {
            existing.provider = provider
            return
        }
        let pan = SpringRowPan(target: nil, action: nil)
        pan.provider = provider
        pan.delegate = pan
        pan.maximumNumberOfTouches = 1
        pan.addTarget(pan, action: #selector(handle))
        list.addGestureRecognizer(pan)
        list.panGestureRecognizer.require(toFail: pan)
        let tap = UITapGestureRecognizer(target: pan, action: #selector(dismissRow))
        tap.delegate = pan
        list.addGestureRecognizer(tap)
    }

    private func target(at point: CGPoint) -> (UIView, IndexPath)? {
        if let list = view as? UITableView, !list.isEditing, let path = list.indexPathForRow(at: point),
           let cell = list.cellForRow(at: path) { return (cell, path) }
        if let list = view as? UICollectionView, !list.isEditing, let path = list.indexPathForItem(at: point),
           let cell = list.cellForItem(at: path), cell.bounds.width > list.bounds.width * 0.65 {
            return (cell, path)
        }
        return nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self else {
            guard let row else { return false }
            return !row.rail.bounds.contains(gestureRecognizer.location(in: row.rail))
        }
        let v = velocity(in: view)
        let point = location(in: view)
        let start = point.x - translation(in: view).x
        guard let view, abs(v.x) > 1.3 * abs(v.y), start > 20, start < view.bounds.width - 20,
              let (cell, path) = target(at: CGPoint(x: start, y: point.y)) else { return false }
        if row?.cell === cell { return true }
        let direction: CGFloat = v.x > 0 ? 1 : -1
        let leading = (direction > 0) != (view.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        guard let config = provider?(path, leading), !config.actions.isEmpty else { return false }
        pendingCell = cell
        pendingConfig = config
        sign = direction
        return true
    }

    @objc private func dismissRow() { clear(animated: true) }

    private func clear(animated: Bool = false) {
        owner.release()
        let old = row
        row = nil
        old?.close(animated: animated)
    }

    @objc private func handle() {
        if state == .began {
            if let cell = pendingCell, let config = pendingConfig {
                clear()
                owner.claim(cell) { [weak self] animated in self?.clear(animated: animated) }
                row = Row(cell: cell, config: config, sign: sign) { [weak self] index in
                    self?.activate(index)
                }
                row?.rail.detached = { [weak self] in self?.clear() }
            }
            pendingCell = nil
            pendingConfig = nil
            base = row?.distance ?? 0
        }
        guard let row, let cell = row.cell else { clear(); return }
        raw = base + sign * translation(in: view).x
        switch state {
        case .began, .changed:
            let full = row.config.performsFirstActionWithFullSwipe && row.config.actions.first?.style != .destructive && SwipeMotion.full(raw, open: row.width, width: cell.bounds.width)
            row.draw(SwipeMotion.rubber(raw, limit: row.width), full: full)
        case .ended:
            if row.full { activate(0) }
            else if SwipeMotion.shouldOpen(distance: row.distance, base: base, width: row.width) {
                if InkBotMotion.reduced { row.draw(row.width) }
                else { UIView.animate(SwipeMotion.open) { row.draw(row.width) } }
            } else { dismissRow() }
        default: clear(animated: true)
        }
    }

    private func activate(_ index: Int) {
        guard let row, let cell = row.cell, cell.window != nil, row.config.actions.indices.contains(index) else { clear(); return }
        let action = row.config.actions[index]
        owner.release()
        self.row = nil
        row.close(animated: true, committed: true)
        action.handler(action, cell) { _ in }
    }

    private final class Rail: UIView {
        var detached: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detached?() }
        }
    }

    @MainActor private final class Row {
        weak var cell: UIView?
        weak var content: UIView?
        let rail = Rail()
        let config: UISwipeActionsConfiguration
        let sign: CGFloat
        let width: CGFloat
        private let clipped: Bool
        private let accessible: Bool
        // UICollectionViewListCell lays its contentView back into the cell bounds during
        // layout. Move a separate presentation copy, never the view owned by the list.
        private let face: UIView?
        private let origin: CGFloat
        private let opacity: CGFloat
        private(set) var distance: CGFloat = 0
        private(set) var full = false

        init(cell: UIView, config: UISwipeActionsConfiguration, sign: CGFloat, tap: @escaping (Int) -> Void) {
            self.cell = cell
            self.config = config
            self.sign = sign
            width = SwipeMotion.width(config.actions.count, in: cell.bounds.width)
            content = (cell as? UITableViewCell)?.contentView ?? (cell as? UICollectionViewCell)?.contentView
            origin = content?.bounds.origin.x ?? 0
            face = content?.snapshotView(afterScreenUpdates: false)
            opacity = content?.alpha ?? 1
            clipped = cell.clipsToBounds
            accessible = cell.isAccessibilityElement
            cell.clipsToBounds = true
            cell.isAccessibilityElement = false
            if let face, let content {
                face.frame = content.frame
                face.isUserInteractionEnabled = false
                face.accessibilityElementsHidden = true
                cell.addSubview(face)
                content.alpha = 0
            }
            cell.addSubview(rail)
            rail.clipsToBounds = true
            for (index, action) in config.actions.enumerated() {
                var style = UIButton.Configuration.filled()
                style.title = action.title.map(SwipeTitle.short)
                style.titleLineBreakMode = .byTruncatingTail
                style.imagePadding = 2
                style.preferredSymbolConfigurationForImage = .init(pointSize: 12, weight: .semibold)
                style.cornerStyle = .capsule
                let fill = action.backgroundColor ?? (action.style == .destructive ? .systemRed : .systemGray)
                style.baseBackgroundColor = action.style == .destructive || fill == .systemRed
                    ? fill : UIColor(Color(uiColor: fill).mix(with: .black, by: 0.18))
                style.contentInsets = .init(top: 0, leading: 4, bottom: 0, trailing: 4)
                let button = UIButton(configuration: style, primaryAction: UIAction { _ in tap(index) })
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.titleLabel?.minimumScaleFactor = 0.7
                button.accessibilityLabel = action.accessibilityLabel ?? action.title
                button.clipsToBounds = true
                rail.addSubview(button)
                Self.updateTitle(on: button, image: action.image)
                button.registerForTraitChanges([UITraitPreferredContentSizeCategory.self, ThemeGenerationTrait.self]) {
                    [image = action.image] (button: UIButton, _: UITraitCollection) in
                    Self.updateTitle(on: button, image: image)
                }
            }
        }

        private static func updateTitle(on button: UIButton, image: UIImage?) {
            guard var style = button.configuration else { return }
            let font = InkBotFont.scaled(13, weight: .semibold, like: .footnote,
                                     category: button.traitCollection.preferredContentSizeCategory)
            let textWidth = ((style.title ?? "") as NSString).size(withAttributes: [.font: font]).width
            style.image = textWidth <= 36 ? image : nil
            style.titleTextAttributesTransformer = .init { input in
                var output = input
                output.font = font
                return output
            }
            button.configuration = style
        }

        func draw(_ x: CGFloat, full: Bool = false) {
            guard let cell else { return }
            distance = x
            self.full = full
            let r = max(0, x)
            if let face, face.superview != nil {
                face.transform = CGAffineTransform(translationX: sign * x, y: 0)
            } else {
                content?.bounds.origin.x = origin - sign * x
            }
            let h = min(44, cell.bounds.height)
            let available = max(0, r - 18)
            let gap = 6 * min(1, available / 60)
            let count = rail.subviews.count
            let body = max(0, available - CGFloat(count - 1) * gap)
            rail.frame = CGRect(x: sign > 0 ? 10 : cell.bounds.width - 10 - available, y: (cell.bounds.height - h) / 2, width: available, height: h)
            var offset: CGFloat = 0
            for (index, button) in rail.subviews.enumerated() {
                let w = full ? (index == 0 ? available : 0) : body / CGFloat(count)
                button.frame = CGRect(x: sign > 0 ? offset : available - offset - w, y: 0, width: w, height: h)
                offset += gap + w
            }
        }

        func close(animated: Bool, committed: Bool = false) {
            rail.detached = nil
            rail.isUserInteractionEnabled = false
            cell?.isAccessibilityElement = accessible
            // Restore the live row immediately, even if it gets reused before the
            // spring finishes. The live row springs back from the copy’s last position.
            if let face {
                content?.alpha = opacity
                face.removeFromSuperview()
            }
            cell?.clipsToBounds = clipped
            if animated && !InkBotMotion.reduced {
                content?.bounds.origin.x = origin - sign * distance
                UIView.animate(committed ? SwipeMotion.commit : SwipeMotion.close) {
                    self.draw(0)
                } completion: { [weak rail] in
                    rail?.removeFromSuperview()
                }
            } else {
                draw(0)
                rail.removeFromSuperview()
            }
        }
    }
}

extension View {
    func springSwipeActions<Actions: View>(
        edge: HorizontalEdge = .trailing, onFullSwipe: (() -> Void)? = nil,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        modifier(SpringSwipeModifier(edge: edge, fullAction: onFullSwipe, actions: actions()))
    }
}

private struct SpringSwipeModifier<Actions: View>: ViewModifier {
    let edge: HorizontalEdge
    let fullAction: (() -> Void)?
    let actions: Actions
    @Environment(\.layoutDirection) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.editMode) private var editMode
    @State private var distance: CGFloat = 0
    @State private var base: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var owner = SwipeOwner()

    private var sign: CGFloat { (edge == .leading) == (layout == .leftToRight) ? 1 : -1 }

    @ViewBuilder func body(content: Content) -> some View {
        if !SwipeMotion.enabled || reduced || voiceOver || editMode?.wrappedValue.isEditing == true {
            content.swipeActions(edge: edge, allowsFullSwipe: fullAction != nil) { actions }
        } else {
            Group(subviews: actions) { buttons in
                if buttons.isEmpty {
                    content
                } else {
                    let stop = SwipeMotion.width(buttons.count, in: width)
                    let available = max(0, distance - 18)
                    let gap = 6 * min(1, available / 60)
                    let bodyWidth = max(0, available - gap * CGFloat(buttons.count - 1))
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .offset(x: sign * distance)
                        .background(SwipeAnchor(owner: owner))
                        .overlay {
                            if distance > 0 {
                                Color.clear.contentShape(Rectangle()).onTapGesture { close() }
                            }
                        }
                        .overlay(alignment: edge == .leading ? .leading : .trailing) {
                            HStack(spacing: gap) {
                                ForEach(Array(buttons.indices), id: \.self) { i in
                                    let index = edge == .leading ? i : buttons.count - 1 - i
                                    buttons[index]
                                        .buttonStyle(SwipePillStyle(close: close))
                                        .frame(width: bodyWidth / CGFloat(buttons.count))
                                        .clipped()
                                }
                            }
                            .padding(edge == .leading ? .leading : .trailing, 10)
                            .allowsHitTesting(distance > 0)
                            .accessibilityHidden(distance == 0)
                        }
                        .clipped()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                        .gesture(RowDrag(sign: sign, open: distance > 0) { state, delta in
                            if state == .began {
                                owner.claim(owner.anchor) { animated in close(animated: animated) }
                                base = distance
                            }
                            guard SwipeOwner.current === owner else { return }
                            let raw = base + delta
                            switch state {
                            case .began, .changed: distance = SwipeMotion.rubber(raw, limit: stop)
                            case .ended:
                                if let fullAction, SwipeMotion.full(raw, open: stop, width: width) {
                                    close()
                                    fullAction()
                                } else if SwipeMotion.shouldOpen(distance: distance, base: base, width: stop) {
                                    InkBotMotion.withAnimation(reduced ? nil : SwipeMotion.open) { distance = stop }
                                } else { close() }
                            default: close()
                            }
                        })
                        .onDisappear { owner.release(); distance = 0 }
                }
            }
        }
    }

    private func close() { close(animated: true) }

    private func close(animated: Bool) {
        owner.release()
        InkBotMotion.withAnimation(reduced || !animated ? nil : SwipeMotion.close) { distance = 0 }
    }
}

// Use the actual row bounds, even when SwiftUI hosts several rows in one view.
private struct SwipeAnchor: UIViewRepresentable {
    let owner: SwipeOwner
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        owner.anchor = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { owner.anchor = view }
}

@MainActor private final class SwipeOwner: NSObject, UIGestureRecognizerDelegate {
    static weak var current: SwipeOwner?
    weak var anchor: UIView?
    var close: ((Bool) -> Void)?
    private weak var scroll: UIScrollView?
    private lazy var outside = UITapGestureRecognizer(target: self, action: #selector(dismiss))

    func claim(_ view: UIView?, _ action: @escaping (Bool) -> Void) {
        if Self.current !== self { Self.current?.close?(false) }
        release()
        Self.current = self
        close = action
        anchor = view
        outside.delegate = self
        outside.cancelsTouchesInView = false
        view?.window?.addGestureRecognizer(outside)
        var parent = view?.superview
        while let host = parent {
            if let list = host as? UIScrollView {
                scroll = list
                list.panGestureRecognizer.addTarget(self, action: #selector(scrolled(_:)))
                break
            }
            parent = host.superview
        }
        NotificationCenter.default.addObserver(self, selector: #selector(deactivate),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let anchor else { return true }
        return !anchor.bounds.contains(touch.location(in: anchor))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func dismiss() { close?(true) }
    @objc private func deactivate() { close?(false) }
    @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { close?(false) }
    }

    func release() {
        outside.view?.removeGestureRecognizer(outside)
        scroll?.panGestureRecognizer.removeTarget(self, action: #selector(scrolled(_:)))
        scroll = nil
        NotificationCenter.default.removeObserver(self)
        close = nil
        if Self.current === self { Self.current = nil }
    }
}

private struct SwipePillStyle: PrimitiveButtonStyle {
    let close: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            close()
            configuration.trigger()
        } label: {
            configuration.label
                .font(Font.inkBot(.footnote, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.mini)
    }
}

private struct RowDrag: UIGestureRecognizerRepresentable {
    let sign: CGFloat
    let open: Bool
    let move: (UIGestureRecognizer.State, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var direction: CGFloat = 0
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            let x = pan.location(in: nil).x - pan.translation(in: nil).x
            return x > 20 && abs(velocity.x) > 1.3 * abs(velocity.y) && (direction == 0 || velocity.x * direction > 0)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        context.coordinator.direction = open ? 0 : sign
        return pan
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.direction = open ? 0 : sign
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        move(recognizer.state, sign * recognizer.translation(in: recognizer.view).x)
    }
}

// Keep ForEach.onDelete in edit mode, including multi-selection and keyboard commands.
extension View {
    func springDelete(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        modifier(SpringDelete(enabled: enabled, action: action))
    }
}

private struct SpringDelete: ViewModifier {
    @Environment(\.editMode) private var editMode
    let enabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled && editMode?.wrappedValue.isEditing != true {
            content.deleteDisabled(true).springSwipeActions() {
                Button("Delete", systemImage: "trash", role: .destructive, action: action)
            }
        } else {
            content.deleteDisabled(!enabled)
        }
    }
}
