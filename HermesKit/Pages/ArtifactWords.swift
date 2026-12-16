// The Artifacts page's words (docs/spec/1x-pages.md §5.5, §5.7): day headers and row subtitles
// (`S/ui-pages/artifact-list.tsx:22-63`) and the empty texts (`S/fe-pages-r6.ts:63-76`).

import Foundation

nonisolated enum ArtifactListWords {
    private static func daysAgo(_ date: Date, _ now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// "Today", "Yesterday", the weekday within the week, else "September 10" ("September 10, 2025").
    static func day(_ timestamp: Double, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard timestamp.isFinite else { return String(localized: "Earlier") }
        let date = Date(timeIntervalSince1970: timestamp / 1000)
        let days = daysAgo(date, now, calendar: calendar)
        if days <= 0 { return String(localized: "Today") }
        if days == 1 { return String(localized: "Yesterday") }
        if days < 7 { return JobWords.displayWeekday(JobWords.weekdayIndex(date, calendar: calendar), calendar: calendar) }
        let format = JobWords.sameYear(date, now, calendar: calendar) ? String(localized: "MMMM d") : String(localized: "MMMM d, yyyy")
        return ListTime.formatter(format, calendar: calendar).string(from: date)
    }

    private static let runStamp = RX(#" · (?:[A-Z][a-z]{2,8},? )?[A-Z][a-z]{2} \d{1,2}(?:, \d{4})?,? \d{1,2}:\d{2}(?:\s?[AP]M)?$"#)

    /// "Hermes Projects · 6:02 AM": where it came from and when (a run title's own stamp removed).
    /// [artifact-rows] Owner 2026-11-10 (design pick 10): the row's two halves, for the row that puts the time at its
    /// trailing edge: the chat it came from ("" when untitled) and when ("6:20 PM" within the week, else a date).
    static func parts(sessionTitle: String, timestamp: Double, now: Date = Date(), calendar: Calendar = .current) -> (chat: String, when: String) {
        let date = Date(timeIntervalSince1970: timestamp / 1000)
        let when = daysAgo(date, now, calendar: calendar) < 7 ? JobWords.clock(date, calendar: calendar)
            : ListTime.string(date, now: now, calendar: calendar)
        return (runStamp.replace(sessionTitle.pgTrim, with: "", all: false), when)
    }

    static func subtitle(sessionTitle: String, timestamp: Double, now: Date = Date(), calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: timestamp / 1000)
        let when = daysAgo(date, now, calendar: calendar) < 7 ? JobWords.clock(date, calendar: calendar)
            : ListTime.string(date, now: now, calendar: calendar)
        let title = runStamp.replace(sessionTitle.pgTrim, with: "", all: false)
        return [title, when].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Rows grouped by day, in the order given (newest first).
    static func days(_ items: [ArtifactRecord], now: Date = Date(), calendar: Calendar = .current) -> [(day: String, items: [ArtifactRecord])] {
        KanbanModel.groupBy(items) { day($0.timestamp, now: now, calendar: calendar) }.map { ($0.heading, $0.items) }
    }

    /// What an empty list says (it looked only at recent chats).
    static func empty(filter: ArtifactRecord.Kind?, bot: String?, query: String) -> (title: String, description: String) {
        let words = query.pgTrim
        let kind: String
        switch filter {
        case .image: kind = String(localized: "images")
        case .file: kind = String(localized: "files")
        case .link: kind = String(localized: "links")
        case nil: kind = String(localized: "artifacts")
        }
        let Kind = kind.prefix(1).uppercased() + kind.dropFirst()
        if !words.isEmpty {
            return (String(localized: "No Results for “\(words)”"), filter != nil ? String(localized: "No \(kind) match. Try All, or another word.") : String(localized: "Check the spelling, or try another word."))
        }
        let what: String
        switch filter {
        case .image: what = String(localized: "Images your bots make or share")
        case .file: what = String(localized: "Files your bots create or send")
        case .link: what = String(localized: "Links from your chats")
        case nil: what = String(localized: "Images, files and links from your chats")
        }
        if let bot {
            return (String(localized: "No \(Kind) in \(bot)’s Recent Chats"), String(localized: "\(what) appear here. Artifacts looks through \(bot)’s 50 most recent chats."))
        }
        return (String(localized: "No \(Kind) in Recent Chats"), String(localized: "\(what) appear here. Artifacts looks through the 50 most recent chats of each bot."))
    }
}

/// A scheduled job's current name for the Artifacts page, from the server's job list
/// (`GET /api/cron/jobs`): a cron run's artifacts are named after the job as it is called now
/// (`JobWords.humanJobTitle`, the Jobs page's own rule), not the title frozen when the run started.
/// A job the list no longer holds was deleted: its runs keep their own title, marked deleted.
/// Until a list has loaded (or when reading it failed) nothing is renamed and nothing is called
/// deleted, so an offline visit never invents a deletion.
nonisolated struct ArtifactJobNames: Sendable, Equatable {
    /// "<profile>|<job id>" → the job's current name, as the Jobs page says it. Ids repeat across profiles.
    private(set) var titles: [String: String] = [:]
    /// A job list has loaded for this scope, so a missing job really is gone.
    private(set) var loaded = false

    static let empty = ArtifactJobNames()

    init() {}

    init(jobs: [CronJob]) {
        // The Jobs page's spelling of words other jobs' names use ("GBrain"), so both pages agree.
        let casing = JobWords.knownWordCasing(jobs.map(JobWords.jobTitle))
        for job in jobs {
            titles[job.key] = JobWords.humanJobTitle(JobWords.jobTitle(job), casing: casing)
        }
        loaded = true
    }

    /// The job a run session belongs to, from the id the server gives it
    /// (`cron_<jobid>_<YYYYmmdd_HHMMSS>`); nil for any other chat. A `cron_output` script row is not a
    /// session and is never named after a job here: its output is read on the job's own page.
    static func jobId(fromSessionId id: String, source: String?) -> String? {
        if let source, !source.isEmpty, source != "cron" { return nil }
        guard id.hasPrefix("cron_"), !id.hasPrefix("cron_output") else { return nil }
        let rest = String(id.dropFirst("cron_".count))
        // <jobid>_<YYYYmmdd>_<HHMMSS>: the stamp is the last two underscore pieces; a job id may hold
        // underscores and dashes of its own.
        let pieces = rest.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count >= 3 else { return nil }
        let day = pieces[pieces.count - 2], time = pieces[pieces.count - 1]
        guard day.count == 8, day.allSatisfy(\.isNumber), time.count == 6, time.allSatisfy(\.isNumber) else { return nil }
        let jobId = pieces.dropLast(2).joined(separator: "_")
        return jobId.isEmpty ? nil : jobId
    }

    /// What the row calls the chat this artifact came from: the job's current name for a cron run, its
    /// own title marked "Deleted job" when the job is gone, and nil (keep `sessionTitle`) for an
    /// ordinary chat or before any job list has loaded.
    func title(for record: ArtifactRecord) -> String? {
        let jobId = record.cronJobId.flatMap { $0.pgTrim.isEmpty ? nil : $0.pgTrim }
            ?? Self.jobId(fromSessionId: record.sessionId, source: record.sessionSource)
        guard let jobId, loaded else { return nil }
        let profile = (record.profile ?? "").pgTrim
        if let name = titles[(profile.isEmpty ? "default" : profile) + "|" + jobId] { return name }
        // A kept record from before profiles were stamped: the job id alone, when only one job holds it.
        if profile.isEmpty {
            let matches = titles.filter { $0.key.hasSuffix("|" + jobId) }
            if matches.count == 1 { return matches.values.first }
        }
        let own = ArtifactListWords.parts(sessionTitle: record.sessionTitle, timestamp: record.timestamp).chat
        return own.isEmpty ? String(localized: "Deleted job") : String(localized: "\(own) · Deleted job")
    }
}
