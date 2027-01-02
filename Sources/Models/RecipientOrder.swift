import Foundation

/// Most-messaged agents come first, then A–Z.
/// The server's counts cover every device and thread replies; this device's
/// counts are the fallback for older servers.
enum RecipientOrder {
    static let key = "hive2.recipientUse"

    static func counts(server: [String: Int]?, defaults: UserDefaults = .standard) -> [String: Int] {
        if let server, !server.isEmpty { return server }
        return counts(defaults)
    }

    /// Excludes self/owner entries (you don't message yourself) and sorts by recent use, then A–Z.
    static func selectable<Item>(_ items: [Item], pubkey: (Item) -> String, title: (Item) -> String,
                                 role: (Item) -> String, excluding pubkeys: Set<String> = [],
                                 uses: [String: Int] = counts()) -> [Item] {
        let excluded = Set(pubkeys.map { $0.lowercased() })
        let filtered = items.filter { item in
            role(item).lowercased() != "owner" && !excluded.contains(pubkey(item).lowercased())
        }
        return sorted(filtered, pubkey: pubkey, title: title, uses: uses)
    }

    static func sorted<Item>(_ items: [Item], pubkey: (Item) -> String, title: (Item) -> String,
                             uses: [String: Int] = counts()) -> [Item] {
        items.sorted {
            let a = uses[pubkey($0).lowercased()] ?? 0
            let b = uses[pubkey($1).lowercased()] ?? 0
            if a != b { return a > b }
            let name = title($0).localizedCaseInsensitiveCompare(title($1))
            if name != .orderedSame { return name == .orderedAscending }
            return pubkey($0) < pubkey($1)
        }
    }

    static func counts(_ defaults: UserDefaults = .standard) -> [String: Int] {
        defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    static func record(_ pubkeys: [String], defaults: UserDefaults = .standard) {
        var uses = counts(defaults)
        for pubkey in Set(pubkeys.map { $0.lowercased() }) { uses[pubkey, default: 0] += 1 }
        defaults.set(uses, forKey: key)
    }
}
