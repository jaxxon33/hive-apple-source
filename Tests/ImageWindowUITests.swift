#if os(macOS)
import XCTest

/// Signed Mac UI coverage: clicking a post image opens a window that fits, zooms and resizes.
/// Drives the isolated Hive2MacUITestHost against the images fixture (port 18765).
final class ImageWindowUITests: XCTestCase {
    func testPostImageOpensFittedZoomsAndResets() throws {
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-hiveUITest", "YES", "-baseURL", "http://127.0.0.1:18765"]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20), app.debugDescription)
        let card = app.buttons["deck-card"].firstMatch
        next.click()
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.click()
        let thumbnail = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'message-image-'")).firstMatch
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 20))
        thumbnail.click()

        let viewer = app.scrollViews["image-viewer"].firstMatch
        XCTAssertTrue(viewer.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(value(viewer).hasPrefix("Fitted"), value(viewer))
        XCTAssertEqual(viewer.scrollBars.count, 0)
        attach(app, "Mac image fitted")

        let fit = app.buttons["image-fit"].firstMatch
        XCTAssertFalse(fit.isEnabled)
        app.buttons["image-zoom-in"].firstMatch.click()
        XCTAssertFalse(value(viewer).hasPrefix("Fitted"), value(viewer))
        attach(app, "Mac image zoomed")
        XCTAssertTrue(fit.isEnabled)
        fit.click()
        XCTAssertTrue(value(viewer).hasPrefix("Fitted"), value(viewer))
        app.buttons["image-zoom-in"].firstMatch.click()
        XCTAssertFalse(value(viewer).hasPrefix("Fitted"), value(viewer))
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(value(viewer).hasPrefix("Fitted"), value(viewer))

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(viewer.waitForNonExistence(timeout: 10), "Escape should close the image window")
        XCTAssertTrue(thumbnail.exists, "The thread stays open behind it")
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
