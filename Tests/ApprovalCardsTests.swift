import XCTest

#if HIVE2
final class ApprovalCardsTests: XCTestCase {
    private func post(_ id: String, _ label: String, _ content: String, pubkey: String? = nil, replyTo: String? = nil) -> ThreadEvent {
        ThreadEvent(id: id, pubkey: pubkey, replyTo: replyTo, label: label, createdAt: "2026-11-17T03:00:00Z",
                    content: content, mentionsOwner: false, images: nil)
    }

    private func card(_ replies: [ThreadEvent]) -> ProgressCard {
        ProgressCard(agent: "Sol", replies: replies, state: .review)
    }

    func testQuickRepliesRequireExplicitChoicesAndAnExactOwnerAnswer() {
        let marker = "Ready to continue?\nChoices: Yes / No\nStatus: question"
        XCTAssertTrue(QuickReply.offered(for: marker + "\n"))
        XCTAssertTrue(QuickReply.offered(for: "Choices: Yes / No\r\nStatus: review\r\n"))
        XCTAssertFalse(QuickReply.offered(for: "Which build?\nStatus: question"))
        XCTAssertFalse(QuickReply.offered(for: "Approve: Deploy\nChoices: Yes / No\nStatus: review"))
        XCTAssertFalse(QuickReply.offered(for: "Choices: Yes / No\nStatus: done"))
        XCTAssertFalse(QuickReply.offered(for: "Choices: Yes\nStatus: question"))

        let question = post("ask", "Claude Opus", marker)
        let questions = QuickReply.questions(question.content)
        XCTAssertEqual(questions, [ChoiceQuestion(prompt: "Ready to continue?", options: ["Yes", "No"], multiple: false)])
        XCTAssertTrue(QuickReply.answersOnTap(questions))
        let answer = QuickReply.message(to: question.label, questions: questions, picks: [["Yes"]])
        XCTAssertEqual(answer, "@Claude Opus Yes")
        XCTAssertTrue(QuickReply.answered(question, in: [
            post("a", "Paul", answer, pubkey: "owner", replyTo: question.id)
        ], owner: "owner"))
        XCTAssertFalse(QuickReply.answered(question, in: [
            post("a", "Paul", answer, pubkey: "agent", replyTo: question.id),
            post("b", "Paul", answer, pubkey: "owner", replyTo: "other-ask"),
            post("c", "Paul", "What build?", pubkey: "owner", replyTo: question.id)
        ], owner: "owner"))
    }

    private let multipleChoiceAsk = [
        "Three quick ones for Cyan:", "",
        "1. **Serving customers?**", "Choices: Ice cream & drinks / Tickets & pool floats / Both", "",
        "Which headsets?", "**Choices (all that apply):** Quest 3 / Quest 3S / Quest 2", "",
        "Status: question",
    ].joined(separator: "\n")

    func testMultipleChoiceReadsEachQuestionAndItsKind() {
        XCTAssertEqual(QuickReply.questions(multipleChoiceAsk), [
            ChoiceQuestion(prompt: "Serving customers?", options: ["Ice cream & drinks", "Tickets & pool floats", "Both"], multiple: false),
            ChoiceQuestion(prompt: "Which headsets?", options: ["Quest 3", "Quest 3S", "Quest 2"], multiple: true),
        ])
        XCTAssertEqual(QuickReply.questions("Pick:\nChoices (all that apply): A / B\nChoices: C / D\nStatus: review").map(\.prompt),
                       ["Pick:", nil])
        XCTAssertEqual(QuickReply.questions("Which?\nChoices: A/B / C / c\nStatus: question").first?.options, ["A/B", "C"])
    }

    func testMultipleChoiceNeedsEveryPickOneAnswerAndToggles() {
        let questions = QuickReply.questions(multipleChoiceAsk)
        XCTAssertFalse(QuickReply.answersOnTap(questions))
        XCTAssertFalse(QuickReply.complete(questions, picks: [[], ["Quest 3"]]))
        XCTAssertTrue(QuickReply.complete(questions, picks: [["Both"], []]))
        XCTAssertEqual(QuickReply.toggle(questions[0], picked: ["Both"], option: "Ice cream & drinks"), ["Ice cream & drinks"])
        XCTAssertEqual(QuickReply.toggle(questions[1], picked: ["Quest 3"], option: "Quest 2"), ["Quest 3", "Quest 2"])
        XCTAssertEqual(QuickReply.toggle(questions[1], picked: ["Quest 3", "Quest 2"], option: "Quest 3"), ["Quest 2"])
    }

    func testMultipleChoicePostsOneNumberedLinePerQuestion() {
        let questions = QuickReply.questions(multipleChoiceAsk)
        let text = QuickReply.message(to: "Neon", questions: questions, picks: [["Both"], ["Quest 2", "Quest 3"]])
        XCTAssertEqual(text, "@Neon\n1. Serving customers? → Both\n2. Which headsets? → Quest 3, Quest 2")
        XCTAssertTrue(QuickReply.message(to: "Neon", questions: questions, picks: [["Both"], []]).contains("2. Which headsets? → None"))
        XCTAssertEqual(QuickReply.summary(questions, picks: [["Both"], []]), "your answers")
        let single = QuickReply.questions("Which headsets?\nChoices (all that apply): Quest 3 / Quest 2\nStatus: question")
        XCTAssertEqual(QuickReply.message(to: "Neon", questions: single, picks: [["Quest 2", "Quest 3"]]), "@Neon Quest 3, Quest 2")
        let event = post("ask", "Neon", multipleChoiceAsk)
        let reply = { (content: String) in self.post("r", "Paul", content, pubkey: "owner", replyTo: "ask") }
        XCTAssertTrue(QuickReply.answered(event, in: [reply(text)], owner: "owner"))
        XCTAssertTrue(QuickReply.answered(event, in: [reply("@Neon both please")], owner: "owner"))
        XCTAssertFalse(QuickReply.answered(event, in: [reply("@Neon what is a Quest 3S?")], owner: "owner"))
    }

    func testActionReadsTheLineAboveTheStatus() {
        XCTAssertEqual(ApprovalCards.action("Ready to merge.\nApprove: Merge PR #84 and install on iPhone\nStatus: review"),
                       "Merge PR #84 and install on iPhone")
        XCTAssertEqual(ApprovalCards.action("OK.\n**Approve:** Deploy v2\nStatus: review"), "Deploy v2")
        XCTAssertNil(ApprovalCards.action("Just done.\nStatus: done"))
        XCTAssertNil(ApprovalCards.action("I can approve: if you want.\nStatus: review"))
    }

    func testNewestApproveLineWins() {
        XCTAssertEqual(ApprovalCards.action("Approve: first\nApprove: second\nStatus: review"), "second")
    }

    func testReplyTagsFollowTheNip10NestedShape() {
        // Review fix (2026-11-18): two `reply` markers collapse to the request as
        // its own root (buzz-core nip10 ThreadMarkers::resolve), which files the
        // approval outside the thread. A nested reply must carry root + reply.
        let tags = ApprovalCards.replyTags(channelId: "chan", agent: "solpubkey",
                                           rootId: String(repeating: "1", count: 64),
                                           requestId: String(repeating: "a", count: 64))
        XCTAssertEqual(tags, [
            ["h", "chan"],
            ["p", "solpubkey"],
            ["e", String(repeating: "1", count: 64), "", "root"],
            ["e", String(repeating: "a", count: 64), "", "reply"],
        ])
        // Resolve the built tags exactly as the relay's ingest parser does:
        // the last valid marker of each kind wins; the answer must be
        // (root, request) — a thread reply anchored on the request event.
        var root: String?
        var reply: String?
        for parts in tags where parts.count >= 4 && parts[0] == "e"
            && parts[1].count == 64 && parts[1].allSatisfy(\.isHexDigit) {
            if parts[3] == "root" { root = parts[1] }
            if parts[3] == "reply" { reply = parts[1] }
        }
        XCTAssertEqual(root, String(repeating: "1", count: 64))
        XCTAssertEqual(reply, String(repeating: "a", count: 64))
    }

    func testApprovalOfTheRootItselfStaysADirectReply() {
        let root = String(repeating: "1", count: 64)
        let tags = ApprovalCards.replyTags(channelId: "chan", agent: "solpubkey", rootId: root, requestId: root)
        XCTAssertEqual(tags, [["h", "chan"], ["p", "solpubkey"], ["e", root, "", "reply"]])
    }

    func testReplyTextMatchesThePlan() {
        XCTAssertEqual(ApprovalCards.reply(agent: "Sol", decision: .approved, action: "Merge PR #84"), "@Sol Approved: Merge PR #84")
        XCTAssertEqual(ApprovalCards.reply(agent: "Sol", decision: .denied, action: "Merge PR #84", note: "not yet"),
                       "@Sol Denied: Merge PR #84 — not yet")
    }

    func testDecisionRequiresTheOwnerAndTheExactRequest() {
        let owner = String(repeating: "1", count: 64)
        let request = post("r", "Sol", "Approve: Deploy v2\nStatus: review")
        let approved = post("a", "Owner", "@Sol Agent Approved: Deploy v2", pubkey: owner, replyTo: request.id)
        let denied = post("d", "Owner", "@Sol Denied: Deploy v2 — hold until Monday", pubkey: owner, replyTo: request.id)
        let differentOwner = post("b", "Paul", approved.content, pubkey: String(repeating: "2", count: 64), replyTo: request.id)
        let differentRequest = post("c", "Owner", approved.content, pubkey: owner, replyTo: "earlier")
        let noParent = post("e", "Owner", approved.content, pubkey: owner)
        let differentAction = post("f", "Owner", "Approved: Deploy v3", pubkey: owner, replyTo: request.id)
        let review = card([request])

        XCTAssertEqual(ApprovalCards.decision([request, approved], card: review, ownerPubkey: owner), .approved)
        XCTAssertEqual(ApprovalCards.decision([request, denied], card: review, ownerPubkey: owner), .denied)
        for invalid in [differentOwner, differentRequest, noParent, differentAction] {
            XCTAssertNil(ApprovalCards.decision([request, invalid], card: review, ownerPubkey: owner))
        }
        XCTAssertNil(ApprovalCards.decision([request, approved], card: review, ownerPubkey: nil))
        XCTAssertNil(ApprovalCards.decision([approved, request], card: review, ownerPubkey: owner))
    }

    func testNewestRequestPerAgentOwnsTheButtons() {
        let owner = String(repeating: "a", count: 64)
        let items = ProgressCards.items([
            post("ask", "Owner", "@Sol ship it", pubkey: owner),
            post("r1", "Sol", "Approve: Deploy v2\nStatus: review"),
            post("p", "Owner", "@Sol wrong one, ship v3", pubkey: owner),
            post("r2", "Sol", "Approve: Deploy v3\nStatus: review"),
        ], ownerPubkey: owner)
        XCTAssertEqual(ApprovalCards.latestRequestIds(items)["Sol"], "r2")
    }
}
#endif
