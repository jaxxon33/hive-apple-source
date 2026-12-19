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
        let ids = ["root", "a", "owner", "b", "c"]
        XCTAssertNil(ThreadOpenPosition.target(eventIDs: [], lastRead: nil, ownIDs: []))
        // Nothing known to be read: the newest, not the root.
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: nil, ownIDs: []), "c")
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "a", ownIDs: []), "owner")
        // The owner's own message means everything before it was read.
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "a", ownIDs: ["owner"]), "b")
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "b", ownIDs: ["owner"]), "c")
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "c", ownIDs: []), "c")
        // A saved message outside this page is ignored.
        XCTAssertEqual(ThreadOpenPosition.target(eventIDs: ids, lastRead: "gone", ownIDs: []), "c")
    }

    func testOffersJumpToLatestWhenNewestNotInView() {
        // Parked on an older search hit: offer it even though its window may exclude the newest.
        XCTAssertTrue(ThreadReadingProgress.offersJumpToLatest(newerBelow: nil, focused: true))
        // Scrolled up with messages below the furthest reached: offer it.
        XCTAssertTrue(ThreadReadingProgress.offersJumpToLatest(newerBelow: 3, focused: false))
        // Already at the newest, or still loading: hide it.
        XCTAssertFalse(ThreadReadingProgress.offersJumpToLatest(newerBelow: 0, focused: false))
        XCTAssertFalse(ThreadReadingProgress.offersJumpToLatest(newerBelow: nil, focused: false))
    }

    func testBookmarkMovesForwardOnlyOnComparablePages() {
        // Within the page that still shows the bookmark, it only moves forward.
        XCTAssertFalse(ThreadOpenPosition.shouldSaveLastRead(saved: "d450", furthest: "d450", on: ["d450", "d451"]))
        XCTAssertFalse(ThreadOpenPosition.shouldSaveLastRead(saved: "d451", furthest: "d450", on: ["d450", "d451"]))
        XCTAssertTrue(ThreadOpenPosition.shouldSaveLastRead(saved: "d450", furthest: "d451", on: ["d450", "d451"]))
        // A normal page advances the bookmark once the saved message has scrolled
        // off the top: bookmark m101, the reader reaches m501 on a later page that
        // no longer includes m101, so it must move to m501 and a reopen lands on
        // m502, not the newest m503. (Anchored search-hit pages are suppressed by
        // the caller before this runs, so an off-page saved id here is a normal page.)
        let normalPage = (302...501).map { "m\($0)" }
        XCTAssertTrue(ThreadOpenPosition.shouldSaveLastRead(saved: "m101", furthest: "m501", on: normalPage))
        // A first-ever bookmark is always allowed.
        XCTAssertTrue(ThreadOpenPosition.shouldSaveLastRead(saved: nil, furthest: "a", on: ["a", "b"]))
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
