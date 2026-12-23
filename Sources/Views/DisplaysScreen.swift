#if HIVE2
import SwiftUI

/// Every TV: what is on it, off or stop, a box to send a link, and adding one.
struct DisplaysScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: HiveStore
    @State private var busy = false
    @State private var result: String?
    #if !os(tvOS)
    @State private var link = ""
    @State private var target = ""
    @State private var adding = false
    @State private var code = ""
    @State private var name = ""
    @State private var editing: String?
    @State private var newName = ""
    @State private var removing: HiveDisplay?
    #endif

    private var foreground: Bool { RootView.showsActivity(scenePhase) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("TVs").hiveFont(.title).bold()
                if store.displayAccess == .locked {
                    locked
                    outcome
                } else {
                    ForEach(store.displays) { row($0) }
                    #if os(tvOS)
                    if store.displays.isEmpty { Text("No TVs yet. Add one from Hive on your phone, tablet or computer.") }
                    #else
                    if !store.displays.isEmpty { sendLink }
                    #endif
                    outcome
                    #if !os(tvOS)
                    addDisplay
                    #endif
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PlatformLayout.padding)
        }
        .accessibilityIdentifier("displays-screen")
        .followsDisplays(foreground)
        #if !os(tvOS)
        .confirmationDialog("Remove \(removing?.name ?? "this display")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            if let display = removing {
                Button("Remove", role: .destructive) {
                    run {
                        try await DisplayOwner.manage(store, id: display.id, action: "remove")
                        editing = nil
                        return "\(display.name) removed."
                    }
                }
            }
        }
        #endif
    }

    /// Right under what was tapped, so a phone does not hide it below the fold.
    @ViewBuilder private var outcome: some View {
        if busy { ProgressView() }
        if let result { Text(result).accessibilityIdentifier("tv-result") }
    }

    @ViewBuilder private var locked: some View {
        #if os(tvOS)
        Text("This Apple TV isn't allowed to use TVs yet. In Hive on a device with your signing key, open Settings, Paired devices, and turn on “Use TVs” for this one.")
        #else
        Text("This device isn't allowed to use TVs yet.")
        Button("Allow on this device") {
            run {
                try await DisplayOwner.allowThisDevice(store)
                return "This device can use your TVs."
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(busy)
        .accessibilityIdentifier("tv-allow")
        Text("You'll be asked to approve it with your signing key.").hiveFont(.caption).foregroundStyle(.secondary)
        #endif
    }

    private func row(_ display: HiveDisplay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                DisplayLabel(display: display)
                Spacer(minLength: 8)
                if display.canPower {
                    Button("Turn off") { end(display) }
                        .disabled(busy || ["offline", "turning_off"].contains(display.state))
                        .accessibilityLabel("Turn off \(display.name)")
                        .accessibilityIdentifier("tv-off-\(display.id)")
                } else if display.showing != nil {
                    Button("Stop showing") { end(display) }
                        .disabled(busy)
                        .accessibilityLabel("Stop showing on \(display.name)")
                        .accessibilityIdentifier("tv-stop-\(display.id)")
                }
                #if !os(tvOS)
                if display.canEdit {
                    Button("Edit") {
                        editing = editing == display.id ? nil : display.id
                        newName = display.name
                    }
                    .accessibilityLabel("Edit \(display.name)")
                }
                #endif
            }
            #if !os(tvOS)
            if editing == display.id {
                HStack(spacing: 12) {
                    TextField("Name", text: $newName).textFieldStyle(.roundedBorder)
                    Button("Rename") {
                        run {
                            try await DisplayOwner.manage(store, id: display.id, action: "rename", body: ["name": newName.trimmingCharacters(in: .whitespaces)])
                            editing = nil
                            return "Renamed."
                        }
                    }
                    .disabled(busy || newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Remove", role: .destructive) { removing = display }.disabled(busy)
                }
            }
            #endif
        }
        .displayCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("display-\(display.id)")
    }

    private func end(_ display: HiveDisplay) {
        run {
            try await store.client.displayAct(display.id, action: display.canPower ? "off" : "stop")
            return display.canPower ? "Turning off \(display.name)…" : "\(display.name) cleared."
        }
    }

    #if !os(tvOS)
    private var chosen: HiveDisplay? { store.displays.first { $0.id == target } ?? store.displays.first }

    private var sendLink: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send a link").hiveFont(.headline)
            TextField("https://…", text: $link)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit(send)
                .accessibilityIdentifier("tv-link")
            if store.displays.count > 1 {
                Picker("Display", selection: Binding(get: { chosen?.id ?? "" }, set: { target = $0 })) {
                    ForEach(store.displays) { Text($0.name).tag($0.id) }
                }
                .fixedSize()
            }
            Button("Show on \(chosen?.name ?? "TV")", action: send)
                .buttonStyle(.borderedProminent)
                .disabled(busy || link.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("tv-send")
            Text("Some sites won't load on a TV, or need you to sign in there.").hiveFont(.caption).foregroundStyle(.secondary)
        }
        .displayCard()
    }

    private func send() {
        guard let display = chosen, !link.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        run {
            try await store.client.displayAct(display.id, action: "show", body: ["url": Displays.link(link)])
            link = ""
            return "Sent to \(display.name)."
        }
    }

    @ViewBuilder private var addDisplay: some View {
        if adding || store.displays.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add a display").hiveFont(.headline)
                Text("On the TV or tablet, open this address in its web browser. It shows a code.")
                Text(store.displayAddress).bold().textSelection(.enabled)
                TextField("Code, e.g. ABCD-EFGH", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .hiveCharacterAutocapitalization().autocorrectionDisabled()
                    .accessibilityIdentifier("tv-code")
                TextField("Name, e.g. Kitchen", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("tv-name")
                Button("Add") {
                    run {
                        guard let clean = Displays.cleanCode(code) else { throw APIError(status: 0, message: "Enter the eight-character code on the display.") }
                        let named = name.trimmingCharacters(in: .whitespaces)
                        try await DisplayOwner.manage(store, id: nil, action: "add", body: ["code": clean, "name": named])
                        code = ""; name = ""; adding = false
                        return "\(named.isEmpty ? "TV" : named) added."
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || code.isEmpty)
                .accessibilityIdentifier("tv-add")
            }
            .displayCard()
        } else {
            Button("Add a display") { adding = true }.accessibilityIdentifier("tv-adding")
        }
    }
    #endif

    private func run(_ work: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        result = nil
        Task {
            do { result = try await work() } catch { result = error.localizedDescription }
            busy = false
            await store.refreshDisplays()
        }
    }
}

/// A display's name with its state in the server's words.
private struct DisplayLabel: View {
    let display: HiveDisplay

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tv").foregroundStyle(display.showing == nil ? Color.secondary : Tone.inFlight.ink)
            VStack(alignment: .leading, spacing: 2) {
                Text(display.name).bold()
                Text(display.detail).hiveFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func displayCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(CardLayout.cardFill))
    }

    /// Keeps the TVs' states current while a screen about them is open.
    func followsDisplays(_ foreground: Bool) -> some View { modifier(FollowDisplays(foreground: foreground)) }
}

private struct FollowDisplays: ViewModifier {
    @EnvironmentObject private var store: HiveStore
    let foreground: Bool

    func body(content: Content) -> some View {
        content.task(id: foreground) {
            while !Task.isCancelled && foreground {
                await store.refreshDisplays()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

#if !os(tvOS)
/// Changes only the owner can make, signed with the owner's key.
@MainActor private enum DisplayOwner {
    private static func client(_ store: HiveStore, reason: String) async throws -> OwnerServiceClient {
        let config = try await store.client.chatConfig()
        return OwnerServiceClient(baseURL: store.client.baseURL, owner: config.ownerPubkey, reason: reason)
    }

    static func manage(_ store: HiveStore, id: String?, action: String, body: [String: String] = [:]) async throws {
        let path = try id.map { try "/api/displays/\(HiveClient.displayID($0))/\(action)" } ?? "/api/displays"
        _ = try await client(store, reason: "Change your TVs").call(path, method: "POST", body: body, as: Ignored.self)
    }

    static func allowThisDevice(_ store: HiveStore) async throws {
        guard let id = try await store.client.deviceStatus().id else {
            throw APIError(status: 0, message: "Connect this device in Settings first.")
        }
        try await client(store, reason: "Let this device use your TVs").setDisplays(id, allowed: true)
    }
}

/// What a post offers a TV.
struct ShowOnTVRequest: Identifiable {
    let id = UUID()
    let rootId: String
    let items: [TVItem]
}

/// On a post, when there is a TV and something in the post to show on it.
struct ShowOnTVButton: View {
    @EnvironmentObject private var store: HiveStore
    let event: ThreadEvent
    let rootId: String
    let mediaHost: String?

    var body: some View {
        // The post is read in the inner view, which store updates don't redraw.
        if !store.displays.isEmpty { PostButton(content: event.content, images: event.images, id: event.id, rootId: rootId, mediaHost: mediaHost) }
    }

    private struct PostButton: View {
        let content: String
        let images: [String]?
        let id: String
        let rootId: String
        let mediaHost: String?
        @State private var request: ShowOnTVRequest?

        var body: some View {
            let items = TVItem.items(content: content, images: MessageImages.relayURLs(content: content, metadata: images, mediaHost: mediaHost),
                                     videos: DriveVideos.urls(content: content))
            if !items.isEmpty {
                Button { request = ShowOnTVRequest(rootId: rootId, items: items) } label: {
                    Image(systemName: "tv")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show on TV")
                .accessibilityLabel("Show on TV")
                .accessibilityIdentifier("show-on-tv-\(id)")
                .showsOnTV($request)
            }
        }
    }
}

extension View {
    func showsOnTV(_ request: Binding<ShowOnTVRequest?>) -> some View {
        sheet(item: request) { ShowOnTVSheet(request: $0) }
    }
}

/// Pick a display for one item of a post, then watch it arrive.
private struct ShowOnTVSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: HiveStore
    let request: ShowOnTVRequest
    @State private var chosen: String
    @State private var sentTo: String?
    @State private var busy = false
    @State private var problem: String?

    init(request: ShowOnTVRequest) {
        self.request = request
        _chosen = State(initialValue: request.items.first?.url ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Show on TV").hiveFont(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("tv-done")
            }
            if request.items.count > 1 {
                Picker("What to show", selection: $chosen) {
                    ForEach(request.items) { Text($0.label).tag($0.url) }
                }
                .labelsHidden()
                .accessibilityIdentifier("tv-item")
            } else if let item = request.items.first {
                Text(item.label).foregroundStyle(.secondary).lineLimit(1)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.displays) { display in
                        Button { send(to: display) } label: {
                            HStack {
                                DisplayLabel(display: display)
                                Spacer(minLength: 8)
                                if sentTo == display.id && display.isSettling { ProgressView().controlSize(.small) }
                            }
                            .displayCard()
                            .overlay {
                                if sentTo == display.id { RoundedRectangle(cornerRadius: 16).stroke(Tone.inFlight.ink, lineWidth: 2) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || display.state == "turning_off")
                        .accessibilityIdentifier("tv-\(display.id)")
                    }
                    if let problem { Text(problem).foregroundStyle(.red).accessibilityIdentifier("tv-problem") }
                }
                .padding(2)
            }
        }
        .padding(20)
        .followsDisplays(RootView.showsActivity(scenePhase))
        #if os(macOS)
        .frame(width: 420, height: 320)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func send(to display: HiveDisplay) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            do {
                try await store.client.displayAct(display.id, action: "show", body: ["url": chosen, "root": request.rootId])
                sentTo = display.id
                await store.refreshDisplays()
            } catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
#endif
#endif
