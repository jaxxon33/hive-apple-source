#if os(macOS)
import XCTest

/// Signed Mac UI coverage for Home's Next swipe deck, driving the isolated
/// Hive2MacUITestHost against the local settle fixture (port 18764).
final class DeckUITests: XCTestCase {
    private let fixtureBase = "http://127.0.0.1:18764"

    override func tearDown() {
        _ = try? getJSON("\(fixtureBase)/test/reset")
        super.tearDown()
    }

    func testDeckSkipKeyboardEnterAndPendingEnd() throws {
        _ = try getJSON("\(fixtureBase)/test/deck-setup?extra=1")
        let app = launch()
        defer { app.terminate() }

        openDeck(app)

        // 1. First card is shown in Next order (question before done).
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(card.label.contains("Long post reader fixture"), "Unexpected first card: \(card.label)")

        // 6. Return opens the thread and Back returns to the same card.
        app.typeKey(.return, modifierFlags: [])
        let settle = app.buttons["settle-thread"].firstMatch
        XCTAssertTrue(settle.waitForExistence(timeout: 15), "Return did not open thread. \(app.debugDescription)")

        let back = backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "Back button missing. \(app.debugDescription)")
        back.click()

        XCTAssertTrue(card.waitForExistence(timeout: 10), "Back did not return to deck. \(app.debugDescription)")
        XCTAssertTrue(card.label.contains("Long post reader fixture"), "Back changed card: \(card.label)")

        // 2a. Skip button advances to the second card and writes nothing.
        let skip = app.buttons["deck-skip"].firstMatch
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.click()
        waitForPredicate("Card should advance to second thread", timeout: 10) {
            card.exists && card.label.contains("Second deck fixture")
        }
        XCTAssertEqual(try writeCount(), 0, "Skip button must not write to /api/triage")

        // 2b. Left arrow advances past the last card, writes nothing, and shows pending end screen.
        app.typeKey(.leftArrow, modifierFlags: [])
        let end = app.staticTexts["deck-end"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 10), "Left arrow did not advance to end screen. \(app.debugDescription)")
        XCTAssertEqual(end.value as? String ?? end.label, "End of review, 2 left pending")
        XCTAssertEqual(try writeCount(), 0, "Left arrow skip must not write to /api/triage")

        attach(app, "Mac deck — pending end after skip")
    }

    func testDeckSnoozePopoverFailureSaveUndoAndAllClear() throws {
        _ = try getJSON("\(fixtureBase)/test/deck-setup?fail_next_snooze=1")
        let app = launch()
        defer { app.terminate() }

        openDeck(app)

        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(card.label.contains("Long post reader fixture"), "Unexpected first card: \(card.label)")

        // 3a. Snooze button opens the Mac popover with all four choices; dismissing keeps the same card.
        let snooze = app.buttons["deck-snooze"].firstMatch
        XCTAssertTrue(snooze.waitForExistence(timeout: 10))
        snooze.click()
        assertSnoozeChoices(in: app)
        attach(app, "Mac deck — snooze popover")

        let cancel = app.popovers.buttons["Cancel"].firstMatch.exists
            ? app.popovers.buttons["Cancel"].firstMatch
            : app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.click()
        waitForPredicate("Popover should close after Cancel", timeout: 5) {
            !app.buttons["Tomorrow 9am"].exists
        }
        XCTAssertTrue(card.exists && card.label.contains("Long post reader fixture"), "Dismissing snooze changed card: \(card.label)")
        XCTAssertEqual(try writeCount(), 0, "Dismissing snooze must not write")

        // 3b. Right arrow opens the Mac popover; failed save keeps the card and shows an error.
        app.typeKey(.rightArrow, modifierFlags: [])
        assertSnoozeChoices(in: app)

        snoozeOption("1 hour", in: app).click()
        let error = app.staticTexts["deck-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 10), "Failed snooze did not show deck-error. \(app.debugDescription)")
        XCTAssertTrue(card.exists && card.label.contains("Long post reader fixture"), "Card must stay on failed snooze")
        XCTAssertFalse(app.staticTexts["deck-end"].exists, "Deck must not advance on failed snooze")
        XCTAssertEqual(try writeCount(), 1, "Failed snooze attempt should have sent one write")

        // 4 & 5. Successful snooze advances to All clear, shows UndoToast, and Undo restores the thread.
        snooze.click()
        assertSnoozeChoices(in: app)
        snoozeOption("1 hour", in: app).click()

        let undo = app.buttons["undo-triage"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 15), "UndoToast missing after snooze. \(app.debugDescription)")
        let end = app.staticTexts["deck-end"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 10), "End screen missing after snooze. \(app.debugDescription)")
        XCTAssertEqual(end.value as? String ?? end.label, "All clear")
        XCTAssertEqual(try writeCount(), 2, "Snooze save should have sent a second write")
        attach(app, "Mac deck — All clear with UndoToast")

        undo.click()
        waitForPredicate("Undo should restore thread and show pending count", timeout: 10) {
            let text = end.exists ? (end.value as? String ?? end.label) : ""
            return text == "End of review, 1 left pending"
        }
        XCTAssertEqual(try writeCount(), 3, "Undo should have sent an undo write")
        XCTAssertEqual(try rootStatus(), "needs_you", "Undo must restore thread status to needs_you")
        attach(app, "Mac deck — restored after Undo")
    }

    private func launch() -> XCUIApplication {
        // Explicit identity: a missing launch argument must never select the live app.
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-hiveUITest", "YES",
                               "-baseURL", fixtureBase]
        app.launch()
        app.activate()
        return app
    }

    private func openDeck(_ app: XCUIApplication) {
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10), "test app state=\(app.state.rawValue) produced no window")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10), app.debugDescription)
        next.click()
    }

    private func assertSnoozeChoices(in app: XCUIApplication) {
        for label in ["1 hour", "Tomorrow 9am", "Monday 9am", "Set time…"] {
            let button = snoozeOption(label, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: 10), "Missing snooze popover choice \(label). \(app.debugDescription)")
        }
    }

    private func snoozeOption(_ label: String, in app: XCUIApplication) -> XCUIElement {
        let inPopover = app.popovers.buttons[label].firstMatch
        return inPopover.exists ? inPopover : app.buttons[label].firstMatch
    }

    private func backButton(in app: XCUIApplication) -> XCUIElement {
        let toolbarBack = app.toolbars.buttons["Back"].firstMatch
        if toolbarBack.exists { return toolbarBack }
        let anyBack = app.buttons["Back"].firstMatch
        if anyBack.exists { return anyBack }
        return app.toolbars.buttons.firstMatch
    }

    private func waitForPredicate(_ message: String, timeout: TimeInterval, predicate: @escaping () -> Bool) {
        let exp = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [exp], timeout: timeout), .completed, message)
    }

    private func getJSON(_ urlString: String) throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: urlString))
        let done = expectation(description: "GET \(urlString)")
        var result: Result<Data, Error>?
        URLSession.shared.dataTask(with: url) { data, response, error in
            if let error { result = .failure(error) }
            else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                result = .failure(NSError(domain: "DeckUITests", code: http.statusCode))
            } else {
                result = .success(data ?? Data())
            }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        let data = try XCTUnwrap(result).get()
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func writeCount() throws -> Int {
        let json = try getJSON("\(fixtureBase)/test/writes")
        return (json["writes"] as? [Any])?.count ?? 0
    }

    private func rootStatus() throws -> String? {
        let json = try getJSON("\(fixtureBase)/api/triage")
        let threads = json["threads"] as? [[String: Any]] ?? []
        return threads.first(where: { $0["rootId"] as? String == "root" })?["status"] as? String
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
