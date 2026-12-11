import Foundation

/// `hive2://new-thread?channel=general&agent=<handle>`
///
/// Hive 2 already registers the `hive2` scheme (the Needs-you widget opens
/// `hive2://thread/<rootId>`). Another app uses the
/// same scheme to open a new thread in a project with one agent tagged.
///
/// An agent handle is matched against that project's members. A member's
/// label is the name the composer inserts after `@` (hive-api's
/// `BUZZ_ACP_DISPLAY_NAME`, or the agent slug when no display name is set).
/// The agent directory also supplies the slug (`buzz-acp-<name>.env`) and
/// display name, and the 64-character hex pubkey matches as itself.
enum NewThreadLink {
    static let scheme = "hive2"

    struct Request: Equatable {
        /// Project name, without a leading `#`.
        var channelName: String
        /// Raw handle after trimming and stripping one leading `@`. Nil opens the composer with nobody tagged.
        var agentHandle: String?
    }

    struct Channel: Equatable {
        var id: String
        var name: String
        var isDirectMessage: Bool
    }

    struct Member: Equatable {
        var pubkey: String
        var label: String?
        var role: String
    }

    struct DirectoryAgent: Equatable {
        var pubkey: String
        var name: String?
        var displayName: String?
    }

    /// Someone who can be tagged in the chosen project.
    struct Agent: Equatable {
        var pubkey: String
        /// Text inserted after `@`. Nil when the member has no name.
        var label: String?
        var role: String
        /// Exact identity strings: member label, display name, agent slug, and pubkey.
        var aliases: [String]
    }

    struct Plan: Equatable {
        var channelId: String
        var recipient: Agent?
    }

    /// The new-thread request in `url`, or nil when `url` is some other link.
    static func parse(_ url: URL) -> Request? {
        guard url.scheme?.caseInsensitiveCompare(scheme) == .orderedSame,
              url.host?.caseInsensitiveCompare("new-thread") == .orderedSame else { return nil }
        let path = url.path
        guard path.isEmpty || path == "/" else { return nil }
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        guard let channel = first(items, named: "channel"), let name = cleanedChannel(channel), !name.isEmpty else { return nil }
        return Request(channelName: name, agentHandle: cleanedHandle(first(items, named: "agent")))
    }

    /// The project named `raw`. Direct messages are skipped. Several projects
    /// with the same name resolve to the one whose spelling matches, and to
    /// nil when that is still more than one project.
    static func channel(named raw: String, in channels: [Channel]) -> Channel? {
        guard let wanted = cleanedChannel(raw), !wanted.isEmpty else { return nil }
        let projects = channels.filter { channel in
            !channel.isDirectMessage && same(cleanedChannel(channel.name), wanted)
        }
        let spelled = projects.filter { cleanedChannel($0.name) == wanted }
        if spelled.count == 1 { return spelled[0] }
        if spelled.count > 1 { return nil }
        return projects.count == 1 ? projects[0] : nil
    }

    /// Members of the project, with directory slug and display name attached
    /// when the pubkey is the same agent. Directory entries who are not
    /// members are left out: the composer can only tag people in the project.
    static func roster(members: [Member], directory: [DirectoryAgent]) -> [Agent] {
        var byPubkey: [String: DirectoryAgent] = [:]
        for agent in directory where !agent.pubkey.isEmpty {
            let key = agent.pubkey.lowercased()
            if byPubkey[key] == nil { byPubkey[key] = agent }
        }
        return members.filter { !$0.pubkey.isEmpty }.map { member in
            let listed = byPubkey[member.pubkey.lowercased()]
            let label = nonempty(member.label) ?? nonempty(listed?.displayName) ?? nonempty(listed?.name)
            var aliases: [String] = []
            func add(_ value: String?) {
                guard let value = nonempty(value), !aliases.contains(value) else { return }
                aliases.append(value)
            }
            add(member.label)
            add(listed?.displayName)
            add(listed?.name)
            add(member.pubkey)
            return Agent(pubkey: member.pubkey, label: label, role: member.role, aliases: aliases)
        }
    }

    /// The one agent whose label, display name, slug, or pubkey equals `handle`.
    /// Comparison ignores case. A spelling that equals one agent exactly wins
    /// over a case-insensitive tie. `Pro` does not match `Quill-Pro`.
    /// Two different pubkeys for the same handle match nobody.
    static func recipient(handle: String?, in agents: [Agent]) -> Agent? {
        guard let handle = cleanedHandle(handle) else { return nil }
        let spelled = agents.filter { matches($0, handle: handle, sensitive: true) }
        if !spelled.isEmpty { return only(spelled) }
        return only(agents.filter { matches($0, handle: handle, sensitive: false) })
    }

    /// The composer to open. Nil when the project is not in `channels`
    /// (the app stays where it is). A missing or unknown agent still returns
    /// the project, with `recipient` nil.
    static func plan(request: Request, channels: [Channel], agents: [Agent]) -> Plan? {
        guard let channel = channel(named: request.channelName, in: channels) else { return nil }
        return Plan(channelId: channel.id, recipient: recipient(handle: request.agentHandle, in: agents))
    }

    private static func first(_ items: [URLQueryItem], named name: String) -> String? {
        items.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private static func cleanedChannel(_ raw: String?) -> String? {
        guard var name = nonempty(raw) else { return nil }
        if name.hasPrefix("#") { name = nonempty(String(name.dropFirst())) ?? "" }
        return name.isEmpty ? nil : name
    }

    private static func cleanedHandle(_ raw: String?) -> String? {
        guard var handle = nonempty(raw) else { return nil }
        if handle.hasPrefix("@") { handle = nonempty(String(handle.dropFirst())) ?? "" }
        return handle.isEmpty ? nil : handle
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func same(_ lhs: String?, _ rhs: String) -> Bool {
        guard let lhs else { return false }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    private static func matches(_ agent: Agent, handle: String, sensitive: Bool) -> Bool {
        agent.aliases.contains { alias in
            sensitive ? alias == handle : alias.caseInsensitiveCompare(handle) == .orderedSame
        }
    }

    private static func only(_ agents: [Agent]) -> Agent? {
        let keys = Set(agents.map { $0.pubkey.lowercased() })
        guard keys.count == 1 else { return nil }
        return agents.first
    }
}
