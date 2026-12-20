import XCTest

/// The project carousel on home, against the fixture with several busy projects (port 18766).
final class CarouselUITests: XCTestCase {
    private let base = "http://127.0.0.1:18766"

    override func setUp() async throws {
        continueAfterFailure = false
        _ = try await URLSession.shared.data(from: URL(string: base + "/test/activity")!)
    }

    @MainActor func testPhoneSwipesTabsAndKeepsItsPlace() async throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "One column is the phone layout.")
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let zulu = app.buttons["tab-zulu"], bravo = app.buttons["tab-bravo"], delta = app.buttons["tab-delta"]
        XCTAssertTrue(zulu.waitForExistence(timeout: 20))
        XCTAssertTrue(zulu.isSelected, "The latest project comes first")
        let newest = app.buttons["thread-old-root"], older = app.buttons["thread-new-root"]
        XCTAssertTrue(newest.isHittable)
        XCTAssertLessThan(newest.frame.minY, older.frame.minY, "The latest reply comes first")
        XCTAssertTrue(wait { newest.value as? String == "Agent working" })
        attach(app, "iPhone carousel")

        // One swipe, one project.
        swipe(app, from: 0.9, to: 0.2)
        XCTAssertTrue(wait { bravo.isSelected })
        XCTAssertTrue(app.buttons["thread-bravo-0"].isHittable)
        delta.tap(until: { delta.isSelected })
        XCTAssertTrue(app.buttons["thread-delta-0"].waitForExistence(timeout: 5))

        // Its place survives a thread, another project, and new activity elsewhere.
        let card = app.buttons["thread-delta-7"]
        for _ in 0..<6 where !(card.exists && card.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(card.isHittable)
        attach(app, "iPhone carousel scrolled")
        Thread.sleep(forTimeInterval: 1)
        let place = card.frame.minY
        card.tap()
        XCTAssertTrue(app.staticTexts["Codex"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(wait { card.isHittable && delta.isSelected })
        XCTAssertEqual(card.frame.minY, place, accuracy: 12, "Back from a thread")
        swipe(app, from: 0.1, to: 0.8)
        XCTAssertTrue(wait { !delta.isSelected })
        swipe(app, from: 0.9, to: 0.2)
        XCTAssertTrue(wait { delta.isSelected && card.isHittable })
        XCTAssertEqual(card.frame.minY, place, accuracy: 12, "Back from another project")
        _ = try await URLSession.shared.data(from: URL(string: base + "/test/activity?channel=echo")!)
        let echo = app.buttons["tab-echo"]
        Thread.sleep(forTimeInterval: 4)
        XCTAssertGreaterThan(echo.frame.minX, delta.frame.minX, "New activity moves no project while home is in front")
        XCTAssertTrue(delta.isSelected, "New activity must not move the project being read")
        attach(app, "iPhone carousel after new activity elsewhere")
        XCTAssertTrue(card.isHittable)
        // Coming back from a thread sorts again, still on the project being read.
        card.tap()
        XCTAssertTrue(app.staticTexts["Codex"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(wait { echo.exists && echo.frame.minX < app.buttons["tab-delta"].frame.minX })
        XCTAssertTrue(delta.isSelected)
    }

    /// A reply that lands just before a tap must not put another thread under the finger.
    @MainActor func testNothingMovesUnderAFinger() async throws {
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        let target = app.buttons["thread-new-root"], zulu = app.buttons["tab-zulu"], echo = app.buttons["tab-echo"]
        XCTAssertTrue(target.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 4)
        let place = target.frame
        try await activity("?channel=echo")
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertEqual(target.frame, place, "New activity elsewhere moves nothing")
        }
        XCTAssertLessThan(zulu.frame.minX, echo.frame.minX)
        // The thread above loses its last line, gets it back, and is then settled.
        let above = app.buttons["thread-old-root"], aboveAt = above.frame
        XCTAssertLessThan(aboveAt.minY, place.minY)
        for (change, says) in [("?plain=old-root", ", You,"), ("", ", Codex,"), ("?closed=old-root", ", Closed,")] {
            try await activity(change)
            XCTAssertTrue(wait { above.label.contains(says) }, above.label)
            XCTAssertEqual(above.frame, aboveAt, change)
            XCTAssertEqual(target.frame, place, "Still there after \(change)")
        }
        attach(app, "A closed thread keeps its place")
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.midY)).tap()
        XCTAssertTrue(app.staticTexts["Newer root"].firstMatch.waitForExistence(timeout: 10), "The tap opened the thread that was there")
        attach(app, "The thread under the finger")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(wait { echo.exists && target.exists && !above.exists }, "Back on home, the closed one is gone")
        try await activity("?channel=echo")
        app.buttons["all-projects"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(wait { echo.exists && zulu.exists && echo.frame.minX < zulu.frame.minX }, "Newest first again")
        attach(app, "Sorted on return")
    }

    @MainActor func testHeaderKeepsNewThreadAndJobsOnTheTitleLine() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(app.buttons["tab-zulu"].waitForExistence(timeout: 20))
        // New Thread and Jobs are icons beside the title, so Jobs has no row of its own (2026-12-18).
        for button in [app.buttons["New Thread"].firstMatch, app.buttons["jobs-open"], app.buttons["Next"]] {
            XCTAssertTrue(wait { button.exists && button.isHittable }, button.debugDescription)
            XCTAssertEqual(button.frame.midY, settings.frame.midY, accuracy: 8, "\(button.label) shares the title line")
        }
        XCTAssertLessThanOrEqual(settings.frame.maxX, app.windows.firstMatch.frame.maxX, "Settings fits on screen")
        attach(app, "Header in portrait")
    }

    @MainActor func testAllProjectsReachesEveryProject() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let all = app.buttons["all-projects"]
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        let charlie = app.buttons["row-charlie"]
        all.tap(until: { charlie.exists })
        XCTAssertTrue(charlie.waitForExistence(timeout: 5))
        for title in ["Open", "Nothing open", "Quiet"] { XCTAssertTrue(reveal(app.staticTexts[title], in: app), title) }
        attach(app, "All projects")
        for id in ["row-alpha", "row-old-one", "row-old-two"] { XCTAssertTrue(reveal(app.buttons[id], in: app), id) }
        for _ in 0..<4 where !charlie.isHittable { app.swipeDown() }
        charlie.tap()
        XCTAssertTrue(wait { app.buttons["thread-charlie-0"].exists && app.buttons["thread-charlie-0"].isHittable })
        if UIDevice.current.userInterfaceIdiom == .phone { XCTAssertTrue(app.buttons["tab-charlie"].isSelected) }

        // The project's own page keeps its tools.
        app.buttons["project-charlie"].tap(until: { app.buttons["Canvas"].exists })
        XCTAssertTrue(app.buttons["Members"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["#Charlie"].exists)
        XCTAssertTrue(app.buttons["thread-charlie-0"].isHittable)
        attach(app, "Project page")
    }

    @MainActor func testPhoneOnItsSideKeepsThreadsReadable() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        let project = app.buttons["project-zulu"]
        XCTAssertTrue(project.waitForExistence(timeout: 20))
        // The header is one thin line: counts beside the title and Settings, no colour key or GPU bar.
        let needYou = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch
        XCTAssertTrue(wait { needYou.exists && needYou.isHittable })
        XCTAssertEqual(needYou.frame.midY, app.buttons["Settings"].frame.midY, accuracy: 8, "Counts share the title line")
        XCTAssertTrue(app.buttons["jobs-open"].isHittable)
        XCTAssertFalse(app.staticTexts["Needs attention"].exists)
        XCTAssertTrue(app.buttons["thread-old-root"].isHittable, "The first thread shows without scrolling")
        XCTAssertLessThan(app.buttons["all-projects"].frame.minY, app.windows.firstMatch.frame.height * 0.3)
        // The page scrolls up to the projects instead of squeezing them.
        for _ in 0..<4 where !app.buttons["thread-old-root"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["thread-old-root"].isHittable)
        XCTAssertGreaterThanOrEqual(app.scrollViews["project-carousel"].frame.height, 200)
        assertTabsBesideAllProjects(app)
        attach(app, "iPhone landscape carousel")
    }

    @MainActor func testWideScreenPagesThroughWholeProjects() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "Several columns need an iPad or a Mac.")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        let range = app.staticTexts["project-range"]
        XCTAssertTrue(range.waitForExistence(timeout: 20))
        XCTAssertTrue(range.label.hasPrefix("1–"), range.label)
        let lane = app.scrollViews["project-carousel"].frame
        for id in ["zulu", "bravo"] { XCTAssertTrue(lane.insetBy(dx: -1, dy: -1).contains(app.buttons["project-\(id)"].frame), id) }
        XCTAssertFalse(app.buttons["Previous projects"].isEnabled)
        assertTabsBesideAllProjects(app)
        XCTAssertTrue(app.buttons["tab-zulu"].isSelected && app.buttons["tab-bravo"].isSelected, "Every project on screen is highlighted")
        XCTAssertFalse(app.buttons["tab-echo"].isSelected)
        attach(app, "iPad carousel")
        app.buttons["Next projects"].tap()
        XCTAssertTrue(wait { range.label.hasSuffix("5 of 5") })
        XCTAssertFalse(app.buttons["Next projects"].isEnabled)
        XCTAssertTrue(app.buttons["thread-echo-0"].isHittable)
        XCTAssertTrue(wait { app.buttons["tab-echo"].isSelected && !app.buttons["tab-zulu"].isSelected })

        // A tab already on screen moves nothing; one off screen brings its project in.
        let last = range.label
        app.buttons["tab-echo"].tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(range.label, last)
        app.buttons["tab-zulu"].tap()
        XCTAssertTrue(wait { range.label.hasPrefix("1–") && app.buttons["tab-zulu"].isSelected })
        app.buttons["Next projects"].tap()
        XCTAssertTrue(wait { range.label.hasSuffix("5 of 5") })
        attach(app, "iPad carousel last page")

        // Keyboard: left and right browse, down and Return open a thread. An iPad wakes on the first key.
        app.typeKey(.leftArrow, modifierFlags: [])
        Thread.sleep(forTimeInterval: 2)
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(wait { range.label.hasPrefix("1–") })
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        attach(app, "iPad keyboard selection")
        app.typeKey("\n", modifierFlags: []) // .return types nothing in the simulator
        XCTAssertTrue(app.staticTexts["Codex"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(range.exists)
    }

    @MainActor func testKeyboardSelectionStaysOnScreen() async throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "Arrow keys between columns need an iPad or a Mac.")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        let range = app.staticTexts["project-range"]
        XCTAssertTrue(range.waitForExistence(timeout: 20))
        func card(_ id: String) -> XCUIElement { app.buttons["thread-\(id)"] }
        func press(_ key: XCUIKeyboardKey) { app.typeKey(key, modifierFlags: []); Thread.sleep(forTimeInterval: 0.4) }
        press(.leftArrow) // Wakes the keyboard.
        Thread.sleep(forTimeInterval: 2)
        press(.downArrow)
        XCTAssertTrue(wait { card("old-root").isSelected })

        // The last column on screen, then a project from beyond it becomes the newest: nothing moves.
        press(.rightArrow); press(.rightArrow)
        XCTAssertTrue(wait { card("charlie-0").isSelected })
        try await activity("?channel=echo")
        Thread.sleep(forTimeInterval: 4)
        XCTAssertLessThan(app.buttons["tab-zulu"].frame.minX, app.buttons["tab-echo"].frame.minX)
        XCTAssertTrue(card("charlie-0").isSelected)
        let lane = app.scrollViews["project-carousel"].frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(lane.contains(card("charlie-0").frame), "The selected card stays on screen")
        attach(app, "iPad selection after new activity")

        // Paged away by hand, nothing is selected and Return opens nothing.
        try await activity("")
        Thread.sleep(forTimeInterval: 2)
        if app.buttons["Previous projects"].isEnabled { app.buttons["Previous projects"].tap() }
        XCTAssertTrue(wait { range.label.hasPrefix("1–") })
        press(.downArrow)
        if !card("old-root").isSelected { press(.leftArrow); press(.leftArrow) }
        XCTAssertTrue(wait { card("old-root").isSelected || card("new-root").isSelected })
        app.buttons["Next projects"].tap()
        XCTAssertTrue(wait { range.label.hasSuffix("5 of 5") })
        app.typeKey("\n", modifierFlags: [])
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(range.exists, "Return must not open a thread that is off screen")
        app.buttons["Previous projects"].tap()
        XCTAssertTrue(wait { range.label.hasPrefix("1–") })
        XCTAssertFalse(card("old-root").isSelected || card("new-root").isSelected, "Nothing is still selected")

        // Bravo's agent is working and nothing is open there, once its closed cards are gone: the arrows cross it.
        try await activity("?empty=bravo")
        XCTAssertTrue(wait { card("bravo-0").label.contains(", Closed,") }, card("bravo-0").label)
        app.buttons["all-projects"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(wait { !card("bravo-0").exists && app.buttons["project-bravo"].exists })
        press(.downArrow)
        XCTAssertTrue(wait { card("old-root").isSelected })
        press(.rightArrow)
        XCTAssertTrue(wait { card("charlie-0").isSelected }, "Right crosses the empty project")
        press(.leftArrow)
        XCTAssertTrue(wait { card("old-root").isSelected }, "Left crosses back")
        app.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Codex"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(range.exists)
    }

    /// The project names sit on one line with All projects, as on a phone held upright.
    @MainActor private func assertTabsBesideAllProjects(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let all = app.buttons["all-projects"].frame, tab = app.buttons["tab-zulu"].frame
        XCTAssertFalse(tab.isEmpty, "tab-zulu", file: file, line: line)
        XCTAssertEqual(all.midY, tab.midY, accuracy: 6, "Tabs share the All projects row", file: file, line: line)
        XCTAssertLessThan(tab.maxY, app.scrollViews["project-carousel"].frame.minY + 1, file: file, line: line)
    }

    private func activity(_ query: String) async throws {
        _ = try await URLSession.shared.data(from: URL(string: base + "/test/activity" + query)!)
    }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", base]
        app.launch()
        return app
    }

    /// A slow drag across the middle of the projects.
    @MainActor private func swipe(_ app: XCUIApplication, from: Double, to: Double) {
        let lane = app.scrollViews["project-carousel"]
        lane.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.6))
            .press(forDuration: 0.05, thenDragTo: lane.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.6)))
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<5 where !(element.exists && element.isHittable) { app.swipeUp() }
        return element.exists
    }

    @MainActor private func wait(_ condition: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 10) == .completed
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
