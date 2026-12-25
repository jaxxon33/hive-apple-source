import XCTest

final class QuotaTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func metric(used: Double, elapsed: Double, explicitStart: Bool = false) -> UsageMetric {
        let formatter = ISO8601DateFormatter()
        let duration = 1000.0
        return UsageMetric(label: "5h window", value: used, unit: "percent",
                           resetsAt: formatter.string(from: now.addingTimeInterval(duration * (1 - elapsed))),
                           startsAt: explicitStart ? formatter.string(from: now.addingTimeInterval(-duration * elapsed)) : nil,
                           windowSeconds: duration)
    }

    func testPacingUsesElapsedWindowRatherThanAbsoluteUsage() {
        XCTAssertEqual(metric(used: 20, elapsed: 0.5).level(at: now), .under)
        XCTAssertEqual(metric(used: 50, elapsed: 0.5).level(at: now), .onTrack)
        XCTAssertEqual(metric(used: 60, elapsed: 0.5).level(at: now), .over)
        XCTAssertEqual(metric(used: 70, elapsed: 0.5).level(at: now), .critical)
    }

    func testEarlyProjectionIsNotCriticalAndUnusedWindowHasNoPace() {
        XCTAssertEqual(metric(used: 20, elapsed: 0.05).level(at: now), .over)
        XCTAssertNil(metric(used: 0, elapsed: 0.005).pace(at: now))
        XCTAssertNotNil(metric(used: 0, elapsed: 0.005, explicitStart: true).pace(at: now))
    }

    func testNonPercentLedgerDoesNotBecomeAQuota() {
        let money = UsageMetric(label: "Model-cost equivalent", value: 12.34, unit: "usd",
                                resetsAt: nil, startsAt: nil, windowSeconds: nil)
        XCTAssertNil(money.usedPercent)
        XCTAssertNil(money.pace(at: now))
        XCTAssertEqual(money.formatted, "$12.34 used")
    }

    private func window(_ label: String, _ used: Double, _ seconds: Double?) -> UsageMetric {
        UsageMetric(label: label, value: used, unit: "percent", resetsAt: nil, startsAt: nil, windowSeconds: seconds)
    }

    private func provider(_ id: String, _ metrics: [UsageMetric]) -> UsageProvider {
        UsageProvider(id: id, label: id, status: "ok", scope: "", note: "", metrics: metrics)
    }

    func testExhaustedWarningExpiresWithItsOwnWindow() {
        let ending = metric(used: 100, elapsed: 1)
        let quota = provider("test", [ending])
        let before = now.addingTimeInterval(-1)
        XCTAssertTrue(quota.exhausted(at: before))
        XCTAssertEqual(ending.resetCountdown(at: before), "<1m")
        XCTAssertFalse(quota.exhausted(at: now))
        XCTAssertEqual(ending.resetCountdown(at: now), "Reset due")
        XCTAssertTrue(provider("test", [ending, window("Weekly", 100, nil)]).exhausted(at: now))
    }

    func testHomeHeadlineIsTheLongestMeteredWindow() {
        let claude = provider("claude-code", [window("5h window", 16, 18_000), window("Weekly", 61, 604_800), window("Weekly · Opus", 70, 604_800)])
        XCTAssertEqual(claude.headline?.label, "Weekly")
        let codex = provider("codex", [window("5h window", 39, 18_000), window("1wk window", 19, 604_800)])
        XCTAssertEqual(codex.headline?.label, "1wk window")
        let cursor = provider("cursor", [window("Other Models", 100, 2_592_000), window("Cursor Models", 61, 2_592_000)])
        XCTAssertEqual(cursor.headline?.label, "Cursor Models")
        XCTAssertEqual(provider("codex", [window("5h window", 1, nil), window("1wk window", 1, nil)]).headline?.label, "1wk window")
    }

    func testOtherMetersAtEightyPercentBecomeBadges() {
        let claude = provider("claude-code", [window("5h window", 85, 18_000), window("Weekly", 90, 604_800),
                                              window("Weekly · Opus", 100, 604_800), window("Weekly · Sonnet", 40, 604_800)])
        XCTAssertEqual(claude.secondaryAlerts(at: now).map(\.label), ["Weekly · Opus", "5h window"])
        XCTAssertEqual(window("5h window", 1, nil).shortLabel, "5h")
        XCTAssertEqual(window("Weekly · Opus", 1, nil).shortLabel, "Opus")
        XCTAssertEqual(window("Other Models", 1, nil).shortLabel, "Other")
    }

    func testHealthyProvidersKeepFeedOrderAndHeadline() throws {
        let json = """
        {"refreshedAt":"2026-11-23T06:30:00Z","cacheSeconds":300,"providers":[
          {"id":"antigravity","label":"Antigravity","status":"ok","scope":"Google AI Pro subscription","note":"","metrics":[
            {"label":"Gemini · Weekly","value":3.5,"unit":"percent","windowSeconds":604800},
            {"label":"Gemini · 5h","value":12.2,"unit":"percent","windowSeconds":18000},
            {"label":"Claude / GPT · Weekly","value":0,"unit":"percent","windowSeconds":604800}]},
          {"id":"example","label":"Example","status":"ok","scope":"","note":"","metrics":[]},
          {"id":"offline","label":"Offline feed","status":"error","scope":"","note":"","metrics":[]}]}
        """
        let payload = try JSONDecoder().decode(UsagePayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.headerProviders.map(\.id), ["antigravity", "example"])
        let antigravity = try XCTUnwrap(payload.headerProviders.first)
        XCTAssertEqual(antigravity.title, "Antigravity")
        XCTAssertEqual(antigravity.headline?.label, "Gemini · Weekly")
    }

    private func agentQuota(left: Double? = 94, blocked: Bool = false, resetIn: Double? = 4 * 86_400,
                            free: Bool = false, small: Bool = false, window: Double? = nil) -> AgentQuota {
        AgentQuota(pubkey: String(repeating: "a", count: 64), pool: "claude", poolTitle: "Claude", free: free, left: left,
                   blocked: blocked, resetsAt: resetIn.map { ISO8601DateFormatter().string(from: now.addingTimeInterval($0)) },
                   windowSeconds: window, small: small)
    }

    func testTileRingShowsPoolUsedWithItsReset() {
        XCTAssertEqual(TileRing(agentQuota(), at: now), .used(fraction: 0.06, pace: nil, label: "Claude: 6% used, resets in 4d 0h"))
        XCTAssertEqual(TileRing(agentQuota(left: 140, resetIn: nil), at: now), .used(fraction: 0, pace: nil, label: "Claude: 0% used"))
        XCTAssertEqual(TileRing(agentQuota(left: 100, resetIn: nil, small: true), at: now)?.label, "Claude (small pool): 0% used")
    }

    func testTileRingPaceTickIsHowFarThroughTheWindow() throws {
        // A week with 4 days to go: 3/7 of the way through.
        let ring = TileRing(agentQuota(window: 7 * 86_400), at: now)
        guard case .used(_, let pace, _) = ring else { return XCTFail("expected a used ring") }
        XCTAssertEqual(try XCTUnwrap(pace), 3.0 / 7.0, accuracy: 0.001)
        // No window length (an older server) or no reset time: no tick.
        guard case .used(_, nil, _) = TileRing(agentQuota(resetIn: nil, window: 7 * 86_400), at: now) else {
            return XCTFail("no reset time means no tick")
        }
    }

    func testTileRingTurnsRedWhileBlockedUntilItsReset() {
        let blocked = agentQuota(left: 0, blocked: true, resetIn: 130 * 60)
        XCTAssertEqual(TileRing(blocked, at: now), .blocked(label: "Claude: out of quota, back in 2h 10m"))
        XCTAssertNil(TileRing(blocked, at: now.addingTimeInterval(131 * 60)))
        XCTAssertEqual(TileRing(agentQuota(blocked: true, resetIn: nil), at: now), .blocked(label: "Claude: out of quota"))
    }

    func testTileRingIsAbsentForLocalModelsAndUnknownPools() throws {
        XCTAssertNil(TileRing(agentQuota(left: nil, free: true), at: now))
        XCTAssertNil(TileRing(agentQuota(left: nil), at: now))
        XCTAssertNil(TileRing(nil, at: now))
        let json = """
        {"agents":[{"pubkey":"\(String(repeating: "a", count: 64))","pool":"claude","poolTitle":"Claude","free":false,
          "left":94,"blocked":false,"resetsAt":null,"small":false}],"uses":{"bb":3}}
        """
        let tiles = try JSONDecoder().decode(AgentTilesPayload.self, from: Data(json.utf8))
        XCTAssertEqual(tiles.quota(for: String(repeating: "A", count: 64))?.left, 94)
        XCTAssertNil(tiles.quota(for: "b"))
        XCTAssertEqual(tiles.uses, ["bb": 3])
    }
}
