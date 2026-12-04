#if HIVE2 && os(tvOS)
import SwiftUI
import ImageIO
import UIKit

/// No media host receives a device token: the configured Hive API returns bytes.
struct TVScreenshot: View {
    @EnvironmentObject private var store: HiveStore
    let rootId: String
    let url: URL
    var thumbnail = true
    @State private var image: UIImage?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                if thumbnail {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel("Screenshot preview")
                        .accessibilityIdentifier("screenshot-loaded-\(url.lastPathComponent)")
                } else {
                    ScreenshotSurface(image: image)
                }
            } else if let failure {
                VStack(spacing: 12) {
                    Text(failure).hiveFont(.caption)
                    if !thumbnail { Button("Retry") { attempt += 1 } }
                }
                .accessibilityIdentifier("screenshot-error")
            } else {
                ProgressView("Loading screenshot…")
            }
        }
        .task(id: "\(rootId)|\(url.absoluteString)|\(thumbnail)|\(store.baseURLString)|\(attempt)") {
            image = nil; failure = nil
            do {
                var bytes: Data
                do { bytes = try await store.client.image(rootId: rootId, url: url, thumbnail: thumbnail) }
                catch let error as APIError where thumbnail && error.status == 404 {
                    bytes = try await store.client.image(rootId: rootId, url: url, thumbnail: false)
                }
                try Task.checkCancellation()
                guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: thumbnail ? 720 : 4096,
                      ] as CFDictionary) else { throw APIError(status: 0, message: "This image format could not be displayed.") }
                image = UIImage(cgImage: decoded)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled {
                    failure = (error as? APIError)?.status == 401 ? "Pair this TV in Settings to view screenshots." : "Screenshot unavailable. Open it to retry."
                }
            }
        }
    }
}

struct TVScreenshotViewer: View {
    let rootId: String
    let url: URL
    var body: some View {
        VStack(spacing: 12) {
            Text("Select to zoom. Swipe or use arrows to pan. Back returns to the post.")
                .hiveFont(.caption).foregroundStyle(.secondary)
            TVScreenshot(rootId: rootId, url: url, thumbnail: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(40).background(Color.black)
    }
}

private struct ScreenshotSurface: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> ScreenshotScrollView { ScreenshotScrollView() }
    func updateUIView(_ view: ScreenshotScrollView, context: Context) { view.picture.image = image }
}

private final class ScreenshotScrollView: UIScrollView, UIScrollViewDelegate {
    let picture = UIImageView()
    override var canBecomeFocused: Bool { true }
    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1; maximumZoomScale = 4
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        accessibilityIdentifier = "screenshot-reader"
        accessibilityLabel = "Screenshot"
        accessibilityValue = "Zoom 1×"
        panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1 { picture.frame = bounds; contentSize = bounds.size }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let press = presses.first else { return }
        if press.type == .select {
            let scale: CGFloat = zoomScale < 1.5 ? 2 : (zoomScale < 3 ? 4 : 1)
            setZoomScale(scale, animated: true)
            accessibilityValue = "Zoom \(Int(scale))×"
            return
        }
        var offset = contentOffset
        switch press.type {
        case .upArrow: offset.y -= bounds.height * 0.5
        case .downArrow: offset.y += bounds.height * 0.5
        case .leftArrow: offset.x -= bounds.width * 0.5
        case .rightArrow: offset.x += bounds.width * 0.5
        default: super.pressesBegan(presses, with: event); return
        }
        offset.x = min(max(0, contentSize.width - bounds.width), max(0, offset.x))
        offset.y = min(max(0, contentSize.height - bounds.height), max(0, offset.y))
        setContentOffset(offset, animated: true)
    }
}
#endif
