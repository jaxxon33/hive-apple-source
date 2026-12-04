#if os(iOS)
import XCTest
final class ChatToolsUITests: XCTestCase {
    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    func testQuickReplyUndoDoesNotAttemptToSign() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18770"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20)); press(settings)
        let connect = app.buttons["Connect to Buzz"]
        if connect.waitForExistence(timeout: 3) { press(connect) }
        XCTAssertTrue(app.buttons["Disconnect from Buzz on this device"].waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        let thread = try XCTUnwrap(URL(string: "hive2://thread/" + String(repeating: "d", count: 64)))
        app.open(thread)

        let yes = app.buttons["quick-reply-yes-" + String(repeating: "e", count: 64)]
        XCTAssertTrue(yes.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["quick-reply-yes-" + String(repeating: "f", count: 64)].exists)
        press(yes)
        press(app.buttons["quick-reply-undo"])
        XCTAssertTrue(yes.isEnabled)
        Thread.sleep(forTimeInterval: 2.2)
        XCTAssertTrue(yes.isEnabled, "Undo must keep the question available and avoid a signing attempt.")
        XCTAssertFalse(app.buttons["Retry Yes"].exists)
    }

    func testProjectCanvasAfterPairingAndNewDMSigningBoundary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18770"]
        app.launch()
        #if os(macOS)
        app.activate()
        #endif
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20)); press(settings)
        let connect = app.buttons["Connect to Buzz"]
        if connect.waitForExistence(timeout: 3) { press(connect) }
        XCTAssertTrue(app.buttons["Disconnect from Buzz on this device"].waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 20)); press(channel)
        let canvas = app.buttons["Canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5)); press(canvas)
        let text = app.staticTexts["project-canvas"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(text.label.contains("Shared decision context"))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Project canvas — public fixture"; shot.lifetime = .keepAlways; add(shot)
        press(app.buttons["Close"].firstMatch)
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10)); press(thread)
        let reaction = app.staticTexts["reaction-long-post-👍"]
        XCTAssertTrue(reaction.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(reaction.label, "👍, 2 reactions")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "react-")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["reaction-long-post-❤️"].exists)
        XCTAssertFalse(app.staticTexts["reaction-long-post-💬"].exists)
        app.terminate(); app.launch()
        press(app.buttons["New Thread"].firstMatch)
        // New DM is an owner action: a paired device must still require the
        // owner signer to obtain the relay directory, rather than bypass it.
        let newDM = app.buttons["New DM"]
        // A project's New Thread goes straight to its composer; use home chooser.
        if !newDM.exists {
            press(app.buttons["Close"].firstMatch)
            app.terminate(); app.launch()
            press(app.buttons["New Thread"].firstMatch)
        }
        XCTAssertTrue(newDM.waitForExistence(timeout: 5)); press(newDM)
        let refused = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "Connect your signing identity in Settings.", "Keychain access failed (")).firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: 10), "A triage device token must not grant owner directory access.")
    }
}
#endif
