import Foundation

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
enum PushAction {
    static let category = "HIVE_THREAD"
    static let settle = "HIVE_SETTLE"
    static let snoozeHour = "HIVE_SNOOZE_1H"

    /// What the buttons act on: the thread, and the message the alert was
    /// about, so Settle never covers a newer reply Paul hasn't seen.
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
