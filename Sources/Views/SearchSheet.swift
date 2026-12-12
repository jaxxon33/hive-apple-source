import SwiftUI

/// Magnifier sheet. `rootId` limits the search to the open thread.
struct SearchSheet: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let rootId: String?
    let onPick: (SearchHit) -> Void

    @State private var query = ""
    @State private var results: [SearchHit] = []
    @State private var searching = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(rootId == nil ? "Search" : "Search this thread").hiveFont(.title2).bold()
                Spacer()
                Button("Close") { dismiss() }
                    .accessibilityIdentifier("search-close")
            }
            TextField("Search messages", text: $query)
                #if os(iOS) || os(macOS)
                .textFieldStyle(.roundedBorder)
                #endif
                .hiveNoAutocapitalization()
                .onSubmit { schedule() }
                .onChange(of: query) { _, _ in schedule() }
                .accessibilityIdentifier("hive-search-field")
                .focused($fieldFocused)
                // Ready to type as soon as Search opens (Paul, 2026-10-17).
                .task { fieldFocused = true }
            if let error {
                Text(error).foregroundStyle(.red)
            } else if searching {
                ProgressView()
            } else if query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
                Text("Type at least two letters.").foregroundStyle(.secondary)
            } else if results.isEmpty {
                Text("No matches.").foregroundStyle(.secondary)
            }
            List {
                if rootId == nil {
                    ForEach(SearchHit.newestPerThread(results)) { hit in
                        hitRow(hit, caption: "#\(hit.channelName) · \(hit.label) · \(Dates.relative(hit.createdAt))")
                    }
                } else {
                    Section("Messages") {
                        ForEach(results) { hit in
                            hitRow(hit, caption: "\(hit.label) · \(Dates.relative(hit.createdAt))")
                        }
                    }
                }
            }
        }
        .padding()
        .hiveComposerBackground()
        .hiveSheetFrame()
    }

    private func hitRow(_ hit: SearchHit, caption: String) -> some View {
        Button {
            onPick(hit)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption).hiveFont(.caption).foregroundStyle(.secondary)
                Text(hit.snippet).lineLimit(3).multilineTextAlignment(.leading)
            }
        }
        .accessibilityIdentifier("search-hit-\(hit.eventId)")
    }

    private func schedule() {
        searchTask?.cancel()
        let current = query
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await run(current)
        }
    }

    @MainActor
    private func run(_ current: String) async {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            results = []
            searching = false
            error = nil
            return
        }
        searching = true
        error = nil
        // Hide stale rows while the new query loads, so a superseded search never
        // stays visible if its reply is late or its error path is taken.
        results = []
        do {
            let found = try await store.client.search(query: trimmed, rootId: rootId)
            guard !Task.isCancelled else { return }
            results = found
            searching = false
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            results = []
            searching = false
        }
    }
}
