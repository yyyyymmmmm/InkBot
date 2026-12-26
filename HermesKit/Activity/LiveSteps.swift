// Session and bot previews show the newest unfinished visible call. Parallel calls may finish out
// of order. A completed call must not keep saying “Reading” while the bot is preparing the answer.
import Foundation

nonisolated struct LiveSteps: Equatable {
    /// Runtime id → its newest step in a few words ("reading package.json", ToolNow.phrase).
    private(set) var byRuntime: [String: String] = [:]

    private struct Running: Equatable {
        var id: String?
        var name: String
        var words: String
        var percent: Int?

        var summary: String {
            guard let percent else { return words }
            return String(localized: "\(words) · \(percent)%")
        }
    }
    private var pending: [String: [Running]] = [:]

    /// Folds one frame of its runtime's chat; true when that chat's words changed. `roster` names a bot a
    /// `message_agent` call writes to ("messaging Ivy", not its handle).
    mutating func handle(_ event: GatewayEvent, roster: [DeliveryMessages.Seat] = []) -> Bool {
        let runtime = event.sessionId
        guard !runtime.isEmpty else { return false }
        let p = event.payload
        switch event.type {
        case "tool.generating":
            guard pending[runtime] == nil else { return false }
            guard let name = p["name"]?.nonEmptyString, !ToolPresentation.isSilent(name) else {
                return set(runtime, nil)
            }
            return set(runtime, ToolNow.preparing(name))
        case "status.update":
            guard pending[runtime] == nil else { return false }
            switch p["kind"]?.string {
            case "compacting", "compressing": return set(runtime, String(localized: "Organizing context…"))
            case "compacted", "ready": return set(runtime, nil)
            default: return false
            }
        case "reasoning.delta", "reasoning.available", "message.interim":
            return byRuntime[runtime] != nil && pending[runtime] == nil && set(runtime, nil)
        case "tool.start":
            // A silent step (todo, a reaction) leaves the one before it named, as the thinking row does.
            guard let name = p["name"]?.nonEmptyString, !ToolPresentation.isSilent(name) else {
                return pending[runtime] == nil && set(runtime, nil)
            }
            let id = p["tool_id"]?.nonEmptyString
            let words = Self.phrase(name, payload: p, roster: roster)
            if let id { pending[runtime]?.removeAll { $0.id == id } }
            pending[runtime, default: []].append(Running(id: id, name: name, words: words))
            return set(runtime, words)
        case "tool.progress":
            guard let id = p["tool_id"]?.nonEmptyString,
                  let index = pending[runtime]?.lastIndex(where: { $0.id == id }),
                  let percent = ToolProgress(p)?.percent, pending[runtime]?[index].percent != percent else { return false }
            pending[runtime]?[index].percent = percent
            let summary = pending[runtime]?.last?.summary
            return set(runtime, summary)
        case "tool.complete":
            guard var calls = pending[runtime] else { return set(runtime, nil) }
            let id = p["tool_id"]?.nonEmptyString
            let name = p["name"]?.nonEmptyString
            guard let index = calls.lastIndex(where: {
                if let id { return $0.id == id }
                return $0.id == nil && (name == nil || name == $0.name)
            }) else { return false }
            calls.remove(at: index)
            pending[runtime] = calls.isEmpty ? nil : calls
            return set(runtime, calls.last?.summary)
        case "message.delta":
            guard byRuntime[runtime] != nil, !LiveChatText.isBlank(p["text"]) else { return false }
            return set(runtime, nil)                                   // the reply writes
        case "message.start", "message.complete", "error", "session.interrupt":
            return set(runtime, nil)
        case "session.info":
            return p["running"]?.bool == false ? set(runtime, nil) : false
        default:
            return false
        }
    }

    /// The turn ended (heard another way, or its chat went): its words go.
    mutating func clear(_ runtime: String) -> Bool { set(runtime, nil) }

    mutating func reset() { byRuntime = [:]; pending = [:] }

    /// "Reading package.json…": a step's words as a row's live line.
    static func line(_ phrase: String) -> String {
        let words = phrase.prefix(1).uppercased() + phrase.dropFirst()
        return words.hasSuffix("…") || words.hasSuffix("%") ? words : words + "…"
    }

    /// A `tool.start` frame's few words: its arguments as the chat reads them (`args`, `arguments`, else `args_text`).
    static func phrase(_ name: String, payload p: JSONValue, roster: [DeliveryMessages.Seat]) -> String {
        var args = Hydration.firstNonEmptyObject([p["args"], p["arguments"]])
        if args.isEmpty { args = ToolArgs.parse(p["args_text"]?.string) }
        if args.isEmpty, let context = p["context"]?.nonEmptyString { args["context"] = .string(context) }
        if name == BotDMs.tool, !roster.isEmpty, let target = args["target"]?.string {
            return String(localized: "messaging \(ToolNow.short(BotDMs.sender(target, roster: roster).name))")
        }
        return ToolNow.phrase(name, args: args)
    }

    private mutating func set(_ runtime: String, _ words: String?) -> Bool {
        if words == nil { pending[runtime] = nil }
        guard byRuntime[runtime] != words else { return false }
        byRuntime[runtime] = words
        return true
    }
}

nonisolated enum LiveChatText {
    /// A delta's text is empty or only spaces (a string, or the parts list some relays send).
    static func isBlank(_ value: JSONValue?) -> Bool {
        switch value {
        case .string(let s)?: return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .array(let items)?:
            return items.allSatisfy { item in
                let text = item.string ?? item["text"]?.string ?? item["output_text"]?.string ?? ""
                return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        default: return true
        }
    }
}
