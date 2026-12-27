import Foundation

/// Read-only presentation. The model and queue must retain the complete original envelope.
nonisolated enum MessagePresentation {
    static func isInternal(_ kind: String?) -> Bool { MessageEnvelope.isInternal(kind) }

    static func userText(_ raw: String, metadata: JSONValue? = nil) -> String {
        guard raw.first == "[" else { return raw }
        let meta = metadata?.looseObject
        if meta?["typed_ask"]?.string == raw { return raw }
        let count = meta?["submission_ids"]?.array?.count
        let explicit = meta?["mixed_batch"]?.bool == true
        guard let projected = MessageEnvelope.projected(raw, mixed: explicit, humanCount: count) else { return raw }
        if projected.isEmpty && meta?["submission_id"]?.nonEmptyString != nil { return raw }
        return projected
    }

    static func preview(_ raw: String, role: String? = nil, kind: String? = nil,
                        metadata: JSONValue? = nil) -> String? {
        guard !raw.isEmpty, kind != "failed_turn", kind != "hidden" else { return nil }
        if isInternal(kind) {
            // These are actual deliveries to the reader. Let the existing preview parser
            // extract the sender and message, just as it does for ordinary deliveries.
            guard kind == "internal_notification" || kind == "process_complete" else { return nil }
            let body = Hydration.strippingOrigin(Hydration.strippingTurnContext(raw))
            if body.hasPrefix("[IMPORTANT: "), BotDMs.isDelivery(body) {
                if case .replied(let reply) = BotDMs.outcome(body) { return reply }
                return nil
            }
            if CronDeliveries.mayBeCron(body), CronDeliveries.parse(body) != nil { return body }
            if DeliveryMessages.mayBeDelivery(body), DeliverySender.parse(body) != nil { return body }
            return nil
        }
        if role == "user" {
            let text = userText(raw, metadata: metadata)
            guard !text.isEmpty else { return nil }
            let meta = metadata?.looseObject
            if text != raw || meta?["typed_ask"]?.string == raw || meta?["submission_id"]?.nonEmptyString != nil
                || meta?["submission_ids"]?.array?.isEmpty == false {
                return ChatTranscript.visibleUserQuote(text)
            }
        }
        guard let visible = MessageEnvelope.preview(raw, role: role, kind: kind), !visible.isEmpty else { return nil }
        return role == "user" || role == nil ? ChatTranscript.visibleUserQuote(visible) : visible
    }
}
