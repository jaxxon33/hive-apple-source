import XCTest

final class VoiceConversationTests: XCTestCase {
    // MARK: Fixtures

    private func item(_ root: String, kind: VoiceItem.Kind = .question, ask: String = "Should I ship it?") -> VoiceItem {
        VoiceItem(rootId: root, channelId: "c1", lastId: "e-\(root)", lastAt: "2026-10-14T00:00:00Z", who: "Codex",
                  place: "ui", kind: kind, ask: ask, waited: "2 hours",
                  urgency: kind == .done ? .done : .ask, title: "Title \(root)")
    }

    private func conversation() -> VoiceConversation {
        var n = 0
        return VoiceConversation(makeId: { n += 1; return "id\(n)" })
    }

    /// The listen request in a set of effects, if the host is asked to listen.
    private func listen(_ effects: [VoiceEffect]) -> VoiceListen? {
        for case .speak(_, let listen?) in effects { return listen }
        return nil
    }

    private func spoken(_ effects: [VoiceEffect]) -> String {
        effects.compactMap { effect -> String? in
            if case .speak(let text, _) = effect { return text }
            return nil
        }.joined(separator: " ")
    }

    private func sends(_ effects: [VoiceEffect]) -> [VoiceSendRequest] {
        effects.compactMap { if case .send(let request) = $0 { return request } else { return nil } }
    }

    private func performs(_ effects: [VoiceEffect]) -> [VoiceActionRequest] {
        effects.compactMap { if case .perform(let request) = $0 { return request } else { return nil } }
    }

    /// Say `text` to whatever the conversation is currently listening for.
    @discardableResult
    private func say(_ text: String, _ c: inout VoiceConversation, to previous: [VoiceEffect]) -> [VoiceEffect] {
        guard let l = listen(previous) else { XCTFail("not listening"); return [] }
        return c.handle(.heard(text, turn: l.turn))
    }

    /// Start, ask to reply, resolve the recipient, dictate; ends at the read-back.
    private func readBack(_ c: inout VoiceConversation, items: [VoiceItem]) -> [VoiceEffect] {
        var fx = c.handle(.start(items))
        fx = say("reply", &c, to: fx)
        fx = c.handle(.recipient(VoiceRecipient(id: "pk-codex", name: "Codex"), rootId: items[0].rootId))
        return say("Yes, ship it on Friday", &c, to: fx)
    }

    // MARK: Report and navigation

    func testStartSpeaksOverviewThenFirstItemAndListens() {
        var c = conversation()
        let fx = c.handle(.start([item("a"), item("b", kind: .done)]))
        let text = spoken(fx)
        XCTAssertTrue(text.contains("2 things need you"), text)
        XCTAssertTrue(text.contains("Number 1 of 2"), text)
        XCTAssertEqual(listen(fx)?.mode, .command)
        XCTAssertEqual(c.phase, .command)
    }

    func testEmptyListSaysNothingAndEnds() {
        var c = conversation()
        let fx = c.handle(.start([]))
        XCTAssertEqual(fx, [.speak(VoiceReport.nothing, listen: nil), .end(.empty)])
        XCTAssertTrue(c.isFinished)
    }

    func testNextPreviousRepeatMoveThroughTheList() {
        var c = conversation()
        var fx = c.handle(.start([item("a"), item("b"), item("c")]))
        fx = say("next", &c, to: fx)
        XCTAssertEqual(c.current?.rootId, "b")
        XCTAssertTrue(spoken(fx).contains("Number 2 of 3"))
        fx = say("next please", &c, to: fx)
        XCTAssertEqual(c.current?.rootId, "c")
        fx = say("next", &c, to: fx)
        XCTAssertEqual(c.current?.rootId, "c", "stays on the last item")
        XCTAssertTrue(spoken(fx).contains("last one"))
        fx = say("previous", &c, to: fx)
        XCTAssertEqual(c.current?.rootId, "b")
        fx = say("say that again", &c, to: fx)
        XCTAssertEqual(c.current?.rootId, "b")
        XCTAssertTrue(spoken(fx).contains("Number 2 of 3"))
    }

    func testOpenThreadEndsWithOpenEffect() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("open", &c, to: fx)
        XCTAssertEqual(fx, [.open(rootId: "a"), .end(.opened)])
        XCTAssertTrue(c.isFinished)
    }

    func testStopEnds() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("that's all", &c, to: fx)
        XCTAssertEqual(fx.last, .end(.cancelled))
    }

    func testUnrecognisedCommandIsRetriedOnceThenEnds() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("banana", &c, to: fx)
        XCTAssertEqual(listen(fx)?.mode, .command)
        fx = say("next reply", &c, to: fx)   // two commands is not a command
        XCTAssertEqual(fx.last, .end(.unrecognised))
        XCTAssertTrue(performs(fx).isEmpty)
    }

    func testGrammarIgnoresRamblingAndPunctuation() {
        XCTAssertEqual(VoiceGrammar.command("Settle."), .settle)
        XCTAssertEqual(VoiceGrammar.command("snooze until tomorrow"), .snooze(.tomorrow))
        XCTAssertEqual(VoiceGrammar.command("Snooze for an hour"), .snooze(.hour))
        XCTAssertEqual(VoiceGrammar.command("snooze"), .snooze(nil))
        XCTAssertNil(VoiceGrammar.command("snooze tomorrow or monday"))
        XCTAssertNil(VoiceGrammar.command("I think we should probably settle this thing later on today"))
        XCTAssertNil(VoiceGrammar.command(""))
    }

    // MARK: Settle and Snooze

    func testSetAndSetItAliasesSettleWithoutMatchingNegationsOrLongerPhrases() {
        XCTAssertEqual(VoiceGrammar.command("set"), .settle)
        XCTAssertEqual(VoiceGrammar.command("Set."), .settle)
        XCTAssertEqual(VoiceGrammar.command("set it"), .settle)
        XCTAssertEqual(VoiceGrammar.command("Set it!"), .settle)
        for bad in ["don't set it", "not set", "set it up", "set a timer", "settle or not"] {
            XCTAssertNil(VoiceGrammar.command(bad), bad)
        }
    }

    func testUnclearCommandsNeverSettleOrSnooze() {
        for text in ["don't settle", "not settled", "please do not snooze tomorrow", "snooze two hours", "snooze for half an hour"] {
            var c = conversation()
            var fx = c.handle(.start([item("a")]))
            fx = say(text, &c, to: fx)
            XCTAssertTrue(performs(fx).isEmpty, text)
            XCTAssertEqual(listen(fx)?.mode, .command, text)
        }
    }

    func testUnclearSnoozeChoicesLeaveTheThreadAlone() {
        for text in ["not tomorrow", "cancel Monday", "two hours", "one hour or tomorrow"] {
            var c = conversation()
            var fx = c.handle(.start([item("a")]))
            fx = say("snooze", &c, to: fx)
            fx = say(text, &c, to: fx)
            XCTAssertTrue(performs(fx).isEmpty, text)
            XCTAssertEqual(listen(fx)?.mode, .command, text)
        }
    }

    func testClearRequestsCanStillIncludePlease() {
        XCTAssertEqual(VoiceGrammar.snoozePreset("snooze tomorrow"), .tomorrow)
        XCTAssertEqual(VoiceGrammar.command("Please settle this one."), .settle)
        XCTAssertEqual(VoiceGrammar.command("Snooze it until Monday, please."), .snooze(.monday))
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("snooze", &c, to: fx)
        fx = say("for 1 hour please", &c, to: fx)
        XCTAssertEqual(performs(fx).first?.action, .snooze(.hour))
    }

    func testSettleAsksTheHostToPerformOnceAndMovesOnlyOnConfirmation() {
        var c = conversation()
        var fx = c.handle(.start([item("a"), item("b")]))
        fx = say("settle", &c, to: fx)
        let request = performs(fx)
        XCTAssertEqual(request.count, 1)
        XCTAssertEqual(request[0].action, .settle)
        XCTAssertEqual(request[0].item.rootId, "a")
        XCTAssertEqual(c.items.count, 2, "row has not moved yet")
        XCTAssertEqual(c.phase, .acting(requestId: request[0].requestId))

        fx = c.handle(.actionResult(requestId: request[0].requestId, .confirmed, message: "Settled"))
        XCTAssertEqual(c.items.map(\.rootId), ["b"])
        XCTAssertTrue(spoken(fx).hasPrefix("Settled."), spoken(fx))
        XCTAssertTrue(spoken(fx).contains("Codex in ui"))
        XCTAssertEqual(listen(fx)?.mode, .command)
    }

    func testSettlingTheLastItemFinishes() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("settle", &c, to: fx)
        let id = performs(fx)[0].requestId
        fx = c.handle(.actionResult(requestId: id, .confirmed, message: "Settled"))
        XCTAssertEqual(fx.last, .end(.finished))
        XCTAssertTrue(c.items.isEmpty)
    }

    func testSnoozeWithoutPresetAsksWhichRealPreset() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("snooze", &c, to: fx)
        XCTAssertEqual(listen(fx)?.mode, .snoozeChoice)
        XCTAssertTrue(spoken(fx).contains("1 hour, tomorrow, or Monday"))
        fx = say("monday", &c, to: fx)
        XCTAssertEqual(performs(fx).first?.action, .snooze(.monday))
    }

    func testSnoozeChoiceUnrecognisedDoesNotSnooze() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("snooze", &c, to: fx)
        fx = say("next week sometime", &c, to: fx)
        XCTAssertTrue(performs(fx).isEmpty)
        XCTAssertEqual(c.phase, .command)
    }

    func testSnoozeWithPresetInOneBreath() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("snooze tomorrow", &c, to: fx)
        XCTAssertEqual(performs(fx).first?.action, .snooze(.tomorrow))
    }

    func testDuplicateActionResultIsIgnored() {
        var c = conversation()
        var fx = c.handle(.start([item("a"), item("b")]))
        fx = say("settle", &c, to: fx)
        let id = performs(fx)[0].requestId
        _ = c.handle(.actionResult(requestId: id, .confirmed, message: "Settled"))
        XCTAssertEqual(c.handle(.actionResult(requestId: id, .confirmed, message: "Settled")), [])
        XCTAssertEqual(c.items.map(\.rootId), ["b"], "the second result must not remove another row")
    }

    func testSpeechDuringAnActionDoesNothing() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        let turn = listen(fx)!.turn
        fx = say("settle", &c, to: fx)
        XCTAssertEqual(c.handle(.heard("settle", turn: turn)), [], "the old turn is spent")
        XCTAssertEqual(c.handle(.heard("settle", turn: turn + 1)), [], "nothing is listening")
    }

    func testUncertainActionRefreshesAndAsksAgainWithoutReplay() {
        var c = conversation()
        var fx = c.handle(.start([item("a"), item("b")]))
        fx = say("settle", &c, to: fx)
        let id = performs(fx)[0].requestId
        fx = c.handle(.actionResult(requestId: id, .uncertain, message: "Not confirmed. Check the list, then choose again."))
        XCTAssertEqual(fx.last, .refresh)
        XCTAssertTrue(performs(fx).isEmpty)
        XCTAssertEqual(c.items.count, 2, "no row moves on an uncertain result")

        // The server still lists the thread, with newer activity.
        let newer = VoiceItem(rootId: "a", channelId: "c1", lastId: "e-new", lastAt: "2026-10-14T01:00:00Z", who: "Codex",
                          place: "ui", kind: .question, ask: "Still need an answer?", waited: "3 hours", urgency: .ask, title: "T")
        fx = c.handle(.refreshed([item("b"), newer]))
        XCTAssertTrue(performs(fx).isEmpty, "the action is never replayed")
        XCTAssertTrue(spoken(fx).hasPrefix("Here is where things stand."))
        XCTAssertEqual(c.current?.lastId, "e-new", "stays on the same thread, at its fresh version")
        XCTAssertEqual(listen(fx)?.mode, .command)
    }

    func testStaleActionRefreshesToo() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("snooze one hour", &c, to: fx)
        let id = performs(fx)[0].requestId
        fx = c.handle(.actionResult(requestId: id, .stale, message: "That thread changed. Nothing was done."))
        XCTAssertEqual(fx.last, .refresh)
        fx = c.handle(.refreshed(nil))
        XCTAssertEqual(fx.last, .end(.finished), "an unreadable refresh ends instead of guessing")
    }

    func testRefusedActionReturnsToCommands() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("settle", &c, to: fx)
        let id = performs(fx)[0].requestId
        fx = c.handle(.actionResult(requestId: id, .busy, message: "Still working on this one"))
        XCTAssertEqual(listen(fx)?.mode, .command)
        XCTAssertEqual(c.items.count, 1)
    }

    // MARK: Reply, read-back and confirm

    func testReplyIsReadBackVerbatimWithItsRecipient() {
        var c = conversation()
        let fx = readBack(&c, items: [item("a")])
        let text = spoken(fx)
        XCTAssertTrue(text.contains("Your reply to Codex: Yes, ship it on Friday."), text)
        XCTAssertEqual(listen(fx)?.mode, .confirm)
        XCTAssertEqual(c.draft?.state, .draft)
        XCTAssertTrue(sends(fx).isEmpty, "nothing is sent before the confirm")
    }

    func testOnlyAClearSendOrYesSends() {
        for phrase in ["send", "Send it.", "yes", "Yes, send it", "yes please"] {
            var c = conversation()
            var fx = readBack(&c, items: [item("a")])
            fx = say(phrase, &c, to: fx)
            let out = sends(fx)
            XCTAssertEqual(out.count, 1, phrase)
            XCTAssertEqual(out.first?.text, "Yes, ship it on Friday")
            XCTAssertEqual(out.first?.recipient, VoiceRecipient(id: "pk-codex", name: "Codex"))
            XCTAssertEqual(out.first?.rootId, "a")
            XCTAssertEqual(out.first?.channelId, "c1")
            XCTAssertEqual(c.draft?.state, .pending)
        }
    }

    func testUnrecognisedConfirmCancelsAndNeverSends() {
        for phrase in ["banana", "yes but change it", "maybe", "no", "sent", "yes yes yes please send", ""] {
            var c = conversation()
            var fx = readBack(&c, items: [item("a")])
            fx = say(phrase, &c, to: fx)
            XCTAssertTrue(sends(fx).isEmpty, phrase)
            XCTAssertNil(c.draft, phrase)
            XCTAssertTrue(spoken(fx).contains("Nothing was sent"), phrase)
            XCTAssertEqual(c.phase, .command, phrase)
        }
    }

    func testSilenceAtConfirmCancelsAndNeverSends() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        let l = listen(fx)!
        fx = c.handle(.silence(turn: l.turn))
        XCTAssertTrue(sends(fx).isEmpty)
        XCTAssertEqual(fx.last, .end(.timedOut))
        XCTAssertNil(c.draft)
        XCTAssertTrue(c.isFinished)
    }

    func testSilenceWhileDictatingCancels() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("reply", &c, to: fx)
        fx = c.handle(.recipient(VoiceRecipient(id: "pk", name: "Codex"), rootId: "a"))
        XCTAssertEqual(listen(fx)?.mode, .dictation)
        fx = c.handle(.silence(turn: listen(fx)!.turn))
        XCTAssertEqual(fx.last, .end(.timedOut))
    }

    func testSilenceAtCommandEnds() {
        var c = conversation()
        let fx = c.handle(.start([item("a")]))
        XCTAssertEqual(c.handle(.silence(turn: listen(fx)!.turn)).last, .end(.timedOut))
    }

    func testInterruptionAtConfirmCancelsAndNeverSends() {
        var c = conversation()
        let fx = readBack(&c, items: [item("a")])
        let l = listen(fx)!
        let out = c.handle(.interrupted)
        XCTAssertEqual(out, [.end(.interrupted)], "no speech: the session was taken")
        XCTAssertNil(c.draft)
        XCTAssertEqual(c.handle(.heard("send", turn: l.turn)), [], "a late 'send' after the interruption is ignored")
        XCTAssertTrue(c.isFinished)
    }

    func testInterruptionAtAnyPhaseEnds() {
        var c = conversation()
        _ = c.handle(.start([item("a")]))
        XCTAssertEqual(c.handle(.interrupted), [.end(.interrupted)])
        XCTAssertEqual(c.handle(.start([item("a")])), [], "a finished conversation does not restart")
    }

    func testStopButtonDropsTheDraft() {
        var c = conversation()
        _ = readBack(&c, items: [item("a")])
        XCTAssertEqual(c.handle(.stop), [.end(.cancelled)])
        XCTAssertNil(c.draft)
    }

    func testSpokenCancelAtDictationReturnsToCommands() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("reply", &c, to: fx)
        fx = c.handle(.recipient(VoiceRecipient(id: "pk", name: "Codex"), rootId: "a"))
        fx = say("never mind", &c, to: fx)
        XCTAssertNil(c.draft)
        XCTAssertEqual(listen(fx)?.mode, .command)
    }

    func testRecipientNotFoundDoesNotStartADraft() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("reply", &c, to: fx)
        fx = c.handle(.recipient(nil, rootId: "a"))
        XCTAssertNil(c.draft)
        XCTAssertTrue(spoken(fx).contains("can't tell who to reply to"))
        XCTAssertEqual(c.phase, .command)
    }

    func testRecipientForAnotherThreadIsIgnored() {
        var c = conversation()
        var fx = c.handle(.start([item("a")]))
        fx = say("reply", &c, to: fx)
        XCTAssertEqual(c.handle(.recipient(VoiceRecipient(id: "pk", name: "Codex"), rootId: "other")), [])
        XCTAssertEqual(c.phase, .resolvingRecipient(rootId: "a"))
    }

    // MARK: Send results and duplicate prevention

    func testSecondYesWhilePendingDoesNotSendAgain() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        let turn = listen(fx)!.turn
        fx = say("yes", &c, to: fx)
        let request = sends(fx)[0]
        XCTAssertEqual(c.handle(.heard("yes", turn: turn)), [], "the confirm turn is spent")
        XCTAssertEqual(c.handle(.heard("yes", turn: turn + 1)), [], "nothing is listening while sending")
        XCTAssertEqual(c.handle(.silence(turn: turn + 1)), [])
        XCTAssertEqual(c.phase, .sending(draftId: request.draftId))
    }

    func testConfirmedSendAcknowledgesThenReturnsToCommands() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a"), item("b")])
        fx = say("send", &c, to: fx)
        let request = sends(fx)[0]
        fx = c.handle(.sendResult(draftId: request.draftId, .sent))
        XCTAssertEqual(c.draft?.state, .confirmed)
        XCTAssertTrue(spoken(fx).contains("Sent to Codex"))
        XCTAssertEqual(listen(fx)?.mode, .command)
        XCTAssertEqual(c.items.count, 2, "a reply does not move the row")
        // The same result twice changes nothing.
        XCTAssertEqual(c.handle(.sendResult(draftId: request.draftId, .sent)), [])
    }

    func testEachReplyGetsItsOwnDraftId() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        fx = say("send", &c, to: fx)
        let first = sends(fx)[0]
        fx = c.handle(.sendResult(draftId: first.draftId, .sent))
        fx = say("reply", &c, to: fx)
        fx = c.handle(.recipient(VoiceRecipient(id: "pk-codex", name: "Codex"), rootId: "a"))
        fx = say("Another one", &c, to: fx)
        fx = say("send", &c, to: fx)
        let second = sends(fx)[0]
        XCTAssertNotEqual(first.draftId, second.draftId)
        XCTAssertEqual(second.text, "Another one")
    }

    func testResultForAnotherDraftIsIgnored() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        fx = say("send", &c, to: fx)
        XCTAssertEqual(c.handle(.sendResult(draftId: "someone-else", .sent)), [])
        XCTAssertEqual(c.draft?.state, .pending)
    }

    func testUncertainSendIsNeverResentAndRefreshes() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        fx = say("send", &c, to: fx)
        let request = sends(fx)[0]
        fx = c.handle(.sendResult(draftId: request.draftId, .uncertain))
        XCTAssertEqual(fx.last, .refresh)
        XCTAssertTrue(sends(fx).isEmpty)
        XCTAssertNil(c.draft)
        XCTAssertTrue(spoken(fx).contains("won't send it again"))
        fx = c.handle(.refreshed([item("a")]))
        XCTAssertTrue(sends(fx).isEmpty)
        XCTAssertEqual(listen(fx)?.mode, .command)
    }

    func testFailedSendSaysSoAndDropsTheDraft() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        fx = say("send", &c, to: fx)
        fx = c.handle(.sendResult(draftId: sends(fx)[0].draftId, .failed("Unlock your phone to send")))
        XCTAssertTrue(spoken(fx).contains("Not sent. Unlock your phone to send."), spoken(fx))
        XCTAssertNil(c.draft)
        XCTAssertEqual(listen(fx)?.mode, .command)
    }

    func testInterruptionWhileSendingEndsButLeavesThePendingDraftAlone() {
        var c = conversation()
        var fx = readBack(&c, items: [item("a")])
        fx = say("send", &c, to: fx)
        let request = sends(fx)[0]
        XCTAssertEqual(c.handle(.interrupted), [.end(.interrupted)])
        XCTAssertEqual(c.draft?.state, .pending, "already posted: it can't be recalled, only reported")
        XCTAssertEqual(c.handle(.sendResult(draftId: request.draftId, .sent)), [])
    }

    // MARK: Turns

    func testLateTranscriptFromAnEarlierPromptIsIgnored() {
        var c = conversation()
        var fx = c.handle(.start([item("a"), item("b")]))
        let first = listen(fx)!.turn
        fx = say("next", &c, to: fx)
        XCTAssertNotEqual(listen(fx)!.turn, first)
        XCTAssertEqual(c.handle(.heard("settle", turn: first)), [])
        XCTAssertEqual(c.current?.rootId, "b")
    }
}
