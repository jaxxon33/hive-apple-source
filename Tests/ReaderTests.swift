import XCTest
import Vision

final class ReaderTests: XCTestCase {
    func testOneCardAndContinuousReader() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", ProcessInfo.processInfo.environment["HIVE_TEST_BASE_URL"] ?? "http://127.0.0.1:18761"]
        app.launch()
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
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
        let post = app.buttons["message-long-post"]
        XCTAssertTrue(post.waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons.matching(identifier: "message-long-post").count, 1)
        // The subject stays at the top of the side column, not above the messages.
        let subject = app.staticTexts["thread-subject"]
        XCTAssertTrue(subject.exists)
        XCTAssertEqual(subject.label, "Long post reader fixture")
        XCTAssertGreaterThan(subject.frame.minX, post.frame.maxX)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'continued'")).firstMatch.exists)
        // Paul (2026-11-07): with many reply tiles the side column grew past
        // the screen and took the reader with it, hiding the last message.
        let screen = app.windows.firstMatch.frame
        let threadScroll = app.scrollViews.containing(.button, identifier: "message-long-post").firstMatch
        XCTAssertTrue(threadScroll.exists)
        XCTAssertLessThanOrEqual(threadScroll.frame.maxY, screen.maxY + 1, "The reader must end on screen.")
        XCTAssertLessThanOrEqual(post.frame.maxY, screen.maxY + 1, "The newest message must be fully visible.")
        for _ in 0..<8 {
            if post.hasFocus { break }
            XCUIRemote.shared.press(.left)
        }
        XCTAssertTrue(post.hasFocus)
        XCUIRemote.shared.press(.select)
        let reader = app.textViews["full-post-text"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        XCTAssertTrue(reader.hasFocus)
        let value = reader.value as? String ?? ""
        XCTAssertTrue(value.contains("START OF LONG POST"))
        XCTAssertTrue(value.contains("END OF LONG POST"))
        let top = app.screenshot()
        attach(top, "TV continuous reader top")
        for _ in 0..<16 { XCUIRemote.shared.press(.down) }
        let bottom = app.screenshot()
        attach(bottom, "TV continuous reader bottom")
        XCTAssertNotEqual(top.pngRepresentation, bottom.pngRepresentation)
        XCTAssertTrue(try visibleText(bottom).contains("END OF LONG POST"))
        for _ in 0..<16 { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(try visibleText(app.screenshot()).contains("START OF LONG POST"))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(post.waitForExistence(timeout: 10))
    }

    func testHeaderButtonsReachableFromHive() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", ProcessInfo.processInfo.environment["HIVE_TEST_BASE_URL"] ?? "http://127.0.0.1:18761"]
        app.launch()
        let next = app.buttons["Next"].firstMatch
        let settings = app.buttons["Settings"].firstMatch
        let search = app.buttons["hive-search"]
        // This file also belongs to legacy Hive, whose header has no Search.
        // Use the test target identity so missing Search in Hive 2 still fails.
        let expectsSearch = Bundle(for: ReaderTests.self).bundleIdentifier == "au.net.x.hive2tv.uitests"
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        if expectsSearch { XCTAssertTrue(search.waitForExistence(timeout: 5)) }
        else { XCTAssertFalse(search.exists) }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "channel-00")).firstMatch.waitForExistence(timeout: 20))
        let newThread = app.buttons["New Thread"].firstMatch
        // Start inside the hive, then swipe up the way a person would.
        for _ in 0..<3 { XCUIRemote.shared.press(.down) }
        XCTAssertFalse(next.hasFocus || (expectsSearch && search.hasFocus) || settings.hasFocus || (newThread.exists && newThread.hasFocus))
        var visited: [String] = []
        for _ in 0..<6 {
            if next.hasFocus || (expectsSearch && search.hasFocus) || settings.hasFocus || (newThread.exists && newThread.hasFocus) { break }
            XCUIRemote.shared.press(.up)
            visited.append(focusedLabel(app))
        }
        XCTAssertTrue(next.hasFocus || (expectsSearch && search.hasFocus) || settings.hasFocus || (newThread.exists && newThread.hasFocus), "up never reached the header: \(visited)")
        // Check every expected stop in both directions for each app's header.
        if settings.hasFocus { XCUIRemote.shared.press(.left) }
        if expectsSearch && search.hasFocus { XCUIRemote.shared.press(.left) }
        let jobs = app.buttons["jobs-open"]
        if (newThread.exists && newThread.hasFocus) || (jobs.exists && jobs.hasFocus) {
            for _ in 0..<3 where !next.hasFocus { XCUIRemote.shared.press(.right) }
        }
        XCTAssertTrue(next.hasFocus, "Next not reachable in header: \(focusedLabel(app))")
        XCUIRemote.shared.press(.right)
        if expectsSearch {
            XCTAssertTrue(search.hasFocus, "Search not focusable next to Next: \(focusedLabel(app))")
            XCUIRemote.shared.press(.right)
        }
        XCTAssertTrue(settings.hasFocus, "Settings not reachable from Next: \(focusedLabel(app))")
        XCUIRemote.shared.press(.left)
        if expectsSearch {
            XCTAssertTrue(search.hasFocus, "Search not focusable next to Settings: \(focusedLabel(app))")
            XCUIRemote.shared.press(.left)
        }
        XCTAssertTrue(next.hasFocus, "Next not reachable from Settings: \(focusedLabel(app))")
        XCUIRemote.shared.press(.select)
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        for _ in 0..<8 where !card.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(card.hasFocus, "Deck card not focused: \(focusedLabel(app))")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["message-long-post"].waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        for _ in 0..<4 where !settings.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(settings.hasFocus, "Settings lost after returning: \(focusedLabel(app))")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 10))
    }

    private func focusedLabel(_ app: XCUIApplication) -> String {
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return focused.exists ? "\(focused.elementType.rawValue):\(focused.label)" : "none"
    }

    private func visibleText(_ screenshot: XCUIScreenshot) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(data: screenshot.pngRepresentation).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    private func attach(_ screenshot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
