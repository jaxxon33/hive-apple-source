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
}
