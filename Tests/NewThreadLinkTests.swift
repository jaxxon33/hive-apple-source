import XCTest

final class NewThreadLinkTests: XCTestCase {
    private func url(_ string: String) throws -> URL {
        try XCTUnwrap(URL(string: string))
    }

    /// 64 hex characters. The fill is `a` so an uppercased copy is a different spelling.
    private func key(_ byte: Int) -> String {
        let hex = String(byte, radix: 16)
        return String(repeating: "a", count: 64 - hex.count) + hex
    }

    private func channel(_ id: String, _ name: String, dm: Bool = false) -> NewThreadLink.Channel {
        NewThreadLink.Channel(id: id, name: name, isDirectMessage: dm)
    }

    // MARK: URL

    func testParseNewThreadLink() throws {
        let request = try XCTUnwrap(NewThreadLink.parse(url("hive2://new-thread?channel=general&agent=Ada")))
        XCTAssertEqual(request.channelName, "general")
        XCTAssertEqual(request.agentHandle, "Ada")
        XCTAssertEqual(NewThreadLink.scheme, "hive2")
    }

    func testParseDecodesTheHandleAndStripsMarks() throws {
        let encoded = try XCTUnwrap(NewThreadLink.parse(url("hive2://new-thread?channel=%23general&agent=Quill%2DPro")))
        XCTAssertEqual(encoded.channelName, "general")
        XCTAssertEqual(encoded.agentHandle, "Quill-Pro")
        let spaced = try XCTUnwrap(NewThreadLink.parse(url("hive2://new-thread/?channel=general&agent=%40box-pro")))
        XCTAssertEqual(spaced.agentHandle, "box-pro")
        let words = try XCTUnwrap(NewThreadLink.parse(url("HIVE2://New-Thread?Channel=General&Agent=Ada%20Bot")))
        XCTAssertEqual(words.channelName, "General")
        XCTAssertEqual(words.agentHandle, "Ada Bot")
    }

    func testParseAllowsAMissingAgent() throws {
        let request = try XCTUnwrap(NewThreadLink.parse(url("hive2://new-thread?channel=general")))
        XCTAssertEqual(request.channelName, "general")
        XCTAssertNil(request.agentHandle)
        let blank = try XCTUnwrap(NewThreadLink.parse(url("hive2://new-thread?channel=general&agent=")))
        XCTAssertNil(blank.agentHandle)
        let at = try XCTUnwrap(NewThreadLink.parse(url("hive2://new-thread?channel=general&agent=%40")))
        XCTAssertNil(at.agentHandle)
    }

    func testParseIgnoresOtherLinks() throws {
        XCTAssertNil(NewThreadLink.parse(try url("hive://new-thread?channel=general&agent=Ada")))
        XCTAssertNil(NewThreadLink.parse(try url("https://example.com/new-thread?channel=general")))
        XCTAssertNil(NewThreadLink.parse(try url("hive2://thread/" + key(1))))
        XCTAssertNil(NewThreadLink.parse(try url("hive2://home")))
        XCTAssertNil(NewThreadLink.parse(try url("hive2://new-thread")))
        XCTAssertNil(NewThreadLink.parse(try url("hive2://new-thread?agent=Ada")))
        XCTAssertNil(NewThreadLink.parse(try url("hive2://new-thread?channel=")))
        XCTAssertNil(NewThreadLink.parse(try url("hive2://new-thread/extra?channel=general")))
    }

    // MARK: Project

    func testChannelMatchesGeneralAndSkipsADirectMessage() {
        let channels = [channel("dm", "general", dm: true), channel("g", "General"), channel("other", "ops")]
        XCTAssertEqual(NewThreadLink.channel(named: "general", in: channels)?.id, "g")
        XCTAssertEqual(NewThreadLink.channel(named: "#general", in: channels)?.id, "g")
        XCTAssertNil(NewThreadLink.channel(named: "ops-room", in: channels))
        XCTAssertNil(NewThreadLink.channel(named: "general", in: [channel("dm", "general", dm: true)]))
    }

    func testChannelPrefersTheSpellingAndGivesUpWhenStillTied() {
        let channels = [channel("lower", "general"), channel("title", "General")]
        XCTAssertEqual(NewThreadLink.channel(named: "general", in: channels)?.id, "lower")
        XCTAssertEqual(NewThreadLink.channel(named: "General", in: channels)?.id, "title")
        XCTAssertNil(NewThreadLink.channel(named: "GENERAL", in: channels))
        XCTAssertNil(NewThreadLink.channel(named: "general", in: [channel("a", "general"), channel("b", "general")]))
    }

    // MARK: Agents

    func testRosterKeepsMembersAndAttachesTheDirectorySlug() {
        let members = [NewThreadLink.Member(pubkey: key(1), label: "Ada", role: "bot")]
        let directory = [
            NewThreadLink.DirectoryAgent(pubkey: key(1), name: "ada", displayName: "Ada"),
            NewThreadLink.DirectoryAgent(pubkey: key(9), name: "pro", displayName: "Pro"),
        ]
        let roster = NewThreadLink.roster(members: members, directory: directory)
        XCTAssertEqual(roster.map(\.pubkey), [key(1)])
        XCTAssertEqual(roster.first?.label, "Ada")
        XCTAssertEqual(roster.first?.aliases, ["Ada", "ada", key(1)])
    }

    func testExactHandleBeatsALongerName() {
        let roster = sampleRoster()
        XCTAssertEqual(NewThreadLink.recipient(handle: "Pro", in: roster)?.label, "Pro")
        XCTAssertEqual(NewThreadLink.recipient(handle: "pro", in: roster)?.label, "Pro")
        XCTAssertEqual(NewThreadLink.recipient(handle: "Quill-Pro", in: roster)?.label, "Quill-Pro")
        XCTAssertEqual(NewThreadLink.recipient(handle: "quill-pro", in: roster)?.label, "Quill-Pro")
        XCTAssertNil(NewThreadLink.recipient(handle: "Quill", in: roster))
        XCTAssertNil(NewThreadLink.recipient(handle: "Pr", in: roster))
    }

    func testCallerHandlesMatchCaseInsensitively() {
        let roster = sampleRoster()
        let expected = [
            "Quill-Pro": "Quill-Pro",
            "Cole": "Cole",
            "bee": "Bee",
            "box-pro": "box-pro",
            "Ada": "Ada",
            "Pro": "Pro",
        ]
        for (handle, label) in expected {
            XCTAssertEqual(NewThreadLink.recipient(handle: handle, in: roster)?.label, label, handle)
        }
        XCTAssertEqual(NewThreadLink.recipient(handle: "@Ada", in: roster)?.pubkey, key(5))
        XCTAssertEqual(NewThreadLink.recipient(handle: key(2).uppercased(), in: roster)?.label, "Cole")
    }

    func testUnknownOrAmbiguousHandleLeavesTheAgentUnset() {
        var roster = sampleRoster()
        roster.removeAll { $0.label == "Pro" }
        XCTAssertNil(NewThreadLink.recipient(handle: "Pro", in: roster))
        XCTAssertEqual(NewThreadLink.recipient(handle: "Quill-Pro", in: roster)?.label, "Quill-Pro")

        let twins = [
            NewThreadLink.Agent(pubkey: key(1), label: "Ada", role: "bot", aliases: ["Ada", "ada"]),
            NewThreadLink.Agent(pubkey: key(2), label: "ada", role: "bot", aliases: ["ada"]),
        ]
        XCTAssertEqual(NewThreadLink.recipient(handle: "Ada", in: twins)?.pubkey, key(1))
        XCTAssertNil(NewThreadLink.recipient(handle: "ADA", in: twins))
        XCTAssertNil(NewThreadLink.recipient(handle: nil, in: twins))
        XCTAssertNil(NewThreadLink.recipient(handle: "  @  ", in: twins))
    }

    func testPlanOpensGeneralWithoutATagWhenTheAgentIsMissing() {
        let channels = [channel("g", "general"), channel("dm", "general", dm: true)]
        let request = NewThreadLink.Request(channelName: "general", agentHandle: "missing")
        let plan = NewThreadLink.plan(request: request, channels: channels, agents: sampleRoster())
        XCTAssertEqual(plan?.channelId, "g")
        XCTAssertNil(plan?.recipient)

        let tagged = NewThreadLink.plan(
            request: NewThreadLink.Request(channelName: "general", agentHandle: "bee"),
            channels: channels, agents: sampleRoster())
        XCTAssertEqual(tagged?.recipient?.label, "Bee")
        XCTAssertNil(NewThreadLink.plan(
            request: NewThreadLink.Request(channelName: "missing", agentHandle: "Ada"),
            channels: channels, agents: sampleRoster()))
    }

    /// Labels and slugs in the shape hive-api gives them: display name on the
    /// member, lowercase slug from `buzz-acp-<name>.env`.
    private func sampleRoster() -> [NewThreadLink.Agent] {
        let rows: [(Int, String, String)] = [
            (1, "Quill-Pro", "quill-pro"),
            (2, "Cole", "cole"),
            (3, "Bee", "bee"),
            (4, "box-pro", "box-pro"),
            (5, "Ada", "ada"),
            (6, "Pro", "pro"),
        ]
        return rows.map { byte, label, slug in
            NewThreadLink.Agent(pubkey: key(byte), label: label, role: "bot", aliases: [label, slug, key(byte)])
        }
    }
}
