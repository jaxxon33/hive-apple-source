import XCTest

/// The TVs screen and Show on TV, against the displays fixture (port 18774).
final class DisplaysUITests: XCTestCase {
    #if os(tvOS)
    func testTelevisionListsDisplays() throws {
        let app = launch()
        let tile = app.buttons["displays-tile"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        for direction in [XCUIRemote.Button.up, .left, .right, .down] {
            for _ in 0..<8 where !tile.hasFocus { XCUIRemote.shared.press(direction) }
        }
        XCTAssertTrue(tile.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["TVs"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("display-kitchen", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["tv-link"].exists, "Links are sent from the other apps")
        attach(app, "TV displays")
    }
    #else
    func testShowOnTVFromAPostThenTheTVsScreen() throws {
        let app = launch()
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        press(next)
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        press(card)
        let show = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'show-on-tv-'")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 20))
        press(show)
        let lounge = app.buttons["tv-bridge-lounge"]
        XCTAssertTrue(lounge.waitForExistence(timeout: 10))
        attach(app, "Show on TV")
        press(lounge)
        XCTAssertTrue(says("Unconfirmed: status.example", in: app), "The first link of the post was sent")
        attach(app, "Show on TV sent")
        press(app.buttons["tv-done"])
        XCTAssertTrue(lounge.waitForNonExistence(timeout: 10))
    }

    func testSendALinkAndStop() throws {
        let app = launch()
        let tile = app.buttons["displays-tile"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        press(tile)
        let link = app.textFields["tv-link"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        press(link)
        link.typeText("refused.example\n")
        XCTAssertTrue(says("isn't connected.", in: app), "A refusal is shown in the server's words")
        attach(app, "TVs")
        press(app.buttons["tv-adding"])
        XCTAssertTrue(app.textFields["tv-code"].waitForExistence(timeout: 5))
        XCTAssertTrue(says("https://hive.example/tv", in: app))
        attach(app, "Add a display")
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
    #endif

    private func says(_ text: String, in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch.waitForExistence(timeout: 10)
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func launch() -> XCUIApplication {
        #if os(macOS)
        // Explicit identity: a missing launch argument must never select the live app.
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        #else
        let app = XCUIApplication()
        #endif
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-hiveUITest", "YES", "-baseURL", "http://127.0.0.1:18774"]
        app.launch()
        #if os(macOS)
        app.activate()
        #endif
        return app
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
