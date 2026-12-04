import SwiftUI

@main
struct Hive2WatchApp: App {
    @StateObject private var model = WatchModel.make()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(model)
        }
    }
}
