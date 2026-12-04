import SwiftUI

/// Hive 2 uses flat-top hexagons; original Hive keeps its pointy-top shape.
struct Hexagon: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        #if HIVE2
        path.move(to: CGPoint(x: rect.minX + w / 4, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + w * 3 / 4, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h / 2))
        path.addLine(to: CGPoint(x: rect.minX + w * 3 / 4, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + w / 4, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + h / 2))
        #else
        path.move(to: CGPoint(x: rect.minX + w / 2, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h / 4))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h * 3 / 4))
        path.addLine(to: CGPoint(x: rect.minX + w / 2, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + h * 3 / 4))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + h / 4))
        #endif
        path.closeSubpath()
        return path
    }
}

enum Tone: String {
    case fresh, backlog, done, inFlight, quiet

    var fill: Color {
        #if HIVE2
        switch self {
        // Light fills are deeper so cells still stand out from a white page in daylight.
        case .fresh: return Color(light: Color(red: 232 / 255, green: 92 / 255, blue: 124 / 255), dark: Color(red: 243 / 255, green: 139 / 255, blue: 168 / 255)) // Buzz UI --danger
        case .backlog: return Color(light: Color(red: 238 / 255, green: 184 / 255, blue: 76 / 255), dark: Color(red: 249 / 255, green: 226 / 255, blue: 175 / 255)) // --warn
        case .done: return Color(light: Color(red: 110 / 255, green: 192 / 255, blue: 98 / 255), dark: Color(red: 166 / 255, green: 227 / 255, blue: 161 / 255)) // --online
        case .inFlight: return Color(light: Color(red: 96 / 255, green: 146 / 255, blue: 240 / 255), dark: Color(red: 137 / 255, green: 180 / 255, blue: 250 / 255))
        case .quiet: return Color(light: Color(red: 208 / 255, green: 212 / 255, blue: 224 / 255), dark: Color(red: 49 / 255, green: 50 / 255, blue: 68 / 255))
        }
        #else
        switch self {
        case .fresh: return Color(red: 0.98, green: 0.89, blue: 0.69)        // warn
        case .backlog: return Color(red: 0.98, green: 0.89, blue: 0.69).opacity(0.35)
        case .inFlight: return Color(red: 0.54, green: 0.86, blue: 0.92).opacity(0.28)
        case .quiet, .done: return Color.white.opacity(0.10)
        }
        #endif
    }

    var text: Color {
        #if HIVE2
        self == .quiet ? Color(light: Color(red: 68 / 255, green: 72 / 255, blue: 96 / 255), dark: Color(red: 180 / 255, green: 188 / 255, blue: 220 / 255)) : Color(red: 30 / 255, green: 30 / 255, blue: 46 / 255) // --ink
        #else
        self == .fresh ? Color(red: 0.12, green: 0.12, blue: 0.18) : .white
        #endif
    }
}

/// A focusable hex cell. Focus lifts and rings it; the Siri Remote moves
/// between cells by geometry, so the offset rows navigate naturally.
struct HexButtonStyle: ButtonStyle {
    let tone: Tone
    var shapedLabel = false
    var working = false

    func makeBody(configuration: Configuration) -> some View {
        HexCellBody(tone: tone, pressed: configuration.isPressed, shapedLabel: shapedLabel, working: working) { configuration.label }
    }
}

private struct HexCellBody<Label: View>: View {
    let tone: Tone
    let pressed: Bool
    let shapedLabel: Bool
    let working: Bool
    @ViewBuilder let label: () -> Label
    @Environment(\.isFocused) private var focused

    var body: some View {
        ZStack {
            Hexagon().fill(tone.fill)
            #if HIVE2
            if working { WorkingHexRing(color: tone.text) }
            #endif
            Hexagon().stroke(focused ? Color.primary : Color.clear, lineWidth: 6)
            #if HIVE2 && (os(macOS) || os(tvOS))
            // Thread labels lay out their own lines across the full hex. Other
            // labels stay inside the flat-top interior and shrink rather than
            // spill past the slanted edges (tvOS text is large).
            GeometryReader { geometry in
                label()
                    .foregroundStyle(tone.text)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .frame(width: geometry.size.width * (shapedLabel ? 1 : 0.66), height: geometry.size.height * (shapedLabel ? 1 : 0.64))
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
            #else
            label()
                .foregroundStyle(tone.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, PlatformLayout.hexLabelInset)
            #endif
        }
        #if HIVE2
        .contentShape(Hexagon())
        #endif
        .scaleEffect(pressed ? 0.95 : (focused ? 1.12 : 1))
        .shadow(color: .black.opacity(focused ? 0.6 : 0), radius: 20, y: 10)
        .zIndex(focused ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Interlocking cells: Hive 2 staggers columns for its flat-top shape.
struct HexGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    var cellWidth: CGFloat = 250
    var columns: Int = 6
    @ViewBuilder let cell: (Item) -> Cell

    private var cellHeight: CGFloat { cellWidth * 1.1547 }

    var body: some View {
        #if HIVE2
        // One identity scope keeps a focused cell alive when activity moves it
        // between rows. Row-scoped ForEach would recreate that button.
        let layout = FlatHexGridLayout(count: items.count, cellWidth: cellWidth,
                                       columns: columns, spacing: PlatformLayout.hexSpacing)
        ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let position = layout.position(at: index)
                cell(item)
                    .frame(width: layout.cellSize.width, height: layout.cellSize.height)
                    .offset(x: position.x, y: position.y)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .padding(.vertical, PlatformLayout.gridVerticalPadding)
        .padding(.horizontal, PlatformLayout.gridPadding)
        #else
        let rows = stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
        VStack(alignment: .leading, spacing: -cellHeight / 4 + PlatformLayout.hexSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: PlatformLayout.hexSpacing) {
                    ForEach(row) { item in
                        cell(item).frame(width: cellWidth, height: cellHeight)
                    }
                }
                .padding(.leading, index.isMultiple(of: 2) ? 0 : (cellWidth + PlatformLayout.hexSpacing) / 2)
            }
        }
        .padding(.vertical, PlatformLayout.gridVerticalPadding)
        .padding(.horizontal, PlatformLayout.gridPadding)
        #endif
    }
}

#if os(iOS) || os(macOS)
/// Pinch the main hive without reflowing cells; drag to explore enlarged content.
struct ZoomableHexGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let cellWidth: CGFloat
    let columns: Int
    var fitsScreen = false
    @ViewBuilder let cell: (Item) -> Cell
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let layout = HiveGridFit(count: items.count, cellWidth: cellWidth, columns: columns,
                                     viewport: geometry.size, fitsScreen: fitsScreen)
            let columns = layout.columns
            let gridWidth = layout.size.width
            let gridHeight = layout.size.height
            let minimum = fitsScreen ? layout.scale : 0.55
            let base = fitsScreen ? layout.scale : 1
            let scale = min(2.5, max(minimum, base * zoom * magnification))
            ScrollView([.horizontal, .vertical]) {
                HexGrid(items: items, cellWidth: cellWidth, columns: columns, cell: cell)
                    .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: gridWidth * scale, height: gridHeight * scale, alignment: .topLeading)
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
            }
            .accessibilityIdentifier("hive-grid")
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($magnification) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        zoom = min(2.5, max(minimum, base * zoom * value.magnification)) / base
                    }
            )
            .accessibilityHint("Pinch to zoom the hive. Drag to scroll.")
        }
    }
}
#endif
