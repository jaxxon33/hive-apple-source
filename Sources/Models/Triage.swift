import Foundation
import CryptoKit

/// Subset of buzz-ui's `TriagePayload` (lib/buzz/triage.ts) that the TV uses.
struct TriagePayload: Codable {
    let revision: Int
    let generatedAt: String
    let needsYou: Int
    let counts: TriageCounts
    let threads: [TriageThread]
    let channels: [TriageChannel]
}

struct TriageCounts: Codable {
    let decisions: Int
    let done: Int
    let unclassified: Int
    let waiting: Int
    let seedsDue: Int
    let suggestedSettles: Int?
}

enum TriageStatus: String, Codable {
    case needsYou = "needs_you"
    case inFlight = "in_flight"
    case snoozed
    case settled
}

struct StatusCounts: Codable {
    let needs_you: Int
    let in_flight: Int
    let snoozed: Int
    let settled: Int
}

struct TriageChannel: Codable, Identifiable, Hashable {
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

struct Waiting: Codable {
    let since: String
    let due: String
    let overdue: Bool
    let source: String
}

struct Proposal: Codable {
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

struct TriageThread: Codable, Identifiable, Hashable {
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

/// A single disposable inbox saved for the active installation and pairing.
struct InboxSnapshot {
    struct Entry: Codable {
        let savedAt: Date
        let payload: TriagePayload
    }

    let file: URL
    private static let maximumAge: TimeInterval = 7 * 24 * 60 * 60

    static func isFresh(_ savedAt: Date, now: Date = .now) -> Bool {
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age <= maximumAge
    }

    static var appCache: Self? {
        guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let bundle = Bundle.main.bundleIdentifier else { return nil }
        return Self(file: directory.appendingPathComponent(bundle, isDirectory: true)
            .appendingPathComponent("inbox.snapshot"))
    }

    static func key(server: URL, installation: String?, owner: String, token: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(token.utf8)),
            salt: Data(server.absoluteString.utf8),
            info: Data("Hive inbox v1:\(installation ?? ""):\(owner)".utf8),
            outputByteCount: 32
        )
    }

    func load(using key: SymmetricKey, now: Date = .now) -> Entry? {
        guard let bytes = try? Data(contentsOf: file) else { return nil }
        do {
            let data = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key)
            let entry = try JSONDecoder().decode(Entry.self, from: data)
            if Self.isFresh(entry.savedAt, now: now) { return entry }
        } catch {
            // A snapshot from another pairing or a damaged file can be rebuilt.
        }
        remove()
        return nil
    }

    func save(_ payload: TriagePayload, using key: SymmetricKey, now: Date = .now) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let bytes = try JSONEncoder().encode(Entry(savedAt: now, payload: payload))
        guard let sealed = try AES.GCM.seal(bytes, using: key).combined else { return }
        try sealed.write(to: file, options: .atomic)
    }

    func remove() { try? FileManager.default.removeItem(at: file) }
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


/// Where a deck's queue is drawn from. Home is every project; a project deck is one channel.
enum DeckScope: Equatable {
    case home
    case project(String)

    func contains(_ thread: TriageThread) -> Bool {
        switch self {
        case .home: return true
        case .project(let id): return thread.channelId == id
        }
    }
}

enum DeckEnd: Equatable {
    case allClear
    case pending(Int)

    var label: String {
        switch self {
        case .allClear: return "All clear"
        case .pending(let count): return "End of review, \(count) left pending"
        }
    }
}

enum DeckPlace: Equatable {
    case card(String)
    case end(DeckEnd)
}

/// One pass of needs-you threads in the same order as `NextThread.pick`.
/// Built once when the deck opens. Do not step with `pick`: it wraps.
struct DeckQueue: Equatable {
    var rootIds: [String]
    var index: Int

    static func build(_ threads: [TriageThread], scope: DeckScope) -> DeckQueue {
        func rank(_ t: TriageThread) -> Int { t.isAsk ? 0 : (t.reportKind == "done" ? 2 : 1) }
        let rootIds = threads.enumerated().filter { item in
            item.element.status == .needsYou && scope.contains(item.element)
        }.sorted { lhs, rhs in
            (rank(lhs.element), lhs.offset) < (rank(rhs.element), rhs.offset)
        }.map(\.element.rootId)
        return DeckQueue(rootIds: rootIds, index: 0)
    }

    func resolved(in threads: [TriageThread], scope: DeckScope) -> DeckQueue {
        var index = self.index
        while index < rootIds.count {
            let id = rootIds[index]
            if let thread = threads.first(where: { $0.rootId == id }), thread.status == .needsYou, scope.contains(thread) {
                break
            }
            index += 1
        }
        return index == self.index ? self : DeckQueue(rootIds: rootIds, index: index)
    }

    /// Drop `rootId` when it is still the card on screen. A card that has already
    /// left needs-you is not followed by an extra skip.
    func dropping(_ rootId: String, in threads: [TriageThread], scope: DeckScope) -> DeckQueue {
        let resolved = resolved(in: threads, scope: scope)
        guard resolved.index < resolved.rootIds.count, resolved.rootIds[resolved.index] == rootId else { return resolved }
        return DeckQueue(rootIds: resolved.rootIds, index: resolved.index + 1).resolved(in: threads, scope: scope)
    }

    func place(in threads: [TriageThread], scope: DeckScope) -> DeckPlace {
        let resolved = resolved(in: threads, scope: scope)
        if resolved.index < resolved.rootIds.count { return .card(resolved.rootIds[resolved.index]) }
        let count = threads.filter { $0.status == .needsYou && scope.contains($0) }.count
        return .end(count == 0 ? .allClear : .pending(count))
    }
}
