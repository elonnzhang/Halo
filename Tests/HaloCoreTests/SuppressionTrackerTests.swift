import XCTest
@testable import HaloCore

final class SuppressionTrackerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func test_emptyByDefault() {
        let tracker = SuppressionTracker()
        XCTAssertEqual(tracker.maxEvents, 30)
        XCTAssertNil(tracker.mostRecent)
        XCTAssertEqual(tracker.totalCount, 0)
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 0)
    }

    func test_recordsHotkeyAndDoubleTap() {
        var tracker = SuppressionTracker()
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "com.microsoft.VSCode", trigger: .doubleTap, at: t0.addingTimeInterval(1))
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .doubleTap, at: t0.addingTimeInterval(2))

        XCTAssertEqual(tracker.mostRecent,
                       SuppressionEvent(bundleID: "com.apple.dt.Xcode", trigger: .doubleTap,
                                        timestamp: t0.addingTimeInterval(2)))
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 2)
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 1)
        XCTAssertEqual(tracker.totalCount, 3)
        XCTAssertEqual(tracker.events.map(\.trigger), [.hotkey, .doubleTap, .doubleTap])
    }

    func test_blankBundleIDIgnored() {
        var tracker = SuppressionTracker()
        tracker.record(bundleID: "", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "   ", trigger: .doubleTap, at: t0)
        XCTAssertNil(tracker.mostRecent)
        XCTAssertEqual(tracker.totalCount, 0)
        XCTAssertTrue(tracker.countsByBundleID.isEmpty)
    }

    func test_ringBufferCapKeepsTotals() {
        var tracker = SuppressionTracker(maxEvents: 3)
        for i in 0..<5 {
            tracker.record(bundleID: "app.\(i)", trigger: .hotkey, at: t0.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(tracker.events.count, 3)
        XCTAssertEqual(tracker.events.map(\.bundleID), ["app.2", "app.3", "app.4"])
        XCTAssertEqual(tracker.mostRecent?.bundleID, "app.4")
        // Totals survive trimming.
        XCTAssertEqual(tracker.totalCount, 5)
        XCTAssertEqual(tracker.count(forBundleID: "app.0"), 1)
    }

    func test_defaultCapIs30() {
        var tracker = SuppressionTracker()
        for i in 0..<45 {
            tracker.record(bundleID: "com.example.game", trigger: .doubleTap, at: t0.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(tracker.events.count, 30)
        XCTAssertEqual(tracker.count(forBundleID: "com.example.game"), 45)
    }

    func test_clearBundleIDRemovesOnlyThatApp() {
        var tracker = SuppressionTracker()
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "com.microsoft.VSCode", trigger: .doubleTap, at: t0.addingTimeInterval(1))
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, at: t0.addingTimeInterval(2))

        tracker.clear(bundleID: "com.apple.dt.Xcode")

        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 0)
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 1)
        XCTAssertEqual(tracker.totalCount, 1)
        XCTAssertEqual(tracker.mostRecent?.bundleID, "com.microsoft.VSCode")
        XCTAssertFalse(tracker.events.contains { $0.bundleID == "com.apple.dt.Xcode" })

        // Clearing an unknown app is a no-op.
        let before = tracker
        tracker.clear(bundleID: "com.unknown")
        XCTAssertEqual(tracker, before)
    }

    func test_clearAllResets() {
        var tracker = SuppressionTracker()
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "com.microsoft.VSCode", trigger: .doubleTap, at: t0)
        tracker.clearAll()
        XCTAssertNil(tracker.mostRecent)
        XCTAssertEqual(tracker.totalCount, 0)
        XCTAssertTrue(tracker.countsByBundleID.isEmpty)
        XCTAssertEqual(tracker, SuppressionTracker())
    }

    @MainActor
    func test_monitorForwardsToTracker() {
        let monitor = SuppressionMonitor()
        var publishes = 0
        let sub = monitor.objectWillChange.sink { publishes += 1 }
        defer { sub.cancel() }

        monitor.record(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, at: t0)
        monitor.record(bundleID: "com.microsoft.VSCode", trigger: .doubleTap, at: t0.addingTimeInterval(1))
        XCTAssertEqual(monitor.tracker.totalCount, 2)
        XCTAssertEqual(monitor.tracker.mostRecent?.trigger, .doubleTap)
        XCTAssertEqual(publishes, 2)

        monitor.clear(bundleID: "com.microsoft.VSCode")
        XCTAssertEqual(monitor.tracker.mostRecent?.bundleID, "com.apple.dt.Xcode")
        XCTAssertEqual(monitor.tracker.totalCount, 1)

        monitor.clearAll()
        XCTAssertNil(monitor.tracker.mostRecent)
        XCTAssertEqual(monitor.tracker.totalCount, 0)
    }

    @MainActor
    func test_sharedMonitorIsSingleton() {
        XCTAssertTrue(SuppressionMonitor.shared === SuppressionMonitor.shared)
    }

    func test_pruneKeepingDropsRemovedAppsAndPreservesKept() {
        var tracker = SuppressionTracker()
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "com.microsoft.VSCode", trigger: .doubleTap, at: t0.addingTimeInterval(1))
        tracker.record(bundleID: "com.figma.Desktop", trigger: .hotkey, at: t0.addingTimeInterval(2))

        tracker.prune(keeping: ["com.apple.dt.Xcode"])
        XCTAssertEqual(tracker.totalCount, 1)
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 1)
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 0)
        XCTAssertEqual(tracker.count(forBundleID: "com.figma.Desktop"), 0)
        XCTAssertEqual(tracker.mostRecent?.bundleID, "com.apple.dt.Xcode")
    }

    func test_countAndClear_trimWhitespaceAndNewlines() {
        var tracker = SuppressionTracker()
        tracker.record(bundleID: "  com.apple.dt.Xcode\n", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "\tcom.microsoft.VSCode ", trigger: .doubleTap, at: t0.addingTimeInterval(1))

        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 1)
        XCTAssertEqual(tracker.count(forBundleID: " \tcom.apple.dt.Xcode\n "), 1)
        XCTAssertEqual(tracker.count(forBundleID: "   \n"), 0)

        tracker.clear(bundleID: " \ncom.apple.dt.Xcode\t ")
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 0)
        XCTAssertEqual(tracker.totalCount, 1)
        XCTAssertEqual(tracker.mostRecent?.bundleID, "com.microsoft.VSCode")

        // Blank clear is a no-op.
        let before = tracker
        tracker.clear(bundleID: "  \n\t ")
        XCTAssertEqual(tracker, before)
    }

    @MainActor
    func test_monitorClear_trimsWhitespaceAndNewlines() {
        let monitor = SuppressionMonitor()
        monitor.record(bundleID: "com.microsoft.VSCode", trigger: .doubleTap, at: t0)
        monitor.clear(bundleID: "  com.microsoft.VSCode\n ")
        XCTAssertEqual(monitor.tracker.totalCount, 0)
        XCTAssertNil(monitor.tracker.mostRecent)
    }
}
