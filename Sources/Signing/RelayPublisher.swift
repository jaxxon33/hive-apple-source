#if HIVE2
import Foundation
import P256K
#if !os(tvOS)
import ImageIO
import UniformTypeIdentifiers
#endif

struct ChatConfig: Decodable, Sendable {
    let ownerPubkey: String
    let nip98EventsUrl: String
    let relayUrl: String
    let mediaHost: String
    var ownerAliases: [String]? = nil
    /// The "Core team" New Project offers as one pick (hive-api `HIVE_CORE_AGENTS`).
    var coreAgents: [String]? = nil
    var postingAliases: [String] { Array(Set((ownerAliases ?? []).filter(NostrIdentity.validPubkey))).sorted() }
}

struct ChannelMember: Decodable, Identifiable {
    let pubkey: String
    let role: String
    let label: String?
    var id: String { pubkey }
    var title: String { label ?? String(pubkey.prefix(12)) }
}

struct MembersResponse: Decodable { let members: [ChannelMember] }
struct AgentDirectory: Decodable {
    struct Agent: Decodable, Identifiable {
        let pubkey: String
        let displayName: String?
        let name: String?
        let archived: Bool?
        var restartable: Bool? = nil
        var unit: String? = nil
        var id: String { pubkey }
        var title: String { displayName ?? name ?? String(pubkey.prefix(12)) }
    }
    let agents: [Agent]
    var availableAgents: [Agent] {
        var seen = Set<String>()
        return agents.compactMap {
            let pubkey = $0.pubkey.lowercased()
            guard $0.archived != true, NostrIdentity.validPubkey(pubkey),
                  seen.insert(pubkey).inserted else { return nil }
            return Agent(pubkey: pubkey, displayName: $0.displayName, name: $0.name, archived: $0.archived, restartable: $0.restartable, unit: $0.unit)
        }
    }
    /// The directory only lists the server's own agent files, so agents an
    /// owner creates in Hive (hosted agents) are added here for New Project.
    /// Directory entries win on duplicates; invalid keys are dropped.
    static func merged(_ directory: [Agent], hosted: [(pubkey: String, name: String)]) -> [Agent] {
        var seen = Set(directory.map { $0.pubkey.lowercased() })
        let extra = hosted.compactMap { item -> Agent? in
            let pubkey = item.pubkey.lowercased()
            guard NostrIdentity.validPubkey(pubkey), seen.insert(pubkey).inserted else { return nil }
            return Agent(pubkey: pubkey, displayName: item.name, name: nil, archived: nil)
        }
        return directory + extra
    }
}

/// New projects contain selected agents and owner-approved TV posting aliases.
/// An approved TV keeps its ordinary member role even if selections overlap.
enum ProjectMembership {
    static func tags(channelId: String, pubkey: String, postingAliases: [String]) -> [[String]] {
        [["h", channelId], ["p", pubkey], ["role", postingAliases.contains(pubkey) ? "member" : "bot"]]
    }
}

enum NostrIdentity {
    static func validPubkey(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
}

enum PendingSendRecovery {
    /// Keep a margin inside the relay's ±900-second acceptance window.
    static func resolve(_ previous: SignedNostrEvent, now: Date = Date(),
                        lookup: (SignedNostrEvent) async throws -> Bool,
                        refresh: (SignedNostrEvent) async throws -> SignedNostrEvent) async throws -> SignedNostrEvent? {
        guard abs(now.timeIntervalSince1970 - Double(previous.created_at)) >= 600 else { return previous }
        // An unavailable or malformed lookup throws: absence must be confirmed.
        if try await lookup(previous) { return nil }
        return try await refresh(previous)
    }
}

struct SettlementReceipt: Decodable {
    let revision: Int
    let refused: [String]?
    func verify(rootId: String) throws {
        guard refused?.contains(rootId) != true else {
            throw PublishFailure.refused("The thread or suggestion changed. Review the current suggestion.")
        }
    }
}

enum PublishFailure: LocalizedError {
    case badAddress, refused(String), unexpectedResponse, duplicateProject
    var errorDescription: String? {
        switch self {
        case .badAddress: return "The relay address is invalid."
        case .refused(let message): return message
        case .unexpectedResponse: return "The relay did not confirm this message. Your draft is saved."
        case .duplicateProject: return "This project already exists."
        }
    }
}

/// Device pairing tokens are never attached to relay publishing requests.
struct RelayPublisher {
    let config: ChatConfig
    var session: URLSession = HiveTransport.session

    static func queryRequest(event: SignedNostrEvent, key: P256K.Schnorr.PrivateKey,
                             endpoint: String) throws -> URLRequest {
        guard let eventsURL = URL(string: endpoint), eventsURL.lastPathComponent == "events",
              NostrIdentity.validPubkey(event.id) else { throw PublishFailure.badAddress }
        let url = eventsURL.deletingLastPathComponent().appendingPathComponent("query")
        let body = try JSONSerialization.data(withJSONObject: [
            ["ids": [event.id], "authors": [event.pubkey], "kinds": [event.kind], "limit": 1]
        ], options: [.sortedKeys])
        return try authenticatedRequest(key: key, endpoint: url.absoluteString, method: "POST", body: body)
    }

    func contains(_ event: SignedNostrEvent, request: URLRequest) async throws -> Bool {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw PublishFailure.refused("Couldn't confirm the previous send (HTTP \(status)). Your draft is saved.")
        }
        let events = try JSONDecoder().decode([SignedNostrEvent].self, from: data)
        guard events.count <= 1, events.allSatisfy({ $0 == event }) else {
            throw PublishFailure.unexpectedResponse
        }
        return !events.isEmpty
    }

    static func request(event: SignedNostrEvent, key: P256K.Schnorr.PrivateKey,
                        endpoint: String, now: Date = Date()) throws -> URLRequest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = try encoder.encode(event)
        return try authenticatedRequest(key: key, endpoint: endpoint, method: "POST", body: body, now: now)
    }

    static func authenticatedRequest(key: P256K.Schnorr.PrivateKey, endpoint: String,
                                     method: String, body: Data?, now: Date = Date()) throws -> URLRequest {
        guard let url = URL(string: endpoint), url.host != nil,
              ["https", "http"].contains(url.scheme ?? "") else { throw PublishFailure.badAddress }
        var tags = [["u", endpoint], ["method", method], ["challenge", UUID().uuidString]]
        if let body {
            tags.append(["payload", SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()])
        }
        // The replay guard keys on the auth event ID. Fresh random tags make two
        // retries within the same second distinct, while the message ID stays fixed.
        let auth = try SignedNostrEvent.sign(key: key, kind: 27235,
            tags: tags, content: "", at: now)
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpShouldHandleCookies = false
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Nostr \(try JSONEncoder().encode(auth).base64EncodedString())",
                         forHTTPHeaderField: "Authorization")
        return request
    }

    func publish(_ event: SignedNostrEvent, key: P256K.Schnorr.PrivateKey) async throws {
        guard event.pubkey == config.ownerPubkey else { throw SigningError.wrongIdentity }
        let request = try Self.request(event: event, key: key, endpoint: config.nip98EventsUrl)
        try await submit(request, event: event)
    }

    static func alreadyRemoved(message: String?, pubkey: String) -> Bool {
        guard var message else { return false }
        message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        // Known relay error wrappers, preserving an exact target match.
        while message.hasPrefix("invalid:") || message.hasPrefix("error:") {
            message = String(message.dropFirst(message.firstIndex(of: ":")!.utf16Offset(in: message) + 1))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return message == "member not found: " + pubkey
    }

    func submit(_ request: URLRequest, event: SignedNostrEvent) async throws {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        try Self.interpretReceipt(status: status, data: data, event: event)
    }

    static func interpretReceipt(status: Int, data: Data, event: SignedNostrEvent) throws {
        guard (200..<300).contains(status) else {
            let error = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw PublishFailure.refused(error ?? "Relay request failed (HTTP \(status)). Your draft is saved.")
        }
        struct Receipt: Decodable {
            let accepted: Bool
            let event_id: String
            let message: String?
        }
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.event_id == event.id else { throw PublishFailure.unexpectedResponse }
        if receipt.accepted { return }
        // Relay admin commands are not stored. After a lost revoke receipt,
        // an exact absent-member refusal confirms the desired final state.
        // The receipt ID must already match; no other refusal completes a send.
        if event.kind == 9031, event.content.isEmpty,
           event.tags.count == 1, event.tags[0].count == 2, event.tags[0][0] == "p",
           NostrIdentity.validPubkey(event.tags[0][1]),
           Self.alreadyRemoved(message: receipt.message, pubkey: event.tags[0][1]) { return }
        if event.kind == 9007, receipt.message == "duplicate: channel already exists" {
            throw PublishFailure.duplicateProject
        }
        // The relay already has this exact event (matching id): it is delivered.
        if event.kind != 9007, receipt.message?.hasPrefix("duplicate:") == true { return }
        throw PublishFailure.refused(receipt.message ?? "The relay refused this event. Your draft is saved.")
    }
}

struct MessageAttachment: Codable, Identifiable, Equatable, Sendable {
    let name: String
    let url: String
    let sha256: String
    let size: Int
    let type: String
    var id: String { url }
    var tag: [String] { ["imeta", "url \(url)", "m \(type)", "x \(sha256)", "size \(size)"] }
    var markdown: String {
        let safe = name.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }
            .map { "[]()\\!*_`".contains($0) ? " " : String($0) }.joined()
        return "\(type.hasPrefix("image/") ? "!" : "")[\(safe)](\(url))"
    }
    static func content(_ text: String, attachments: [Self]) -> String {
        ([text] + attachments.map(\.markdown)).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
    }
}

/// A file the user has chosen but not uploaded. Bytes stay on disk until Send.
struct StagedAttachment: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let size: Int
    let type: String

    /// Room the eventual markdown link can take, so Send can refuse an over-long draft first.
    var sendBudget: Int {
        let url = "https://media.example/media/" + String(repeating: "a", count: 64) + ".bin"
        return MessageAttachment(name: name, url: url, sha256: String(repeating: "b", count: 64), size: size, type: type).markdown.utf16.count
    }
}

enum StagedAttachmentStore {
    static func stage(draftKey: String, name: String, bytes: Data, type: String, root: URL? = nil) throws -> StagedAttachment {
        guard !bytes.isEmpty, bytes.count <= 50 * 1024 * 1024 else {
            throw PublishFailure.refused("Choose a nonempty file up to 50 MB.")
        }
        let id = UUID().uuidString
        let dir = directory(draftKey: draftKey, root: root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try bytes.write(to: dir.appendingPathComponent(id), options: .atomic)
        return StagedAttachment(id: id, name: String(name.prefix(200)), size: bytes.count, type: type)
    }

    static func bytes(draftKey: String, id: String, root: URL? = nil) throws -> Data {
        let data = try Data(contentsOf: file(draftKey: draftKey, id: id, root: root))
        guard !data.isEmpty, data.count <= 50 * 1024 * 1024 else {
            throw PublishFailure.refused("That attachment is no longer on this device. Choose it again.")
        }
        return data
    }

    static func exists(draftKey: String, id: String, root: URL? = nil) -> Bool {
        FileManager.default.fileExists(atPath: file(draftKey: draftKey, id: id, root: root).path)
    }

    static func remove(draftKey: String, id: String, root: URL? = nil) {
        try? FileManager.default.removeItem(at: file(draftKey: draftKey, id: id, root: root))
    }

    static func removeAll(draftKey: String, root: URL? = nil) {
        try? FileManager.default.removeItem(at: directory(draftKey: draftKey, root: root))
    }

    #if !os(tvOS)
    /// A small preview of a staged image, read from disk without decoding the full picture.
    static func thumbnail(draftKey: String, id: String, maxPixelSize: Int = 240, root: URL? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file(draftKey: draftKey, id: id, root: root) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary)
    }
    #endif

    static func mediaType(for bytes: Data) -> String {
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xD8 { return "image/jpeg" }
        if bytes.count >= 4, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return "image/png" }
        if bytes.count >= 4, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 { return "image/gif" }
        return "application/octet-stream"
    }

    private static func file(draftKey: String, id: String, root: URL?) -> URL {
        directory(draftKey: draftKey, root: root).appendingPathComponent(id)
    }

    private static func directory(draftKey: String, root: URL?) -> URL {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("hive-staged", isDirectory: true)
        let digest = SHA256.hash(data: Data(draftKey.utf8)).map { String(format: "%02x", $0) }.joined()
        return base.appendingPathComponent(digest, isDirectory: true)
    }
}

#if !os(tvOS)
private final class UploadRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

enum AttachmentUpload {
    static let maxBytes = 50 * 1024 * 1024
    /// The relay refuses images above 25 megapixels.
    static let maxUploadPixels = 25_000_000.0

    static func preparePhoto(_ original: Data, preservePNG: Bool = false) throws -> Data {
        guard original.count <= maxBytes,
              let source = CGImageSourceCreateWithData(original as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, Double(width) * Double(height) <= 64_000_000 else {
            throw PublishFailure.refused("Choose a photo up to 50 MB and smaller than 64 megapixels.")
        }
        let scale = min(1, (maxUploadPixels / (Double(width) * Double(height))).squareRoot())
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int((Double(max(width, height)) * scale).rounded(.down)))]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let image = sRGBPixels(thumbnail, alpha: preservePNG) else {
            throw PublishFailure.refused("This photo couldn't be prepared.")
        }
        let result = NSMutableData()
        let type = preservePNG ? "public.png" : "public.jpeg"
        guard let destination = CGImageDestinationCreateWithData(result, type as CFString, 1, nil) else {
            throw PublishFailure.refused("This photo couldn't be prepared.")
        }
        // Only pixels and normalized orientation enter the new image; no source metadata is copied.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw PublishFailure.refused("This photo couldn't be prepared.")
        }
        // ImageIO still writes Exif, Photoshop and colour-profile blocks, which the relay refuses (HTTP 422).
        guard let clean = preservePNG ? stripPNGMetadata(result as Data) : stripJPEGMetadata(result as Data) else {
            throw PublishFailure.refused("This photo couldn't be prepared.")
        }
        guard clean.count <= maxBytes else { throw PublishFailure.refused("The prepared photo exceeds 50 MB.") }
        return clean
    }

    /// Redraws into plain sRGB so the image looks right without an embedded colour profile.
    private static func sRGBPixels(_ image: CGImage, alpha: Bool) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// Keeps only the segments needed to decode: drops every APPn and comment segment and anything after EOI.
    static func stripJPEGMetadata(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var out: [UInt8] = [0xFF, 0xD8]
        var i = 2
        while i + 4 <= bytes.count {
            guard bytes[i] == 0xFF else { return nil }
            let marker = bytes[i + 1]
            if marker == 0xFF { i += 1; continue }
            let length = Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            guard length >= 2, i + 2 + length <= bytes.count else { return nil }
            if marker == 0xDA {
                // Entropy-coded data can't contain an unstuffed FF D9, so the last one ends the image.
                guard let end = (i..<(bytes.count - 1)).last(where: { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xD9 }) else { return nil }
                out += bytes[i...(end + 1)]
                return Data(out)
            }
            if !((0xE0...0xEF).contains(marker) || marker == 0xFE) { out += bytes[i..<(i + 2 + length)] }
            i += 2 + length
        }
        return nil
    }

    /// Keeps critical chunks plus the rendering chunks the relay accepts; drops iCCP, cICP, eXIf, pHYs, text and private chunks.
    static func stripPNGMetadata(_ data: Data) -> Data? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let bytes = [UInt8](data)
        guard bytes.starts(with: signature) else { return nil }
        let allowed: Set<String> = ["cHRM", "gAMA", "sBIT", "sRGB", "bKGD", "hIST", "tRNS", "sPLT"]
        var out = signature
        var i = signature.count
        while i + 12 <= bytes.count {
            let length = bytes[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) }
            guard i + 12 + length <= bytes.count, let kind = String(bytes: bytes[(i + 4)..<(i + 8)], encoding: .ascii) else { return nil }
            let critical = bytes[i + 4] & 0x20 == 0
            if critical || allowed.contains(kind) { out += bytes[i..<(i + 12 + length)] }
            i += 12 + length
            if kind == "IEND" { return Data(out) }
        }
        return nil
    }

    static func prepareFile(_ bytes: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return bytes }
        // ImageIO also opens PDFs (com.adobe.pdf). Only real images go through
        // the photo step; documents are uploaded as they are.
        guard UTType(type)?.conforms(to: .image) == true else { return bytes }
        if type == "com.compuserve.gif" { return bytes } // Preserve animation.
        return try preparePhoto(bytes, preservePNG: type == "public.png")
    }


    static func request(bytes: Data, config: ChatConfig, key: P256K.Schnorr.PrivateKey) throws -> URLRequest {
        guard var parts = URLComponents(string: config.relayUrl) else { throw PublishFailure.badAddress }
        if parts.scheme == "wss" { parts.scheme = "https" }
        if parts.scheme == "ws" { parts.scheme = "http" }
        guard let relay = parts.url, let host = relay.host,
              ["https", "http"].contains(relay.scheme ?? ""), relay.user == nil, relay.password == nil,
              relay.query == nil, relay.fragment == nil else { throw PublishFailure.badAddress }
        let endpoint = relay.appendingPathComponent("upload")
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let authority = relay.port.map { "\(host):\($0)" } ?? host
        let auth = try SignedNostrEvent.sign(key: key, kind: 24242, tags: [["t", "upload"], ["x", hash],
            ["expiration", String(Int(Date().timeIntervalSince1970) + 600)], ["server", authority]], content: "Upload file")
        let encoded = try JSONEncoder().encode(auth).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var request = URLRequest(url: endpoint, timeoutInterval: 120)
        request.httpMethod = "PUT"; request.httpShouldHandleCookies = false
        request.setValue("Nostr \(encoded)", forHTTPHeaderField: "Authorization")
        request.setValue(hash, forHTTPHeaderField: "X-SHA-256")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = bytes
        return request
    }

    static func upload(name: String, bytes: Data, config: ChatConfig, signer: AuthorizedSigner) async throws -> MessageAttachment {
        guard !bytes.isEmpty, bytes.count <= maxBytes else { throw PublishFailure.refused("Choose a nonempty file up to 50 MB.") }
        let request = try await signer.uploadRequest(bytes: bytes, config: config)
        // Leave the signer loaded. Send uploads every file and then signs the
        // message on this same approval, and releases the key itself.
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let session = URLSession(configuration: .ephemeral, delegate: UploadRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw PublishFailure.refused("Upload refused (HTTP \(status)). Your draft is saved.") }
        struct Descriptor: Decodable { let url: String; let sha256: String; let size: Int; let type: String }
        let descriptor = try JSONDecoder().decode(Descriptor.self, from: data)
        guard descriptor.sha256 == hash, descriptor.size == bytes.count, !descriptor.type.isEmpty,
              let url = URL(string: descriptor.url), url.scheme == "https", url.host == config.mediaHost,
              url.path.hasPrefix("/media/\(hash)."), url.query == nil, url.fragment == nil, url.user == nil, url.password == nil else {
            throw PublishFailure.refused("The relay returned an unexpected file descriptor.")
        }
        return MessageAttachment(name: String(name.prefix(200)), url: descriptor.url, sha256: hash, size: bytes.count, type: descriptor.type)
    }
}
#endif

#endif
