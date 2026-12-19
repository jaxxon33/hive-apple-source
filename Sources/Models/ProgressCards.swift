import Foundation

/// A card groups an agent's replies for one task. Grouping and `Status:` parsing
/// live in hive-api (`ThreadRead.items`); the client resolves event IDs and draws it.
struct ProgressCard: Identifiable, Hashable {
    let agent: String
    /// Oldest first; never empty.
    let replies: [ThreadEvent]
    let state: ProgressState
    let approval: ParsedApproval?

    init(agent: String, replies: [ThreadEvent], state: ProgressState, approval: ParsedApproval? = nil) {
        self.agent = agent
        self.replies = replies
        self.state = state
        self.approval = approval
    }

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
    /// Resolve hive-api's parsed `items` against `events`, falling back to flat messages on older
    /// servers, or when a newer one sends a kind of item this version would otherwise drop.
    static func items(from read: ThreadRead?) -> [ThreadItem] {
        guard let read else { return [] }
        guard let parsed = read.items, !parsed.contains(.unknown) else { return read.events.map(ThreadItem.message) }
        let byId = Dictionary(uniqueKeysWithValues: read.events.map { ($0.id, $0) })
        var items: [ThreadItem] = []
        for raw in parsed {
            switch raw {
            case .message(let eventId):
                if let event = byId[eventId] { items.append(.message(event)) }
            case .unknown:
                break
            case .card(let card):
                let replies = card.replyIds.compactMap { byId[$0] }
                if !replies.isEmpty {
                    items.append(.card(ProgressCard(agent: card.agent, replies: replies, state: card.state, approval: card.approval)))
                }
            }
        }
        return items
    }
}
