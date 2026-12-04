import Foundation

struct UsagePayload: Decodable {
    let refreshedAt: String
    let cacheSeconds: Int
    let providers: [UsageProvider]

    var headerProviders: [UsageProvider] {
        let order = ["claude-code", "codex", "cursor", "cursor-grok-bot", "antigravity"]
        return providers.filter { $0.status == "ok" && order.contains($0.id) }
            .sorted { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! }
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
    var exhausted: Bool { metrics.contains { $0.unit == "percent" && $0.value >= 100 } }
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
    /// on pace: Paul uses every last token (2026-10-09).
    static let nearlyUsed = 90.0

    func resetCountdown(at now: Date) -> String? {
        guard let reset = resetsAt.flatMap(Dates.parse) else { return nil }
        let minutes = Int(max(0, reset.timeIntervalSince(now)) / 60)
        if minutes == 0 { return "Reset due" }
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
