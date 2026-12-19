import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if os(iOS)
import UIKit
#endif

enum FeedbackCapabilities {
    static var isTV: Bool {
        #if os(tvOS)
        return true
        #else
        return false
        #endif
    }

    @MainActor
    static var supportsHaptics: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone
        #elseif os(watchOS)
        return true
        #else
        return false
        #endif
    }
}

/// Plays synthesized UI chimes and platform haptics while respecting
/// user settings, the iOS silent switch, ambient media playback, and voice mode.
@MainActor
final class FeedbackEngine {
    static let shared = FeedbackEngine()

    /// Root ID of the thread currently open on screen, used to pick the softer
    /// in-thread reply chime over the general alert chime.
    var viewingRootId: String?

    private var isForeground = true
    private var tracker = IncomingFeedbackTracker()
    private var cachedWAVs: [FeedbackCue: Data] = [:]
    #if canImport(AVFoundation)
    private var activePlayers: [AVAudioPlayer] = []
    #endif

    #if os(iOS)
    private lazy var selectionGenerator = UISelectionFeedbackGenerator()
    private lazy var softImpactGenerator = UIImpactFeedbackGenerator(style: .soft)
    private lazy var lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private lazy var mediumImpactGenerator = UIImpactFeedbackGenerator(style: .medium)
    private lazy var notificationGenerator = UINotificationFeedbackGenerator()
    private var postBiometricScheduler = PostBiometricFeedbackScheduler()
    private var scheduledDeliveryTask: Task<Void, Never>?
    private var lifecycleObservers: [NSObjectProtocol] = []
    #endif

    private init() {
        #if os(iOS)
        let center = NotificationCenter.default
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidBecomeActive() }
            }
        )
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidEnterBackground() }
            }
        )
        #endif
    }

    var soundsEnabled: Bool {
        FeedbackPreferences.soundsEnabled(isTV: FeedbackCapabilities.isTV)
    }

    var hapticsEnabled: Bool {
        FeedbackCapabilities.supportsHaptics && FeedbackPreferences.hapticsEnabled()
    }

    var isVoiceActive: Bool {
        #if HIVE2 && os(iOS)
        return VoiceAudioSession.isAnyActive
        #else
        return false
        #endif
    }

    /// True when foreground push banners should omit the system notification sound.
    var suppressesForegroundPushSound: Bool {
        FeedbackGate.suppressesForegroundPushSound(
            soundsEnabled: soundsEnabled,
            isVoiceActive: isVoiceActive
        )
    }

    func setForeground(_ foreground: Bool) {
        if !foreground {
            tracker.disarm()
        }
        isForeground = foreground
    }

    func disarmIncoming() {
        tracker.disarm()
    }

    func resetIncoming() {
        tracker.reset()
    }

    func noteLocalSend(eventId: String?, rootId: String?) {
        tracker.noteLocalSend(eventId: eventId, rootId: rootId)
    }

    /// Call right after biometric signing returns so the Taptic Engine is warmed
    /// and the upcoming sent/error confirmation does not collide with Face ID's tap.
    func noteBiometricAuthFinished() {
        #if os(iOS)
        postBiometricScheduler.noteBiometricAuthFinished()
        if hapticsEnabled {
            notificationGenerator.prepare()
        }
        #endif
    }

    func observeIncoming(payload: TriagePayload) {
        if let cue = tracker.observe(
            threads: payload.threads,
            viewingRootId: viewingRootId,
            isForeground: isForeground
        ) {
            play(cue)
        }
    }

    func play(_ cue: FeedbackCue) {
        #if os(iOS)
        switch postBiometricScheduler.schedule(cue, state: currentAppLifecycleState) {
        case .drop, .deferred:
            return
        case .playNow(let ready):
            if ready.awaitsActiveAfterBiometric {
                scheduledDeliveryTask?.cancel()
                scheduledDeliveryTask = nil
            }
            deliverNow(ready)
        case .playAfter(let delayed, let seconds):
            scheduleDelivery(delayed, after: seconds)
        }
        #else
        deliverNow(cue)
        #endif
    }

    func previewSound() {
        guard !isVoiceActive else { return }
        playTone(for: .settled)
    }

    func previewHaptic() {
        guard FeedbackCapabilities.supportsHaptics else { return }
        playHaptic(.selection)
    }

    private func deliverNow(_ cue: FeedbackCue) {
        let decision = FeedbackGate.evaluate(
            cue: cue,
            soundsEnabled: soundsEnabled,
            hapticsEnabled: hapticsEnabled,
            isVoiceActive: isVoiceActive,
            isForeground: isForeground
        )
        if decision.playSound {
            playTone(for: cue)
        }
        if let haptic = decision.haptic {
            playHaptic(haptic)
        }
    }

    #if os(iOS)
    private var currentAppLifecycleState: PostBiometricFeedbackScheduler.AppLifecycleState {
        switch UIApplication.shared.applicationState {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .inactive
        }
    }

    private func handleDidBecomeActive() {
        guard let action = postBiometricScheduler.noteDidBecomeActive() else { return }
        switch action {
        case .playNow(let cue):
            deliverNow(cue)
        case .playAfter(let cue, let seconds):
            scheduleDelivery(cue, after: seconds)
        case .deferred, .drop:
            break
        }
    }

    private func handleDidEnterBackground() {
        scheduledDeliveryTask?.cancel()
        scheduledDeliveryTask = nil
        postBiometricScheduler.noteEnteredBackground()
    }

    private func scheduleDelivery(_ cue: FeedbackCue, after seconds: TimeInterval) {
        scheduledDeliveryTask?.cancel()
        if hapticsEnabled, let kind = cue.hapticKind {
            prepareHaptic(kind)
        }
        scheduledDeliveryTask = Task { [weak self] in
            let nanos = UInt64(max(0, seconds) * 1_000_000_000)
            do { try await Task.sleep(nanoseconds: nanos) }
            catch { return }
            guard let self, !Task.isCancelled, self.currentAppLifecycleState == .active else { return }
            self.scheduledDeliveryTask = nil
            self.deliverNow(cue)
        }
    }

    private func prepareHaptic(_ kind: FeedbackHapticKind) {
        guard FeedbackCapabilities.supportsHaptics else { return }
        switch kind {
        case .selection:
            selectionGenerator.prepare()
        case .impactSoft:
            softImpactGenerator.prepare()
        case .impactLight:
            lightImpactGenerator.prepare()
        case .impactMedium:
            mediumImpactGenerator.prepare()
        case .success, .error:
            notificationGenerator.prepare()
        }
    }
    #endif

    private func playTone(for cue: FeedbackCue) {
        #if canImport(AVFoundation)
        let data: Data
        if let cached = cachedWAVs[cue] {
            data = cached
        } else if let generated = ToneSynthesizer.wavData(for: cue) {
            cachedWAVs[cue] = generated
            data = generated
        } else {
            return
        }

        #if os(iOS) || os(tvOS)
        // Ambient mixes with music/podcasts and follows the hardware silent switch.
        // Never touch AVAudioSession while a voice session owns playAndRecord.
        if !isVoiceActive {
            let session = AVAudioSession.sharedInstance()
            if session.category != .ambient {
                try? session.setCategory(.ambient, mode: .default)
            }
        }
        #endif

        activePlayers.removeAll { !$0.isPlaying }
        guard let player = try? AVAudioPlayer(data: data) else { return }
        player.prepareToPlay()
        if player.play() {
            activePlayers.append(player)
        }
        #endif
    }

    private func playHaptic(_ kind: FeedbackHapticKind) {
        #if os(iOS)
        guard FeedbackCapabilities.supportsHaptics else { return }
        prepareHaptic(kind)
        switch kind {
        case .selection:
            selectionGenerator.selectionChanged()
        case .impactSoft:
            softImpactGenerator.impactOccurred()
        case .impactLight:
            lightImpactGenerator.impactOccurred()
        case .impactMedium:
            mediumImpactGenerator.impactOccurred()
        case .success:
            notificationGenerator.notificationOccurred(.success)
        case .error:
            notificationGenerator.notificationOccurred(.error)
        }
        #endif
    }
}
