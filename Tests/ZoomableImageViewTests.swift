#if os(macOS)
import AppKit
import XCTest

/// The Mac image viewer in a real window, driven with real AppKit events.
@MainActor
final class ZoomableImageViewTests: XCTestCase {
    /// The shapes of the wide and tall images in the original report (2026-12-16).
    private let wide = CGSize(width: 1920, height: 1320)
    private let tall = CGSize(width: 585, height: 1266)
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        super.tearDown()
    }

    func testOpensWithTheWholeImageCentredInTheWindow() {
        for size in [wide, tall] {
            let view = open(size)
            assertWholeImageShows(view, size)
            XCTAssertTrue(view.isFitted)
            XCTAssertFalse(view.hasVerticalScroller || view.hasHorizontalScroller)
            attach(view, "fit \(Int(size.width))x\(Int(size.height))")
        }
    }

    func testWindowTakesTheImageShapeWithinTheScreen() throws {
        for size in [wide, tall] {
            let view = open(size, resize: nil)
            let visible = try XCTUnwrap(view.window?.screen ?? NSScreen.main).visibleFrame
            let content = view.bounds.size
            XCTAssertLessThanOrEqual(content.width, visible.width)
            XCTAssertLessThanOrEqual(content.height, visible.height)
            if content.width > 480 {
                XCTAssertEqual(content.width / content.height, size.width / size.height, accuracy: 0.02)
            }
        }
    }

    func testResizingTheWindowKeepsTheImageFitted() {
        for size in [wide, tall] {
            let view = open(size)
            for window in [CGSize(width: 500, height: 900), CGSize(width: 1300, height: 420), CGSize(width: 1000, height: 800)] {
                view.window?.setContentSize(window)
                view.window?.layoutIfNeeded()
                XCTAssertTrue(view.isFitted)
                assertWholeImageShows(view, size)
            }
        }
    }

    func testButtonsZoomAboutTheMiddleAndFitResets() {
        for size in [wide, tall] {
            let view = open(size)
            let fit = view.magnification
            view.step(by: ZoomableImageView.stepFactor)
            view.step(by: ZoomableImageView.stepFactor)
            XCTAssertEqual(view.magnification, fit * 2.25, accuracy: 0.001)
            XCTAssertFalse(view.isFitted)
            XCTAssertEqual(view.documentVisibleRect.midX, size.width / 2, accuracy: 2)
            XCTAssertEqual(view.documentVisibleRect.midY, size.height / 2, accuracy: 2)
            attach(view, "zoomed \(Int(size.width))x\(Int(size.height))")
            view.fit()
            XCTAssertTrue(view.isFitted)
            assertWholeImageShows(view, size)
            for _ in 0..<20 { view.step(by: ZoomableImageView.stepFactor) }
            XCTAssertTrue(view.isAtMaximum)
            for _ in 0..<20 { view.step(by: 1 / ZoomableImageView.stepFactor) }
            XCTAssertTrue(view.isFitted)
        }
    }

    func testZoomSurvivesASmallResizeAndRefitsOnceTheWindowOutgrowsIt() {
        let view = open(wide)
        view.step(by: 1.2)
        let zoomed = view.magnification
        view.window?.setContentSize(CGSize(width: 820, height: 620))
        XCTAssertEqual(view.magnification, zoomed, accuracy: 0.001)
        view.window?.setContentSize(CGSize(width: 1300, height: 900))
        XCTAssertTrue(view.isFitted)
        assertWholeImageShows(view, wide)
    }

    func testDragMovesAnEnlargedImageAndStopsAtItsEdge() throws {
        let view = open(wide)
        let fitted = view.documentVisibleRect
        try drag(view, by: CGVector(dx: 120, dy: 60))
        XCTAssertEqual(view.documentVisibleRect, fitted, "A fitted image has nowhere to go")

        view.step(by: 4)
        let before = view.documentVisibleRect
        try drag(view, by: CGVector(dx: 100, dy: 50))
        let after = view.documentVisibleRect
        XCTAssertEqual(after.minX, before.minX - 100 / view.magnification, accuracy: 1)
        XCTAssertEqual(after.minY, before.minY + 50 / view.magnification, accuracy: 1, "Content follows the pointer down")
        try drag(view, by: CGVector(dx: 9000, dy: 9000))
        XCTAssertEqual(view.documentVisibleRect.minX, 0, accuracy: 1)
        XCTAssertEqual(view.documentVisibleRect.maxY, wide.height, accuracy: 1)
    }

    func testDoubleClickZoomsInThenFits() throws {
        let view = open(tall)
        let target = try XCTUnwrap(view.documentView)
        target.mouseDown(with: try mouse(.leftMouseDown, view, clicks: 2))
        XCTAssertFalse(view.isFitted)
        target.mouseDown(with: try mouse(.leftMouseDown, view, clicks: 2))
        XCTAssertTrue(view.isFitted)
    }

    func testCommandKeysZoomInsteadOfChangingTextSize() throws {
        let view = open(wide)
        let fit = view.magnification
        XCTAssertTrue(view.performKeyEquivalent(with: try key("=")))
        XCTAssertEqual(view.magnification, fit * ZoomableImageView.stepFactor, accuracy: 0.001)
        XCTAssertTrue(view.performKeyEquivalent(with: try key("-")))
        XCTAssertTrue(view.isFitted)
        _ = view.performKeyEquivalent(with: try key("="))
        XCTAssertTrue(view.performKeyEquivalent(with: try key("0")))
        XCTAssertTrue(view.isFitted)
    }

    func testEscapeClosesTheWindowEvenWithoutKeyboardFocus() throws {
        let window = try XCTUnwrap(open(wide).window)
        let closing = CloseWatcher()
        window.delegate = closing
        window.makeFirstResponder(nil) // SwiftUI leaves the image window like this.
        window.sendEvent(try key("\u{1b}", code: 53, modifiers: []))
        XCTAssertEqual(closing.asked, 1)
    }

    // MARK: - Helpers

    private func open(_ size: CGSize, resize: CGSize? = CGSize(width: 800, height: 600)) -> ZoomableImageView {
        let view = ZoomableImageView(image: picture(size))
        let window = KeyWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 500),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        if let resize { window.setContentSize(resize) }
        window.layoutIfNeeded()
        windows.append(window)
        return view
    }

    private func assertWholeImageShows(_ view: ZoomableImageView, _ size: CGSize, line: UInt = #line) {
        let visible = view.documentVisibleRect.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(visible.contains(CGRect(origin: .zero, size: size)), "\(visible) hides part of \(size)", line: line)
        XCTAssertEqual(view.contentView.bounds.midX, size.width / 2, accuracy: 1, line: line)
        XCTAssertEqual(view.contentView.bounds.midY, size.height / 2, accuracy: 1, line: line)
        let shown = CGSize(width: size.width * view.magnification, height: size.height * view.magnification)
        XCTAssertTrue(abs(shown.width - view.bounds.width) < 1 || abs(shown.height - view.bounds.height) < 1,
                      "Fit should reach the window edge: \(shown) in \(view.bounds.size)", line: line)
    }

    private func drag(_ view: ZoomableImageView, by delta: CGVector) throws {
        let target = try XCTUnwrap(view.documentView)
        target.mouseDown(with: try mouse(.leftMouseDown, view, clicks: 1))
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: .zero, mouseButton: .left))
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.dx))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.dy))
        target.mouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        target.mouseUp(with: try mouse(.leftMouseUp, view, clicks: 1))
    }

    private func mouse(_ type: NSEvent.EventType, _ view: ZoomableImageView, clicks: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: view.bounds.midX, y: view.bounds.midY), modifierFlags: [],
                                         timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                         eventNumber: 0, clickCount: clicks, pressure: 1))
    }

    private func key(_ characters: String, code: UInt16 = 0, modifiers: NSEvent.ModifierFlags = .command) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    /// A numbered grid, so a crop or a flip shows in the attached screenshots.
    private func picture(_ size: CGSize) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let cell = CGSize(width: size.width / 6, height: size.height / 6)
        for row in 0..<6 {
            for column in 0..<6 {
                let rect = CGRect(x: CGFloat(column) * cell.width, y: CGFloat(5 - row) * cell.height, width: cell.width, height: cell.height)
                NSColor(calibratedHue: CGFloat(row * 6 + column) / 36, saturation: 0.6, brightness: 0.8, alpha: 1).setFill()
                rect.fill()
                ("\(row * 6 + column + 1)" as NSString).draw(at: CGPoint(x: rect.minX + 12, y: rect.maxY - 48),
                                                            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 36)])
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private func attach(_ view: NSView, _ name: String) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private final class CloseWatcher: NSObject, NSWindowDelegate {
    var asked = 0
    func windowShouldClose(_ sender: NSWindow) -> Bool { asked += 1; return false }
}

/// Key without taking over the screen, so the tests also run on a locked Mac.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
#endif
