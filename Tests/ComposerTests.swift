import XCTest
import UIKit

final class ComposerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.orientation = .portrait
    }

    func testAttachmentPickersOpenWithoutSigning() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        app.buttons["Reply"].tap()
        let signingError = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
            "Connect your signing identity in Settings.", "Keychain access failed ("))
        let photos = app.buttons["Add Photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5)); photos.tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), "The photo picker should open without a signing prompt.")
        XCTAssertEqual(signingError.count, 0)
        cancel.tap()
        XCTAssertTrue(app.textViews["Message text"].waitForExistence(timeout: 5))
        app.buttons["Add Files"].tap()
        // The Files picker is a separate system process; on a busy simulator it took ~10s to appear.
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 20), "The file picker should open without a signing prompt.")
        XCTAssertEqual(signingError.count, 0)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Send"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Attachment picker without signing"; shot.lifetime = .keepAlways; add(shot)
    }

    /// Paul (2026-11-27): talk to agents by voice. The composer offers Speak beside the attachments.
    func testComposerOffersSpeak() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        app.buttons["Reply"].tap()
        let speak = app.buttons["composer-speak"]
        XCTAssertTrue(speak.waitForExistence(timeout: 5))
        XCTAssertEqual(speak.label, "Speak")
        XCTAssertFalse(app.otherElements["voice-reply-banner"].exists, "No banner before a voice send.")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Composer with Speak"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Close"].tap()
    }

    func testHardwareReturnSendsAndShiftReturnAddsLine() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        app.buttons["Reply"].tap()
        let agent = app.buttons["composer-recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        if (agent.value as? String)?.hasPrefix("Selected") == true { agent.tap() }
        let editor = app.textViews["Message text"]
        editor.tap()
        editor.typeText("one")
        // typeKey("\n") is the hardware Return key here; XCUIKeyboardKey.return ("\r") types nothing in the simulator.
        // No recipient yet, so Send is disabled and Return stays a new line.
        editor.typeKey("\n", modifierFlags: [])
        XCTAssertEqual(editor.value as? String, "one\n")
        agent.tap()
        XCTAssertTrue(app.buttons["Send"].isEnabled)
        editor.typeKey("\n", modifierFlags: .shift)
        let beforeSend = editor.value as? String
        XCTAssertEqual(beforeSend, "one\n @Fixture Agent \n")
        let signingError = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
            "Connect your signing identity in Settings.", "Keychain access failed ("))
        XCTAssertEqual(signingError.count, 0)
        // Return with Send enabled sends; the simulator has no signing key, so the send stops at signing.
        editor.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(signingError.firstMatch.waitForExistence(timeout: 5), "Return should have tried to send.")
        XCTAssertEqual(editor.value as? String, beforeSend, "Return that sends must not add a new line.")
        app.buttons["Close"].tap()
    }

    func testThreadAgentOpensComposerWithRecipientSelected() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        let tile = app.buttons["recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        let busy = app.buttons["recipient-" + String(format: "%064x", 1)]
        XCTAssertTrue(busy.waitForExistence(timeout: 5))
        XCTAssertTrue((tile.value as? String)?.contains("Fixture pool: 28% used") == true, "Idle tile ring: \(tile.value ?? "nil")")
        XCTAssertTrue((busy.value as? String)?.hasPrefix("Busy pool: out of quota, back in 2h") == true, "Blocked tile ring: \(busy.value ?? "nil")")
        let rings = XCTAttachment(screenshot: app.screenshot())
        rings.name = "iPhone agent tile quota rings"
        rings.lifetime = .keepAlways
        add(rings)
        tile.tap()
        let editor = app.textViews["Message text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let recipient = app.buttons["composer-recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        XCTAssertTrue((recipient.value as? String)?.hasPrefix("Selected") == true,
                      "The thread tile must select the recipient on the first presentation.")
        XCTAssertEqual(editor.value as? String, "@Fixture Agent ")
        XCTAssertTrue(waitForKeyboardFocus(editor), "The cursor must already be in the message box.")
        app.buttons["Close"].tap()
        tile.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((recipient.value as? String)?.hasPrefix("Selected") == true)
        XCTAssertEqual(editor.value as? String, "@Fixture Agent ", "Reopening must not duplicate the mention.")
        app.buttons["Close"].tap()
    }

    /// Paul (2026-11-07): turning the phone closed an open reply, because the
    /// bottom bar that presented it was replaced by the side column.
    func testOpenReplySurvivesRotation() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        app.buttons["Reply"].tap()
        // No typing: a saved draft would leak into the other composer tests.
        let editor = app.textViews["Message text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "Rotating must keep the reply open.")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        XCTAssertTrue(editor.exists, "Rotating back must keep the reply open.")
        app.buttons["Close"].tap()
    }

    func testReplyRecipientAndDraftSurviveClosingComposer() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762"]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        let reply = app.buttons["Reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5)); reply.tap()
        let agent = app.buttons["composer-recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        if (agent.value as? String)?.hasPrefix("Selected") == true { agent.tap() }
        agent.tap()
        let editor = app.textViews["Message text"]
        // After a hardware-key test the simulator can take a moment to give the box keyboard focus.
        let end = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95))
        end.tap()
        if !waitForKeyboardFocus(editor) { end.tap() }
        XCTAssertTrue(waitForKeyboardFocus(editor), "Tapping the message box must give it keyboard focus.")
        editor.typeText("saved native draft")
        app.buttons["Close"].tap()
        reply.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains("saved native draft") == true)
        XCTAssertTrue((editor.value as? String)?.contains("@Fixture Agent") == true, "Draft: \(editor.value ?? "nil")")
        XCTAssertTrue(app.buttons["Send"].isEnabled)
    }

    func testSelectMessageTextAndPasteIntoReply() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
                               "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        let message = app.textViews["message-body-long-post"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 25, dy: 10)).press(forDuration: 1.2)
        let copy = app.menuItems["Copy"].exists ? app.menuItems["Copy"] : app.buttons["Copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        let selection = XCTAttachment(screenshot: app.screenshot())
        selection.lifetime = .keepAlways
        add(selection)
        copy.tap()
        app.buttons["Reply"].tap()
        let editor = app.textViews["Message text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); editor.tap()
        XCTAssertEqual(editor.value as? String, "")
        editor.press(forDuration: 1.2)
        let paste = editMenuPaste(app)
        XCTAssertTrue(paste.waitForExistence(timeout: 5)); paste.tap()
        // A word selected with the native handles, rather than the entire post.
        XCTAssertEqual(editor.value as? String, "START")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["Close"].tap()
    }

    // Paul (2026-11-20): add someone who is not in the project from the recipient tiles.
    func testAddPeopleTileOpensPickerFromComposer() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        app.buttons["Reply"].tap()
        let addTile = app.buttons["composer-add-people"]
        XCTAssertTrue(addTile.waitForExistence(timeout: 5), "The recipient tiles must end with Add people.")
        XCTAssertTrue(app.buttons["composer-recipient-" + String(repeating: "0", count: 64)].exists)
        addTile.tap()
        XCTAssertTrue(app.staticTexts["Add people"].waitForExistence(timeout: 5))
        // The fixture has no signing key, so the list stays empty and nothing is published.
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Add people picker"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["add-people-close"].tap()
        XCTAssertTrue(app.textViews["Message text"].waitForExistence(timeout: 5))
        XCTAssertTrue(addTile.exists)
    }

    func testNewThreadOffersProjectCreation() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762"]
        app.launch()
        let newThread = app.buttons["New Thread"]
        let newProject = app.buttons["New Project"]
        XCTAssertTrue(newThread.waitForExistence(timeout: 15)); newThread.tap(until: { newProject.exists })
        newProject.tap()
        let name = app.textFields["Project name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture Agent"].waitForExistence(timeout: 5))
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (name.value as? String ?? "").count))
        name.typeText("native project draft")
        app.buttons["Fixture Agent"].tap()
        XCTAssertTrue(app.buttons["Create Project"].isEnabled)
        // No key is installed and no production endpoint is contacted.
    }

    // Paul (2026-11-20): the text box's own Paste (long-press menu, hardware Cmd+V) attaches clipboard images.
    func testLongPressPasteAttachesClipboardImage() {
        let (app, editor) = openReplyWithPNGOnClipboard()
        editor.press(forDuration: 1.2)
        let paste = editMenuPaste(app)
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Long-press must offer Paste when the clipboard holds only an image.")
        paste.tap()
        assertPastedImageAttached(app, editor: editor, how: "long-press Paste")
    }

    func testHardwareCommandVAttachesClipboardImage() {
        let (app, editor) = openReplyWithPNGOnClipboard()
        XCTAssertTrue(waitForKeyboardFocus(editor))
        // One plain hardware key first: until the simulator sees a hardware key it may show the on-screen
        // keyboard, which drops the Command modifier and types "v".
        editor.typeKey("x", modifierFlags: [])
        XCTAssertEqual((editor.value as? String)?.lowercased(), "x")
        editor.typeKey("v", modifierFlags: .command)
        // The simulator still occasionally routes the first Command key through the on-screen keyboard ("xv").
        if (editor.value as? String)?.lowercased() == "xv" {
            editor.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
            editor.typeKey("v", modifierFlags: .command)
        }
        assertPastedImageAttached(app, editor: editor, how: "Cmd+V", text: "x")
    }

    /// The edit menu's Paste (a menu item or button depending on the iOS version).
    func testQuickPromptButtonsSitBetweenCloseAndSendAndSendImmediately() {
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", "",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.new", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap()
        if !thread.waitForExistence(timeout: 5) { channel.tap() }
        XCTAssertTrue(thread.waitForExistence(timeout: 5))

        // 1. New Thread composer: disabled without recipient, enabled once selected, Next step? sends immediately.
        let newThread = app.buttons["New Thread"].firstMatch
        XCTAssertTrue(newThread.waitForExistence(timeout: 5)); newThread.tap()
        let close = app.buttons["Close"]
        let continueBtn = app.buttons["composer-quick-continue"]
        let nextStepBtn = app.buttons["composer-quick-next-step"]
        let send = app.buttons["Send"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 5))
        XCTAssertTrue(nextStepBtn.waitForExistence(timeout: 5))
        XCTAssertTrue(close.exists && send.exists)
        XCTAssertLessThanOrEqual(close.frame.maxX, continueBtn.frame.minX, "Continue must sit right of Close")
        XCTAssertLessThanOrEqual(continueBtn.frame.maxX, nextStepBtn.frame.minX, "Next step? must sit right of Continue")
        XCTAssertLessThanOrEqual(nextStepBtn.frame.maxX, send.frame.minX, "Send must sit right of Next step?")

        let agent = app.buttons["composer-recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        if (agent.value as? String)?.hasPrefix("Selected") == true { agent.tap() }
        XCTAssertFalse(continueBtn.isEnabled, "Continue must stay disabled without a recipient.")
        XCTAssertFalse(nextStepBtn.isEnabled, "Next step? must stay disabled without a recipient.")

        agent.tap()
        XCTAssertTrue(continueBtn.isEnabled)
        XCTAssertTrue(nextStepBtn.isEnabled)

        let signingError = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
            "Connect your signing identity in Settings.", "Keychain access failed ("))
        XCTAssertEqual(signingError.count, 0)
        nextStepBtn.tap()
        XCTAssertTrue(signingError.firstMatch.waitForExistence(timeout: 5), "Next step? must send immediately.")
        let editor = app.textViews["Message text"]
        XCTAssertEqual(editor.value as? String, "@Fixture Agent what's the next step or is this thread ready to be settled?")
        close.tap()

        // 2. Reply composer opened from an agent tile: Continue is enabled immediately and sends.
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        let tile = app.buttons["recipient-" + String(repeating: "0", count: 64)]
        XCTAssertTrue(tile.waitForExistence(timeout: 5)); tile.tap()
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 5))
        XCTAssertTrue(continueBtn.isEnabled)
        XCTAssertEqual(signingError.count, 0)
        continueBtn.tap()
        XCTAssertTrue(signingError.firstMatch.waitForExistence(timeout: 5), "Continue must send immediately.")
        XCTAssertEqual(editor.value as? String, "@Fixture Agent continue.")
        close.tap()
    }

    private func editMenuPaste(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)",
            "Paste", XCUIElement.ElementType.menuItem.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
    }

    private func openReplyWithPNGOnClipboard() -> (XCUIApplication, XCUIElement) {
        let size = CGSize(width: 40, height: 40)
        let png = UIGraphicsImageRenderer(size: size).pngData { ctx in UIColor.systemOrange.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) }
        UIPasteboard.general.items = [["public.png": png]]
        let app = XCUIApplication()
        app.launchArguments = ["-baseURL", "http://127.0.0.1:18762",
            "-hive2.draft.http://127.0.0.1:18762.channel-0.root", ""]
        app.launch()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#channel-00")).firstMatch
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Long post reader fixture")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15)); channel.tap(until: { thread.exists })
        XCTAssertTrue(thread.waitForExistence(timeout: 5)); thread.tap()
        app.buttons["Reply"].tap()
        let editor = app.textViews["Message text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); editor.tap()
        XCTAssertEqual(editor.value as? String, "")
        return (app, editor)
    }

    private func assertPastedImageAttached(_ app: XCUIApplication, editor: XCUIElement, how: String, text: String = "") {
        let attached = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove Pasted-")).firstMatch
        let ok = attached.waitForExistence(timeout: 10)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Image after \(how)"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertTrue(ok, "\(how) must attach the clipboard image.")
        XCTAssertEqual((editor.value as? String)?.lowercased(), text, "\(how) of an image must not put text in the message.")
        app.buttons["Close"].tap()
    }

    private func waitForKeyboardFocus(_ element: XCUIElement) -> Bool {
        for _ in 0..<25 {
            if (element.value(forKey: "hasKeyboardFocus") as? Bool) == true { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }
}
