import XCTest

final class PhotoPreviewTests: XCTestCase {
    func testPostPhotoShowsPreviewAndOpensFullImage() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18765"]
        app.launch()
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        let preview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'message-image-'")).firstMatch
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { preview.exists })
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(app.images["Photo preview"].waitForExistence(timeout: 20), "Preview bytes never loaded through hive-api")
        preview.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Save to Photos"].waitForExistence(timeout: 10), "Long press offers no save option")
        let viewFull = app.buttons["View Full Size"]
        XCTAssertTrue(viewFull.exists)
        // On a cold first launch the menu can still be animating open and swallows the tap,
        // leaving the menu up and no sheet. Tap again only while the menu item is still there.
        let done = app.buttons["Done"]
        for attempt in 0..<3 where !done.exists && viewFull.exists {
            if attempt > 0 { print("View Full Size tap was ignored; retrying (attempt \(attempt + 1))") }
            viewFull.tap()
            _ = done.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 20), "Full-size view has no Share button")
        XCTAssertTrue(app.buttons["Save to Photos"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
    }
}
