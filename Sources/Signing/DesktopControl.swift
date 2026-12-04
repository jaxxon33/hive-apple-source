#if HIVE2 && (os(iOS) || os(macOS))
import Foundation

/// The worker verifies the device signature itself. Hive never carries the
/// user's keystrokes or the browser's session cookie.
enum DesktopControl {
    static func open(origin: URL, owner: String, server: URL) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config, delegate: NoControlRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var challengeRequest = URLRequest(url: origin.appendingPathComponent("owner/challenge"))
        challengeRequest.httpShouldHandleCookies = false
        let (challengeBytes, challengeResponse) = try await session.data(for: challengeRequest)
        guard (challengeResponse as? HTTPURLResponse)?.statusCode == 200,
              let challenge = try? JSONDecoder().decode([String: String].self, from: challengeBytes),
              let nonce = challenge["nonce"], nonce.utf8.count == 64,
              nonce.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw PublishFailure.refused("Could not open secure control.")
        }
        let body = try JSONSerialization.data(withJSONObject: ["nonce": nonce], options: [.sortedKeys])
        let signer = AuthorizedSigner(owner: owner, reason: "Open secure desktop control at \(origin.host ?? "the worker")", server: server)
        let request: URLRequest
        do {
            request = try await signer.ownerRequest(endpoint: origin.appendingPathComponent("owner/session").absoluteString,
                                                    method: "POST", body: body)
            await signer.release()
        } catch { await signer.release(); throw error }
        let (bytes, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try? JSONDecoder().decode([String: String].self, from: bytes),
              let ticket = reply["ticket"], let url = DesktopControlAddress.launch(origin: origin, ticket: ticket) else {
            throw PublishFailure.refused("Could not open secure control. Try opening it again.")
        }
        return url
    }
}

private final class NoControlRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
#endif
