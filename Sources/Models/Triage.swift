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

    /// A status added by a newer server reads as in flight: the thread stays in
    /// the open list without alerting, instead of the whole inbox failing to load.
    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .inFlight
    }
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
    /// An agent's question or review still waits on the owner, so settling is not
    /// offered (and the server refuses it).
    let blocked: Bool?

    /// A settle suggestion the owner can act on now.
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

/// State of an agent progress card parsed by hive-api.
enum ProgressState: String, Decodable, Equatable, Hashable {
    case inProgress, question, review, done

    /// A state added by a newer server reads as in progress: not asking, not done.
    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .inProgress
    }

    var label: String {
        switch self {
        case .inProgress: return "In progress"
        case .question: return "Needs you"
        case .review: return "Review"
        case .done: return "Done"
        }
    }
}

/// Owner's recorded approval decision parsed by hive-api.
enum ApprovalDecision: String, Decodable, Equatable, Hashable {
    case approved, denied

    var word: String { self == .approved ? "Approved" : "Denied" }
}

/// Multiple-choice question parsed by hive-api from a `Choices:` line.
struct ChoiceQuestion: Decodable, Equatable, Hashable {
    let prompt: String?
    let options: [String]
    let multiple: Bool
}

/// Parsed `Choices:` metadata attached to a thread message by hive-api.
struct ParsedChoices: Decodable, Equatable, Hashable {
    let questions: [ChoiceQuestion]
    let answered: Bool
}

/// Parsed routine schedule attached to an approval card by hive-api.
struct ParsedRoutineSchedule: Decodable, Equatable, Hashable {
    let `repeat`: String
    let hour: Int
    let minute: Int
    let days: [Int]
    let everyHours: Int
    let timeZone: String
}

/// Parsed routine creation proposal attached to an approval card by hive-api.
struct ParsedRoutineProposal: Decodable, Equatable, Hashable {
    let name: String
    let schedule: ParsedRoutineSchedule
    let agentPubkey: String
    let task: String
    let routineId: String?
    let problem: String?
    let created: Bool
}

/// Parsed `Approve:` metadata attached to a progress card by hive-api.
struct ParsedApproval: Decodable, Equatable, Hashable {
    let action: String
    let decision: ApprovalDecision?
    let superseded: Bool
    let routine: ParsedRoutineProposal?
}

/// Grouped agent replies parsed by hive-api.
struct ParsedProgressCard: Decodable, Equatable, Hashable {
    let agent: String
    let replyIds: [String]
    let state: ProgressState
    let approval: ParsedApproval?
}

extension ParsedProgressCard {
    private enum CodingKeys: String, CodingKey { case agent, replyIds, state, approval }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = try container.decode(String.self, forKey: .agent)
        replyIds = try container.decode([String].self, forKey: .replyIds)
        state = try container.decode(ProgressState.self, forKey: .state)
        // An approval this version cannot read (say, a new decision) must never
        // offer Approve or Deny. The card still shows the agent's message.
        approval = try? container.decodeIfPresent(ParsedApproval.self, forKey: .approval)
    }
}

/// One visual thread item returned by hive-api (`ThreadRead.items`).
enum ParsedThreadItem: Decodable, Equatable, Hashable {
    case message(eventId: String)
    case card(ParsedProgressCard)
    /// A kind added by a newer server; see `ProgressCards.items(from:)`.
    case unknown

    private enum CodingKeys: String, CodingKey { case kind, eventId, card }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "message": self = .message(eventId: try container.decode(String.self, forKey: .eventId))
        case "card": self = .card(try container.decode(ParsedProgressCard.self, forKey: .card))
        default: self = .unknown
        }
    }
}

/// `GET /api/triage/thread?root=` (hive-api `ThreadRead`).
struct ThreadRead: Decodable {
    let ownerPubkey: String?
    let events: [ThreadEvent]
    let total: Int?
    let truncated: Bool?
    /// The server centered this page on a search hit older than the newest 200.
    let anchored: Bool?
    /// Events grouped into messages and progress cards by hive-api.
    let items: [ParsedThreadItem]?

    init(ownerPubkey: String? = nil, events: [ThreadEvent], total: Int? = nil,
         truncated: Bool? = nil, anchored: Bool? = nil, items: [ParsedThreadItem]? = nil) {
        self.ownerPubkey = ownerPubkey
        self.events = events
        self.total = total
        self.truncated = truncated
        self.anchored = anchored
        self.items = items
    }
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
    /// The most recent thread is usually the one wanted, so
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

    /// Concise VoiceOver announcement when a search finishes or fails.
    static func statusAnnouncement(displayedCount: Int, error: String?) -> String {
        if let error, !error.isEmpty { return error }
        switch displayedCount {
        case 0: return "No matches."
        case 1: return "1 match."
        default: return "\(displayedCount) matches."
        }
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
    /// Parsed `Choices:` questions from hive-api, when present.
    let choices: ParsedChoices?

    init(id: String, pubkey: String?, replyTo: String?, label: String, createdAt: String,
         content: String, mentionsOwner: Bool, images: [String]?, choices: ParsedChoices? = nil) {
        self.id = id
        self.pubkey = pubkey
        self.replyTo = replyTo
        self.label = label
        self.createdAt = createdAt
        self.content = content
        self.mentionsOwner = mentionsOwner
        self.images = images
        self.choices = choices
    }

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

    /// Lists sort by these dates on every redraw, so typing and scrolling wait on this.
    /// The formatters take about 0.1 ms each time; read the usual shape directly.
    static func parse(_ text: String) -> Date? {
        fast(text) ?? withFraction.date(from: text) ?? plain.date(from: text)
    }

    /// `2026-12-30T10:11:18+00:00`, with an optional fraction, and `Z` or `±HH:MM`.
    /// Nil for anything else, which the formatters then judge.
    static func fast(_ text: String) -> Date? {
        var text = text
        return text.withUTF8 { bytes -> Date? in
            func number(_ start: Int, _ length: Int) -> Int? {
                guard start + length <= bytes.count else { return nil }
                var value = 0
                for index in start..<start + length {
                    guard (48...57).contains(bytes[index]) else { return nil }
                    value = value * 10 + Int(bytes[index] - 48)
                }
                return value
            }
            func has(_ character: Unicode.Scalar, at index: Int) -> Bool {
                index < bytes.count && bytes[index] == UInt8(ascii: character)
            }
            guard has("-", at: 4), has("-", at: 7), has("T", at: 10), has(":", at: 13), has(":", at: 16),
                  let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
                  let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
                  year >= 1970, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            guard (1...lengths[month - 1]).contains(day) else { return nil }

            // Whole milliseconds, like the formatter.
            var index = 19, milliseconds = 0
            if has(".", at: index) {
                index += 1
                let start = index
                while index < bytes.count, (48...57).contains(bytes[index]) {
                    if index - start < 3 { milliseconds = milliseconds * 10 + Int(bytes[index] - 48) }
                    index += 1
                }
                guard index - start >= 3 else { return nil }
            }

            var offset = 0
            if has("Z", at: index) {
                index += 1
            } else {
                guard has("+", at: index) || has("-", at: index), has(":", at: index + 3),
                      let hours = number(index + 1, 2), let minutes = number(index + 4, 2),
                      hours < 24, minutes < 60 else { return nil }
                offset = (hours * 60 + minutes) * (has("-", at: index) ? -60 : 60)
                index += 6
            }
            guard index == bytes.count else { return nil }

            let before = year - 1
            let leapDays = before / 4 - before / 100 + before / 400 - 477 // 477 leap days before 1970
            let days = (year - 1970) * 365 + leapDays + lengths[..<(month - 1)].reduce(0, +) + day - 1
            let seconds = days * 86_400 + hour * 3600 + minute * 60 + second - offset
            return Date(timeIntervalSince1970: Double(seconds) + Double(milliseconds) / 1000)
        }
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
