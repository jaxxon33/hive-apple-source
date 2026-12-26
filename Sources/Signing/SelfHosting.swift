#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI
import Security
import P256K

enum SelfHosting {
    static func status(_ server: URL) async throws -> ServerSetupStatus { try await ServerTrust.fetch(server) }

    static func normalAPIReady(_ server: URL) async -> Bool {
        var request = URLRequest(url: server.appendingPathComponent("api/auth/device"))
        request.timeoutInterval = 5; request.httpShouldHandleCookies = false
        guard let (_, response) = try? await HiveTransport.session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    static func identityPreference(_ server: URL) -> String { "hive2.setup.identity." + server.absoluteString }
    static func identity(_ server: URL) -> String? { UserDefaults.standard.string(forKey: identityPreference(server)) }

    /// Persist before claiming. A retry or app restart must use the same key.
    static func generate(_ server: URL) throws -> String {
        if let saved = identity(server) { return saved }
        var bytes = Data(count: 32)
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        let result = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard result == errSecSuccess else { throw SigningError.keychain(result) }
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: bytes)
        let pubkey = key.xonly.bytes.map { String(format: "%02x", $0) }.joined()
        try SigningKeychain.store(nsec: RecoveryKey.encode(bytes), owner: pubkey, server: server)
        UserDefaults.standard.set(pubkey, forKey: identityPreference(server))
        return pubkey
    }

    static func importRecovery(_ nsec: String, server: URL) throws -> String {
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: Nsec.decode(nsec))
        let pubkey = key.xonly.bytes.map { String(format: "%02x", $0) }.joined()
        if let existing = identity(server), existing != pubkey { throw SigningError.wrongIdentity }
        try SigningKeychain.store(nsec: nsec, owner: pubkey, server: server)
        UserDefaults.standard.set(pubkey, forKey: identityPreference(server))
        return pubkey
    }

    static func pairOwner(server: URL, owner: String, signer: AuthorizedSigner) async throws -> PairingPoll {
        let client = HiveClient(baseURL: server)
        let start = try await client.startPairing(label: HiveDeviceName.current)
        let payload = try JSONSerialization.data(withJSONObject: ["action": "approve", "userCode": start.userCode, "scope": "triage"])
        let request = try await signer.ownerRequest(endpoint: server.appendingPathComponent("api/auth/devices").absoluteString, method: "POST", body: payload)
        let (data, response) = try await HiveTransport.session.data(for: request)
        ServerTrust.observe(response)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["approved"] as? Bool == true else {
            throw APIError(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Owner access is saved. Try Connect this device again to finish background read access.")
        }
        let poll = try await client.pollPairing(deviceCode: start.deviceCode)
        guard poll.status == "approved", let token = poll.token, poll.scope == "triage" else { throw PublishFailure.unexpectedResponse }
        try DeviceToken.save(token, for: server)
        return poll
    }
}

struct FirstOwnerSetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var recoveryInput = ""
    @State private var showGuide = false
    @EnvironmentObject private var store: HiveStore
    @State private var status: ServerSetupStatus?
    @State private var code = ""
    @State private var busy = false
    @State private var message: String?
    @State private var recovery = ""
    @State private var backedUp = false
    @State private var identity: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set up your server").hiveFont(.headline)
            Text("Hive connects to a server you operate. Install the Hive server package first, then enter its HTTPS address above.").hiveFont(.caption).foregroundStyle(.secondary)
            Button("Server setup guide") { showGuide = true }
                .hiveComposerPresentation(isPresented: $showGuide) { SelfHostingGuideView() }
            Button("Check server setup") { check() }.disabled(busy || !store.hasServer)
            if let status {
                Text("Server \(status.release ?? status.version.version) · \(status.claimed ? "Already claimed" : "Ready for its first owner")")
                Text("Installation: \(status.installPubkey ?? "Unavailable")").hiveFont(.caption).textSelection(.enabled)
                if status.ownerSource == "config" {
                    Text("Private deployment: ownership is managed in the server configuration. Use Signing identity and device pairing.").hiveFont(.caption)
                } else if status.claimed {
                    Text(identity == status.owner ? "The owner's signing identity is saved on this device." : "Import the owner's recovery key under Signing identity, then connect this device. Pairing another device does not make it an owner.").hiveFont(.caption).foregroundStyle(.secondary)
                    Button("Connect this owner device") { connect() }.disabled(busy)
                } else {
                    Button(identity == nil ? "Create my signing identity" : "Show recovery key") { generate() }.disabled(busy)
                    if !recovery.isEmpty {
                        Text("Store this recovery key in your password manager. Anyone with it controls your server. Hive does not sync it to iCloud.").hiveFont(.caption)
                        Text(recovery).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Button("Hide recovery key") { recovery = "" }
                    }
                    SecureField("Or import your existing recovery key", text: $recoveryInput).autocorrectionDisabled().hiveNoAutocapitalization()
                    Button("Use my recovery key") { importRecovery() }.disabled(busy || recoveryInput.isEmpty)
                    if identity != nil {
                        Toggle("I saved my recovery key separately", isOn: $backedUp)
                        SecureField("First-owner claim code from your server", text: $code).autocorrectionDisabled().hiveNoAutocapitalization()
                        Button("Claim my server") { claim() }.disabled(busy || !backedUp || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            if busy { ProgressView() }
            if let message { Text(message).hiveFont(.caption) }
        }
        .onChange(of: store.baseURLString) { _, _ in status = nil; identity = nil; recovery = ""; code = ""; backedUp = false; message = nil }
        .onDisappear { recovery = ""; code = ""; recoveryInput = "" }
        .onChange(of: scenePhase) { _, phase in if phase != .active { recovery = ""; recoveryInput = "" } }
    }
    private func check() {
        let server = store.client.baseURL
        run {
            let found = try await SelfHosting.status(server)
            guard server == store.client.baseURL else { return }
            try ServerTrust.remember(server, status: found, claimingOwner: SelfHosting.identity(server))
            status = found; identity = SelfHosting.identity(server)
        }
    }
    private func generate() {
        let server = store.client.baseURL
        run {
            let pubkey = try await Task.detached { try SelfHosting.generate(server) }.value
            let key = try await Task.detached { try SigningKeychain.load(owner: pubkey, reason: "Back up your Hive signing identity", server: server) }.value
            guard server == store.client.baseURL else { return }
            identity = pubkey; recovery = RecoveryKey.encode(key.dataRepresentation)
        }
    }
    private func importRecovery() {
        let input = recoveryInput; recoveryInput = ""
        let server = store.client.baseURL
        run {
            let pubkey = try await Task.detached { try SelfHosting.importRecovery(input, server: server) }.value
            guard server == store.client.baseURL else { return }
            identity = pubkey
            message = "Recovery identity saved. Use the claim code to finish setup."
        }
    }
    private func connect() {
        guard let owner = status?.owner else { return }
        let server = store.client.baseURL
        run {
            let signer = AuthorizedSigner(owner: owner, reason: "Connect this Hive owner device", server: server)
            do { _ = try await SelfHosting.pairOwner(server: server, owner: owner, signer: signer); await signer.release() }
            catch { await signer.release(); throw error }
            guard server == store.client.baseURL else { return }
            store.completedOwnerSetup(); await store.refresh(); message = "This device is connected."
        }
    }
    private func claim() {
        guard let owner = identity else { return }
        let server = store.client.baseURL, claimCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        recovery = ""
        run {
            ServerTrust.invalidateCache()
            defer { ServerTrust.invalidateCache() }
            let service = OwnerServiceClient(baseURL: server, owner: owner, reason: "Claim your Hive server")
            // Reuse the saved identity after an uncertain receipt. A claimed
            // server must report this exact owner before setup may continue.
            let current = try await SelfHosting.status(server)
            if !current.claimed {
                struct Receipt: Decodable { let ok: Bool; let owner: String }
                let receipt = try await service.call("/api/setup/claim", method: "POST", body: ["code": claimCode], as: Receipt.self)
                guard receipt.ok, receipt.owner == owner else { throw SigningError.wrongIdentity }
            } else if current.owner != owner { throw SigningError.wrongIdentity }
            var ready: ServerSetupStatus?
            for _ in 0..<15 {
                if let found = try? await SelfHosting.status(server), found.claimed, found.owner == owner, await SelfHosting.normalAPIReady(server) { ready = found; break }
                try await Task.sleep(for: .seconds(1))
            }
            guard let ready else { throw APIError(status: 0, message: "Claim sent. Your identity is saved; check server setup again when the server restarts.") }
            try ServerTrust.remember(server, status: ready, claimingOwner: owner)
            let signer = AuthorizedSigner(owner: owner, reason: "Connect your new Hive server", server: server)
            do { _ = try await SelfHosting.pairOwner(server: server, owner: owner, signer: signer); await signer.release() }
            catch { await signer.release(); throw error }
            guard server == store.client.baseURL else { return }
            store.completedOwnerSetup()
            status = ready; code = ""; message = "Your server is claimed and this device is connected. Open Agents to create your first agent."
            await store.refresh()
        }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy = true; message = nil
        Task { do { try await action() } catch { message = error.localizedDescription }; busy = false }
    }
}
#endif
