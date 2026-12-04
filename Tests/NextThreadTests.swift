import XCTest

final class NextThreadTests: XCTestCase {
    private func thread(_ id: String, in project: String, kind: String? = "question", status: TriageStatus = .needsYou) -> TriageThread {
        TriageThread(rootId: id, channelId: project, channelName: project, channelType: "channel",
                     rootAt: "2026-10-09T00:00:00Z", rootSnippet: id, title: nil, lastId: id, lastAt: "2026-10-09T00:00:00Z",
                     lastLabel: "Agent", lastSnippet: id, status: status, reportKind: kind, count: 2,
                     followUp: nil, waiting: nil, snoozeUntil: nil, proposal: nil)
    }

    func testNextStaysInProjectThenGoesHome() {
        let threads = [thread("a1", in: "A"), thread("b1", in: "B"), thread("a2", in: "A", kind: "done"),
                       thread("a3", in: "A", kind: nil), thread("a4", in: "A", status: .settled)]
        // Asks first, then other needs, then done reports; other projects and settled threads are skipped.
        XCTAssertEqual(NextThread.pick(threads, after: threads[0])?.rootId, "a3")
        XCTAssertEqual(NextThread.pick(threads, after: threads[3])?.rootId, "a2")
        XCTAssertEqual(NextThread.pick(threads, after: threads[2])?.rootId, "a1")
        // The only thread left in its project: go home rather than reopen it or jump project.
        XCTAssertNil(NextThread.pick(threads, after: threads[1]))
        // Just settled, before the refresh drops it: still go to the next one in the project.
        XCTAssertEqual(NextThread.pick(threads, after: threads[4])?.rootId, "a1")
    }

    func testHomeNextPicksMostNeededAnywhere() {
        let threads = [thread("a1", in: "A", kind: "done"), thread("b1", in: "B")]
        XCTAssertEqual(NextThread.pick(threads, after: nil)?.rootId, "b1")
        XCTAssertNil(NextThread.pick([], after: nil))
    }
}
