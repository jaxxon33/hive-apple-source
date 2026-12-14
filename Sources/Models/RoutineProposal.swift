#if HIVE2
import Foundation

/// Routines from chat: an agent proposes a routine for
/// itself in a review card. Its reply ends with four lines:
///
///     Routine: Check backups
///     Every: hive-routine v1 repeat=days tz=Australia/Melbourne at=07:00 days=MON agent=<own hex>
///     Task: check the backups and tell me if any failed
///     Approve: create routine "Check backups"
///
/// The card then offers **Create routine**: one tap signs the same kind 30620
/// definition the Jobs form makes, with the owner's key, then posts the usual
/// `Approved:` reply. The agent can only schedule itself, in the card's own
/// project, with a short task that tags nobody. Mirrors hive-linux
/// src/lib/routineProposal.ts.
struct RoutineProposal: Equatable {
    static let maxTask = 500
    static let maxName = 100

    let name: String
    let schedule: RoutineSchedule
    /// The `agent=` key from the `Every:` line, lowercased.
    let agentPubkey: String
    let task: String

    /// The `Approve:` action that must close the proposal.
    var action: String { "create routine \"\(name)\"" }

    /// The proposal in a reply, or nil when the reply has no complete,
    /// well-formed proposal (then it stays an ordinary approval card).
    static func parse(_ content: String) -> RoutineProposal? {
        var fields: [String: String] = [:]
        for raw in content.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let match = line.range(of: #"^\**\s*(routine|every|task)\s*:\s*\**\s*"#,
                                         options: [.regularExpression, .caseInsensitive]) else { continue }
            let label = line[match].lowercased().filter(\.isLetter)
            // The last line of each kind wins, like the Approve: line.
            fields[label] = String(line[match.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        guard let name = fields["routine"], !name.isEmpty, name.count <= maxName,
              let every = fields["every"], let schedule = RoutineSchedule(description: every),
              let agent = agentField(every),
              let task = fields["task"], !task.isEmpty,
              let asked = approveLine(content) else { return nil }
        let proposal = RoutineProposal(name: name, schedule: schedule, agentPubkey: agent, task: task)
        guard normalized(asked) == normalized(proposal.action) else { return nil }
        return proposal
    }

    /// The last `Approve:` line, read like ApprovalCards.action (kept here so
    /// the signing test targets don't need the thread models).
    private static func approveLine(_ content: String) -> String? {
        for raw in content.split(whereSeparator: \.isNewline).reversed() {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "_", with: "")
            guard let range = line.range(of: #"^approve:\s*"#, options: [.regularExpression, .caseInsensitive]) else { continue }
            let body = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { return body }
        }
        return nil
    }

    private static func agentField(_ every: String) -> String? {
        for part in every.split(separator: " ") where part.hasPrefix("agent=") {
            let key = part.dropFirst("agent=".count).lowercased()
            return isHex64(key) ? key : nil
        }
        return nil
    }

    static func isHex64(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// The Approve: line is read with markdown stripped, so compare the same way.
    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "_", with: "")
            .split(separator: " ").joined(separator: " ").lowercased()
    }

    /// Why Hive won't create this routine for the card's author, or nil when it may.
    func problem(author: String?, ownerPubkey: String?) -> String? {
        guard let author, Self.isHex64(author.lowercased()) else { return "Hive can't tell which agent sent this." }
        if let ownerPubkey, author.lowercased() == ownerPubkey.lowercased() { return "Only an agent can propose a routine." }
        if author.lowercased() != agentPubkey { return "An agent can only schedule itself." }
        if task.count > Self.maxTask { return "The task is longer than \(Self.maxTask) characters." }
        if task.contains("@") { return "The task can't tag anyone." }
        return nil
    }

    /// The routine id, derived from the request event so every device and
    /// every retry addresses the same routine (a second tap can't duplicate it).
    /// A version-8 UUID made of the event id's first 32 hex.
    static func routineId(requestId: String) -> String? {
        let hex = requestId.lowercased()
        guard isHex64(hex) else { return nil }
        let chars = Array(hex.prefix(32))
        let variant = String((Int(String(chars[16]), radix: 16)! & 0x3) | 0x8, radix: 16)
        let s = { (from: Int, to: Int) in String(chars[from..<to]) }
        return "\(s(0, 8))-\(s(8, 12))-8\(s(13, 16))-\(variant)\(s(17, 20))-\(s(20, 32))"
    }

    /// The note the Approved reply carries once the routine exists on the
    /// server: `@Agent Approved: create routine "X" — routine <id>`. Only a
    /// client that confirmed the write (or found it already there) adds it.
    static func receiptNote(routineId: String) -> String { "routine \(routineId)" }

    /// True when the owner's reply to this request carries the receipt for the
    /// routine derived from it. A plain Approved reply (an older client) does not.
    static func hasReceipt(_ replies: [(pubkey: String?, replyTo: String?, content: String)],
                           requestId: String, ownerPubkey: String?) -> Bool {
        guard let owner = ownerPubkey?.lowercased(), !owner.isEmpty, let id = routineId(requestId: requestId) else { return false }
        let mark = " — \(receiptNote(routineId: id))"
        return replies.contains { reply in
            reply.pubkey?.lowercased() == owner && reply.replyTo == requestId
                && reply.content.range(of: "approved:", options: .caseInsensitive) != nil
                && reply.content.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(mark)
        }
    }

    /// How far a routine created from a card is backdated: past normal clock
    /// skew, well inside the relay's 900 s window.
    static let createBackdate: TimeInterval = 60

    /// The relay has no create-only write. So: look the
    /// id up; if unmade, sign the definition backdated by `createBackdate`
    /// (this may wait on Face ID or the Mac approval), look it up again, and
    /// submit only if it is still unmade. A routine another device made or
    /// paused while this one waited is seen by the second lookup; anything
    /// written after it is newer than this event, so the relay supersedes the
    /// older replacement instead of applying it. Returns true when it wrote.
    static func createOnce<Event>(now: () -> Date,
                                  lookup: () async throws -> String?,
                                  sign: (Date) async throws -> Event,
                                  submit: (Event) async throws -> Void) async throws -> Bool {
        guard try await writeNeeded(lookup()) else { return false }
        let event = try await sign(now().addingTimeInterval(-createBackdate))
        guard try await writeNeeded(lookup()) else { return false }
        try await submit(event)
        return true
    }

    private static func writeNeeded(_ state: String?) throws -> Bool {
        switch state {
        case "live": return false
        case "none": return true
        case "deleted": throw PublishFailure.refused("This routine was deleted. Ask the agent again or make it in Jobs.")
        case "taken": throw PublishFailure.refused("Another key already uses this routine's id.")
        default: throw PublishFailure.refused("Update the Hive server to create routines from chat.")
        }
    }

    /// The card's plain line, e.g. "Mon at 7:00 AM → Helper: check the backups".
    func summary(agentName: String) -> String {
        "\(schedule.summary) → \(agentName): \(task)"
    }

    /// The definition the Jobs form would sign for the same choices.
    func yaml(agentName: String, now: Date = Date()) -> String {
        RoutineEvents.yaml(name: name, text: RoutineEvents.message(agentName: agentName, task: task),
                           schedule: schedule, agentPubkey: agentPubkey, enabled: true, now: now)
    }
}
#endif
