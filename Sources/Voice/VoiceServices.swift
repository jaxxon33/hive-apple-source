#if HIVE2 && os(iOS)
import Foundation
import Security

// The server side of the voice conversation on iPhone. Nothing here is new protocol:
// - Settle and Snooze go through WatchTriageExecutor, which reads the thread first,
//   refuses a version the user didn't hear, confirms the effect afterwards and is
//   single-flight per thread. Device token only (AfterFirstUnlockThisDeviceOnly).
// - A reply is the same signed kind-9 event ComposerView posts, signed with the owner
//   key behind its userPresence prompt. The phone must be unlocked; key protection is
//   unchanged. It is posted once; an uncertain result is reported, never retried.

struct VoiceTriageBackend: WatchTriageBackend {
    let client: HiveClient

    func triage() async throws -> TriagePayload { try await client.triage() }
    func settle(_ thread: TriageThread) async throws { try await wrap { try await client.settle(thread) } }
    func snooze(_ thread: TriageThread, preset: SnoozePreset) async throws {
        try await wrap { try await client.snooze(thread, preset: preset) }
    }

    /// A 4xx is the server refusing: the write did not happen. Anything else may have landed.
    private func wrap(_ work: () async throws -> Void) async throws {
        do { try await work() } catch let error as APIError where (400..<500).contains(error.status) {
            throw WatchBackendRejection(message: error.message)
        }
    }
}

enum VoiceServices {
    @MainActor
    static func client() -> HiveClient {
        let address = UserDefaults.standard.string(forKey: "baseURL") ?? HiveStore.defaultBaseURL
        return HiveClient(baseURL: URL(string: address) ?? URL(string: "about:blank")!)
    }

    // MARK: Settle and Snooze

    /// What to say, and how the server answered. The executor does the real work.
    static func triage(_ request: VoiceActionRequest, client: HiveClient) async -> (VoiceActionOutcome, String) {
        let wire: WatchTriageRequest
        switch request.action {
        case .settle:
            wire = WatchTriageRequest(requestId: request.requestId, rootId: request.item.rootId, action: .settle, preset: nil,
                                      lastAt: request.item.lastAt, lastId: request.item.lastId, sentAt: Date())
        case .snooze(let preset):
            wire = WatchTriageRequest(requestId: request.requestId, rootId: request.item.rootId, action: .snooze,
                                      preset: preset.rawValue, lastAt: request.item.lastAt, lastId: request.item.lastId,
                                      sentAt: Date())
        }
        let executor = WatchTriageExecutor(backend: VoiceTriageBackend(client: client), ledger: WatchBridge.shared.ledger)
        let reply = await executor.handle(wire)
        let outcome: VoiceActionOutcome
        switch reply.outcome {
        case .confirmed: outcome = .confirmed
        case .stale: outcome = .stale
        case .uncertain: outcome = .uncertain
        case .failed: outcome = .failed
        case .busy: outcome = .busy
        case .expired: outcome = .expired
        }
        var message = reply.message
        if outcome == .confirmed, case .snooze = request.action {
            message += ". " + WatchPreset.readback(serverValue: reply.snoozeUntil)
        }
        return (outcome, message)
    }

    // MARK: Reply

    /// The author of the latest message, if they are still a member of the project and
    /// are not the owner. Their name is what the read-back says.
    static func recipient(for item: VoiceItem, client: HiveClient) async -> VoiceRecipient? {
        do {
            let config = try await client.chatConfig()
            let members = try await client.members(item.channelId)
            let read = try await client.thread(item.rootId, focus: item.lastId)
            guard let event = read.events.first(where: { $0.id == item.lastId }),
                  let author = event.pubkey?.lowercased(), author != config.ownerPubkey.lowercased(),
                  let member = members.first(where: { $0.pubkey.lowercased() == author }) else { return nil }
            let name = VoiceText.clean(member.label ?? event.label)
            return VoiceRecipient(id: member.pubkey, name: name.isEmpty ? item.who : name)
        } catch {
            return nil
        }
    }

    /// Sign with the owner key and post once. The signed event is dropped afterwards:
    /// nothing is stored, queued or retried, so nothing can send later.
    static func send(_ request: VoiceSendRequest, client: HiveClient) async -> VoiceSendOutcome {
        var posting = false
        do {
            let config = try await client.chatConfig()
            let members = try await client.members(request.channelId)
            guard members.contains(where: { $0.pubkey == request.recipient.id }) else {
                return .failed("That recipient is no longer in the project")
            }
            let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Sign your Hive reply", server: client.baseURL)
            let tags = [["h", request.channelId], ["p", request.recipient.id], ["e", request.rootId, "", "reply"]]
            let event: SignedNostrEvent
            let signed: URLRequest
            do {
                // Same content ComposerView builds: the recipient's @name, then the text.
                event = try await signer.sign(kind: 9, tags: tags, content: "@\(request.recipient.name) \(request.text)")
                signed = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
            } catch {
                await signer.release()
                throw error
            }
            await signer.release()
            posting = true
            try await RelayPublisher(config: config).submit(signed, event: event)
            RecipientOrder.record([request.recipient.id])
            return .sent
        } catch {
            return classify(error, posting: posting)
        }
    }

    /// Before the post, any failure means nothing was sent. During it, only a relay
    /// answer says so; a dropped connection or an unreadable reply may have landed.
    static func classify(_ error: Error, posting: Bool) -> VoiceSendOutcome {
        if let signing = error as? SigningError {
            switch signing {
            case .keychain(let status) where status == errSecInteractionNotAllowed:
                return .failed("Unlock your phone to send")
            case .keychain(let status) where status == errSecUserCanceled || status == errSecAuthFailed:
                return .failed("Signing was cancelled")
            default:
                return .failed("Signing failed")
            }
        }
        if let failure = error as? PublishFailure {
            switch failure {
            case .refused(let message):
                // The relay already has this exact event.
                if message.lowercased().hasPrefix("duplicate:") { return .sent }
                return .failed("The relay refused it")
            case .badAddress, .duplicateProject:
                return .failed("The relay address is invalid")
            case .unexpectedResponse:
                return posting ? .uncertain : .failed("Hive didn't answer properly")
            }
        }
        return posting ? .uncertain : .failed("Couldn't reach Hive")
    }
}
#endif
