// [pins] Pinned artifacts (tester, 2026-10-31): one pin per file on a bot's computer, kept on disk, following the
// newest chat that names it.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor
struct ArtifactPinsTests {
    private func record(_ value: String, session: String = "s1", profile: String? = nil, title: String = "Meals",
                        at: Double = 1000, kind: ArtifactRecord.Kind = .file) -> ArtifactRecord {
        ArtifactRecord(id: "\(session):\(value)", kind: kind, value: value, href: ArtifactCollector.href(value),
                       label: ArtifactCollector.label(value, kind: kind), sessionId: session, profile: profile,
                       sessionTitle: title, timestamp: at)
    }

    @Test func aPinIsTheFileNotTheChat() {
        let pins = ArtifactPins(fileURL: nil)
        #expect(pins.toggle(record("/home/h/dash.html", session: "a")))
        #expect(pins.isPinned(record("/home/h/dash.html", session: "b")), "the same file named in another chat")
        #expect(pins.isPinned(record("/home/h/dash.html", profile: "default")), "no profile is the default bot")
        #expect(!pins.isPinned(record("/home/h/dash.html", profile: "fitness")), "another bot's computer")
        pins.pin(ArtifactPin(record("/home/h/dash.html", session: "c")))
        #expect(pins.pins.count == 1)
        #expect(!pins.toggle(record("/home/h/dash.html")))
        #expect(pins.pins.isEmpty)
    }

    @Test func newestFirst() {
        let pins = ArtifactPins(fileURL: nil)
        for name in ["a.html", "b.png", "c.md"] { pins.pin(ArtifactPin(record("/x/\(name)"))) }
        #expect(pins.pins.map(\.label) == ["c.md", "b.png", "a.html"])
    }

    @Test func followsTheNewestChatNamingIt() {
        let pins = ArtifactPins(fileURL: nil)
        pins.pin(ArtifactPin(record("/x/dash.html", session: "old", title: "Monday")))
        pins.follow([record("/x/dash.html", session: "new", title: "Friday", at: 9000),
                     record("/x/dash.html", session: "mid", title: "Wednesday", at: 5000)])
        #expect(pins.pins.first?.sessionId == "new")
        #expect(pins.pins.first?.sessionTitle == "Friday")
    }

    @Test func kindsAndPaths() {
        let page = ArtifactPin(record("/x/dash.html"))
        #expect(page.isPage)
        #expect(page.gatewayPath == "/x/dash.html")
        #expect(page.record.id == "pin:" + page.id)
        let link = ArtifactPin(record("https://example.com/report", kind: .link))
        #expect(!link.isPage && link.gatewayPath == nil)
        #expect(ArtifactPin(record("file:///x/a%20b.png", kind: .image)).gatewayPath == "/x/a b.png")
    }

    @Test func keptOnDisk() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pins-\(UUID().uuidString)")
        let url = ArtifactPins.fileURL(accountId: "acct-1", root: root)
        #expect(url != ArtifactPins.fileURL(accountId: "acct-2", root: root))
        let pins = ArtifactPins(fileURL: url)
        pins.pin(ArtifactPin(record("/x/dash.html", profile: "fitness")))
        PagesCache.flush()
        let again = ArtifactPins(fileURL: url)
        #expect(again.pins.map(\.id) == ["fitness\u{1F}/x/dash.html"])
        try? FileManager.default.removeItem(at: root)
    }

    @Test func atMostTheLimit() {
        let pins = ArtifactPins(fileURL: nil)
        for i in 0..<ArtifactPins.limit { pins.pin(ArtifactPin(record("/x/\(i).png", kind: .image))) }
        #expect(pins.isFull)
        // Audit 863 (08b-6): one more is refused; it once pushed the last pin out unsaid.
        #expect(!pins.pin(ArtifactPin(record("/x/new.png", kind: .image))))
        #expect(!pins.toggle(record("/x/new.png", kind: .image)))
        #expect(pins.pins.count == ArtifactPins.limit)
        #expect(pins.pins.first?.label == "\(ArtifactPins.limit - 1).png")
        #expect(pins.pins.last?.label == "0.png", "the oldest pin stays")
    }

    @Test func anUnpinUndoneComesBackAsItWas() {
        let pins = ArtifactPins(fileURL: nil)
        for name in ["a.html", "b.html", "c.html"] { pins.pin(ArtifactPin(record("/x/\(name)"))) }
        guard let index = pins.pins.firstIndex(where: { $0.label == "b.html" }) else { Issue.record("no pin"); return }
        pins.rename(id: pins.pins[index].id, to: "Budget")
        let pin = pins.pins[index]
        pins.unpin(id: pin.id)
        #expect(pins.pins.map(\.label) == ["c.html", "a.html"])
        pins.restore(pin, at: index)
        #expect(pins.pins.map(\.label) == ["c.html", "b.html", "a.html"])
        #expect(pins.pins[1].name == "Budget", "its own name came back")
    }

    @Test func ordinaryPinLabelsStayDistinct() {
        let pins = ArtifactPins(fileURL: nil)
        let html = ArtifactPin(record("/x/weekly-report.html"))
        let pdf = ArtifactPin(record("/x/weekly-report.pdf"))
        pins.pin(html)
        pins.pin(pdf)
        #expect(pins.name(html) == "Weekly Report.html")
        #expect(pins.name(pdf) == "Weekly Report.pdf")
        pins.rename(id: html.id, to: "  My  Report ")
        #expect(pins.pins.last?.name == "My Report")
        #expect(pins.name(pdf) == "Weekly Report")
    }

    @Test func ordinaryPinsPreserveExistingLocalAndGatewayData() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pins-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = ArtifactPins.fileURL(accountId: "acct-1", root: root)
        let sidecar = url.deletingPathExtension().appendingPathExtension("pages.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let archive: JSONValue = ["pages": [["id": "work", "name": "Work", "symbol": "star"]], "current": "work"]
        let bytes = try archive.encoded()
        try bytes.write(to: sidecar)
        let existing: JSONValue = [
            "id": "default\u{1F}/x/report.html", "kind": "file", "value": "/x/report.html",
            "profile": "default", "label": "report.html", "sessionId": "s1", "sessionTitle": "Work",
            "pinnedAt": 900, "page": "work", "size": "large", "title": "My Report",
            "pageTitle": "Report", "jobId": "j1", "version": 4, "chatAt": 1000
        ]
        try JSONValue.array([existing]).encoded().write(to: url)
        let pins = ArtifactPins(fileURL: url)
        #expect(pins.pins.first?.name == "My Report")
        #expect(pins.toggle(record("/x/notes.pdf")))
        PagesCache.flush()
        let reopened = ArtifactPins(fileURL: url)
        let doc = reopened.syncValue()
        #expect(doc["pins"]?[1] == existing)
        #expect(doc["pins"]?[0]?["value"] == "/x/notes.pdf")
        #expect(doc["pins"]?[0]?["page"] == nil)
        #expect(doc["pins"]?[0]?["size"] == nil)
        #expect(doc["pages"] == archive["pages"])
        let after = try Data(contentsOf: sidecar)
        #expect(after == bytes)
        let other = ArtifactPins(fileURL: nil)
        other.adoptSynced(doc, merge: .replace, base: nil)
        #expect(other.syncValue() == doc)
    }

    @Test func followingAChatKeepsOtherDeviceEdits() throws {
        let local = ArtifactPins(fileURL: nil)
        local.toggle(record("/x/notes.pdf"))
        let base = local.syncValue()
        var updated = try #require(base["pins"]?[0]?.object)
        updated["title"] = "Work Notes"
        updated["page"] = "work"
        let remote: JSONValue = ["pins": [.object(updated)]]
        local.follow([record("/x/notes.pdf", session: "s2")])
        local.adoptSynced(remote, merge: .rebase, base: base)
        #expect(local.pins.first?.name == "Work Notes")
        #expect(local.pins.first?.sessionId == "s2")
        #expect(local.syncValue()["pins"]?[0]?["page"] == "work")
    }

    @Test func filePinsJoinThenMergeAcrossDevices() {
        let local = ArtifactPins(fileURL: nil)
        let remote = ArtifactPins(fileURL: nil)
        local.toggle(record("/x/notes.pdf"))
        remote.toggle(record("/x/photo.png", kind: .image))
        local.adoptSynced(remote.syncValue(), merge: .firstContact, base: nil)
        #expect(local.pins.map(\.label) == ["photo.png", "notes.pdf"])
        let base = local.syncValue()
        remote.adoptSynced(base, merge: .replace, base: nil)
        local.toggle(record("/x/photo.png", kind: .image))
        remote.toggle(record("/x/latest.pdf"))
        local.adoptSynced(remote.syncValue(), merge: .rebase, base: base)
        #expect(local.pins.map(\.label) == ["latest.pdf", "notes.pdf"])
    }
}
