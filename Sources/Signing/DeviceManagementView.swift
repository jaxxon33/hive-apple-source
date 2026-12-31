#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

struct OwnerServiceClient {
    let baseURL: URL
    let owner: String
    var reason: String = "Manage your Hive devices"
    func callRaw(_ path: String, method: String = "GET",
                 body: [String: String]? = nil, payload: Data? = nil) async throws -> (Int, Data) {
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else { throw PublishFailure.badAddress }
        try await ServerTrust.verify(baseURL)
        let bytes = try payload ?? body.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        let signer = AuthorizedSigner(owner: owner, reason: reason, server: baseURL)
        do {
            var request = try await signer.ownerRequest(endpoint: url.absoluteString, method: method, body: bytes)
            await signer.release()
            if path.hasPrefix("/api/agents/") && path.hasSuffix("/restart") { request.timeoutInterval = 130 }
            // No cookies or device capabilities travel with owner-signed requests.
            request.httpShouldHandleCookies = false
            let (data, response) = try await HiveTransport.session.data(for: request)
            ServerTrust.observe(response)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch { await signer.release(); throw error }
    }

    func call<T: Decodable>(_ path: String, method: String = "GET",
                            body: [String: String]? = nil, payload: Data? = nil, as: T.Type) async throws -> T {
        let (status, data) = try await callRaw(path, method: method, body: body, payload: payload)
        guard (200..<300).contains(status) else {
            let error = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError(status: status, message: error ?? "HTTP \(status)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Whether a paired device may use the TVs.
    func setDisplays(_ id: String, allowed: Bool) async throws {
        let grant = try JSONSerialization.data(withJSONObject: ["action": "set-displays", "id": id, "displays": allowed] as [String: Any], options: [.sortedKeys])
        _ = try await call("/api/auth/devices", method: "POST", payload: grant, as: Ignored.self)
    }
}

struct DeviceManagementView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var code = ""
    @State private var scope = "triage"
    @State private var desktopView = false
    @State private var desktopStop = false
    @State private var pending: Pending?
    @State private var checkedCode = ""
    @State private var devices: [Device] = []
    @State private var busy = false
    @State private var result: String?
    @State private var revoke: Device?
    struct Pending: Decodable { let label: String; let expiresAt: String }
    struct Preview: Decodable { let pending: Pending }
    struct Device: Decodable, Identifiable {
        let id: String
        let label: String
        let scope: String
        let createdAt: String
        var desktopView: Bool
        var desktopStop: Bool
        /// Nil on a server without TVs.
        var displays: Bool?

        enum CodingKeys: String, CodingKey { case id, label, scope, createdAt, desktopView, desktopStop, displays }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            label = try values.decode(String.self, forKey: .label)
            scope = try values.decode(String.self, forKey: .scope)
            createdAt = try values.decode(String.self, forKey: .createdAt)
            desktopView = try values.decodeIfPresent(Bool.self, forKey: .desktopView) ?? false
            desktopStop = try values.decodeIfPresent(Bool.self, forKey: .desktopStop) ?? false
            displays = try values.decodeIfPresent(Bool.self, forKey: .displays)
        }
    }
    struct ListResponse: Decodable { let devices: [Device] }
    struct Approval: Decodable { let approved: Bool; let label: String }
    struct Revocation: Decodable { let revoked: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paired devices").hiveFont(.headline)
            TextField("Pairing code from the TV or device", text: $code)
                .hiveCharacterAutocapitalization().autocorrectionDisabled()
            Button("Check pairing code") {
                operation {
                    let normalized = code.uppercased().replacingOccurrences(of: "-", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard normalized.count == 8, normalized.allSatisfy({ $0.isLetter || $0.isNumber }) else {
                        throw APIError(status: 0, message: "Enter the eight-character pairing code.")
                    }
                    let client = try await ownerClient()
                    let preview = try await client.call("/api/auth/devices?pair=\(normalized)", as: Preview.self)
                    pending = preview.pending; checkedCode = normalized
                }
            }.disabled(busy || code.isEmpty)
            if let pending {
                Text("Approve \(pending.label)?")
                Picker("Access", selection: $scope) {
                    Text("View only").tag("view")
                    Text("View + settle/snooze/wake").tag("triage")
                }
                .onChange(of: scope) { _, new in if new != "triage" { desktopStop = false } }
                Toggle("See the desktop", isOn: $desktopView)
                Toggle("Stop the desktop", isOn: $desktopStop).disabled(scope != "triage")
                Button("Approve device") {
                    operation {
                        let client = try await ownerClient()
                        let payload = try Desktop.grantBody(action: "approve", userCode: checkedCode, id: nil, scope: scope, view: desktopView, stop: desktopStop)
                        let receipt = try await client.call("/api/auth/devices", method: "POST", payload: payload, as: Approval.self)
                        guard receipt.approved else { throw PublishFailure.unexpectedResponse }
                        result = "Approved \(receipt.label)."; self.pending = nil; code = ""
                        desktopView = false; desktopStop = false
                        await store.refresh()
                    }
                }.disabled(busy)
            }
            Button("Show paired devices") {
                operation {
                    let client = try await ownerClient()
                    devices = try await client.call("/api/auth/devices", as: ListResponse.self).devices
                }
            }.disabled(busy)
            ForEach($devices) { $device in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(device.label) · \(device.scope)").hiveFont(.caption)
                        Spacer()
                        Button("Revoke", role: .destructive) { revoke = device }.disabled(busy)
                    }
                    Toggle("See the desktop", isOn: $device.desktopView)
                    Toggle("Stop the desktop", isOn: Binding(
                        get: { device.scope == "triage" && device.desktopStop },
                        set: { device.desktopStop = $0 }
                    )).disabled(device.scope != "triage")
                    if device.displays != nil {
                        Toggle("Use TVs", isOn: Binding(
                            get: { device.scope == "triage" && device.displays == true },
                            set: { device.displays = $0 }
                        )).disabled(device.scope != "triage")
                    }
                    Button("Save access") {
                        operation {
                            let client = try await ownerClient()
                            let payload = try Desktop.grantBody(action: "set-desktop", userCode: nil, id: device.id, scope: device.scope, view: device.desktopView, stop: device.desktopStop)
                            _ = try await client.call("/api/auth/devices", method: "POST", payload: payload, as: Ignored.self)
                            if let displays = device.displays {
                                try await client.setDisplays(device.id, allowed: device.scope == "triage" && displays)
                                await store.refreshDisplays()
                            }
                            result = "Access saved for \(device.label)."
                        }
                    }.disabled(busy)
                }
            }
            if busy { ProgressView() }
            if let result { Text(result).hiveFont(.caption) }
        }
        .onChange(of: code) { _, _ in pending = nil }
        .confirmationDialog("Revoke \(revoke?.label ?? "device")?", isPresented: Binding(
            get: { revoke != nil }, set: { if !$0 { revoke = nil } })) {
            if let target = revoke {
                Button("Revoke access", role: .destructive) {
                    operation {
                        let client = try await ownerClient()
                        let receipt = try await client.call("/api/auth/devices", method: "POST",
                            body: ["action": "revoke", "id": target.id], as: Revocation.self)
                        devices.removeAll { $0.id == target.id }
                        result = receipt.revoked ? "Device access revoked." : "This device was already revoked."
                        revoke = nil
                        await store.refresh()
                    }
                }
            }
        }
    }
    private func ownerClient() async throws -> OwnerServiceClient {
        let config = try await store.client.chatConfig()
        return OwnerServiceClient(baseURL: store.client.baseURL, owner: config.ownerPubkey)
    }
    private func operation(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy = true; result = nil
        Task {
            do { try await work() } catch { result = error.localizedDescription }
            busy = false
        }
    }
}
#endif
