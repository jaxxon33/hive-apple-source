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
        guard let generated = Dates.parse(generatedAt), now.timeIntervalSince(generated) < 35,
              now.timeIntervalSince(generated) >= -5 else { return false }
        return entries.contains { entry in
            (channelId == nil || entry.channelId.lowercased() == channelId?.lowercased()) &&
            (rootId == nil || entry.rootId.lowercased() == rootId?.lowercased()) &&
            (pubkey == nil || entry.pubkey.lowercased() == pubkey?.lowercased()) &&
            Dates.parse(entry.expiresAt).map { $0 > now } == true
        }
    }
}

struct ChangeSnapshot: Decodable {
    let cursor: String
    let dataCursor: String
    let working: WorkingActivity
}
