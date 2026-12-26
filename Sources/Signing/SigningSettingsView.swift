#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

struct SigningSettingsView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var nsec = ""
    @State private var result: String?
    @State private var busy = false
    @State private var confirmRemoval = false

    #if os(macOS)
    static let approvalHint = "Touch ID or your login password approves a send, then further sends for 15 minutes. Locking the screen or sleep ends that early."
    #else
    static let approvalHint = "Face ID, Touch ID or your passcode approves each send."
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Signing identity").hiveFont(.headline)
            Text("Save your existing nsec on this device. \(Self.approvalHint) Keep a separate recovery copy; this key does not sync to iCloud.")
                .hiveFont(.caption).foregroundStyle(.secondary)
            SecureField("nsec private key", text: $nsec)
                .hiveNoAutocapitalization().autocorrectionDisabled()
                .accessibilityLabel("Signing private key")
                .disabled(busy)
            Button("Save signing identity") {
                busy = true; result = nil
                let client = store.client
                let input = nsec
                nsec = ""
                Task {
                    do {
                        let owner: String
                        do {
                            let status = try await SelfHosting.status(client.baseURL)
                            if let pin = try ServerTrust.pin(client.baseURL) { try ServerTrust.compare(pin, status) }
                            guard let found = status.owner, status.claimed else { throw SigningError.wrongIdentity }
                            owner = found
                        } catch ServerTrust.Failure.unavailable(404) {
                            guard try ServerTrust.pin(client.baseURL) == nil else { throw ServerTrust.Failure.identityChanged }
                            owner = try await client.chatConfig().ownerPubkey
                        }
                        try await Task.detached { try SigningKeychain.store(nsec: input, owner: owner, server: client.baseURL) }.value
                        UserDefaults.standard.set(owner, forKey: SelfHosting.identityPreference(client.baseURL))
                        result = "Signing identity saved on this device."
                    } catch { result = error.localizedDescription }
                    busy = false
                }
            }.disabled(nsec.isEmpty || busy)
            Button("Remove signing identity", role: .destructive) { confirmRemoval = true }.disabled(busy)
            if busy { ProgressView() }
            if let result { Text(result).hiveFont(.caption) }
        }
        .confirmationDialog("Remove this device's signing key?", isPresented: $confirmRemoval) {
            Button("Remove signing identity", role: .destructive) {
                busy = true
                let server = store.client.baseURL
                Task {
                    do {
                        try await Task.detached { try SigningKeychain.remove(server: server) }.value
                        result = "Signing identity removed from this device."
                    } catch { result = error.localizedDescription }
                    busy = false
                }
            }
        }
    }
}
#endif
