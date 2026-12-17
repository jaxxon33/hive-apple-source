import AppKit
import Network
import SwiftUI
import XCTest
@testable import Hive2MacUITestHost

/// The Mac image window in the real (isolated) app, with its own pairing and live local servers.
@MainActor
final class ImageWindowHostedTests: XCTestCase {
    private let root = "root-from-a"
    private let photo = URL(string: "https://relay.example/media/photo-from-a.png")!
    private var store: HiveStore!
    private var a: TestServer!
    private var b: TestServer!
    private var opener: NSWindow?

    override func setUp() async throws {
        store = try XCTUnwrap(HostedTests.store)
        a = try await TestServer.start(image: Self.picture(CGSize(width: 1920, height: 1320)))
        b = try await TestServer.start(image: Self.picture(CGSize(width: 585, height: 1266)))
        try store.selectServer(a.address)
        try store.paired(token: "token-for-a", scope: "triage", label: nil)
    }

    override func tearDown() async throws {
        store.unpairLocally()
        try store.selectServer("")
        imageWindows.forEach { $0.close() }
        opener?.close()
        a.stop(); b.stop()
    }

    func testSwitchingServersClosesTheImageAndNeverAsksTheNewServerForIt() async throws {
        let window = try await openImage()
        let shared = try XCTUnwrap(sharedFile)
        XCTAssertEqual(a.mediaRequests.map(\.authorization), ["Device token-for-a"])

        try store.selectServer(b.address)
        try store.paired(token: "token-for-b", scope: "triage", label: nil)
        try await until("The image window closes") { !window.isVisible }
        XCTAssertNil(viewer(in: window), "The old image is gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.path), "Nothing is left to share")
        try await until("B is in use") { !self.b.requests.isEmpty }
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(a.mediaRequests.count, 1)
        assertNothingOfAReachedB()
    }

    func testDisconnectingClosesTheImageAndRemovesShare() async throws {
        let window = try await openImage()
        let shared = try XCTUnwrap(sharedFile)
        store.unpairLocally()
        try await until("The image window closes") { !window.isVisible }
        XCTAssertNil(viewer(in: window))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.path))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(a.mediaRequests.count, 1, "It is not asked for again without the pairing")
    }

    func testAnImageArrivingAfterASwitchIsDropped() async throws {
        a.holdsImages = true
        try requestWindow()
        try await until("A has the request") { self.a.mediaRequests.count == 1 }
        let window = try XCTUnwrap(imageWindows.first)
        try store.selectServer(b.address)
        a.releaseImages()
        try await until("The image window closes") { !window.isVisible }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(viewer(in: window))
        XCTAssertNil(sharedFile)
        assertNothingOfAReachedB()
    }

    func testAnImageArrivingAfterADisconnectIsDropped() async throws {
        a.holdsImages = true
        try requestWindow()
        try await until("A has the request") { self.a.mediaRequests.count == 1 }
        let window = try XCTUnwrap(imageWindows.first)
        store.unpairLocally()
        a.releaseImages()
        try await until("The image window closes") { !window.isVisible }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(viewer(in: window))
        XCTAssertNil(sharedFile)
    }

    /// Older uploads have no thumbnail, so a second request follows. It must go to the first one's server.
    func testTheThumbnailRetryStaysWithItsServer() async throws {
        a.missingThumbnails = true
        a.holdsImages = true
        let client = store.client
        let load = Task { try await MessageImageLoader.load(from: client, rootId: root, url: photo, thumbnail: true) }
        try await until("A has the request") { self.a.mediaRequests.count == 1 }
        try store.selectServer(b.address)
        a.releaseImages()
        _ = try? await load.value
        XCTAssertEqual(a.mediaRequests.count, 2)
        assertNothingOfAReachedB()
    }

    func testOneToolbarClickOnFitAfterAPinch() async throws {
        let window = try await openImage()
        let view = try XCTUnwrap(viewer(in: window))
        XCTAssertTrue(view.isFitted)
        // SwiftUI describes its buttons only once something like VoiceOver asks.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        defer { NSApp.accessibilitySetValue(false, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")) }
        try await until("The toolbar describes Fit") { self.toolbarEnabled(window, "Fit") != nil }
        XCTAssertEqual(toolbarEnabled(window, "Fit"), false, "Nothing to reset yet")
        for _ in 1...3 {
            let fit = view.magnification
            try await pinch(view, out: 0.8)
            try await until("The pinch ends enlarged") { !view.isFitted }
            XCTAssertGreaterThan(view.magnification, fit)
            try await until("Fit is enabled") { self.toolbarEnabled(window, "Fit") == true }
            try click(window, "Fit")
            try await until("One click fits") { view.isFitted }
            XCTAssertEqual(view.magnification, fit, accuracy: 0.001)
            try await until("Fit is disabled again") { self.toolbarEnabled(window, "Fit") == false }
        }
    }

    // MARK: - The window

    private var imageWindows: [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.title == "Image" } }

    private func requestWindow() throws {
        struct Opener: View {
            @Environment(\.openWindow) private var openWindow
            let request: ImageWindowRequest
            var body: some View { Color.clear.onAppear { openWindow(id: ImageWindowRequest.windowID, value: request) } }
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Opener(request: ImageWindowRequest(rootId: root, url: photo, store: store)))
        window.orderFront(nil)
        opener = window
    }

    private func openImage() async throws -> NSWindow {
        try requestWindow()
        try await until("The image shows") { self.imageWindows.first.flatMap(self.viewer) != nil }
        return try XCTUnwrap(imageWindows.first)
    }

    private func viewer(in window: NSWindow) -> ZoomableImageView? {
        func find(_ view: NSView?) -> ZoomableImageView? {
            guard let view else { return nil }
            return view as? ZoomableImageView ?? view.subviews.lazy.compactMap(find).first
        }
        return find(window.contentView)
    }

    private var sharedFile: URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-photos")
        return try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first
    }

    private func assertNothingOfAReachedB(line: UInt = #line) {
        XCTAssertEqual(b.mediaRequests.count, 0, line: line)
        for request in b.requests {
            XCTAssertFalse(request.path.contains(root) || request.path.contains("photo-from-a"), request.path, line: line)
            XCTAssertNotEqual(request.authorization, "Device token-for-a", line: line)
        }
    }

    private func until(_ what: String, _ condition: @escaping () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw TimedOut(what: what, line: line)
    }

    private struct TimedOut: Error { let what: String; let line: UInt }

    // MARK: - Input

    private func toolbarItem(_ window: NSWindow, _ label: String) throws -> NSView {
        try XCTUnwrap(window.toolbar?.items.first { $0.label == label }?.view, "No \(label) in the toolbar")
    }

    /// What VoiceOver would say about the button.
    private func toolbarEnabled(_ window: NSWindow, _ label: String) -> Bool? {
        let button = (try? toolbarItem(window, label))?.accessibilityChildren()?.first as AnyObject?
        return button?.isAccessibilityEnabled?()
    }

    /// Down and up through the app's event queue in that order, as the window server sends a real click.
    private func click(_ window: NSWindow, _ label: String) throws {
        let item = try toolbarItem(window, label)
        let at = item.convert(CGPoint(x: item.bounds.midX, y: item.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                             pressure: type == .leftMouseDown ? 1 : 0)), atStart: false)
        }
    }

    /// A trackpad pinch as AppKit describes it: began, eight changes, ended.
    private func pinch(_ view: ZoomableImageView, out: Double) async throws {
        for (amount, phase) in [(0, 1)] + Array(repeating: (out / 8, 2), count: 8) + [(0, 4)] as [(Double, Int64)] {
            let event = try XCTUnwrap(CGEvent(source: nil))
            event.type = try XCTUnwrap(CGEventType(rawValue: 29)) // A gesture
            event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 110)), value: 8) // that zooms
            event.setDoubleValueField(try XCTUnwrap(CGEventField(rawValue: 113)), value: amount)
            event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 132)), value: phase)
            let gesture = try XCTUnwrap(NSEvent(cgEvent: event))
            XCTAssertEqual(gesture.type, .magnify)
            view.magnify(with: gesture)
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private static func picture(_ size: CGSize) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }
}

/// A Hive server of a few answers that records what it is asked.
@MainActor
private final class TestServer {
    struct Request { let path: String; let authorization: String? }
    private(set) var requests: [Request] = []
    var mediaRequests: [Request] { requests.filter { $0.path.hasPrefix("/api/triage/media") } }
    var holdsImages = false
    var missingThumbnails = false
    private var held: [() -> Void] = []
    private let listener: NWListener
    private let image: Data
    private(set) var address = ""

    private init(image: Data) throws {
        self.image = image
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start(image: Data) async throws -> TestServer {
        let server = try TestServer(image: image)
        server.listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            MainActor.assumeIsolated { server.read(connection, Data()) }
        }
        server.listener.start(queue: .main)
        for _ in 0..<50 where server.listener.port == nil || server.listener.port == .any { try await Task.sleep(for: .milliseconds(50)) }
        server.address = "http://127.0.0.1:\(try XCTUnwrap(server.listener.port).rawValue)"
        return server
    }

    func stop() { listener.cancel() }

    func releaseImages() {
        holdsImages = false
        held.forEach { $0() }
        held = []
    }

    private func read(_ connection: NWConnection, _ earlier: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, _ in
            MainActor.assumeIsolated {
                let all = earlier + (data ?? Data())
                guard let text = String(data: all, encoding: .utf8), text.contains("\r\n\r\n") else {
                    if done { connection.cancel() } else { self.read(connection, all) }
                    return
                }
                self.answer(text, on: connection)
            }
        }
    }

    private func answer(_ text: String, on connection: NWConnection) {
        let lines = text.components(separatedBy: "\r\n")
        let path = lines[0].split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let authorization = lines.first { $0.lowercased().hasPrefix("authorization:") }?.dropFirst("authorization:".count).trimmingCharacters(in: .whitespaces)
        requests.append(Request(path: path, authorization: authorization))
        func send(_ status: String, _ type: String, _ body: Data) {
            let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
        if path.hasPrefix("/api/triage/media") {
            let missing = missingThumbnails && path.contains("thumb=1")
            let reply = { missing ? send("404 Not Found", "application/json", Data("{}".utf8)) : send("200 OK", "image/png", self.image) }
            if holdsImages { held.append(reply) } else { reply() }
        } else if path.hasPrefix("/api/auth/device") {
            send("200 OK", "application/json", Data(#"{"paired":true,"scope":"triage","label":"Test"}"#.utf8))
        } else {
            send("503 Service Unavailable", "application/json", Data("{}".utf8))
        }
    }
}
