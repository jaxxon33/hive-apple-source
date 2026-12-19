import XCTest

final class WatchBridgeTests: XCTestCase {
    // MARK: Fixtures

    private func thread(_ root: String, status: String = "needs_you", kind: String? = "question",
                        lastAt: String = "2026-10-14T00:00:00Z", lastId: String = "e1", snooze: String? = nil) throws -> TriageThread {
        var object: [String: Any] = [
            "rootId": root, "channelId": "c1", "channelName": "ui", "channelType": "channel",
            "rootAt": "2026-10-13T00:00:00Z", "rootSnippet": "Root \(root)", "lastId": lastId, "lastAt": lastAt,
            "lastLabel": "Codex", "lastSnippet": "Latest \(root)", "status": status, "count": 1,
        ]
        if let kind { object["reportKind"] = kind }
        if let snooze { object["snoozeUntil"] = snooze }
        return try JSONDecoder().decode(TriageThread.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func payload(_ threads: [TriageThread]) throws -> TriagePayload {
        let object: [String: Any] = [
            "revision": 1, "generatedAt": "2026-10-14T00:00:00Z", "needsYou": threads.count,
            "counts": ["decisions": 0, "done": 0, "unclassified": 0, "waiting": 0, "seedsDue": 0],
            "threads": [], "channels": [],
        ]
        let base = try JSONDecoder().decode(TriagePayload.self, from: JSONSerialization.data(withJSONObject: object))
        return TriagePayload(revision: base.revision, generatedAt: base.generatedAt, needsYou: base.needsYou,
                             counts: base.counts, threads: threads, channels: [])
    }

    private func request(_ root: String = "r1", action: WatchTriageAction = .settle, preset: String? = nil,
                         id: String = UUID().uuidString, lastAt: String = "2026-10-14T00:00:00Z",
                         lastId: String = "e1", sentAt: Date = Date()) -> WatchTriageRequest {
        WatchTriageRequest(requestId: id, rootId: root, action: action, preset: preset, lastAt: lastAt, lastId: lastId, sentAt: sentAt)
    }

    // MARK: Snapshot

    func testSnapshotRoundTripKeepsEveryField() throws {
        let fetched = Date(timeIntervalSince1970: 1_800_000_000)
        let item = WatchItem(rootId: "r", channel: "#ui", title: "T", who: "Codex", reportKind: "review", status: "needs_you",
                             waitingSince: "2026-10-14T01:00:00Z", lastAt: "2026-10-14T02:00:00.123Z", lastId: "e", text: "Body")
        let snapshot = WatchSnapshot(fetchedAt: fetched, items: [item])
        let decoded = try WatchSnapshot.decode(snapshot.encoded())
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.items[0].lastAt, "2026-10-14T02:00:00.123Z")
    }

    func testSnapshotKeepsOnlyNeedsYouInNextOrderAndCapsSize() throws {
        let threads = [try thread("done", kind: "done"), try thread("plain", kind: nil), try thread("ask", kind: "question"),
                       try thread("snoozed", status: "snoozed"), try thread("review", kind: "review")]
        let snapshot = WatchSnapshot.make(threads: threads, fetchedAt: Date())
        XCTAssertEqual(snapshot.items.map(\.rootId), ["ask", "review", "plain", "done"])

        let many = try (0..<30).map { try thread("t\($0)") }
        XCTAssertEqual(WatchSnapshot.make(threads: many, fetchedAt: Date()).items.count, WatchSnapshot.maxItems)

        let long = try JSONDecoder().decode(TriageThread.self, from: JSONSerialization.data(withJSONObject: [
            "rootId": "long", "channelId": "c", "channelName": "ui", "channelType": "channel", "rootAt": "x", "rootSnippet": "r",
            "lastId": "l", "lastAt": "a", "lastLabel": "x", "lastSnippet": String(repeating: "a", count: 2000), "status": "needs_you", "count": 1]))
        XCTAssertEqual(WatchItem(long).text.count, WatchSnapshot.maxTextLength)
    }

    func testFullTextPicksTheItemsMessage() throws {
        let events = try JSONDecoder().decode([ThreadEvent].self, from: JSONSerialization.data(withJSONObject: [
            ["id": "e1", "label": "Owner", "createdAt": "a", "content": "older", "mentionsOwner": false],
            ["id": "e2", "label": "Codex", "createdAt": "b", "content": "  line one\n\nline two  ", "mentionsOwner": false],
            ["id": "e3", "label": "Codex", "createdAt": "c", "content": String(repeating: "b", count: 9000), "mentionsOwner": false],
            ["id": "e4", "label": "Codex", "createdAt": "d", "content": " ", "mentionsOwner": false]]))
        XCTAssertEqual(WatchFullText.pick(events, lastId: "e2"), "line one\n\nline two")
        XCTAssertEqual(WatchFullText.pick(events, lastId: "e3")?.count, WatchFullText.maxLength + 1)
        XCTAssertNil(WatchFullText.pick(events, lastId: "e4"))
        XCTAssertNil(WatchFullText.pick(events, lastId: "missing"))
    }

    func testWireMessageRoundTrip() throws {
        let original = request(action: .snooze, preset: "tomorrow")
        let message = try WatchWire.message(.triage, original)
        XCTAssertEqual(message[WatchWire.opKey] as? String, "triage")
        XCTAssertEqual(try WatchWire.decodeBody(WatchTriageRequest.self, from: message).requestId, original.requestId)
        XCTAssertThrowsError(try WatchWire.decodeBody(WatchTriageRequest.self, from: [:]))
    }

    // MARK: Presets and age

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ iso: String) -> Date { Dates.parse(iso)! }

    func testOnlyTheThreeTimedPresetsAreOffered() {
        XCTAssertEqual(WatchPreset.all.map(\.rawValue), ["1h", "tomorrow", "monday"])
        XCTAssertEqual(WatchPreset.all.map(WatchPreset.label), ["1 hour", "Tomorrow", "Monday"])
    }

    func testPresetResolution() {
        let wednesday = date("2026-10-14T10:00:00Z")
        XCTAssertEqual(WatchPreset.resolve(.hour, now: wednesday, calendar: utc), date("2026-10-14T11:00:00Z"))
        XCTAssertEqual(WatchPreset.resolve(.tomorrow, now: wednesday, calendar: utc), date("2026-10-15T09:00:00Z"))
        XCTAssertEqual(WatchPreset.resolve(.monday, now: wednesday, calendar: utc), date("2026-10-19T09:00:00Z"))
        // Monday before 9am wakes the same morning; after 9am, next week.
        XCTAssertEqual(WatchPreset.resolve(.monday, now: date("2026-10-19T08:00:00Z"), calendar: utc), date("2026-10-26T09:00:00Z")) // a Monday means next week, as on the server
        XCTAssertEqual(WatchPreset.resolve(.monday, now: date("2026-10-19T09:30:00Z"), calendar: utc), date("2026-10-26T09:00:00Z"))
        // Default calendar is Melbourne: Tue 14 Oct 2026 22:30 UTC is Wed 15 Oct 09:30 AEDT, so Tomorrow = Thu 16 Oct 09:00 AEDT.
        XCTAssertEqual(WatchPreset.resolve(.tomorrow, now: date("2026-10-14T22:30:00Z")), date("2026-10-15T22:00:00Z"))
        // Sunday 18 Oct 20:00 UTC is Monday 19 Oct 07:00 AEDT: Monday is a week out.
        XCTAssertEqual(WatchPreset.resolve(.monday, now: date("2026-10-18T20:00:00Z")), date("2026-10-25T22:00:00Z"))
    }

    func testReadbackNamesTheResolvedTimeOrSaysThereIsNone() {
        let english = Locale(identifier: "en_US_POSIX")
        let text = WatchPreset.readback(date("2026-10-15T09:00:00Z"), calendar: utc, locale: english)
        XCTAssertTrue(text.hasPrefix("Until Thu"), text)
        XCTAssertTrue(text.contains("9:00"), text)
        XCTAssertEqual(WatchPreset.readback(nil), "No timed wake")
        XCTAssertEqual(WatchPreset.readback(serverValue: nil), "No timed wake")
        XCTAssertTrue(WatchPreset.readback(serverValue: "2026-10-15T09:00:00Z", calendar: utc, locale: english).contains("9:00"))
    }

    func testAgeLabels() {
        let now = date("2026-10-14T12:00:00Z")
        XCTAssertEqual(WatchAge.label(now.addingTimeInterval(-10), now: now), "updated just now")
        XCTAssertEqual(WatchAge.label(now.addingTimeInterval(-120), now: now), "updated 2 min ago")
        XCTAssertEqual(WatchAge.label(now.addingTimeInterval(-3 * 3600), now: now), "updated 3 h ago")
        XCTAssertEqual(WatchAge.label(now.addingTimeInterval(-2 * 86400), now: now), "updated 2 d ago")
        XCTAssertEqual(WatchAge.label(now.addingTimeInterval(60), now: now), "updated just now")
        XCTAssertFalse(WatchAge.isStale(now.addingTimeInterval(-300), now: now))
        XCTAssertTrue(WatchAge.isStale(now.addingTimeInterval(-900), now: now))
    }

    // MARK: Ledger

    func testLedgerSingleFlightPerRootAndDedupeByRequestId() {
        let ledger = WatchRequestLedger()
        let first = request("r1", id: "a"), other = request("r2", id: "b"), second = request("r1", id: "c")
        XCTAssertEqual(ledger.admit(first), .proceed)
        XCTAssertEqual(ledger.admit(second), .busy)          // same root in flight
        XCTAssertEqual(ledger.admit(first), .busy)           // same id in flight is not run twice
        XCTAssertEqual(ledger.admit(other), .proceed)        // other roots are independent

        let reply = WatchTriageReply(requestId: "a", outcome: .confirmed, message: "Settled")
        ledger.complete(first, reply: reply)
        XCTAssertEqual(ledger.admit(first), .replay(reply))  // duplicate delivery gets the same answer
        XCTAssertEqual(ledger.admit(second), .proceed)       // root is free again
    }

    func testLedgerForgetsOldestRepliesPastCapacity() {
        let ledger = WatchRequestLedger(capacity: 2)
        for id in ["a", "b", "c"] {
            let r = request("r", id: id)
            XCTAssertEqual(ledger.admit(r), .proceed)
            ledger.complete(r, reply: WatchTriageReply(requestId: id, outcome: .confirmed, message: ""))
        }
        XCTAssertEqual(ledger.admit(request("r", id: "a")), .proceed)
    }

    // MARK: Executor

    private final class MockBackend: WatchTriageBackend, @unchecked Sendable {
        var threads: [TriageThread]
        var writeError: Error?
        var applyWrite = true
        var failReads = false
        var gate: CheckedContinuation<Void, Never>?
        var holdWrites = false
        /// Another device's change, landing between our write and the reread.
        var elsewhere: (status: String, until: String?)?
        /// Runs on every read, e.g. to move a test clock on.
        var onRead: (() -> Void)?
        private(set) var settles = 0, snoozes = 0
        private let lock = NSLock()

        init(_ threads: [TriageThread]) { self.threads = threads }

        func triage() async throws -> TriagePayload {
            onRead?()
            if failReads { throw URLError(.notConnectedToInternet) }
            let object: [String: Any] = ["revision": 1, "generatedAt": "x", "needsYou": 0,
                                         "counts": ["decisions": 0, "done": 0, "unclassified": 0, "waiting": 0, "seedsDue": 0],
                                         "threads": [], "channels": []]
            let base = try JSONDecoder().decode(TriagePayload.self, from: JSONSerialization.data(withJSONObject: object))
            // Like the phone's compact view, settled threads are left out.
            return lock.withLock { TriagePayload(revision: 1, generatedAt: base.generatedAt, needsYou: 0, counts: base.counts,
                                                 threads: threads.filter { $0.status != .settled }, channels: []) }
        }

        func settle(_ thread: TriageThread) async throws {
            if holdWrites { await withCheckedContinuation { gate = $0 } }
            lock.withLock { settles += 1 }
            if let writeError { throw writeError }
            if let elsewhere { move(thread, to: elsewhere.status, until: elsewhere.until) } else if applyWrite { move(thread, to: "settled", until: nil) }
        }

        func snooze(_ thread: TriageThread, preset: SnoozePreset) async throws {
            lock.withLock { snoozes += 1 }
            if let writeError { throw writeError }
            if let elsewhere { move(thread, to: elsewhere.status, until: elsewhere.until) }
            else if applyWrite { move(thread, to: "snoozed", until: "2026-10-15T09:00:00Z") }
        }

        func release() { gate?.resume(); gate = nil }

        private func move(_ thread: TriageThread, to status: String, until: String?) {
            lock.lock(); defer { lock.unlock() }
            var object: [String: Any] = ["rootId": thread.rootId, "channelId": "c1", "channelName": "ui", "channelType": "channel",
                                         "rootAt": "x", "rootSnippet": "r", "lastId": thread.lastId, "lastAt": thread.lastAt,
                                         "lastLabel": "Codex", "lastSnippet": "s", "status": status, "count": 1]
            if let until { object["snoozeUntil"] = until }
            let changed = try! JSONDecoder().decode(TriageThread.self, from: JSONSerialization.data(withJSONObject: object))
            threads = threads.map { $0.rootId == thread.rootId ? changed : $0 }
        }
    }

    func testSettleIsConfirmedOnlyAfterTheServerSaysSo() async throws {
        let backend = MockBackend([try thread("r1"), try thread("r2")])
        let executor = WatchTriageExecutor(backend: backend)
        let reply = await executor.handle(request("r1"))
        XCTAssertEqual(reply.outcome, .confirmed)
        XCTAssertEqual(reply.snapshot?.items.map(\.rootId), ["r2"])
        XCTAssertEqual(backend.settles, 1)
    }

    func testSnoozeReadsBackTheServerTime() async throws {
        let backend = MockBackend([try thread("r1")])
        let timed = await WatchTriageExecutor(backend: backend).handle(request("r1", action: .snooze, preset: "tomorrow"))
        XCTAssertEqual(timed.outcome, .confirmed)
        XCTAssertEqual(timed.snoozeUntil, "2026-10-15T09:00:00Z")
    }

    /// Pool is gone from the shared presets; an old Watch build may still send it.
    func testRetiredPoolPresetIsRefusedWithoutWriting() async throws {
        let backend = MockBackend([try thread("r1")])
        let reply = await WatchTriageExecutor(backend: backend).handle(request("r1", action: .snooze, preset: "pool"))
        XCTAssertEqual(reply.outcome, .failed)
        XCTAssertEqual(backend.snoozes, 0)
        XCTAssertEqual(backend.settles, 0)
    }

    func testUnknownPresetIsRefusedWithoutAnyNetworkCall() async throws {
        let backend = MockBackend([try thread("r1")])
        let executor = WatchTriageExecutor(backend: backend)
        let reply = await executor.handle(request("r1", action: .snooze, preset: "next-week"))
        XCTAssertEqual(reply.outcome, .failed)
        let missing = await executor.handle(request("r1", action: .snooze, preset: nil))
        XCTAssertEqual(missing.outcome, .failed)
        XCTAssertEqual(backend.snoozes, 0)
    }

    func testStaleVersionDoesNothingAndReturnsAFreshSnapshot() async throws {
        let backend = MockBackend([try thread("r1", lastAt: "2026-10-14T05:00:00Z", lastId: "e2")])
        let executor = WatchTriageExecutor(backend: backend)
        let reply = await executor.handle(request("r1"))
        XCTAssertEqual(reply.outcome, .stale)
        XCTAssertEqual(reply.snapshot?.items.first?.lastId, "e2")
        XCTAssertEqual(backend.settles, 0)
        let gone = await executor.handle(request("nope"))
        XCTAssertEqual(gone.outcome, .stale)
    }

    func testRejectionIsAFailureAndAnyOtherWriteErrorIsUncertain() async throws {
        let backend = MockBackend([try thread("r1"), try thread("r2")])
        let executor = WatchTriageExecutor(backend: backend)
        backend.writeError = WatchBackendRejection(message: "Needs triage scope")
        let refused = await executor.handle(request("r1"))
        XCTAssertEqual(refused.outcome, .failed)
        XCTAssertEqual(refused.message, "Needs triage scope")

        backend.writeError = URLError(.timedOut)
        let unknown = await executor.handle(request("r2"))
        XCTAssertEqual(unknown.outcome, .uncertain)
        XCTAssertNotNil(unknown.snapshot, "uncertain results carry a refreshed snapshot")
    }

    func testRowStillListedAfterAWriteIsUncertainNotConfirmed() async throws {
        let backend = MockBackend([try thread("r1")])
        backend.applyWrite = false
        let reply = await WatchTriageExecutor(backend: backend).handle(request("r1"))
        XCTAssertEqual(reply.outcome, .uncertain)
        XCTAssertEqual(reply.snapshot?.items.map(\.rootId), ["r1"])
    }

    func testServerUnreachableBeforeAnyWriteChangesNothing() async throws {
        let backend = MockBackend([try thread("r1")])
        backend.failReads = true
        let reply = await WatchTriageExecutor(backend: backend).handle(request("r1"))
        XCTAssertEqual(reply.outcome, .failed)
        XCTAssertEqual(backend.settles, 0)
    }

    func testOldRequestsAreExpiredNotExecuted() async throws {
        let backend = MockBackend([try thread("r1")])
        let now = Date()
        let executor = WatchTriageExecutor(backend: backend, now: { now })
        let reply = await executor.handle(request("r1", sentAt: now.addingTimeInterval(-120)))
        XCTAssertEqual(reply.outcome, .expired)
        XCTAssertEqual(backend.settles, 0)
    }

    func testRequestThatExpiresDuringTheFirstReadIsNotWritten() async throws {
        let backend = MockBackend([try thread("r1")])
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        backend.onRead = { clock.addTimeInterval(2) }
        let executor = WatchTriageExecutor(backend: backend, now: { clock })
        let reply = await executor.handle(request("r1", sentAt: clock.addingTimeInterval(-59)))
        XCTAssertEqual(reply.outcome, .expired)
        XCTAssertNotNil(reply.snapshot, "expired after the read carries what the server showed")
        XCTAssertEqual(backend.settles, 0)
        XCTAssertEqual(backend.snoozes, 0)
    }

    // MARK: Another device changes the thread mid-action

    func testSnoozeIsNotConfirmedWhenTheThreadWasSettledElsewhere() async throws {
        for preset in ["1h", "tomorrow"] {
            let backend = MockBackend([try thread("r1")])
            backend.elsewhere = ("settled", nil)
            let reply = await WatchTriageExecutor(backend: backend).handle(request("r1", action: .snooze, preset: preset))
            XCTAssertEqual(reply.outcome, .uncertain, preset)
            XCTAssertTrue(reply.message.contains("settled"), reply.message)
            XCTAssertEqual(backend.snoozes, 1)
        }
    }

    func testTimedSnoozeIsNotConfirmedWhenTheServerShowsNoDeadline() async throws {
        let backend = MockBackend([try thread("r1")])
        backend.elsewhere = ("snoozed", nil)
        let reply = await WatchTriageExecutor(backend: backend).handle(request("r1", action: .snooze, preset: "tomorrow"))
        XCTAssertEqual(reply.outcome, .uncertain)
        XCTAssertNotEqual(reply.message, "Snoozed")
        XCTAssertNil(reply.snoozeUntil)
        XCTAssertEqual(backend.snoozes, 1, "no automatic resend")
    }

    func testSettleIsNotConfirmedWhenTheServerShowsASnooze() async throws {
        for until in [nil, "2026-10-15T09:00:00Z"] as [String?] {
            let backend = MockBackend([try thread("r1")])
            backend.elsewhere = ("snoozed", until)
            let reply = await WatchTriageExecutor(backend: backend).handle(request("r1"))
            XCTAssertEqual(reply.outcome, .uncertain)
            XCTAssertNotEqual(reply.message, "Settled")
            XCTAssertEqual(reply.snoozeUntil, until)
            XCTAssertEqual(backend.settles, 1)
        }
    }

    func testSnoozeIsNotConfirmedWhenTheThreadMovedSomewhereElse() async throws {
        let backend = MockBackend([try thread("r1")])
        backend.elsewhere = ("in_flight", nil)
        let reply = await WatchTriageExecutor(backend: backend).handle(request("r1", action: .snooze, preset: "1h"))
        XCTAssertEqual(reply.outcome, .uncertain)
    }

    func testDuplicateRequestIdRunsOnceAndRepeatsTheAnswer() async throws {
        let backend = MockBackend([try thread("r1")])
        let executor = WatchTriageExecutor(backend: backend)
        let once = request("r1", id: "same")
        let first = await executor.handle(once)
        let second = await executor.handle(once)
        XCTAssertEqual(first, second)
        XCTAssertEqual(backend.settles, 1)
    }

    func testSecondActionOnTheSameRootIsBusyWhileTheFirstRuns() async throws {
        let backend = MockBackend([try thread("r1")])
        backend.holdWrites = true
        let executor = WatchTriageExecutor(backend: backend)
        let running = Task { await executor.handle(self.request("r1", id: "first")) }
        while backend.gate == nil { await Task.yield() }
        let busy = await executor.handle(request("r1", id: "second"))
        XCTAssertEqual(busy.outcome, .busy)
        backend.holdWrites = false
        backend.release()
        let done = await running.value
        XCTAssertEqual(done.outcome, .confirmed)
        XCTAssertEqual(backend.settles, 1)
    }

    // MARK: No replay when unreachable

    private final class MockSession: WatchSessionLike {
        var isActivated = true
        var isReachable = true
        var reply: [String: Any]?
        private(set) var sent = 0
        func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((Error) -> Void)?) {
            sent += 1
            if let reply { replyHandler?(reply) }
        }
    }

    func testSendPolicy() {
        XCTAssertEqual(WatchSendPolicy.decide(activated: true, reachable: true), .send)
        XCTAssertEqual(WatchSendPolicy.decide(activated: true, reachable: false), .refuse(.unreachable))
        XCTAssertEqual(WatchSendPolicy.decide(activated: false, reachable: true), .refuse(.notActivated))
    }

    func testUnreachablePhoneGetsNothingSentAndNothingQueued() async throws {
        let session = MockSession()
        session.isReachable = false
        let link = WatchLink(session: session)
        do {
            _ = try await link.triage(request())
            XCTFail("must not succeed")
        } catch {
            XCTAssertEqual(error as? WatchLinkError, .unreachable)
        }
        XCTAssertEqual(session.sent, 0)
        // Reachability returning later does not resurrect the old request.
        session.isReachable = true
        XCTAssertEqual(session.sent, 0)
    }

    func testReachablePhoneGetsExactlyOneLiveMessage() async throws {
        let session = MockSession()
        let sent = request(action: .snooze, preset: "1h")
        session.reply = WatchWire.reply(WatchTriageReply(requestId: sent.requestId, outcome: .confirmed, message: "Snoozed"))
        let reply = try await WatchLink(session: session).triage(sent)
        XCTAssertEqual(reply.outcome, .confirmed)
        XCTAssertEqual(session.sent, 1)
    }

    func testSilentPhoneTimesOutInsteadOfSpinningForever() async throws {
        let session = MockSession()
        do {
            _ = try await WatchLink(session: session).send(WatchWire.message(.refresh), timeout: 0.05)
            XCTFail("must time out")
        } catch {
            XCTAssertEqual(error as? WatchLinkError, .timedOut)
        }
    }
}
