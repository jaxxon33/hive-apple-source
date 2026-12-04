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

enum QuickReply: String, CaseIterable {
    case yes = "Yes"
    case no = "No"

    static func offered(for content: String) -> Bool {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines).components(separatedBy: .newlines)
        return lines.count >= 2
            && lines[lines.count - 2] == "Choices: Yes / No"
            && ["Status: question", "Status: review"].contains(lines[lines.count - 1])
            && ApprovalCards.action(content) == nil
    }

    func message(to author: String) -> String {
        "@\(author) \(rawValue)"
    }

    static func answered(_ question: ThreadEvent, in events: [ThreadEvent], owner: String) -> Bool {
        let mention = "@\(question.label) "
        return events.contains { event in
            guard event.pubkey == owner, event.replyTo == question.id else { return false }
            var content = event.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if content.lowercased().hasPrefix(mention.lowercased()) {
                content = String(content.dropFirst(mention.count))
            }
            return content.range(of: #"^(yes|no)(?:[\s.,!?]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}
