import XCTest

final class RecipientOrderTests: XCTestCase {
    private struct Agent { let pubkey: String; let title: String }
    private let agents = [Agent(pubkey: "cc", title: "zed"), Agent(pubkey: "aa", title: "Bee"), Agent(pubkey: "bb", title: "ant")]

    private func order(_ uses: [String: Int]) -> [String] {
        RecipientOrder.sorted(agents, pubkey: \.pubkey, title: \.title, uses: uses).map(\.title)
    }

    func testUnusedAgentsAreAlphabeticalIgnoringCase() {
        XCTAssertEqual(order([:]), ["ant", "Bee", "zed"])
    }

    func testMostUsedComeFirstThenAlphabetical() {
        XCTAssertEqual(order(["cc": 5, "aa": 1]), ["zed", "Bee", "ant"])
        XCTAssertEqual(order(["cc": 2, "bb": 2]), ["ant", "zed", "Bee"])
    }

    func testServerCountsWinAndThisDeviceIsTheFallback() {
        let defaults = UserDefaults(suiteName: "RecipientOrderServerTests")!
        defaults.removePersistentDomain(forName: "RecipientOrderServerTests")
        RecipientOrder.record(["aa"], defaults: defaults)
        XCTAssertEqual(RecipientOrder.counts(server: ["bb": 3], defaults: defaults), ["bb": 3])
        XCTAssertEqual(RecipientOrder.counts(server: [:], defaults: defaults), ["aa": 1])
        XCTAssertEqual(RecipientOrder.counts(server: nil, defaults: defaults), ["aa": 1])
        defaults.removePersistentDomain(forName: "RecipientOrderServerTests")
    }

    func testRecordCountsEachRecipientOncePerSend() {
        let defaults = UserDefaults(suiteName: "RecipientOrderTests")!
        defaults.removePersistentDomain(forName: "RecipientOrderTests")
        RecipientOrder.record(["AA", "aa", "bb"], defaults: defaults)
        RecipientOrder.record(["aa"], defaults: defaults)
        XCTAssertEqual(RecipientOrder.counts(defaults), ["aa": 2, "bb": 1])
        defaults.removePersistentDomain(forName: "RecipientOrderTests")
    }

    func testSelectableExcludesOwnerByRoleAndSelfPubkey() {
        struct Member { let pubkey: String; let title: String; let role: String }
        let roster = [
            Member(pubkey: "owner-key", title: "Owner", role: "owner"),
            Member(pubkey: "tv-key", title: "Living Room TV", role: "member"),
            Member(pubkey: "cc", title: "zed", role: "bot"),
            Member(pubkey: "aa", title: "Bee", role: "bot"),
            Member(pubkey: "bb", title: "ant", role: "member"),
        ]
        let ios = RecipientOrder.selectable(
            roster,
            pubkey: \.pubkey,
            title: \.title,
            role: \.role,
            excluding: ["OWNER-KEY"],
            uses: ["cc": 4]
        )
        XCTAssertEqual(ios.map(\.title), ["zed", "ant", "Bee", "Living Room TV"])

        // tvOS excludes both its own posting key and the owner (even if role were not "owner").
        let tv = RecipientOrder.selectable(
            roster,
            pubkey: \.pubkey,
            title: \.title,
            role: \.role,
            excluding: ["TV-KEY", "owner-key"],
            uses: [:]
        )
        XCTAssertEqual(tv.map(\.title), ["ant", "Bee", "zed"])
    }

    func testSelectableExcludesOwnerRoleEvenWithoutExplicitPubkey() {
        struct Member { let pubkey: String; let title: String; let role: String }
        let roster = [
            Member(pubkey: "00", title: "Owner", role: "OWNER"),
            Member(pubkey: "11", title: "Agent", role: "bot"),
        ]
        let kept = RecipientOrder.selectable(roster, pubkey: \.pubkey, title: \.title, role: \.role, uses: [:])
        XCTAssertEqual(kept.map(\.pubkey), ["11"])
    }
}
