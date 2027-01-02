#if HIVE2
import SwiftUI
#if !os(tvOS)
import PhotosUI
import UniformTypeIdentifiers
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct NewThreadView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var showProject = false
    #if !os(tvOS)
    @State private var showDM = false
    #endif
    var body: some View {
        NavigationStack {
            List(projects) { channel in
                NavigationLink(channel.title) {
                    ComposerView(channelId: channel.channelId, rootId: nil)
                }
            }
            .hiveSheetFrame()
            .navigationTitle("Choose a Project")
            #if !os(tvOS)
            .sheet(isPresented: $showProject) { NewProjectView() }
            .sheet(isPresented: $showDM) { NavigationStack { NewDMView() } }
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
            #if !os(tvOS)
            ToolbarItem(placement: .primaryAction) {
                HStack { Button("New Project") { showProject = true }; Button("New DM") { showDM = true } }
            }
            #endif
            }
        }
        .hiveComposerBackground()
    }
    private var projects: [TriageChannel] {
        #if os(tvOS)
        store.channels.filter { $0.channelType != "dm" }
        #else
        store.channels
        #endif
    }
}

struct ComposerView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let channelId: String
    let rootId: String?
    var initialRecipient: ChannelMember? = nil
    var isDM = false
    /// Open listening, for Reply on the voice banner.
    var startDictation = false
    var visibleRoot: (() -> String?)?

    private func checkDestination(_ step: ThreadTrace.Step) -> Bool {
        guard let rootId else { return true } // New thread
        return ThreadTrace.shared.allows(rootId, screen: visibleRoot?(), step: step)
    }
    @State private var attachments: [MessageAttachment] = []
    #if !os(tvOS)
    @State private var staged: [StagedAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    #if os(iOS)
    @State private var showCamera = false
    #endif
    @State private var uploading = false
    @State private var preparing = false
    #endif
    @State private var text = ""
    @State private var members: [ChannelMember] = []
    @State private var recipients: Set<String> = []
    @State private var config: ChatConfig?
    @State private var error: String?
    @State private var busy = false
    @State private var pending: SignedNostrEvent?
    @State private var loaded = false
    @State private var confirmEdit = false
    @State private var postingPubkey: String?
    #if os(iOS) || os(macOS)
    @State private var showAddPeople = false
    #endif
    // The message box takes focus when the composer opens.
    @FocusState private var messageFocused: Bool
    #if os(iOS)
    @State private var editorFocused = false
    #endif
    #if HIVE2 && os(iOS)
    /// Talk to agents by voice. Dictation is on-device only.
    @State private var listener: VoiceListener?
    @State private var dictationTask: Task<Void, Never>?
    @State private var usedVoice = false
    #endif

    @Environment(\.hiveTextScale) private var textScale
    private var draftKey: String { ComposerDraftStore.key(baseURL: store.baseURLString, channelId: channelId, rootId: rootId) }
    /// Where this message goes, shown above the text so a reply in the wrong thread is noticed before Send.
    private var destination: String? {
        guard let rootId else {
            return store.channels.first { $0.channelId == channelId }.map { "New thread in \($0.title)" }
        }
        return store.payload?.threads.first { $0.rootId == rootId }.map { "Replying in \($0.channelTitle) · \($0.displayTitle)" }
    }
    private var attachmentTotal: Int {
        #if !os(tvOS)
        attachments.count + staged.count
        #else
        attachments.count
        #endif
    }
    private var withinLengthLimit: Bool {
        var length = MessageAttachment.content(text, attachments: attachments).utf16.count
        #if !os(tvOS)
        length += staged.reduce(0) { $0 + $1.sendBudget + 2 }
        #endif
        return length <= 32_000
    }
    private var canSend: Bool {
        let hasBody = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachmentTotal > 0
        #if HIVE2 && os(iOS)
        guard listener == nil else { return false }
        #endif
        return config != nil && postingPubkey != nil && !busy && hasBody && withinLengthLimit && !recipients.isEmpty &&
        recipients.isSubset(of: Set(members.map(\.pubkey)))
    }
    private var selectedRecipientTitles: [String] {
        members.filter { recipients.contains($0.pubkey) }.map(\.title)
    }
    private func canQuickSend(_ prompt: ComposerQuickPrompt) -> Bool {
        guard pending == nil, config != nil, postingPubkey != nil, !busy,
              !recipients.isEmpty, recipients.isSubset(of: Set(members.map(\.pubkey))) else { return false }
        #if HIVE2 && os(iOS)
        guard listener == nil else { return false }
        #endif
        let composed = prompt.compose(text: text, recipientTitles: selectedRecipientTitles)
        var length = MessageAttachment.content(composed, attachments: attachments).utf16.count
        #if !os(tvOS)
        length += staged.reduce(0) { $0 + $1.sendBudget + 2 }
        #endif
        return length <= 32_000
    }
    private func quickSend(_ prompt: ComposerQuickPrompt) {
        guard canQuickSend(prompt) else { return }
        FeedbackEngine.shared.play(.choiceTap)
        text = prompt.compose(text: text, recipientTitles: selectedRecipientTitles)
        send()
    }

    #if os(macOS)
    // A sheet can collapse multiple confirmation actions. Keep all four controls
    // outside the scrolling editor and recipient list.
    private var macComposerActions: some View {
        HStack(spacing: 10) {
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(busy)
            Spacer(minLength: 0)
            ForEach(ComposerQuickPrompt.allCases) { prompt in
                Button(prompt.label) { quickSend(prompt) }
                    .help(prompt.text)
                    .accessibilityIdentifier(prompt.accessibilityIdentifier)
                    .disabled(!canQuickSend(prompt))
            }
            Spacer(minLength: 0)
            Button(pending == nil ? "Send" : "Retry Send") { send() }
                .buttonStyle(.borderedProminent)
                .disabled(!canSend)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(.bar)
    }
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let destination {
                        Text(destination).hiveFont(.callout).bold().lineLimit(2)
                            .accessibilityIdentifier("composer-destination")
                    }
                    #if os(tvOS)
                    TextField("Message — select to type or dictate", text: $text)
                        .focused($messageFocused)
                        .accessibilityLabel("Message text")
                        .disabled(busy || pending != nil)
                    Text("Select the message field, then use the remote’s dictation button or your iPhone keyboard.")
                        .hiveFont(.caption).foregroundStyle(.secondary)
                    #elseif os(iOS)
                    // A UIKit text box, so long-press Paste and Cmd+V can attach clipboard images.
                    // Hardware Return sends; Shift-Return and the on-screen Return keep the new line.
                    ComposerTextView(text: $text, focused: $editorFocused, isEnabled: !(busy || pending != nil),
                                     onReturn: { guard canSend else { return false }; send(); return true },
                                     onPasteImages: { providers in Task { await importPastedImages(providers) } })
                        .frame(minHeight: 180)
                        // Registers the box with SwiftUI focus, so a tap elsewhere (the title bar) keeps the keyboard up as before.
                        .focused($messageFocused)
                    #else
                    TextEditor(text: $text).frame(minHeight: 180)
                        .focused($messageFocused)
                        .accessibilityLabel("Message text")
                        .disabled(busy || pending != nil)
                        // Return from a hardware keyboard sends; Shift-Return keeps the new line.
                        // The on-screen keyboard never reaches onKeyPress, so its Return stays a new line.
                        .onKeyPress(.return, phases: .down) { press in
                            guard press.modifiers.isDisjoint(with: [.shift, .option, .command, .control]),
                                  canSend, !MarkedText.isComposing else { return .ignored }
                            send()
                            return .handled
                        }
                    #endif
                    #if !os(tvOS)
                    HStack {
                        #if HIVE2 && os(iOS)
                        Button { if let listener { listener.finishNow() } else { startDictationTask() } } label: {
                            Label(listener == nil ? "Speak" : "Done", systemImage: listener == nil ? "mic" : "mic.fill")
                        }
                        .buttonStyle(.bordered)
                        .tint(listener == nil ? nil : .red)
                        .accessibilityIdentifier("composer-speak")
                        .disabled(busy || pending != nil)
                        #endif
                        #if os(iOS)
                        // One button for camera and library; the system photo
                        // picker has no camera tile, so the choice is a menu.
                        if CameraCapture.isAvailable {
                            Menu {
                                Button { showCamera = true } label: { Label("Take Photo", systemImage: "camera") }
                                Button { showPhotos = true } label: { Label("Choose from Library", systemImage: "photo.on.rectangle") }
                            } label: { Label("Add Photos", systemImage: "photo") }
                                .disabled(busy || pending != nil || attachmentTotal >= 8)
                        } else {
                            Button { showPhotos = true } label: { Label("Add Photos", systemImage: "photo") }
                                .disabled(busy || pending != nil || attachmentTotal >= 8)
                        }
                        #else
                        Button { showPhotos = true } label: { Label("Add Photos", systemImage: "photo") }
                            .disabled(busy || pending != nil || attachmentTotal >= 8)
                        #endif
                        Button { showFiles = true } label: { Label("Add Files", systemImage: "paperclip") }
                            .disabled(busy || pending != nil || attachmentTotal >= 8)
                    }
                    Text("Up to eight attachments, 50 MB each.").hiveFont(.caption).foregroundStyle(.secondary)
                    ForEach(attachments) { attachment in
                        attachmentRow(name: attachment.name, size: attachment.size, image: attachment.type.hasPrefix("image/")) {
                            attachments.removeAll { $0.id == attachment.id }
                            saveDraft()
                        }
                    }
                    ForEach(staged) { attachment in
                        attachmentRow(name: attachment.name, size: attachment.size, image: attachment.type.hasPrefix("image/"),
                                      preview: attachment.type.hasPrefix("image/") ? attachment.id : nil) {
                            staged.removeAll { $0.id == attachment.id }
                            StagedAttachmentStore.remove(draftKey: draftKey, id: attachment.id)
                            saveDraft()
                        }
                    }
                    #if HIVE2 && os(iOS)
                    if listener != nil {
                        Text("Listening on this phone. Tap Done when you've finished.")
                            .hiveFont(.caption).foregroundStyle(.secondary)
                    } else if usedVoice {
                        Text("Check the words and who gets it, then Send. Hive will read the reply aloud.")
                            .hiveFont(.caption).foregroundStyle(.secondary)
                    }
                    #endif
                    if preparing { ProgressView("Preparing attachment…") }
                    if uploading { ProgressView("Uploading attachment…") }
                    #endif
                    Text("Choose who receives this message.").hiveFont(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: AgentTile.columns(scale: textScale), alignment: .leading, spacing: 8) {
                        ForEach(members) { member in
                            let tile = AgentTileStyle(pubkey: member.pubkey, name: member.title, selected: recipients.contains(member.pubkey),
                                                      working: store.isWorking(channelId: channelId, rootId: rootId, pubkey: member.pubkey), ring: store.agentRing(pubkey: member.pubkey))
                            Button(member.title) {
                                if recipients.contains(member.pubkey) { recipients.remove(member.pubkey) }
                                else {
                                    recipients.insert(member.pubkey)
                                    text += (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + "@\(member.title) "
                                }
                            }
                            .buttonStyle(tile)
                            .accessibilityIdentifier("composer-recipient-\(member.pubkey)")
                            .accessibilityValue(tile.accessibilityValue)
                            .disabled(busy || pending != nil)
                        }
                        #if os(iOS) || os(macOS)
                        // Reach people who are not in the project yet from the tiles.
                        if loaded && !isDirectMessage {
                            Button { showAddPeople = true } label: {
                                Label("Add people", systemImage: "person.badge.plus")
                                    .lineLimit(1).minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity, minHeight: AgentTile.height(scale: textScale) - 14)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("composer-add-people")
                            .disabled(busy || pending != nil)
                        }
                        #endif
                    }
                    if loaded && members.isEmpty { Text("This project has no recipients yet. Add agents to the project first.") }
                    Text("\(text.utf16.count)/32,000").hiveFont(.caption).foregroundStyle(.secondary)
                    if let error { Text(error).foregroundStyle(.red) }
                    #if os(tvOS)
                    if postingPubkey == nil {
                        Button("Check posting access") {
                            Task { await loadAccess() }
                        }.disabled(busy)
                    }
                    #endif
                    if pending != nil {
                        Text("Confirmation is pending. Retry checks older sends before renewing their timestamp.")
                            .hiveFont(.caption).foregroundStyle(.secondary)
                        Button("Edit Draft") { confirmEdit = true }.disabled(busy)
                    }
                    #if os(tvOS)
                    Button(pending == nil ? "Send" : "Retry Send") { send() }
                        .buttonStyle(.borderedProminent).disabled(!canSend)
                    if busy { ProgressView("Waiting for confirmation…") }
                    #else
                    if busy && !uploading { ProgressView("Waiting for confirmation…") }
                    #endif
                }.padding()
                    #if os(tvOS)
                    .frame(maxWidth: 1200, alignment: .leading)
                    .padding(.horizontal, 60)
                    #endif
            }
            .hiveSheetFrame()
            .defaultFocus($messageFocused, true)
            .navigationTitle(rootId == nil ? "New Thread" : "Reply")
            .onAppear {
                if let rootId { ThreadTrace.shared.record(.reply, rootId, screen: visibleRoot?()) }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(macOS)
            .safeAreaInset(edge: .bottom, spacing: 0) { macComposerActions }
            #else
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(busy)
                }
                #if os(iOS)
                // Quick-prompt buttons sit between Close and Send.
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        ForEach(ComposerQuickPrompt.allCases) { prompt in
                            Button(prompt.label) { quickSend(prompt) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityIdentifier(prompt.accessibilityIdentifier)
                                .accessibilityHint(prompt.text)
                                .disabled(!canQuickSend(prompt))
                        }
                    }
                }
                // Send sits at the top so the keyboard never hides it.
                ToolbarItem(placement: .confirmationAction) {
                    Button(pending == nil ? "Send" : "Retry Send") { send() }
                        .buttonStyle(.borderedProminent).disabled(!canSend)
                }
                #endif
            }
            #endif
            .interactiveDismissDisabled(busy)
            .confirmationDialog("This message may already have reached the relay. Check the thread before sending a changed version.", isPresented: $confirmEdit, titleVisibility: .visible) {
                Button("Clear pending send and edit") { pending = nil; saveDraft() }
            }
            .task {
                restoreDraft()
                if pending == nil, let initialRecipient, !recipients.contains(initialRecipient.pubkey) {
                    recipients.insert(initialRecipient.pubkey)
                    text += (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + "@\(initialRecipient.title) "
                }
                messageFocused = pending == nil
                #if os(iOS)
                editorFocused = pending == nil
                #endif
                await loadAccess()
                #if HIVE2 && os(iOS)
                if startDictation && pending == nil { startDictationTask() }
                #endif
            }
            #if HIVE2 && os(iOS)
            .onDisappear {
                listener?.finishNow()
                dictationTask?.cancel()
                dictationTask = nil
            }
            #endif
            #if !os(tvOS)
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: max(1, 8 - attachmentTotal), matching: .images)
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                Task { await importFiles(result) }
            }
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await importPhotos(items) }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showCamera) {
                CameraCapture(isPresented: $showCamera) { data in Task { await importCapturedPhoto(data) } }
                    .ignoresSafeArea()
            }
            #endif
            #endif
            #if os(iOS) || os(macOS)
            .sheet(isPresented: $showAddPeople) {
                NavigationStack {
                    ComposerAddPeopleView(channelId: channelId) { roster, pubkey in addedToProject(roster, pubkey: pubkey) }
                }
            }
            #endif
            .onChange(of: text) { _, _ in saveDraft() }
            .onChange(of: recipients) { _, _ in saveDraft() }
        }
        .hiveComposerBackground()
    }

    @MainActor private func loadAccess() async {
        postingPubkey = nil; error = nil
        do {
            async let settings = store.client.chatConfig()
            async let roster = store.client.members(channelId)
            config = try await settings
            let rosterMembers = try await roster
            let excluded: Set<String>
            #if os(tvOS)
            guard let pubkey = TVPostingKeychain.pubkey else { throw TVPostingError.notEnabled }
            guard let config else { throw TVPostingError.notApproved }
            postingPubkey = try TVPostingPermission.identity(pubkey: pubkey, config: config, members: rosterMembers)
            excluded = [pubkey, config.ownerPubkey]
            #else
            postingPubkey = config?.ownerPubkey
            excluded = Set([config?.ownerPubkey].compactMap { $0 })
            #endif
            // You don't message yourself: exclude owner/self tiles in projects and DMs alike.
            members = RecipientOrder.selectable(
                rosterMembers,
                pubkey: \.pubkey,
                title: \.title,
                role: \.role,
                excluding: excluded,
                uses: store.recipientUses
            )
            if pending == nil {
                let excludedLower = Set(excluded.map { $0.lowercased() })
                let ownerLower = Set(rosterMembers.filter { $0.role.lowercased() == "owner" }.map { $0.pubkey.lowercased() })
                recipients = recipients.filter {
                    let key = $0.lowercased()
                    return !excludedLower.contains(key) && !ownerLower.contains(key)
                }
                if isDirectMessage && recipients.isEmpty { recipients = Set(members.map(\.pubkey)) }
            }
            loaded = true
        } catch { self.error = error.localizedDescription }
    }

    private var isDirectMessage: Bool {
        isDM || store.channels.first(where: { $0.channelId == channelId })?.channelType == "dm"
    }

    #if os(iOS) || os(macOS)
    /// The person just joined the project: show their tile selected, as if it had been tapped.
    @MainActor private func addedToProject(_ roster: [ChannelMember], pubkey: String) {
        let excluded = Set([postingPubkey, config?.ownerPubkey].compactMap { $0 })
        members = RecipientOrder.selectable(
            roster,
            pubkey: \.pubkey,
            title: \.title,
            role: \.role,
            excluding: excluded,
            uses: store.recipientUses
        )
        guard let member = members.first(where: { $0.pubkey == pubkey }), !recipients.contains(pubkey) else { return }
        recipients.insert(pubkey)
        text += (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + "@\(member.title) "
    }
    #endif

    private struct Draft: Codable {
        let text: String
        let recipients: Set<String>
        let pending: SignedNostrEvent?
        var attachments: [MessageAttachment]? = nil
        var staged: [StagedAttachment]? = nil
        var usedVoice: Bool? = nil
    }
    private func saveDraft() {
        #if !os(tvOS)
        let held = staged
        #else
        let held: [StagedAttachment]? = nil
        #endif
        let recipientTitles = members.filter { recipients.contains($0.pubkey) }.map(\.title)
            + (initialRecipient.map { [$0.title] } ?? [])
        if pending == nil, attachments.isEmpty, (held ?? []).isEmpty,
           !ComposerDraftStore.hasMessageContent(text: text, recipientTitles: recipientTitles) {
            UserDefaults.standard.removeObject(forKey: draftKey)
            return
        }
        #if HIVE2 && os(iOS)
        let voice: Bool? = usedVoice ? true : nil
        #else
        let voice: Bool? = nil
        #endif
        if let data = try? JSONEncoder().encode(Draft(text: text, recipients: recipients, pending: pending, attachments: attachments, staged: held, usedVoice: voice)) {
            UserDefaults.standard.set(data, forKey: draftKey)
        }
    }
    private func restoreDraft() {
        guard let data = UserDefaults.standard.data(forKey: draftKey),
              let draft = try? JSONDecoder().decode(Draft.self, from: data) else { return }
        text = draft.text; recipients = draft.recipients; pending = draft.pending; attachments = draft.attachments ?? []
        #if !os(tvOS)
        staged = (draft.staged ?? []).filter { StagedAttachmentStore.exists(draftKey: draftKey, id: $0.id) }
        #endif
        #if HIVE2 && os(iOS)
        usedVoice = draft.usedVoice ?? false
        #endif
    }
    private func finish(eventId: String? = nil) {
        FeedbackEngine.shared.noteLocalSend(eventId: eventId, rootId: rootId ?? eventId)
        FeedbackEngine.shared.play(.sent)
        #if HIVE2 && os(iOS)
        if usedVoice, let eventId { watchForReply(eventId: eventId) }
        usedVoice = false
        #endif
        RecipientOrder.record(Array(recipients))
        #if !os(tvOS)
        StagedAttachmentStore.removeAll(draftKey: draftKey)
        staged = []
        #endif
        text = ""; recipients = []; pending = nil; attachments = []
        UserDefaults.standard.removeObject(forKey: draftKey)
        busy = false
        Task { await store.refreshAfterSend(rootId: rootId ?? eventId, eventId: eventId) }
        dismiss()
    }
    #if !os(tvOS)
    /// `preview` is the id of a staged image; its thumbnail shows before Send.
    private func attachmentRow(name: String, size: Int, image: Bool, preview: String? = nil, remove: @escaping () -> Void) -> some View {
        HStack {
            if let preview {
                StagedThumbnail(draftKey: draftKey, id: preview, fallback: image ? "photo" : "doc")
            } else {
                Image(systemName: image ? "photo" : "doc")
            }
            VStack(alignment: .leading) {
                Text(name).lineLimit(2)
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)).hiveFont(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove", action: remove)
                .disabled(busy || pending != nil)
                .accessibilityLabel("Remove " + name)
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }

    @MainActor private func importFiles(_ result: Result<[URL], Error>) async {
        guard !busy, pending == nil else { return }
        busy = true; preparing = true; error = nil
        defer { busy = false; preparing = false }
        do {
            let urls = try result.get()
            guard urls.count + attachmentTotal <= 8 else { throw PublishFailure.refused("Choose up to eight attachments.") }
            let key = draftKey
            for url in urls {
                let stagedItem = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, (info.fileSize ?? Int.max) <= AttachmentUpload.maxBytes else {
                        throw PublishFailure.refused("Choose a file up to 50 MB.")
                    }
                    let raw = try Data(contentsOf: url, options: .mappedIfSafe)
                    let prepared = try AttachmentUpload.prepareFile(raw)
                    return try StagedAttachmentStore.stage(
                        draftKey: key,
                        name: url.lastPathComponent,
                        bytes: prepared,
                        type: StagedAttachmentStore.mediaType(for: prepared)
                    )
                }.value
                staged.append(stagedItem)
                saveDraft()
            }
        } catch { self.error = error.localizedDescription }
    }

    @MainActor private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard !busy, pending == nil else { return }
        busy = true; preparing = true; error = nil
        defer { busy = false; preparing = false; photoItems = [] }
        do {
            guard items.count + attachmentTotal <= 8 else { throw PublishFailure.refused("Choose up to eight attachments.") }
            let key = draftKey
            for item in items {
                guard let original = try await item.loadTransferable(type: Data.self), original.count <= AttachmentUpload.maxBytes else { throw PublishFailure.refused("Choose a photo up to 50 MB.") }
                let photoName = "Photo-\(attachmentTotal + 1).jpg"
                let stagedItem = try await Task.detached(priority: .userInitiated) {
                    let prepared = try AttachmentUpload.preparePhoto(original)
                    return try StagedAttachmentStore.stage(draftKey: key, name: photoName, bytes: prepared, type: "image/jpeg")
                }.value
                staged.append(stagedItem)
                saveDraft()
            }
        } catch { self.error = error.localizedDescription }
    }

    #if os(iOS)
    @MainActor private func importCapturedPhoto(_ original: Data) async {
        guard !busy, pending == nil else { return }
        busy = true; preparing = true; error = nil
        defer { busy = false; preparing = false }
        do {
            guard attachmentTotal < 8 else { throw PublishFailure.refused("Choose up to eight attachments.") }
            guard original.count <= AttachmentUpload.maxBytes else { throw PublishFailure.refused("Choose a photo up to 50 MB.") }
            let key = draftKey
            let photoName = "Photo-\(attachmentTotal + 1).jpg"
            let stagedItem = try await Task.detached(priority: .userInitiated) {
                let prepared = try AttachmentUpload.preparePhoto(original)
                return try StagedAttachmentStore.stage(draftKey: key, name: photoName, bytes: prepared, type: "image/jpeg")
            }.value
            staged.append(stagedItem)
            saveDraft()
        } catch { self.error = error.localizedDescription }
    }

    /// Attaches clipboard images from the message box's own Paste (long-press menu, Cmd+V) through the
    /// same prepare/stage pipeline as the pickers (instead of a separate Paste Image button).
    @MainActor private func importPastedImages(_ providers: [NSItemProvider]) async {
        guard !busy, pending == nil else { return }
        busy = true; preparing = true; error = nil
        defer { busy = false; preparing = false }
        do {
            guard attachmentTotal + providers.count <= 8 else { throw PublishFailure.refused("Choose up to eight attachments.") }
            for provider in providers {
                let original = try await clipboardImageData(from: provider)
                guard original.count <= AttachmentUpload.maxBytes else { throw PublishFailure.refused("Choose an image up to 50 MB.") }
                let png = original.starts(with: [0x89, 0x50, 0x4E, 0x47])
                let type = png ? "image/png" : "image/jpeg"
                let prepared = try AttachmentUpload.preparePhoto(original, preservePNG: png)
                let name = "Pasted-\(attachmentTotal + 1).\(png ? "png" : "jpg")"
                staged.append(try StagedAttachmentStore.stage(draftKey: draftKey, name: name, bytes: prepared, type: type))
                saveDraft()
            }
        } catch { self.error = error.localizedDescription }
    }

    /// Loads image bytes from a pasted item provider. NSItemProvider has no async
    /// loadTransferable, so bridge loadDataRepresentation (the registered image type) through
    /// a checked continuation (Sol review, 2026-11-20; type-checked on the iOS 17 compiler).
    private func clipboardImageData(from provider: NSItemProvider) async throws -> Data {
        let candidates: [UTType] = [.png, .jpeg, .image]
        guard let match = candidates.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) else {
            throw PublishFailure.refused("No image on the clipboard.")
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            provider.loadDataRepresentation(forTypeIdentifier: match.identifier) { data, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, !data.isEmpty { continuation.resume(returning: data) }
                else { continuation.resume(throwing: PublishFailure.refused("No image on the clipboard.")) }
            }
        }
    }
    #endif
    #endif

    #if HIVE2 && os(iOS)
    @MainActor private func startDictationTask() {
        guard dictationTask == nil else { return }
        dictationTask = Task {
            await dictate()
            dictationTask = nil
        }
    }

    /// Listen once and add the words to the message. Never uses Apple's speech servers:
    /// when this phone can't transcribe on its own, say so and leave typing.
    @MainActor private func dictate() async {
        guard listener == nil else { return }
        error = nil
        AgentReplyPlayer.shared.stopSpeaking()
        let setup = await VoiceSpeechSetup.detect(requestAccess: true)
        guard !Task.isCancelled else { return }
        guard setup.plan.isUsable else { error = setup.plan.label; return }
        guard setup.plan.isOnDevice else {
            error = "This phone can't recognise speech on its own yet. Type your message instead."
            return
        }
        let audio = VoiceAudioSession()
        let current = VoiceListener()
        do { try audio.begin { current.finishNow() } } catch {
            self.error = "Couldn't start the microphone."
            return
        }
        listener = current
        editorFocused = false
        let names = members.map(\.title) + store.channels.map(\.channelName)
        FeedbackEngine.shared.play(.voiceStart)
        let result = await current.listen(mode: .dictation, setup: setup,
                                          contextualStrings: Array(Set(names)), policy: .manual)
        FeedbackEngine.shared.play(.voiceStop)
        audio.end()
        listener = nil
        guard !Task.isCancelled else { return }
        switch result {
        case .heard(let words):
            usedVoice = true
            text += (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + words
            saveDraft()
        case .silence:
            error = "I didn't hear anything."
        case .failed(let message):
            error = message
        }
    }

    /// The message went out: watch the thread for the agents' answer.
    private func watchForReply(eventId: String) {
        let agents = members.filter { recipients.contains($0.pubkey) && $0.pubkey != postingPubkey }
            .map { AgentReplyWatch.Agent(pubkey: $0.pubkey, name: $0.title) }
        guard !agents.isEmpty else { return }
        let root = rootId ?? eventId
        if rootId == nil { VoiceThreads.record(root) }
        let watch = AgentReplyWatch(channelId: channelId, rootId: root, sentEventId: eventId, sentAt: Date(),
                                    agents: agents, voiceThread: VoiceThreads.contains(root))
        AgentReplyPlayer.shared.begin(watch, store: store)
    }
    #endif

    private func send() {
        guard canSend, let config, let postingPubkey else { return }
        guard checkDestination(.send) else {
            saveDraft()
            error = "The thread changed. Reopen your draft in the original thread."
            return
        }
        busy = true; error = nil
        let client = store.client
        let previous = pending, selectedRecipients = recipients.sorted()
        let channel = channelId, root = rootId, key = draftKey
        #if os(iOS) && HIVE2
        let nudgeToken = PendingSendNudgeCenter.shared.begin(kind: .reply, rootId: root)
        #endif
        Task {
            var authNoted = false
            let noteAuthFinished = {
                guard !authNoted else { return }
                authNoted = true
                FeedbackEngine.shared.noteBiometricAuthFinished()
                #if os(iOS) && HIVE2
                PendingSendNudgeCenter.shared.markSubmitting(nudgeToken)
                #endif
            }
            do {
                let signer = AuthorizedSigner(owner: postingPubkey, reason: "Sign your Hive message", server: client.baseURL)
                do {
                    #if !os(tvOS)
                    if previous == nil, !staged.isEmpty {
                        uploading = true
                        while let next = staged.first {
                            let bytes = try StagedAttachmentStore.bytes(draftKey: key, id: next.id)
                            let attachment = try await AttachmentUpload.upload(name: next.name, bytes: bytes, config: config, signer: signer)
                            noteAuthFinished()
                            attachments.append(attachment)
                            staged.removeAll { $0.id == next.id }
                            StagedAttachmentStore.remove(draftKey: key, id: next.id)
                            saveDraft()
                        }
                        uploading = false
                    }
                    #endif
                    let content = MessageAttachment.content(text, attachments: attachments)
                    guard content.utf16.count <= 32_000 else {
                        throw PublishFailure.refused("This message is too long. Your draft is saved.")
                    }
                    #if os(tvOS)
                    let latestConfig = try await store.client.chatConfig()
                    let latestMembers = try await store.client.members(channel)
                    _ = try TVPostingPermission.identity(pubkey: postingPubkey, config: latestConfig, members: latestMembers)
                    guard selectedRecipients.allSatisfy({ recipient in latestMembers.contains { $0.pubkey == recipient } }) else {
                        throw PublishFailure.refused("Recipients changed. Close and reopen this draft to refresh them.")
                    }
                    try await TVPostingProfile.publish(signer: signer, pubkey: postingPubkey, config: latestConfig)
                    #endif
                    var tags = [["h", channel]] + selectedRecipients.map { ["p", $0] }
                    if let root { tags.append(["e", root, "", "reply"]) }
                    tags += attachments.map(\.tag)
                    let event: SignedNostrEvent
                    let publisher = RelayPublisher(config: config)
                    if let previous {
                        guard previous.pubkey == postingPubkey else { throw SigningError.wrongIdentity }
                        guard previous.tags.filter({ $0.first == "h" || $0.first == "e" }) ==
                                tags.filter({ $0.first == "h" || $0.first == "e" }) else { throw SigningError.invalidEvent }
                        let recovered = try await PendingSendRecovery.resolve(previous, lookup: { stored in
                            let request = try await signer.queryRequest(event: stored, endpoint: config.nip98EventsUrl)
                            return try await publisher.contains(stored, request: request)
                        }, refresh: { stored in
                            try await signer.sign(kind: stored.kind, tags: stored.tags, content: stored.content)
                        })
                        noteAuthFinished()
                        if let recovered { event = recovered }
                        else {
                            await signer.release()
                            #if os(iOS) && HIVE2
                            PendingSendNudgeCenter.shared.complete(nudgeToken)
                            #endif
                            if let root { ThreadTrace.shared.record(.recovered, root) }
                            finish(eventId: previous.id)
                            return
                        }
                    } else {
                        event = try await signer.sign(kind: 9, tags: tags, content: content)
                        noteAuthFinished()
                    }
                    pending = event; saveDraft()
                    let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
                    await signer.release()
                    guard checkDestination(.submit) else {
                        throw PublishFailure.refused("The thread changed. Reopen your draft in the original thread.")
                    }
                    try await publisher.submit(request, event: event)
                    if let root { ThreadTrace.shared.record(.sent, root) }
                } catch {
                    await signer.release()
                    throw error
                }
                #if os(iOS) && HIVE2
                PendingSendNudgeCenter.shared.complete(nudgeToken)
                #endif
                finish(eventId: pending?.id)
            } catch {
                #if !os(tvOS)
                uploading = false
                #endif
                #if os(iOS) && HIVE2
                PendingSendNudgeCenter.shared.fail(nudgeToken)
                #endif
                if let root { ThreadTrace.shared.record(.failed, root) }
                self.error = error.localizedDescription
                FeedbackEngine.shared.play(.failed)
                saveDraft()
            }
            busy = false
        }
    }
}

#if os(iOS)
/// The iOS message box. SwiftUI's TextEditor only pastes text: long-press Paste and Cmd+V did nothing
/// with an image on the clipboard. This UITextView hands clipboard images to the
/// composer's attachment pipeline and leaves every text paste to UIKit.
private struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var isEnabled: Bool
    /// Hardware Return with no modifier; returns true when it sent the message.
    var onReturn: () -> Bool
    var onPasteImages: ([NSItemProvider]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PasteImageTextView {
        let view = PasteImageTextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.accessibilityLabel = "Message text"
        view.textColor = .label
        // No scroll bars: since iOS 26 they take touches, so a tap on the box's right or bottom edge didn't start typing.
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.text = text
        return view
    }

    func updateUIView(_ view: PasteImageTextView, context: Context) {
        context.coordinator.parent = self
        view.onReturn = onReturn
        view.onPasteImages = onPasteImages
        // Push only outside edits (draft restore, mention insert): rewriting the same text would move the caret.
        if view.text != text { view.text = text }
        // Assign only on change: on iOS 27 re-setting isEditable, even to the same value, drops keyboard focus.
        if view.isEditable != isEnabled {
            view.isEditable = isEnabled
            view.textColor = isEnabled ? .label : .secondaryLabel
        }
        if focused, isEnabled, !view.isFirstResponder {
            DispatchQueue.main.async { if view.window != nil { view.becomeFirstResponder() } }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        init(_ parent: ComposerTextView) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) { if !parent.focused { parent.focused = true } }
        func textViewDidEndEditing(_ textView: UITextView) { if parent.focused { parent.focused = false } }
    }
}

final class PasteImageTextView: UITextView {
    var onReturn: (() -> Bool)?
    var onPasteImages: (([NSItemProvider]) -> Void)?
    private var swallowedReturn = false

    // hasImages checks only the clipboard's types, so it never shows the "Allow Paste?" prompt.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable, onPasteImages != nil, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    // Paste from the edit menu or Cmd+V is the user's own action, so reading the clipboard here needs no prompt.
    // When the clipboard holds an image, the image is attached; anything else is a normal text paste.
    override func paste(_ sender: Any?) {
        let pasteboard = UIPasteboard.general
        if let onPasteImages, pasteboard.hasImages {
            let providers = pasteboard.itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
            if !providers.isEmpty { onPasteImages(providers); return }
        }
        super.paste(sender)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.count == 1, let key = presses.first?.key, key.keyCode == .keyboardReturnOrEnter,
           key.modifierFlags.isDisjoint(with: [.shift, .alternate, .command, .control]),
           markedTextRange == nil, onReturn?() == true {
            swallowedReturn = true
            return
        }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if swallowedReturn, presses.contains(where: { $0.key?.keyCode == .keyboardReturnOrEnter }) {
            swallowedReturn = false
            return
        }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if swallowedReturn, presses.contains(where: { $0.key?.keyCode == .keyboardReturnOrEnter }) {
            swallowedReturn = false
            return
        }
        super.pressesCancelled(presses, with: event)
    }
}
#endif

/// True while an input method is composing text (marked text), so Return confirms the candidate instead of sending.
private enum MarkedText {
    @MainActor static var isComposing: Bool {
        #if os(macOS)
        return (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
        #elseif os(iOS)
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        return (window.flatMap(firstResponder) as? UITextInput)?.markedTextRange != nil
        #else
        return false
        #endif
    }
    #if os(iOS)
    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        return view.subviews.lazy.compactMap(firstResponder).first
    }
    #endif
}

#if os(tvOS)
private struct TVRecipientButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label.lineLimit(2)
            if selected { Image(systemName: "checkmark") }
        }
        .frame(maxWidth: .infinity, minHeight: 60)
        .padding(16)
        .foregroundStyle(focused ? Color.black : Color.white)
        .background(RoundedRectangle(cornerRadius: 16).fill(focused ? Color.white : selected ? Color.green.opacity(0.5) : Color.white.opacity(0.15)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(focused ? Color.cyan : Color.clear, lineWidth: 3))
        .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
#endif
#if !os(tvOS)
/// The composer's preview of an image chosen but not yet uploaded.
private struct StagedThumbnail: View {
    let draftKey: String
    let id: String
    let fallback: String
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: fallback).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("composer-attachment-thumbnail")
        .task(id: id) { image = StagedAttachmentStore.thumbnail(draftKey: draftKey, id: id) }
    }
}
#endif

#endif
