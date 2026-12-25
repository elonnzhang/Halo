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
}
