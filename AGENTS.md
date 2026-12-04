# Hive Apple development

Use an isolated Git worktree. Follow [README.md](README.md) for local builds and
tests and [XCODE_CLOUD.md](XCODE_CLOUD.md) for TestFlight releases. Commit the
shared Xcode project and schemes when changing their XcodeGen specification.

Preserve the API contracts shared with the Linux client. Use the isolated
Hive2MacUITestHost scheme for signed macOS UI fixtures so the tests keep
their own state and Keychain namespace.
