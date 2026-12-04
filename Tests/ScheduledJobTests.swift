#if HIVE2
import XCTest
final class ScheduledJobTests: XCTestCase {
    func testUnknownStateDoesNotBecomeEnabledOrSuccessful() throws {
        let data = Data("""
        {"configured":true,"collectedAt":"2026-10-28T23:00:00Z","jobs":[{"id":"health","name":"Health","host":"gx10","schedule":"Every minute","controllable":true,"enabled":null,"result":"unknown","lastRunAt":null,"nextRunAt":null,"error":"Unreachable"}]}
        """.utf8)
        let job = try JSONDecoder().decode(JobsSnapshot.self, from: data).jobs[0]
        XCTAssertNil(job.enabled)
        XCTAssertEqual(job.resultLabel, "Unknown")
        XCTAssertEqual(ScheduledJob.time(job.lastRunAt), "Unavailable")
    }
}
#endif
