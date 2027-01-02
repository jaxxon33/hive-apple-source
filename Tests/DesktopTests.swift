import XCTest

final class DesktopTests: XCTestCase {
    private func status(state: String = "agent", epoch: String = "epoch-1", gen: UInt64 = 4, resumeAvailable: Bool = false) -> Desktop.Status {
        Desktop.Status(enabled: true, state: state, holder: "Cursor", epoch: epoch, gen: gen, frameAgeMs: nil, persistOk: nil, resumeAvailable: resumeAvailable)
    }

    private func frame(epoch: String = "epoch-1", gen: UInt64 = 4) -> Desktop.FrameMeta {
        Desktop.FrameMeta(epoch: epoch, gen: gen, state: "agent", ageMs: 200, reason: nil, display: nil, capturedAt: nil)
    }

    private func held(epoch: String = "epoch-1", gen: UInt64 = 4, display: String? = "disp-a", capturedAt: String? = "2026-10-17T00:00:02.000Z") -> Desktop.HeldPicture {
        Desktop.HeldPicture(epoch: epoch, gen: gen, display: display, capturedAt: capturedAt, producerAgeMs: 280, receivedAtMs: 1_000)
    }

    func testTileShowsOnlyWhenTheFeatureIsOn() {
        XCTAssertTrue(Desktop.showsTile(status()))
        var off = status()
        off.enabled = false
        XCTAssertNil(Desktop.next(previous: status(), poll: .status(off)))
        let hidden = Desktop.interpretStatus(http: 403, data: Data("{}".utf8))
        XCTAssertNil(Desktop.next(previous: status(), poll: hidden))
        let blip = Desktop.interpretStatus(http: 502, data: Data())
        XCTAssertEqual(Desktop.next(previous: status(), poll: blip)?.state, "agent")
    }

    func testFrameFromAnOlderEpochOrGenerationIsDropped() {
        XCTAssertTrue(Desktop.frameCurrent(status(), frame()))
        XCTAssertTrue(Desktop.frameCurrent(status(gen: 4), frame(gen: 5)))
        XCTAssertFalse(Desktop.frameCurrent(status(), frame(epoch: "epoch-2")))
        XCTAssertFalse(Desktop.frameCurrent(status(gen: 4), frame(gen: 3)))
        XCTAssertFalse(Desktop.frameCurrent(status(epoch: "has space"), frame(epoch: "has space")))
    }

    func testATemporaryEmptyReplyKeepsThePicture() {
        XCTAssertTrue(Desktop.keepFrame("rate_limited"))
        XCTAssertTrue(Desktop.keepFrame("control_in_progress"))
        XCTAssertFalse(Desktop.keepFrame("no_display"))
        XCTAssertFalse(Desktop.keepFrame("draining"))
    }

    func testAgeAndHolderLines() {
        XCTAssertEqual(Desktop.ageLabel(280), "updated 0s ago")
        XCTAssertEqual(Desktop.ageLabel(1600), "updated 1s ago")
        XCTAssertEqual(Desktop.displayedAge(producerAgeMs: 280, elapsedMs: 3_400), "updated 3s ago")
        XCTAssertEqual(Desktop.holderLine(status()), "Agent · Cursor")
        XCTAssertEqual(Desktop.holderLine(status(state: "stopped")), "Stopped")
        XCTAssertTrue(Desktop.agentHolds(status()))
        XCTAssertFalse(Desktop.agentHolds(status(state: "free")))
    }

    func testResumeOnlyWhenStoppedOnAnOwnerAppWithTheEpochOnScreen() {
        XCTAssertTrue(Desktop.canResume(status(state: "stopped", resumeAvailable: true), ownerApp: true))
        XCTAssertFalse(Desktop.canResume(status(state: "stopped", resumeAvailable: true), ownerApp: false))
        XCTAssertFalse(Desktop.canResume(status(state: "agent", resumeAvailable: true), ownerApp: true))
        var incomplete = status(state: "stopped", resumeAvailable: true)
        incomplete.epoch = nil
        XCTAssertFalse(Desktop.canResume(incomplete, ownerApp: true))
    }

    func testResumeStaysHiddenWhenTheServerOmitsOrRefusesIt() throws {
        let missing = try XCTUnwrap(decoded(#"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":4}"#))
        XCTAssertFalse(missing.resumeAvailable)
        XCTAssertFalse(Desktop.canResume(missing, ownerApp: true))
        XCTAssertEqual(Desktop.resumeNote(missing), "The owner resumes this on the desktop host.")

        let refused = try XCTUnwrap(decoded(#"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":4,"resume_available":false}"#))
        XCTAssertFalse(refused.resumeAvailable)
        XCTAssertFalse(Desktop.canResume(refused, ownerApp: true))

        let allowed = try XCTUnwrap(decoded(#"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":4,"resume_available":true}"#))
        XCTAssertTrue(Desktop.canResume(allowed, ownerApp: true))
        XCTAssertNil(Desktop.resumeNote(allowed))
        XCTAssertNil(Desktop.resumeNote(allowed, secureControlAvailable: true))
        XCTAssertNil(Desktop.resumeNote(status(state: "agent", resumeAvailable: false)))
    }

    func testStoppedHintMentionsSecureControlWhenAvailableAndValid() throws {
        let withControl = try XCTUnwrap(decoded(#"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":4,"control_origin":"https://worker.test"}"#))
        XCTAssertEqual(
            Desktop.resumeNote(withControl, secureControlAvailable: true),
            "Use Secure control to start the desktop or enter private details."
        )
        XCTAssertEqual(
            Desktop.resumeNote(withControl, secureControlAvailable: false),
            "The owner resumes this on the desktop host."
        )

        let invalidControl = try XCTUnwrap(decoded(#"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":4,"control_origin":"http://worker.test/path"}"#))
        XCTAssertEqual(
            Desktop.resumeNote(invalidControl, secureControlAvailable: true),
            "The owner resumes this on the desktop host."
        )

        let resumable = try XCTUnwrap(decoded(#"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":4,"resume_available":true,"control_origin":"https://worker.test"}"#))
        XCTAssertNil(Desktop.resumeNote(resumable, secureControlAvailable: true))

        let running = try XCTUnwrap(decoded(#"{"enabled":true,"state":"agent","epoch":"epoch-1","gen":4,"control_origin":"https://worker.test"}"#))
        XCTAssertNil(Desktop.resumeNote(running, secureControlAvailable: true))
    }

    func testFaultsStayVisibleWithoutPressingStop() throws {
        let raw = #"{"enabled":true,"state":"stopped","epoch":"epoch-1","gen":2,"persist_ok":false,"uncontained":true,"egress_ok":false,"frame_capture":"failed"}"#
        let fault = try XCTUnwrap(decoded(raw))
        let lines = Desktop.situation(fault, statusFresh: true)
        XCTAssertTrue(lines.contains("Stopped, but not fully contained."))
        XCTAssertTrue(lines.contains("Not saved yet."))
        XCTAssertTrue(lines.contains("Transport unavailable."))
        XCTAssertTrue(lines.contains("Picture capture is failed."))
        XCTAssertFalse(lines.contains("Desktop status unavailable. Stop still works."))

        var draining = status(state: "draining")
        draining.persistOk = false
        XCTAssertEqual(Desktop.situation(draining, statusFresh: false), [
            "Desktop status unavailable. Stop still works.",
            "Shutting down.",
            "Not saved yet.",
        ])
    }

    func testAFailedStatusReadKeepsTheDesktopAndMarksItStale() {
        let context = Desktop.Context(server: "https://hive", paired: true)
        var watch = Desktop.Watch()
        watch.status = status()
        watch.context = context
        let (started, ticket) = Desktop.startRead(watch, context: context)
        let stale = Desktop.finishRead(started, ticket: ticket, context: context, poll: .unchanged)
        XCTAssertEqual(stale.status?.state, "agent")
        XCTAssertFalse(stale.fresh)
        let picture = Desktop.reducePicture(status: stale.status, statusFresh: stale.fresh, held: held(), event: .failed, nowMs: 4_400)
        XCTAssertFalse(picture.current)
        XCTAssertEqual(picture.note, "Picture unavailable. Stop still works.")
        XCTAssertTrue(Desktop.situation(stale.status ?? status(), statusFresh: false).contains("Desktop status unavailable. Stop still works."))
        XCTAssertEqual(picture.held?.epoch, "epoch-1")
    }

    func testOlderStatusCannotOverwriteANewerReadOrRestoreARevokedDesktop() {
        let context = Desktop.Context(server: "https://hive", paired: true)
        var watch = Desktop.Watch()
        watch.context = context
        let (first, ticket1) = Desktop.startRead(watch, context: context)
        let (second, ticket2) = Desktop.startRead(first, context: context)
        let newer = Desktop.finishRead(second, ticket: ticket2, context: context, poll: .status(status(epoch: "new-epoch", gen: 1)))
        let late = Desktop.finishRead(newer, ticket: ticket1, context: context, poll: .status(status(epoch: "old-epoch", gen: 9)))
        XCTAssertEqual(late.status?.epoch, "new-epoch")

        let dropped = Desktop.drop(late)
        let restored = Desktop.finishRead(dropped, ticket: ticket2, context: context, poll: .status(status()))
        XCTAssertNil(restored.status)

        let other = Desktop.Context(server: "https://other", paired: true)
        let (moved, _) = Desktop.startRead(newer, context: other)
        XCTAssertNil(moved.status)
        XCTAssertEqual(moved.context.server, "https://other")
        let lateOldServer = Desktop.finishRead(moved, ticket: ticket2, context: context, poll: .status(status(epoch: "old-epoch")))
        XCTAssertNil(lateOldServer.status)
    }

    func testARetainedPictureFollowsTheLatestAuthority() {
        let old = held(epoch: "old-epoch")
        let moved = status(epoch: "new-epoch", gen: 1)
        let empty = Desktop.FrameEvent.empty(Desktop.FrameMeta(epoch: "new-epoch", gen: 1, state: "agent", ageMs: nil, reason: "rate_limited", display: nil, capturedAt: nil))
        let picture = Desktop.reducePicture(status: moved, statusFresh: true, held: old, event: empty, nowMs: 4_400)
        XCTAssertFalse(picture.current)
        XCTAssertTrue(picture.historical)
        XCTAssertEqual(picture.held?.epoch, "old-epoch")
        XCTAssertEqual(picture.note, "This picture is from an earlier desktop.")
        XCTAssertFalse(picture.adopted)

        let savedBeforeTheRead = status(epoch: "old-epoch", gen: 4)
        let ifTheOldStatusWereUsed = Desktop.reducePicture(status: savedBeforeTheRead, statusFresh: true, held: old, event: empty, nowMs: 4_400)
        XCTAssertTrue(ifTheOldStatusWereUsed.current)
        XCTAssertFalse(picture.current)

        let failed = Desktop.reducePicture(status: savedBeforeTheRead, statusFresh: true, held: old, event: .failed, nowMs: 4_400)
        XCTAssertFalse(failed.current)
        XCTAssertFalse(failed.historical)
        XCTAssertEqual(failed.note, "Picture unavailable. Stop still works.")
        XCTAssertEqual(Desktop.displayedAge(producerAgeMs: failed.held?.producerAgeMs ?? 0, elapsedMs: 3_400), "updated 3s ago")

        var otherDisplay = status(epoch: "old-epoch", gen: 4)
        otherDisplay.display = Desktop.Display(instanceId: "disp-b", name: "Main")
        let displayChange = Desktop.reducePicture(status: otherDisplay, statusFresh: true, held: old, event: nil, nowMs: 2_000)
        XCTAssertFalse(displayChange.current)
        XCTAssertEqual(displayChange.note, "This picture is from an earlier desktop.")
    }

    func testALateCaptureFromThePreviousDisplayIsDropped() {
        let current = held(capturedAt: "2026-10-17T00:00:02.000Z")
        var same = status()
        same.display = Desktop.Display(instanceId: "disp-a", name: "Main")
        let older = Desktop.FrameMeta(epoch: "epoch-1", gen: 4, state: "agent", ageMs: 100, reason: nil, display: "disp-a", capturedAt: "2026-10-17T00:00:01.000Z")
        let dropped = Desktop.reducePicture(status: same, statusFresh: true, held: current, event: .image(older), nowMs: 5_000)
        XCTAssertFalse(dropped.adopted)
        XCTAssertEqual(dropped.held?.capturedAt, "2026-10-17T00:00:02.000Z")
        XCTAssertTrue(dropped.current)

        var restarted = status(epoch: "new-epoch", gen: 1)
        restarted.display = Desktop.Display(instanceId: "disp-a", name: "Main")
        let earlierClock = Desktop.FrameMeta(epoch: "new-epoch", gen: 1, state: "agent", ageMs: 80, reason: nil, display: "disp-a", capturedAt: "2026-10-17T00:00:01.000Z")
        let adoptedRestart = Desktop.reducePicture(status: restarted, statusFresh: true, held: current, event: .image(earlierClock), nowMs: 6_000)
        XCTAssertTrue(adoptedRestart.adopted)
        XCTAssertEqual(adoptedRestart.held?.epoch, "new-epoch")
        XCTAssertFalse(adoptedRestart.historical)
        XCTAssertTrue(adoptedRestart.current)

        let newer = Desktop.FrameMeta(epoch: "epoch-1", gen: 5, state: "agent", ageMs: 120, reason: nil, display: "disp-a", capturedAt: "2026-10-17T00:00:03.000Z")
        let adopted = Desktop.reducePicture(status: same, statusFresh: true, held: current, event: .image(newer), nowMs: 5_000)
        XCTAssertTrue(adopted.adopted)
        XCTAssertEqual(adopted.held?.gen, 5)
        XCTAssertEqual(adopted.held?.receivedAtMs, 5_000)
        XCTAssertTrue(adopted.current)
    }

    func testAFailedFetchStaysVisibleUntilAFreshPicture() {
        let current = held()
        var same = status()
        same.display = Desktop.Display(instanceId: "disp-a", name: "Main")
        let failed = Desktop.reducePicture(status: same, statusFresh: true, held: current, event: .failed, nowMs: 2_000)
        XCTAssertFalse(failed.current)
        XCTAssertEqual(failed.note, Desktop.pictureUnavailable)
        XCTAssertTrue(failed.held?.unavailable == true)

        let statusOnly = Desktop.reducePicture(status: same, statusFresh: true, held: failed.held, event: nil, nowMs: 3_000)
        XCTAssertFalse(statusOnly.current)
        XCTAssertEqual(statusOnly.note, Desktop.pictureUnavailable)
        XCTAssertFalse(statusOnly.adopted)

        let fresh = Desktop.FrameMeta(epoch: "epoch-1", gen: 5, state: "agent", ageMs: 40, reason: nil, display: "disp-a", capturedAt: "2026-10-17T00:00:04.000Z")
        let adopted = Desktop.reducePicture(status: same, statusFresh: true, held: failed.held, event: .image(fresh), nowMs: 4_000)
        XCTAssertTrue(adopted.adopted)
        XCTAssertTrue(adopted.current)
        XCTAssertNil(adopted.note)
        XCTAssertFalse(adopted.held?.unavailable == true)
    }

    func testARestartAdoptsAFrameWithAnEarlierClock() {
        let old = held(epoch: "old-epoch", capturedAt: "2026-10-17T12:00:00.000Z")
        let fresh = status(epoch: "new-epoch", gen: 1)
        let meta = Desktop.FrameMeta(epoch: "new-epoch", gen: 1, state: "agent", ageMs: 100, reason: nil, display: nil, capturedAt: "2026-10-17T11:59:00.000Z")
        let restart = Desktop.reducePicture(status: fresh, statusFresh: true, held: old, event: .image(meta), nowMs: 2_000)
        XCTAssertTrue(restart.adopted)
        XCTAssertEqual(restart.held?.epoch, "new-epoch")
        XCTAssertEqual(restart.held?.capturedAt, "2026-10-17T11:59:00.000Z")
        XCTAssertFalse(restart.historical)
        XCTAssertTrue(restart.current)
    }

    func testANewerGenerationAdoptsAnEarlierClock() {
        let current = held(gen: 4, display: nil, capturedAt: "2026-10-17T12:00:00.000Z")
        let fresh = status(epoch: "epoch-1", gen: 5)
        let earlier = Desktop.FrameMeta(epoch: "epoch-1", gen: 5, state: "agent", ageMs: 100, reason: nil, display: nil, capturedAt: "2026-10-17T11:59:00.000Z")
        let adopted = Desktop.reducePicture(status: fresh, statusFresh: true, held: current, event: .image(earlier), nowMs: 3_000)
        XCTAssertTrue(adopted.adopted)
        XCTAssertEqual(adopted.held?.gen, 5)
        XCTAssertEqual(adopted.held?.capturedAt, "2026-10-17T11:59:00.000Z")
        XCTAssertFalse(adopted.historical)
        XCTAssertTrue(adopted.current)

        let lagged = status(epoch: "epoch-1", gen: 4)
        let olderGeneration = Desktop.FrameMeta(epoch: "epoch-1", gen: 4, state: "agent", ageMs: 40, reason: nil, display: nil, capturedAt: "2026-10-17T12:05:00.000Z")
        let kept = Desktop.reducePicture(status: lagged, statusFresh: true, held: adopted.held, event: .image(olderGeneration), nowMs: 4_000)
        XCTAssertFalse(kept.adopted)
        XCTAssertEqual(kept.held?.gen, 5)
        XCTAssertTrue(kept.current)
    }

    func testStopAndResumeWordingDoesNotClaimSuccessWhenUnknown() throws {
        let stopped = Desktop.parseAction(http: 200, data: Data(#"{"ok":true,"state":"stopped","persisted":false,"draining":true,"uncontained":true,"reconciled":true}"#.utf8))
        XCTAssertEqual(Desktop.stopSummary(stopped), "Stopped. Still shutting down. Not saved yet. Not fully contained. Confirmed after a slow stop.")
        let unknown = Desktop.parseAction(http: 504, data: Data(#"{"outcome":"unknown","observed_state":"agent"}"#.utf8))
        XCTAssertEqual(Desktop.stopSummary(unknown), "Stop didn't confirm. Last state: agent.")
        XCTAssertFalse(Desktop.stopSummary(unknown).contains("Stopped."))
        let stale = Desktop.parseAction(http: 409, data: Data(#"{"code":"stale_owner_request"}"#.utf8))
        XCTAssertTrue(Desktop.isStale(stale))
        XCTAssertEqual(Desktop.resumeSummary(stale), "The desktop changed. Look again before resuming.")
        XCTAssertEqual(Desktop.resumeSummary(Desktop.parseAction(http: 200, data: Data(#"{"ok":true,"state":"free"}"#.utf8))), "Resumed.")
    }

    func testGrantAndResumeBodiesUseJSONTypesTheServerAccepts() throws {
        let grant = try JSONSerialization.jsonObject(with: Desktop.grantBody(action: "approve", userCode: "AB12CD34", id: nil, scope: "triage", view: true, stop: true)) as? [String: Any]
        XCTAssertEqual(grant?["desktopView"] as? Bool, true)
        XCTAssertEqual(grant?["desktopStop"] as? Bool, true)
        XCTAssertNil(grant?["desktopView"] as? String)
        let viewOnly = try JSONSerialization.jsonObject(with: Desktop.grantBody(action: "set-desktop", userCode: nil, id: "dev-1", scope: "view", view: true, stop: true)) as? [String: Any]
        XCTAssertEqual(viewOnly?["desktopStop"] as? Bool, false)
        XCTAssertEqual(viewOnly?["id"] as? String, "dev-1")
        let resume = try JSONSerialization.jsonObject(with: Desktop.resumeBody(epoch: "epoch-1", gen: 7)) as? [String: Any]
        XCTAssertEqual(resume?["epoch"] as? String, "epoch-1")
        XCTAssertEqual(resume?["gen"] as? Int, 7)
        XCTAssertFalse(resume?["gen"] is String)
        XCTAssertThrowsError(try Desktop.resumeBody(epoch: "bad epoch", gen: 1))
    }

    func testFrameBytesMustBeAJPEGAndCarryTheAgeHeader() {
        var jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let shown = Desktop.interpretFrame(status: 200, headers: [
            "X-Desktop-Epoch": "epoch-1",
            "X-Desktop-Gen": "4",
            "X-Desktop-Frame-Age-Ms": "265",
            "X-Desktop-Display": "disp-a",
            "X-Desktop-Captured-At": "2026-10-17T00:00:02.000Z",
            "Content-Type": "image/jpeg",
        ], body: jpeg)
        guard case .image(let meta, _) = shown else { return XCTFail("expected a frame") }
        XCTAssertEqual(meta.ageMs, 265)
        XCTAssertEqual(meta.epoch, "epoch-1")
        XCTAssertEqual(meta.display, "disp-a")
        XCTAssertEqual(meta.capturedAt, "2026-10-17T00:00:02.000Z")
        jpeg = Data("not a jpeg".utf8)
        XCTAssertEqual(Desktop.interpretFrame(status: 200, headers: [:], body: jpeg), .failed)
        let empty = Desktop.interpretFrame(status: 204, headers: ["X-Desktop-Reason": "no_display", "X-Desktop-State": "stopped"], body: Data())
        guard case .empty(let meta) = empty else { return XCTFail("expected an empty frame") }
        XCTAssertEqual(meta.reason, "no_display")
        XCTAssertEqual(meta.state, "stopped")
    }

    func testSecureControlLaunchIsAnHttpsOriginWithAOneUseFragment() throws {
        XCTAssertEqual(decoded("{\"enabled\":true,\"state\":\"human\",\"control_origin\":\"https://worker.test\"}")?.controlOrigin, "https://worker.test")
        let origin = try XCTUnwrap(DesktopControlAddress.origin("https://worker.test"))
        let launch = try XCTUnwrap(DesktopControlAddress.launch(origin: origin, ticket: String(repeating: "a", count: 64)))
        XCTAssertEqual(launch.absoluteString, "https://worker.test/owner/#" + String(repeating: "a", count: 64))
        XCTAssertNil(launch.query)
        XCTAssertEqual(launch.fragment, String(repeating: "a", count: 64))
        XCTAssertNil(DesktopControlAddress.launch(origin: origin, ticket: "bad&token"))
        for bad in ["http://worker.test", "https://user:pass@worker.test", "https://worker.test/path", "https://worker.test/?query", "https://worker.test/#fragment"] {
            XCTAssertNil(DesktopControlAddress.origin(bad), bad)
        }
    }

    private func decoded(_ json: String) -> Desktop.Status? {
        guard case .status(let status) = Desktop.interpretStatus(http: 200, data: Data(json.utf8)) else { return nil }
        return status
    }
}
