import SwiftUI
import AppKit

@main
struct AttentionPreviewApp: App {
    struct Sample: Identifiable {
        let state: AttentionState
        let title: String
        var id: String { state.rawValue }
    }
    let samples = [Sample(state: .fresh, title: "An agent needs your decision"),
        Sample(state: .done, title: "Work is complete and ready to settle"),
        Sample(state: .inFlight, title: "An agent is working on your request"),
        Sample(state: .quiet, title: "This project is settled or snoozed")]
    var body: some Scene {
        WindowGroup("Hive attention preview") {
            VStack(alignment: .leading, spacing: 24) {
                Text("Hive 2 · attention colours").font(.title2).bold()
                HexGrid(items: samples, cellWidth: 180, columns: 3) { sample in
                    let tone = Tone(rawValue: sample.state.rawValue)!
                    Button {} label: { HexText(title: sample.title, badge: sample.state == .fresh ? "Decision" : sample.state == .done ? "Done" : sample.state.label, color: tone.text) }
                        .buttonStyle(HexButtonStyle(tone: tone, shapedLabel: true, working: sample.state == .inFlight))
                }
                Text("Colour shows the action needed. The working ring is independent.").font(.callout)
            }.padding(28).preferredColorScheme(.dark)
                .task { try? await Task.sleep(for: .seconds(1)); export() }
        }.defaultSize(width: 720, height: 550)
    }
    @MainActor private func export() {
        guard let output = UserDefaults.standard.string(forKey: "previewOutput"),
              let view = NSApplication.shared.windows.first(where: { $0.title == "Hive attention preview" })?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let data = bitmap.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: output)) }
    }
}
