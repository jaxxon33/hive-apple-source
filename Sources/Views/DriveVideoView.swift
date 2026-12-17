#if HIVE2 && !os(tvOS)
import AVKit
import ImageIO
import SwiftUI

/// Drive videos linked in a post, played in place on iPhone, iPad and Mac. The files stay private
/// in Drive: Hive API streams them, and links it cannot play stay plain links.
struct DriveVideoList: View {
    let rootId: String
    let urls: [URL]

    var body: some View {
        if urls.count > 2 {
            // A long list of videos would push the next post off the screen.
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) { cards(width: 280) }
            }
        } else {
            cards(width: 360)
        }
    }

    private func cards(width: CGFloat) -> some View {
        ForEach(urls, id: \.self) { DriveVideoCard(rootId: rootId, url: $0, width: width) }
    }
}

private struct DriveVideoCard: View {
    @EnvironmentObject private var store: HiveStore
    let rootId: String
    let url: URL
    let width: CGFloat
    @State private var video: DriveVideo?
    @State private var poster: CGImage?
    @State private var player: AVPlayer?
    @State private var starting = false
    @State private var failure: String?

    var body: some View {
        // Always in the tree, so the lookup runs before there is anything to show.
        VStack(alignment: .leading, spacing: 4) {
            if let video {
                ZStack {
                    Color.black
                    if let player {
                        InlinePlayer(player: player)
                    } else {
                        Button { Task { await play() } } label: { cover }
                            .buttonStyle(.plain)
                            .disabled(starting)
                            .accessibilityLabel("Play \(video.title)")
                            .accessibilityIdentifier("drive-video-play")
                    }
                }
                .frame(maxWidth: width)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(failure ?? video.title).hiveFont(.caption).lineLimit(1)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: width, alignment: .leading)
            }
        }
        .task(id: "\(rootId)|\(url.absoluteString)|\(store.baseURLString)") { await load() }
        .onDisappear { player?.pause() }
    }

    private var cover: some View {
        ZStack {
            Color.black
            if let poster { Image(decorative: poster, scale: 1).resizable().scaledToFit() }
            if starting {
                ProgressView().tint(.white)
            } else {
                Image(systemName: "play.circle.fill").font(.system(size: 52))
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.55))
            }
        }
        .contentShape(Rectangle())
    }

    private func load() async {
        guard video == nil else { return }
        // Not a video, not shared with Hive, or an older server: the link in the post is enough.
        guard let found = try? await store.client.driveVideo(rootId: rootId, url: url) else { return }
        video = found
        guard let bytes = try? await store.client.drivePoster(rootId: rootId, url: url),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return }
        poster = CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func play() async {
        starting = true; failure = nil
        defer { starting = false }
        do {
            // Ask again: the post may have been on screen longer than its stream link lasts.
            let stream = try await store.client.driveStream(rootId: rootId, url: url)
            #if os(iOS)
            // Videos should be heard with the ring switch off, but a voice conversation owns the audio.
            let audio = AVAudioSession.sharedInstance()
            if audio.category != .playAndRecord { try? audio.setCategory(.playback, mode: .moviePlayback) }
            #endif
            let next = AVPlayer(url: stream)
            player = next
            NowPlaying.start(next)
        } catch {
            failure = "Couldn't play this video. Tap to retry."
        }
    }
}

/// One video at a time.
@MainActor private enum NowPlaying {
    private static weak var current: AVPlayer?
    static func start(_ player: AVPlayer) {
        current?.pause()
        current = player
        player.play()
    }
}

#if os(iOS)
private struct InlinePlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.view.accessibilityIdentifier = "drive-video-player"
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
#else
private struct InlinePlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.setAccessibilityIdentifier("drive-video-player")
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
#endif
#endif
