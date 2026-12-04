import Foundation

/// Matches Buzz's speech-bubble palette for a relay identity.
enum AgentColour {
    static func hue(_ pubkey: String) -> Double {
        let identity = pubkey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var hash: UInt32 = 2_166_136_261
        for character in identity.utf16 { hash = (hash ^ UInt32(character)) &* 16_777_619 }
        return (Double(hash % 16) * 360 / 16).rounded()
    }

    static func rgb(hue: Double, saturation: Double, lightness: Double) -> (Double, Double, Double) {
        let h = hue / 60
        let c = (1 - abs(2 * lightness - 1)) * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = lightness - c / 2
        let components: (Double, Double, Double)
        switch h {
        case 0..<1: components = (c, x, 0)
        case 1..<2: components = (x, c, 0)
        case 2..<3: components = (0, c, x)
        case 3..<4: components = (0, x, c)
        case 4..<5: components = (x, 0, c)
        default: components = (c, 0, x)
        }
        return (components.0 + m, components.1 + m, components.2 + m)
    }
}
