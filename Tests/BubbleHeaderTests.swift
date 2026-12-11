import XCTest

final class BubbleHeaderTests: XCTestCase {
    func testThreadHeaderAndAgentBubbles() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18768"]
        app.launch()
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        let header = app.descendants(matching: .any)["thread-header"].firstMatch
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { header.exists })
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        XCTAssertTrue(header.label.contains("Agent bubble colours"), header.label)
        XCTAssertTrue(header.label.contains("Needs you"), header.label)
        XCTAssertTrue(app.descendants(matching: .any)["message-body-chat-4"].waitForExistence(timeout: 20))
        // Markdown tables are drawn as a grid of cells, not raw `| … |` text.
        XCTAssertTrue(app.staticTexts["Hue"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["135"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "|:---")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "thread-header-bubbles"
        shot.lifetime = .keepAlways
        add(shot)
    }

    // A post with lists is drawn as several text views, so one
    // selection can't cover it. The copy button copies the whole post as written.
    func testCopyButtonCopiesWholePostWithLists() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18768"]
        app.launch()
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        let copy = app.buttons["copy-message-chat-1"]
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { copy.exists })
        XCTAssertTrue(copy.waitForExistence(timeout: 20))
        XCTAssertEqual(copy.label, "Copy message")
        copy.tap()
        let copied = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "copy-message-chat-1", "Copied"
        )).firstMatch
        XCTAssertTrue(copied.waitForExistence(timeout: 2))
        app.buttons["Reply"].firstMatch.tap()
        let editor = app.textViews["Message text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.press(forDuration: 1.2)
        let paste = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ AND (elementType == %d OR elementType == %d)",
            "Paste", XCUIElement.ElementType.menuItem.rawValue, XCUIElement.ElementType.button.rawValue
        )).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let value = editor.value as? String ?? ""
        XCTAssertTrue(value.hasPrefix("Yes. Each agent keeps an identity colour."), value)
        XCTAssertTrue(value.contains("| Agent B | 135 | yes |"), value)
        XCTAssertTrue(value.hasSuffix("- Compare the client palettes"), value)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "copy-whole-post"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
