#if HIVE2 && os(macOS)
import SwiftUI

/// A post image opened in its own window, so it resizes like any Mac window (Paul, 2026-12-16).
struct ImageWindowRequest: Codable, Hashable {
    static let windowID = "post-image"
    let rootId: String
    let url: URL
}

struct ImageWindow: View {
    @EnvironmentObject private var store: HiveStore
    let request: ImageWindowRequest
    @StateObject private var zoom = ImageZoom()
    @State private var image: CGImage?
    @State private var file: URL?
    @State private var failure: String?

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, zoom: zoom)
            } else if let failure {
                Text(failure).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
        .navigationTitle("Image")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom.step(by: 1 / ZoomableImageView.stepFactor) }
                    .disabled(image == nil || zoom.isFitted)
                    .help("Zoom out (⌘−)")
                    .accessibilityIdentifier("image-zoom-out")
                Button("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { zoom.fit() }
                    .disabled(image == nil || zoom.isFitted)
                    .help("Fit to window (⌘0)")
                    .accessibilityIdentifier("image-fit")
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom.step(by: ZoomableImageView.stepFactor) }
                    .disabled(image == nil || zoom.isAtMaximum)
                    .help("Zoom in (⌘+)")
                    .accessibilityIdentifier("image-zoom-in")
                if let file {
                    ShareLink(item: file) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .task(id: "\(request)|\(store.baseURLString)") {
            image = nil; file = nil; failure = nil
            do {
                let loaded = try await MessageImageLoader.load(from: store, rootId: request.rootId, url: request.url, thumbnail: false)
                file = try? PhotoFile.write(loaded.bytes, for: request.url)
                image = loaded.image
            } catch {
                if !Task.isCancelled { failure = MessageImageLoader.message(for: error) }
            }
        }
    }
}

/// Connects the toolbar to the AppKit view that owns the zoom.
final class ImageZoom: ObservableObject {
    @Published fileprivate(set) var isFitted = true
    @Published fileprivate(set) var isAtMaximum = false
    weak var view: ZoomableImageView?

    func step(by factor: CGFloat) { view?.step(by: factor) }
    func fit() { view?.fit() }
}

private struct ZoomableImage: NSViewRepresentable {
    let image: CGImage
    let zoom: ImageZoom

    func makeNSView(context: Context) -> ZoomableImageView {
        let view = ZoomableImageView(image: image)
        zoom.view = view
        view.onZoom = { [weak zoom, weak view] in
            // Layout can report a zoom while SwiftUI is updating; publish afterwards.
            DispatchQueue.main.async {
                guard let zoom, let view else { return }
                if zoom.isFitted != view.isFitted { zoom.isFitted = view.isFitted }
                if zoom.isAtMaximum != view.isAtMaximum { zoom.isAtMaximum = view.isAtMaximum }
            }
        }
        return view
    }

    func updateNSView(_ view: ZoomableImageView, context: Context) {}
}
#endif
