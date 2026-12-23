import XCTest

final class DisplaysTests: XCTestCase {
    private func list(_ json: String) -> DisplayList? { Displays.interpret(status: 200, data: Data(json.utf8))?.list }

    func testReadsTheListAndToleratesNewStates() throws {
        let read = try XCTUnwrap(list(#"{"displays":[{"id":"bridge-lounge","name":"Lounge TV","canPower":true,"canEdit":false,"state":"warming","detail":"Warming up","showing":{"kind":"link","title":"example.com","since":null}}],"addUrl":"https://hive.example/tv","later":1}"#))
        XCTAssertEqual(read.addUrl, "https://hive.example/tv")
        XCTAssertEqual(read.displays.first?.detail, "Warming up")
        XCTAssertEqual(read.displays.first?.isSettling, false)
        XCTAssertEqual(Displays.summary(read.displays, access: .ready), "Lounge TV: example.com")
        XCTAssertEqual(Displays.summary([], access: .ready), "Add one")
    }

    func testAccessFollowsTheStatus() {
        XCTAssertEqual(Displays.interpret(status: 404, data: Data())?.access, DisplayAccess.none)
        XCTAssertEqual(Displays.interpret(status: 401, data: Data())?.access, .locked)
        XCTAssertEqual(Displays.interpret(status: 403, data: Data())?.access, .locked)
        XCTAssertNil(Displays.interpret(status: 502, data: Data()), "a blip keeps the last list")
        XCTAssertNil(Displays.interpret(status: 200, data: Data("<html>".utf8)))
    }

    func testCodesAndLinksAsTyped() {
        XCTAssertEqual(Displays.cleanCode(" abcd-efg2 "), "ABCDEFG2")
        XCTAssertNil(Displays.cleanCode("abcd"))
        XCTAssertEqual(Displays.link(" status.example/wall "), "https://status.example/wall")
        XCTAssertEqual(Displays.link("HTTP://tv.example"), "HTTP://tv.example")
    }

    func testItemsOfAPost() throws {
        let image = try XCTUnwrap(URL(string: "https://relay.example/media/a.png"))
        let video = try XCTUnwrap(URL(string: "https://drive.google.com/file/d/abcdefghijklmnopqrstuvwxyz/view"))
        let post = """
        ![logo](https://relay.example/media/a.png) and https://drive.google.com/file/d/abcdefghijklmnopqrstuvwxyz/view?usp=sharing
        See [the board](https://status.example/wall), https://www.plain.example/, https://en.example/Tv_(device).
        Again https://status.example/wall and `https://code.example/x`.
        """
        XCTAssertEqual(TVItem.items(content: post, images: [image], videos: [video]), [
            TVItem(kind: .image, url: "https://relay.example/media/a.png", label: "Picture"),
            TVItem(kind: .video, url: video.absoluteString, label: "Drive video"),
            TVItem(kind: .link, url: "https://status.example/wall", label: "the board"),
            TVItem(kind: .link, url: "https://www.plain.example/", label: "plain.example"),
            TVItem(kind: .link, url: "https://en.example/Tv_(device)", label: "en.example/Tv_(device)"),
            TVItem(kind: .link, url: "https://code.example/x", label: "code.example/x"),
        ])
        XCTAssertTrue(TVItem.items(content: "Nothing to show here.", images: [], videos: []).isEmpty)
        XCTAssertEqual(TVItem.items(content: "", images: [image, image], videos: []).map(\.label), ["Picture 1", "Picture 2"])
    }
}
