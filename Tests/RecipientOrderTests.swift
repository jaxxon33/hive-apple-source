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
}
