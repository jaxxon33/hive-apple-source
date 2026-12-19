import SwiftUI

struct FeedbackSettingsView: View {
    @AppStorage(FeedbackPreferences.soundsEnabledKey)
    private var soundsEnabled = FeedbackPreferences.defaultSoundsEnabled(isTV: FeedbackCapabilities.isTV)

    @AppStorage(FeedbackPreferences.hapticsEnabledKey)
    private var hapticsEnabled = FeedbackPreferences.defaultHapticsEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(FeedbackCapabilities.supportsHaptics ? "Sound & haptics" : "Sound")
                .hiveFont(.headline)

            Toggle("Sounds", isOn: $soundsEnabled)
                .accessibilityIdentifier("settings-sounds")
                .onChange(of: soundsEnabled) { _, on in
                    if on { FeedbackEngine.shared.previewSound() }
                }
            Text(soundCaption)
                .hiveFont(.caption)
                .foregroundStyle(.secondary)

            if FeedbackCapabilities.supportsHaptics {
                Toggle("Haptics", isOn: $hapticsEnabled)
                    .accessibilityIdentifier("settings-haptics")
                    .onChange(of: hapticsEnabled) { _, on in
                        if on { FeedbackEngine.shared.previewHaptic() }
                    }
                Text("Taps for swipes, sends, settles, and replies that need you.")
                    .hiveFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var soundCaption: String {
        #if os(tvOS)
        return "Off by default on TV. Short chimes for actions and incoming replies."
        #elseif os(iOS)
        return "Short chimes for actions and replies. Follows the silent switch and pauses during voice mode."
        #else
        return "Short chimes for actions and incoming replies."
        #endif
    }
}
