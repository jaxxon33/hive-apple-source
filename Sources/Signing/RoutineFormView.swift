#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

/// Publishes routine changes as owner-signed relay events. hive-api only lists.
@MainActor
enum RoutinePublisher {
    /// Pass `client` to bind the write to one server connection (routines from
    /// chat: the routine and its Approved reply must land on the same server).
    static func publish(store: HiveStore, client: HiveClient? = nil, reason: String,
                        build: (ChatConfig) throws -> (kind: Int, tags: [[String]], content: String)) async throws {
        let client = client ?? store.client
        let config = try await client.chatConfig()
        let parts = try build(config)
        let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: reason, server: client.baseURL)
        do {
            let event = try await signer.sign(kind: parts.kind, tags: parts.tags, content: parts.content)
            let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
            try await RelayPublisher(config: config).submit(request, event: event)
            await signer.release()
        } catch {
            await signer.release()
            throw error
        }
    }

    /// Re-signs a Hive-made routine with the same name, text and local
    /// schedule. Pausing, resuming and fixing a daylight-saving shift all use it:
    /// the UTC cron is recomputed for the current offset.
    static func resign(_ routine: Routine, enabled: Bool, store: HiveStore) async throws {
        guard routine.editable, let schedule = routine.schedule,
              let channel = routine.channelId, let text = routine.text, let revision = routine.revision else {
            throw PublishFailure.refused("This routine wasn't made in Hive. Delete it and create it again here.")
        }
        try await publish(store: store, reason: enabled ? "Update a routine" : "Pause a routine") { config in
            guard routine.ownerPubkey == config.ownerPubkey else { throw SigningError.wrongIdentity }
            let yaml = RoutineEvents.yaml(name: routine.name, text: text, schedule: schedule, agentPubkey: routine.agentPubkey, enabled: enabled)
            return (RoutineEvents.kind, RoutineEvents.definitionTags(id: routine.id, channelId: channel, revision: revision), yaml)
        }
    }

    static func delete(_ routine: Routine, store: HiveStore) async throws {
        try await publish(store: store, reason: "Delete a routine") { config in
            guard routine.ownerPubkey == config.ownerPubkey else { throw SigningError.wrongIdentity }
            return (5, RoutineEvents.deletionTags(owner: config.ownerPubkey, id: routine.id), "")
        }
    }
}

/// Routines from chat (2026-11-23): signs an agent's proposed routine with the
/// owner key, the same definition the Jobs form makes. The id comes from the
/// request event; an exact server lookup makes the write happen at most once,
/// so a retry or a second device never overwrites a later edit, pause or
/// delete. Every read and the write use the one `client` the tap started with.
/// Returns the routine id for the reply's receipt.
@MainActor
enum RoutineProposalPublisher {
    static func create(_ proposal: RoutineProposal, requestId: String, author: String,
                       channelId: String, store: HiveStore, client: HiveClient) async throws -> String {
        let config = try await client.chatConfig()
        if let problem = proposal.problem(author: author, ownerPubkey: config.ownerPubkey) {
            throw PublishFailure.refused(problem)
        }
        guard !channelId.isEmpty, let id = RoutineProposal.routineId(requestId: requestId) else {
            throw PublishFailure.unexpectedResponse
        }
        // Agents only, in this project: a person's reply must never mark a run Answered.
        let members = try await client.members(channelId)
        guard let member = members.first(where: { $0.pubkey.lowercased() == proposal.agentPubkey }), member.label != nil else {
            throw PublishFailure.refused("This agent isn't in this project.")
        }
        let directory = Set(((try? await client.agents()) ?? []).map { $0.pubkey.lowercased() })
        guard member.role == "bot" || directory.contains(proposal.agentPubkey) else {
            throw PublishFailure.refused("Only an agent can propose a routine.")
        }
        // Live (another device, or a retry after the reply failed) is kept as it is now.
        let signer = AuthorizedSigner(owner: config.ownerPubkey, reason: "Create a routine", server: client.baseURL)
        do {
            _ = try await RoutineProposal.createOnce(
                now: { Date() },
                lookup: { try await client.routineLookup(id)?.state },
                sign: { date in
                    try await signer.sign(kind: RoutineEvents.kind,
                                          tags: RoutineEvents.definitionTags(id: id, channelId: channelId, revision: nil),
                                          content: proposal.yaml(agentName: member.title), at: date)
                },
                submit: { event in
                    let request = try await signer.request(event: event, endpoint: config.nip98EventsUrl)
                    try await RelayPublisher(config: config).submit(request, event: event)
                })
            await signer.release()
        } catch {
            await signer.release()
            throw error
        }
        return id
    }
}

struct RoutineFormView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    /// The routine being edited, or nil for a new one.
    let existing: Routine?
    let onSaved: () -> Void

    @State private var channelId = ""
    @State private var agentPubkey = ""
    @State private var task = ""
    @State private var name = ""
    @State private var schedule = RoutineSchedule()
    @State private var members: [ChannelMember] = []
    /// Agents the server knows (its directory); members with the bot role count too.
    @State private var directoryAgents: Set<String> = []
    @State private var ownerPubkey: String?
    @State private var busy = false
    @State private var error: String?
    @State private var loadedEdit = false

    private var projects: [TriageChannel] {
        (store.payload?.channels ?? []).filter { $0.channelType != "dm" }
            .sorted { $0.channelName.localizedCaseInsensitiveCompare($1.channelName) == .orderedAscending }
    }
    private var agents: [ChannelMember] {
        // Agents only: a person's reply must never mark a run Answered.
        members.filter { $0.pubkey != ownerPubkey && $0.label != nil && ($0.role == "bot" || directoryAgents.contains($0.pubkey.lowercased())) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
    private var agent: ChannelMember? { agents.first { $0.pubkey == agentPubkey } }
    private var canSave: Bool {
        !busy && !channelId.isEmpty && agent != nil && schedule.isValid
            && !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && task.count <= 4000
    }
    private var selectedTime: Binding<Date> {
        Binding(get: {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = schedule.timeZone
            return calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: schedule.hour, minute: schedule.minute)) ?? Date()
        }, set: { value in
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = schedule.timeZone
            let parts = calendar.dateComponents([.hour, .minute], from: value)
            schedule.hour = parts.hour ?? 7; schedule.minute = parts.minute ?? 0
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Where") {
                    Picker("Project", selection: $channelId) {
                        Text("Choose a project").tag("")
                        ForEach(projects) { Text($0.title).tag($0.channelId) }
                    }
                    .disabled(existing != nil)
                    .accessibilityIdentifier("routine-project")
                    Picker("Agent", selection: $agentPubkey) {
                        Text(channelId.isEmpty ? "Choose a project first" : agents.isEmpty ? "No agents in this project" : "Choose an agent").tag("")
                        ForEach(agents) { Text($0.title).tag($0.pubkey) }
                    }
                    .accessibilityIdentifier("routine-agent")
                }
                Section("What to do") {
                    TextField("For example: check the backups and tell me if any failed", text: $task, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("routine-task")
                    TextField("Name (optional)", text: $name)
                }
                Section {
                    Picker("Repeat", selection: $schedule.repeatKind) {
                        ForEach(RoutineRepeat.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("routine-repeat")
                    if schedule.repeatKind == .hours {
                        Stepper("Every \(schedule.everyHours) hour\(schedule.everyHours == 1 ? "" : "s")",
                                value: $schedule.everyHours, in: 1...24)
                    } else {
                        DatePicker("Time", selection: selectedTime, displayedComponents: .hourAndMinute)
                        if schedule.repeatKind == .days {
                            HStack {
                                ForEach(0..<7, id: \.self) { day in
                                    Button(RoutineSchedule.shortDays[day]) {
                                        if schedule.days.contains(day) { schedule.days.remove(day) } else { schedule.days.insert(day) }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(schedule.days.contains(day) ? .accentColor : .secondary)
                                    .accessibilityAddTraits(schedule.days.contains(day) ? .isSelected : [])
                                }
                            }
                        }
                    }
                } header: { Text("When") } footer: {
                    Text(schedule.repeatKind == .hours
                         ? "Each run posts a new thread, and the agent replies there."
                         : "Times are in \(schedule.timeZoneId). Each run posts a new thread, and the agent replies there.")
                }
                Section {
                    if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("routine-error") }
                    Button(existing == nil ? "Create Routine" : "Save Routine") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("routine-save")
                    if busy { ProgressView() }
                }
            }
            .hiveSheetFrame()
            .navigationTitle(existing == nil ? "New Routine" : "Edit Routine")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .task { await loadConfig() }
            .task(id: channelId) { await loadMembers() }
        }
    }

    @MainActor private func loadConfig() async {
        if let existing, !loadedEdit {
            loadedEdit = true
            channelId = existing.channelId ?? ""
            name = existing.name
            if let saved = existing.schedule { schedule = saved }
        }
        do { ownerPubkey = try await store.client.chatConfig().ownerPubkey } catch { self.error = error.localizedDescription }
        if let listed = try? await store.client.agents() { directoryAgents = Set(listed.map { $0.pubkey.lowercased() }) }
    }

    @MainActor private func loadMembers() async {
        guard !channelId.isEmpty else { members = []; return }
        let channel = channelId
        do {
            let loaded = try await store.client.members(channel)
            guard channel == channelId else { return }
            members = loaded
            if let existing, agentPubkey.isEmpty, let text = existing.text {
                // The recorded agent first; older routines: the longest agent name that prefixes the text.
                let recorded = agents.first { $0.pubkey == existing.agentPubkey?.lowercased() }
                if let match = recorded.flatMap({ text.hasPrefix("@\($0.title)") ? $0 : nil })
                    ?? agents.filter({ text.hasPrefix("@\($0.title) ") || text == "@\($0.title)" })
                    .max(by: { $0.title.count < $1.title.count }) {
                    agentPubkey = match.pubkey
                    task = String(text.dropFirst(match.title.count + 1)).trimmingCharacters(in: .whitespaces)
                } else {
                    task = text
                }
            }
            if !agentPubkey.isEmpty, !agents.contains(where: { $0.pubkey == agentPubkey }) { agentPubkey = "" }
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        guard canSave, let agent else { return }
        busy = true; error = nil
        let text = RoutineEvents.message(agentName: agent.title, task: task)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? RoutineEvents.defaultName(task: task) : String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let snapshot = schedule
        let agentKey = agent.pubkey.lowercased()
        let channel = channelId
        let existing = existing
        Task {
            do {
                try await RoutinePublisher.publish(store: store, reason: existing == nil ? "Create a routine" : "Change a routine") { config in
                    if let existing {
                        guard existing.ownerPubkey == config.ownerPubkey else { throw SigningError.wrongIdentity }
                        guard let revision = existing.revision else { throw PublishFailure.unexpectedResponse }
                        let yaml = RoutineEvents.yaml(name: title, text: text, schedule: snapshot, agentPubkey: agentKey, enabled: existing.enabled)
                        return (RoutineEvents.kind, RoutineEvents.definitionTags(id: existing.id, channelId: channel, revision: revision), yaml)
                    }
                    let yaml = RoutineEvents.yaml(name: title, text: text, schedule: snapshot, agentPubkey: agentKey, enabled: true)
                    let id = UUID().uuidString.lowercased()
                    return (RoutineEvents.kind, RoutineEvents.definitionTags(id: id, channelId: channel, revision: nil), yaml)
                }
                busy = false
                onSaved()
                dismiss()
            } catch {
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}
#endif
