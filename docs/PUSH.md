# Hive 2 push notifications (Hive2Pad, iPhone and iPad)

Hive sends APNs pushes when a new reply needs the owner's attention.

## What the app does

- **Entitlement:** `Resources/Hive2Pad.entitlements` (wired in `project-hive2.yml`)
  adds `aps-environment=development` and keeps the `au.net.x.hive2pad` keychain group
  the share extension relies on.
- **Delegate:** `PushAppDelegate` (`Sources/App/PushNotifications.swift`, iOS + `HIVE2` only,
  attached with `@UIApplicationDelegateAdaptor` in `HiveTVApp`) sets the
  `UNUserNotificationCenter` delegate and receives the APNs token.
- **Permission:** requested (alert, badge, sound) only once the device is paired
  (`store.scope != nil`), never on first launch. iOS asks once; a denial is shown in Settings.
- **Registration:** on every launch after pairing, and whenever the token or server
  address changes, the app POSTs the token to `/api/push/register`.
- **Foreground:** banner + sound, except when that thread is the one on screen (list only).
- **Tap:** opens the thread by setting the existing `RootView` path to `.thread`.
  If the thread isn't in the loaded triage payload, triage is refreshed first.
- **Settings > Notifications:** toggle (default on). Off calls `/api/push/unregister`
  and unregisters from APNs; shows allowed/denied status with an "Open iOS Settings" button when denied.
- **Badge:** cleared locally when a refresh shows Needs-you at 0. The server also sends badge updates.

Pure logic (token hex, request bodies, payload to rootId, foreground rule) lives in
`Sources/Models/Push.swift` with tests in `Tests/PushTests.swift` (target `Hive2SigningTests`).

## Server contract

- `POST /api/push/register` `{"token":"<lowercase hex>","environment":"sandbox"|"production","deviceName":"<UIDevice name>"}`
  with `Authorization: Device <token>` -> `{"ok":true}`. Debug builds send `sandbox`, release builds `production`.
- `POST /api/push/unregister` `{"token":"..."}` when notifications are turned off.
- Alert push: `{"aps":{"alert":{"title":"…","body":"…"},"badge":N,"sound":"default","thread-id":"<rootId>"},"channelId":"<uuid>","rootId":"<hex>"}`
- Badge-only push: `{"aps":{"badge":N}}` (badge = number of threads that need the owner).

Notes for the server:
- The app uses `rootId` (falls back to `aps.thread-id`) and ignores it unless it is 1-128 hex characters.
- Registration is repeated on each launch, so make it idempotent (upsert by token).
- Drop tokens APNs reports as `BadDeviceToken`/`Unregistered`. A sandbox token sent to the
  production gateway (or vice versa) fails that way; use the `environment` field.
- Register/unregister go through the same request helper as other writes, so they also carry `x-buzz-triage: 1`.

## Installer notes

- The App ID `au.net.x.hive2pad` needs the Push Notifications capability and the provisioning
  profile must include it. Xcode automatic signing enables
  this when the entitlement is present; check the first device build.
- `development` entitlement + Debug build = sandbox APNs, which is how we install. Archive/distribution
  signing swaps in the production value and release builds register as `production`.
- The simulator has no APNs token; the code path is exercised only on a real device.

## Settle / Snooze buttons (2026-10-11)

Thread alerts carry `aps.category = "HIVE_THREAD"` plus `lastId` and `lastAt` (the message the alert is about). The app registers that category with two background actions, **Settle** (settles up to `lastId`, so a newer reply stays open) and **Snooze 1 hour**. They run without opening the app and also appear on a paired Apple Watch.
