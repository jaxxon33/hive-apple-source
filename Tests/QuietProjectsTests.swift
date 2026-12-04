import XCTest

final class QuietProjectsTests: XCTestCase {
    private let now = Dates.parse("2026-10-09T10:00:00Z")!
    private func channel(_ id: String, daysAgo: Double) -> TriageChannel {
        let at = ISO8601DateFormatter().string(from: now.addingTimeInterval(-daysAgo * 86_400))
        return TriageChannel(channelId: id, channelName: id, channelType: "channel", status: .settled,
                             counts: StatusCounts(needs_you: 0, in_flight: 0, snoozed: 0, settled: 0), lastAt: at)
    }

    func testOnlyQuietProjectsIdleForAWeekAreGroupedInOrder() {
        let channels = [channel("busy", daysAgo: 30), channel("old-a", daysAgo: 8), channel("recent", daysAgo: 2), channel("old-b", daysAgo: 40)]
        let split = QuietProjects.split(channels, now: now) { $0.channelId != "busy" }
        XCTAssertEqual(split.active.map(\.id), ["busy", "recent"])
        XCTAssertEqual(split.quiet.map(\.id), ["old-a", "old-b"])
    }

    func testASingleIdleProjectStaysOnHome() {
        let channels = [channel("old", daysAgo: 9), channel("recent", daysAgo: 1)]
        let split = QuietProjects.split(channels, now: now) { _ in true }
        XCTAssertEqual(split.active.map(\.id), ["old", "recent"])
        XCTAssertTrue(split.quiet.isEmpty)
    }
}
