import SwiftUI

/// Mac text size (Paul, 2026-10-11: text looked small on the big m5 monitor).
/// macOS has no Dynamic Type, so the Mac app scales its own fonts; View >
/// Bigger Text / Smaller Text change it. Other platforms keep Dynamic Type.
enum HiveTextScale {
    static let key = "hive2.textScale"
    static let standard: Double = 1.25
    static let range: ClosedRange<Double> = 0.9...2.0
    static func clamped(_ value: Double) -> Double { min(max(value, range.lowerBound), range.upperBound) }
}

private struct HiveTextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var hiveTextScale: CGFloat {
        get { self[HiveTextScaleKey.self] }
        set { self[HiveTextScaleKey.self] = newValue }
    }
}

private struct HiveFontModifier: ViewModifier {
    let style: Font.TextStyle
    var design: Font.Design = .default
    @Environment(\.hiveTextScale) private var scale

    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: Self.macSize(style) * scale, weight: style == .headline ? .bold : .regular, design: design))
        #else
        content.font(.system(style, design: design))
        #endif
    }

    /// macOS point sizes for each text style at 100%.
    static func macSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 26
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline, .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .footnote, .caption, .caption2: return 10
        @unknown default: return 13
        }
    }
}

extension View {
    /// Use instead of `.hiveFont(.caption)` etc. so the Mac text size applies.
    func hiveFont(_ style: Font.TextStyle, design: Font.Design = .default) -> some View {
        modifier(HiveFontModifier(style: style, design: design))
    }

    /// Root of a window: sets the default body size on the Mac.
    @ViewBuilder func hiveTextScale(_ scale: CGFloat) -> some View {
        #if os(macOS)
        self.environment(\.hiveTextScale, scale).font(.system(size: 13 * scale))
        #else
        self
        #endif
    }
}
