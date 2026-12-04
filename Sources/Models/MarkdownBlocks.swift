import Foundation

/// Block-level Markdown in a message: GitHub-style tables and bullet/numbered
/// lists. Everything else stays a paragraph with its whitespace. Cells and
/// items are still plain text for the inline renderer. Same rules as
/// hive-linux `blocks()` in src/lib/text.ts.
enum MarkdownBlock: Equatable {
    enum Align: Equatable { case left, center, right, none }
    case paragraph(String)
    case table(header: [String], align: [Align], rows: [[String]])
    case list(ordered: Bool, start: Int, items: [String])
}

enum MarkdownBlocks {
    private static let rule = try! NSRegularExpression(pattern: #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#)
    private static let bullet = try! NSRegularExpression(pattern: #"^\s{0,3}[-*•]\s+(.*)$"#)
    private static let numbered = try! NSRegularExpression(pattern: #"^\s{0,3}(\d{1,9})[.)]\s+(.*)$"#)

    private static func groups(_ regex: NSRegularExpression, _ line: String) -> [String]? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: line).map { String(line[$0]) } ?? ""
        }
    }

    /// Cells of a table row (outer pipes optional; `\|` stays a pipe).
    static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
        var out: [String] = []
        var current = ""
        var previous: Character?
        for character in s {
            if character == "|" && previous != "\\" {
                out.append(current)
                current = ""
            } else {
                current.append(character)
            }
            previous = character
        }
        out.append(current)
        return out.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
    }

    private static func isRow(_ line: String) -> Bool {
        line.contains("|") && !line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func align(_ cell: String) -> MarkdownBlock.Align {
        switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
        case (true, true): return .center
        case (false, true): return .right
        case (true, false): return .left
        default: return .none
        }
    }

    /// Whether `text` has anything beyond plain paragraphs (the cheap path skips the block view).
    static func hasBlocks(_ text: String) -> Bool {
        parse(text).contains { if case .paragraph = $0 { return false } else { return true } }
    }

    static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: "\n")
        var out: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flush() {
            let joined = paragraph.joined(separator: "\n").trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.paragraph(joined)) }
            paragraph = []
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if isRow(line), i + 1 < lines.count, lines[i + 1].contains("-"),
               groups(rule, lines[i + 1]) != nil {
                let header = cells(line)
                let ruleCells = cells(lines[i + 1])
                if ruleCells.count == header.count {
                    flush()
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count, isRow(lines[i]) {
                        let row = cells(lines[i])
                        rows.append((0..<header.count).map { $0 < row.count ? row[$0] : "" })
                        i += 1
                    }
                    out.append(.table(header: header, align: ruleCells.map(align), rows: rows))
                    continue
                }
            }
            let bulletMatch = groups(bullet, line)
            let numberMatch = groups(numbered, line)
            if bulletMatch != nil || numberMatch != nil {
                flush()
                let ordered = bulletMatch == nil
                let start = numberMatch.flatMap { Int($0[0]) } ?? 1
                var items: [String] = []
                while i < lines.count {
                    if ordered, let m = groups(numbered, lines[i]) { items.append(m[1]) }
                    else if !ordered, let m = groups(bullet, lines[i]) { items.append(m[0]) }
                    else { break }
                    i += 1
                }
                out.append(.list(ordered: ordered, start: start, items: items))
                continue
            }
            paragraph.append(line)
            i += 1
        }
        flush()
        return out
    }
}
