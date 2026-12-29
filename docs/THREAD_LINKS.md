# Link to a Hive thread

```
https://x.net.au/hive/thread/<rootId>
```

`<rootId>` is the thread's 64-character hex id. Use this form anywhere outside
Hive: most apps only make `https` links tappable. `hive2://thread/<rootId>`
opens the same thread and is still what the widget uses.

## What opens

- **iPhone and iPad with Hive 2:** the thread, on a cold launch or when Hive is
  already open. Settled threads that have left the list open too.
- **Hive missing, or an app that shows links in its own browser:** a page with
  an **Open in Hive** button, which uses `hive2://`.
- **A thread link tapped inside Hive (iPhone, iPad, Mac):** stays in Hive.

The link carries only the thread id. Reading the thread still needs a device
paired with the Hive server that holds it.

## How it is wired

- The app claims `applinks:x.net.au` in `Resources/Hive2Pad.entitlements`. The
  App ID needs the Associated Domains capability.
- `https://x.net.au/.well-known/apple-app-site-association` names
  `3H4XLSNGXX.au.net.x.hive2pad` for `/hive/thread/*`. The site must serve it
  with status 200, no redirect and no bot check. Apple fetches it through its
  own cache: `https://app-site-association.cdn-apple.com/a/v1/x.net.au`.
- `NeedsYouLink` reads both forms. A fork that ships under its own bundle ID
  needs its own domain in the entitlement and in `NeedsYouLink.webHost`.

iOS reads the site file when the app is installed or updated, so publish the
file before shipping the app build.
