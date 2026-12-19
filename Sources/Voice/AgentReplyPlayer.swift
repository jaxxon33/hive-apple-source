#if HIVE2 && os(iOS)
import SwiftUI
import UIKit

/// After a dictated send, watches the thread for the agent's answer and reads it aloud
/// (rules in `AgentReplyWatch`). One watch at a time; a new voice send replaces it.
/// It reads the thread only while Hive is in front, so leaving Hive pauses it and
/// coming back resumes it, with the answer waiting behind Play.
@MainActor
final class AgentReplyPlayer: ObservableObject {
    static let shared = AgentReplyPlayer()

    enum State: Equatable {
        case idle
        case waiting(String)
        case progress(AgentReplyWatch.Reply)
        case ready(AgentReplyWatch.Reply)
        case speaking(AgentReplyWatch.Reply)
        /// The opening was read; "More" reads the rest.
        case spoke(AgentReplyWatch.Reply, rest: String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var watch: AgentReplyWatch?
    /// True only when the banner is showing a reply from the active `watch` (not manual Read aloud).
    @Published private(set) var showingWatchReply = false

    private var handled = Set<String>()
    private var poller: Task<Void, Never>?
    private var speech: Task<Void, Never>?
    private let speaker = VoiceSpeaker()
    private let audio = VoiceAudioSession()
    private weak var store: HiveStore?

    static let pollInterval: Duration = .seconds(4)

    func begin(_ watch: AgentReplyWatch, store: HiveStore) {
        stop()
        self.store = store
        self.watch = watch
        showingWatchReply = true
        handled = []
        state = .waiting(Self.names(watch.agents))
        poller = Task { [weak self] in await self?.poll() }
    }

    /// Close the banner: stop speaking and stop watching.
    func stop() {
        poller?.cancel(); poller = nil
        stopSpeaking()
        watch = nil
        showingWatchReply = false
        state = .idle
    }

    func play() {
        switch state {
        case .ready(let reply), .spoke(let reply, _), .progress(let reply): speak(reply, part: .opening)
        default: break
        }
    }

    func more() {
        guard case .spoke(let reply, let rest) = state, !rest.isEmpty else { return }
        speak(reply, part: .rest)
    }

    /// Read any post aloud (the Read aloud button on a message). Doesn't touch the watch.
    func read(_ event: ThreadEvent) {
        let reply = AgentReplyWatch.Reply(id: event.id, pubkey: event.pubkey ?? "", name: event.label,
                                          content: event.content, createdAt: event.createdAt)
        if watch == nil { poller?.cancel(); poller = nil }
        showingWatchReply = false
        speak(reply, part: .opening)
    }

    func stopSpeaking() {
        speech?.cancel(); speech = nil
        speaker.stop()
        audio.end()
        if case .speaking(let reply) = state { state = .spoke(reply, rest: "") }
    }

    // MARK: Watching

    private func poll() async {
        while !Task.isCancelled, let watch {
            if UIApplication.shared.applicationState == .active, let store {
                do {
                    let read = try await store.client.thread(watch.rootId)
                    guard !Task.isCancelled, self.watch == watch else { return }
                    let working = Set(watch.agents.map(\.pubkey).filter {
                        store.isWorking(channelId: watch.channelId, rootId: watch.rootId, pubkey: $0)
                    }.map { $0.lowercased() })
                    apply(watch.decide(events: read.events, working: working, handled: handled, now: Date()))
                } catch {
                    // A failed read is retried on the next tick.
                }
            }
            if self.watch == nil { return }
            try? await Task.sleep(for: Self.pollInterval)
        }
    }

    private func apply(_ decision: AgentReplyWatch.Decision) {
        // Never interrupt speech, or replace an answer the user hasn't heard yet.
        switch state {
        case .speaking, .ready: return
        default: break
        }
        switch decision {
        case .waiting:
            if case .spoke = state { return }
            showingWatchReply = true
            state = .waiting(Self.names(watch?.agents ?? []))
        case .progress(let reply):
            if case .spoke = state { return }
            showingWatchReply = true
            state = .progress(reply)
        case .answer(let reply, let autoPlay):
            handled.insert(reply.id)
            showingWatchReply = true
            state = .ready(reply)
            if autoPlay { speak(reply, part: .opening) }
        case .finished:
            poller?.cancel(); poller = nil
            if case .spoke = state { return }
            if case .progress = state { return }
            stop()
        }
    }

    // MARK: Speech

    private enum Part { case opening, rest }

    private func speak(_ reply: AgentReplyWatch.Reply, part: Part) {
        speech?.cancel()
        speaker.stop()
        audio.end()
        let spoken = VoiceText.spoken(reply.content)
        let text: String
        switch part {
        case .opening:
            let opening = spoken.opening.isEmpty ? "No words in that message." : spoken.opening
            text = "\(VoiceText.name(reply.name)) says: \(opening)"
        case .rest:
            text = spoken.rest
        }
        let rest = part == .opening ? spoken.rest : ""
        state = .speaking(reply)
        speech = Task { [weak self] in
            guard let self else { return }
            do {
                try self.audio.begin { [weak self] in self?.stopSpeaking() }
            } catch {
                self.state = .spoke(reply, rest: rest)
                return
            }
            await self.speaker.speak(text)
            guard !Task.isCancelled else { return }
            self.audio.end()
            self.state = .spoke(reply, rest: rest)
        }
    }

    private static func names(_ agents: [AgentReplyWatch.Agent]) -> String {
        let list = agents.map(\.name)
        switch list.count {
        case 0: return "the agent"
        case 1: return list[0]
        default: return list.dropLast().joined(separator: ", ") + " and " + list.last!
        }
    }
}

/// The strip along the bottom of the screen while a voice conversation is waiting or talking.
struct AgentReplyBanner: View {
    @ObservedObject private var player = AgentReplyPlayer.shared
    @Binding var path: [RootView.Route]
    private struct Target: Identifiable {
        let id = UUID()
        let watch: AgentReplyWatch
        let reply: AgentReplyWatch.Reply
    }
    @State private var replyTo: Target?

    var body: some View {
        VStack(spacing: 0) {
            if player.state != .idle {
                HStack(spacing: 12) {
                    Image(systemName: icon).font(.title3)
                    Text(title).font(.headline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                    Button { player.stop() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("voice-reply-close")
                }
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("voice-reply-banner")
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.default, value: player.state)
        .sheet(item: $replyTo) { target in
            let watch = target.watch
            let reply = target.reply
            ComposerView(channelId: watch.channelId, rootId: watch.rootId,
                         initialRecipient: ChannelMember(pubkey: reply.pubkey, role: "bot", label: reply.name),
                         startDictation: true, visibleRoot: { [route = $path] in
                             // The banner also offers Reply from Home, with no thread behind it.
                             RootView.viewingRootId(for: route.wrappedValue) ?? watch.rootId
                         })
        }
    }

    @ViewBuilder private var buttons: some View {
        switch player.state {
        case .speaking:
            Button("Stop") { player.stopSpeaking() }.buttonStyle(.bordered)
                .accessibilityIdentifier("voice-reply-stop")
        case .ready, .progress:
            Button("Play") { player.play() }.buttonStyle(.borderedProminent)
                .accessibilityIdentifier("voice-reply-play")
        case .spoke(let reply, let rest):
            if !rest.isEmpty {
                Button("More") { player.more() }.buttonStyle(.bordered)
                    .accessibilityIdentifier("voice-reply-more")
            }
            if player.showingWatchReply, let watch = player.watch {
                Button("Reply") {
                    player.stopSpeaking()
                    ThreadTrace.shared.record(.voice, watch.rootId, screen: RootView.viewingRootId(for: path))
                    replyTo = Target(watch: watch, reply: reply)
                }.buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("voice-reply-reply")
            } else {
                Button("Again") { player.play() }.buttonStyle(.bordered)
            }
        default:
            EmptyView()
        }
    }

    private var icon: String {
        switch player.state {
        case .speaking: return "speaker.wave.2.fill"
        case .waiting, .progress: return "ellipsis.bubble"
        default: return "bubble.left.fill"
        }
    }

    private var title: String {
        switch player.state {
        case .idle: return ""
        case .waiting(let names): return "Waiting for \(names)…"
        case .progress(let reply): return "\(reply.name) is working on it"
        case .ready(let reply): return "\(reply.name) replied"
        case .speaking(let reply): return "\(reply.name) says…"
        case .spoke(let reply, _): return "\(reply.name) replied"
        }
    }
}

extension AgentReplyWatch.Reply: Identifiable {}
#endif
