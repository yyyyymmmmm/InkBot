// Only the mobile chat transcript opts into a native overlay indicator. No scroll bar
// gutters are reserved beside lists or under horizontal strips.

import CoreGraphics
import ObjectiveC
import UIKit

nonisolated enum ScrollBarLane {
    static var height: CGFloat { 0 }

    static var listTrailing: CGFloat {
        #if DEBUG
        if debugOff { return 0 }
        #endif
        return 0
    }

    #if DEBUG
    nonisolated(unsafe) static var debugOff = false
    #endif
}

/// By default suppresses vertical and horizontal scroll indicators on every `UIScrollView` (UIKit lists, tables, text views,
/// SwiftUI-backed scroll views, and `WKWebView.scrollView`) while keeping touch, trackpad, mouse-wheel, and keyboard
/// scrolling intact.
@MainActor enum ScrollBarHider {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let scrollType: AnyClass = UIScrollView.self
        // Hide indicators at init time so subclasses that override `didMoveToWindow` without calling
        // `UIScrollView.didMoveToWindow` (notably `UICollectionView`, which backs every primary list page and
        // SwiftUI `List`) never start with scroll bars enabled.
        exchange(scrollType, #selector(UIScrollView.init(frame:)), #selector(UIScrollView.inkBotInitWithFrame(_:)))
        exchange(scrollType, #selector(UIScrollView.init(coder:)), #selector(UIScrollView.inkBotInitWithCoder(_:)))
        hookMoveToWindow(on: scrollType, hook: #selector(UIScrollView.inkBotScrollDidMoveToWindow))
        hookMoveToWindow(on: UICollectionView.self, hook: #selector(UICollectionView.inkBotCollectionDidMoveToWindow))
        hookMoveToWindow(on: UITableView.self, hook: #selector(UITableView.inkBotTableDidMoveToWindow))
        exchange(scrollType, #selector(setter: UIScrollView.showsVerticalScrollIndicator), #selector(UIScrollView.inkBotSetShowsVerticalScrollIndicator(_:)))
        exchange(scrollType, #selector(setter: UIScrollView.showsHorizontalScrollIndicator), #selector(UIScrollView.inkBotSetShowsHorizontalScrollIndicator(_:)))
        exchange(scrollType, #selector(UIScrollView.flashScrollIndicators), #selector(UIScrollView.inkBotFlashScrollIndicators))
    }

    /// Add `didMoveToWindow` onto `type` itself first so `UIView`'s implementation is untouched for non-scroll views.
    private static func hookMoveToWindow(on type: AnyClass, hook: Selector) {
        let moveSelector = #selector(UIView.didMoveToWindow)
        guard let original = class_getInstanceMethod(type, moveSelector),
              let replacement = class_getInstanceMethod(type, hook) else { return }
        if class_addMethod(type, moveSelector, method_getImplementation(replacement), method_getTypeEncoding(replacement)) {
            class_replaceMethod(type, hook, method_getImplementation(original), method_getTypeEncoding(original))
        } else if let own = class_getInstanceMethod(type, moveSelector) {
            method_exchangeImplementations(own, replacement)
        }
    }

    private static func exchange(_ type: AnyClass, _ selector: Selector, _ hook: Selector) {
        guard let original = class_getInstanceMethod(type, selector),
              let replacement = class_getInstanceMethod(type, hook) else { return }
        method_exchangeImplementations(original, replacement)
    }
}

private extension UIScrollView {
    @objc dynamic func inkBotInitWithFrame(_ frame: CGRect) -> UIScrollView {
        let view = inkBotInitWithFrame(frame)
        view.inkBotSetShowsVerticalScrollIndicator(false)
        view.inkBotSetShowsHorizontalScrollIndicator(false)
        return view
    }

    @objc dynamic func inkBotInitWithCoder(_ coder: NSCoder) -> UIScrollView? {
        guard let view = inkBotInitWithCoder(coder) else { return nil }
        view.inkBotSetShowsVerticalScrollIndicator(false)
        view.inkBotSetShowsHorizontalScrollIndicator(false)
        return view
    }

    @objc dynamic func inkBotScrollDidMoveToWindow() {
        inkBotScrollDidMoveToWindow()
        if !allowsHistoryIndicator { inkBotSetShowsVerticalScrollIndicator(false) }
        inkBotSetShowsHorizontalScrollIndicator(false)
    }

    var allowsHistoryIndicator: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        self is ChatTableView
        #endif
    }

    @objc dynamic func inkBotSetShowsVerticalScrollIndicator(_ show: Bool) {
        inkBotSetShowsVerticalScrollIndicator(show && allowsHistoryIndicator)
    }

    @objc dynamic func inkBotSetShowsHorizontalScrollIndicator(_ show: Bool) {
        inkBotSetShowsHorizontalScrollIndicator(false)
    }

    @objc dynamic func inkBotFlashScrollIndicators() {}
}

private extension UICollectionView {
    @objc dynamic func inkBotCollectionDidMoveToWindow() {
        inkBotCollectionDidMoveToWindow()
        inkBotSetShowsVerticalScrollIndicator(false)
        inkBotSetShowsHorizontalScrollIndicator(false)
    }
}

private extension UITableView {
    @objc dynamic func inkBotTableDidMoveToWindow() {
        inkBotTableDidMoveToWindow()
        if !allowsHistoryIndicator { inkBotSetShowsVerticalScrollIndicator(false) }
        inkBotSetShowsHorizontalScrollIndicator(false)
    }
}
