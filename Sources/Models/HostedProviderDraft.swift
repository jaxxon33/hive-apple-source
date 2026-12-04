import Foundation

/// Validate the complete connection before requesting the protected signer.
struct HostedProviderDraft {
    let id: String
    let endpoint: String

    enum Failure: LocalizedError {
        case invalidID, duplicateID, invalidURL, keyRequiresHTTPS
        var errorDescription: String? {
            switch self {
            case .invalidID: return "Use 1–40 lowercase letters or digits, with optional hyphens. Spaces are not allowed."
            case .duplicateID: return "A connection with this ID already exists. Choose a different ID."
            case .invalidURL: return "Enter an http:// or https:// API base URL without sign-in details, a query or a fragment."
            case .keyRequiresHTTPS: return "A connection with an API key requires an https:// API base URL."
            }
        }
    }

    init(id: String, endpoint: String, hasAPIKey: Bool, existingIDs: Set<String>) throws {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.range(of: "^[a-z0-9-]{1,40}$", options: .regularExpression) != nil else { throw Failure.invalidID }
        guard !existingIDs.contains(id) else { throw Failure.duplicateID }
        guard let parts = URLComponents(string: endpoint), parts.url != nil,
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme) else { throw Failure.invalidURL }
        guard !hasAPIKey || scheme == "https" else { throw Failure.keyRequiresHTTPS }
        self.id = id; self.endpoint = endpoint
    }
}
