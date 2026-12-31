#if HIVE2
import Foundation
#if !os(tvOS)
import LocalAuthentication
#endif
#if os(macOS)
import AppKit
#endif
import Security
import P256K

/// Signed Mac UI fixtures have a separate bundle/container and keychain group.
/// A compile-time service namespace adds protection against a misconfigured group.
enum HiveCredentialScope {
    static func service(_ base: String, uiTest: Bool) -> String {
        uiTest ? base + ".uitest" : base
    }
    static func service(_ base: String) -> String {
        #if HIVE_UI_TEST
        return service(base, uiTest: true)
        #else
        return service(base, uiTest: false)
        #endif
    }
    #if os(macOS)
    /// The first keychain group this process is actually signed with.
    /// (Info.plist cannot carry it: Xcode drops custom INFOPLIST_KEY_ settings.)
    static func signedKeychainGroup() -> String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String]
        else { return nil }
        return groups.first
    }
    #endif
    static func isolatedMacHost(bundleID: String?, group: String?) -> Bool {
        bundleID == "au.net.x.hive2mac.uitesthost" &&
            group?.hasSuffix(".au.net.x.hive2mac.uitesthost") == true
    }
}

enum SigningError: LocalizedError {
    case invalidKey, wrongIdentity, missingKey, keychain(OSStatus), invalidEvent

    var errorDescription: String? {
        switch self {
        case .invalidKey: return "Enter a valid nsec private key."
        case .wrongIdentity: return "This key belongs to a different identity."
        case .missingKey: return "Connect your signing identity in Settings."
        case .keychain(let status):
            if status == errSecUserCanceled { return "Signing cancelled. Your draft is saved." }
            return "Keychain access failed (\(status)). Your draft is saved."
        case .invalidEvent: return "The signed event could not be verified."
        }
    }
}

struct SignedNostrEvent: Codable, Equatable, Sendable {
    let id: String
    let pubkey: String
    let created_at: Int
    let kind: Int
    let tags: [[String]]
    let content: String
    let sig: String

    static func sign(key: P256K.Schnorr.PrivateKey, kind: Int, tags: [[String]],
                     content: String, at date: Date = Date()) throws -> Self {
        let pubkey = hex(key.xonly.bytes)
        let time = Int(date.timeIntervalSince1970)
        let canonical = try JSONSerialization.data(withJSONObject: [0, pubkey, time, kind, tags, content],
                                                    options: [.withoutEscapingSlashes])
        let hash = SHA256.hash(data: canonical)
        let signature = try key.signature(for: hash)
        guard key.xonly.isValidSignature(signature, for: hash) else { throw SigningError.invalidEvent }
        return Self(id: hex(hash), pubkey: pubkey, created_at: time, kind: kind, tags: tags,
                    content: content, sig: hex(signature.dataRepresentation))
    }

    private static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// One explicit send operation owns its key; callers receive only signed data.
actor AuthorizedSigner {
    private let owner: String
    private let reason: String
    private let server: URL?
    private var key: P256K.Schnorr.PrivateKey?
    init(owner: String, reason: String, server: URL? = ServerBinding.selected) {
        self.owner = owner; self.reason = reason; self.server = server
    }
    private func authorizedKey() throws -> P256K.Schnorr.PrivateKey {
        if let key { return key }
        #if os(tvOS)
        let loaded = try TVPostingKeychain.load(pubkey: owner)
        #else
        let loaded = try SigningKeychain.load(owner: owner, reason: reason, server: server)
        #endif
        key = loaded
        return loaded
    }
    func sign(kind: Int, tags: [[String]], content: String, at date: Date = Date()) throws -> SignedNostrEvent {
        #if os(tvOS)
        guard kind == 9 || kind == 0 || kind == 7 else { throw SigningError.wrongIdentity }
        #endif
        return try SignedNostrEvent.sign(key: authorizedKey(), kind: kind, tags: tags, content: content, at: date)
    }
    func request(event: SignedNostrEvent, endpoint: String) throws -> URLRequest {
        guard event.pubkey == owner else { throw SigningError.wrongIdentity }
        return try RelayPublisher.request(event: event, key: authorizedKey(), endpoint: endpoint)
    }
    #if !os(tvOS)
    func uploadRequest(bytes: Data, config: ChatConfig) throws -> URLRequest {
        return try AttachmentUpload.request(bytes: bytes, config: config, key: authorizedKey())
    }
    #endif
    #if !os(tvOS)
    func agentAuthorization(pubkey: String) throws -> String {
        try AgentAuthorization.tag(key: authorizedKey(), owner: owner, agent: pubkey)
    }
    #endif
    func checkIdentity() throws { _ = try authorizedKey() }
    func release() { key = nil }
    func queryRequest(event: SignedNostrEvent, endpoint: String) throws -> URLRequest {
        guard event.pubkey == owner else { throw SigningError.wrongIdentity }
        return try RelayPublisher.queryRequest(event: event, key: authorizedKey(), endpoint: endpoint)
    }
    func ownerRequest(endpoint: String, method: String, body: Data?) throws -> URLRequest {
        #if os(tvOS)
        throw SigningError.wrongIdentity
        #else
        return try RelayPublisher.authenticatedRequest(key: authorizedKey(), endpoint: endpoint,
                                               method: method, body: body)
        #endif
    }
}

/// NIP-19 recovery encoding; decoding and scalar validation remain in Nsec.
enum RecoveryKey {
    static func encode(_ data: Data) -> String {
        let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        var accumulator = 0, bits = 0, values: [Int] = []
        for byte in data {
            accumulator = ((accumulator << 8) | Int(byte)) & 0xffff
            bits += 8
            while bits >= 5 { bits -= 5; values.append((accumulator >> bits) & 31) }
        }
        if bits > 0 { values.append((accumulator << (5 - bits)) & 31) }
        let hrp = Array("nsec".utf8)
        let expanded = hrp.map { Int($0 >> 5) } + [0] + hrp.map { Int($0 & 31) } + values + Array(repeating: 0, count: 6)
        var checksum: UInt32 = 1
        let generators: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        for value in expanded {
            let top = checksum >> 25
            checksum = ((checksum & 0x1ffffff) << 5) ^ UInt32(value)
            for index in 0..<5 where ((top >> index) & 1) != 0 { checksum ^= generators[index] }
        }
        checksum ^= 1
        let suffix = (0..<6).map { Int((checksum >> (5 * (5 - $0))) & 31) }
        return "nsec1" + String((values + suffix).map { alphabet[$0] })
    }
}

enum AgentAuthorization {
    static func tag(key: P256K.Schnorr.PrivateKey, owner: String, agent: String) throws -> String {
        guard NostrIdentity.validPubkey(agent), key.xonly.bytes.map({ String(format: "%02x", $0) }).joined() == owner else { throw SigningError.invalidEvent }
        let digest = SHA256.hash(data: Data("nostr:agent-auth:\(agent):".utf8))
        let signature = try key.signature(for: digest)
        let hex = signature.dataRepresentation.map { String(format: "%02x", $0) }.joined()
        return String(decoding: try JSONSerialization.data(withJSONObject: ["auth", owner, "", hex]), as: UTF8.self)
    }
}

/// Only accepts NIP-19's checksummed, 32-byte nsec format.
enum Nsec {
    static func decode(_ input: String) throws -> Data {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text == text.lowercased() || text == text.uppercased() else { throw SigningError.invalidKey }
        let encoded = Array(text.lowercased().utf8)
        guard encoded.count == 63, Array(encoded.prefix(5)) == Array("nsec1".utf8) else {
            throw SigningError.invalidKey
        }
        let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8)
        let values = try encoded.dropFirst(5).map { character -> UInt8 in
            guard let index = alphabet.firstIndex(of: character) else { throw SigningError.invalidKey }
            return UInt8(index)
        }
        let hrp = Array("nsec".utf8)
        let expanded = hrp.map { $0 >> 5 } + [0] + hrp.map { $0 & 31 } + values
        var checksum: UInt32 = 1
        let generators: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        for value in expanded {
            let top = checksum >> 25
            checksum = ((checksum & 0x1ffffff) << 5) ^ UInt32(value)
            for i in 0..<5 where ((top >> i) & 1) != 0 { checksum ^= generators[i] }
        }
        guard checksum == 1 else { throw SigningError.invalidKey }
        var accumulator = 0, bits = 0
        var output = Data()
        for value in values.dropLast(6) {
            accumulator = ((accumulator << 5) | Int(value)) & 0xfff
            bits += 5
            while bits >= 8 {
                bits -= 8
                output.append(UInt8((accumulator >> bits) & 255))
            }
        }
        guard output.count == 32, bits < 5, accumulator & ((1 << bits) - 1) == 0 else {
            throw SigningError.invalidKey
        }
        return output
    }
}

/// The private scalar is retrieved only for an explicit, user-approved action.
#if !os(tvOS)
enum SigningKeychain {
    private static let service = HiveCredentialScope.service("au.net.x.hive2.owner-signing")
    private static let account = "nostr-private-key"

    private static func query(server: URL?, legacy: Bool = false) -> [String: Any] {
        // On macOS, SecAccessControl items must live in the data-protection keychain.
        var base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: legacy ? account : ServerBinding.account(account, server: server)]
        #if os(macOS)
        base[kSecUseDataProtectionKeychain as String] = true
        #endif
        return base
    }

    static func store(nsec: String, owner: String, server: URL? = ServerBinding.selected) throws {
        guard server != nil else { throw SigningError.missingKey }
        var data = try Nsec.decode(nsec)
        defer { data.resetBytes(in: 0..<data.count) }
        let signer: P256K.Schnorr.PrivateKey
        do { signer = try P256K.Schnorr.PrivateKey(dataRepresentation: data) }
        catch { throw SigningError.invalidKey }
        guard signer.xonly.bytes.map({ String(format: "%02x", $0) }).joined() == owner else {
            throw SigningError.wrongIdentity
        }
        var error: Unmanaged<CFError>?
        guard let control = SecAccessControlCreateWithFlags(nil,
                    kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &error) else {
            throw SigningError.keychain(errSecAuthFailed)
        }
        #if os(macOS)
        MacSigningApproval.shared.end()
        #endif
        var item = query(server: server)
        item[kSecValueData as String] = data
        item[kSecAttrAccessControl as String] = control
        item[kSecAttrSynchronizable as String] = false
        // Avoid deleting an existing working key before a replacement is saved.
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updated = SecItemUpdate(query(server: server) as CFDictionary,
                [kSecValueData as String: data, kSecAttrAccessControl as String: control] as CFDictionary)
            guard updated == errSecSuccess else { throw SigningError.keychain(updated) }
        } else if status != errSecSuccess { throw SigningError.keychain(status) }
    }

    static func load(owner: String, reason: String, server: URL? = ServerBinding.selected) throws -> P256K.Schnorr.PrivateKey {
        #if os(macOS)
        let context = MacSigningApproval.shared.context(reason: reason)
        #else
        let context = LAContext()
        context.localizedReason = reason
        defer { context.invalidate() }
        #endif
        var item = query(server: server)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        item[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        var status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound && ServerBinding.permitsLegacy(server) {
            item[kSecAttrAccount as String] = account
            status = SecItemCopyMatching(item as CFDictionary, &result)
        }
        if status == errSecItemNotFound { throw SigningError.missingKey }
        guard status == errSecSuccess, var data = result as? Data else { throw SigningError.keychain(status) }
        result = nil
        defer { data.resetBytes(in: 0..<data.count) }
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: data)
        guard key.xonly.bytes.map({ String(format: "%02x", $0) }).joined() == owner else {
            throw SigningError.wrongIdentity
        }
        #if os(macOS)
        MacSigningApproval.shared.approved(context)
        #endif
        return key
    }

    static func remove(server: URL? = ServerBinding.selected) throws {
        ServerTrust.invalidateCache()
        #if os(macOS)
        MacSigningApproval.shared.end()
        #endif
        let status = SecItemDelete(query(server: server) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SigningError.keychain(status) }
        if ServerBinding.permitsLegacy(server) {
            let legacyStatus = SecItemDelete(query(server: server, legacy: true) as CFDictionary)
            guard legacyStatus == errSecSuccess || legacyStatus == errSecItemNotFound else { throw SigningError.keychain(legacyStatus) }
        }
    }
}
#endif

#if os(macOS)
/// How long one Mac approval lasts: it slides with each signed action and closes
/// after `length` without one. The key itself is never cached.
struct SigningApprovalWindow: Equatable {
    static let length: TimeInterval = 15 * 60
    private(set) var lastUse: Date?

    func isOpen(at now: Date) -> Bool {
        guard let lastUse else { return false }
        let elapsed = now.timeIntervalSince(lastUse)
        return elapsed >= 0 && elapsed < Self.length
    }
    mutating func use(at now: Date) { lastUse = now }
    mutating func close() { lastUse = nil }
}

/// Mac only: keeps the LAContext from the last Touch ID / password approval so the
/// keychain can be read again without a prompt while the window is open. Locking the
/// screen, the screen saver, sleep or switching user closes it.
final class MacSigningApproval: @unchecked Sendable {
    static let shared = MacSigningApproval()
    private let lock = NSLock()
    private var current: LAContext?
    private var window = SigningApprovalWindow()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {
        let close: @Sendable (Notification) -> Void = { [weak self] _ in self?.end() }
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
            observers.append((distributed, distributed.addObserver(forName: .init(name), object: nil, queue: nil, using: close)))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: nil, using: close)))
        }
    }

    /// The approved context while the window is open, otherwise a fresh one that prompts.
    func context(reason: String, now: Date = Date()) -> LAContext {
        lock.lock(); defer { lock.unlock() }
        if let current, window.isOpen(at: now) { return current }
        current?.invalidate()
        let fresh = LAContext()
        fresh.localizedReason = reason
        current = fresh
        window.close()
        return fresh
    }

    /// Called after the keychain returned the key using `context`.
    func approved(_ context: LAContext, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard context === current else { return }
        window.use(at: now)
    }

    func end() {
        lock.lock(); defer { lock.unlock() }
        current?.invalidate()
        current = nil
        window.close()
    }
}
#endif
#endif
