#if os(iOS)
import XCTest

extension XCUIElement {
    /// On iOS Simulator, the first synthesized tap right after `app.launch()` is occasionally
    /// dropped even when the button is hittable. Retry only while `self` stays present and
    /// `expected()` is still false, so a real app regression still trips the following assertion.
    func tap(until expected: () -> Bool, timeout: TimeInterval = 4, attempts: Int = 3) {
        for _ in 0..<attempts {
            guard !expected(), exists else { return }
            tap()
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if expected() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
    }
}

final class ChatToolsUITests: XCTestCase {
    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    private func press(_ element: XCUIElement, until expected: () -> Bool, timeout: TimeInterval = 4, attempts: Int = 3) {
        element.tap(until: expected, timeout: timeout, attempts: attempts)
    }

    func testQuickReplyUndoDoesNotAttemptToSign() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18770"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        let connect = app.buttons["Connect to Buzz"]
        let disconnect = app.buttons["Disconnect from Buzz on this device"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        press(settings, until: { connect.exists || disconnect.exists })
        if connect.waitForExistence(timeout: 3) { press(connect) }
        XCTAssertTrue(disconnect.waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        let thread = try XCTUnwrap(URL(string: "hive2://thread/" + String(repeating: "d", count: 64)))
        app.open(thread)

        let yes = app.buttons["quick-reply-yes-" + String(repeating: "e", count: 64)]
        XCTAssertTrue(yes.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["quick-reply-yes-" + String(repeating: "f", count: 64)].exists)
        let undo = app.buttons["quick-reply-undo"]
        // Poll quickly inside the 2s undo window; only retry if the tap was dropped (yes stays enabled).
        // Avoid calling waitForExistence after undo appears (its 1s+ poll latency can outlast the 2s undo timer).
        var undoAppeared = false
        for _ in 0..<3 where !undoAppeared && yes.exists && yes.isEnabled {
            press(yes)
            let deadline = Date().addingTimeInterval(0.6)
            while Date() < deadline {
                if undo.exists { undoAppeared = true; break }
                if !yes.isEnabled { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
        }
        XCTAssertTrue(undoAppeared || undo.exists, app.debugDescription)
        press(undo)
        XCTAssertTrue(yes.isEnabled)
        Thread.sleep(forTimeInterval: 2.2)
        XCTAssertTrue(yes.isEnabled, "Undo must keep the question available and avoid a signing attempt.")
        XCTAssertFalse(app.buttons["Retry Yes"].exists)

        // Multiple choice: Send waits for the pick-one answer; all-that-apply toggles; Undo still holds.
        app.open(try XCTUnwrap(URL(string: "hive2://thread/" + String(repeating: "8", count: 64))))
        let multi = String(repeating: "9", count: 64)
        let send = app.buttons["quick-reply-send-" + multi]
        XCTAssertTrue(send.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(send.isEnabled)
        let iphone = app.buttons["quick-reply-1-iphone-" + multi]
        press(iphone, until: { iphone.isSelected })
        XCTAssertTrue(iphone.isSelected, app.debugDescription)
        XCTAssertFalse(send.isEnabled, "The pick-one question still needs an answer.")
        let beta = app.buttons["quick-reply-0-beta-" + multi]
        press(beta, until: { send.isEnabled })
        XCTAssertTrue(send.isEnabled, app.debugDescription)
        press(send, until: { undo.exists }, timeout: 1, attempts: 2)
        XCTAssertTrue(undo.exists, app.debugDescription)
        press(undo)
        Thread.sleep(forTimeInterval: 2.2)
        XCTAssertTrue(send.isEnabled, "Undo must keep the answers available and avoid a signing attempt.")
    }

    func testProjectCanvasAfterPairingAndNewDMSigningBoundary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-baseURL", "http://127.0.0.1:18770"]
        app.launch()
        #if os(macOS)
        app.activate()
        #endif
        let settings = app.buttons["Settings"].firstMatch
        let connect = app.buttons["Connect to Buzz"]
        let disconnect = app.buttons["Disconnect from Buzz on this device"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        press(settings, until: { connect.exists || disconnect.exists })
        if connect.waitForExistence(timeout: 3) { press(connect) }
        XCTAssertTrue(disconnect.waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let canvas = app.buttons["Canvas"].firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        press(channel, until: { canvas.exists })
        XCTAssertTrue(canvas.waitForExistence(timeout: 5)); press(canvas)
        let text = app.staticTexts["project-canvas"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(text.label.contains("Shared decision context"))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Project canvas — public fixture"; shot.lifetime = .keepAlways; add(shot)
        press(app.buttons["Close"].firstMatch)
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10)); press(thread)
        let reaction = app.staticTexts["reaction-long-post-👍"]
        XCTAssertTrue(reaction.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(reaction.label, "👍, 2 reactions")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "react-")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["reaction-long-post-❤️"].exists)
        XCTAssertFalse(app.staticTexts["reaction-long-post-💬"].exists)
        app.terminate(); app.launch()
        let newThread = app.buttons["New Thread"].firstMatch
        XCTAssertTrue(newThread.waitForExistence(timeout: 20))
        // New DM is an owner action: a paired device must still require the
        // owner signer to obtain the relay directory, rather than bypass it.
        let newDM = app.buttons["New DM"]
        let close = app.buttons["Close"].firstMatch
        press(newThread, until: { newDM.exists || close.exists })
        // A project's New Thread goes straight to its composer; use home chooser.
        if !newDM.exists && close.exists {
            press(close)
            app.terminate(); app.launch()
            XCTAssertTrue(newThread.waitForExistence(timeout: 20))
            press(newThread, until: { newDM.exists })
        }
        XCTAssertTrue(newDM.waitForExistence(timeout: 5)); press(newDM)
        let refused = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "Connect your signing identity in Settings.", "Keychain access failed (")).firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: 10), "A triage device token must not grant owner directory access.")
    }
}
#endif

#if os(macOS)
import XCTest

/// Use the isolated Mac host with the local composer fixture on port 18762.
final class MacComposerUITests: XCTestCase {
    func testQuickPromptsRemainVisibleInNewThreadAndReply() throws {
        let app = XCUIApplication(bundleIdentifier: "au.net.x.hive2mac.uitesthost")
        let base = "http://127.0.0.1:18762"
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-hiveUITest", "YES",
                               "-baseURL", base, "-hive2.draft.\(base).channel-0.new", "",
                               "-hive2.draft.\(base).channel-0.root", ""]
        app.launch()
        defer { app.terminate() }
        app.activate()

        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        channel.click()
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10))
        app.buttons["New Thread"].firstMatch.click()
        checkPrompts(app, name: "New Thread")
        thread.click()
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        reply.click()
        checkPrompts(app, name: "Reply")
    }

    private func checkPrompts(_ app: XCUIApplication, name: String) {
        let agent = app.buttons["composer-recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(agent.waitForExistence(timeout: 10))
        let prompts = [app.buttons["composer-quick-continue"], app.buttons["composer-quick-next-step"]]
        for button in prompts {
            XCTAssertTrue(button.exists, "\(name) is missing \(button)")
            XCTAssertFalse(button.isEnabled)
        }
        agent.click()
        let proof = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        proof.name = "Mac composer \(name)"
        proof.lifetime = .keepAlways
        add(proof)
        for button in prompts {
            XCTAssertTrue(button.isEnabled && button.isHittable)
        }
        let close = app.buttons["Close"].firstMatch
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(close.isHittable && send.isHittable)
        XCTAssertLessThanOrEqual(close.frame.maxX, prompts[0].frame.minX)
        XCTAssertLessThanOrEqual(prompts[0].frame.maxX, prompts[1].frame.minX)
        XCTAssertLessThanOrEqual(prompts[1].frame.maxX, send.frame.minX)
        close.click()
        XCTAssertTrue(agent.waitForNonExistence(timeout: 5))
    }
}
#endif
