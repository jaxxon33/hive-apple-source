import XCTest

final class ReadingProgressTests: XCTestCase {
    func testNewestMustBeReachedAndNewArrivalsLockAgain() {
        var progress = ThreadReadingProgress()
        XCTAssertNil(progress.newerBelow(eventIDs: []))
        XCTAssertEqual(progress.newerBelow(eventIDs: ["root", "reply", "newest"]), 3)
        progress.reach(["root"])
        XCTAssertEqual(progress.newerBelow(eventIDs: ["root", "reply", "newest"]), 2)
        progress.reach(["newest"])
        XCTAssertEqual(progress.newerBelow(eventIDs: ["root", "reply", "newest"]), 0)
        progress.reach(["root"])
        XCTAssertEqual(progress.newerBelow(eventIDs: ["root", "reply", "newest"]), 0)
        XCTAssertEqual(progress.newerBelow(eventIDs: ["root", "reply", "newest", "arrived"]), 1)
        progress.reach(["arrived"])
        XCTAssertEqual(progress.newerBelow(eventIDs: ["root", "reply", "newest", "arrived"]), 0)
        XCTAssertEqual(progress.newerBelow(eventIDs: ["another-thread"]), 1)
    }

    func testAlreadyReachedMessagesNeedNoUpdate() {
        var progress = ThreadReadingProgress()
        XCTAssertTrue(progress.hasReached(all: []))
        XCTAssertFalse(progress.hasReached(all: ["root"]))
        progress.reach(["root", "reply"])
        XCTAssertTrue(progress.hasReached(all: ["reply", "root"]))
        XCTAssertFalse(progress.hasReached(all: ["reply", "newest"]))
    }

    func testFurthestReachedMessage() {
        var progress = ThreadReadingProgress()
        XCTAssertNil(progress.furthest(in: ["root", "reply"]))
        progress.reach(["reply", "root"])
        XCTAssertEqual(progress.furthest(in: ["root", "reply", "newest"]), "reply")
    }

    func testOpensAtFirstUnreadMessage() {
        let ids = ["root", "a", "paul", "b", "c"]
        XCTAssertNil(ThreadOpenPosition.target(eventIDs: [], lastRead: nil, ownIDs: []))
        // Nothing known to be read: the newest, not the root.
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: nil, ownIDs: []), "c")
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "a", ownIDs: []), "paul")
        // Paul's own message means he read everything before it.
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "a", ownIDs: ["paul"]), "b")
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "b", ownIDs: ["paul"]), "c")
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "c", ownIDs: []), "c")
        // A saved message outside this page is ignored.
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "gone", ownIDs: []), "c")
    }

    func testLastReadIsKeptPerThread() {
        let defaults = UserDefaults(suiteName: "ReadingProgressTests")!
        defaults.removePersistentDomain(forName: "ReadingProgressTests")
        XCTAssertNil(ThreadOpenPosition.lastRead(rootId: "one", defaults: defaults))
        ThreadOpenPosition.saveLastRead("b", rootId: "one", defaults: defaults)
        XCTAssertEqual(ThreadOpenPosition.lastRead(rootId: "one", defaults: defaults), "b")
        XCTAssertNil(ThreadOpenPosition.lastRead(rootId: "two", defaults: defaults))
    }
}
