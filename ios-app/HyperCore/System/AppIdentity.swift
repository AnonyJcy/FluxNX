/// Stable app identity, independent of a signing tool's bundle ID suffix or an exported game's title.
enum AppIdentity {
    static let appName = "Switch Play"
    static let bundleID = "io.github.anonyjcy.fluxnx"
    static let archiveType = bundleID + ".switch-archive"
}
