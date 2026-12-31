import Foundation
import CryptoKit
import SwiftUI

/// App state: the latest triage payload, the device's pairing, and actions.
@MainActor
final class HiveStore: ObservableObject {
    static let defaultBaseURL = ""

    @Published private(set) var baseURLString: String
    @Published private(set) var needsOwnerSetup = false
    private var connectionGeneration = UUID()
    private var inboxReadGeneration = 0
    var connectionID: UUID { connectionGeneration }
    init() {
        ServerBinding.prepareLegacy()
        baseURLString = UserDefaults.standard.string(forKey: "baseURL") ?? Self.defaultBaseURL
        needsOwnerSetup = UserDefaults.standard.bool(forKey: "hive2.setup.pending." + baseURLString)
        hasGx10 = UserDefaults.standard.bool(forKey: Self.gx10SeenKey + baseURLString)
        #if HIVE2
        if hasServer, let key = inboxKey(for: client.baseURL, credential: DeviceToken.load(for: client.baseURL)),
           let saved = InboxSnapshot.appCache?.load(using: key) {
            payload = saved.payload
            cachedInboxAt = saved.savedAt
        }
        #endif
    }
    var hasServer: Bool { (try? ServerAddress.normalize(baseURLString)).map { !$0.isEmpty } == true }

    func selectServer(_ input: String) throws {
        let address = try ServerAddress.normalize(input)
        guard address != baseURLString else { return }
        ServerTrust.invalidateCache()
        connectionGeneration = UUID()
        pollTask?.cancel(); pollTask = nil
        telemetryTask?.cancel(); telemetryTask = nil
        pairingTask?.cancel(); pairingTask = nil
        pairing = nil; pairingError = nil; scope = nil; deviceLabel = nil
        payload = nil; usage = nil; agentTiles = nil; gx10 = nil; error = nil; notice = nil; undoOffer = nil
        FeedbackEngine.shared.resetIncoming()
        #if HIVE2
        clearSavedInbox()
        let wasActive = activityTask != nil
        setActivityActive(false)
        imageMediaHost = nil; imageMediaBaseURL = nil
        telemetryConfigCheckedAt = nil
        usageConfigured = false
        desktopWatch = Desktop.drop(desktopWatch); publishDesktop()
        clearDisplays()
        #if os(macOS)
        MacSigningApproval.shared.end()
        #endif
        #endif
        needsOwnerSetup = UserDefaults.standard.bool(forKey: "hive2.setup.pending." + address)
        hasGx10 = UserDefaults.standard.bool(forKey: Self.gx10SeenKey + address)
        baseURLString = address
        UserDefaults.standard.set(address, forKey: "baseURL")
        #if HIVE2 && !os(tvOS)
        ShareStorage.publishServer(address)
        #endif
        if hasServer {
            start()
            #if HIVE2
            if wasActive { setActivityActive(true) }
            #endif
        }
    }
    @Published private(set) var payload: TriagePayload?
    @Published private(set) var cachedInboxAt: Date?
    @Published private(set) var error: String?
    @Published private(set) var scope: String?          // nil = not paired, "view" or "triage"
    @Published private(set) var deviceLabel: String?
    @Published private(set) var usage: UsagePayload?
    @Published private(set) var usageConfigured = false
    /// Pool readings and use counts for agent tiles; nil on older servers.
    @Published private(set) var agentTiles: AgentTilesPayload?
    @Published private(set) var gx10: Gx10Activity?
    /// This server has sent a real GPU sample at some point (remembered per address).
    /// A new owner's server has no GPU service, so it never shows the GPU row; a server
    /// that had one keeps the row and shows "Unavailable" while the service is down.
    @Published private(set) var hasGx10 = false
    private static let gx10SeenKey = "hive.gx10.seen."
    #if HIVE2
    @Published private var imageMediaHost: String?
    private var imageMediaBaseURL: String?
    private var telemetryConfigCheckedAt: Date?
    /// Changes when the server does, or this device's access to it. An open image window belongs to one.
    @Published private(set) var imageSession = UUID()
    var mediaHost: String? { imageMediaBaseURL == baseURLString ? imageMediaHost : nil }
    #endif
    @Published var notice: String?
    #if HIVE2
    /// Last desktop status the device is allowed to see. Nil hides the tile.
    @Published private(set) var desktop: Desktop.Status?
    /// False when the last status read failed and `desktop` is the previous one.
    @Published private(set) var desktopFresh = true
    @Published private(set) var displays: [HiveDisplay] = []
    @Published private(set) var displayAccess = DisplayAccess.none
    /// What to open on a new display.
    @Published private(set) var displayAddress = ""
    private var displaysTicket = 0
    private var desktopWatch = Desktop.Watch()
    #endif

    #if HIVE2
    @Published private(set) var workingActivity: WorkingActivity?
    private var activityTask: Task<Void, Never>?
    #endif

    /// The quota ring for an agent's tile, or nil when it has none.
    func agentRing(pubkey: String, at now: Date = Date()) -> TileRing? {
        TileRing(agentTiles?.quota(for: pubkey), at: now)
    }

    /// Recipient use counts for ordering agent tiles.
    var recipientUses: [String: Int] { RecipientOrder.counts(server: agentTiles?.uses) }

    func isWorking(channelId: String? = nil, rootId: String? = nil, pubkey: String? = nil) -> Bool {
        #if HIVE2
        return workingActivity?.isWorking(channelId: channelId, rootId: rootId, pubkey: pubkey) == true
        #else
        return false
        #endif
    }

    #if HIVE2
    func setActivityActive(_ active: Bool) {
        if !active { activityTask?.cancel(); activityTask = nil; workingActivity = nil; return }
        guard hasServer, activityTask == nil else { return }
        activityTask = Task { [weak self] in
            var cursor = "", dataCursor = "", lastAddress = ""
            while !Task.isCancelled {
                guard let self else { return }
                let address = self.baseURLString
                if address != lastAddress { cursor = ""; dataCursor = ""; lastAddress = address }
                do {
                    let change = try await self.client.changes(cursor: cursor)
                    guard !Task.isCancelled else { return }
                    if address != self.baseURLString { continue }
                    self.workingActivity = change.working
                    cursor = change.cursor
                    if change.dataCursor != dataCursor {
                        dataCursor = change.dataCursor
                        await self.refresh()
                    }
                } catch {
                    if address == self.baseURLString { self.workingActivity = nil }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }
    #endif

    private var pollTask: Task<Void, Never>?
    private var telemetryTask: Task<Void, Never>?

    var client: HiveClient {
        HiveClient(baseURL: URL(string: baseURLString) ?? URL(string: "about:blank")!)
    }

    func completedOwnerSetup() {
        needsOwnerSetup = false
        UserDefaults.standard.removeObject(forKey: "hive2.setup.pending." + baseURLString)
    }

    var canTriage: Bool { scope == "triage" && cachedInboxAt == nil }

    #if HIVE2
    private func inboxKey(for server: URL, credential: String?) -> SymmetricKey? {
        guard let credential, !credential.isEmpty, let pin = try? ServerTrust.pin(server),
              let owner = pin.owner else { return nil }
        return InboxSnapshot.key(server: server, installation: pin.installation, owner: owner, token: credential)
    }

    private func clearSavedInbox() {
        ThreadTrace.shared.clear()
        InboxSnapshot.appCache?.remove()
        payload = nil
        cachedInboxAt = nil
        // Photos already open or ready to share go with it.
        imageSession = UUID()
        #if !os(tvOS)
        PhotoFile.removeAll()
        #endif
    }
    #endif

    /// Hive 2 puts the latest activity first; original Hive retains its order.
    var channels: [TriageChannel] {
        #if HIVE2
        ActivityOrder.channels(payload?.channels ?? [])
        #else
        (payload?.channels ?? []).sorted {
            if ($0.channelType == "dm") != ($1.channelType == "dm") { return $1.channelType == "dm" }
            return $0.channelName.localizedCaseInsensitiveCompare($1.channelName) == .orderedAscending
        }
        #endif
    }

    func threads(in channelId: String) -> [TriageThread] {
        let live = (payload?.threads ?? []).filter { $0.channelId == channelId && isLive($0) }
        #if HIVE2
        return ActivityOrder.threads(live)
        #else
        return live.sorted { $0.rootAt < $1.rootAt }
        #endif
    }

    /// Needs attention now: an ask, a due follow-up, or recent.
    func isFresh(_ thread: TriageThread) -> Bool {
        if thread.isAsk { return true }
        if let due = thread.followUp.flatMap(Dates.parse), due <= Date() { return true }
        return Dates.isRecent(thread.lastAt)
    }

    /// Every thread not settled or snoozed, however old: nothing open
    /// may hide behind a coloured project hex.
    func isLive(_ thread: TriageThread) -> Bool {
        thread.status == .needsYou || thread.status == .inFlight
    }

    func stats(for channel: TriageChannel) -> (fresh: Int, backlog: Int) {
        let needs = (payload?.threads ?? []).filter { $0.channelId == channel.channelId && $0.status == .needsYou }
        let fresh = needs.filter(isFresh).count
        return (fresh, needs.count - fresh)
    }

    /// Inside a thread, Next stays in that thread's project; nil means go home.
    func next(after current: TriageThread?) -> TriageThread? {
        NextThread.pick(payload?.threads ?? [], after: current)
    }

    func start() {
        #if HIVE2 && !os(tvOS)
        ShareStorage.publishServer(baseURLString)
        #endif
        guard hasServer, pollTask == nil else { return }
        if AppIdentity.showsTelemetry {
            telemetryTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refreshTelemetry()
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func refreshTelemetry() async {
        #if HIVE2
        // Telemetry failures must not prevent loading channels or threads.
        let generation = connectionGeneration
        let client = self.client
        let credential = DeviceToken.load(for: client.baseURL)
        async let gx10Result = try? client.gx10Activity()
        async let tilesResult = try? client.agentTiles()
        if telemetryConfigCheckedAt.map({ Date().timeIntervalSince($0) >= 60 }) ?? true {
            let config = try? await client.telemetryConfig()
            guard generation == connectionGeneration, credential == DeviceToken.load(for: client.baseURL) else { return }
            telemetryConfigCheckedAt = Date()
            usageConfigured = config?.usageConfigured == true
            if let config {
                imageMediaBaseURL = client.baseURL.absoluteString
                imageMediaHost = config.mediaHost
            }
        }
        let newUsage = usageConfigured ? try? await client.usage() : nil
        let newGX10 = await gx10Result
        let newTiles = await tilesResult
        guard generation == connectionGeneration, credential == DeviceToken.load(for: client.baseURL) else { return }
        usage = newUsage; gx10 = newGX10
        if agentTiles != newTiles { agentTiles = newTiles }
        if !hasGx10, newGX10?.collectedAt != nil {
            hasGx10 = true
            UserDefaults.standard.set(true, forKey: Self.gx10SeenKey + baseURLString)
        }
        #endif
    }

    /// A send can precede the relay read projection. Retry that read briefly.
    func refreshAfterSend(rootId: String?, eventId: String?) async {
        let address = baseURLString
        for attempt in 0..<6 {
            guard address == baseURLString else { return }
            await refresh()
            if let thread = payload?.threads.first(where: { $0.rootId == rootId }),
               thread.lastId == eventId || rootId == eventId { return }
            if attempt < 5 { try? await Task.sleep(for: .seconds(1)) }
        }
    }

    func refresh() async {
        #if HIVE2 && !os(tvOS)
        ShareStorage.publishServer(baseURLString)
        #endif
        guard hasServer else { return }
        #if HIVE2
        if let cachedInboxAt, !InboxSnapshot.isFresh(cachedInboxAt) { clearSavedInbox() }
        #endif
        let generation = connectionGeneration
        inboxReadGeneration += 1
        let read = inboxReadGeneration
        let client = self.client
        let credential = DeviceToken.load(for: client.baseURL)
        do {
            let status = try await client.deviceStatus()
            guard generation == connectionGeneration, read == inboxReadGeneration,
                  credential == DeviceToken.load(for: client.baseURL) else { return }
            scope = status.paired ? status.scope : nil
            deviceLabel = status.label
            if !status.paired, credential != nil {
                DeviceToken.clear(for: client.baseURL)
                #if HIVE2
                clearSavedInbox()
                #endif
            }
            let triageCredential = DeviceToken.load(for: client.baseURL)
            let fresh = try await client.triage()
            guard generation == connectionGeneration, read == inboxReadGeneration,
                  triageCredential == DeviceToken.load(for: client.baseURL) else { return }
            payload = fresh
            cachedInboxAt = nil
            error = nil
            FeedbackEngine.shared.observeIncoming(payload: fresh)
            #if HIVE2
            if status.paired, let key = inboxKey(for: client.baseURL, credential: triageCredential) {
                try? InboxSnapshot.appCache?.save(fresh, using: key)
            }
            async let desktopRead: Void = refreshDesktop()
            async let displaysRead: Void = refreshDisplays()
            _ = await (desktopRead, displaysRead)
            #endif
        } catch {
            guard generation == connectionGeneration, read == inboxReadGeneration else { return }
            #if HIVE2
            if let failure = error as? APIError, [401, 403].contains(failure.status) {
                clearSavedInbox()
                scope = nil
            } else if let failure = error as? ServerTrust.Failure {
                switch failure {
                case .identityChanged, .unavailable(401), .unavailable(403):
                    clearSavedInbox()
                    scope = nil
                default:
                    break
                }
            }
            #endif
            self.error = error.localizedDescription
        }
    }

    #if HIVE2
    func refreshDesktop() async {
        let context = Desktop.Context(server: baseURLString, paired: DeviceToken.load() != nil)
        let (started, ticket) = Desktop.startRead(desktopWatch, context: context)
        desktopWatch = started
        publishDesktop()
        let poll = await client.desktopPoll()
        let finished = Desktop.Context(server: baseURLString, paired: DeviceToken.load() != nil)
        desktopWatch = Desktop.finishRead(desktopWatch, ticket: ticket, context: finished, poll: poll)
        publishDesktop()
    }

    /// TVs this server knows, once this device may use them.
    func refreshDisplays() async {
        guard hasServer else { return }
        displaysTicket += 1
        let ticket = displaysTicket
        guard let read = await client.displays(), ticket == displaysTicket else { return }
        // Only real changes are published: this runs every couple of seconds on the TVs screen.
        if displayAccess != read.access { displayAccess = read.access }
        if displays != read.list.displays { displays = read.list.displays }
        if displayAddress != read.list.addUrl { displayAddress = read.list.addUrl }
    }

    private func clearDisplays() {
        displaysTicket += 1
        displayAccess = .none
        displays = []
        displayAddress = ""
    }

    private func publishDesktop() {
        desktop = desktopWatch.status
        desktopFresh = desktopWatch.fresh
    }
    #endif

    /// The pairing in progress. It lives here, not in SettingsView, so leaving
    /// or redrawing Settings never cancels the wait for approval
    /// (otherwise pairing codes could vanish before being confirmed).
    @Published private(set) var pairing: PairingStart?
    @Published private(set) var pairingError: String?
    private var pairingTask: Task<Void, Never>?

    func beginPairing(label: String) {
        pairingError = nil
        pairingTask?.cancel()
        pairing = nil
        let client = self.client
        let generation = connectionGeneration
        pairingTask = Task { [weak self] in
            let start: PairingStart
            do { start = try await client.startPairing(label: label) }
            catch is CancellationError { return }
            catch { self?.pairingError = error.localizedDescription; return }
            guard !Task.isCancelled, let self, generation == self.connectionGeneration else { return }
            self.pairing = start
            // The server answers "expired" itself; this local stop (codes live 10
            // minutes) only ends polling a code the server has already forgotten.
            // It ignores expiresAt so a skewed device clock cannot end it early.
            let deadline = Date().addingTimeInterval(11 * 60)
            while !Task.isCancelled {
                if Date() > deadline {
                    self.pairing = nil
                    self.pairingError = "The code expired. Try again."
                    return
                }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                // A failed poll (network blip) keeps waiting; the code expires on its own.
                guard let poll = try? await client.pollPairing(deviceCode: start.deviceCode) else { continue }
                guard !Task.isCancelled, generation == self.connectionGeneration, self.pairing?.deviceCode == start.deviceCode else { return }
                if poll.status == "approved", let token = poll.token, let scope = poll.scope {
                    self.pairing = nil
                    do { try self.paired(token: token, scope: scope, label: poll.label, server: client.baseURL) }
                    catch { self.pairingError = error.localizedDescription }
                    return
                }
                if poll.status == "expired" {
                    self.pairing = nil
                    self.pairingError = "The code expired. Try again."
                    return
                }
            }
        }
    }

    func paired(token: String, scope: String, label: String?, server: URL? = nil) throws {
        let address = server ?? client.baseURL
        #if HIVE2
        let previous = DeviceToken.load(for: address)
        #endif
        try DeviceToken.save(token, for: address)
        #if HIVE2
        if address == client.baseURL, previous != token {
            inboxReadGeneration += 1
            clearSavedInbox()
            FeedbackEngine.shared.resetIncoming()
            telemetryConfigCheckedAt = nil
        }
        #endif
        self.scope = scope
        deviceLabel = label
        Task { await refresh() }
    }

    func unpairLocally() {
        DeviceToken.clear()
        inboxReadGeneration += 1
        scope = nil
        FeedbackEngine.shared.resetIncoming()
        #if HIVE2
        clearSavedInbox()
        telemetryConfigCheckedAt = nil
        usageConfigured = false
        usage = nil
        agentTiles = nil
        desktopWatch = Desktop.drop(desktopWatch)
        publishDesktop()
        clearDisplays()
        #endif
    }

    /// Run a triage action, then reload. An offer belongs to one successful write.
    /// Dismissing it on timeout is different from actively undoing it.
    @discardableResult
    func perform(_ label: String, undo: UndoOffer? = nil, _ work: @escaping (HiveClient) async throws -> Void) async -> Bool {
        guard cachedInboxAt == nil else {
            notice = "Connect to the server to make changes."
            FeedbackEngine.shared.play(.failed)
            return false
        }
        let connection = connectionID
        do {
            try await work(client)
            guard connectionID == connection else { return false }
            notice = label
            FeedbackEngine.shared.play(.settled)
            if let undo { offerUndo(label, offer: undo) }
            await refresh()
            return connectionID == connection
        } catch {
            guard connectionID == connection else { return false }
            notice = error.localizedDescription
            FeedbackEngine.shared.play(.failed)
            return false
        }
    }

    /// The latest settle or snooze, undoable while its toast shows (T3 Code's
    /// pattern, agreed 2026-10-30). The server allows a minute of slack.
    final class UndoOffer: Identifiable {
        let id = UUID()
        let rootId: String
        fileprivate(set) var label = ""
        fileprivate(set) var undoRequested = false

        init(rootId: String) { self.rootId = rootId }
    }

    static let undoSeconds: UInt64 = 5
    @Published private(set) var undoOffer: UndoOffer?

    func offerUndo(_ label: String, offer: UndoOffer) {
        offer.label = label
        undoOffer = offer
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.undoSeconds * 1_000_000_000)
            if self?.undoOffer === offer { self?.undoOffer = nil }
        }
    }

    func undo(_ offer: UndoOffer) {
        guard undoOffer === offer else { return }
        // Cancel Next in the tap handler, before the refresh can resume on the main actor.
        offer.undoRequested = true
        undoOffer = nil
        let connection = connectionID
        Task {
            guard connectionID == connection else { return }
            do {
                let undone = try await client.undo(rootId: offer.rootId)
                guard connectionID == connection else { return }
                notice = undone ? "Undone" : "Too late to undo: the thread changed."
                FeedbackEngine.shared.play(undone ? .undo : .failed)
            } catch {
                guard connectionID == connection else { return }
                notice = error.localizedDescription
                FeedbackEngine.shared.play(.failed)
            }
            await refresh()
        }
    }
}
