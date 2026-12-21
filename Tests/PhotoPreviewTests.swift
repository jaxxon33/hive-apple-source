import XCTest

final class PhotoPreviewTests: XCTestCase {
    func testPostPhotoShowsPreviewAndOpensFullImage() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18765"]
        app.launch()
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        let preview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'message-image-'")).firstMatch
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { preview.exists })
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(app.images["Photo preview"].waitForExistence(timeout: 20), "Preview bytes never loaded through hive-api")
        preview.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Save to Photos"].waitForExistence(timeout: 10), "Long press offers no save option")
        let viewFull = app.buttons["View Full Size"]
        XCTAssertTrue(viewFull.exists)
        // On a cold first launch the menu can still be animating open and swallows the tap,
        // leaving the menu up and no sheet. Tap again only while the menu item is still there.
        let done = app.buttons["Done"]
        for attempt in 0..<3 where !done.exists && viewFull.exists {
            if attempt > 0 { print("View Full Size tap was ignored; retrying (attempt \(attempt + 1))") }
            viewFull.tap()
            _ = done.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 20), "Full-size view has no Share button")
        XCTAssertTrue(app.buttons["Save to Photos"].exists)
        assertZooms(app)
        app.buttons["Done"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
    }

    /// Opens fitted; pinch, double-tap and the toolbar zoom in, and Fit and double-tap zoom back out (2026-12-21 request).
    private func assertZooms(_ app: XCUIApplication) {
        let viewer = app.scrollViews["image-viewer"]
        XCTAssertTrue(viewer.waitForExistence(timeout: 20), "Full-size photo has no zoomable viewer")
        let fit = app.buttons["image-fit"], zoomIn = app.buttons["image-zoom-in"]
        XCTAssertTrue(fit.waitForExistence(timeout: 10) && zoomIn.exists, "No zoom buttons")
        expect(viewer, fitted: true, "Did not open with the whole photo in view")
        XCTAssertFalse(fit.isEnabled)

        viewer.pinch(withScale: 3, velocity: 2)
        expect(viewer, fitted: false, "Pinch did not zoom in")
        XCTAssertTrue(fit.waitForEnabled(), "Fit stays disabled after zooming in")
        fit.tap()
        expect(viewer, fitted: true, "Fit did not show the whole photo again")

        zoomIn.tap()
        expect(viewer, fitted: false, "Zoom In did nothing")
        viewer.doubleTap()
        expect(viewer, fitted: true, "Double-tap on a zoomed photo did not fit it")
        viewer.doubleTap()
        expect(viewer, fitted: false, "Double-tap on a fitted photo did not zoom in")
        // Not checked here: pinching in. XCUITest's pinch(withScale: < 1) changes nothing in the
        // simulator, even from a zoomed state, while spreading always zooms (tried 2026-12-21);
        // UIScrollView handles pinch-in itself, so check it on a device.
    }

    private func expect(_ viewer: XCUIElement, fitted: Bool, _ message: String) {
        let predicate = NSPredicate(format: fitted ? "value BEGINSWITH 'Fitted'" : "NOT (value BEGINSWITH 'Fitted')")
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: viewer)], timeout: 10)
        XCTAssertEqual(result, .completed, "\(message) (viewer value: \(String(describing: viewer.value)))")
        // Zooming animates; a gesture sent mid-animation is ignored, so wait for the zoom to settle.
        var last = viewer.value as? String
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            let now = viewer.value as? String
            if now == last { return }
            last = now
        }
    }
}

private extension XCUIElement {
    func waitForEnabled(timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: self)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
