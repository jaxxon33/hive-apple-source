#if HIVE2
import Foundation

struct HivePerson: Decodable, Identifiable {
    let pubkey: String
    let role: String
    let label: String?
    let isAgent: Bool
    var id: String { pubkey }
    var title: String { label ?? String(pubkey.prefix(12)) }
}
struct HivePeople: Decodable { let members: [HivePerson] }
struct ProjectCanvas: Decodable { let content: String?; let updatedAt: String? }
struct MessageReaction: Decodable, Hashable {
    let eventId: String
    let pubkey: String
    let emoji: String
}
struct ReactionSnapshot: Decodable {
    var items: [MessageReaction]
    var truncated: Bool
}
struct ReactionGroup: Identifiable {
    let emoji: String
    let count: Int
    let mine: Bool
    var id: String { emoji }
}
enum ChatTools {
    static let emojis = ["👍", "❤️", "🎉", "👀", "✅"]
    static func groups(_ reactions: [MessageReaction], eventId: String, me: String?) -> [ReactionGroup] {
        var order = emojis
        var groups: [String: Set<String>] = [:]
        for r in reactions where r.eventId == eventId && r.emoji != "💬" {
            let emoji = r.emoji.isEmpty ? "+" : r.emoji
            if !order.contains(emoji) { order.append(emoji) }
            groups[emoji, default: []].insert(r.pubkey)
        }
        return order.map { emoji in ReactionGroup(emoji: emoji, count: groups[emoji]?.count ?? 0,
            mine: me.map { groups[emoji]?.contains($0) ?? false } ?? false) }
    }
    static func participants(_ input: Set<String>, owner: String) throws -> [String] {
        guard (1...8).contains(input.count), input.allSatisfy({ NostrIdentity.validPubkey($0) && $0 != owner }) else {
            throw PublishFailure.refused("Choose one to eight other people.")
        }
        return input.sorted()
    }
    static func actionKey(baseURL: URL, identity: String, action: String, kind: Int, tags: [[String]], content: String) throws -> String {
        let descriptor = try JSONSerialization.data(withJSONObject: [kind, tags, content], options: [.sortedKeys, .withoutEscapingSlashes]).base64EncodedString()
        return "hive2.tool.\(baseURL.absoluteString).\(identity).\(action).\(descriptor)"
    }
    static func clearConfirmed(baseURL: URL, identity: String, action: String, kind: Int, tags: [[String]], content: String = "", defaults: UserDefaults = .standard) throws {
        defaults.removeObject(forKey: try actionKey(baseURL: baseURL, identity: identity, action: action, kind: kind, tags: tags, content: content))
    }
    static func memberTags(channelId: String, pubkey: String, isAgent: Bool, add: Bool) -> [[String]] {
        let tags = [["h", channelId], ["p", pubkey]]
        return add ? tags + [["role", isAgent ? "bot" : "member"]] : tags
    }
}
#endif
