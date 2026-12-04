#if HIVE2 && os(iOS)
import Combine
import Foundation
import OSLog
import Security
import UIKit
import WatchConnectivity
import WidgetKit

/// The iPhone end of the Watch link. It is the only network path to hive-api: the
/// Watch asks, the phone fetches or acts with the paired device token
/// (AfterFirstUnlockThisDeviceOnly) and answers. The owner signing key is never used here.
///
/// It must work without any UI: a Watch message can launch the app in the background,
/// so the bridge builds its own client instead of waiting for HiveStore.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "au.net.x.hive2pad", category: "watch-bridge")
    /// Shared with the voice conversation so a Watch tap and a spoken command on the
    /// same thread are single-flight together.
    let ledger = WatchRequestLedger()
    private var session: WCSession?
    private var observer: AnyCancellable?

    func activate() {
        guard WCSession.isSupported(), session == nil else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
        log.info("activating, build \(BuildInfo.commit, privacy: .public)")
    }

    /// Push a fresh snapshot to the Watch whenever the app reads triage.
    @MainActor
    func attach(_ store: HiveStore) {
        guard observer == nil else { return }
        observer = store.$payload.compactMap { $0 }.sink { [weak self] payload in
            self?.push(WatchSnapshot.make(threads: payload.threads, fetchedAt: Date()))
        }
    }

    /// Hand the same snapshot to the Needs-you widget. Snapshot data only, no credentials.
    private func publishToWidget(_ snapshot: WatchSnapshot) {
        if NeedsYouStore.shared.write(snapshot) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func push(_ snapshot: WatchSnapshot) {
        publishToWidget(snapshot)
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext([WatchWire.snapshotKey: try snapshot.encoded()])
            log.info("snapshot pushed: \(snapshot.items.count, privacy: .public) items")
        } catch {
            log.error("snapshot push failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Backend

    private struct Backend: WatchTriageBackend {
        let client: HiveClient

        func triage() async throws -> TriagePayload { try await client.triage() }
        func settle(_ thread: TriageThread) async throws { try await wrap { try await client.settle(thread) } }
        func snooze(_ thread: TriageThread, preset: SnoozePreset) async throws {
            try await wrap { try await client.snooze(thread, preset: preset) }
        }

        private func wrap(_ work: () async throws -> Void) async throws {
            do { try await work() } catch let error as APIError where (400..<500).contains(error.status) {
                throw WatchBackendRejection(message: error.message)
            }
        }
    }

    @MainActor
    private func makeClient() -> HiveClient {
        let address = UserDefaults.standard.string(forKey: "baseURL") ?? HiveStore.defaultBaseURL
        return HiveClient(baseURL: URL(string: address) ?? URL(string: "about:blank")!)
    }

    // MARK: Handlers

    private func handleTriage(_ request: WatchTriageRequest) async -> WatchTriageReply {
        log.info("triage \(request.action.rawValue, privacy: .public) root \(String(request.rootId.prefix(8)), privacy: .public) request \(String(request.requestId.prefix(8)), privacy: .public)")
        let client = await makeClient()
        let reply = await WatchTriageExecutor(backend: Backend(client: client), ledger: ledger).handle(request)
        log.info("triage result \(reply.outcome.rawValue, privacy: .public) \(reply.message, privacy: .public)")
        if let snapshot = reply.snapshot { push(snapshot) }
        return reply
    }

    private func handleRefresh() async -> WatchSnapshot? {
        let client = await makeClient()
        guard let payload = try? await client.triage() else { return nil }
        let snapshot = WatchSnapshot.make(threads: payload.threads, fetchedAt: Date())
        push(snapshot)
        return snapshot
    }

    /// The whole latest message of a thread, for the Watch reader.
    private func handleMessage(_ request: WatchMessageRequest) async -> WatchMessageReply? {
        let client = await makeClient()
        guard let read = try? await client.thread(request.rootId, focus: request.lastId),
              let text = WatchFullText.pick(read.events, lastId: request.lastId) else { return nil }
        return WatchMessageReply(text: text)
    }

    /// Phone test: fetch triage, try the device-token keychain item, report link and lock state.
    private func handleProbe() async -> PhoneProbeReport {
        let started = Date()
        var steps: [ProbeStep] = []
        let probeId = UUID().uuidString

        let (protected, appState) = await MainActor.run { (UIApplication.shared.isProtectedDataAvailable, UIApplication.shared.applicationState) }
        let stateName: String
        switch appState {
        case .active: stateName = "foreground"
        case .inactive: stateName = "inactive"
        case .background: stateName = "background"
        @unknown default: stateName = "unknown"
        }
        steps.append(ProbeStep(name: "Phone state", ok: nil, detail: "app \(stateName), pid \(ProcessInfo.processInfo.processIdentifier)", at: Date()))
        steps.append(ProbeStep(name: "Lock state", ok: nil,
                               detail: protected ? "protected data available (unlocked since boot, or unlocked now)" : "protected data NOT available (phone locked)", at: Date()))

        let reachable = session?.isReachable == true
        steps.append(ProbeStep(name: "Reachability", ok: reachable,
                               detail: "reachable \(reachable), activated \(session?.activationState == .activated), watch app installed \(session?.isWatchAppInstalled == true)", at: Date()))

        let status = DeviceToken.readStatus()
        let tokenDetail: String
        switch status {
        case errSecSuccess: tokenDetail = "token read OK"
        case errSecItemNotFound: tokenDetail = "no token (not paired)"
        case errSecInteractionNotAllowed: tokenDetail = "token blocked while locked (-25308)"
        default: tokenDetail = "token read failed (\(status))"
        }
        steps.append(ProbeStep(name: "Keychain token", ok: status == errSecSuccess, detail: tokenDetail, at: Date()))

        let client = await makeClient()
        let t0 = Date()
        do {
            let payload = try await client.triage()
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let needs = payload.threads.filter { $0.status == .needsYou }.count
            steps.append(ProbeStep(name: "Fetch triage", ok: true, detail: "\(needs) need you, \(ms) ms", at: Date()))
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            steps.append(ProbeStep(name: "Fetch triage", ok: false, detail: "\(error.localizedDescription), \(ms) ms", at: Date()))
        }

        for step in steps {
            let verdict = step.ok == nil ? "info" : (step.ok == true ? "ok" : "FAIL")
            log.info("probe \(String(probeId.prefix(8)), privacy: .public) \(step.name, privacy: .public): \(verdict, privacy: .public) \(step.detail, privacy: .public)")
        }
        return PhoneProbeReport(probeId: probeId, receivedAt: started, finishedAt: Date(), steps: steps)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        log.info("activation \(activationState.rawValue, privacy: .public) installed \(session.isWatchAppInstalled, privacy: .public) error \(error?.localizedDescription ?? "none", privacy: .public)")
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func sessionReachabilityDidChange(_ session: WCSession) {
        log.info("reachability \(session.isReachable, privacy: .public)")
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let raw = message[WatchWire.opKey] as? String, let op = WatchWire.Op(rawValue: raw) else {
            replyHandler([WatchWire.okKey: false]); return
        }
        let reply = replyHandler
        Task {
            switch op {
            case .triage:
                guard let request = try? WatchWire.decodeBody(WatchTriageRequest.self, from: message) else {
                    reply([WatchWire.okKey: false]); return
                }
                reply(WatchWire.reply(await self.handleTriage(request)))
            case .probe:
                reply(WatchWire.reply(await self.handleProbe()))
            case .refresh:
                if let snapshot = await self.handleRefresh() { reply(WatchWire.reply(snapshot)) } else { reply([WatchWire.okKey: false]) }
            case .message:
                guard let request = try? WatchWire.decodeBody(WatchMessageRequest.self, from: message),
                      let text = await self.handleMessage(request) else {
                    reply([WatchWire.okKey: false]); return
                }
                reply(WatchWire.reply(text))
            }
        }
    }
}
#endif
