import XCTest

final class FeedbackTests: XCTestCase {
    private func thread(
        rootId: String,
        lastId: String,
        status: TriageStatus = .needsYou,
        reportKind: String? = nil
    ) -> TriageThread {
        TriageThread(
            rootId: rootId,
            channelId: "ch-1",
            channelName: "general",
            channelType: "channel",
            rootAt: "2026-12-18T10:00:00Z",
            rootSnippet: "Hello",
            title: "Thread \(rootId)",
            lastId: lastId,
            lastAt: "2026-12-18T10:05:00Z",
            lastLabel: "Agent",
            lastSnippet: "Update",
            status: status,
            reportKind: reportKind,
            count: 2,
            followUp: nil,
            waiting: nil,
            snoozeUntil: nil,
            proposal: nil
        )
    }

    // MARK: - Preferences

    func testPreferenceDefaultsAndPersistence() {
        let suiteName = "FeedbackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(FeedbackPreferences.soundsEnabled(in: defaults, isTV: false))
        XCTAssertFalse(FeedbackPreferences.soundsEnabled(in: defaults, isTV: true))
        XCTAssertTrue(FeedbackPreferences.hapticsEnabled(in: defaults))

        defaults.set(false, forKey: FeedbackPreferences.soundsEnabledKey)
        defaults.set(false, forKey: FeedbackPreferences.hapticsEnabledKey)
        XCTAssertFalse(FeedbackPreferences.soundsEnabled(in: defaults, isTV: false))
        XCTAssertFalse(FeedbackPreferences.hapticsEnabled(in: defaults))

        defaults.set(true, forKey: FeedbackPreferences.soundsEnabledKey)
        XCTAssertTrue(FeedbackPreferences.soundsEnabled(in: defaults, isTV: true))
    }

    // MARK: - Gate Policy

    func testGateRespectsTogglesAndVoiceMode() {
        // Normal user action: both sound and distinct success double-tap haptic.
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .sent, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: false, isForeground: true),
            .init(playSound: true, haptic: .success)
        )

        // Independent toggles.
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .settled, soundsEnabled: false, hapticsEnabled: true, isVoiceActive: false, isForeground: true),
            .init(playSound: false, haptic: .success)
        )
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .settled, soundsEnabled: true, hapticsEnabled: false, isVoiceActive: false, isForeground: true),
            .init(playSound: true, haptic: nil)
        )

        // Routine "done" chime is sound-only (never buzzes).
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .done, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: false, isForeground: true),
            .init(playSound: true, haptic: nil)
        )

        // Haptic-only cues never play sound.
        for cue in [FeedbackCue.swipeThreshold, .choiceTap, .voiceStart, .voiceStop] {
            let decision = FeedbackGate.evaluate(cue: cue, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: false, isForeground: true)
            XCTAssertFalse(decision.playSound, "\(cue) should be haptic-only")
            XCTAssertNotNil(decision.haptic, "\(cue) should trigger a haptic")
        }

        // Voice mode suppresses all sounds and non-voice haptics, but preserves voice start/stop taps.
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .needsYou, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: true, isForeground: true),
            .init(playSound: false, haptic: nil)
        )
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .voiceStart, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: true, isForeground: true),
            .init(playSound: false, haptic: .impactLight)
        )
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .voiceStop, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: true, isForeground: true),
            .init(playSound: false, haptic: .impactSoft)
        )

        // Background blocks incoming chimes and haptics.
        XCTAssertEqual(
            FeedbackGate.evaluate(cue: .needsYou, soundsEnabled: true, hapticsEnabled: true, isVoiceActive: false, isForeground: false),
            .init(playSound: false, haptic: nil)
        )
    }

    func testForegroundPushSoundSuppression() {
        XCTAssertTrue(FeedbackGate.suppressesForegroundPushSound(soundsEnabled: true, isVoiceActive: false))
        XCTAssertTrue(FeedbackGate.suppressesForegroundPushSound(soundsEnabled: false, isVoiceActive: true))
        XCTAssertTrue(FeedbackGate.suppressesForegroundPushSound(soundsEnabled: true, isVoiceActive: true))
        XCTAssertFalse(FeedbackGate.suppressesForegroundPushSound(soundsEnabled: false, isVoiceActive: false))
    }

    // MARK: - Incoming Tracker

    func testIncomingInitialLoadIsSilentAndClassifiesUpdates() {
        var tracker = IncomingFeedbackTracker(cooldown: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000)

        // First load arms silently.
        let initial = [
            thread(rootId: "r1", lastId: "m1", status: .inFlight),
            thread(rootId: "r2", lastId: "m2", status: .inFlight),
        ]
        XCTAssertNil(tracker.observe(threads: initial, viewingRootId: "r1", isForeground: true, now: t0))

        // Reply in the thread currently being read -> .replyInThread.
        let replyInOpen = [
            thread(rootId: "r1", lastId: "m3", status: .needsYou, reportKind: "question"),
            thread(rootId: "r2", lastId: "m2", status: .inFlight),
        ]
        XCTAssertEqual(
            tracker.observe(threads: replyInOpen, viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(3)),
            .replyInThread
        )

        // Done update in another thread -> .done.
        let doneUpdate = [
            thread(rootId: "r1", lastId: "m3", status: .needsYou, reportKind: "question"),
            thread(rootId: "r2", lastId: "m4", status: .needsYou, reportKind: "done"),
        ]
        XCTAssertEqual(
            tracker.observe(threads: doneUpdate, viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(6)),
            .done
        )

        // Needs-you ask in a new thread -> .needsYou.
        let askUpdate = doneUpdate + [
            thread(rootId: "r3", lastId: "m5", status: .needsYou, reportKind: "review"),
        ]
        XCTAssertEqual(
            tracker.observe(threads: askUpdate, viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(9)),
            .needsYou
        )

        // Background in-flight or settled thread does not chime.
        let quietUpdate = askUpdate + [
            thread(rootId: "r4", lastId: "m6", status: .inFlight),
            thread(rootId: "r5", lastId: "m7", status: .settled),
        ]
        XCTAssertNil(
            tracker.observe(threads: quietUpdate, viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(12))
        )
    }

    func testIncomingPriorityAndBurstCooldown() {
        var tracker = IncomingFeedbackTracker(cooldown: 2.0)
        let t0 = Date(timeIntervalSince1970: 2_000)

        XCTAssertNil(tracker.observe(threads: [
            thread(rootId: "r1", lastId: "m1", status: .inFlight),
            thread(rootId: "r2", lastId: "m2", status: .inFlight),
            thread(rootId: "r3", lastId: "m3", status: .inFlight),
        ], viewingRootId: "r1", isForeground: true, now: t0))

        // Simultaneous done + needsYou + replyInThread collapses to highest priority (.replyInThread).
        XCTAssertEqual(
            tracker.observe(threads: [
                thread(rootId: "r1", lastId: "m1b", status: .needsYou, reportKind: "done"),
                thread(rootId: "r2", lastId: "m2b", status: .needsYou, reportKind: "question"),
                thread(rootId: "r3", lastId: "m3b", status: .needsYou, reportKind: "done"),
            ], viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(3)),
            .replyInThread
        )

        // Another arrival 0.5s later is rate-limited by cooldown.
        XCTAssertNil(
            tracker.observe(threads: [
                thread(rootId: "r1", lastId: "m1b", status: .needsYou, reportKind: "done"),
                thread(rootId: "r2", lastId: "m2c", status: .needsYou, reportKind: "question"),
                thread(rootId: "r3", lastId: "m3b", status: .needsYou, reportKind: "done"),
            ], viewingRootId: nil, isForeground: true, now: t0.addingTimeInterval(3.5))
        )

        // After cooldown elapses, a fresh arrival chimes normally.
        XCTAssertEqual(
            tracker.observe(threads: [
                thread(rootId: "r1", lastId: "m1b", status: .needsYou, reportKind: "done"),
                thread(rootId: "r2", lastId: "m2d", status: .needsYou, reportKind: "question"),
                thread(rootId: "r3", lastId: "m3b", status: .needsYou, reportKind: "done"),
            ], viewingRootId: nil, isForeground: true, now: t0.addingTimeInterval(5.5)),
            .needsYou
        )
    }

    func testWakeDisarmPreventsChimeStorm() {
        var tracker = IncomingFeedbackTracker(cooldown: 2.0)
        let t0 = Date(timeIntervalSince1970: 3_000)

        XCTAssertNil(tracker.observe(threads: [thread(rootId: "r1", lastId: "m1", status: .inFlight)], viewingRootId: nil, isForeground: true, now: t0))

        // App goes to background, then resumes with several new messages.
        tracker.disarm()
        XCTAssertNil(
            tracker.observe(threads: [
                thread(rootId: "r1", lastId: "m2", status: .needsYou, reportKind: "question"),
                thread(rootId: "r2", lastId: "m3", status: .needsYou, reportKind: "done"),
            ], viewingRootId: nil, isForeground: true, now: t0.addingTimeInterval(60))
        )

        // Now armed again: the next live arrival chimes.
        XCTAssertEqual(
            tracker.observe(threads: [
                thread(rootId: "r1", lastId: "m2", status: .needsYou, reportKind: "question"),
                thread(rootId: "r2", lastId: "m4", status: .needsYou, reportKind: "question"),
            ], viewingRootId: nil, isForeground: true, now: t0.addingTimeInterval(65)),
            .needsYou
        )
    }

    func testLocalSendEchoIsSuppressedOnce() {
        var tracker = IncomingFeedbackTracker(cooldown: 2.0)
        let t0 = Date(timeIntervalSince1970: 4_000)

        XCTAssertNil(tracker.observe(threads: [thread(rootId: "r1", lastId: "m1", status: .needsYou)], viewingRootId: "r1", isForeground: true, now: t0))

        // Exact event ID suppression.
        tracker.noteLocalSend(eventId: "mine-1", rootId: "r1", now: t0.addingTimeInterval(1))
        XCTAssertNil(
            tracker.observe(threads: [thread(rootId: "r1", lastId: "mine-1", status: .inFlight)], viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(2))
        )

        // Agent reply right afterwards still chimes.
        XCTAssertEqual(
            tracker.observe(threads: [thread(rootId: "r1", lastId: "agent-1", status: .needsYou)], viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(5)),
            .replyInThread
        )

        // Root-only suppression (when publisher doesn't expose event ID) suppresses once, then lets the agent reply chime.
        tracker.noteLocalSend(eventId: nil, rootId: "r1", now: t0.addingTimeInterval(8))
        XCTAssertNil(
            tracker.observe(threads: [thread(rootId: "r1", lastId: "mine-2", status: .inFlight)], viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(9))
        )
        XCTAssertEqual(
            tracker.observe(threads: [thread(rootId: "r1", lastId: "agent-2", status: .needsYou)], viewingRootId: "r1", isForeground: true, now: t0.addingTimeInterval(12)),
            .replyInThread
        )
    }

    // MARK: - Tone Synthesizer

    func testSynthesizerProducesQuietValidDistinctWAVs() {
        var rendered: [FeedbackCue: Data] = [:]

        for cue in FeedbackCue.allCases {
            let wav = ToneSynthesizer.wavData(for: cue)
            if !cue.hasSound {
                XCTAssertNil(wav, "\(cue) should not synthesize audio")
                continue
            }
            guard let wav else {
                XCTFail("Missing WAV for \(cue)")
                continue
            }
            rendered[cue] = wav

            // Valid RIFF/WAVE header.
            XCTAssertGreaterThan(wav.count, 44)
            XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
            XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
            XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")

            let pcmBytes = wav.count - 44
            let sampleCount = pcmBytes / 2
            let duration = Double(sampleCount) / Double(ToneSynthesizer.sampleRate)
            XCTAssertGreaterThanOrEqual(duration, 0.08, "\(cue) too short")
            XCTAssertLessThanOrEqual(duration, 0.35, "\(cue) too long")

            let samples = ToneSynthesizer.render(notes: ToneSynthesizer.recipe(for: cue)!)
            let peak = samples.map { abs(Double($0)) / Double(Int16.max) }.max() ?? 0
            XCTAssertGreaterThan(peak, 0.05, "\(cue) is inaudible")
            XCTAssertLessThanOrEqual(peak, ToneSynthesizer.maxAmplitude + 0.005, "\(cue) exceeds quiet ceiling")

            // Endpoints fade smoothly to zero to avoid audible clicks.
            XCTAssertLessThan(abs(samples.first ?? 0), 32, "\(cue) start click")
            XCTAssertLessThan(abs(samples.last ?? 0), 32, "\(cue) end click")
        }

        // Every sounding cue has a distinct waveform.
        let unique = Set(rendered.values)
        XCTAssertEqual(unique.count, rendered.count, "Expected distinct waveforms for every sounding cue")
    }

    // MARK: - Post-Biometric Feedback Scheduler

    func testPostBiometricSchedulerDefersWhileInactiveAndFlushesOnActive() {
        var scheduler = PostBiometricFeedbackScheduler(
            biometricSettleDelay: 0.25,
            activeResumeSettleDelay: 0.12,
            deferralTTL: 3.0
        )
        let t0 = Date(timeIntervalSince1970: 5_000)

        // Face ID finishes, relay replies 50ms later while Face ID sheet is still dismissing (.inactive).
        scheduler.noteBiometricAuthFinished(at: t0)
        XCTAssertEqual(
            scheduler.schedule(.sent, state: .inactive, at: t0.addingTimeInterval(0.05)),
            .deferred
        )

        // App becomes active 150ms after Face ID: flushes with the remaining biometric settle beat (0.12s > 0.10s).
        XCTAssertEqual(
            scheduler.noteDidBecomeActive(at: t0.addingTimeInterval(0.15)),
            .playAfter(.sent, 0.12)
        )

        // A second didBecomeActive does not replay the same cue.
        XCTAssertNil(scheduler.noteDidBecomeActive(at: t0.addingTimeInterval(0.5)))
    }

    func testPostBiometricSchedulerDropsOnBackgroundAndExpiry() {
        var scheduler = PostBiometricFeedbackScheduler(
            biometricSettleDelay: 0.25,
            activeResumeSettleDelay: 0.12,
            deferralTTL: 3.0
        )
        let t0 = Date(timeIntervalSince1970: 6_000)

        XCTAssertEqual(scheduler.schedule(.sent, state: .background, at: t0), .drop)
        XCTAssertEqual(scheduler.schedule(.failed, state: .inactive, at: t0), .deferred)
        scheduler.noteEnteredBackground()
        XCTAssertNil(scheduler.noteDidBecomeActive(at: t0.addingTimeInterval(0.5)))

        // Deferred cue that stays inactive past TTL is dropped.
        XCTAssertEqual(scheduler.schedule(.sent, state: .inactive, at: t0.addingTimeInterval(1)), .deferred)
        XCTAssertNil(scheduler.noteDidBecomeActive(at: t0.addingTimeInterval(5)))
    }

    func testPostBiometricSchedulerDelaysOnlyRecentBiometricCuesWhenActive() {
        var scheduler = PostBiometricFeedbackScheduler(
            biometricSettleDelay: 0.25,
            activeResumeSettleDelay: 0.12,
            deferralTTL: 3.0
        )
        let t0 = Date(timeIntervalSince1970: 7_000)

        // Dynamic Island Face ID kept the app active; relay finishes 50ms later -> wait remaining 200ms.
        scheduler.noteBiometricAuthFinished(at: t0)
        if case .playAfter(let cue, let delay) = scheduler.schedule(.sent, state: .active, at: t0.addingTimeInterval(0.05)) {
            XCTAssertEqual(cue, .sent)
            XCTAssertEqual(delay, 0.20, accuracy: 0.001)
        } else {
            XCTFail("Expected delayed playback right after biometric auth")
        }

        // Non-biometric cues still play immediately with zero delay.
        XCTAssertEqual(scheduler.schedule(.settled, state: .active, at: t0.addingTimeInterval(0.05)), .playNow(.settled))
        XCTAssertEqual(scheduler.schedule(.choiceTap, state: .active, at: t0.addingTimeInterval(0.05)), .playNow(.choiceTap))

        // Once the biometric settle window has passed, .sent plays immediately.
        XCTAssertEqual(scheduler.schedule(.sent, state: .active, at: t0.addingTimeInterval(0.30)), .playNow(.sent))
    }
    func testBundledLockScreenPushSoundsExistAndAreValidWAV() throws {
        let bundle = Bundle(for: FeedbackTests.self)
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
