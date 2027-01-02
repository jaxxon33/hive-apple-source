#if HIVE2 && os(iOS)
import SwiftUI

/// Runs a `VoiceConversation` on the iPhone: carries out its effects (speak, listen, call
/// the server) and feeds the results back as events. All the rules live in the
/// conversation; this class only does the work and holds the audio session while the
/// conversation is active. The CarPlay voice scene drives the same conversation with
/// `delivery: .saveDraft`, so a reply dictated in the car is saved on the phone, not sent.
@MainActor
final class VoiceSession: ObservableObject {
    /// Large-text status: what is happening now.
    @Published private(set) var status = "Ready"
    /// The line just spoken, shown large for the Talk screen.
    @Published private(set) var line = ""
    /// What the recognizer heard last.
    @Published private(set) var heard = ""
    /// Which speech engine is in use, never claiming on-device unless that was checked.
    @Published private(set) var engine = ""
    @Published private(set) var isActive = false
    /// What is happening now, for screens that show a state rather than words (CarPlay).
    @Published private(set) var activity: VoiceActivity = .idle

    /// Called for "open", with the thread's root id.
    var onOpen: ((String) -> Void)?

    private let delivery: VoiceDelivery
    private var conversation: VoiceConversation
    private let audio = VoiceAudioSession()
    private let speaker = VoiceSpeaker()
    private let listener = VoiceListener()
    private var setup: VoiceSpeechSetup?
    private weak var store: HiveStore?
    private var pipeline: Task<Void, Never>?
    private var stopRequested = false
    /// Bumped by every start and stop so a start that is still waiting can tell it was overtaken.
    private var generation = 0

    private enum Flow { case next, handoff, stop }

    init(delivery: VoiceDelivery = .send) {
        self.delivery = delivery
        conversation = VoiceConversation(delivery: delivery)
    }

    // MARK: Start and stop

    func start(store: HiveStore) async {
        guard !isActive else { return }
        self.store = store
        isActive = true
        stopRequested = false
        generation += 1
        let mine = generation
        conversation = VoiceConversation(delivery: delivery)
        status = "Getting ready"
        activity = .starting
        line = ""
        heard = ""

        let setup = await VoiceSpeechSetup.detect(requestAccess: true)
        guard mine == generation, !stopRequested else { return }
        self.setup = setup
        engine = setup.plan.label
        guard setup.plan.isUsable else { return abandon(setup.plan.label) }

        // Read the server now: never speak a list that is already stale. The pairing check
        // must come after this read: the CarPlay scene starts with a new store that has not
        // read the server yet, so its scope is still nil.
        status = "Reading your list"
        await store.refresh()
        guard mine == generation, !stopRequested else { return }
        guard store.scope != nil else { return abandon("Pair this device in Settings first.") }
        guard store.error == nil, let payload = store.payload else {
            return abandon("Couldn't reach Hive. Not reading an old list.")
        }
        do {
            try audio.begin { [weak self] in self?.interrupted() }
        } catch {
            return abandon("Couldn't start the audio session.")
        }
        dispatch(.start(VoiceReport.items(from: payload.threads)))
    }

    /// The Stop button, closing the screen, or the app leaving the foreground.
    func stop() {
        if !isActive { return }
        stopRequested = true
        generation += 1
        guard audio.isActive else { return abandon("Stopped", activity: .finished(.cancelled)) }
        speaker.stop()
        dispatch(.stop)
    }

    /// The Next button: skip to the next item. Ignored unless a command is awaited, so it can
    /// never answer a dictation or a confirm.
    func next() {
        guard isActive, audio.isActive else { return }
        speaker.stop()
        dispatch(.next)
    }

    private func interrupted() {
        guard isActive else { return }
        speaker.stop()
        dispatch(.interrupted)
    }

    private func abandon(_ message: String, activity: VoiceActivity = .failed) {
        audio.end()
        isActive = false
        status = message
        self.activity = activity
    }

    // MARK: Events and effects

    private func dispatch(_ event: VoiceEvent) {
        if conversation.isFinished {
            // A reply that was already out when the conversation ended: say so on screen.
            if case .sendResult(_, let outcome) = event {
                switch outcome {
                case .sent: store?.notice = "Voice reply sent"
                case .uncertain: store?.notice = "A voice reply may not have sent. Check the thread."
                case .failed(let reason): store?.notice = "Voice reply not sent: \(reason)"
                }
            }
            return
        }
        let effects = conversation.handle(event)
        if !effects.isEmpty { run(effects) }
    }

    /// One pipeline at a time, in order, so speech is never cut off by its own `end`.
    private func run(_ effects: [VoiceEffect]) {
        let previous = pipeline
        previous?.cancel()
        // Stop and interruption only end things. Release the audio session now rather
        // than queueing behind a send that is still waiting on the server.
        if effects.allSatisfy(\.isEnd) {
            pipeline = nil
            speaker.stop()
            finish(effects.compactMap(\.endReason).last ?? .cancelled)
            return
        }
        pipeline = Task { [weak self] in
            await previous?.value
            for effect in effects {
                guard let self, !Task.isCancelled else { return }
                switch await self.perform(effect) {
                case .next: continue
                case .handoff, .stop: return
                }
            }
        }
    }

    private func perform(_ effect: VoiceEffect) async -> Flow {
        switch effect {
        case .speak(let text, let listen):
            line = text
            status = "Speaking"
            activity = .speaking
            await speaker.speak(text)
            guard !Task.isCancelled else { return .stop }
            guard let listen else { return .next }
            guard let setup else { return .stop }
            status = Self.listening(listen.mode)
            activity = .listening(listen.mode)
            FeedbackEngine.shared.play(.voiceStart)
            let result = await listener.listen(
                mode: listen.mode,
                setup: setup,
                contextualStrings: VoiceListenPolicy.contextualStrings(for: listen.mode)
            )
            FeedbackEngine.shared.play(.voiceStop)
            guard !Task.isCancelled else { return .stop }
            switch result {
            case .heard(let text):
                heard = text
                dispatch(.heard(text, turn: listen.turn))
            case .silence:
                dispatch(.silence(turn: listen.turn))
            case .failed(let message):
                // A recognizer that can't run is treated as silence: cancel, send nothing.
                line = message
                dispatch(.silence(turn: listen.turn))
            }
            return .handoff

        case .resolveRecipient(let item):
            status = "Finding who to reply to"
            activity = .working
            let client = VoiceServices.client()
            let found = await Task { await VoiceServices.recipient(for: item, client: client) }.value
            dispatch(.recipient(found, rootId: item.rootId))
            return .handoff

        case .send(let request):
            status = "Sending"
            activity = .working
            let client = VoiceServices.client()
            // Unstructured: cancelling this pipeline (an interruption) must not abort a post
            // that is already under way and leave its result unknown.
            let outcome = await Task { await VoiceServices.send(request, client: client) }.value
            if outcome == .sent { Task { await store?.refresh() } }
            dispatch(.sendResult(draftId: request.draftId, outcome))
            return .handoff

        case .saveDraft(let request):
            status = "Saving draft"
            activity = .working
            let base = store?.baseURLString ?? HiveStore.defaultBaseURL
            let saved = ComposerDraftStore.saveVoiceReply(baseURL: base, channelId: request.channelId, rootId: request.rootId,
                                                          recipient: request.recipient.id, text: request.text)
            dispatch(.draftResult(draftId: request.draftId, saved: saved))
            return .handoff

        case .perform(let request):
            activity = .working
            switch request.action {
            case .settle: status = "Settling"
            case .snooze: status = "Snoozing"
            }
            let client = VoiceServices.client()
            let (outcome, message) = await Task { await VoiceServices.triage(request, client: client) }.value
            if outcome == .confirmed { await store?.refresh() }
            dispatch(.actionResult(requestId: request.requestId, outcome, message: message))
            return .handoff

        case .refresh:
            status = "Refreshing"
            activity = .working
            await store?.refresh()
            var fresh: [VoiceItem]?
            if let store, store.error == nil, let payload = store.payload { fresh = VoiceReport.items(from: payload.threads) }
            dispatch(.refreshed(fresh))
            return .handoff

        case .open(let rootId):
            onOpen?(rootId)
            return .next

        case .end(let reason):
            finish(reason)
            return .stop
        }
    }

    private func finish(_ reason: VoiceEndReason) {
        speaker.stop()
        audio.end()
        isActive = false
        status = "Done"
        activity = .finished(reason)
    }

    private static func listening(_ mode: VoiceListenMode) -> String {
        switch mode {
        case .command, .snoozeChoice: return "Listening"
        case .dictation: return "Say your reply"
        case .confirm: return "Say send to send"
        }
    }
}

private extension VoiceEffect {
    var isEnd: Bool {
        if case .end = self { return true }
        return false
    }

    var endReason: VoiceEndReason? {
        if case .end(let reason) = self { return reason }
        return nil
    }
}
#endif
