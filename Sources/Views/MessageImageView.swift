#if HIVE2 && !os(tvOS)
import SwiftUI
import ImageIO
#if os(iOS)
import Photos
#endif

/// Photo previews in posts on iPhone, iPad and Mac. The Mac opens the full image in its own
/// window (ImageWindow). Bytes come from the configured Hive API
/// (`/api/triage/media`), like the TV, so no media host ever receives a device token.
struct MessageImageThumbnail: View {
    @EnvironmentObject private var store: HiveStore
    let rootId: String
    let url: URL
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var showFull = false
    @State private var fullFile: URL?
    @State private var notice: String?
    #endif

    private func open() {
        #if os(macOS)
        openWindow(id: ImageWindowRequest.windowID, value: ImageWindowRequest(rootId: rootId, url: url, store: store))
        #else
        showFull = true
        #endif
    }

    var body: some View {
        Button(action: open) {
            MessageImageContent(rootId: rootId, url: url, thumbnail: true)
                .frame(maxWidth: 360, maxHeight: 240, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("message-image-\(url.lastPathComponent)")
        .contextMenu {
            #if os(iOS)
            Button("Save to Photos", systemImage: "square.and.arrow.down") { Task { await save() } }
            #endif
            Button("View Full Size", systemImage: "arrow.up.left.and.arrow.down.right", action: open)
        }
        #if os(iOS)
        .overlay(alignment: .bottomLeading) { noticeLabel }
        .sheet(isPresented: $showFull) {
            NavigationStack {
                ScrollView([.horizontal, .vertical]) {
                    MessageImageContent(rootId: rootId, url: url, thumbnail: false) { bytes in
                        fullFile = try? PhotoFile.write(bytes, for: url)
                    }
                }
                .overlay(alignment: .bottom) { noticeLabel }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showFull = false } }
                    if let fullFile {
                        ToolbarItem(placement: .primaryAction) {
                            ShareLink(item: fullFile) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("Save to Photos", systemImage: "square.and.arrow.down") { Task { await save() } }
                        }
                    }
                }
            }
        }
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var noticeLabel: some View {
        if let notice {
            Text(notice).hiveFont(.caption)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .padding(8)
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(2.5))
                    if !Task.isCancelled { self.notice = nil }
                }
        }
    }

    /// Saves the original bytes (not the resized preview) as a new Photos asset.
    private func save() async {
        do {
            let bytes = try await store.client.image(rootId: rootId, url: url, thumbnail: false)
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                notice = "Allow Hive 2 to add photos in Settings."
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: bytes, options: nil)
            }
            notice = "Saved to Photos"
        } catch {
            notice = "Couldn't save the photo."
        }
    }
    #endif
}

/// The full-size bytes as a temporary file, so the share sheet keeps the original format.
enum PhotoFile {
    private static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("shared-photos", isDirectory: true) }

    static func removeAll() { try? FileManager.default.removeItem(at: folder) }

    static func write(_ bytes: Data, for url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = url.pathExtension.isEmpty ? url.lastPathComponent + ".jpg" : url.lastPathComponent
        let file = folder.appendingPathComponent(name)
        try bytes.write(to: file, options: .atomic)
        return file
    }
}

enum MessageImageLoader {
    /// Fetch and decode through hive-api. Older uploads have no thumbnail, so fall back to the original.
    /// `client` stays the same throughout: switching servers meanwhile must not send this post's image to the new one.
    @MainActor static func load(from client: HiveClient, rootId: String, url: URL, thumbnail: Bool) async throws -> (image: CGImage, bytes: Data) {
        var bytes: Data
        do { bytes = try await client.image(rootId: rootId, url: url, thumbnail: thumbnail) }
        catch let error as APIError where thumbnail && error.status == 404 {
            try Task.checkCancellation()
            bytes = try await client.image(rootId: rootId, url: url, thumbnail: false)
        }
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: thumbnail ? 720 : 4096,
              ] as CFDictionary) else { throw APIError(status: 0, message: "This image format could not be displayed.") }
        return (decoded, bytes)
    }

    static func message(for error: Error) -> String {
        (error as? APIError)?.status == 401 ? "Connect this device in Settings to see photos." : "Photo unavailable."
    }
}

private struct MessageImageContent: View {
    @EnvironmentObject private var store: HiveStore
    let rootId: String
    let url: URL
    let thumbnail: Bool
    var onLoaded: ((Data) -> Void)? = nil
    @State private var image: CGImage?
    @State private var failure: String?

    var body: some View {
        Group {
            if let image {
                if thumbnail {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .accessibilityLabel("Photo preview")
                } else {
                    Image(decorative: image, scale: 1)
                }
            } else if let failure {
                Text(failure).hiveFont(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task(id: "\(rootId)|\(url.absoluteString)|\(thumbnail)|\(store.baseURLString)") {
            image = nil; failure = nil
            do {
                let loaded = try await MessageImageLoader.load(from: store.client, rootId: rootId, url: url, thumbnail: thumbnail)
                image = loaded.image
                onLoaded?(loaded.bytes)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failure = MessageImageLoader.message(for: error) }
            }
        }
    }
}
#endif
