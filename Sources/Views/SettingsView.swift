import CoreImage.CIFilterBuiltins
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct SettingsView: View {
    @EnvironmentObject private var store: HiveStore
    #if HIVE2 && !os(tvOS)
    @State private var showAgentRestart = false
    @State private var showHostedAgents = false
    #endif

    #if HIVE2 && (os(iOS) || os(macOS))
    @State private var reviewedServer: URL?
    @State private var reviewedStatus: ServerSetupStatus?
    @State private var reviewedPin: ServerTrust.Pin?
    @State private var recoverySaved = false
    #endif
    @State private var serverInput = ""
    @State private var serverError: String?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                ViewThatFits(in: .horizontal) {
                    settingsLayout(horizontal: true)
                    settingsLayout(horizontal: false)
                }
            }
            #if !os(tvOS)
            .task(id: store.pairing?.deviceCode) {
                guard store.pairing != nil, store.scope == nil else { return }
                // Reveal the newly inserted code even in a short Settings window.
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo("pairing-code", anchor: .center)
            }
            #endif
        }
        .padding(PlatformLayout.padding)
        .onAppear { serverInput = store.baseURLString }
    }

    private func settingsLayout(horizontal: Bool) -> some View {
        let layout = horizontal ? AnyLayout(HStackLayout(alignment: .top, spacing: 40)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
        return layout {
            VStack(alignment: .leading, spacing: 30) {
                Text("Settings").hiveFont(.largeTitle).bold()
                TextField(AppIdentity.showsTelemetry ? "Hive backend address" : "buzz-ui address", text: $serverInput)
                    #if os(iOS)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    #elseif os(macOS)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    #endif
                Button("Save server address") {
                    let input = serverInput
                    Task {
                        do {
                            let normalized = try ServerAddress.normalize(input)
                            #if HIVE2
                            if let server = URL(string: normalized), !normalized.isEmpty {
                                do {
                                    let status = try await ServerTrust.fetch(server)
                                    try ServerTrust.remember(server, status: status)
                                    UserDefaults.standard.set(!status.claimed, forKey: "hive2.setup.pending." + normalized)
                                }
                                catch ServerTrust.Failure.unavailable(404) {
                                    guard try ServerTrust.pin(server) == nil else { throw ServerTrust.Failure.identityChanged }
                                }
                            }
                            #endif
                            try store.selectServer(normalized); serverInput = store.baseURLString; serverError = nil
                        } catch { serverError = error.localizedDescription }
                    }
                }.accessibilityIdentifier("save-server")
                #if HIVE2 && (os(iOS) || os(macOS))
                Button("Review changed server identity…") {
                    let input = serverInput
                    Task {
                        do {
                            let origin = try ServerAddress.normalize(input)
                            guard !origin.isEmpty, let server = URL(string: origin) else { throw ServerAddress.AddressError.invalid }
                            let status = try await ServerTrust.fetch(server)
                            reviewedPin = try ServerTrust.pin(server)
                            reviewedServer = server; reviewedStatus = status; recoverySaved = false
                        } catch { serverError = error.localizedDescription }
                    }
                }
                if let server = reviewedServer, let status = reviewedStatus {
                    Text(server.absoluteString).hiveFont(.caption)
                    Text("Previous installation: \(reviewedPin?.installation ?? "Not pinned")\nPrevious owner: \(reviewedPin?.owner ?? "Unclaimed")").hiveFont(.caption).textSelection(.enabled)
                    Text("New installation: \(status.installPubkey ?? "Private configuration")\nNew owner: \(status.owner ?? "Unclaimed")").hiveFont(.caption).textSelection(.enabled)
                    Text("Compare these keys with your server administrator. Trusting clears this address's signing key, device access and pending work on this device. Server data and other addresses stay intact.").hiveFont(.caption)
                    Toggle("I have a separate recovery key and want to clear this device's saved access", isOn: $recoverySaved)
                    Button("Trust this server and clear saved access", role: .destructive) {
                        Task {
                            do {
                                let current = try await ServerTrust.fetch(server)
                                try ServerTrust.compare(ServerTrust.Pin(installation: status.installPubkey, owner: status.owner), current)
                                try store.selectServer("")
                                try SigningKeychain.remove(server: server)
                                try DeviceToken.clearChecked(for: server)
                                let defaults = UserDefaults.standard
                                for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("hive2.draft." + server.absoluteString + ".") || key.hasPrefix("hive2.tool." + server.absoluteString + ".") || key.hasPrefix("hive2.hosted.create." + server.absoluteString + ".") || key == "hive2.projectDraft." + server.absoluteString || key == SelfHosting.identityPreference(server) { defaults.removeObject(forKey: key) }
                                try ServerBinding.writeShared(ServerTrust.key(server), ServerTrust.Pin(installation: current.installPubkey, owner: current.owner))
                                defaults.set(!current.claimed, forKey: "hive2.setup.pending." + server.absoluteString)
                                reviewedStatus = nil; reviewedServer = nil
                                try store.selectServer(server.absoluteString); serverInput = server.absoluteString; serverError = nil
                            } catch { serverError = error.localizedDescription }
                        }
                    }.disabled(!recoverySaved)
                    Button("Cancel identity review") { reviewedStatus = nil; reviewedServer = nil }
                }
                #endif
                if let serverError { Text(serverError).foregroundStyle(.red) }
                if AppIdentity.showsTelemetry {
                    Text("Use the backend’s configured public origin, including its exact scheme and port.")
                        .hiveFont(.caption).foregroundStyle(.secondary)
                }
                Text(pairedText).foregroundStyle(.secondary)
                Text("Build \(BuildInfo.commit)").hiveFont(.caption).foregroundStyle(.secondary)
                if store.scope == nil {
                    Button("Connect to Buzz") { begin() }.disabled(!store.hasServer)
                } else {
                    Button("Disconnect from Buzz on this device") { store.unpairLocally() }
                    Text(AppIdentity.showsTelemetry ? approvalHint : "To revoke it on the server too, use Paired devices on the web hive.")
                        .hiveFont(.caption).foregroundStyle(.secondary)
                }
                // Directly under Connect: a narrow window stacks the columns, and the
                // code used to land below every other setting.
                if let pairing = store.pairing, store.scope == nil {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(AppIdentity.showsTelemetry ? pairingHint : "Approve Buzz access on your signed-in iPhone: scan this code, or open /hive and enter")
                            .foregroundStyle(.secondary)
                        Text(formatted(pairing.userCode)).font(.system(size: 48, weight: .bold, design: .monospaced))
                            .id("pairing-code")
                        if !AppIdentity.showsTelemetry, let qr = qrImage("\(store.baseURLString)/hive?pair=\(pairing.userCode)") {
                            Image(platformImage: qr).interpolation(.none).resizable().frame(width: 280, height: 280)
                        }
                        Text("Waiting for approval…").foregroundStyle(.secondary)
                    }
                }
                if let pairingError = store.pairingError { Text(pairingError).foregroundStyle(.red) }
                if store.usageConfigured {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Quotas").hiveFont(.headline)
                        QuotaListView()
                        Text("Agent tiles show what is left in each agent's pool.").hiveFont(.caption).foregroundStyle(.secondary)
                    }
                }
                #if HIVE2 && (os(iOS) || os(macOS))
                Button("Restart an agent…") { showAgentRestart = true }
                    .hiveComposerPresentation(isPresented: $showAgentRestart) { AgentRestartView() }
                ThreadHistoryView()
                AppearanceSettingsView()
                FeedbackSettingsView()
                #if os(iOS)
                NotificationSettingsView()
                #endif
                Button("Agents…") { showHostedAgents = true }
                    .hiveComposerPresentation(isPresented: $showHostedAgents) { HostedAgentsView() }
                FirstOwnerSetupView()
                SigningSettingsView()
                TVPosterManagementView()
                DeviceManagementView()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Privacy & support").hiveFont(.headline)
                    Link("Privacy policy", destination: URL(string: "https://github.com/jaxxon33/hive-apple-source/blob/main/PRIVACY.md")!)
                    Link("Support: paul@x.net.au", destination: URL(string: "mailto:paul@x.net.au")!)
                }
                #elseif HIVE2 && os(tvOS)
                FeedbackSettingsView()
                TVPostingSettingsView()
                #endif
            }
        }
    }

    private var approvalHint: String {
        #if os(macOS)
        return "Approve and revoke devices under Paired devices below."
        #else
        return "Approve and revoke access in Hive Settings on your iPhone, iPad or Mac."
        #endif
    }

    private var pairingHint: String {
        #if os(macOS)
        return "Enter this code under Paired devices below to approve access."
        #else
        return "Enter this code in Hive Settings on your iPhone, iPad or Mac to approve access."
        #endif
    }

    private var pairedText: String {
        switch store.scope {
        case "triage": return "Paired as \(store.deviceLabel ?? "this device"): view + settle/snooze."
        case "view": return "Paired as \(store.deviceLabel ?? "this device"): view only."
        default: return "Buzz access: read-only. Connect to Buzz to enable settle and snooze. Xcode pairing allows app installation; it does not grant Buzz access."
        }
    }

    private func formatted(_ code: String) -> String {
        code.count == 8 ? "\(code.prefix(4))-\(code.suffix(4))" : code
    }

    private func begin() {
        store.beginPairing(label: HiveDeviceName.current)
    }

    private func qrImage(_ text: String) -> PlatformImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        #if os(macOS)
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
        #else
        return UIImage(cgImage: cg)
        #endif
    }
}

#if os(macOS)
typealias PlatformImage = NSImage
extension Image {
    init(platformImage: NSImage) { self.init(nsImage: platformImage) }
}
#else
typealias PlatformImage = UIImage
extension Image {
    init(platformImage: UIImage) { self.init(uiImage: platformImage) }
}
#endif

#if HIVE2 && (os(iOS) || os(macOS))
private struct ThreadHistoryView: View {
    @State private var report = ""
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Thread history", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Last 100 steps on this device, newest first. Matching codes mean the same thread. No message text.")
                Text(report.isEmpty ? "No history." : report)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clear thread history") {
                    ThreadTrace.shared.clear()
                    report = ""
                }
            }
        }
        .onChange(of: expanded) { _, open in
            report = open ? ThreadTrace.shared.report : ""
        }
    }
}
#endif
