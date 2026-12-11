#if os(iOS)
import XCTest

final class HostedProviderUITests: XCTestCase {
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    private func enter(_ value: String, in field: XCUIElement, app: XCUIApplication) {
        reveal(field, in: app)
        field.tap()
        let previous = field.value as? String ?? ""
        if !previous.isEmpty && previous != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        field.typeText(value + "\n")
    }
    func testConnectionValidationIsVisibleBesideSubmit() {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18770"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20)); settings.tap(until: { !settings.exists })
        let agents = app.buttons["Agents…"]
        reveal(agents, in: app); agents.tap()
        let id = app.textFields["provider-id-input"]
        XCTAssertTrue(id.waitForExistence(timeout: 15))
        let endpoint = app.textFields["provider-endpoint-input"]
        enter("phone test", in: id, app: app)
        enter("https://provider.example/v1", in: endpoint, app: app)
        let submit = app.buttons["Add connection"]
        reveal(submit, in: app); submit.tap()
        let feedback = app.staticTexts["provider-feedback"]
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        XCTAssertTrue(feedback.label.contains("Hyphens") || feedback.label.contains("hyphens"))
        XCTAssertTrue(feedback.isHittable, "Validation must be visible at the form, not at the top of the scroll.")
        XCTAssertLessThan(abs(feedback.frame.minY - submit.frame.maxY), 100)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Provider form — visible validation"; shot.lifetime = .keepAlways; add(shot)
        enter("phonetest", in: id, app: app)
        enter("not a URL", in: endpoint, app: app)
        reveal(submit, in: app); submit.tap()
        XCTAssertTrue(feedback.label.contains("API base URL"), feedback.label)
        XCTAssertTrue(feedback.isHittable)
    }
}
#endif
