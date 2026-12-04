#if HIVE2
import SwiftUI

struct JobsScreen: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var snapshot: JobsSnapshot?
    @State private var error: String?
    @State private var busy = false
    @State private var loading = false
    @State private var generation = 0
    /// nil = not loaded or the server has no routines endpoint yet.
    @State private var routines: [Routine]?
    @State private var routinesError: String?
    @State private var routineActionError: String?
    @State private var editing: RoutineEditTarget?
    @State private var deleting: Routine?
    private var foreground: Bool { RootView.showsActivity(scenePhase) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Scheduled jobs").hiveFont(.title).bold()
                    Spacer()
                    Button("Refresh") { Task { await refresh() } }.disabled(loading || busy)
                }
                routinesSection
                Text("System jobs").hiveFont(.headline).padding(.top, 6)
                Text("Pause future runs. Work already running can finish.")
                    .hiveFont(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("jobs-error") }
                if loading && snapshot == nil { ProgressView("Loading jobs…") }
                if let snapshot {
                    Text("Checked \(ScheduledJob.time(snapshot.collectedAt))").hiveFont(.caption).foregroundStyle(.secondary)
                    if snapshot.jobs.isEmpty {
                        Text(snapshot.configured ? "No scheduled jobs." : "No agent jobs have been configured yet.")
                    }
                    ForEach(snapshot.jobs) { job in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(job.name).hiveFont(.headline)
                                Spacer()
                                Text(job.resultLabel).bold().foregroundStyle(resultColor(job))
                            }
                            Text("\(job.host) · \(job.schedule)").hiveFont(.caption)
                            Text("Last run: \(ScheduledJob.time(job.lastRunAt))")
                            Text("Next run: \(job.enabled == false ? "Paused" : ScheduledJob.time(job.nextRunAt))")
                            if let note = job.error { Text(note).foregroundStyle(.secondary) }
                            if let enabled = job.enabled {
                                #if os(iOS) || os(macOS)
                                if job.controllable {
                                    Toggle(enabled ? "On" : "Paused", isOn: Binding(get: { enabled }, set: { value in
                                        Task { await change(job, enabled: value) }
                                    }))
                                    .disabled(busy || loading || error != nil || job.error != nil)
                                    .accessibilityLabel("\(job.name), enabled")
                                    .accessibilityIdentifier("job-toggle-\(job.id)")
                                } else { Text(enabled ? "On · View only" : "Paused · View only") }
                                #else
                                Text(enabled ? "On" : "Paused")
                                #endif
                            } else { Text("Schedule state unknown").foregroundStyle(.secondary) }
                        }
                        .hiveFont(.caption)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                #if os(tvOS)
                Text("Use Hive 2 on your phone or computer to pause a job.").hiveFont(.caption)
                #endif
            }.padding(PlatformLayout.padding)
        }
        .navigationTitle("Jobs")
        #if os(iOS) || os(macOS)
        .sheet(item: $editing) { target in
            RoutineFormView(existing: target.routine) { Task { await refreshRoutines() } }
        }
        .confirmationDialog("Delete this routine?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { routine in
            Button("Delete \(routine.name)", role: .destructive) { Task { await removeRoutine(routine) } }
        } message: { _ in Text("Future runs stop. Threads it already posted stay.") }
        #endif
        .task(id: "\(foreground)-\(store.baseURLString)") {
            generation += 1
            snapshot = nil
            error = nil
            guard foreground else { return }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
    private func resultColor(_ job: ScheduledJob) -> Color {
        switch job.result { case "failed": return .red; case "ok": return .green; case "running": return .yellow; default: return .secondary }
    }
    @MainActor private func refresh() async {
        guard !busy, !loading else { return }
        loading = true
        let current = generation
        let server = store.baseURLString
        defer { loading = false }
        await refreshRoutines()
        do {
            let value = try await store.client.jobs()
            guard !Task.isCancelled, current == generation, server == store.baseURLString else { return }
            snapshot = value; error = nil
        } catch {
            guard !Task.isCancelled, current == generation, server == store.baseURLString else { return }
            snapshot = nil; self.error = error.localizedDescription
        }
    }
    #if os(iOS) || os(macOS)
    @MainActor private func change(_ job: ScheduledJob, enabled: Bool) async {
        guard !busy, !loading else { return }
        busy = true
        let server = store.baseURLString
        let base = store.client.baseURL
        do {
            let config = try await store.client.chatConfig()
            guard server == store.baseURLString else { busy = false; return }
            let client = OwnerServiceClient(baseURL: base, owner: config.ownerPubkey, reason: "Change a scheduled job")
            let bytes = try JSONSerialization.data(withJSONObject: ["enabled": enabled])
            struct Receipt: Decodable { let ok: Bool; let id: String; let enabled: Bool }
            let receipt = try await client.call("/api/jobs/\(job.id)/enabled", method: "POST", payload: bytes, as: Receipt.self)
            guard receipt.ok, receipt.id == job.id, receipt.enabled == enabled else { throw PublishFailure.unexpectedResponse }
        } catch {
            guard server == store.baseURLString else { busy = false; return }
            snapshot = nil
            self.error = error.localizedDescription
            busy = false
            return
        }
        busy = false
        if server == store.baseURLString { await refresh() }
    }
    #endif

    @ViewBuilder private var routinesSection: some View {
        HStack {
            Text("Routines").hiveFont(.headline)
            Spacer()
            #if os(iOS) || os(macOS)
            if routines != nil {
                Button("New Routine") { editing = RoutineEditTarget(routine: nil) }
                    .disabled(busy)
                    .accessibilityIdentifier("routine-new")
            }
            #endif
        }
        Text("Ask an agent to do something on a schedule. Each run starts a new thread in the project.")
            .hiveFont(.caption).foregroundStyle(.secondary)
        if let routinesError { Text(routinesError).foregroundStyle(.red).accessibilityIdentifier("routines-error") }
        // Kept apart from the list error so a later successful refresh doesn't hide a failed Pause, Fix Time or Delete.
        if let routineActionError { Text(routineActionError).foregroundStyle(.red).accessibilityIdentifier("routine-action-error") }
        if let routines {
            if routines.isEmpty { Text("No routines yet.").hiveFont(.caption) }
            ForEach(routines) { routine in routineCard(routine) }
        } else if routinesError == nil, snapshot != nil {
            Text("This server doesn't support routines yet. Update Hive on the server.").hiveFont(.caption).foregroundStyle(.secondary)
        }
    }

    private func routineCard(_ routine: Routine) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(routine.name).hiveFont(.headline)
                Spacer()
                Text(routine.resultLabel).bold().foregroundStyle(routineColor(routine))
            }
            if let text = routine.text { Text(text).lineLimit(3) }
            Text("\(routine.channelName.map { "#\($0)" } ?? "Unknown project") · \(routine.scheduleLabel)")
            Text("Last run: \(ScheduledJob.time(routine.lastRun?.startedAt))")
            Text("Next run: \(routine.enabled ? ScheduledJob.time(routine.nextRunAt) : "Paused")")
            if let note = routine.lastRun?.error { Text(note).foregroundStyle(.secondary) }
            if routine.drifted() {
                Text("The clocks changed, so this now runs an hour off.").foregroundStyle(.orange)
                #if os(iOS) || os(macOS)
                Button("Fix Time") { Task { await resign(routine, enabled: routine.enabled) } }
                    .disabled(busy).accessibilityIdentifier("routine-fix-\(routine.id)")
                #endif
            }
            #if os(iOS) || os(macOS)
            HStack {
                if routine.editable && routine.schedule != nil {
                    Toggle(routine.enabled ? "On" : "Paused", isOn: Binding(get: { routine.enabled }, set: { value in
                        Task { await resign(routine, enabled: value) }
                    }))
                    .disabled(busy || loading)
                    .accessibilityLabel("\(routine.name), enabled")
                    .accessibilityIdentifier("routine-toggle-\(routine.id)")
                    Button("Edit") { editing = RoutineEditTarget(routine: routine) }.disabled(busy)
                } else {
                    Text("Made outside Hive · Delete only").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Delete", role: .destructive) { deleting = routine }
                    .disabled(busy)
                    .accessibilityIdentifier("routine-delete-\(routine.id)")
            }
            #else
            Text(routine.enabled ? "On" : "Paused")
            #endif
        }
        .hiveFont(.caption)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("routine-\(routine.id)")
    }

    private func routineColor(_ routine: Routine) -> Color {
        switch routine.lastRun?.result {
        case "failed", "noReply": return .red
        case "ok": return .green
        case "running", "waiting": return .yellow
        default: return .secondary
        }
    }

    @MainActor private func refreshRoutines() async {
        let server = store.baseURLString
        do {
            let value = try await store.client.routines()
            guard server == store.baseURLString else { return }
            routines = value; routinesError = nil
        } catch {
            guard server == store.baseURLString else { return }
            routines = nil; routinesError = error.localizedDescription
        }
    }

    #if os(iOS) || os(macOS)
    @MainActor private func resign(_ routine: Routine, enabled: Bool) async {
        guard !busy else { return }
        busy = true; routineActionError = nil
        do { try await RoutinePublisher.resign(routine, enabled: enabled, store: store) }
        catch { routineActionError = error.localizedDescription }
        busy = false
        await refreshRoutines()
    }

    @MainActor private func removeRoutine(_ routine: Routine) async {
        deleting = nil
        guard !busy else { return }
        busy = true; routineActionError = nil
        do { try await RoutinePublisher.delete(routine, store: store) }
        catch { routineActionError = error.localizedDescription }
        busy = false
        await refreshRoutines()
    }
    #endif
}
#endif
#if HIVE2
/// Sheet target: nil routine = new.
struct RoutineEditTarget: Identifiable {
    let routine: Routine?
    var id: String { routine?.id ?? "new" }
}
#endif
