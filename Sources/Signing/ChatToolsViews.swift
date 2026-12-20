#if HIVE2
import SwiftUI

struct ProjectCanvasView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let channelId: String
    @State private var canvas: ProjectCanvas?
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Project canvas").hiveFont(.title2).bold()
                Spacer()
                Button("Refresh") { Task { await load() } }.disabled(loading)
                Button("Close") { dismiss() }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if loading { ProgressView() }
            if let canvas {
                ScrollView {
                    if let content = canvas.content {
                        Text(content).frame(maxWidth: .infinity, alignment: .leading)
                            #if !os(tvOS)
                            .textSelection(.enabled)
                            #endif
                            .accessibilityIdentifier("project-canvas")
                    } else { Text("No canvas set for this project.").foregroundStyle(.secondary) }
                }
                if let at = canvas.updatedAt { Text("Updated \(Dates.relative(at))").hiveFont(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(PlatformLayout.padding).hiveSheetFrame().hiveComposerBackground()
        .task(id: "\(channelId)|\(store.baseURLString)") { await load() }
    }
    @MainActor private func load() async {
        guard !loading else { return }
        loading = true; error = nil; canvas = nil
        let server = store.baseURLString
        defer { loading = false }
        do {
            let value = try await store.client.toolRead("/api/channels/\(channelId)/canvas", as: ProjectCanvas.self)
            guard !Task.isCancelled, server == store.baseURLString else { return }
            canvas = value
        } catch { if !Task.isCancelled, server == store.baseURLString { self.error = error.localizedDescription } }
    }
}

@MainActor final class ThreadReactionModel: ObservableObject {
    @Published var snapshot = ReactionSnapshot(items: [], truncated: false)
    @Published var error: String?
    @Published var busy = false
    @Published var identity: String?
    func refresh(client: HiveClient, rootId: String, explicit: Bool = false) async {
        guard !busy, explicit || DeviceToken.load() != nil else { return }
        do {
            let value = try await client.toolRead("/api/reactions?root=\(rootId)", as: ReactionSnapshot.self, ownerFallback: explicit)
            #if os(tvOS)
            identity = TVPostingKeychain.pubkey
            #else
            identity = try await client.chatConfig().ownerPubkey
            #endif
            try Task.checkCancellation()
            snapshot = value; error = nil
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func react(event: ThreadEvent, rootId: String, emoji: String, client: HiveClient, channelId: String? = nil) async {
        guard !busy, let author = event.pubkey, NostrIdentity.validPubkey(author), NostrIdentity.validPubkey(event.id), ChatTools.emojis.contains(emoji) else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            let config = try await client.chatConfig()
            let pubkey: String
            #if os(tvOS)
            guard let key = TVPostingKeychain.pubkey, let channelId else { throw TVPostingError.notEnabled }
            _ = try TVPostingPermission.identity(pubkey: key, config: config, members: try await client.members(channelId))
            // TV may sign reactions only in an owner-approved project.
            let page = try await client.thread(rootId, focus: event.id)
            guard page.events.contains(where: { $0.id == event.id && $0.pubkey == author }) else { throw SigningError.invalidEvent }
            pubkey = key
            #else
            pubkey = config.ownerPubkey
            #endif
            identity = pubkey
            let signer = AuthorizedSigner(owner: pubkey, reason: "React to a Hive message", server: client.baseURL)
            do {
                try await ChatToolPublisher.publish(baseURL: client.baseURL, config: config, signer: signer,
                    identity: pubkey, action: "reaction.\(event.id).\(emoji)", kind: 7,
                    tags: [["e", event.id], ["p", author]], content: emoji)
                snapshot = try await client.toolRead("/api/reactions?root=\(rootId)", as: ReactionSnapshot.self, signer: signer)
                await signer.release()
                FeedbackEngine.shared.play(.choiceTap)
            } catch { await signer.release(); throw error }
        } catch {
            self.error = error.localizedDescription
            FeedbackEngine.shared.play(.failed)
        }
    }
}

/// The signed Approve/Deny reply for a
/// review card. Like reactions, posting is idempotent via ChatToolPublisher, so a
/// retry keeps its event ID until the relay accepts it. tvOS posts only with an
/// owner-approved TV posting key (TVPostingPermission), same gate as reactions.
@MainActor final class ThreadApprovalModel: ObservableObject {
    @Published var busy = false
    @Published var error: String?
    /// The tap posts the owner's signed reply tied to the request event with an extra
    /// `e` tag, then refreshes so the card reads its own decision back.
    func decide(card: ProgressCard, decision: ApprovalDecision, note: String?, store: HiveStore, channelId: String, rootId: String, visibleRoot: @escaping () -> String?) async {
        guard !busy else { return }
        guard let agent = card.latest.pubkey, NostrIdentity.validPubkey(agent), NostrIdentity.validPubkey(card.latest.id) else { return }
        guard let approval = card.approval else { return }
        guard ThreadTrace.shared.allows(rootId, screen: visibleRoot(), step: .send) else {
            error = "The thread changed. Reopen the original thread."
            return
        }
        let asked = approval.action
        busy = true; error = nil
        FeedbackEngine.shared.play(.choiceTap)
        #if os(iOS) && HIVE2
        let nudgeToken = PendingSendNudgeCenter.shared.begin(kind: .approval, rootId: rootId)
        #endif
        defer { busy = false }
        do {
            let client = store.client
            let config = try await client.chatConfig()
            let pubkey: String
            #if os(tvOS)
            guard let key = TVPostingKeychain.pubkey else { throw TVPostingError.notEnabled }
            _ = try TVPostingPermission.identity(pubkey: key, config: config, members: try await client.members(channelId))
            pubkey = key
            #else
            pubkey = config.ownerPubkey
            #endif
            var trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            if decision == .approved, let proposal = approval.routine?.routineProposal {
                // The routine first, on this same connection: the Approved reply goes
                // out only once it exists, and carries its id as the receipt.
                #if os(tvOS)
                throw PublishFailure.refused("Create routines on iPhone, iPad or Mac.")
                #else
                let id = try await RoutineProposalPublisher.create(proposal, requestId: card.latest.id, author: agent,
                                                                   channelId: channelId, store: store, client: client)
                trimmed = RoutineProposal.receiptNote(routineId: id)
                #endif
            }
            let content = ApprovalCards.reply(agent: card.agent, decision: decision, action: asked,
                note: (trimmed?.isEmpty == false) ? trimmed : nil)
            let tags = ApprovalCards.replyTags(channelId: channelId, agent: agent,
                rootId: rootId, requestId: card.latest.id)
            let signer = AuthorizedSigner(owner: pubkey, reason: "Post your approval", server: client.baseURL)
            do {
                try await ChatToolPublisher.publish(baseURL: client.baseURL, config: config, signer: signer,
                    identity: pubkey, action: "approval.\(card.latest.id).\(decision.rawValue)", kind: 9,
                    tags: tags, content: content, beforeSubmit: {
                        guard ThreadTrace.shared.allows(rootId, screen: visibleRoot(), step: .submit) else {
                            throw PublishFailure.refused("The thread changed. Reopen the original thread.")
                        }
                    }, onSigned: {
                        FeedbackEngine.shared.noteBiometricAuthFinished()
                        #if os(iOS) && HIVE2
                        PendingSendNudgeCenter.shared.markSubmitting(nudgeToken)
                        #endif
                    })
                await signer.release()
            } catch { await signer.release(); throw error }
            #if os(iOS) && HIVE2
            PendingSendNudgeCenter.shared.complete(nudgeToken)
            #endif
            ThreadTrace.shared.record(.sent, rootId)
            FeedbackEngine.shared.noteLocalSend(eventId: nil, rootId: rootId)
            FeedbackEngine.shared.play(.sent)
            await store.refresh()
        } catch {
            #if os(iOS) && HIVE2
            PendingSendNudgeCenter.shared.fail(nudgeToken)
            #endif
            self.error = error.localizedDescription
            FeedbackEngine.shared.play(.failed)
        }
    }
}

#if !os(tvOS)
@MainActor final class ThreadQuickReplies: ObservableObject {
    struct Selection {
        let event: ThreadEvent
        /// The exact reply text to sign, e.g. `@Agent Yes`.
        let text: String
        /// What the toast and Retry button show, e.g. `Yes` or `your answers`.
        let summary: String
        let owner: String
        let channelId: String
        let rootId: String
        let server: String
    }

    @Published private(set) var pending: Selection?
    @Published private(set) var sending = false
    @Published private(set) var delivered = Set<String>()
    @Published private(set) var failed: [String: (selection: Selection, message: String)] = [:]
    private var timer: Task<Void, Never>?
    #if os(iOS) && HIVE2
    private var pendingNudgeId: UUID?
    #endif

    static func action(for event: ThreadEvent) -> String { "quick-reply.\(event.id)" }

    /// The signed answer saved by an earlier attempt that never reached the relay.
    func savedChoice(event: ThreadEvent, owner: String, channelId: String, rootId: String, client: HiveClient) -> String? {
        guard let author = event.pubkey else { return nil }
        let tags = ApprovalCards.replyTags(channelId: channelId, agent: author, rootId: rootId, requestId: event.id)
        return ChatToolPublisher.pendingAnswer(baseURL: client.baseURL, identity: owner,
            action: Self.action(for: event), tags: tags)
    }

    func schedule(_ selection: Selection, store: HiveStore, visibleRoot: @escaping () -> String?) {
        guard pending == nil, !sending, !delivered.contains(selection.event.id) else { return }
        FeedbackEngine.shared.play(.choiceTap)
        #if os(iOS) && HIVE2
        pendingNudgeId = PendingSendNudgeCenter.shared.begin(kind: .quickChoice, rootId: selection.rootId)
        #endif
        ThreadTrace.shared.record(.reply, selection.rootId, screen: visibleRoot())
        pending = selection
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.timer = nil
            await self.send(selection, store: store, visibleRoot: visibleRoot)
        }
    }

    func undo(userInitiated: Bool = false, abortedByLeave: Bool = false) {
        let hadPending = pending != nil
        timer?.cancel()
        timer = nil
        pending = nil
        #if os(iOS) && HIVE2
        if let token = pendingNudgeId {
            pendingNudgeId = nil
            if abortedByLeave {
                PendingSendNudgeCenter.shared.markInterruptedByLeave(token)
            } else {
                PendingSendNudgeCenter.shared.cancel(token)
            }
        }
        #endif
        if userInitiated && hadPending {
            FeedbackEngine.shared.play(.undo)
        }
    }

    private func send(_ selection: Selection, store: HiveStore, visibleRoot: @escaping () -> String?) async {
        #if os(iOS) && HIVE2
        let nudgeToken = pendingNudgeId ?? PendingSendNudgeCenter.shared.begin(kind: .quickChoice, rootId: selection.rootId)
        pendingNudgeId = nil
        #endif
        let event = selection.event
        guard selection.server == store.baseURLString, let author = event.pubkey,
              NostrIdentity.validPubkey(author), NostrIdentity.validPubkey(event.id),
              NostrIdentity.validPubkey(selection.rootId) else {
            #if os(iOS) && HIVE2
            PendingSendNudgeCenter.shared.cancel(nudgeToken)
            #endif
            return
        }
        sending = true
        failed.removeValue(forKey: event.id)
        defer { sending = false }
        do {
            let client = store.client
            let config = try await client.chatConfig()
            guard ThreadTrace.shared.allows(selection.rootId, screen: visibleRoot(), step: .send) else {
                throw PublishFailure.refused("The thread changed. Reopen the original thread.")
            }
            let latest = try await client.thread(selection.rootId, focus: event.id)
            guard config.ownerPubkey == selection.owner, latest.ownerPubkey == selection.owner,
                  let current = latest.events.first(where: {
                      $0.id == event.id && $0.pubkey == author && QuickReply.offered(for: $0)
                  }), store.baseURLString == selection.server else { throw SigningError.invalidEvent }
            if !QuickReply.answered(current) {
                let signer = AuthorizedSigner(owner: selection.owner, reason: "Reply to \(event.label)", server: client.baseURL)
                let tags = ApprovalCards.replyTags(channelId: selection.channelId, agent: author,
                    rootId: selection.rootId, requestId: event.id)
                let action = Self.action(for: event)
                let previous = ChatToolPublisher.pendingAnswer(baseURL: client.baseURL, identity: selection.owner,
                    action: action, tags: tags)
                if let previous, previous != selection.text {
                    throw SigningError.invalidEvent
                }
                do {
                    try await ChatToolPublisher.publish(baseURL: client.baseURL, config: config, signer: signer,
                        identity: selection.owner, action: action, kind: 9, tags: tags,
                        content: previous ?? selection.text, oneAnswer: true, beforeSubmit: {
                            guard ThreadTrace.shared.allows(selection.rootId, screen: visibleRoot(), step: .submit) else {
                                throw PublishFailure.refused("The thread changed. Reopen the original thread.")
                            }
                        }, onSigned: {
                            FeedbackEngine.shared.noteBiometricAuthFinished()
                            #if os(iOS) && HIVE2
                            PendingSendNudgeCenter.shared.markSubmitting(nudgeToken)
                            #endif
                        })
                    ThreadTrace.shared.record(.sent, selection.rootId)
                    await signer.release()
                } catch { await signer.release(); throw error }
            }
            #if os(iOS) && HIVE2
            PendingSendNudgeCenter.shared.complete(nudgeToken)
            #endif
            delivered.insert(event.id)
            FeedbackEngine.shared.noteLocalSend(eventId: nil, rootId: selection.rootId)
            FeedbackEngine.shared.play(.sent)
            await store.refresh()
        } catch {
            #if os(iOS) && HIVE2
            PendingSendNudgeCenter.shared.fail(nudgeToken)
            #endif
            failed[event.id] = (selection, error.localizedDescription)
            FeedbackEngine.shared.play(.failed)
        }
    }
}
#endif

struct MessageReactionsView: View {
    @ObservedObject var model: ThreadReactionModel
    let event: ThreadEvent
    var body: some View {
        let groups = ChatTools.groups(model.snapshot.items, eventId: event.id, me: model.identity).filter { $0.count > 0 }
        if !groups.isEmpty {
            WrapLayout(spacing: 6) {
                ForEach(groups) { group in
                    Text("\(group.emoji) \(group.count)")
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(group.mine ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05), in: Capsule())
                        .accessibilityLabel("\(group.emoji), \(group.count) reactions\(group.mine ? ", your reaction" : "")")
                        .accessibilityIdentifier("reaction-\(event.id)-\(group.emoji)")
                }
            }.hiveFont(.caption)
        }
    }
}
#endif
