import XCTest

/// Runs the Watch app on a watchOS simulator with a stand-in phone (-hive-watch-fixture)
/// whose threads mirror Tests/serve-fixture.py. A real iPhone link is not available in
/// the simulator, so reachability and the locked-phone behaviour are device checks.
final class WatchUITests: XCTestCase {
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hive-watch-fixture"] + extra
        app.launch()
        return app
    }

    /// Watch transitions animate; a tap sent before the button is hittable is dropped.
    /// Buttons below the reader text start off screen, so scroll them into view first.
    private func tapWhenReady(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        let ready = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: element)
        wait(for: [ready], timeout: 5)
        element.tap()
    }

    /// The first row can sit under the list header at launch (hit point {-1, -1}); bring it on screen, then tap its centre.
    private func openRoot(_ app: XCUIApplication) {
        let row = app.buttons["watch.row.root"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    func testListShowsDataAgeAndOpensReader() {
        let app = launch()
        XCTAssertTrue(app.buttons["watch.row.root"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["watch.age"].firstMatch.exists)
        openRoot(app)
        XCTAssertTrue(app.staticTexts["watch.title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["watch.settle"].exists)
        XCTAssertTrue(app.buttons["watch.snooze"].exists)
        XCTAssertTrue(app.buttons["watch.next"].exists)
    }

    func testReaderShowsTheWholePostFromThePhone() {
        let app = launch()
        openRoot(app)
        let text = app.staticTexts["watch.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        let whole = expectation(for: NSPredicate(format: "label CONTAINS %@", "END OF LONG POST"), evaluatedWith: text)
        wait(for: [whole], timeout: 10)
        XCTAssertTrue(text.label.hasPrefix("START OF LONG POST"), text.label)
    }

    func testUnreachablePhoneKeepsThePreview() {
        let app = launch(["-hive-watch-unreachable"])
        openRoot(app)
        let text = app.staticTexts["watch.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertTrue(text.label.hasSuffix("START OF LONG POST"), text.label)
    }

    func testSettleMovesOnAfterConfirmation() {
        let app = launch()
        openRoot(app)
        tapWhenReady(app.buttons["watch.settle"], in: app)
        XCTAssertTrue(app.staticTexts["watch.outcome"].waitForExistence(timeout: 10))
        tapWhenReady(app.buttons["watch.continue"], in: app)
        XCTAssertTrue(app.staticTexts["watch.title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["watch.row.root"].exists)
    }

    func testSnoozeOffersTimedPresetsAndReadsBackTheWakeTime() {
        let app = launch()
        openRoot(app)
        tapWhenReady(app.buttons["watch.snooze"], in: app)
        XCTAssertTrue(app.buttons["watch.preset.tomorrow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["watch.preset.monday"].exists)
        XCTAssertTrue(app.buttons["watch.preset.1h"].exists)
        XCTAssertFalse(app.buttons["watch.preset.pool"].exists)
        tapWhenReady(app.buttons["watch.preset.tomorrow"], in: app)
        XCTAssertTrue(app.staticTexts["watch.outcome"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["watch.readback"].exists, "not confirmed: \(app.staticTexts["watch.outcome"].label)")
        XCTAssertTrue(app.staticTexts["watch.readback"].label.hasPrefix("Until "), app.staticTexts["watch.readback"].label)
    }

    func testUnreachablePhoneKeepsTheLastSnapshotAndSendsNothing() {
        let app = launch(["-hive-watch-unreachable"])
        XCTAssertTrue(app.buttons["watch.row.root"].waitForExistence(timeout: 10))
        openRoot(app)
        tapWhenReady(app.buttons["watch.settle"], in: app)
        XCTAssertTrue(app.staticTexts["watch.outcome"].waitForExistence(timeout: 10))
        tapWhenReady(app.buttons["watch.continue"], in: app)
        // Not confirmed, so the row stays.
        XCTAssertTrue(app.buttons["watch.row.root"].waitForExistence(timeout: 5))
    }

    func testPhoneTestScreenRuns() {
        let app = launch(["-hive-watch-phone-test"])
        XCTAssertTrue(app.buttons["watch.phonetest.run"].waitForExistence(timeout: 10))
        app.buttons["watch.phonetest.run"].tap()
        XCTAssertTrue(app.staticTexts["Fixture phone"].waitForExistence(timeout: 10))
    }
}
