import XCTest
final class AgentColourTests: XCTestCase {
    func testIdentityColoursAndNormalization() {
        let cases = [("15", 68.0), ("16", 135.0), ("18", 90.0)]
        for (suffix, expected) in cases {
            let key = String(repeating: "0", count: 62) + suffix
            XCTAssertEqual(AgentColour.hue(key), expected)
            XCTAssertEqual(AgentColour.hue(" " + key.uppercased() + " "), expected)
        }
    }
    func testHSLCyanMatchesWebPalette() {
        let rgb = AgentColour.rgb(hue: 180, saturation: 0.75, lightness: 0.62)
        XCTAssertEqual(rgb.0, 0.335, accuracy: 0.00001)
        XCTAssertEqual(rgb.1, 0.905, accuracy: 0.00001)
        XCTAssertEqual(rgb.2, 0.905, accuracy: 0.00001)
    }
}
