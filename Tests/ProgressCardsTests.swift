import XCTest

final class ProgressCardsTests: XCTestCase {
    private let ownerPubkey = String(repeating: "a", count: 64)

    private func post(_ id: String, _ label: String, _ content: String) -> ThreadEvent {
        ThreadEvent(id: id, pubkey: label == "Owner" ? ownerPubkey : label, replyTo: nil, label: label, createdAt: "2026-10-15T03:00:00Z",
                    content: content, mentionsOwner: false, images: nil)
    }

    private func shape(_ items: [ThreadItem]) -> [String] {
        items.map {
            switch $0 {
            case .message(let event): return event.id
            case .card(let card): return "\(card.agent):\(card.replies.map(\.id).joined(separator: ",")):\(card.state.rawValue)"
            }
        }
    }

    func testStatusLine() {
        XCTAssertEqual(ProgressCards.status("Fixed it.\n\nStatus: done\n"), .done)
        XCTAssertEqual(ProgressCards.status("OK to merge?\n**Status:** review"), .review)
        XCTAssertEqual(ProgressCards.status("Which one?\nstatus: Question."), .question)
        XCTAssertNil(ProgressCards.status("Status: done\nbut more text after"))
        XCTAssertNil(ProgressCards.status("Status: working"))
        XCTAssertNil(ProgressCards.status(""))
    }

    func testMentionNeedsWholeName() {
        XCTAssertTrue(ProgressCards.mentions("@claude-opus you building?", "Claude-Opus"))
        XCTAssertFalse(ProgressCards.mentions("@Claude-Opus2 hi", "Claude-Opus"))
        XCTAssertFalse(ProgressCards.mentions("email owner@Sol.com", "Sol"))
    }

    func testMentionGathersRepliesUntilStatus() {
        let items = ProgressCards.items([
            post("ask", "Owner", "@Sol build it"),
            post("a", "Sol", "On it"),
            post("nudge", "Owner", "@Sol progress?"),
            post("b", "Sol", "Built.\nStatus: review"),
            post("after", "Sol", "One more thing")
        ], ownerPubkey: ownerPubkey)
        XCTAssertEqual(shape(items), ["ask", "nudge", "Sol:a,b:review", "after"])
    }

    func testSeparateCardsPerAgentAndOpenCardsStayInProgress() {
        let items = ProgressCards.items([
            post("ask", "Owner", "@Sol @Cursor thoughts?"),
            post("c", "Cursor", "Yes.\nStatus: done"),
            post("s", "Sol", "Looking")
        ], ownerPubkey: ownerPubkey)
        XCTAssertEqual(shape(items), ["ask", "Cursor:c:done", "Sol:s:inProgress"])
    }

    func testUnaskedRepliesStayMessages() {
        let items = ProgressCards.items([
            post("root", "Fizz", "Heads up.\nStatus: done"),
            post("ask", "Owner", "@Sol see above"),
            post("f", "Fizz", "Also this")
        ], ownerPubkey: ownerPubkey)
        XCTAssertEqual(shape(items), ["root", "ask", "f"])
    }

    func testEveryEventAppearsOnce() {
        let events = (0..<20).map { i in i % 3 == 0 ? post("p\(i)", "Owner", "@Sol go") : post("s\(i)", "Sol", i % 4 == 0 ? "x\nStatus: done" : "x") }
        let ids = ProgressCards.items(events, ownerPubkey: ownerPubkey).flatMap(\.eventIDs)
        XCTAssertEqual(Set(ids), Set(events.map(\.id)))
        XCTAssertEqual(ids.count, events.count)
    }

    func testOwnerIdentityDoesNotDependOnDisplayName() {
        let request = ThreadEvent(id: "ask", pubkey: ownerPubkey.uppercased(), replyTo: nil, label: "Different name",
                                  createdAt: "", content: "@Sol go", mentionsOwner: false, images: nil)
        let reply = post("reply", "Sol", "Finished.\nStatus: done")
        XCTAssertEqual(shape(ProgressCards.items([request, reply], ownerPubkey: ownerPubkey)), ["ask", "Sol:reply:done"])
        let imposter = ThreadEvent(id: "imposter", pubkey: "another-author", replyTo: nil, label: "Owner",
                                   createdAt: "", content: "@Sol go", mentionsOwner: false, images: nil)
        XCTAssertEqual(shape(ProgressCards.items([imposter, reply], ownerPubkey: ownerPubkey)), ["imposter", "reply"])
        XCTAssertEqual(shape(ProgressCards.items([request, reply], ownerPubkey: nil)), ["ask", "reply"])
    }
}
