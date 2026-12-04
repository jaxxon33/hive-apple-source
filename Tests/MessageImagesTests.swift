import XCTest

final class MessageImagesTests: XCTestCase {
    func testMarkdownBareAndMetadataLinksDeduplicate() {
        let url = "https://media.example/media/abc.png"
        let result = MessageImages.urls(content: "![screen](\(url))\n\(url)\nhttps://media.example/second.JPG?size=2", metadata: [url, "https://media.example/no-extension"])
        XCTAssertEqual(result.map(\.absoluteString), [url, "https://media.example/second.JPG?size=2", "https://media.example/no-extension"])
    }
    func testRejectsCredentialsAndNonImagesAndBoundsCount() {
        XCTAssertTrue(MessageImages.urls(content: "https://example.com/page https://user:secret@example.com/s.png", metadata: ["file:///tmp/a.png", "javascript:bad"]).isEmpty)
        XCTAssertEqual(MessageImages.urls(content: "", metadata: (0..<20).map { "https://example.com/\($0).png" }).count, 12)
    }
    func testOnlyConfiguredRelayMediaIsRendered() {
        let links = ["https://relay.example/media/a.png", "https://relay.example:443/media/b.png",
                     "https://relay.example/other/c.png", "https://github.com/media/d.png",
                     "http://relay.example/media/e.png", "https://relay.example:8443/media/f.png"]
        XCTAssertEqual(MessageImages.relayURLs(content: "", metadata: links, mediaHost: "relay.example").count, 2)
        XCTAssertEqual(MessageImages.relayURLs(content: "", metadata: links, mediaHost: "https://relay.example:8443").map(\.absoluteString), [links[5]])
        XCTAssertTrue(MessageImages.relayURLs(content: "", metadata: links, mediaHost: nil).isEmpty)
    }
    func testAbsentMetadataAndNoLinks() { XCTAssertTrue(MessageImages.urls(content: "Just text").isEmpty) }
}
