import XCTest

final class ShareContentTests: XCTestCase {
    func testExtractsWebLinkFromSharedText() {
        XCTAssertEqual(ShareContent.webURL("A post https://example.com/post?id=3#reply")?.absoluteString, "https://example.com/post?id=3#reply")
        XCTAssertNil(ShareContent.webURL("file:///var/tmp/example.txt"))
        XCTAssertNil(ShareContent.webURL("nostr:npub123"))
    }
    func testNoteAndLinkRemainSeparateParagraphs() {
        XCTAssertEqual(ShareContent.message(url: "https://example.com/a?x=1", note: "  Please read\nthis  "), "Please read\nthis\n\nhttps://example.com/a?x=1")
        XCTAssertEqual(ShareContent.message(url: "https://example.com/a", note: " \n "), "https://example.com/a")
    }
}
