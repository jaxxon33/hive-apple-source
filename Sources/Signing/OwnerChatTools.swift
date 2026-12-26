#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

/// One explicit action holds the owner key only for its signed requests.
struct OwnerToolSession {
    let client: HiveClient
    let config: ChatConfig
    let signer: AuthorizedSigner
    func call<T: Decodable>(_ path: String, method: String = "GET", body: Data? = nil, as type: T.Type) async throws -> T {
        guard let url = URL(string: path, relativeTo: client.baseURL)?.absoluteURL else { throw PublishFailure.badAddress }
        try await ServerTrust.verify(client.baseURL)
        let request = try await signer.ownerRequest(endpoint: url.absoluteString, method: method, body: body)
        let (data, response) = try await HiveTransport.session.data(for: request)
        ServerTrust.observe(response)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError(status: status, message: message ?? "HTTP \(status)")
        }
        return try JSONDecoder().decode(type, from: data)
    }
    func openDM(_ input: Set<String>) async throws -> String {
        let peers = try ChatTools.participants(input, owner: config.ownerPubkey)
        let people = try await call("/api/people", as: HivePeople.self).members
        guard peers.allSatisfy({ peer in people.contains { $0.pubkey == peer } }) else {
            throw PublishFailure.refused("A selected person is no longer available. Refresh people.")
        }
        struct Lookup: Decodable { let channelId: String?; let hidden: Bool? }
        let path = "/api/dms?participants=" + peers.joined(separator: ",")
        let action = "dm.\(peers.joined(separator: ","))"
        let tags = peers.map { ["p", $0] }
        let previous = try await call(path, as: Lookup.self)
        if let id = previous.channelId, previous.hidden != true, UUID(uuidString: id) != nil {
            try ChatTools.clearConfirmed(baseURL: client.baseURL, identity: config.ownerPubkey, action: action, kind: 41010, tags: tags)
            return id
        }
        var sendError: Error?
        do {
            try await ChatToolPublisher.publish(baseURL: client.baseURL, config: config, signer: signer,
                identity: config.ownerPubkey, action: action, kind: 41010, tags: tags, content: "")
        } catch { sendError = error }
        // Commands do not return channel_id on replay; find the exact participant set.
        for _ in 0..<5 {
            let found = try await call(path, as: Lookup.self)
            if let id = found.channelId, found.hidden != true, UUID(uuidString: id) != nil {
                try ChatTools.clearConfirmed(baseURL: client.baseURL, identity: config.ownerPubkey, action: action, kind: 41010, tags: tags)
                return id
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        if let sendError { throw sendError }
        throw PublishFailure.refused("The DM was sent but is not visible yet. Try Open again.")
    }
    func memberChange(channelId: String, pubkey: String, add: Bool) async throws -> [ChannelMember] {
        guard UUID(uuidString: channelId) != nil, NostrIdentity.validPubkey(pubkey), pubkey != config.ownerPubkey else { throw SigningError.invalidEvent }
        let roster = try await client.members(channelId)
        guard roster.contains(where: { $0.pubkey == config.ownerPubkey && ["owner", "admin"].contains($0.role) }) else {
            throw PublishFailure.refused("Only the project owner or an admin can manage its members.")
        }
        let current = roster.first { $0.pubkey == pubkey }
        guard current.map({ !["owner", "admin"].contains($0.role) }) ?? true else {
            throw PublishFailure.refused("Owners and admins cannot be removed here.")
        }
        let action = "member.\(channelId).\(pubkey).\(add)"
        func confirmed() throws {
            for agent in add ? [false, true] : [false] {
                try ChatTools.clearConfirmed(baseURL: client.baseURL, identity: config.ownerPubkey, action: action,
                    kind: add ? 9000 : 9001, tags: ChatTools.memberTags(channelId: channelId, pubkey: pubkey, isAgent: agent, add: add))
            }
        }
        if add == (current != nil) { try confirmed(); return roster }
        var isAgent = false
        if add {
            let people = try await call("/api/people", as: HivePeople.self).members
            guard let person = people.first(where: { $0.pubkey == pubkey }) else { throw PublishFailure.refused("That person is no longer available.") }
            isAgent = person.isAgent
        }
        var sendError: Error?
        do {
            try await ChatToolPublisher.publish(baseURL: client.baseURL, config: config, signer: signer,
                identity: config.ownerPubkey, action: "member.\(channelId).\(pubkey).\(add)", kind: add ? 9000 : 9001,
                tags: ChatTools.memberTags(channelId: channelId, pubkey: pubkey, isAgent: isAgent, add: add), content: "")
        } catch { sendError = error }
        for _ in 0..<5 {
            let next = try await client.members(channelId)
            if next.contains(where: { $0.pubkey == pubkey }) == add { try confirmed(); return next }
            try await Task.sleep(for: .milliseconds(250))
        }
        if let sendError { throw sendError }
        throw PublishFailure.refused("The relay accepted the change. Refresh members to confirm it.")
    }
}

struct NewDMView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var people: [HivePerson] = []
    @State private var selected: Set<String> = []
    @State private var owner = ""
    @State private var busy = false
    @State private var error: String?
    @State private var opened: String?
    var body: some View {
        Group {
            if let opened { ComposerView(channelId: opened, rootId: nil, isDM: true) }
            else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack { Text("New DM").hiveFont(.title2).bold(); Spacer(); Button("Close") { dismiss() }.disabled(busy) }
                    Text("Choose up to eight people. An existing conversation with the same people will reopen.").foregroundStyle(.secondary)
                    if let error { Text(error).foregroundStyle(.red) }
                    if busy { ProgressView() }
                    List(people.filter { $0.pubkey != owner }) { person in
                        Toggle(person.title, isOn: Binding(get: { selected.contains(person.pubkey) }, set: { value in
                            if value { selected.insert(person.pubkey) } else { selected.remove(person.pubkey) }
                        }))
                        .disabled(busy || (!selected.contains(person.pubkey) && selected.count >= 8))
                        .accessibilityIdentifier("dm-person-\(person.pubkey)")
                    }
                    HStack {
                        Button("Refresh people") { load() }.disabled(busy)
                        Button("Open DM") { open() }.disabled(busy || selected.isEmpty || selected.count > 8)
                            .accessibilityIdentifier("open-dm")
                    }
                }.padding().hiveSheetFrame().interactiveDismissDisabled(busy)
            }
        }.task { if people.isEmpty { load() } }
    }
    private func load() {
        guard !busy else { return }; busy = true; error = nil
        let client = store.client
        Task {
            do {
                let config = try await client.chatConfig(); owner = config.ownerPubkey
                let service = OwnerServiceClient(baseURL: client.baseURL, owner: owner, reason: "Choose people for a Hive DM")
                let result = try await service.call("/api/people", as: HivePeople.self)
                guard client.baseURL == store.client.baseURL else { busy = false; return }
                people = result.members
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func open() {
        guard !busy else { return }; busy = true; error = nil
        let client = store.client; let selection = selected
        Task {
            do {
                let config = try await client.chatConfig()
                let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Open your Hive DM", server: client.baseURL)
                do {
                    let id = try await OwnerToolSession(client: client, config: config, signer: signer).openDM(selection)
                    await signer.release()
                    guard client.baseURL == store.client.baseURL else { busy = false; return }
                    opened = id
                    await store.refresh()
                } catch { await signer.release(); throw error }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

struct ProjectMembersView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let channelId: String
    @State private var members: [ChannelMember] = []
    @State private var people: [HivePerson] = []
    @State private var owner = ""
    @State private var selected = ""
    @State private var busy = false
    @State private var error: String?
    @State private var removing: ChannelMember?
    private var canEdit: Bool { members.contains { $0.pubkey == owner && ["owner", "admin"].contains($0.role) } }
    private var candidates: [HivePerson] { people.filter { p in !members.contains { $0.pubkey == p.pubkey } } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Project members").hiveFont(.title2).bold(); Spacer()
                Button("Close") { dismiss() }.disabled(busy)
            }
            if let error { Text(error).foregroundStyle(.red) }
            if busy { ProgressView() }
            List(members) { member in
                HStack {
                    Text(member.title); Text(member.role).foregroundStyle(.secondary); Spacer()
                    if canEdit, member.pubkey != owner, !["owner", "admin"].contains(member.role) {
                        Button("Remove…", role: .destructive) { removing = member }.disabled(busy)
                    }
                }
            }
            if canEdit {
                Picker("Person to add", selection: $selected) {
                    Text("Choose a person").tag("")
                    ForEach(candidates) { Text($0.title).tag($0.pubkey) }
                }.disabled(busy)
                Button("Add member") { change(selected, add: true) }.disabled(busy || selected.isEmpty)
            } else { Text("Use the project owner's or an admin's signing identity to edit members.").foregroundStyle(.secondary) }
            Button("Refresh members") { load() }.disabled(busy)
        }
        .padding().hiveSheetFrame().interactiveDismissDisabled(busy)
        .task { load() }
        .confirmationDialog("Remove \(removing?.title ?? "member") from this project?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            if let removing { Button("Remove member", role: .destructive) { change(removing.pubkey, add: false) } }
        }
    }
    private func load() {
        guard !busy else { return }; busy = true; error = nil; people = []
        let client = store.client
        Task {
            do {
                let config = try await client.chatConfig()
                let roster = try await client.members(channelId)
                guard client.baseURL == store.client.baseURL else { busy = false; return }
                owner = config.ownerPubkey; members = roster
                if canEdit {
                    let service = OwnerServiceClient(baseURL: client.baseURL, owner: owner, reason: "Choose project members")
                    people = try await service.call("/api/people", as: HivePeople.self).members
                }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func change(_ pubkey: String, add: Bool) {
        guard !busy else { return }; busy = true; error = nil; removing = nil
        let client = store.client
        Task {
            do {
                let config = try await client.chatConfig()
                let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: add ? "Add a project member" : "Remove a project member", server: client.baseURL)
                do {
                    let next = try await OwnerToolSession(client: client, config: config, signer: signer).memberChange(channelId: channelId, pubkey: pubkey, add: add)
                    await signer.release()
                    guard client.baseURL == store.client.baseURL else { busy = false; return }
                    members = next; selected = ""; await store.refresh()
                } catch { await signer.release(); throw error }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// Adds someone who is not in the project yet, from the composer's recipient tiles.
/// Uses the same signed member change as Project members, then hands back the new roster.
struct ComposerAddPeopleView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let channelId: String
    let onAdded: ([ChannelMember], String) -> Void
    @State private var members: [ChannelMember] = []
    @State private var people: [HivePerson] = []
    @State private var owner = ""
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?
    private var canEdit: Bool { members.contains { $0.pubkey == owner && ["owner", "admin"].contains($0.role) } }
    private var candidates: [HivePerson] {
        people.filter { p in p.pubkey != owner && !members.contains { $0.pubkey == p.pubkey } }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Add people").hiveFont(.title2).bold(); Spacer()
                Button("Close") { dismiss() }.disabled(busy).accessibilityIdentifier("add-people-close")
            }
            Text("Choose someone who is not in this project yet. They join the project and receive this message.")
                .foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            if busy { ProgressView() }
            if loaded && !canEdit {
                Text("Use the project owner's or an admin's signing identity to add people.").foregroundStyle(.secondary)
            } else if loaded && candidates.isEmpty {
                Text("Everyone is already in this project.").foregroundStyle(.secondary)
            }
            List(canEdit ? candidates : []) { person in
                Button { add(person.pubkey) } label: {
                    HStack { Text(person.title); Spacer(); Text(person.isAgent ? "Agent" : "Person").foregroundStyle(.secondary) }
                }
                .disabled(busy)
                .accessibilityIdentifier("add-person-\(person.pubkey)")
            }
        }
        .padding().hiveSheetFrame().interactiveDismissDisabled(busy)
        .task { load() }
    }
    private func load() {
        guard !busy else { return }; busy = true; error = nil
        let client = store.client
        Task {
            do {
                let config = try await client.chatConfig()
                let roster = try await client.members(channelId)
                guard client.baseURL == store.client.baseURL else { busy = false; return }
                owner = config.ownerPubkey; members = roster
                if canEdit {
                    let service = OwnerServiceClient(baseURL: client.baseURL, owner: owner, reason: "Choose people to add to this project")
                    people = try await service.call("/api/people", as: HivePeople.self).members
                }
                loaded = true
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func add(_ pubkey: String) {
        guard !busy else { return }; busy = true; error = nil
        let client = store.client
        Task {
            do {
                let config = try await client.chatConfig()
                let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Add a project member", server: client.baseURL)
                do {
                    let next = try await OwnerToolSession(client: client, config: config, signer: signer)
                        .memberChange(channelId: channelId, pubkey: pubkey, add: true)
                    await signer.release()
                    guard client.baseURL == store.client.baseURL else { busy = false; return }
                    busy = false
                    onAdded(next, pubkey)
                    dismiss()
                    await store.refresh()
                    return
                } catch { await signer.release(); throw error }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

struct AgentRestartView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var agents: [AgentDirectory.Agent] = []
    @State private var restarting: AgentDirectory.Agent?
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Restart an agent").hiveFont(.title2).bold(); Spacer(); Button("Close") { dismiss() }.disabled(busy) }
            Text("Restarting interrupts that agent's active work in every channel.").foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            if let notice { Text(notice) }
            if busy { ProgressView() }
            List(agents) { agent in
                HStack { Text(agent.title); Spacer(); Button("Restart…") { restarting = agent }.disabled(busy) }
            }
            Button("Refresh agents") { load() }.disabled(busy)
            if agents.isEmpty && !busy && error == nil { Text("No agents are available to restart.").foregroundStyle(.secondary) }
        }
        .padding().hiveSheetFrame().interactiveDismissDisabled(busy)
        .task { load() }
        .confirmationDialog("Restart \(restarting?.title ?? "agent")?", isPresented: Binding(get: { restarting != nil }, set: { if !$0 { restarting = nil } }), titleVisibility: .visible) {
            if let agent = restarting { Button("Restart agent", role: .destructive) { restart(agent) } }
        } message: { Text("This interrupts active work in every channel.") }
    }
    private func load() {
        guard !busy else { return }; busy = true; error = nil
        Task {
            do { agents = try await store.client.agents().filter { $0.restartable == true && $0.name != nil } }
            catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func restart(_ agent: AgentDirectory.Agent) {
        guard !busy, let name = agent.name else { return }; busy = true; error = nil; notice = nil; restarting = nil
        guard name.range(of: "^[a-z][a-z0-9-]{0,31}$", options: .regularExpression) != nil else { busy = false; error = "Invalid agent name."; return }
        let client = store.client
        Task {
            do {
                let config = try await client.chatConfig()
                let service = OwnerServiceClient(baseURL: client.baseURL, owner: config.ownerPubkey, reason: "Restart \(agent.title)")
                struct Receipt: Decodable { let restarted: Bool; let name: String; let unit: String }
                let receipt = try await service.call("/api/agents/\(name)/restart", method: "POST", payload: Data("{}".utf8), as: Receipt.self)
                guard receipt.restarted, receipt.name == name else { throw PublishFailure.unexpectedResponse }
                guard client.baseURL == store.client.baseURL else { busy = false; return }
                notice = "Restarted \(agent.title)."
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
#endif
