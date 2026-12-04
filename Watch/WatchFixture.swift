import Foundation

// UI-test fixture (launch argument -hive-watch-fixture). A stand-in "phone" runs the
// real WatchTriageExecutor against in-memory threads shaped like Tests/serve-fixture.py,
// so the Watch UI can be tested on a simulator with no paired iPhone.

private let fixtureTriage = """
{"revision":1,"generatedAt":"2026-10-14T00:00:00Z","needsYou":2,
 "counts":{"decisions":1,"done":0,"unclassified":0,"waiting":0,"seedsDue":0},
 "channels":[],
 "threads":[
  {"rootId":"root","channelId":"channel-0","channelName":"channel-00","channelType":"channel",
   "rootAt":"2026-10-14T00:00:00Z","rootSnippet":"Long post reader fixture","lastId":"long-post",
   "lastAt":"2026-10-14T00:00:00Z","lastLabel":"Codex","lastSnippet":"Long post reader fixture. START OF LONG POST",
   "status":"needs_you","reportKind":"question","count":1},
  {"rootId":"second","channelId":"channel-0","channelName":"channel-00","channelType":"channel",
   "rootAt":"2026-10-14T00:01:00Z","rootSnippet":"Second fixture thread","lastId":"second-post",
   "lastAt":"2026-10-14T00:01:00Z","lastLabel":"Claude","lastSnippet":"A second thread so Next has somewhere to go.",
   "status":"needs_you","reportKind":"done","count":1}]}
"""

/// The full latest messages, as the phone would read them from /api/triage/thread.
let fixtureMessages: [String: String] = [
    "long-post": "START OF LONG POST\n\n" + (1...12).map { "Paragraph \($0) of the long post, written so it wraps over several lines on a Watch." }
        .joined(separator: "\n\n") + "\n\nEND OF LONG POST",
]

final class FixtureBackend: WatchTriageBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var payload: TriagePayload

    init() { payload = try! JSONDecoder().decode(TriagePayload.self, from: Data(fixtureTriage.utf8)) }

    func triage() async throws -> TriagePayload { lock.withLock { payload } }

    private func update(_ thread: TriageThread, to status: String, until: String? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Raw(thread))) as! [String: Any]
        object["status"] = status
        if let until { object["snoozeUntil"] = until }
        let data = try JSONSerialization.data(withJSONObject: object)
        let changed = try JSONDecoder().decode(TriageThread.self, from: data)
        var threads = payload.threads
        if let index = threads.firstIndex(where: { $0.rootId == thread.rootId }) { threads[index] = changed }
        payload = TriagePayload(revision: payload.revision + 1, generatedAt: payload.generatedAt, needsYou: payload.needsYou,
                                counts: payload.counts, threads: threads, channels: payload.channels)
    }

    func settle(_ thread: TriageThread) async throws { try update(thread, to: "settled") }

    func snooze(_ thread: TriageThread, preset: SnoozePreset) async throws {
        let until = WatchPreset.resolve(preset).map { ISO8601DateFormatter().string(from: $0) }
        try update(thread, to: "snoozed", until: until)
    }

    /// TriageThread is Decodable only; this mirrors its fields for the round trip.
    private struct Raw: Encodable {
        let rootId, channelId, channelName, channelType, rootAt, rootSnippet, lastId, lastAt, lastLabel, lastSnippet: String
        let status: String
        let reportKind: String?
        let count: Int
        init(_ t: TriageThread) {
            rootId = t.rootId; channelId = t.channelId; channelName = t.channelName; channelType = t.channelType
            rootAt = t.rootAt; rootSnippet = t.rootSnippet; lastId = t.lastId; lastAt = t.lastAt; lastLabel = t.lastLabel
            lastSnippet = t.lastSnippet; status = t.status.rawValue; reportKind = t.reportKind; count = t.count
        }
    }
}

enum FixturePhone {
    static func snapshot() -> WatchSnapshot {
        let payload = try! JSONDecoder().decode(TriagePayload.self, from: Data(fixtureTriage.utf8))
        return WatchSnapshot.make(threads: payload.threads, fetchedAt: Date().addingTimeInterval(-120))
    }
}

/// Behaves like a reachable (or unreachable) phone. Never queues anything.
final class FixtureWatchSession: WatchSessionLike {
    var isActivated: Bool { true }
    let isReachable: Bool
    private let backend = FixtureBackend()
    private let executor: WatchTriageExecutor

    init(reachable: Bool) {
        isReachable = reachable
        executor = WatchTriageExecutor(backend: backend)
    }

    func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((Error) -> Void)?) {
        guard let raw = message[WatchWire.opKey] as? String, let op = WatchWire.Op(rawValue: raw) else {
            replyHandler?([WatchWire.okKey: false]); return
        }
        Task {
            switch op {
            case .triage:
                guard let request = try? WatchWire.decodeBody(WatchTriageRequest.self, from: message) else {
                    replyHandler?([WatchWire.okKey: false]); return
                }
                replyHandler?(WatchWire.reply(await self.executor.handle(request)))
            case .refresh:
                guard let payload = try? await self.backend.triage() else { replyHandler?([WatchWire.okKey: false]); return }
                replyHandler?(WatchWire.reply(WatchSnapshot.make(threads: payload.threads, fetchedAt: Date())))
            case .message:
                guard let request = try? WatchWire.decodeBody(WatchMessageRequest.self, from: message),
                      let text = fixtureMessages[request.lastId] else { replyHandler?([WatchWire.okKey: false]); return }
                replyHandler?(WatchWire.reply(WatchMessageReply(text: text)))
            case .probe:
                let now = Date()
                let steps = [ProbeStep(name: "Fixture phone", ok: nil, detail: "simulated", at: now)]
                replyHandler?(WatchWire.reply(PhoneProbeReport(probeId: "fixture", receivedAt: now, finishedAt: now, steps: steps)))
            }
        }
    }
}
