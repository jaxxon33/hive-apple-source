import XCTest

/// Paul (2026-10-17): Search opens ready to type, and snooze offers "Set time…".
final class SearchSnoozeUITests: XCTestCase {
    /// Snooze needs a paired device, which only the settle fixture (18764) reports.
    private func launch(baseURL: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", baseURL ?? ProcessInfo.processInfo.environment["HIVE_TEST_BASE_URL"] ?? "http://127.0.0.1:18762"]
        app.launch()
        return app
    }

    func testSearchOpensReadyToType() throws {
        let app = launch()
        let search = app.buttons["hive-search"]
        let field = app.textFields["hive-search-field"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap(until: { field.exists })
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // No tap on the field: typing must land in it straight away.
        app.typeText("ab")
        XCTAssertEqual(field.value as? String, "ab")
    }

    /// Paul (2026-11-10): newest thread first, one row per thread, not grouped by channel.
    func testSearchListsNewestThreadFirstOncePerThread() throws {
        let app = launch()
        let search = app.buttons["hive-search"]
        let field = app.textFields["hive-search-field"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap(until: { field.exists })
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.typeText("quota")
        let newest = app.buttons["search-hit-search-new"]
        let middle = app.buttons["search-hit-search-mid"]
        let oldest = app.buttons["search-hit-search-old"]
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        XCTAssertTrue(middle.exists && oldest.exists)
        XCTAssertFalse(app.buttons["search-hit-search-old-same-thread"].exists, "one row per thread")
        XCTAssertLessThan(newest.frame.minY, middle.frame.minY)
        XCTAssertLessThan(middle.frame.minY, oldest.frame.minY)
    }

    func testSnoozeOffersSetTimeInsteadOfWhenIHaveTime() throws {
        let app = launch(baseURL: "http://127.0.0.1:18764")
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        let snooze = app.buttons["Snooze…"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        next.tap(until: { snooze.exists })
        XCTAssertTrue(snooze.waitForExistence(timeout: 15))
        snooze.tap()
        let setTime = app.buttons["Set time…"].firstMatch
        XCTAssertTrue(setTime.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["When I have time"].exists)
        setTime.tap()
        XCTAssertTrue(app.buttons["snooze-time-confirm"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.datePickers["snooze-time-picker"].exists)
    }

    func testWakeSettledThreadFromSearch() throws {
        let app = launch(baseURL: "http://127.0.0.1:18764")
        let search = app.buttons["hive-search"]
        let field = app.textFields["hive-search-field"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap(until: { field.exists })
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.typeText("quota")
        let hit = app.buttons["search-hit-search-new"]
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        hit.tap()
        let wake = app.buttons["wake-thread"].firstMatch
        XCTAssertTrue(wake.waitForExistence(timeout: 15))
        wake.tap()
        XCTAssertTrue(app.buttons["settle-thread"].firstMatch.waitForExistence(timeout: 15))
    }

    func testSearchClearsStaleResultsOnError() throws {
        let app = launch()
        let search = app.buttons["hive-search"]
        let field = app.textFields["hive-search-field"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap(until: { field.exists })
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.typeText("quota")
        let newest = app.buttons["search-hit-search-new"]
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        // Replace with a failing query: stale rows must disappear immediately and stay gone on error.
        field.tap()
        let deleteAll = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5)
        app.typeText(deleteAll + "failquery")
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: newest)
        wait(for: [gone], timeout: 10)
    }
}
