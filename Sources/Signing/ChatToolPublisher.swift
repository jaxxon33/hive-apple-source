#if HIVE2
import Foundation

/// The saved event is public signed data; credentials remain in Keychain.
/// Retry keeps its ID until relay acceptance or a confirmed lookup.
@MainActor enum ChatToolPublisher {
    static func publish(baseURL: URL, config: ChatConfig, signer: AuthorizedSigner,
                        identity: String, action: String, kind: Int, tags: [[String]], content: String,
                        oneAnswer: Bool = false, beforeSubmit: (() throws -> Void)? = nil, onSigned: (() -> Void)? = nil) async throws {
        let storageKey = try ChatTools.actionKey(baseURL: baseURL, identity: identity, action: action,
            kind: kind, tags: tags, content: oneAnswer ? "" : content)
        let previous = UserDefaults.standard.data(forKey: storageKey)
            .flatMap { try? JSONDecoder().decode(SignedNostrEvent.self, from: $0) }
        if let previous {
            guard previous.pubkey == identity, previous.kind == kind, previous.tags == tags,
                  previous.content == content else { throw SigningError.invalidEvent }
        }
        let publisher = RelayPublisher(config: config)
        let event: SignedNostrEvent?
        if let previous {
            event = try await PendingSendRecovery.resolve(previous, lookup: { stored in
                let request = try await signer.queryRequest(event: stored, endpoint: config.nip98EventsUrl)
                return try await publisher.contains(stored, request: request)
            }, refresh: { stored in
                try await signer.sign(kind: stored.kind, tags: stored.tags, content: stored.content)
            })
        } else { event = try await signer.sign(kind: kind, tags: tags, content: content) }
        onSigned?()
        if let event {
            UserDefaults.standard.set(try JSONEncoder().encode(event), forKey: storageKey)
            let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
            try beforeSubmit?()
            do { try await publisher.submit(request, event: event) }
            catch PublishFailure.refused(let text) where text.hasPrefix("duplicate:") && [7, 41010, 9000, 9001].contains(kind) {
                // submit already checked the receipt's exact signed event ID.
            }
        }
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    static func pendingAnswer(baseURL: URL, identity: String, action: String, tags: [[String]]) -> String? {
        guard let key = try? ChatTools.actionKey(baseURL: baseURL, identity: identity, action: action,
            kind: 9, tags: tags, content: ""), let data = UserDefaults.standard.data(forKey: key),
            let event = try? JSONDecoder().decode(SignedNostrEvent.self, from: data),
            event.pubkey == identity, event.kind == 9, event.tags == tags else { return nil }
        return event.content
    }
}
#endif
