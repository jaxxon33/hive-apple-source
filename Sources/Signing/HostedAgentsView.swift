#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

struct HostedAgent: Decodable, Identifiable {
    let id: String
    let name: String
    let pubkey: String
    let state: String
    let providerId: String
    let model: String
    let lastError: String?
}
struct HostedProvider: Decodable, Identifiable {
    let id: String
    let kind: String
    let baseUrl: String?
    let hasKey: Bool
    /// For a subscription connection, the vendor app it runs (`claude`, `chatgpt`, `antigravity`, `grok`).
    let subscription: String?
    let signIn: HostedSignIn?
}
/// The server's last check of a subscription sign-in (`POST /api/hosted/providers/{id}/check`).
struct HostedSignIn: Decodable {
    let signedIn: Bool
    let models: [String]
    let error: String?
    let checkedAt: String
}
/// Subscriptions run the vendor's own coding app on the owner's plan. The owner signs in on the
/// server itself (`sudo ./hive login <cli>`); the sign-in never passes through Hive.
enum HostedPlan {
    static func cli(_ kind: String) -> String? { kind.hasSuffix("-subscription") ? String(kind.dropLast("-subscription".count)) : nil }
    static func name(_ cli: String) -> String {
        ["claude": "Claude", "chatgpt": "ChatGPT", "antigravity": "Google Antigravity", "grok": "Grok"][cli] ?? cli
    }
}
struct HostedCreate: Codable {
    let requestId: String
    let name: String
    let instructions: String
    let providerId: String
    let model: String
}

struct HostedAgentsView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var agents: [HostedAgent] = []
    @State private var providers: [HostedProvider] = []
    @State private var status: ServerSetupStatus?
    @State private var name = ""
    @State private var instructions = ""
    @State private var provider = ""
    @State private var model = ""
    @State private var consent = false
    @State private var connectionID = ""
    @State private var endpoint = ""
    @State private var apiKey = ""
    @State private var connectionMessage: String?
    @State private var connectionFailed = false
    @State private var pending: HostedCreate?
    @State private var discarding = false
    @State private var busy = false
    @State private var message: String?
    @State private var stopping: HostedAgent?
    @State private var project = ""
    @State private var newProject = false
    private var chosenProvider: HostedProvider? { providers.first { $0.id == provider } }
    private var storageKey: String {
        "hive2.hosted.create.\(store.baseURLString).\(status?.installPubkey ?? "").\(status?.owner ?? "")"
    }
    private var subscriptionKinds: [String] {
        guard status?.capabilities.hosted.capabilities?.contains("subscription-providers-v1") == true else { return [] }
        return (status?.capabilities.hosted.providerKinds ?? []).filter { HostedPlan.cli($0) != nil }
    }
    private var supported: Bool {
        status?.capabilities.hosted.available == true && status?.capabilities.hosted.capabilities?.contains("agent-create-request-id-v1") == true
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Text("Agents").hiveFont(.title2).bold(); Spacer(); Button("Close") { dismiss() }.disabled(busy) }
                Text("Agents run on your server. Provider requests can incur charges. Start and stop control the worker; a running process does not confirm a reply.").hiveFont(.caption).foregroundStyle(.secondary)
                if let message { Text(message).hiveFont(.caption) }
                if busy { ProgressView() }
                Button("Refresh agents and connections") { load() }.disabled(busy)
                if supported {
                    Picker("Project for agent access", selection: $project) {
                        Text("Choose a project").tag("")
                        ForEach(store.channels.filter { $0.channelType != "dm" }) { Text($0.title).tag($0.channelId) }
                    }
                    Button("New project…") { newProject = true }
                        .hiveComposerPresentation(isPresented: $newProject) { NewProjectView(hostedAgents: agents.map { ($0.pubkey, $0.name) }) }
                    ForEach(agents) { agent in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(agent.name).bold()
                            Text("Process: \(agent.state) · \(agent.providerId) / \(agent.model)").hiveFont(.caption)
                            if let error = agent.lastError { Text(error).hiveFont(.caption).foregroundStyle(.red) }
                            Button("Add to chosen project") { addToProject(agent) }.disabled(busy || project.isEmpty)
                            HStack {
                                if agent.state == "awaiting_authorization" { Button("Authorize and start") { authorize(agent) }.disabled(busy) }
                                else {
                                    Button("Start") { lifecycle(agent, action: "start") }.disabled(busy || agent.state == "running")
                                    Button("Stop…", role: .destructive) { stopping = agent }.disabled(busy || agent.state == "stopped")
                                }
                            }
                        }.padding(.vertical, 6)
                    }
                    Text("New agent").hiveFont(.headline)
                    if pending != nil {
                        Text("A creation is unfinished. Resume it with the same request so a lost reply cannot create a duplicate.").hiveFont(.caption)
                        Button("Resume creation") { create() }.disabled(busy)
                        Button("Discard saved retry…") { discarding = true }.disabled(busy)
                    } else {
                        TextField("Agent name", text: $name)
                        TextField("Day-to-day instructions", text: $instructions, axis: .vertical).lineLimit(3...8)
                        Picker("Provider connection", selection: $provider) {
                            Text("Choose a connection").tag("")
                            ForEach(providers) { Text($0.id).tag($0.id) }
                        }
                        TextField(chosenProvider?.subscription == nil ? "Model ID from this provider" : "Model (Check sign-in lists them)", text: $model).autocorrectionDisabled()
                        if let models = chosenProvider?.signIn?.models, !models.isEmpty {
                            Picker("Models on your plan", selection: $model) {
                                Text("Choose a model").tag("")
                                ForEach(models, id: \.self) { Text($0).tag($0) }
                            }
                        }
                        if let chosenProvider, let cli = chosenProvider.subscription {
                            Text("Messages, instructions and attachments from projects you add this agent to will be processed by \(HostedPlan.name(cli)) on your own plan, through your server. It answers only you.").hiveFont(.caption)
                            Toggle("I allow \(HostedPlan.name(cli)) to process that content", isOn: $consent)
                        } else if let chosenProvider {
                            Text("Messages, instructions and attachments from projects you add this agent to will be processed through your server by \(chosenProvider.baseUrl ?? chosenProvider.kind).").hiveFont(.caption)
                            Toggle("I allow this provider to process that content", isOn: $consent)
                        }
                        Button("Create agent") { create() }.disabled(busy || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chosenProvider == nil || !consent)
                    }
                    Divider()
                    if !subscriptionKinds.isEmpty {
                        Text("Use your own subscription").hiveFont(.headline)
                        Text("Agents can run on your own plan instead of an API key. You sign in once, in your server's terminal; the sign-in stays on your server and Hive never sees it. These agents answer only you.").hiveFont(.caption).foregroundStyle(.secondary)
                        ForEach(subscriptionKinds, id: \.self) { kind in
                            let cli = HostedPlan.cli(kind) ?? kind
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(HostedPlan.name(cli)) (my subscription)").bold()
                                if let connection = providers.first(where: { $0.kind == kind }) {
                                    Text(signInText(connection)).hiveFont(.caption)
                                    Text("To sign in, run this on your server: sudo ./hive login \(cli)").hiveFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                    Button("Check sign-in") { checkSignIn(connection) }.disabled(busy)
                                } else {
                                    Button("Add \(HostedPlan.name(cli))") { addSubscription(kind) }.disabled(busy)
                                }
                            }.padding(.vertical, 6)
                        }
                        Divider()
                    }
                    Text("Add an OpenAI-compatible connection").hiveFont(.headline)
                    Text("Enter your own endpoint and model ID. Compatibility must be checked with that provider. The key is sent only to this server and is never published to the relay.").hiveFont(.caption).foregroundStyle(.secondary)
                    TextField("Connection ID", text: $connectionID).autocorrectionDisabled().hiveNoAutocapitalization()
                        .accessibilityIdentifier("provider-id-input").disabled(busy)
                    Text("Use 1–40 lowercase letters or digits. Hyphens are optional; spaces are not allowed.").hiveFont(.caption).foregroundStyle(.secondary)
                    TextField("Provider API base URL", text: $endpoint).autocorrectionDisabled().hiveNoAutocapitalization().accessibilityIdentifier("provider-endpoint-input").disabled(busy)
                    SecureField("Provider API key (if required)", text: $apiKey).disabled(busy)
                    Button("Add connection") { saveProvider() }.disabled(busy)
                    if let connectionMessage {
                        Text(connectionMessage).hiveFont(.caption)
                            .foregroundStyle(connectionFailed ? Color.red : Color.secondary)
                            .accessibilityIdentifier("provider-feedback")
                    }
                    Text("Editing an agent or replacing a provider connection is unavailable in this server version. Stop an agent to pause it without losing its identity or memberships.").hiveFont(.caption).foregroundStyle(.secondary)
                } else if status != nil { Text("Update this server to use hosted agent management safely.") }
            }.padding()
        }
        .hiveSheetFrame().interactiveDismissDisabled(busy)
        .task { load() }
        .onChange(of: provider) { _, _ in consent = false }
        .onDisappear { apiKey = "" }
        .confirmationDialog("Discard saved creation retry?", isPresented: $discarding) {
            Button("Discard saved retry", role: .destructive) {
                UserDefaults.standard.removeObject(forKey: storageKey); pending = nil
                message = "Retry discarded. Check the agent list before starting another creation; an agent may already exist."
            }
        } message: { Text("This does not delete an agent. A lost receipt may mean it already exists; check the list before creating another.") }
        .confirmationDialog("Stop \(stopping?.name ?? "agent")?", isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } })) {
            if let agent = stopping { Button("Stop agent", role: .destructive) { lifecycle(agent, action: "stop") } }
        } message: { Text("This interrupts active work in every project. It stays stopped after a server restart until you start it.") }
    }
    private func operate(onFailure: (@MainActor (String) -> Void)? = nil, _ work: @escaping @MainActor (OwnerToolSession) async throws -> Void) {
        guard !busy else { return }; busy = true; message = nil
        let client = store.client
        let connection = store.connectionID
        Task {
            do {
                try await ServerTrust.verify(client.baseURL)
                let config = try await client.chatConfig()
                let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Manage your hosted Hive agents", server: client.baseURL)
                guard connection == store.connectionID else { throw PublishFailure.refused("The server changed. Reopen this action.") }
                do { try await work(OwnerToolSession(client: client, config: config, signer: signer)); await signer.release() }
                catch { await signer.release(); throw error }
            } catch { message = error.localizedDescription; onFailure?(error.localizedDescription) }
            busy = false
        }
    }
    private func list(_ session: OwnerToolSession) async throws {
        struct Agents: Decodable { let agents: [HostedAgent] }
        struct Providers: Decodable { let providers: [HostedProvider] }
        let a = try await session.call("/api/hosted/agents", as: Agents.self)
        let p = try await session.call("/api/hosted/providers", as: Providers.self)
        guard session.client.baseURL == store.client.baseURL else { return }
        agents = a.agents; providers = p.providers
    }
    private func load() {
        guard !busy else { return }
        // Capability discovery is anonymous. A server without hosting never
        // prompts for the signing key merely to explain that limitation.
        busy = true; message = nil
        let server = store.client.baseURL
        Task {
            do {
                let found = try await SelfHosting.status(server)
                guard server == store.client.baseURL else { busy = false; return }
                status = found
                if let bytes = UserDefaults.standard.data(forKey: storageKey) { pending = try JSONDecoder().decode(HostedCreate.self, from: bytes) }
                busy = false
                if supported { operate { try await list($0) } }
            } catch { message = error.localizedDescription; busy = false }
        }
    }
    private func create() {
        let pendingKey = storageKey
        operate { session in
            let draft: HostedCreate
            if let pending { draft = pending }
            else {
                guard consent, chosenProvider != nil, name.count <= 60, instructions.utf8.count <= 20_000, model.utf8.count <= 200 else { throw PublishFailure.refused("Check the agent name, instructions, provider and model.") }
                draft = HostedCreate(requestId: UUID().uuidString, name: name.trimmingCharacters(in: .whitespacesAndNewlines), instructions: instructions, providerId: provider, model: model.trimmingCharacters(in: .whitespacesAndNewlines))
                try UserDefaults.standard.set(JSONEncoder().encode(draft), forKey: pendingKey)
                pending = draft
            }
            let agent = try await session.call("/api/hosted/agents", method: "POST", body: JSONEncoder().encode(draft), as: HostedAgent.self)
            _ = try await authorizeAgent(agent, session: session)
            guard session.client.baseURL == store.client.baseURL else { return }
            UserDefaults.standard.removeObject(forKey: pendingKey); pending = nil
            name = ""; instructions = ""; model = ""; consent = false
            try await list(session)
            message = "Agent created. Add it to a project above, or tap New project… and pick it, then send it a message to check the reply."
        }
    }
    private func authorizeAgent(_ agent: HostedAgent, session: OwnerToolSession) async throws -> HostedAgent {
        guard NostrIdentity.validPubkey(agent.pubkey), agent.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { throw PublishFailure.unexpectedResponse }
        let tag = try await session.signer.agentAuthorization(pubkey: agent.pubkey)
        return try await session.call("/api/hosted/agents/\(agent.id)/authorize", method: "POST", body: JSONSerialization.data(withJSONObject: ["authTag": tag]), as: HostedAgent.self)
    }
    private func addToProject(_ agent: HostedAgent) {
        let channel = project
        operate { session in
            guard UUID(uuidString: channel) != nil else { throw PublishFailure.badAddress }
            let roster = try await session.client.members(channel)
            guard roster.contains(where: { $0.pubkey == session.config.ownerPubkey && ["owner", "admin"].contains($0.role) }) else {
                throw PublishFailure.refused("Only the project owner or an admin can add agents.")
            }
            let tags = [["h", channel], ["p", agent.pubkey], ["role", "bot"]]
            let action = "hosted-member.\(channel).\(agent.pubkey)"
            if !roster.contains(where: { $0.pubkey == agent.pubkey && $0.role == "bot" }) {
                try await ChatToolPublisher.publish(baseURL: session.client.baseURL, config: session.config,
                    signer: session.signer, identity: session.config.ownerPubkey, action: action, kind: 9000, tags: tags, content: "")
            }
            let confirmed = try await session.client.members(channel)
            guard confirmed.contains(where: { $0.pubkey == agent.pubkey && $0.role == "bot" }) else { throw PublishFailure.refused("Membership was sent. Refresh the project to confirm it before messaging.") }
            try ChatTools.clearConfirmed(baseURL: session.client.baseURL, identity: session.config.ownerPubkey, action: action, kind: 9000, tags: tags)
            message = "Agent added as a bot. Open the project and select it when sending a message."
            await store.refresh()
        }
    }
    private func authorize(_ agent: HostedAgent) { operate { session in _ = try await authorizeAgent(agent, session: session); try await list(session) } }
    private func lifecycle(_ agent: HostedAgent, action: String) {
        stopping = nil
        operate { session in
            _ = try await session.call("/api/hosted/agents/\(agent.id)/\(action)", method: "POST", body: Data("{}".utf8), as: HostedAgent.self)
            try await list(session)
        }
    }
    private func signInText(_ connection: HostedProvider) -> String {
        guard let check = connection.signIn else { return "Sign-in not checked yet." }
        return check.signedIn ? "Signed in (checked \(check.checkedAt))." : (check.error ?? "Not signed in.")
    }
    private func addSubscription(_ kind: String) {
        guard let cli = HostedPlan.cli(kind) else { return }
        operate { session in
            let body: [String: Any] = ["kind": kind, "createOnly": true]
            _ = try await session.call("/api/hosted/providers/\(cli)", method: "PUT", body: JSONSerialization.data(withJSONObject: body), as: HostedProvider.self)
            try await list(session)
            provider = cli; consent = false
            message = "Added \(HostedPlan.name(cli)) (my subscription). Now sign in on your server: sudo ./hive login \(cli). Then tap Check sign-in."
        }
    }
    private func checkSignIn(_ connection: HostedProvider) {
        guard status?.capabilities.hosted.capabilities?.contains("provider-check-v1") == true else { message = "Update the server to check sign-ins."; return }
        operate { session in
            let check = try await session.call("/api/hosted/providers/\(connection.id)/check", method: "POST", body: Data("{}".utf8), as: HostedSignIn.self)
            try await list(session)
            message = check.signedIn ? "\(HostedPlan.name(connection.subscription ?? connection.id)) is signed in." : (check.error ?? "Not signed in.")
        }
    }
    private func saveProvider() {
        guard !busy else { return }
        let draft: HostedProviderDraft
        do {
            draft = try HostedProviderDraft(id: connectionID, endpoint: endpoint, hasAPIKey: !apiKey.isEmpty,
                                            existingIDs: Set(providers.map(\.id)))
        } catch {
            connectionFailed = true; connectionMessage = error.localizedDescription; return
        }
        let secret = apiKey; apiKey = ""
        connectionFailed = false; connectionMessage = "Adding connection…"
        operate(onFailure: { error in connectionFailed = true; connectionMessage = error }) { session in
            guard status?.capabilities.hosted.capabilities?.contains("provider-create-only-v1") == true else { throw PublishFailure.refused("Update the server before adding provider connections safely.") }
            var body: [String: Any] = ["kind": "openai-compatible", "baseUrl": draft.endpoint, "createOnly": true]
            if !secret.isEmpty { body["apiKey"] = secret }
            _ = try await session.call("/api/hosted/providers/\(draft.id)", method: "PUT", body: JSONSerialization.data(withJSONObject: body), as: HostedProvider.self)
            connectionID = ""; endpoint = ""; provider = draft.id; consent = false
            do { try await list(session) }
            catch { throw PublishFailure.refused("The connection was added, but refreshing failed. Use Refresh agents and connections to continue.") }
            connectionFailed = false; connectionMessage = "Connection \(draft.id) added."
        }
    }
}
#endif
