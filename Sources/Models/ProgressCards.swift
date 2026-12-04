import Foundation

/// A card starts when the owner @mentions an agent and holds that agent's replies
/// up to its next "Status:" line. Anything that doesn't clearly belong to a
/// task stays a normal message.
enum ProgressState: String, Equatable {
    case inProgress, question, review, done

    var label: String {
        switch self {
        case .inProgress: return "In progress"
        case .question: return "Needs you"
        case .review: return "Review"
        case .done: return "Done"
        }
    }
}

struct ProgressCard: Identifiable, Hashable {
    let agent: String
    /// Oldest first; never empty.
    let replies: [ThreadEvent]
    let state: ProgressState

    var latest: ThreadEvent { replies[replies.count - 1] }
    var earlier: [ThreadEvent] { Array(replies.dropLast()) }
    /// The latest reply's id, so search focus and reading progress land on it.
    var id: String { latest.id }
}

enum ThreadItem: Identifiable, Hashable {
    case message(ThreadEvent)
    case card(ProgressCard)

    var id: String {
        switch self {
        case .message(let event): return event.id
        case .card(let card): return card.id
        }
    }

    var eventIDs: [String] {
        switch self {
        case .message(let event): return [event.id]
        case .card(let card): return card.replies.map(\.id)
        }
    }
}

enum ProgressCards {
    /// The state from a reply's last non-empty line, e.g. "Status: done".
    static func status(_ content: String) -> ProgressState? {
        guard let line = content.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { !$0.isEmpty }) else { return nil }
        let plain = line.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "_", with: "").lowercased()
        guard plain.hasPrefix("status:") else { return nil }
        let word = plain.dropFirst("status:".count).trimmingCharacters(in: .whitespaces)
            .prefix { $0.isLetter }
        switch word {
        case "done": return .done
        case "question": return .question
        case "review": return .review
        default: return nil
        }
    }

    static func mentions(_ content: String, _ name: String) -> Bool {
        let pattern = #"(?<![\p{L}\p{N}_])@"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{N}_-])"#
        return content.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Cards sit where their latest reply is, so the newest state reads last.
    static func items(_ events: [ThreadEvent], ownerPubkey: String?) -> [ThreadItem] {
        let agents = Set(events.filter { !$0.isFrom(ownerPubkey) }.map(\.label))
        var open: [String: [ThreadEvent]] = [:]
        var cards: [ProgressCard] = []
        func close(_ agent: String, _ state: ProgressState) {
            if let replies = open.removeValue(forKey: agent), !replies.isEmpty {
                cards.append(ProgressCard(agent: agent, replies: replies, state: state))
            }
        }
        for event in events {
            if event.isFrom(ownerPubkey) {
                // A new ask while a card is open joins the same task.
                for agent in agents where open[agent] == nil && mentions(event.content, agent) { open[agent] = [] }
            } else if open[event.label] != nil {
                open[event.label]?.append(event)
                if let state = status(event.content) { close(event.label, state) }
            }
        }
        for agent in open.keys.sorted() { close(agent, .inProgress) }

        var cardFor: [String: ProgressCard] = [:]
        var grouped: Set<String> = []
        for card in cards {
            cardFor[card.latest.id] = card
            grouped.formUnion(card.replies.map(\.id))
        }
        return events.compactMap { event in
            if let card = cardFor[event.id] { return .card(card) }
            return grouped.contains(event.id) ? nil : .message(event)
        }
    }
}
