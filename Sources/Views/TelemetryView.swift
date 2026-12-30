import SwiftUI

/// Compact home indicators. Quotas live on agent tiles and in Settings, not
/// on Home.
struct TelemetryView: View {
    @EnvironmentObject private var store: HiveStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            attentionLegend.hiveFont(.caption2)
            if store.hasGx10 {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    GPUUsageBar(value: store.gx10?.gpuUsage(at: context.date))
                }
            }
        }
    }

    @ViewBuilder
    private var attentionLegend: some View {
        #if HIVE2
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                legend("Needs attention", tone: .fresh)
                legend("Ready to settle", tone: .done)
                legend("Waiting", tone: .inFlight)
                legend("Quiet", tone: .quiet)
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    legend("Needs attention", tone: .fresh)
                    legend("Ready to settle", tone: .done)
                }
                HStack(spacing: 14) {
                    legend("Waiting", tone: .inFlight)
                    legend("Quiet", tone: .quiet)
                }
            }
        }
        #else
        HStack(spacing: 14) {
            legend("Needs attention", tone: .fresh)
            legend("Look soon", tone: .inFlight)
            legend("All clear", tone: .quiet)
        }
        #endif
    }

    private func legend(_ title: String, tone: Tone) -> some View {
        HStack(spacing: 5) {
            Circle().fill(tone.fill).frame(width: 8, height: 8)
            Text(title).foregroundStyle(.secondary)
        }
    }


}

/// Quota chips for Settings; selecting one reveals every window.
struct QuotaListView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var selectedProvider: UsageProvider?

    var body: some View {
        WrapLayout(spacing: 4) {
            ForEach(store.usage?.headerProviders ?? []) { provider in
                Button {
                    selectedProvider = provider
                } label: {
                    QuotaChip(provider: provider)
                }
                .buttonStyle(MessageButtonStyle())
                .accessibilityIdentifier("quota-\(provider.id)")
            }
            if store.usage == nil {
                Text("Quotas unavailable").hiveFont(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $selectedProvider) { selected in
            let provider = store.usage?.providers.first { $0.id == selected.id } ?? selected
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(provider.title).hiveFont(.title).bold()
                        Spacer()
                        Button("Close") { selectedProvider = nil }
                    }
                    Text(provider.scope).foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        if provider.exhausted(at: context.date) {
                            Text("Quota exhausted").foregroundStyle(.red)
                        }
                    }
                    ForEach(Array(provider.metrics.enumerated()), id: \.offset) { _, metric in
                        QuotaMetricView(metric: metric)
                    }
                    Text(provider.note).hiveFont(.caption).foregroundStyle(.secondary)
                    if let refreshed = (store.usage?.refreshedAt).flatMap(Dates.parse) {
                        Text("Updated \(refreshed.formatted(date: .abbreviated, time: .shortened))").hiveFont(.caption)
                    }
                }
                .padding(PlatformLayout.padding)
            }
            .hiveSheetFrame()
        }
    }
}

private struct GPUUsageBar: View {
    let value: Double?
    private var color: Color {
        guard let value else { return .gray }
        return value >= 90 ? Tone.fresh.fill : value >= 65 ? Tone.inFlight.fill : Tone.quiet.fill
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("GPU").fontWeight(.semibold)
                Spacer()
                Text(value.map { "\(Int($0.rounded()))%" } ?? "Unavailable")
                    .monospacedDigit()
            }
            .hiveFont(.caption)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.25))
                    if let value {
                        Capsule().fill(color).frame(width: geometry.size.width * value / 100)
                    }
                }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("GPU usage")
        .accessibilityValue(value.map { "\(Int($0.rounded()))%" } ?? "Unavailable")
        .accessibilityIdentifier("gpu-usage")
    }
}

/// Quota chip: the longest-period meter as a pace-coloured bar, plus badges
/// for any other meter at 80%+ (a 5h window that is about to block work).
private struct QuotaChip: View {
    let provider: UsageProvider

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let metric = provider.headline
            let alerts = provider.secondaryAlerts(at: context.date)
            HStack(spacing: 6) {
                Text(provider.title).bold()
                if let metric, let used = metric.usedPercent {
                    QuotaBar(used: used, elapsed: metric.pace(at: context.date)?.elapsed,
                             color: metric.level(at: context.date).color)
                        .frame(width: PlatformLayout.quotaBarWidth, height: PlatformLayout.quotaBarHeight)
                    Text("\(Int(used.rounded()))%").monospacedDigit()
                    // Nearly used up: when it comes back matters more than the pace.
                    if used >= UsageMetric.nearlyUsed, let reset = metric.resetCountdown(at: context.date) {
                        Text(reset == "Reset due" ? "reset due" : "resets \(reset)").foregroundStyle(.secondary)
                    }
                } else {
                    Text(metric?.formatted ?? "Unavailable")
                }
                ForEach(Array(alerts.enumerated()), id: \.offset) { _, alert in
                    Text("\(alert.shortLabel) \(Int(min(100, alert.value).rounded()))%")
                        .fontWeight(.semibold)
                        .foregroundStyle(alert.value >= 90 ? Tone.fresh.fill : Tone.backlog.fill)
                }
            }
            .hiveFont(.caption)
            .padding(.vertical, 10).padding(.horizontal, PlatformLayout.quotaChipPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([provider.title, metric.map { "\($0.label) \($0.formatted)" } ?? "Unavailable"]
                + alerts.map { "\($0.label) \($0.formatted)" }).joined(separator: ", "))
        }
    }
}

private struct QuotaBar: View {
    let used: Double
    let elapsed: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.3))
                Capsule().fill(color).frame(width: geometry.size.width * used / 100)
                if let elapsed {
                    // Elapsed-time marker: white with a dark edge, so it shows on any
                    // fill (including the white "well under pace" bar) and from a sofa.
                    let width = PlatformLayout.quotaMarkerWidth
                    Rectangle().fill(.white)
                        .frame(width: width, height: geometry.size.height + width * 2)
                        .overlay(Rectangle().stroke(Color.black.opacity(0.8), lineWidth: 1))
                        .offset(x: min(max(0, geometry.size.width * elapsed / 100 - width / 2), geometry.size.width - width))
                }
            }
        }
    }
}

private struct QuotaMetricView: View {
    let metric: UsageMetric

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 6) {
                Text("\(metric.label) · \(metric.formatted)")
                if let used = metric.usedPercent {
                    let pace = metric.pace(at: context.date)
                    ProgressView(value: used, total: 100)
                        .tint(metric.level(at: context.date).color)
                        .overlay {
                            if let elapsed = pace?.elapsed {
                                GeometryReader { geometry in
                                    Rectangle().fill(.white).frame(width: 2, height: 12)
                                        .offset(x: max(0, geometry.size.width * elapsed / 100 - 1), y: -4)
                                }
                            }
                        }
                    Text("\(Int((100 - used).rounded()))% remaining · \(metric.level(at: context.date).title)")
                        .hiveFont(.caption)
                    if let pace, pace.reliable {
                        Text("\(Int(pace.elapsed.rounded()))% elapsed · \(Int(pace.projected))% projected at reset")
                            .hiveFont(.caption).foregroundStyle(.secondary)
                    }
                }
                if let reset = metric.resetsAt.flatMap(Dates.parse) {
                    Text("Resets \(reset.formatted(date: .abbreviated, time: .shortened)) · \(metric.resetCountdown(at: context.date) ?? "")")
                        .hiveFont(.caption)
                }
            }
        }
    }

}

extension UsageLevel {
    var color: Color {
        switch self {
        case .under: return .primary
        case .onTrack: return .green
        case .over: return .yellow
        case .critical: return .red
        case .none: return .gray
        }
    }
}
