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

    static let closed = CardStatus(symbol: "checkmark.circle", label: "Closed")

    private init(symbol: String, label: String) { (self.symbol, self.label) = (symbol, label) }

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

/// Keeps every project and thread on home where it is while home is in front, so a reply that
/// arrives just before a tap cannot put another project or thread under the finger (2026-12-19).
/// Newcomers join at the end and closed ones stay, as last seen. Leaving home sorts everything again.
final class HeldOrder {
    /// A tap this soon after the cards moved was aimed at what was there before.
    static let pause: TimeInterval = 0.5

    private var lists: [String: [Any]] = [:]
    private var movedAt = Date.distantPast
    private var previousSlots: [String: String] = [:]

    /// Compare columns and rows, never infer where a finger was or log titles.
    func changedSlots(from old: [[String]], to new: [[String]], at date: Date = Date()) {
        moved(at: date)
        slotsChanged = date
        previousSlots.removeAll(keepingCapacity: true)
        for (before, after) in zip(old, new) {
            for (previous, current) in zip(before, after) where previous != current {
                previousSlots[current] = previous
            }
        }
    }

    func previousSlot(of root: String, at date: Date) -> String? {
        guard let changed = slotsChanged, (0...5).contains(date.timeIntervalSince(changed)) else { return nil }
        return previousSlots[root]
    }

    private var slotsChanged: Date?

    /// `live` in the order to show it.
    func place<Item: Identifiable>(_ live: [Item], in list: String, holding: Bool) -> [Item] {
        guard holding else { lists[list] = nil; return live }
        let now = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let held = (lists[list] as? [Item] ?? []).map { now[$0.id] ?? $0 }
        let placed = Set(held.map(\.id))
        let shown = held + live.filter { !placed.contains($0.id) }
        lists[list] = shown
        return shown
    }

    func clear() {
        lists = [:]
        previousSlots.removeAll()
        slotsChanged = nil
    }

    /// Sorting again, a longer title or a line above moved the cards.
    func moved(at date: Date = Date()) { movedAt = date }

    func movementMS(at date: Date) -> Int? {
        let elapsed = date.timeIntervalSince(movedAt)
        return (0...5).contains(elapsed) ? Int(elapsed * 1000) : nil
    }

    func takesTaps(at date: Date = Date()) -> Bool { date.timeIntervalSince(movedAt) >= Self.pause }
}
