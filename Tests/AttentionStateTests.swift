import XCTest
final class AttentionStateTests: XCTestCase {
    func testDoneIsReadyUntilSettledAndFollowUpOverridesIt() {
        XCTAssertEqual(AttentionState.thread(status: "needs_you", report: "done", fresh: false, followUpDue: false), .done)
        XCTAssertEqual(AttentionState.thread(status: "needs_you", report: "done", fresh: true, followUpDue: true), .fresh)
        XCTAssertEqual(AttentionState.thread(status: "settled", report: "done", fresh: true, followUpDue: false), .quiet)
        XCTAssertEqual(AttentionState.thread(status: "snoozed", report: "question", fresh: true, followUpDue: false), .quiet)
    }
    func testOldUntaggedThreadsNeedAttention() {
        XCTAssertEqual(AttentionState.thread(status: "needs_you", report: nil, fresh: false, followUpDue: false), .fresh)
        XCTAssertFalse(AttentionState.allCases.map(\.label).contains("Look soon"))
    }
    func testDecisionsWinOverAgeAndProjectDoneReports() {
        XCTAssertEqual(AttentionState.thread(status: "needs_you", report: "review", fresh: false, followUpDue: false), .fresh)
        XCTAssertEqual(AttentionState.project(status: "needs_you", freshCount: 2, threads: [.done, .fresh]), .fresh)
        XCTAssertEqual(AttentionState.project(status: "needs_you", freshCount: 0, threads: [.done, .fresh]), .fresh)
        XCTAssertEqual(AttentionState.project(status: "needs_you", freshCount: 0, threads: []), .fresh)
        XCTAssertEqual(AttentionState.project(status: "needs_you", freshCount: 2, threads: [.done]), .done)
        XCTAssertEqual(AttentionState.project(status: "in_flight", freshCount: 0, threads: [.inFlight]), .inFlight)
    }
}
