import XCTest

final class ProgressCardsTests: XCTestCase {
    private let ownerPubkey = "owner-key"

    private func post(_ id: String, _ label: String, _ content: String) -> ThreadEvent {
        ThreadEvent(id: id, pubkey: label == "Owner" ? ownerPubkey : label, replyTo: nil, label: label,
                    createdAt: "2026-10-15T03:00:00Z", content: content, mentionsOwner: false, images: nil)
    }

    private func shape(_ items: [ThreadItem]) -> [String] {
        items.map { item in
            switch item {
            case .message(let event): return event.id
            case .card(let card):
                return "\(card.agent):\(card.replies.map(\.id).joined(separator: ",")):\(card.state.rawValue)"
            }
        }
    }

    func testResolvesServerParsedItemsAgainstEvents() throws {
        let approval = ParsedApproval(action: "Ship it", decision: nil, superseded: false, routine: nil)
        let read = ThreadRead(
            ownerPubkey: ownerPubkey,
            events: [
                post("ask", "Owner", "@Sol build it"),
                post("a", "Sol", "On it"),
                post("nudge", "Owner", "@Sol progress?"),
                post("b", "Sol", "Built.\nStatus: review"),
                post("after", "Sol", "One more thing"),
            ],
            items: [
                .message(eventId: "ask"),
                .message(eventId: "nudge"),
                .card(ParsedProgressCard(agent: "Sol", replyIds: ["a", "b"], state: .review, approval: approval)),
                .message(eventId: "after"),
            ]
        )
        let items = ProgressCards.items(from: read)
        XCTAssertEqual(shape(items), ["ask", "nudge", "Sol:a,b:review", "after"])
        guard case .card(let card) = items[2] else { return XCTFail("expected card") }
        XCTAssertEqual(card.latest.id, "b")
        XCTAssertEqual(card.earlier.map(\.id), ["a"])
        XCTAssertEqual(card.approval?.action, "Ship it")
    }

    func testFallsBackToFlatMessagesWhenOlderServerOmitsItems() {
        let read = ThreadRead(
            ownerPubkey: ownerPubkey,
            events: [post("ask", "Owner", "@Sol go"), post("a", "Sol", "Done.\nStatus: done")],
            items: nil
        )
        XCTAssertEqual(shape(ProgressCards.items(from: read)), ["ask", "a"])
        XCTAssertTrue(ProgressCards.items(from: nil).isEmpty)
    }

    func testDecodesThreadReadWithCardsAndChoices() throws {
        let json = """
        {
          "ownerPubkey": "owner-key",
          "events": [
            {"id":"e1","pubkey":"owner-key","label":"Owner","createdAt":"2026-10-15T03:00:00Z","content":"@Sol go","mentionsOwner":false},
            {"id":"e2","pubkey":"agent-key","replyTo":"e1","label":"Sol","createdAt":"2026-10-15T03:01:00Z","content":"Which?\\nChoices: A / B\\nStatus: question","mentionsOwner":true,"choices":{"questions":[{"prompt":"Which?","options":["A","B"],"multiple":false}],"answered":false}}
          ],
          "total": 2,
          "truncated": false,
          "items": [
            {"kind":"message","eventId":"e1"},
            {"kind":"card","card":{"agent":"Sol","replyIds":["e2"],"state":"question"}}
          ]
        }
        """
        let read = try JSONDecoder().decode(ThreadRead.self, from: Data(json.utf8))
        XCTAssertEqual(shape(ProgressCards.items(from: read)), ["e1", "Sol:e2:question"])
        XCTAssertEqual(read.events[1].choices?.questions.first?.options, ["A", "B"])
        XCTAssertEqual(read.events[1].choices?.answered, false)
    }

    /// A full `GET /api/triage` reply, in the shape hive-api's docs/openapi.json describes.
    private func inbox(threadStatus: String = "needs_you", channelStatus: String = "needs_you") throws -> TriagePayload {
        let json = """
        {
          "revision": 3, "generatedAt": "2026-10-15T03:00:00.000Z", "needsYou": 1,
          "counts": {"decisions":1,"done":0,"unclassified":0,"pinned":0,"waiting":0,"seedsDue":0,"suggestedSettles":1},
          "threads": [
            {"rootId":"r1","channelId":"c1","channelName":"dev","channelType":"stream","rootAt":"2026-10-15T01:00:00+00:00",
             "rootSnippet":"build it","title":"Build the thing","rootPubkey":"owner-key","lastId":"e1",
             "lastAt":"2026-10-15T02:00:00+00:00","lastPubkey":"agent-key","lastSnippet":"Which?",
             "ownerLastAt":"2026-10-15T01:30:00+00:00","mentionLastId":"e1","mentionLastAt":"2026-10-15T02:00:00+00:00",
             "reportKind":"question","openAsk":{"id":"e1","at":"2026-10-15T02:00:00+00:00","kind":"question"},
             "assignees":["agent-key"],"assigneeDoneAt":null,"count":4,"status":"\(threadStatus)","warm":false,
             "lastLabel":"Sol","rootLabel":"Owner","assigneeLabels":["Sol"],"priority":"normal","settledAt":null,
             "snoozeUntil":null,"pinned":false,"followUp":null,
             "waiting":{"since":"2026-10-15T01:30:00+00:00","due":"2026-10-16T01:30:00.000Z","overdue":false,"source":"heuristic"},
             "proposal":{"id":"p1","verdict":"settle","reason":"Merged","evidence":[],"openQuestion":null,"upTo":"e1",
                         "upToAt":"2026-10-15T02:00:00+00:00","truncated":false,"by":"sol","at":"2026-10-15T02:30:00.000Z",
                         "stale":false,"blocked":true}},
            {"rootId":"r2","channelId":"c1","channelName":"dev","channelType":"stream","rootAt":"2026-10-14T01:00:00+00:00",
             "rootSnippet":"older","rootPubkey":"owner-key","lastId":"e2","lastAt":"2026-10-14T02:00:00+00:00",
             "lastPubkey":"agent-key","lastSnippet":"Done","ownerLastAt":null,"mentionLastId":null,"mentionLastAt":null,
             "reportKind":null,"openAsk":null,"assignees":[],"assigneeDoneAt":null,"count":2,"status":"settled","warm":true,
             "lastLabel":"Sol","rootLabel":"Owner","assigneeLabels":[],"priority":"low","settledAt":"2026-10-14T03:00:00.000Z",
             "snoozeUntil":null,"pinned":false,"followUp":null,"waiting":null,"proposal":null}
          ],
          "channels": [
            {"channelId":"c1","channelName":"dev","channelType":"stream","status":"\(channelStatus)","priority":"normal",
             "counts":{"needs_you":1,"in_flight":0,"snoozed":0,"settled":1},"lastAt":"2026-10-15T02:00:00+00:00"}
          ],
          "seeds": []
        }
        """
        return try JSONDecoder().decode(TriagePayload.self, from: Data(json.utf8))
    }

    func testReadsAFullInboxReply() throws {
        let inbox = try inbox()
        XCTAssertEqual(inbox.threads.map(\.status), [.needsYou, .settled])
        XCTAssertEqual(inbox.channels.map(\.status), [.needsYou])
        XCTAssertEqual(inbox.threads[0].displayTitle, "Build the thing")
        XCTAssertEqual(inbox.threads[0].proposal?.offersSettle, false)
        XCTAssertEqual(inbox.threads[0].waiting?.overdue, false)
        XCTAssertEqual(inbox.threads[1].displayTitle, "older")
    }

    func testANewStatusKeepsTheInboxReadable() throws {
        let inbox = try inbox(threadStatus: "paused", channelStatus: "paused")
        XCTAssertEqual(inbox.threads.map(\.rootId), ["r1", "r2"])
        XCTAssertEqual(inbox.threads.map(\.status), [.inFlight, .settled], "only the unknown one changes")
        XCTAssertEqual(inbox.channels.map(\.status), [.inFlight])
    }

    private func thread(items: String) throws -> ThreadRead {
        let json = """
        {"ownerPubkey":"owner-key","total":2,"truncated":false,"events":[
          {"id":"e1","pubkey":"owner-key","label":"Owner","createdAt":"2026-10-15T03:00:00Z","content":"@Sol go","mentionsOwner":false,"clipped":false},
          {"id":"e2","pubkey":"agent-key","label":"Sol","createdAt":"2026-10-15T03:01:00Z","content":"Ship it?","mentionsOwner":true,"clipped":false}
        ],"items":[{"kind":"message","eventId":"e1"},\(items)]}
        """
        return try JSONDecoder().decode(ThreadRead.self, from: Data(json.utf8))
    }

    private func card(state: String, decision: String) throws -> ProgressCard? {
        let read = try thread(items: """
        {"kind":"card","card":{"agent":"Sol","replyIds":["e2"],"state":"\(state)",
         "approval":{"action":"ship","decision":\(decision),"superseded":false}}}
        """)
        guard case .card(let card)? = ProgressCards.items(from: read).last else { return nil }
        return card
    }

    func testANewCardStateReadsAsInProgress() throws {
        XCTAssertEqual(try card(state: "paused", decision: "null")?.state, .inProgress)
        XCTAssertEqual(try card(state: "done", decision: "null")?.state, .done)
    }

    func testAnUnreadableApprovalIsNeverOffered() throws {
        XCTAssertEqual(try card(state: "review", decision: "null")?.approval?.action, "ship")
        XCTAssertEqual(try card(state: "review", decision: "\"denied\"")?.approval?.decision, .denied)
        let unknown = try XCTUnwrap(card(state: "review", decision: "\"expired\""))
        XCTAssertNil(unknown.approval)
        XCTAssertEqual(unknown.latest.content, "Ship it?")
    }

    func testANewKindOfItemFallsBackToFlatMessages() throws {
        let read = try thread(items: #"{"kind":"poll","poll":{"id":"e2"}}"#)
        XCTAssertEqual(shape(ProgressCards.items(from: read)), ["e1", "e2"], "no message goes missing")
    }
}
