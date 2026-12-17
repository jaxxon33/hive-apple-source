import XCTest

final class DriveVideosTests: XCTestCase {
    private let id = "1uMK541HFryV_Tvm5exBWLw-4B06vMicx"
    private var link: String { "https://drive.google.com/file/d/\(id)/view" }

    func testFindsEachFileOnceInEveryLinkForm() {
        let content = """
        - Promo (30s): \(link)?usp=drivesdk
        - [Again](https://drive.google.com/open?id=\(id)) and https://drive.google.com/uc?export=download&id=\(id)
        - Other: https://drive.google.com/file/u/1/d/1OtherAAAAAAAAAAAAAAAAAAAAAAAAAAA/preview
        """
        XCTAssertEqual(DriveVideos.urls(content: content).map(\.absoluteString),
                       [link, "https://drive.google.com/file/d/1OtherAAAAAAAAAAAAAAAAAAAAAAAAAAA/view"])
    }
    func testIgnoresFoldersAndOtherSites() {
        XCTAssertTrue(DriveVideos.urls(content: "https://drive.google.com/drive/folders/\(id) https://evil.example/file/d/\(id)/view http://drive.google.com/file/d/\(id)/view").isEmpty)
    }
    func testTitleDropsTheExtension() {
        XCTAssertEqual(DriveVideo(name: "Promo (30s).mp4", mimeType: "video/mp4", size: 1, stream: "/s").title, "Promo (30s)")
    }
}
