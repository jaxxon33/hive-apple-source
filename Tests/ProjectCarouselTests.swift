import XCTest

final class ProjectCarouselTests: XCTestCase {
    func testColumnsNeedRoomForAWholeProject() {
        func fit(_ width: Double) -> Int { ProjectCarousel.columnsThatFit(width: width, minimum: 300, gap: 12) }
        XCTAssertEqual(fit(0), 1)
        XCTAssertEqual(fit(393), 1)
        XCTAssertEqual(fit(611), 1)
        XCTAssertEqual(fit(612), 2)
        XCTAssertEqual(fit(1400), 4)
    }

    func testRangeAndPagesStopAtTheEnds() {
        XCTAssertEqual(ProjectCarousel.rangeLabel(first: 0, visible: 3, total: 6), "1–3 of 6")
        XCTAssertEqual(ProjectCarousel.rangeLabel(first: 4, visible: 1, total: 6), "5 of 6")
        XCTAssertEqual(ProjectCarousel.pageTarget(first: 0, visible: 3, total: 5, direction: 1), 2)
        XCTAssertEqual(ProjectCarousel.pageTarget(first: 2, visible: 3, total: 5, direction: -1), 0)
        XCTAssertEqual(ProjectCarousel.pageTarget(first: 0, visible: 3, total: 2, direction: 1), 0)
    }

    func testTheProjectBeingReadStaysInFront() {
        func lead(_ before: [String], _ after: [String], _ lead: String?, followStart: Bool = false) -> String? {
            ProjectCarousel.lead(before: before, after: after, lead: lead, followStart: followStart)
        }
        XCTAssertEqual(lead([], ["a", "b"], nil), "a")
        XCTAssertEqual(lead(["a", "b", "c"], ["c", "a", "b"], "b"), "b")
        XCTAssertEqual(lead(["a", "b"], ["b", "a"], "a"), "a", "A phone stays on the project being read")
        XCTAssertEqual(lead(["a", "b"], ["b", "a"], "a", followStart: true), "b", "Side by side, the newest stays first")
        XCTAssertEqual(lead(["a", "b", "c"], ["c", "a"], "b"), "c", "A closed project hands over to the next one")
        XCTAssertEqual(lead(["a", "b"], ["a"], "b"), "a")
        XCTAssertEqual(lead(["a"], ["b", "c"], "a"), "b")
        XCTAssertNil(lead(["a"], [], "a"))
    }

    func testNothingMovesWhileHomeIsInFront() {
        let order = HeldOrder()
        struct Card: Identifiable, Equatable { let id: String; var text = "" }
        func place(_ live: [String], holding: Bool = true) -> [String] {
            order.place(live.map { Card(id: $0) }, in: "projects", holding: holding).map(\.id)
        }
        XCTAssertEqual(place(["a", "b", "c"], holding: false), ["a", "b", "c"])
        XCTAssertEqual(place(["b", "a", "c"], holding: false), ["b", "a", "c"], "Not in front: newest first")
        XCTAssertEqual(place(["b", "a", "c"]), ["b", "a", "c"])
        XCTAssertEqual(place(["c", "b", "a"]), ["b", "a", "c"], "A new reply moves nothing")
        XCTAssertEqual(place(["d", "c", "b", "a"]), ["b", "a", "c", "d"], "A newcomer joins at the end")
        XCTAssertEqual(place(["e", "d", "c", "b", "a"]), ["b", "a", "c", "d", "e"], "and so does the next")
        XCTAssertEqual(place(["e", "d", "c", "b"]), ["b", "a", "c", "d", "e"], "A closed one keeps its place")
        let first = [Card(id: "x", text: "one"), Card(id: "y", text: "one")]
        XCTAssertEqual(order.place(first, in: "threads-a", holding: true), first, "Each list has its own order")
        XCTAssertEqual(order.place([Card(id: "y", text: "two")], in: "threads-a", holding: true),
                       [Card(id: "x", text: "one"), Card(id: "y", text: "two")], "Closed as last seen, the rest up to date")
        order.clear()
        XCTAssertEqual(place(["e", "d", "c", "b"]), ["e", "d", "c", "b"], "Back on home, newest first again")
    }

    func testATapRightAfterTheCardsMovedOpensNothing() {
        let order = HeldOrder(), now = Date()
        XCTAssertTrue(order.takesTaps(at: now))
        order.moved(at: now)
        XCTAssertFalse(order.takesTaps(at: now.addingTimeInterval(0.3)))
        XCTAssertTrue(order.takesTaps(at: now.addingTimeInterval(0.5)))
    }

    func testTheSelectedProjectStaysOnScreen() {
        XCTAssertEqual(ProjectCarousel.firstShowing(selected: 3, first: 0, visible: 4), 0)
        XCTAssertEqual(ProjectCarousel.firstShowing(selected: 4, first: 0, visible: 4), 1)
        XCTAssertEqual(ProjectCarousel.firstShowing(selected: 1, first: 2, visible: 4), 1)
    }

    func testArrowsSkipProjectsWithNothingToSelect() {
        XCTAssertEqual(ProjectCarousel.nextWithThreads([2, 0, 0, 1], from: 0, direction: 1), 3)
        XCTAssertEqual(ProjectCarousel.nextWithThreads([2, 0, 0, 1], from: 3, direction: -1), 0)
        XCTAssertEqual(ProjectCarousel.nextWithThreads([0, 0, 1], from: -1, direction: 1), 2)
        XCTAssertNil(ProjectCarousel.nextWithThreads([2, 0], from: 0, direction: 1))
    }

    func testCardsSayWhatTheThreadNeeds() {
        let now = Dates.parse("2026-12-16T10:00:00Z")!
        func label(_ status: String, report: String? = nil, followUp: String? = nil, overdue: Bool = false) throws -> String {
            var json: [String: Any] = ["rootId": "r", "channelId": "c", "channelName": "c", "channelType": "channel",
                                       "rootAt": "2026-12-16T09:00:00Z", "rootSnippet": "", "lastId": "l", "lastAt": "2026-12-16T09:00:00Z",
                                       "lastLabel": "Codex", "lastSnippet": "", "status": status, "count": 1]
            json["reportKind"] = report
            json["followUp"] = followUp
            if overdue { json["waiting"] = ["since": "", "due": "", "overdue": true, "source": ""] as [String: Any] }
            let thread = try JSONDecoder().decode(TriageThread.self, from: JSONSerialization.data(withJSONObject: json))
            return CardStatus(thread, now: now).label
        }
        XCTAssertEqual(try label("needs_you", report: "question"), "Question")
        XCTAssertEqual(try label("needs_you", report: "review"), "Review")
        XCTAssertEqual(try label("needs_you", report: "done"), "Done")
        XCTAssertEqual(try label("needs_you", report: "done", followUp: "2026-12-16T09:30:00Z"), "Follow up")
        XCTAssertEqual(try label("needs_you", followUp: "2026-12-16T11:00:00Z"), "Needs you")
        XCTAssertEqual(try label("in_flight", report: "done"), "Waiting")
        XCTAssertEqual(try label("in_flight", overdue: true), "Waiting too long")
    }
}
