import Foundation

/// Regular flat-top cells interlock in vertically staggered columns.
struct FlatHexGridLayout {
    let columns: Int
    let cellSize: CGSize
    let size: CGSize
    private let horizontalStep: CGFloat
    private let verticalStep: CGFloat

    init(count: Int, cellWidth: CGFloat, columns: Int, spacing: CGFloat) {
        self.columns = max(1, columns)
        cellSize = CGSize(width: cellWidth, height: cellWidth * sqrt(3) / 2)
        horizontalStep = cellWidth * 0.75 + spacing
        verticalStep = cellSize.height + spacing
        var right: CGFloat = 0
        var bottom: CGFloat = 0
        for index in 0..<max(0, count) {
            let column = index % self.columns
            let x = CGFloat(column) * horizontalStep
            let y = CGFloat(index / self.columns) * verticalStep
                + (column.isMultiple(of: 2) ? 0 : verticalStep / 2)
            right = max(right, x + cellSize.width)
            bottom = max(bottom, y + cellSize.height)
        }
        size = CGSize(width: right, height: bottom)
    }

    func position(at index: Int) -> CGPoint {
        let column = index % columns
        return CGPoint(x: CGFloat(column) * horizontalStep,
                       y: CGFloat(index / columns) * verticalStep
                       + (column.isMultiple(of: 2) ? 0 : verticalStep / 2))
    }
}
