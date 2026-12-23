import SwiftUI
#if os(iOS)
import GameController
#endif

/// Home's projects: whole columns side by side, or on a phone one project at a time, with the
/// project names as tabs beside All projects and Desktop (2026-12-16, replacing the hexagons;
/// tabs on every screen but the TV since 2026-12-18). Threads open straight from here.
struct ProjectCarouselView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.hiveTextScale) private var textScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var path: [RootView.Route]
    /// The project in front, so it is still there after a thread or All projects.
    @Binding var lead: String?
    /// A sheet is open over home.
    var covered = false
    /// The card the arrow keys are on.
    @State private var cursor: String?
    /// Where everything is while home is in front.
    @State private var order = HeldOrder()
    /// Home has been in front long enough for the first reload to arrive.
    @State private var steady = false
    @Environment(\.scenePhase) private var scenePhase
    #if !os(tvOS)
    /// That card is within its column's visible part.
    @State private var cursorSeen = false
    @FocusState private var keys: Bool
    /// Goes up when a hardware keyboard connects.
    @State private var keyboards = 0
    #endif

    var body: some View {
        GeometryReader { geometry in
            content(width: geometry.size.width)
        }
    }

    /// The app is in use with nothing over it. A Mac window behind another app sorts itself live.
    private var inUse: Bool {
        #if os(tvOS)
        // A TV on the wall shows the newest first, and the remote's focus moves with its card.
        return false
        #else
        return scenePhase == .active && !covered && store.payload != nil && store.cachedInboxAt == nil
        #endif
    }

    private var holding: Bool { inUse && steady && path.isEmpty }

    private var home: HomeProjects {
        let live = store.homeProjects
        return HomeProjects(open: order.place(live.open, in: "projects", holding: holding), closed: live.closed, quiet: live.quiet)
    }

    private func threads(in channel: TriageChannel) -> [TriageThread] {
        order.threads(in: channel, of: store, holding: holding)
    }

    private func content(width: CGFloat) -> some View {
        let home = self.home
        let ids = home.open.map(\.id)
        let gap = CardLayout.columnGap
        let fit = ProjectCarousel.columnsThatFit(width: width, minimum: CardLayout.columnWidth(textScale: textScale, typeSize: typeSize), gap: gap)
        let single = fit == 1
        #if os(tvOS)
        // The remote moves through a toolbar and one heading per column.
        let tabbed = single
        #else
        let tabbed = true
        #endif
        let columns = max(1, min(fit, ids.count))
        let columnWidth = max(1, (width - CGFloat(columns - 1) * gap) / CGFloat(columns))
        let first = max(0, min(ids.count - columns, lead.flatMap(ids.firstIndex) ?? 0))
        return VStack(alignment: .leading, spacing: CardLayout.gap) {
            if tabbed { tabs(home, first: first, columns: columns) } else { toolbar(home, first: first, columns: columns) }
            if home.open.isEmpty {
                if store.payload != nil {
                    Text(store.channels.isEmpty ? "No projects yet. Create one with New Thread." : "Nothing open. Every thread is settled or snoozed.")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            } else {
                lane(home.open, columnWidth: columnWidth, single: single, tabbed: tabbed)
            }
        }
        .onChange(of: path.isEmpty) { _, _ in order.clear() }
        #if !os(tvOS)
        // What decides where each card is. On a TV the remote's focus moves with its card.
        .onChange(of: home.open.map { threads(in: $0).map(\.rootId) }) { before, after in
            order.changedSlots(from: before, to: after)
        }
        .onChange(of: home.open.map { [$0.id] + threads(in: $0).map(\.displayTitle) }) { order.moved() }
        #endif
        .task(id: inUse) {
            steady = false
            guard inUse else { return }
            // Back from another app or a sheet: let the reload put the newest first before holding.
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { steady = true }
        }
        .onChange(of: ids, initial: true) { old, new in
            lead = ProjectCarousel.lead(before: old, after: new, lead: lead, followStart: !single)
            #if !os(tvOS)
            keepCursorShowing(home.open, columns: columns)
            #endif
        }
        #if !os(tvOS)
        .onChange(of: columns) { _, columns in keepCursorShowing(home.open, columns: columns) }
        .onPreferenceChange(SelectedCardSeen.self) { cursorSeen = $0 }
        // Scrolled out of sight, a card is no longer selected. The pause lets a move of our own finish.
        .task(id: [cursor, "\(cursorShows(home.open, first: first, columns: columns))"]) {
            guard cursor != nil, !cursorShows(home.open, first: first, columns: columns) else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { cursor = nil }
        }
        // Its own focus target: around scroll views, iPadOS never gives the container focus.
        .background { Color.clear.focusable().focusEffectDisabled().focused($keys).accessibilityHidden(true) }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in keyboards += 1 }
        #endif
        .task(id: [covered ? 1 : 0, keyboards]) {
            // A new window takes no focus yet, and an iPad takes none until the first key press.
            // Stop while a sheet is open: its text box has the keyboard.
            while !covered && !Task.isCancelled && !keys {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
                keys = true
                try? await Task.sleep(for: .milliseconds(300))
                #if os(iOS)
                if GCKeyboard.coalesced == nil { return }
                #endif
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
            press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
                ? key(press.key, projects: home.open, first: first, columns: columns) : .ignored
        }
        #endif
    }

    // MARK: - Columns

    private func lane(_ projects: [TriageChannel], columnWidth: CGFloat, single: Bool, tabbed: Bool) -> some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: CardLayout.columnGap) {
                    ForEach(projects) { channel in
                        ProjectColumn(channel: channel, single: single, tabbed: tabbed, cursor: cursor, order: order, holding: holding, path: $path)
                            .frame(width: columnWidth)
                            .id(channel.id)
                    }
                }
                .scrollTargetLayout()
            }
            // Never, not hidden: a Mac with a mouse shows hidden scroll bars anyway.
            .scrollIndicators(.never)
            #if os(tvOS)
            .scrollClipDisabled()
            #else
            .scrollTargetBehavior(.viewAligned(limitBehavior: single ? .always : .automatic))
            #endif
            .scrollPosition(id: Binding(get: { lead }, set: { if let id = $0 { lead = id } }), anchor: .leading)
            .accessibilityIdentifier("project-carousel")
            #if !os(tvOS)
            // A line that appears in the header moves every card.
            .background {
                GeometryReader { lane in
                    Color.clear.onChange(of: lane.frame(in: .global).minY) { order.moved() }
                }
            }
            #endif
            // A new order or width keeps the old offset, which is now another project's.
            .onChange(of: projects.map(\.id) + ["\(columnWidth)"]) {
                DispatchQueue.main.async { if let lead { scroller.scrollTo(lead, anchor: .leading) } }
            }
        }
    }

    private func show(_ id: String) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { lead = id }
    }

    private func page(_ direction: Int, _ projects: [TriageChannel], first: Int, columns: Int) {
        let target = ProjectCarousel.pageTarget(first: first, visible: columns, total: projects.count, direction: direction)
        if projects.indices.contains(target) { show(projects[target].id) }
    }

    // MARK: - Controls

    private func toolbar(_ home: HomeProjects, first: Int, columns: Int) -> some View {
        HStack(spacing: CardLayout.gap) {
            allProjects(titled: true)
            desktop(titled: true)
            tvs(titled: true)
            quiet(home.quiet.count, style: CarouselButtonStyle())
            Spacer(minLength: 0)
            if home.open.count > columns {
                Text(ProjectCarousel.rangeLabel(first: first, visible: columns, total: home.open.count))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("project-range")
                #if !os(tvOS)
                // The TV remote moves from card to card, across projects too.
                Button { page(-1, home.open, first: first, columns: columns) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(CarouselButtonStyle())
                    .disabled(first == 0)
                    .accessibilityLabel("Previous projects")
                Button { page(1, home.open, first: first, columns: columns) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(CarouselButtonStyle())
                    .disabled(first + columns >= home.open.count)
                    .accessibilityLabel("Next projects")
                #endif
            }
        }
        .hiveFont(.callout)
        #if os(tvOS)
        .focusSection()
        #endif
    }

    /// The phone's row on every screen but the TV: icons, then one tab per project. The tabs of
    /// the projects on screen are highlighted.
    private func tabs(_ home: HomeProjects, first: Int, columns: Int) -> some View {
        let showing = first..<first + columns
        return HStack(spacing: CardLayout.gap) {
            allProjects(titled: false)
            desktop(titled: false)
            tvs(titled: false)
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(Array(home.open.enumerated()), id: \.element.id) { index, channel in
                            Button {
                                // Move no further than needed to bring the project on screen.
                                let target = min(max(0, home.open.count - columns),
                                                 ProjectCarousel.firstShowing(selected: index, first: first, visible: columns))
                                if target != first { show(home.open[target].id) }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(channel.channelType == "dm" ? channel.title : channel.channelName).fontWeight(.semibold)
                                    ProjectCounts(channel: channel)
                                }
                            }
                            .buttonStyle(CarouselButtonStyle(fill: showing.contains(index) ? CardLayout.cardFill : nil,
                                                             ink: showing.contains(index) ? .primary : .secondary,
                                                             outlined: showing.contains(index)))
                            .accessibilityLabel(channel.title)
                            .accessibilityValue(store.accessibilitySummary(of: channel))
                            .accessibilityAddTraits(showing.contains(index) ? .isSelected : [])
                            .accessibilityIdentifier("tab-\(channel.channelId)")
                            .id(channel.id)
                        }
                        quiet(home.quiet.count, style: CarouselButtonStyle(fill: nil, ink: .secondary))
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: first) { _, index in
                    // The middle of the projects on screen.
                    let middle = min(home.open.count - 1, index + (columns - 1) / 2)
                    guard home.open.indices.contains(middle) else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { scroller.scrollTo(home.open[middle].id, anchor: .center) }
                }
            }
            #if !os(tvOS)
            if columns > 1 && home.open.count > columns { pager(home.open, first: first, columns: columns) }
            #endif
        }
        .hiveFont(.callout)
    }

    #if !os(tvOS)
    /// A mouse cannot swipe: arrows page through whole projects.
    private func pager(_ projects: [TriageChannel], first: Int, columns: Int) -> some View {
        HStack(spacing: CardLayout.gap) {
            Text(ProjectCarousel.rangeLabel(first: first, visible: columns, total: projects.count))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityIdentifier("project-range")
            Button { page(-1, projects, first: first, columns: columns) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(CarouselButtonStyle())
                .disabled(first == 0)
                .accessibilityLabel("Previous projects")
            Button { page(1, projects, first: first, columns: columns) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(CarouselButtonStyle())
                .disabled(first + columns >= projects.count)
                .accessibilityLabel("Next projects")
        }
    }
    #endif

    private func allProjects(titled: Bool) -> some View {
        Button { path.append(.projects) } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2").foregroundStyle(Tone.inFlight.ink)
                if titled { Text("All projects") }
            }
        }
        .buttonStyle(CarouselButtonStyle())
        .accessibilityLabel("All projects")
        .accessibilityIdentifier("all-projects")
    }

    @ViewBuilder private func desktop(titled: Bool) -> some View {
        #if HIVE2
        if let status = store.desktop {
            let tone: Tone? = status.state == "agent" ? .fresh : status.state == "draining" ? .backlog : nil
            Button { path.append(.desktop) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "desktopcomputer")
                    if titled { Text("Desktop · \(Desktop.holderLine(status))") }
                }
            }
            .buttonStyle(CarouselButtonStyle(fill: tone?.fill ?? CardLayout.cardFill, ink: tone?.text ?? .primary))
            .accessibilityIdentifier("desktop-tile")
            .accessibilityLabel("Desktop, \(Desktop.holderLine(status))")
        }
        #endif
    }

    @ViewBuilder private func tvs(titled: Bool) -> some View {
        #if HIVE2
        // Also before this device is allowed: that screen is where you allow it.
        if store.displayAccess != .none {
            let showing = store.displays.contains { $0.showing != nil }
            Button { path.append(.displays) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "tv").foregroundStyle(showing ? Tone.inFlight.ink : .primary)
                    if titled { Text("TVs") }
                }
            }
            .buttonStyle(CarouselButtonStyle())
            .accessibilityIdentifier("displays-tile")
            .accessibilityLabel("TVs, \(Displays.summary(store.displays, access: store.displayAccess))")
        }
        #endif
    }

    @ViewBuilder private func quiet(_ count: Int, style: CarouselButtonStyle) -> some View {
        if count > 0 {
            Button { path.append(.quiet) } label: {
                HStack(spacing: 6) { Text("Quiet"); Text("\(count)").foregroundStyle(.secondary) }
            }
            .buttonStyle(style)
            .accessibilityIdentifier("quiet-projects")
            .accessibilityLabel("\(count) quiet projects")
        }
    }

    // MARK: - Keyboard

    #if !os(tvOS)
    private func cursorColumn(_ projects: [TriageChannel]) -> Int? {
        guard let cursor else { return nil }
        return projects.firstIndex { threads(in: $0).contains { $0.rootId == cursor } }
    }

    private func cursorShows(_ projects: [TriageChannel], first: Int, columns: Int) -> Bool {
        guard cursorSeen, let column = cursorColumn(projects) else { return false }
        return (first..<first + columns).contains(column)
    }

    /// New activity moves projects around, and a resize changes how many fit: stay where the selected card is.
    private func keepCursorShowing(_ projects: [TriageChannel], columns: Int) {
        guard let column = cursorColumn(projects) else { return }
        let first = max(0, min(projects.count - columns, lead.flatMap { id in projects.firstIndex { $0.id == id } } ?? 0))
        let target = ProjectCarousel.firstShowing(selected: column, first: first, visible: columns)
        if target != first { lead = projects[target].id }
    }

    /// ←/→ browse projects, ↑/↓ pick a thread, Return opens it.
    private func key(_ key: KeyEquivalent, projects: [TriageChannel], first: Int, columns: Int) -> KeyPress.Result {
        guard !projects.isEmpty else { return .ignored }
        let threads = projects.map { threads(in: $0) }
        var place: (column: Int, row: Int)?
        for (column, list) in threads.enumerated() where (first..<first + columns).contains(column) {
            if let row = list.firstIndex(where: { $0.rootId == cursor }) { place = (column, row) }
        }
        switch key {
        case .return:
            // Never open a thread that is not on screen.
            guard let place, cursorSeen else { return .ignored }
            ThreadTrace.shared.record(.keyboard, threads[place.column][place.row].rootId)
            path.append(.thread(threads[place.column][place.row]))
        case .leftArrow, .rightArrow:
            let direction = key == .leftArrow ? -1 : 1
            guard let place, let column = ProjectCarousel.nextWithThreads(threads.map(\.count), from: place.column, direction: direction) else {
                // Only working projects without threads lie that way: show them, with nothing selected.
                if ProjectCarousel.pageTarget(first: first, visible: columns, total: projects.count, direction: direction) != first {
                    cursor = nil
                    page(direction, projects, first: first, columns: columns)
                }
                break
            }
            cursor = threads[column][min(place.row, threads[column].count - 1)].rootId
            let target = ProjectCarousel.firstShowing(selected: column, first: first, visible: columns)
            if target != first { show(projects[target].id) }
        case .downArrow:
            guard let column = place?.column ?? ProjectCarousel.nextWithThreads(threads.map(\.count), from: first - 1, direction: 1) else { break }
            let row = place.map { $0.row + 1 } ?? 0
            if place == nil, column >= first + columns { show(projects[column - columns + 1].id) }
            if threads[column].indices.contains(row) { cursor = threads[column][row].rootId }
        case .upArrow:
            guard let place else { break }
            cursor = place.row > 0 ? threads[place.column][place.row - 1].rootId : nil
        default: return .ignored
        }
        return .handled
    }
    #endif
}

/// One project: its name and counts, then its threads in their own scroll.
private struct ProjectColumn: View {
    @EnvironmentObject private var store: HiveStore
    let channel: TriageChannel
    let single: Bool
    /// The project's name is on its tab, so the heading only links to its tools.
    let tabbed: Bool
    let cursor: String?
    let order: HeldOrder
    let holding: Bool
    @Binding var path: [RootView.Route]
    #if !os(tvOS)
    /// The thread at the top once scrolled; nil stays at the newest as threads arrive.
    @State private var top: String?
    #endif

    /// Nothing opens right after the cards moved: the finger was aimed at what was there before.
    private func open(_ route: RootView.Route) {
        let now = Date()
        let allowed = order.takesTaps(at: now)
        if case .thread(let thread) = route {
            ThreadTrace.shared.record(allowed ? .card : .ignored, thread.rootId, movementMS: order.movementMS(at: now),
                                      previousSlot: order.previousSlot(of: thread.rootId, at: now))
        } else if !allowed {
            ThreadTrace.shared.record(.ignored, movementMS: order.movementMS(at: now))
        }
        if allowed { path.append(route) }
    }

    var body: some View {
        // Read here, not passed in: threads compare by id, so SwiftUI would not see a new reply in one that stays put.
        let threads = order.threads(in: channel, of: store, holding: holding)
        let live = Set(store.threads(in: channel.channelId).map(\.rootId))
        VStack(alignment: .leading, spacing: 0) {
            header(threads.filter { live.contains($0.rootId) }.count)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: CardLayout.gap) {
                        ForEach(threads) { thread in
                            ThreadCard(thread: thread, selected: thread.rootId == cursor, closed: !live.contains(thread.rootId)) { open(.thread(thread)) }
                        }
                        if threads.isEmpty {
                            Text(store.isWorking(channelId: channel.channelId) ? "An agent is working. Nothing open yet." : "Nothing open now.").hiveFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                    #if !os(tvOS)
                    .scrollTargetLayout()
                    #endif
                    .padding(.horizontal, single ? 3 : CardLayout.gap)
                    .padding(.vertical, CardLayout.gap)
                }
                .scrollIndicators(.never)
                #if !os(tvOS)
                .scrollPosition(id: Binding(get: { top }, set: { top = $0 == threads.first?.rootId ? nil : $0 }), anchor: .top)
                #endif
                .onChange(of: cursor) { _, id in
                    if let id, threads.contains(where: { $0.rootId == id }) { scroller.scrollTo(id) }
                }
                #if !os(tvOS)
                // New threads push the others down: keep the selected one in sight.
                .onChange(of: threads.map(\.rootId)) { _, ids in
                    guard let cursor, ids.contains(cursor) else { return }
                    DispatchQueue.main.async { scroller.scrollTo(cursor) }
                }
                .overlayPreferenceValue(SelectedCard.self) { card in
                    GeometryReader { viewport in
                        Color.clear.preference(key: SelectedCardSeen.self, value: card.map { CGRect(origin: .zero, size: viewport.size).intersects(viewport[$0]) } ?? false)
                    }
                    .allowsHitTesting(false)
                }
                #endif
            }
        }
        .background {
            if !single {
                RoundedRectangle(cornerRadius: CardLayout.corner + 4).fill(CardLayout.columnFill)
                    .strokeBorder(CardLayout.border, lineWidth: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: single ? 0 : CardLayout.corner + 4))
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func header(_ count: Int) -> some View {
        Button { open(.channel(channel)) } label: {
            HStack(spacing: 8) {
                if tabbed {
                    Text("\(count) open \(count == 1 ? "thread" : "threads") · Project tools").foregroundStyle(Tone.inFlight.ink)
                } else {
                    Text(channel.title).hiveFont(CardLayout.title).bold()
                    ProjectCounts(channel: channel)
                    Spacer(minLength: 0)
                }
                Image(systemName: "chevron.right").foregroundStyle(tabbed ? Tone.inFlight.ink : .secondary)
            }
        }
        .hiveFont(CardLayout.detail)
        .buttonStyle(CarouselButtonStyle(fill: nil))
        .accessibilityLabel(tabbed ? "\(channel.title) project tools" : channel.title)
        .accessibilityValue(store.accessibilitySummary(of: channel))
        .accessibilityIdentifier("project-\(channel.channelId)")
        .padding(.top, single ? 0 : 6)
    }
}

#if !os(tvOS)
/// Whether the card the arrow keys are on is within its column's visible part.
private struct SelectedCardSeen: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
#endif

/// How many threads need the owner, how many are old, and whether an agent is working.
struct ProjectCounts: View {
    @EnvironmentObject private var store: HiveStore
    let channel: TriageChannel

    var body: some View {
        let stats = store.stats(for: channel)
        HStack(spacing: 6) {
            if stats.fresh > 0 {
                Text("\(stats.fresh)").bold().foregroundStyle(Tone.fresh.text)
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(Tone.fresh.fill, in: RoundedRectangle(cornerRadius: 7))
            }
            if stats.backlog > 0 { Text("+\(stats.backlog) old").foregroundStyle(.secondary) }
            if store.isWorking(channelId: channel.channelId) { WorkingBars() }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Projects split for home. Each project is in exactly one of `open` and `closed`.
struct HomeProjects {
    /// An open thread or a working agent: a column on home.
    let open: [TriageChannel]
    /// Nothing open; still listed in All projects.
    let closed: [TriageChannel]
    /// The closed ones with no activity for a week.
    let quiet: [TriageChannel]
}

private extension HeldOrder {
    @MainActor func threads(in channel: TriageChannel, of store: HiveStore, holding: Bool) -> [TriageThread] {
        place(store.threads(in: channel.channelId), in: "threads-" + channel.channelId, holding: holding)
    }
}

extension HiveStore {
    var homeProjects: HomeProjects {
        let live = Set((payload?.threads ?? []).filter(isLive).map(\.channelId))
        let isOpen = { (channel: TriageChannel) in live.contains(channel.channelId) || self.isWorking(channelId: channel.channelId) }
        let all = channels
        let closed = all.filter { !isOpen($0) }
        return HomeProjects(open: all.filter(isOpen), closed: closed,
                            quiet: QuietProjects.split(closed) { tone(for: $0) == .quiet }.quiet)
    }

    /// The counts and state in words; the screen shows them as a badge and a colour.
    func accessibilitySummary(of channel: TriageChannel) -> String {
        let stats = stats(for: channel)
        var parts = [tone(for: channel).label]
        if stats.fresh > 0 { parts.append("\(stats.fresh) need you") }
        if stats.backlog > 0 { parts.append("\(stats.backlog) old") }
        if isWorking(channelId: channel.channelId) { parts.append("Agent working") }
        return parts.joined(separator: ", ")
    }
}
