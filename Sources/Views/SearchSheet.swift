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
    @State private var requestGen = 0
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(rootId == nil ? "Search" : "Search this thread").hiveFont(.title2).bold()
                Spacer()
                Button("Close") { dismiss() }
                    .accessibilityIdentifier("search-close")
            }
            HStack(spacing: 8) {
                TextField("Search messages", text: $query)
                    #if os(iOS) || os(macOS)
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .hiveNoAutocapitalization()
                    .onSubmit { schedule() }
                    .onChange(of: query) { _, _ in schedule() }
                    .accessibilityIdentifier("hive-search-field")
                    .focused($fieldFocused)
                    // Ready to type as soon as Search opens.
                    .task { fieldFocused = true }
                #if os(iOS) || os(macOS)
                if !query.isEmpty {
                    Button {
                        query = ""
                        fieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            #if os(iOS)
                            .frame(minWidth: 44, minHeight: 44)
                            #else
                            .frame(minWidth: 28, minHeight: 28)
                            #endif
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("hive-search-clear")
                }
                #endif
            }
            if let error {
                Text(error).foregroundStyle(.red)
            } else if searching {
                ProgressView()
                    .accessibilityLabel("Searching")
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
        .onDisappear {
            searchTask?.cancel()
            requestGen &+= 1
        }
    }

    private func hitRow(_ hit: SearchHit, caption: String) -> some View {
        Button {
            ThreadTrace.shared.record(.search, hit.rootId)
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
        requestGen &+= 1
        let gen = requestGen
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Invalidate stale rows on edit immediately so a superseded query or
        // late response can never overwrite or linger on screen.
        results = []
        error = nil
        guard trimmed.count >= 2 else {
            searching = false
            return
        }
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, gen == requestGen else { return }
            await run(trimmed, gen: gen)
        }
    }

    @MainActor
    private func run(_ trimmed: String, gen: Int) async {
        guard !Task.isCancelled, gen == requestGen else { return }
        do {
            let found = try await store.client.search(query: trimmed, rootId: rootId)
            guard !Task.isCancelled, gen == requestGen else { return }
            results = found
            searching = false
            let displayed = rootId == nil ? SearchHit.newestPerThread(found).count : found.count
            announceStatus(SearchHit.statusAnnouncement(displayedCount: displayed, error: nil))
        } catch {
            guard !Task.isCancelled, gen == requestGen else { return }
            let message = error.localizedDescription
            self.error = message
            results = []
            searching = false
            announceStatus(SearchHit.statusAnnouncement(displayedCount: 0, error: message))
        }
    }

    private func announceStatus(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }
}
