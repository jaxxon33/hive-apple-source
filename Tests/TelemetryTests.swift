import XCTest

final class TelemetryTests: XCTestCase {
    func testQuotasRevealAllWindowsAndDoNotHideExhaustion() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762"]
        app.launch()
        let gpu = app.descendants(matching: .any)["gpu-usage"].firstMatch
        XCTAssertTrue(gpu.waitForExistence(timeout: 20))
        XCTAssertEqual(gpu.value as? String, "68%")
        #if HIVE2
        for label in ["Needs attention", "Ready to settle", "Waiting", "Quiet"] {
            XCTAssertTrue(app.staticTexts[label].exists, "Complete attention legend: " + label)
        }
        #endif
        XCTAssertFalse(app.buttons["quota-codex"].exists, "Quotas live in Settings, not on Home (Paul, 2026-12-13)")
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "iPhone Home without quotas"
        preview.lifetime = .keepAlways
        add(preview)
        let quota = app.buttons["quota-codex"]
        app.buttons["Settings"].tap(until: { quota.exists })
        XCTAssertTrue(quota.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["quota-fixture-metrics"].exists)
        XCTAssertTrue(quota.label.contains("1wk window 100% used"), "The chip shows the longest window, so an exhausted week is never hidden: " + quota.label)
        XCTAssertFalse(quota.label.contains("5h window"), "A 5h window under 80% stays on the detail screen")
        let settings = XCTAttachment(screenshot: app.screenshot())
        settings.name = "iPhone Settings quotas"
        settings.lifetime = .keepAlways
        add(settings)
        let exhausted = app.staticTexts["Quota exhausted"]
        quota.tap(until: { exhausted.exists })
        XCTAssertTrue(exhausted.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["5h window · 20% used"].exists)
        XCTAssertTrue(app.staticTexts["1wk window · 100% used"].exists)
        app.buttons["Close"].tap()
        let grok = app.buttons["quota-cursor-grok-bot"]
        XCTAssertTrue(grok.label.contains("$12.34 used"), "A money ledger must not become a percent")
        grok.tap()
        XCTAssertTrue(app.staticTexts["Model-cost equivalent · $12.34 used"].waitForExistence(timeout: 5))
    }

    func testGPUUsageRejectsMissingStaleAndNonFiniteSamples() {
        let now = Date()
        func sample(_ gpu: Double?, stale: Bool = false, age: Double = 0) -> Gx10Activity {
            Gx10Activity(ok: true, cpuPercent: 42, gpuPercent: gpu,
                         collectedAt: ISO8601DateFormatter().string(from: now.addingTimeInterval(-age)),
                         stale: stale, error: nil)
        }
        XCTAssertEqual(sample(0).gpuUsage(at: now), 0)
        XCTAssertEqual(sample(68).gpuUsage(at: now), 68)
        XCTAssertEqual(sample(120).gpuUsage(at: now), 100)
        XCTAssertNil(sample(nil).gpuUsage(at: now))
        XCTAssertNil(sample(.nan).gpuUsage(at: now))
        XCTAssertNil(sample(.infinity).gpuUsage(at: now))
        XCTAssertNil(sample(68, stale: true).gpuUsage(at: now))
        XCTAssertNil(sample(68, age: 30).gpuUsage(at: now))
    }

    func testMissingTelemetryDoesNotBlockProjectsOrReader() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18763"]
        app.launch()
        XCTAssertTrue(app.buttons["thread-root"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Quotas unavailable"].exists)
        XCTAssertFalse(app.buttons["quota-codex"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["gpu-usage"].firstMatch.exists)
        XCTAssertTrue(app.buttons["all-projects"].isHittable)
        app.buttons["Next"].tap(until: { app.buttons["deck-card"].exists })
        // The sender can still be on Home during navigation. Only the reader has this header.
        let header = app.descendants(matching: .any)["thread-header"].firstMatch
        app.buttons["deck-card"].tap(until: { header.exists })
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Codex"].waitForExistence(timeout: 10))
    }
}
