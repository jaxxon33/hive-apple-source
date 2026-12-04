import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

@MainActor
final class ShareModel: ObservableObject {
    @Published var url = ""
    @Published var note = ""
    @Published var project = ""
    @Published var recipients = Set<String>()
    @Published var projects: [TriageChannel] = []
    @Published var members: [ChannelMember] = []
    @Published var error: String?
    @Published var busy = false
    @Published var loading = true
    @Published var pending: SignedNostrEvent?
    private var preferences: ShareStorage.Preferences?
    private var config: ChatConfig?
    private var client: HiveClient?
    private var draftName: String { "draft-" + (preferences?.server ?? "") }
    var canSend: Bool { !busy && !loading && config != nil && !project.isEmpty && !recipients.isEmpty && ShareContent.webURL(url) != nil && ShareContent.message(url: url, note: note).utf16.count <= 32_000 }

    func load(context: NSExtensionContext) async {
        do {
            guard let preferences = ShareStorage.read("preferences", as: ShareStorage.Preferences.self),
                  let base = URL(string: preferences.server), ["http", "https"].contains(base.scheme ?? "") else {
                throw ShareFailure.message("Open Hive 2 once to connect this share extension.")
            }
            self.preferences = preferences
            let incoming = try await sharedURL(context)
            url = incoming.absoluteString
            let client = HiveClient(baseURL: base); self.client = client
            async let chat = client.chatConfig()
            async let triage = client.triage()
            config = try await chat
            projects = try await triage.channels.filter { $0.channelType != "dm" }
            if let draft = ShareStorage.read(draftName, as: ShareStorage.Draft.self), draft.url == url || draft.pending != nil {
                if draft.url != url { error = "An earlier send is pending. Finish that draft before sharing this new link." }
                url = draft.url; note = draft.note; project = draft.project
                recipients = Set(draft.recipients); pending = draft.pending
            } else { project = preferences.lastProject ?? "" }
            if !projects.contains(where: { $0.channelId == project }), pending == nil { project = projects.first?.channelId ?? "" }
            await loadMembers()
        } catch { self.error = error.localizedDescription }
        loading = false
    }
    func changedProject() async {
        guard !loading, pending == nil, var preferences else { return }
        preferences.lastProject = project; self.preferences = preferences
        do { try ShareStorage.write("preferences", preferences) } catch { self.error = error.localizedDescription }
        recipients = []; await loadMembers(); save()
    }
    private func loadMembers() async {
        guard let client, let config, !project.isEmpty else { return }
        let selectedProject = project
        do {
            let next = try await client.members(selectedProject)
            guard selectedProject == project else { return }
            members = next.filter { $0.pubkey != config.ownerPubkey }
            if pending == nil { recipients = recipients.intersection(Set(members.map(\.pubkey))) }
        } catch {
            guard selectedProject == project else { return }
            self.error = "Recipients unavailable. Reopen the share sheet to retry."; members = []
        }
    }
    func save() {
        guard preferences != nil, !url.isEmpty else { return }
        do { try ShareStorage.write(draftName, ShareStorage.Draft(url: url, note: note, project: project, recipients: recipients.sorted(), pending: pending)) }
        catch { self.error = error.localizedDescription }
    }
    func send(completed: @escaping () -> Void) {
        guard canSend, let client, let config else { return }
        busy = true; error = nil; save()
        Task {
            let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Send your shared link to Hive", server: client.baseURL)
            do {
                if var preferences {
                    preferences.lastProject = project
                    try ShareStorage.write("preferences", preferences)
                    self.preferences = preferences
                }
                let publisher = RelayPublisher(config: config)
                let event: SignedNostrEvent
                if let previous = pending {
                    guard previous.pubkey == config.ownerPubkey else { throw SigningError.wrongIdentity }
                    let recovered = try await PendingSendRecovery.resolve(previous, lookup: { stored in
                        let request = try await signer.queryRequest(event: stored, endpoint: config.nip98EventsUrl)
                        return try await publisher.contains(stored, request: request)
                    }, refresh: { stored in
                        try await self.validateRecipients(client)
                        return try await signer.sign(kind: stored.kind, tags: stored.tags, content: stored.content)
                    })
                    guard let recovered else {
                        await signer.release(); try clearDraft(); completed(); busy = false; return
                    }
                    event = recovered
                } else {
                    try await validateRecipients(client)
                    event = try await signer.sign(kind: 9, tags: [["h", project]] + recipients.sorted().map { ["p", $0] }, content: ShareContent.message(url: url, note: note))
                }
                pending = event
                // A storage failure prevents publication: retry must keep the signed ID.
                try ShareStorage.write(draftName, ShareStorage.Draft(url: url, note: note, project: project, recipients: recipients.sorted(), pending: event))
                let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
                await signer.release()
                try await publisher.submit(request, event: event)
                try clearDraft(); completed()
            } catch { await signer.release(); self.error = error.localizedDescription; save() }
            busy = false
        }
    }
    private func validateRecipients(_ client: HiveClient) async throws {
        let latest = try await client.members(project)
        guard recipients.allSatisfy({ id in latest.contains { $0.pubkey == id } }) else {
            throw ShareFailure.message("A recipient has left this project. Your draft is saved.")
        }
    }
    private func clearDraft() throws { try ShareStorage.clear(draftName) }
}

enum ShareFailure: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

private func sharedURL(_ context: NSExtensionContext) async throws -> URL {
    let providers = (context.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    for type in [UTType.url.identifier, UTType.plainText.identifier, UTType.text.identifier] {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(type) {
            let text: String? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                    if let url = item as? URL { continuation.resume(returning: url.absoluteString) }
                    else if let text = item as? String { continuation.resume(returning: text) }
                    else if let data = item as? Data { continuation.resume(returning: String(data: data, encoding: .utf8)) }
                    else { continuation.resume(returning: nil) }
                }
            }
            if let text, let url = ShareContent.webURL(text) { return url }
        }
    }
    for item in context.inputItems as? [NSExtensionItem] ?? [] {
        if let text = item.attributedContentText?.string, let url = ShareContent.webURL(text) { return url }
    }
    throw ShareFailure.message("Share a web link from Safari or X.")
}

struct ShareForm: View {
    @ObservedObject var model: ShareModel
    let context: NSExtensionContext
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { model.save(); context.completeRequest(returningItems: nil) }
                    .disabled(model.busy)
                Spacer(); Text("Share to Hive 2").font(.headline); Spacer()
                Button(model.pending == nil ? "Send" : "Retry Send") { model.send { context.completeRequest(returningItems: nil) } }
                    .disabled(!model.canSend)
            }.padding()
            Form {
                if model.loading { ProgressView("Loading projects…") }
                Text(model.url).font(.callout).textSelection(.enabled)
                TextEditor(text: $model.note).frame(minHeight: 80, maxHeight: 160)
                    .accessibilityLabel("Optional note").disabled(model.pending != nil || model.busy)
                Picker("Project", selection: $model.project) {
                    ForEach(model.projects) { project in Text(project.title).tag(project.channelId) }
                }.disabled(model.pending != nil || model.busy)
                Text("Send to").font(.headline)
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.members) { member in
                            Button {
                                if model.recipients.contains(member.pubkey) { model.recipients.remove(member.pubkey) }
                                else { model.recipients.insert(member.pubkey) }
                                model.save()
                            } label: {
                                Text(member.title)
                            }.buttonStyle(AgentTileStyle(pubkey: member.pubkey, name: member.title, selected: model.recipients.contains(member.pubkey))).disabled(model.pending != nil || model.busy)
                                .accessibilityLabel(member.title)
                                .accessibilityValue(model.recipients.contains(member.pubkey) ? "Selected" : "Not selected")
                        }
                    }
                }
                if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                if model.projects.isEmpty && !model.loading { Text("No projects available. Create or join one in Hive 2 first.") }
            }
        }
        .onChange(of: model.note) { _, _ in model.save() }
        .onChange(of: model.project) { old, _ in
            guard !old.isEmpty else { return }
            Task { await model.changedProject() }
        }
        .task { await model.load(context: context) }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("share-composer-" + BuildInfo.stamp)
    }
}

#if os(iOS)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        guard let context = extensionContext else { return }
        let host = UIHostingController(rootView: ShareForm(model: ShareModel(), context: context))
        addChild(host); view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor), host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        host.didMove(toParent: self); preferredContentSize = CGSize(width: 480, height: 560)
    }
}
#else
final class ShareViewController: NSViewController {
    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 560)) }
    override func viewDidLoad() {
        super.viewDidLoad()
        guard let context = extensionContext else { return }
        let host = NSHostingController(rootView: ShareForm(model: ShareModel(), context: context))
        addChild(host); view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor), host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
    }
}
#endif
