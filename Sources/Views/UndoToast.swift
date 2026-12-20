#if !os(tvOS)
import SwiftUI

/// "Settled · Undo" for a few seconds after a settle or snooze.
struct UndoToast: View {
    @EnvironmentObject private var store: HiveStore

    var body: some View {
        if let offer = store.undoOffer {
            HStack(spacing: 14) {
                Text(offer.label).hiveFont(.callout)
                Button("Undo") { Task { await store.undo(offer) } }
                    .bold()
                    .keyboardShortcut("z", modifiers: .command)
                    .accessibilityIdentifier("undo-triage")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 4)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(offer.id)
        }
    }
}
#endif
