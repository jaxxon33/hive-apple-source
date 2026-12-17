import SwiftUI
import QuartzCore

/// A view that only hosts Core Animation layers and never takes a click.
#if os(macOS)
class PlatformLayerView: NSView {
    override init(frame: CGRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func animate() {}
    func layoutLayers() {}
    var hostLayer: CALayer { layer! }
    override func layout() { super.layout(); layoutLayers() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); animate() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
typealias PlatformColor = NSColor
#else
class PlatformLayerView: UIView {
    override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func animate() {}
    func layoutLayers() {}
    var hostLayer: CALayer { layer }
    override func layoutSubviews() { super.layoutSubviews(); layoutLayers() }
    override func didMoveToWindow() { super.didMoveToWindow(); animate() }
}
typealias PlatformColor = UIColor
#endif
