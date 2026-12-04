import XCTest

final class TVComposerTests: XCTestCase {
    func testPostingKeyIsCreatedInAppAndSurvivesRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762"]
        app.launch()
        openSettings(app)
        let key = app.staticTexts["tv-posting-pubkey"]
        if !key.exists {
            let enable = app.buttons["Enable posting from this TV"]
            XCTAssertTrue(enable.waitForExistence(timeout: 10))
            for _ in 0..<20 where !enable.hasFocus { XCUIRemote.shared.press(.down) }
            XCTAssertTrue(enable.hasFocus)
            XCUIRemote.shared.press(.select)
        }
        XCTAssertTrue(key.waitForExistence(timeout: 10), "TV app did not create its device-only key")
        let pubkey = key.label
        XCTAssertEqual(pubkey.count, 64)
        XCTAssertTrue(pubkey.allSatisfy { "0123456789abcdef".contains($0) })
        app.terminate(); app.launch(); openSettings(app)
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        XCTAssertEqual(key.label, pubkey)
        XCTAssertFalse(app.buttons["Enable posting from this TV"].exists)
    }

    private func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        for _ in 0..<8 where !settings.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(settings.hasFocus); XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Posting from Apple TV"].waitForExistence(timeout: 10))
    }

    func testNewThreadHasNativeInputAndRequiresOwnerApproval() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762"]
        app.launch()
        let newThread = app.buttons["New Thread"].firstMatch
        XCTAssertTrue(newThread.waitForExistence(timeout: 20))
        for _ in 0..<8 where !newThread.hasFocus { XCUIRemote.shared.press(.left) }
        XCTAssertTrue(newThread.hasFocus)
        XCUIRemote.shared.press(.select)
        let project = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        // The chooser opens with its first project focused. List exposes the
        // row and inner navigation button separately to accessibility.
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.textFields["Message text"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["composer-recipient-" + String(repeating: "0", count: 64)].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        XCTAssertFalse(app.buttons["New Project"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "approve")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "TV composer with native dictation field"; shot.lifetime = .keepAlways; add(shot)
    }
}
