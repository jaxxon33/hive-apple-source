import SwiftUI
import AppKit

/// Read-only visual harness using the real project screen and fixture data.
@main
struct CellTextPreviewApp: App {
    @StateObject private var store = HiveStore()
    @State private var path: [RootView.Route] = []

    @MainActor private func exportPreview() {
        guard let output = UserDefaults.standard.string(forKey: "previewOutput"),
              let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title.contains("Cell Layout Preview") }),
              let view = window.contentView else { return }
        // Capture only the two fixture cells, avoiding native title-bar controls.
        let region = CGRect(x: 0, y: 90, width: 380, height: 285)
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: region) else { return }
        view.cacheDisplay(in: region, to: bitmap)
        if let data = bitmap.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: output))
        }
    }

    var body: some Scene {
        WindowGroup("Hive 2 — Cell Layout Preview") {
            GeometryReader { geometry in
                Group {
                    if let channel = store.channels.first {
                        ChannelHiveView(channel: channel, path: $path)
                    } else { ProgressView("Loading preview…") }
                }
                .environmentObject(store)
                .environment(\.hiveGrid, HiveGridMetrics(width: geometry.size.width))
                .task {
                    await store.refresh()
                    try? await Task.sleep(for: .seconds(0.5))
                    exportPreview()
                }
            }
            .preferredColorScheme(.dark)
            .background(Color(nsColor: NSColor(calibratedWhite: 0.15, alpha: 1)))
            .frame(minWidth: 720, minHeight: 520)
        }
        .defaultSize(width: 1000, height: 760)
    }
}
