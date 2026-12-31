import Foundation
import Security
#if !os(tvOS)
import LocalAuthentication
#endif

/// A connection is an origin, never a URL containing a secret, query or path.
enum ServerAddress {
    static func normalize(_ input: String) throws -> String {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return "" }
        guard var parts = URLComponents(string: input), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { throw AddressError.invalid }
        let scheme = parts.scheme?.lowercased()
        var allowed = scheme == "https"
        #if targetEnvironment(simulator) || HIVE_UI_TEST
        allowed = allowed || (scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
        #endif
        guard allowed else { throw AddressError.httpsRequired }
        parts.scheme = scheme; parts.host = host.lowercased(); parts.path = ""
        if parts.port == 443 && scheme == "https" { parts.port = nil }
        guard let value = parts.string, parts.url != nil else { throw AddressError.invalid }
        return value
    }
    enum AddressError: LocalizedError {
        case invalid, httpsRequired
        var errorDescription: String? {
            switch self {
            case .invalid: return "Enter only the server address, such as https://hive.example.com, without a path, credentials or query."
            case .httpsRequired: return "Use an HTTPS address with a trusted certificate."
            }
        }
    }
}

/// Legacy credentials are usable only on the address selected before this
/// upgrade. New credentials always have an explicit server account.
enum ServerBinding {
    static let legacyKey = "hive2.credentials.legacyOrigin"
    static let legacyServerOrigin = ""

    static func migrationOrigin(
        saved: String?, hasLegacy: Bool, legacyOrigin: String = legacyServerOrigin
    ) -> String {
        (try? ServerAddress.normalize(saved ?? (hasLegacy ? legacyOrigin : ""))) ?? ""
    }
    static func legacyItemExists() -> Bool {
        #if HIVE2
        for (service, account) in [("au.net.x.hive2.device", "device-token"), ("au.net.x.hive2.owner-signing", "nostr-private-key")] {
            var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: HiveCredentialScope.service(service), kSecAttrAccount as String: account,
                kSecReturnAttributes as String: true]
            #if !os(tvOS)
            let context = LAContext(); context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            #endif
            #if os(macOS)
            query[kSecUseDataProtectionKeychain as String] = true
            #endif
            let result = SecItemCopyMatching(query as CFDictionary, nil)
            if result == errSecSuccess || result == errSecInteractionNotAllowed { return true }
        }
        #endif
        return false
    }
    static func prepareLegacy(defaults: UserDefaults = .standard) {
        let saved = defaults.string(forKey: "baseURL")
        let exists = defaults === UserDefaults.standard && legacyItemExists()
        if defaults.object(forKey: legacyKey) == nil || (saved == nil && exists && defaults.string(forKey: legacyKey) == "") {
            let origin = migrationOrigin(saved: saved, hasLegacy: exists)
            // A later shipping build can still supply the implicit origin.
            if saved == nil && exists && origin.isEmpty { return }
            defaults.set(origin, forKey: legacyKey)
            if saved == nil && exists { defaults.set(origin, forKey: "baseURL") }
        }
        if defaults === UserDefaults.standard, let origin = defaults.string(forKey: legacyKey) {
            try? writeShared("legacy-origin", origin)
        }
    }
    private static func sharedQuery(_ account: String) -> [String: Any] {
        #if HIVE2
        let service = HiveCredentialScope.service("au.net.x.hive2.share")
        #else
        let service = "au.net.x.hive.share"
        #endif
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account]
        if let group = Bundle.main.object(forInfoDictionaryKey: "HiveSharedKeychainGroup") as? String { query[kSecAttrAccessGroup as String] = group }
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
    static func readShared<T: Decodable>(_ account: String, as type: T.Type) throws -> T? {
        var query = sharedQuery(account)
        query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw ServerTrust.Failure.storage(result) }
        return try JSONDecoder().decode(type, from: data)
    }
    static func writeShared<T: Encodable>(_ account: String, _ value: T) throws {
        let bytes = try JSONEncoder().encode(value)
        let query = sharedQuery(account)
        var add = query; add[kSecValueData as String] = bytes
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
            guard updated == errSecSuccess else { throw ServerTrust.Failure.storage(updated) }
        } else if status != errSecSuccess { throw ServerTrust.Failure.storage(status) }
    }
    static var selected: URL? {
        guard let saved = UserDefaults.standard.string(forKey: "baseURL"),
              let origin = try? ServerAddress.normalize(saved), !origin.isEmpty else { return nil }
        return URL(string: origin)
    }
    static func account(_ name: String, server: URL?) -> String {
        guard let server, let origin = try? ServerAddress.normalize(server.absoluteString), !origin.isEmpty else {
            return name + "|unconfigured"
        }
        return name + "|" + origin
    }
    static func permitsLegacy(_ server: URL?) -> Bool {
        guard let server, let origin = try? ServerAddress.normalize(server.absoluteString), !origin.isEmpty else { return false }
        return (UserDefaults.standard.string(forKey: legacyKey) ?? (try? readShared("legacy-origin", as: String.self))) == origin
    }
}

/// Authenticated requests never follow a redirect, including a same-origin
/// redirect that would change the URL covered by a NIP-98 signature.
final class NoHiveRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
enum HiveTransport {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: NoHiveRedirects(), delegateQueue: nil)
    }()
}

struct ServerSetupStatus: Codable {
    struct Version: Codable { let version: String; let commit: String }
    struct Capabilities: Codable {
        struct Hosted: Codable { let available: Bool; let capabilities: [String]?; let providerKinds: [String]? }
        let bootstrap: [String]
        let hosted: Hosted
    }
    let claimed: Bool
    let ownerSource: String?
    let installPubkey: String?
    let owner: String?
    let release: String?
    let version: Version
    let capabilities: Capabilities
}

enum ServerTrust {
    private static let cache = ServerTrustCache()
    static func invalidateCache() { cache.invalidate() }
    static func observe(_ response: URLResponse) {
        guard let code = (response as? HTTPURLResponse)?.statusCode else { return }
        if code == 401 || code == 403 { invalidateCache() }
    }

    struct Pin: Codable, Equatable, Sendable { let installation: String?; let owner: String? }
    enum Failure: LocalizedError {
        case unavailable(Int), identityChanged, malformed, storage(OSStatus)
        var errorDescription: String? {
            switch self {
            case .unavailable(let code): return "Could not verify this server (HTTP \(code)). Check its address and self-hosting version."
            case .identityChanged: return "This address reports a different installation or owner. Saved credentials have not been sent. Restore the expected server before reconnecting."
            case .storage(let status): return "Could not read or save server trust (Keychain \(status))."
            case .malformed: return "The server returned an invalid setup identity."
            }
        }
    }
    static func key(_ server: URL) -> String { "hive2.server.pin." + server.absoluteString }
    static func pin(_ server: URL) throws -> Pin? {
        try ServerBinding.readShared(key(server), as: Pin.self)
    }
    static func fetch(_ server: URL) async throws -> ServerSetupStatus {
        do { return try await requestStatus(server) }
        catch { invalidateCache(); throw error }
    }
    private static func requestStatus(_ server: URL) async throws -> ServerSetupStatus {
        var request = URLRequest(url: server.appendingPathComponent("api/setup/status"))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10; request.httpShouldHandleCookies = false
        let (data, response) = try await HiveTransport.session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.unavailable(code) }
        let status = try JSONDecoder().decode(ServerSetupStatus.self, from: data)
        try validate(status)
        return status
    }
    static func validate(_ status: ServerSetupStatus) throws {
        func valid(_ key: String) -> Bool { key.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
        guard (status.installPubkey.map(valid) == true || (status.ownerSource == "config" && status.installPubkey == nil && status.claimed)), status.capabilities.bootstrap.contains("setup-status-v1"), !status.claimed || status.owner.map(valid) == true else { throw Failure.malformed }
    }
    static func compare(_ pin: Pin, _ status: ServerSetupStatus) throws {
        guard pin.installation == status.installPubkey, pin.owner == status.owner else {
            invalidateCache()
            throw Failure.identityChanged
        }
    }
    static func remember(_ server: URL, status: ServerSetupStatus, claimingOwner: String? = nil) throws {
        invalidateCache()
        if let previous = try pin(server) {
            if previous.owner == nil, status.owner == claimingOwner, claimingOwner != nil {
                guard previous.installation == status.installPubkey else { throw Failure.identityChanged }
            } else { try compare(previous, status) }
        }
        try ServerBinding.writeShared(key(server), Pin(installation: status.installPubkey, owner: status.owner))
    }
    static func verify(_ server: URL) async throws {
        guard let pin = try pin(server) else { return } // Existing private installations retain their explicitly bound connection.
        let key = ServerTrustCache.Key(origin: try ServerAddress.normalize(server.absoluteString),
                                       installation: pin.installation, owner: pin.owner)
        try await cache.verify(key) { try compare(pin, await fetch(server)) }
        guard try self.pin(server) == pin else { invalidateCache(); throw Failure.identityChanged }
        try Task.checkCancellation()
    }
}

// Invalidation must take effect synchronously, even from non-async sign-out
// and foreground callbacks. Older in-flight checks cannot restore a stale hit.
actor ServerTrustCache {
    struct Key: Hashable, Sendable {
        let origin: String
        let installation: String?
        let owner: String?
    }
    private final class Generation: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 0
        var current: UInt64 { lock.withLock { value } }
        func advance() { lock.withLock { value &+= 1 } }
    }
    private let generation = Generation()
    private let ttl: Duration
    private var verified: (Key, UInt64, ContinuousClock.Instant)?
    private var flights: [Key: (UInt64, Task<Void, Error>)] = [:]

    init(ttl: Duration = .seconds(60)) { self.ttl = ttl }
    nonisolated func invalidate() { generation.advance() }

    func verify(_ key: Key, fetch: @escaping @Sendable () async throws -> Void) async throws {
        let version = generation.current
        if let (saved, revision, expiry) = verified, saved == key, revision == version,
           ContinuousClock.now < expiry { return }
        if let (revision, task) = flights[key], revision == version {
            try await task.value
            guard generation.current == version else { throw CancellationError() }
            return
        }
        let task = Task { try await fetch() }
        flights[key] = (version, task)
        defer { if flights[key]?.0 == version { flights[key] = nil } }
        do {
            try await task.value
            guard generation.current == version else { throw CancellationError() }
            verified = (key, version, ContinuousClock.now.advanced(by: ttl))
        } catch {
            if generation.current == version { verified = nil }
            throw error
        }
    }
}
