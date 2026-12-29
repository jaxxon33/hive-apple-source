#if os(iOS) && HIVE2
import SwiftUI
import UIKit
import UserNotifications

/// Push state for Hive 2 on iPhone and iPad: permission, the APNs token and
/// the thread a tapped notification wants opened.
@MainActor
final class PushCenter: ObservableObject {
    static let shared = PushCenter()
    static let enabledKey = "pushEnabled"

    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Set by a notification tap; PushNavigation consumes it.
    @Published var pendingRootId: String?
    /// The thread on screen, so its own pushes don't banner over it.
    var viewingRootId: String?

    private var deviceToken: String?
    private var uploadedKey: String?
    private weak var store: HiveStore?
    private let center = UNUserNotificationCenter.current()

    /// On unless turned off in Settings.
    var isEnabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    var isAuthorized: Bool {
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    /// Ask for permission (once, and only after pairing) and register with APNs.
    func sync(_ store: HiveStore) async {
        self.store = store
        await refreshAuthorization()
        guard isEnabled else { return }
        guard store.scope != nil else {
            // hive-api forgets a revoked device's token, so pairing again must send it again.
            uploadedKey = nil
            return
        }
        if authorization == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
            await refreshAuthorization()
        }
        guard isAuthorized else { return }
        UIApplication.shared.registerForRemoteNotifications()
        uploadToken()
    }

    func didReceive(token: String) {
        deviceToken = token
        uploadToken()
    }

    func registrationFailed(_ error: Error) {
        // Simulators and unsigned builds have no APNs; the toggle just shows status.
        uploadedKey = nil
    }

    /// Send the token to hive-api; again whenever the token or server address changes.
    func uploadToken() {
        guard isEnabled, let store, store.scope != nil, let token = deviceToken else { return }
        let key = token + "|" + store.baseURLString
        guard key != uploadedKey else { return }
        uploadedKey = key
        let registration = PushRegistration(token: token, environment: .current, deviceName: HiveDeviceName.current)
        let client = store.client
        Task { [weak self] in
            do { try await client.registerPush(registration) }
            catch { if self?.uploadedKey == key { self?.uploadedKey = nil } }
        }
    }

    func setEnabled(_ enabled: Bool, store: HiveStore) async {
        if enabled {
            await sync(store)
        } else {
            let token = deviceToken
            uploadedKey = nil
            UIApplication.shared.unregisterForRemoteNotifications()
            if let token { try? await store.client.unregisterPush(token: token) }
        }
    }

    /// Run a notification button. The app may have been launched in the
    /// background just for this, so it builds its own client from the saved
    /// server address; the device token is readable while the phone is locked.
    func perform(_ action: String, on target: PushAction.Target) async {
        let address = UserDefaults.standard.string(forKey: "baseURL") ?? HiveStore.defaultBaseURL
        guard let normalized = try? ServerAddress.normalize(address), !normalized.isEmpty,
              let url = URL(string: normalized) else { return }
        let client = HiveClient(baseURL: url)
        do {
            if action == PushAction.settle {
                try await client.settle(rootId: target.rootId, upTo: target.lastId, upToAt: target.lastAt)
            } else {
                try await client.snooze(rootId: target.rootId, preset: .hour)
            }
            await store?.refresh()
        } catch {
            // Leave the thread as it was; it is still in the Hive to deal with.
        }
    }

    func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

final class PushAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Triage from the notification, including on Apple Watch.
        let settle = UNNotificationAction(identifier: PushAction.settle, title: "Settle", options: [])
        let snooze = UNNotificationAction(identifier: PushAction.snoozeHour, title: "Snooze 1 hour", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: PushAction.category, actions: [settle, snooze], intentIdentifiers: [], options: []),
        ])
        Task { @MainActor in _ = PendingSendNudgeCenter.shared }
        if let url = launchOptions?[.url] as? URL {
            Task { @MainActor in NewThreadLinkInbox.shared.accept(url) }
        }
        return true
    }

    /// Cold launch sometimes delivers a custom-scheme URL here. Returning false
    /// leaves `onOpenURL` to deliver it as well; the inbox keeps one request.
    func application(_ application: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        Task { @MainActor in NewThreadLinkInbox.shared.accept(url) }
        return false
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = PushToken.hex(deviceToken)
        Task { @MainActor in PushCenter.shared.didReceive(token: token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushCenter.shared.registrationFailed(error) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if PendingSendNudge.isPendingSendNudge(identifier: notification.request.identifier) {
            return []
        }
        let rootId = PushPayload.rootId(notification.request.content.userInfo)
        let (viewing, suppressSound) = await MainActor.run {
            (PushCenter.shared.viewingRootId, FeedbackEngine.shared.suppressesForegroundPushSound)
        }
        switch PushForeground.presentation(rootId: rootId, viewing: viewing, suppressSound: suppressSound) {
        case .bannerAndSound: return [.banner, .list, .sound]
        case .bannerOnly: return [.banner, .list]
        case .listOnly: return [.list]
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case PushAction.settle, PushAction.snoozeHour:
            guard let target = PushAction.target(userInfo) else { return }
            await PushCenter.shared.perform(response.actionIdentifier, on: target)
        case UNNotificationDefaultActionIdentifier:
            guard let rootId = PushPayload.rootId(userInfo) else { return }
            await MainActor.run {
                ThreadTrace.shared.record(.notification, rootId)
                PushCenter.shared.pendingRootId = rootId
            }
        default:
            return
        }
    }
}

/// Wires push into RootView's existing path: registers once paired, opens the
/// tapped thread, tracks which thread is on screen and clears the badge at zero.
struct PushNavigation: ViewModifier {
    @Binding var path: [RootView.Route]
    @State private var pendingOpen = PendingThreadOpen()
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: HiveStore
    @ObservedObject private var push = PushCenter.shared

    func body(content: Content) -> some View {
        content
            .task(id: store.scope) { await push.sync(store) }
            .onChange(of: store.baseURLString) { _, _ in
                pendingOpen.invalidate()
                push.uploadToken()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await push.sync(store) } }
            }
            .onOpenURL { url in
                // Needs-you widget (and CarPlay dashboard) taps, and links in other apps,
                // open the app on that thread.
                if let rootId = NeedsYouLink.rootId(from: url) {
                    ThreadTrace.shared.record(.link, rootId)
                    push.pendingRootId = rootId
                }
            }
            .onChange(of: path) { _, path in
                pendingOpen.invalidate()
                push.viewingRootId = Self.viewing(path)
            }
            .onChange(of: push.pendingRootId, initial: true) { _, rootId in
                guard let rootId else { return }
                push.pendingRootId = nil
                let token = pendingOpen.begin()
                let origin = path
                let server = store.baseURLString
                Task { await open(rootId, token: token, origin: origin, server: server) }
            }
            .onChange(of: store.payload?.needsYou) { _, count in
                if count == 0 { UNUserNotificationCenter.current().setBadgeCount(0) }
            }
    }

    static func viewing(_ path: [RootView.Route]) -> String? {
        switch path.last {
        case .thread(let thread): return thread.rootId
        case .focusedThread(let rootId, _): return rootId
        case .message(_, let rootId, _, _): return rootId
        default: return nil
        }
    }

    private func open(_ rootId: String, token: UUID, origin: [RootView.Route], server: String) async {
        if store.payload?.threads.contains(where: { $0.rootId == rootId }) != true { await store.refresh() }
        // A slow refresh must not override a later tap, link, or server switch.
        guard pendingOpen.accepts(token), path == origin, store.baseURLString == server else {
            ThreadTrace.shared.record(.superseded, rootId, screen: Self.viewing(path))
            return
        }
        guard let payload = store.payload else { return }
        if let thread = payload.threads.first(where: { $0.rootId == rootId }) {
            path = [.thread(thread)]
        } else if NostrIdentity.validPubkey(rootId) {
            // Settled threads leave the list after a week; a saved link still opens them.
            // The id goes into a request, so it must be a full lowercase hex id.
            path = [.focusedThread(rootId: rootId, eventId: nil)]
        }
    }
}

struct NotificationSettingsView: View {
    @EnvironmentObject private var store: HiveStore
    @ObservedObject private var push = PushCenter.shared
    @AppStorage(PushCenter.enabledKey) private var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Notifications", isOn: $enabled)
            Text(status).hiveFont(.caption).foregroundStyle(.secondary)
            if push.authorization == .denied {
                Button("Open iOS Settings") { push.openSystemSettings() }
            }
        }
        .task { await push.refreshAuthorization() }
        .onChange(of: enabled) { _, on in Task { await push.setEnabled(on, store: store) } }
    }

    private var status: String {
        if !enabled { return "Off. You won’t be told when a new reply needs you." }
        switch push.authorization {
        case .authorized, .provisional, .ephemeral: return "Allowed. You’ll be told when a new reply needs you."
        case .denied: return "Denied in iOS. Open Settings › Notifications › Hive 2 and allow notifications."
        default: return store.scope == nil ? "Connect to Buzz first; iOS will then ask for permission." : "iOS hasn’t asked yet."
        }
    }
}

/// Schedules a local notification when the user leaves Hive while a reply,
/// quick choice, or approval is still waiting on Face ID (or fails in background),
/// and clears it automatically when they return or the send finishes.
@MainActor
final class PendingSendNudgeCenter {
    static let shared = PendingSendNudgeCenter()

    private var tracker = PendingSendNudge.Tracker()
    private var submitBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidEnterBackground() }
            }
        )
        observers.append(
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidBecomeActive() }
            }
        )
    }

    @discardableResult
    func begin(kind: PendingSendNudge.Kind, rootId: String?) -> UUID {
        tracker.begin(kind: kind, rootId: rootId)
    }

    func markSubmitting(_ id: UUID) {
        tracker.markSubmitting(id)
    }

    func markInterruptedByLeave(_ id: UUID) {
        tracker.markInterruptedByLeave(id)
    }

    func cancel(_ id: UUID) {
        if tracker.cancel(id) {
            clearNotification()
        }
        endSubmitBackgroundTaskIfIdle()
    }

    func complete(_ id: UUID) {
        if tracker.complete(id) {
            clearNotification()
        }
        endSubmitBackgroundTaskIfIdle()
    }

    func fail(_ id: UUID) {
        let action = tracker.fail(id, state: currentLifecycleState)
        if case .scheduleNudgeNow(let payload) = action {
            scheduleNotification(payload, delay: 0)
        }
        endSubmitBackgroundTaskIfIdle()
    }

    private var currentLifecycleState: PendingSendNudge.LifecycleState {
        switch UIApplication.shared.applicationState {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .inactive
        }
    }

    private var notificationsEnabledInApp: Bool {
        if UserDefaults.standard.object(forKey: PushCenter.enabledKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: PushCenter.enabledKey)
    }

    private func handleDidEnterBackground() {
        switch tracker.didEnterBackground() {
        case .none:
            break
        case .scheduleNudge(let payload, let delay):
            scheduleNotification(payload, delay: delay)
        case .keepAliveForSubmitting:
            beginSubmitBackgroundTask()
        }
    }

    private func handleDidBecomeActive() {
        if tracker.didBecomeActive() {
            clearNotification()
        }
        endSubmitBackgroundTask()
    }

    private func beginSubmitBackgroundTask() {
        guard submitBackgroundTask == .invalid else { return }
        submitBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "hive.pending-send-submit") { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let payload = self.tracker.backgroundTaskExpired() {
                    self.scheduleNotification(payload, delay: 0)
                }
                self.endSubmitBackgroundTask()
            }
        }
    }

    private func endSubmitBackgroundTaskIfIdle() {
        if !tracker.hasSubmittingEntries {
            endSubmitBackgroundTask()
        }
    }

    private func endSubmitBackgroundTask() {
        guard submitBackgroundTask != .invalid else { return }
        let taskId = submitBackgroundTask
        submitBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(taskId)
    }

    private func scheduleNotification(_ payload: PendingSendNudge.NotificationContent, delay: TimeInterval) {
        guard notificationsEnabledInApp else { return }
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = UNNotificationSound(named: UNNotificationSoundName(PushSound.needsYou))
        content.userInfo = payload.userInfo

        let trigger: UNNotificationTrigger? = delay > 0
            ? UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            : nil
        let request = UNNotificationRequest(
            identifier: PendingSendNudge.notificationIdentifier,
            content: content,
            trigger: trigger
        )

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "hive.pending-send-nudge") {
            let expired = bgTask
            bgTask = .invalid
            if expired != .invalid {
                UIApplication.shared.endBackgroundTask(expired)
            }
        }
        UNUserNotificationCenter.current().add(request) { _ in
            DispatchQueue.main.async {
                let finished = bgTask
                bgTask = .invalid
                if finished != .invalid {
                    UIApplication.shared.endBackgroundTask(finished)
                }
            }
        }
    }

    private func clearNotification() {
        let center = UNUserNotificationCenter.current()
        let ids = [PendingSendNudge.notificationIdentifier]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}

#endif
