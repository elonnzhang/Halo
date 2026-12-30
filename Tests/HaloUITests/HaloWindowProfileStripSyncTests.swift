import XCTest
import AppKit
import CoreGraphics
import HaloCore
@testable import HaloUI

final class HaloWindowProfileStripSyncTests: XCTestCase {

    // MARK: - Helpers

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(1.5),
        pollInterval: Duration = .milliseconds(10),
        condition: () -> Bool
    ) async throws -> Bool {
        try Task.checkCancellation()
        if condition() { return true }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: pollInterval)
            if condition() { return true }
        }
        return condition()
    }

    private func rectsMatch(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance
            && abs(lhs.minY - rhs.minY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }

    // MARK: - Policy tests: slotEnvelopeSyncAction

    func test_slotEnvelopeSyncAction_profileStripToggleSyncsBackdropOnlyWhenPresented() {
        // 1 -> 2 pills (false -> true) and 2 -> 1 pills (true -> false) inside fixed envelope:
        // must sync backdrop when presented, and no-op when backdrop is not presented.
        for (prevStrip, nextStrip) in [(false, true), (true, false)] {
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 8,
                    previousHasProfileStrip: prevStrip,
                    nextSlotCount: 8,
                    nextEnvelope: 8,
                    nextHasProfileStrip: nextStrip,
                    isBackdropPresented: true
                ),
                .syncBackdropOnly,
                "profile strip transition \(prevStrip) -> \(nextStrip) with backdrop must sync backdrop"
            )
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 8,
                    previousHasProfileStrip: prevStrip,
                    nextSlotCount: 8,
                    nextEnvelope: 8,
                    nextHasProfileStrip: nextStrip,
                    isBackdropPresented: false
                ),
                .none,
                "profile strip transition \(prevStrip) -> \(nextStrip) without backdrop must no-op"
            )
        }
    }

    func test_slotEnvelopeSyncAction_envelopeChangeTakesPrecedenceOverProfileStripToggle() {
        for backdropPresented in [false, true] {
            for (prevStrip, nextStrip) in [(false, true), (true, false), (false, false), (true, true)] {
                XCTAssertEqual(
                    HaloWindow.slotEnvelopeSyncAction(
                        previousSlotCount: 8,
                        previousEnvelope: 8,
                        previousHasProfileStrip: prevStrip,
                        nextSlotCount: 8,
                        nextEnvelope: 24,
                        nextHasProfileStrip: nextStrip,
                        isBackdropPresented: backdropPresented
                    ),
                    .refitPanelAndBackdrop
                )
                XCTAssertEqual(
                    HaloWindow.slotEnvelopeSyncAction(
                        previousSlotCount: 24,
                        previousEnvelope: 24,
                        previousHasProfileStrip: prevStrip,
                        nextSlotCount: 8,
                        nextEnvelope: 8,
                        nextHasProfileStrip: nextStrip,
                        isBackdropPresented: backdropPresented
                    ),
                    .refitPanelAndBackdrop
                )
            }
        }
    }

    func test_slotEnvelopeSyncAction_unchangedStateAndDefaultArgumentsReturnNone() {
        for backdropPresented in [false, true] {
            for strip in [false, true] {
                XCTAssertEqual(
                    HaloWindow.slotEnvelopeSyncAction(
                        previousSlotCount: 8,
                        previousEnvelope: 24,
                        previousHasProfileStrip: strip,
                        nextSlotCount: 8,
                        nextEnvelope: 24,
                        nextHasProfileStrip: strip,
                        isBackdropPresented: backdropPresented
                    ),
                    .none
                )
            }
            // Backward-compatible 5-argument call defaults both profile-strip flags to false.
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 8,
                    nextSlotCount: 8,
                    nextEnvelope: 8,
                    isBackdropPresented: backdropPresented
                ),
                .none
            )
        }
    }

    // MARK: - Live single-window tests: pre-setFrame ordering & live profilePills backdrop sync

    @MainActor
    func test_liveSingleWindow_preSetFrameGeometryStateOrdering_andProfilePillsBackdropSync() async throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let priorVirtualPointer = ProcessInfo.processInfo.environment["HALO_VIRTUAL_POINTER"]
        setenv("HALO_VIRTUAL_POINTER", "1", 1)
        defer {
            if let priorVirtualPointer {
                setenv("HALO_VIRTUAL_POINTER", priorVirtualPointer, 1)
            } else {
                unsetenv("HALO_VIRTUAL_POINTER")
            }
        }

        // Pin shared layout to defaults for deterministic geometry and restore afterward.
        let sharedPrefs = AppPreferences.shared
        let savedDiameter = sharedPrefs.haloDiameter
        let savedIconSize = sharedPrefs.iconSize
        let savedIconRadius = sharedPrefs.iconRadius
        let savedPanelScale = sharedPrefs.panelScale
        sharedPrefs.resetLayout()
        defer {
            sharedPrefs.haloDiameter = savedDiameter
            sharedPrefs.iconSize = savedIconSize
            sharedPrefs.iconRadius = savedIconRadius
            sharedPrefs.panelScale = savedPanelScale
        }

        let state = HaloState()
        state.slotCount = 8
        state.layoutEnvelopeSlotCount = 8
        let defaultPill = ProfilePill(id: UUID(), name: "Default", tint: nil)
        let secondPill = ProfilePill(id: UUID(), name: "Work", tint: nil)
        state.profilePills = [defaultPill]

        var theme = StudioTheme()
        theme.backdrop = .dim
        state.artwork = StudioArtwork(theme: theme)

        let window = HaloWindow(state: state)
        window.reduceMotionOverride = true
        window.backdrop.reduceMotionOverride = true
        window.panel.animationBehavior = .none
        defer {
            window.dismiss(animated: false)
            window.backdrop.hide(animated: false)
            window.panel.orderOut(nil)
            window.panel.close()
        }

        // 1. Initial summon at screen center with 8-slot single ring.
        let centerAnchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: centerAnchor)
        XCTAssertTrue(window.panel.isVisible)
        XCTAssertTrue(window.isBackdropPresented)

        let previousEdgeAnchor = state.edgeAnchor
        let previousCenter = state.center

        // 2. Observe synchronous NSWindow.didMoveNotification & didResizeNotification while
        //    re-placing to the top-left edge with a larger 24-slot envelope so both frame
        //    origin and size change, edgeAnchor flips to .top, and visibleCanvasBounds updates.
        struct NotificationSnapshot {
            let name: Notification.Name
            let edgeAnchor: SummonEdgeAnchor
            let center: CGPoint
            let visibleCanvasBounds: CGRect?
        }

        var snapshots: [NotificationSnapshot] = []
        let moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: window.panel,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                snapshots.append(NotificationSnapshot(
                    name: NSWindow.didMoveNotification,
                    edgeAnchor: state.edgeAnchor,
                    center: state.center,
                    visibleCanvasBounds: state.visibleCanvasBounds
                ))
            }
        }
        let resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window.panel,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                snapshots.append(NotificationSnapshot(
                    name: NSWindow.didResizeNotification,
                    edgeAnchor: state.edgeAnchor,
                    center: state.center,
                    visibleCanvasBounds: state.visibleCanvasBounds
                ))
            }
        }
        defer {
            NotificationCenter.default.removeObserver(moveObserver)
            NotificationCenter.default.removeObserver(resizeObserver)
        }

        let topEdgeAnchor = CGPoint(
            x: screen.visibleFrame.minX + 10,
            y: screen.visibleFrame.maxY - 10
        )
        state.slotCount = 24
        state.layoutEnvelopeSlotCount = 24

        let targetScale = state.wheelScale
        let targetLayout = RadialGeometry.liveRingLayout(slotCount: 24)
        let expectedPlacement = RadialPanelFrame.placement(
            forAnchor: topEdgeAnchor,
            in: screen.visibleFrame,
            panelSize: targetLayout.totalDiameter * targetScale,
            discSize: targetLayout.discDiameter * targetScale
        )
        let expectedCenter = CGPoint(x: expectedPlacement.frame.midX, y: expectedPlacement.frame.midY)
        let expectedVisibleBounds = HaloWindow.visibleCanvasBounds(
            visibleFrame: screen.visibleFrame,
            panelFrame: expectedPlacement.frame,
            wheelScale: targetScale,
            canvasDiameter: targetLayout.totalDiameter
        )

        XCTAssertNotEqual(expectedPlacement.edgeAnchor, previousEdgeAnchor)
        XCTAssertGreaterThan(hypot(expectedCenter.x - previousCenter.x, expectedCenter.y - previousCenter.y), 10)
        XCTAssertNotNil(expectedVisibleBounds, "top-left edge placement should clip panel canvas overhang")

        window.summon(at: topEdgeAnchor)

        let resizeSnapshots = snapshots.filter { $0.name == NSWindow.didResizeNotification }
        XCTAssertFalse(resizeSnapshots.isEmpty, "expected synchronous didResizeNotification during applyPanelPlacement")

        for snap in snapshots {
            XCTAssertEqual(
                snap.edgeAnchor,
                expectedPlacement.edgeAnchor,
                "\(snap.name.rawValue) must observe updated edgeAnchor before setFrame"
            )
            XCTAssertEqual(
                snap.center.x,
                expectedCenter.x,
                accuracy: 0.5,
                "\(snap.name.rawValue) must observe updated center.x before setFrame"
            )
            XCTAssertEqual(
                snap.center.y,
                expectedCenter.y,
                accuracy: 0.5,
                "\(snap.name.rawValue) must observe updated center.y before setFrame"
            )
            XCTAssertEqual(
                snap.visibleCanvasBounds,
                expectedVisibleBounds,
                "\(snap.name.rawValue) must observe updated visibleCanvasBounds before setFrame"
            )
        }

        // 2b. Pure move (same 24-slot size, top-left -> bottom-right) so AppKit synchronously
        //     fires NSWindow.didMoveNotification and we verify pre-setFrame state there too.
        snapshots.removeAll()
        let bottomEdgeAnchor = CGPoint(
            x: screen.visibleFrame.maxX - 10,
            y: screen.visibleFrame.minY + 10
        )
        let expectedBottomPlacement = RadialPanelFrame.placement(
            forAnchor: bottomEdgeAnchor,
            in: screen.visibleFrame,
            panelSize: targetLayout.totalDiameter * targetScale,
            discSize: targetLayout.discDiameter * targetScale
        )
        let expectedBottomCenter = CGPoint(
            x: expectedBottomPlacement.frame.midX,
            y: expectedBottomPlacement.frame.midY
        )
        let expectedBottomBounds = HaloWindow.visibleCanvasBounds(
            visibleFrame: screen.visibleFrame,
            panelFrame: expectedBottomPlacement.frame,
            wheelScale: targetScale,
            canvasDiameter: targetLayout.totalDiameter
        )
        XCTAssertNotEqual(expectedBottomPlacement.edgeAnchor, expectedPlacement.edgeAnchor)
        XCTAssertGreaterThan(
            hypot(expectedBottomCenter.x - expectedCenter.x, expectedBottomCenter.y - expectedCenter.y),
            10
        )

        window.summon(at: bottomEdgeAnchor)

        let moveSnapshots = snapshots.filter { $0.name == NSWindow.didMoveNotification }
        XCTAssertFalse(moveSnapshots.isEmpty, "expected synchronous didMoveNotification during applyPanelPlacement")

        for snap in snapshots {
            XCTAssertEqual(
                snap.edgeAnchor,
                expectedBottomPlacement.edgeAnchor,
                "\(snap.name.rawValue) must observe updated edgeAnchor before setFrame"
            )
            XCTAssertEqual(
                snap.center.x,
                expectedBottomCenter.x,
                accuracy: 0.5,
                "\(snap.name.rawValue) must observe updated center.x before setFrame"
            )
            XCTAssertEqual(
                snap.center.y,
                expectedBottomCenter.y,
                accuracy: 0.5,
                "\(snap.name.rawValue) must observe updated center.y before setFrame"
            )
            XCTAssertEqual(
                snap.visibleCanvasBounds,
                expectedBottomBounds,
                "\(snap.name.rawValue) must observe updated visibleCanvasBounds before setFrame"
            )
        }

        // 3. On the same visible window, re-summon at center with 8 slots and verify live
        //    profilePills toggles (1 -> 2 -> 1) refresh backdrop.model.reserved without refitting panel.
        state.slotCount = 8
        state.layoutEnvelopeSlotCount = 8
        state.profilePills = [defaultPill]
        window.summon(at: centerAnchor)
        XCTAssertTrue(window.panel.isVisible)
        XCTAssertTrue(window.isBackdropPresented)

        let activeScreen = try XCTUnwrap(
            NSScreen.screens.first { RadialPanelFrame.containsInclusive($0.frame, point: centerAnchor) } ?? screen
        )
        let panelFrame = window.panel.frame

        func expectedBackdropReserved(hasProfileStrip: Bool) -> CGRect {
            let reservedScreen = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: state.slotCount,
                envelopeSlotCount: state.effectiveEnvelopeSlotCount,
                wheelScale: state.wheelScale,
                hasProfileStrip: hasProfileStrip,
                edgeAnchor: state.edgeAnchor,
                visibleBounds: state.visibleCanvasBounds
            )
            return StudioBackdropGeometry(
                wheelFrame: panelFrame,
                reservedFrame: reservedScreen,
                screenFrame: activeScreen.frame,
                visibleFrame: activeScreen.visibleFrame
            ).reserved
        }

        let expectedWithoutStrip = expectedBackdropReserved(hasProfileStrip: false)
        let expectedWithStrip = expectedBackdropReserved(hasProfileStrip: true)
        XCTAssertFalse(
            rectsMatch(expectedWithoutStrip, expectedWithStrip),
            "showing ProfileTabBar must expand StudioBackdropGeometry.reserved"
        )
        XCTAssertTrue(
            rectsMatch(window.backdrop.model.reserved, expectedWithoutStrip),
            "initial 1-pill backdrop reserved rect should exclude ProfileTabBar"
        )

        let frameUpdatesBeforeToggle = window.panelFrameUpdateCount

        // Toggle 1 -> 2 pills while Wheel + Studio backdrop remain visible.
        state.profilePills = [defaultPill, secondPill]
        let syncedToTwo = try await waitUntil {
            self.rectsMatch(window.backdrop.model.reserved, expectedWithStrip)
        }
        XCTAssertTrue(
            syncedToTwo,
            "adding 2nd profile pill while visible must update backdrop.model.reserved to include ProfileTabBar"
        )
        XCTAssertEqual(
            window.panelFrameUpdateCount,
            frameUpdatesBeforeToggle,
            "profile-strip toggle should sync backdrop only without refitting the wheel panel"
        )

        // Toggle 2 -> 1 pill while Wheel + Studio backdrop remain visible.
        state.profilePills = [defaultPill]
        let syncedToOne = try await waitUntil {
            self.rectsMatch(window.backdrop.model.reserved, expectedWithoutStrip)
        }
        XCTAssertTrue(
            syncedToOne,
            "removing 2nd profile pill while visible must shrink backdrop.model.reserved back"
        )
        XCTAssertEqual(
            window.panelFrameUpdateCount,
            frameUpdatesBeforeToggle,
            "removing profile strip should sync backdrop only without refitting the wheel panel"
        )
    }
}
