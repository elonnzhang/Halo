import XCTest

extension XCTestCase {
    /// An empty `UserDefaults` suite owned by the current test.
    ///
    /// The suite is named by an absolute path in the temp directory, so its
    /// plist never lands in `~/Library/Preferences`. A plain suite name
    /// leaks one file per test there: `cfprefsd` writes it asynchronously,
    /// after any teardown could delete it.
    func makeIsolatedDefaults() -> UserDefaults {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("HaloTests-Defaults", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = dir.appendingPathComponent(UUID().uuidString).path
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock {
            try? FileManager.default.removeItem(atPath: suite + ".plist")
        }
        return defaults
    }
}
