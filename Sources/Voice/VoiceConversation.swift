import Foundation

// The voice conversation: report → navigate → draft → confirm → send → ack.
//
// Foundation only and free of any UI, audio or network type, so the iPhone Talk
// screen, App Intents and a later CarPlay voice scene can all drive the same rules.
// It is a pure value: `handle(_:)` takes an event and returns the effects the host
// must carry out (speak, listen, call the server). Nothing here sleeps or sends.
//
// Rules (docs/plans/HIVE_VOICE_WATCH_CARPLAY.md):
// - A reply is read back verbatim with its recipient.
// - Only a clear "send" or "yes" sends. Anything unrecognised, or silence, cancels.
// - A draft is draft → pending → confirmed. Pending is never sent twice.
// - Nothing is queued or replayed. After an uncertain result the host refreshes and
//   the user is asked again from fresh state.
// - An interruption (call, Siri) ends the conversation and never sends.

enum VoiceListenMode: Equatable {
    case command, snoozeChoice, dictation, confirm
}

/// Ask the host to listen for one utterance. The `turn` comes back with the result so
/// a late transcript from an earlier prompt can never answer a later one.
struct VoiceListen: Equatable {
    let mode: VoiceListenMode
    let turn: Int
}

struct VoiceRecipient: Equatable {
    /// The recipient's pubkey, supplied by the host.
    let id: String
    let name: String
}

struct VoiceSendRequest: Equatable {
    let draftId: String
    let rootId: String
    let channelId: String
    let recipient: VoiceRecipient
    let text: String
}

struct VoiceActionRequest: Equatable {
    enum Action: Equatable {
        case settle
        case snooze(SnoozePreset)
    }
    let requestId: String
    let item: VoiceItem
    let action: Action
}

enum VoiceEndReason: Equatable {
    case finished, empty, cancelled, timedOut, interrupted, opened, unrecognised
}

enum VoiceEffect: Equatable {
    /// Speak, then (if `listen` is set) listen and report back with that turn.
    case speak(String, listen: VoiceListen?)
    /// Work out who the reply goes to (the author of the latest message).
    case resolveRecipient(VoiceItem)
    /// Sign and post the reply. The host must do this at most once per `draftId`.
    case send(VoiceSendRequest)
    /// CarPlay: keep the reply as a draft on the phone. Nothing is signed or posted.
    case saveDraft(VoiceSendRequest)
    /// Settle or snooze through the triage path with client single-flight.
    case perform(VoiceActionRequest)
    /// Reload the Needs-you list and report it with `.refreshed`.
    case refresh
    case open(rootId: String)
    /// The conversation is over: stop listening and release the audio session.
    case end(VoiceEndReason)
}

enum VoiceActionOutcome: Equatable {
    /// The server shows the effect asked for. The row may move.
    case confirmed
    /// The thread changed before the action ran. Nothing was done.
    case stale
    /// The write may or may not have landed.
    case uncertain
    case failed, busy, expired
}

enum VoiceSendOutcome: Equatable {
    /// The relay accepted the signed event.
    case sent
    /// The post may or may not have landed. Never resent.
    case uncertain
    /// Not posted. The text is a short sentence that can be spoken.
    case failed(String)
}

enum VoiceEvent: Equatable {
    case start([VoiceItem])
    case heard(String, turn: Int)
    /// Nothing was heard before the listening window closed.
    case silence(turn: Int)
    /// A call, Siri or the system took the audio session.
    case interrupted
    /// The user pressed Stop.
    case stop
    case recipient(VoiceRecipient?, rootId: String)
    case sendResult(draftId: String, VoiceSendOutcome)
    /// Whether the draft was stored (`VoiceDelivery.saveDraft`).
    case draftResult(draftId: String, saved: Bool)
    /// The Next button. Only acts while a command is awaited; a dictation or confirm ignores it.
    case next
    /// `message` is the sentence to speak ("Settled", "That thread changed. Nothing was done.").
    case actionResult(requestId: String, VoiceActionOutcome, message: String)
    /// The refreshed list, or nil when it could not be read.
    case refreshed([VoiceItem]?)
}

struct VoiceDraft: Equatable {
    enum State: Equatable { case draft, pending, confirmed }
    let id: String
    let rootId: String
    let channelId: String
    let recipient: VoiceRecipient
    let text: String
    var state: State
}

enum VoiceCommand: Equatable {
    case next, previous, repeatItem, open, reply, settle, stop
    /// nil asks which of the real presets.
    case snooze(SnoozePreset?)
}

enum VoiceGrammar {
    /// Lower-case words; punctuation separates them and apostrophes vanish ("that's" → "thats").
    static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if character == "'" || character == "\u{2019}" {
                continue
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// One command in a short utterance. Two different commands, or a long ramble, is nil.
    static func command(_ text: String) -> VoiceCommand? {
        let heard = words(text)
        guard !heard.isEmpty, heard.count <= 6 else { return nil }
        if heard == ["thats", "all"] || heard == ["that", "is", "all"] { return .stop }
        // Recognizers can hear a lone "settle" as "set".
        if heard == ["set"] || heard == ["set", "it"] { return .settle }
        var kinds: [String] = []
        for word in heard {
            let kind: String?
            switch word {
            case "next", "skip": kind = "next"
            case "previous", "back": kind = "previous"
            case "repeat", "again": kind = "repeat"
            case "open": kind = "open"
            case "reply", "respond", "answer": kind = "reply"
            case "settle", "settled": kind = "settle"
            case "snooze": kind = "snooze"
            case "stop", "cancel", "quit", "exit", "goodbye": kind = "stop"
            default: kind = nil
            }
            if let kind, !kinds.contains(kind) { kinds.append(kind) }
        }
        guard kinds.count == 1 else { return nil }
        switch kinds[0] {
        case "next": return .next
        case "previous": return .previous
        case "repeat": return .repeatItem
        case "open": return .open
        case "reply": return .reply
        case "stop": return .stop
        // These commands change a thread immediately. A stray keyword in
        // "don't settle" or "not tomorrow" must never be enough to act.
        case "settle":
            let request = withoutPlease(heard)
            guard request.first == "settle" || request.first == "settled" else { return nil }
            let target = request.dropFirst().joined(separator: " ")
            let targets = ["", "it", "this", "that", "this one", "that one", "this thread", "that thread"]
            return targets.contains(target) ? .settle : nil
        case "snooze":
            let request = withoutPlease(heard)
            guard request.first == "snooze" else { return nil }
            let choice = snoozeChoiceWords(request)
            if choice.isEmpty { return .snooze(nil) }
            guard let preset = preset(for: choice) else { return nil }
            return .snooze(preset)
        default: return nil
        }
    }

    private static func withoutPlease(_ words: [String]) -> [String] {
        var request = words
        if request.first == "please" { request.removeFirst() }
        if request.last == "please" { request.removeLast() }
        return request
    }

    /// The answer to "1 hour, tomorrow, or Monday?". Exactly one real preset, else nil.
    static func snoozePreset(_ text: String) -> SnoozePreset? {
        let heard = words(text)
        guard heard.count <= 5 else { return nil }
        return preset(for: snoozeChoiceWords(withoutPlease(heard)))
    }

    private static func snoozeChoiceWords(_ request: [String]) -> [String] {
        guard request.first == "snooze" else { return request }
        var choice = Array(request.dropFirst())
        if let target = choice.first, ["it", "this", "that"].contains(target) { choice.removeFirst() }
        return choice
    }

    private static func preset(for words: [String]) -> SnoozePreset? {
        var choice = words
        if choice.first == "for" { choice.removeFirst() }
        else if choice.first == "until" || choice.first == "till" {
            choice.removeFirst()
            guard choice == ["tomorrow"] || choice == ["monday"] else { return nil }
        }
        switch choice.joined(separator: " ") {
        case "hour", "1h", "1 hour", "one hour", "an hour": return .hour
        case "tomorrow": return .tomorrow
        case "monday": return .monday
        default: return nil
        }
    }

    private static let confirmations: Set<String> = [
        "send", "send it", "send reply", "send message", "send it now",
        "yes", "yes send", "yes send it", "yes please", "yes please send it", "yeah send it",
    ]

    /// Only these send. Matching is on the whole utterance, so "yes but change it" does not.
    static func isConfirmation(_ text: String) -> Bool {
        confirmations.contains(words(text).joined(separator: " "))
    }

    private static let saveConfirmations: Set<String> = [
        "save", "save it", "save draft", "save the draft", "save it as a draft", "save as draft", "yes save it", "yes save",
    ]

    /// CarPlay only: "send" and "yes" do not save, so a habit of saying send never means anything there.
    static func isSaveConfirmation(_ text: String) -> Bool {
        saveConfirmations.contains(words(text).joined(separator: " "))
    }

    private static let cancellations: Set<String> = ["cancel", "never mind", "nevermind", "stop", "no"]

    static func isCancel(_ text: String) -> Bool {
        cancellations.contains(words(text).joined(separator: " "))
    }
}

struct VoiceConversation {
    enum Phase: Equatable {
        case idle
        case command
        case snoozeChoice
        case resolvingRecipient(rootId: String)
        case dictating
        case confirming
        case sending(draftId: String)
        case acting(requestId: String)
        case refreshing
        case finished(VoiceEndReason)
    }

    static let commandPrompt = "Say next, reply, settle, snooze, or stop."

    private(set) var phase: Phase = .idle
    private(set) var items: [VoiceItem] = []
    private(set) var index = 0
    private(set) var draft: VoiceDraft?
    private var recipient: VoiceRecipient?
    private var turn = 0
    private var awaitingTurn: Int?
    private var misses = 0
    private let makeId: () -> String
    private let delivery: VoiceDelivery

    init(delivery: VoiceDelivery = .send, makeId: @escaping () -> String = { UUID().uuidString }) {
        self.delivery = delivery
        self.makeId = makeId
    }

    var current: VoiceItem? { items.indices.contains(index) ? items[index] : nil }

    var isFinished: Bool {
        if case .finished = phase { return true }
        return false
    }

    mutating func handle(_ event: VoiceEvent) -> [VoiceEffect] {
        if isFinished { return [] }
        switch event {
        case .start(let list):
            guard phase == .idle else { return [] }
            guard !list.isEmpty else { return finish(.empty, say: VoiceReport.nothing) }
            items = list
            index = 0
            return present(prefix: VoiceReport.overview(list))
        case .heard(let text, let heardTurn):
            guard take(heardTurn) else { return [] }
            return heard(text)
        case .silence(let silentTurn):
            guard take(silentTurn) else { return [] }
            return finish(.timedOut, say: "I didn't hear anything. Cancelled. Nothing was sent.")
        case .interrupted:
            return finish(.interrupted, say: nil)
        case .stop:
            return finish(.cancelled, say: nil)
        case .recipient(let found, let rootId):
            return resolved(found, rootId: rootId)
        case .sendResult(let draftId, let outcome):
            return sent(draftId: draftId, outcome)
        case .draftResult(let draftId, let saved):
            return drafted(draftId: draftId, saved: saved)
        case .next:
            guard phase == .command, awaitingTurn != nil, index + 1 < items.count else { return [] }
            awaitingTurn = nil
            index += 1
            return present(prefix: nil)
        case .actionResult(let requestId, let outcome, let message):
            return acted(requestId: requestId, outcome, message: message)
        case .refreshed(let fresh):
            return refreshed(fresh)
        }
    }

    // MARK: Listening turns

    private mutating func listen(_ mode: VoiceListenMode) -> VoiceListen {
        turn += 1
        awaitingTurn = turn
        return VoiceListen(mode: mode, turn: turn)
    }

    private mutating func take(_ heardTurn: Int) -> Bool {
        guard awaitingTurn == heardTurn else { return false }
        awaitingTurn = nil
        return true
    }

    private mutating func ask(_ text: String, _ mode: VoiceListenMode) -> [VoiceEffect] {
        [.speak(text, listen: listen(mode))]
    }

    private mutating func finish(_ reason: VoiceEndReason, say: String?) -> [VoiceEffect] {
        // An unconfirmed draft is dropped. A pending one is already out of our hands.
        if draft?.state == .draft { draft = nil }
        recipient = nil
        awaitingTurn = nil
        phase = .finished(reason)
        var effects: [VoiceEffect] = []
        if let say { effects.append(.speak(say, listen: nil)) }
        effects.append(.end(reason))
        return effects
    }

    private static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        return ".?!…".contains(last) ? trimmed : trimmed + "."
    }

    // MARK: Report and navigation

    private mutating func present(prefix: String?) -> [VoiceEffect] {
        guard let item = current else { return finish(.empty, say: VoiceReport.nothing) }
        phase = .command
        var parts: [String] = []
        if let prefix, !prefix.isEmpty { parts.append(prefix) }
        parts.append(VoiceReport.summary(item, position: index + 1, of: items.count))
        parts.append(Self.commandPrompt)
        return ask(parts.joined(separator: " "), .command)
    }

    private mutating func heard(_ text: String) -> [VoiceEffect] {
        switch phase {
        case .command: return command(text)
        case .snoozeChoice:
            if let preset = VoiceGrammar.snoozePreset(text) { return act(.snooze(preset)) }
            phase = .command
            return ask("Okay, not snoozing. What next?", .command)
        case .dictating: return dictated(text)
        case .confirming: return confirmed(text)
        default: return []
        }
    }

    private mutating func command(_ text: String) -> [VoiceEffect] {
        guard let command = VoiceGrammar.command(text), let item = current else { return missed() }
        misses = 0
        switch command {
        case .next:
            guard index + 1 < items.count else {
                return ask("That was the last one. " + Self.commandPrompt, .command)
            }
            index += 1
            return present(prefix: nil)
        case .previous:
            guard index > 0 else { return ask("That is the first one. " + Self.commandPrompt, .command) }
            index -= 1
            return present(prefix: nil)
        case .repeatItem:
            return present(prefix: nil)
        case .open:
            awaitingTurn = nil
            phase = .finished(.opened)
            return [.open(rootId: item.rootId), .end(.opened)]
        case .reply:
            phase = .resolvingRecipient(rootId: item.rootId)
            return [.resolveRecipient(item)]
        case .settle:
            return act(.settle)
        case .snooze(let preset):
            if let preset { return act(.snooze(preset)) }
            phase = .snoozeChoice
            return ask("Snooze for 1 hour, tomorrow, or Monday?", .snoozeChoice)
        case .stop:
            return finish(.cancelled, say: "Okay.")
        }
    }

    /// An unrecognised command is retried once; a second miss in a row ends the conversation.
    private mutating func missed() -> [VoiceEffect] {
        misses += 1
        if misses >= 2 { return finish(.unrecognised, say: "I didn't catch that. Stopping.") }
        return ask("Sorry, I didn't catch that. " + Self.commandPrompt, .command)
    }

    // MARK: Settle and Snooze

    private mutating func act(_ action: VoiceActionRequest.Action) -> [VoiceEffect] {
        guard let item = current else { return finish(.empty, say: VoiceReport.nothing) }
        let requestId = makeId()
        phase = .acting(requestId: requestId)
        return [.perform(VoiceActionRequest(requestId: requestId, item: item, action: action))]
    }

    private mutating func acted(requestId: String, _ outcome: VoiceActionOutcome, message: String) -> [VoiceEffect] {
        guard case .acting(let pending) = phase, pending == requestId, let item = current else { return [] }
        let spoken = Self.sentence(message)
        switch outcome {
        case .confirmed:
            // Rows move only on server confirmation.
            items.removeAll { $0.rootId == item.rootId }
            guard !items.isEmpty else { return finish(.finished, say: spoken + " That's everything.") }
            index = min(index, items.count - 1)
            return present(prefix: spoken)
        case .stale, .uncertain:
            // Never replay. Refresh, then ask again from what the server now says.
            phase = .refreshing
            return [.speak(spoken, listen: nil), .refresh]
        case .failed, .busy, .expired:
            phase = .command
            return ask(spoken + " What next?", .command)
        }
    }

    private mutating func refreshed(_ fresh: [VoiceItem]?) -> [VoiceEffect] {
        guard phase == .refreshing else { return [] }
        guard let fresh else { return finish(.finished, say: "I couldn't refresh the list. Stopping.") }
        let keep = current?.rootId
        items = fresh
        guard !items.isEmpty else { return finish(.empty, say: "Nothing needs you now.") }
        index = keep.flatMap { id in items.firstIndex { $0.rootId == id } } ?? 0
        misses = 0
        return present(prefix: "Here is where things stand.")
    }

    // MARK: Reply

    private mutating func resolved(_ found: VoiceRecipient?, rootId: String) -> [VoiceEffect] {
        guard case .resolvingRecipient(let wanted) = phase, wanted == rootId else { return [] }
        guard let found else {
            phase = .command
            return ask("I can't tell who to reply to. Open the thread to reply. What next?", .command)
        }
        recipient = found
        phase = .dictating
        return ask("Replying to \(found.name). Say your message.", .dictation)
    }

    private mutating func dictated(_ text: String) -> [VoiceEffect] {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if reply.isEmpty || VoiceGrammar.isCancel(reply) {
            recipient = nil
            phase = .command
            return ask("Okay, no reply. What next?", .command)
        }
        guard let item = current, let recipient else { return finish(.cancelled, say: nil) }
        draft = VoiceDraft(id: makeId(), rootId: item.rootId, channelId: item.channelId,
                           recipient: recipient, text: reply, state: .draft)
        phase = .confirming
        // Verbatim, with who it goes to.
        if delivery == .saveDraft {
            return ask("Your reply to \(recipient.name): \(reply). Say save to keep it as a draft on your phone. Anything else cancels.", .confirm)
        }
        return ask("Your reply to \(recipient.name): \(reply). Say send to send it. Anything else cancels.", .confirm)
    }

    private mutating func confirmed(_ text: String) -> [VoiceEffect] {
        guard var pending = draft, pending.state == .draft else { return finish(.cancelled, say: nil) }
        let accepted = delivery == .saveDraft ? VoiceGrammar.isSaveConfirmation(text) : VoiceGrammar.isConfirmation(text)
        guard accepted else {
            draft = nil
            recipient = nil
            phase = .command
            return ask("Cancelled. Nothing was sent. What next?", .command)
        }
        pending.state = .pending
        draft = pending
        phase = .sending(draftId: pending.id)
        let request = VoiceSendRequest(draftId: pending.id, rootId: pending.rootId, channelId: pending.channelId,
                                       recipient: pending.recipient, text: pending.text)
        return [delivery == .saveDraft ? .saveDraft(request) : .send(request)]
    }

    private mutating func drafted(draftId: String, saved: Bool) -> [VoiceEffect] {
        guard case .sending(let wanted) = phase, wanted == draftId, var pending = draft, pending.id == draftId else { return [] }
        recipient = nil
        phase = .command
        if saved {
            pending.state = .confirmed
            draft = pending
            return ask("Saved as a draft on your phone. What next?", .command)
        }
        draft = nil
        return ask("I couldn't save the draft. Open the thread on your phone to reply. What next?", .command)
    }

    private mutating func sent(draftId: String, _ outcome: VoiceSendOutcome) -> [VoiceEffect] {
        guard case .sending(let wanted) = phase, wanted == draftId, var pending = draft, pending.id == draftId else { return [] }
        recipient = nil
        switch outcome {
        case .sent:
            pending.state = .confirmed
            draft = pending
            phase = .command
            return ask("Sent to \(pending.recipient.name). What next?", .command)
        case .uncertain:
            draft = nil
            phase = .refreshing
            return [.speak("I couldn't confirm that reply was sent. I won't send it again. Check the thread.", listen: nil),
                    .refresh]
        case .failed(let reason):
            draft = nil
            phase = .command
            return ask("Not sent. " + Self.sentence(reason) + " What next?", .command)
        }
    }
}
