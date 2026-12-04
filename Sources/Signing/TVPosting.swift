#if HIVE2
import Foundation

enum TVPostingError: LocalizedError {
    case notEnabled, notApproved, notMember
    var errorDescription: String? {
        switch self {
        case .notEnabled: return "Enable posting from this TV in Settings, then approve it on your phone."
        case .notApproved: return "Approve this TV’s posting key in Hive 2 Settings on your phone."
        case .notMember: return "This TV has no posting access to this project. Finish project access on your phone."
        }
    }
}

enum TVPostingPermission {
    static let label = "Apple TV"

    static func identity(pubkey: String, config: ChatConfig, members: [ChannelMember]) throws -> String {
        guard NostrIdentity.validPubkey(pubkey), pubkey != config.ownerPubkey,
              config.postingAliases.contains(pubkey) else { throw TVPostingError.notApproved }
        guard members.contains(where: { $0.pubkey == pubkey && $0.role == "member" }) else {
            throw TVPostingError.notMember
        }
        return pubkey
    }
}

#if os(tvOS)
import Security
import P256K

/// A separate TV identity, never the owner's private key and never synchronised.
enum TVPostingKeychain {
    private static let service = HiveCredentialScope.service("au.net.x.hive2.tv-posting")
    private static let publicKeyPreference = "hive2.tv.posting.pubkey"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "nostr-private-key"]
    }
    static var pubkey: String? {
        guard let value = UserDefaults.standard.string(forKey: publicKeyPreference),
              NostrIdentity.validPubkey(value) else { return nil }
        return value
    }
    private static func publicKey(_ key: P256K.Schnorr.PrivateKey) -> String {
        key.xonly.bytes.map { String(format: "%02x", $0) }.joined()
    }
    static func enable() throws -> String {
        // Recover an existing key before creating one; never rotate implicitly.
        if let existing = try storedKey() {
            let value = publicKey(existing)
            UserDefaults.standard.set(value, forKey: publicKeyPreference)
            return value
        }
        var data = Data(count: 32)
        defer { data.resetBytes(in: 0..<data.count) }
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw SigningError.keychain(status) }
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: data)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = false
        let saved = SecItemAdd(add as CFDictionary, nil)
        if saved == errSecDuplicateItem, let existing = try storedKey() {
            let value = publicKey(existing); UserDefaults.standard.set(value, forKey: publicKeyPreference)
            return value
        }
        guard saved == errSecSuccess else { throw SigningError.keychain(saved) }
        let value = publicKey(key)
        UserDefaults.standard.set(value, forKey: publicKeyPreference)
        return value
    }
    private static func storedKey() throws -> P256K.Schnorr.PrivateKey? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, var data = result as? Data else { throw SigningError.keychain(status) }
        result = nil
        defer { data.resetBytes(in: 0..<data.count) }
        return try P256K.Schnorr.PrivateKey(dataRepresentation: data)
    }
    static func load(pubkey: String) throws -> P256K.Schnorr.PrivateKey {
        guard let key = try storedKey() else { throw SigningError.missingKey }
        guard publicKey(key) == pubkey else { throw SigningError.wrongIdentity }
        return key
    }
}

enum TVPostingProfile {
    /// Persist the signed profile so an uncertain receipt retries the same event.
    static func publish(signer: AuthorizedSigner, pubkey: String, config: ChatConfig) async throws {
        guard config.postingAliases.contains(pubkey) else { throw TVPostingError.notApproved }
        let storageKey = "hive2.tv.profile.\(config.nip98EventsUrl).\(pubkey)"
        if UserDefaults.standard.bool(forKey: storageKey + ".accepted") { return }
        let event: SignedNostrEvent
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(SignedNostrEvent.self, from: data) {
            guard saved.pubkey == pubkey, saved.kind == 0 else { throw SigningError.invalidEvent }
            let publisher = RelayPublisher(config: config)
            let resolved = try await PendingSendRecovery.resolve(saved, lookup: { previous in
                let request = try await signer.queryRequest(event: previous, endpoint: config.nip98EventsUrl)
                return try await publisher.contains(previous, request: request)
            }, refresh: { previous in
                try await signer.sign(kind: 0, tags: [], content: previous.content)
            })
            if let resolved { event = resolved }
            else { UserDefaults.standard.set(true, forKey: storageKey + ".accepted"); return }
        } else {
            let name = TVPostingPermission.label
            let profile = try JSONEncoder().encode(["name": name, "display_name": name])
            event = try await signer.sign(kind: 0, tags: [], content: String(decoding: profile, as: UTF8.self))
        }
        UserDefaults.standard.set(try JSONEncoder().encode(event), forKey: storageKey)
        let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
        try await RelayPublisher(config: config).submit(request, event: event)
        UserDefaults.standard.set(true, forKey: storageKey + ".accepted")
    }
}
#endif
#endif
