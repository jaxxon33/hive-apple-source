import XCTest

final class PhotoPreviewTests: XCTestCase {
    func testPostPhotoShowsPreviewAndOpensFullImage() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18765"]
        app.launch()
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        next.tap()
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let preview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'message-image-'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(app.images["Photo preview"].waitForExistence(timeout: 20), "Preview bytes never loaded through hive-api")
        preview.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Save to Photos"].waitForExistence(timeout: 10), "Long press offers no save option")
        XCTAssertTrue(app.buttons["View Full Size"].exists)
        app.buttons["View Full Size"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 20), "Full-size view has no Share button")
        XCTAssertTrue(app.buttons["Save to Photos"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
    }
}
