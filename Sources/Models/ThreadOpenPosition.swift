import Foundation

/// Paul (2026-10-17): a thread opens at the first message he hasn't read, so a
/// long thread no longer starts at the top. Read means reached on this device
/// (saved per thread) or before one of his own messages.
enum ThreadOpenPosition {
    /// The message to scroll to the top of the viewport. With nothing known to be
    /// read, that is the newest; at the end of a thread the scroll stops at the bottom.
    static func target(eventIDs: [String], lastRead: String?, ownIDs: Set<String>) -> String? {
        guard let newest = eventIDs.last else { return nil }
        let read = [lastRead.flatMap(eventIDs.firstIndex(of:)), eventIDs.lastIndex(where: ownIDs.contains)]
            .compactMap { $0 }.max()
        guard let read, read + 1 < eventIDs.count else { return newest }
        return eventIDs[read + 1]
    }

    /// The furthest message reached so far, kept per thread across launches.
    static func lastRead(rootId: String, defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: key(rootId))
    }

    /// A search hit opens an anchored page that may not contain the saved
    /// bookmark, so positions are only comparable within a page that still shows
    /// both ends: block an equal-or-backward move there, and let a normal page
    /// advance freely once the saved message has scrolled off the top (so a reopen
    /// lands on the first unread, not the newest). The caller suppresses anchored
    /// windows entirely, so this only ever runs on a normal page.
    static func shouldSaveLastRead(saved: String?, furthest: String, on page: [String]) -> Bool {
        guard let saved, let old = page.firstIndex(of: saved), let new = page.firstIndex(of: furthest) else {
            return true
        }
        return old < new
    }

    static func saveLastRead(_ eventId: String, rootId: String, defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: key(rootId)) != eventId else { return }
        defaults.set(eventId, forKey: key(rootId))
    }

    private static func key(_ rootId: String) -> String { "threadLastRead.\(rootId)" }
}
