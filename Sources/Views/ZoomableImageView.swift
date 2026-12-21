#if HIVE2 && os(macOS)
import AppKit

/// Opens with the whole image in view and keeps it fitted while the window resizes. Pinch,
/// ⌘-scroll, double-click, the toolbar and ⌘+ / ⌘− / ⌘0 zoom. Once enlarged, drag or
/// scroll to move around; there are no scroll bars.
final class ZoomableImageView: NSScrollView {
    static let stepFactor: CGFloat = 1.5
    private(set) var isFitted = true
    var onZoom: (() -> Void)?
    private let imageSize: CGSize
    private var sizedWindow = false

    init(image: CGImage) {
        imageSize = CGSize(width: image.width, height: image.height)
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = false
        hasHorizontalScroller = false
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        // SwiftUI already lays this view out below the toolbar.
        automaticallyAdjustsContentInsets = false
        contentView = CenteringClipView()
        contentView.drawsBackground = false
        documentView = DraggableImageView(image: image, frame: CGRect(origin: .zero, size: imageSize))
        allowsMagnification = true
        NotificationCenter.default.addObserver(self, selector: #selector(pinchEnded),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: self)
        setAccessibilityIdentifier("image-viewer")
        updateFit()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var isAtMaximum: Bool { magnification >= maxMagnification * 0.999 }

    /// The zoom that shows the whole image. A tiny image stops at 4× rather than filling the window with blur.
    private var fitMagnification: CGFloat {
        guard bounds.width > 0, bounds.height > 0 else { return 1 }
        return min(bounds.width / imageSize.width, bounds.height / imageSize.height, 4)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        updateFit()
    }

    /// Keep the limits current, and follow the window while fitted or once it outgrows the zoom.
    private func updateFit() {
        let fit = fitMagnification
        let follows = isFitted || magnification <= fit
        minMagnification = fit
        maxMagnification = max(fit * 8, 4)
        if follows { magnification = fit }
        zoomChanged()
    }

    private func zoomChanged() {
        isFitted = magnification <= minMagnification * 1.001
        (documentView as? DraggableImageView)?.canDrag = !isFitted
        let percent = Int((magnification * 100).rounded())
        setAccessibilityValue(isFitted ? "Fitted, \(percent)%" : "\(percent)%")
        onZoom?()
    }

    func fit() {
        magnification = minMagnification
        zoomChanged()
    }

    /// Zoom about a point in the image, or the middle of what is showing.
    func step(by factor: CGFloat, around point: CGPoint? = nil) {
        let visible = documentVisibleRect
        setMagnification(min(maxMagnification, max(minMagnification, magnification * factor)),
                         centeredAt: point ?? CGPoint(x: visible.midX, y: visible.midY))
        zoomChanged()
    }

    @objc private func pinchEnded() { zoomChanged() }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { return super.scrollWheel(with: event) }
        // A wheel sends whole lines; a trackpad or Magic Mouse sends many small points.
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        step(by: exp(min(0.5, max(-0.5, delta))), around: documentView?.convert(event.locationInWindow, from: nil))
    }

    /// Before the menu bar, where ⌘+ and ⌘− change the text size.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard window?.isKeyWindow == true else { return super.performKeyEquivalent(with: event) }
        // Escape comes through here too: SwiftUI takes the window's keyboard focus, so keyDown may never see it.
        if modifiers.isEmpty, event.keyCode == 53 { window?.performClose(nil); return true }
        guard modifiers.subtracting(.shift) == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "+", "=": step(by: Self.stepFactor)
        case "-": step(by: 1 / Self.stepFactor)
        case "0": fit()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.performClose(nil) } else { super.keyDown(with: event) } // Escape
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !sizedWindow else { return }
        sizedWindow = true
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Open beside a full-screen Hive instead of switching spaces.
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.makeFirstResponder(self)
        // Start at the image's own shape, so there is no empty border, within the screen.
        guard let screen = window.screen ?? NSScreen.main else { return }
        let chrome = window.frame.height - window.contentLayoutRect.height
        let room = CGSize(width: screen.visibleFrame.width * 0.85, height: screen.visibleFrame.height * 0.85 - chrome)
        let scale = min(1, room.width / imageSize.width, room.height / imageSize.height)
        let size = CGSize(width: max(480, imageSize.width * scale), height: max(320, imageSize.height * scale) + chrome)
        window.setFrame(CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2,
                               width: size.width, height: size.height), display: true)
    }
}

/// Keeps an image smaller than the window in the middle instead of the corner.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView?.frame else { return rect }
        if rect.width > document.width { rect.origin.x = document.midX - rect.width / 2 }
        if rect.height > document.height { rect.origin.y = document.midY - rect.height / 2 }
        return rect
    }
}

private final class DraggableImageView: NSView {
    var canDrag = false {
        didSet { if canDrag != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    init(image: CGImage, frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.minificationFilter = .trilinear
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Photo")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if canDrag { addCursorRect(visibleRect, cursor: .openHand) } }

    override func mouseDown(with event: NSEvent) {
        guard let viewer = enclosingScrollView as? ZoomableImageView else { return }
        window?.makeFirstResponder(viewer)
        if event.clickCount == 2 {
            if viewer.isFitted { viewer.step(by: 2.5, around: convert(event.locationInWindow, from: nil)) } else { viewer.fit() }
        } else if canDrag {
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard canDrag, let viewer = enclosingScrollView as? ZoomableImageView else { return }
        let clip = viewer.contentView
        var bounds = clip.bounds
        // Deltas are in screen points, y down; the image may be shown larger or smaller.
        bounds.origin.x -= event.deltaX / viewer.magnification
        bounds.origin.y += event.deltaY / viewer.magnification
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        viewer.reflectScrolledClipView(clip)
    }

    override func mouseUp(with event: NSEvent) {
        if canDrag { NSCursor.openHand.set() }
    }
}

#elseif HIVE2 && os(iOS)
import UIKit

/// The iPhone and iPad photo viewer. Opens with the whole image in view and keeps it fitted
/// when the sheet resizes or the device rotates. Pinch or double-tap to zoom, drag to move
/// around once enlarged, and the toolbar zooms in steps.
final class ZoomableImageView: UIScrollView, UIScrollViewDelegate {
    static let stepFactor: CGFloat = 1.5
    private(set) var isFitted = true
    var onZoom: (() -> Void)?
    private let imageView: UIImageView
    private let imageSize: CGSize
    private var laidOutSize: CGSize = .zero

    init(image: CGImage) {
        imageSize = CGSize(width: image.width, height: image.height)
        imageView = UIImageView(image: UIImage(cgImage: image))
        imageView.frame = CGRect(origin: .zero, size: imageSize)
        super.init(frame: .zero)
        delegate = self
        addSubview(imageView)
        contentSize = imageSize
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        // SwiftUI already lays this view out below the toolbar.
        contentInsetAdjustmentBehavior = .never
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "Photo"
        imageView.accessibilityTraits = .image
        accessibilityIdentifier = "image-viewer"
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var isAtMaximum: Bool { zoomScale >= maximumZoomScale * 0.999 }

    /// The zoom that shows the whole image. A tiny image stops at 4× rather than filling the screen with blur.
    private var fitScale: CGFloat {
        guard bounds.width > 0, bounds.height > 0 else { return 1 }
        return min(bounds.width / imageSize.width, bounds.height / imageSize.height, 4)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize, bounds.width > 0, bounds.height > 0 else { return }
        laidOutSize = bounds.size
        // Keep the limits current, and follow the view while fitted or once it outgrows the zoom.
        let fit = fitScale
        let follows = isFitted || zoomScale <= fit
        minimumZoomScale = fit
        maximumZoomScale = max(fit * 8, 4)
        if follows {
            zoomScale = fit
            centre()
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
        centre()
        zoomChanged()
    }

    /// Keeps an image smaller than the view in the middle instead of the corner.
    private func centre() {
        let shown = CGSize(width: imageSize.width * zoomScale, height: imageSize.height * zoomScale)
        let x = max(0, (bounds.width - shown.width) / 2), y = max(0, (bounds.height - shown.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    private func zoomChanged() {
        isFitted = zoomScale <= minimumZoomScale * 1.001
        let percent = Int((zoomScale * 100).rounded())
        accessibilityValue = isFitted ? "Fitted, \(percent)%" : "\(percent)%"
        onZoom?()
    }

    func fit() { setZoomScale(minimumZoomScale, animated: true) }

    /// Zoom about a point in the image, or the middle of what is showing.
    func step(by factor: CGFloat, around point: CGPoint? = nil) {
        let scale = min(maximumZoomScale, max(minimumZoomScale, zoomScale * factor))
        let middle = point ?? convert(CGPoint(x: bounds.midX, y: bounds.midY), to: imageView)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if isFitted { step(by: 2.5, around: tap.location(in: imageView)) } else { fit() }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centre()
        zoomChanged()
    }
}
#endif
