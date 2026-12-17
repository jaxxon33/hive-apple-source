import SwiftUI

/// The colour of what a thread or project needs (see AttentionState).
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

    /// What the colour means, for VoiceOver.
    var label: String { AttentionState(rawValue: rawValue)?.label ?? AttentionState.fresh.label }

    /// The same colour as text or a symbol on a card; darker on a light page so it stays readable.
    /// The dark values repeat `fill`'s: a light/dark colour inside another follows the system, not the app.
    var ink: Color {
        func pair(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
            Color(light: Color(red: light.0 / 255, green: light.1 / 255, blue: light.2 / 255),
                  dark: Color(red: dark.0 / 255, green: dark.1 / 255, blue: dark.2 / 255))
        }
        switch self {
        case .fresh: return pair((185, 43, 75), (243, 139, 168))
        case .backlog: return pair((158, 107, 0), (249, 226, 175))
        case .done: return pair((45, 116, 35), (166, 227, 161))
        case .inFlight: return pair((31, 91, 196), (137, 180, 250))
        case .quiet: return .secondary
        }
    }
}
