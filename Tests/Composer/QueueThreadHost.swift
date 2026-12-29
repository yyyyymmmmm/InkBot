import UIKit
@testable import InkBot

@MainActor final class QueueThreadHost: ChatThreadsHost {
    var onChange: (() -> Void)?
    var tint: ThreadTint { .label2 }
    var received: QueuedMessage?
    var anchor: ChatMessage?
    var accepted = true
    var opened: String?
    var starts = 0
    var currentThreads: [ChatThread] = []
    func threads() -> [ChatThread] { currentThreads }
    func start(text: String, under anchor: ChatMessage?) -> String? { nil }
    func start(text: String, attachments: [DraftAttachment], memo: MemoFile?, under anchor: ChatMessage?) -> String? {
        starts += 1
        received = QueuedMessage(id: "reply", text: text, attachments: attachments, memo: memo)
        self.anchor = anchor
        return accepted ? "started" : nil
    }
    func startQueued(_ item: QueuedMessage, under anchor: ChatMessage?) async -> Bool {
        received = item
        self.anchor = anchor
        return accepted
    }
    func open(_ key: String, from screen: ChatViewController) { opened = key }
    func markSeen(_ keys: [String]) {}
}
