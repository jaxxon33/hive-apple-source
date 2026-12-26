import Foundation

struct UsagePayload: Decodable {
    let refreshedAt: String
    let cacheSeconds: Int
    let providers: [UsageProvider]

    var headerProviders: [UsageProvider] {
        providers.filter { $0.status == "ok" }
    }
}

struct UsageProvider: Decodable, Identifiable {
    let id: String
    let label: String
    let status: String
    let scope: String
    let note: String
    let metrics: [UsageMetric]

    var title: String {
        switch id {
        case "claude-code": return "Claude"
        case "codex": return "Codex"
        case "cursor": return "Cursor"
        case "cursor-grok-bot": return "Grok Bot"
        case "antigravity": return "Antigravity"
        default: return label
        }
    }

    /// The home-screen meter: the provider's longest metered period.
    var headline: UsageMetric? {
        let preferred: [String]
        switch id {
        // Cursor Models (Auto) is the main bucket; Other Models is detail-only.
        case "cursor": preferred = ["Cursor Models", "Other Models"]
        case "cursor-grok-bot": preferred = ["Weekly", "Model-cost equivalent", "Included-plan usage", "Events"]
        default:
            var longest: UsageMetric?
            for metric in metrics where metric.unit == "percent" {
                guard let seconds = metric.windowSeconds, seconds > 0 else { continue }
                // First wins on ties, so "Weekly" beats "Weekly · Opus".
                if seconds > (longest?.windowSeconds ?? 0) { longest = metric }
            }
            if let longest { return longest }
            preferred = ["1wk window", "Weekly", "5h window", "Month to date"]
        }
        return preferred.compactMap { label in metrics.first { $0.label == label } }.first ?? metrics.first
    }

    static let alertPercent = 80.0

    /// Other percent meters at 80%+ (e.g. a 5h window), highest first.
    func secondaryAlerts(at now: Date) -> [UsageMetric] {
        let main = headline?.label
        return metrics.filter { metric in
            guard metric.label != main, metric.unit == "percent", metric.value >= Self.alertPercent else { return false }
            guard let reset = metric.resetsAt.flatMap(Dates.parse) else { return true }
            return reset > now
        }.sorted { $0.value > $1.value }
    }

    // A healthy short window must never hide an exhausted weekly bucket.
    func exhausted(at now: Date) -> Bool {
        metrics.contains { metric in
            guard metric.unit == "percent", metric.value >= 100 else { return false }
            guard let reset = metric.resetsAt.flatMap(Dates.parse) else { return true }
            return reset > now
        }
    }
}

struct UsageMetric: Decodable {
    let label: String
    let value: Double
    let unit: String
    let resetsAt: String?
    let startsAt: String?
    let windowSeconds: Double?

    var usedPercent: Double? { unit == "percent" ? min(100, max(0, value)) : nil }

    /// "5h window" -> "5h", "Weekly · Opus" -> "Opus", "Other Models" -> "Other".
    var shortLabel: String {
        if let sub = label.components(separatedBy: " · ").dropFirst().first { return sub }
        var short = label
        for suffix in [" window", " Models"] where short.hasSuffix(suffix) { short.removeLast(suffix.count) }
        return short
    }

    var formatted: String {
        if let usedPercent { return "\(Int(usedPercent.rounded()))% used" }
        if unit == "usd" { return value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))) + " used" }
        return "\(value.formatted()) \(unit) used"
    }

    // Same window/pacing rules as Buzz UI's lib/buzz/usage-pace.ts.
    func pace(at now: Date) -> UsagePace? {
        guard let used = usedPercent, let seconds = windowSeconds, seconds > 0,
              let reset = resetsAt.flatMap(Dates.parse) else { return nil }
        let start = startsAt.flatMap(Dates.parse)
        let explicit = start.map { $0 < reset } ?? false
        let fraction = explicit
            ? now.timeIntervalSince(start!) / reset.timeIntervalSince(start!)
            : (seconds - reset.timeIntervalSince(now)) / seconds
        guard fraction > 0, explicit || fraction >= 0.01 else { return nil }
        let elapsed = min(100, max(0, fraction * 100))
        let projected = min(999, (used / elapsed * 100).rounded())
        let reliable = elapsed >= 10
        let level: UsageLevel
        if projected >= 125 { level = reliable ? .critical : .over }
        else if used > elapsed + 8 { level = .over }
        else if used < elapsed - 8 { level = .under }
        else { level = .onTrack }
        return UsagePace(elapsed: elapsed, projected: projected, reliable: reliable, level: level)
    }

    func level(at now: Date) -> UsageLevel {
        pace(at: now)?.level ?? (unit == "percent" && value >= 90 ? .critical : .none)
    }

    /// From here the chip also shows when the quota resets. The colour stays
    /// on pace: high usage is normal up to the window reset.
    static let nearlyUsed = 90.0

    func resetCountdown(at now: Date) -> String? {
        guard let reset = resetsAt.flatMap(Dates.parse) else { return nil }
        guard reset > now else { return "Reset due" }
        let minutes = Int(reset.timeIntervalSince(now) / 60)
        if minutes == 0 { return "<1m" }
        if minutes >= 1440 { return "\(minutes / 1440)d \((minutes % 1440) / 60)h" }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}

enum UsageLevel {
    case under, onTrack, over, critical, none

    var title: String {
        switch self {
        case .under: return "Well under pace"
        case .onTrack: return "On track"
        case .over: return "Ahead of pace"
        case .critical: return "Likely to exhaust early"
        case .none: return "No pace signal"
        }
    }
}

struct UsagePace {
    let elapsed: Double
    let projected: Double
    let reliable: Bool
    let level: UsageLevel
}

/// One agent's quota pool, from `GET /api/agent-tiles`.
struct AgentQuota: Decodable, Equatable {
    let pubkey: String
    let pool: String
    let poolTitle: String
    let free: Bool
    let left: Double?
    let blocked: Bool
    let resetsAt: String?
    /// Length of the window `left` reads; drives the pace tick. Older servers omit it.
    var windowSeconds: Double? = nil
    let small: Bool
}

struct AgentTilesPayload: Decodable, Equatable {
    let agents: [AgentQuota]
    /// The owner's messages from the last 30 days that tag each pubkey.
    let uses: [String: Int]

    func quota(for pubkey: String) -> AgentQuota? {
        let key = pubkey.lowercased()
        return agents.first { $0.pubkey == key }
    }
}

/// What the ring round an agent's badge shows: the
/// share of its pool already used, like the Quota Monitor bars, with a white
/// tick at how far through the window we are (`pace`, 0–1, when known).
/// A red ring while the pool is blocked. Free local models and unknown pools
/// have no ring.
enum TileRing: Equatable {
    case used(fraction: Double, pace: Double?, label: String)
    case blocked(label: String)

    var label: String {
        switch self {
        case .used(_, _, let label), .blocked(let label): return label
        }
    }

    init?(_ quota: AgentQuota?, at now: Date) {
        guard let quota, !quota.free else { return nil }
        let reset = quota.resetsAt.flatMap(Dates.parse)
        let until = { (date: Date) in
            UsageMetric(label: "", value: 0, unit: "percent", resetsAt: quota.resetsAt, startsAt: nil, windowSeconds: nil)
                .resetCountdown(at: date)
        }
        if quota.blocked {
            // Past its reset the reading is stale until the next refresh.
            if let reset, reset <= now { return nil }
            let back = reset != nil ? until(now) : nil
            self = .blocked(label: "\(quota.poolTitle): out of quota" + (back.map { ", back in \($0)" } ?? ""))
            return
        }
        guard let raw = quota.left, raw.isFinite else { return nil }
        let used = 100 - min(100, max(0, raw))
        let live = reset.map { $0 > now } == true
        let resets = live ? until(now) : nil
        let pace = live
            ? UsageMetric(label: "", value: used, unit: "percent", resetsAt: quota.resetsAt, startsAt: nil,
                          windowSeconds: quota.windowSeconds).pace(at: now).map { $0.elapsed / 100 }
            : nil
        let title = quota.poolTitle + (quota.small ? " (small pool)" : "")
        self = .used(fraction: used / 100, pace: pace,
                     label: "\(title): \(Int(used.rounded()))% used" + (resets.map { ", resets in \($0)" } ?? ""))
    }
}

struct Gx10Activity: Decodable {
    let ok: Bool
    let cpuPercent: Double?
    let gpuPercent: Double?
    let collectedAt: String?
    let stale: Bool
    let error: String?

    func gpuUsage(at now: Date) -> Double? {
        guard isFresh(at: now), let value = gpuPercent, value.isFinite else { return nil }
        return min(100, max(0, value))
    }

    func isFresh(at now: Date) -> Bool {
        guard ok, !stale, error == nil, let collectedAt, let date = Dates.parse(collectedAt) else { return false }
        return now.timeIntervalSince(date) <= 15
    }
}
