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

@MainActor final class SwipeOwner: NSObject, UIGestureRecognizerDelegate {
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
