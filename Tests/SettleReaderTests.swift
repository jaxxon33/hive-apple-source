import XCTest

final class SettleReaderTests: XCTestCase {
    func testSettleRequiresNewestMessageAndUsesItsBookmark() throws {
        let reset = expectation(description: "Reset isolated fixture")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18764/test/reset")!) { _, _, error in
            XCTAssertNil(error)
            reset.fulfill()
        }.resume()
        wait(for: [reset], timeout: 5)
        let app = XCUIApplication()
        // Read up to the first post, so the thread opens below it with newer posts left.
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18764", "-threadLastRead.root", "post-0"]
        app.launch()
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        let settle = app.buttons["settle-thread"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        #if os(tvOS)
        for _ in 0..<8 {
            if next.hasFocus { break }
            XCUIRemote.shared.press(.right)
        }
        XCTAssertTrue(next.hasFocus)
        XCUIRemote.shared.press(.select)
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        for _ in 0..<8 where !card.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(card.hasFocus)
        XCUIRemote.shared.press(.select)
        #else
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { settle.exists })
        #endif
        XCTAssertTrue(settle.waitForExistence(timeout: 15))
        XCTAssertFalse(settle.isEnabled)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'newer below'")).firstMatch.exists)
        #if os(tvOS)
        let first = app.buttons["message-post-0"]
        for _ in 0..<8 {
            if first.hasFocus { break }
            XCUIRemote.shared.press(.left)
        }
        for _ in 0..<12 {
            if settle.isEnabled { break }
            XCUIRemote.shared.press(.down)
        }
        #else
        let reader = app.scrollViews.firstMatch
        for _ in 0..<60 {
            if settle.isEnabled { break }
            reader.swipeUp()
        }
        #endif
        XCTAssertTrue(settle.isEnabled, "Newest message must enable Settle")
        #if os(tvOS)
        // The last card is below the action column. Return to the first card
        // before moving right; reaching the end stays remembered.
        for _ in 0..<8 {
            if first.hasFocus { break }
            XCUIRemote.shared.press(.up)
        }
        XCTAssertTrue(first.hasFocus)
        XCTAssertTrue(settle.isEnabled)
        XCUIRemote.shared.press(.right)
        // The platform's focused inner button is not the identified SwiftUI
        // wrapper. Verify the actual selection through the strict fixture.
        XCUIRemote.shared.press(.select)
        #else
        app.scrollViews.firstMatch.swipeDown()
        XCTAssertTrue(settle.isEnabled, "Scrolling back does not forget reaching the newest message")
        settle.tap()
        #endif
        // The fixture refuses any bookmark other than the newest event.
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "channel-00")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        #if !os(tvOS)
        // Undo puts the thread back (the fixture only accepts undo after the settle).
        let undo = app.buttons["undo-triage"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        let reopened = expectation(description: "Thread needs Paul again")
        func poll(_ tries: Int) {
            URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18764/api/triage")!) { data, _, _ in
                let payload = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                let threads = payload?["threads"] as? [[String: Any]]
                if threads?.first?["status"] as? String == "needs_you" {
                    reopened.fulfill()
                } else if tries > 0 {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { poll(tries - 1) }
                }
            }.resume()
        }
        poll(20)
        wait(for: [reopened], timeout: 15)
        XCTAssertFalse(undo.exists)
        #endif
    }

    #if !os(tvOS)
    /// Paul (2026-10-17): with nothing read yet, a thread opens at its newest message.
    func testThreadOpensAtNewestWhenNothingIsRead() throws {
        let reset = expectation(description: "Reset isolated fixture")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18764/test/reset")!) { _, _, error in
            XCTAssertNil(error)
            reset.fulfill()
        }.resume()
        wait(for: [reset], timeout: 5)
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18764", "-threadLastRead.root", ""]
        app.launch()
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        let newest = app.textViews["message-body-post-3"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { newest.exists })
        XCTAssertTrue(newest.waitForExistence(timeout: 15))
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: newest)
        wait(for: [shown], timeout: 10)
        XCTAssertFalse(app.textViews["message-body-post-0"].isHittable)
    }
    #endif
}
