import SwiftUI
import QuartzCore

/// Three moving bars: an agent is working here. Paul (2026-10-09) found a quiet pulse too
/// subtle, so a working card also gets a glowing border (ThreadCardStyle).
struct WorkingBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    #if os(tvOS)
    static let size = CGSize(width: 24, height: 24)
    #else
    static let size = CGSize(width: 14, height: 14)
    #endif

    var body: some View {
        WorkingBarsLayer(steady: reduceMotion, scheme: scheme)
            .frame(width: Self.size.width, height: Self.size.height)
            .accessibilityHidden(true)
    }
}

/// The motion runs in Core Animation. SwiftUI repeatForever animations re-render the view 60
/// times a second; a few of them kept the Mac app near 40% CPU (Paul, 2026-10-12).
private struct WorkingBarsLayer {
    let steady: Bool
    let scheme: ColorScheme

    private func update(_ view: WorkingBarsView) {
        view.colour = colour
        view.steady = steady
    }

    /// Layers keep one fixed colour, so pick it for the app's appearance rather than the system's.
    private var colour: CGColor {
        let ink = PlatformColor(Tone.inFlight.ink)
        #if os(macOS)
        var fixed = ink.cgColor
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { fixed = ink.cgColor }
        return fixed
        #else
        return ink.resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)).cgColor
        #endif
    }
}

#if os(macOS)
extension WorkingBarsLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> WorkingBarsView { WorkingBarsView(frame: .zero) }
    func updateNSView(_ view: WorkingBarsView, context: Context) { update(view) }
}
#else
extension WorkingBarsLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> WorkingBarsView { WorkingBarsView(frame: .zero) }
    func updateUIView(_ view: WorkingBarsView, context: Context) { update(view) }
}
#endif

private final class WorkingBarsView: PlatformLayerView {
    private let bars = (0..<3).map { _ in CALayer() }
    var colour: CGColor? { didSet { bars.forEach { $0.backgroundColor = colour } } }
    var steady = true { didSet { animate() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        bars.forEach(hostLayer.addSublayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let width = bounds.width * 0.18, gap = (bounds.width - 3 * width) / 2
        for (index, bar) in bars.enumerated() {
            let height = bounds.height * (index == 1 ? 0.9 : 0.6)
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            bar.position = CGPoint(x: width / 2 + CGFloat(index) * (width + gap), y: bounds.midY)
            bar.cornerRadius = width / 2
        }
        CATransaction.commit()
    }

    override func animate() {
        for (index, bar) in bars.enumerated() {
            if steady { bar.removeAnimation(forKey: "bars"); continue }
            guard bar.animation(forKey: "bars") == nil else { continue }
            let move = CABasicAnimation(keyPath: "transform.scale.y")
            move.fromValue = 0.45
            move.toValue = 1
            move.duration = 0.6
            move.timeOffset = index == 1 ? 0.6 : 0
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            move.autoreverses = true
            move.repeatCount = .infinity
            move.isRemovedOnCompletion = false
            bar.add(move, forKey: "bars")
        }
    }
}
