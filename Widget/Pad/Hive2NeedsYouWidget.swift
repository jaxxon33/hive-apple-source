import SwiftUI
import WidgetKit

// Read-only "Needs you" widget. systemSmall is the size CarPlay shows on its dashboard;
// the accessory families are for the lock screen. It reads the snapshot the app wrote to the
// App Group; it never talks to the network and holds no credentials.

struct NeedsYouEntry: TimelineEntry {
    let date: Date
    /// nil until the app has written a snapshot.
    let snapshot: WatchSnapshot?

    var summary: NeedsYouSummary? { snapshot.map { NeedsYouSummary(snapshot: $0, now: date) } }
    var url: URL { NeedsYouLink.url(rootId: summary?.top?.rootId) }
}

struct NeedsYouProvider: TimelineProvider {
    /// One entry every few minutes so the age text and the stale mark stay honest.
    static let step: TimeInterval = 5 * 60
    static let entryCount = 13

    func placeholder(in context: Context) -> NeedsYouEntry {
        NeedsYouEntry(date: Date(), snapshot: Self.sample(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (NeedsYouEntry) -> Void) {
        let now = Date()
        completion(NeedsYouEntry(date: now, snapshot: context.isPreview ? Self.sample(now: now) : NeedsYouStore.shared.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NeedsYouEntry>) -> Void) {
        let now = Date()
        let snapshot = NeedsYouStore.shared.read()
        let entries = (0..<Self.entryCount).map {
            NeedsYouEntry(date: now.addingTimeInterval(Double($0) * Self.step), snapshot: snapshot)
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(Double(Self.entryCount) * Self.step))))
    }

    private static func sample(now: Date) -> WatchSnapshot {
        let item = WatchItem(rootId: "sample", channel: "#hive", title: "Deploy", who: "Codex", reportKind: "question",
                             status: "needs_you", waitingSince: nil, lastAt: ISO8601DateFormatter().string(from: now.addingTimeInterval(-720)),
                             lastId: "e1", text: "Ship the build to the lounge TV?")
        return WatchSnapshot(fetchedAt: now.addingTimeInterval(-300), items: [item])
    }
}

private extension NeedsYouUrgency {
    var tint: Color {
        switch self {
        case .ask: return .orange
        case .other: return .primary
        case .done: return .green
        }
    }
}

struct NeedsYouView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NeedsYouEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: inline
            case .accessoryRectangular: rectangular
            default: small
            }
        }
        .widgetURL(entry.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func wait(_ item: WatchItem) -> String {
        NeedsYouSummary.waitText(item, now: entry.date)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let summary = entry.summary {
                Text(summary.headline)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(summary.top.map { NeedsYouSummary.urgency($0).tint } ?? Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let top = summary.top {
                    Text(wait(top).isEmpty ? top.who : "\(top.who) · \(wait(top))")
                        .font(.headline).lineLimit(1)
                    Text(NeedsYouSummary.shortLine(top))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Text(summary.footer)
                    .font(.caption2).foregroundStyle(summary.isStale ? Color.red : Color.secondary).lineLimit(1)
            } else {
                Text(NeedsYouSummary.missingText).font(.headline).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let summary = entry.summary {
                Text(summary.headline).font(.headline).lineLimit(1)
                if let top = summary.top {
                    Text(wait(top).isEmpty ? top.who : "\(top.who) · \(wait(top))").font(.subheadline).lineLimit(1)
                }
                Text(summary.footer).font(.caption2).lineLimit(1)
            } else {
                Text(NeedsYouSummary.missingText).font(.headline).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Group {
            if let summary = entry.summary {
                let top = summary.top.map { " · \($0.who)" + (wait($0).isEmpty ? "" : " \(wait($0))") } ?? ""
                Text(summary.headline + top + (summary.isStale ? " · stale" : ""))
            } else {
                Text(NeedsYouSummary.missingText)
            }
        }
    }
}

struct Hive2NeedsYouWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NeedsYouShared.widgetKind, provider: NeedsYouProvider()) { entry in
            NeedsYouView(entry: entry)
        }
        .configurationDisplayName("Needs you")
        .description("Threads waiting on you, and the one that has waited longest.")
        // .systemSmall is what the CarPlay dashboard shows. Do not add .disfavoredLocations([.carPlay]).
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct Hive2WidgetBundle: WidgetBundle {
    var body: some Widget { Hive2NeedsYouWidget() }
}
