#if HIVE2
import SwiftUI

/// An open reply. ThreadView owns it, so turning the phone (which swaps the
/// bottom bar for the side column) does not close the composer.
struct ThreadReplyRequest: Identifiable {
    let id = UUID()
    let channelId: String
    let rootId: String
    let recipient: ChannelMember?
}

private struct ThreadReplyRequestKey: EnvironmentKey {
    static let defaultValue: Binding<ThreadReplyRequest?>? = nil
}

extension EnvironmentValues {
    /// Set by ThreadView, which presents the composer.
    var threadReplyRequest: Binding<ThreadReplyRequest?>? {
        get { self[ThreadReplyRequestKey.self] }
        set { self[ThreadReplyRequestKey.self] = newValue }
    }
}

/// Recipient tiles remain underneath Settle, Snooze and Next.
struct ThreadReplyControls: View {
    @EnvironmentObject private var store: HiveStore
    let thread: TriageThread
    /// The iPhone bottom bar keeps one sideways-scrolling row to save height.
    var compact = false
    @Environment(\.hiveTextScale) private var scale
    @State private var members: [ChannelMember] = []
    @Environment(\.threadReplyRequest) private var sharedRequest
    @State private var localRequest: ThreadReplyRequest?
    private var replyRequest: Binding<ThreadReplyRequest?> { sharedRequest ?? $localRequest }
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Reply") { replyRequest.wrappedValue = ThreadReplyRequest(channelId: thread.channelId, rootId: thread.rootId, recipient: nil) }
            if compact {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) { tiles }
                }
            } else {
                // On macOS a single row scrolled off the side column; wrap instead.
                LazyVGrid(columns: AgentTile.columns(scale: scale), alignment: .leading, spacing: 8) { tiles }
            }
            if let error { Text(error).hiveFont(.caption).foregroundStyle(.secondary) }
        }
        .modifier(LocalComposer(enabled: sharedRequest == nil, request: $localRequest, thread: thread))
        .task(id: thread.channelId) {
            do {
                members = RecipientOrder.sorted(try await store.client.members(thread.channelId), pubkey: \.pubkey, title: \.title, uses: store.recipientUses)
                error = nil
            }
            catch { self.error = "Recipients unavailable. Open Reply to try again." }
        }
    }

    private var tiles: some View {
        ForEach(members) { member in
            let tile = AgentTileStyle(pubkey: member.pubkey, name: member.title,
                                      working: store.isWorking(rootId: thread.rootId, pubkey: member.pubkey), ring: store.agentRing(pubkey: member.pubkey))
            Button { replyRequest.wrappedValue = ThreadReplyRequest(channelId: thread.channelId, rootId: thread.rootId, recipient: member) } label: {
                Text(member.title)
            }
            .accessibilityIdentifier("recipient-\(member.pubkey)")
            .accessibilityValue(tile.accessibilityValue)
            .hiveFont(.callout)
            .buttonStyle(tile)
        }
    }
}
/// Fallback for a host that does not present the composer itself.
private struct LocalComposer: ViewModifier {
    let enabled: Bool
    @Binding var request: ThreadReplyRequest?
    let thread: TriageThread
    func body(content: Content) -> some View {
        if enabled {
            content.hiveComposerPresentation(item: $request) { request in
                ComposerView(channelId: request.channelId, rootId: request.rootId, initialRecipient: request.recipient,
                             visibleRoot: { thread.rootId })
            }
        } else {
            content
        }
    }
}
#endif
