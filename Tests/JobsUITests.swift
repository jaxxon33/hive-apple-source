import XCTest
final class JobsUITests: XCTestCase {
    func testJobsShowFailuresPausedAndUnknown() throws {
        #if os(macOS)
        // Explicit identity: a missing launch argument must never select the live app.
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        #else
        let app = XCUIApplication()
        #endif
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18769"]
        #if os(macOS)
        app.launchArguments += ["-hiveUITest", "YES"]
        #endif
        app.launch()
        #if os(macOS)
        app.activate()
        #endif
        let open = app.buttons["jobs-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        #if os(macOS)
        open.click()
        #elseif os(tvOS)
        for direction: XCUIRemote.Button in [.up,.left,.right] {
            for _ in 0..<8 where !open.hasFocus { XCUIRemote.shared.press(direction) }
        }
        XCTAssertTrue(open.hasFocus)
        XCUIRemote.shared.press(.select)
        #else
        open.tap(until: { app.staticTexts["Failed"].exists })
        #endif
        XCTAssertTrue(app.staticTexts["Failed"].waitForExistence(timeout: 15))
        // Routines: a Hive-made one that got no reply, and a foreign workflow.
        XCTAssertTrue(app.staticTexts["Morning backups"].exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["No reply"].exists)
        XCTAssertTrue(app.staticTexts["Not run yet"].exists)
        #if !os(tvOS)
        XCTAssertTrue(app.buttons["routine-new"].exists)
        XCTAssertTrue(app.staticTexts["Made outside Hive · Delete only"].exists)
        #endif
        XCTAssertTrue(app.staticTexts["Unknown"].exists)
        XCTAssertTrue(app.staticTexts["Schedule state unknown"].exists)
        #if !os(tvOS)
        let paused = app.descendants(matching: .any).matching(identifier: "job-toggle-stills").firstMatch
        #if os(iOS)
        if !paused.exists { app.swipeUp() }
        #endif
        XCTAssertTrue(paused.waitForExistence(timeout: 5), app.debugDescription)
        #endif
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Scheduled jobs — fixture preview"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    #if os(iOS)
    func testNewRoutineFormNeedsProjectAgentAndTask() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18769"]
        app.launch()
        let open = app.buttons["jobs-open"]
        let new = app.buttons["routine-new"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap(until: { new.exists })
        XCTAssertTrue(new.waitForExistence(timeout: 15))
        new.tap()
        XCTAssertTrue(app.navigationBars["New Routine"].waitForExistence(timeout: 10))
        let save = app.buttons["routine-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled, "Saving needs a project, an agent and a task")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "New routine form"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #endif
}
