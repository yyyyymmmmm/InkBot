// Mac polish 2026-11-06, batch 8 (Files, Changes, Terminal and Status & Maintenance): the words and rules behind the
// fixes that can be checked without a window.

import Foundation
import Testing
@testable import InkBot

struct MacPolish8Tests {
    /// #141: the Files kind column names a kind in words where its extension is no name of its own, and keeps the real
    /// abbreviations.
    @Test func kindColumnNamesKindsInWords() {
        let kind = { (name: String) in MediaKinds.kindWord(name, isDirectory: false) }
        #expect(kind("server.log") == String(localized: "Log File"))
        #expect(kind("deploy.sh") == String(localized: "Shell Script"))
        #expect(kind("yarn.lock") == String(localized: "Lock File"))
        #expect(kind("prod.env") == String(localized: "Environment File"))
        #expect(kind("main.py") == String(localized: "Python Script"))
        #expect(kind("App.swift") == String(localized: "Swift Source"))
        #expect(kind("notes.yml") == "YAML")
        // Real abbreviations, Markdown and Text as before.
        #expect(kind("huge.sql") == "SQL")
        #expect(kind("data.json") == "JSON")
        #expect(kind("report.pdf") == "PDF")
        #expect(kind("photo.jpg") == "JPEG")
        #expect(kind("README.md") == String(localized: "Markdown"))
        #expect(kind("notes.txt") == String(localized: "Text"))
        // Upper-case extensions read the same; nothing to go on is a document; a folder is a folder.
        #expect(kind("BUILD.LOG") == String(localized: "Log File"))
        #expect(kind("Makefile") == String(localized: "Document"))
        #expect(kind(".gitignore") == String(localized: "Document"))
        // Review: the usual env files, wherever their dots fall; a .key file is a key, not a Keynote.
        #expect(kind(".env") == String(localized: "Environment File"))
        #expect(kind(".env.local") == String(localized: "Environment File"))
        #expect(kind(".ENV.example") == String(localized: "Environment File"))
        #expect(kind("config/.env.production") == String(localized: "Environment File"))
        #expect(kind(".envrc") == String(localized: "Document"))
        #expect(kind("server.key") == String(localized: "Key File"))
        #expect(MediaKinds.kindWord("site", isDirectory: true) == String(localized: "Folder"))
        #expect(MediaKinds.kindWord("archive.d.log", isDirectory: true) == String(localized: "Folder"))
    }
}
