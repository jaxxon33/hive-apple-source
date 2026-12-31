# App Store Connect submission metadata (Hive)

Reference checklist for submitting `Hive2Pad` (`au.net.x.hive2pad`) and its
embedded extensions (`Hive2SharePad`, `Hive2WidgetPad`) and companion
(`Hive2Watch`) to the Apple App Store.

## Store listing & contact

- **Public display name:** `Hive` (matches `CFBundleDisplayName` across all
  shipping targets and in-app navigation/permission copy)
- **Primary category:** Productivity
- **Support email:** `paul@x.net.au`
- **Support URL:** `https://github.com/jaxxon33/hive-apple-source/issues`
- **Privacy Policy URL:** `https://github.com/jaxxon33/hive-apple-source/blob/main/PRIVACY.md`
- **Age rating:** 4+ (no user-generated public feed hosted by the developer;
  connects only to a user-chosen self-hosted Hive server)

## App Privacy (Nutrition Label)

- **Selection:** **Data Not Collected**
- Matches `Resources/PrivacyInfo.xcprivacy` (`NSPrivacyTracking = false`,
  `NSPrivacyCollectedDataTypes = []`, `NSPrivacyAccessedAPICategoryUserDefaults`
  with reason `CA92.1`) and [PRIVACY.md](../PRIVACY.md).
- No analytics, advertising, or crash-reporting SDKs are linked. The only
  Swift package dependency is `swift-secp256k1` (local cryptographic signing).
- APNs push tokens are sent only to the user-chosen Hive server, never to the
  developer.

## Build, export & signing checks

- **Export compliance:** `ITSAppUsesNonExemptEncryption = false` is declared in
  `Resources/Hive2/iOS-Info.plist` (standard HTTPS and message signing only).
- **Distribution audience:** App Store submissions must archive with
  `APP_STORE_ELIGIBLE` (TestFlight and App Store), not `INTERNAL_ONLY`, and
  must not set `HIVE_LEGACY_SERVER_ORIGIN`.
- **Version alignment:** `Hive2Pad`, `Hive2SharePad`, `Hive2WidgetPad`, and
  `Hive2Watch` all derive `CFBundleShortVersionString` from
  `$(MARKETING_VERSION)` and `CFBundleVersion` from
  `$(CURRENT_PROJECT_VERSION)`. If App Store Connect already holds a `1.0`
  release record for `au.net.x.hive2pad`, raise `MARKETING_VERSION` across
  `project-hive2.yml` before archiving for submission.
- **Icons & orientations:** 1024x1024 opaque RGB PNG app icons for iOS and
  watchOS; all four `UISupportedInterfaceOrientations~ipad` orientations
  declared.
- **Entitlements to verify on the App ID (`au.net.x.hive2pad`):**
  - Push Notifications (`aps-environment`)
  - App Groups (`group.au.net.x.hive2pad`)
  - Keychain Sharing (`$(AppIdentifierPrefix)au.net.x.hive2pad`)
  - Managed CarPlay entitlement
    `com.apple.developer.carplay-voice-based-conversation`: confirm this
    managed entitlement is approved for team `3H4XLSNGXX` on
    `au.net.x.hive2pad` before App Store submission (or remove it from
    `Resources/Hive2Pad.entitlements` if submitting without CarPlay).

## App Review notes

- Hive is a client for a self-hosted Hive server (it does not connect to a
  developer-hosted backend).
- Provide Apple App Review with a temporary demo Hive server URL and a
  disposable owner key/pairing code in App Store Connect's Review Information
  notes, and tear that demo server down once review completes.
