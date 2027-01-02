#if HIVE2
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The desktop picture, a one-tap Stop, and Resume on the owner's own apps.
struct DesktopScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var store: HiveStore
    @FocusState private var stopFocused: Bool
    @State private var frame: Data?
    @State private var held: Desktop.HeldPicture?
    @State private var receivedAt: ContinuousClock.Instant?
    @State private var historical = false
    @State private var note: String?
    @State private var result: String?
    @State private var busy = false
    @State private var controlLaunching = false
    @State private var frameLoads = 0
    /// Survives a status-only refresh when the failed fetch had no picture to mark.
    @State private var fetchFailed = false
    #if os(iOS) || os(macOS)
    @State private var confirmResume = false
    #endif

    private var foreground: Bool { RootView.showsActivity(scenePhase) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.desktop.map(Desktop.holderLine) ?? "Desktop").hiveFont(.title).bold()
            controls
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                notices
            }
            ScrollView {
                picture
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(PlatformLayout.padding)
        .task(id: foreground) { await poll() }
        .onAppear { stopFocused = true }
        .onChange(of: store.desktop) { _, _ in apply(event: nil, image: nil) }
        .onChange(of: store.desktopFresh) { _, _ in apply(event: nil, image: nil) }
        .onChange(of: store.baseURLString) { _, _ in
            frameLoads += 1
            clearPicture()
            Task { await store.refreshDesktop() }
        }
        #if os(iOS) || os(macOS)
        .confirmationDialog("Resume the desktop?", isPresented: $confirmResume, titleVisibility: .visible) {
            Button("Resume") { Task { await resume() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This starts the desktop again. Stop stays one tap.")
        }
        #endif
    }

    /// Stop stays outside the scrolling picture so a short window cannot hide it.
    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Stop") { Task { await stop() } }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .focused($stopFocused)
                .disabled(busy)
                .accessibilityIdentifier("desktop-stop")
            #if os(iOS) || os(macOS)
            if let raw = store.desktop?.controlOrigin, DesktopControlAddress.origin(raw) != nil {
                Button("Secure control…") { Task { await secureControl() } }
                    .disabled(busy || controlLaunching)
                    .accessibilityIdentifier("desktop-secure-control")
            }
            if Desktop.canResume(store.desktop, ownerApp: true) {
                Button("Resume") { confirmResume = true }
                    .disabled(busy)
                    .accessibilityIdentifier("desktop-resume")
            }
            #endif
            #if os(iOS) || os(macOS)
            let secureControlAvailable = true
            #else
            let secureControlAvailable = false
            #endif
            if let resume = Desktop.resumeNote(store.desktop, secureControlAvailable: secureControlAvailable) {
                Text(resume).hiveFont(.caption).foregroundStyle(.secondary)
            }
            if busy { ProgressView() }
        }
    }

    @ViewBuilder private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.06))
            if let frame, let image = platformImage(frame) {
                image
                    .resizable()
                    .scaledToFit()
                    .opacity(pictureOpacity)
            } else {
                Text(note ?? "Waiting for a picture…").foregroundStyle(.secondary)
            }
            if store.desktop?.state == "stopped" {
                Text("Stopped").hiveFont(.title).bold()
            } else if frame != nil && historical {
                Text("Earlier picture").hiveFont(.title).bold()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .accessibilityIdentifier("desktop-frame")
    }

    private var pictureOpacity: Double {
        if historical || store.desktop?.state == "stopped" { return 0.35 }
        return 1
    }

    @ViewBuilder private var notices: some View {
        if let held {
            Text(Desktop.displayedAge(producerAgeMs: held.producerAgeMs, elapsedMs: elapsedMs))
                .hiveFont(.caption).foregroundStyle(.secondary)
        }
        if let note {
            Text(note).hiveFont(.caption).foregroundStyle(.secondary)
        }
        if let status = store.desktop {
            ForEach(Desktop.situation(status, statusFresh: store.desktopFresh), id: \.self) { line in
                Text(line).hiveFont(.caption)
            }
        }
        if let result { Text(result).hiveFont(.caption) }
    }

    private var elapsedMs: UInt64 {
        guard let receivedAt else { return 0 }
        let parts = receivedAt.duration(to: DesktopClock.shared.now).components
        if parts.seconds < 0 { return 0 }
        let millis = UInt64(parts.seconds) * 1000
        let fraction = UInt64(parts.attoseconds / 1_000_000_000_000_000)
        return millis &+ fraction
    }

    private func poll() async {
        while !Task.isCancelled && foreground {
            await store.refreshDesktop()
            await loadFrame()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func loadFrame() async {
        frameLoads += 1
        let load = frameLoads
        let server = store.baseURLString
        let paired = DeviceToken.load() != nil
        let fetch = await store.client.desktopFrame()
        guard !Task.isCancelled, load == frameLoads else { return }
        guard server == store.baseURLString, paired == (DeviceToken.load() != nil) else {
            clearPicture()
            return
        }
        switch fetch {
        case .image(let meta, let data):
            apply(event: .image(meta), image: data)
        case .empty(let meta):
            apply(event: .empty(meta), image: nil)
        case .failed:
            apply(event: .failed, image: nil)
        }
    }

    private func apply(event: Desktop.FrameEvent?, image: Data?) {
        let picture = Desktop.reducePicture(
            status: store.desktop,
            statusFresh: store.desktopFresh,
            held: held,
            event: event,
            nowMs: 0
        )
        if picture.held == nil {
            frame = nil
            receivedAt = nil
        } else if picture.adopted, let image {
            frame = image
            receivedAt = DesktopClock.shared.now
        }
        if case .failed = event {
            fetchFailed = true
        } else if case .image = event, picture.adopted {
            fetchFailed = false
        } else if case .empty = event, picture.held == nil {
            fetchFailed = false
        }
        held = picture.held
        historical = picture.historical
        note = picture.note ?? (fetchFailed ? Desktop.pictureUnavailable : nil)
    }

    private func clearPicture() {
        frame = nil
        held = nil
        receivedAt = nil
        historical = false
        note = nil
        fetchFailed = false
    }

    private func stop() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let reply = try await store.client.desktopStop()
            result = Desktop.stopSummary(reply)
            await store.refreshDesktop()
        } catch {
            result = error.localizedDescription
        }
    }

    #if os(iOS) || os(macOS)
    private func secureControl() async {
        guard !busy, !controlLaunching, let raw = store.desktop?.controlOrigin, let origin = DesktopControlAddress.origin(raw) else { return }
        controlLaunching = true
        defer { controlLaunching = false }
        do {
            let config = try await store.client.chatConfig()
            let url = try await DesktopControl.open(origin: origin, owner: config.ownerPubkey, server: store.client.baseURL)
            openURL(url) { accepted in
                result = accepted ? "Secure control opened in your browser." : "Could not open your browser. Try again."
            }
        } catch { result = error.localizedDescription }
    }

    private func resume() async {
        guard !busy, let status = store.desktop, let epoch = status.epoch, let gen = status.gen else { return }
        busy = true
        defer { busy = false }
        do {
            let payload = try Desktop.resumeBody(epoch: epoch, gen: gen)
            let config = try await store.client.chatConfig()
            let client = OwnerServiceClient(baseURL: store.client.baseURL, owner: config.ownerPubkey)
            let (http, data) = try await client.callRaw("/api/desktop/resume", method: "POST", payload: payload)
            let reply = Desktop.parseAction(http: http, data: data)
            result = Desktop.resumeSummary(reply)
            await store.refreshDesktop()
        } catch {
            result = error.localizedDescription
        }
    }
    #endif

    private func platformImage(_ data: Data) -> Image? {
        #if os(macOS)
        guard let image = NSImage(data: data) else { return nil }
        return Image(nsImage: image)
        #else
        guard let image = UIImage(data: data) else { return nil }
        return Image(uiImage: image)
        #endif
    }
}

private enum DesktopClock {
    static let shared = ContinuousClock()
}
#endif
