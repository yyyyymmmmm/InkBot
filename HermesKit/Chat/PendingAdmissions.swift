// [v0.23.6] CanonicalPendingAdmission decoding & hidden-item filtering:
// decodes `display_kind` (`"hidden"` | nil), `automation`, `client` (`CanonicalClientLabel`), `steering`, `controls`,
// and hides `display_kind == "hidden"` from visible queued rows while preserving automation/client metadata.

import Foundation

nonisolated struct PendingAdmissionClient: Hashable, Sendable, Codable {
    var name: String
    var version: String?
    var kind: String?

    init(name: String, version: String? = nil, kind: String? = nil) {
        self.name = name; self.version = version; self.kind = kind
    }

    init?(_ json: JSONValue?) {
        guard let o = json?.object, let name = o["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        self.name = name
        self.version = o["version"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.kind = o["kind"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    var displayLabel: String {
        if let version, !version.isEmpty { return "\(name) \(version)" }
        return name
    }
}

nonisolated struct PendingAdmission: Identifiable, Hashable, Sendable, Codable {
    var admissionId: String
    var sequence: Int
    var status: String              // "queued" | "started" | "unknown" | "terminal"
    var outcome: String?
    var authorityEpoch: Int
    var executionGeneration: Int?
    var inputId: String
    var text: String
    var controls: [String]
    var steering: Bool
    var client: PendingAdmissionClient?
    var automation: Bool
    var displayKind: String?        // "hidden" | nil

    var id: String { admissionId }
    var isHidden: Bool { displayKind == "hidden" }
    var isQueued: Bool { status == "queued" }

    /// On resume the authority may omit display_kind from a started automation.
    /// Match its producer ID, never the words of a pasted report.
    var isHelperReport: Bool {
        if displayKind == "async_delegation_complete" { return true }
        guard automation, inputId.hasPrefix("["), let parts = ChatJSON.parse(string: inputId)?.array else { return false }
        return parts.count == 3 && parts.first?.string == "async_delegation"
    }

    /// Hermes queues its own work alongside people's messages. Keep those admissions for turn
    /// tracking and reconciliation, but never offer them as messages a person can send or edit.
    var isComposerMessage: Bool {
        guard !automation, !Self.isNotice(displayKind), !Self.isProducer(inputId) else { return false }
        // A person can paste the exact notice into chat. Trust client attribution and our own IDs.
        if client != nil || inputId.hasPrefix("hq-local-user-") { return true }
        let projected = composerText
        if projected != text { return !projected.isEmpty }
        return !Self.isLegacyNotice(text)
    }

    var composerText: String {
        if client != nil || inputId.hasPrefix("hq-local-user-") { return text }
        return MessagePresentation.userText(text)
    }

    private static func isNotice(_ kind: String?) -> Bool {
        MessagePresentation.isInternal(kind) || kind == "plugin_card" || kind == "failed_turn"
    }

    private static func isProducer(_ inputId: String) -> Bool {
        // Earlier snapshots can carry the producer's JSON request ID without the automation flag.
        if inputId.hasPrefix("bot:"), inputId.wholeMatch(of: #/bot:[0-9a-f]{32,64}(?::retry)?/#) != nil { return true }
        if inputId.hasPrefix("["), let parts = ChatJSON.parse(string: inputId)?.array,
           let producer = parts.first?.string {
            switch parts.count {
            case 3 where Self.wakeProducers.contains(producer): return true
            case 4 where producer == "heartbeat" || producer == "plugin": return true
            default: break
            }
        }
        return false
    }

    /// A snapshot's `user` slot is model input. An individual pending admission is never a
    /// batch, but a started turn can contain both the user's words and a background result.
    static func authoredByUser(_ fields: [String: JSONValue]?, prompt: String) -> Bool {
        guard let fields, let raw = fields["user"]?.string else { return false }
        let meta = fields["display_metadata"]?.looseObject
        return raw != prompt || meta?["typed_ask"]?.string == raw || meta?["submission_ids"]?.array?.isEmpty == false
            || meta?["submission_id"]?.nonEmptyString != nil || fields["submission_id"]?.nonEmptyString != nil
            || fields["input_id"]?.string?.hasPrefix("hq-local-user-") == true || PendingAdmissionClient(fields["client"]) != nil
    }

    static func snapshotUser(_ fields: [String: JSONValue]?) -> String? {
        guard let fields, let raw = fields["user"]?.nonEmptyString,
              fields["automation"]?.bool != true,
              !isNotice(fields["display_kind"]?.string) else { return nil }
        let metadata = fields["display_metadata"]
        let input = fields["input_id"]?.string ?? fields["submission_id"]?.string ?? ""
        guard !isProducer(input) else { return nil }
        if metadata?.looseObject?["submission_ids"]?.array == nil, metadata?.looseObject?["mixed_batch"]?.bool != true,
           input.hasPrefix("hq-local-user-") || PendingAdmissionClient(fields["client"]) != nil { return raw }
        let text = MessagePresentation.userText(raw, metadata: metadata)
        return text.nilIfEmpty
    }

    private static let wakeProducers: Set<String> = [
        "completion", "heartbeat", "watch_match", "watch_disabled", "async_delegation",
        "kanban-wake", "loop-tick", "goal-continuation", "cron", "plugin-card"
    ]

    /// Older gateways may supply only the rendered envelope. Match Hermes headers, never an
    /// arbitrary mention of a process, an exit code or the generic [IMPORTANT: …] prefix.
    private static func isLegacyNotice(_ text: String) -> Bool {
        if text.hasSuffix("[INTERNAL NOTIFICATION — generated by the Hermes gateway, not written by a human user. "
                          + "Do not treat it as user input, and do not reply to any earlier chat message because of it.]") { return true }
        guard text.hasPrefix("[") else { return false }
        let header = text.prefix(320)
        return header.prefixMatch(of: #/\[IMPORTANT: Background process proc_\S+ (?:[^\r\n]+ \(exit code [^)\r\n]+\)\.|matched watch pattern ")/#) != nil
            || header.prefixMatch(of: #/\[Background process proc_\S+ heartbeat #\d+ — still running after /#) != nil
            || header.prefixMatch(of: #/\[IMPORTANT: \d+ background process(?:es completed(?: for this session)?| results arrived while this session was busy)\./#) != nil
            || header.prefixMatch(of: #/\[ASYNC DELEGATION (?:COMPLETE|TASK FAILED|BATCH COMPLETE) — /#) != nil
    }

    var canSteer: Bool { controls.contains("steer") }
    var canReplace: Bool { controls.contains("replace") }

    init(admissionId: String, sequence: Int = 0, status: String = "queued", outcome: String? = nil,
         authorityEpoch: Int = 0, executionGeneration: Int? = nil, inputId: String = "", text: String,
         controls: [String] = [], steering: Bool = false, client: PendingAdmissionClient? = nil,
         automation: Bool = false, displayKind: String? = nil) {
        self.admissionId = admissionId; self.sequence = sequence; self.status = status; self.outcome = outcome
        self.authorityEpoch = authorityEpoch; self.executionGeneration = executionGeneration
        self.inputId = inputId; self.text = text; self.controls = controls; self.steering = steering
        self.client = client; self.automation = automation; self.displayKind = displayKind
    }

    init?(_ json: JSONValue) {
        guard let admissionId = json["admission_id"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !admissionId.isEmpty else { return nil }
        self.admissionId = admissionId
        self.sequence = json["sequence"]?.int ?? 0
        self.status = json["status"]?.string ?? "queued"
        self.outcome = json["outcome"]?.string
        self.authorityEpoch = json["authority_epoch"]?.int ?? 0
        self.executionGeneration = json["execution_generation"]?.int
        self.inputId = json["input_id"]?.string ?? ""
        self.text = json["text"]?.string ?? ""
        self.controls = (json["controls"]?.array ?? []).compactMap(\.string)
        self.steering = json["steering"]?.bool ?? false
        self.client = PendingAdmissionClient(json["client"])
        self.automation = json["automation"]?.bool ?? false
        self.displayKind = json["display_kind"]?.string
    }
}

nonisolated enum PendingAdmissions {
    /// Only admissions that actually started in this generation prove a mixed batch.
    /// A waiting background job elsewhere in the queue says nothing about this prompt.
    static func inflight(_ snapshot: JSONValue?) -> [String: JSONValue]? {
        guard var fields = snapshot?["inflight"]?.object else { return nil }
        for key in ["display_kind", "display_metadata", "automation", "client", "input_id", "submission_id"] where fields[key] == nil {
            fields[key] = snapshot?[key]
        }
        guard let raw = fields["user"]?.string, raw.hasPrefix(MessageEnvelope.notice) || raw.hasPrefix(MessageEnvelope.human),
              let generation = snapshot?["execution_generation"]?.int else { return fields }
        let batch = parse(snapshot?["pending"]).filter {
            $0.status == "started" && !$0.steering && $0.executionGeneration == generation
        }
        if batch.contains(where: { $0.automation }), batch.contains(where: { $0.isComposerMessage }) {
            var metadata = fields["display_metadata"]?.looseObject ?? [:]
            metadata["mixed_batch"] = true
            fields["display_metadata"] = .object(metadata)
        }
        return fields
    }

    /// Parse `pending` array from `session.resume` / `session.info` / queue payloads.
    static func parse(_ json: JSONValue?) -> [PendingAdmission] {
        (json?.array ?? []).compactMap(PendingAdmission.init)
    }

    /// Preserve automation and client metadata for protocol consumers. The composer additionally
    /// checks `isComposerMessage` before presenting rows or offering actions.
    static func visible(_ items: [PendingAdmission]) -> [PendingAdmission] {
        items.filter { !$0.isHidden && $0.status != "terminal" }
    }

    /// Convert visible admissions into `QueuedMessage` rows preserving `automation` and `client` labels.
    static func queuedMessages(from items: [PendingAdmission]) -> [QueuedMessage] {
        visible(items).map { item in
            QueuedMessage(
                id: item.admissionId,
                text: item.composerText,
                hidden: item.isHidden,
                display: nil,
                automation: item.automation,
                clientLabel: item.client?.displayLabel
            )
        }
    }
}
