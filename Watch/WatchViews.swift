import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [String] = []
    @State private var showsPhoneTest = ProcessInfo.processInfo.arguments.contains("-hive-watch-phone-test")

    var body: some View {
        NavigationStack(path: $path) {
            NeedsYouList(path: $path, showsPhoneTest: $showsPhoneTest)
                .navigationDestination(for: String.self) { rootId in
                    // A fresh reader per thread, so an outcome never carries over to the next one.
                    ReaderView(rootId: rootId, path: $path).id(rootId)
                }
                .navigationDestination(isPresented: $showsPhoneTest) { PhoneTestView() }
        }
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, phase in
            model.setForeground(phase == .active)
            if phase == .active { Task { await model.refresh() } }
        }
    }
}

/// "updated 2 min ago", plus why it may be old. Shown on every screen.
struct DataAgeLabel: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            VStack(spacing: 1) {
                if let fetchedAt = model.snapshot?.fetchedAt {
                    Text(WatchAge.label(fetchedAt, now: context.date))
                        .foregroundStyle(WatchAge.isStale(fetchedAt, now: context.date) ? Color.orange : Color.secondary)
                } else {
                    Text("no data yet").foregroundStyle(.secondary)
                }
                if let reason = model.staleReason {
                    Text(reason).foregroundStyle(.orange)
                }
            }
            .font(.caption2)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("watch.age")
        }
    }
}

struct NeedsYouList: View {
    @EnvironmentObject private var model: WatchModel
    @Binding var path: [String]
    @Binding var showsPhoneTest: Bool
    @AppStorage(FeedbackPreferences.hapticsEnabledKey) private var hapticsEnabled = FeedbackPreferences.defaultHapticsEnabled

    var body: some View {
        List {
            Section {
                if let snapshot = model.snapshot {
                    if snapshot.items.isEmpty {
                        Text("Nothing needs you").foregroundStyle(.secondary)
                    }
                    ForEach(snapshot.items) { item in
                        NavigationLink(value: item.rootId) { ItemRow(item: item) }
                            .accessibilityIdentifier("watch.row.\(item.rootId)")
                    }
                } else {
                    Text("Open Hive 2 on your iPhone to load.").foregroundStyle(.secondary)
                }
            } header: {
                // Long-press the header for the hidden "Phone test".
                Text("Needs you").onLongPressGesture(minimumDuration: 1.5) { showsPhoneTest = true }
                    .accessibilityIdentifier("watch.header")
            }
            Section {
                DataAgeLabel().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                Button { Task { await model.refresh() } } label: {
                    Label(model.refreshing ? "Refreshing" : "Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.refreshing)
                .accessibilityIdentifier("watch.refresh")
                Toggle("Haptics", isOn: $hapticsEnabled)
                    .accessibilityIdentifier("watch.haptics")
                    .onChange(of: hapticsEnabled) { _, on in
                        if on { WatchFeedback.play(.tap) }
                    }
            }
        }
        .navigationTitle("Hive 2")
    }
}

struct ItemRow: View {
    let item: WatchItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title).font(.footnote).lineLimit(2)
            Text("\(item.channel) · \(item.who)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct ReaderView: View {
    @EnvironmentObject private var model: WatchModel
    let rootId: String
    @Binding var path: [String]
    @State private var showsSnooze = false
    @State private var working = false
    @State private var outcome: Outcome?
    /// The whole post, once the phone sends it; until then the snapshot preview shows.
    @State private var fullText: (lastId: String, text: String)?

    struct Outcome {
        var reply: WatchTriageReply
        var detail: String?
        /// Where to go on Continue (the next row, or back to the list).
        var advanceTo: String?
    }

    private var item: WatchItem? { model.snapshot?.items.first { $0.rootId == rootId } }

    var body: some View {
        Group {
            if let outcome {
                OutcomeView(outcome: outcome) { path = outcome.advanceTo.map { [$0] } ?? [] }
            } else if let item {
                reader(item)
            } else {
                // The row is gone from the latest snapshot (settled elsewhere, or refreshed away).
                VStack(spacing: 6) {
                    Text("No longer on your list").font(.footnote)
                    DataAgeLabel()
                    Button("List") { path = [] }
                }
            }
        }
        .navigationTitle("Thread")
        .sheet(isPresented: $showsSnooze) {
            if let item { SnoozeSheet { preset in
                showsSnooze = false
                Task { await run(item, .snooze, preset) }
            } }
        }
    }

    private func reader(_ item: WatchItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.headline).accessibilityIdentifier("watch.title")
                Text("\(item.who) · \(item.channel)").font(.caption).foregroundStyle(.secondary)
                if let kind = item.reportKind {
                    Text(kind.capitalized).font(.caption2).foregroundStyle(item.isAsk ? Color.red : Color.secondary)
                }
                if let since = item.waitingSince {
                    Text("Waiting \(Dates.relative(since).replacingOccurrences(of: " ago", with: ""))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text(fullText.flatMap { $0.lastId == item.lastId ? $0.text : nil } ?? item.text)
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("watch.text")
                DataAgeLabel().frame(maxWidth: .infinity)

                if working {
                    ProgressView("Asking phone").font(.caption2)
                } else {
                    Button("Settle") { Task { await run(item, .settle, nil) } }
                        .tint(.green).accessibilityIdentifier("watch.settle")
                    Button("Snooze") { showsSnooze = true }
                        .accessibilityIdentifier("watch.snooze")
                    Button("Next") { advance(from: item) }
                        .disabled((model.snapshot?.items.count ?? 0) < 2)
                        .accessibilityIdentifier("watch.next")
                }
            }
        }
        .task(id: item.lastId) {
            if let text = await model.fullText(item) { fullText = (item.lastId, text) }
        }
    }

    private func nextRootId(after item: WatchItem) -> String? {
        guard let items = model.snapshot?.items, let index = items.firstIndex(where: { $0.rootId == item.rootId }),
              items.count > 1 else { return nil }
        return items[(index + 1) % items.count].rootId
    }

    private func advance(from item: WatchItem) {
        path = nextRootId(after: item).map { [$0] } ?? []
    }

    private func run(_ item: WatchItem, _ action: WatchTriageAction, _ preset: SnoozePreset?) async {
        let next = nextRootId(after: item)
        WatchFeedback.play(.tap)
        working = true
        let reply = await model.perform(item, action: action, preset: preset)
        working = false
        WatchFeedback.play(reply.outcome == .confirmed ? .success : .failure)
        var detail: String?
        // Read back what the server holds, also when it differs from what was asked.
        if (action == .snooze && reply.outcome == .confirmed) || reply.snoozeUntil != nil {
            detail = WatchPreset.readback(serverValue: reply.snoozeUntil)
        }
        // Only a server-confirmed result moves on; anything else stays here with the reason.
        outcome = Outcome(reply: reply, detail: detail, advanceTo: reply.outcome == .confirmed ? next : nil)
    }
}

struct OutcomeView: View {
    let outcome: ReaderView.Outcome
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: outcome.reply.outcome == .confirmed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(outcome.reply.outcome == .confirmed ? Color.green : Color.orange)
            Text(outcome.reply.message).font(.footnote).multilineTextAlignment(.center)
                .accessibilityIdentifier("watch.outcome")
            if let detail = outcome.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("watch.readback")
            }
            DataAgeLabel()
            Button("Continue", action: onContinue).accessibilityIdentifier("watch.continue")
        }
    }
}

/// Real presets only. Each shows what it would resolve to.
struct SnoozeSheet: View {
    let choose: (SnoozePreset) -> Void

    var body: some View {
        List(WatchPreset.all) { preset in
            Button { choose(preset) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(WatchPreset.label(preset))
                    Text(WatchPreset.readback(WatchPreset.resolve(preset))).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("watch.preset.\(preset.rawValue)")
        }
        .navigationTitle("Snooze")
    }
}

/// Hidden diagnostics: asks the phone to prove it can read, triage and reach the keychain.
struct PhoneTestView: View {
    @EnvironmentObject private var model: WatchModel
    @State private var running = false
    @State private var result: WatchModel.ProbeResult?

    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Button(running ? "Testing" : "Run test") { Task { await run() } }
                    .disabled(running).accessibilityIdentifier("watch.phonetest.run")
                if running { ProgressView() }
                if let result {
                    Text("Sent \(Self.clock.string(from: result.sentAt))" +
                         (result.roundTrip.map { String(format: " · %.1f s round trip", $0) } ?? ""))
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(result.watchSteps) { step in row(step) }
                    ForEach(result.report?.steps ?? []) { step in row(step) }
                }
                Text("Watch build \(BuildInfo.commit)").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("watch.build")
            }
        }
        .navigationTitle("Phone test")
        .accessibilityIdentifier("watch.phonetest")
    }

    private func row(_ step: ProbeStep) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: step.ok == nil ? "info.circle" : (step.ok == true ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .foregroundStyle(step.ok == nil ? Color.secondary : (step.ok == true ? Color.green : Color.red))
                Text(step.name).font(.caption.bold())
                Spacer()
                Text(Self.clock.string(from: step.at)).font(.caption2).foregroundStyle(.secondary)
            }
            Text(step.detail).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func run() async {
        running = true
        result = await model.runProbe()
        running = false
    }
}
