import SwiftUI

/// Simulator-only harness for the real system share sheet and Hive extension.
/// Uses public fixture data and never reads or imports a signing key.
@main
struct ShareTestHost: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 20) {
                Text("System share workflow fixture")
                ShareLink(item: URL(string: UserDefaults.standard.string(forKey: "fixtureShareURL") ?? "http://127.0.0.1:18762/shared-link-target")!) {
                    Text("Share fixture link")
                }
            }.task { ShareStorage.publishServer("http://127.0.0.1:18762") }
        }
    }
}
