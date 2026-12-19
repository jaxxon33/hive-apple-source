import XCTest

final class VoiceReportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func iso(_ secondsAgo: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-secondsAgo))
    }

    private func thread(_ root: String, kind: String? = "question", status: String = "needs_you", snippet: String = "Should I ship it?",
                        label: String = "Codex", channel: String = "ui-design", type: String = "channel",
                        lastAgo: TimeInterval = 7200, waitingAgo: TimeInterval? = nil, overdue: Bool = false,
                        title: String? = nil) throws -> TriageThread {
        var object: [String: Any] = [
            "rootId": root, "channelId": "c-\(root)", "channelName": channel, "channelType": type,
            "rootAt": iso(lastAgo + 100), "rootSnippet": "Root \(root)", "lastId": "e-\(root)", "lastAt": iso(lastAgo),
            "lastLabel": label, "lastSnippet": snippet, "status": status, "count": 1,
        ]
        if let kind { object["reportKind"] = kind }
        if let title { object["title"] = title }
        if let waitingAgo {
            object["waiting"] = ["since": iso(waitingAgo), "due": iso(0), "overdue": overdue, "source": "ask"]
        }
        return try JSONDecoder().decode(TriageThread.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func item(_ thread: TriageThread) -> VoiceItem { VoiceReport.item(thread, now: now) }

    // MARK: Order

    func testItemsAreNeedsYouInNextOrderMatchingTheWatch() throws {
        let threads = [try thread("done", kind: "done"), try thread("plain", kind: nil), try thread("ask", kind: "question"),
                       try thread("snoozed", status: "snoozed"), try thread("review", kind: "review"),
                       try thread("flight", status: "in_flight")]
        let ids = VoiceReport.items(from: threads, now: now).map(\.rootId)
        XCTAssertEqual(ids, ["ask", "review", "plain", "done"])
        XCTAssertEqual(ids, WatchSnapshot.make(threads: threads, fetchedAt: now).items.map(\.rootId),
                       "the spoken order and the Watch order must not drift apart")
    }

    // MARK: Kind, who, where, urgency

    func testKindsWhoAndPlace() throws {
        let question = item(try thread("q", kind: "question"))
        XCTAssertEqual(question.kind, .question)
        XCTAssertEqual(question.who, "Codex")
        XCTAssertEqual(question.place, "ui design")
        XCTAssertEqual(VoiceReport.headline(question), "Codex in ui design asks you a question")

        XCTAssertEqual(VoiceReport.headline(item(try thread("r", kind: "review"))), "Codex in ui design wants your review")
        XCTAssertEqual(VoiceReport.headline(item(try thread("d", kind: "done"))), "Codex in ui design reports it is done")
        XCTAssertEqual(VoiceReport.headline(item(try thread("u", kind: nil))), "Codex in ui design posted an update")

        let dm = item(try thread("dm", channel: "owner", type: "dm"))
        XCTAssertEqual(VoiceReport.headline(dm), "Codex in a direct message asks you a question")

        XCTAssertEqual(item(try thread("anon", label: "")).who, "Someone")
    }

    func testUrgencyComesFromStatusKindAndWaiting() throws {
        XCTAssertEqual(item(try thread("a", kind: "question")).urgency, .ask)
        XCTAssertEqual(item(try thread("b", kind: "done")).urgency, .done)
        XCTAssertEqual(item(try thread("c", kind: nil)).urgency, .update)
        XCTAssertEqual(item(try thread("d", kind: "done", waitingAgo: 100_000, overdue: true)).urgency, .overdue)
        XCTAssertTrue(VoiceItem.Urgency.overdue > .ask && VoiceItem.Urgency.ask > .update && VoiceItem.Urgency.update > .done)
    }

    // MARK: Waiting time

    func testDurationIsSpokenPlainly() {
        func d(_ seconds: TimeInterval) -> String { VoiceReport.duration(since: iso(seconds), now: now) }
        XCTAssertEqual(d(20), "less than a minute")
        XCTAssertEqual(d(60), "1 minute")
        XCTAssertEqual(d(5 * 60), "5 minutes")
        XCTAssertEqual(d(3600), "1 hour")
        XCTAssertEqual(d(2 * 3600 + 120), "2 hours")
        XCTAssertEqual(d(47 * 3600), "47 hours")
        XCTAssertEqual(d(72 * 3600), "3 days")
        XCTAssertEqual(d(-500), "less than a minute", "a clock skewed into the future never reads negative")
        XCTAssertEqual(VoiceReport.duration(since: "not a date", now: now), "a while")
    }

    func testWaitingUsesTheWaitingSinceTimeWhenPresent() throws {
        let waited = item(try thread("w", lastAgo: 600, waitingAgo: 3 * 3600))
        XCTAssertEqual(waited.waited, "3 hours")
        XCTAssertEqual(VoiceReport.waiting(waited), "Waiting 3 hours.")
        let plain = item(try thread("p", lastAgo: 600))
        XCTAssertEqual(plain.waited, "10 minutes")
        let overdue = item(try thread("o", waitingAgo: 7200, overdue: true))
        XCTAssertEqual(VoiceReport.waiting(overdue), "Overdue. Waiting 2 hours.")
        XCTAssertEqual(VoiceReport.waiting(item(try thread("d", kind: "done", lastAgo: 1800))), "Posted 30 minutes ago.")
    }

    // MARK: The decision itself

    func testQuestionPicksTheLastQuestion() {
        let text = "I checked the build. Everything passes except one flaky test. Should I retry it or skip it?"
        XCTAssertEqual(VoiceText.decision(text), "Should I retry it or skip it?")
    }

    func testShortQuestionKeepsTheSentenceBeforeIt() {
        XCTAssertEqual(VoiceText.decision("Deploy is ready to go out tonight. OK?"), "Deploy is ready to go out tonight. OK?")
    }

    func testReportWithoutAQuestionUsesItsFirstSentence() {
        XCTAssertEqual(VoiceText.decision("Done: migrated the schema. Tests are green. Notes below."), "Done: migrated the schema.")
    }

    func testMarkdownLinksCodeAndIdsAreNotReadAloud() {
        let text = "## Result\n- **Merged** [PR 12](https://github.com/x/y/pull/12) at https://example.com/a/b\n```\nlet x = 1\n```\nEvent 0123456789abcdef0123 `ok`."
        let cleaned = VoiceText.clean(text)
        XCTAssertFalse(cleaned.contains("http"))
        XCTAssertFalse(cleaned.contains("*"))
        XCTAssertFalse(cleaned.contains("`"))
        XCTAssertFalse(cleaned.contains("let x"))
        XCTAssertFalse(cleaned.contains("0123456789abcdef"))
        XCTAssertFalse(cleaned.contains("\n"))
        XCTAssertTrue(cleaned.contains("Merged PR 12"))
        XCTAssertTrue(cleaned.contains("a link"))
    }

    func testLongDecisionIsShortenedAtAWordBoundary() {
        let long = String(repeating: "alpha beta ", count: 40) + "?"
        let short = VoiceText.decision(long)
        XCTAssertLessThanOrEqual(short.count, VoiceText.maxAsk + 1)
        XCTAssertTrue(short.hasSuffix("…"))
        XCTAssertFalse(short.dropLast().hasSuffix(" "))
    }

    func testDecimalPointsDoNotSplitSentences() {
        XCTAssertEqual(VoiceText.split("Bumped to v1.2 today. Ship it?"), ["Bumped to v1.2 today.", "Ship it?"])
    }

    func testEmptySnippetFallsBackToTheTitle() throws {
        let t = item(try thread("t", snippet: "   ", title: "Release plan"))
        XCTAssertEqual(t.ask, "Release plan")
        XCTAssertEqual(t.title, "Release plan")
    }

    // MARK: Spoken report

    func testOverviewCountsByKind() throws {
        let items = VoiceReport.items(from: [try thread("a"), try thread("b"), try thread("c", kind: "done"), try thread("d", kind: "review")], now: now)
        XCTAssertEqual(VoiceReport.overview(items), "4 things need you: 2 questions, 1 review and 1 done report.")
        XCTAssertEqual(VoiceReport.overview([items[0]]), "1 thing needs you: 1 question.")
        XCTAssertEqual(VoiceReport.overview([]), "Nothing needs you right now.")
    }

    func testSummarySaysWhoWhatDecisionAndWait() throws {
        let one = item(try thread("a", snippet: "Checked it. Should I merge to main?", waitingAgo: 2 * 3600))
        XCTAssertEqual(VoiceReport.summary(one, position: 1, of: 1),
                       "Codex in ui design asks you a question. Should I merge to main? Waiting 2 hours.")
        XCTAssertEqual(VoiceReport.summary(one, position: 2, of: 3),
                       "Number 2 of 3. Codex in ui design asks you a question. Should I merge to main? Waiting 2 hours.")
    }

    func testFullReportCapsTheItemsItReads() throws {
        let items = VoiceReport.items(from: try (0..<7).map { try thread("t\($0)") }, now: now)
        let report = VoiceReport.fullReport(items, limit: 5)
        XCTAssertTrue(report.hasPrefix("7 things need you: 7 questions."), report)
        XCTAssertTrue(report.contains("Number 5 of 7."))
        XCTAssertFalse(report.contains("Number 6 of 7."))
        XCTAssertTrue(report.hasSuffix("And 2 more."))
        XCTAssertEqual(VoiceReport.fullReport([]), "Nothing needs you right now.")
    }
}
