import Foundation

/// Choose the largest cells that let the whole hive fit the available viewport.
/// Zoom is applied afterwards, so pinching never rearranges the cells.
struct HiveGridFit {
    let columns: Int
    let size: CGSize
    let scale: CGFloat

    init(count: Int, cellWidth: CGFloat, columns: Int, viewport: CGSize, fitsScreen: Bool) {
        func dimensions(_ columns: Int) -> CGSize {
            #if HIVE2
            let layout = FlatHexGridLayout(count: count, cellWidth: cellWidth,
                                           columns: columns, spacing: PlatformLayout.hexSpacing)
            return CGSize(width: layout.size.width + 2 * PlatformLayout.gridPadding,
                          height: layout.size.height + 2 * PlatformLayout.gridVerticalPadding)
            #else
            let rows = max(1, (count + columns - 1) / columns)
            let width = CGFloat(min(columns, max(1, count))) * (cellWidth + PlatformLayout.hexSpacing)
                - PlatformLayout.hexSpacing
                + (rows > 1 ? (cellWidth + PlatformLayout.hexSpacing) / 2 : 0)
                + 2 * PlatformLayout.gridPadding
            let height = cellWidth * 1.1547
            return CGSize(width: width, height: CGFloat(rows) * height
                          + CGFloat(rows - 1) * (-height / 4 + PlatformLayout.hexSpacing)
                          + 2 * PlatformLayout.gridVerticalPadding)
            #endif
        }
        func fit(_ size: CGSize) -> CGFloat {
            min(1, max(1, viewport.width) / size.width, max(1, viewport.height) / size.height)
        }
        var chosen = max(1, columns)
        if fitsScreen {
            chosen = 1
            for candidate in 1...max(1, count) {
                if fit(dimensions(candidate)) > fit(dimensions(chosen)) { chosen = candidate }
            }
        }
        self.columns = chosen
        self.size = dimensions(chosen)
        self.scale = fitsScreen ? fit(size) : 1
    }
}
