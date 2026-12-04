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
}
