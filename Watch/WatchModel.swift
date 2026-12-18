import Foundation
import SwiftUI
import WatchConnectivity

/// The Watch's view of Hive: the last snapshot the phone sent, and live requests to the phone.
/// The Watch never contacts hive-api; the iPhone is the only network path.
@MainActor
final class WatchModel: ObservableObject {
    @Published private(set) var snapshot: WatchSnapshot?
    @Published private(set) var reachable = false
    @Published private(set) var refreshing = false
    /// Why the data may be old ("Phone not reachable"); nil after a good refresh.
    @Published private(set) var staleReason: String?
    @Published private(set) var pending: Set<String> = []

    private let link: WatchLink
    private let host: WatchSessionHost?
    private var isForeground = true
    private var incomingArmed = false
    private static let storeKey = "watch.snapshot"

    static func make() -> WatchModel {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-hive-watch-fixture") {
            let session = FixtureWatchSession(reachable: !arguments.contains("-hive-watch-unreachable"))
            return WatchModel(session: session, host: nil, seed: FixturePhone.snapshot())
        }
        let host = WatchSessionHost()
        let model = WatchModel(session: host, host: host, seed: nil)
        host.onContext = { [weak model] data in Task { @MainActor in model?.apply(data) } }
        host.onReachability = { [weak model] reachable in Task { @MainActor in model?.reachable = reachable } }
        host.start()
        return model
    }

    init(session: WatchSessionLike, host: WatchSessionHost?, seed: WatchSnapshot?) {
        link = WatchLink(session: session)
        self.host = host
        reachable = session.isReachable
        if let seed {
            snapshot = seed
        } else if let data = UserDefaults.standard.data(forKey: Self.storeKey) {
            snapshot = try? WatchSnapshot.decode(data)
        }
    }

    // MARK: Snapshot

    func apply(_ data: Data) {
        guard let incoming = try? WatchSnapshot.decode(data) else { return }
        accept(incoming, persisted: data)
    }

    func setForeground(_ foreground: Bool) {
        if !foreground { incomingArmed = false }
        isForeground = foreground
    }

    private func accept(_ incoming: WatchSnapshot, persisted: Data? = nil) {
        // Never go back to an older snapshot.
        if let current = snapshot, incoming.fetchedAt < current.fetchedAt { return }
        let previousKeys = Set((snapshot?.items ?? []).map { "\($0.rootId):\($0.lastId)" })
        snapshot = incoming
        if let data = persisted ?? (try? incoming.encoded()) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
        guard isForeground else {
            incomingArmed = false
            return
        }
        guard incomingArmed else {
            incomingArmed = true
            return
        }
        let hasNew = incoming.items.contains { !previousKeys.contains("\($0.rootId):\($0.lastId)") }
        if hasNew { WatchFeedback.play(.notification) }
    }

    /// Ask the phone for a fresh snapshot. Falls back to the last one; never waits forever.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            accept(try await link.refresh())
            staleReason = nil
        } catch let error as WatchLinkError {
            staleReason = error.message
        } catch {
            staleReason = error.localizedDescription
        }
    }

    // MARK: Triage

    /// Send one triage action to the phone. Rows move only when the phone reports
    /// that the server confirmed it.
    func perform(_ item: WatchItem, action: WatchTriageAction, preset: SnoozePreset? = nil) async -> WatchTriageReply {
        let request = WatchTriageRequest(requestId: UUID().uuidString, rootId: item.rootId, action: action,
                                         preset: preset?.rawValue, lastAt: item.lastAt, lastId: item.lastId, sentAt: Date())
        guard !pending.contains(item.rootId) else {
            return WatchTriageReply(requestId: request.requestId, outcome: .busy, message: "Still working on this one")
        }
        pending.insert(item.rootId)
        defer { pending.remove(item.rootId) }

        let reply: WatchTriageReply
        do {
            reply = try await link.triage(request)
        } catch let error as WatchLinkError {
            switch error {
            case .notActivated, .unreachable:
                // Nothing was sent. There is no queue and no replay.
                return WatchTriageReply(requestId: request.requestId, outcome: .failed, message: error.message)
            case .timedOut, .failed, .badReply:
                // The phone may have acted. Refresh and ask for a fresh action.
                staleReason = error.message
                await refresh()
                return WatchTriageReply(requestId: request.requestId, outcome: .uncertain,
                                        message: "Not sure that worked. Check the list, then choose again.")
            }
        } catch {
            return WatchTriageReply(requestId: request.requestId, outcome: .failed, message: error.localizedDescription)
        }

        if let fresh = reply.snapshot {
            accept(fresh)
            staleReason = nil
        } else if reply.outcome == .confirmed, var current = snapshot {
            current.items.removeAll { $0.rootId == item.rootId }
            snapshot = current
        } else if reply.outcome == .uncertain {
            await refresh()
        }
        return reply
    }

    // MARK: Full text

    private var fullTexts: [String: String] = [:]

    /// The whole latest message of an item, asked from the phone once per message.
    /// nil when the phone can't answer; the reader keeps the snapshot preview.
    func fullText(_ item: WatchItem) async -> String? {
        if let cached = fullTexts[item.lastId] { return cached }
        guard let reply = try? await link.message(WatchMessageRequest(rootId: item.rootId, lastId: item.lastId)) else { return nil }
        fullTexts[item.lastId] = reply.text
        return reply.text
    }

    // MARK: Phone test

    struct ProbeResult {
        var sentAt: Date
        var roundTrip: TimeInterval?
        var watchSteps: [ProbeStep]
        var report: PhoneProbeReport?
    }

    func runProbe() async -> ProbeResult {
        let sent = Date()
        var steps = [ProbeStep(name: "Watch link", ok: link.isReachable,
                               detail: link.isReachable ? "phone reachable" : "phone NOT reachable, nothing sent", at: sent)]
        guard link.isReachable else { return ProbeResult(sentAt: sent, roundTrip: nil, watchSteps: steps, report: nil) }
        do {
            let report = try await link.probe()
            return ProbeResult(sentAt: sent, roundTrip: Date().timeIntervalSince(sent), watchSteps: steps, report: report)
        } catch let error as WatchLinkError {
            steps.append(ProbeStep(name: "Phone reply", ok: false, detail: error.message, at: Date()))
        } catch {
            steps.append(ProbeStep(name: "Phone reply", ok: false, detail: error.localizedDescription, at: Date()))
        }
        return ProbeResult(sentAt: sent, roundTrip: nil, watchSteps: steps, report: nil)
    }
}

/// WCSession on the Watch. Live messages only (see WatchSessionLike).
final class WatchSessionHost: NSObject, WCSessionDelegate, WatchSessionLike {
    var onContext: ((Data) -> Void)?
    var onReachability: ((Bool) -> Void)?
    private let session = WCSession.default

    var isActivated: Bool { session.activationState == .activated }
    var isReachable: Bool { session.isReachable }

    func start() {
        guard WCSession.isSupported() else { return }
        session.delegate = self
        session.activate()
    }

    func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((Error) -> Void)?) {
        session.sendMessage(message, replyHandler: replyHandler, errorHandler: errorHandler)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let data = session.receivedApplicationContext[WatchWire.snapshotKey] as? Data { onContext?(data) }
        onReachability?(session.isReachable)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let data = applicationContext[WatchWire.snapshotKey] as? Data { onContext?(data) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) { onReachability?(session.isReachable) }
}
