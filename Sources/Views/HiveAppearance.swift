import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Paul (2026-10-30): dark is hard to read outdoors. Dark stays the default;
/// Apple TV is always dark.
enum HiveAppearance: String, CaseIterable, Identifiable {
    case dark, light, system
    static let key = "hiveAppearance"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .system: return "Match system"
        }
    }
    var scheme: ColorScheme? {
        #if os(tvOS)
        return .dark
        #else
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
        #endif
    }
}

extension Color {
    /// A colour that follows the current light or dark appearance.
    init(light: Color, dark: Color) {
        #if canImport(UIKit) && !os(watchOS)
        self.init(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #elseif canImport(AppKit)
        self.init(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #else
        self = dark
        #endif
    }
}

#if os(iOS) || os(macOS)
struct AppearanceSettingsView: View {
    @AppStorage(HiveAppearance.key) private var appearance = HiveAppearance.dark

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Appearance").hiveFont(.headline)
            Picker("Appearance", selection: $appearance) {
                ForEach(HiveAppearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("Light is easier to read outdoors.").hiveFont(.caption).foregroundStyle(.secondary)
        }
    }
}
#endif
