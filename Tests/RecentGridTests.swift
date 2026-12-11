import XCTest

final class RecentGridTests: XCTestCase {
    func testLatestProjectAndLatestReplyAreTopLeft() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18766"]
        app.launch()
        let home = app.scrollViews["hive-grid"]
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        XCTAssertTrue(home.buttons.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(home.buttons.count, 2)
        let firstProject = topLeft(home.buttons.allElementsBoundByIndex)
        XCTAssertTrue(firstProject.label.contains("@Zulu"), firstProject.label)
        attach(app, "Latest activity project first")
        let newest = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Newest reply")).firstMatch
        firstProject.tap(until: { newest.exists })
        let newerRoot = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Newer root")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        XCTAssertTrue(newerRoot.exists)
        XCTAssertEqual(topLeft([newest, newerRoot]).label, newest.label)
        attach(app, "Old thread with newest reply first")
    }

    private func topLeft(_ cells: [XCUIElement]) -> XCUIElement {
        cells.sorted {
            if abs($0.frame.minY - $1.frame.minY) > 1 { return $0.frame.minY < $1.frame.minY }
            return $0.frame.minX < $1.frame.minX
        }.first!
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
