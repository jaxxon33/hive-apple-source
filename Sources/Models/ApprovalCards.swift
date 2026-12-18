import Foundation

/// Owner request (2026-11-17, approval cards plan): a tap posts the owner's signed reply tied
/// to that exact request with an extra `e` tag. Parsing of `Approve:` lines,
/// decision readback, and superseding live in hive-api.
enum ApprovalCards {
    /// `@Agent Approved: action` / `@Agent Denied: action — note` as the buttons post them.
    static func reply(agent: String, decision: ApprovalDecision, action: String, note: String? = nil) -> String {
        "@\(agent) \(decision.word): \(action)\(note.map { " — \($0)" } ?? "")"
    }

    /// The NIP-10 e-tags for the signed approval reply. Follows the buzz-sdk
    /// `thread_tags` shape: a nested reply names the root with a `root` marker
    /// and the parent (the request event) with a `reply` marker. Two `reply`
    /// markers would collapse (buzz-core nip10 `ThreadMarkers::resolve` keeps
    /// the last one and treats a rootless reply as its own root), filing the
    /// approval under the request event instead of the thread. When the request
    /// IS the root it stays a direct reply. (Review fix, 2026-11-18.)
    static func replyTags(channelId: String, agent: String, rootId: String, requestId: String) -> [[String]] {
        var tags: [[String]] = [["h", channelId], ["p", agent]]
        if requestId == rootId {
            tags.append(["e", rootId, "", "reply"])
        } else {
            tags.append(["e", rootId, "", "root"])
            tags.append(["e", requestId, "", "reply"])
        }
        return tags
    }
}

/// Multiple-choice questions parsed by hive-api on `ThreadEvent.choices`.
/// The client keeps selection state and builds the signed reply text.
enum QuickReply {
    static func questions(for event: ThreadEvent) -> [ChoiceQuestion] {
        event.choices?.questions ?? []
    }

    static func offered(for event: ThreadEvent) -> Bool {
        !questions(for: event).isEmpty
    }

    static func answered(_ event: ThreadEvent) -> Bool {
        event.choices?.answered == true
    }

    /// One tap answers the message: a single pick-one question.
    static func answersOnTap(_ questions: [ChoiceQuestion]) -> Bool {
        questions.count == 1 && !questions[0].multiple
    }

    /// Every pick-one question has its one answer and something was picked.
    static func complete(_ questions: [ChoiceQuestion], picks: [[String]]) -> Bool {
        !questions.isEmpty && picks.contains { !$0.isEmpty }
            && questions.indices.allSatisfy { questions[$0].multiple || (picks.indices.contains($0) && picks[$0].count == 1) }
    }

    private static func answer(_ question: ChoiceQuestion, _ picked: [String]?) -> String {
        let chosen = question.options.filter { picked?.contains($0) == true }
        return chosen.isEmpty ? "None" : chosen.joined(separator: ", ")
    }

    /// A short summary for the Sending… toast and the Retry button.
    static func summary(_ questions: [ChoiceQuestion], picks: [[String]]) -> String {
        questions.count == 1 ? answer(questions[0], picks.first) : "your answers"
    }

    /// `@Agent Yes`, `@Agent iPhone, Mac`, or for several questions one numbered
    /// line each: `1. Which platforms? → iPhone, Mac`.
    static func message(to author: String, questions: [ChoiceQuestion], picks: [[String]]) -> String {
        if questions.count == 1 { return "@\(author) \(answer(questions[0], picks.first))" }
        let lines = questions.enumerated().map { index, question in
            "\(index + 1). \(question.prompt ?? "Question \(index + 1)") → \(answer(question, picks.indices.contains(index) ? picks[index] : nil))"
        }
        return "@\(author)\n" + lines.joined(separator: "\n")
    }

    /// Flip one option: pick-one replaces, all-that-apply toggles.
    static func toggle(_ question: ChoiceQuestion, picked: [String], option: String) -> [String] {
        if !question.multiple { return picked.contains(option) ? [] : [option] }
        return picked.contains(option) ? picked.filter { $0 != option } : picked + [option]
    }
}
