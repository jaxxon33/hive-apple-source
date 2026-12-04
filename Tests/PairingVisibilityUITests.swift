#if os(macOS)
import XCTest

final class PairingVisibilityUITests: XCTestCase {
    func testCodeIsRevealedInShortSettingsWindow() throws {
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-hiveUITest", "YES",
                               "-desktopShortWindow", "YES", "-baseURL", "http://127.0.0.1:18771"]
        app.launch()
        defer { app.terminate() }
        app.activate()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.click()
        let connect = app.buttons["Connect to Buzz"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        for _ in 0..<5 where !connect.isHittable {
            app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -180)
        }
        connect.click()
        let code = app.staticTexts["TEST-CODE"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let bounds = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
            return code.exists && code.frame.height > 1 && bounds.contains(code.frame)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed,
                       "Pairing code must be visible without scrolling after Connect. \(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["CancellationError()"].exists)
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = "Pairing code revealed in a short Mac window — synthetic fixture"
        proof.lifetime = .keepAlways
        add(proof)
    }
}
#endif
