import XCTest

final class ScreenshotTests: XCTestCase {
    func testScreenshotPreviewZoomAndBackWithShortPost() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18765"]
        app.launch()
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        for _ in 0..<8 where !next.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(next.hasFocus)
        XCUIRemote.shared.press(.select)
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        for _ in 0..<8 where !card.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(card.hasFocus)
        XCUIRemote.shared.press(.select)
        let post = app.buttons["message-long-post"]
        XCTAssertTrue(post.waitForExistence(timeout: 20))
        let loaded = app.images.matching(NSPredicate(format: "identifier BEGINSWITH 'screenshot-loaded-'")).firstMatch
        XCTAssertTrue(loaded.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Select to read full post"].exists)
        for _ in 0..<8 where !post.hasFocus { XCUIRemote.shared.press(.left) }
        XCUIRemote.shared.press(.select)
        let screenshot = app.buttons["open-screenshot-0"]
        XCTAssertTrue(screenshot.waitForExistence(timeout: 10))
        for _ in 0..<8 where !screenshot.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(screenshot.hasFocus)
        XCUIRemote.shared.press(.select)
        let reader = app.scrollViews["screenshot-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        XCTAssertEqual(reader.value as? String, "Zoom 2×")
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(screenshot.waitForExistence(timeout: 10))
    }
}
