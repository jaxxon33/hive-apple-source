/// Source revision and optional migration setting for signed releases.
enum BuildInfo {
    static let stamp = "hive-build-dev"

    /// The short commit, or "dev" for local builds.
    static var commit: String { String(stamp.dropFirst("hive-build-".count).prefix(12)) }
}
