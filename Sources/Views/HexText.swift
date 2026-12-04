#if HIVE2 && os(macOS)
import AppKit
import CoreText
import SwiftUI

/// Upright lines wrap within the hexagon, rather than inside a rectangle.
struct HexText: NSViewRepresentable {
    let title: String
    let badge: String
    let color: Color

    func makeNSView(context: Context) -> HexTextView { HexTextView() }

    func updateNSView(_ view: HexTextView, context: Context) {
        view.title = title
        view.badge = badge
        view.color = NSColor(color)
        view.needsDisplay = true
    }
}

struct HexTextLayout {
    struct Line {
        let text: CTLine
        let origin: CGPoint
        let availableWidth: CGFloat
    }

    let lines: [Line]
    let truncated: Bool

    /// Use the narrowest cross-section across the entire glyph band. This
    /// keeps ascenders and descenders clear of the diagonals, too.
    static func horizontalRange(size: CGSize, bottom: CGFloat, top: CGFloat) -> ClosedRange<CGFloat> {
        let h = size.height
        guard h > 0 else { return 0...0 }
        func inset(at y: CGFloat) -> CGFloat {
            10 + size.width / 4 * abs(2 * min(h, max(0, y)) / h - 1)
        }
        let inset = max(inset(at: bottom), inset(at: top))
        return inset...max(inset, size.width - inset)
    }

    init(title: String, size: CGSize, color: NSColor) {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        // A cell is a compact preview; paragraph breaks become word spaces.
        let compact = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let text = NSAttributedString(string: compact, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        let ascent = font.ascender
        let descent = -font.descender
        let step = ceil(ascent + descent + 1)
        let topBaseline = size.height - 14 - ascent
        func flow(firstBaseline: CGFloat) -> ([Line], Bool) {
            var baseline = firstBaseline
            var offset = 0
            var result: [Line] = []
            var didTruncate = false
            while offset < text.length && baseline - descent >= 26 {
                let range = Self.horizontalRange(size: size, bottom: baseline - descent, top: baseline + ascent)
                let width = range.upperBound - range.lowerBound
                guard width > 0 else { break }
                let count = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
                guard count > 0 else { break }
                let last = baseline - step - descent < 26
                let line: CTLine
                if last && offset + count < text.length {
                    let tail = text.attributedSubstring(from: NSRange(location: offset, length: text.length - offset))
                    let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
                    line = CTLineCreateTruncatedLine(CTLineCreateWithAttributedString(tail), Double(width), .end, token) ?? token
                    didTruncate = true
                } else {
                    // Typesetter breaks consume a trailing space. Exclude it from
                    // the centered drawing line while still advancing past it.
                    var visibleCount = count
                    let string = text.string as NSString
                    while visibleCount > 0 && string.character(at: offset + visibleCount - 1) == 32 {
                        visibleCount -= 1
                    }
                    line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: visibleCount))
                }
                let flush = CGFloat(CTLineGetPenOffsetForFlush(line, 0.5, Double(width)))
                result.append(Line(text: line, origin: CGPoint(x: range.lowerBound + flush, y: baseline), availableWidth: width))
                offset += count
                if didTruncate { break }
                baseline -= step
            }
            return (result, didTruncate || offset < text.length)
        }
        var baseline = topBaseline
        var layout = flow(firstBaseline: baseline)
        // Reflow after centering: moving a short block changes the widths of
        // its lines. A bounded iteration avoids layout loops at word breaks.
        for _ in 0..<4 {
            guard !layout.0.isEmpty else { break }
            let blockHeight = CGFloat(layout.0.count - 1) * step + ascent + descent
            let slack = max(0, size.height - 14 - 26 - blockHeight)
            let centered = topBaseline - slack / 2
            if abs(centered - baseline) < 0.1 { break }
            baseline = centered
            layout = flow(firstBaseline: baseline)
        }
        lines = layout.0
        truncated = layout.1
    }
}

final class HexTextView: NSView {
    var title = ""
    var badge = ""
    var color = NSColor.labelColor

    // The surrounding SwiftUI button owns clicks and accessibility.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        let layout = HexTextLayout(title: title, size: bounds.size, color: color)
        for line in layout.lines {
            context.textPosition = line.origin
            CTLineDraw(line.text, context)
        }
        let statusAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: color.withAlphaComponent(0.75)
        ]
        let status = NSAttributedString(string: badge, attributes: statusAttributes)
        let line = CTLineCreateWithAttributedString(status)
        let width = max(0, bounds.width / 2 - 20)
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: statusAttributes))
        let fitted = CTLineCreateTruncatedLine(line, Double(width), .end, token) ?? line
        context.textPosition = CGPoint(x: (bounds.width - width) / 2 + CGFloat(CTLineGetPenOffsetForFlush(fitted, 0.5, Double(width))), y: 16)
        CTLineDraw(fitted, context)
    }
}
#endif
