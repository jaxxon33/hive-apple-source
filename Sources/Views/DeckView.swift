import SwiftUI

/// Home's Next: one card at a time, built once in Next order. Skip writes nothing.
/// Snooze uses the same save and Undo toast as the reader, and advances only after it succeeds.
struct DeckView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: HiveStore
    @Binding var path: [RootView.Route]
    @State private var queue: DeckQueue?
    @State private var drag: CGFloat = 0
    @State private var crossedSwipeThreshold = false
    @State private var showSnooze = false
    @State private var showSetTime = false
    @State private var flying = false
    @State private var suppressOpen = false
    @State private var actionError: String?
    @State private var skipGeneration = 0
    @State private var busy = false
    @FocusState private var keys: Bool

    private let scope = DeckScope.home

    private var threads: [TriageThread] { store.payload?.threads ?? [] }

    private var statusKey: String {
        threads.map { "\($0.rootId)|\($0.status.rawValue)|\($0.channelId)" }.joined(separator: "\n")
    }

    private var place: DeckPlace? {
        queue?.place(in: threads, scope: scope)
    }

    private var showingCard: Bool {
        if case .card = place { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if store.payload == nil || queue == nil {
                ProgressView("Loading the hive…")
            } else if let place {
                switch place {
                case .end(let end):
                    Text(end.label)
                        .hiveFont(.title).bold()
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .leading)
                        .accessibilityIdentifier("deck-end")
                case .card(let rootId):
                    if let thread = threads.first(where: { $0.rootId == rootId }) {
                        card(thread)
                        controls
                    } else {
                        Text(DeckEnd.pending(threads.filter { $0.status == .needsYou }.count).label)
                            .hiveFont(.title).bold()
                            .accessibilityIdentifier("deck-end")
                    }
                }
            }
            if let actionError {
                Text(actionError).foregroundStyle(.red).accessibilityIdentifier("deck-error")
            }
            if !store.canTriage && showingCard {
                Text(store.cachedInboxAt != nil ? "Connect to the server to settle and snooze." : (store.scope == "view" ? "This device is view-only." : "Connect Hive to Buzz in Settings to settle and snooze. Xcode pairing only allows app installation."))
                    .hiveFont(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(PlatformLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("Review")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if !os(tvOS)
        .focusable()
        .focusEffectDisabled()
        .focused($keys)
        #endif
        .onAppear {
            captureIfNeeded()
            #if !os(tvOS)
            keys = true
            #endif
        }
        .onChange(of: statusKey) { _, _ in
            if queue == nil { captureIfNeeded() }
            else { queue = queue?.resolved(in: threads, scope: scope) }
        }
        #if !os(tvOS)
        .onKeyPress(.leftArrow) {
            guard !busy, !flying, !showSnooze, !showSetTime else { return .ignored }
            skip()
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard !busy, !flying, !showSnooze, !showSetTime else { return .ignored }
            beginSnooze()
            return .handled
        }
        .onKeyPress(.return) {
            guard !busy, !flying, !showSnooze, !showSetTime, case .card(let id) = place else { return .ignored }
            open(id)
            return .handled
        }
        #endif
        #if !os(macOS)
        .confirmationDialog("Snooze until…", isPresented: $showSnooze) {
            if case .card(let rootId) = place, let thread = threads.first(where: { $0.rootId == rootId }) {
                ForEach(SnoozePreset.allCases) { preset in
                    Button(preset.label) { Task { await snooze(thread, preset: preset) } }
                }
                #if !os(tvOS)
                Button("Set time…") { showSetTime = true }
                #endif
            }
            Button("Cancel", role: .cancel) {}
        }
        #endif
        #if !os(tvOS)
        .sheet(isPresented: $showSetTime) {
            if case .card(let rootId) = place, let thread = threads.first(where: { $0.rootId == rootId }) {
                SnoozeTimeSheet { date in
                    showSetTime = false
                    Task { await snooze(thread, until: date) }
                }
            }
        }
        #endif
        .onChange(of: showSnooze) { _, open in
            if !open { springBack() }
        }
    }

    private func card(_ thread: TriageThread) -> some View {
        Button {
            if !busy && !flying && !suppressOpen && abs(drag) < 24 { open(thread.rootId) }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Text(thread.channelTitle).foregroundStyle(.cyan).bold()
                Text(thread.displayTitle).hiveFont(.title2).multilineTextAlignment(.leading)
                RelativeTime(timestamp: thread.lastAt).hiveFont(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.primary.opacity(0.06)))
        }
        #if os(tvOS)
        .buttonStyle(.bordered)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("deck-card")
        .accessibilityLabel("\(thread.channelTitle), \(thread.displayTitle)")
        #if !os(tvOS)
        .offset(x: drag)
        .simultaneousGesture(dragGesture(thread))
        #endif
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button("Skip") { skip() }
                .accessibilityIdentifier("deck-skip")
                .disabled(flying || busy)
            snoozeControl
        }
        .buttonStyle(.bordered)
    }

    #if !os(tvOS)
    private func dragGesture(_ thread: TriageThread) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard !flying, !busy, !showSnooze else { return }
                let translation = value.translation
                if abs(translation.height) > abs(translation.width) { return }
                drag = translation.width
                let crossed = abs(translation.width) >= 64
                if crossed && !crossedSwipeThreshold {
                    crossedSwipeThreshold = true
                    FeedbackEngine.shared.play(.swipeThreshold)
                } else if !crossed {
                    crossedSwipeThreshold = false
                }
            }
            .onEnded { value in
                crossedSwipeThreshold = false
                if busy {
                    holdOpen()
                    springBack()
                    return
                }
                let translation = value.translation
                if abs(translation.height) > abs(translation.width) {
                    holdOpen()
                    springBack()
                    return
                }
                if translation.width <= -64 {
                    skip()
                } else if translation.width >= 64 {
                    holdOpen()
                    springBack()
                    beginSnooze()
                } else if abs(translation.width) > 12 {
                    holdOpen()
                    springBack()
                }
            }
    }
    #endif

    private func captureIfNeeded() {
        guard queue == nil, store.payload != nil else { return }
        queue = DeckQueue.build(threads, scope: scope)
    }

    private func holdOpen() {
        suppressOpen = true
        DispatchQueue.main.async { suppressOpen = false }
    }

    private func springBack() {
        if reduceMotion { drag = 0 }
        else { withAnimation(.spring(duration: 0.2)) { drag = 0 } }
    }

    private func open(_ rootId: String) {
        guard !busy, !flying, let thread = threads.first(where: { $0.rootId == rootId }) else { return }
        path.append(.thread(thread))
    }

    private func beginSnooze() {
        guard !busy, !flying, case .card = place else { return }
        guard store.canTriage else {
            actionError = store.cachedInboxAt != nil ? "Connect to the server to make changes." : (store.scope == "view" ? "This device is view-only." : "Connect Hive to Buzz in Settings to settle and snooze.")
            FeedbackEngine.shared.play(.failed)
            springBack()
            return
        }
        actionError = nil
        showSnooze = true
    }

    private func drop(_ rootId: String) {
        guard let queue else { return }
        self.queue = queue.dropping(rootId, in: threads, scope: scope)
        drag = 0
        actionError = nil
    }

    private func skip() {
        guard !flying, !busy, case .card(let rootId) = place else { return }
        showSnooze = false
        actionError = nil
        holdOpen()
        guard !reduceMotion else {
            drop(rootId)
            return
        }
        flying = true
        skipGeneration += 1
        let generation = skipGeneration
        withAnimation(.easeIn(duration: 0.18)) { drag = -520 }
        Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard generation == skipGeneration else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { drag = 0 }
            drop(rootId)
            flying = false
        }
    }

    @ViewBuilder private var snoozeControl: some View {
        #if os(macOS)
        // A popover on macOS because confirmationDialog does not reliably deliver snooze actions there.
        Button("Snooze…") { beginSnooze() }
            .accessibilityIdentifier("deck-snooze")
            .disabled(flying || busy || !store.canTriage)
            .popover(isPresented: $showSnooze, arrowEdge: .top) {
                if case .card(let rootId) = place, let thread = threads.first(where: { $0.rootId == rootId }) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(SnoozePreset.allCases) { preset in
                            Button(preset.label) {
                                showSnooze = false
                                Task { await snooze(thread, preset: preset) }
                            }
                        }
                        Button("Set time…") {
                            showSnooze = false
                            showSetTime = true
                        }
                        Button("Cancel", role: .cancel) { showSnooze = false }
                    }
                    .padding(12)
                }
            }
        #else
        Button("Snooze…") { beginSnooze() }
            .accessibilityIdentifier("deck-snooze")
            .disabled(flying || busy || !store.canTriage)
        #endif
    }

    private func snooze(_ thread: TriageThread, preset: SnoozePreset) async {
        guard !busy else { return }
        busy = true
        let offer = HiveStore.UndoOffer(rootId: thread.rootId)
        let ok = await store.perform("Snoozed", undo: offer) { try await $0.snooze(thread, preset: preset) }
        busy = false
        if !offer.undoRequested { finished(thread, ok) }
    }

    private func snooze(_ thread: TriageThread, until date: Date) async {
        guard !busy else { return }
        busy = true
        let offer = HiveStore.UndoOffer(rootId: thread.rootId)
        let ok = await store.perform("Snoozed", undo: offer) { try await $0.snooze(thread, until: date) }
        busy = false
        if !offer.undoRequested { finished(thread, ok) }
    }

    private func finished(_ thread: TriageThread, _ ok: Bool) {
        if ok { drop(thread.rootId) }
        else {
            actionError = store.notice
            springBack()
        }
    }
}
