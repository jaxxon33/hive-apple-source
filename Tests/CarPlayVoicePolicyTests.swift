import XCTest

final class CarPlayVoicePolicyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    // MARK: State mapping

    func testActivityMapsToTheFiveStates() {
        XCTAssertEqual(CarPlayVoiceState(.listening(.command)), .listening)
        XCTAssertEqual(CarPlayVoiceState(.listening(.confirm)), .listening)
        XCTAssertEqual(CarPlayVoiceState(.speaking), .speaking)
        XCTAssertEqual(CarPlayVoiceState(.working), .thinking)
        XCTAssertEqual(CarPlayVoiceState(.starting), .thinking)
        XCTAssertEqual(CarPlayVoiceState(.finished(.finished)), .done)
        XCTAssertEqual(CarPlayVoiceState(.finished(.cancelled)), .done)
        XCTAssertEqual(CarPlayVoiceState(.finished(.interrupted)), .error)
        XCTAssertEqual(CarPlayVoiceState(.finished(.unrecognised)), .error)
        XCTAssertEqual(CarPlayVoiceState(.failed), .error)
    }

    func testTemplateStaysWithinItsLimitAndTitlesAreGeneric() {
        XCTAssertLessThanOrEqual(CarPlayVoiceState.allCases.count, CarPlayVoiceState.templateLimit)
        XCTAssertEqual(Set(CarPlayVoiceState.allCases.map(\.rawValue)).count, CarPlayVoiceState.allCases.count)
        for state in CarPlayVoiceState.allCases {
            XCTAssertFalse(state.title.isEmpty)
            XCTAssertLessThanOrEqual(state.title.count, 20, "a title is a label, never message text")
        }
        XCTAssertTrue(CarPlayVoiceState.done.isTerminal)
        XCTAssertTrue(CarPlayVoiceState.error.isTerminal)
        XCTAssertFalse(CarPlayVoiceState.listening.isTerminal)
    }

    // MARK: Debounce

    func testFirstStateShowsAtOnce() {
        var d = CarPlayStateDebouncer(minimumInterval: 1)
        XCTAssertEqual(d.request(.thinking, now: t0), .show(.thinking))
        XCTAssertEqual(d.shown, .thinking)
    }

    func testSameStateIsIgnored() {
        var d = CarPlayStateDebouncer(minimumInterval: 1)
        _ = d.request(.listening, now: t0)
        XCTAssertEqual(d.request(.listening, now: t0.addingTimeInterval(5)), .none)
    }

    func testRapidChangeWaitsThenShowsTheNewest() {
        var d = CarPlayStateDebouncer(minimumInterval: 1)
        _ = d.request(.listening, now: t0)
        XCTAssertEqual(d.request(.thinking, now: t0.addingTimeInterval(0.25)), .wait(0.75))
        XCTAssertEqual(d.request(.speaking, now: t0.addingTimeInterval(0.5)), .wait(0.5))
        XCTAssertEqual(d.shown, .listening, "nothing is shown while waiting")
        XCTAssertEqual(d.flush(now: t0.addingTimeInterval(0.75)), .wait(0.25), "flushed early waits the rest")
        XCTAssertEqual(d.flush(now: t0.addingTimeInterval(1)), .show(.speaking), "the intermediate state was dropped")
        XCTAssertEqual(d.flush(now: t0.addingTimeInterval(3)), .none)
    }

    func testReturningToTheShownStateCancelsTheWait() {
        var d = CarPlayStateDebouncer(minimumInterval: 1)
        _ = d.request(.listening, now: t0)
        _ = d.request(.thinking, now: t0.addingTimeInterval(0.1))
        XCTAssertEqual(d.request(.listening, now: t0.addingTimeInterval(0.2)), .none)
        XCTAssertEqual(d.flush(now: t0.addingTimeInterval(2)), .none)
    }

    func testChangeAfterTheIntervalShowsAtOnce() {
        var d = CarPlayStateDebouncer(minimumInterval: 1)
        _ = d.request(.listening, now: t0)
        XCTAssertEqual(d.request(.done, now: t0.addingTimeInterval(1.5)), .show(.done))
    }

    // MARK: Buttons and delivery

    func testButtonsAreNextAndStopOnly() {
        XCTAssertEqual(CarPlayAction.allCases, [.next, .stop])
        XCTAssertLessThanOrEqual(CarPlayAction.allCases.count, CarPlayAction.limit)
        XCTAssertFalse(CarPlayAction.allCases.map(\.title).contains { $0.lowercased().contains("send") })
    }

    func testCarPlaySavesDraftsAndThePhoneSends() {
        XCTAssertEqual(VoiceDelivery.forCarPlay(true), .saveDraft)
        XCTAssertEqual(VoiceDelivery.forCarPlay(false), .send)
    }

    // MARK: The conversation in CarPlay mode

    private func item(_ root: String) -> VoiceItem {
        VoiceItem(rootId: root, channelId: "c1", lastId: "e-\(root)", lastAt: "2026-10-14T00:00:00Z", who: "Codex",
                  place: "ui", kind: .question, ask: "Should I ship it?", waited: "2 hours", urgency: .ask, title: "Title \(root)")
    }

    private func turn(_ effects: [VoiceEffect]) -> Int {
        for case .speak(_, let listen?) in effects { return listen.turn }
        XCTFail("not listening: \(effects)")
        return -1
    }

    /// Drives a car conversation to the confirm prompt. Returns the effects of the confirm prompt.
    private func toConfirm(_ c: inout VoiceConversation) -> [VoiceEffect] {
        var fx = c.handle(.start([item("a"), item("b")]))
        fx = c.handle(.heard("reply", turn: turn(fx)))
        guard case .resolveRecipient(let target) = fx.first else { XCTFail("no recipient lookup"); return [] }
        fx = c.handle(.recipient(VoiceRecipient(id: "pk", name: "Codex"), rootId: target.rootId))
        return c.handle(.heard("looks good ship it", turn: turn(fx)))
    }

    func testDictatedReplyIsSavedNotSentAndSaysSo() {
        var c = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
        let confirm = toConfirm(&c)
        XCTAssertTrue(confirm.contains { if case .speak(let t, _) = $0 { return t.contains("looks good ship it") && t.contains("Say save") }; return false })
        let fx = c.handle(.heard("save", turn: turn(confirm)))
        XCTAssertEqual(fx.count, 1)
        guard case .saveDraft(let request) = fx[0] else { return XCTFail("expected saveDraft, got \(fx)") }
        XCTAssertEqual(request.text, "looks good ship it")
        XCTAssertEqual(request.recipient.id, "pk")
        let after = c.handle(.draftResult(draftId: "d1", saved: true))
        XCTAssertTrue(after.contains(.speak("Saved as a draft on your phone. What next?", listen: VoiceListen(mode: .command, turn: turn(after)))))
    }

    func testSendingWordsDoNotSaveOrSendInCarPlay() {
        for word in ["send", "yes", "send it", "yes send it"] {
            var c = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
            let confirm = toConfirm(&c)
            let fx = c.handle(.heard(word, turn: turn(confirm)))
            XCTAssertFalse(fx.contains { if case .send = $0 { return true }; if case .saveDraft = $0 { return true }; return false }, word)
            XCTAssertNil(c.draft, "cancelled: \(word)")
        }
    }

    func testCarPlayModeNeverEmitsSend() {
        var c = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
        let confirm = toConfirm(&c)
        var all = c.handle(.heard("save", turn: turn(confirm)))
        all += c.handle(.draftResult(draftId: "d1", saved: true))
        XCTAssertFalse(all.contains { if case .send = $0 { return true }; return false })
    }

    func testFailedDraftSaveIsSpokenAndNothingIsKept() {
        var c = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
        let confirm = toConfirm(&c)
        _ = c.handle(.heard("save it", turn: turn(confirm)))
        let fx = c.handle(.draftResult(draftId: "d1", saved: false))
        XCTAssertNil(c.draft)
        XCTAssertTrue(fx.contains { if case .speak(let t, _) = $0 { return t.hasPrefix("I couldn't save the draft") }; return false })
    }

    func testPhoneDeliveryStillSendsOnSend() {
        var c = VoiceConversation(makeId: { "d1" })
        let confirm = toConfirm(&c)
        let fx = c.handle(.heard("send", turn: turn(confirm)))
        guard case .send = fx.first else { return XCTFail("phone sends: \(fx)") }
    }

    func testInterruptionCancelsAndNeverSavesOrSends() {
        var c = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
        _ = toConfirm(&c)
        let fx = c.handle(.interrupted)
        XCTAssertEqual(fx, [.end(.interrupted)])
        XCTAssertNil(c.draft)
    }

    func testNextSkipsOnlyWhileACommandIsAwaited() {
        var c = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
        var fx = c.handle(.start([item("a"), item("b")]))
        fx = c.handle(.next)
        XCTAssertEqual(c.current?.rootId, "b")
        XCTAssertNotNil(fx.first)
        XCTAssertEqual(c.handle(.next), [], "last item: nothing to skip to")
        // During confirm, Next must not do anything.
        var d = VoiceConversation(delivery: .saveDraft, makeId: { "d1" })
        _ = toConfirm(&d)
        XCTAssertEqual(d.handle(.next), [])
        XCTAssertEqual(d.phase, .confirming)
    }
}
