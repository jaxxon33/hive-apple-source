import Foundation

/// Colour expresses the action needed; working activity remains independent.
enum AttentionState: String, CaseIterable {
    case fresh, done, inFlight, quiet
    static func thread(status: String, report: String?, fresh: Bool, followUpDue: Bool) -> Self {
        switch status {
        case "needs_you":
            if report == "question" || report == "review" || followUpDue { return .fresh }
            if report == "done" { return .done }
            // No separate "Look soon" state for old untagged threads (Paul, 2026-10-11).
            return .fresh
        case "in_flight": return .inFlight
        default: return .quiet
        }
    }
    static func project(status: String, freshCount: Int, threads: [Self]) -> Self {
        switch status {
        case "needs_you":
            for state in [Self.fresh, .done] where threads.contains(state) { return state }
            return .fresh
        case "in_flight": return .inFlight
        default: return .quiet
        }
    }
    var label: String {
        switch self {
        case .fresh: return "Needs attention"
        case .done: return "Ready to settle"
        case .inFlight: return "Waiting"
        case .quiet: return "Quiet"
        }
    }
}
