import XCTest

final class WorkingActivityTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_288_000)
    func fixture(generated: Date? = nil, expires: Date? = nil, entries: Bool = true) -> WorkingActivity {
        let fmt = ISO8601DateFormatter()
        return WorkingActivity(generatedAt: fmt.string(from: generated ?? now), entries: entries ? [
            .init(channelId: "project", rootId: "thread-a", pubkey: "alpha", expiresAt: fmt.string(from: expires ?? now.addingTimeInterval(60))),
            .init(channelId: "project", rootId: "thread-b", pubkey: "beta", expiresAt: fmt.string(from: expires ?? now.addingTimeInterval(60)))
        ] : [])
    }
    func testExactProjectThreadAndAgent() {
        XCTAssertTrue(fixture().isWorking(channelId: "project", at: now))
        XCTAssertTrue(fixture().isWorking(rootId: "thread-a", pubkey: "ALPHA", at: now))
        XCTAssertFalse(fixture().isWorking(rootId: "thread-a", pubkey: "beta", at: now))
        XCTAssertFalse(fixture().isWorking(rootId: "unrelated", at: now))
    }
    func testRemovalExpiryAndUnavailableSnapshotsStopWorking() {
        XCTAssertFalse(fixture(entries: false).isWorking(at: now))
        XCTAssertFalse(fixture(expires: now).isWorking(at: now))
        XCTAssertFalse(fixture(generated: now.addingTimeInterval(-35)).isWorking(at: now))
        XCTAssertFalse(fixture(generated: now.addingTimeInterval(6)).isWorking(at: now))
    }
}
