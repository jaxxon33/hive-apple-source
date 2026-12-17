import XCTest

@MainActor
final class ShareUITests: XCTestCase {
    func testSystemShareLoadsHiveComposerAndKeepsCancelledNote() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fixtureShareURL", "http://127.0.0.1:18762/shared-link-target?run=" + UUID().uuidString]
        app.launch()
        let share = app.buttons["Share fixture link"]
        XCTAssertTrue(share.waitForExistence(timeout: 10)); share.tap()
        let note = app.textViews["Optional note"]
        openHive(app, expecting: note)
        XCTAssertTrue(note.waitForExistence(timeout: 15), app.debugDescription)
        let agent = app.buttons["Fixture Agent"]
        reveal(agent, in: app, swipeUp: true)
        agent.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Selected"), object: agent
        )], timeout: 5), .completed, "Recipient selection did not become visible")
        XCTAssertTrue(app.staticTexts["Send to"].exists)
        reveal(note, in: app, swipeUp: false)
        note.tap(); note.typeText("Remember this shared link")
        app.buttons["Cancel"].tap()
        // iOS can take over a second to put the share sheet away, and a tap before then goes to the old sheet.
        XCTAssertTrue(note.waitForNonExistence(timeout: 10), "Cancel did not close the composer")
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: share)
        if XCTWaiter.wait(for: [hittable], timeout: 5) != .completed {
            // Close the activity sheet if cancellation returns to it.
            let close = app.buttons["Close"].firstMatch
            if close.exists { close.tap() }
            let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: share)
            XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 10), .completed, "The share sheet did not close")
        }
        share.tap(); openHive(app, expecting: note)
        XCTAssertTrue(note.waitForExistence(timeout: 15))
        XCTAssertEqual(note.value as? String, "Remember this shared link")
        reveal(agent, in: app, swipeUp: true)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Selected"), object: agent
        )], timeout: 5), .completed, "Recipient selection did not become visible")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "System share composer"; image.lifetime = .keepAlways; add(image)
        app.buttons["Cancel"].tap()
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, swipeUp: Bool) {
        // A long shared URL pushes this lazy Form row below the viewport.
        // Scroll the extension's form, not the underlying system share sheet
        // or the note editor, and require the actual recipient to be usable.
        let form = app.collectionViews.matching(NSPredicate(format: "identifier BEGINSWITH %@", "share-composer-")).firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<6 {
            if element.exists && element.isHittable { break }
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: swipeUp ? 0.85 : 0.25))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: swipeUp ? 0.25 : 0.85))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
        // The first tap during scroll bounce only stops the motion. Wait for
        // successive accessibility snapshots to agree before interacting.
        var previousFrame: CGRect?
        let settled = NSPredicate { _, _ in
            guard element.exists && element.isHittable else { previousFrame = nil; return false }
            let frame = element.frame
            defer { previousFrame = frame }
            return previousFrame == frame
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: 5), .completed)
    }

    private func openHive(_ app: XCUIApplication, expecting note: XCUIElement) {
        let hive = app.cells["Hive 2"].firstMatch
        if !hive.waitForExistence(timeout: 3) {
            let more = app.cells["More"].firstMatch
            if more.exists { more.tap() }
        }
        XCTAssertTrue(hive.waitForExistence(timeout: 10), app.debugDescription)
        // The system share sheet can still be animating when Hive 2 appears and swallow the tap.
        for _ in 0..<3 where !note.exists && hive.exists {
            hive.tap()
            if note.waitForExistence(timeout: 5) { break }
        }
    }
}
