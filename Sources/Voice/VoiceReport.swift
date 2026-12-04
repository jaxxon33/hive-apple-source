import Foundation

// Foundation only: tvOS and macOS compile all of Sources, and the voice state
// machine and its tests must not depend on UIKit, AVFoundation or Speech.

/// One Needs-you thread as it is spoken: who, what they ask, the decision itself and
/// how long it has waited. Built on the client from existing triage fields; there is
/// no spoken-summary endpoint.
struct VoiceItem: Equatable {
    enum Kind: String, Equatable {
        case question, review, done, update
    }

    /// One source for spoken urgency (and, later, the complication tint): it comes from
    /// status, reportKind and waiting, never from anything the server does not already send.
    enum Urgency: Int, Comparable, Equatable {
        case done, update, ask, overdue
        static func < (a: Urgency, b: Urgency) -> Bool { a.rawValue < b.rawValue }
    }

    let rootId: String
    let channelId: String
    /// The version the user heard. Settle and Snooze are refused if the server moved on.
    let lastId: String
    let lastAt: String
    let who: String
    /// Already fit to be spoken: "ui design", or "a direct message".
    let place: String
    let kind: Kind
    /// The decision or question, short and plain.
    let ask: String
    /// Spoken waiting time ("2 hours"), from when it started waiting on the user.
    let waited: String
    let urgency: Urgency
    /// Fallback used when a snippet has no words, and read back by Siri confirmations.
    let title: String
}

enum VoiceReport {
    /// Needs-you threads in Next order: asks, other needs, then done reports, keeping
    /// triage order within each. Same order as `NextThread` and `WatchSnapshot.make`.
    static func items(from threads: [TriageThread], now: Date = Date()) -> [VoiceItem] {
        func rank(_ t: TriageThread) -> Int { t.isAsk ? 0 : (t.reportKind == "done" ? 2 : 1) }
        let needs = threads.enumerated().filter { $0.element.status == .needsYou }
        let ordered = needs.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
        return ordered.map { item($0.element, now: now) }
    }

    static func item(_ thread: TriageThread, now: Date = Date()) -> VoiceItem {
        let kind: VoiceItem.Kind
        switch thread.reportKind {
        case "question": kind = .question
        case "review": kind = .review
        case "done": kind = .done
        default: kind = .update
        }
        let since = thread.waiting?.since ?? thread.lastAt
        let urgency: VoiceItem.Urgency
        if thread.waiting?.overdue == true { urgency = .overdue }
        else if thread.isAsk { urgency = .ask }
        else if kind == .done { urgency = .done }
        else { urgency = .update }
        let title = VoiceText.clean(thread.displayTitle)
        let ask = VoiceText.decision(thread.lastSnippet, fallback: title)
        let who = VoiceText.clean(thread.lastLabel)
        return VoiceItem(rootId: thread.rootId, channelId: thread.channelId, lastId: thread.lastId, lastAt: thread.lastAt,
                         who: who.isEmpty ? "Someone" : who,
                         place: thread.channelType == "dm" ? "a direct message" : VoiceText.name(thread.channelName),
                         kind: kind, ask: ask, waited: duration(since: since, now: now), urgency: urgency, title: title)
    }

    // MARK: Spoken text

    static let nothing = "Nothing needs you right now."

    /// "3 things need you: 2 questions and 1 done report."
    static func overview(_ items: [VoiceItem]) -> String {
        guard !items.isEmpty else { return nothing }
        let parts: [(VoiceItem.Kind, String, String)] = [
            (.question, "question", "questions"), (.review, "review", "reviews"),
            (.update, "update", "updates"), (.done, "done report", "done reports"),
        ]
        let counts = parts.compactMap { part -> String? in
            let n = items.filter { $0.kind == part.0 }.count
            return n == 0 ? nil : "\(n) \(n == 1 ? part.1 : part.2)"
        }
        let lead = items.count == 1 ? "1 thing needs you" : "\(items.count) things need you"
        return "\(lead): \(join(counts))."
    }

    /// The overview and the first few items in one go, for a voice-only answer (App Intents).
    static func fullReport(_ items: [VoiceItem], limit: Int = 5) -> String {
        guard !items.isEmpty else { return nothing }
        var parts = [overview(items)]
        for (offset, item) in items.prefix(limit).enumerated() {
            parts.append(summary(item, position: offset + 1, of: items.count))
        }
        if items.count > limit { parts.append("And \(items.count - limit) more.") }
        return parts.joined(separator: " ")
    }

    /// "Number 2 of 3. Codex in ui asks a question. Should I ship it? Waiting 2 hours."
    static func summary(_ item: VoiceItem, position: Int, of total: Int) -> String {
        var sentences: [String] = []
        if total > 1 { sentences.append("Number \(position) of \(total).") }
        sentences.append(headline(item) + ".")
        if !item.ask.isEmpty { sentences.append(terminated(item.ask)) }
        sentences.append(waiting(item))
        return sentences.joined(separator: " ")
    }

    static func headline(_ item: VoiceItem) -> String {
        let place = item.place == "a direct message" ? "in a direct message" : "in \(item.place)"
        let verb: String
        switch item.kind {
        case .question: verb = "asks you a question"
        case .review: verb = "wants your review"
        case .done: verb = "reports it is done"
        case .update: verb = "posted an update"
        }
        return "\(item.who) \(place) \(verb)"
    }

    static func waiting(_ item: VoiceItem) -> String {
        switch item.urgency {
        case .overdue: return "Overdue. Waiting \(item.waited)."
        case .ask: return "Waiting \(item.waited)."
        case .update, .done: return "Posted \(item.waited) ago."
        }
    }

    /// Spoken length of time since an ISO 8601 timestamp: "less than a minute", "5 minutes", "2 hours", "3 days".
    static func duration(since text: String, now: Date = Date()) -> String {
        guard let date = Dates.parse(text) else { return "a while" }
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "less than a minute" }
        if minutes < 60 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
        let hours = minutes / 60
        if hours < 48 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        return "\(hours / 24) days"
    }

    private static func join(_ parts: [String]) -> String {
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        case 2: return parts[0] + " and " + parts[1]
        default: return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
        }
    }

    private static func terminated(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".?!…".contains(last) ? text : text + "."
    }
}

/// Plain-text helpers that make post text fit to be read aloud.
enum VoiceText {
    static let maxAsk = 160

    /// Markdown, links, code and ids removed; one line.
    static func clean(_ raw: String) -> String {
        var text = raw
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "https?://\\S+", with: "a link", options: .regularExpression)
        text = text.replacingOccurrences(of: "nostr:\\S+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\b[0-9a-fA-F]{12,}\\b", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s*(#{1,6}|>|[-*+]|\\d+\\.)\\s+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[*_`~|]", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "ui-design" reads better as "ui design".
    static func name(_ raw: String) -> String {
        let spaced = raw.map { "-_".contains($0) ? " " : String($0) }.joined()
        let cleaned = clean(spaced)
        return cleaned.isEmpty ? "a project" : cleaned
    }

    /// The question or decision a post puts to the user: its last question, else its
    /// first sentence. A very short question keeps the sentence before it for context.
    static func decision(_ snippet: String, fallback: String = "") -> String {
        let sentences = split(clean(snippet))
        guard !sentences.isEmpty else { return shorten(fallback) }
        if let index = sentences.lastIndex(where: { $0.hasSuffix("?") }) {
            var chosen = sentences[index]
            if chosen.count < 15, index > 0 { chosen = sentences[index - 1] + " " + chosen }
            return shorten(chosen)
        }
        return shorten(sentences[0])
    }

    /// Cut at a word boundary so a long post stays a short spoken line.
    static func shorten(_ text: String, limit: Int = maxAsk) -> String {
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        let cut = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
        return cut.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-")) + "…"
    }

    /// Sentences, each keeping its closing mark. A mark inside a word ("v1.2", "e.g.x") does not split.
    static func split(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (offset, character) in characters.enumerated() {
            current.append(character)
            guard ".?!".contains(character) else { continue }
            let next = offset + 1 < characters.count ? characters[offset + 1] : nil
            if next == nil || next == " " {
                let sentence = current.trimmingCharacters(in: .whitespaces)
                if !sentence.isEmpty { sentences.append(sentence) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }
        return sentences
    }
}
