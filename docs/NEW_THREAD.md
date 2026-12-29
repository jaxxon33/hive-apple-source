# Open a new Hive 2 thread from another app

Hive 2 on iPhone and iPad (`Hive2Pad`) registers the custom URL scheme `hive2`.
The Needs-you widget already uses `hive2://thread/<rootId>`. The same scheme
opens a new thread composer:

```
hive2://new-thread?channel=general&agent=Ada
```

`agent` is optional and must be percent-encoded. Matching ignores case.

```
hive2://new-thread?channel=general&agent=Quill-Pro
hive2://new-thread?channel=general&agent=bee
hive2://new-thread?channel=general&agent=box-pro
```

The scheme is `hive2` (not `hive`). The path and query are `new-thread`,
`channel`, and `agent`. This is a custom scheme, so it needs no associated
domain. Thread links also have an https form: see [THREAD_LINKS.md](THREAD_LINKS.md).

## What opens

- The project is the channel whose name equals `channel`, ignoring case.
  A leading `#` is ignored. A direct message with the same name is not used.
- The agent is tagged when `agent` equals one member of that project: the
  member label (the `@` name, hive-api's display name), the agent slug
  (`buzz-acp-<name>.env`), the directory display name, or the 64-character
  hex pubkey. `Pro` matches an agent named Pro and does not match
  Quill-Pro. Two members with the same handle open the composer with
  nobody tagged.
- An unknown agent still opens the new thread in that project, with nobody
  tagged. An unknown project leaves the app where it is.
- The link waits until the device is paired and first-owner setup has
  finished, including when the app was not running. It applies on a cold
  launch and when Hive 2 is already open.

Try it on a booted simulator:

```
xcrun simctl openurl booted 'hive2://new-thread?channel=general&agent=Ada'
```

Mac, Apple TV, and the Linux app do not register this scheme.
