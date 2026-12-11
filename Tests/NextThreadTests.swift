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

    func testDeckOrderSkipAndEndCounts() {
        let done = thread("done", in: "A", kind: "done")
        let plain = thread("plain", in: "A", kind: nil)
        let flight = thread("flight", in: "A", kind: nil, status: .inFlight)
        let other = thread("other", in: "B")
        let ask = thread("ask", in: "A")
        let threads = [done, plain, flight, other, ask]
        let home = DeckQueue.build(threads, scope: .home)
        XCTAssertEqual(home.rootIds, ["other", "ask", "plain", "done"])
        XCTAssertEqual(DeckQueue.build(threads, scope: .project("A")).rootIds, ["ask", "plain", "done"])
        XCTAssertEqual(DeckQueue.build(threads, scope: .project("B")).rootIds, ["other"])
        XCTAssertEqual(home.rootIds.first, NextThread.pick(threads, after: nil)?.rootId)

        var queue = home
        var seen: [String] = []
        for _ in 0..<8 {
            guard case .card(let id) = queue.place(in: threads, scope: .home) else { break }
            seen.append(id)
            queue = queue.dropping(id, in: threads, scope: .home)
        }
        XCTAssertEqual(seen, ["other", "ask", "plain", "done"])
        XCTAssertEqual(queue.place(in: threads, scope: .home), .end(.pending(4)))
        XCTAssertEqual(DeckEnd.pending(4).label, "End of review, 4 left pending")
        XCTAssertEqual(NextThread.pick(threads, after: done)?.rootId, "ask")
    }

    func testDeckSkipsACardThatLeftWithoutSkippingTheNext() {
        let ask = thread("ask", in: "A")
        let plain = thread("plain", in: "A", kind: nil)
        let done = thread("done", in: "A", kind: "done")
        let built = [ask, plain, done]
        let live = [ask, thread("plain", in: "A", kind: nil, status: .settled), done]
        var queue = DeckQueue.build(built, scope: .home)
        XCTAssertEqual(queue.place(in: live, scope: .home), .card("ask"))
        queue = queue.dropping("ask", in: live, scope: .home)
        XCTAssertEqual(queue.place(in: live, scope: .home), .card("done"))
    }

    func testDeckSnoozeDoesNotDropTheFollowingCard() {
        let ask = thread("ask", in: "A")
        let plain = thread("plain", in: "A", kind: nil)
        let live = [thread("ask", in: "A", status: .snoozed), plain]
        let queue = DeckQueue.build([ask, plain], scope: .home).dropping("ask", in: live, scope: .home)
        XCTAssertEqual(queue.place(in: live, scope: .home), .card("plain"))
    }

    func testDeckEndIsAllClearOnlyForThatScope() {
        let ask = thread("ask", in: "A")
        let other = thread("other", in: "B")
        let done = thread("done", in: "A", kind: "done")
        let threads = [done, other, ask]
        let snoozedA = [thread("done", in: "A", kind: "done", status: .snoozed), other, thread("ask", in: "A", status: .snoozed)]
        let project = DeckQueue.build(threads, scope: .project("A")).resolved(in: snoozedA, scope: .project("A"))
        XCTAssertEqual(project.place(in: snoozedA, scope: .project("A")), .end(.allClear))
        XCTAssertEqual(DeckEnd.allClear.label, "All clear")
        XCTAssertEqual(DeckQueue.build(threads, scope: .home).place(in: snoozedA, scope: .home), .card("other"))
    }
}

