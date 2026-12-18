import Foundation
import WatchKit

/// Tactile feedback for the Apple Watch companion app.
@MainActor
enum WatchFeedback {
    enum Cue {
        case tap
        case success
        case failure
        case notification
    }

    static var isEnabled: Bool {
        FeedbackPreferences.hapticsEnabled()
    }

    static func play(_ cue: Cue) {
        guard isEnabled else { return }
        let device = WKInterfaceDevice.current()
        switch cue {
        case .tap:
            device.play(.click)
        case .success:
            device.play(.success)
        case .failure:
            device.play(.failure)
        case .notification:
            device.play(.notification)
        }
    }
}
