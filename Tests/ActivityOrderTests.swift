import XCTest

final class ActivityOrderTests: XCTestCase {
    private func channel(_ id: String, at: String, type: String = "channel", name: String? = nil) -> TriageChannel {
        TriageChannel(channelId: id, channelName: name ?? id, channelType: type, status: .settled,
                      counts: StatusCounts(needs_you: 0, in_flight: 0, snoozed: 0, settled: 0), lastAt: at)
    }

    private func thread(_ id: String, root: String, last: String) -> TriageThread {
        TriageThread(rootId: id, channelId: "project", channelName: "Project", channelType: "channel",
                     rootAt: root, rootSnippet: id, title: nil, lastId: id, lastAt: last, lastLabel: "Agent",
                     lastSnippet: id, status: .needsYou, reportKind: "question", count: 2,
                     followUp: nil, waiting: nil, snoozeUntil: nil, proposal: nil)
    }

    func testLatestActivityWinsAcrossProjectsAndDMs() {
        let older = "2026-10-04T10:00:00Z"
        let newer = "2026-10-04T11:00:00Z"
        let projects = [channel("Alpha", at: older), channel("Zulu", at: newer, type: "dm")]
        XCTAssertEqual(ActivityOrder.channels(projects).map(\.id), ["Zulu", "Alpha"])
        // A new reply moves its project to the top without changing identity.
        XCTAssertEqual(ActivityOrder.channels([channel("Alpha", at: "2026-10-04T12:00:00Z"), projects[1]]).map(\.id),
                       ["Alpha", "Zulu"])
    }

    func testRepliesRankThreadsByLatestActivityRatherThanCreation() {
        let older = "2026-10-03T10:00:00Z"
        let newer = "2026-10-04T10:00:00Z"
        let threads = [thread("new-root", root: newer, last: newer),
                       thread("old-root-new-reply", root: older, last: "2026-10-04T11:00:00Z")]
        XCTAssertEqual(ActivityOrder.threads(threads).map(\.id), ["old-root-new-reply", "new-root"])
    }

    func testOffsetsFractionsInvalidDatesAndTiesAreDeterministic() {
        let projects = [channel("invalid", at: "bad date"),
                        channel("Zulu", at: "2026-10-04T11:00:00+01:00"),
                        channel("Alpha", at: "2026-10-04T10:00:00Z"),
                        channel("fraction", at: "2026-10-04T10:00:00.100Z")]
        let expected = ["fraction", "Alpha", "Zulu", "invalid"]
        XCTAssertEqual(ActivityOrder.channels(projects).map(\.id), expected)
        XCTAssertEqual(ActivityOrder.channels(projects.reversed()).map(\.id), expected)
        let sameNames = [channel("b", at: "bad", name: "Same"), channel("a", at: "bad", name: "Same")]
        XCTAssertEqual(ActivityOrder.channels(sameNames).map(\.id), ["a", "b"])
        let tiedThreads = [thread("b", root: "", last: ""), thread("a", root: "", last: "")]
        XCTAssertEqual(ActivityOrder.threads(tiedThreads).map(\.id), ["a", "b"])
    }
}

final class InboxSnapshotTests: XCTestCase {
    func testSavedInboxIsPrivateAndBoundToTheVerifiedPairing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = InboxSnapshot(file: directory.appendingPathComponent("inbox.snapshot"))
        let server = try XCTUnwrap(URL(string: "https://hive.example.test"))
        let payload = TriagePayload(revision: 1, generatedAt: "", needsYou: 0,
                                    counts: TriageCounts(decisions: 0, done: 0, unclassified: 0,
                                                        waiting: 0, seedsDue: 0, suggestedSettles: nil),
                                    threads: [], channels: [])
        let key = InboxSnapshot.key(server: server, installation: "first", owner: "owner", token: "device")
        let other = InboxSnapshot.key(server: server, installation: "first", owner: "owner", token: "other-device")
        let replaced = InboxSnapshot.key(server: server, installation: "second", owner: "owner", token: "device")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try cache.save(payload, using: key, now: now)
        XCTAssertEqual(cache.load(using: key, now: now)?.payload.revision, 1)
        XCTAssertThrowsError(try JSONDecoder().decode(InboxSnapshot.Entry.self, from: Data(contentsOf: cache.file)))
        XCTAssertNil(cache.load(using: other, now: now))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.file.path))

        try cache.save(payload, using: key, now: now)
        XCTAssertNil(cache.load(using: replaced, now: now))
        try cache.save(payload, using: key, now: now)
        XCTAssertNil(cache.load(using: key, now: now.addingTimeInterval(7 * 24 * 60 * 60 + 1)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.file.path))
    }
}
