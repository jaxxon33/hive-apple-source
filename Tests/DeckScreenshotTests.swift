#if os(iOS)
import XCTest

/// Skip, snooze and the end screen on the iPhone simulator, against the settle fixture.
final class DeckScreenshotTests: XCTestCase {
    func testSkipSnoozeAndEndScreens() throws {
        let reset = expectation(description: "Reset isolated fixture")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18764/test/reset")!) { _, _, error in
            XCTAssertNil(error)
            reset.fulfill()
        }.resume()
        wait(for: [reset], timeout: 5)

        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18764"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        tap(app.buttons["Next"].firstMatch) { app.buttons["deck-card"].exists }
        XCTAssertTrue(app.buttons["deck-card"].waitForExistence(timeout: 10))
        shot(app, "deck-card")

        tap(app.buttons["deck-skip"].firstMatch) { app.staticTexts["End of review, 1 left pending"].exists }
        XCTAssertTrue(app.staticTexts["End of review, 1 left pending"].waitForExistence(timeout: 5))
        shot(app, "deck-skip-end")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        tap(app.buttons["Next"].firstMatch) { app.buttons["deck-snooze"].exists }
        tap(app.buttons["deck-snooze"].firstMatch) { app.buttons["1 hour"].exists }
        app.buttons["1 hour"].tap()
        let undo = app.buttons["undo-triage"]
        XCTAssertTrue(undo.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["All clear"].waitForExistence(timeout: 10))
        shot(app, "deck-snooze-clear")
        undo.tap()
        XCTAssertTrue(app.staticTexts["End of review, 1 left pending"].waitForExistence(timeout: 10))
        shot(app, "deck-undo")
    }

    private func tap(_ element: XCUIElement, until ready: @escaping () -> Bool) {
        XCTAssertTrue(element.waitForExistence(timeout: 15))
        for _ in 0..<3 {
            element.tap()
            let predicate = NSPredicate { _, _ in ready() }
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 4) == .completed {
                return
            }
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
