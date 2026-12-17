import XCTest

final class DriveVideoUITests: XCTestCase {
    /// The post links a Drive video and a Drive document: only the video gets a player.
    func testDriveVideoPlaysInThePost() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18765"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let play = app.buttons["drive-video-play"]
        app.buttons["Next"].firstMatch.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { play.exists })
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons.matching(identifier: "drive-video-play").count, 1)
        XCTAssertEqual(play.label, "Play Promo (30s)")
        let cover = XCTAttachment(screenshot: app.screenshot()); cover.name = "cover"; cover.lifetime = .keepAlways; add(cover)

        for _ in 0..<4 where !play.isHittable { app.swipeUp() }
        play.tap()
        XCTAssertTrue(play.waitForNonExistence(timeout: 20), "The cover never gave way to the player")
        let asked = try rangesAsked()
        XCTAssertFalse(asked.isEmpty, "The player never read the stream")
        let playing = XCTAttachment(screenshot: app.screenshot()); playing.name = "playing"; playing.lifetime = .keepAlways; add(playing)
    }

    /// Ranges the fixture has served, once there are any.
    private func rangesAsked() throws -> [String] {
        for _ in 0..<20 {
            let data = try Data(contentsOf: URL(string: "http://127.0.0.1:18765/test/drive-ranges")!)
            let ranges = try JSONDecoder().decode([String: [String]].self, from: data)["ranges"] ?? []
            if !ranges.isEmpty { return ranges }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return []
    }
}
