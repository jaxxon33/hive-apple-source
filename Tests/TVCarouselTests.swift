import XCTest

/// The Siri Remote walks from the header into the projects, between them, and opens a thread.
final class TVCarouselTests: XCTestCase {
    @MainActor func testRemoteReachesEveryProjectAndOpensAThread() async throws {
        continueAfterFailure = false
        let base = "http://127.0.0.1:18766"
        _ = try await URLSession.shared.data(from: URL(string: base + "/test/activity")!)
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", base]
        app.launch()
        let first = app.buttons["thread-old-root"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        press(.down, until: first, limit: 8)
        attach("TV carousel")
        press(.down, until: app.buttons["thread-new-root"], limit: 1)
        press(.up, until: first, limit: 1)
        for id in ["bravo", "charlie", "delta", "echo"] {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.7)
            let focused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "thread-\(id)")).firstMatch
            XCTAssertTrue(focused.waitForExistence(timeout: 5), "Right moves to \(id)")
            XCTAssertTrue(app.windows.firstMatch.frame.contains(focused.frame), "\(id) is fully on screen")
        }
        attach("TV carousel last project")
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 0.7)
        for _ in 0..<9 { XCUIRemote.shared.press(.down) }
        let last = app.buttons["thread-delta-9"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        press(.down, until: last, limit: 3)
        attach("TV carousel bottom of a project")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Codex"].firstMatch.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        XCTAssertTrue(last.hasFocus, "Back keeps the place")

        // Up past the first thread: the project's tools, then All projects.
        press(.up, until: app.buttons["project-delta"], limit: 14)
        press(.up, until: app.buttons["all-projects"], limit: 4, then: .left)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Nothing open"].waitForExistence(timeout: 5))
        attach("TV all projects")
    }

    @MainActor private func press(_ button: XCUIRemote.Button, until element: XCUIElement, limit: Int, then other: XCUIRemote.Button? = nil) {
        for _ in 0..<limit where !(element.exists && element.hasFocus) {
            XCUIRemote.shared.press(button)
            Thread.sleep(forTimeInterval: 0.4)
            if let other, !element.hasFocus { XCUIRemote.shared.press(other); Thread.sleep(forTimeInterval: 0.4) }
        }
        XCTAssertTrue(element.hasFocus, "\(element) takes focus")
    }

    private func attach(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
