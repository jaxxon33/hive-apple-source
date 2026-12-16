import XCTest

@MainActor
final class WorkingUITests: XCTestCase {
    func testWorkingCellsAndOnlyTheMatchingAgentThenStop() async throws {
        let base = "http://127.0.0.1:18767"
        _ = try await URLSession.shared.data(from: URL(string: base + "/test/working/on")!)
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", base]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        XCTAssertTrue(wait { (channel.value as? String)?.contains("Agent working") == true })
        #if HIVE2
        for word in ["Needs attention", "Ready to settle", "Waiting", "Quiet"] {
            XCTAssertFalse(channel.label.contains(word), "The colour shows the state; no state words on the cell: " + channel.label)
        }
        #endif
        #if os(tvOS)
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        for _ in 0..<8 where !next.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(next.hasFocus)
        XCUIRemote.shared.press(.select)
        let card = app.buttons["deck-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        for _ in 0..<8 where !card.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(card.hasFocus)
        XCUIRemote.shared.press(.select)
        #else
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 10))
        XCTAssertEqual(thread.value as? String, "Agent working")
        thread.tap()
        #endif
        let agent = app.buttons["recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(agent.waitForExistence(timeout: 10))
        XCTAssertTrue(agent.isEnabled)
        let quota = "Fixture pool: 28% used"
        XCTAssertTrue(wait { (agent.value as? String)?.hasPrefix("Working, " + quota) == true })
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Thread agent working"; attachment.lifetime = .keepAlways; add(attachment)
        _ = try await URLSession.shared.data(from: URL(string: base + "/test/working/off")!)
        XCTAssertTrue(wait { (agent.value as? String)?.hasPrefix(quota) == true })
        let idle = XCTAttachment(screenshot: app.screenshot())
        idle.name = "Thread agent idle"; idle.lifetime = .keepAlways; add(idle)
    }
    private func wait(_ condition: @escaping () -> Bool) -> Bool {
        let predicate = NSPredicate { _, _ in condition() }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 10) == .completed
    }
}
