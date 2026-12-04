import Foundation

// Shared by the iPhone app and the Hive2Watch app. Foundation only: this file is
// also compiled into the tvOS and macOS targets because they take all of Sources.
//
// The iPhone is the only network path to hive-api (tailnet). The Watch only
// talks to the iPhone, and only with sendMessage while the phone is reachable.

/// A compact Needs-you snapshot, pushed to the Watch with applicationContext.
struct WatchSnapshot: Codable, Equatable {
    var fetchedAt: Date
    var items: [WatchItem]

    static let maxItems = 20
    static let maxTextLength = 400

    /// Needs-you threads in Next order (asks, other needs, done reports),
    /// keeping triage order within each rank.
    static func make(threads: [TriageThread], fetchedAt: Date) -> WatchSnapshot {
        func rank(_ t: TriageThread) -> Int { t.isAsk ? 0 : (t.reportKind == "done" ? 2 : 1) }
        let needs = threads.enumerated().filter { $0.element.status == .needsYou }
        let ordered = needs.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        return WatchSnapshot(fetchedAt: fetchedAt, items: ordered.prefix(maxItems).map(WatchItem.init))
    }

    func encoded() throws -> Data { try WatchCoding.encoder.encode(self) }
    static func decode(_ data: Data) throws -> WatchSnapshot { try WatchCoding.decoder.decode(WatchSnapshot.self, from: data) }
}

struct WatchItem: Codable, Equatable, Identifiable {
    var rootId: String
    var channel: String
    var title: String
    var who: String
    var reportKind: String?
    var status: String
    /// Server timestamps, kept verbatim so they can be echoed back as the item's version.
    var waitingSince: String?
    var lastAt: String
    var lastId: String
    var text: String

    var id: String { rootId }
    var isAsk: Bool { reportKind == "question" || reportKind == "review" }

    init(rootId: String, channel: String, title: String, who: String, reportKind: String?, status: String,
         waitingSince: String?, lastAt: String, lastId: String, text: String) {
        self.rootId = rootId; self.channel = channel; self.title = title; self.who = who
        self.reportKind = reportKind; self.status = status; self.waitingSince = waitingSince
        self.lastAt = lastAt; self.lastId = lastId; self.text = text
    }

    init(_ thread: TriageThread) {
        self.init(rootId: thread.rootId, channel: thread.channelTitle, title: thread.displayTitle,
                  who: thread.lastLabel, reportKind: thread.reportKind, status: thread.status.rawValue,
                  waitingSince: thread.waiting?.since, lastAt: thread.lastAt, lastId: thread.lastId,
                  text: String(thread.lastSnippet.prefix(WatchSnapshot.maxTextLength)))
    }
}

enum WatchCoding {
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }
    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }
}

// MARK: - Messages

/// Keys of the WatchConnectivity dictionaries. Bodies are JSON in `body`.
enum WatchWire {
    static let snapshotKey = "snapshot"
    static let opKey = "op"
    static let bodyKey = "body"
    static let okKey = "ok"

    enum Op: String { case triage, probe, refresh, message }

    static func message<T: Encodable>(_ op: Op, _ body: T) throws -> [String: Any] {
        [opKey: op.rawValue, bodyKey: try WatchCoding.encoder.encode(body)]
    }
    static func message(_ op: Op) -> [String: Any] { [opKey: op.rawValue] }

    static func reply<T: Encodable>(_ body: T) -> [String: Any] {
        guard let data = try? WatchCoding.encoder.encode(body) else { return [okKey: false] }
        return [okKey: true, bodyKey: data]
    }

    static func decodeBody<T: Decodable>(_ type: T.Type, from message: [String: Any]) throws -> T {
        guard let data = message[bodyKey] as? Data else { throw WatchLinkError.badReply }
        return try WatchCoding.decoder.decode(T.self, from: data)
    }
}

enum WatchTriageAction: String, Codable { case settle, snooze }

struct WatchTriageRequest: Codable, Equatable {
    var requestId: String
    var rootId: String
    var action: WatchTriageAction
    /// SnoozePreset raw value ("1h", "tomorrow", "monday"); nil for settle. Old "pool" is refused.
    var preset: String?
    /// The item's version as the Watch saw it. The phone refuses if the server moved on.
    var lastAt: String
    var lastId: String
    var sentAt: Date

    /// A request older than this is not executed: the user acted on stale intent.
    static let maxAge: TimeInterval = 60

    func isExpired(now: Date = Date()) -> Bool { now.timeIntervalSince(sentAt) > Self.maxAge }
}

struct WatchTriageReply: Codable, Equatable {
    enum Outcome: String, Codable {
        /// The server confirmed the change; the row may move.
        case confirmed
        /// The thread changed or is gone; nothing was done. Fresh snapshot attached.
        case stale
        /// A write may or may not have landed. Ask the user for a fresh action.
        case uncertain
        /// Definitively refused or never sent (not paired, scope, phone offline).
        case failed
        /// Another action on this thread is still running.
        case busy
        /// The request was too old to act on.
        case expired
    }
    var requestId: String
    var outcome: Outcome
    var message: String
    /// Server `snoozeUntil` after a confirmed snooze (nil for settle).
    var snoozeUntil: String?
    var snapshot: WatchSnapshot?
}

// MARK: - Full message text

/// The snapshot carries only the server's short preview of each post. The reader asks
/// the phone for the whole latest message when it opens.
struct WatchMessageRequest: Codable, Equatable {
    var rootId: String
    var lastId: String
}

struct WatchMessageReply: Codable, Equatable {
    var text: String
}

enum WatchFullText {
    /// Caps the reply well under the WatchConnectivity message size limit.
    static let maxLength = 6000

    /// The message the item points at, or nil when the thread page doesn't include it.
    static func pick(_ events: [ThreadEvent], lastId: String) -> String? {
        guard let event = events.first(where: { $0.id == lastId }) else { return nil }
        let text = event.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text.count > maxLength ? String(text.prefix(maxLength)) + "…" : text
    }
}

// MARK: - Phone test (locked-phone probe)

struct ProbeStep: Codable, Equatable, Identifiable {
    var name: String
    /// nil = informational.
    var ok: Bool?
    var detail: String
    var at: Date
    var id: String { name }
}

struct PhoneProbeReport: Codable, Equatable {
    var probeId: String
    var receivedAt: Date
    var finishedAt: Date
    var steps: [ProbeStep]
}

// MARK: - Snooze presets

enum WatchPreset {
    /// The only presets the Watch offers, in display order.
    static let all: [SnoozePreset] = [.hour, .tomorrow, .monday]

    static func label(_ preset: SnoozePreset) -> String {
        switch preset {
        case .hour: return "1 hour"
        case .tomorrow: return "Tomorrow"
        case .monday: return "Monday"
        }
    }

    /// Local preview of when a preset wakes the thread.
    /// The server's own `snoozeUntil` is the truth once the action is confirmed.
    /// Mirrors hive-api `snooze_until` (src/triage/snooze.rs): 9 am Melbourne; Monday is the next Monday
    /// strictly after today, so on a Monday it means a week out.
    static func resolve(_ preset: SnoozePreset, now: Date = Date(), calendar: Calendar = melbourne) -> Date? {
        switch preset {
        case .hour:
            return now.addingTimeInterval(3600)
        case .tomorrow, .monday:
            let today = calendar.startOfDay(for: now)
            let weekday = calendar.component(.weekday, from: today) // 1 = Sunday ... 2 = Monday
            let days = preset == .tomorrow ? 1 : { let d = (9 - weekday) % 7; return d == 0 ? 7 : d }()
            guard let day = calendar.date(byAdding: .day, value: days, to: today) else { return nil }
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
        }
    }

    /// The server resolves presets in Melbourne time.
    static let melbourne: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Melbourne") ?? .current
        return c
    }()

    /// "Until Fri 9:00 am", or "No timed wake" when there is no date.
    static func readback(_ date: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "No timed wake" }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = locale
        f.setLocalizedDateFormatFromTemplate("EEE jmm")
        return "Until " + f.string(from: date)
    }

    /// Read back the server's `snoozeUntil` (ISO 8601).
    static func readback(serverValue: String?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        readback(serverValue.flatMap(Dates.parse), calendar: calendar, locale: locale)
    }
}

// MARK: - Data age

enum WatchAge {
    /// "updated 2 min ago".
    static func label(_ fetchedAt: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(fetchedAt)))
        if seconds < 45 { return "updated just now" }
        let minutes = (seconds + 30) / 60
        if minutes < 60 { return "updated \(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "updated \(hours) h ago" }
        return "updated \(hours / 24) d ago"
    }

    /// Older than this reads as stale.
    static let staleAfter: TimeInterval = 10 * 60
    static func isStale(_ fetchedAt: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(fetchedAt) > staleAfter }
}

// MARK: - Watch-side link (no replay)

enum WatchLinkError: Error, Equatable {
    case notActivated
    case unreachable
    case timedOut
    case failed(String)
    case badReply

    var message: String {
        switch self {
        case .notActivated: return "Phone link not ready"
        case .unreachable: return "Phone not reachable. Try again when it is nearby."
        case .timedOut: return "No answer from the phone"
        case .failed(let text): return text
        case .badReply: return "Unreadable reply from the phone"
        }
    }
}

/// The slice of WCSession the Watch uses. There is deliberately no transferUserInfo:
/// a triage action must never be queued and replayed later.
protocol WatchSessionLike: AnyObject {
    var isActivated: Bool { get }
    var isReachable: Bool { get }
    func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((Error) -> Void)?)
}

enum WatchSendPolicy {
    enum Decision: Equatable { case send, refuse(WatchLinkError) }

    /// Live messages only: when the phone is not reachable nothing is sent or queued.
    static func decide(activated: Bool, reachable: Bool) -> Decision {
        guard activated else { return .refuse(.notActivated) }
        guard reachable else { return .refuse(.unreachable) }
        return .send
    }
}

final class WatchLink {
    private let session: WatchSessionLike
    init(session: WatchSessionLike) { self.session = session }

    var isReachable: Bool { session.isReachable }

    /// One live message and its reply, or a thrown error within `timeout`. Never queued.
    func send(_ message: [String: Any], timeout: TimeInterval = 20) async throws -> [String: Any] {
        if case .refuse(let error) = WatchSendPolicy.decide(activated: session.isActivated, reachable: session.isReachable) {
            throw error
        }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            session.sendMessage(message, replyHandler: { once.resume(.success($0)) },
                                errorHandler: { once.resume(.failure(WatchLinkError.failed($0.localizedDescription))) })
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(.failure(WatchLinkError.timedOut)) }
        }
    }

    func triage(_ request: WatchTriageRequest) async throws -> WatchTriageReply {
        let reply = try await send(WatchWire.message(.triage, request))
        return try WatchWire.decodeBody(WatchTriageReply.self, from: reply)
    }

    func probe(timeout: TimeInterval = 30) async throws -> PhoneProbeReport {
        let reply = try await send(WatchWire.message(.probe), timeout: timeout)
        return try WatchWire.decodeBody(PhoneProbeReport.self, from: reply)
    }

    func refresh() async throws -> WatchSnapshot {
        let reply = try await send(WatchWire.message(.refresh))
        return try WatchWire.decodeBody(WatchSnapshot.self, from: reply)
    }

    func message(_ request: WatchMessageRequest) async throws -> WatchMessageReply {
        let reply = try await send(WatchWire.message(.message, request))
        return try WatchWire.decodeBody(WatchMessageReply.self, from: reply)
    }
}

/// Resumes a continuation exactly once, whichever of reply, error or timeout comes first.
private final class Once<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
    func resume(_ result: Result<T, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
