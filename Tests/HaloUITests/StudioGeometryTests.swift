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

    func testContourHandlesRoundTripStayApartAndInsidePreviewAcrossFullRange() {
        let previewSizes = [CGSize(width: 250, height: 166), CGSize(width: 288, height: 152)]
        let extremes = [0.0, 0.5, 1.0]
        let handleDiameter: CGFloat = 16
        for size in previewSizes {
            let handles = StudioHandleGeometry(size: size)
            let canvas = CGRect(origin: .zero, size: size)
            let outsideDrags = [
                CGPoint(x: -400, y: -400),
                CGPoint(x: size.width * 3, y: -400),
                handles.center,
            ]
            for shape in [StudioTheme.Shape.leaf, .petal] {
                for curve in extremes {
                    for shoulder in extremes {
                        var theme = StudioTheme()
                        theme.shape = shape
                        theme.curve = curve
                        theme.shoulder = shoulder
                        let label = "\(shape) curve=\(curve) shoulder=\(shoulder) size=\(size)"

                        let edge = handles.point(.edge, theme: theme)
                        let shoulderPoint = handles.point(.shoulder, theme: theme)
                        XCTAssertTrue(canvas.contains(edge), "Edge handle left preview: \(label)")
                        XCTAssertTrue(canvas.contains(shoulderPoint), "Shoulder handle left preview: \(label)")
                        XCTAssertGreaterThanOrEqual(
                            hypot(edge.x - shoulderPoint.x, edge.y - shoulderPoint.y),
                            handleDiameter,
                            "Handles overlap: \(label)"
                        )

                        for kind in [StudioHandleGeometry.Handle.edge, .shoulder] {
                            let result = handles.update(kind, location: handles.point(kind, theme: theme), theme: theme)
                            XCTAssertEqual(result.curve, curve, accuracy: 0.002, "\(kind) round trip: \(label)")
                            XCTAssertEqual(result.shoulder, shoulder, accuracy: 0.002, "\(kind) round trip: \(label)")
                            for drag in outsideDrags {
                                XCTAssertNoThrow(
                                    try handles.update(kind, location: drag, theme: theme).validated(),
                                    "\(kind) drag to \(drag): \(label)"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func testContourOutlinesKeepIconCentersInsideWhenShortenedOrDeformedOnEveryRingLayout() {
        for (slotCount, ringCount) in [(12, 1), (20, 2), (36, 3)] {
            let layout = RadialGeometry.ringLayout(
                slotCount: slotCount,
                baseDiscDiameter: 380,
                baseTotalDiameter: 660,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 114
            )
            XCTAssertEqual(layout.rings.count, ringCount, "Unexpected ring count for \(slotCount) slots")
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let discRadius = layout.discDiameter / 2

            for shape in [StudioTheme.Shape.leaf, .petal] {
                for curve in [0.0, 1.0] {
                    for shoulder in [0.0, 1.0] {
                        var theme = StudioTheme()
                        theme.shape = shape
                        theme.curve = curve
                        theme.shoulder = shoulder
                        for length in [0.84, 1.02] {
                            for ring in layout.rings {
                                for localIndex in 0..<ring.count {
                                    let iconRadius = Double(ring.iconRadius / discRadius)
                                    let sector = layout.isMultiRing
                                        ? StudioSector(
                                            index: localIndex,
                                            count: ring.count,
                                            theme: theme,
                                            length: length,
                                            iconRadius: iconRadius,
                                            innerRadiusFraction: Double(ring.innerRadius / discRadius),
                                            outerRadiusFraction: Double(ring.outerRadius / discRadius),
                                            gapDegrees: ring.gapDegrees
                                        )
                                        : StudioSector(
                                            index: localIndex,
                                            count: ring.count,
                                            theme: theme,
                                            length: length,
                                            iconRadius: iconRadius
                                        )
                                    let offset = RadialGeometry.center(
                                        of: localIndex,
                                        sectorCount: ring.count,
                                        radius: ring.iconRadius
                                    )
                                    let iconCenter = CGPoint(x: rect.midX + offset.x, y: rect.midY - offset.y)
                                    XCTAssertTrue(
                                        sector.path(in: rect).contains(iconCenter),
                                        "\(shape) curve=\(curve) shoulder=\(shoulder) length=\(length) N=\(slotCount) ring=\(ring.ringIndex) slot=\(localIndex)"
                                    )
                                }
                            }
                        }
                    }
                }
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

    func testHandleUpdateClampsToUnitRangeForExtremeOutOfBoundsDrags() {
        let handles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let extremeLocations = [
            CGPoint(x: -10_000, y: -10_000),
            CGPoint(x: 10_000, y: -10_000),
            CGPoint(x: -10_000, y: 10_000),
            CGPoint(x: 10_000, y: 10_000),
            CGPoint(x: 0, y: -1_000_000),
            handles.center,
            .zero,
        ]
        for shape in [StudioTheme.Shape.leaf, .petal] {
            var base = StudioTheme()
            base.shape = shape
            base.curve = 0.42
            base.shoulder = 0.63

            for location in extremeLocations {
                let edgeResult = handles.update(.edge, location: location, theme: base)
                XCTAssertTrue(edgeResult.curve.isFinite)
                XCTAssertTrue((0.0...1.0).contains(edgeResult.curve), "\(shape) edge out of bounds at \(location)")
                XCTAssertEqual(edgeResult.shoulder, base.shoulder, "Edge drag must not alter shoulder")
                XCTAssertNoThrow(try edgeResult.validated())

                let shoulderResult = handles.update(.shoulder, location: location, theme: base)
                XCTAssertTrue(shoulderResult.shoulder.isFinite)
                XCTAssertTrue((0.0...1.0).contains(shoulderResult.shoulder), "\(shape) shoulder out of bounds at \(location)")
                XCTAssertEqual(shoulderResult.curve, base.curve, "Shoulder drag must not alter curve")
                XCTAssertNoThrow(try shoulderResult.validated())
            }

            // Extreme far-out vs center drags converge to opposite ends of 0...1.
            let farEdge = handles.update(.edge, location: CGPoint(x: 10_000, y: -10_000), theme: base)
            let centerEdge = handles.update(.edge, location: handles.center, theme: base)
            XCTAssertEqual(farEdge.curve, 0.0, accuracy: 0.002, "\(shape) far edge drag should approach 0")
            XCTAssertEqual(centerEdge.curve, 1.0, accuracy: 0.002, "\(shape) center edge drag should approach 1")

            let farShoulder = handles.update(.shoulder, location: CGPoint(x: 10_000, y: -10_000), theme: base)
            let centerShoulder = handles.update(.shoulder, location: handles.center, theme: base)
            XCTAssertEqual(farShoulder.shoulder, 1.0, accuracy: 0.002, "\(shape) far shoulder drag should approach 1")
            XCTAssertEqual(centerShoulder.shoulder, 0.0, accuracy: 0.002, "\(shape) center shoulder drag should approach 0")
        }
    }

    func testHandleRoundTripPointToUpdateStability() {
        let handles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let samples = [0.0, 0.25, 0.5, 0.75, 1.0]
        for shape in [StudioTheme.Shape.leaf, .petal] {
            for curve in samples {
                for shoulder in samples {
                    var theme = StudioTheme()
                    theme.shape = shape
                    theme.curve = curve
                    theme.shoulder = shoulder

                    for kind in [StudioHandleGeometry.Handle.edge, .shoulder] {
                        let p1 = handles.point(kind, theme: theme)
                        let first = handles.update(kind, location: p1, theme: theme)
                        let p2 = handles.point(kind, theme: first)
                        let second = handles.update(kind, location: p2, theme: first)

                        XCTAssertEqual(first.curve, curve, accuracy: 0.002, "\(shape) \(kind) pass 1 curve")
                        XCTAssertEqual(first.shoulder, shoulder, accuracy: 0.002, "\(shape) \(kind) pass 1 shoulder")
                        XCTAssertEqual(second.curve, first.curve, accuracy: 0.002, "\(shape) \(kind) pass 2 curve stability")
                        XCTAssertEqual(second.shoulder, first.shoulder, accuracy: 0.002, "\(shape) \(kind) pass 2 shoulder stability")
                    }
                }
            }
        }
    }

    func testHandleGeometryZeroAndTinyCanvasSafety() {
        for size in [CGSize.zero, CGSize(width: 10, height: 10), CGSize(width: 100, height: 16)] {
            let handles = StudioHandleGeometry(size: size)
            for shape in [StudioTheme.Shape.leaf, .petal] {
                var theme = StudioTheme()
                theme.shape = shape
                theme.curve = 0.35
                theme.shoulder = 0.7
                for kind in [StudioHandleGeometry.Handle.edge, .shoulder] {
                    let pt = handles.point(kind, theme: theme)
                    XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "Non-finite point for \(shape) \(kind) size=\(size)")
                    for location in [CGPoint.zero, handles.center, CGPoint(x: 500, y: -500)] {
                        let updated = handles.update(kind, location: location, theme: theme)
                        XCTAssertTrue(updated.curve.isFinite && (0.0...1.0).contains(updated.curve))
                        XCTAssertTrue(updated.shoulder.isFinite && (0.0...1.0).contains(updated.shoulder))
                        XCTAssertNoThrow(try updated.validated())
                    }
                }
            }
        }
    }
}
