import Foundation

/// Rules for the project carousel on home, shared with hive-linux's `carousel.ts`.
enum ProjectCarousel {
    /// How many columns fit side by side, at least one.
    static func columnsThatFit(width: Double, minimum: Double, gap: Double) -> Int {
        max(1, Int((width + gap) / (minimum + gap)))
    }

    /// "1–3 of 6" for the projects on screen, "2 of 6" for one.
    static func rangeLabel(first: Int, visible: Int, total: Int) -> String {
        let last = min(total, first + visible)
        return last - first <= 1 ? "\(last) of \(total)" : "\(first + 1)–\(last) of \(total)"
    }

    /// The first project after moving a page left (-1) or right (1), stopping at the ends.
    static func pageTarget(first: Int, visible: Int, total: Int, direction: Int) -> Int {
        max(0, min(total - visible, first + direction * visible))
    }

    /// Which project leads after the list changes. New activity reorders projects, so stay with
    /// the one being read. `followStart`: several columns showing the newest project first keep
    /// showing the newest first. A project that closed hands over to its nearest neighbour.
    static func lead(before: [String], after: [String], lead: String?, followStart: Bool) -> String? {
        guard let start = after.first else { return nil }
        guard let lead else { return start }
        let index = before.firstIndex(of: lead)
        if followStart && index == 0 { return start }
        if after.contains(lead) { return lead }
        guard let index else { return start }
        let open = Set(after)
        return before[(index + 1)...].first(where: open.contains) ?? before[..<index].last(where: open.contains) ?? start
    }
}

extension ProjectCarousel {
    /// The first project to show so that the selected one is on screen, moving no further than needed.
    static func firstShowing(selected: Int, first: Int, visible: Int) -> Int {
        max(0, selected < first ? selected : max(first, selected - visible + 1))
    }

    /// The next project with a thread to select. A project can be empty while its agent is working.
    static func nextWithThreads(_ counts: [Int], from: Int, direction: Int) -> Int? {
        var index = from + direction
        while counts.indices.contains(index) {
            if counts[index] > 0 { return index }
            index += direction
        }
        return nil
    }
}

/// The word and symbol on a thread card. Its colour comes from the thread's tone.
struct CardStatus: Equatable {
    let symbol: String
    let label: String

    init(_ thread: TriageThread, now: Date = Date()) {
        let due = thread.followUp.flatMap(Dates.parse).map { $0 <= now } ?? false
        switch (thread.status, thread.reportKind) {
        case (.inFlight, _): (symbol, label) = ("clock", thread.waiting?.overdue == true ? "Waiting too long" : "Waiting")
        case (_, "question"): (symbol, label) = ("questionmark.circle", "Question")
        case (_, "review"): (symbol, label) = ("eye", "Review")
        case _ where due: (symbol, label) = ("bell", "Follow up")
        case (_, "done"): (symbol, label) = ("checkmark.circle", "Done")
        default: (symbol, label) = ("bell", "Needs you")
        }
    }
}
