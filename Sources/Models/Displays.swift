import Foundation

/// A TV or other display (hive-api `/api/displays`, docs/DISPLAYS.md there).
struct HiveDisplay: Decodable, Identifiable, Equatable {
    struct Showing: Decodable, Equatable {
        let kind: String
        let title: String
    }

    let id: String
    let name: String
    /// Hive can turn it on and off.
    let canPower: Bool
    /// Added with a code, so it can be renamed and removed.
    let canEdit: Bool
    /// A newer server may add states, so an unknown one just reads as connected.
    let state: String
    /// The state in plain words, written by the server.
    let detail: String
    let showing: Showing?

    /// Hive is still sending to it or turning it off.
    var isSettling: Bool { state == "sending" || state == "turning_off" }
}

struct DisplayList: Decodable, Equatable {
    var displays: [HiveDisplay] = []
    /// What to open on a new display.
    var addUrl = ""
}

/// What this device may do with displays on the connected server.
enum DisplayAccess: Equatable { case none, locked, ready }

enum Displays {
    /// An older server answers 404; a device the owner has not allowed gets 401 or 403.
    /// Nil keeps what was known, for a blip.
    static func interpret(status: Int, data: Data) -> (access: DisplayAccess, list: DisplayList)? {
        switch status {
        case 200:
            guard let list = try? JSONDecoder().decode(DisplayList.self, from: data) else { return nil }
            return (.ready, list)
        case 401, 403: return (.locked, DisplayList())
        case 404: return (.none, DisplayList())
        default: return nil
        }
    }

    /// The line beside "TVs" in the project list.
    static func summary(_ displays: [HiveDisplay], access: DisplayAccess) -> String {
        guard access == .ready else { return "Not allowed on this device yet" }
        if let on = displays.first(where: { $0.showing != nil }), let showing = on.showing { return "\(on.name): \(showing.title)" }
        return displays.isEmpty ? "Add one" : displays.map(\.name).joined(separator: ", ")
    }

    /// `ABCD-EFGH` as typed from a TV, in any case, with or without the dash.
    static func cleanCode(_ typed: String) -> String? {
        let code = String(typed.uppercased().unicodeScalars.filter { ("A"..."Z").contains($0) || ("0"..."9").contains($0) })
        return code.count == 8 ? code : nil
    }

    /// A typed link, with https:// when it was left out.
    static func link(_ typed: String) -> String {
        let link = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return link.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) == nil ? "https://" + link : link
    }
}

/// One thing in a post that a display can show.
struct TVItem: Identifiable, Hashable {
    enum Kind { case image, video, link }
    let kind: Kind
    let url: String
    let label: String
    var id: String { url }

    static func image(_ url: URL) -> TVItem { TVItem(kind: .image, url: url.absoluteString, label: "Picture") }

    private static let maxLinks = 12
    private static let links = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\((https?://[^\s)]+)\)|https?://[^\s<>"`]+"#, options: .caseInsensitive)

    /// Pictures, Drive files and web links of a post, in that order, without repeats.
    static func items(content: String, images: [URL], videos: [URL]) -> [TVItem] {
        var items = images.enumerated().map { TVItem(kind: .image, url: $1.absoluteString, label: images.count > 1 ? "Picture \($0 + 1)" : "Picture") }
        items += videos.enumerated().map { TVItem(kind: .video, url: $1.absoluteString, label: videos.count > 1 ? "Drive video \($0 + 1)" : "Drive video") }
        var seen = Set(items.map(\.url))
        var added = 0
        for match in links.matches(in: content, range: NSRange(content.startIndex..., in: content)) where added < maxLinks {
            let named = Range(match.range(at: 2), in: content)
            guard let range = named ?? Range(match.range, in: content) else { continue }
            let url = named == nil ? trimmed(String(content[range])) : String(content[range])
            guard URL(string: url)?.host != nil, seen.insert(url).inserted,
                  url.range(of: #"^https://drive\.google\.com/(file|open|uc)"#, options: .regularExpression) == nil else { continue }
            let text = Range(match.range(at: 1), in: content).map { content[$0].trimmingCharacters(in: .whitespaces) } ?? ""
            items.append(TVItem(kind: .link, url: url, label: text.isEmpty || text == url ? short(url) : text))
            added += 1
        }
        return items
    }

    /// A bare address without the sentence's punctuation; a bracket stays when the address opened one.
    private static func trimmed(_ url: String) -> String {
        var url = url
        while let last = url.last, ".,;:!?*_'])".contains(last) {
            if last == ")", url.filter({ $0 == "(" }).count >= url.filter({ $0 == ")" }).count { break }
            url.removeLast()
        }
        return url
    }

    private static func short(_ url: String) -> String {
        let plain = url.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: [.regularExpression, .caseInsensitive])
        return plain.hasSuffix("/") ? String(plain.dropLast()) : plain
    }
}
