import Foundation

/// Sequence push and deep-link opens in a single window. Returning to the same
/// screen must not revive an earlier request that was waiting for a refresh.
struct PendingThreadOpen {
    private var current: UUID?

    mutating func begin() -> UUID {
        let token = UUID()
        current = token
        return token
    }

    mutating func invalidate() { current = nil }
    func accepts(_ token: UUID) -> Bool { current == token }
}

/// Hive 2 push notifications: the pieces that need no UIKit, so they can be
/// unit tested. See docs/PUSH.md for the hive-api contract.
enum PushToken {
    /// APNs hands over raw bytes; hive-api wants lowercase hex.
    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

enum PushEnvironment: String {
    case sandbox
    case production

    /// Debug builds are what we install and carry the development aps-environment.
    static var current: PushEnvironment {
        #if DEBUG
        return .sandbox
        #else
        return .production
        #endif
    }
}

/// Body of POST /api/push/register.
struct PushRegistration: Equatable {
    let token: String
    let environment: PushEnvironment
    let deviceName: String

    var body: [String: Any] {
        ["token": token, "environment": environment.rawValue, "deviceName": deviceName]
    }

    /// Body of POST /api/push/unregister.
    static func unregisterBody(token: String) -> [String: Any] { ["token": token] }
}

/// What a push payload asks the app to open.
enum PushPayload {
    /// The thread root id from `rootId`, falling back to `aps.thread-id`.
    /// Nil for badge-only pushes and anything that is not a hex id, since the
    /// id goes straight into a request path.
    static func rootId(_ userInfo: [AnyHashable: Any]) -> String? {
        let aps = userInfo["aps"] as? [String: Any]
        let candidate = (userInfo["rootId"] as? String) ?? (aps?["thread-id"] as? String)
        guard let id = candidate, (1...128).contains(id.count),
              id.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return id
    }
}

enum PushForeground {
    enum Presentation: Equatable { case bannerAndSound, bannerOnly, listOnly }

    /// Don't interrupt the thread currently being read. When in-app chimes (or
    /// voice mode) handle foreground audio, omit the push sound so tones never
    /// double-fire.
    static func presentation(rootId: String?, viewing: String?, suppressSound: Bool = false) -> Presentation {
        if let rootId, rootId == viewing { return .listOnly }
        return suppressSound ? .bannerOnly : .bannerAndSound
    }
}

/// Settle / Snooze buttons on a thread notification (also shown on Apple Watch).
/// Bundled lock-screen notification sound filenames referenced by hive-api APNs payloads.
enum PushSound {
    static let needsYou = "hive_needs_you.wav"
    static let done = "hive_done.wav"
    static let allBundled = [needsYou, done]
}

enum PushAction {
    static let category = "HIVE_THREAD"
    static let settle = "HIVE_SETTLE"
    static let snoozeHour = "HIVE_SNOOZE_1H"

    /// What the buttons act on: the thread, and the message the alert was
    /// about, so Settle never covers a newer reply the owner hasn't seen.
    struct Target: Equatable {
        let rootId: String
        let lastId: String
        let lastAt: String
    }

    static func target(_ userInfo: [AnyHashable: Any]) -> Target? {
        guard let rootId = PushPayload.rootId(userInfo),
              let lastId = userInfo["lastId"] as? String, lastId.count == 64,
              lastId.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let lastAt = userInfo["lastAt"] as? String, !lastAt.isEmpty else { return nil }
        return Target(rootId: rootId, lastId: lastId, lastAt: lastAt)
    }
}

/// Pure policy for the local "Message not sent" notification shown on iOS when
/// someone leaves Hive before Face ID completes (or while a send fails in the background).
enum PendingSendNudge {
    static let notificationIdentifier = "hive.pending-send-nudge"
    static let backgroundNudgeDelay: TimeInterval = 1.0
    static let inactiveFailureGraceWindow: TimeInterval = 10.0

    enum Kind: String, Equatable, Sendable {
        case reply
        case quickChoice
        case approval
    }

    enum Reason: Equatable, Sendable {
        case awaitingAuth
        case submitFailed
    }

    enum LifecycleState: Equatable, Sendable {
        case active
        case inactive
        case background
    }

    struct NotificationContent: Equatable, Sendable {
        let title: String
        let body: String
        let rootId: String?

        var userInfo: [String: String] {
            guard let rootId else { return [:] }
            return ["rootId": rootId]
        }

        static func make(kind: Kind, reason: Reason, rootId: String?) -> NotificationContent {
            let validRoot = rootId.flatMap { PushPayload.rootId(["rootId": $0]) }
            let title: String
            let body: String
            switch (kind, reason) {
            case (.reply, .awaitingAuth):
                title = "Message not sent"
                body = "Open Hive to finish sending with Face ID."
            case (.quickChoice, .awaitingAuth):
                title = "Choice not sent"
                body = "Open Hive to confirm with Face ID."
            case (.approval, .awaitingAuth):
                title = "Approval not sent"
                body = "Open Hive to confirm with Face ID."
            case (.reply, .submitFailed):
                title = "Message not sent"
                body = "Your draft is saved. Open Hive to retry."
            case (.quickChoice, .submitFailed):
                title = "Choice not sent"
                body = "Open Hive to retry."
            case (.approval, .submitFailed):
                title = "Approval not sent"
                body = "Open Hive to retry."
            }
            return NotificationContent(title: title, body: body, rootId: validRoot)
        }
    }

    static func isPendingSendNudge(identifier: String) -> Bool {
        identifier == notificationIdentifier
    }

    struct Tracker: Equatable, Sendable {
        enum Phase: Equatable, Sendable {
            case awaitingAuth
            case submitting
            case failedWhileInactive(Date)
            case interruptedByLeave(Date)
        }

        struct Entry: Equatable, Sendable {
            let id: UUID
            let kind: Kind
            let rootId: String?
            var phase: Phase
        }

        enum BackgroundAction: Equatable, Sendable {
            case none
            case scheduleNudge(NotificationContent, delay: TimeInterval)
            case keepAliveForSubmitting
        }

        enum FailureAction: Equatable, Sendable {
            case none
            case scheduleNudgeNow(NotificationContent)
        }

        private(set) var entries: [Entry] = []
        private(set) var nudgeScheduled = false

        var hasSubmittingEntries: Bool {
            entries.contains { $0.phase == .submitting }
        }

        @discardableResult
        mutating func begin(id: UUID = UUID(), kind: Kind, rootId: String?) -> UUID {
            entries.append(Entry(id: id, kind: kind, rootId: rootId, phase: .awaitingAuth))
            return id
        }

        mutating func markSubmitting(_ id: UUID) {
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            if entries[index].phase == .awaitingAuth {
                entries[index].phase = .submitting
            }
        }

        mutating func markInterruptedByLeave(_ id: UUID, at now: Date = Date()) {
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            if entries[index].phase == .awaitingAuth {
                entries[index].phase = .interruptedByLeave(now)
            }
        }

        /// Remove a cancelled send. Returns true when no tracked sends remain and any
        /// scheduled/delivered unsent nudge should be cleared.
        @discardableResult
        mutating func cancel(_ id: UUID) -> Bool {
            entries.removeAll { $0.id == id }
            if entries.isEmpty {
                nudgeScheduled = false
                return true
            }
            return false
        }

        /// Mark a send complete. Returns true when no tracked sends remain and any
        /// scheduled/delivered unsent nudge should be cleared.
        @discardableResult
        mutating func complete(_ id: UUID) -> Bool {
            entries.removeAll { $0.id == id }
            if entries.isEmpty {
                nudgeScheduled = false
                return true
            }
            return false
        }

        mutating func fail(_ id: UUID, state: LifecycleState, at now: Date = Date()) -> FailureAction {
            pruneExpiredInactive(at: now)
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return .none }
            let entry = entries[index]
            switch state {
            case .active:
                entries.remove(at: index)
                return .none
            case .inactive:
                entries[index].phase = .failedWhileInactive(now)
                return .none
            case .background:
                entries.remove(at: index)
                guard !nudgeScheduled else { return .none }
                nudgeScheduled = true
                let reason: Reason = entry.phase == .submitting ? .submitFailed : .awaitingAuth
                return .scheduleNudgeNow(.make(kind: entry.kind, reason: reason, rootId: entry.rootId))
            }
        }

        mutating func didEnterBackground(at now: Date = Date()) -> BackgroundAction {
            pruneExpiredInactive(at: now)
            let awaiting = entries.last { entry in
                switch entry.phase {
                case .awaitingAuth, .failedWhileInactive, .interruptedByLeave:
                    return true
                case .submitting:
                    return false
                }
            }
            if let chosen = awaiting {
                nudgeScheduled = true
                return .scheduleNudge(
                    .make(kind: chosen.kind, reason: .awaitingAuth, rootId: chosen.rootId),
                    delay: PendingSendNudge.backgroundNudgeDelay
                )
            }
            if hasSubmittingEntries {
                return .keepAliveForSubmitting
            }
            return .none
        }

        mutating func backgroundTaskExpired() -> NotificationContent? {
            guard !nudgeScheduled,
                  let chosen = entries.last(where: { $0.phase == .submitting }) else { return nil }
            nudgeScheduled = true
            return .make(kind: chosen.kind, reason: .submitFailed, rootId: chosen.rootId)
        }

        /// Returning to Hive clears any transient inactive failures and any unsent nudge.
        @discardableResult
        mutating func didBecomeActive() -> Bool {
            entries.removeAll { entry in
                switch entry.phase {
                case .failedWhileInactive, .interruptedByLeave: return true
                case .awaitingAuth, .submitting: return false
                }
            }
            nudgeScheduled = false
            return true
        }

        private mutating func pruneExpiredInactive(at now: Date) {
            entries.removeAll { entry in
                switch entry.phase {
                case .failedWhileInactive(let when), .interruptedByLeave(let when):
                    let elapsed = now.timeIntervalSince(when)
                    return elapsed < 0 || elapsed > PendingSendNudge.inactiveFailureGraceWindow
                case .awaitingAuth, .submitting:
                    return false
                }
            }
        }
    }
}
