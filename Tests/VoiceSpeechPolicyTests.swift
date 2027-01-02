import XCTest

final class VoiceSpeechPolicyTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    // MARK: Endpointing

    func testNothingHeardTimesOut() {
        let e = UtteranceEndpointer(policy: .policy(for: .command), startedAt: start)
        XCTAssertEqual(e.check(now: at(7.9)), .waiting)
        XCTAssertEqual(e.check(now: at(8)), .timedOut)
    }

    func testBlankTranscriptsCountAsSilence() {
        var e = UtteranceEndpointer(policy: .policy(for: .command), startedAt: start)
        e.update(text: "  \n", isFinal: false, at: at(1))
        XCTAssertEqual(e.check(now: at(8)), .timedOut)
    }

    func testUtteranceEndsAfterTheSilenceWindow() {
        var e = UtteranceEndpointer(policy: .policy(for: .confirm), startedAt: start)
        e.update(text: "se", isFinal: false, at: at(1))
        e.update(text: "send", isFinal: false, at: at(1.5))
        XCTAssertEqual(e.check(now: at(2.4)), .waiting)
        XCTAssertEqual(e.check(now: at(2.5)), .finished("send"))
    }

    func testUnchangedTranscriptDoesNotExtendTheWindow() {
        var e = UtteranceEndpointer(policy: .policy(for: .confirm), startedAt: start)
        e.update(text: "send", isFinal: false, at: at(1))
        e.update(text: "send", isFinal: false, at: at(1.8))
        XCTAssertEqual(e.check(now: at(2)), .finished("send"))
    }

    func testDictationWaitsLongerThanCommands() {
        var e = UtteranceEndpointer(policy: .policy(for: .dictation), startedAt: start)
        e.update(text: "tell it to ship", isFinal: false, at: at(3))
        XCTAssertEqual(e.check(now: at(4.5)), .waiting)
        XCTAssertEqual(e.check(now: at(5)), .finished("tell it to ship"))
    }

    func testFinalResultEndsImmediately() {
        var e = UtteranceEndpointer(policy: .policy(for: .command), startedAt: start)
        e.update(text: "next", isFinal: true, at: at(1))
        XCTAssertEqual(e.check(now: at(1.01)), .finished("next"))
    }

    func testMaxDurationTakesWhatWasHeard() {
        var e = UtteranceEndpointer(policy: .policy(for: .command), startedAt: start)
        for second in 1...15 { e.update(text: String(repeating: "a", count: second), isFinal: false, at: at(Double(second))) }
        XCTAssertEqual(e.check(now: at(15)), .finished(String(repeating: "a", count: 15)))
    }

    func testManualPolicyWaitsUntilStopped() {
        var e = UtteranceEndpointer(policy: .manual, startedAt: start)
        XCTAssertEqual(e.check(now: at(600)), .waiting)
        e.update(text: "thinking mid sentence", isFinal: false, at: at(601))
        XCTAssertEqual(e.check(now: at(1200)), .waiting)
        XCTAssertEqual(e.text, "thinking mid sentence")
    }

    // MARK: Which recognizer, and what to claim

    private func caps(mic: VoicePermission = .authorized, speech: VoicePermission = .authorized,
                      analyzer: Bool = false, analyzerLocale: Bool = false,
                      locale: Bool = true, available: Bool = true, onDevice: Bool = false) -> VoiceSpeechCapabilities {
        VoiceSpeechCapabilities(microphone: mic, speechRecognition: speech, analyzerAvailable: analyzer,
                                analyzerLocaleInstalled: analyzerLocale, recognizerSupportsLocale: locale,
                                recognizerAvailable: available, recognizerOnDevice: onDevice)
    }

    func testAuthorisationComesFirst() {
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(mic: .denied, analyzer: true, analyzerLocale: true)), .unavailable(.microphoneDenied))
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(mic: .notDetermined)), .unavailable(.microphoneNeeded))
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(speech: .denied, analyzer: true, analyzerLocale: true)), .unavailable(.speechRecognitionDenied))
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(speech: .notDetermined)), .unavailable(.speechRecognitionNeeded))
    }

    func testSpeechAnalyzerNeedsTheOSAndTheInstalledLanguage() {
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(analyzer: true, analyzerLocale: true, onDevice: false)), .speechAnalyzer)
        // iOS 26 but the language model isn't installed: fall back, don't pretend.
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(analyzer: true, analyzerLocale: false)), .recognizer(onDevice: false))
        // The model is installed but this OS has no SpeechTranscriber.
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(analyzer: false, analyzerLocale: true, onDevice: true)), .recognizer(onDevice: true))
    }

    func testRecognizerIsOnDeviceOnlyWhenItSaysSo() {
        let device = VoiceRecognizerPlan.choose(caps(onDevice: true))
        XCTAssertEqual(device, .recognizer(onDevice: true))
        XCTAssertTrue(device.isOnDevice)
        XCTAssertEqual(device.label, "On-device speech")
        let server = VoiceRecognizerPlan.choose(caps(onDevice: false))
        XCTAssertFalse(server.isOnDevice)
        XCTAssertEqual(server.label, "Apple speech servers")
        XCTAssertTrue(VoiceRecognizerPlan.speechAnalyzer.isOnDevice)
    }

    func testUnsupportedLanguageOrBusyRecognizerIsUnavailable() {
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(locale: false, onDevice: true)), .unavailable(.languageUnsupported))
        XCTAssertEqual(VoiceRecognizerPlan.choose(caps(available: false)), .unavailable(.languageUnsupported))
        XCTAssertFalse(VoiceRecognizerPlan.unavailable(.languageUnsupported).isUsable)
        XCTAssertFalse(VoiceRecognizerPlan.unavailable(.languageUnsupported).isOnDevice)
    }

    func testContextualStringsBiasExpectedTalkCommands() {
        let commands = VoiceListenPolicy.contextualStrings(for: .command)
        XCTAssertTrue(commands.contains("settle"))
        XCTAssertTrue(commands.contains("snooze"))
        XCTAssertTrue(commands.contains("next"))
        XCTAssertEqual(VoiceListenPolicy.contextualStrings(for: .snoozeChoice), ["1 hour", "tomorrow", "Monday"])
        XCTAssertEqual(VoiceListenPolicy.contextualStrings(for: .confirm), ["send", "send it", "yes", "cancel"])
        XCTAssertTrue(VoiceListenPolicy.contextualStrings(for: .dictation).isEmpty)
    }
}
