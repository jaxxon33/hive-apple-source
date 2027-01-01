# Hive for Apple platforms

Hive 2 is a SwiftUI client for iPhone, iPad, Mac, Apple TV and Apple Watch.
It reads Hive state and pairs devices through
[hive-api](https://github.com/jaxxon33/hive-api-oss). Clients with a signing
identity send events directly to the Block Buzz relay. Run the backend with
[hive-server](https://github.com/jaxxon33/hive-server-oss) or use an existing
Hive installation.

## Build and run

Open the committed `Hive2.xcodeproj` in Xcode. Use Xcode 27.2 or newer with
the SDK and simulator runtime for the selected platform. The Swift package
versions are pinned in the project.

Choose **Hive2Pad** and an iPhone or iPad simulator. For an unsigned build:

```sh
xcodebuild -project Hive2.xcodeproj -scheme Hive2Pad -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Use the simulator build above to inspect the app. First-owner setup and
message signing require a build with Keychain entitlements. To test those
flows, use a signed device build with the signing configuration below.

Choose **Hive2Mac**, **Hive2TV** or **Hive2Watch** for the other targets.
The Watch app is embedded in the iOS app archive. To build for hardware,
select your signing team and register bundle IDs, app groups and Keychain
access groups consistently for the app and its embedded targets.

On first launch, enter the HTTPS address of your Hive server in Settings.
Follow the server guide to verify the installation identity, set up the
first owner and send your first message.

## Test

The UI tests need local test servers. Start them in a second terminal and
leave them running:

```sh
scripts/start-test-servers.sh
```

Without them, the tests stall at the first UI test. Then run the **Hive2Pad**
scheme's test action against an available iOS simulator. For signed
macOS UI tests, use **Hive2MacUITestHost** to keep the fixture's state
and Keychain namespace separate from the installed app.

When editing `project-hive2.yml`, run `xcodegen generate --spec project-hive2.yml`
and review and commit the generated project diff. The separate `project.yml`
defines the legacy HivePad and HiveTV schemes.

See [PRIVACY.md](PRIVACY.md) for what the app does with your data.

Apple development happens here. Xcode Cloud archives the `Hive2Pad` scheme
from `main` for Internal TestFlight. See [XCODE_CLOUD.md](XCODE_CLOUD.md) for
the maintainer workflow. The [Linux client](https://github.com/jaxxon33/hive-linux-oss)
uses the same Hive server.

## Link to a thread from another app

`https://x.net.au/hive/thread/<rootId>` opens that thread in Hive 2 on iPhone and iPad, and a small "Open in Hive" page where the app is missing. `hive2://thread/<rootId>` still works. See [docs/THREAD_LINKS.md](docs/THREAD_LINKS.md).

## Open a new thread from another app

Hive 2 on iPhone and iPad opens a new thread from `hive2://new-thread?channel=general&agent=Ada` (the handle is percent-encoded). The agent is tagged when that handle matches one member of the project. See [docs/NEW_THREAD.md](docs/NEW_THREAD.md).
