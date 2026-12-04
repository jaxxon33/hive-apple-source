import XCTest

final class GridTests: XCTestCase {
    func testAllCellsFitAndPinchStillOpensChannelsAndThreads() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", ProcessInfo.processInfo.environment["HIVE_TEST_BASE_URL"] ?? "http://127.0.0.1:18761"]
        app.launch()
        let grid = app.scrollViews["hive-grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 20))
        XCTAssertTrue(grid.buttons.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(grid.buttons.count, 30)
        for cell in grid.buttons.allElementsBoundByIndex {
            XCTAssertTrue(grid.frame.insetBy(dx: -1, dy: -1).contains(cell.frame), "Clipped cell: \(cell.label)")
        }
        attach(app, "iPhone all 30 hexes fitted")
        let cell = grid.buttons.firstMatch
        let initial = cell.frame.height
        grid.pinch(withScale: 2, velocity: 1)
        XCTAssertGreaterThan(cell.frame.height, initial * 1.4)
        attach(app, "iPhone zoomed hive")
        grid.pinch(withScale: 0.1, velocity: -1)
        let fitted = NSPredicate { _, _ in
            grid.buttons.allElementsBoundByIndex.allSatisfy { grid.frame.insetBy(dx: -1, dy: -1).contains($0.frame) }
        }
        expectation(for: fitted, evaluatedWith: grid)
        waitForExpectations(timeout: 5)

        XCUIDevice.shared.orientation = .landscapeLeft
        expectation(for: fitted, evaluatedWith: grid)
        waitForExpectations(timeout: 5)
        attach(app, "iPhone landscape fitted")
        XCUIDevice.shared.orientation = .portrait
        expectation(for: fitted, evaluatedWith: grid)
        waitForExpectations(timeout: 5)
        cell.tap()
        let threadCell = grid.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(threadCell.waitForExistence(timeout: 10))
        let heading = app.staticTexts["#channel-00"]
        XCTAssertTrue(heading.isHittable)
        let headingFrame = heading.frame
        let threadHeight = threadCell.frame.height
        attach(app, "iPhone channel threads fitted")
        grid.pinch(withScale: 2, velocity: 1)
        XCTAssertGreaterThan(threadCell.frame.height, threadHeight * 1.4)
        XCTAssertTrue(heading.isHittable, "Zoomed threads must not cover the channel heading")
        XCTAssertEqual(heading.frame.minY, headingFrame.minY, accuracy: 1)
        XCTAssertEqual(heading.frame.height, headingFrame.height, accuracy: 1)
        attach(app, "iPhone channel threads zoomed")
        grid.pinch(withScale: 0.1, velocity: -1)
        expectation(for: fitted, evaluatedWith: grid)
        waitForExpectations(timeout: 5)
        threadCell.tap()
        let opened = NSPredicate { _, _ in !grid.exists }
        expectation(for: opened, evaluatedWith: app)
        waitForExpectations(timeout: 5)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        // Capture the composited display after the pinch redraw has settled.
        // App-window snapshots can omit transformed SwiftUI content.
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
