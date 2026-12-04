import Foundation

/// The phone-side network calls the executor needs. The real implementation wraps
/// HiveClient and its device token (never the owner signing key).
protocol WatchTriageBackend {
    func triage() async throws -> TriagePayload
    func settle(_ thread: TriageThread) async throws
    func snooze(_ thread: TriageThread, preset: SnoozePreset) async throws
}

/// A definitive refusal from the server (HTTP 4xx): the write did not happen.
/// Any other error from a write is uncertain: it may have landed.
struct WatchBackendRejection: Error {
    let message: String
}

/// Single-flight per rootId, and dedupe by requestId, for triage requests from the Watch.
final class WatchRequestLedger: @unchecked Sendable {
    enum Admission: Equatable {
        case proceed
        /// Another request for this root is still running.
        case busy
        /// This request id already finished; answer with the same reply and do nothing.
        case replay(WatchTriageReply)
    }

    private let lock = NSLock()
    private var inFlight: [String: String] = [:]      // rootId -> requestId
    private var finished: [String: WatchTriageReply] = [:]
    private var finishedOrder: [String] = []
    private let capacity: Int

    init(capacity: Int = 64) { self.capacity = capacity }

    func admit(_ request: WatchTriageRequest) -> Admission {
        lock.lock(); defer { lock.unlock() }
        if let reply = finished[request.requestId] { return .replay(reply) }
        if inFlight[request.rootId] != nil { return .busy }
        inFlight[request.rootId] = request.requestId
        return .proceed
    }

    func complete(_ request: WatchTriageRequest, reply: WatchTriageReply) {
        lock.lock(); defer { lock.unlock() }
        if inFlight[request.rootId] == request.requestId { inFlight[request.rootId] = nil }
        if finished[request.requestId] == nil { finishedOrder.append(request.requestId) }
        finished[request.requestId] = reply
        while finishedOrder.count > capacity { finished[finishedOrder.removeFirst()] = nil }
    }
}

/// Runs a Watch triage request on the phone and reports what the server confirmed.
final class WatchTriageExecutor: @unchecked Sendable {
    private let backend: WatchTriageBackend
    private let ledger: WatchRequestLedger
    private let now: () -> Date

    init(backend: WatchTriageBackend, ledger: WatchRequestLedger = WatchRequestLedger(), now: @escaping () -> Date = Date.init) {
        self.backend = backend
        self.ledger = ledger
        self.now = now
    }

    func handle(_ request: WatchTriageRequest) async -> WatchTriageReply {
        if request.isExpired(now: now()) { return Self.reply(request, .expired, "That tap is too old. Choose again.") }
        var preset: SnoozePreset?
        if request.action == .snooze {
            guard let raw = request.preset, let known = SnoozePreset(rawValue: raw), WatchPreset.all.contains(known) else {
                return Self.reply(request, .failed, "Unknown snooze choice")
            }
            preset = known
        }

        switch ledger.admit(request) {
        case .replay(let earlier): return earlier
        case .busy: return Self.reply(request, .busy, "Still working on this one")
        case .proceed: break
        }
        let result = await execute(request, preset: preset)
        ledger.complete(request, reply: result)
        return result
    }

    private static func reply(_ request: WatchTriageRequest, _ outcome: WatchTriageReply.Outcome, _ message: String,
                              until: String? = nil, snapshot: WatchSnapshot? = nil) -> WatchTriageReply {
        WatchTriageReply(requestId: request.requestId, outcome: outcome, message: message, snoozeUntil: until, snapshot: snapshot)
    }

    private func snapshot(_ payload: TriagePayload) -> WatchSnapshot {
        WatchSnapshot.make(threads: payload.threads, fetchedAt: now())
    }

    private func execute(_ request: WatchTriageRequest, preset: SnoozePreset?) async -> WatchTriageReply {
        // Read the server's current state first; act only on the version the user saw.
        let before: TriagePayload
        do { before = try await backend.triage() } catch {
            return Self.reply(request, .failed, "Phone can't reach Hive. Nothing changed.")
        }
        guard let thread = before.threads.first(where: { $0.rootId == request.rootId }),
              thread.status == .needsYou, thread.lastAt == request.lastAt, thread.lastId == request.lastId else {
            return Self.reply(request, .stale, "That thread changed. Nothing was done.", snapshot: snapshot(before))
        }
        // The read above can take seconds; the age limit applies to the write itself.
        if request.isExpired(now: now()) {
            return Self.reply(request, .expired, "That tap is too old. Choose again.", snapshot: snapshot(before))
        }

        do {
            switch request.action {
            case .settle: try await backend.settle(thread)
            case .snooze:
                guard let preset else { return Self.reply(request, .failed, "Unknown snooze choice") }
                try await backend.snooze(thread, preset: preset)
            }
        } catch let rejection as WatchBackendRejection {
            return Self.reply(request, .failed, rejection.message, snapshot: snapshot(before))
        } catch {
            // The write may have landed. Refresh and make the user choose again.
            let fresh = try? await backend.triage()
            return Self.reply(request, .uncertain, "Not confirmed. Check the list, then choose again.", snapshot: fresh.map(snapshot))
        }

        // Rows move only on what the server now says, and only when it shows the
        // effect asked for. Another device can change the thread in between.
        guard let after = try? await backend.triage() else {
            return Self.reply(request, .uncertain, "Sent, but not confirmed. Refresh, then check.")
        }
        let fresh = snapshot(after)
        // The phone reads the compact view, which leaves settled threads out.
        let latest = after.threads.first(where: { $0.rootId == request.rootId })
        if latest?.status == .needsYou {
            return Self.reply(request, .uncertain, "The server still lists it. Check, then choose again.", snapshot: fresh)
        }
        switch request.action {
        case .settle:
            // A snooze from elsewhere would make "Settled" false. Any other
            // derived state (gone, settled, newer activity) is the settle landing.
            if let latest, latest.status == .snoozed { return Self.conflict(request, observed: latest, snapshot: fresh) }
            return Self.reply(request, .confirmed, "Settled", snapshot: fresh)
        case .snooze:
            guard let latest else {
                return Self.reply(request, .uncertain, "Now settled, not snoozed. Check the list.", snapshot: fresh)
            }
            guard latest.status == .snoozed else { return Self.conflict(request, observed: latest, snapshot: fresh) }
            // Every Watch preset is timed; a snooze with no deadline is not what was asked.
            guard latest.snoozeUntil != nil else {
                return Self.reply(request, .uncertain, "Snoozed with no wake time. Check the list.", snapshot: fresh)
            }
            return Self.reply(request, .confirmed, "Snoozed", until: latest.snoozeUntil, snapshot: fresh)
        }
    }

    /// The thread ended up somewhere other than where this action puts it.
    /// Say what the server shows; never resend.
    private static func conflict(_ request: WatchTriageRequest, observed: TriageThread, snapshot: WatchSnapshot) -> WatchTriageReply {
        switch observed.status {
        case .snoozed where observed.snoozeUntil == nil:
            return reply(request, .uncertain, "Now snoozed with no wake time, not settled. Check the list.", snapshot: snapshot)
        case .snoozed:
            return reply(request, .uncertain, "Now snoozed, not settled. Check the list.", until: observed.snoozeUntil, snapshot: snapshot)
        case .settled:
            return reply(request, .uncertain, "Now settled, not snoozed. Check the list.", snapshot: snapshot)
        default:
            return reply(request, .uncertain, "It moved, but not as asked. Check the list.", snapshot: snapshot)
        }
    }
}
