import Foundation

/// Google Drive file links in a post. Hive API says which of them are videos.
enum DriveVideos {
    static func urls(content: String) -> [URL] {
        let regex = try! NSRegularExpression(pattern: #"https://drive\.google\.com/(?:file/(?:u/\d+/)?d/|(?:open|uc)\?(?:[^\s<>\"()]*&)?id=)([A-Za-z0-9_-]{20,100})"#)
        var seen = Set<String>()
        return regex.matches(in: content, range: NSRange(content.startIndex..., in: content)).compactMap { match -> URL? in
            guard let range = Range(match.range(at: 1), in: content) else { return nil }
            let id = String(content[range])
            guard seen.insert(id).inserted else { return nil }
            return URL(string: "https://drive.google.com/file/d/\(id)/view")
        }.prefix(24).map { $0 }
    }
}

/// What Hive API reports for a Drive video it can play.
struct DriveVideo: Decodable, Equatable {
    let name: String
    let mimeType: String
    let size: Int64?
    /// Path on the Hive server that plays this file for a few hours.
    let stream: String

    /// The file name without its extension.
    var title: String {
        let base = (name as NSString).deletingPathExtension
        return base.isEmpty ? name : base
    }
}
