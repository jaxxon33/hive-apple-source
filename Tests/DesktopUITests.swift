import XCTest

/// Fixture-driven Desktop screen. The model tests do not open this view.
final class DesktopUITests: XCTestCase {
    func testStopStaysVisibleWithFaults() throws {
        #if os(tvOS)
        throw XCTSkip("Television coverage is the Stop focus test.")
        #endif
        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        #endif
        let app = launch()
        openDesktop(app)
        let stop = app.buttons["desktop-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 15))
        let fault = app.staticTexts["Not saved yet."]
        XCTAssertTrue(fault.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Not fully contained."].exists)
        XCTAssertTrue(app.staticTexts["Transport unavailable."].exists)
        XCTAssertFalse(app.buttons["desktop-resume"].exists)
        XCTAssertTrue(stop.isHittable, "Stop must stay on screen with the fault text")
        #if os(macOS)
        XCTAssertTrue(onScreen(fault, in: app), "fault \(fault.frame) window \(app.windows.firstMatch.frame)")
        #else
        XCTAssertTrue(onScreen(fault, in: app))
        #endif
        XCTAssertLessThan(stop.frame.maxY, fault.frame.minY)
        #if os(macOS)
        XCTAssertLessThan(app.windows.firstMatch.frame.height, 420, "Short Mac window")
        #endif
        attach(app, "Desktop Stop stays visible with faults")
    }

    func testTelevisionStopTakesFocus() throws {
        #if !os(tvOS)
        throw XCTSkip("Stop focus is a television check.")
        #else
        let app = launch()
        openDesktop(app)
        let stop = app.buttons["desktop-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 15))
        XCTAssertTrue(stop.hasFocus)
        XCTAssertTrue(app.staticTexts["Not saved yet."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["desktop-resume"].exists)
        attach(app, "TV Desktop Stop focused with faults")
        #endif
    }

    private func launch() -> XCUIApplication {
        #if os(macOS)
        // Explicit identity: a missing launch argument must never select the live app.
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        #else
        let app = XCUIApplication()
        #endif
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18769"]
        #if os(macOS)
        app.launchArguments += ["-desktopShortWindow", "YES"]
        #endif
        #if os(macOS)
        app.launchArguments += ["-hiveUITest", "YES"]
        #endif
        app.launch()
        #if os(macOS)
        app.activate()
        #endif
        return app
    }

    private func openDesktop(_ app: XCUIApplication) {
        let tile = app.buttons["desktop-tile"]
        #if os(macOS)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10), "test app state=\(app.state.rawValue) produced no window after activate")
        #endif
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        #if os(macOS)
        // XCTest's default hittability can reject a clipped centre even when
        // the visible click target below opens the screen successfully.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let visible = tile.frame.intersection(app.scrollViews["hive-grid"].frame)
            return tile.isEnabled && !visible.isNull && visible.width > 2 && visible.height > 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, "desktop-tile needs an enabled, visible click target")
        // The short-window fixture can clip the tile's centre. Click the
        // visible part of the hex rather than XCTest's default centre point.
        let visible = tile.frame.intersection(app.scrollViews["hive-grid"].frame)
        guard !visible.isNull, visible.width > 2, visible.height > 2 else {
            XCTFail("Desktop tile has no visible click target")
            return
        }
        tile.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: visible.midX - tile.frame.minX,
                                 dy: visible.midY - tile.frame.minY)).click()
        #elseif os(tvOS)
        focus(tile)
        XCTAssertTrue(tile.hasFocus)
        XCUIRemote.shared.press(.select)
        #else
        tile.tap(until: { app.buttons["desktop-stop"].exists })
        #endif
    }

    #if os(tvOS)
    private func focus(_ element: XCUIElement) {
        let directions: [XCUIRemote.Button] = [.down, .left, .right, .up]
        for direction in directions {
            for _ in 0..<10 where !element.hasFocus {
                XCUIRemote.shared.press(direction)
            }
        }
    }
    #endif

    private func onScreen(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        #if os(macOS)
        let bounds = app.windows.firstMatch.frame
        #else
        let bounds = app.frame
        #endif
        return element.exists && element.frame.width > 1 && bounds.insetBy(dx: -1, dy: -1).contains(element.frame)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
