import XCTest

final class ThreadTraceTests: XCTestCase {
    @MainActor func testMismatchNeverUsesShortDisplayIdentifiers() async {
        let trace = ThreadTrace(file: nil)
        XCTAssertTrue(trace.allows("thread-one", screen: "thread-one", step: .send))
        XCTAssertFalse(trace.allows("thread-one", screen: "thread-two", step: .submit))
        XCTAssertFalse(trace.allows("thread-one", screen: nil, step: .send))
        XCTAssertEqual(trace.entries.map(\.step), [.send, .blocked, .blocked])
        XCTAssertNotEqual(trace.entries[1].thread, trace.entries[1].screen)
        XCTAssertFalse(trace.report.contains("thread-one"))
    }

    @MainActor func testPreviousSlotFollowsTheRowAndExpires() async {
        let order = HeldOrder()
        let now = Date()
        order.changedSlots(from: [["a", "b"], ["c"]], to: [["c", "b"], ["a"]], at: now)
        XCTAssertEqual(order.previousSlot(of: "c", at: now), "a")
        XCTAssertNil(order.previousSlot(of: "b", at: now))
        XCTAssertNil(order.previousSlot(of: "a", at: now.addingTimeInterval(6)))
        XCTAssertFalse(order.takesTaps(at: now))
        order.clear()
        XCTAssertNil(order.previousSlot(of: "a", at: now))
    }

    @MainActor func testBoundedLocalHistoryAndClear() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let trace = ThreadTrace(file: file)
        trace.record(.search, "old")
        for _ in 0..<98 { trace.record(.resume) }
        trace.record(.ignored, "destination", movementMS: 42)
        trace.record(.visible, "destination")
        let restored = ThreadTrace(file: file)
        XCTAssertEqual(restored.entries.count, 100)
        XCTAssertEqual(restored.entries.first?.step, .resume)
        XCTAssertEqual(restored.entries[98].thread, restored.entries.last?.thread)
        XCTAssertTrue(restored.report.contains("moved 42ms ago"))
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("destination"))
        restored.clear()
        XCTAssertTrue(ThreadTrace(file: file).entries.isEmpty)
    }
}
