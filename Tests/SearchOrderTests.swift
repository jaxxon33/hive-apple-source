import XCTest

/// App-wide search lists the newest thread first, one row per thread.
final class SearchOrderTests: XCTestCase {
    private func hit(_ id: String, root: String, channel: String, at: String) -> SearchHit {
        SearchHit(eventId: id, rootId: root, channelId: channel, channelName: channel, label: "Owner", createdAt: at, snippet: id)
    }

    func testNewestThreadFirstAcrossChannelsWithOneRowPerThread() {
        let hits = [
            hit("a1", root: "A", channel: "general", at: "2026-11-01T10:00:00+00:00"),
            hit("b1", root: "B", channel: "buzz-ui", at: "2026-11-10T09:00:00+00:00"),
            hit("a2", root: "A", channel: "general", at: "2026-11-05T10:00:00+00:00"),
            hit("c1", root: "C", channel: "general", at: "2026-11-09T10:00:00+00:00"),
        ]
        let rows = SearchHit.newestPerThread(hits)
        XCTAssertEqual(rows.map(\.eventId), ["b1", "c1", "a2"])
    }

    func testEqualTimesKeepServerOrder() {
        let at = "2026-11-10T09:00:00+00:00"
        let rows = SearchHit.newestPerThread([hit("x", root: "X", channel: "a", at: at), hit("y", root: "Y", channel: "b", at: at)])
        XCTAssertEqual(rows.map(\.eventId), ["x", "y"])
    }

    func testStatusAnnouncementCoversZeroSingularPluralAndErrors() {
        XCTAssertEqual(SearchHit.statusAnnouncement(displayedCount: 0, error: nil), "No matches.")
        XCTAssertEqual(SearchHit.statusAnnouncement(displayedCount: 1, error: nil), "1 match.")
        XCTAssertEqual(SearchHit.statusAnnouncement(displayedCount: 4, error: nil), "4 matches.")
        XCTAssertEqual(SearchHit.statusAnnouncement(displayedCount: 0, error: "Network offline"), "Network offline")
        XCTAssertEqual(SearchHit.statusAnnouncement(displayedCount: 2, error: ""), "2 matches.")
    }
}
