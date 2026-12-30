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

    func testVoiceReplyPreservesUnreadableDrafts() {
        let d = defaults()
        let key = ComposerDraftStore.key(baseURL: "b", channelId: "c", rootId: "r")
        for raw in ["{", "[]", "{}", #"{"text":42,"recipients":[]}"#,
                    #"{"text":"keep","recipients":["first",1]}"#] {
            let original = Data(raw.utf8)
            d.set(original, forKey: key)
            XCTAssertFalse(ComposerDraftStore.saveVoiceReply(defaults: d, baseURL: "b", channelId: "c",
                                                             rootId: "r", recipient: "pk", text: "voice"))
            XCTAssertEqual(d.data(forKey: key), original)
        }
    }

    func testVoiceReplyPreservesAnUnexpectedStorageType() {
        let d = defaults()
        let key = ComposerDraftStore.key(baseURL: "b", channelId: "c", rootId: "r")
        d.set("existing draft", forKey: key)
        XCTAssertFalse(ComposerDraftStore.saveVoiceReply(defaults: d, baseURL: "b", channelId: "c",
                                                         rootId: "r", recipient: "pk", text: "voice"))
        XCTAssertEqual(d.string(forKey: key), "existing draft")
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

    func testQuickPromptsComposeWithExistingOrMissingMentions() {
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "@Agent ", recipientTitles: ["Agent"]), "@Agent continue.")
        XCTAssertEqual(
            ComposerQuickPrompt.nextStep.compose(text: "@Agent ", recipientTitles: ["Agent"]),
            "@Agent what's the next step or is this thread ready to be settled?"
        )
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "", recipientTitles: ["Agent"]), "@Agent continue.")
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "@Agent ", recipientTitles: ["Agent", "Helper"]), "@Agent @Helper continue.")
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "@Bot-2 ", recipientTitles: ["Bot", "Bot-2"]), "@Bot-2 @Bot continue.")
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "@Agent", recipientTitles: ["Agent"]), "@Agent continue.")
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "@Agent\n", recipientTitles: ["Agent"]), "@Agent\ncontinue.")
        XCTAssertEqual(ComposerQuickPrompt.continue.compose(text: "@Agent continue.", recipientTitles: ["Agent"]), "@Agent continue.")
    }
}
