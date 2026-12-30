import UIKit

/// How a queued message with attachments reads on the queue card (docs/spec/1x-attachments.md §6.4 step 1).
enum QueuedAttachmentSummary {
    static func words(_ attachments: [DraftAttachment]) -> String {
        let photos = attachments.filter { $0.kind == .image }.count
        if attachments.count == 1 { return photos == 1 ? String(localized: "Photo") : (attachments[0].kind == .link ? LinkText.display(attachments[0].name) : attachments[0].name) }
        if photos == attachments.count { return String(localized: "\(photos) Photos") }
        return String(localized: "\(attachments.count) Attachments")
    }

    /// Keep the first photo ahead of file artwork, even in a mixed queue entry.
    static func thumbnail(_ attachments: [DraftAttachment]) -> UIView? {
        guard let first = attachments.first(where: { $0.kind == .image }) ?? attachments.first(where: { $0.kind == .file }) else { return nil }
        let kind: MediaKinds.Kind = first.kind == .image ? .image : MediaKinds.kind(ofName: first.name)
        let thumbnail = kind == .image || kind == .video ? MediaMemoryCache.shared.image("l|" + first.id, bucket: 256) : nil
        let view = UIImageView(image: thumbnail ?? MediaKinds.icon(kind, fileName: first.name))
        view.contentMode = thumbnail == nil ? .scaleAspectFit : .scaleAspectFill
        view.clipsToBounds = true
        view.layer.cornerRadius = thumbnail == nil ? 0 : dp(6)
        view.layer.cornerCurve = .continuous
        view.widthAnchor.constraint(equalToConstant: dp(28)).isActive = true
        view.heightAnchor.constraint(equalToConstant: dp(28)).isActive = true
        view.isAccessibilityElement = false
        return view
    }
}
