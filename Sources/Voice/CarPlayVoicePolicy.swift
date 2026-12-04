import Foundation

// CarPlay rules, Foundation only so they are unit tested and compile everywhere.
//
// - What the voice control template shows is one of five fixed states (the template
//   allows at most five) with generic titles. Message text never appears on the car screen.
// - The template drops changes that arrive too quickly, so changes are debounced.
// - The only buttons are Next and Stop. Neither sends, so a tap cannot skip the spoken confirm.
// - A reply dictated in the car is saved as a draft on the phone, never sent: the owner key
//   needs Face ID and the phone may be locked.

/// What the conversation host is doing now, independent of any screen.
enum VoiceActivity: Equatable {
    case idle
    case starting
    case speaking
    case listening(VoiceListenMode)
    /// Talking to the server (reading, settling, snoozing, finding the recipient).
    case working
    case finished(VoiceEndReason)
    case failed
}

/// The five states of the CarPlay voice control template.
enum CarPlayVoiceState: String, CaseIterable, Equatable {
    case listening, speaking, thinking, done, error

    /// The template's limit on voice control states.
    static let templateLimit = 5

    init(_ activity: VoiceActivity) {
        switch activity {
        case .idle, .starting, .working: self = .thinking
        case .speaking: self = .speaking
        case .listening: self = .listening
        case .finished(let reason):
            switch reason {
            case .unrecognised, .interrupted: self = .error
            default: self = .done
            }
        case .failed: self = .error
        }
    }

    /// Generic, never message content.
    var title: String {
        switch self {
        case .listening: return "Listening"
        case .speaking: return "Hive"
        case .thinking: return "Working"
        case .done: return "Done"
        case .error: return "Stopped"
        }
    }

    var symbolName: String {
        switch self {
        case .listening: return "mic.fill"
        case .speaking: return "waveform"
        case .thinking: return "ellipsis"
        case .done: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    /// Listening and speaking animate while they last.
    var repeats: Bool { self == .listening || self == .speaking || self == .thinking }

    /// The conversation is over; the host should release audio and may close the template.
    var isTerminal: Bool { self == .done || self == .error }
}

/// Spaces out template state changes. `request` says what to do now; if it says wait,
/// call `flush` after that long. A newer request replaces a waiting one.
struct CarPlayStateDebouncer {
    enum Step: Equatable {
        case show(CarPlayVoiceState)
        case wait(TimeInterval)
        case none
    }

    let minimumInterval: TimeInterval
    private(set) var shown: CarPlayVoiceState?
    private(set) var pending: CarPlayVoiceState?
    private var shownAt: Date?

    init(minimumInterval: TimeInterval = 0.8) {
        self.minimumInterval = minimumInterval
    }

    mutating func request(_ state: CarPlayVoiceState, now: Date) -> Step {
        if state == shown {
            pending = nil
            return .none
        }
        if let remaining = remaining(now) {
            pending = state
            return .wait(remaining)
        }
        return show(state, now: now)
    }

    mutating func flush(now: Date) -> Step {
        guard let state = pending else { return .none }
        if let remaining = remaining(now) { return .wait(remaining) }
        return show(state, now: now)
    }

    private func remaining(_ now: Date) -> TimeInterval? {
        guard let shownAt else { return nil }
        let left = minimumInterval - now.timeIntervalSince(shownAt)
        return left > 0 ? left : nil
    }

    private mutating func show(_ state: CarPlayVoiceState, now: Date) -> Step {
        shown = state
        shownAt = now
        pending = nil
        return .show(state)
    }
}

/// The buttons on the car screen. There is deliberately no send.
enum CarPlayAction: CaseIterable, Equatable {
    case next, stop

    static let limit = 2

    var title: String {
        switch self {
        case .next: return "Next"
        case .stop: return "Stop"
        }
    }
}

/// How a confirmed reply is delivered.
enum VoiceDelivery: Equatable {
    /// Sign with the owner key and post (the phone, unlocked).
    case send
    /// Keep it as a draft on the phone for the composer to open. Nothing is signed or posted.
    case saveDraft

    static func forCarPlay(_ isCarPlay: Bool) -> VoiceDelivery { isCarPlay ? .saveDraft : .send }
}
