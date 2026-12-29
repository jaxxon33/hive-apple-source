import Foundation

// Logic for the iPhone "Needs you" widget (also shown on the CarPlay dashboard).
// Foundation only: the app writes the snapshot, the widget extension reads it, and the
// tvOS and macOS targets compile this file because they take all of Sources.
// The shared container holds snapshot data only. Never put tokens or keys in it.

enum NeedsYouShared {
    static let appGroup = "group.au.net.x.hive2pad"
    static let fileName = "needs-you-snapshot.json"
    static let widgetKind = "Hive2NeedsYou"
}

/// The snapshot file in the App Group container. `directory` is injectable for tests.
struct NeedsYouStore {
    var directory: URL?

    init(directory: URL?) { self.directory = directory }

    /// The App Group container, or nil when the entitlement is missing.
    static var shared: NeedsYouStore {
        NeedsYouStore(directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NeedsYouShared.appGroup))
    }

    private var file: URL? { directory?.appendingPathComponent(NeedsYouShared.fileName) }

    func read() -> WatchSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? WatchSnapshot.decode(data)
    }

    /// Always stores the latest snapshot so the data age stays true. Returns true when the
    /// items differ from what was stored before, which is when the widget needs a reload.
    @discardableResult
    func write(_ snapshot: WatchSnapshot) -> Bool {
        guard let file, let data = try? snapshot.encoded() else { return false }
        let changed = read()?.items != snapshot.items
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            return false
        }
        return changed
    }
}

enum NeedsYouLink {
    static let scheme = "hive2"
    /// Many apps only make https links tappable. Keep in step with Associated Domains in
    /// Hive2Pad.entitlements and the site's apple-app-site-association file.
    static let webHost = "x.net.au"
    static let webPath = "/hive/thread/"

    /// Opens the app on a thread; the bare app URL when there is none.
    static func url(rootId: String?) -> URL {
        guard let rootId, !rootId.isEmpty else { return URL(string: "\(scheme)://home")! }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "thread"
        parts.path = "/" + rootId
        return parts.url ?? URL(string: "\(scheme)://home")!
    }

    /// The thread a `hive2://thread/<id>` or `https://x.net.au/hive/thread/<id>` link
    /// points at, or nil for any other URL.
    static func rootId(from url: URL) -> String? {
        if url.scheme?.lowercased() == "https" { return webRootId(from: url) }
        guard url.scheme == scheme, url.host == "thread" else { return nil }
        let id = String(url.path.dropFirst())
        return id.isEmpty ? nil : id
    }

    /// Web links come from anywhere, so only a full thread id counts.
    private static func webRootId(from url: URL) -> String? {
        guard url.host?.lowercased() == webHost, url.path.hasPrefix(webPath) else { return nil }
        let id = url.path.dropFirst(webPath.count).lowercased()
        guard id.utf8.count == 64, id.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return id
    }
}

enum NeedsYouUrgency: Equatable {
    case ask, other, done
}

/// What the widget shows for one moment in time.
struct NeedsYouSummary: Equatable {
    var count: Int
    var top: WatchItem?
    var ageText: String
    var isStale: Bool

    static let staleAfter: TimeInterval = 30 * 60
    static let lineLength = 80
    static let emptyText = "Nothing needs you"
    static let missingText = "Open Hive to sync"

    init(snapshot: WatchSnapshot, now: Date) {
        count = snapshot.items.count
        top = Self.pickTop(snapshot.items)
        ageText = Self.ageText(snapshot.fetchedAt, now: now)
        isStale = Self.isStale(snapshot.fetchedAt, now: now)
    }

    /// Asks first, then other needs, then done reports; longest waiting first within a rank.
    /// Items that tie keep snapshot order.
    static func pickTop(_ items: [WatchItem]) -> WatchItem? {
        func rank(_ item: WatchItem) -> Int { item.isAsk ? 0 : (item.reportKind == "done" ? 2 : 1) }
        func since(_ item: WatchItem) -> Date { waitStart(item) ?? .distantFuture }
        return items.enumerated().min { a, b in
            let (ra, rb) = (rank(a.element), rank(b.element))
            if ra != rb { return ra < rb }
            let (sa, sb) = (since(a.element), since(b.element))
            if sa != sb { return sa < sb }
            return a.offset < b.offset
        }?.element
    }

    static func urgency(_ item: WatchItem) -> NeedsYouUrgency {
        item.isAsk ? .ask : (item.reportKind == "done" ? .done : .other)
    }

    static func waitStart(_ item: WatchItem) -> Date? {
        Dates.parse(item.waitingSince ?? item.lastAt)
    }

    /// "12m", "3h", "2d"; empty when the time cannot be read.
    static func waitText(_ item: WatchItem, now: Date) -> String {
        guard let start = waitStart(item) else { return "" }
        let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        return "\(minutes / 1440)d"
    }

    /// "as of 5m ago", or "as of just now" in the first minute.
    static func ageText(_ fetchedAt: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(fetchedAt) / 60))
        if minutes < 1 { return "as of just now" }
        if minutes < 60 { return "as of \(minutes)m ago" }
        if minutes < 60 * 24 { return "as of \(minutes / 60)h ago" }
        return "as of \(minutes / 1440)d ago"
    }

    static func isStale(_ fetchedAt: Date, now: Date) -> Bool { now.timeIntervalSince(fetchedAt) > staleAfter }

    /// "3 need you" / "1 needs you" / "Nothing needs you".
    var headline: String {
        switch count {
        case 0: return Self.emptyText
        case 1: return "1 needs you"
        default: return "\(count) need you"
        }
    }

    /// Age, with the stale warning when the data is old.
    var footer: String { isStale ? "Stale, \(ageText)" : ageText }

    /// One short line about the top item: its latest text, else its title.
    static func shortLine(_ item: WatchItem) -> String {
        let source = item.text.isEmpty ? item.title : item.text
        let flat = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > lineLength ? String(flat.prefix(lineLength - 1)) + "…" : flat
    }
}
