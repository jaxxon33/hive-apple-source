import Foundation

/// Compare actual instants: ISO timestamps may have fractions or offsets.
enum ActivityOrder {
    static func channels(_ channels: [TriageChannel]) -> [TriageChannel] {
        channels.sorted {
            let a = Dates.parse($0.lastAt) ?? .distantPast
            let b = Dates.parse($1.lastAt) ?? .distantPast
            if a != b { return a > b }
            let name = $0.channelName.localizedCaseInsensitiveCompare($1.channelName)
            if name != .orderedSame { return name == .orderedAscending }
            return $0.channelId < $1.channelId
        }
    }

    static func threads(_ threads: [TriageThread]) -> [TriageThread] {
        threads.sorted {
            let a = Dates.parse($0.lastAt) ?? .distantPast
            let b = Dates.parse($1.lastAt) ?? .distantPast
            if a != b { return a > b }
            return $0.rootId < $1.rootId
        }
    }
}
