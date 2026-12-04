import XCTest

final class ComposerDraftStoreTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "ComposerDraftStoreTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func decode(_ data: Data?) -> [String: Any]? {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    func testKeyMatchesTheComposer() {
        XCTAssertEqual(ComposerDraftStore.key(baseURL: "https://h", channelId: "c", rootId: "r"), "hive2.draft.https://h.c.r")
        XCTAssertEqual(ComposerDraftStore.key(baseURL: "https://h", channelId: "c", rootId: nil), "hive2.draft.https://h.c.new")
    }

    func testSavesANewDraftInTheComposerShape() {
        let d = defaults()
        XCTAssertTrue(ComposerDraftStore.saveVoiceReply(defaults: d, baseURL: "b", channelId: "c", rootId: "r", recipient: "pk", text: "hello"))
        let saved = decode(d.data(forKey: ComposerDraftStore.key(baseURL: "b", channelId: "c", rootId: "r")))
        XCTAssertEqual(saved?["text"] as? String, "hello")
        XCTAssertEqual(saved?["recipients"] as? [String], ["pk"])
        XCTAssertNil(saved?["pending"])
    }

    func testAppendsToAnExistingDraftAndKeepsOtherFields() {
        let existing = #"{"text":"first","recipients":["a"],"attachments":[],"staged":[]}"#.data(using: .utf8)
        let merged = decode(ComposerDraftStore.merged(existing: existing, recipient: "b", text: "second"))
        XCTAssertEqual(merged?["text"] as? String, "first\n\nsecond")
        XCTAssertEqual(merged?["recipients"] as? [String], ["a", "b"])
        XCTAssertNotNil(merged?["attachments"])
        XCTAssertNotNil(merged?["staged"])
    }

    func testDoesNotDuplicateTheRecipient() {
        let existing = #"{"text":"","recipients":["a"]}"#.data(using: .utf8)
        let merged = decode(ComposerDraftStore.merged(existing: existing, recipient: "a", text: "hi"))
        XCTAssertEqual(merged?["recipients"] as? [String], ["a"])
        XCTAssertEqual(merged?["text"] as? String, "hi")
    }

    func testRefusesToTouchADraftWithASignedMessagePending() {
        let existing = #"{"text":"x","recipients":["a"],"pending":{"id":"e"}}"#.data(using: .utf8)
        XCTAssertNil(ComposerDraftStore.merged(existing: existing, recipient: "a", text: "hi"))
        let d = defaults()
        d.set(existing, forKey: ComposerDraftStore.key(baseURL: "b", channelId: "c", rootId: "r"))
        XCTAssertFalse(ComposerDraftStore.saveVoiceReply(defaults: d, baseURL: "b", channelId: "c", rootId: "r", recipient: "a", text: "hi"))
        XCTAssertEqual(d.data(forKey: ComposerDraftStore.key(baseURL: "b", channelId: "c", rootId: "r")), existing)
    }

    func testNullPendingIsNotPending() {
        let existing = #"{"text":"x","recipients":[],"pending":null}"#.data(using: .utf8)
        XCTAssertNotNil(ComposerDraftStore.merged(existing: existing, recipient: "a", text: "hi"))
    }

    func testMentionOnlyTextIsNotMessageContent() {
        XCTAssertFalse(ComposerDraftStore.hasMessageContent(text: "", recipientTitles: ["Neon"]))
        XCTAssertFalse(ComposerDraftStore.hasMessageContent(text: "@Neon ", recipientTitles: ["Neon"]))
        XCTAssertFalse(ComposerDraftStore.hasMessageContent(text: "@Claude-Opus @Neon  ", recipientTitles: ["Neon", "Claude-Opus"]))
        XCTAssertTrue(ComposerDraftStore.hasMessageContent(text: "@Neon hello", recipientTitles: ["Neon"]))
        XCTAssertTrue(ComposerDraftStore.hasMessageContent(text: "just a note", recipientTitles: []))
    }
}
