import Foundation

/// Reaching a message means its bottom has appeared in the thread viewport.
/// Keep the furthest reached message when scrolling back up; new replies must
/// be reached separately before the thread can be settled again.
struct ThreadReadingProgress {
    private var reached: Set<String> = []

    mutating func reach<S: Sequence>(_ ids: S) where S.Element == String {
        reached.formUnion(ids)
    }

    /// Scroll reports arrive every frame; only a newly reached message changes progress.
    func hasReached<S: Sequence>(all ids: S) -> Bool where S.Element == String {
        ids.allSatisfy(reached.contains)
    }

    func furthest(in eventIDs: [String]) -> String? {
        eventIDs.last(where: reached.contains)
    }

    /// Paul (2026-12-12): offer "Jump to latest" when the reader is not at the newest
    /// message — either parked on an older search hit (whose window may not even
    /// include the newest) or with messages below the furthest one reached. Reaching
    /// the newest still gates Settle (newerBelow == 0), so the jump never skips reading.
    static func offersJumpToLatest(newerBelow: Int?, focused: Bool) -> Bool {
        if focused { return true }
        return (newerBelow ?? 0) > 0
    }

    func newerBelow(eventIDs: [String]) -> Int? {
        guard !eventIDs.isEmpty else { return nil }
        guard let furthest = eventIDs.lastIndex(where: reached.contains) else { return eventIDs.count }
        return eventIDs.count - furthest - 1
    }
}
