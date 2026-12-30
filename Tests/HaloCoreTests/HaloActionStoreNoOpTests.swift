import Combine
import XCTest
@testable import HaloCore

@MainActor
final class HaloActionStoreNoOpTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    @MainActor
    private final class WriteCounter {
        var value = 0
    }

    private func observeDefaultsWrites(
        on defaults: UserDefaults,
        counter: WriteCounter
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                counter.value += 1
            }
        }
    }

    // MARK: - setActions / updateAction no-op guards

    func test_setActions_noOpWritesEmitZeroNotificationsAndSkipUserDefaults() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let actionA = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let actionB = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        prefs.setActions([actionA, actionB], forBundleID: "com.apple.Finder")

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // 1. Identical actions on exact key.
        prefs.setActions([actionA, actionB], forBundleID: "com.apple.Finder")
        // 2. Identical actions on whitespace-padded same bundle key.
        prefs.setActions([actionA, actionB], forBundleID: "  com.apple.Finder \n\t ")
        // 3. Clearing an absent bundle ID.
        prefs.setActions([], forBundleID: "com.example.absent")
        prefs.setActions([], forBundleID: "  com.example.absent ")
        // 4. Unchanged updateAction by ID and by index.
        XCTAssertTrue(prefs.updateAction(actionA, forBundleID: "com.apple.Finder"))
        XCTAssertTrue(prefs.updateAction(actionB, forBundleID: " com.apple.Finder "))
        prefs.updateAction(actionA, at: 0, forBundleID: "com.apple.Finder")

        XCTAssertEqual(willChangeCount, 0)
        XCTAssertEqual(defaultsWriteCounter.value, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [actionA, actionB])
    }

    func test_setActions_actualMutationsAndDuplicateIDDedupEmitOnceAndPersist() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let actionA = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let actionB = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        prefs.setActions([actionA, actionB], forBundleID: "com.apple.Finder")

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // 1. Label change emits once and persists.
        var editedLabel = actionA
        editedLabel.label = "Downloads Folder"
        prefs.setActions([editedLabel, actionB], forBundleID: "com.apple.Finder")
        XCTAssertEqual(willChangeCount, 1)
        XCTAssertEqual(defaultsWriteCounter.value, 1)

        // 2. Payload change via updateAction emits once and persists.
        var editedPayload = actionB
        editedPayload.payload = "https://developer.apple.com"
        XCTAssertTrue(prefs.updateAction(editedPayload, forBundleID: "com.apple.Finder"))
        XCTAssertEqual(willChangeCount, 2)
        XCTAssertEqual(defaultsWriteCounter.value, 2)

        // 3. Order change emits once and persists.
        prefs.setActions([editedPayload, editedLabel], forBundleID: "com.apple.Finder")
        XCTAssertEqual(willChangeCount, 3)
        XCTAssertEqual(defaultsWriteCounter.value, 3)

        // 4. Duplicate-ID deduplication mints a fresh UUID (next != previous), emits once, and persists.
        let dupSecond = HaloAction(
            id: editedPayload.id,
            label: editedLabel.label,
            kind: editedLabel.kind,
            payload: editedLabel.payload
        )
        prefs.setActions([editedPayload, dupSecond], forBundleID: "com.apple.Finder")
        XCTAssertEqual(willChangeCount, 4)
        XCTAssertEqual(defaultsWriteCounter.value, 4)

        let stored = prefs.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(stored[0].id, editedPayload.id)
        XCTAssertNotEqual(stored[1].id, editedPayload.id)
        XCTAssertNotEqual(stored[1].id, editedLabel.id)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), stored)
    }

    // MARK: - whitelistedBundleIDs no-op guards

    func test_whitelistedBundleIDs_noOpWritesEmitZeroNotificationsAndSkipUserDefaults() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // Empty -> empty and whitespace-only -> empty are strict no-ops.
        prefs.whitelistedBundleIDs = []
        prefs.whitelistedBundleIDs = ["", "   ", "\n\t"]
        XCTAssertEqual(willChangeCount, 0)
        XCTAssertEqual(defaultsWriteCounter.value, 0)
        XCTAssertNil(defaults.data(forKey: AppPreferences.Keys.whitelist))

        // Populate whitelist (real change -> 1 notification, 1 write).
        prefs.whitelistedBundleIDs = ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        XCTAssertEqual(willChangeCount, 1)
        XCTAssertEqual(defaultsWriteCounter.value, 1)

        // Equivalent lists (exact, whitespace-padded, duplicates, blanks) are strict no-ops.
        prefs.whitelistedBundleIDs = ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        prefs.whitelistedBundleIDs = [
            "  com.apple.dt.Xcode \n",
            "",
            "com.apple.dt.Xcode",
            "\tcom.microsoft.VSCode  ",
            "   ",
            "com.microsoft.VSCode",
        ]
        XCTAssertEqual(willChangeCount, 1)
        XCTAssertEqual(defaultsWriteCounter.value, 1)
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.dt.Xcode", "com.microsoft.VSCode"])
    }

    func test_whitelistedBundleIDs_additionsRemovalsAndReordersEmitOnceAndPersist() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // Addition.
        prefs.whitelistedBundleIDs = ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        XCTAssertEqual(willChangeCount, 1)
        XCTAssertEqual(defaultsWriteCounter.value, 1)

        // Reorder.
        prefs.whitelistedBundleIDs = ["com.microsoft.VSCode", "com.apple.dt.Xcode"]
        XCTAssertEqual(willChangeCount, 2)
        XCTAssertEqual(defaultsWriteCounter.value, 2)

        // Another addition.
        prefs.whitelistedBundleIDs = ["com.microsoft.VSCode", "com.apple.dt.Xcode", "com.figma.Desktop"]
        XCTAssertEqual(willChangeCount, 3)
        XCTAssertEqual(defaultsWriteCounter.value, 3)

        // Removal.
        prefs.whitelistedBundleIDs = ["com.microsoft.VSCode", "com.figma.Desktop"]
        XCTAssertEqual(willChangeCount, 4)
        XCTAssertEqual(defaultsWriteCounter.value, 4)
        XCTAssertEqual(
            try? JSONDecoder().decode([String].self, from: defaults.data(forKey: AppPreferences.Keys.whitelist) ?? Data()),
            ["com.microsoft.VSCode", "com.figma.Desktop"]
        )

        // Clear to empty (non-empty -> empty emits once and persists).
        prefs.whitelistedBundleIDs = []
        XCTAssertEqual(willChangeCount, 5)
        XCTAssertEqual(defaultsWriteCounter.value, 5)
        // Repeating empty -> empty stays a no-op.
        prefs.whitelistedBundleIDs = []
        XCTAssertEqual(willChangeCount, 5)
        XCTAssertEqual(defaultsWriteCounter.value, 5)

        let reloadedAfterClear = AppPreferences(defaults: defaults)
        XCTAssertTrue(reloadedAfterClear.whitelistedBundleIDs.isEmpty)
    }
}
