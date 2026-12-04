#if os(macOS)
import AppKit
import CoreText
import XCTest

final class HexTextTests: XCTestCase {
    func testLinesWidenTowardMiddleAndNarrowTowardBottom() {
        let size = CGSize(width: 180, height: 180 * sqrt(3) / 2)
        func width(_ fraction: CGFloat) -> CGFloat {
            let r = HexTextLayout.horizontalRange(size: size, bottom: size.height * fraction - 6, top: size.height * fraction + 6)
            return r.upperBound - r.lowerBound
        }
        XCTAssertGreaterThan(width(0.5), width(0.8))
        XCTAssertGreaterThan(width(0.8), width(0.95))
        XCTAssertEqual(width(0.2), width(0.8), accuracy: 0.001)
    }

    func testVisibleGlyphsStayInsideSlopingSidesAtMacCellWidths() {
        let title = "Find me a 12v car cigarette adapter and usb c cable that will power my new starlink mini"
        for width: CGFloat in [164, 180, 250] {
            let size = CGSize(width: width, height: width * sqrt(3) / 2)
            let layout = HexTextLayout(title: title, size: size, color: .black)
            XCTAssertFalse(layout.lines.isEmpty)
            for line in layout.lines {
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let length = CGFloat(CTLineGetTypographicBounds(line.text, &ascent, &descent, nil))
                let safe = HexTextLayout.horizontalRange(size: size, bottom: line.origin.y - descent, top: line.origin.y + ascent)
                XCTAssertGreaterThanOrEqual(line.origin.x + 0.01, safe.lowerBound)
                XCTAssertLessThanOrEqual(line.origin.x + length, safe.upperBound + 0.01)
                XCTAssertGreaterThanOrEqual(line.origin.y - descent, 26)
            }
        }
    }

    func testShortAndLongBlocksCenterAboveStatusAfterReflow() {
        let titles = ["Short title", "Please check this network upgrade", "Find me a 12v car cigarette adapter and usb c cable that will power my new starlink mini", String(repeating: "network upgrade ", count: 30)]
        for width: CGFloat in [164, 180, 250] {
            let size = CGSize(width: width, height: width * sqrt(3) / 2)
            for title in titles {
                let layout = HexTextLayout(title: title, size: size, color: .black)
                var ascent: CGFloat = 0, descent: CGFloat = 0
                _ = CTLineGetTypographicBounds(layout.lines.first!.text, &ascent, nil, nil)
                _ = CTLineGetTypographicBounds(layout.lines.last!.text, nil, &descent, nil)
                let top = layout.lines.first!.origin.y + ascent
                let bottom = layout.lines.last!.origin.y - descent
                XCTAssertEqual((top + bottom) / 2, (size.height - 14 + 26) / 2, accuracy: 0.1, title)
                for line in layout.lines {
                    let width = CGFloat(CTLineGetTypographicBounds(line.text, nil, nil, nil))
                    XCTAssertEqual(line.origin.x + width / 2, size.width / 2, accuracy: 0.1)
                }
            }
        }
    }

    func testOverflowIsEllipsizedAndUnicodeRemainsValid() {
        let size = CGSize(width: 164, height: 164 * sqrt(3) / 2)
        let text = String(repeating: "👨‍👩‍👧‍👦 café 漢字 network upgrades ", count: 30)
        let layout = HexTextLayout(title: text, size: size, color: .black)
        XCTAssertTrue(layout.truncated)
        let last = layout.lines.last!
        let runs = CTLineGetGlyphRuns(last.text) as! [CTRun]
        XCTAssertFalse(runs.isEmpty)
        XCTAssertLessThanOrEqual(CTLineGetTypographicBounds(last.text, nil, nil, nil), Double(last.availableWidth) + 0.01)
        let short = HexTextLayout(title: "Short title", size: size, color: .black)
        XCTAssertFalse(short.truncated)
        XCTAssertEqual(short.lines.count, 1)
        XCTAssertTrue(HexTextLayout(title: "", size: size, color: .black).lines.isEmpty)
    }
}
#endif
