import Foundation

/// Image links already present in a post; fetching is always through hive-api.
enum MessageImages {
    static func relayURLs(content: String, metadata: [String]? = nil, mediaHost: String?) -> [URL] {
        guard let mediaHost, !mediaHost.isEmpty,
              let origin = URL(string: mediaHost.contains("://") ? mediaHost : "https://" + mediaHost),
              let host = origin.host?.lowercased() else { return [] }
        return urls(content: content, metadata: metadata).filter {
            $0.scheme?.lowercased() == "https" && $0.host?.lowercased() == host &&
            ($0.port ?? 443) == (origin.port ?? 443) && $0.path.hasPrefix("/media/")
        }
    }

    static func urls(content: String, metadata: [String]? = nil) -> [URL] {
        let regex = try! NSRegularExpression(pattern: #"https?://[^\s<>\"]+"#)
        let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "avif"]
        let links = regex.matches(in: content, range: NSRange(content.startIndex..., in: content)).compactMap { match -> String? in
            guard let range = Range(match.range, in: content) else { return nil }
            let value = String(content[range]).trimmingCharacters(in: CharacterSet(charactersIn: ")].,;!"))
            guard let url = URL(string: value), extensions.contains(url.pathExtension.lowercased()) else { return nil }
            return value
        }
        var seen = Set<String>()
        return (links + (metadata ?? [])).compactMap { value -> URL? in
            guard let url = URL(string: value), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host != nil, url.user == nil, url.password == nil,
                  seen.insert(url.absoluteString).inserted else { return nil }
            return url
        }.prefix(12).map { $0 }
    }
}
