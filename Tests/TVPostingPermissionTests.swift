import XCTest

final class TVPostingPermissionTests: XCTestCase {
    let owner = String(repeating: "a", count: 64)
    let tv = String(repeating: "b", count: 64)
    func config(_ aliases: [String]? = nil) -> ChatConfig {
        ChatConfig(ownerPubkey: owner, nip98EventsUrl: "https://relay.example/events", relayUrl: "wss://relay.example", mediaHost: "relay.example", ownerAliases: aliases)
    }
    func testOldConfigDoesNotApproveTV() throws {
        let bytes = Data("{\"ownerPubkey\":\"\(owner)\",\"nip98EventsUrl\":\"https://relay.example/events\",\"relayUrl\":\"wss://relay.example\",\"mediaHost\":\"relay.example\"}".utf8)
        let decoded = try JSONDecoder().decode(ChatConfig.self, from: bytes)
        XCTAssertTrue(decoded.postingAliases.isEmpty)
        XCTAssertThrowsError(try TVPostingPermission.identity(pubkey: tv, config: decoded,
            members: [ChannelMember(pubkey: tv, role: "member", label: "Owner (TV)")]))
    }
    func testApprovalAndMembershipAreBothRequired() throws {
        let member = ChannelMember(pubkey: tv, role: "member", label: "Owner (TV)")
        XCTAssertThrowsError(try TVPostingPermission.identity(pubkey: tv, config: config(), members: [member]))
        XCTAssertThrowsError(try TVPostingPermission.identity(pubkey: tv, config: config([tv]), members: []))
        XCTAssertEqual(try TVPostingPermission.identity(pubkey: tv, config: config([tv]), members: [member]), tv)
        XCTAssertThrowsError(try TVPostingPermission.identity(pubkey: owner, config: config([owner]),
            members: [ChannelMember(pubkey: owner, role: "owner", label: "Owner")]))
    }
    func testMultipleTVsAndRevocationStayIndependent() throws {
        let other = String(repeating: "c", count: 64)
        let members = [tv, other].map { ChannelMember(pubkey: $0, role: "member", label: "Owner (TV)") }
        XCTAssertEqual(try TVPostingPermission.identity(pubkey: other, config: config([tv, other]), members: members), other)
        XCTAssertThrowsError(try TVPostingPermission.identity(pubkey: tv, config: config([other]), members: members))
        XCTAssertEqual(try TVPostingPermission.identity(pubkey: other, config: config([other]), members: members), other)
        XCTAssertEqual(config([tv, "bad", tv]).postingAliases, [tv])
    }
}

#if os(tvOS)
final class TVPostingKeyTests: XCTestCase {
    func testTVSignerNeverUsesOwnerAdministration() async throws {
        let signer = AuthorizedSigner(owner: String(repeating: "b", count: 64), reason: "Local-only TV boundary test")
        do {
            _ = try await signer.sign(kind: 9000, tags: [], content: "")
            XCTFail("TV signer must refuse membership administration")
        } catch {}
        do {
            _ = try await signer.ownerRequest(endpoint: "https://example.invalid/api/auth/devices", method: "POST", body: nil)
            XCTFail("TV signer must refuse owner administration")
        } catch {}
        await signer.release()
    }
}
#endif
