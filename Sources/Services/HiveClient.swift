import Foundation
import Security

/// macOS keeps two keychains. Hive 2 uses the data-protection keychain, which
/// is the iOS-style store and the one that honours SecAccessControl.
enum KeychainStore {
    static func scoped(_ query: [String: Any]) -> [String: Any] {
        var query = query
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}

/// The device token from pairing. Only its hash is kept on the server.
enum DeviceToken {
    private static let service = AppIdentity.tokenService
    private static func tokenAccount(server: URL?, legacy: Bool) -> String {
        #if HIVE2
        return legacy ? "device-token" : ServerBinding.account("device-token", server: server)
        #else
        return "device-token"
        #endif
    }
    private static func query(server: URL?, legacy: Bool = false) -> [String: Any] {
        KeychainStore.scoped([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: tokenAccount(server: server, legacy: legacy),
        ])
    }
    private static func read(server: URL?) -> (OSStatus, Data?) {
        var item: CFTypeRef?
        func fetch(_ legacy: Bool) -> OSStatus {
            var q = query(server: server, legacy: legacy)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            return SecItemCopyMatching(q as CFDictionary, &item)
        }
        var status = fetch(false)
        if status == errSecItemNotFound && ServerBinding.permitsLegacy(server) { status = fetch(true) }
        return (status, item as? Data)
    }
    static func load(for server: URL? = ServerBinding.selected) -> String? {
        let (status, bytes) = read(server: server)
        guard status == errSecSuccess, let bytes else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
    static func readStatus() -> OSStatus { read(server: ServerBinding.selected).0 }
    static func save(_ token: String, for server: URL? = ServerBinding.selected) throws {
        #if HIVE2
        ScreenshotThumbnailCache.clear()
        #endif
        guard server != nil else { throw ServerAddress.AddressError.invalid }
        var q = query(server: server)
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updated = SecItemUpdate(query(server: server) as CFDictionary,
                [kSecValueData as String: Data(token.utf8)] as CFDictionary)
            guard updated == errSecSuccess else { throw APIError(status: Int(updated), message: "Could not save this device's pairing.") }
        } else if status != errSecSuccess { throw APIError(status: Int(status), message: "Could not save this device's pairing.") }
    }
    static func clearChecked(for server: URL) throws {
        for legacy in [false, true] where !legacy || ServerBinding.permitsLegacy(server) {
            let status = SecItemDelete(query(server: server, legacy: legacy) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError(status: Int(status), message: "Could not clear this device's saved access.") }
        }
        #if HIVE2
        ScreenshotThumbnailCache.clear()
        #endif
    }
    static func clear(for server: URL? = ServerBinding.selected) {
        ServerTrust.invalidateCache()
        #if HIVE2
        ScreenshotThumbnailCache.clear()
        #endif
        SecItemDelete(query(server: server) as CFDictionary)
        if ServerBinding.permitsLegacy(server) { SecItemDelete(query(server: server, legacy: true) as CFDictionary) }
    }
}

struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

struct PairingStart: Decodable {
    let userCode: String
    let deviceCode: String
    let expiresAt: String
}

struct PairingPoll: Decodable {
    let status: String
    let token: String?
    let scope: String?
    let label: String?
}

struct DeviceStatus: Decodable {
    let paired: Bool
    /// This device's id in the owner's list; older servers leave it out.
    let id: String?
    let scope: String?
    let label: String?
}

/// buzz-ui over the tailnet. Mirrors the web hive's calls.
struct HiveClient {
    let baseURL: URL

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) throws -> URLRequest {
        guard let origin = try? ServerAddress.normalize(baseURL.absoluteString), !origin.isEmpty,
              let url = URL(string: path, relativeTo: baseURL), url.host == baseURL.host, url.port == baseURL.port, url.scheme == baseURL.scheme else { throw APIError(status: 0, message: "Bad URL") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        if let token = DeviceToken.load(for: baseURL) {
            request.setValue("Device \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // CSRF guard on every buzz-ui triage write.
            request.setValue("1", forHTTPHeaderField: "x-buzz-triage")
        }
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest, as: T.Type) async throws -> T {
        #if HIVE2
        try await ServerTrust.verify(baseURL)
        #endif
        let (data, response) = try await HiveTransport.session.data(for: request)
        ServerTrust.observe(response)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError(status: status, message: message ?? "HTTP \(status)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    #if HIVE2
    struct TelemetryConfig: Decodable {
        let mediaHost: String
        let usageConfigured: Bool?
    }

    func telemetryConfig() async throws -> TelemetryConfig {
        try await send(request("/api/chat/config"), as: TelemetryConfig.self)
    }

    func image(rootId: String, url: URL, thumbnail: Bool) async throws -> Data {
        var parts = URLComponents()
        parts.path = "/api/triage/media"
        parts.queryItems = [URLQueryItem(name: "root", value: rootId), URLQueryItem(name: "url", value: url.absoluteString)]
        if thumbnail { parts.queryItems?.append(URLQueryItem(name: "thumb", value: "1")) }
        guard let path = parts.string else { throw APIError(status: 0, message: "Bad image URL") }
        var req = try request(path)
        req.httpShouldHandleCookies = false
        req.cachePolicy = thumbnail ? .useProtocolCachePolicy : .reloadIgnoringLocalCacheData
        try await ServerTrust.verify(baseURL)
        let session = thumbnail ? ScreenshotThumbnailCache.session : URLSession(configuration: .ephemeral, delegate: NoMediaRedirects(), delegateQueue: nil)
        defer { if !thumbnail { session.finishTasksAndInvalidate() } }
        let (bytes, response) = try await session.data(for: req)
        ServerTrust.observe(response)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw APIError(status: status, message: "Screenshot unavailable") }
        guard response.mimeType?.lowercased().hasPrefix("image/") == true, bytes.count <= 32 * 1024 * 1024 else {
            throw APIError(status: 0, message: "Invalid screenshot response")
        }
        return bytes
    }

    private func drivePath(_ path: String, rootId: String, url: URL) throws -> String {
        var parts = URLComponents()
        parts.path = path
        parts.queryItems = [URLQueryItem(name: "root", value: rootId), URLQueryItem(name: "url", value: url.absoluteString)]
        guard let string = parts.string else { throw APIError(status: 0, message: "Bad video URL") }
        return string
    }

    func driveVideo(rootId: String, url: URL) async throws -> DriveVideo {
        try await send(request(drivePath("/api/triage/drive", rootId: rootId, url: url)), as: DriveVideo.self)
    }

    /// A URL on this server that plays the video without further credentials.
    func driveStream(rootId: String, url: URL) async throws -> URL {
        let path = try await driveVideo(rootId: rootId, url: url).stream
        guard path.hasPrefix("/api/triage/drive/stream/"), let stream = try request(path).url?.absoluteURL else {
            throw APIError(status: 0, message: "Bad video stream")
        }
        return stream
    }

    func drivePoster(rootId: String, url: URL) async throws -> Data {
        try await ServerTrust.verify(baseURL)
        let req = try request(drivePath("/api/triage/drive/poster", rootId: rootId, url: url))
        let (bytes, response) = try await HiveTransport.session.data(for: req)
        ServerTrust.observe(response)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), response.mimeType?.hasPrefix("image/") == true else {
            throw APIError(status: status, message: "No preview")
        }
        return bytes
    }
    #endif

    func usage() async throws -> UsagePayload {
        try await send(request("/api/usage"), as: UsagePayload.self)
    }

    func agentTiles() async throws -> AgentTilesPayload {
        try await send(request("/api/agent-tiles"), as: AgentTilesPayload.self)
    }

    #if HIVE2
    func changes(cursor: String) async throws -> ChangeSnapshot {
        var req = try request("/api/changes?cursor=" + cursor)
        req.timeoutInterval = 30
        return try await send(req, as: ChangeSnapshot.self)
    }

    func workingActivity() async throws -> WorkingActivity {
        var req = try request("/api/working-agents")
        req.timeoutInterval = 3
        return try await send(req, as: WorkingActivity.self)
    }

    func jobs() async throws -> JobsSnapshot {
        try await send(request("/api/jobs"), as: JobsSnapshot.self)
    }

    /// The owner's routines, or nil when the server predates `/api/routines`.
    func routines() async throws -> [Routine]? {
        do { return try await send(request("/api/routines"), as: RoutinesResponse.self).routines }
        catch let error as APIError where error.status == 404 { return nil }
    }

    /// One routine id looked up exactly, or nil when the server predates the lookup.
    func routineLookup(_ id: String) async throws -> RoutineLookup? {
        guard UUID(uuidString: id) != nil, id == id.lowercased() else { throw PublishFailure.unexpectedResponse }
        do { return try await send(request("/api/routines/\(id)"), as: RoutineLookup.self) }
        catch let error as APIError where error.status == 404 { return nil }
    }

    /// Explicit tool reads can use owner signing when this device is not paired.
    /// Background reaction refreshes call this only when a pairing token exists.
    func toolRead<T: Decodable>(_ path: String, as type: T.Type, signer: AuthorizedSigner? = nil, ownerFallback: Bool = true) async throws -> T {
        if DeviceToken.load(for: baseURL) != nil { return try await send(request(path), as: type) }
        #if !os(tvOS)
        guard ownerFallback else { throw APIError(status: 401, message: "Pair this device or tap Refresh reactions to sign in.") }
        guard let origin = try? ServerAddress.normalize(baseURL.absoluteString), !origin.isEmpty,
              let url = URL(string: path, relativeTo: baseURL), url.host == baseURL.host, url.port == baseURL.port, url.scheme == baseURL.scheme else { throw PublishFailure.badAddress }
        let ownSigner: AuthorizedSigner
        if let signer { ownSigner = signer }
        else { ownSigner = AuthorizedSigner(owner: try await chatConfig().ownerPubkey, reason: "Read Hive context", server: baseURL) }
        do {
            let req = try await ownSigner.ownerRequest(endpoint: url.absoluteString, method: "GET", body: nil)
            if signer == nil { await ownSigner.release() }
            return try await send(req, as: type)
        } catch { if signer == nil { await ownSigner.release() }; throw error }
        #else
        return try await send(request(path), as: type)
        #endif
    }

    func chatConfig() async throws -> ChatConfig {
        try await send(request("/api/chat/config"), as: ChatConfig.self)
    }

    func members(_ channelId: String) async throws -> [ChannelMember] {
        try await send(request("/api/channels/\(channelId)/members"), as: MembersResponse.self).members.filter { NostrIdentity.validPubkey($0.pubkey) }
    }

    func registerPush(_ registration: PushRegistration) async throws {
        _ = try await send(request("/api/push/register", method: "POST", body: registration.body), as: Ignored.self)
    }

    func unregisterPush(token: String) async throws {
        _ = try await send(request("/api/push/unregister", method: "POST", body: PushRegistration.unregisterBody(token: token)), as: Ignored.self)
    }

    func agents() async throws -> [AgentDirectory.Agent] {
        try await send(request("/api/agents"), as: AgentDirectory.self).availableAgents
    }
    #endif

    func gx10Activity() async throws -> Gx10Activity {
        try await send(request("/api/gx10/system"), as: Gx10Activity.self)
    }

    func triage() async throws -> TriagePayload {
        try await send(request("/api/triage?view=compact"), as: TriagePayload.self)
    }

    func thread(_ rootId: String, focus: String? = nil) async throws -> ThreadRead {
        var path = "/api/triage/thread?root=\(rootId)"
        if let focus, !focus.isEmpty {
            path += "&focus=\(focus)"
        }
        return try await send(request(path), as: ThreadRead.self)
    }

    func search(query: String, rootId: String?) async throws -> [SearchHit] {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        var path = "/api/search?q=\(encoded)"
        if let rootId {
            path += "&root=\(rootId)"
        }
        return try await send(request(path), as: SearchResults.self).items
    }

    func deviceStatus() async throws -> DeviceStatus {
        try await send(request("/api/auth/device"), as: DeviceStatus.self)
    }

    func startPairing(label: String) async throws -> PairingStart {
        try await send(request("/api/auth/device", method: "POST", body: ["action": "start", "label": label]), as: PairingStart.self)
    }

    func pollPairing(deviceCode: String) async throws -> PairingPoll {
        try await send(request("/api/auth/device", method: "POST", body: ["action": "poll", "deviceCode": deviceCode]), as: PairingPoll.self)
    }

    /// Settle through the newest event the TV has seen (a bookmark, like the web hive).
    func settle(_ thread: TriageThread, through event: ThreadEvent? = nil) async throws {
        let item: [String: Any] = ["rootId": thread.rootId, "upTo": event?.id ?? thread.lastId, "upToAt": event?.createdAt ?? thread.lastAt]
        _ = try await send(request("/api/triage", method: "POST", body: ["action": "settle", "items": [item]]), as: Ignored.self)
    }

    /// Settle from a notification button, where only ids are at hand.
    func settle(rootId: String, upTo: String, upToAt: String) async throws {
        let item: [String: Any] = ["rootId": rootId, "upTo": upTo, "upToAt": upToAt]
        _ = try await send(request("/api/triage", method: "POST", body: ["action": "settle", "items": [item]]), as: Ignored.self)
    }

    func snooze(rootId: String, preset: SnoozePreset) async throws {
        _ = try await send(request("/api/triage", method: "POST", body: ["action": "snooze", "rootIds": [rootId], "preset": preset.rawValue]), as: Ignored.self)
    }

    func snooze(_ thread: TriageThread, preset: SnoozePreset) async throws {
        _ = try await send(request("/api/triage", method: "POST", body: ["action": "snooze", "rootIds": [thread.rootId], "preset": preset.rawValue]), as: Ignored.self)
    }

    /// Snooze until a user-picked time ("Set time…").
    func snooze(_ thread: TriageThread, until: Date) async throws {
        let iso = ISO8601DateFormatter().string(from: until)
        _ = try await send(request("/api/triage", method: "POST", body: ["action": "snooze", "rootIds": [thread.rootId], "until": iso]), as: Ignored.self)
    }


    private struct UndoReply: Decodable { let refused: [String]? }

    /// Reverse the latest settle or snooze of a thread. False when the server
    /// refused (too late, or the thread changed since).
    func undo(rootId: String) async throws -> Bool {
        let reply = try await send(request("/api/triage", method: "POST", body: ["action": "undo", "rootIds": [rootId]]), as: UndoReply.self)
        return !(reply.refused ?? []).contains(rootId)
    }

    func wake(_ thread: TriageThread) async throws {
        try await wake(rootId: thread.rootId)
    }

    func wake(rootId: String) async throws {
        _ = try await send(request("/api/triage", method: "POST", body: ["action": "wake", "rootIds": [rootId]]), as: Ignored.self)
    }

    #if HIVE2
    private func exchange(_ request: URLRequest) async throws -> (Int, [String: String], Data) {
        try await ServerTrust.verify(baseURL)
        let (data, response) = try await HiveTransport.session.data(for: request)
        ServerTrust.observe(response)
        let http = response as? HTTPURLResponse
        var headers: [String: String] = [:]
        http?.allHeaderFields.forEach { key, value in
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        return (http?.statusCode ?? 0, headers, data)
    }

    func desktopPoll() async -> Desktop.Poll {
        do {
            let (status, _, data) = try await exchange(request("/api/desktop"))
            return Desktop.interpretStatus(http: status, data: data)
        } catch {
            return .unchanged
        }
    }

    func desktopFrame() async -> Desktop.FrameFetch {
        do {
            let (status, headers, data) = try await exchange(request("/api/desktop/frame"))
            return Desktop.interpretFrame(status: status, headers: headers, body: data)
        } catch {
            return .failed
        }
    }

    /// One Stop. The device token and the triage header travel with it; a non-2xx
    /// answer is returned, not thrown, so the screen can say what happened.
    func desktopStop() async throws -> Desktop.ActionReply {
        let (status, _, data) = try await exchange(request("/api/desktop/stop", method: "POST", body: [:]))
        return Desktop.parseAction(http: status, data: data)
    }

    /// Nil when the server could not be read, so the last list stays.
    func displays() async -> (access: DisplayAccess, list: DisplayList)? {
        guard let (status, _, data) = try? await exchange(request("/api/displays")) else { return nil }
        return Displays.interpret(status: status, data: data)
    }

    /// `show`, `stop` or `off`, with the device token.
    func displayAct(_ id: String, action: String, body: [String: String] = [:]) async throws {
        _ = try await send(request("/api/displays/\(Self.displayID(id))/\(action)", method: "POST", body: body), as: Ignored.self)
    }

    static func displayID(_ id: String) throws -> String {
        guard id.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { throw APIError(status: 0, message: "Unknown display.") }
        return id
    }
    #endif
}

/// For responses we only need to succeed.
struct Ignored: Decodable {}

#if HIVE2
private enum ScreenshotThumbnailCache {
    // Memory only; drop cached private bytes whenever pairing credentials change.
    static let cache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 0, diskPath: nil)
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = cache
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: NoMediaRedirects(), delegateQueue: nil)
    }()
    static func clear() { cache.removeAllCachedResponses() }
}

private final class NoMediaRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
#endif
