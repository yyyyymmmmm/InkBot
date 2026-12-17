import Foundation
import Testing
@testable import InkBot

@Suite struct InkBotPromptDeploymentTests {
    private func snapshot(_ id: String, legacy: Bool = false) throws -> InkBotPromptSnapshot {
        var fields: [String: JSONValue] = [
            "id": .string(id), "profile": .string("demo"), "current": .string("old"), "proposed": .string("old\nnew"),
            "canApply": .bool(true), "digest": .string("demo"), "detail": .string(""),
            "canRestore": .bool(true), "restoreContent": .string("")
        ]
        if !legacy {
            fields["canReplace"] = .bool(true)
            fields["replacement"] = .string("new")
            fields["memoryEntries"] = .array([.string("old")])
            fields["memoryTemplate"] = .string("sample")
            fields["memoryLimit"] = .number(20)
        }
        return try JSONDecoder().decode(InkBotPromptSnapshot.self, from: JSONValue.object(fields).encoded())
    }

    @Test func chooseTemplate() throws {
        let item = try snapshot("SOUL.md")
        #expect(item.initialChoice == .keep)
        #expect(item.request(.keep, memoryConfirmed: true) == nil)
        #expect(item.target(.apply) == "old\nnew")
        #expect(item.target(.replace) == "new")
        #expect(item.target(.restore) == "")
        #expect(item.request(.replace, memoryConfirmed: false)?["action"]?.string == "replace")
        #expect(item.request(.replace, memoryConfirmed: true)?["confirmMemory"] == nil)
        #expect(item.changes(to: "new").contains("− 1  old"))
        #expect(item.changes(to: "new").contains("+ 1  new"))
    }

    @Test func explicitMemoryConsent() throws {
        for key in ["INBOX.md", "MEMORY.md", "memory/people/INDEX.md", "memory/people/_template.md", "memory/scenes/work.md"] {
            let item = try snapshot(key)
            #expect(item.initialChoice == .apply)
            #expect(item.request(.replace, memoryConfirmed: false, text: "next", index: 0) == nil)
            #expect(item.request(.replace, memoryConfirmed: true, text: "next", index: 2) == nil)
            let edit = item.request(.replace, memoryConfirmed: true, text: "next", index: 0)
            #expect(edit?["confirmMemory"]?.bool == true)
            #expect(edit?["entryIndex"]?.int == 0)
            #expect(edit?["memoryText"]?.string == "next")
            #expect(item.target(.apply, text: " next ") == "old\n§\nnext")
            #expect(item.target(.apply, text: "sample") == nil)
            #expect(item.target(.apply, text: "one\n§\ntwo") == nil)
            #expect(item.target(.apply, text: String(repeating: "x", count: 21)) == nil)
            #expect(item.request(.apply, memoryConfirmed: true, text: "next")?["confirmMemory"] == nil)
            #expect(item.request(.restore, memoryConfirmed: true)?["confirmMemory"]?.bool == true)
            #expect(item.request(.restore, memoryConfirmed: false) == nil)
            let old = try snapshot(key, legacy: true)
            #expect(old.request(.apply, memoryConfirmed: true, text: "next") == nil)
            #expect(old.request(.restore, memoryConfirmed: true) == nil)
        }
    }

    @Test func legacyBridgeDoesNotAllowReplace() throws {
        let item = try snapshot("AGENTS.md", legacy: true)
        #expect(item.request(.replace, memoryConfirmed: true) == nil)
        #expect(item.request(.apply, memoryConfirmed: false)?["action"]?.string == "apply")
    }
}

@Suite struct InkBotSkillChoiceTests {
    private func skill(_ id: String, _ state: String) -> KitEntry {
        KitEntry(id: id, title: id, category: "skill", state: state, detail: "", sha256: "package", token: "check")
    }

    @Test func explicitOverwritesOnly() throws {
        let personal = skill("inkbot-demo", "modified")
        var other = skill("inkbot-demo-extra", "missing")
        other.warning = "需授权"
        #expect(!personal.recommended && !other.recommended)
        let body = try KitEntry.request([personal, other], restore: false)
        #expect(body["overwrite"] == .array([.string(personal.id)]))
        #expect(body["tokens"]?[other.id]?.string == "check")
        other.token = nil
        #expect(throws: URLError.self) { try KitEntry.request([personal, other], restore: false) }
        #expect(throws: URLError.self) { try KitEntry.request([personal, personal], restore: false) }
    }

    @Test func verifyRestoredFilesByContent() {
        var source = skill("inkbot-demo", "current")
        source.restoreSha256 = "personal"
        var result = skill(source.id, "modified")
        result.installedSha256 = "personal"
        #expect(source.verified(after: result, restore: true))
        result.installedSha256 = "different"
        #expect(!source.verified(after: result, restore: true))
        source.restoreSha256 = ""
        #expect(source.verified(after: skill(source.id, "missing"), restore: true))
        #expect(!source.verified(after: skill(source.id, "current"), restore: true))
        source.restoreSha256 = nil
        #expect(!source.verified(after: skill(source.id, "current"), restore: true))
    }
}
