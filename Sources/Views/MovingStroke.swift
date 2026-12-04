#if HIVE2
import SwiftUI
import QuartzCore

/// A stroked path whose motion runs in Core Animation, so it costs the app no
/// CPU per frame. SwiftUI repeatForever animations re-render the view 60 times
/// a second; a few working rings kept the Mac app near 40% CPU (Paul, 2026-10-12).
struct MovingStroke: View {
    enum Motion { case dashes(pattern: [CGFloat], travel: CGFloat, period: Double), spin(period: Double) }
    let path: (CGRect) -> Path
    let color: Color
    var lineWidth: CGFloat
    var trim: CGFloat = 1
    let motion: Motion

    var body: some View {
        MovingStrokeRepresentable(spec: self)
    }
}

final class MovingStrokeView: PlatformLayerView {
    private let shape = CAShapeLayer()
    var spec: MovingStroke? { didSet { configure() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        hostLayer.addSublayer(shape)
        shape.fillColor = nil
        shape.lineCap = .round
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configure() {
        guard let spec else { return }
        shape.strokeColor = PlatformColor(spec.color).cgColor
        shape.lineWidth = spec.lineWidth
        shape.strokeEnd = spec.trim
        if case let .dashes(pattern, _, _) = spec.motion { shape.lineDashPattern = pattern.map { NSNumber(value: Double($0)) } }
        layoutShape()
        animate()
    }

    func layoutShape() {
        guard let spec else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.bounds = CGRect(origin: .zero, size: bounds.size)
        shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
        shape.path = spec.path(CGRect(origin: .zero, size: bounds.size)).cgPath
        CATransaction.commit()
    }

    func animate() {
        guard let spec, shape.animation(forKey: "motion") == nil else { return }
        let animation: CABasicAnimation
        switch spec.motion {
        case let .dashes(_, travel, period):
            animation = CABasicAnimation(keyPath: "lineDashPhase")
            animation.fromValue = 0; animation.toValue = -travel; animation.duration = period
        case let .spin(period):
            animation = CABasicAnimation(keyPath: "transform.rotation.z")
            // Clockwise on screen: macOS layers have y pointing up.
            #if os(macOS)
            animation.fromValue = 0; animation.toValue = -2 * Double.pi
            #else
            animation.fromValue = 0; animation.toValue = 2 * Double.pi
            #endif
            animation.duration = period
        }
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        shape.add(animation, forKey: "motion")
    }
}

#if os(macOS)
class PlatformLayerView: NSView {
    override init(frame: CGRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    var hostLayer: CALayer { layer! }
    override func layout() { super.layout(); (self as? MovingStrokeView)?.layoutShape() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); (self as? MovingStrokeView)?.animate() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
typealias PlatformColor = NSColor
private struct MovingStrokeRepresentable: NSViewRepresentable {
    let spec: MovingStroke
    func makeNSView(context: Context) -> MovingStrokeView { MovingStrokeView(frame: .zero) }
    func updateNSView(_ view: MovingStrokeView, context: Context) { view.spec = spec }
}
#else
class PlatformLayerView: UIView {
    override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    var hostLayer: CALayer { layer }
    override func layoutSubviews() { super.layoutSubviews(); (self as? MovingStrokeView)?.layoutShape() }
    override func didMoveToWindow() { super.didMoveToWindow(); (self as? MovingStrokeView)?.animate() }
}
typealias PlatformColor = UIColor
private struct MovingStrokeRepresentable: UIViewRepresentable {
    let spec: MovingStroke
    func makeUIView(context: Context) -> MovingStrokeView { MovingStrokeView(frame: .zero) }
    func updateUIView(_ view: MovingStrokeView, context: Context) { view.spec = spec }
}
#endif
#endif
