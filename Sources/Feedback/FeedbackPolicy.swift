import Foundation

/// User-action and incoming feedback moments across Hive Apple apps.
enum FeedbackCue: String, CaseIterable, Equatable, Sendable {
    // User actions
    case sent
    case settled
    case undo
    case failed
    case swipeThreshold
    case choiceTap
    case voiceStart
    case voiceStop

    // Incoming while the app is open
    case replyInThread
    case needsYou
    case done

    var isIncoming: Bool {
        switch self {
        case .replyInThread, .needsYou, .done: return true
        default: return false
        }
    }

    var isVoiceCue: Bool {
        self == .voiceStart || self == .voiceStop
    }

    var hasSound: Bool {
        switch self {
        case .swipeThreshold, .choiceTap, .voiceStart, .voiceStop: return false
        default: return true
        }
    }

    /// True for cues that follow Face ID / biometric signing and should wait
    /// until the app is active again (and past Face ID's own unlock haptic) so
    /// iOS does not silently drop or mask them.
    var awaitsActiveAfterBiometric: Bool {
        self == .sent || self == .failed
    }

    /// Tactile pattern for devices with a haptic engine; nil for sound-only cues.
    var hapticKind: FeedbackHapticKind? {
        switch self {
        case .sent: return .success
        case .settled: return .success
        case .undo: return .impactLight
        case .failed: return .error
        case .swipeThreshold, .choiceTap: return .selection
        case .voiceStart: return .impactLight
        case .voiceStop: return .impactSoft
        case .replyInThread: return .impactLight
        case .needsYou: return .impactMedium
        // Routine completion updates chime softly without buzzing the hand.
        case .done: return nil
        }
    }
}

enum FeedbackHapticKind: Equatable, Sendable {
    case selection
    case impactSoft
    case impactLight
    case impactMedium
    case success
    case error
}

/// Stored user preferences for sounds and haptics, with platform-appropriate defaults.
enum FeedbackPreferences {
    static let soundsEnabledKey = "hive.feedback.soundsEnabled"
    static let hapticsEnabledKey = "hive.feedback.hapticsEnabled"

    /// Sounds start on everywhere except Apple TV.
    static func defaultSoundsEnabled(isTV: Bool) -> Bool { !isTV }
    static let defaultHapticsEnabled = true

    static func soundsEnabled(in defaults: UserDefaults = .standard, isTV: Bool) -> Bool {
        if defaults.object(forKey: soundsEnabledKey) == nil {
            return defaultSoundsEnabled(isTV: isTV)
        }
        return defaults.bool(forKey: soundsEnabledKey)
    }

    static func hapticsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: hapticsEnabledKey) == nil {
            return defaultHapticsEnabled
        }
        return defaults.bool(forKey: hapticsEnabledKey)
    }
}

/// Pure policy deciding whether a cue plays a sound, a haptic, both, or neither.
enum FeedbackGate {
    struct Decision: Equatable, Sendable {
        let playSound: Bool
        let haptic: FeedbackHapticKind?
    }

    static func evaluate(
        cue: FeedbackCue,
        soundsEnabled: Bool,
        hapticsEnabled: Bool,
        isVoiceActive: Bool,
        isForeground: Bool
    ) -> Decision {
        if cue.isIncoming && !isForeground {
            return Decision(playSound: false, haptic: nil)
        }
        let playSound = cue.hasSound && soundsEnabled && !isVoiceActive
        let haptic: FeedbackHapticKind?
        if !hapticsEnabled {
            haptic = nil
        } else if isVoiceActive && !cue.isVoiceCue {
            haptic = nil
        } else {
            haptic = cue.hapticKind
        }
        return Decision(playSound: playSound, haptic: haptic)
    }

    /// Suppress the system foreground push sound when in-app chimes are on (prevents
    /// double chimes) or when voice mode is active (never talks over voice).
    static func suppressesForegroundPushSound(soundsEnabled: Bool, isVoiceActive: Bool) -> Bool {
        soundsEnabled || isVoiceActive
    }
}

/// Tracks triage snapshots to emit at most one incoming cue per live update,
/// ignoring initial syncs, background wakes, self-sent messages, and rapid bursts.
struct IncomingFeedbackTracker {
    private struct ThreadState: Equatable {
        let lastId: String
        let status: TriageStatus
        let reportKind: String?
    }

    private var armed = false
    private var known: [String: ThreadState] = [:]
    private var localSentEventIds: [String: Date] = [:]
    private var localSentRoots: [String: Date] = [:]
    private var lastChimeAt: Date?

    let cooldown: TimeInterval
    let localSendWindow: TimeInterval

    init(cooldown: TimeInterval = 2.0, localSendWindow: TimeInterval = 15.0) {
        self.cooldown = cooldown
        self.localSendWindow = localSendWindow
    }

    /// Disarm before backgrounding or reconnecting so the next refresh re-baselines
    /// silently without chiming for messages that arrived while away.
    mutating func disarm() {
        armed = false
    }

    /// Clear all state (for example on server switch or unpair).
    mutating func reset() {
        armed = false
        known.removeAll()
        localSentEventIds.removeAll()
        localSentRoots.removeAll()
        lastChimeAt = nil
    }

    /// Record a message sent from this device so its echo on refresh does not chime.
    mutating func noteLocalSend(eventId: String?, rootId: String?, now: Date = Date()) {
        pruneLocalSends(now: now)
        if let eventId, !eventId.isEmpty {
            localSentEventIds[eventId] = now
        } else if let rootId, !rootId.isEmpty {
            localSentRoots[rootId] = now
        }
    }

    /// Inspect a live triage payload and return the single highest-priority cue to play, if any.
    mutating func observe(
        threads: [TriageThread],
        viewingRootId: String?,
        isForeground: Bool,
        now: Date = Date()
    ) -> FeedbackCue? {
        pruneLocalSends(now: now)
        let nextKnown = Dictionary(uniqueKeysWithValues: threads.map {
            ($0.rootId, ThreadState(lastId: $0.lastId, status: $0.status, reportKind: $0.reportKind))
        })

        guard isForeground else {
            known = nextKnown
            armed = false
            return nil
        }

        guard armed else {
            known = nextKnown
            armed = true
            return nil
        }

        var best: FeedbackCue?
        for thread in threads {
            let previous = known[thread.rootId]
            let isNewMessage = previous == nil || previous?.lastId != thread.lastId
            guard isNewMessage else { continue }

            // Suppress the echo of a message this device just sent.
            if localSentEventIds.removeValue(forKey: thread.lastId) != nil {
                continue
            }
            if localSentRoots.removeValue(forKey: thread.rootId) != nil {
                continue
            }

            let candidate: FeedbackCue?
            if thread.rootId == viewingRootId {
                candidate = .replyInThread
            } else if thread.status == .needsYou {
                candidate = thread.reportKind == "done" ? .done : .needsYou
            } else {
                candidate = nil
            }

            if let candidate, Self.priority(candidate) > Self.priority(best) {
                best = candidate
            }
        }

        known = nextKnown

        guard let chosen = best else { return nil }
        if let last = lastChimeAt, now.timeIntervalSince(last) < cooldown {
            return nil
        }
        lastChimeAt = now
        return chosen
    }

    private mutating func pruneLocalSends(now: Date) {
        localSentEventIds = localSentEventIds.filter { now.timeIntervalSince($0.value) <= localSendWindow }
        localSentRoots = localSentRoots.filter { now.timeIntervalSince($0.value) <= localSendWindow }
    }

    private static func priority(_ cue: FeedbackCue?) -> Int {
        switch cue {
        case .replyInThread: return 3
        case .needsYou: return 2
        case .done: return 1
        default: return 0
        }
    }
}

/// Coordinates iOS send/error cues around Face ID dismissal so haptics and chimes
/// are neither silently dropped while the app is `.inactive` nor masked by Face ID's
/// own unlock tap on Dynamic Island devices.
struct PostBiometricFeedbackScheduler: Equatable, Sendable {
    enum AppLifecycleState: Equatable, Sendable {
        case active
        case inactive
        case background
    }

    enum Action: Equatable, Sendable {
        case playNow(FeedbackCue)
        case playAfter(FeedbackCue, TimeInterval)
        case deferred
        case drop
    }

    private struct DeferredCue: Equatable, Sendable {
        let cue: FeedbackCue
        let expiresAt: Date
    }

    let biometricSettleDelay: TimeInterval
    let activeResumeSettleDelay: TimeInterval
    let deferralTTL: TimeInterval

    private var lastBiometricAt: Date?
    private var lastActiveAt: Date?
    private var deferred: DeferredCue?

    init(
        biometricSettleDelay: TimeInterval = 0.25,
        activeResumeSettleDelay: TimeInterval = 0.12,
        deferralTTL: TimeInterval = 3.0
    ) {
        self.biometricSettleDelay = biometricSettleDelay
        self.activeResumeSettleDelay = activeResumeSettleDelay
        self.deferralTTL = deferralTTL
    }

    mutating func noteBiometricAuthFinished(at now: Date = Date()) {
        lastBiometricAt = now
    }

    mutating func noteEnteredBackground() {
        deferred = nil
    }

    mutating func noteDidBecomeActive(at now: Date = Date()) -> Action? {
        lastActiveAt = now
        guard let pending = deferred else { return nil }
        deferred = nil
        guard now <= pending.expiresAt else { return nil }
        let delay = max(activeResumeSettleDelay, remainingBiometricDelay(at: now))
        return delay > 0 ? .playAfter(pending.cue, delay) : .playNow(pending.cue)
    }

    mutating func schedule(
        _ cue: FeedbackCue,
        state: AppLifecycleState,
        at now: Date = Date()
    ) -> Action {
        if state == .background {
            return .drop
        }
        guard cue.awaitsActiveAfterBiometric else {
            return .playNow(cue)
        }
        if state == .inactive {
            deferred = DeferredCue(cue: cue, expiresAt: now.addingTimeInterval(deferralTTL))
            return .deferred
        }
        let delay = max(remainingBiometricDelay(at: now), remainingActiveResumeDelay(at: now))
        return delay > 0 ? .playAfter(cue, delay) : .playNow(cue)
    }

    private func remainingBiometricDelay(at now: Date) -> TimeInterval {
        guard let lastBiometricAt else { return 0 }
        let elapsed = now.timeIntervalSince(lastBiometricAt)
        guard elapsed >= 0, elapsed < biometricSettleDelay else { return 0 }
        return biometricSettleDelay - elapsed
    }

    private func remainingActiveResumeDelay(at now: Date) -> TimeInterval {
        guard let lastActiveAt else { return 0 }
        let elapsed = now.timeIntervalSince(lastActiveAt)
        guard elapsed >= 0, elapsed < activeResumeSettleDelay else { return 0 }
        return activeResumeSettleDelay - elapsed
    }
}
