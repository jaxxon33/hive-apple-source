#if HIVE2
import Foundation

enum DesktopControlAddress {
    /// The worker is a separate HTTPS origin, with no credentials or path.
    static func origin(_ raw: String) -> URL? {
        guard let parts = URLComponents(string: raw), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.path.isEmpty || parts.path == "/",
              let url = parts.url else { return nil }
        return url
    }

    static func launch(origin: URL, ticket: String) -> URL? {
        guard ticket.utf8.count == 64, ticket.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/owner/"
        parts.fragment = ticket
        return parts.url
    }
}
#endif
