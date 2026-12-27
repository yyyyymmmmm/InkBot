import UIKit

/// [threads] What a bot's own chat screen asks the app for its threads (docs/spec/3x-threads.md): the list, a new one,
/// and a thread's own chat. `AppModel.makeChatScreen` gives one to a bot's chat; any other chat has none, and so no
/// thread button and no thread rows.
@MainActor protocol ChatThreadsHost: AnyObject {
    /// The chat's threads, oldest first.
    func threads() -> [ChatThread]
    /// A local thread key transfers the complete payload to ThreadStore, including recovery on a later refusal.
    @discardableResult func start(text: String, under anchor: ChatMessage?) -> String?
    @discardableResult func start(text: String, attachments: [DraftAttachment], memo: MemoFile?, under anchor: ChatMessage?) -> String?
    /// Rich queued sends keep their queue row until the first prompt has been accepted.
    func startQueued(_ item: QueuedMessage, under anchor: ChatMessage?) async -> Bool
    /// Opens the thread's own chat (pushed on the iPhone, beside the chat on the Mac).
    func open(_ key: String, from screen: ChatViewController)
    /// A thread changed (a reply arrived, it got its title, one was started on another device).
    var onChange: (() -> Void)? { get set }
    /// The colour of the line beside an open thread: the bot's own.
    var tint: ThreadTint { get }
    /// These threads stand open in the chat on screen: what they hold has been read there.
    func markSeen(_ keys: [String])
    /// §9: calm routing strip shown over the composer while sends go straight into a thread.
    func busyRoutingBanner() -> ThreadBusyBanner?
    /// §9: user tapped "Wait in Main" on the proactive busy-thread strip.
    func optOutBusyRouting()
    /// Removes only a failed, never-created thread and returns its unsent words.
    func removeFailed(_ key: String) -> String?
}

extension ChatThreadsHost {
    @discardableResult func start(text: String, attachments: [DraftAttachment], memo: MemoFile?, under anchor: ChatMessage?) -> String? {
        guard attachments.isEmpty, memo == nil else { return nil }
        return start(text: text, under: anchor)
    }
    func startQueued(_ item: QueuedMessage, under anchor: ChatMessage?) async -> Bool { false }
    func busyRoutingBanner() -> ThreadBusyBanner? { nil }
    func optOutBusyRouting() {}
    func removeFailed(_ key: String) -> String? { nil }
}

/// Where a thread was last drawn: under which message, open or folded.
struct ThreadPlacement: Equatable {
    var anchor: String
    var open: Bool
}

extension ChatViewController {
    func threadsHostChanged() {
        threadLayout = nil
        threadsHost?.onChange = { [weak self] in self?.threadsChanged() }
        if isViewLoaded, threadsHost != nil { threadsChanged() }
    }

    /// The row builder's threads: each under the message it hangs under, open or folded (plus empty-chat threads).
    func addThreads(to input: inout ChatRowBuilder.Input) {
        guard let host = threadsHost else { return }
        prepareThreadLayout(in: input.messages)
        input.threads = threadLayout?.rows ?? [:]
        input.threadTint = host.tint
    }

    private func prepareThreadLayout(in messages: [ChatMessage]) {
        guard threadLayout == nil, let host = threadsHost else { return }
        let threads = host.threads()
        var rows: [String: [ThreadRowInput]] = [:]
        var placements: [String: ThreadPlacement] = [:]
        if !threads.isEmpty {
            let lastAnswer = messages.lastIndex {
                $0.role == .assistant && $0.sender == nil && !$0.isStreaming && !ChatTranscript.blocks($0).isEmpty
            } ?? -1
            for (index, hung) in ThreadRules.byAnchor(threads, in: messages) {
                let anchor = messages[index].id
                rows[anchor] = hung.map { thread in
                    let open = thread.running || thread.problem != nil || index >= lastAnswer
                    placements[thread.id] = ThreadPlacement(anchor: anchor, open: open)
                    return ThreadRowInput(thread: thread, open: open)
                }
            }
            for thread in ThreadRules.unanchored(threads, in: messages) {
                rows[ThreadRows.emptyAnchorId, default: []].append(ThreadRowInput(thread: thread, open: true))
                placements[thread.id] = ThreadPlacement(anchor: ThreadRows.emptyAnchorId, open: true)
            }
        }
        threadLayout = (rows, placements)
    }

    private func threadPlacements() -> [String: ThreadPlacement] {
        prepareThreadLayout(in: session.messages)
        return threadLayout?.placements ?? [:]
    }

    /// The chat changed: a thread that moved or folded because of it (the main reply finished under an open thread)
    /// is drawn again. Returns the messages to rebuild.
    func threadMessagesToRebuild() -> [String] {
        guard threadsHost != nil else { return [] }
        let now = threadPlacements()
        guard now != threadsDrawn else { return [] }
        var touched = Set<String>()
        for key in Set(now.keys).union(threadsDrawn.keys) where now[key] != threadsDrawn[key] {
            if let was = threadsDrawn[key] { touched.insert(was.anchor) }
            if let next = now[key] { touched.insert(next.anchor) }
        }
        threadsDrawn = now
        threadsSeen()
        return Array(touched)
    }

    /// A thread changed by itself: the messages it hangs under (now and before) are rebuilt in place.
    func threadsChanged() {
        threadLayout = nil
        guard isViewLoaded, threadsHost != nil else { return }
        updateBusyThreadBanner()
        let before = threadsDrawn
        let now = threadPlacements()
        threadsDrawn = now
        threadsSeen()
        let anchors = Set(before.values.map(\.anchor)).union(now.values.map(\.anchor))
        guard !anchors.isEmpty else { return }
        if anchors.contains(ThreadRows.emptyAnchorId) {
            activityRebuildAll()
        } else {
            activityRebuild(messageIds: Array(anchors))
        }
    }

    /// [threads] §9: shows or clears the calm proactive-routing banner when sends go straight into a thread.
    /// Never displaces an explicit edit, reply, queue-edit, or Reply in Thread banner, and never stacks under an
    /// active "Your message is waiting" hold card.
    func updateBusyThreadBanner() {
        guard isViewLoaded else { return }
        let waitingForOwner = (session as? ChatComposerNotices)?.ownerWaitKind != nil
        let wanted = waitingForOwner ? nil : threadsHost?.busyRoutingBanner()
        let current = composer.editBanner as? ComposerEditBanner
        let isOurs = current?.accessibilityIdentifier == ComposerEditBanner.busyThreadIdentifier
        if let wanted {
            guard composer.editBanner == nil || isOurs else { return }
            if isOurs, current?.busyBannerContent == wanted { return }
            let banner = ComposerEditBanner.busyThread(wanted)
            banner.onCancel = { [weak self] in
                Haptics.play(.selection)
                self?.threadsHost?.optOutBusyRouting()
                self?.updateBusyThreadBanner()
            }
            composer.editBanner = banner
        } else if isOurs {
            composer.editBanner = nil
        }
    }

    /// The threads standing open in this chat are read once the chat is in front of the person: their own rows show
    /// no dot for a reply already read here. A folded thread keeps its dot (its line may be far up the chat).
    func threadsSeen() {
        guard let host = threadsHost, viewIfLoaded?.window != nil, UIApplication.shared.applicationState == .active else { return }
        let open = threadsDrawn.filter(\.value.open).map(\.key)
        if !open.isEmpty { host.markSeen(open) }
    }

    /// Starts a thread with `text` under the newest finished message (used by debug/demo hooks).
    func startThread(_ text: String) {
        guard let host = threadsHost else { return }
        menus?.closeModelPanel()
        let messages = session.messages
        // Under the newest finished message (the request the bot is answering while its first reply streams, or the
        // finished reply before a later background/tool turn — never trapped above an already-finished assistant reply).
        let anchor = ThreadRules.composerAnchor(in: messages, running: session.isRunning)
        AppLog.trace("composer", "thread started \(logTag): under \(AppLog.tag(anchor?.id)), main chat \(session.isRunning ? "working" : "idle")")
        followNewestEnd()
        host.start(text: text, under: anchor)
    }

    /// Keep the main reply running; remove the queued item only after the thread accepts it.
    func sendQueuedInThread(_ id: String) async {
        guard let host = threadsHost, let queue = session as? LiveChatSession else { return }
        menus?.closeModelPanel()
        let anchor = ThreadRules.composerAnchor(in: session.messages, running: session.isRunning)
        followNewestEnd()
        let moved = await queue.moveQueuedToThread(id) { item in
            await host.startQueued(item, under: anchor)
        }
        if !moved { showNotice(String(localized: "Couldn’t start a thread. Your message is still queued.")) }
    }

    // MARK: Reply in Thread

    /// A message a thread can hang under: yours or the bot's, with words, in a chat that has threads.
    func canThread(under message: ChatMessage) -> Bool {
        guard threadsHost != nil, message.role != .system, message.sender == nil, !message.isStreaming, !message.isPending,
              message.error == nil else { return false }
        return !ChatTranscript.blocks(message).isEmpty
    }

    /// Reply in Thread on `messageId`: a banner over the field; the next message sent starts the thread under it.
    func beginThreadReply(_ messageId: String) {
        guard let message = session.messages.last(where: { $0.id == messageId }), canThread(under: message) else { return }
        if sendOverride != nil { (composer.editBanner as? ComposerEditBanner)?.onCancel?() }
        replyQuote = nil
        composer.replyBanner = nil
        let blocks = ChatTranscript.blocks(message)
        let excerpt = ChatTranscript.readableText(message.role == .user ? ChatTranscript.visibleUserQuote(blocks) : blocks)
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let banner = ComposerEditBanner.threading(excerpt: excerpt)
        banner.onCancel = { [weak self] in
            self?.threadAnchorId = nil
            self?.composer.editBanner = nil
        }
        composer.editBanner = banner
        threadAnchorId = messageId
        Haptics.play(.selection)
        focusComposer()
    }

    /// A thread reply consumes the *action* even if the destination has gone away. No main-chat
    /// command, voice shortcut or regular send should handle the same tap. Keep the tray in the
    /// parent until the host takes ownership of the whole payload.
    func sendAsThreadReply(_ text: String, memo: MemoFile? = nil) -> Bool {
        guard let anchorId = threadAnchorId else { return false }
        func refuse(_ reason: String) {
            if composer.text.isEmpty { composer.text = composer.submittedDraft ?? text }
            if let memo { (session as? ChatVoiceMemos)?.setMemoDraft(memo) }
            showNotice(reason)
        }
        guard !chatUnavailable, composer.viewOnlyReason == nil, let host = threadsHost,
              let anchor = session.messages.last(where: { $0.id == anchorId }), canThread(under: anchor) else {
            refuse(String(localized: "Can’t reply here. Choose another message."))
            return true
        }
        let files = attachments.map { $0.center.draft($0.scope).attachments } ?? []
        guard !composer.attachmentsPreparing, files.count == composer.attachmentCount,
              !sendHasAttachments() || !files.isEmpty else {
            refuse(String(localized: "Check the attachments before replying."))
            return true
        }
        let words = ComposerKeyboard.sendText(text)
        guard !words.isEmpty || memo != nil || !files.isEmpty else { return true }
        guard let key = host.start(text: words, attachments: files, memo: memo, under: anchor) else {
            refuse(String(localized: "Couldn’t start a thread. Your draft is still here."))
            return true
        }
        if !files.isEmpty { _ = attachments?.takeForSend() }
        threadAnchorId = nil
        composer.editBanner = nil
        AppLog.trace("composer", "thread reply started \(logTag): under \(AppLog.tag(anchorId))")
        openThread(key: key)
        return true
    }

    /// A thread's row was tapped (open or folded).
    func openThread(key: String) {
        threadsHost?.open(key, from: self)
    }

    func failedThreadMenu(key: String) -> UIMenu? {
        guard let thread = threadsHost?.threads().first(where: { $0.id == key }),
              thread.storedId == nil, thread.problem != nil else { return nil }
        let remove = UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            guard let self, let text = self.threadsHost?.removeFailed(key) else { return }
            // Never replace a newer draft: append the recovered words instead.
            if !text.isEmpty, self.composer.text != text {
                self.composer.text = self.composer.text.isEmpty ? text : self.composer.text + "\n\n" + text
            }
            self.focusComposer()
        }
        remove.accessibilityIdentifier = "thread.removeFailed"
        return UIMenu(children: [remove])
    }

    func chatCellOpenThread(key: String) { openThread(key: key) }
}
