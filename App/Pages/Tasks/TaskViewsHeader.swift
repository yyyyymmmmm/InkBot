import Foundation

/// What a hold on a list's pill offers.
struct TaskListActions {
    /// [task-lists] The Edit List sheet: name, colour, icon, the bot that keeps it.
    var edit: (String) -> Void
    var rename: (String) -> Void
    var move: (String, Int) -> Void
    var delete: (String) -> Void
    var newList: () -> Void
}

/// [mac-tasks-row] Which of the Mac's view pills fit in one row.
enum TaskViewsFit {
    struct Result: Equatable {
        var shown: Set<String>
        var more: Bool
    }

    /// All of them (and New List's "+") when they fit. Otherwise as many as fit in order beside the More pill, the
    /// picked one always among them (in its own place, the last that fit giving way). Unmeasured: all, no More.
    /// `forceMore`: the row already overflowed with the counts on; fit the bare pills beside More regardless.
    static func fit(keys: [String], picked: String, widths: [String: CGFloat], newList: String?, available: CGFloat,
                    spacing: CGFloat, forceMore: Bool = false) -> Result {
        let all = Set(keys)
        guard available > 0, keys.allSatisfy({ widths[$0] != nil }), let more = widths["more"] else { return Result(shown: all, more: false) }
        func total(_ ks: [String]) -> CGFloat { ks.reduce(0) { $0 + widths[$1]! } + spacing * CGFloat(max(0, ks.count - 1)) }
        let whole = keys + (newList.flatMap { widths[$0] != nil ? [$0] : nil } ?? [])
        if !forceMore, total(whole) <= available { return Result(shown: all, more: false) }
        let room = available - more - spacing
        var shown: [String] = []
        for key in keys {
            if total(shown + [key]) <= room { shown.append(key) } else { break }
        }
        if keys.contains(picked), !shown.contains(picked) {
            while !shown.isEmpty, total(shown + [picked]) > room { shown.removeLast() }
            shown.append(picked)
        }
        return Result(shown: Set(shown), more: true)
    }
}
