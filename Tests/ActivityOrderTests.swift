import XCTest

final class ActivityOrderTests: XCTestCase {
    private func channel(_ id: String, at: String, type: String = "channel", name: String? = nil) -> TriageChannel {
        TriageChannel(channelId: id, channelName: name ?? id, channelType: type, status: .settled,
                      counts: StatusCounts(needs_you: 0, in_flight: 0, snoozed: 0, settled: 0), lastAt: at)
    }

    private func thread(_ id: String, root: String, last: String) -> TriageThread {
        TriageThread(rootId: id, channelId: "project", channelName: "Project", channelType: "channel",
                     rootAt: root, rootSnippet: id, title: nil, lastId: id, lastAt: last, lastLabel: "Agent",
                     lastSnippet: id, status: .needsYou, reportKind: "question", count: 2,
                     followUp: nil, waiting: nil, snoozeUntil: nil, proposal: nil)
    }

    func testLatestActivityWinsAcrossProjectsAndDMs() {
        let older = "2026-10-04T10:00:00Z"
        let newer = "2026-10-04T11:00:00Z"
        let projects = [channel("Alpha", at: older), channel("Zulu", at: newer, type: "dm")]
        XCTAssertEqual(ActivityOrder.channels(projects).map(\.id), ["Zulu", "Alpha"])
        // A new reply moves its project to the top without changing identity.
        XCTAssertEqual(ActivityOrder.channels([channel("Alpha", at: "2026-10-04T12:00:00Z"), projects[1]]).map(\.id),
                       ["Alpha", "Zulu"])
    }

    func testRepliesRankThreadsByLatestActivityRatherThanCreation() {
        let older = "2026-10-03T10:00:00Z"
        let newer = "2026-10-04T10:00:00Z"
        let threads = [thread("new-root", root: newer, last: newer),
                       thread("old-root-new-reply", root: older, last: "2026-10-04T11:00:00Z")]
        XCTAssertEqual(ActivityOrder.threads(threads).map(\.id), ["old-root-new-reply", "new-root"])
    }

    func testOffsetsFractionsInvalidDatesAndTiesAreDeterministic() {
        let projects = [channel("invalid", at: "bad date"),
                        channel("Zulu", at: "2026-10-04T11:00:00+01:00"),
                        channel("Alpha", at: "2026-10-04T10:00:00Z"),
                        channel("fraction", at: "2026-10-04T10:00:00.100Z")]
        let expected = ["fraction", "Alpha", "Zulu", "invalid"]
        XCTAssertEqual(ActivityOrder.channels(projects).map(\.id), expected)
        XCTAssertEqual(ActivityOrder.channels(projects.reversed()).map(\.id), expected)
        let sameNames = [channel("b", at: "bad", name: "Same"), channel("a", at: "bad", name: "Same")]
        XCTAssertEqual(ActivityOrder.channels(sameNames).map(\.id), ["a", "b"])
        let tiedThreads = [thread("b", root: "", last: ""), thread("a", root: "", last: "")]
        XCTAssertEqual(ActivityOrder.threads(tiedThreads).map(\.id), ["a", "b"])
    }
}
