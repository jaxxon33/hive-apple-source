import XCTest

/// Routines from chat: an agent's routine proposal shows its plain
/// schedule and a Create routine button instead of Approve.
final class RoutineProposalUITests: XCTestCase {
    private func openThread(_ app: XCUIApplication, waitingFor target: XCUIElement) {
        // Next exists from launch before triage loads; wait for the payload so Next has a thread to open.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "need you")).firstMatch.waitForExistence(timeout: 20))
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        next.tap(until: { app.buttons["deck-card"].exists })
        app.buttons["deck-card"].tap(until: { target.exists })
        XCTAssertTrue(target.waitForExistence(timeout: 20))
    }

    func testProposalCardOffersCreateRoutine() {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18772"]
        app.launch()
        let summary = app.descendants(matching: .any)["routine-proposal-routine-card"].firstMatch
        openThread(app, waitingFor: summary)
        XCTAssertTrue(summary.label.hasPrefix("Mon at "), summary.label)
        XCTAssertTrue(summary.label.hasSuffix("→ Helper: check the backups and tell me if any failed"), summary.label)
        let create = app.buttons["approve-routine-card"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        XCTAssertEqual(create.label, "Create routine")
        XCTAssertTrue(app.buttons["deny-routine-card"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["routine-problem-routine-card"].exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "routine-proposal-card"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// An older client's plain Approved reply is not a receipt: the card says no
    /// routine was made and still offers Create routine.
    func testPlainApprovalIsNotRoutineCreated() {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18773"]
        app.launch()
        let note = app.descendants(matching: .any)["routine-not-made-routine-card"].firstMatch
        openThread(app, waitingFor: note)
        XCTAssertFalse(app.descendants(matching: .any)["approval-approved-routine-card"].exists)
        XCTAssertEqual(app.buttons["approve-routine-card"].firstMatch.label, "Create routine")
    }
}
