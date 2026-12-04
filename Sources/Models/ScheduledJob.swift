#if HIVE2
import Foundation

struct JobsSnapshot: Decodable {
    let configured: Bool
    let collectedAt: String
    let jobs: [ScheduledJob]
}
struct ScheduledJob: Decodable, Identifiable {
    let id: String
    let name: String
    let host: String
    let schedule: String
    let controllable: Bool
    let enabled: Bool?
    let result: String
    let lastRunAt: String?
    let nextRunAt: String?
    let error: String?
    var resultLabel: String {
        switch result {
        case "ok": return "OK"
        case "failed": return "Failed"
        case "running": return "Running"
        case "never": return "Not run yet"
        default: return "Unknown"
        }
    }
    static func time(_ value: String?) -> String {
        guard let value else { return "Unavailable" }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened) ?? "Unavailable"
    }
}
#endif
