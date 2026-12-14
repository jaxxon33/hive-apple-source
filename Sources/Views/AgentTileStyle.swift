import SwiftUI

/// Every agent tile is the same size so a row of them reads as a grid
/// (Paul, 2026-10-11). Containers use `width` to lay them out.
enum AgentTile {
    static func width(scale: CGFloat = 1) -> CGFloat {
        #if os(tvOS)
        return 252
        #else
        return 140 * scale
        #endif
    }
    static func height(scale: CGFloat = 1) -> CGFloat {
        #if os(tvOS)
        return 76
        #else
        return 46 * scale
        #endif
    }
    /// A wrapping grid column for same-size tiles.
    static func columns(scale: CGFloat = 1) -> [GridItem] {
        [GridItem(.adaptive(minimum: width(scale: scale), maximum: width(scale: scale)), spacing: 8)]
    }
}

#if HIVE2
struct AgentTileStyle: ButtonStyle {
    let pubkey: String
    var name = ""
    var selected = false
    var working = false
    var ring: TileRing?
    func makeBody(configuration: Configuration) -> some View {
        AgentTileBody(pubkey: pubkey, name: name, selected: selected, working: working, ring: ring, pressed: configuration.isPressed) {
            configuration.label
        }
    }
}

private struct AgentTileBody<Label: View>: View {
    let pubkey: String
    let name: String
    let selected: Bool
    let working: Bool
    let ring: TileRing?
    let pressed: Bool
    @ViewBuilder let label: () -> Label
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.hiveTextScale) private var scale

    private func color(saturation: Double, lightness: Double) -> Color {
        let rgb = AgentColour.rgb(hue: AgentColour.hue(pubkey), saturation: saturation, lightness: lightness)
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
    private var accent: Color { Color(light: color(saturation: 0.75, lightness: 0.40), dark: color(saturation: 0.75, lightness: 0.62)) }
    private var badgeSize: CGFloat {
        #if os(tvOS)
        return 40
        #else
        return 26 * scale
        #endif
    }
    private var isWorking: Bool { working && enabled }
    // The working spinner takes the ring's place while the agent works.
    private var quota: TileRing? { working ? nil : ring }
    private var blocked: Bool { if case .blocked = quota { return true } else { return false } }
    private var initial: String { name.first.map { String($0).uppercased() } ?? "" }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(color(saturation: 0.65, lightness: 0.42)).opacity(blocked ? 0.45 : 1)
                Text(initial).font(.system(size: badgeSize * 0.48, weight: .bold)).foregroundStyle(.white.opacity(blocked ? 0.45 : 1))
                if isWorking { AgentWorkingRing(color: accent).padding(-4) }
                else if let quota { AgentQuotaRing(ring: quota, color: accent).padding(-4) }
            }
            .frame(width: badgeSize, height: badgeSize)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                label().lineLimit(1).minimumScaleFactor(0.75)
                // Paul (2026-10-11): activity reads as a spinning ring and a word, not a glow.
                if isWorking {
                    Text("working").hiveFont(.caption2).foregroundStyle(accent).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(accent).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: AgentTile.width(scale: scale), height: AgentTile.height(scale: scale))
        .foregroundStyle(Color.primary)
        .background(color(saturation: 0.55, lightness: 0.40).opacity(selected ? 0.45 : 0.16), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused ? Color.primary : accent.opacity(selected ? 1 : 0.35), lineWidth: focused || selected ? 2 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .opacity(enabled ? (pressed ? 0.75 : 1) : 0.5)
        .scaleEffect(focused ? 1.06 : 1)
        .modifier(QuotaHelp(label: quota?.label))
    }
}

/// Hover (Mac) or press and hold (iPhone, iPad) shows the quota and when it resets.
private struct QuotaHelp: ViewModifier {
    let label: String?
    func body(content: Content) -> some View {
        if let label {
            #if os(iOS)
            content.contextMenu { Text(label) }
            #elseif os(macOS)
            content.help(label)
            #else
            content
            #endif
        } else {
            content
        }
    }
}

/// Idle, the ring fills with the pool's quota used in the agent's own colour,
/// like the working spinner (Paul, 2026-12-13/14); red while the pool is blocked.
/// A white tick marks how far through the window we are, like the Quota
/// Monitor bars: fill short of the tick means spare quota.
private struct AgentQuotaRing: View {
    let ring: TileRing
    let color: Color
    var body: some View {
        ZStack {
            switch ring {
            case .used(let fraction, let pace, _):
                Circle().stroke(color.opacity(0.25), lineWidth: 3)
                Circle().trim(from: 0, to: fraction).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                if let pace { PaceTick(fraction: pace) }
            case .blocked:
                Circle().stroke(Color.red, lineWidth: 3)
            }
        }
    }
}

/// White with a dark edge so it shows on any fill. It runs from just inside the
/// ring to the ring's outer edge, never past it (Paul, 2026-12-14).
private struct PaceTick: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geometry in
            let radius = min(geometry.size.width, geometry.size.height) / 2
            let outer = radius + 1.5 // the 3-pt ring's outer edge
            let length: CGFloat = 6
            Rectangle().fill(Color.white)
                .frame(width: 2, height: length)
                .overlay(Rectangle().stroke(Color.black.opacity(0.8), lineWidth: 0.75))
                .offset(y: -(outer - length / 2))
                .rotationEffect(.degrees(360 * min(1, max(0, fraction))))
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// A short arc running round the agent's badge; Reduce Motion keeps a full ring.
private struct AgentWorkingRing: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: 3)
            if reduceMotion {
                Circle().stroke(color, lineWidth: 3)
            } else {
                // Spins in Core Animation; no per-frame app CPU (2026-10-12).
                MovingStroke(path: { Circle().path(in: $0) }, color: color, lineWidth: 3, trim: 0.3, motion: .spin(period: 1))
            }
        }
    }
}
#endif
