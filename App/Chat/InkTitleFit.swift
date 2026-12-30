import UIKit

/// Visual text only. Keep the full title in the session, the accessibility
/// label and the long-press menu, including when the bar is temporarily narrow.
@MainActor enum InkTitleFit {
    static let maximum: CGFloat = 184
    static let desktopMaximum: CGFloat = 350

    static func maxWidth(in viewport: CGFloat, available: CGFloat) -> CGFloat {
        max(InkBotHeaderMetrics.action, min(maximum, floor(viewport / 2), available))
    }

    /// Phone display only. Match complete, separated fields, never a loose
    /// substring, a bare year, a release number, or an ordinary time of day.
    static func phoneTopic(_ title: String, project: String?, manual: Bool) -> String {
        guard !manual else { return title }
        var text = title
        if let project, !project.isEmpty, text.hasPrefix(project) {
            let rest = text.dropFirst(project.count).drop(while: \.isWhitespace)
            if let separator = rest.first, "·|｜:：—–".contains(separator) || rest.hasPrefix("- ") {
                let topic = rest.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
                if !topic.isEmpty { text = topic }
            }
        }
        // Without a distinct field separator, require both the date and time.
        let date = #"20[0-9]{2}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])"#
        let time = #"(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?"#
        let suffix = #"(?:\s*[·|｜—–]\s*|\s+-\s+)\#(date)(?: \#(time))?$|\s+\#(date) \#(time)$"#
        if let match = text.range(of: suffix, options: .regularExpression) {
            let topic = text[..<match.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !topic.isEmpty { text = topic }
        }
        return text
    }

    /// Measure the shaped string, including kerning, fallback fonts and the
    /// ellipsis. All cuts are at Swift Character boundaries.
    static func display(_ title: String, width: CGFloat, font: UIFont, peers: @autoclosure () -> [String] = []) -> String {
        func fits(_ text: String) -> Bool {
            ceil((text as NSString).size(withAttributes: [.font: font]).width) <= width
        }
        guard width > 0, !title.isEmpty else { return "" }
        let text = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        // Bound the shaping work even for a pasted document or URL. The
        // remaining text still participates in identifying the suffix.
        let start = text.prefix(96)
        if start.endIndex == text.endIndex, fits(text) { return text }
        guard fits("…") else { return "" }

        func prefix(followedBy ending: String) -> String {
            var left = 0, right = start.count
            while left < right {
                let length = (left + right + 1) / 2
                if fits(String(start.prefix(length)) + ending) { left = length }
                else { right = length - 1 }
            }
            var part = start.prefix(left)
            while let last = part.last, last.isWhitespace || "·|｜/／:：-–—".contains(last) { part.removeLast() }
            return String(part)
        }
        let ordinary = prefix(followedBy: "…")
        guard !ordinary.isEmpty else { return "…" }
        let minimum = String(ordinary.prefix(2))
        let end = String(text.suffix(48))
        let matches = peers().filter { $0 != title && $0.hasPrefix(ordinary) }
        let suffix = preferredSuffix(end)
        if let suffix, !matches.contains(where: { $0.hasSuffix(suffix) }) {
            if fits(minimum + "…" + suffix) {
                return prefix(followedBy: "…" + suffix) + "…" + suffix
            }
            // At larger type sizes, drop the year as a whole before
            // shortening an identifier. Avoid ambiguous snippets like 6-12-23.
            if let range = suffix.range(of: #"[0-9]{1,2}(?:[-/][0-9]{1,2}|月[0-9]{1,2}日)$"#, options: .regularExpression) {
                let monthDay = String(suffix[range])
                if fits(minimum + "…" + monthDay) {
                    return prefix(followedBy: "…" + monthDay) + "…" + monthDay
                }
            }
            if suffix.last?.isNumber == true {
                let tail = fittingEnd(suffix) { fits(String(ordinary.prefix(1)) + "…" + $0) }
                if !tail.isEmpty { return prefix(followedBy: "…" + tail) + "…" + tail }
            }
        }
        if !matches.isEmpty {
            // Siblings can share both a project prefix and a version suffix.
            // Prefer the differing term when the final few characters collide.
            let tail = fittingEnd(String(end.suffix(3))) { fits(minimum + "…" + $0) }
            if !tail.isEmpty, !matches.contains(where: { $0.hasSuffix(tail) }) {
                return prefix(followedBy: "…" + tail) + "…" + tail
            }
            if let shared = matches.lazy.map({ peer in
                zip(text, peer).prefix(while: { $0.0 == $0.1 }).count
            }).max() {
                let distinct = text.dropFirst(shared)
                var piece = ""
                for character in distinct.prefix(4) {
                    guard fits(minimum + "…" + piece + String(character) + "…") else { break }
                    piece.append(character)
                }
                if !piece.isEmpty {
                    let ending = "…" + piece + (piece.count < distinct.count ? "…" : "")
                    return prefix(followedBy: ending) + ending
                }
            }
        }
        if let suffix, fits(minimum + "…" + suffix) {
            return prefix(followedBy: "…" + suffix) + "…" + suffix
        }
        return ordinary + "…"
    }

    private static func fittingEnd(_ text: String, fits: (String) -> Bool) -> String {
        var tail = ""
        for character in text.reversed() {
            let candidate = String(character) + tail
            guard fits(candidate) else { break }
            tail = candidate
        }
        return String(tail.drop(while: { $0.isWhitespace || "·|｜/／:：-–—.".contains($0) }))
    }

    private static func preferredSuffix(_ end: String) -> String? {
        // Match dates, release numbers and identifiers independently of
        // punctuation. A short, explicitly separated last component is useful
        // even when its language isn't in the release-name list.
        let pattern = #"(?i)(?:[0-9]{2,4}年)?[0-9]{1,2}月[0-9]{1,2}日$|(?:(?<![a-z])[a-z]{1,6}[-#]?|[v#])?[0-9]+(?:[./-][0-9]+)*(?:版)?$|(?:正式版|修订版|最终版|测试版|草稿|线上|线下|生产|测试|预发|开发|正式|beta|alpha|release|draft|final)$"#
        if let match = end.range(of: pattern, options: .regularExpression) {
            return String(end[match])
        }
        guard let split = end.rangeOfCharacter(from: CharacterSet(charactersIn: "·|｜/／:：–—"), options: .backwards) else {
            return nil
        }
        let last = end[split.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return last.isEmpty ? nil : last
    }
}
