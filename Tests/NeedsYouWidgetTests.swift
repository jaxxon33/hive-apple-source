import XCTest

final class NeedsYouWidgetTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func iso(_ minutesAgo: Double) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-minutesAgo * 60))
    }

    private func item(_ root: String, kind: String? = "question", waiting: Double? = nil, lastAgo: Double = 5, text: String = "Body") -> WatchItem {
        WatchItem(rootId: root, channel: "#ui", title: "Title \(root)", who: "Codex", reportKind: kind, status: "needs_you",
                  waitingSince: waiting.map(iso), lastAt: iso(lastAgo), lastId: "e-\(root)", text: text)
    }

    private func tempStore() throws -> NeedsYouStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("needs-you-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return NeedsYouStore(directory: dir)
    }

    // MARK: Shared store

    func testStoreRoundTripKeepsSnapshot() throws {
        let store = try tempStore()
        let snapshot = WatchSnapshot(fetchedAt: now, items: [item("a", waiting: 30), item("b", kind: "done")])
        XCTAssertNil(store.read())
        store.write(snapshot)
        XCTAssertEqual(store.read(), snapshot)
    }

    func testWriteReportsChangeOnlyWhenItemsDiffer() throws {
        let store = try tempStore()
        let first = WatchSnapshot(fetchedAt: now, items: [item("a")])
        XCTAssertTrue(store.write(first), "first write is a change")
        let later = WatchSnapshot(fetchedAt: now.addingTimeInterval(300), items: first.items)
        XCTAssertFalse(store.write(later), "same items, newer fetch time: no reload")
        XCTAssertEqual(store.read()?.fetchedAt, later.fetchedAt, "the age still advances")
        XCTAssertTrue(store.write(WatchSnapshot(fetchedAt: now, items: [item("a"), item("b")])))
    }

    func testMissingContainerDoesNothing() {
        let store = NeedsYouStore(directory: nil)
        XCTAssertNil(store.read())
        XCTAssertFalse(store.write(WatchSnapshot(fetchedAt: now, items: [item("a")])))
    }

    func testStoreHoldsOnlySnapshotFields() throws {
        let store = try tempStore()
        store.write(WatchSnapshot(fetchedAt: now, items: [item("a")]))
        let data = try Data(contentsOf: store.directory!.appendingPathComponent(NeedsYouShared.fileName))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["fetchedAt", "items"])
    }

    // MARK: Age and staleness

    func testAgeText() {
        XCTAssertEqual(NeedsYouSummary.ageText(now.addingTimeInterval(-10), now: now), "as of just now")
        XCTAssertEqual(NeedsYouSummary.ageText(now.addingTimeInterval(-5 * 60), now: now), "as of 5m ago")
        XCTAssertEqual(NeedsYouSummary.ageText(now.addingTimeInterval(-3 * 3600), now: now), "as of 3h ago")
        XCTAssertEqual(NeedsYouSummary.ageText(now.addingTimeInterval(-2 * 86400), now: now), "as of 2d ago")
        XCTAssertEqual(NeedsYouSummary.ageText(now.addingTimeInterval(60), now: now), "as of just now", "clock skew never goes negative")
    }

    func testStaleAfterThirtyMinutes() {
        XCTAssertFalse(NeedsYouSummary.isStale(now.addingTimeInterval(-30 * 60), now: now))
        XCTAssertTrue(NeedsYouSummary.isStale(now.addingTimeInterval(-30 * 60 - 1), now: now))
        let fresh = NeedsYouSummary(snapshot: WatchSnapshot(fetchedAt: now.addingTimeInterval(-300), items: [item("a")]), now: now)
        XCTAssertEqual(fresh.footer, "as of 5m ago")
        let stale = NeedsYouSummary(snapshot: WatchSnapshot(fetchedAt: now.addingTimeInterval(-45 * 60), items: [item("a")]), now: now)
        XCTAssertEqual(stale.footer, "Stale, as of 45m ago")
    }

    func testHeadlineAndEmptyState() {
        func headline(_ n: Int) -> String {
            NeedsYouSummary(snapshot: WatchSnapshot(fetchedAt: now, items: (0..<n).map { item("r\($0)") }), now: now).headline
        }
        XCTAssertEqual(headline(0), "Nothing needs you")
        XCTAssertEqual(headline(1), "1 needs you")
        XCTAssertEqual(headline(4), "4 need you")
        XCTAssertNil(NeedsYouSummary(snapshot: WatchSnapshot(fetchedAt: now, items: []), now: now).top)
    }

    func testWaitTextUsesWaitingSinceThenLastAt() {
        XCTAssertEqual(NeedsYouSummary.waitText(item("a", waiting: 12), now: now), "12m")
        XCTAssertEqual(NeedsYouSummary.waitText(item("a", waiting: 180), now: now), "3h")
        XCTAssertEqual(NeedsYouSummary.waitText(item("a", waiting: nil, lastAgo: 2 * 1440), now: now), "2d")
        XCTAssertEqual(NeedsYouSummary.waitText(item("a", waiting: 0), now: now), "now")
    }

    func testShortLineCollapsesAndTruncates() {
        XCTAssertEqual(NeedsYouSummary.shortLine(item("a", text: "Ship it?\n\n  Soon")), "Ship it? Soon")
        XCTAssertEqual(NeedsYouSummary.shortLine(item("a", text: "")), "Title a")
        let long = NeedsYouSummary.shortLine(item("a", text: String(repeating: "x", count: 200)))
        XCTAssertEqual(long.count, NeedsYouSummary.lineLength)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    // MARK: Top item

    func testTopPrefersAsksThenOthersThenDone() {
        let items = [item("done", kind: "done", waiting: 500), item("other", kind: nil, waiting: 400), item("ask", kind: "review", waiting: 5)]
        XCTAssertEqual(NeedsYouSummary.pickTop(items)?.rootId, "ask")
        XCTAssertEqual(NeedsYouSummary.pickTop(Array(items.dropLast()))?.rootId, "other")
    }

    func testTopIsLongestWaitingWithinRank() {
        let items = [item("new", waiting: 5), item("old", waiting: 90), item("mid", waiting: 30)]
        XCTAssertEqual(NeedsYouSummary.pickTop(items)?.rootId, "old")
    }

    func testTopTieKeepsSnapshotOrderAndEmptyIsNil() {
        let items = [item("first", waiting: 10), item("second", waiting: 10)]
        XCTAssertEqual(NeedsYouSummary.pickTop(items)?.rootId, "first")
        XCTAssertNil(NeedsYouSummary.pickTop([]))
    }

    func testUrgency() {
        XCTAssertEqual(NeedsYouSummary.urgency(item("a", kind: "question")), .ask)
        XCTAssertEqual(NeedsYouSummary.urgency(item("a", kind: "done")), .done)
        XCTAssertEqual(NeedsYouSummary.urgency(item("a", kind: nil)), .other)
    }

    // MARK: Deep link

    func testLinkRoundTrip() throws {
        let url = NeedsYouLink.url(rootId: "abc123")
        XCTAssertEqual(url.absoluteString, "hive2://thread/abc123")
        XCTAssertEqual(NeedsYouLink.rootId(from: url), "abc123")
        XCTAssertNil(NeedsYouLink.rootId(from: NeedsYouLink.url(rootId: nil)))
        XCTAssertNil(NeedsYouLink.rootId(from: try XCTUnwrap(URL(string: "https://example.com/thread/abc"))))
    }

    func testWebLinks() throws {
        let id = String(repeating: "0a", count: 32)
        func root(_ link: String) throws -> String? { NeedsYouLink.rootId(from: try XCTUnwrap(URL(string: link))) }
        XCTAssertEqual(try root("https://x.net.au/hive/thread/\(id)"), id)
        XCTAssertEqual(try root("https://x.net.au/hive/thread/\(id)/"), id)
        XCTAssertEqual(try root("https://x.net.au/hive/thread/\(id)?utm_source=chat#top"), id)
        XCTAssertEqual(try root("HTTPS://X.NET.AU/hive/thread/\(id.uppercased())"), id)

        XCTAssertNil(try root("https://x.net.au/hive"))
        XCTAssertNil(try root("https://x.net.au/hive/thread/"))
        XCTAssertNil(try root("https://x.net.au/hive/thread/\(id.dropLast())"))
        XCTAssertNil(try root("https://x.net.au/hive/thread/\(id)0"))
        XCTAssertNil(try root("https://x.net.au/hive/thread/\(id)/more"))
        XCTAssertNil(try root("https://x.net.au/hive/thread/..%2F\(id.dropLast(3))"))
        XCTAssertNil(try root("https://x.net.au.example.com/hive/thread/\(id)"))
        XCTAssertNil(try root("https://example.com/hive/thread/\(id)"))
        XCTAssertNil(try root("http://x.net.au/hive/thread/\(id)"))
    }
}
