# CarPlay voice build (Hive2Pad)

Hive2Pad has a CarPlay voice-conversation scene (`Sources/CarPlay/CarPlayVoiceScene.swift`).
The scene needs Apple's managed entitlement
`com.apple.developer.carplay-voice-based-conversation` on iOS 26.4 or later.
For device signing with another team, use a provisioning profile with that
capability or remove the entitlement for a build without CarPlay support.

## Test

- Simulator: Xcode → run Hive2Pad on an iPhone simulator, then **I/O → External Displays →
  CarPlay**. The app appears on the CarPlay screen.
- Car: install the build on the phone, connect to a CarPlay car, open Hive.

Checks: the screen shows only generic states (Listening, Hive, Working, Done, Stopped) and the
Stop (left) and Next (right) buttons; a dictated reply is read back, "save" stores it as a draft
("Saved as a draft on your phone"), "send" or "yes" cancels; a phone call or Siri ends the
conversation without saving; unplugging ends it and the mic indicator goes away. The saved draft
appears in that thread's composer on the phone.

## Behaviour

- Nothing is sent from the car. The owner key needs Face ID and the phone may be locked, so
  replies become composer drafts (`ComposerDraftStore`). Settle and Snooze use the device token
  as on the iPhone.
- Audio is held only while the conversation runs and only after the voice template appears. It
  is released when the conversation ends, the template leaves, or CarPlay disconnects.
- Before iOS 26.4 the scene shows nothing and never listens.
