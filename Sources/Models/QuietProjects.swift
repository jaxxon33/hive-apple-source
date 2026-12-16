import Foundation

/// Projects with nothing for Paul and no activity for a week share one
/// "Quiet" button on home, so the active ones stand out (Paul, 2026-10-09).
enum QuietProjects {
    static let idleDays = 7.0

    static func split(_ channels: [TriageChannel], now: Date = Date(),
                      isQuiet: (TriageChannel) -> Bool) -> (active: [TriageChannel], quiet: [TriageChannel]) {
        let cutoff = now.addingTimeInterval(-idleDays * 86_400)
        var active: [TriageChannel] = [], quiet: [TriageChannel] = []
        for channel in channels {
            let idle = (Dates.parse(channel.lastAt) ?? .distantPast) < cutoff
            if idle && isQuiet(channel) { quiet.append(channel) } else { active.append(channel) }
        }
        // One idle project is clearer as itself than behind a group.
        return quiet.count < 2 ? (channels, []) : (active, quiet)
    }
}
