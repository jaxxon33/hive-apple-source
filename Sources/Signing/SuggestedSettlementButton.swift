#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI

struct SuggestedSettlementButton: View {
    @EnvironmentObject private var store: HiveStore
    let thread: TriageThread
    let proposal: Proposal
    var canSettle = true
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Accept suggested settlement") {
                guard !busy && canSettle else { return }
                busy = true; error = nil
                Task {
                    do {
                        let config = try await store.client.chatConfig()
                        let client = OwnerServiceClient(baseURL: store.client.baseURL, owner: config.ownerPubkey)
                        let body = try JSONSerialization.data(withJSONObject: [
                            "action": "accept",
                            "items": [["rootId": thread.rootId, "proposalId": proposal.id]]
                        ], options: [.sortedKeys])
                        let receipt = try await client.call("/api/triage", method: "POST", payload: body, as: SettlementReceipt.self)
                        try receipt.verify(rootId: thread.rootId)
                        FeedbackEngine.shared.play(.settled)
                        store.offerUndo("Settled", offer: .init(rootId: thread.rootId))
                        await store.refresh()
                    } catch {
                        self.error = error.localizedDescription
                        FeedbackEngine.shared.play(.failed)
                        await store.refresh()
                    }
                    busy = false
                }
            }.disabled(busy || !canSettle)
            if busy { ProgressView() }
            if let error { Text(error).hiveFont(.caption).foregroundStyle(.red) }
        }
    }
}
#endif
