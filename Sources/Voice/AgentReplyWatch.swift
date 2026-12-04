import Foundation

// Foundation only. After Paul sends a message he dictated, which of the agents'
// posts in that thread is the answer to read aloud (Paul, 2026-11-27: "talk
// directly to agents in Hive using voice").
//
// Rules agreed in #buzz-ui:
// - Only the agents the message went to count, and only posts after his message.
// - Hive speaks the answer once. A post ending in a `Status:` line is an answer.
//   A post without one is an answer once the agent has stopped working on the
//   thread and has been quiet for `settle` seconds; until then it is progress.
// - It plays by itself only when the voice message started the thread (so every
//   reply in it answers Paul), when the post replies to his message, or when it
//   mentions him. Anything else waits for Paul to press Play.

struct AgentReplyWatch: Equatable {
    struct Agent: Equatable {
        let pubkey: String
        let name: String
    }

    struct Reply: Equatable {
        let id: String
        let pubkey: String
        let name: String
        let content: String
        let createdAt: String
    }

    enum Decision: Equatable {
        /// Nothing from the agents yet.
        case waiting
        /// The agent has posted, but is still working: show it, don't speak it.
        case progress(Reply)
        case answer(Reply, autoPlay: Bool)
        /// Every agent has answered, or the watch is too old.
        case finished
    }

    let channelId: String
    let rootId: String
    let sentEventId: String
    let sentAt: Date
    let agents: [Agent]
    /// The thread was started by an earlier voice message, so its replies answer Paul too.
    var voiceThread = false

    /// Quiet time after an agent's last post before a post without a Status line counts as its answer.
    static let settle: TimeInterval = 20
    /// Stop watching after this long.
    static let lifetime: TimeInterval = 30 * 60
    /// Phone and relay clocks differ a little.
    static let clockSkew: TimeInterval = 5

    var startedThread: Bool { rootId == sentEventId || voiceThread }

    /// `events` is the thread, oldest first. `working` holds the pubkeys working on this
    /// thread now. `handled` holds the ids already played or dismissed.
    func decide(events: [ThreadEvent], working: Set<String>, handled: Set<String>, now: Date) -> Decision {
        if now.timeIntervalSince(sentAt) > Self.lifetime { return .finished }
        let after = Self.after(sentEventId, sentAt: sentAt, in: events)
        var pending: [Agent] = []
        var progress: Reply?
        for agent in agents {
            let posts = after.filter { $0.pubkey?.lowercased() == agent.pubkey.lowercased() }
            if posts.contains(where: { handled.contains($0.id) }) { continue }
            pending.append(agent)
            if let answer = posts.first(where: { VoiceText.hasStatusLine($0.content) }) {
                return .answer(reply(answer, agent), autoPlay: autoPlays(answer))
            }
            guard let latest = posts.last else { continue }
            let quiet = Dates.parse(latest.createdAt).map { now.timeIntervalSince($0) >= Self.settle } ?? false
            if quiet && !working.contains(agent.pubkey.lowercased()) {
                return .answer(reply(latest, agent), autoPlay: autoPlays(latest))
            }
            if progress == nil { progress = reply(latest, agent) }
        }
        if pending.isEmpty { return .finished }
        if let progress { return .progress(progress) }
        return .waiting
    }

    private func autoPlays(_ event: ThreadEvent) -> Bool {
        startedThread || event.replyTo == sentEventId || event.mentionsOwner
    }

    private func reply(_ event: ThreadEvent, _ agent: Agent) -> Reply {
        Reply(id: event.id, pubkey: agent.pubkey, name: agent.name, content: event.content, createdAt: event.createdAt)
    }

    /// Posts after the sent message: by thread order when the read includes it, else by time.
    static func after(_ sentId: String, sentAt: Date, in events: [ThreadEvent]) -> [ThreadEvent] {
        if let index = events.firstIndex(where: { $0.id == sentId }) {
            return Array(events[(index + 1)...])
        }
        let since = sentAt.addingTimeInterval(-clockSkew)
        return events.filter { event in Dates.parse(event.createdAt).map { $0 >= since } ?? false }
    }
}

extension VoiceText {
    /// Sentences read before Paul asks for more.
    static let openingSentences = 3
    static let openingLimit = 400

    /// The `Status: done|question|review` footer the shared agent prompt asks for.
    static func hasStatusLine(_ content: String) -> Bool {
        content.range(of: "(?im)^\\s*\\**status:?\\**\\s*:?\\s*(done|question|review)\\b", options: .regularExpression) != nil
    }

    /// The post as speech: opening sentences, then the rest for "More". No Status line,
    /// markdown, code, links or ids.
    static func spoken(_ content: String) -> (opening: String, rest: String) {
        let body = content.replacingOccurrences(of: "(?im)^\\s*\\**status:?\\**\\s*:?\\s*(done|question|review)\\b.*$",
                                                with: "", options: .regularExpression)
        let sentences = split(clean(body))
        var opening: [String] = []
        var used = 0
        for sentence in sentences {
            if opening.count >= openingSentences { break }
            if !opening.isEmpty && used + sentence.count > openingLimit { break }
            opening.append(sentence)
            used += sentence.count + 1
        }
        let rest = sentences.dropFirst(opening.count)
        return (opening.joined(separator: " "), rest.joined(separator: " "))
    }
}

/// Threads started by a voice message, so a voice follow-up in them still plays by itself.
enum VoiceThreads {
    private static let key = "voiceThreadRoots"
    private static let limit = 50

    static func contains(_ rootId: String, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(rootId)
    }

    static func record(_ rootId: String, defaults: UserDefaults = .standard) {
        var roots = (defaults.stringArray(forKey: key) ?? []).filter { $0 != rootId }
        roots.append(rootId)
        defaults.set(Array(roots.suffix(limit)), forKey: key)
    }
}
