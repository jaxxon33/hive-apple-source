import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: HiveStore
    @State private var path: [Route] = []

    enum Route: Hashable {
        case channel(TriageChannel)
        case thread(TriageThread)
        case settings
        case filtered(HiveFilter)
        case message(ThreadEvent, rootId: String, names: [String], isOwner: Bool)
        case focusedThread(rootId: String, eventId: String)
        case quiet
        case desktop
        case jobs
        case deck
    }

    var body: some View {
      GeometryReader { geometry in
        NavigationStack(path: $path) {
            Group {
                if store.hasServer && !store.needsOwnerSetup { HiveHomeView(path: $path) }
                else { SettingsView() }
            }
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .channel(let channel): ChannelHiveView(channel: channel, path: $path)
                    case .thread(let thread): ThreadView(rootId: thread.rootId, path: $path)
                    case .focusedThread(let rootId, let eventId): ThreadView(rootId: rootId, path: $path, focusEventId: eventId)
                    case .settings: SettingsView()
                    case .filtered(let filter): FilteredThreadsView(filter: filter, path: $path)
                    case .deck: DeckView(path: $path)
                    case .message(let event, let rootId, let names, let isOwner):
                        FullMessageView(event: event, rootId: rootId, mentionNames: names, isOwner: isOwner)
                    case .quiet: HiveHomeView(path: $path, quietOnly: true)
                    case .jobs:
                        #if HIVE2
                        JobsScreen()
                        #else
                        EmptyView()
                        #endif
                    case .desktop:
                        #if HIVE2
                        DesktopScreen()
                        #else
                        EmptyView()
                        #endif
                    }
                }
        }
        .id(store.baseURLString)
        .onChange(of: store.baseURLString) { _, _ in path = store.needsOwnerSetup || !store.hasServer ? [] : [.settings] }
        .task {
            store.start()
            #if HIVE2 && os(iOS)
            WatchBridge.shared.attach(store)
            #endif
            #if HIVE2
            store.setActivityActive(Self.showsActivity(scenePhase))
            #endif
        }
        #if HIVE2
        .onChange(of: scenePhase) { _, phase in store.setActivityActive(Self.showsActivity(phase)) }
        #endif
        #if !os(tvOS)
        .overlay(alignment: .bottom) { UndoToast() }
        #endif
        #if HIVE2 && os(iOS)
        // Paul (2026-11-27): the agent's answer to a voice message, read aloud. An inset, so it
        // never covers the navigation bar or a thread's action bar.
        .safeAreaInset(edge: .bottom, spacing: 0) { AgentReplyBanner() }
        #endif
        .environment(\.hiveGrid, HiveGridMetrics(width: geometry.size.width))
        #if os(iOS) && HIVE2
        .modifier(PushNavigation(path: $path))
        .modifier(NewThreadLinkNavigation())
        #endif
      }
    }

    #if HIVE2
    /// Paul (2026-10-11): a Mac window stays on screen while another app is in
    /// front (scene phase .inactive), so keep working rings live until it's hidden.
    static func showsActivity(_ phase: ScenePhase) -> Bool {
        #if os(macOS)
        return phase != .background
        #else
        return phase == .active
        #endif
    }
    #endif
}

/// "5m ago" that keeps counting while it stays on screen.
struct RelativeTime: View {
    let timestamp: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(Dates.relative(timestamp, now: context.date))
        }
    }
}

struct CountsBar: View {
    @Binding var path: [RootView.Route]
    @EnvironmentObject private var store: HiveStore

    var body: some View {
        if store.payload != nil { counts }
    }

    // Wraps rather than scrolling off the edge; empty counts other than
    // "need you" are hidden (Paul, 2026-10-09).
    private var counts: some View {
        WrapLayout(spacing: 12) {
            if let payload = store.payload {
                count(payload.needsYou, .needsYou, highlight: true)
                if payload.counts.decisions > 0 { count(payload.counts.decisions, .decisions, highlight: true) }
                if payload.counts.done > 0 { count(payload.counts.done, .done) }
                if payload.counts.waiting > 0 { count(payload.counts.waiting, .waiting) }
                if let settles = payload.counts.suggestedSettles, settles > 0 { count(settles, .suggestions) }
            }
        }
        .hiveFont(.callout)
    }

    private func count(_ value: Int, _ filter: HiveFilter, highlight: Bool = false) -> some View {
        Button { path.append(.filtered(filter)) } label: {
            CountLabel(value: value, title: filter.title, highlight: highlight)
        }
        .buttonStyle(MessageButtonStyle())
        .focusEffectDisabled()
        .accessibilityLabel("\(value) \(filter.title)")
    }
}

private struct CountLabel: View {
    let value: Int
    let title: String
    let highlight: Bool
    @Environment(\.isFocused) private var focused

    var body: some View {
        HStack(spacing: 8) {
            Text("\(value)").bold().foregroundStyle(highlight && value > 0 ? Tone.fresh.fill : .primary)
            Text(title).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.08)))
        .overlay {
            RoundedRectangle(cornerRadius: 12).stroke(focused ? Color.cyan : Color.clear, lineWidth: 3)
        }
    }
}

enum HiveFilter: String, Hashable {
    case needsYou, decisions, done, waiting, suggestions

    var title: String {
        switch self {
        case .needsYou: return "need you"
        case .decisions: return "decisions"
        case .done: return "done reports"
        case .waiting: return "waiting too long"
        case .suggestions: return "Fizz suggests settling"
        }
    }

    func includes(_ thread: TriageThread) -> Bool {
        switch self {
        case .needsYou: return thread.status == .needsYou
        case .decisions: return thread.status == .needsYou && thread.isAsk
        case .done: return thread.status == .needsYou && thread.reportKind == "done"
        case .waiting: return thread.status == .inFlight && thread.waiting?.overdue == true
        case .suggestions: return thread.proposal?.offersSettle == true && thread.status != .settled
        }
    }
}

struct FilteredThreadsView: View {
    @EnvironmentObject private var store: HiveStore
    let filter: HiveFilter
    @Binding var path: [RootView.Route]

    var body: some View {
        let threads = (store.payload?.threads ?? []).filter(filter.includes)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Text("\(filter.title.capitalized) · \(threads.count)").hiveFont(.title).bold()
                if threads.isEmpty { Text("No matching threads.").foregroundStyle(.secondary) }
                ForEach(threads) { thread in
                    Button { path.append(.thread(thread)) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(thread.channelTitle).foregroundStyle(.cyan).bold()
                            Text(thread.displayTitle).lineLimit(3).multilineTextAlignment(.leading)
                            RelativeTime(timestamp: thread.lastAt).hiveFont(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        #if !os(tvOS)
                        .foregroundStyle(.primary)
                        .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.06)))
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                        #endif
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    #else
                    .buttonStyle(.plain)
                    #endif
                }
            }
            .padding(PlatformLayout.padding)
        }
    }
}


struct HiveHomeView: View {
    @Environment(\.hiveGrid) private var grid
    @EnvironmentObject private var store: HiveStore
    @Binding var path: [RootView.Route]
    /// The page behind the Quiet hex: only the idle projects, no header.
    var quietOnly = false
    #if HIVE2
    @State private var showNewThread = false
    @State private var showSearch = false
    #endif
    #if HIVE2 && os(iOS)
    @State private var showTalk = false
    #endif

    private enum Cell: Identifiable {
        case desktop
        case project(TriageChannel)
        case quiet(Int)
        var id: String {
            switch self {
            case .desktop: return "desktop"
            case .project(let channel): return channel.id
            case .quiet: return "quiet-projects"
            }
        }
    }

    private var cells: [Cell] {
        #if HIVE2
        let split = QuietProjects.split(store.channels) { channel in
            tone(for: channel, fresh: store.stats(for: channel).fresh) == .quiet && !store.isWorking(channelId: channel.channelId)
        }
        if quietOnly { return split.quiet.map(Cell.project) }
        let desktop: [Cell] = store.desktop == nil ? [] : [.desktop]
        return desktop + split.active.map(Cell.project) + (split.quiet.isEmpty ? [] : [.quiet(split.quiet.count)])
        #else
        return store.channels.map(Cell.project)
        #endif
    }

    @ViewBuilder private var top: some View {
        if quietOnly {
            Text("Quiet projects").hiveFont(.title).bold()
            Text("No activity for \(Int(QuietProjects.idleDays)) days and nothing waiting on you.")
                .hiveFont(.caption).foregroundStyle(.secondary)
        } else {
            header
        }
    }

    var body: some View {
        hiveBody
        #if HIVE2
        .hiveComposerPresentation(isPresented: $showSearch) {
            SearchSheet(rootId: nil) { hit in
                showSearch = false
                path.append(.focusedThread(rootId: hit.rootId, eventId: hit.eventId))
            }
        }
        #endif
        #if HIVE2 && os(iOS)
        .sheet(isPresented: $showTalk) {
            VoiceTalkView { rootId in
                showTalk = false
                if let thread = store.payload?.threads.first(where: { $0.rootId == rootId }) { path.append(.thread(thread)) }
            }
        }
        #endif
    }

    @ViewBuilder private var hiveBody: some View {
        #if os(tvOS)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                top
                HexGrid(items: cells, cellWidth: grid.cellWidth, columns: grid.columns, cell: cell)
                    #if HIVE2
                    // Let the remote enter even a short grid from the header
                    // controls on the far right of the screen.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focusSection()
                    #endif
            }
            .padding(PlatformLayout.padding)
        }
        #else
        VStack(alignment: .leading, spacing: AppIdentity.showsTelemetry ? 10 : 24) {
            top
            ZoomableHexGrid(items: cells, cellWidth: grid.cellWidth, columns: grid.columns, fitsScreen: fitsScreen, cell: cell)
        }
        .padding(PlatformLayout.padding)
        #endif
    }

    /// Phones shrink the whole hive to fit; iPad and Mac scroll and zoom it.
    private var fitsScreen: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppIdentity.showsTelemetry ? 10 : 24) {
            HStack(spacing: PlatformLayout.headerSpacing) {
                Text(AppIdentity.name).hiveFont(.largeTitle).bold().lineLimit(1).fixedSize()
                #if HIVE2
                Button("New Thread") { showNewThread = true }
                    .hiveComposerPresentation(isPresented: $showNewThread) { NewThreadView() }
                    .disabled(store.cachedInboxAt != nil)
                #if os(tvOS)
                Button("Jobs") { path.append(.jobs) }.accessibilityIdentifier("jobs-open")
                #endif
                #endif
                Spacer()
                Button("Next") { path.append(.deck) }
                #if HIVE2
                Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search")
                    .accessibilityIdentifier("hive-search")
                #endif
                #if HIVE2 && os(iOS)
                Button { showTalk = true } label: { Image(systemName: "mic.fill") }
                    .accessibilityLabel("Talk")
                    .accessibilityIdentifier("hive-talk")
                #endif
                Button { path.append(.settings) } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            #if os(tvOS)
            // Next and Settings sit alone at the right; without a section,
            // swiping up from the counts or the hive has nothing to land on.
            .focusSection()
            #endif
            #if HIVE2 && !os(tvOS)
            Button { path.append(.jobs) } label: { Label("Jobs", systemImage: "clock") }
                .accessibilityIdentifier("jobs-open")
            #endif
            CountsBar(path: $path)
            if AppIdentity.showsTelemetry { TelemetryView() }
            if let updated = store.cachedInboxAt {
                Text("Saved inbox · Updated \(updated, format: .relative(presentation: .named))")
                    .hiveFont(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = store.error { Text(error).foregroundStyle(.red) }
            if store.payload == nil && store.error == nil { ProgressView("Loading the hive…") }
        }
    }

    @ViewBuilder private func cell(_ cell: Cell) -> some View {
        switch cell {
        case .desktop:
            #if HIVE2
            if let status = store.desktop { desktopCell(status) }
            #endif
        case .project(let channel): channelCell(channel)
        case .quiet(let count):
            Button { path.append(.quiet) } label: {
                VStack(spacing: 6) {
                    Text("Quiet").hiveFont(.caption).bold()
                    Text("\(count)").hiveFont(.title).bold()
                    Text("projects").hiveFont(.caption2)
                }
            }
            .buttonStyle(HexButtonStyle(tone: .quiet))
            .accessibilityIdentifier("quiet-projects")
            .accessibilityLabel("\(count) quiet projects")
        }
    }

    #if HIVE2
    private func desktopCell(_ status: Desktop.Status) -> some View {
        let tone: Tone = status.state == "agent" ? .fresh : status.state == "draining" ? .backlog : .quiet
        return Button { path.append(.desktop) } label: {
            VStack(spacing: 4) {
                Text("Desktop").hiveFont(.caption).bold()
                Text(Desktop.holderLine(status)).hiveFont(.caption2).lineLimit(2)
            }
        }
        .buttonStyle(HexButtonStyle(tone: tone))
        .accessibilityIdentifier("desktop-tile")
        .accessibilityLabel("Desktop, \(Desktop.holderLine(status))")
    }
    #endif

    private func channelCell(_ channel: TriageChannel) -> some View {
        let stats = store.stats(for: channel)
        return Button { path.append(.channel(channel)) } label: {
            VStack(spacing: 6) {
                Text(channel.title).hiveFont(.caption).bold().lineLimit(2)
                if stats.fresh > 0 { Text("\(stats.fresh)").hiveFont(.title).bold() }
                if stats.backlog > 0 { Text("+\(stats.backlog) old").hiveFont(.caption2) }
            }
        }
        .buttonStyle(HexButtonStyle(tone: tone(for: channel, fresh: stats.fresh), working: store.isWorking(channelId: channel.channelId)))
        // The colour and the legend show the state; no state words on the cell (Paul, 2026-10-07).
        .accessibilityValue(cellAccessibilityValue(channel, fresh: stats.fresh))
    }

    private func cellAccessibilityValue(_ channel: TriageChannel, fresh: Int) -> String {
        var parts: [String] = []
        #if HIVE2
        parts.append(AttentionState(rawValue: tone(for: channel, fresh: fresh).rawValue)!.label)
        #endif
        if store.isWorking(channelId: channel.channelId) { parts.append("Agent working") }
        return parts.joined(separator: ", ")
    }

    private func tone(for channel: TriageChannel, fresh: Int) -> Tone {
        #if HIVE2
        let states = (store.payload?.threads ?? []).filter { $0.channelId == channel.channelId }.map { thread in
            AttentionState.thread(status: thread.status.rawValue, report: thread.reportKind,
                fresh: store.isFresh(thread), followUpDue: thread.followUp.flatMap(Dates.parse).map { $0 <= Date() } ?? false)
        }
        return Tone(rawValue: AttentionState.project(status: channel.status.rawValue, freshCount: fresh, threads: states).rawValue)!
        #else
        switch channel.status {
        case .needsYou: return fresh > 0 ? .fresh : .backlog
        case .inFlight: return .inFlight
        case .snoozed: return AppIdentity.showsTelemetry ? .backlog : .quiet
        default: return .quiet
        }
        #endif
    }
}

struct ChannelHiveView: View {
    @Environment(\.hiveGrid) private var grid
    @EnvironmentObject private var store: HiveStore
    let channel: TriageChannel
    @Binding var path: [RootView.Route]
    #if HIVE2
    @State private var showNewThread = false
    @State private var showCanvas = false
    #if !os(tvOS)
    @State private var showMembers = false
    #endif
    #endif

    var body: some View {
        let threads = store.threads(in: channel.channelId)
        #if os(iOS)
        content(threads)
        #else
        ScrollView { content(threads) }
        #endif
    }

    private func content(_ threads: [TriageThread]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            WrapLayout(spacing: 12) {
                Text(channel.title).hiveFont(.title).bold()
                Text("\(threads.count) open threads").foregroundStyle(.secondary)
                #if HIVE2
                Button("New Thread") { showNewThread = true }
                    .hiveComposerPresentation(isPresented: $showNewThread) { ComposerView(channelId: channel.channelId, rootId: nil) }
                Button("Canvas") { showCanvas = true }
                    .hiveComposerPresentation(isPresented: $showCanvas) { ProjectCanvasView(channelId: channel.channelId) }
                #if !os(tvOS)
                if channel.channelType != "dm" {
                    Button("Members") { showMembers = true }
                        .hiveComposerPresentation(isPresented: $showMembers) { ProjectMembersView(channelId: channel.channelId) }
                }
                #endif
                #endif
            }
            #if os(iOS)
            .zIndex(1)
            #endif
            if threads.isEmpty {
                Text("Nothing open here. Every thread is settled or snoozed.")
                    .foregroundStyle(.secondary)
            }
            #if os(iOS)
            ZoomableHexGrid(items: threads, cellWidth: grid.cellWidth, columns: grid.columns,
                            fitsScreen: UIDevice.current.userInterfaceIdiom == .phone, cell: threadCell)
                .clipped()
            #else
            HexGrid(items: threads, cellWidth: grid.cellWidth, columns: grid.columns, cell: threadCell)
            #endif
        }
        .padding(PlatformLayout.padding)
    }

    private func threadCell(_ thread: TriageThread) -> some View {
        Button { path.append(.thread(thread)) } label: {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                #if HIVE2 && os(macOS)
                HexText(title: thread.displayTitle, badge: badge(thread, at: context.date).capitalized, color: tone(thread).text)
                    .accessibilityHidden(true)
                #else
                VStack(spacing: 6) {
                    Text(thread.displayTitle).hiveFont(.caption2).lineLimit(3)
                    Text(badge(thread, at: context.date)).hiveFont(.caption2).bold()
                }
                #endif
            }
        }
        #if HIVE2 && os(macOS)
        .buttonStyle(HexButtonStyle(tone: tone(thread), shapedLabel: true, working: store.isWorking(rootId: thread.rootId)))
        .accessibilityValue(store.isWorking(rootId: thread.rootId) ? "Agent working" : "")
        .accessibilityLabel("\(thread.displayTitle), \(badge(thread))")
        #else
        .buttonStyle(HexButtonStyle(tone: tone(thread), working: store.isWorking(rootId: thread.rootId)))
        .accessibilityValue(store.isWorking(rootId: thread.rootId) ? "Agent working" : "")
        #endif
    }

    private func badge(_ thread: TriageThread, at now: Date = Date()) -> String {
        if thread.status == .needsYou, let kind = thread.reportKind { return kind }
        if thread.waiting?.overdue == true { return "waiting" }
        return Dates.relative(thread.lastAt, now: now)
    }

    private func tone(_ thread: TriageThread) -> Tone { store.tone(for: thread) }
}

extension HiveStore {
    func tone(for thread: TriageThread) -> Tone {
        #if HIVE2
        return Tone(rawValue: AttentionState.thread(status: thread.status.rawValue, report: thread.reportKind,
            fresh: isFresh(thread), followUpDue: thread.followUp.flatMap(Dates.parse).map { $0 <= Date() } ?? false).rawValue)!
        #else
        switch thread.status {
        case .needsYou: return isFresh(thread) ? .fresh : .backlog
        case .inFlight: return .inFlight
        case .snoozed: return AppIdentity.showsTelemetry ? .backlog : .quiet
        default: return .quiet
        }
        #endif
    }
}

struct ThreadView: View {
    @EnvironmentObject private var store: HiveStore
    let rootId: String
    @Binding var path: [RootView.Route]
    /// Set when opening a search hit, including one older than the newest page.
    var focusEventId: String? = nil
    @State private var liveFocus: String?
    #if HIVE2
    @State private var showSearch = false
    @State private var showCanvas = false
    @State private var replyRequest: ThreadReplyRequest?
    @StateObject private var reactions = ThreadReactionModel()
    @StateObject private var approvals = ThreadApprovalModel()
    @Environment(\.scenePhase) private var reactionPhase
    #if !os(tvOS)
    @StateObject private var quickReplies = ThreadQuickReplies()
    @State private var quickReplyBots = Set<String>()
    /// Picks per message, one list per question, until Send (or a single tap).
    @State private var quickPicks: [String: [[String]]] = [:]
    #endif
    #endif
    @State private var read: ThreadRead?
    @State private var loadError: String?
    @State private var showSnooze = false
    @State private var showSetTime = false
    @State private var readingProgress = ThreadReadingProgress()
    @State private var loadedRoot: String?
    /// The load that has already scrolled to its opening position.
    @State private var openedRoot: String?
    @Environment(\.hiveTextScale) private var textScale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var thread: TriageThread? { store.payload?.threads.first { $0.rootId == rootId } }

    // "Jump to latest" leaves a search-hit view. `jumpedToLatest` drops the focus
    // so the un-anchored newest page reloads; `pendingJumpToLatest` scrolls to the
    // newest once that non-empty page loads. Settle stays locked (canSettle /
    // newerBelow) until the reader has actually seen the newest message.
    @State private var jumpedToLatest = false
    @State private var pendingJumpToLatest = false
    @State private var loadNonce = 0
    @State private var jumpReloadToken = 0
    private var activeFocus: String? { jumpedToLatest ? nil : (liveFocus ?? focusEventId) }

    /// iPhone, and iPad in narrow split view: messages fill the screen and
    /// the actions sit in a bar along the bottom.
    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if isCompact {
                compactLayout
            } else {
                // TV and full-width iPad always have room for a reader and a
                // fixed action column.
                readerLayout
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(PlatformLayout.padding)
            }
        }
        .onChange(of: rootId) { _, _ in
            jumpedToLatest = false
            pendingJumpToLatest = false
            liveFocus = nil
        }
        .onChange(of: focusEventId) { _, _ in
            jumpedToLatest = false
            pendingJumpToLatest = false
            liveFocus = nil
        }
        .task(id: "\(rootId)|\(activeFocus ?? "")|\(jumpReloadToken)|\(AppIdentity.showsTelemetry ? (thread?.lastId ?? "") : "")|\(store.client.baseURL.absoluteString)") {
            let loadKey = "\(rootId)|\(activeFocus ?? "")|\(store.client.baseURL.absoluteString)"
            if loadedRoot != loadKey {
                read = nil
                readingProgress = ThreadReadingProgress()
                loadedRoot = loadKey
            }
            loadError = nil
            do {
                let latest = try await store.client.thread(rootId, focus: activeFocus)
                try Task.checkCancellation()
                read = latest
                loadNonce &+= 1
            } catch is CancellationError {
                // A newer thread version has already started its own read.
            } catch {
                if !Task.isCancelled {
                    pendingJumpToLatest = false
                    loadError = error.localizedDescription
                }
            }
        }
        .confirmationDialog("Snooze until…", isPresented: $showSnooze) {
            ForEach(SnoozePreset.allCases) { preset in
                Button(preset.label) {
                    guard let thread else { return }
                    Task {
                        await store.perform("Snoozed", undoRoot: thread.rootId) { try await $0.snooze(thread, preset: preset) }
                        goNext(from: thread)
                    }
                }
            }
            #if !os(tvOS) // tvOS has no date picker.
            Button("Set time…") { showSetTime = true }
            #endif
        }
        #if !os(tvOS)
        .sheet(isPresented: $showSetTime) {
            SnoozeTimeSheet { date in
                showSetTime = false
                guard let thread else { return }
                Task {
                    guard await store.perform("Snoozed", undoRoot: thread.rootId, { try await $0.snooze(thread, until: date) }) else { return }
                    goNext(from: thread)
                }
            }
        }
        #endif
        #if HIVE2
        // Owned here, not by the reply tiles: rotating swaps the bottom bar
        // for the side column, and the open composer must survive that.
        .environment(\.threadReplyRequest, $replyRequest)
        .hiveComposerPresentation(item: $replyRequest) { request in
            if let thread { ComposerView(channelId: thread.channelId, rootId: thread.rootId, initialRecipient: request.recipient) }
        }
        .hiveComposerPresentation(isPresented: $showCanvas) {
            if let thread { ProjectCanvasView(channelId: thread.channelId) }
        }
        .task(id: "\(rootId)|\(store.baseURLString)|\(reactionPhase)") {
            reactions.snapshot = ReactionSnapshot(items: [], truncated: false)
            reactions.error = nil; reactions.identity = nil
            guard RootView.showsActivity(reactionPhase) else { return }
            while !Task.isCancelled {
                await reactions.refresh(client: store.client, rootId: rootId)
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .hiveComposerPresentation(isPresented: $showSearch) {
            SearchSheet(rootId: rootId) { hit in
                showSearch = false
                jumpedToLatest = false
                if hit.rootId == rootId {
                    liveFocus = hit.eventId
                } else {
                    path.append(.focusedThread(rootId: hit.rootId, eventId: hit.eventId))
                }
            }
        }
        #if !os(tvOS)
        .task(id: "\(store.baseURLString)|\(quickReplyChannel ?? "")") {
            quickReplyBots = []
            guard let channelId = quickReplyChannel else { return }
            do {
                let members = try await store.client.members(channelId)
                try Task.checkCancellation()
                quickReplyBots = Set(members.filter { $0.role == "bot" }.map(\.pubkey))
            } catch {
                // The ordinary composer remains available when membership cannot be read.
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let pending = quickReplies.pending {
                HStack {
                    Text("Sending \(pending.summary) to \(pending.event.label)…")
                    Spacer(minLength: 8)
                    Button("Undo") { quickReplies.undo() }
                        .accessibilityIdentifier("quick-reply-undo")
                }
                .hiveFont(.callout)
                .padding(12)
                .background(.regularMaterial)
            }
        }
        .onDisappear { quickReplies.undo() }
        .onChange(of: rootId) { _, _ in quickReplies.undo() }
        .onChange(of: store.baseURLString) { _, _ in quickReplies.undo() }
        .onChange(of: reactionPhase) { _, phase in
            if phase != .active { quickReplies.undo() }
        }
        #endif
        #endif
    }

    #if HIVE2
    private var threadSearchButton: some View {
        Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
            .accessibilityLabel("Search this thread")
            .accessibilityIdentifier("thread-search")
    }
    #endif

    #if HIVE2 && !os(tvOS)
    private var quickReplyChannel: String? {
        guard read?.events.contains(where: { QuickReply.offered(for: $0.content) }) == true else { return nil }
        return thread?.channelId
    }

    private func quickReplyOwner(for event: ThreadEvent) -> String? {
        guard QuickReply.offered(for: event.content), let author = event.pubkey,
              quickReplyBots.contains(author), NostrIdentity.validPubkey(author),
              NostrIdentity.validPubkey(event.id), let owner = read?.ownerPubkey,
              owner != author, NostrIdentity.validPubkey(owner) else { return nil }
        return owner
    }

    private func quickReplyAnswered(_ event: ThreadEvent, owner: String) -> Bool {
        quickReplies.delivered.contains(event.id) || QuickReply.answered(event, in: read?.events ?? [], owner: owner)
    }

    private func savedQuickReply(_ event: ThreadEvent, owner: String) -> String? {
        guard let channelId = quickReplyChannel else { return nil }
        return quickReplies.savedChoice(event: event, owner: owner, channelId: channelId, rootId: rootId, client: store.client)
    }

    private func sendChoices(_ event: ThreadEvent, questions: [ChoiceQuestion], picks: [[String]], owner: String) {
        guard let channelId = quickReplyChannel, !quickReplyAnswered(event, owner: owner),
              QuickReply.complete(questions, picks: picks) else { return }
        send(text: QuickReply.message(to: event.label, questions: questions, picks: picks),
             summary: QuickReply.summary(questions, picks: picks), for: event, owner: owner, channelId: channelId)
    }

    private func send(text: String, summary: String, for event: ThreadEvent, owner: String, channelId: String) {
        quickReplies.schedule(.init(event: event, text: text, summary: summary, owner: owner,
            channelId: channelId, rootId: rootId, server: store.baseURLString), store: store)
    }

    private func picks(_ event: ThreadEvent, _ questions: [ChoiceQuestion]) -> [[String]] {
        let saved = quickPicks[event.id] ?? []
        return questions.indices.map { saved.indices.contains($0) ? saved[$0] : [] }
    }

    private func pick(_ option: String, question index: Int, of questions: [ChoiceQuestion], for event: ThreadEvent, owner: String) {
        if QuickReply.answersOnTap(questions) {
            return sendChoices(event, questions: questions, picks: [[option]], owner: owner)
        }
        var current = picks(event, questions)
        current[index] = QuickReply.toggle(questions[index], picked: current[index], option: option)
        quickPicks[event.id] = current
    }

    @ViewBuilder
    private func quickReplyButtons(_ event: ThreadEvent, owner: String) -> some View {
        let questions = QuickReply.questions(event.content)
        let chosen = picks(event, questions)
        let busy = quickReplyAnswered(event, owner: owner) || quickReplies.pending != nil || quickReplies.sending
        let onTap = QuickReply.answersOnTap(questions)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                let heading = [questions.count > 1 ? question.prompt : nil, question.multiple ? "All that apply" : nil]
                    .compactMap { $0 }.joined(separator: " · ")
                if !heading.isEmpty {
                    Text(heading).hiveFont(.caption).foregroundStyle(.secondary)
                }
                WrapLayout(spacing: 8) {
                    ForEach(question.options, id: \.self) { option in
                        let selected = chosen[index].contains(option)
                        let id = questions.count == 1 ? "\(option.lowercased())-\(event.id)" : "\(index)-\(option.lowercased())-\(event.id)"
                        Button {
                            pick(option, question: index, of: questions, for: event, owner: owner)
                        } label: {
                            HStack(spacing: 6) {
                                if !onTap {
                                    Image(systemName: question.multiple ? (selected ? "checkmark.square.fill" : "square")
                                        : (selected ? "largecircle.fill.circle" : "circle"))
                                }
                                Text(option)
                            }
                        }
                        .tint(onTap || selected ? Color.accentColor : Color.secondary)
                        .accessibilityLabel(onTap ? "\(option) to \(event.label)" : option)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("quick-reply-\(id)")
                        .disabled(busy)
                    }
                }
            }
            if !onTap {
                Button("Send") { sendChoices(event, questions: questions, picks: chosen, owner: owner) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Send answers to \(event.label)")
                    .accessibilityIdentifier("quick-reply-send-\(event.id)")
                    .disabled(busy || !QuickReply.complete(questions, picks: chosen))
            }
        }
    }
    #endif

    private var readerLayout: some View {
        HStack(alignment: .top, spacing: 30) {
            messages
                .frame(minWidth: PlatformLayout.readerWidth, maxWidth: .infinity)
            if let thread {
                ActionPanel(thread: thread, showSnooze: $showSnooze, showSetTime: $showSetTime, path: $path, canSettle: canSettle, newerBelow: newerBelow, settleThrough: settleThrough)
                    // Wide enough for two agent tiles side by side.
                    .frame(width: max(PlatformLayout.actionsWidth * textScale, AgentTile.width(scale: textScale) * 2 + 8))
            } else if read != nil, store.payload != nil {
                SettledThreadPanel(rootId: rootId)
                    .frame(width: max(PlatformLayout.actionsWidth * textScale, AgentTile.width(scale: textScale) * 2 + 8))
            }
        }
    }

    private var compactLayout: some View {
        messages
            .padding(.horizontal, PlatformLayout.padding)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let thread {
                    ActionPanel(thread: thread, showSnooze: $showSnooze, showSetTime: $showSetTime, path: $path, compact: true, canSettle: canSettle, newerBelow: newerBelow, settleThrough: settleThrough)
                } else if read != nil, store.payload != nil {
                    SettledThreadPanel(rootId: rootId, compact: true)
                }
            }
            .navigationTitle(thread?.channelTitle ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let thread {
                    ToolbarItem(placement: .principal) { ThreadHeader(thread: thread, tone: store.tone(for: thread)) }
                }
                #if HIVE2
                ToolbarItem(placement: .topBarTrailing) { threadCanvasButton }
                ToolbarItem(placement: .topBarTrailing) { threadSearchButton }
                #endif
            }
            .toolbarBackground(headerBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
    }

    /// Paul (2026-10-11): a coloured header balances the busy action bar
    /// without taking more height than the plain inline title did.
    private var headerBackground: LinearGradient {
        let tone = thread.map { store.tone(for: $0) } ?? .quiet
        return LinearGradient(colors: [tone.fill.opacity(0.30), tone.fill.opacity(0.08)], startPoint: .leading, endPoint: .trailing)
    }

    private var newerBelow: Int? {
        guard loadError == nil, let thread, let events = read?.events,
              events.contains(where: { $0.id == thread.lastId }) else { return nil }
        return readingProgress.newerBelow(eventIDs: events.map(\.id))
    }

    private var canSettle: Bool {
        guard AppIdentity.showsTelemetry else { return true }
        return newerBelow == 0
    }

    private var settleThrough: ThreadEvent? {
        AppIdentity.showsTelemetry ? read?.events.last : nil
    }

    /// Show "Jump to latest" whenever the newest message is not yet in view:
    /// parked on a search hit, or scrolled up with messages below the furthest
    /// reached. Reaching the newest still gates Settle, so it never skips reading.
    private var showJumpToLatest: Bool {
        guard thread != nil, read != nil, loadError == nil, !pendingJumpToLatest else { return false }
        return ThreadReadingProgress.offersJumpToLatest(newerBelow: newerBelow, focused: activeFocus != nil || read?.anchored == true)
    }

    private func jumpToLatest(_ proxy: ScrollViewProxy) {
        // Already showing the newest page and not parked on a search hit (e.g.
        // scrolled up with messages below): the current view contains the newest
        // message, so scrolling it now is enough — no reload is coming.
        if read != nil, activeFocus == nil, read?.anchored != true {
            openedRoot = loadedRoot
            if let last = threadItems.last { proxy.scrollTo(last.id, anchor: .bottom) }
            return
        }
        // Parked on a search hit: drop the focus so the un-anchored newest page
        // reloads, and scroll once that non-empty page arrives (onChange(of: loadNonce)).
        let wasFocused = activeFocus != nil
        pendingJumpToLatest = true
        liveFocus = nil
        jumpedToLatest = true
        if !wasFocused { jumpReloadToken &+= 1 }
    }

    private var messages: some View {
        // Computed once per redraw: it sorts every project, so per-row calls added up.
        let names = mentionNames
        let items = threadItems
        #if HIVE2
        let mediaHost = store.mediaHost
        // Computed once per redraw: the newest approval request per agent, so
        // each card can tell whether a newer ask from the same agent superseded it.
        let cardRequestIds = ApprovalCards.latestRequestIds(items)
        #else
        let mediaHost: String? = nil
        #endif
        return VStack(spacing: 8) {
            #if HIVE2
            if !isCompact {
                HStack {
                    Spacer()
                    #if !os(tvOS)
                    threadCanvasButton
                    #endif
                    threadSearchButton
                }
            }
            #endif
            GeometryReader { viewport in
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PlatformLayout.messageSpacing) {
                    if let loadError { Text(loadError).foregroundStyle(.red) }
                    if read == nil && loadError == nil { ProgressView() }
                    if read?.anchored == true {
                        Text("Showing messages around this result.").hiveFont(.caption).foregroundStyle(.secondary)
                    } else if read?.truncated == true {
                        Text("Showing the newest messages only.").hiveFont(.caption).foregroundStyle(.secondary)
                    }
                    #if HIVE2
                    #if os(tvOS)
                    if let error = reactions.error { Text("Reactions: " + error).hiveFont(.caption).foregroundStyle(.secondary) }
                    #else
                    HStack {
                        if let error = reactions.error { Text("Reactions: " + error).hiveFont(.caption).foregroundStyle(.secondary) }
                        Button("Refresh reactions") { Task { await reactions.refresh(client: store.client, rootId: rootId, explicit: true) } }
                            .disabled(reactions.busy).hiveFont(.caption)
                    }
                    #endif
                    if reactions.snapshot.truncated { Text("Showing a limited set of reactions.").hiveFont(.caption) }
                    #endif
                    ForEach(items) { item in
                        Group {
                            switch item {
                            case .message(let event):
                                messageRow(event, names: names, mediaHost: mediaHost)
                            case .card(let card):
                                #if HIVE2
                                progressCardView(card, names: names, mediaHost: mediaHost, latestRequestId: cardRequestIds[card.agent])
                                #else
                                ProgressCardView(card: card) { messageRow($0, names: names, mediaHost: mediaHost) }
                                #endif
                            }
                        }
                        .id(item.id)
                        .background(activeFocus.map(item.eventIDs.contains) == true ? Color.accentColor.opacity(0.18) : Color.clear)
                        .background {
                            if AppIdentity.showsTelemetry {
                                GeometryReader { row in
                                    let bottom = row.frame(in: .named("thread-viewport")).maxY
                                    Color.clear.preference(key: MessageBottomsKey.self, value: Dictionary(
                                        item.eventIDs.map { ($0, bottom) }, uniquingKeysWith: { first, _ in first }))
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, PlatformLayout.messagesInset)
            }
            .coordinateSpace(name: "thread-viewport")
            .overlay(alignment: .bottom) {
                if showJumpToLatest {
                    Button { jumpToLatest(proxy) } label: {
                        Label("Jump to latest", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("jump-to-latest")
                }
            }
            .onPreferenceChange(MessageBottomsKey.self) { bottoms in
                let visible = bottoms.filter { $0.value >= 0 && $0.value <= viewport.size.height + 1 }.keys
                // Writing state on every scroll frame re-renders every message and stutters on iPhone.
                if !readingProgress.hasReached(all: visible) {
                    readingProgress.reach(visible)
                    saveLastRead()
                }
            }
            .onChange(of: loadNonce) { _, _ in
                let ids = read?.events.map(\.id) ?? []
                if pendingJumpToLatest {
                    // Don't consume on an empty or anchored page; wait for the
                    // real non-empty newest page.
                    guard !ids.isEmpty, activeFocus == nil, read?.anchored != true else { return }
                    pendingJumpToLatest = false
                    openedRoot = loadedRoot
                    if let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    return
                }
                if let focus = activeFocus, ids.contains(focus) { proxy.scrollTo(focus, anchor: .center) }
                // Later refreshes keep the reader where it is.
                guard openedRoot != loadedRoot, let read else { return }
                openedRoot = loadedRoot
                #if !os(tvOS) // tvOS scrolls by focus.
                // Search hits have their own position.
                guard AppIdentity.showsTelemetry, activeFocus == nil else { return }
                let own = Set(read.events.filter { $0.isFrom(read.ownerPubkey) }.map(\.id))
                // A message inside a progress card scrolls via its card.
                if let target = ThreadOpenPosition.target(eventIDs: ids, lastRead: ThreadOpenPosition.lastRead(rootId: rootId), ownIDs: own),
                   let item = items.first(where: { $0.eventIDs.contains(target) }) {
                    proxy.scrollTo(item.id, anchor: .top)
                }
                #endif
            }
            }
            }
        }
    }

    /// Only moves forward, so reopening at an older position never loses progress.
    private func saveLastRead() {
        // Messages seen before the opening scroll would otherwise count as read.
        guard openedRoot == loadedRoot, let ids = read?.events.map(\.id), let furthest = readingProgress.furthest(in: ids) else { return }
        // A search hit (focused, server-anchored, or mid-jump reload) parks the viewport
        // on an old region; do not let it move the saved place.
        guard activeFocus == nil, read?.anchored != true, !pendingJumpToLatest else { return }
        guard ThreadOpenPosition.shouldSaveLastRead(saved: ThreadOpenPosition.lastRead(rootId: rootId), furthest: furthest, on: ids) else { return }
        ThreadOpenPosition.saveLastRead(furthest, rootId: rootId)
    }

    /// The TV has no owner key by default: it shows the ask and reads its state,
    /// and the owner decides on a device with the owner's signing key. A TV
    /// posting key cannot make decisions on behalf of the owner.
    #if HIVE2
    private var canPostApproval: Bool {
        #if os(tvOS)
        return false
        #else
        return read?.ownerPubkey?.isEmpty == false
        #endif
    }

    /// A card with the approval affordances wired to this thread's posting model.
    private func progressCardView(_ card: ProgressCard, names: [String], mediaHost: String?, latestRequestId: String?) -> some View {
        ProgressCardView(card: card,
                         events: read?.events ?? [],
                         ownerPubkey: read?.ownerPubkey,
                         latestRequestId: latestRequestId,
                         ondecide: canPostApproval ? { decision, note in
                             Task { await approvals.decide(card: card, decision: decision, note: note, store: store, channelId: thread?.channelId ?? "", rootId: rootId) }
                         } : nil,
                         approving: approvals.busy,
                         approvalError: approvals.error) { messageRow($0, names: names, mediaHost: mediaHost) }
    }
    #endif

    /// Search results show the plain thread so the hit is never folded into a card.
    private var threadItems: [ThreadItem] {
        let events = read?.events ?? []
        #if HIVE2
        if activeFocus == nil { return ProgressCards.items(events, ownerPubkey: read?.ownerPubkey) }
        #endif
        return events.map(ThreadItem.message)
    }

    @ViewBuilder
    private func messageRow(_ event: ThreadEvent, names: [String], mediaHost: String?) -> some View {
        let isOwner = event.isFrom(read?.ownerPubkey)
        VStack(alignment: .leading, spacing: 6) {
        #if os(tvOS)
        Button { path.append(.message(event, rootId: rootId, names: names, isOwner: isOwner)) } label: {
            MessageRow(event: event, mentionNames: names, isOwner: isOwner, mediaHost: mediaHost, rootId: rootId, readingHint: true, previewLines: 5).equatable()
        }
        .buttonStyle(MessageButtonStyle())
        .focusEffectDisabled()
        .accessibilityIdentifier("message-\(event.id)")
        #else
        let message = MessageRow(event: event, mentionNames: names, isOwner: isOwner, mediaHost: mediaHost, rootId: rootId, bodyText: event.content.trimmingCharacters(in: .whitespacesAndNewlines)).equatable()
            #if HIVE2
            // No long-press menu: a long press selects and copies text (Paul, 27 Nov).
            message
            if let owner = quickReplyOwner(for: event) {
                if quickReplyAnswered(event, owner: owner) {
                    Text("Answered").hiveFont(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("quick-reply-answered-\(event.id)")
                } else if let failure = quickReplies.failed[event.id] {
                    Text(failure.message).hiveFont(.caption).foregroundStyle(.red)
                    Button("Retry \(failure.selection.summary)") {
                        quickReplies.schedule(failure.selection, store: store)
                    }
                    .disabled(quickReplies.pending != nil || quickReplies.sending)
                } else if let saved = savedQuickReply(event, owner: owner), let channelId = quickReplyChannel {
                    Button("Retry sending your answer") {
                        send(text: saved, summary: "your answer", for: event, owner: owner, channelId: channelId)
                    }
                    .disabled(quickReplies.pending != nil || quickReplies.sending)
                } else {
                    quickReplyButtons(event, owner: owner)
                        .buttonStyle(.bordered)
                }
            }
            #else
            message
            #endif
        #endif
        #if HIVE2
        MessageReactionsView(model: reactions, event: event)
        #endif
        }
    }

    #if HIVE2
    private var threadCanvasButton: some View {
        Button("Canvas") { showCanvas = true }.disabled(thread == nil)
    }
    #endif

    private var mentionNames: [String] {
        (read?.events.map(\.label) ?? []) + store.channels
            .filter { $0.channelType == "dm" }.map(\.channelName)
    }

    private func goNext(from thread: TriageThread) {
        path = store.next(after: thread).map { [.thread($0)] } ?? []
    }
}

private struct MessageBottomsKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

/// A single post, with a fixed author heading and a continuous scrolling body.
struct FullMessageView: View {
    @EnvironmentObject private var store: HiveStore
    let event: ThreadEvent
    let rootId: String
    let mentionNames: [String]
    let isOwner: Bool
    #if HIVE2 && os(tvOS)
    @State private var selectedImage: URL?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Text(event.label).foregroundStyle(MessageText.authorColor(event, isOwner: isOwner)).bold()
                RelativeTime(timestamp: event.createdAt).foregroundStyle(.secondary)
            }
            .hiveFont(.title)
            Text("Scroll up or down to read. Back returns to the thread.")
                .hiveFont(.caption).foregroundStyle(.secondary)
            #if os(tvOS)
            HStack(spacing: 24) {
                TVPostText(text: MessageText.content(event.content, mentionNames: mentionNames))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if HIVE2
                let images = MessageImages.relayURLs(content: event.content, metadata: event.images, mediaHost: store.mediaHost)
                if !images.isEmpty {
                    ScrollView {
                        VStack(spacing: 20) {
                            ForEach(Array(images.enumerated()), id: \.element) { index, url in
                                Button { selectedImage = url } label: {
                                    VStack {
                                        TVScreenshot(rootId: rootId, url: url).frame(height: 180)
                                        Text("Screenshot \(index + 1) · Select to enlarge").hiveFont(.caption)
                                    }
                                }.accessibilityIdentifier("open-screenshot-\(index)")
                            }
                        }
                    }.frame(width: 320)
                }
                #endif
            }
            #else
            ScrollView {
                MessageBlocks(text: event.content, mentionNames: mentionNames)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            #endif
        }
        .padding(PlatformLayout.padding)
        #if HIVE2 && os(iOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { AgentReplyPlayer.shared.read(event) } label: { Label("Read aloud", systemImage: "speaker.wave.2") }
                    .accessibilityIdentifier("message-read-aloud")
            }
        }
        #endif
        #if HIVE2 && os(tvOS)
        .fullScreenCover(isPresented: Binding(get: { selectedImage != nil }, set: { if !$0 { selectedImage = nil } })) {
            if let selectedImage {
                TVScreenshotViewer(rootId: rootId, url: selectedImage)
                    .onExitCommand { self.selectedImage = nil }
            }
        }
        #endif
    }
}

/// Paul (2026-10-15): an agent's replies to one ask in a single card. The
/// newest reply sits on top under the state from its "Status:" line; earlier
/// replies open on tap.
private struct ProgressCardView<Row: View>: View {
    let card: ProgressCard
    /// Thread order, oldest first; used to read the approval decision back.
    var events: [ThreadEvent] = []
    var ownerPubkey: String? = nil
    /// The newest request event ID from this card's agent, when it has one.
    var latestRequestId: String? = nil
    /// This device posts Paul's signed reply (iOS/Mac always; TV only with a TV posting key).
    var ondecide: ((ApprovalDecision, String?) -> Void)? = nil
    /// Live state of this thread's approval posting, for the inline error.
    var approving = false
    var approvalError: String? = nil
    @ViewBuilder let row: (ThreadEvent) -> Row
    @State private var showEarlier = false
    @State private var showNote = false
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(card.state.label)
                    .hiveFont(.caption).bold()
                    .foregroundStyle(tone.text)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(tone.fill))
                    .accessibilityIdentifier("progress-state-\(card.id)")
                if !card.earlier.isEmpty {
                    earlierButton
                }
                Spacer(minLength: 0)
            }
            row(card.latest)
            #if HIVE2
            if let asked = ApprovalCards.action(card.latest.content) {
                approvalSection(asked)
            }
            #endif
            if showEarlier {
                ForEach(card.earlier.reversed()) { row($0).opacity(0.85) }
            }
        }
        .padding(8)
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(tone.fill.opacity(0.7), lineWidth: 2) }
    }

    #if HIVE2
    @ViewBuilder
    private func approvalSection(_ asked: String) -> some View {
        let decision = ApprovalCards.decision(events, card: card, ownerPubkey: ownerPubkey)
        let superseded = latestRequestId != nil && latestRequestId != card.latest.id
        // Routines from chat (2026-11-23): a proposal's Approve creates the routine.
        let proposal = RoutineProposal.parse(card.latest.content)
        let problem = proposal?.problem(author: card.latest.pubkey, ownerPubkey: ownerPubkey)
        // "Routine created" needs the receipt a confirmed write adds to the reply;
        // a plain Approved (older client) leaves the card asking.
        let created = proposal != nil && RoutineProposal.hasReceipt(events.map { ($0.pubkey, $0.replyTo, $0.content) },
                                                                    requestId: card.latest.id, ownerPubkey: ownerPubkey)
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(tone.fill.opacity(0.7))
            if created {
                Text("Routine created").hiveFont(.caption).bold().foregroundStyle(.green)
                    .accessibilityIdentifier("approval-approved-\(card.id)")
            } else if decision == .approved && proposal == nil {
                Text("Approved").hiveFont(.caption).bold().foregroundStyle(.green)
                    .accessibilityIdentifier("approval-approved-\(card.id)")
            } else if decision == .denied {
                Text("Denied").hiveFont(.caption).bold().foregroundStyle(.red)
                    .accessibilityIdentifier("approval-denied-\(card.id)")
            } else if superseded {
                Text("Superseded by a newer request.").hiveFont(.caption).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(proposal == nil ? "Approval" : "Routine").hiveFont(.caption).bold().foregroundStyle(tone.text)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(tone.fill))
                    if let proposal {
                        Text(proposal.summary(agentName: card.agent)).hiveFont(.callout).bold()
                            .accessibilityIdentifier("routine-proposal-\(card.id)")
                    } else {
                        Text(asked).hiveFont(.callout).bold()
                            .accessibilityIdentifier("approval-action-\(card.id)")
                    }
                }
                if let problem {
                    Text("Hive won't create this routine: \(problem)").hiveFont(.caption).foregroundStyle(.red)
                        .accessibilityIdentifier("routine-problem-\(card.id)")
                } else if decision == .approved {
                    Text("Approved, but no routine was made yet.").hiveFont(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("routine-not-made-\(card.id)")
                }
                // The TV has no owner key by default: without a posting identity the card
                // shows the ask and reads its state, and Paul decides on another device.
                if ondecide != nil {
                    if showNote {
                        HStack(spacing: 8) {
                            TextField("Why? (optional)", text: $note).hiveFont(.callout)
                                #if !os(tvOS)
                                .textFieldStyle(.roundedBorder)
                                #endif
                                .accessibilityIdentifier("deny-note-\(card.id)")
                            Button("Send") { ondecide?(.denied, note) }
                                .disabled(approving)
                                .accessibilityIdentifier("deny-send-\(card.id)")
                            Button("Cancel") { showNote = false; note = "" }
                        }
                    } else {
                        HStack(spacing: 8) {
                            if problem == nil {
                                Button(proposal == nil ? "Approve" : "Create routine") { ondecide?(.approved, nil) }
                                    .disabled(approving)
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("approve-\(card.id)")
                            }
                            Button("Deny") { showNote = true }
                                .disabled(approving)
                                .accessibilityIdentifier("deny-\(card.id)")
                        }
                    }
                }
            }
            if let error = approvalError {
                Text(error).hiveFont(.caption).foregroundStyle(.red)
            }
        }
    }

    #endif

    private var earlierButton: some View {
        let count = card.earlier.count
        let button = Button(showEarlier ? "Hide earlier" : "\(count) earlier \(count == 1 ? "update" : "updates")") { showEarlier.toggle() }
            .hiveFont(.caption)
            .accessibilityIdentifier("progress-earlier-\(card.id)")
        #if os(tvOS)
        return button
        #else
        return button.buttonStyle(.borderless)
        #endif
    }

    private var tone: Tone {
        switch card.state {
        case .question, .review: return .fresh
        case .done: return .done
        case .inProgress: return .inFlight
        }
    }
}

struct MessageButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// Equatable so the store's quota and working updates (every few seconds)
/// don't redraw every post in the thread while Paul scrolls.
private struct MessageRow: View, Equatable {
    let event: ThreadEvent
    let mentionNames: [String]
    var isOwner = false
    var mediaHost: String? = nil
    var rootId: String = ""
    var bodyText: String? = nil
    var readingHint = false
    var previewLines: Int? = nil
    @Environment(\.isFocused) private var focused
    @State private var textIsTruncated = false

    static func == (a: MessageRow, b: MessageRow) -> Bool {
        a.event == b.event && a.mentionNames == b.mentionNames && a.isOwner == b.isOwner && a.mediaHost == b.mediaHost && a.rootId == b.rootId &&
            a.bodyText == b.bodyText && a.readingHint == b.readingHint && a.previewLines == b.previewLines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(event.label).bold().foregroundStyle(MessageText.authorColor(event, isOwner: isOwner))
                RelativeTime(timestamp: event.createdAt).foregroundStyle(.secondary)
                #if HIVE2 && (os(iOS) || os(macOS))
                // Selection can't run across paragraphs drawn as separate views (lists, tables),
                // so a full post gets one tap to copy all of it.
                if previewLines == nil {
                    Spacer(minLength: 0)
                    CopyMessageButton(text: bodyText ?? event.content, id: event.id)
                }
                #endif
            }
            .hiveFont(.callout)
            Group {
                if previewLines == nil, MarkdownBlocks.hasBlocks(bodyText ?? event.content) {
                    MessageBlocks(text: bodyText ?? event.content, mentionNames: mentionNames)
                } else {
                    MessageBody(text: MessageText.content(bodyText ?? event.content, mentionNames: mentionNames))
                }
            }
                .accessibilityIdentifier("message-body-\(event.id)")
                .hiveFont(.body).foregroundStyle(.primary)
                .lineLimit(previewLines)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    if readingHint, previewLines != nil {
                        GeometryReader { visible in
                            Text(MessageText.content(bodyText ?? event.content, mentionNames: mentionNames))
                                .hiveFont(.body).lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .background {
                                    GeometryReader { full in
                                        Color.clear.preference(key: PostTruncatedKey.self, value: full.size.height > visible.size.height + 1)
                                    }
                                }
                                .hidden().accessibilityHidden(true)
                        }
                    }
                }
                .onPreferenceChange(PostTruncatedKey.self) { textIsTruncated = $0 }
            #if HIVE2
            ForEach(MessageImages.relayURLs(content: event.content, metadata: event.images, mediaHost: mediaHost), id: \.self) { url in
                #if os(tvOS)
                TVScreenshot(rootId: rootId, url: url).frame(height: 160)
                #else
                MessageImageThumbnail(rootId: rootId, url: url)
                #endif
            }
            #if !os(tvOS)
            let driveVideos = DriveVideos.urls(content: event.content)
            if !driveVideos.isEmpty { DriveVideoList(rootId: rootId, urls: driveVideos) }
            #endif
            #endif
            if readingHint && textIsTruncated {
                Text("Select to read full post").hiveFont(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(PlatformLayout.messagePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(MessageText.bubbleFill(event, isOwner: isOwner)))
        .overlay(alignment: .leading) {
            if event.mentionsOwner { Rectangle().fill(Tone.fresh.fill).frame(width: 6) }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(focused ? Color.cyan : MessageText.bubbleBorder(event, isOwner: isOwner), lineWidth: focused ? 4 : 1)
        }
    }

}

private struct PostTruncatedKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Keep message bodies neutral while making names and mentions easy to scan.
enum MessageText {
    private static let ownerColor = Color(light: Color(red: 0.62, green: 0.42, blue: 0), dark: .yellow)
    private static let mentionColor = Color(light: Color(red: 0, green: 0.45, blue: 0.55), dark: .cyan)

    private static func agentPubkey(_ event: ThreadEvent, isOwner: Bool) -> String? {
        guard !isOwner, let pubkey = event.pubkey, !pubkey.isEmpty else { return nil }
        return pubkey
    }

    /// `lightLightness` is used on a light page, where the dark-mode lightness is too pale to read.
    private static func agentColor(_ pubkey: String, saturation: Double, lightness: Double, lightLightness: Double? = nil, opacity: Double = 1) -> Color {
        let hue = AgentColour.hue(pubkey)
        func color(_ lightness: Double) -> Color {
            let rgb = AgentColour.rgb(hue: hue, saturation: saturation, lightness: lightness)
            return Color(red: rgb.0, green: rgb.1, blue: rgb.2).opacity(opacity)
        }
        return Color(light: color(lightLightness ?? lightness), dark: color(lightness))
    }

    static func authorColor(_ event: ThreadEvent, isOwner: Bool) -> Color {
        agentPubkey(event, isOwner: isOwner).map { agentColor($0, saturation: 0.75, lightness: 0.62, lightLightness: 0.36) } ?? (isOwner ? ownerColor : mentionColor)
    }

    static func bubbleFill(_ event: ThreadEvent, isOwner: Bool) -> Color {
        agentPubkey(event, isOwner: isOwner).map { agentColor($0, saturation: 0.70, lightness: 0.45, opacity: 0.14) } ?? Color.primary.opacity(0.06)
    }

    static func bubbleBorder(_ event: ThreadEvent, isOwner: Bool) -> Color {
        agentPubkey(event, isOwner: isOwner).map { agentColor($0, saturation: 0.75, lightness: 0.62, lightLightness: 0.45, opacity: 0.5) } ?? Color.clear
    }

    private final class Rendered { let text: AttributedString; init(_ text: AttributedString) { self.text = text } }
    private static let cache: NSCache<NSString, Rendered> = { let cache = NSCache<NSString, Rendered>(); cache.countLimit = 500; return cache }()

    /// Markdown parsing and mention matching are cached: thread views redraw while scrolling and polling.
    static func content(_ text: String, mentionNames: [String]) -> AttributedString {
        let key = (mentionNames.joined(separator: "\u{1F}") + "\u{1E}" + text) as NSString
        if let hit = cache.object(forKey: key) { return hit.text }
        let result = render(text, mentionNames: mentionNames)
        cache.setObject(Rendered(result), forKey: key)
        return result
    }

    private static func render(_ text: String, mentionNames: [String]) -> AttributedString {
        let clipped = text
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var result = (try? AttributedString(markdown: clipped, options: options)) ?? AttributedString(clipped)
        let plain = String(result.characters)
        let names = Set(mentionNames.filter { !$0.isEmpty }).sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
        let alternatives = (names + [#"[\p{L}\p{N}_-]+"#]).joined(separator: "|")
        let pattern = #"(?<![\p{L}\p{N}_])@(?:"# + alternatives + #")(?![\p{L}\p{N}_-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        for match in regex.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let range = Range(match.range, in: plain),
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].foregroundColor = mentionColor
        }
        return result
    }
}

#if !os(tvOS)
/// "Set time…" snooze: pick any future date and time (Paul, 2026-10-17).
struct SnoozeTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (Date) -> Void
    @State private var date = SnoozeTimeSheet.suggestion()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Snooze until").hiveFont(.title2).bold()
            DatePicker("Snooze until", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.graphical)
                .labelsHidden()
                .accessibilityIdentifier("snooze-time-picker")
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Snooze") { onPick(max(date, Date().addingTimeInterval(60))) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("snooze-time-confirm")
            }
        }
        .padding()
        #if os(macOS)
        .frame(minWidth: 320)
        #endif
    }

    /// Three hours ahead, on the hour.
    static func suggestion(now: Date = Date()) -> Date {
        let later = now.addingTimeInterval(3 * 3600)
        let calendar = Calendar.current
        return calendar.dateInterval(of: .hour, for: later)?.start ?? later
    }
}
#endif

/// Fallback action bar when a thread opened from Search is settled and no longer
/// in the triage payload (older than 7 days, or compact TV payload).
private struct SettledThreadPanel: View {
    @EnvironmentObject private var store: HiveStore
    let rootId: String
    var compact = false

    private var readOnlyText: some View {
        Text(store.scope == "view" ? "This device is view-only." : "Connect Hive to Buzz in Settings to settle and snooze. Xcode pairing only allows app installation.")
            .hiveFont(.caption).foregroundStyle(.secondary)
    }

    private var wakeButton: some View {
        Button("Wake") {
            Task { await store.perform("Woken") { try await $0.wake(rootId: rootId) } }
        }
        .accessibilityIdentifier("wake-thread")
    }

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: 8) {
                Text("This thread is settled.").hiveFont(.caption).foregroundStyle(.secondary)
                if let notice = store.notice { Text(notice).hiveFont(.caption).foregroundStyle(.secondary) }
                if store.canTriage {
                    HStack(spacing: 10) {
                        wakeButton
                        Spacer(minLength: 0)
                    }
                    .buttonStyle(.bordered)
                    .lineLimit(1)
                } else {
                    readOnlyText
                }
            }
            .padding(.horizontal, PlatformLayout.padding)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Settled").hiveFont(.title2).bold()
                    Text("This thread is no longer in the hive.").foregroundStyle(.secondary)
                    if store.canTriage { wakeButton } else { readOnlyText }
                    if let notice = store.notice { Text(notice).hiveFont(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct ActionPanel: View {
    @EnvironmentObject private var store: HiveStore
    let thread: TriageThread
    @Binding var showSnooze: Bool
    @Binding var showSetTime: Bool
    @Binding var path: [RootView.Route]
    var compact = false
    var canSettle = true
    var newerBelow: Int? = nil
    var settleThrough: ThreadEvent? = nil

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: 8) {
                // The status line lives in the thread header on compact layouts.
                proposalText
                if let notice = store.notice { Text(notice).hiveFont(.caption).foregroundStyle(.secondary) }
                if !store.canTriage { readOnlyText }
                HStack(spacing: 10) {
                    triageButtons
                    Spacer(minLength: 0)
                    nextButton
                }
                .buttonStyle(.bordered)
                .lineLimit(1)
                #if HIVE2
                ThreadReplyControls(thread: thread, compact: true)
                #endif
            }
            .padding(.horizontal, PlatformLayout.padding)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial)
        } else {
            // Paul (2026-11-07): many reply tiles made this column taller than
            // the TV screen, which pushed the reader's last message off the
            // bottom. The column scrolls on its own instead.
            ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Paul (2026-10-16): keep the thread subject in view here so
                // the reader keeps its full height.
                VStack(alignment: .leading, spacing: 6) {
                    Text(thread.displayTitle).hiveFont(.title2).bold()
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("thread-subject")
                    Text(thread.channelTitle).hiveFont(.headline).foregroundStyle(.secondary)
                }
                Text(thread.statusSummary).foregroundStyle(.secondary)
                proposalText
                if store.canTriage { triageButtons } else { readOnlyText }
                nextButton
                #if HIVE2
                ThreadReplyControls(thread: thread)
                #endif
                if let notice = store.notice { Text(notice).hiveFont(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            }
            #if os(tvOS)
            // Room for the focused tile to grow without clipping.
            .scrollClipDisabled()
            #endif
        }
    }

    @ViewBuilder private var proposalText: some View {
        if let proposal = thread.proposal, !proposal.stale {
            Text("Fizz suggests \(proposal.verdict): \(proposal.reason)")
                .hiveFont(.caption).foregroundStyle(.secondary)
                .lineLimit(compact ? 2 : nil)
            #if HIVE2 && (os(iOS) || os(macOS))
            if proposal.verdict == "settle", proposal.blocked == true {
                Text("Not offered: an agent is still waiting on your answer.")
                    .hiveFont(.caption2).foregroundStyle(.secondary)
            } else if proposal.offersSettle, thread.status != .settled {
                SuggestedSettlementButton(thread: thread, proposal: proposal, canSettle: canSettle)
            }
            #else
            Text(AppIdentity.showsTelemetry ? "Accept it in Hive 2 on your phone or iPad." : "Accept it on your phone or desktop.")
                .hiveFont(.caption2).foregroundStyle(.secondary)
            #endif
        }
    }

    private var readOnlyText: some View {
        Text(store.scope == "view" ? "This device is view-only." : "Connect Hive to Buzz in Settings to settle and snooze. Xcode pairing only allows app installation.")
            .hiveFont(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var triageButtons: some View {
        if store.canTriage {
            if thread.status != .settled {
                Button {
                    guard canSettle else { return }
                    Task {
                        guard await store.perform("Settled", undoRoot: thread.rootId, { try await $0.settle(thread, through: settleThrough) }) else { return }
                        path = store.next(after: thread).map { [.thread($0)] } ?? []
                    }
                } label: {
                    VStack(spacing: 3) {
                        Text("Settle")
                        if !canSettle {
                            Text(newerBelow.map { "\($0) newer below" } ?? "Loading messages…")
                                .hiveFont(.caption2)
                        }
                    }
                }
                .disabled(!canSettle)
                .accessibilityIdentifier("settle-thread")
            }
            if thread.status == .snoozed || thread.status == .settled {
                Button("Wake") { Task { await store.perform("Woken") { try await $0.wake(thread) } } }
                    .accessibilityIdentifier("wake-thread")
            } else {
                #if os(macOS)
                // A menu on the Mac: the confirmation dialog did not snooze
                // there, and Esc closes a menu (Paul, 2026-10-12).
                Menu("Snooze…") {
                    ForEach(SnoozePreset.allCases) { preset in
                        Button(preset.label) {
                            Task {
                                guard await store.perform("Snoozed", undoRoot: thread.rootId, { try await $0.snooze(thread, preset: preset) }) else { return }
                                path = store.next(after: thread).map { [.thread($0)] } ?? []
                            }
                        }
                    }
                    Button("Set time…") { showSetTime = true }
                }
                .fixedSize()
                .accessibilityIdentifier("snooze-thread")
                #else
                Button("Snooze…") { showSnooze = true }
                #endif
            }

        }
    }

    private var nextButton: some View {
        Button("Next") {
            path = store.next(after: thread).map { [.thread($0)] } ?? []
        }
    }
}

extension TriageThread {
    var statusSummary: String {
        var parts: [String] = []
        switch status {
        case .needsYou: parts.append("Needs you")
        case .inFlight: parts.append("In flight")
        case .snoozed: parts.append("Snoozed")
        case .settled: parts.append("Settled")
        }
        if isAsk, let kind = reportKind { parts.append(kind) }
        if waiting?.overdue == true { parts.append("waiting too long") }
        parts.append("\(count) messages")
        return parts.joined(separator: " · ")
    }
}

#if os(iOS)
/// Thread title over the project and status, in the inline navigation bar's own height.
private struct ThreadHeader: View {
    let thread: TriageThread
    let tone: Tone

    var body: some View {
        VStack(spacing: 1) {
            Text(thread.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
            HStack(spacing: 5) {
                Circle().fill(tone.fill).frame(width: 7, height: 7)
                Text("\(thread.channelTitle) · \(thread.statusSummary)").lineLimit(1)
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 280)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("thread-header")
    }
}
#endif

enum PlatformLayout {
    #if os(tvOS)
    static let padding: CGFloat = 60
    static let gridPadding: CGFloat = 40
    static let gridVerticalPadding: CGFloat = 40
    static let hexSpacing: CGFloat = 12
    static let hexLabelInset: CGFloat = 28
    static let cellWidth: CGFloat = 250
    static let columns = 6
    static let readerWidth: CGFloat = 620
    static let messageSpacing: CGFloat = 24
    static let messagesInset: CGFloat = 40
    static let messagePadding: CGFloat = 20
    static let actionsWidth: CGFloat = 520
    static let quotaBarWidth: CGFloat = 160
    static let headerSpacing: CGFloat = 30
    static let quotaChipPadding: CGFloat = 10
    static let quotaBarHeight: CGFloat = 14
    static let quotaMarkerWidth: CGFloat = 5
    #else
    static let padding: CGFloat = 16
    static let gridPadding: CGFloat = 0
    static let gridVerticalPadding: CGFloat = 8
    static let hexSpacing: CGFloat = 8
    static let hexLabelInset: CGFloat = 14
    static let cellWidth: CGFloat = 180
    static let columns = 3
    static let readerWidth: CGFloat = 380
    static let messageSpacing: CGFloat = 12
    static let messagesInset: CGFloat = 12
    static let messagePadding: CGFloat = 14
    static let actionsWidth: CGFloat = 260
    static let quotaBarWidth: CGFloat = 48
    static let headerSpacing: CGFloat = 16
    // Two quota chips fit side by side on an iPhone.
    static let quotaChipPadding: CGFloat = 6
    static let quotaBarHeight: CGFloat = 6
    static let quotaMarkerWidth: CGFloat = 3
    #endif
}

/// Pick the column count closest to full-size cells (at least two), then
/// shrink cells so the interlocking grid fits without running off the edge.
struct HiveGridMetrics {
    var columns = PlatformLayout.columns
    var cellWidth = PlatformLayout.cellWidth

    init() {}

    init(width: CGFloat) {
        let spacing = PlatformLayout.hexSpacing
        let available = width - 2 * PlatformLayout.padding - 2 * PlatformLayout.gridPadding
        #if HIVE2
        let fit = 1 + (available - PlatformLayout.cellWidth) / (PlatformLayout.cellWidth * 0.75 + spacing)
        columns = max(2, Int(fit.rounded()))
        let gaps = CGFloat(columns - 1)
        cellWidth = min(PlatformLayout.cellWidth, max(1, (available - gaps * spacing) / (1 + gaps * 0.75)))
        #else
        let fit = (available + spacing / 2 - PlatformLayout.cellWidth / 2) / (PlatformLayout.cellWidth + spacing)
        columns = max(2, Int(fit.rounded()))
        let n = CGFloat(columns)
        cellWidth = min(PlatformLayout.cellWidth, (available - (n - 0.5) * spacing) / (n + 0.5))
        #endif
    }
}

private struct HiveGridKey: EnvironmentKey {
    static let defaultValue = HiveGridMetrics()
}

extension EnvironmentValues {
    var hiveGrid: HiveGridMetrics {
        get { self[HiveGridKey.self] }
        set { self[HiveGridKey.self] = newValue }
    }
}
