# Hive 2: Xcode Cloud internal TestFlight

Build product: `Hive2.xcodeproj`, shared scheme `Hive2Pad`, bundle `au.net.x.hive2pad`, team `3H4XLSNGXX`.
The Xcode project and shared schemes are committed and remain present throughout the Cloud build. Regenerate only during local development, review the diff and commit it alongside source/spec changes. Do not regenerate the product in Cloud hooks. The project-local Package.resolved is committed; update it deliberately with dependency changes, because Cloud resolves pinned dependencies rather than choosing new versions.

## One-time Apple/GitHub setup

From the committed project in Xcode, open **Product → Xcode Cloud → Create
Workflow** and allow the Xcode Cloud GitHub app to read this repository. Select
the existing App Store Connect app and signing team for shipping updates.

Configure **Internal TestFlight Build**: Branch Changes, exact `main`, auto-cancel superseded builds; Archive using `Hive2Pad` and Release for Any iOS Device; automatic/cloud-managed signing; TestFlight (Internal Testing Only). Add a TestFlight internal-testing post-action and select the existing internal tester group.

## Public TestFlight and App Store

**Public TestFlight Build** (added 2026-12-07 for the public TestFlight link) and any App Store release workflow archive the same `Hive2Pad` scheme with **TestFlight and App Store** (`APP_STORE_ELIGIBLE`) distribution. It starts manually, so pushes to `main` keep going to Internal only. Only `"Internal TestFlight Build"` may set `HIVE_LEGACY_SERVER_ORIGIN`: the post-clone hook fails any other workflow if `HIVE_LEGACY_SERVER_ORIGIN` is present, so external testers and App Review always choose their own server. `Resources/Hive2/iOS-Info.plist` carries `ITSAppUsesNonExemptEncryption = false` directly (HTTPS and message signing only) so both Xcode Cloud and local fallback builds include it, and the post-clone hook enforces it idempotently. The first external build of each new version goes through TestFlight Beta App Review or App Store Review. The review notes give Apple a temporary review server and a disposable owner key; take that server down after approval. The privacy policy for testers and store users is [PRIVACY.md](PRIVACY.md). Do not release to the App Store without a separate decision.

Use a Cloud Xcode/macOS pair that supports the project's SDK and package requirements. The prepared API request is `ci_scripts/workflow-request.template.json` (configured for `APP_STORE_ELIGIBLE`): substitute real product/repository/Xcode/macOS IDs after onboarding. It is deliberately disabled until the owner completes configuration. This JSON is a template, not an automatically installed workflow; tester-group post-action and secret values are configured in Xcode/App Store Connect.

The Cloud post-clone hook stamps `CI_COMMIT` into the app, extensions and Watch companion through their shared BuildInfo source. Set `HIVE_LEGACY_SERVER_ORIGIN` as a secret environment variable on the
shipping workflow during the repository handover. It binds existing
unscoped credentials to their original server. The origin is included in
that shipping build. Independent builds omit this setting and ask for a
server address at first launch.

The Cloud post-clone hook also approves the reviewed `SharedSourcesPlugin` from the exact `swift-secp256k1` revision in the lockfile. A change to that package source or revision requires a new plugin review and an explicit update to `ci_scripts/trust_package_plugin.py`. The approval is scoped to the named plugin and revision.

`Resources/Hive2/iOS-Info.plist` declares `ITSAppUsesNonExemptEncryption = false` (and the post-clone hook keeps it `false` for `au.net.x.hive2pad`). Hive bundles the open-source signing dependency for message signing alongside standard HTTPS, and Apple did not require an export declaration document for build 5. Recheck the setting before changing cryptography or adding non-exempt encryption.

## Build numbers and local fallback

Use Xcode Cloud's product build-number counter, starting above the latest accepted TestFlight build for this bundle. Cloud updates the archive's build number automatically; host app and embedded extensions/Watch app must agree. Confirm the first processed build's versions before enabling automatic internal distribution.

The 25 included compute hours belong to the whole Apple team. If they are exhausted, use a configured release Mac with the reviewed source and existing signing identity until Apple's current usage cycle resets. Local uploads must use a build number above all accepted uploads. Before re-enabling Cloud, raise its next build number above every fallback upload to avoid collisions. Check the account for the reset date.

Check the team's usage in App Store Connect. Monitor the first delivery from the new repository before retiring the old workflow trigger.

## Validation and references

Validate a fresh checkout's shared scheme and an unsigned Release archive on a Mac. Cloud signing, GitHub authorization, tester-group delivery and budget failover require live account validation after onboarding.

- [Apple project requirements](https://developer.apple.com/documentation/xcode/setting-up-your-project-to-use-xcode-cloud)
- [Custom build hooks](https://developer.apple.com/documentation/xcode/writing-custom-build-scripts)
- [Internal TestFlight distribution](https://developer.apple.com/documentation/xcode/creating-a-workflow-that-builds-your-app-for-distribution)
- [Included compute hours and usage](https://developer.apple.com/xcode-cloud/get-started/)
