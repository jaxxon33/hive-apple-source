import SwiftUI

/// Every project in one list, for jumping anywhere. `quietOnly` is the page behind Quiet.
struct AllProjectsView: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.hiveTextScale) private var textScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var path: [RootView.Route]
    @Binding var lead: String?
    var quietOnly = false

    var body: some View {
        let home = store.homeProjects
        let quiet = Set(home.quiet.map(\.id))
        ScrollView {
            VStack(alignment: .leading, spacing: CardLayout.gap * 1.5) {
                Text(quietOnly ? "Quiet projects" : "All projects").hiveFont(.title).bold()
                if quietOnly {
                    Text("No activity for \(Int(QuietProjects.idleDays)) days and nothing waiting on you.")
                        .hiveFont(.caption).foregroundStyle(.secondary)
                    grid(home.quiet) { path.append(.channel($0)) }
                } else {
                    desktop
                    tvs
                    section("Open", home.open) { channel in
                        // Its threads are on home, so go there.
                        lead = channel.id
                        path.removeAll()
                    }
                    section("Nothing open", home.closed.filter { !quiet.contains($0.id) }) { path.append(.channel($0)) }
                    section("Quiet", home.quiet) { path.append(.channel($0)) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PlatformLayout.padding)
        }
        .accessibilityIdentifier("all-projects-list")
    }

    @ViewBuilder private var desktop: some View {
        #if HIVE2
        if let status = store.desktop {
            Button { path.append(.desktop) } label: {
                row(tone: status.state == "agent" ? .fresh : .quiet) {
                    Text("Desktop").bold()
                    Spacer()
                    Text(Desktop.holderLine(status)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(ThreadCardStyle())
        }
        #endif
    }

    @ViewBuilder private var tvs: some View {
        #if HIVE2
        if store.displayAccess != .none {
            Button { path.append(.displays) } label: {
                row(tone: store.displays.contains { $0.showing != nil } ? .fresh : .quiet) {
                    Text("TVs").bold()
                    Spacer()
                    Text(Displays.summary(store.displays, access: store.displayAccess)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(ThreadCardStyle())
            .accessibilityIdentifier("displays-row")
        }
        #endif
    }

    @ViewBuilder private func section(_ title: String, _ projects: [TriageChannel], open: @escaping (TriageChannel) -> Void) -> some View {
        if !projects.isEmpty {
            Text(title).hiveFont(.headline).foregroundStyle(.secondary).padding(.top, CardLayout.gap)
            grid(projects, open: open)
        }
    }

    private func grid(_ projects: [TriageChannel], open: @escaping (TriageChannel) -> Void) -> some View {
        let width = CardLayout.columnWidth(textScale: textScale, typeSize: typeSize)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: CardLayout.columnGap)], alignment: .leading, spacing: CardLayout.gap) {
            ForEach(projects) { channel in
                let stats = store.stats(for: channel)
                let count = store.threads(in: channel.channelId).count
                Button { open(channel) } label: {
                    row(tone: store.tone(for: channel)) {
                        Text(channel.title).bold()
                        if store.isWorking(channelId: channel.channelId) { WorkingBars() }
                        Spacer(minLength: 8)
                        if stats.fresh > 0 { Text("\(stats.fresh) need you").fontWeight(.semibold).foregroundStyle(Tone.fresh.ink).layoutPriority(1) }
                        if count > 0 { Text("\(count) open").foregroundStyle(.secondary).layoutPriority(1) }
                    }
                }
                .buttonStyle(ThreadCardStyle())
                .accessibilityLabel(channel.title)
                .accessibilityValue(store.accessibilitySummary(of: channel))
                .accessibilityIdentifier("row-\(channel.channelId)")
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func row(tone: Tone, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Circle().fill(tone == .quiet ? Color.secondary : tone.fill).frame(width: 9, height: 9)
            content()
        }
        .hiveFont(CardLayout.detail)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
