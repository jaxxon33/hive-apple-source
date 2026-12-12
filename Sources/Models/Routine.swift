#if HIVE2
import Foundation

/// A routine: a scheduled Buzz workflow (kind 30620) that posts one message,
/// usually `@Agent do this`, into a project on a schedule. hive-api lists them
/// (`GET /api/routines`); the app creates, pauses and deletes them by
/// publishing owner-signed events straight to the relay.
struct RoutinesResponse: Decodable { let routines: [Routine] }

/// `GET /api/routines/{id}`: one routine id looked up exactly.
/// `none` never signed, `live`, `deleted` (signed once, gone) or `taken` (another key).
struct RoutineLookup: Decodable, Equatable {
    let id: String
    let state: String
}

struct Routine: Decodable, Identifiable, Equatable {
    struct Run: Decodable, Equatable {
        let status: String
        let result: String
        let startedAt: String?
        let error: String?
        let messageId: String?
        let replies: Int?
    }
    let id: String
    let name: String
    let ownerPubkey: String
    let channelId: String?
    let channelName: String?
    let text: String?
    let cron: String?
    let interval: String?
    let description: String?
    /// The agent Hive recorded for this routine (`agent=<hex>`); only its reply counts as Answered.
    let agentPubkey: String?
    let enabled: Bool
    let editable: Bool
    let revision: String?
    let nextRunAt: String?
    let updatedAt: String?
    let lastRun: Run?

    /// The schedule Hive wrote, when this routine came from Hive.
    var schedule: RoutineSchedule? { RoutineSchedule(description: description) }

    var resultLabel: String {
        switch lastRun?.result {
        case nil: return "Not run yet"
        case "ok": return "Answered"
        case "waiting": return "Waiting for reply"
        case "noReply": return "No reply"
        case "running": return "Running"
        case "failed": return "Failed"
        default: return "Unknown"
        }
    }

    /// Plain-words schedule in the routine's own time zone.
    var scheduleLabel: String {
        if let schedule { return schedule.summary }
        if let cron { return "Cron \(cron) (UTC)" }
        if let interval { return "Every \(interval)" }
        return "Unknown schedule"
    }

    /// True when daylight saving moved the local time this routine was set for.
    func drifted(now: Date = Date()) -> Bool {
        guard let schedule, schedule.repeatKind != .hours, let cron else { return false }
        return schedule.trigger(now: now).cron != cron
    }
}

enum RoutineRepeat: String, Codable, CaseIterable, Identifiable {
    case daily, days, hours
    var id: String { rawValue }
    var title: String {
        switch self {
        case .daily: return "Every day"
        case .days: return "Chosen days"
        case .hours: return "Every few hours"
        }
    }
}

/// What the owner picked, in local time. The relay only knows UTC, so the
/// local intent is stored in the workflow description and the cron is
/// recomputed when daylight saving changes the offset.
struct RoutineSchedule: Equatable, Codable {
    static let dayNames = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
    static let shortDays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let marker = "hive-routine v1"

    var repeatKind: RoutineRepeat = .daily
    var hour = 7
    var minute = 0
    /// 0 = Sunday … 6 = Saturday, local.
    var days: Set<Int> = [1, 2, 3, 4, 5]
    var everyHours = 6
    var timeZoneId = TimeZone.current.identifier

    init() {}

    var timeZone: TimeZone { TimeZone(identifier: timeZoneId) ?? .current }

    var isValid: Bool {
        switch repeatKind {
        case .daily: return (0..<24).contains(hour) && (0..<60).contains(minute)
        case .days: return !days.isEmpty && days.allSatisfy { (0..<7).contains($0) } && (0..<24).contains(hour) && (0..<60).contains(minute)
        case .hours: return (1...24).contains(everyHours)
        }
    }

    /// The UTC trigger for the relay. Uses the offset in force at the next
    /// local occurrence, so a routine set the day before a clock change is right.
    func trigger(now: Date = Date()) -> (cron: String?, interval: String?) {
        if repeatKind == .hours { return (nil, "\(everyHours)h") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var parts = calendar.dateComponents([.year, .month, .day], from: now)
        parts.hour = hour; parts.minute = minute; parts.second = 0
        var next = calendar.date(from: parts) ?? now
        if next <= now { next = calendar.date(byAdding: .day, value: 1, to: next) ?? next }
        if repeatKind == .days {
            // The first run is the next chosen day, which may be after a clock change.
            for _ in 0..<7 where !days.contains(calendar.component(.weekday, from: next) - 1) {
                next = calendar.date(byAdding: .day, value: 1, to: next) ?? next
            }
        }
        let offsetMinutes = timeZone.secondsFromGMT(for: next) / 60
        let local = hour * 60 + minute
        let utc = local - offsetMinutes
        let shift = Int((Double(utc) / 1440).rounded(.down))
        let utcOfDay = ((utc % 1440) + 1440) % 1440
        let dayField: String
        if repeatKind == .daily {
            dayField = "*"
        } else {
            dayField = days.map { (($0 + shift) % 7 + 7) % 7 }.sorted().map { Self.dayNames[$0] }.joined(separator: ",")
        }
        return ("\(utcOfDay % 60) \(utcOfDay / 60) * * \(dayField)", nil)
    }

    /// Stored in the workflow so other devices can show and fix the local time.
    var description: String {
        switch repeatKind {
        case .hours:
            return "\(Self.marker) repeat=hours every=\(everyHours)"
        case .daily, .days:
            var text = "\(Self.marker) repeat=\(repeatKind.rawValue) tz=\(timeZoneId) at=\(String(format: "%02d:%02d", hour, minute))"
            if repeatKind == .days { text += " days=" + days.sorted().map { Self.dayNames[$0] }.joined(separator: ",") }
            return text
        }
    }

    init?(description: String?) {
        guard let description, description.hasPrefix(Self.marker + " ") else { return nil }
        var fields: [String: String] = [:]
        for part in description.dropFirst(Self.marker.count + 1).split(separator: " ") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { fields[pair[0]] = pair[1] }
        }
        guard let kind = fields["repeat"].flatMap(RoutineRepeat.init(rawValue:)) else { return nil }
        repeatKind = kind
        if kind == .hours {
            guard let every = fields["every"].flatMap(Int.init) else { return nil }
            everyHours = every
        } else {
            guard let zone = fields["tz"], TimeZone(identifier: zone) != nil,
                  let at = fields["at"]?.split(separator: ":").compactMap({ Int($0) }), at.count == 2 else { return nil }
            timeZoneId = zone; hour = at[0]; minute = at[1]
            if kind == .days {
                let picked = (fields["days"] ?? "").split(separator: ",").compactMap { Self.dayNames.firstIndex(of: String($0)) }
                days = Set(picked)
            }
        }
        guard isValid else { return nil }
    }

    var timeLabel: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: minute)) ?? Date()
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    var summary: String {
        let zone = timeZoneId == TimeZone.current.identifier ? "" : " (\(timeZoneId))"
        switch repeatKind {
        case .hours: return everyHours == 1 ? "Every hour" : "Every \(everyHours) hours"
        case .daily: return "Every day at \(timeLabel)\(zone)"
        case .days:
            let sorted = days.sorted()
            let names = sorted == [1, 2, 3, 4, 5] ? "Weekdays" : sorted.map { Self.shortDays[$0] }.joined(separator: ", ")
            return "\(names) at \(timeLabel)\(zone)"
        }
    }
}

/// The YAML and events Hive publishes for a routine. One recipe shape only.
enum RoutineEvents {
    static let kind = 30620

    /// A YAML double-quoted scalar. JSON string escapes are valid YAML.
    static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }

    /// The message each run posts. The agent's exact display name is what
    /// the relay matches to wake it.
    static func message(agentName: String, task: String) -> String {
        "@\(agentName) \(task.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    /// The stored description: the local schedule plus `agent=<hex>`, so the
    /// listing can tell the agent's reply from a person's.
    static func description(schedule: RoutineSchedule, agentPubkey: String?) -> String {
        guard let agentPubkey, NostrIdentity.validPubkey(agentPubkey) else { return schedule.description }
        return schedule.description + " agent=\(agentPubkey)"
    }

    /// The step id names the agent (`ask_` + its first 60 hex; the relay caps
    /// step ids at 64 chars). The relay copies the executed step id into each
    /// run, so the listing knows which agent that run was sent to, even after
    /// the routine is edited.
    static func stepId(agentPubkey: String?) -> String {
        guard let agentPubkey, NostrIdentity.validPubkey(agentPubkey) else { return "ask" }
        return "ask_" + agentPubkey.lowercased().prefix(60)
    }

    static func yaml(name: String, text: String, schedule: RoutineSchedule, agentPubkey: String?, enabled: Bool, now: Date = Date()) -> String {
        let trigger = schedule.trigger(now: now)
        var lines = [
            "name: \(quoted(name))",
            "description: \(quoted(description(schedule: schedule, agentPubkey: agentPubkey)))",
            "enabled: \(enabled)",
            "trigger:",
            "  on: schedule",
        ]
        if let cron = trigger.cron { lines.append("  cron: \(quoted(cron))") }
        if let interval = trigger.interval { lines.append("  interval: \(quoted(interval))") }
        lines += ["steps:", "  - id: \(stepId(agentPubkey: agentPubkey))", "    action: send_message", "    text: \(quoted(text))"]
        return lines.joined(separator: "\n") + "\n"
    }

    static func definitionTags(id: String, channelId: String, revision: String?) -> [[String]] {
        var tags = [["d", id], ["h", channelId]]
        if let revision { tags.append(["expected-revision", revision]) }
        return tags
    }

    static func deletionTags(owner: String, id: String) -> [[String]] {
        [["a", "\(kind):\(owner):\(id)"]]
    }

    /// A short default name from the task text.
    static func defaultName(task: String) -> String {
        let words = task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
        return words.isEmpty ? "Routine" : String(words.prefix(60))
    }
}
#endif
