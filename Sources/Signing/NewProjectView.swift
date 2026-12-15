#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

struct NewProjectView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProjectDraft()
    @State private var agents: [AgentDirectory.Agent] = []
    @State private var config: ChatConfig?
    @State private var busy = false
    @State private var error: String?
    @State private var completed = false
    @State private var showFirstThread = false
    /// Hosted agents the caller already loaded (they are not in `/api/agents`).
    private let hostedAgents: [(pubkey: String, name: String)]
    init(hostedAgents: [(pubkey: String, name: String)] = []) { self.hostedAgents = hostedAgents }
    private var storageKey: String { "hive2.projectDraft.\(store.baseURLString)" }

    struct ProjectDraft: Codable {
        var channelId = UUID().uuidString.lowercased()
        var name = ""
        var about = ""
        var visibility = "private"
        var selected: Set<String> = []
        var created = false
        var added: Set<String> = []
        var event: SignedNostrEvent?
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Project") {
                    TextField("Project name", text: $draft.name)
                    TextField("Description", text: $draft.about, axis: .vertical)
                    Picker("Visibility", selection: $draft.visibility) {
                        Text("Private").tag("private")
                        Text("Open").tag("open")
                    }
                }.disabled(busy || draft.event != nil)
                Section("Agents") {
                    if !coreTeam.isEmpty {
                        Button {
                            draft.selected = Set(coreTeam)
                        } label: {
                            Label("Core team (\(coreTeam.count))", systemImage: "person.3")
                        }
                        .accessibilityHint("Selects the standard agents for a new project")
                    }
                    ForEach(RecipientOrder.sorted(agents.filter { $0.archived != true }, pubkey: \.pubkey, title: \.title, uses: store.recipientUses)) { agent in
                        let tile = AgentTileStyle(pubkey: agent.pubkey, name: agent.title, selected: draft.selected.contains(agent.pubkey),
                                                  working: store.isWorking(pubkey: agent.pubkey), ring: store.agentRing(pubkey: agent.pubkey))
                        Button {
                            if draft.selected.contains(agent.pubkey) { draft.selected.remove(agent.pubkey) }
                            else { draft.selected.insert(agent.pubkey) }
                        } label: {
                            Text(agent.title)
                        }
                        .buttonStyle(tile)
                        .accessibilityValue(tile.accessibilityValue)
                    }
                }.disabled(busy || draft.event != nil)
                Section {
                    if let error { Text(error).foregroundStyle(.red) }
                    if completed {
                        Text("Project created and agent access confirmed.")
                        Button("Start First Thread") { showFirstThread = true }
                    } else if draft.created {
                        Text("Project created. Finishing agent access…")
                    } else if draft.event != nil {
                        Text("Creation is awaiting confirmation. Retry keeps the same project ID.")
                    }
                    if !completed {
                        Button(draft.event == nil ? "Create Project" : "Resume Creation") { create() }
                            .disabled(config == nil || busy || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.name.count > 100)
                    }
                    if busy { ProgressView() }
                }
            }
            .hiveSheetFrame()
            .navigationTitle("New Project")
            .sheet(isPresented: $showFirstThread) { ComposerView(channelId: draft.channelId, rootId: nil) }
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }.disabled(busy)
            } }
            .interactiveDismissDisabled(busy)
            .task {
                if let data = UserDefaults.standard.data(forKey: storageKey),
                   let saved = try? JSONDecoder().decode(ProjectDraft.self, from: data) { draft = saved }
                do {
                    async let settings = store.client.chatConfig()
                    async let directory = store.client.agents()
                    config = try await settings; agents = AgentDirectory.merged(try await directory, hosted: hostedAgents)
                    draft.selected = draft.selected.filter { NostrIdentity.validPubkey($0) }
                    save()
                } catch { self.error = error.localizedDescription }
            }
            .onChange(of: draft.name) { _, _ in save() }
            .onChange(of: draft.about) { _, _ in save() }
            .onChange(of: draft.visibility) { _, _ in save() }
            .onChange(of: draft.selected) { _, _ in save() }
        }
    }
    /// Configured core agents that are live in the directory.
    private var coreTeam: [String] {
        let live = Set(agents.filter { $0.archived != true }.map(\.pubkey))
        return (config?.coreAgents ?? []).map { $0.lowercased() }.filter { live.contains($0) }
    }
    private func save() {
        if let data = try? JSONEncoder().encode(draft) { UserDefaults.standard.set(data, forKey: storageKey) }
    }
    private func create() {
        guard let config, !busy else { return }
        busy = true; error = nil
        let client = store.client
        let snapshot = draft
        Task {
            do {
                let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Create your Hive project", server: client.baseURL)
                do {
                    let publisher = RelayPublisher(config: config)
                    if let previous = snapshot.event {
                        guard previous.pubkey == config.ownerPubkey else { throw SigningError.wrongIdentity }
                        guard previous.kind == 9007, previous.tags.filter({ $0.first == "h" }) == [["h", snapshot.channelId]] else {
                            throw SigningError.invalidEvent
                        }
                    }
                    if !draft.created {
                        let existing = try? await store.client.members(draft.channelId)
                        if existing?.contains(where: { $0.pubkey == config.ownerPubkey && $0.role == "owner" }) == true {
                            draft.created = true
                        } else {
                            var tags = [["h", snapshot.channelId], ["name", snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines)],
                                        ["channel_type", "stream"], ["visibility", snapshot.visibility]]
                            if !snapshot.about.isEmpty { tags.append(["about", snapshot.about]) }
                            let event: SignedNostrEvent?
                            if let previous = snapshot.event {
                                event = try await PendingSendRecovery.resolve(previous, lookup: { stored in
                                    let request = try await signer.queryRequest(event: stored, endpoint: config.nip98EventsUrl)
                                    return try await publisher.contains(stored, request: request)
                                }, refresh: { stored in
                                    try await signer.sign(kind: stored.kind, tags: stored.tags, content: stored.content)
                                })
                            } else {
                                event = try await signer.sign(kind: 9007, tags: tags, content: "")
                            }
                            if let event {
                                draft.event = event; save()
                                let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
                                do { try await publisher.submit(request, event: event) }
                                catch PublishFailure.duplicateProject {
                                    // This exact UUID came from our persisted draft. A duplicate
                                    // create receipt confirms the channel, even if the roster read failed.
                                }
                            }
                            draft.created = true
                        }
                        save()
                    }
                // Approved TVs are members, never project owners. Read fresh approval
                // state before adding them to a new (or resumed) project.
                let aliases = try await store.client.chatConfig().postingAliases
                for pubkey in Set(draft.selected).union(aliases).sorted() where !draft.added.contains(pubkey) {
                    let event = try await signer.sign(kind: 9000,
                        tags: ProjectMembership.tags(channelId: draft.channelId, pubkey: pubkey, postingAliases: aliases), content: "")
                    let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
                    try await publisher.submit(request, event: event)
                    draft.added.insert(pubkey); save()
                }
                await signer.release()
                } catch {
                    await signer.release()
                    throw error
                }
                UserDefaults.standard.removeObject(forKey: storageKey)
                completed = true
                await store.refresh()
            } catch { self.error = error.localizedDescription; save() }
            busy = false
        }
    }
}
#endif
