import XCTest
import P256K
#if !os(tvOS)
import ImageIO
#endif

final class SigningTests: XCTestCase {
    func testServerOriginsRejectSecretsPathsAndInsecureHosts() throws {
        XCTAssertEqual(try ServerAddress.normalize(" HTTPS://EXAMPLE.COM:443/ "), "https://example.com")
        XCTAssertEqual(try ServerAddress.normalize(""), "")
        for invalid in ["example.com", "http://public.example", "https://user:pass@host", "https://host/path", "https://host/?claim=secret", "https://host/#secret"] {
            XCTAssertThrowsError(try ServerAddress.normalize(invalid), invalid)
        }
        XCTAssertNotEqual(ServerBinding.account("token", server: URL(string: "https://a.example")),
                          ServerBinding.account("token", server: URL(string: "https://b.example")))
        XCTAssertNotEqual(ServerBinding.account("token", server: URL(string: "https://a.example:444")),
                          ServerBinding.account("token", server: URL(string: "https://a.example")))
    }

    func testDefaultMigrationDistinguishesNewInstallFromExistingCredentials() {
        XCTAssertEqual(ServerBinding.migrationOrigin(saved: nil, hasLegacy: false), "")
        XCTAssertEqual(
            ServerBinding.migrationOrigin(saved: nil, hasLegacy: true, legacyOrigin: "https://legacy.example"),
            "https://legacy.example"
        )
        XCTAssertEqual(ServerBinding.migrationOrigin(saved: nil, hasLegacy: true, legacyOrigin: ""), "")
        XCTAssertEqual(ServerBinding.migrationOrigin(saved: "https://my.example", hasLegacy: true), "https://my.example")
    }

    func testLegacyOriginIsRecordedOnlyOnceAndFreshInstallDoesNotGetOne() throws {
        let suite = "hive-test-origin-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        ServerBinding.prepareLegacy(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: ServerBinding.legacyKey), "")
        defaults.set("https://new.example", forKey: "baseURL")
        ServerBinding.prepareLegacy(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: ServerBinding.legacyKey), "")
        defaults.removeObject(forKey: ServerBinding.legacyKey)
        ServerBinding.prepareLegacy(defaults: defaults)
        defaults.set("https://other.example", forKey: "baseURL")
        ServerBinding.prepareLegacy(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: ServerBinding.legacyKey), "https://new.example")
    }

    func testRecoveryEncodingRoundTripsThePublicTestScalar() throws {
        let bytes = try Nsec.decode(nsec)
        XCTAssertEqual(RecoveryKey.encode(bytes), nsec)
    }
    func testHostedAuthorizationSignsTheExactNipOAPreimage() throws {
        let key = try key()
        let owner = key.xonly.bytes.map { String(format: "%02x", $0) }.joined()
        let agent = String(repeating: "c", count: 64)
        let raw = try AgentAuthorization.tag(key: key, owner: owner, agent: agent)
        let tag = try JSONDecoder().decode([String].self, from: Data(raw.utf8))
        XCTAssertEqual(Array(tag.prefix(3)), ["auth", owner, ""])
        let signature = try P256K.Schnorr.SchnorrSignature(dataRepresentation: Data(stride(from: 0, to: tag[3].count, by: 2).map { offset in
            let start = tag[3].index(tag[3].startIndex, offsetBy: offset)
            return UInt8(tag[3][start..<tag[3].index(start, offsetBy: 2)], radix: 16)!
        }))
        XCTAssertTrue(key.xonly.isValidSignature(signature, for: SHA256.hash(data: Data("nostr:agent-auth:\(agent):".utf8))))
        XCTAssertThrowsError(try AgentAuthorization.tag(key: key, owner: owner, agent: "invalid"))
    }
    func testHandshakeIdentityPinRejectsAnOwnerOrInstallationChange() throws {
        let bytes = Data(#"{"claimed":true,"installPubkey":"installation","owner":"owner","release":null,"version":{"version":"1","commit":"test"},"capabilities":{"bootstrap":["setup-status-v1"],"hosted":{"available":false}}}"#.utf8)
        let status = try JSONDecoder().decode(ServerSetupStatus.self, from: bytes)
        XCTAssertNoThrow(try ServerTrust.compare(.init(installation: "installation", owner: "owner"), status))
        XCTAssertThrowsError(try ServerTrust.compare(.init(installation: "other", owner: "owner"), status))
        XCTAssertThrowsError(try ServerTrust.compare(.init(installation: "installation", owner: "other"), status))
    }

    func testPrivateConfigurationHandshakeHasAnOwnerWithoutAnInstallationKey() throws {
        let owner = String(repeating: "a", count: 64)
        let object: [String: Any] = ["claimed": true, "ownerSource": "config", "installPubkey": NSNull(), "owner": owner,
            "version": ["version": "1", "commit": "test"], "capabilities": ["bootstrap": ["setup-status-v1"], "hosted": ["available": false]]]
        let bytes = try JSONSerialization.data(withJSONObject: object)
        let status = try JSONDecoder().decode(ServerSetupStatus.self, from: bytes)
        XCTAssertNoThrow(try ServerTrust.validate(status))
        XCTAssertNoThrow(try ServerTrust.compare(.init(installation: nil, owner: owner), status))
        XCTAssertThrowsError(try ServerTrust.compare(.init(installation: nil, owner: "other"), status))
        var bad = object; bad["ownerSource"] = "setup"
        let missing = try JSONDecoder().decode(ServerSetupStatus.self, from: JSONSerialization.data(withJSONObject: bad))
        XCTAssertThrowsError(try ServerTrust.validate(missing))
    }

    func testProviderIDsNeedNoHyphenAndRejectAmbiguousNames() throws {
        for id in ["phonetest", "phone-test", "7", String(repeating: "a", count: 40)] {
            let draft = try HostedProviderDraft(id: " \(id) ", endpoint: " https://provider.example/v1 ", hasAPIKey: false, existingIDs: [])
            XCTAssertEqual(draft.id, id)
            XCTAssertEqual(draft.endpoint, "https://provider.example/v1")
        }
        for id in ["", "phone test", "PhoneTest", "phone_test", String(repeating: "a", count: 41)] {
            XCTAssertThrowsError(try HostedProviderDraft(id: id, endpoint: "https://provider.example/v1", hasAPIKey: false, existingIDs: []))
        }
        XCTAssertThrowsError(try HostedProviderDraft(id: "phonetest", endpoint: "https://provider.example/v1", hasAPIKey: false, existingIDs: ["phonetest"]))
        XCTAssertThrowsError(try HostedProviderDraft(id: "phonetest", endpoint: "http://provider.example/v1", hasAPIKey: true, existingIDs: []))
        for endpoint in ["not a URL", "https://user:password@provider.example/v1", "https://provider.example/v1?key=secret", "https://provider.example/v1#fragment"] {
            XCTAssertThrowsError(try HostedProviderDraft(id: "phonetest", endpoint: endpoint, hasAPIKey: false, existingIDs: []))
        }
    }

    // Public test scalar 3. This is not a user credential.
    let nsec = "nsec1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqps52s3re"
    func key() throws -> P256K.Schnorr.PrivateKey {
        try P256K.Schnorr.PrivateKey(dataRepresentation: Nsec.decode(nsec))
    }

    func testFixtureCredentialServicesNeverOverlapProduction() {
        for service in ["au.net.x.hive2.device", "au.net.x.hive2.share", "au.net.x.hive2.owner-signing", "au.net.x.hive2.tv-posting"] {
            XCTAssertEqual(HiveCredentialScope.service(service, uiTest: false), service)
            XCTAssertNotEqual(HiveCredentialScope.service(service, uiTest: true), service)
        }
        XCTAssertTrue(HiveCredentialScope.isolatedMacHost(bundleID: "au.net.x.hive2mac.uitesthost", group: "TEAM.au.net.x.hive2mac.uitesthost"))
        XCTAssertFalse(HiveCredentialScope.isolatedMacHost(bundleID: "au.net.x.hive2mac", group: "TEAM.au.net.x.hive2mac.uitesthost"))
        XCTAssertFalse(HiveCredentialScope.isolatedMacHost(bundleID: "au.net.x.hive2mac.uitesthost", group: "TEAM.au.net.x.hive2mac"))
        XCTAssertFalse(HiveCredentialScope.isolatedMacHost(bundleID: "au.net.x.hive2mac.uitesthost", group: nil))
    }

    #if os(macOS)
    func testMacApprovalWindowSlidesAndCloses() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var window = SigningApprovalWindow()
        XCTAssertFalse(window.isOpen(at: start))
        window.use(at: start)
        XCTAssertTrue(window.isOpen(at: start.addingTimeInterval(14 * 60)))
        XCTAssertFalse(window.isOpen(at: start.addingTimeInterval(15 * 60)))
        XCTAssertFalse(window.isOpen(at: start.addingTimeInterval(-1)), "a clock moved back must not keep it open")
        window.use(at: start.addingTimeInterval(14 * 60))
        XCTAssertTrue(window.isOpen(at: start.addingTimeInterval(28 * 60)), "each signed action extends it")
        window.close()
        XCTAssertFalse(window.isOpen(at: start.addingTimeInterval(14 * 60)))
    }

    func testMacApprovalReusesOnlyApprovedContextUntilEnded() {
        let approval = MacSigningApproval.shared
        approval.end()
        let now = Date()
        let first = approval.context(reason: "test", now: now)
        XCTAssertFalse(approval.context(reason: "test", now: now) === first, "an unapproved context is never reused")
        approval.approved(first, now: now)
        XCTAssertFalse(approval.context(reason: "test", now: now) === first, "a stale context can't open the window")
        let third = approval.context(reason: "test", now: now)
        approval.approved(third, now: now)
        XCTAssertTrue(approval.context(reason: "test", now: now.addingTimeInterval(60)) === third)
        XCTAssertFalse(approval.context(reason: "test", now: now.addingTimeInterval(16 * 60)) === third)
        let fourth = approval.context(reason: "test", now: now)
        approval.approved(fourth, now: now)
        DistributedNotificationCenter.default().post(name: .init("com.apple.screenIsLocked"), object: nil)
        let deadline = Date().addingTimeInterval(2)
        var reused = true
        while Date() < deadline {
            reused = approval.context(reason: "test", now: now) === fourth
            if !reused { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertFalse(reused, "locking the screen ends the approval")
        approval.end()
    }
    #endif

    func testAttachmentMetadataAndFilenameEscaping() throws {
        let attachment = MessageAttachment(name: "a](https://evil.test)\n.pdf", url: "https://media.test/media/abc.pdf", sha256: String(repeating: "a", count: 64), size: 12, type: "application/pdf")
        let content = MessageAttachment.content("", attachments: [attachment])
        XCTAssertTrue(content.hasSuffix("](https://media.test/media/abc.pdf)"))
        XCTAssertFalse(content.contains("](https://evil.test)"))
        XCTAssertEqual(attachment.tag, ["imeta", "url https://media.test/media/abc.pdf", "m application/pdf", "x " + String(repeating: "a", count: 64), "size 12"])
        let restored = try JSONDecoder().decode(MessageAttachment.self, from: JSONEncoder().encode(attachment))
        XCTAssertEqual(restored, attachment)
    }

    #if !os(tvOS)
    func testStagedAttachmentStaysOnDeviceUntilSend() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hive-stage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let staged = try StagedAttachmentStore.stage(draftKey: "draft", name: "pic.jpg", bytes: bytes, type: StagedAttachmentStore.mediaType(for: bytes), root: root)
        XCTAssertEqual(staged.type, "image/jpeg")
        XCTAssertEqual(staged.size, bytes.count)
        XCTAssertEqual(try StagedAttachmentStore.bytes(draftKey: "draft", id: staged.id, root: root), bytes)
        let json = String(decoding: try JSONEncoder().encode(staged), as: UTF8.self)
        XCTAssertFalse(json.contains("http"))
        XCTAssertFalse(MessageAttachment.content("hello", attachments: []).contains("/media/"))
        StagedAttachmentStore.remove(draftKey: "draft", id: staged.id, root: root)
        XCTAssertFalse(StagedAttachmentStore.exists(draftKey: "draft", id: staged.id, root: root))
        XCTAssertThrowsError(try StagedAttachmentStore.bytes(draftKey: "draft", id: staged.id, root: root))
    }

    func testStagedImageHasSmallThumbnail() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hive-thumb-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: SigningTests.self).url(forResource: "screenshot-fixture", withExtension: "png"))
        let bytes = try Data(contentsOf: fixture)
        let staged = try StagedAttachmentStore.stage(draftKey: "draft", name: "shot.png", bytes: bytes, type: "image/png", root: root)
        let thumb = try XCTUnwrap(StagedAttachmentStore.thumbnail(draftKey: "draft", id: staged.id, maxPixelSize: 120, root: root))
        XCTAssertLessThanOrEqual(max(thumb.width, thumb.height), 120)
        let pdf = try StagedAttachmentStore.stage(draftKey: "draft", name: "a.pdf", bytes: Data("%PDF-test".utf8), type: "application/pdf", root: root)
        XCTAssertNil(StagedAttachmentStore.thumbnail(draftKey: "draft", id: pdf.id, root: root))
        StagedAttachmentStore.remove(draftKey: "draft", id: staged.id, root: root)
        XCTAssertNil(StagedAttachmentStore.thumbnail(draftKey: "draft", id: staged.id, root: root))
    }

    func testAttachmentUploadUsesSignedHashBoundBlossomAuthorization() throws {
        let bytes = Data("%PDF-test".utf8)
        let config = ChatConfig(ownerPubkey: "", nip98EventsUrl: "https://relay.test/events", relayUrl: "wss://relay.test", mediaHost: "media.test")
        let request = try AttachmentUpload.request(bytes: bytes, config: config, key: key())
        XCTAssertEqual(request.url?.absoluteString, "https://relay.test/upload")
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.httpBody, bytes)
        XCTAssertFalse(request.httpShouldHandleCookies)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-SHA-256"), hash)
        var encoded = try XCTUnwrap(request.value(forHTTPHeaderField: "Authorization")).replacingOccurrences(of: "Nostr ", with: "").replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while encoded.count % 4 != 0 { encoded += "=" }
        let auth = try JSONDecoder().decode(SignedNostrEvent.self, from: XCTUnwrap(Data(base64Encoded: encoded)))
        XCTAssertEqual(auth.kind, 24242)
        XCTAssertTrue(auth.tags.contains(["x", hash]))
        XCTAssertTrue(auth.tags.contains(["t", "upload"]))
        XCTAssertTrue(auth.tags.contains(["server", "relay.test"]))
        XCTAssertTrue(auth.tags.contains { $0.first == "expiration" && (Int($0.last ?? "") ?? 0) > auth.created_at })
        XCTAssertThrowsError(try AttachmentUpload.request(bytes: bytes, config: ChatConfig(ownerPubkey: "", nip98EventsUrl: "", relayUrl: "https://user:pass@relay.test", mediaHost: ""), key: key()))
    }
    #endif

    #if !os(tvOS)
    func testPreparedPhotoDropsLocationMetadataAndKeepsPixels() throws {
        let fixture = try XCTUnwrap(Bundle(for: SigningTests.self).url(forResource: "screenshot-fixture", withExtension: "png"))
        let original = try Data(contentsOf: fixture)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let tagged = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(tagged, "public.jpeg" as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 1.0, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 1.0, kCGImagePropertyGPSLongitudeRef: "E"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let taggedSource = try XCTUnwrap(CGImageSourceCreateWithData(tagged as CFData, nil))
        let before = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(taggedSource, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(before[kCGImagePropertyGPSDictionary], "Fixture must really carry location metadata.")
        let prepared = try AttachmentUpload.preparePhoto(tagged as Data)
        let result = try XCTUnwrap(CGImageSourceCreateWithData(prepared as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(result) as String?, "public.jpeg")
        let after = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(result, 0, nil) as? [CFString: Any])
        XCTAssertNil(after[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(after[kCGImagePropertyPixelWidth] as? Int, image.width)
        XCTAssertEqual(after[kCGImagePropertyPixelHeight] as? Int, image.height)
        XCTAssertEqual(jpegSegments(prepared).filter { (0xE1...0xEF).contains($0) || $0 == 0xFE }, [], "Relay refuses Exif, ICC and comment segments.")
    }

    func testPDFFilesUploadUnchanged() throws {
        let pdf = Data("%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n".utf8)
        XCTAssertEqual(try AttachmentUpload.prepareFile(pdf), pdf)
    }

    func testPreparedPhotosHaveNoColourProfileOrMetadataChunks() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: p3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0.2, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let image = try XCTUnwrap(context.makeImage())
        for type in ["public.jpeg", "public.png"] {
            let original = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(original, type as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let prepared = try AttachmentUpload.prepareFile(original as Data)
            if type == "public.png" {
                XCTAssertEqual(Set(pngChunks(prepared)).subtracting(["IHDR", "IDAT", "IEND", "PLTE", "sRGB", "gAMA", "cHRM", "sBIT", "tRNS", "bKGD"]), [])
            } else {
                XCTAssertEqual(jpegSegments(prepared).filter { (0xE0...0xEF).contains($0) || $0 == 0xFE }, [])
                XCTAssertEqual(Array(prepared.suffix(2)), [0xFF, 0xD9])
            }
            let decoded = try XCTUnwrap(CGImageSourceCreateWithData(prepared as CFData, nil))
            XCTAssertEqual(CGImageSourceGetType(decoded) as String?, type)
            XCTAssertNotNil(CGImageSourceCreateImageAtIndex(decoded, 0, nil))
        }
    }

    private func jpegSegments(_ data: Data) -> [UInt8] {
        let bytes = [UInt8](data)
        var markers: [UInt8] = [], i = 2
        while i + 4 <= bytes.count, bytes[i] == 0xFF, bytes[i + 1] != 0xDA {
            markers.append(bytes[i + 1])
            i += 2 + (Int(bytes[i + 2]) << 8 | Int(bytes[i + 3]))
        }
        return markers
    }

    private func pngChunks(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        var kinds: [String] = [], i = 8
        while i + 12 <= bytes.count {
            kinds.append(String(decoding: bytes[(i + 4)..<(i + 8)], as: UTF8.self))
            i += 12 + bytes[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) }
        }
        return kinds
    }
    #endif

    func testProjectMembershipSignsBotAgentsAndMemberTVAliases() throws {
        let channel = "00000000-0000-0000-0000-000000000001"
        let agent = String(repeating: "a", count: 64)
        let tv = String(repeating: "b", count: 64)
        for (pubkey, role) in [(agent, "bot"), (tv, "member")] {
            let event = try SignedNostrEvent.sign(key: key(), kind: 9000,
                tags: ProjectMembership.tags(channelId: channel, pubkey: pubkey, postingAliases: [tv]),
                content: "", at: Date(timeIntervalSince1970: 1_800_000_000))
            XCTAssertEqual(event.kind, 9000)
            XCTAssertEqual(event.content, "")
            XCTAssertEqual(event.tags, [["h", channel], ["p", pubkey], ["role", role]])
            XCTAssertEqual(try JSONDecoder().decode(SignedNostrEvent.self,
                from: JSONEncoder().encode(event)).tags, event.tags)
        }
    }

    func testChecksummedNsec() throws {
        XCTAssertEqual(try Nsec.decode(nsec), Data(repeating: 0, count: 31) + Data([3]))
        XCTAssertEqual(try Nsec.decode(nsec.uppercased()), try Nsec.decode(nsec))
        XCTAssertThrowsError(try Nsec.decode(String(nsec.dropLast()) + "q"))
        XCTAssertThrowsError(try Nsec.decode("N" + nsec.dropFirst()))
        XCTAssertThrowsError(try Nsec.decode("npub" + nsec.dropFirst(4)))
    }

    func testCanonicalUnicodeEventMatchesIndependentVector() throws {
        let event = try SignedNostrEvent.sign(key: key(), kind: 9,
            tags: [["h", "00000000-0000-0000-0000-000000000001"], ["p", String(repeating: "0", count: 64)]],
            content: "Hello 🐝\n\"quoted\"/end", at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(event.pubkey, "f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9")
        XCTAssertEqual(event.id, "cb737e1170117887633b218f6fd8fb48b507a4072c2500b14afbfa36e8a637b3")
        XCTAssertEqual(event.sig.count, 128)
        XCTAssertEqual(try JSONDecoder().decode(SignedNostrEvent.self,
            from: JSONEncoder().encode(event)), event)
    }

    func testControlCharactersMatchNostrToolsVector() throws {
        // Generated with buzz-ui's installed nostr-tools.getEventHash, not Foundation.
        let event = try SignedNostrEvent.sign(key: key(), kind: 9,
            tags: [["h", "00000000-0000-0000-0000-000000000001"]],
            content: "\u{08}\u{0c}\u{00}\u{01}\u{1f}\t\r\n\u{2028}\u{2029}🐝/\"\\",
            at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(event.id, "3f2115a824318cce88889475ade61fea6dd921c6b57620b8879d7975ebaaf8b5")
    }

    func testOldPendingSendIsFoundBeforeAnyResign() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = try SignedNostrEvent.sign(key: key(), kind: 9, tags: [["h", "channel"]],
            content: "same content", at: now.addingTimeInterval(-86_400))
        var refreshes = 0
        let result = try await PendingSendRecovery.resolve(old, now: now, lookup: { event in
            XCTAssertEqual(event, old); return true
        }, refresh: { event in refreshes += 1; return event })
        XCTAssertNil(result)
        XCTAssertEqual(refreshes, 0)
    }

    func testConfirmedAbsentOldSendRenewsTimestampAndKeepsProjectUUID() async throws {
        let key = try key(), now = Date(timeIntervalSince1970: 1_800_000_000)
        for kind in [9, 9007] {
            let old = try SignedNostrEvent.sign(key: key, kind: kind,
                tags: [["h", "00000000-0000-0000-0000-000000000001"]], content: "draft",
                at: now.addingTimeInterval(-1_000))
            let result = try await PendingSendRecovery.resolve(old, now: now, lookup: { _ in false },
                refresh: { event in
                    try SignedNostrEvent.sign(key: key, kind: event.kind, tags: event.tags,
                                             content: event.content, at: now)
                })
            let renewed = try XCTUnwrap(result)
            XCTAssertNotEqual(renewed.id, old.id)
            XCTAssertEqual(renewed.created_at, 1_800_000_000)
            XCTAssertEqual(renewed.tags, old.tags)
            XCTAssertEqual(renewed.content, old.content)
        }
    }

    func testFailedLookupDoesNotResignAndRecentSendKeepsID() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = try SignedNostrEvent.sign(key: key(), kind: 9, tags: [], content: "draft",
            at: now.addingTimeInterval(-1_000))
        var refreshes = 0
        do {
            _ = try await PendingSendRecovery.resolve(old, now: now,
                lookup: { _ in throw URLError(.notConnectedToInternet) },
                refresh: { event in refreshes += 1; return event })
            XCTFail("An inconclusive lookup must retain the old pending event")
        } catch {}
        XCTAssertEqual(refreshes, 0)
        let result = try await PendingSendRecovery.resolve(old, now: now.addingTimeInterval(-500),
            lookup: { _ in XCTFail("Recent retry should keep its ID"); return false },
            refresh: { event in XCTFail("Recent retry should not re-sign"); return event })
        XCTAssertEqual(result, old)
    }

    func testAgentFallbacksAndDuplicateIdentitiesAreExcluded() throws {
        let pubkey = String(repeating: "a", count: 64)
        let bytes = try JSONSerialization.data(withJSONObject: ["agents": [
            ["pubkey": "", "name": "broken"], ["pubkey": "xyz", "name": "broken"],
            ["pubkey": pubkey, "name": "available"],
            ["pubkey": pubkey.uppercased(), "name": "same identity"],
            ["pubkey": String(repeating: "b", count: 64), "archived": true]
        ]])
        let directory = try JSONDecoder().decode(AgentDirectory.self, from: bytes)
        XCTAssertEqual(directory.availableAgents.map(\.pubkey), [pubkey])
    }

    func testNewProjectListsHostedAgentsMissingFromTheDirectory() {
        let listed = String(repeating: "a", count: 64), hosted = String(repeating: "c", count: 64)
        let directory = [AgentDirectory.Agent(pubkey: listed, displayName: "Listed", name: nil, archived: nil)]
        let merged = AgentDirectory.merged(directory, hosted: [
            (pubkey: listed.uppercased(), name: "Duplicate"), (pubkey: "bad", name: "Broken"),
            (pubkey: hosted.uppercased(), name: "Helper")
        ])
        XCTAssertEqual(merged.map(\.pubkey), [listed, hosted])
        XCTAssertEqual(merged.map(\.title), ["Listed", "Helper"])
    }

    func testRetryKeepsMessageAndRefreshesAuthentication() throws {
        let key = try key()
        let event = try SignedNostrEvent.sign(key: key, kind: 9,
            tags: [["h", "channel"]], content: "Keep this draft")
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try RelayPublisher.request(event: event, key: key,
            endpoint: "https://relay.example/events", now: time)
        let retry = try RelayPublisher.request(event: event, key: key,
            endpoint: "https://relay.example/events", now: time)
        XCTAssertEqual(first.httpBody, retry.httpBody)
        let auth = try decodeAuth(first)
        let next = try decodeAuth(retry)
        XCTAssertNotEqual(auth.id, next.id)
        XCTAssertEqual(auth.kind, 27235)
        XCTAssertEqual(auth.tags.first(where: { $0.first == "u" })?.last, "https://relay.example/events")
        let expected = SHA256.hash(data: try XCTUnwrap(first.httpBody))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(auth.tags.first(where: { $0.first == "payload" })?.last, expected)
        XCTAssertFalse(first.allHTTPHeaderFields?.values.contains(where: { $0.hasPrefix("Device ") }) ?? false)
    }

    func testOwnerReadsBindFullURLAndDoNotCarryDeviceCredentials() throws {
        let request = try RelayPublisher.authenticatedRequest(key: key(),
            endpoint: "https://hive.example/api/auth/devices?pair=ABCD1234",
            method: "GET", body: nil)
        let auth = try decodeAuth(request)
        XCTAssertEqual(auth.tags.first(where: { $0.first == "u" })?.last,
                       "https://hive.example/api/auth/devices?pair=ABCD1234")
        XCTAssertEqual(auth.tags.first(where: { $0.first == "method" })?.last, "GET")
        XCTAssertNil(auth.tags.first(where: { $0.first == "payload" }))
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField: "x-buzz-triage"))
    }

    func testStaleSuggestionCannotBeReportedAsAccepted() throws {
        let refused = try JSONDecoder().decode(SettlementReceipt.self,
            from: Data(#"{"revision":3,"refused":["root"]}"#.utf8))
        XCTAssertThrowsError(try refused.verify(rootId: "root"))
        let accepted = try JSONDecoder().decode(SettlementReceipt.self,
            from: Data(#"{"revision":4}"#.utf8))
        XCTAssertNoThrow(try accepted.verify(rootId: "root"))
        XCTAssertThrowsError(try JSONDecoder().decode(SettlementReceipt.self, from: Data("{}".utf8)))
    }

    private func decodeAuth(_ request: URLRequest) throws -> SignedNostrEvent {
        let header = try XCTUnwrap(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(header.hasPrefix("Nostr "))
        return try JSONDecoder().decode(SignedNostrEvent.self,
            from: XCTUnwrap(Data(base64Encoded: String(header.dropFirst(6)))))
    }

    func testOnlyMatchingAcceptedReceiptCompletesPublish() async throws {
        let key = try key()
        let event = try SignedNostrEvent.sign(key: key, kind: 9, tags: [], content: "test")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReceiptProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let config = ChatConfig(ownerPubkey: event.pubkey, nip98EventsUrl: "https://relay.example/events",
                                relayUrl: "wss://relay.example", mediaHost: "")
        let publisher = RelayPublisher(config: config, session: session)
        for mode in ["accepted", "rejected", "mismatch", "unreachable"] {
            var request = try RelayPublisher.request(event: event, key: key, endpoint: config.nip98EventsUrl)
            request.setValue(mode, forHTTPHeaderField: "X-Test-Receipt")
            request.setValue(event.id, forHTTPHeaderField: "X-Test-Event-ID")
            do {
                try await publisher.submit(request, event: event)
                XCTAssertEqual(mode, "accepted")
            } catch {
                XCTAssertNotEqual(mode, "accepted", error.localizedDescription)
            }
        }
    }

    func testAbsentRelayMemberReceiptOnlyCompletesMatchingRemoval() async throws {
        let key = try key(), target = String(repeating: "b", count: 64)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReceiptProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let config = ChatConfig(ownerPubkey: "", nip98EventsUrl: "https://relay.example/events", relayUrl: "", mediaHost: "")
        let publisher = RelayPublisher(config: config, session: session)
        for (kind, message, mode, allowed) in [
            (9031, "member not found: " + target, "rejected", true),
            (9031, "invalid: member not found: " + target, "rejected", true),
            (9031, "error: invalid: member not found: " + target, "rejected", true),
            (9031, "member not found: " + target, "mismatch", false),
            (9031, "member not found: " + String(repeating: "c", count: 64), "rejected", false),
            (9031, "actor not authorized", "rejected", false),
            (9, "member not found: " + target, "rejected", false),
            (9030, "member not found: " + target, "rejected", false)
        ] {
            let event = try SignedNostrEvent.sign(key: key, kind: kind, tags: [["p", target]], content: "")
            var request = try RelayPublisher.request(event: event, key: key, endpoint: config.nip98EventsUrl)
            request.setValue(mode, forHTTPHeaderField: "X-Test-Receipt")
            request.setValue(message, forHTTPHeaderField: "X-Test-Message")
            request.setValue(event.id, forHTTPHeaderField: "X-Test-Event-ID")
            do { try await publisher.submit(request, event: event); XCTAssertTrue(allowed) }
            catch { XCTAssertFalse(allowed, error.localizedDescription) }
        }
    }

    func testLookupUsesExactIDAndFailsClosed() async throws {
        let key = try key()
        let event = try SignedNostrEvent.sign(key: key, kind: 9, tags: [], content: "lookup")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReceiptProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let config = ChatConfig(ownerPubkey: event.pubkey, nip98EventsUrl: "https://relay.example/events",
                                relayUrl: "wss://relay.example", mediaHost: "")
        let publisher = RelayPublisher(config: config, session: session)
        let request = try RelayPublisher.queryRequest(event: event, key: key, endpoint: config.nip98EventsUrl)
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example/query")
        let filters = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [[String: Any]])
        XCTAssertEqual(filters.first?["ids"] as? [String], [event.id])
        XCTAssertFalse(request.httpShouldHandleCookies)
        let auth = try decodeAuth(request)
        XCTAssertEqual(auth.tags.first(where: { $0.first == "u" })?.last, "https://relay.example/query")
        for mode in ["query-found", "query-absent", "query-malformed", "query-unreachable"] {
            var probe = request
            probe.setValue(mode, forHTTPHeaderField: "X-Test-Receipt")
            probe.setValue(try JSONEncoder().encode([event]).base64EncodedString(), forHTTPHeaderField: "X-Test-Query")
            do {
                let found = try await publisher.contains(event, request: probe)
                XCTAssertTrue(["query-found", "query-absent"].contains(mode))
                XCTAssertEqual(found, mode == "query-found")
            } catch {
                XCTAssertTrue(["query-malformed", "query-unreachable"].contains(mode))
            }
        }
    }

    func testDuplicateReceiptIsOnlyProjectConfirmation() async throws {
        let key = try key()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReceiptProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let config = ChatConfig(ownerPubkey: "", nip98EventsUrl: "https://relay.example/events",
                                relayUrl: "", mediaHost: "")
        let publisher = RelayPublisher(config: config, session: session)
        for kind in [9, 9007] {
            let event = try SignedNostrEvent.sign(key: key, kind: kind, tags: [["h", UUID().uuidString]], content: "")
            for mode in ["duplicate", "duplicate-mismatch"] {
                var request = try RelayPublisher.request(event: event, key: key, endpoint: config.nip98EventsUrl)
                request.setValue(mode, forHTTPHeaderField: "X-Test-Receipt")
                request.setValue(event.id, forHTTPHeaderField: "X-Test-Event-ID")
                do { try await publisher.submit(request, event: event); XCTFail("A duplicate receipt is not accepted:true") }
                catch PublishFailure.duplicateProject { XCTAssertTrue(kind == 9007 && mode == "duplicate") }
                catch { XCTAssertFalse(kind == 9007 && mode == "duplicate") }
            }
        }
    }
}

private final class ReceiptProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let mode = request.value(forHTTPHeaderField: "X-Test-Receipt")
        if mode == "unreachable" || mode == "query-unreachable" {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        if mode?.hasPrefix("query-") == true {
            let body: Data
            if mode == "query-found" { body = Data(base64Encoded: request.value(forHTTPHeaderField: "X-Test-Query")!)! }
            else { body = Data((mode == "query-absent" ? "[]" : "{}").utf8) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let eventId = request.value(forHTTPHeaderField: "X-Test-Event-ID") ?? "missing"
        let body = try! JSONSerialization.data(withJSONObject: [
            "accepted": mode == "accepted",
            "event_id": mode == "mismatch" || mode == "duplicate-mismatch" ? "wrong-id" : eventId,
            "message": request.value(forHTTPHeaderField: "X-Test-Message") ?? (mode?.hasPrefix("duplicate") == true ? "duplicate: channel already exists" : "fixture rejection")
        ])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private actor TrustFetchCount {
    private(set) var count = 0
    func fetch() async throws {
        count += 1
        try await Task.sleep(for: .milliseconds(10))
    }
}

final class ServerTrustCacheTests: XCTestCase {
    private let key = ServerTrustCache.Key(origin: "https://example.org", installation: "one", owner: "owner")

    func testCoalescesConcurrentAndSequentialPolls() async throws {
        let cache = ServerTrustCache(), counter = TrustFetchCount(), target = key
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { try await cache.verify(target) { try await counter.fetch() } }
            }
            try await group.waitForAll()
        }
        for _ in 0..<20 { try await cache.verify(key) { try await counter.fetch() } }
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
    }

    func testPinChangeInvalidationAndExpiry() async throws {
        let cache = ServerTrustCache(ttl: .milliseconds(40)), counter = TrustFetchCount()
        let replaced = ServerTrustCache.Key(origin: key.origin, installation: "two", owner: key.owner)
        try await cache.verify(key) { try await counter.fetch() }
        try await cache.verify(replaced) { try await counter.fetch() }
        cache.invalidate()
        try await cache.verify(replaced) { try await counter.fetch() }
        try await Task.sleep(for: .milliseconds(60))
        try await cache.verify(replaced) { try await counter.fetch() }
        let calls = await counter.count
        XCTAssertEqual(calls, 4)
    }

    func testFailuresAndInvalidatedFlightsDoNotPopulateCache() async throws {
        let cache = ServerTrustCache(), counter = TrustFetchCount()
        do {
            try await cache.verify(key) { throw ServerTrust.Failure.unavailable(404) }
            XCTFail("A missing setup endpoint must fail")
        } catch ServerTrust.Failure.unavailable(404) {}
        do {
            try await cache.verify(key) { cache.invalidate() }
            XCTFail("A result from before sign-out must fail")
        } catch is CancellationError {}
        try await cache.verify(key) { try await counter.fetch() }
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
    }
}
