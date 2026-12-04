import SwiftUI

/// A message with tables and lists drawn as such. Plain messages (and
/// collapsed previews) keep using `MessageBody` directly.
struct MessageBlocks: View {
    let text: String
    let mentionNames: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownBlocks.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let paragraph):
                    MessageBody(text: MessageText.content(paragraph, mentionNames: mentionNames))
                        .fixedSize(horizontal: false, vertical: true)
                case .list(let ordered, let start, let items):
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(ordered ? "\(start + index)." : "•").foregroundStyle(.secondary)
                                MessageBody(text: MessageText.content(item, mentionNames: mentionNames))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                case .table(let header, let align, let rows):
                    MessageTable(header: header, align: align, rows: rows, mentionNames: mentionNames)
                }
            }
        }
    }
}

private struct MessageTable: View {
    let header: [String]
    let align: [MarkdownBlock.Align]
    let rows: [[String]]
    let mentionNames: [String]

    private func alignment(_ column: Int) -> HorizontalAlignment {
        switch column < align.count ? align[column] : .none {
        case .center: return .center
        case .right: return .trailing
        default: return .leading
        }
    }

    private func cell(_ text: String, column: Int, bold: Bool = false, striped: Bool = false) -> some View {
        Text(MessageText.content(text, mentionNames: mentionNames))
            .bold(bold)
            .monospacedDigit()
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            // Fill the column so a striped row is shaded edge to edge, without gaps between cells.
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment(column), vertical: .center))
            .background(striped ? Color.primary.opacity(0.05) : Color.clear)
            .gridColumnAlignment(alignment(column))
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { column, text in
                        cell(text, column: column, bold: true)
                    }
                }
                Rectangle().fill(Color.primary.opacity(0.35)).frame(height: 2).gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                            cell(text, column: column, striped: index % 2 == 1)
                        }
                    }
                    Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
