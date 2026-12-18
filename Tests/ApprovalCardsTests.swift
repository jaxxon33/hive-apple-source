import XCTest

final class ApprovalCardsTests: XCTestCase {
    private func post(_ id: String, _ label: String, _ content: String, pubkey: String? = nil,
                      replyTo: String? = nil, choices: ParsedChoices? = nil) -> ThreadEvent {
        ThreadEvent(id: id, pubkey: pubkey ?? label, replyTo: replyTo, label: label, createdAt: "2026-11-17T03:00:00Z",
                    content: content, mentionsOwner: false, images: nil, choices: choices)
    }

    private let multipleChoiceQuestions: [ChoiceQuestion] = [
        ChoiceQuestion(prompt: "Serving customers?", options: ["Ice cream & drinks", "Tickets & pool floats", "Both"], multiple: false),
        ChoiceQuestion(prompt: "Which headsets?", options: ["Quest 3", "Quest 3S", "Quest 2"], multiple: true),
    ]

    func testReadsServerParsedChoicesAndAnsweredState() {
        let open = post("ask", "Claude Opus", "Continue?",
                        choices: ParsedChoices(questions: [ChoiceQuestion(prompt: "Continue?", options: ["Yes", "No"], multiple: false)], answered: false))
        let done = post("ask2", "Claude Opus", "Continue?",
                        choices: ParsedChoices(questions: [ChoiceQuestion(prompt: "Continue?", options: ["Yes", "No"], multiple: false)], answered: true))
        let plain = post("plain", "Claude Opus", "Which build?")
        XCTAssertTrue(QuickReply.offered(for: open))
        XCTAssertFalse(QuickReply.answered(open))
        XCTAssertTrue(QuickReply.answered(done))
        XCTAssertFalse(QuickReply.offered(for: plain))
        XCTAssertTrue(QuickReply.questions(for: plain).isEmpty)
        XCTAssertTrue(QuickReply.answersOnTap(QuickReply.questions(for: open)))
        XCTAssertEqual(QuickReply.message(to: open.label, questions: QuickReply.questions(for: open), picks: [["Yes"]]),
                       "@Claude Opus Yes")
    }

    func testMultipleChoiceSelectionAndReplyFormatting() {
        let questions = multipleChoiceQuestions
        XCTAssertFalse(QuickReply.answersOnTap(questions))
        XCTAssertFalse(QuickReply.complete(questions, picks: [[], ["Quest 3"]]))
        XCTAssertTrue(QuickReply.complete(questions, picks: [["Both"], []]))
        XCTAssertEqual(QuickReply.toggle(questions[0], picked: ["Both"], option: "Ice cream & drinks"), ["Ice cream & drinks"])
        XCTAssertEqual(QuickReply.toggle(questions[1], picked: ["Quest 3"], option: "Quest 2"), ["Quest 3", "Quest 2"])
        XCTAssertEqual(QuickReply.toggle(questions[1], picked: ["Quest 3", "Quest 2"], option: "Quest 3"), ["Quest 2"])

        let text = QuickReply.message(to: "Neon", questions: questions, picks: [["Both"], ["Quest 2", "Quest 3"]])
        XCTAssertEqual(text, "@Neon\n1. Serving customers? → Both\n2. Which headsets? → Quest 3, Quest 2")
        XCTAssertTrue(QuickReply.message(to: "Neon", questions: questions, picks: [["Both"], []]).contains("2. Which headsets? → None"))
        XCTAssertEqual(QuickReply.summary(questions, picks: [["Both"], []]), "your answers")
        let single = [ChoiceQuestion(prompt: "Which headsets?", options: ["Quest 3", "Quest 2"], multiple: true)]
        XCTAssertEqual(QuickReply.message(to: "Neon", questions: single, picks: [["Quest 2", "Quest 3"]]), "@Neon Quest 3, Quest 2")
    }

    func testReplyTagsMarkRootAndParentForNestedApproval() {
        let root = String(repeating: "a", count: 64)
        let request = String(repeating: "b", count: 64)
        let tags = ApprovalCards.replyTags(channelId: "chan", agent: "solpubkey", rootId: root, requestId: request)
        XCTAssertEqual(tags, [
            ["h", "chan"],
            ["p", "solpubkey"],
            ["e", root, "", "root"],
            ["e", request, "", "reply"],
        ])
    }

    func testReplyTagsUseDirectReplyWhenRequestIsRoot() {
        let root = String(repeating: "a", count: 64)
        let tags = ApprovalCards.replyTags(channelId: "chan", agent: "solpubkey", rootId: root, requestId: root)
        XCTAssertEqual(tags, [["h", "chan"], ["p", "solpubkey"], ["e", root, "", "reply"]])
    }

    func testPostsReplyText() {
        XCTAssertEqual(ApprovalCards.reply(agent: "Sol", decision: .approved, action: "Merge PR #84"),
                       "@Sol Approved: Merge PR #84")
        XCTAssertEqual(ApprovalCards.reply(agent: "Sol", decision: .denied, action: "Merge PR #84", note: "not yet"),
                       "@Sol Denied: Merge PR #84 — not yet")
    }
}
