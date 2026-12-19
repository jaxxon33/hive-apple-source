import XCTest

final class PushTests: XCTestCase {
    func testDelayedOpenCannotReplaceNewerNavigation() {
        var pending = PendingThreadOpen()
        let slow = pending.begin()
        let newer = pending.begin()
        XCTAssertTrue(pending.accepts(newer))
        XCTAssertFalse(pending.accepts(slow))
        pending.invalidate() // a manual navigation or server change
        XCTAssertFalse(pending.accepts(newer))
        XCTAssertFalse(pending.accepts(slow))
    }

    func testTokenIsLowercaseHex() {
        XCTAssertEqual(PushToken.hex(Data([0x00, 0xAB, 0x0F, 0xFF])), "00ab0fff")
    }

    func testRegistrationBody() {
        let reg = PushRegistration(token: "ab12", environment: .sandbox, deviceName: "Owner’s iPhone")
        let body = reg.body
        XCTAssertEqual(Set(body.keys), ["token", "environment", "deviceName"])
        XCTAssertEqual(body["token"] as? String, "ab12")
        XCTAssertEqual(body["environment"] as? String, "sandbox")
        XCTAssertEqual(body["deviceName"] as? String, "Owner’s iPhone")
        XCTAssertEqual(PushRegistration.unregisterBody(token: "ab12") as? [String: String], ["token": "ab12"])
    }

    func testRootIdFromAlertPayload() {
        let info: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "t", "body": "b"], "badge": 2, "thread-id": "abcdef01"],
            "channelId": "c0ffee00-0000-0000-0000-000000000000", "rootId": "ABCDEF01",
        ]
        XCTAssertEqual(PushPayload.rootId(info), "ABCDEF01")
    }

    func testRootIdFallsBackToThreadId() {
        XCTAssertEqual(PushPayload.rootId(["aps": ["thread-id": "deadbeef"]]), "deadbeef")
    }

    func testBadgeOnlyAndBadIdsHaveNoRoute() {
        XCTAssertNil(PushPayload.rootId(["aps": ["badge": 3]]))
        XCTAssertNil(PushPayload.rootId(["rootId": ""]))
        XCTAssertNil(PushPayload.rootId(["rootId": "../etc"]))
        XCTAssertNil(PushPayload.rootId(["rootId": String(repeating: "a", count: 129)]))
        XCTAssertNil(PushPayload.rootId(["rootId": 5]))
    }

    func testActionTargetNeedsTheMessage() {
        let last = String(repeating: "a", count: 64)
        let info: [AnyHashable: Any] = ["rootId": "abcdef01", "lastId": last, "lastAt": "2026-10-11T00:00:00.000Z"]
        XCTAssertEqual(PushAction.target(info), .init(rootId: "abcdef01", lastId: last, lastAt: "2026-10-11T00:00:00.000Z"))
        XCTAssertNil(PushAction.target(["rootId": "abcdef01", "lastAt": "x"]))
        XCTAssertNil(PushAction.target(["rootId": "abcdef01", "lastId": "short", "lastAt": "x"]))
        XCTAssertNil(PushAction.target(["lastId": last, "lastAt": "x"]))
    }

    func testForegroundPresentation() {
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "aa"), .listOnly)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "bb"), .bannerAndSound)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: nil), .bannerAndSound)
        XCTAssertEqual(PushForeground.presentation(rootId: nil, viewing: nil), .bannerAndSound)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "aa", suppressSound: true), .listOnly)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "bb", suppressSound: true), .bannerOnly)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: nil, suppressSound: true), .bannerOnly)
    }

    // MARK: - Pending Send Local Nudge

    func testPendingSendNudgeSchedulesWhenLeavingDuringFaceID() {
        var tracker = PendingSendNudge.Tracker()
        let t0 = Date(timeIntervalSince1970: 8_000)
        let rootId = "abcdef0123456789"

        let token = tracker.begin(kind: .reply, rootId: rootId)
        XCTAssertEqual(
            tracker.didEnterBackground(at: t0),
            .scheduleNudge(
                .init(
                    title: "Message not sent",
                    body: "Open Hive to finish sending with Face ID.",
                    rootId: rootId
                ),
                delay: PendingSendNudge.backgroundNudgeDelay
            )
        )

        // Face ID failing in background afterwards does not double-schedule.
        XCTAssertEqual(tracker.fail(token, state: .background, at: t0.addingTimeInterval(0.1)), .none)

        // Returning to Hive clears the scheduled/delivered notification.
        XCTAssertTrue(tracker.didBecomeActive())
        XCTAssertFalse(tracker.nudgeScheduled)
    }

    func testPendingSendNudgeHandlesFailWhileInactiveBeforeBackground() {
        var tracker = PendingSendNudge.Tracker()
        let t0 = Date(timeIntervalSince1970: 9_000)
        let rootId = "deadbeef"

        // Order B: swiping Home cancels Face ID while still .inactive, then enters .background.
        let token = tracker.begin(kind: .approval, rootId: rootId)
        XCTAssertEqual(tracker.fail(token, state: .inactive, at: t0), .none)
        XCTAssertEqual(
            tracker.didEnterBackground(at: t0.addingTimeInterval(0.2)),
            .scheduleNudge(
                .init(
                    title: "Approval not sent",
                    body: "Open Hive to confirm with Face ID.",
                    rootId: rootId
                ),
                delay: PendingSendNudge.backgroundNudgeDelay
            )
        )

        // Contrast: tapping Cancel on Face ID and staying in Hive (.inactive -> .active) does not notify.
        XCTAssertTrue(tracker.didBecomeActive())
        let token2 = tracker.begin(kind: .reply, rootId: rootId)
        XCTAssertEqual(tracker.fail(token2, state: .inactive, at: t0.addingTimeInterval(5)), .none)
        XCTAssertTrue(tracker.didBecomeActive())
        XCTAssertEqual(tracker.didEnterBackground(at: t0.addingTimeInterval(6)), .none)
    }

    func testPendingSendNudgeHandlesQuickChoiceUndoVsLeave() {
        var tracker = PendingSendNudge.Tracker()
        let t0 = Date(timeIntervalSince1970: 10_000)
        let rootId = "1234abcd"

        // Intentional Undo never notifies when leaving later.
        let undone = tracker.begin(kind: .quickChoice, rootId: rootId)
        XCTAssertTrue(tracker.cancel(undone))
        XCTAssertEqual(tracker.didEnterBackground(at: t0), .none)

        // Leaving during the 2-second quick-choice window triggers "Choice not sent".
        let left = tracker.begin(kind: .quickChoice, rootId: rootId)
        tracker.markInterruptedByLeave(left, at: t0.addingTimeInterval(1))
        XCTAssertEqual(
            tracker.didEnterBackground(at: t0.addingTimeInterval(1.2)),
            .scheduleNudge(
                .init(
                    title: "Choice not sent",
                    body: "Open Hive to confirm with Face ID.",
                    rootId: rootId
                ),
                delay: PendingSendNudge.backgroundNudgeDelay
            )
        )

        // Returning without ever backgrounding clears an interrupted quick choice.
        XCTAssertTrue(tracker.didBecomeActive())
        let peek = tracker.begin(kind: .quickChoice, rootId: rootId)
        tracker.markInterruptedByLeave(peek, at: t0.addingTimeInterval(3))
        XCTAssertTrue(tracker.didBecomeActive())
        XCTAssertEqual(tracker.didEnterBackground(at: t0.addingTimeInterval(4)), .none)
    }

    func testPendingSendNudgeSubmittingKeepsAliveAndOnlyNotifiesOnFailureOrExpiry() {
        var tracker = PendingSendNudge.Tracker()
        let t0 = Date(timeIntervalSince1970: 11_000)
        let rootId = "cafe0123"

        // Leaving after Face ID succeeded while relay POST is finishing keeps alive without false alarm.
        let ok = tracker.begin(kind: .reply, rootId: rootId)
        tracker.markSubmitting(ok)
        XCTAssertEqual(tracker.didEnterBackground(at: t0), .keepAliveForSubmitting)
        XCTAssertTrue(tracker.hasSubmittingEntries)
        XCTAssertTrue(tracker.complete(ok))
        XCTAssertFalse(tracker.hasSubmittingEntries)

        // If relay POST fails in background, notify immediately.
        let failed = tracker.begin(kind: .reply, rootId: rootId)
        tracker.markSubmitting(failed)
        XCTAssertEqual(tracker.didEnterBackground(at: t0.addingTimeInterval(10)), .keepAliveForSubmitting)
        XCTAssertEqual(
            tracker.fail(failed, state: .background, at: t0.addingTimeInterval(11)),
            .scheduleNudgeNow(
                .init(
                    title: "Message not sent",
                    body: "Your draft is saved. Open Hive to retry.",
                    rootId: rootId
                )
            )
        )

        // If the background task expires before relay finishes, notify once.
        XCTAssertTrue(tracker.didBecomeActive())
        let slow = tracker.begin(kind: .reply, rootId: nil)
        tracker.markSubmitting(slow)
        XCTAssertEqual(tracker.didEnterBackground(at: t0.addingTimeInterval(20)), .keepAliveForSubmitting)
        let expired = tracker.backgroundTaskExpired()
        XCTAssertEqual(
            expired,
            .init(
                title: "Message not sent",
                body: "Your draft is saved. Open Hive to retry.",
                rootId: nil
            )
        )
        XCTAssertEqual(expired?.userInfo, [:])
        XCTAssertNil(tracker.backgroundTaskExpired())
    }

    func testPendingSendNudgeIdentifierAndSanitizedUserInfo() {
        XCTAssertTrue(PendingSendNudge.isPendingSendNudge(identifier: PendingSendNudge.notificationIdentifier))
        XCTAssertFalse(PendingSendNudge.isPendingSendNudge(identifier: "other-id"))

        let valid = PendingSendNudge.NotificationContent.make(kind: .reply, reason: .awaitingAuth, rootId: "abcdef01")
        XCTAssertEqual(valid.userInfo, ["rootId": "abcdef01"])

        let invalid = PendingSendNudge.NotificationContent.make(kind: .reply, reason: .awaitingAuth, rootId: "../bad")
        XCTAssertNil(invalid.rootId)
        XCTAssertEqual(invalid.userInfo, [:])
    }

    func testBundledLockScreenPushSoundsExistAndAreValidWAV() throws {
        let bundle = Bundle(for: PushTests.self)
        for filename in PushSound.allBundled {
            let parts = filename.split(separator: ".")
            XCTAssertEqual(parts.count, 2)
            let url = try XCTUnwrap(
                bundle.url(forResource: String(parts[0]), withExtension: String(parts[1])),
                "Missing bundled push sound \(filename)"
            )
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 44, "WAV header + samples required for \(filename)")
            XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
            XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")
            // iOS requires custom push sounds to be under 30 seconds.
            let sampleBytes = data.count - 44
            let durationSeconds = Double(sampleBytes) / Double(ToneSynthesizer.sampleRate * 2)
            XCTAssertGreaterThan(durationSeconds, 0.05)
            XCTAssertLessThan(durationSeconds, 5.0)
        }
    }
}
