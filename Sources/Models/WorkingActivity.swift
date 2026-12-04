import Foundation

struct WorkingActivity: Decodable {
    struct Entry: Decodable {
        let channelId: String
        let rootId: String
        let pubkey: String
        let expiresAt: String
    }
    let generatedAt: String
    let entries: [Entry]

    func isWorking(channelId: String? = nil, rootId: String? = nil, pubkey: String? = nil,
                   at now: Date = Date()) -> Bool {
        guard let generated = Self.date(generatedAt), now.timeIntervalSince(generated) < 35,
              now.timeIntervalSince(generated) >= -5 else { return false }
        return entries.contains { entry in
            (channelId == nil || entry.channelId.lowercased() == channelId?.lowercased()) &&
            (rootId == nil || entry.rootId.lowercased() == rootId?.lowercased()) &&
            (pubkey == nil || entry.pubkey.lowercased() == pubkey?.lowercased()) &&
            Self.date(entry.expiresAt).map { $0 > now } == true
        }
    }

    private static func date(_ text: String) -> Date? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: text) { return date }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: text)
    }
}

struct ChangeSnapshot: Decodable {
    let cursor: String
    let dataCursor: String
    let working: WorkingActivity
}
