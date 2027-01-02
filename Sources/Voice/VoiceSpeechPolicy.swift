import Foundation

// Foundation only. The decisions the speech adapters make, kept apart from AVFoundation
// and Speech so they can be unit-tested and reused by a CarPlay scene.

/// How long to wait for speech and for the end of an utterance.
struct VoiceListenPolicy: Equatable {
    /// Give up if nothing at all is heard in this time.
    var noSpeechTimeout: TimeInterval
    /// The utterance is over when the transcript has not changed for this long.
    var silenceWindow: TimeInterval
    /// Take whatever has been heard after this long, even mid-sentence.
    var maxDuration: TimeInterval

    /// Keep listening until the caller explicitly finishes (composer Speak/Done).
    static let manual = VoiceListenPolicy(noSpeechTimeout: .infinity, silenceWindow: .infinity, maxDuration: .infinity)

    static func policy(for mode: VoiceListenMode) -> VoiceListenPolicy {
        switch mode {
        case .command, .snoozeChoice, .confirm:
            return VoiceListenPolicy(noSpeechTimeout: 8, silenceWindow: 1.0, maxDuration: 15)
        case .dictation:
            return VoiceListenPolicy(noSpeechTimeout: 10, silenceWindow: 2.0, maxDuration: 60)
        }
    }

    /// Words the recognizer should expect. Without them it can miss a short "settle" said on its own.
    static func contextualStrings(for mode: VoiceListenMode) -> [String] {
        switch mode {
        case .command:
            return ["next", "previous", "repeat", "open", "reply", "settle", "snooze", "stop"]
        case .snoozeChoice:
            return ["1 hour", "tomorrow", "Monday"]
        case .confirm:
            return ["send", "send it", "yes", "cancel"]
        case .dictation:
            return []
        }
    }
}

/// Neither Speech framework tells us when someone stops talking. This watches the
/// running transcript and says when the utterance is complete or never began.
struct UtteranceEndpointer {
    enum Decision: Equatable {
        case waiting
        case finished(String)
        case timedOut
    }

    let policy: VoiceListenPolicy
    let startedAt: Date
    private(set) var text = ""
    private var lastChangeAt: Date?
    private var finalReceived = false

    init(policy: VoiceListenPolicy, startedAt: Date) {
        self.policy = policy
        self.startedAt = startedAt
    }

    mutating func update(text newText: String, isFinal: Bool, at date: Date) {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed != text { text = trimmed; lastChangeAt = date }
        if isFinal { finalReceived = true }
    }

    func check(now: Date) -> Decision {
        guard let lastChangeAt, !text.isEmpty else {
            return now.timeIntervalSince(startedAt) >= policy.noSpeechTimeout ? .timedOut : .waiting
        }
        if finalReceived { return .finished(text) }
        if now.timeIntervalSince(lastChangeAt) >= policy.silenceWindow { return .finished(text) }
        if now.timeIntervalSince(startedAt) >= policy.maxDuration { return .finished(text) }
        return .waiting
    }
}

enum VoicePermission: Equatable {
    case notDetermined, denied, authorized
}

/// What the device can actually do, read by the adapters and judged here.
struct VoiceSpeechCapabilities: Equatable {
    var microphone: VoicePermission
    var speechRecognition: VoicePermission
    /// iOS 26 SpeechTranscriber exists on this OS and this device.
    var analyzerAvailable: Bool
    /// The device language is supported by it and its model is already installed.
    var analyzerLocaleInstalled: Bool
    var recognizerSupportsLocale: Bool
    var recognizerAvailable: Bool
    var recognizerOnDevice: Bool
}

enum VoiceRecognizerPlan: Equatable {
    case speechAnalyzer
    case recognizer(onDevice: Bool)
    case unavailable(Reason)

    enum Reason: Equatable {
        case microphoneNeeded, microphoneDenied
        case speechRecognitionNeeded, speechRecognitionDenied
        case languageUnsupported
    }

    /// True only when audio is known to be transcribed on this device.
    var isOnDevice: Bool {
        switch self {
        case .speechAnalyzer: return true
        case .recognizer(let onDevice): return onDevice
        case .unavailable: return false
        }
    }

    var isUsable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    /// For the Talk screen. Never says "on-device" unless that was verified.
    var label: String {
        switch self {
        case .speechAnalyzer: return "On-device speech"
        case .recognizer(let onDevice): return onDevice ? "On-device speech" : "Apple speech servers"
        case .unavailable(let reason):
            switch reason {
            case .microphoneNeeded: return "Microphone access needed"
            case .microphoneDenied: return "Microphone access is off in Settings"
            case .speechRecognitionNeeded: return "Speech recognition access needed"
            case .speechRecognitionDenied: return "Speech recognition is off in Settings"
            case .languageUnsupported: return "Speech recognition doesn't support this language"
            }
        }
    }

    /// Authorisation first, then SpeechAnalyzer if its model is installed, then
    /// SFSpeechRecognizer, on-device only when the recognizer says it can.
    static func choose(_ caps: VoiceSpeechCapabilities) -> VoiceRecognizerPlan {
        switch caps.microphone {
        case .notDetermined: return .unavailable(.microphoneNeeded)
        case .denied: return .unavailable(.microphoneDenied)
        case .authorized: break
        }
        switch caps.speechRecognition {
        case .notDetermined: return .unavailable(.speechRecognitionNeeded)
        case .denied: return .unavailable(.speechRecognitionDenied)
        case .authorized: break
        }
        if caps.analyzerAvailable && caps.analyzerLocaleInstalled { return .speechAnalyzer }
        if caps.recognizerSupportsLocale && caps.recognizerAvailable {
            return .recognizer(onDevice: caps.recognizerOnDevice)
        }
        return .unavailable(.languageUnsupported)
    }
}
