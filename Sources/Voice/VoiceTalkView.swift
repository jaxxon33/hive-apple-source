#if HIVE2 && os(iOS)
import SwiftUI

/// The in-app "Talk" screen: runs one voice conversation and shows its state in large text.
/// The phone must be unlocked and this screen in front; leaving the app ends the conversation.
struct VoiceTalkView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = VoiceSession()
    /// Called with a thread's root id when the user says "open".
    let onOpen: (String) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer(minLength: 0)
                Text(session.status)
                    .font(.system(size: 44, weight: .bold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .accessibilityIdentifier("voice-status")
                if !session.line.isEmpty {
                    Text(session.line)
                        .font(.title2)
                        .multilineTextAlignment(.center)
                        .lineLimit(10)
                        .minimumScaleFactor(0.7)
                        .accessibilityIdentifier("voice-line")
                }
                if !session.heard.isEmpty {
                    Text("You said: \(session.heard)")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                }
                Spacer(minLength: 0)
                if !session.engine.isEmpty {
                    Text(session.engine).font(.footnote).foregroundStyle(.secondary)
                }
                if session.isActive {
                    Button("Stop") { session.stop() }
                        .accessibilityIdentifier("voice-stop")
                } else {
                    Button("Talk again") { Task { await session.start(store: store) } }
                        .accessibilityIdentifier("voice-restart")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Talk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { session.stop(); dismiss() }
                }
            }
        }
        .task {
            session.onOpen = { rootId in onOpen(rootId) }
            await session.start(store: store)
        }
        // Background only: a Face ID prompt makes the scene inactive, and must not end the conversation.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.stop() }
        }
        .onDisappear { session.stop() }
    }
}
#endif
