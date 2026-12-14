#if HIVE2
import XCTest
/// The reply text the Approve button posts (ApprovalCards.reply), kept local:
/// the signing test targets don't include the thread models.
private enum ApprovalReplyText {
    static func approved(_ action: String, note: String?) -> String {
        "@Helper Approved: \(action)\(note.map { " — \($0)" } ?? "")"
    }
}

final class RoutineProposalTests: XCTestCase {
    private let agent = String(repeating: "a", count: 64)
    private let owner = String(repeating: "b", count: 64)
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func reply(name: String = "Check backups",
                       every: String? = nil,
                       task: String = "check the backups and tell me if any failed",
                       approve: String? = nil) -> String {
        let line = every ?? "hive-routine v1 repeat=days tz=Australia/Melbourne at=07:00 days=MON agent=\(agent)"
        return """
        Here's the routine you asked for.
        Routine: \(name)
        Every: \(line)
        Task: \(task)
        Approve: \(approve ?? "create routine \"\(name)\"")
        Status: review
        """
    }

    func testParsesTheFourLines() throws {
        let proposal = try XCTUnwrap(RoutineProposal.parse(reply()))
        XCTAssertEqual(proposal.name, "Check backups")
        XCTAssertEqual(proposal.agentPubkey, agent)
        XCTAssertEqual(proposal.task, "check the backups and tell me if any failed")
        XCTAssertEqual(proposal.schedule.repeatKind, .days)
        XCTAssertEqual(proposal.schedule.days, [1])
        XCTAssertEqual(proposal.schedule.hour, 7)
        XCTAssertEqual(proposal.schedule.timeZoneId, "Australia/Melbourne")
        XCTAssertNil(proposal.problem(author: agent, ownerPubkey: owner))
        // Bold labels and an uppercase key still read.
        let bold = reply().replacingOccurrences(of: "Routine:", with: "**Routine:**")
            .replacingOccurrences(of: "Task:", with: "**Task:**").replacingOccurrences(of: agent, with: agent.uppercased())
        XCTAssertEqual(RoutineProposal.parse(bold), proposal)
    }

    func testIncompleteOrMismatchedProposalsAreOrdinaryApprovals() {
        XCTAssertNil(RoutineProposal.parse("Approve: create routine \"x\"\nStatus: review"))
        XCTAssertNil(RoutineProposal.parse(reply(approve: "create routine \"Something else\"")))
        XCTAssertNil(RoutineProposal.parse(reply(approve: "Merge PR #4")))
        XCTAssertNil(RoutineProposal.parse(reply(task: "")))
        XCTAssertNil(RoutineProposal.parse(reply(name: String(repeating: "n", count: 101))))
        // No agent key, a bad key, or a schedule Hive can't read.
        XCTAssertNil(RoutineProposal.parse(reply(every: "hive-routine v1 repeat=hours every=6")))
        XCTAssertNil(RoutineProposal.parse(reply(every: "hive-routine v1 repeat=hours every=6 agent=xyz")))
        XCTAssertNil(RoutineProposal.parse(reply(every: "every Monday at 7 agent=\(agent)")))
        // The shortest repeat Hive writes is every hour.
        XCTAssertNil(RoutineProposal.parse(reply(every: "hive-routine v1 repeat=hours every=0 agent=\(agent)")))
        XCTAssertNotNil(RoutineProposal.parse(reply(every: "hive-routine v1 repeat=hours every=1 agent=\(agent)")))
    }

    func testSafetyRules() throws {
        let proposal = try XCTUnwrap(RoutineProposal.parse(reply()))
        // An agent can only schedule itself, and the owner can't propose to himself.
        XCTAssertNotNil(proposal.problem(author: String(repeating: "c", count: 64), ownerPubkey: owner))
        XCTAssertNotNil(proposal.problem(author: nil, ownerPubkey: owner))
        let ownerProposal = try XCTUnwrap(RoutineProposal.parse(reply().replacingOccurrences(of: agent, with: owner)))
        XCTAssertNotNil(ownerProposal.problem(author: owner, ownerPubkey: owner))
        // The task can't tag people and stays short.
        let tagging = try XCTUnwrap(RoutineProposal.parse(reply(task: "ping @Owner about backups")))
        XCTAssertEqual(tagging.problem(author: agent, ownerPubkey: owner), "The task can't tag anyone.")
        let long = try XCTUnwrap(RoutineProposal.parse(reply(task: String(repeating: "x", count: 501))))
        XCTAssertNotNil(long.problem(author: agent, ownerPubkey: owner))
        let max = try XCTUnwrap(RoutineProposal.parse(reply(task: String(repeating: "x", count: 500))))
        XCTAssertNil(max.problem(author: agent, ownerPubkey: owner))
    }

    func testYamlMatchesTheJobsForm() throws {
        let proposal = try XCTUnwrap(RoutineProposal.parse(reply()))
        let now = at("2026-11-21T00:00:00Z")
        let form = RoutineEvents.yaml(name: "Check backups",
                                      text: RoutineEvents.message(agentName: "Helper", task: "check the backups and tell me if any failed"),
                                      schedule: proposal.schedule, agentPubkey: agent, enabled: true, now: now)
        XCTAssertEqual(proposal.yaml(agentName: "Helper", now: now), form)
        XCTAssertTrue(form.contains("  cron: \"0 20 * * SUN\"\n"))
        XCTAssertTrue(form.contains("  - id: ask_\(String(repeating: "a", count: 60))\n"))
        XCTAssertTrue(proposal.summary(agentName: "Helper").hasSuffix(" → Helper: check the backups and tell me if any failed"))
    }

    func testRoutineCreatedNeedsTheReceiptOfAConfirmedWrite() throws {
        let request = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let id = try XCTUnwrap(RoutineProposal.routineId(requestId: request))
        let receipt = ApprovalReplyText.approved("create routine \"Check backups\"", note: RoutineProposal.receiptNote(routineId: id))
        XCTAssertTrue(receipt.hasSuffix(" — routine \(id)"))
        XCTAssertTrue(RoutineProposal.hasReceipt([(owner, request, receipt)], requestId: request, ownerPubkey: owner))
        XCTAssertTrue(RoutineProposal.hasReceipt([(owner.uppercased(), request, receipt)], requestId: request, ownerPubkey: owner))
        // A plain Approved from an older client is not a receipt.
        let plain = ApprovalReplyText.approved("create routine \"Check backups\"", note: nil)
        XCTAssertFalse(RoutineProposal.hasReceipt([(owner, request, plain)], requestId: request, ownerPubkey: owner))
        // Not from the owner, not a reply to this request, another routine, or a denial.
        XCTAssertFalse(RoutineProposal.hasReceipt([(agent, request, receipt)], requestId: request, ownerPubkey: owner))
        XCTAssertFalse(RoutineProposal.hasReceipt([(owner, "other", receipt)], requestId: request, ownerPubkey: owner))
        XCTAssertFalse(RoutineProposal.hasReceipt([(owner, request, receipt.replacingOccurrences(of: id, with: "01234567-89ab-8def-8123-456789abcde0"))],
                                                  requestId: request, ownerPubkey: owner))
        XCTAssertFalse(RoutineProposal.hasReceipt([(owner, request, "@Opus Denied: create routine \"Check backups\" — routine \(id)")],
                                                  requestId: request, ownerPubkey: owner))
        XCTAssertFalse(RoutineProposal.hasReceipt([(owner, request, receipt)], requestId: request, ownerPubkey: nil))
    }

    /// Concurrent create: device A sees none and waits on authorization while
    /// device B creates (and maybe pauses) the routine. A must not write.
    private func run(_ states: [String?], now: Date = Date(timeIntervalSince1970: 1_800_000_000)) async throws
        -> (wrote: Bool, signedAt: [Date], submitted: Int, lookups: Int) {
        var queue = states, signedAt: [Date] = [], submitted = 0, lookups = 0
        let wrote = try await RoutineProposal.createOnce(
            now: { now },
            lookup: { lookups += 1; return queue.count > 1 ? queue.removeFirst() : queue.first ?? nil },
            sign: { date in signedAt.append(date); return "event" },
            submit: { _ in submitted += 1 })
        return (wrote, signedAt, submitted, lookups)
    }

    func testCreateOnceWritesABackdatedEventOnlyWhileStillUnmade() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = try await run(["none", "none"], now: now)
        XCTAssertTrue(fresh.wrote)
        XCTAssertEqual(fresh.submitted, 1)
        XCTAssertEqual(fresh.lookups, 2, "looked up before and after signing")
        XCTAssertEqual(fresh.signedAt, [now.addingTimeInterval(-60)], "older than anything written after the last lookup")
        // Made elsewhere while the signing prompt was open: signed but never submitted.
        let raced = try await run(["none", "live"])
        XCTAssertFalse(raced.wrote)
        XCTAssertEqual(raced.signedAt.count, 1)
        XCTAssertEqual(raced.submitted, 0)
        // Already live: no prompt, no write.
        let live = try await run(["live"])
        XCTAssertFalse(live.wrote)
        XCTAssertTrue(live.signedAt.isEmpty)
        // Deleted meanwhile, taken, or an old server: refused, nothing submitted.
        for states in [["none", "deleted"], ["deleted"], ["taken"], [nil]] as [[String?]] {
            do { _ = try await run(states); XCTFail("\(states)") } catch {}
        }
    }

    func testRoutineIdIsAStableUuidFromTheRequest() throws {
        let request = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let id = try XCTUnwrap(RoutineProposal.routineId(requestId: request))
        XCTAssertEqual(id, "01234567-89ab-8def-8123-456789abcdef")
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(RoutineProposal.routineId(requestId: request.uppercased()), id)
        XCTAssertNil(RoutineProposal.routineId(requestId: "short"))
    }
}
#endif
