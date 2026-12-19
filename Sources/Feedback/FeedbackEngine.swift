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
    #endif

    private init() {}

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

    func previewSound() {
        guard !isVoiceActive else { return }
        playTone(for: .settled)
    }

    func previewHaptic() {
        guard FeedbackCapabilities.supportsHaptics else { return }
        playHaptic(.selection)
    }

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
