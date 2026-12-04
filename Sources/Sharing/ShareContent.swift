import Foundation

/// A URL stays unchanged; the optional note is a separate paragraph.
enum ShareContent {
    static func webURL(_ text: String) -> URL? {
        if let direct = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           ["http", "https"].contains(direct.scheme?.lowercased() ?? ""), direct.host != nil,
           !text.contains(" ") { return direct }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return detector?.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap(\.url).first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil }
    }
    static func message(url: String, note: String) -> String {
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? url : clean + "\n\n" + url
    }
}
