import UIKit
import Testing
@testable import InkBot

@Suite("Chat file row layout")
struct MediaLayoutAffordanceTests {
    private let style = ChatStyleCache.shared.style(for: .large)

    private func item(_ kind: MessageAttachment.Kind, _ name: String, detail: String = "PDF · 2.4 MB") -> FileItem {
        FileItem(attachment: MessageAttachment(kind: kind, source: .gateway(path: "/files/" + name), name: name),
                 index: 0, context: nil, detail: detail)
    }

    @Test func narrowFileReservesTimeAndUsesTheWholePhoneCard() {
        let file = item(.file, "report.pdf")
        let row = MediaLayout.row(file, at: .zero, width: 204, mine: true, style: style, reserve: 28)
        #expect(row.detail.maxX <= 204 - MediaLayout.rowTrail - 28)
        if !DeviceWord.isMac && DeviceWord.name == "iPad" {
            #expect(!row.affordance.isEmpty)
            #expect(row.affordance.maxX <= 204 - MediaLayout.rowTrail)
            #expect(row.detail.maxX <= row.affordance.minX - MediaLayout.affordanceGap)
        } else {
            #expect(!MediaLayout.rowHasAffordance(file))
            #expect(row.affordance.isEmpty)
            #expect(row.name.maxX == 204 - MediaLayout.rowTrail)
        }
    }

    @Test func fileCardShowsSizeOnlyWhenKnown() {
        var file = item(.file, "notes.md").attachment
        if !DeviceWord.isMac && DeviceWord.name == "iPhone" {
            #expect(ChatMediaRows.detail(file).isEmpty)
            file.byteSize = 12_000
            #expect(ChatMediaRows.detail(file) == ByteCountFormatStyle(style: .file).format(12_000))
        } else {
            #expect(ChatMediaRows.detail(file) == MediaKinds.detail(name: file.name, bytes: nil))
        }
    }

    @Test func longNameStillUsesTwoLineMiddleTruncationSpace() {
        let file = item(.file, String(repeating: "Quarterly financial report ", count: 3) + "final.docx", detail: "DOCX · 14.8 MB")
        let row = MediaLayout.row(file, at: .zero, width: 245, mine: false, style: style, reserve: 26)
        #expect(row.nameLines == 2)
        #expect(row.frame.height >= row.name.maxY + row.detail.height + MediaLayout.rowPadV)
        #expect(row.affordance.maxX <= row.frame.width - MediaLayout.rowTrail)
    }

    @MainActor @Test func fileArtworkMatchesMeasurementAcrossReuse() throws {
        let view = FileRowView(frame: .zero)
        for file in [item(.file, "report.pdf"), item(.link, "https://example.com"), item(.file, "sample.zip")] {
            let width = MediaLayout.naturalRowWidth(file, style: style, reserve: 32)
            let row = MediaLayout.row(file, at: .zero, width: width, mine: false, style: style, reserve: 32)
            view.configure(row, style: style, frame: row.frame)
            let icon = try #require(view.subviews.compactMap { $0 as? UIImageView }.first { $0.frame == row.circle })
            #expect(row.name.minX == icon.frame.maxX + MediaLayout.circleGap)
            if file.attachment.kind == .file {
                #expect(icon.bounds.size == CGSize(width: 38, height: 48))
                let detail = ceil((file.detail as NSString).size(withAttributes: [.font: MediaLayout.detailFont(style)]).width)
                let trailing = MediaLayout.rowHasAffordance(file) ? MediaLayout.affordanceSize + MediaLayout.affordanceGap : 0
                #expect(width == row.name.minX + detail + 32 + trailing + MediaLayout.rowTrail)
                #expect(icon.contentMode == .scaleAspectFit)
                #expect(icon.image?.renderingMode == .alwaysOriginal)
                view.showDownload(0.5)
                #expect(icon.frame == row.circle)
            } else {
                #expect(icon.contentMode == .center)
                #expect(!view.isDownloading)
            }
            view.prepareForReuse()
        }
    }

    @MainActor @Test func trayPrefersPreviewAndRestoresArtworkOnReuse() throws {
        let tile = TrayTileView(frame: CGRect(x: 0, y: 0, width: 200, height: AttachmentTrayView.tileHeight))
        var photo = DraftAttachment(id: "photo", kind: .image, name: "photo.png", localFile: "photo/photo.png",
                                    byteSize: 10, typeIdentifier: "public.png", upload: .failed(reason: "Offline", retryable: true))
        func visibleImages(_ view: UIView) -> [UIImageView] {
            guard !view.isHidden else { return [] }
            if let image = view as? UIImageView { return [image] }
            return view.subviews.flatMap { visibleImages($0) }
        }
        tile.update(photo, staging: nil)
        tile.layoutIfNeeded()
        let fallback = try #require(visibleImages(tile).first { $0.image?.renderingMode == .alwaysOriginal && $0.contentMode == .scaleAspectFit })
        #expect(fallback.bounds.height == dp(40))
        #expect(abs(fallback.bounds.width * 48 - fallback.bounds.height * 38) < 0.01)
        let preview = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        photo.upload = .waiting
        tile.update(photo, staging: nil, preview: preview)
        #expect(visibleImages(tile).contains { $0.image === preview })
        #expect(!visibleImages(tile).contains(fallback))
        let file = DraftAttachment(id: "file", kind: .file, name: "report.pdf", localFile: "file/report.pdf",
                                   byteSize: 10, typeIdentifier: "com.adobe.pdf", upload: .waiting)
        tile.update(file, staging: nil)
        tile.layoutIfNeeded()
        #expect(!visibleImages(tile).contains { $0.image === preview })
        #expect(visibleImages(tile).contains(fallback))
        #expect(fallback.frame.height == dp(40))
        var video = file
        video.name = "clip.mov"
        tile.update(video, staging: nil, preview: preview)
        #expect(fallback.image === preview)
        tile.update(file, staging: nil)
        #expect(fallback.image !== preview)
        let queued = try #require(QueuedAttachmentSummary.thumbnail([file]) as? UIImageView)
        #expect(queued.image?.renderingMode == .alwaysOriginal)
        #expect(queued.contentMode == .scaleAspectFit)
    }

    @MainActor @Test func photoFallbackSurvivesRetryAndClearsOnReuse() throws {
        let tile = MediaTileView(frame: .zero)
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        var photo = MediaItem(attachment: MessageAttachment(kind: .image, source: .gateway(path: "/files/photo.png"), name: "photo.png"),
                              index: 0, context: nil, label: "Photo")
        tile.configure(photo, frame: frame)
        let failure = try #require(tile.subviews.compactMap { $0 as? PhotoRetryTile }.first)
        #expect(tile.phase == .failed)
        #expect(failure.subviews.compactMap { $0 as? UIImageView }.contains { !$0.isHidden && $0.image?.renderingMode == .alwaysOriginal })
        #expect(tile.accessibilityActivate())
        #expect(tile.phase == .failed && !failure.isHidden)
        tile.prepareForReuse()
        #expect(failure.isHidden)
        photo.rendering = true
        tile.configure(photo, frame: frame)
        #expect(tile.phase == .rendering && failure.isHidden)
        #expect(tile.imageView.image == nil)
    }

    @Test func linkAndFolderKeepTheirUndecoratedLayout() {
        let link = item(.link, "https://example.com")
        let folder = item(.folder, "Shared folder", detail: "Folder")
        for resource in [link, folder] {
            let row = MediaLayout.row(resource, at: .zero, width: 245, mine: false, style: style, reserve: 26)
            #expect(!MediaLayout.rowHasAffordance(resource))
            #expect(row.circle.size == CGSize(width: MediaLayout.circle, height: MediaLayout.circle))
            #expect(row.affordance.isEmpty)
        }
    }
}
