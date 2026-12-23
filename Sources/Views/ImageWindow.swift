#if HIVE2 && os(macOS)
import SwiftUI

/// A post image opened in its own window, so it resizes like any Mac window.
struct ImageWindowRequest: Codable, Hashable {
    static let windowID = "post-image"
    let rootId: String
    let url: URL
    /// The connection the image was opened from. It is only ever asked for there.
    let server: String
    let session: UUID

    @MainActor init(rootId: String, url: URL, store: HiveStore) {
        self.rootId = rootId
        self.url = url
        server = store.baseURLString
        session = store.imageSession
    }

    /// False once the server changed or this device was disconnected, and for a window from an earlier launch.
    @MainActor func isCurrent(in store: HiveStore) -> Bool { session == store.imageSession && server == store.baseURLString }
}

struct ImageWindow: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let request: ImageWindowRequest
    @StateObject private var zoom = ImageZoom()
    @State private var image: CGImage?
    @State private var file: URL?
    @State private var failure: String?
    @State private var tv: ShowOnTVRequest?

    var body: some View {
        let current = request.isCurrent(in: store)
        Group {
            if !current {
                Color.clear
            } else if let image {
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
                    .disabled(!current || image == nil || zoom.isFitted)
                    .help("Zoom out (⌘−)")
                    .accessibilityIdentifier("image-zoom-out")
                Button("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { zoom.fit() }
                    .disabled(!current || image == nil || zoom.isFitted)
                    .help("Fit to window (⌘0)")
                    .accessibilityIdentifier("image-fit")
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom.step(by: ZoomableImageView.stepFactor) }
                    .disabled(!current || image == nil || zoom.isAtMaximum)
                    .help("Zoom in (⌘+)")
                    .accessibilityIdentifier("image-zoom-in")
                if current, !store.displays.isEmpty {
                    Button("Show on TV", systemImage: "tv") { tv = ShowOnTVRequest(rootId: request.rootId, items: [.image(request.url)]) }
                        .help("Show on TV")
                        .accessibilityIdentifier("image-show-on-tv")
                }
                if current, let file {
                    ShareLink(item: file) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .showsOnTV($tv)
        .task(id: current) {
            tv = nil
            image = nil; file = nil; failure = nil
            guard current, let server = URL(string: request.server) else { return dismiss() }
            do {
                let loaded = try await MessageImageLoader.load(from: HiveClient(baseURL: server), rootId: request.rootId, url: request.url, thumbnail: false)
                // It may arrive after a switch or a disconnect.
                guard !Task.isCancelled, request.isCurrent(in: store) else { return }
                file = try? PhotoFile.write(loaded.bytes, for: request.url)
                image = loaded.image
            } catch {
                if !Task.isCancelled, request.isCurrent(in: store) { failure = MessageImageLoader.message(for: error) }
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
