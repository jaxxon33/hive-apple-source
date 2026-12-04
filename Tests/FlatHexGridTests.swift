import XCTest

final class FlatHexGridTests: XCTestCase {
    func testRegularFlatTopRatioAndStaggeredColumns() {
        let layout = FlatHexGridLayout(count: 7, cellWidth: 200, columns: 3, spacing: 10)
        XCTAssertEqual(layout.cellSize.height, 200 * sqrt(3) / 2, accuracy: 0.001)
        XCTAssertEqual(layout.position(at: 0), .zero)
        XCTAssertEqual(layout.position(at: 1).x, 160)
        XCTAssertEqual(layout.position(at: 1).y, (layout.cellSize.height + 10) / 2, accuracy: 0.001)
        XCTAssertEqual(layout.position(at: 2).y, 0)
        XCTAssertEqual(layout.position(at: 3).y, layout.cellSize.height + 10, accuracy: 0.001)
    }

    func testBoundsCoverEveryCellIncludingIncompleteLastColumns() {
        for count in [0, 1, 2, 7, 30] {
            for columns in 1...12 {
                let layout = FlatHexGridLayout(count: count, cellWidth: 250, columns: columns, spacing: 12)
                let bounds = CGRect(origin: .zero, size: layout.size).insetBy(dx: -0.001, dy: -0.001)
                for index in 0..<count {
                    XCTAssertTrue(bounds.contains(CGRect(origin: layout.position(at: index), size: layout.cellSize)),
                                  "Cell \(index) escapes \(count) cells / \(columns) columns")
                }
                if count == 0 { XCTAssertEqual(layout.size, .zero) }
                else {
                    let cells = (0..<count).map { CGRect(origin: layout.position(at: $0), size: layout.cellSize) }
                    XCTAssertEqual(layout.size.width, cells.map(\.maxX).max()!)
                    XCTAssertEqual(layout.size.height, cells.map(\.maxY).max()!)
                }
            }
        }
    }
}
