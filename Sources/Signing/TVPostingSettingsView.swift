#if HIVE2 && os(tvOS)
import SwiftUI
import CoreImage.CIFilterBuiltins

struct TVPostingSettingsView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var pubkey = TVPostingKeychain.pubkey
    @State private var status: String?
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Posting from Apple TV").hiveFont(.headline)
            if let pubkey {
                Text(pubkey).hiveFont(.caption, design: .monospaced)
                    .accessibilityIdentifier("tv-posting-pubkey")
                Text("Scan this public key or enter it under TV posting in Hive 2 Settings on your phone. Approve it there before sending.")
                    .hiveFont(.caption).foregroundStyle(.secondary)
                if let image = PostingQR.image(pubkey) {
                    Image(uiImage: image).interpolation(.none).resizable().frame(width: 220, height: 220)
                }
                Button("Check posting approval") { check() }.disabled(busy)
            } else {
                Text("Create a separate posting key for this TV. Your personal signing key stays on your phone.")
                    .hiveFont(.caption).foregroundStyle(.secondary)
                Button("Enable posting from this TV") {
                    busy = true
                    Task {
                        do { pubkey = try await Task.detached { try TVPostingKeychain.enable() }.value; status = "Key created. Awaiting approval on your phone." }
                        catch { status = error.localizedDescription }
                        busy = false
                    }
                }.disabled(busy)
            }
            Text("Revoke this TV’s posting access from TV posting in your phone’s Settings. Disconnecting view/triage access is separate.")
                .hiveFont(.caption).foregroundStyle(.secondary)
            if let status { Text(status).hiveFont(.caption) }
            if busy { ProgressView() }
        }
    }
    private func check() {
        guard !busy, let pubkey else { return }; busy = true
        Task {
            let signer = AuthorizedSigner(owner: pubkey, reason: "Publish your TV profile")
            do {
                let config = try await store.client.chatConfig()
                try await TVPostingProfile.publish(signer: signer, pubkey: pubkey, config: config)
                status = "Posting approved for this Apple TV. Open a project to reply or start a thread."
            } catch { status = error.localizedDescription }
            await signer.release(); busy = false
        }
    }
}

private enum PostingQR {
    static func image(_ pubkey: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(pubkey.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
#endif
