#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

/// Owner approval and membership writes remain on the protected phone/Mac signer.
struct TVPosterManagementView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var input = ""
    @State private var posters: [Poster] = []
    @State private var operation: AccessDraft?
    @State private var busy = false
    @State private var result: String?
    @State private var revoke: Poster?
    struct Poster: Decodable, Identifiable {
        let pubkey: String
        let label: String
        let approvedAt: String
        var id: String { pubkey }
    }
    struct PosterList: Decodable { let posters: [Poster]? }
    struct Approval: Decodable { let approved: Bool }
    struct Revocation: Decodable { let revoked: Bool }
    struct AccessDraft: Codable {
        let pubkey: String
        let revoking: Bool
        var revoked = false
        var completedChannels: Set<String> = []
        var pending: SignedNostrEvent?
        var relayCompleted: Bool?
        var skippedProjects: [String]?
    }
    private var storageKey: String { "hive2.tv.accessDraft.\(store.baseURLString)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TV posting").hiveFont(.headline)
            Text("Enter the public key shown on the TV. Approval adds the TV to projects you own. Your private key stays on this device.")
                .hiveFont(.caption).foregroundStyle(.secondary)
            TextField("TV public key (64 hex characters)", text: $input)
                .hiveNoAutocapitalization().autocorrectionDisabled()
                .disabled(busy || operation != nil)
            Button(operation == nil ? "Approve TV posting" : "Resume TV project access") {
                if operation == nil {
                    let key = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard NostrIdentity.validPubkey(key) else { result = "Enter the full 64-character TV public key."; return }
                    operation = AccessDraft(pubkey: key, revoking: false); save()
                }
                resume()
            }.disabled(busy || (input.isEmpty && operation == nil))
            if let operation {
                Text("\(operation.revoking ? "Revoking" : "Approving") \(operation.pubkey). Confirmed project steps: \(operation.completedChannels.count). Retry preserves unfinished work.")
                    .hiveFont(.caption).foregroundStyle(.secondary)
            }
            Button("Show TVs with posting access") { load() }.disabled(busy)
            ForEach(posters) { poster in
                VStack(alignment: .leading, spacing: 8) {
                    Text(poster.label).bold()
                    Text(poster.pubkey).hiveFont(.caption, design: .monospaced)
                    HStack {
                        Button("Refresh project access") {
                            operation = AccessDraft(pubkey: poster.pubkey, revoking: false); save(); resume()
                        }.disabled(busy || operation != nil)
                        Button("Revoke posting", role: .destructive) { revoke = poster }
                            .disabled(busy || operation != nil)
                    }
                }
            }
            if busy { ProgressView("Confirming TV access…") }
            if let result { Text(result).hiveFont(.caption) }
        }
        .task(id: store.baseURLString) {
            operation = nil; posters = []; result = nil
            if let bytes = UserDefaults.standard.data(forKey: storageKey) {
                operation = try? JSONDecoder().decode(AccessDraft.self, from: bytes)
            }
        }
        .confirmationDialog("Revoke posting for \(revoke?.label ?? "this TV") and remove its project memberships?", isPresented: Binding(
            get: { revoke != nil }, set: { if !$0 { revoke = nil } })) {
            if let poster = revoke {
                Button("Revoke TV posting", role: .destructive) {
                    operation = AccessDraft(pubkey: poster.pubkey, revoking: true); save(); revoke = nil; resume()
                }
            }
        }
    }
    private func save() {
        if let operation, let bytes = try? JSONEncoder().encode(operation) {
            UserDefaults.standard.set(bytes, forKey: storageKey)
        }
    }
    private func load() {
        guard !busy else { return }; busy = true; result = nil
        let hiveClient = store.client
        Task {
            do {
                let config = try await hiveClient.chatConfig()
                let client = OwnerServiceClient(baseURL: hiveClient.baseURL, owner: config.ownerPubkey)
                posters = try await client.call("/api/auth/devices", as: PosterList.self).posters ?? []
            } catch { result = error.localizedDescription }
            busy = false
        }
    }
    private func resume() {
        guard !busy, let saved = operation else { return }; busy = true; result = nil
        let hiveClient = store.client
        Task {
            do {
                let config = try await hiveClient.chatConfig()
                guard NostrIdentity.validPubkey(saved.pubkey), saved.pubkey != config.ownerPubkey else { throw SigningError.wrongIdentity }
                let client = OwnerServiceClient(baseURL: hiveClient.baseURL, owner: config.ownerPubkey)
                // Remove alias/agent permission before touching memberships. A partial
                // revoke can resume without letting the TV continue posting as the owner.
                if saved.revoking && !saved.revoked {
                    _ = try await client.call("/api/auth/devices", method: "POST",
                        body: ["action": "revoke-poster", "pubkey": saved.pubkey], as: Revocation.self)
                    operation?.revoked = true; save()
                }
                let payload = try await hiveClient.triage()
                let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: saved.revoking ? "Revoke TV project access" : "Approve TV project access", server: hiveClient.baseURL)
                do {
                    let relayKind = saved.revoking ? 9031 : 9030
                    if let pending = operation?.pending, pending.kind == relayKind {
                        try await submitStep(signer: signer, config: config, kind: relayKind,
                            tags: [["p", saved.pubkey]])
                        operation?.relayCompleted = true; save()
                    }
                    let pendingChannel = operation?.pending?.tags.first(where: { $0.first == "h" })?.dropFirst().first
                    let channels = payload.channels.filter { $0.channelType != "dm" }.sorted {
                        if $0.channelId == $1.channelId { return false }
                        if $0.channelId == pendingChannel { return true }
                        if $1.channelId == pendingChannel { return false }
                        return $0.channelId < $1.channelId
                    }
                    for channel in channels {
                        if operation?.completedChannels.contains(channel.channelId) == true { continue }
                        let members = try await hiveClient.members(channel.channelId)
                        guard members.contains(where: { $0.pubkey == config.ownerPubkey && $0.role == "owner" }) else {
                            if !(operation?.skippedProjects ?? []).contains(channel.title) {
                                operation?.skippedProjects = (operation?.skippedProjects ?? []) + [channel.title]; save()
                            }
                            continue
                        }
                        let present = members.contains { $0.pubkey == saved.pubkey }
                        if present == saved.revoking {
                            let kind = saved.revoking ? 9001 : 9000
                            let tags = [["h", channel.channelId], ["p", saved.pubkey]]
                            try await submitStep(signer: signer, config: config, kind: kind, tags: tags)
                        }
                        operation?.pending = nil
                        operation?.completedChannels.insert(channel.channelId); save()
                    }
                    if operation?.relayCompleted != true {
                        try await submitStep(signer: signer, config: config, kind: relayKind,
                            tags: [["p", saved.pubkey]])
                        operation?.relayCompleted = true; save()
                    }
                    await signer.release()
                } catch { await signer.release(); throw error }
                if !saved.revoking {
                    let receipt = try await client.call("/api/auth/devices", method: "POST",
                        body: ["action": "approve-poster", "pubkey": saved.pubkey, "label": TVPostingPermission.label], as: Approval.self)
                    guard receipt.approved else { throw PublishFailure.unexpectedResponse }
                }
                let skipped = operation?.skippedProjects ?? []
                UserDefaults.standard.removeObject(forKey: storageKey); operation = nil; input = ""
                result = saved.revoking ? "TV posting revoked and project access removed." : "TV posting approved and project access confirmed."
                if !skipped.isEmpty { result = (result ?? "") + " Skipped projects you do not own: " + skipped.joined(separator: ", ") + "." }
                posters = try await client.call("/api/auth/devices", as: PosterList.self).posters ?? []
                await store.refresh()
            } catch { result = error.localizedDescription; save() }
            busy = false
        }
    }
    private func submitStep(signer: AuthorizedSigner, config: ChatConfig, kind: Int, tags: [[String]]) async throws {
        let publisher = RelayPublisher(config: config)
        let event: SignedNostrEvent?
        if let pending = operation?.pending {
            guard pending.pubkey == config.ownerPubkey, pending.kind == kind, pending.tags == tags,
                  pending.content.isEmpty else { throw SigningError.invalidEvent }
            if kind == 9030 || kind == 9031 {
                // These commands mutate membership without storing an event.
                // Re-add is idempotent; revoke accepts only a matching absent-member receipt.
                if abs(Date().timeIntervalSince1970 - Double(pending.created_at)) >= 600 {
                    event = try await signer.sign(kind: kind, tags: tags, content: "")
                } else { event = pending }
            } else {
                event = try await PendingSendRecovery.resolve(pending, lookup: { previous in
                    let request = try await signer.queryRequest(event: previous, endpoint: config.nip98EventsUrl)
                    return try await publisher.contains(previous, request: request)
                }, refresh: { previous in
                    try await signer.sign(kind: previous.kind, tags: previous.tags, content: previous.content)
                })
            }
        } else { event = try await signer.sign(kind: kind, tags: tags, content: "") }
        if let event {
            operation?.pending = event; save()
            let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
            try await publisher.submit(request, event: event)
        }
        operation?.pending = nil; save()
    }

}
#endif
