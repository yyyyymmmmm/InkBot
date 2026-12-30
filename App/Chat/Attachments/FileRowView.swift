import UIKit

// One file in a bubble or reply: original artwork, a two-line name and a detail line
// ("PDF · 2.4 MB", "Downloading… 40 %", "Cancelled", "Uploading… 40 %"), 12 pt above and below (owner: wrapping rows
// get real padding). A tap opens it (download, then Quick Look); a second tap while it downloads cancels.

@MainActor protocol FileRowHost: AnyObject {
    func fileRowTapped(_ row: FileRowView)
    func fileRowMenu(_ row: FileRowView) -> UIMenu?
}

final class FileRowView: UIControl {
    weak var host: FileRowHost?
    private(set) var item: FileItem?
    private(set) var layout: FileRowLayout?

    private let circle = UIView()
    private let glyph = UIImageView()
    private let name = UILabel()
    private let detail = UILabel()
    private let affordance = UIImageView(image: UIImage(systemName: "arrow.up.right"))
    private let card = UIView()
    private var progressToken: TransferProgressCenter.Token?
    private var downloadToken: TransferProgressCenter.Token?
    private var itemObservation: AttachmentCenter.Observation?
    private var resetWork: DispatchWorkItem?
    /// "Downloading… 40 %" (set by the preview presenter) or "Cancelled".
    private var override: String?
    private var sendStage: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.isUserInteractionEnabled = false
        card.isHidden = true
        card.layer.cornerCurve = .continuous
        addSubview(card)
        circle.isUserInteractionEnabled = false
        circle.layer.cornerCurve = .continuous
        addSubview(circle)
        glyph.contentMode = .center
        glyph.isUserInteractionEnabled = false
        addSubview(glyph)
        name.numberOfLines = 2
        name.lineBreakMode = .byTruncatingMiddle
        name.isUserInteractionEnabled = false
        addSubview(name)
        detail.numberOfLines = 1
        detail.lineBreakMode = .byTruncatingTail
        detail.isUserInteractionEnabled = false
        addSubview(detail)
        affordance.contentMode = .center
        affordance.isUserInteractionEnabled = false
        addSubview(affordance)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        #if targetEnvironment(macCatalyst)
        // [refine 2026-12-08] Removed the row-wide fill under the pointer ([mac] Feel list B). The detail line lifts
        // to the name's ink instead (`recolor`) and a press dims the row; the scout gives it no fill of its own.
        MacHover.drawsOwnHover(self)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        #endif
        isContextMenuInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitAccessibilityContrast.self]) { (view: FileRowView, _) in view.recolor() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: isHighlighted ? 0 : 0.15) { /* motion-ok: opacity only */
                // [refine 2026-12-08] The Mac dims too now: its press was the hover fill going deeper, and that fill is gone.
                self.alpha = self.isHighlighted ? 0.55 : 1
            }
        }
    }

    /// [refine 2026-12-08] The Mac's pointer over the row. Always false on the iPhone and iPad.
    private var hovering = false

    #if targetEnvironment(macCatalyst)
    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        let over = recognizer.state == .began || recognizer.state == .changed
        guard over != hovering else { return }
        hovering = over
        recolor()
    }
    #endif

    func configure(_ row: FileRowLayout, style: ChatStyle, frame: CGRect) {
        self.frame = frame
        let changed = item?.attachment != row.item.attachment
        item = row.item
        layout = row
        if changed { override = nil; resetWork?.cancel() }
        circle.frame = row.circle
        circle.layer.cornerRadius = row.circle.height / 2
        glyph.frame = row.circle
        let linkRow = row.item.attachment.kind == .link
        let folderRow = row.item.attachment.kind == .folder
        let kind: MediaKinds.Kind = row.item.attachment.isImage ? .image : MediaKinds.kind(ofName: row.item.attachment.name)
        let resource = linkRow || folderRow
        let ordinaryFile = row.item.attachment.kind == .file
        #if targetEnvironment(macCatalyst)
        card.isHidden = true
        #else
        card.isHidden = !ordinaryFile
        #endif
        let compact = MediaLayout.compactFileCards && ordinaryFile
        card.frame = compact ? bounds.insetBy(dx: 0, dy: InkBotSpace.s2) : bounds.insetBy(dx: MediaLayout.cardInset, dy: MediaLayout.cardInset)
        card.layer.cornerRadius = compact ? InkBotSpace.s14 : MacIdiom.pt(10)
        circle.isHidden = !resource
        glyph.contentMode = resource ? .center : .scaleAspectFit
        if resource {
            glyph.image = UIImage(systemName: linkRow ? "link" : "folder",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: MacIdiom.half(17), weight: .medium))
        } else {
            let thumbnail = (kind == .image || kind == .video) ? row.item.context.flatMap {
                MediaLoader.shared.cachedImage(row.item.attachment, context: $0, maxPixel: 256)
            } : nil
            glyph.image = thumbnail ?? MediaKinds.icon(kind, fileName: row.item.attachment.name)
        }
        name.font = MediaLayout.nameFont(style)
        name.text = row.item.attachment.name
        name.numberOfLines = row.nameLines
        name.frame = row.name
        detail.font = MediaLayout.detailFont(style)
        detail.frame = row.detail
        affordance.frame = row.affordance
        affordance.isHidden = row.affordance.isEmpty
        isEnabled = row.item.attachment.kind != .folder
        recolor()
        observeUpload(row.item)
        observeDownload(row.item, changed: changed)
        refreshDetail()
        accessibilityIdentifier = nil
    }

    func prepareForReuse() {
        card.isHidden = true
        card.layer.borderWidth = 0
        card.backgroundColor = .clear
        affordance.isHidden = true
        progressToken = nil
        downloadToken = nil
        itemObservation = nil
        resetWork?.cancel()
        override = nil
        glyph.image = nil
        layout = nil
        item = nil
    }

    private func recolor() {
        guard let layout else { return }
        let primary = layout.mine ? ChatPalette.meText : ChatPalette.label
        let ink = primary.resolvedColor(with: traitCollection)
        let highContrast = traitCollection.accessibilityContrast == .high
        let fill: CGFloat = layout.mine ? 0.08 : 0.055
        let rim: CGFloat = layout.mine ? 0.12 : 0.10
        let paper = MediaLayout.compactFileCards && !layout.mine
        card.backgroundColor = paper ? ChatPalette.page : ink.withAlphaComponent(highContrast ? fill + 0.025 : fill)
        card.layer.borderColor = ink.withAlphaComponent(highContrast ? rim + 0.10 : rim).cgColor
        card.layer.borderWidth = card.isHidden || (paper && !highContrast) ? 0 : 0.5

        // Template links and folders follow the bubble; document artwork keeps its original colors.
        let tint = layout.mine ? ink : ChatPalette.tint.resolvedColor(with: traitCollection)
        circle.backgroundColor = tint.withAlphaComponent(0.18)
        glyph.tintColor = tint
        name.textColor = primary
        detail.textColor = hovering ? primary : (layout.mine ? ChatPalette.meTime : ChatPalette.label2)
        affordance.tintColor = (layout.mine ? ChatPalette.meTime : ChatPalette.label2).resolvedColor(with: traitCollection)
    }

    private var baseDetail: String { item?.detail ?? "" }

    private func refreshDetail() {
        let text = sendStage ?? override ?? baseDetail
        detail.text = text
        detail.isHidden = text.isEmpty
        guard let item else { return }
        if let layout, MediaLayout.compactFileCards, item.attachment.kind == .file {
            // Keep room for the time when the bubble reserves part of the metadata line.
            var rect = layout.name
            if text.isEmpty, layout.detail.width >= layout.name.width {
                rect.origin.y = layout.circle.midY - rect.height / 2
            }
            name.frame = rect
        }
        let link = item.attachment.kind == .link
        let kind = link ? String(localized: "Link") : (item.attachment.kind == .folder ? String(localized: "Folder") : String(localized: "File"))
        if text.isEmpty {
            accessibilityLabel = item.attachment.name
        } else {
            accessibilityLabel = link ? String(localized: "Link, \(item.attachment.gatewayPath ?? item.attachment.name)") : String(localized: "\(kind), \(item.attachment.name), \(text)")
        }
        accessibilityHint = link ? String(localized: "Opens the page") : (item.attachment.kind == .folder ? nil : String(localized: "Opens the file"))
    }

    // MARK: Download / upload words

    /// "Downloading… 40 %" while a preview downloads (nil fraction ends it).
    func showDownload(_ fraction: Double?) {
        resetWork?.cancel()
        override = fraction.map { String(localized: "Downloading… \(Int($0 * 100)) %") }
        refreshDetail()
    }

    /// "Cancelled" for 1.5 s, then the normal detail.
    func showCancelled() {
        override = String(localized: "Cancelled")
        refreshDetail()
        let work = DispatchWorkItem { [weak self] in
            self?.override = nil
            self?.refreshDetail()
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    var isDownloading: Bool { override?.hasPrefix(String(localized: "Downloading")) == true }

    private func observeUpload(_ item: FileItem) {
        sendStage = nil
        guard case .local(let draftId) = item.attachment.source, let context = item.context,
              let center = AttachmentCenter.existing(context.accountId) else {
            progressToken = nil
            itemObservation = nil
            return
        }
        let update: () -> Void = { [weak self, weak center] in
            guard let self, let center else { return }
            self.sendStage = center.sendStage[draftId]
            switch center.items[draftId]?.upload {
            case .uploading?:
                let f = TransferProgressCenter.shared.fraction(draftId) ?? 0
                self.override = String(localized: "Uploading… \(Int(f * 100)) %")
            case .waiting?:
                // Not started yet: offline, or behind another upload (spec §6.3 one at a time); no "0 %" that never moves.
                self.override = String(localized: "Waiting to upload")
            default:
                if self.override.map({ $0.hasPrefix(String(localized: "Uploading")) || $0 == String(localized: "Waiting to upload") }) == true { self.override = nil }
            }
            self.refreshDetail()
        }
        itemObservation = center.observeItems { id in if id == draftId { update() } }
        progressToken = TransferProgressCenter.shared.observe(draftId) { _ in update() }
        update()
    }

    /// A preview download of this file (keyed by its gateway path) shows here whichever row draws the file now, so a
    /// row reused for another file never shows this one's progress, and scrolling back finds it again.
    private func observeDownload(_ item: FileItem, changed: Bool) {
        guard let path = item.attachment.gatewayPath else { downloadToken = nil; return }
        guard changed || downloadToken == nil else { return }
        downloadToken = TransferProgressCenter.shared.observe(FilePreviewPresenter.progressKey(path)) { [weak self] fraction in
            guard let self, self.item?.attachment.gatewayPath == path else { return }
            if let fraction {
                self.showDownload(fraction)
            } else if self.isDownloading {
                self.showDownload(nil)
            }
        }
    }

    /// [mac] The Mac's accessibility press does not send a plain control's touch-up: "Opens the file" opened nothing.
    override func accessibilityActivate() -> Bool { tapped(); return true }

    @objc private func tapped() { host?.fileRowTapped(self) }

    // MARK: Menu

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu = host?.fileRowMenu(self) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }
}
