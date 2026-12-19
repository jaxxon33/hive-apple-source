import CryptoKit
import Foundation

/// A bounded, device-only history. Keep full identifiers in memory for comparisons only.
@MainActor
final class ThreadTrace {
    enum Step: String, Codable {
        case ignored, card, keyboard, search, notification, link, superseded, resume, route, visible
        case reply, voice, send, blocked, submit, sent, recovered, failed
    }

    struct Entry: Codable {
        let time: Date
        let step: Step
        let thread: String?
        let screen: String?
        let movementMS: Int?
        let previousSlot: String?
    }

    static let shared = ThreadTrace(file: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        .first?.appendingPathComponent("thread-trace-v1.json"))
    private let file: URL?
    private(set) var entries: [Entry]
    private static let capacity = 100

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = Array(saved.suffix(Self.capacity))
        } else {
            entries = []
        }
    }

    private func reference(_ root: String?) -> String? {
        guard let root else { return nil }
        return SHA256.hash(data: Data(root.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    func record(_ step: Step, _ root: String? = nil, screen: String? = nil, movementMS: Int? = nil, previousSlot: String? = nil) {
        entries.append(Entry(time: Date(), step: step, thread: reference(root), screen: reference(screen),
                             movementMS: movementMS, previousSlot: reference(previousSlot)))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        if let file, let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: file, options: .atomic)
        }
    }

    func clear() {
        entries = []
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// Called with a fresh read of this window's navigation binding, including after signing.
    func allows(_ root: String, screen: String?, step: Step) -> Bool {
        let matches = !root.isEmpty && root == screen
        record(matches ? step : .blocked, root, screen: screen)
        return matches
    }

    var report: String {
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return entries.reversed().map { row in
            var line = clock.string(from: row.time) + " " + row.step.rawValue
            if let thread = row.thread { line += " " + thread }
            if let screen = row.screen { line += " screen " + screen }
            if let ms = row.movementMS { line += " moved \(ms)ms ago" }
            if let last = row.previousSlot { line += " previous slot " + last }
            return line
        }.joined(separator: "\n")
    }
}
