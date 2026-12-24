import XCTest
import SwiftUI
import HaloCore
import HaloUI

final class StudioGeometryTests: XCTestCase {
    func testSilhouettesKeepEveryIconCenterInsideItsOwnSector() {
        let rect = CGRect(x: 0, y: 0, width: 380, height: 380)
        for count in 1...12 {
            for shape in StudioTheme.Shape.allCases {
                var theme = StudioTheme()
                theme.shape = shape
                for i in 0..<count {
                    let slot = RadialGeometry.center(of: i, sectorCount: count, radius: 114)
                    let point = CGPoint(x: rect.midX + slot.x, y: rect.midY - slot.y)
                    let path = StudioSector(index: i, count: count, theme: theme, length: 0.84).path(in: rect)
                    XCTAssertTrue(path.contains(point), "\(shape) \(i) of \(count)")
                    XCTAssertEqual(RadialGeometry.sectorIndex(forGestureLocation: point, panelScale: 1, totalDiameter: 380,
                                                             sectorCount: count, innerRadius: 56, outerRadius: 190), i)
                }
            }
        }
    }

    func testHandlesRoundTripAndClampWhenDraggedOutside() {
        let handles = StudioHandleGeometry(size: CGSize(width: 250, height: 166))
        for shape in [StudioTheme.Shape.leaf, .petal] {
            var theme = StudioTheme()
            theme.shape = shape
            for kind in [StudioHandleGeometry.Handle.edge, .shoulder] {
                let location = handles.point(kind, theme: theme)
                let result = handles.update(kind, location: location, theme: theme)
                XCTAssertEqual(result.curve, theme.curve, accuracy: 0.002)
                XCTAssertEqual(result.shoulder, theme.shoulder, accuracy: 0.002)
                XCTAssertNoThrow(try handles.update(kind, location: .zero, theme: theme).validated())
            }
        }
    }

    func testWidgetAvoidsWheelAndOtherWidgetsOrHides() throws {
        let frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        let wheel = CGRect(x: 210, y: 50, width: 480, height: 500)
        let size = CGSize(width: 158, height: 64)
        let item = StudioTheme.Widget(x: 0.5, y: 0.5)
        let first = try XCTUnwrap(StudioGeometry.widget(item, size: size, in: frame, avoiding: [wheel]))
        let second = try XCTUnwrap(StudioGeometry.widget(item, size: size, in: frame, avoiding: [wheel, first]))
        XCTAssertFalse(first.intersects(second) || first.intersects(wheel) || second.intersects(wheel))
        XCTAssertNil(StudioGeometry.widget(item, size: size, in: frame, avoiding: [frame]))
        let moved = StudioGeometry.moved(item, by: CGSize(width: 2000, height: -900), size: size, area: frame.size)
        XCTAssertEqual(moved.x, 1)
        XCTAssertEqual(moved.y, 0)
    }

    @MainActor
    func testLeafDewdropsNeverOverlapIconOrDigitKeyHintAcrossAllSlotCounts() {
        let wheelRadius = HaloUI.Geometry.haloDiameter / 2
        let iconRadius = HaloUI.Geometry.iconRadius
        let iconSize = HaloUI.Geometry.iconSize
        let visibleOuterRadius = HaloUI.Geometry.visibleOuterRadius
        let iconCenterY = -iconRadius
        let iconSafeRadius = iconSize / 2 + 6
        let hintRadius = max(
            visibleOuterRadius - 10,
            iconRadius + iconSize / 2 + 10
        )
        let hintCenterY = -hintRadius
        let hintSafeRadius: CGFloat = 14

        for count in 1...12 {
            for index in 0..<count {
                let drops = StudioGeometry.leafDewdrops(
                    sectorIndex: index,
                    sectorCount: count,
                    wheelRadius: wheelRadius,
                    iconRadius: iconRadius,
                    iconSize: iconSize,
                    hintRadius: hintRadius
                )
                for drop in drops {
                    let distToIcon = hypot(drop.center.x, drop.center.y - iconCenterY)
                    let distToHint = hypot(drop.center.x, drop.center.y - hintCenterY)
                    XCTAssertGreaterThanOrEqual(
                        distToIcon, iconSafeRadius + drop.radius,
                        "Dewdrop overlapped icon at slot \(index)/\(count)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        distToHint, hintSafeRadius + drop.radius,
                        "Dewdrop overlapped digit hint at slot \(index)/\(count)"
                    )
                }
            }
        }
    }

    @MainActor
    func testStudioActivityScopesStatusPerProfile() {
        let activity = StudioActivity()
        let profileA = UUID()
        let profileB = UUID()

        activity.selectProfile(profileA)
        activity.report(.needsInput, tool: "Codex CLI", for: profileA)
        XCTAssertEqual(activity.status, .needsInput)
        XCTAssertEqual(activity.tool, "Codex CLI")
        XCTAssertEqual(activity.entry(for: profileA)?.status, .needsInput)
        XCTAssertNil(activity.entry(for: profileB))

        // Switching to profile B must not leak profile A's pending review status.
        activity.selectProfile(profileB)
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")

        // Marking profile B applied leaves profile A's pending draft intact.
        activity.report(.done, tool: "sd-cli", for: profileB)
        XCTAssertEqual(activity.status, .done)
        XCTAssertEqual(activity.entry(for: profileA)?.status, .needsInput)

        // Switching back to profile A restores profile A's status.
        activity.selectProfile(profileA)
        XCTAssertEqual(activity.status, .needsInput)
        XCTAssertEqual(activity.tool, "Codex CLI")
    }

    @MainActor
    func testProfileSwitchToastAnnouncesAndClearsOnHide() {
        let state = HaloState()
        state.phase = .idle
        state.announceProfileSwitch("Work")
        XCTAssertEqual(state.profileSwitchToast, "Profile: Work")
        state.phase = .hidden
        XCTAssertNil(state.profileSwitchToast)
    }
}
