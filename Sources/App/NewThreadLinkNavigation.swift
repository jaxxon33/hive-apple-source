import Foundation
#if os(iOS) && HIVE2
import SwiftUI

/// Holds a new-thread link until the hive is paired and its projects are loaded.
/// Cold launch can deliver the URL before `RootView` exists; a later open
/// delivers it through `onOpenURL`. Both paths land here.
@MainActor
final class NewThreadLinkInbox: ObservableObject {
    static let shared = NewThreadLinkInbox()
    @Published var request: NewThreadLink.Request?

    func accept(_ url: URL) {
        guard let request = NewThreadLink.parse(url) else { return }
        self.request = request
    }
}

struct NewThreadLaunch: Identifiable {
    let id = UUID()
    var channelId: String
    var recipient: ChannelMember?
}

/// Opens the new-thread composer for a `hive2://new-thread` link.
struct NewThreadLinkNavigation: ViewModifier {
    @EnvironmentObject private var store: HiveStore
    @ObservedObject private var inbox = NewThreadLinkInbox.shared
    @State private var launch: NewThreadLaunch?
    @State private var task: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in inbox.accept(url) }
            .onChange(of: inbox.request, initial: true) { _, _ in schedule() }
            .onChange(of: store.scope) { _, _ in schedule() }
            .onChange(of: store.payload?.generatedAt) { _, _ in schedule() }
            .onChange(of: store.needsOwnerSetup) { _, _ in schedule() }
            .hiveComposerPresentation(item: $launch) { launch in
                ComposerView(channelId: launch.channelId, rootId: nil, initialRecipient: launch.recipient)
            }
    }

    private func schedule() {
        task?.cancel()
        task = Task { @MainActor in await resolve() }
    }

    private func resolve() async {
        guard let request = inbox.request, store.scope != nil, !store.needsOwnerSetup, store.payload != nil else { return }
        let server = store.baseURLString
        let channels = (store.payload?.channels ?? []).map {
            NewThreadLink.Channel(id: $0.channelId, name: $0.channelName, isDirectMessage: $0.channelType == "dm")
        }
        guard let channel = NewThreadLink.channel(named: request.channelName, in: channels) else {
            if store.baseURLString == server { inbox.request = nil }
            return
        }
        let client = store.client
        let members = (try? await client.members(channel.id)) ?? []
        guard !Task.isCancelled, inbox.request == request, store.baseURLString == server, store.scope != nil else { return }
        let directory = (try? await client.agents()) ?? []
        guard !Task.isCancelled, inbox.request == request, store.baseURLString == server, store.scope != nil, !store.needsOwnerSetup else { return }
        guard let plan = NewThreadLink.plan(request: request, channels: channels, agents: NewThreadLink.roster(
            members: members.map { NewThreadLink.Member(pubkey: $0.pubkey, label: $0.label, role: $0.role) },
            directory: directory.map { NewThreadLink.DirectoryAgent(pubkey: $0.pubkey, name: $0.name, displayName: $0.displayName) }
        )) else {
            inbox.request = nil
            return
        }
        inbox.request = nil
        let recipient = plan.recipient.map { ChannelMember(pubkey: $0.pubkey, role: $0.role, label: $0.label) }
        if launch?.channelId == plan.channelId, launch?.recipient?.pubkey == recipient?.pubkey { return }
        launch = NewThreadLaunch(channelId: plan.channelId, recipient: recipient)
    }
}
#endif
