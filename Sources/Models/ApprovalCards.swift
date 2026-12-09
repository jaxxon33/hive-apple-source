import Foundation

/// Paul (2026-11-17, approval cards plan): a review card whose latest reply ends
/// with an `Approve:` line gets Approve/Deny buttons. A tap posts Paul's signed
/// reply tied to that exact request with an extra `e` tag (see ChatToolPublisher
/// usage in HiveViews.swift). Decisions are read back from the thread so every
/// device agrees. A decision must be from the configured owner and reply to
/// the exact request. Mirrors hive-linux src/lib/approvals.ts.
enum ApprovalDecision: String {
    case approved, denied

    var word: String { self == .approved ? "Approved" : "Denied" }
}

enum ApprovalCards {
    /// The action from the last `Approve:` line of a reply, or nil when it has none.
    static func action(_ content: String) -> String? {
        let lines = content.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "_", with: "") }
            .filter { !$0.isEmpty }
        for line in lines.reversed() {
            guard let range = line.range(of: #"^approve:\s*"#, options: [.regularExpression, .caseInsensitive]) else { continue }
            let body = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { return body }
        }
        return nil
    }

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

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ").joined(separator: " ")
            .lowercased()
    }

    private static func decision(in content: String, action: String) -> ApprovalDecision? {
        var body = normalized(content)
        if let mention = body.range(of: #"^@.+? (?=approved:|denied:)"#, options: .regularExpression) {
            body.removeSubrange(mention)
        }
        let target = normalized(action)
        let choices: [(String, ApprovalDecision)] = [("approved:", .approved), ("denied:", .denied)]
        for (prefix, decision) in choices {
            guard body.hasPrefix(prefix) else { continue }
            let rest = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if rest == target || rest.hasPrefix("\(target) — ") { return decision }
        }
        return nil
    }

    /// Paul's signed decision for this card's request, read from the thread. Only
    /// owner messages at or after the request count; anything else is no.
    static func decision(_ events: [ThreadEvent], card: ProgressCard, ownerPubkey: String?) -> ApprovalDecision? {
        guard let ownerPubkey, !ownerPubkey.isEmpty, card.latest.pubkey != ownerPubkey,
              let asked = action(card.latest.content),
              let at = events.firstIndex(where: { $0.id == card.latest.id }) else { return nil }
        for event in events[events.index(after: at)...]
            where event.pubkey == ownerPubkey && event.replyTo == card.latest.id {
            if let decision = decision(in: event.content, action: asked) { return decision }
        }
        return nil
    }

    /// The newest request event per agent across the thread's cards.
    static func latestRequestIds(_ items: [ThreadItem]) -> [String: String] {
        var heads: [String: String] = [:]
        for item in items {
            guard case .card(let card) = item, action(card.latest.content) != nil else { continue }
            heads[card.agent] = card.latest.id
        }
        return heads
    }
}

/// Multiple-choice questions (Paul, 2026-12-09). An agent message ending with
/// `Status: question` or `Status: review` offers options for every `Choices:`
/// line: `Choices: A / B` is pick one, `Choices (all that apply): A / B` is pick
/// any. The question is the nearest non-empty line above. Several questions may
/// share one message. `Choices: Yes / No` keeps working as before. Mirrors
/// hive-linux src/lib/quick-replies.ts.
struct ChoiceQuestion: Equatable {
    let prompt: String?
    let options: [String]
    let multiple: Bool
}

enum QuickReply {
    private static let choicesLine = try! NSRegularExpression(
        pattern: #"^[*_]*choices[*_]*(?:\s*\((all that apply)\))?\s*[*_]*:[*_]*\s*(.+)$"#,
        options: [.caseInsensitive])
    private static let maxQuestions = 10
    private static let maxOptions = 12

    private static func choices(_ line: String) -> (multiple: Bool, body: String)? {
        let text = line.trimmingCharacters(in: .whitespaces)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = choicesLine.firstMatch(in: text, range: range),
              let body = Range(match.range(at: 2), in: text) else { return nil }
        return (match.range(at: 1).location != NSNotFound, String(text[body]))
    }

    private static func cleanPrompt(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        for pattern in [#"^#{1,6}\s+"#, #"^(?:[-*+]|\d{1,2}[.)])\s+"#] {
            if let range = text.range(of: pattern, options: .regularExpression) { text.removeSubrange(range) }
        }
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : String(text.prefix(200))
    }

    /// The choice questions an explicit ask offers, in order; empty when none.
    static func questions(_ content: String) -> [ChoiceQuestion] {
        var normalized = content.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        while normalized.hasSuffix("\n") { normalized.removeLast() }
        let lines = normalized.components(separatedBy: "\n").map { line in
            String(line.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
        }
        guard lines.count >= 2, ["Status: question", "Status: review"].contains(lines[lines.count - 1]),
              ApprovalCards.action(content) == nil else { return [] }
        var questions: [ChoiceQuestion] = []
        for index in 0..<(lines.count - 1) {
            guard let line = choices(lines[index]) else { continue }
            var options: [String] = []
            for raw in line.body.components(separatedBy: " / ") {
                let option = raw.trimmingCharacters(in: .whitespaces)
                if !option.isEmpty, !options.contains(where: { $0.lowercased() == option.lowercased() }) {
                    options.append(option)
                }
            }
            guard (2...maxOptions).contains(options.count) else { return [] }
            var prompt: String?
            for above in stride(from: index - 1, through: 0, by: -1) {
                if lines[above].trimmingCharacters(in: .whitespaces).isEmpty { continue }
                if choices(lines[above]) == nil { prompt = cleanPrompt(lines[above]) }
                break
            }
            questions.append(ChoiceQuestion(prompt: prompt, options: options, multiple: line.multiple))
        }
        return questions.count <= maxQuestions ? questions : []
    }

    static func offered(for content: String) -> Bool { !questions(content).isEmpty }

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

    /// The owner already answered: a reply to this exact message that starts with
    /// one of its options (or `None`), or the numbered form the buttons post.
    /// Free text such as "Which build?" leaves the options open.
    static func answered(_ question: ThreadEvent, in events: [ThreadEvent], owner: String) -> Bool {
        let options = questions(question.content).flatMap(\.options) + ["None"]
        let pattern = "^(?:" + options.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + #")(?:[\s.,!?]|$)"#
        let mention = "@\(question.label)"
        return events.contains { event in
            guard event.pubkey == owner, event.replyTo == question.id else { return false }
            var content = event.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if content.lowercased().hasPrefix(mention.lowercased()) {
                content = String(content.dropFirst(mention.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return content.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
                || content.range(of: #"^1\. .+ → "#, options: .regularExpression) != nil
        }
    }
}
