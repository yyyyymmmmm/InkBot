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

    @Test func narrowFileReservesTimeAndOpenAffordance() {
        let file = item(.file, "report.pdf")
        let row = MediaLayout.row(file, at: .zero, width: 204, mine: true, style: style, reserve: 28)
        #expect(MediaLayout.rowHasAffordance(file))
        #expect(!row.affordance.isEmpty)
        #expect(row.affordance.maxX <= 204 - MediaLayout.rowTrail)
        #expect(row.detail.maxX <= row.affordance.minX - MediaLayout.affordanceGap)
        #expect(row.name.width < 204 - MediaLayout.rowLead - MediaLayout.circle - MediaLayout.circleGap - MediaLayout.rowTrail)
    }

    @Test func longNameStillUsesTwoLineMiddleTruncationSpace() {
        let file = item(.file, String(repeating: "Quarterly financial report ", count: 3) + "final.docx", detail: "DOCX · 14.8 MB")
        let row = MediaLayout.row(file, at: .zero, width: 245, mine: false, style: style, reserve: 26)
        #expect(row.nameLines == 2)
        #expect(row.frame.height >= row.name.maxY + row.detail.height + MediaLayout.rowPadV)
        #expect(row.affordance.maxX <= row.frame.width - MediaLayout.rowTrail)
    }

    @Test func linkAndFolderKeepTheirUndecoratedLayout() {
        let link = item(.link, "https://example.com")
        let folder = item(.folder, "Shared folder", detail: "Folder")
        for resource in [link, folder] {
            let row = MediaLayout.row(resource, at: .zero, width: 245, mine: false, style: style, reserve: 26)
            #expect(!MediaLayout.rowHasAffordance(resource))
            #expect(row.affordance.isEmpty)
        }
    }
}
