import XCTest

/// Search opens ready to type, and snooze offers "Set time…".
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

    /// Newest thread first, one row per thread, not grouped by channel.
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

extension SearchSnoozeUITests {
    @MainActor func testSettleCannotReplaceLaterTap() async throws {
        try await checkDelayedAdvance(undoSnooze: false)
    }

    @MainActor func testUndoSnoozeCancelsAdvanceWhileStillReading() async throws {
        try await checkDelayedAdvance(undoSnooze: true)
    }

    @MainActor private func checkDelayedAdvance(undoSnooze: Bool) async throws {
        continueAfterFailure = false
        let base = "http://127.0.0.1:18764"
        func fixture(_ name: String) async throws -> String {
            let (data, response) = try await URLSession.shared.data(from: URL(string: base + "/test/" + name)!)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return String(decoding: data, as: UTF8.self)
        }
        addTeardownBlock {
            for name in ["advance-release", "reset"] {
                _ = try await URLSession.shared.data(from: URL(string: base + "/test/" + name)!)
            }
        }
        _ = try await fixture("reset?advance=1")
        let app = launch(baseURL: base)
        let settle = app.buttons["settle-thread"].firstMatch
        func openCard(_ id: String) {
            let card = app.buttons["thread-" + id].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 15))
            card.tap(until: { settle.exists })
            XCTAssertTrue(settle.waitForExistence(timeout: 5))
        }
        openCard("root")
        if undoSnooze {
            app.buttons["Snooze…"].firstMatch.tap()
            let hour = app.buttons["1 hour"].firstMatch
            XCTAssertTrue(hour.waitForExistence(timeout: 5))
            hour.tap()
        } else {
            for _ in 0..<20 where !settle.isEnabled { try await Task.sleep(nanoseconds: 200_000_000) }
            XCTAssertTrue(settle.isEnabled)
            settle.tap()
        }
        let undo = app.buttons["undo-triage"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        let waiting = try await fixture("advance-waiting")
        XCTAssertTrue(waiting.contains("true"))
        if undoSnooze {
            undo.tap()
            XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
            let writes = try await fixture("writes")
            XCTAssertTrue(writes.contains("undo"))
        } else {
            app.navigationBars.buttons.firstMatch.tap()
            openCard("root-c")
        }
        let expected = undoSnooze ? "Long post reader fixture" : "My new choice"
        let title = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ AND label CONTAINS %@", ["thread-header", "thread-subject"], expected)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        _ = try await fixture("advance-release")
        XCTAssertFalse(title.waitForNonExistence(timeout: 2), "A late automatic Next replaced the reader")
    }
}
