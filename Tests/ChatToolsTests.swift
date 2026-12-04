import XCTest
import P256K

final class ChatToolsTests: XCTestCase {
    let owner = "f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9"
    let agent = String(repeating: "a", count: 64)
    func testReactionCountsDeduplicateActorsAndStayOnTheirMessage() {
        let rows = [MessageReaction(eventId: "one", pubkey: owner, emoji: "👍"),
                    MessageReaction(eventId: "one", pubkey: owner, emoji: "👍"),
                    MessageReaction(eventId: "one", pubkey: agent, emoji: "👍"),
                    MessageReaction(eventId: "two", pubkey: agent, emoji: "❤️")]
        let groups = ChatTools.groups(rows, eventId: "one", me: owner)
        XCTAssertEqual(groups.first { $0.emoji == "👍" }?.count, 2)
        XCTAssertEqual(groups.first { $0.emoji == "👍" }?.mine, true)
        XCTAssertEqual(groups.first { $0.emoji == "❤️" }?.count, 0)
    }
    func testDMParticipantsExcludeOwnerAndInvalidIdentitiesAndLimitEight() throws {
        XCTAssertEqual(try ChatTools.participants([agent], owner: owner), [agent])
        XCTAssertThrowsError(try ChatTools.participants([], owner: owner))
        XCTAssertThrowsError(try ChatTools.participants([owner], owner: owner))
        XCTAssertThrowsError(try ChatTools.participants(["bad"], owner: owner))
        let nine = Set((1...9).map { String(format: "%064x", $0) })
        XCTAssertThrowsError(try ChatTools.participants(nine, owner: owner))
    }
    func testExistingProjectAddsBotsAndHumansWithoutPromotingThem() throws {
        let channel = "11111111-1111-4111-8111-111111111111"
        let bot = ChatTools.memberTags(channelId: channel, pubkey: agent, isAgent: true, add: true)
        let human = ChatTools.memberTags(channelId: channel, pubkey: agent, isAgent: false, add: true)
        XCTAssertEqual(bot, [["h", channel], ["p", agent], ["role", "bot"]])
        XCTAssertEqual(human.last, ["role", "member"])
        XCTAssertEqual(ChatTools.memberTags(channelId: channel, pubkey: agent, isAgent: true, add: false), [["h", channel], ["p", agent]])
        // Sign the exact helper output, not a separately reconstructed template.
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: Nsec.decode("nsec1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqps52s3re"))
        let signed = try SignedNostrEvent.sign(key: key, kind: 9000, tags: bot, content: "")
        XCTAssertEqual(signed.tags, bot)
        XCTAssertEqual(signed.pubkey, owner)
        XCTAssertEqual(try JSONDecoder().decode(SignedNostrEvent.self, from: JSONEncoder().encode(signed)), signed)
    }
    func testPendingActionKeyIncludesIntentAndServer() throws {
        let a = ChatTools.memberTags(channelId: "channel", pubkey: agent, isAgent: true, add: true)
        let b = ChatTools.memberTags(channelId: "channel", pubkey: agent, isAgent: false, add: true)
        let base = URL(string: "https://hive.example")!
        let first = try ChatTools.actionKey(baseURL: base, identity: owner, action: "member", kind: 9000, tags: a, content: "")
        XCTAssertEqual(first, try ChatTools.actionKey(baseURL: base, identity: owner, action: "member", kind: 9000, tags: a, content: ""))
        XCTAssertNotEqual(first, try ChatTools.actionKey(baseURL: base, identity: owner, action: "member", kind: 9000, tags: b, content: ""))
        XCTAssertNotEqual(first, try ChatTools.actionKey(baseURL: URL(string: "https://other.example")!, identity: owner, action: "member", kind: 9000, tags: a, content: ""))
    }
    func testConfirmedIntentClearsItsOldEventWithoutClearingAnotherServer() throws {
        let suite = "ChatToolsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let base = URL(string: "https://hive.example")!, other = URL(string: "https://other.example")!
        let tags = [["p", agent]]
        let key = try ChatTools.actionKey(baseURL: base, identity: owner, action: "dm", kind: 41010, tags: tags, content: "")
        let otherKey = try ChatTools.actionKey(baseURL: other, identity: owner, action: "dm", kind: 41010, tags: tags, content: "")
        defaults.set(Data("public signed event".utf8), forKey: key)
        defaults.set(Data("other public signed event".utf8), forKey: otherKey)
        try ChatTools.clearConfirmed(baseURL: base, identity: owner, action: "dm", kind: 41010, tags: tags, defaults: defaults)
        XCTAssertNil(defaults.data(forKey: key))
        XCTAssertNotNil(defaults.data(forKey: otherKey))
    }
    func testOlderAgentRosterCannotAccidentallyEnableRestart() throws {
        let json = "{\"agents\":[{\"pubkey\":\"\(agent)\",\"name\":\"fixture\",\"archived\":false}]}"
        let directory = try JSONDecoder().decode(AgentDirectory.self, from: Data(json.utf8))
        XCTAssertNil(directory.availableAgents.first?.restartable)
    }
}
