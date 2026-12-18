#if HIVE2
import XCTest

final class RoutineProposalTests: XCTestCase {
    private let agent = String(repeating: "a", count: 64)
    private let owner = String(repeating: "b", count: 64)
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func proposal(name: String = "Check backups",
                          agentPubkey: String? = nil,
                          task: String = "check the backups and tell me if any failed",
                          schedule: RoutineSchedule? = nil) -> RoutineProposal {
        var sched = RoutineSchedule()
        sched.repeatKind = .days
        sched.days = [1]
        sched.hour = 7
        sched.minute = 0
        sched.timeZoneId = "Australia/Melbourne"
        return RoutineProposal(name: name, schedule: schedule ?? sched, agentPubkey: agentPubkey ?? agent, task: task)
    }

    func testSafetyRules() {
        let p = proposal()
        XCTAssertNil(p.problem(author: agent, ownerPubkey: owner))
        // An agent can only schedule itself, and the owner can't propose to himself.
        XCTAssertNotNil(p.problem(author: String(repeating: "c", count: 64), ownerPubkey: owner))
        XCTAssertNotNil(p.problem(author: nil, ownerPubkey: owner))
        let ownerProposal = proposal(agentPubkey: owner)
        XCTAssertNotNil(ownerProposal.problem(author: owner, ownerPubkey: owner))
        // The task can't tag people and stays short; name and schedule must be valid.
        let tagging = proposal(task: "ping @Owner about backups")
        XCTAssertEqual(tagging.problem(author: agent, ownerPubkey: owner), "The task can't tag anyone.")
        XCTAssertNotNil(proposal(task: String(repeating: "x", count: 501)).problem(author: agent, ownerPubkey: owner))
        XCTAssertNil(proposal(task: String(repeating: "x", count: 500)).problem(author: agent, ownerPubkey: owner))
        XCTAssertNotNil(proposal(name: String(repeating: "n", count: 101)).problem(author: agent, ownerPubkey: owner))
        var badSched = RoutineSchedule()
        badSched.repeatKind = .hours
        badSched.everyHours = 0
        XCTAssertNotNil(proposal(schedule: badSched).problem(author: agent, ownerPubkey: owner))
    }

    func testYamlMatchesTheJobsForm() {
        let p = proposal()
        let now = at("2026-11-21T00:00:00Z")
        let form = RoutineEvents.yaml(name: "Check backups",
                                      text: RoutineEvents.message(agentName: "Helper", task: "check the backups and tell me if any failed"),
                                      schedule: p.schedule, agentPubkey: agent, enabled: true, now: now)
        XCTAssertEqual(p.yaml(agentName: "Helper", now: now), form)
        XCTAssertTrue(form.contains("  cron: \"0 20 * * SUN\"\n"))
        XCTAssertTrue(form.contains("  - id: ask_\(String(repeating: "a", count: 60))\n"))
        XCTAssertTrue(p.summary(agentName: "Helper").hasSuffix(" → Helper: check the backups and tell me if any failed"))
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
