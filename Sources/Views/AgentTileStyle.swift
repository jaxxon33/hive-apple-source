import SwiftUI
import QuartzCore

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
    var selected: Bool?
    var working = false
    var ring: TileRing?
    var accessibilityValue: String {
        let selection = selected.map { $0 ? "Selected" : "Not selected" }
        return [selection, working ? "Working" : nil, ring?.label].compactMap { $0 }.joined(separator: ", ")
    }

    func makeBody(configuration: Configuration) -> some View {
        AgentTileBody(pubkey: pubkey, name: name, selected: selected == true, working: working, ring: ring, pressed: configuration.isPressed) {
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.hiveTextScale) private var scale

    private func color(saturation: Double, lightness: Double) -> Color {
        let rgb = AgentColour.rgb(hue: AgentColour.hue(pubkey), saturation: saturation, lightness: lightness)
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
    private var accent: Color { color(saturation: 0.75, lightness: colorScheme == .dark ? 0.62 : 0.40) }
    private var badgeSize: CGFloat {
        #if os(tvOS)
        return 40
        #else
        return 26 * scale
        #endif
    }
    private var isWorking: Bool { working && enabled }
    private var blocked: Bool { if case .blocked = ring { return true } else { return false } }
    private var initial: String { name.first.map { String($0).uppercased() } ?? "" }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(color(saturation: 0.65, lightness: 0.42)).opacity(blocked ? 0.45 : 1)
                if isWorking { AgentWorkingGlow(.badge(badgeSize)) }
                Text(initial).font(.system(size: badgeSize * 0.48, weight: .bold)).foregroundStyle(.white.opacity(blocked ? 0.45 : 1))
                if let ring { AgentQuotaRing(ring: ring, color: accent).padding(-4) }
            }
            .frame(width: badgeSize, height: badgeSize)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                label().lineLimit(1).minimumScaleFactor(0.75)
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
        .overlay {
            let border = RoundedRectangle(cornerRadius: 10)
            if isWorking {
                // Pulse the inside edge too, even when the scrolling row clips the halo.
                let size = CGSize(width: AgentTile.width(scale: scale), height: AgentTile.height(scale: scale))
                AgentWorkingGlow(.border(size, accent))
                if focused { border.strokeBorder(Color.primary, lineWidth: 1) }
            } else {
                border.stroke(focused ? Color.primary : accent.opacity(selected ? 1 : 0.35), lineWidth: focused || selected ? 2 : 1)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .opacity(enabled ? (pressed ? 0.75 : 1) : 0.5)
        .scaleEffect(focused ? 1.06 : 1)
        .modifier(QuotaHelp(label: ring?.label))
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

/// The ring shows quota used even during activity. Blocked pools stay red.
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

/// White with a dark edge so it shows on any fill. It crosses the ring and
/// sticks out past both edges (Paul, 2026-12-16).
private struct PaceTick: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geometry in
            let radius = min(geometry.size.width, geometry.size.height) / 2
            let outer = radius + 1.5 + 2 // 2 pt past the 3-pt ring's outer edge
            let length: CGFloat = 8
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

/// Animate only the two glow layers, keeping the text, quota and tick still.
private struct AgentWorkingGlow {
    enum Kind {
        case badge(CGFloat)
        case border(CGSize, Color)
    }
    let kind: Kind
    init(_ kind: Kind) { self.kind = kind }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func update(_ view: AgentGlowView) {
        view.update(kind: kind, steady: reduceMotion)
    }
}

#if os(macOS)
extension AgentWorkingGlow: NSViewRepresentable {
    func makeNSView(context: Context) -> AgentGlowView { AgentGlowView(kind: kind) }
    func updateNSView(_ view: AgentGlowView, context: Context) { update(view) }
}
#else
extension AgentWorkingGlow: UIViewRepresentable {
    func makeUIView(context: Context) -> AgentGlowView { AgentGlowView(kind: kind) }
    func updateUIView(_ view: AgentGlowView, context: Context) { update(view) }
}
#endif

private final class AgentGlowView: PlatformLayerView {
    private let glow: CALayer
    private var steady = true

    init(kind: AgentWorkingGlow.Kind) {
        switch kind {
        case .badge:
            let gradient = CAGradientLayer()
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.colors = [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0.85)]
            gradient.locations = [0.48, 1]
            gradient.masksToBounds = true
            glow = gradient
        case .border:
            glow = CALayer()
        }
        super.init(frame: .zero)
        hostLayer.addSublayer(glow)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(kind: AgentWorkingGlow.Kind, steady: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch kind {
        case .badge(let size):
            glow.frame = CGRect(x: 0, y: 0, width: size, height: size)
            glow.cornerRadius = size / 2
        case .border(let size, let accent):
            glow.frame = CGRect(origin: .zero, size: size)
            glow.cornerRadius = 10
            glow.borderWidth = 2
            glow.borderColor = PlatformColor(accent).cgColor
            glow.shadowColor = glow.borderColor
            glow.shadowOpacity = 1
            glow.shadowRadius = 3
            glow.shadowOffset = .zero
        }
        CATransaction.commit()
        self.steady = steady
        animate()
    }

    override func animate() {
        if steady {
            glow.removeAnimation(forKey: "pulse")
            return
        }
        guard glow.animation(forKey: "pulse") == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.35
        pulse.toValue = 1
        pulse.duration = 1.1
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        glow.add(pulse, forKey: "pulse")
    }
}
#endif
