import XCTest

final class AgentReplyWatchTests: XCTestCase {
    private let sol = AgentReplyWatch.Agent(pubkey: "sol", name: "Sol")
    private let codex = AgentReplyWatch.Agent(pubkey: "codex", name: "Codex")
    private let sentAt = Dates.parse("2026-11-27T03:00:00Z")!

    private func event(_ id: String, _ pubkey: String?, at seconds: Int, _ content: String,
                       replyTo: String? = nil, mentionsOwner: Bool = false) -> ThreadEvent {
        let date = sentAt.addingTimeInterval(TimeInterval(seconds))
        return ThreadEvent(id: id, pubkey: pubkey, replyTo: replyTo, label: pubkey ?? "Owner",
                           createdAt: ISO8601DateFormatter().string(from: date), content: content,
                           mentionsOwner: mentionsOwner, images: nil)
    }

    private func watch(root: String = "sent", agents: [AgentReplyWatch.Agent]? = nil, voiceThread: Bool = false) -> AgentReplyWatch {
        AgentReplyWatch(channelId: "c", rootId: root, sentEventId: "sent", sentAt: sentAt,
                        agents: agents ?? [sol], voiceThread: voiceThread)
    }

    private func at(_ seconds: Int) -> Date { sentAt.addingTimeInterval(TimeInterval(seconds)) }

    func testWaitsUntilTheAgentPosts() {
        let events = [event("sent", nil, at: 0, "@Sol hi")]
        XCTAssertEqual(watch().decide(events: events, working: [], handled: [], now: at(10)), .waiting)
    }

    func testStatusLineIsTheAnswerAndPlaysInANewThread() {
        let events = [event("sent", nil, at: 0, "@Sol hi"), event("a", "sol", at: 5, "Done.\n\nStatus: done")]
        guard case .answer(let reply, let autoPlay) = watch().decide(events: events, working: ["sol"], handled: [], now: at(6)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertEqual(reply.id, "a")
        XCTAssertTrue(autoPlay)
    }

    func testProgressIsNotSpokenWhileTheAgentWorks() {
        let events = [event("sent", nil, at: 0, "@Sol hi"), event("p", "sol", at: 5, "Picked up, checking.")]
        guard case .progress(let reply) = watch().decide(events: events, working: ["sol"], handled: [], now: at(120)) else {
            return XCTFail("expected progress")
        }
        XCTAssertEqual(reply.id, "p")
    }

    func testPlainReplyIsTheAnswerOnceTheAgentIsQuiet() {
        let events = [event("sent", nil, at: 0, "@Sol hi"), event("p", "sol", at: 5, "Yes, it works.")]
        let w = watch()
        guard case .progress = w.decide(events: events, working: [], handled: [], now: at(10)) else {
            return XCTFail("too soon to call it the answer")
        }
        guard case .answer(let reply, _) = w.decide(events: events, working: [], handled: [], now: at(30)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertEqual(reply.id, "p")
    }

    func testFirstStatusPostWinsOverEarlierProgress() {
        let events = [event("sent", nil, at: 0, "@Sol hi"), event("p", "sol", at: 5, "On it."),
                      event("a", "sol", at: 60, "Here.\nStatus: question")]
        guard case .answer(let reply, _) = watch().decide(events: events, working: ["sol"], handled: [], now: at(61)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertEqual(reply.id, "a")
    }

    func testIgnoresOtherAuthorsAndEarlierPosts() {
        let events = [event("old", "sol", at: -60, "Earlier.\nStatus: done"), event("sent", nil, at: 0, "@Sol hi"),
                      event("x", "neon", at: 5, "Not me.\nStatus: done")]
        XCTAssertEqual(watch(root: "root").decide(events: events, working: [], handled: [], now: at(100)), .waiting)
    }

    func testExistingThreadNeedsPlayUnlessItRepliesOrMentions() {
        let plain = [event("sent", nil, at: 0, "@Sol hi"), event("a", "sol", at: 5, "Ok.\nStatus: done")]
        guard case .answer(_, let autoPlay) = watch(root: "root").decide(events: plain, working: [], handled: [], now: at(6)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertFalse(autoPlay)
        let mention = [event("sent", nil, at: 0, "@Sol hi"), event("a", "sol", at: 5, "@Owner ok.\nStatus: done", mentionsOwner: true)]
        guard case .answer(_, let mentioned) = watch(root: "root").decide(events: mention, working: [], handled: [], now: at(6)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertTrue(mentioned)
        guard case .answer(_, let followUp) = watch(root: "root", voiceThread: true).decide(events: plain, working: [], handled: [], now: at(6)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertTrue(followUp)
    }

    func testFinishesWhenEveryAgentHasBeenHandled() {
        let events = [event("sent", nil, at: 0, "@Sol @Codex hi"), event("a", "sol", at: 5, "Ok.\nStatus: done"),
                      event("b", "codex", at: 8, "Me too.\nStatus: done")]
        let w = watch(agents: [sol, codex])
        guard case .answer(let first, _) = w.decide(events: events, working: [], handled: [], now: at(9)) else {
            return XCTFail("expected Sol")
        }
        XCTAssertEqual(first.id, "a")
        guard case .answer(let second, _) = w.decide(events: events, working: [], handled: ["a"], now: at(9)) else {
            return XCTFail("expected Codex")
        }
        XCTAssertEqual(second.id, "b")
        XCTAssertEqual(w.decide(events: events, working: [], handled: ["a", "b"], now: at(9)), .finished)
    }

    func testUsesTimeWhenTheSentMessageIsNotInTheReadYet() {
        let events = [event("old", "sol", at: -60, "Earlier.\nStatus: done"), event("a", "sol", at: 3, "New.\nStatus: done")]
        guard case .answer(let reply, _) = watch().decide(events: events, working: [], handled: [], now: at(4)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertEqual(reply.id, "a")
    }

    func testStopsAfterItsLifetime() {
        XCTAssertEqual(watch().decide(events: [], working: [], handled: [], now: at(31 * 60)), .finished)
    }

    func testSpokenDropsStatusAndMarkdownAndSplitsOpening() {
        let content = "**Yes.** It works. See [the PR](https://x.y/1). Fourth sentence here. Fifth.\n\n```\ncode\n```\nStatus: done"
        let spoken = VoiceText.spoken(content)
        XCTAssertEqual(spoken.opening, "Yes. It works. See the PR.")
        XCTAssertEqual(spoken.rest, "Fourth sentence here. Fifth.")
        XCTAssertFalse(spoken.rest.contains("Status"))
    }

    func testStatusLineDetection() {
        XCTAssertTrue(VoiceText.hasStatusLine("x\nStatus: review"))
        XCTAssertTrue(VoiceText.hasStatusLine("x\n**Status:** done"))
        XCTAssertFalse(VoiceText.hasStatusLine("The status: done is not a footer"))
    }

    func testVoiceThreadsRemembersRoots() {
        let defaults = UserDefaults(suiteName: "AgentReplyWatchTests")!
        defaults.removePersistentDomain(forName: "AgentReplyWatchTests")
        XCTAssertFalse(VoiceThreads.contains("r", defaults: defaults))
        VoiceThreads.record("r", defaults: defaults)
        XCTAssertTrue(VoiceThreads.contains("r", defaults: defaults))
    }
}
