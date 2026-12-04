import Foundation

/// Subset of buzz-ui's `TriagePayload` (lib/buzz/triage.ts) that the TV uses.
struct TriagePayload: Decodable {
    let revision: Int
    let generatedAt: String
    let needsYou: Int
    let counts: TriageCounts
    let threads: [TriageThread]
    let channels: [TriageChannel]
}

struct TriageCounts: Decodable {
    let decisions: Int
    let done: Int
    let unclassified: Int
    let waiting: Int
    let seedsDue: Int
    let suggestedSettles: Int?
}

enum TriageStatus: String, Decodable {
    case needsYou = "needs_you"
    case inFlight = "in_flight"
    case snoozed
    case settled
}

struct StatusCounts: Decodable {
    let needs_you: Int
    let in_flight: Int
    let snoozed: Int
    let settled: Int
}

struct TriageChannel: Decodable, Identifiable, Hashable {
    let channelId: String
    let channelName: String
    let channelType: String
    let status: TriageStatus
    let counts: StatusCounts
    let lastAt: String

    var id: String { channelId }
    var title: String { channelType == "dm" ? "@\(channelName)" : "#\(channelName)" }

    static func == (a: TriageChannel, b: TriageChannel) -> Bool { a.channelId == b.channelId }
    func hash(into hasher: inout Hasher) { hasher.combine(channelId) }
}

struct Waiting: Decodable {
    let since: String
    let due: String
    let overdue: Bool
    let source: String
}

struct Proposal: Decodable {
    let id: String
    let verdict: String
    let reason: String
    let stale: Bool
    /// An agent's question or review still waits on Paul, so settling is not
    /// offered (and the server refuses it).
    let blocked: Bool?

    /// A settle suggestion Paul can act on now.
    var offersSettle: Bool { verdict == "settle" && !stale && blocked != true }
}

struct TriageThread: Decodable, Identifiable, Hashable {
    let rootId: String
    let channelId: String
    let channelName: String
    let channelType: String
    let rootAt: String
    let rootSnippet: String
    /// Short title from the Hive server (gx10); absent until it is written.
    let title: String?
    let lastId: String
    let lastAt: String
    let lastLabel: String
    let lastSnippet: String
    let status: TriageStatus
    let reportKind: String?
    let count: Int
    let followUp: String?
    let waiting: Waiting?
    let snoozeUntil: String?
    let proposal: Proposal?

    var id: String { rootId }
    /// The title when the server has one, else the first message.
    var displayTitle: String { title ?? rootSnippet }
    var channelTitle: String { channelType == "dm" ? "@\(channelName)" : "#\(channelName)" }
    var isAsk: Bool { reportKind == "question" || reportKind == "review" }

    static func == (a: TriageThread, b: TriageThread) -> Bool { a.rootId == b.rootId }
    func hash(into hasher: inout Hasher) { hasher.combine(rootId) }
}

/// `GET /api/triage/thread?root=` (lib/buzz/triage-server.ts `ThreadRead`).
struct ThreadRead: Decodable {
    let ownerPubkey: String?
    let events: [ThreadEvent]
    let total: Int?
    let truncated: Bool?
    /// The server centered this page on a search hit older than the newest 200.
    let anchored: Bool?
}

struct SearchHit: Decodable, Identifiable, Hashable {
    let eventId: String
    let rootId: String
    let channelId: String
    let channelName: String
    let label: String
    let createdAt: String
    let snippet: String
    var id: String { eventId }
}

struct SearchResults: Decodable {
    let items: [SearchHit]
}

extension SearchHit {
    /// Paul (2026-11-10): the most recent thread is usually the one he wants, so
    /// app-wide search is one newest-first list with one row per thread (its
    /// newest matching message), not grouped by channel.
    static func newestPerThread(_ hits: [SearchHit]) -> [SearchHit] {
        let ordered = hits.enumerated().sorted { a, b in
            let left = Dates.parse(a.element.createdAt) ?? .distantPast
            let right = Dates.parse(b.element.createdAt) ?? .distantPast
            return left != right ? left > right : a.offset < b.offset
        }.map(\.element)
        var seen = Set<String>()
        return ordered.filter { seen.insert($0.rootId).inserted }
    }
}

struct ThreadEvent: Decodable, Identifiable, Hashable {
    let id: String
    /// Author identity; hive-api always sends it, older fixtures may not.
    let pubkey: String?
    let replyTo: String?
    let label: String
    let createdAt: String
    let content: String
    let mentionsOwner: Bool
    let images: [String]?

    func isFrom(_ author: String?) -> Bool {
        guard let pubkey, let author, !author.isEmpty else { return false }
        return pubkey.caseInsensitiveCompare(author) == .orderedSame
    }
}

enum SnoozePreset: String, CaseIterable, Identifiable {
    case hour = "1h", tomorrow, monday
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hour: return "1 hour"
        case .tomorrow: return "Tomorrow 9am"
        case .monday: return "Monday 9am"
        }
    }
}

enum Dates {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    static func parse(_ text: String) -> Date? {
        withFraction.date(from: text) ?? plain.date(from: text)
    }

    static func relative(_ text: String, now: Date = Date()) -> String {
        guard let date = parse(text) else { return "" }
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        if minutes < 60 * 24 { return "\(minutes / 60)h ago" }
        return "\(minutes / 1440)d ago"
    }

    /// Needs-you threads older than this are backlog (web hive uses 48h too).
    static func isRecent(_ text: String, hours: Double = 48) -> Bool {
        guard let date = parse(text) else { return false }
        return Date().timeIntervalSince(date) < hours * 3600
    }
}

/// Next and Settle order: asks, then other needs, then done reports, keeping triage order within each.
/// From inside a thread only that thread's project counts, and nil means the project is clear (go home).
/// From home (no current thread) the most-needed thread anywhere is picked.
enum NextThread {
    static func pick(_ threads: [TriageThread], after current: TriageThread?) -> TriageThread? {
        let needs = threads.enumerated().filter {
            $0.element.status == .needsYou && (current == nil || $0.element.channelId == current?.channelId)
        }
        func rank(_ t: TriageThread) -> Int { t.isAsk ? 0 : (t.reportKind == "done" ? 2 : 1) }
        let ordered = needs.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        guard let current else { return ordered.first }
        guard let index = ordered.firstIndex(where: { $0.rootId == current.rootId }) else { return ordered.first }
        let next = ordered[(index + 1) % ordered.count]
        return next.rootId == current.rootId ? nil : next
    }
}
