import XCTest
import SwiftUI
import HaloCore
@testable import HaloUI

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

    func testHandleGeometryClampsTinyDiameterAndIgnoresNonFiniteInputs() {
        let degenerateSizes = [
            CGSize.zero,
            CGSize(width: 10, height: 10),
            CGSize(width: 100, height: 16),
            CGSize(width: -40, height: -20),
            CGSize(width: CGFloat.nan, height: 160),
            CGSize(width: 240, height: CGFloat.nan),
            CGSize(width: CGFloat.infinity, height: CGFloat.infinity),
            CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity),
        ]
        var base = StudioTheme()
        base.shape = .petal
        base.curve = 0.37
        base.shoulder = 0.68

        for size in degenerateSizes {
            let handles = StudioHandleGeometry(size: size)
            XCTAssertTrue(handles.diameter.isFinite)
            XCTAssertGreaterThanOrEqual(handles.diameter, 0, "diameter must never be negative for size=\(size)")
            XCTAssertTrue(handles.center.x.isFinite && handles.center.y.isFinite)
            for kind in [StudioHandleGeometry.Handle.edge, .shoulder] {
                let pt = handles.point(kind, theme: base)
                XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
                if handles.diameter == 0 {
                    let unchanged = handles.update(kind, location: CGPoint(x: 50, y: 50), theme: base)
                    XCTAssertEqual(unchanged, base, "zero-diameter canvas must leave theme unchanged")
                }
            }
        }

        let validHandles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let badLocations = [
            CGPoint(x: CGFloat.nan, y: 40),
            CGPoint(x: 40, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 40),
            CGPoint(x: 40, y: -CGFloat.infinity),
            CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
        ]
        for shape in [StudioTheme.Shape.leaf, .petal] {
            var theme = base
            theme.shape = shape
            for kind in [StudioHandleGeometry.Handle.edge, .shoulder] {
                for location in badLocations {
                    let result = validHandles.update(kind, location: location, theme: theme)
                    XCTAssertEqual(result, theme, "non-finite drag \(location) must leave theme unchanged")
                }
            }
        }
    }

    func testCropGuardsDegenerateSizesAndSanitizesNonFiniteAlignment() {
        let validImage = CGSize(width: 400, height: 200)
        let validSize = CGSize(width: 200, height: 200)

        let badSizes = [
            CGSize.zero,
            CGSize(width: 0, height: 100),
            CGSize(width: 100, height: 0),
            CGSize(width: -100, height: 100),
            CGSize(width: 100, height: -100),
            CGSize(width: CGFloat.nan, height: 100),
            CGSize(width: 100, height: CGFloat.nan),
            CGSize(width: CGFloat.infinity, height: 100),
            CGSize(width: 100, height: -CGFloat.infinity),
        ]
        for bad in badSizes {
            XCTAssertEqual(StudioGeometry.crop(image: bad, in: validSize, x: 0.5, y: 0.5), .zero)
            XCTAssertEqual(StudioGeometry.crop(image: validImage, in: bad, x: 0.5, y: 0.5), .zero)
        }

        let centered = StudioGeometry.crop(image: validImage, in: validSize, x: 0.5, y: 0.5)
        XCTAssertEqual(centered, CGRect(x: -100, y: 0, width: 400, height: 200))

        for badScalar in [Double.nan, .infinity, -.infinity] {
            let fromBadX = StudioGeometry.crop(image: validImage, in: validSize, x: badScalar, y: 0.5)
            let fromBadY = StudioGeometry.crop(image: validImage, in: validSize, x: 0.5, y: badScalar)
            let fromBadBoth = StudioGeometry.crop(image: validImage, in: validSize, x: badScalar, y: badScalar)
            XCTAssertEqual(fromBadX, centered)
            XCTAssertEqual(fromBadY, centered)
            XCTAssertEqual(fromBadBoth, centered)
        }

        // Finite x/y preserve exact existing behavior.
        XCTAssertEqual(
            StudioGeometry.crop(image: validImage, in: validSize, x: 0.25, y: 0.75),
            CGRect(x: -50, y: 0, width: 400, height: 200)
        )
        XCTAssertEqual(
            StudioGeometry.crop(image: validImage, in: validSize, x: 1.25, y: -0.25),
            CGRect(x: -250, y: 0, width: 400, height: 200)
        )
    }

    func testWidgetAndMovedHardenAgainstNonFiniteAndDegenerateInputs() throws {
        let validArea = CGRect(x: 0, y: 0, width: 900, height: 600)
        let validSize = CGSize(width: 158, height: 64)

        // Degenerate / non-finite widget sizes return nil.
        for badSize in [
            CGSize.zero,
            CGSize(width: -10, height: 64),
            CGSize(width: 158, height: 0),
            CGSize(width: CGFloat.nan, height: 64),
            CGSize(width: 158, height: CGFloat.infinity),
        ] {
            XCTAssertNil(StudioGeometry.widget(StudioTheme.Widget(x: 0.5, y: 0.5), size: badSize, in: validArea, avoiding: []))
        }

        // Degenerate / non-finite areas return nil.
        for badArea in [
            CGRect.null,
            CGRect.infinite,
            CGRect.zero,
            CGRect(x: 0, y: 0, width: -900, height: 600),
            CGRect(x: CGFloat.nan, y: 0, width: 900, height: 600),
            CGRect(x: 0, y: CGFloat.infinity, width: 900, height: 600),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 600),
            CGRect(x: 0, y: 0, width: 900, height: CGFloat.infinity),
        ] {
            XCTAssertNil(StudioGeometry.widget(StudioTheme.Widget(x: 0.5, y: 0.5), size: validSize, in: badArea, avoiding: []))
        }

        // Non-finite widget x/y sanitize to 0.5, and out-of-range finite values clamp to 0...1.
        let expectedCenter = try XCTUnwrap(StudioGeometry.widget(StudioTheme.Widget(x: 0.5, y: 0.5), size: validSize, in: validArea, avoiding: []))
        for badCoord in [Double.nan, .infinity, -.infinity] {
            let placed = try XCTUnwrap(StudioGeometry.widget(StudioTheme.Widget(x: badCoord, y: badCoord), size: validSize, in: validArea, avoiding: []))
            XCTAssertEqual(placed, expectedCenter)
        }
        let clamped = try XCTUnwrap(StudioGeometry.widget(StudioTheme.Widget(x: -5.0, y: 9.0), size: validSize, in: validArea, avoiding: []))
        let expectedCorner = try XCTUnwrap(StudioGeometry.widget(StudioTheme.Widget(x: 0.0, y: 1.0), size: validSize, in: validArea, avoiding: []))
        XCTAssertEqual(clamped, expectedCorner)

        // Degenerate / non-finite / infinite avoiding rects are ignored rather than blocking placement.
        let badObstacles: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100),
            CGRect(x: 0, y: CGFloat.infinity, width: 100, height: 100),
            CGRect(x: 1.2e308, y: 0, width: 1.1e308, height: 100),
        ]
        let placedIgnoringBad = try XCTUnwrap(
            StudioGeometry.widget(StudioTheme.Widget(x: 0.5, y: 0.5), size: validSize, in: validArea, avoiding: badObstacles)
        )
        XCTAssertEqual(placedIgnoringBad, expectedCenter)

        // moved(): NaN/inf drag deltas must never teleport widget to (1, 1).
        let start = StudioTheme.Widget(x: 0.25, y: 0.35)
        for badDelta in [
            CGSize(width: CGFloat.nan, height: CGFloat.nan),
            CGSize(width: CGFloat.infinity, height: -CGFloat.infinity),
            CGSize(width: CGFloat.nan, height: 0),
            CGSize(width: 0, height: CGFloat.infinity),
        ] {
            let result = StudioGeometry.moved(start, by: badDelta, size: validSize, area: validArea.size)
            XCTAssertEqual(result.x, 0.25, accuracy: 0.0001)
            XCTAssertEqual(result.y, 0.35, accuracy: 0.0001)
            XCTAssertTrue(result.x.isFinite && result.y.isFinite)
        }

        // moved(): non-finite start sanitizes to 0.5.
        let fromNaNStart = StudioGeometry.moved(
            StudioTheme.Widget(x: .nan, y: -.infinity),
            by: .zero,
            size: validSize,
            area: validArea.size
        )
        XCTAssertEqual(fromNaNStart.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(fromNaNStart.y, 0.5, accuracy: 0.0001)

        // moved(): non-finite size/area guard prevents NaN or teleporting to (1, 1).
        let withBadArea = StudioGeometry.moved(
            start,
            by: CGSize(width: 100, height: 100),
            size: validSize,
            area: CGSize(width: CGFloat.nan, height: CGFloat.infinity)
        )
        XCTAssertEqual(withBadArea.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(withBadArea.y, 0.35, accuracy: 0.0001)

        let withBadSize = StudioGeometry.moved(
            start,
            by: CGSize(width: 100, height: 100),
            size: CGSize(width: CGFloat.infinity, height: CGFloat.nan),
            area: validArea.size
        )
        XCTAssertEqual(withBadSize.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(withBadSize.y, 0.35, accuracy: 0.0001)
    }

    func testStudioSectorGuardsDegenerateRectsAndNonFiniteParams() {
        let validRect = CGRect(x: 0, y: 0, width: 380, height: 380)
        let badRects = [
            CGRect.zero,
            CGRect.null,
            CGRect.infinite,
            CGRect(x: 10, y: 20, width: 0, height: 100),
            CGRect(x: 10, y: 20, width: 100, height: 0),
            CGRect(x: 10, y: 20, width: -100, height: 100),
            CGRect(x: CGFloat.nan, y: 0, width: 380, height: 380),
            CGRect(x: 0, y: CGFloat.infinity, width: 380, height: 380),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 380),
            CGRect(x: 0, y: 0, width: 380, height: CGFloat.infinity),
        ]

        func assertAllPathPointsFinite(_ path: Path, _ message: String) {
            path.forEach { element in
                let points: [CGPoint]
                switch element {
                case .move(let to), .line(let to):
                    points = [to]
                case .quadCurve(let to, let control):
                    points = [control, to]
                case .curve(let to, let c1, let c2):
                    points = [c1, c2, to]
                case .closeSubpath:
                    points = []
                }
                for pt in points {
                    XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "Non-finite point \(pt): \(message)")
                }
            }
        }

        // 1. Degenerate / non-finite rects produce empty paths and zero-radius finite bubble geometry.
        for shape in StudioTheme.Shape.allCases {
            var theme = StudioTheme()
            theme.shape = shape
            let sectors = [
                StudioSector(index: 0, count: 6, theme: theme),
                StudioSector(index: 1, count: 8, theme: theme, innerRadiusFraction: 0.35, outerRadiusFraction: 0.9, gapDegrees: 1.0),
            ]
            for sector in sectors {
                for rect in badRects {
                    XCTAssertTrue(sector.path(in: rect).isEmpty, "\(shape) annular=\(sector.isAnnular) rect=\(rect) must be empty")
                    let bubble = sector.bubbleGeometry(in: rect)
                    XCTAssertTrue(bubble.center.x.isFinite && bubble.center.y.isFinite)
                    XCTAssertEqual(bubble.radius, 0)
                }
            }
        }

        // 2. Non-finite params via init and via post-init mutation never emit NaN coordinates.
        for shape in StudioTheme.Shape.allCases {
            var badTheme = StudioTheme()
            badTheme.shape = shape
            badTheme.curve = .nan
            badTheme.shoulder = .infinity

            let fromBadInit = StudioSector(
                index: 2,
                count: 0,
                theme: badTheme,
                length: .nan,
                iconRadius: .infinity,
                innerRadiusFraction: .nan,
                outerRadiusFraction: -.infinity,
                gapDegrees: .nan
            )
            assertAllPathPointsFinite(fromBadInit.path(in: validRect), "\(shape) bad init")
            let bubbleFromInit = fromBadInit.bubbleGeometry(in: validRect)
            XCTAssertTrue(bubbleFromInit.center.x.isFinite && bubbleFromInit.center.y.isFinite)
            XCTAssertTrue(bubbleFromInit.radius.isFinite && bubbleFromInit.radius >= 0)
            XCTAssertTrue(fromBadInit.outerFraction(at: .nan).isFinite)
            XCTAssertTrue(fromBadInit.outerFraction(at: .infinity).isFinite)

            // Mutated properties after init (annular and single-ring).
            var mutated = StudioSector(index: 1, count: 6, theme: badTheme)
            mutated.count = 0
            mutated.curve = -.infinity
            mutated.shoulder = .nan
            mutated.length = .infinity
            mutated.iconRadius = .nan
            mutated.innerRadiusFraction = .infinity
            mutated.outerRadiusFraction = .nan
            mutated.gapDegrees = .infinity
            assertAllPathPointsFinite(mutated.path(in: validRect), "\(shape) mutated non-finite")
            let bubbleMutated = mutated.bubbleGeometry(in: validRect)
            XCTAssertTrue(bubbleMutated.center.x.isFinite && bubbleMutated.center.y.isFinite)
            XCTAssertTrue(bubbleMutated.radius.isFinite && bubbleMutated.radius >= 0)

            // Annular sector with post-init mutation of outerRadiusFraction/gapDegrees/length/iconRadius.
            var annularBad = StudioSector(index: 1, count: 8, theme: badTheme, innerRadiusFraction: 0.4, outerRadiusFraction: 0.9, gapDegrees: 1.0)
            annularBad.outerRadiusFraction = .nan
            annularBad.gapDegrees = .nan
            annularBad.length = .nan
            annularBad.iconRadius = -.infinity
            assertAllPathPointsFinite(annularBad.path(in: validRect), "\(shape) annular post-init bad params")
            let bubbleAnnular = annularBad.bubbleGeometry(in: validRect)
            XCTAssertTrue(bubbleAnnular.center.x.isFinite && bubbleAnnular.center.y.isFinite)
            XCTAssertTrue(bubbleAnnular.radius.isFinite && bubbleAnnular.radius >= 0)

            // Huge finite parameters that would overflow CGFloat radius math must never emit NaN points.
            var huge = StudioSector(index: 0, count: 6, theme: badTheme, length: 1e307)
            assertAllPathPointsFinite(huge.path(in: validRect), "\(shape) huge finite length")
            huge.innerRadiusFraction = 1e307
            assertAllPathPointsFinite(huge.path(in: validRect), "\(shape) huge finite innerRadiusFraction")
        }
    }

    func testLeafDewdropsGuardsNonFiniteAndDoubleNegativeInputs() {
        XCTAssertTrue(StudioGeometry.leafDewdrops(
            sectorIndex: 0, sectorCount: 6, wheelRadius: .nan,
            iconRadius: 114, iconSize: 48, hintRadius: 150
        ).isEmpty)
        XCTAssertTrue(StudioGeometry.leafDewdrops(
            sectorIndex: 0, sectorCount: 6, wheelRadius: 190,
            iconRadius: .infinity, iconSize: 48, hintRadius: 150
        ).isEmpty)
        XCTAssertTrue(StudioGeometry.leafDewdrops(
            sectorIndex: 0, sectorCount: 6, wheelRadius: 190,
            iconRadius: 114, iconSize: 48, hintRadius: 150,
            length: .nan
        ).isEmpty)
        // Double-negative (limit < innerRadius and length < 0) must not produce a positive span.
        XCTAssertTrue(StudioGeometry.leafDewdrops(
            sectorIndex: 0, sectorCount: 6, wheelRadius: 190,
            iconRadius: 114, iconSize: 48, hintRadius: 150,
            length: -2.0, innerRadius: 150, outerRadius: 100
        ).isEmpty)
    }

    func testNormalizedWidgetRoundTripsAndPreservesProperties() throws {
        let area = CGRect(x: 12, y: 24, width: 900, height: 600)
        let size = CGSize(width: 166, height: 72)

        for x in [0.0, 0.04, 0.25, 0.5, 0.75, 0.96, 1.0] {
            for y in [0.0, 0.06, 0.35, 0.5, 0.82, 1.0] {
                var base = StudioTheme.Widget(x: x, y: y)
                base.visible = true
                base.scale = 1.25

                let frame = try XCTUnwrap(StudioGeometry.widget(base, size: size, in: area, avoiding: []))
                let normalized = StudioGeometry.normalizedWidget(base, forFrame: frame, in: area)

                XCTAssertEqual(normalized.x, x, accuracy: 1e-12)
                XCTAssertEqual(normalized.y, y, accuracy: 1e-12)
                XCTAssertTrue(normalized.visible)
                XCTAssertEqual(normalized.scale, 1.25)
            }
        }

        // Frames outside inset travel clamp to [0, 1].
        var base = StudioTheme.Widget(x: 0.5, y: 0.5)
        base.visible = true
        base.scale = 0.8
        let farTopLeft = StudioGeometry.normalizedWidget(
            base,
            forFrame: CGRect(x: -500, y: -500, width: size.width, height: size.height),
            in: area
        )
        XCTAssertEqual(farTopLeft.x, 0)
        XCTAssertEqual(farTopLeft.y, 0)
        XCTAssertEqual(farTopLeft.scale, 0.8)

        let farBottomRight = StudioGeometry.normalizedWidget(
            base,
            forFrame: CGRect(x: 5000, y: 5000, width: size.width, height: size.height),
            in: area
        )
        XCTAssertEqual(farBottomRight.x, 1)
        XCTAssertEqual(farBottomRight.y, 1)

        // Exact-fit area (zero travel span) preserves clamped base coordinates without dividing by zero.
        let tightArea = CGRect(x: 0, y: 0, width: size.width + 20, height: size.height + 20)
        let tightFrame = try XCTUnwrap(StudioGeometry.widget(base, size: size, in: tightArea, avoiding: []))
        let tightNormalized = StudioGeometry.normalizedWidget(base, forFrame: tightFrame, in: tightArea)
        XCTAssertEqual(tightNormalized.x, 0.5)
        XCTAssertEqual(tightNormalized.y, 0.5)
    }

    func testNormalizedWidgetReturnsBaseOnDegenerateOrNonFiniteInputs() {
        let validArea = CGRect(x: 0, y: 0, width: 900, height: 600)
        let validFrame = CGRect(x: 100, y: 80, width: 166, height: 72)
        var base = StudioTheme.Widget(x: 0.3, y: 0.4)
        base.visible = true
        base.scale = 1.1

        let badRects: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: 0, y: 0, width: -100, height: 100),
            CGRect(x: 0, y: 0, width: 100, height: 0),
            CGRect(x: CGFloat.nan, y: 0, width: 200, height: 200),
            CGRect(x: 0, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 200),
            CGRect(x: 0, y: 0, width: 200, height: -CGFloat.infinity),
        ]
        for bad in badRects {
            XCTAssertEqual(StudioGeometry.normalizedWidget(base, forFrame: bad, in: validArea), base)
            XCTAssertEqual(StudioGeometry.normalizedWidget(base, forFrame: validFrame, in: bad), base)
        }

        // Area too small to fit frame after 10pt inset returns base unchanged.
        let tooSmallArea = CGRect(x: 0, y: 0, width: 180, height: 80)
        XCTAssertEqual(StudioGeometry.normalizedWidget(base, forFrame: validFrame, in: tooSmallArea), base)
    }

    func testSettledWidgetRelocatesOverlappingWheelCenterAndMatchesRenderedFrame() throws {
        let area = CGRect(x: 0, y: 0, width: 900, height: 600)
        let wheel = CGRect(x: 210, y: 50, width: 480, height: 500)
        let size = CGSize(width: 166, height: 72)

        var centered = StudioTheme.Widget(x: 0.5, y: 0.5)
        centered.visible = true
        centered.scale = 1.2

        // Visible fallback frame is a non-overlapping corner, not the occluded center.
        let rendered = try XCTUnwrap(StudioGeometry.widget(centered, size: size, in: area, avoiding: [wheel]))
        let settled = StudioGeometry.settledWidget(centered, size: size, in: area, avoiding: [wheel])

        XCTAssertEqual(settled.visible, true)
        XCTAssertEqual(settled.scale, 1.2)
        XCTAssertNotEqual(settled.x, 0.5)
        XCTAssertNotEqual(settled.y, 0.5)

        // Persisting `settled` renders back to the exact same frame with no wheel overlap.
        let persistedFrame = try XCTUnwrap(StudioGeometry.widget(settled, size: size, in: area, avoiding: [wheel]))
        XCTAssertEqual(persistedFrame.minX, rendered.minX, accuracy: 1e-9)
        XCTAssertEqual(persistedFrame.minY, rendered.minY, accuracy: 1e-9)
        XCTAssertFalse(persistedFrame.intersects(wheel))

        // Dragging slightly from the fallback-rendered anchor moves smoothly from that corner,
        // never jumping back toward the occluded (0.5, 0.5) center.
        let anchor = StudioGeometry.normalizedWidget(centered, forFrame: rendered, in: area)
        let nudged = StudioGeometry.moved(anchor, by: CGSize(width: 10, height: 0), size: size, area: area.size)
        let nudgedSettled = StudioGeometry.settledWidget(nudged, size: size, in: area, avoiding: [wheel])
        XCTAssertEqual(nudgedSettled.y, anchor.y, accuracy: 1e-9)
        XCTAssertGreaterThan(nudgedSettled.x, anchor.x)
        XCTAssertLessThan(nudgedSettled.x, 0.1)

        // A second widget overlapping both wheel and first widget settles into a distinct non-overlapping corner.
        let secondSettled = StudioGeometry.settledWidget(centered, size: size, in: area, avoiding: [wheel, persistedFrame])
        let secondFrame = try XCTUnwrap(StudioGeometry.widget(secondSettled, size: size, in: area, avoiding: [wheel, persistedFrame]))
        XCTAssertFalse(secondFrame.intersects(wheel))
        XCTAssertFalse(secondFrame.intersects(persistedFrame))

        // Completely occluded area sanitizes non-finite candidate coordinates without crashing.
        let badCandidate = StudioTheme.Widget(x: .nan, y: .infinity)
        let fallbackSettled = StudioGeometry.settledWidget(badCandidate, size: size, in: area, avoiding: [area])
        XCTAssertEqual(fallbackSettled.x, 0.5)
        XCTAssertEqual(fallbackSettled.y, 0.5)
    }

    // MARK: - StudioWidgetDragPolicy (interrupted drag Undo & post-close settlement)

    func testWidgetDragPolicyDistinguishesWidgetAndNonWidgetGesturesOnImmersiveChange() {
        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)
        let agentsKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: false)

        XCTAssertTrue(StudioWidgetDragPolicy.isWidgetMoveGestureKey(clockKey))
        XCTAssertTrue(StudioWidgetDragPolicy.isWidgetMoveGestureKey(agentsKey))
        XCTAssertFalse(StudioWidgetDragPolicy.isWidgetMoveGestureKey(nil))
        XCTAssertFalse(StudioWidgetDragPolicy.isWidgetMoveGestureKey(""))
        XCTAssertFalse(StudioWidgetDragPolicy.isWidgetMoveGestureKey("dim"))
        XCTAssertFalse(StudioWidgetDragPolicy.isWidgetMoveGestureKey("petal-shape-edge"))
        XCTAssertFalse(StudioWidgetDragPolicy.isWidgetMoveGestureKey("move-widget-"))

        // Exiting immersive never ends gestures.
        for key in [nil, "dim", "petal-shape-edge", clockKey, agentsKey] {
            XCTAssertFalse(
                StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                    isImmersive: false,
                    activeGestureKey: key
                )
            )
        }

        // Entering immersive or interruption (miniaturize / system suspend) ends non-widget
        // gestures (sliders, color pickers, petal handles) immediately while keeping widget
        // drag gestures open so interrupted settlement stays one Undo step.
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldEndGestureOnInterruption(activeGestureKey: nil)
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldEndGestureOnInterruption(activeGestureKey: "dim")
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldEndGestureOnInterruption(activeGestureKey: "petal-shape-edge")
        )
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldEndGestureOnInterruption(activeGestureKey: clockKey)
        )
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldEndGestureOnInterruption(activeGestureKey: agentsKey)
        )

        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                isImmersive: true,
                activeGestureKey: nil
            )
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                isImmersive: true,
                activeGestureKey: "dim"
            )
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                isImmersive: true,
                activeGestureKey: "petal-shape-edge"
            )
        )
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                isImmersive: true,
                activeGestureKey: clockKey
            )
        )
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                isImmersive: true,
                activeGestureKey: agentsKey
            )
        )

        // Backward-compatible 2-argument default check.
        XCTAssertTrue(StudioWidgetDragPolicy.isInteractiveMoveEnabled(isImmersive: false, isWindowOpen: true))
        XCTAssertFalse(StudioWidgetDragPolicy.isInteractiveMoveEnabled(isImmersive: true, isWindowOpen: true))
        XCTAssertFalse(StudioWidgetDragPolicy.isInteractiveMoveEnabled(isImmersive: false, isWindowOpen: false))
        XCTAssertFalse(StudioWidgetDragPolicy.isInteractiveMoveEnabled(isImmersive: true, isWindowOpen: false))

        // Exhaustive 16-combination matrix covering immersive, window open, miniaturize, and system suspend.
        for isImmersive in [false, true] {
            for isWindowOpen in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        let expected = !isImmersive && isWindowOpen && !isMiniaturized && !isSystemSuspended
                        XCTAssertEqual(
                            StudioWidgetDragPolicy.isInteractiveMoveEnabled(
                                isImmersive: isImmersive,
                                isWindowOpen: isWindowOpen,
                                isMiniaturized: isMiniaturized,
                                isSystemSuspended: isSystemSuspended
                            ),
                            expected,
                            "Mismatch for immersive=\(isImmersive), open=\(isWindowOpen), mini=\(isMiniaturized), suspended=\(isSystemSuspended)"
                        )
                    }
                }
            }
        }
    }

    func testWidgetDragPolicyGuardsCrossProfileAndBusyStatesAndDistinguishesLiveSuspendedAndClosedSettle() {
        let profileA = UUID()
        let profileB = UUID()

        // Same loaded profile while open and active settles live.
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldAcceptMove(
                targetProfileID: profileA,
                currentProfileID: profileA,
                isProfileLoaded: true,
                isLoading: false,
                isSaving: false
            )
        )
        XCTAssertEqual(
            StudioWidgetDragPolicy.interruptedSettleAction(
                targetProfileID: profileA,
                currentProfileID: profileA,
                isProfileLoaded: true,
                isLoading: false,
                isSaving: false,
                isWindowOpen: true
            ),
            .settleLive
        )
        XCTAssertEqual(
            StudioWidgetDragPolicy.interruptedSettleAction(
                targetProfileID: profileA,
                currentProfileID: profileA,
                isProfileLoaded: true,
                isLoading: false,
                isSaving: false,
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false
            ),
            .settleLive
        )

        // Same loaded profile while open but miniaturized or system-suspended settles in place
        // without calling `hydrateArtwork` or decoding bitmaps while paused.
        for (isMiniaturized, isSystemSuspended) in [(true, false), (false, true), (true, true)] {
            XCTAssertEqual(
                StudioWidgetDragPolicy.interruptedSettleAction(
                    targetProfileID: profileA,
                    currentProfileID: profileA,
                    isProfileLoaded: true,
                    isLoading: false,
                    isSaving: false,
                    isWindowOpen: true,
                    isMiniaturized: isMiniaturized,
                    isSystemSuspended: isSystemSuspended
                ),
                .settleSuspendedInPlace,
                "Expected .settleSuspendedInPlace for mini=\(isMiniaturized), suspended=\(isSystemSuspended)"
            )
        }

        // Closed window always takes priority over miniaturized/suspended -> `.settleClosedInPlace`.
        for isMiniaturized in [false, true] {
            for isSystemSuspended in [false, true] {
                XCTAssertEqual(
                    StudioWidgetDragPolicy.interruptedSettleAction(
                        targetProfileID: profileA,
                        currentProfileID: profileA,
                        isProfileLoaded: true,
                        isLoading: false,
                        isSaving: false,
                        isWindowOpen: false,
                        isMiniaturized: isMiniaturized,
                        isSystemSuspended: isSystemSuspended
                    ),
                    .settleClosedInPlace
                )
            }
        }

        // Cross-profile, unloaded, loading, and saving callbacks are always ignored.
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldAcceptMove(
                targetProfileID: profileA,
                currentProfileID: profileB,
                isProfileLoaded: true,
                isLoading: false,
                isSaving: false
            )
        )
        for isWindowOpen in [true, false] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    XCTAssertEqual(
                        StudioWidgetDragPolicy.interruptedSettleAction(
                            targetProfileID: profileA,
                            currentProfileID: profileB,
                            isProfileLoaded: true,
                            isLoading: false,
                            isSaving: false,
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        .ignore
                    )
                    XCTAssertEqual(
                        StudioWidgetDragPolicy.interruptedSettleAction(
                            targetProfileID: profileA,
                            currentProfileID: profileA,
                            isProfileLoaded: false,
                            isLoading: false,
                            isSaving: false,
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        .ignore
                    )
                    XCTAssertEqual(
                        StudioWidgetDragPolicy.interruptedSettleAction(
                            targetProfileID: profileA,
                            currentProfileID: profileA,
                            isProfileLoaded: true,
                            isLoading: true,
                            isSaving: false,
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        .ignore
                    )
                    XCTAssertEqual(
                        StudioWidgetDragPolicy.interruptedSettleAction(
                            targetProfileID: profileA,
                            currentProfileID: profileA,
                            isProfileLoaded: true,
                            isLoading: false,
                            isSaving: true,
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        .ignore
                    )
                }
            }
        }
    }

    func testWidgetDragPolicyKeepsSingleUndoStepAcrossNormalImmersiveCloseAndPauseInterruptions() throws {
        let area = CGRect(x: 0, y: 0, width: 900, height: 600)
        let wheel = CGRect(x: 210, y: 50, width: 480, height: 500)
        let clockSize = CGSize(width: 166, height: 72)
        let agentSize = CGSize(width: 214, height: 54)
        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)
        let agentsKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: false)
        let profileID = UUID()

        var initialTheme = StudioTheme()
        initialTheme.clock = StudioTheme.Widget(x: 0.04, y: 0.06)
        initialTheme.clock.visible = true
        initialTheme.clock.scale = 1.0
        initialTheme.agents = StudioTheme.Widget(x: 0.96, y: 0.06)
        initialTheme.agents.visible = true
        initialTheme.agents.scale = 1.0

        var midDragTheme = initialTheme
        midDragTheme.clock = StudioTheme.Widget(x: 0.5, y: 0.5)
        midDragTheme.clock.visible = true
        midDragTheme.clock.scale = 1.0
        let settledClock = StudioGeometry.settledWidget(
            midDragTheme.clock,
            size: clockSize,
            in: area,
            avoiding: [wheel]
        )
        var settledTheme = initialTheme
        settledTheme.clock = settledClock
        XCTAssertNotEqual(settledTheme.clock, midDragTheme.clock)
        let settledFrame = try XCTUnwrap(
            StudioGeometry.widget(settledClock, size: clockSize, in: area, avoiding: [wheel])
        )
        XCTAssertFalse(settledFrame.intersects(wheel))

        // Path A: Drag interrupted by entering Immersive preview keeps exactly 1 Undo step.
        do {
            var history = StudioHistory<StudioTheme>()
            var current = initialTheme
            var continuousKey: String? = nil

            // 1. Live drag overlaps wheel -> records initialTheme once.
            if !StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                phase: .dragging,
                gestureKey: clockKey,
                activeGestureKey: continuousKey
            ) {
                history.record(current)
            }
            continuousKey = clockKey
            current = midDragTheme

            // 2. Immersive turns true -> policy preserves widget drag gesture key.
            if StudioWidgetDragPolicy.shouldEndGestureOnImmersiveChange(
                isImmersive: true,
                activeGestureKey: continuousKey
            ) {
                continuousKey = nil
            }
            XCTAssertEqual(continuousKey, clockKey)
            XCTAssertFalse(StudioWidgetDragPolicy.isInteractiveMoveEnabled(isImmersive: true, isWindowOpen: true))

            // 3. Interrupted settle updates in place without adding a second Undo step and ends gesture.
            XCTAssertEqual(
                StudioWidgetDragPolicy.interruptedSettleAction(
                    targetProfileID: profileID,
                    currentProfileID: profileID,
                    isProfileLoaded: true,
                    isLoading: false,
                    isSaving: false,
                    isWindowOpen: true
                ),
                .settleLive
            )
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                    phase: .interrupted,
                    gestureKey: clockKey,
                    activeGestureKey: continuousKey
                )
            )
            current = settledTheme
            continuousKey = nil

            XCTAssertEqual(history.allSnapshots, [initialTheme])
            XCTAssertFalse(history.allSnapshots.contains(midDragTheme))
            XCTAssertEqual(history.undo(current: current), initialTheme)
            XCTAssertFalse(history.canUndo)
        }

        // Path B: Drag interrupted by closing Studio after prepareForClose() clears continuousKey
        // still settles in place with 1 Undo step and no illegal wheel-overlapping snapshot.
        do {
            var history = StudioHistory<StudioTheme>()
            var current = initialTheme
            var continuousKey: String? = nil

            // 1. Live drag overlaps wheel -> records initialTheme once.
            history.record(current)
            continuousKey = clockKey
            current = midDragTheme

            // 2. prepareForClose() ends gesture and marks window closed.
            continuousKey = nil
            XCTAssertFalse(StudioWidgetDragPolicy.isInteractiveMoveEnabled(isImmersive: false, isWindowOpen: false))

            // 3. Post-close settle runs with continuousKey == nil -> .settleClosedInPlace coalesces without history.
            XCTAssertEqual(
                StudioWidgetDragPolicy.interruptedSettleAction(
                    targetProfileID: profileID,
                    currentProfileID: profileID,
                    isProfileLoaded: true,
                    isLoading: false,
                    isSaving: false,
                    isWindowOpen: false
                ),
                .settleClosedInPlace
            )
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                    phase: .interrupted,
                    gestureKey: clockKey,
                    activeGestureKey: continuousKey
                )
            )
            current = settledTheme

            XCTAssertEqual(history.allSnapshots, [initialTheme])
            XCTAssertFalse(history.allSnapshots.contains(midDragTheme))
            XCTAssertEqual(history.undo(current: current), initialTheme)
            XCTAssertFalse(history.canUndo)
        }

        // Path C: `.agents` drag over the wheel safe area interrupted by window miniaturize
        // or system suspend disables `mover`, preserves `continuousKey` until settle, settles
        // via `.settleSuspendedInPlace` (no `hydrateArtwork`), and keeps exactly 1 Undo step.
        let wideArea = CGRect(x: 0, y: 0, width: 1080, height: 640)
        let wideWheel = CGRect(x: 320, y: 100, width: 440, height: 440)
        let clockFrame = try XCTUnwrap(
            StudioGeometry.widget(initialTheme.clock, size: clockSize, in: wideArea, avoiding: [wideWheel])
        )
        var midDragAgentsTheme = initialTheme
        midDragAgentsTheme.agents = StudioTheme.Widget(x: 0.5, y: 0.5)
        midDragAgentsTheme.agents.visible = true
        midDragAgentsTheme.agents.scale = 1.0
        let settledAgents = StudioGeometry.settledWidget(
            midDragAgentsTheme.agents,
            size: agentSize,
            in: wideArea,
            avoiding: [wideWheel, clockFrame]
        )
        var settledAgentsTheme = initialTheme
        settledAgentsTheme.agents = settledAgents
        XCTAssertNotEqual(settledAgentsTheme.agents, midDragAgentsTheme.agents)
        let settledAgentsFrame = try XCTUnwrap(
            StudioGeometry.widget(settledAgents, size: agentSize, in: wideArea, avoiding: [wideWheel, clockFrame])
        )
        XCTAssertFalse(settledAgentsFrame.intersects(wideWheel))
        XCTAssertFalse(settledAgentsFrame.intersects(clockFrame))

        for (isMiniaturized, isSystemSuspended) in [(true, false), (false, true), (true, true)] {
            var history = StudioHistory<StudioTheme>()
            var current = initialTheme
            var continuousKey: String? = nil

            // 1. Live `.agents` drag overlaps wheel -> records initialTheme once.
            if !StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                phase: .dragging,
                gestureKey: agentsKey,
                activeGestureKey: continuousKey
            ) {
                history.record(current)
            }
            continuousKey = agentsKey
            current = midDragAgentsTheme

            // 2. Miniaturize / system-suspend invokes endNonWidgetGesture() -> preserves widget drag key
            //    and disables interactive move so `StudioWidgets` sees `onMove == nil` and settles `.agents`.
            if StudioWidgetDragPolicy.shouldEndGestureOnInterruption(activeGestureKey: continuousKey) {
                continuousKey = nil
            }
            XCTAssertEqual(continuousKey, agentsKey)
            XCTAssertFalse(
                StudioWidgetDragPolicy.isInteractiveMoveEnabled(
                    isImmersive: false,
                    isWindowOpen: true,
                    isMiniaturized: isMiniaturized,
                    isSystemSuspended: isSystemSuspended
                )
            )

            // 3. Interrupted settle resolves to `.settleSuspendedInPlace` and coalesces into 1 Undo step.
            XCTAssertEqual(
                StudioWidgetDragPolicy.interruptedSettleAction(
                    targetProfileID: profileID,
                    currentProfileID: profileID,
                    isProfileLoaded: true,
                    isLoading: false,
                    isSaving: false,
                    isWindowOpen: true,
                    isMiniaturized: isMiniaturized,
                    isSystemSuspended: isSystemSuspended
                ),
                .settleSuspendedInPlace
            )
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                    phase: .interrupted,
                    gestureKey: agentsKey,
                    activeGestureKey: continuousKey
                )
            )
            current = settledAgentsTheme
            continuousKey = nil

            XCTAssertEqual(history.allSnapshots, [initialTheme])
            XCTAssertFalse(history.allSnapshots.contains(midDragAgentsTheme))
            XCTAssertEqual(history.undo(current: current), initialTheme)
            XCTAssertFalse(history.canUndo)
        }

        // Normal discrete .finished move without an active drag (e.g. keyboard arrow) records a new Undo step.
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                phase: .finished,
                gestureKey: clockKey,
                activeGestureKey: nil
            )
        )
        // Normal drag release .finished with matching continuousKey coalesces into the drag's single Undo step.
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldCoalesceWithoutNewUndoStep(
                phase: .finished,
                gestureKey: clockKey,
                activeGestureKey: clockKey
            )
        )
    }

    func testWidgetDragPolicyDragInvalidationAndPreActionResolution() {
        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)
        let agentsKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: false)

        // Fresh drag (sessionToken == nil) when not invalidated is accepted; once invalidated, ignored.
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                isInvalidated: false,
                sessionToken: nil,
                currentToken: 0
            )
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                isInvalidated: true,
                sessionToken: nil,
                currentToken: 0
            )
        )

        // Active drag matching current token is accepted; mismatched token or invalidated flag is ignored.
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                isInvalidated: false,
                sessionToken: 3,
                currentToken: 3
            )
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                isInvalidated: false,
                sessionToken: 3,
                currentToken: 4
            )
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                isInvalidated: true,
                sessionToken: 4,
                currentToken: 4
            )
        )

        // Model-side session token gate rejects stale callbacks fired before SwiftUI re-renders.
        XCTAssertTrue(StudioWidgetDragPolicy.shouldAcceptDragSession(sessionToken: 5, currentToken: 5))
        XCTAssertFalse(StudioWidgetDragPolicy.shouldAcceptDragSession(sessionToken: 4, currentToken: 5))

        // Gesture invalidation marks physical gesture suppressed iff a drag or gesture is live.
        XCTAssertFalse(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: false, hasActiveGesture: false))
        XCTAssertTrue(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: true, hasActiveGesture: false))
        XCTAssertTrue(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: false, hasActiveGesture: true))
        XCTAssertTrue(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: true, hasActiveGesture: true))

        // Keyboard arrow nudging is allowed only when interactive and no pointer drag is active.
        for isInteractive in [false, true] {
            for isDragging in [false, true] {
                for hasActiveGesture in [false, true] {
                    let expected = isInteractive && !isDragging && !hasActiveGesture
                    XCTAssertEqual(
                        StudioWidgetDragPolicy.canHandleKeyboardMove(
                            isInteractive: isInteractive,
                            isDragging: isDragging,
                            hasActiveGesture: hasActiveGesture
                        ),
                        expected,
                        "Mismatch for interactive=\(isInteractive), dragging=\(isDragging), activeGesture=\(hasActiveGesture)"
                    )
                }
            }
        }

        // Pre-action resolution truth table.
        XCTAssertEqual(
            StudioWidgetDragPolicy.preActionDragResolution(
                hasActiveWidgetDrag: false,
                hasPendingSettledPlacement: false,
                activeGestureKey: nil
            ),
            .none
        )
        XCTAssertEqual(
            StudioWidgetDragPolicy.preActionDragResolution(
                hasActiveWidgetDrag: false,
                hasPendingSettledPlacement: false,
                activeGestureKey: "slider-dim"
            ),
            .none
        )
        XCTAssertEqual(
            StudioWidgetDragPolicy.preActionDragResolution(
                hasActiveWidgetDrag: true,
                hasPendingSettledPlacement: true,
                activeGestureKey: clockKey
            ),
            .settleInPlaceAndInvalidate
        )
        XCTAssertEqual(
            StudioWidgetDragPolicy.preActionDragResolution(
                hasActiveWidgetDrag: true,
                hasPendingSettledPlacement: false,
                activeGestureKey: agentsKey
            ),
            .invalidateOnly
        )
        XCTAssertEqual(
            StudioWidgetDragPolicy.preActionDragResolution(
                hasActiveWidgetDrag: false,
                hasPendingSettledPlacement: false,
                activeGestureKey: clockKey
            ),
            .invalidateOnly
        )
    }

    func testWidgetDragPolicyMidDragApplyExportUndoRedoAndRevertSettlement() throws {
        let area = CGRect(x: 0, y: 0, width: 900, height: 600)
        let wheel = CGRect(x: 210, y: 50, width: 480, height: 500)
        let clockSize = CGSize(width: 166, height: 72)
        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)

        var appliedTheme = StudioTheme()
        appliedTheme.clock = StudioTheme.Widget(x: 0.04, y: 0.06)
        appliedTheme.clock.visible = true
        appliedTheme.clock.scale = 1.0

        // Dragging into the wheel center toward the right side produces an illegal overlapping
        // live coordinate (0.55, 0.5) whose legal settled coordinate avoids the wheel.
        var midDragTheme = appliedTheme
        midDragTheme.clock = StudioTheme.Widget(x: 0.55, y: 0.5)
        let settledClock = StudioGeometry.settledWidget(
            midDragTheme.clock,
            size: clockSize,
            in: area,
            avoiding: [wheel]
        )
        var settledTheme = appliedTheme
        settledTheme.clock = settledClock
        XCTAssertNotEqual(settledTheme.clock, midDragTheme.clock)
        XCTAssertNotEqual(settledTheme.clock, appliedTheme.clock)
        let settledFrame = try XCTUnwrap(
            StudioGeometry.widget(settledClock, size: clockSize, in: area, avoiding: [wheel])
        )
        XCTAssertFalse(settledFrame.intersects(wheel))

        // 1. Mid-drag Apply (⌘S) / Export: settles onto legal coordinates BEFORE snapshotting,
        //    bumps invalidation token, keeps 1 clean Undo step, and drops trailing gesture frames.
        do {
            var history = StudioHistory<StudioTheme>()
            var current = appliedTheme
            var continuousKey: String? = nil
            var invalidationToken: UInt64 = 0

            // Live drag frame starts at token 0.
            let dragSessionToken = invalidationToken
            history.record(current)
            continuousKey = clockKey
            current = midDragTheme

            // Pre-apply / pre-export resolution settles in place and bumps token.
            let resolution = StudioWidgetDragPolicy.preActionDragResolution(
                hasActiveWidgetDrag: true,
                hasPendingSettledPlacement: true,
                activeGestureKey: continuousKey
            )
            XCTAssertEqual(resolution, .settleInPlaceAndInvalidate)
            invalidationToken &+= 1
            current = settledTheme
            continuousKey = nil

            let savedOrExportedTheme = current
            XCTAssertEqual(savedOrExportedTheme, settledTheme)
            XCTAssertFalse(
                try XCTUnwrap(StudioGeometry.widget(savedOrExportedTheme.clock, size: clockSize, in: area, avoiding: [wheel]))
                    .intersects(wheel)
            )
            XCTAssertEqual(history.allSnapshots, [appliedTheme])
            XCTAssertFalse(history.allSnapshots.contains(midDragTheme))

            // Trailing onChanged/onEnded from the cancelled drag session is rejected both in
            // StudioWidgets and in StudioModel.
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: false,
                    sessionToken: dragSessionToken,
                    currentToken: invalidationToken
                )
            )
            XCTAssertFalse(
                StudioWidgetDragPolicy.shouldAcceptDragSession(
                    sessionToken: dragSessionToken,
                    currentToken: invalidationToken
                )
            )
        }

        // 2. Mid-drag Undo (⌘Z) + Redo (⌘⇧Z): settles in place before Undo so Redo never
        //    restores wheel-overlapping coordinates, and trailing frames cannot overwrite Undo.
        do {
            var history = StudioHistory<StudioTheme>()
            var current = appliedTheme
            var continuousKey: String? = nil
            var invalidationToken: UInt64 = 0

            let dragSessionToken = invalidationToken
            history.record(current)
            continuousKey = clockKey
            current = midDragTheme

            // Pre-undo resolution settles in place and bumps invalidation token.
            XCTAssertEqual(
                StudioWidgetDragPolicy.preActionDragResolution(
                    hasActiveWidgetDrag: true,
                    hasPendingSettledPlacement: true,
                    activeGestureKey: continuousKey
                ),
                .settleInPlaceAndInvalidate
            )
            invalidationToken &+= 1
            current = settledTheme
            continuousKey = nil

            // Undo restores pre-drag theme; redo stack contains only the legal settled theme.
            let undone = try XCTUnwrap(history.undo(current: current))
            current = undone
            XCTAssertEqual(current, appliedTheme)
            XCTAssertFalse(history.allSnapshots.contains(midDragTheme))

            // Trailing drag frame after ⌘Z is ignored.
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: true,
                    sessionToken: nil,
                    currentToken: invalidationToken
                )
            )
            XCTAssertFalse(
                StudioWidgetDragPolicy.shouldAcceptDragSession(
                    sessionToken: dragSessionToken,
                    currentToken: invalidationToken
                )
            )

            // Redo restores the legal wheel-avoiding settled coordinates, never midDragTheme.
            let redone = try XCTUnwrap(history.redo(current: current))
            XCTAssertEqual(redone, settledTheme)
            XCTAssertFalse(
                try XCTUnwrap(StudioGeometry.widget(redone.clock, size: clockSize, in: area, avoiding: [wheel]))
                    .intersects(wheel)
            )
        }

        // 3. Mid-drag Revert: settles in place before recording Undo and invalidates drag session.
        do {
            var history = StudioHistory<StudioTheme>()
            var current = appliedTheme
            var continuousKey: String? = nil
            var invalidationToken: UInt64 = 0

            let dragSessionToken = invalidationToken
            history.record(current)
            continuousKey = clockKey
            current = midDragTheme

            XCTAssertEqual(
                StudioWidgetDragPolicy.preActionDragResolution(
                    hasActiveWidgetDrag: true,
                    hasPendingSettledPlacement: true,
                    activeGestureKey: continuousKey
                ),
                .settleInPlaceAndInvalidate
            )
            invalidationToken &+= 1
            current = settledTheme
            continuousKey = nil

            if current != appliedTheme {
                history.record(current)
                current = appliedTheme
            }
            XCTAssertEqual(current, appliedTheme)
            XCTAssertEqual(history.allSnapshots, [appliedTheme, settledTheme])
            XCTAssertFalse(history.allSnapshots.contains(midDragTheme))
            XCTAssertFalse(
                StudioWidgetDragPolicy.shouldAcceptDragSession(
                    sessionToken: dragSessionToken,
                    currentToken: invalidationToken
                )
            )
        }
    }

    func testWidgetDragPolicyMidDragPartialEditAndBindingSettleBeforeReadingTheme() throws {
        let area = CGRect(x: 0, y: 0, width: 900, height: 600)
        let wheel = CGRect(x: 210, y: 50, width: 480, height: 500)
        let clockSize = CGSize(width: 166, height: 72)
        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)

        var appliedTheme = StudioTheme()
        appliedTheme.shape = .glass
        appliedTheme.dim = 0.14
        appliedTheme.clock = StudioTheme.Widget(x: 0.04, y: 0.06)
        appliedTheme.clock.visible = true
        appliedTheme.clock.scale = 1.0

        // Dragging Clock onto the wheel creates illegal overlapping live coords (0.55, 0.5).
        var midDragTheme = appliedTheme
        midDragTheme.clock = StudioTheme.Widget(x: 0.55, y: 0.5)
        let settledClock = StudioGeometry.settledWidget(
            midDragTheme.clock,
            size: clockSize,
            in: area,
            avoiding: [wheel]
        )
        var settledTheme = appliedTheme
        settledTheme.clock = settledClock
        XCTAssertNotEqual(settledClock, midDragTheme.clock)
        XCTAssertFalse(
            try XCTUnwrap(StudioGeometry.widget(settledClock, size: clockSize, in: area, avoiding: [wheel]))
                .intersects(wheel)
        )

        // Simulates `StudioModel.edit(gesture:_:)` / `binding(_:gesture:)` settling BEFORE reading
        // `self.theme` so a non-widget partial edit never copies back mid-drag overlapping coords.
        func runPartialEdit(
            gesture: String? = nil,
            mutate: (inout StudioTheme) -> Void
        ) throws -> (finalTheme: StudioTheme, history: StudioHistory<StudioTheme>, staleSessionAccepted: Bool) {
            var history = StudioHistory<StudioTheme>()
            var current = appliedTheme
            var continuousKey: String? = nil
            var invalidationToken: UInt64 = 0
            var pendingSettledClock: StudioTheme.Widget? = nil

            // 1. Live drag frame over wheel at sessionToken 0.
            let dragSessionToken = invalidationToken
            history.record(current)
            continuousKey = clockKey
            current = midDragTheme
            pendingSettledClock = settledClock

            // 2. Non-widget edit/binding settles FIRST before reading `current`.
            if !StudioWidgetDragPolicy.isWidgetMoveGestureKey(gesture) {
                let resolution = StudioWidgetDragPolicy.preActionDragResolution(
                    hasActiveWidgetDrag: pendingSettledClock != nil,
                    hasPendingSettledPlacement: pendingSettledClock != nil,
                    activeGestureKey: continuousKey
                )
                XCTAssertEqual(resolution, .settleInPlaceAndInvalidate)
                invalidationToken &+= 1
                if let settled = pendingSettledClock {
                    current.clock = settled
                }
                pendingSettledClock = nil
                continuousKey = nil
            }

            // 3. Read already-settled `current`, apply partial mutation, and commit.
            var next = current
            mutate(&next)
            if next != current {
                if gesture == nil || gesture != continuousKey {
                    history.record(current)
                }
                continuousKey = gesture
                current = next
            }

            let staleAccepted = StudioWidgetDragPolicy.shouldAcceptDragSession(
                sessionToken: dragSessionToken,
                currentToken: invalidationToken
            )
            return (current, history, staleAccepted)
        }

        // Case A: Non-widget `edit` (e.g. changing wheel shape).
        let edited = try runPartialEdit { $0.shape = .leaf }
        XCTAssertEqual(edited.finalTheme.shape, .leaf)
        XCTAssertEqual(edited.finalTheme.clock, settledClock)
        XCTAssertNotEqual(edited.finalTheme.clock, midDragTheme.clock)
        XCTAssertFalse(
            try XCTUnwrap(StudioGeometry.widget(edited.finalTheme.clock, size: clockSize, in: area, avoiding: [wheel]))
                .intersects(wheel)
        )
        XCTAssertEqual(edited.history.allSnapshots, [appliedTheme, settledTheme])
        XCTAssertFalse(edited.history.allSnapshots.contains(midDragTheme))
        XCTAssertFalse(edited.staleSessionAccepted)

        // Case B: Non-widget `binding` (e.g. adjusting dimming slider).
        let bound = try runPartialEdit(gesture: "slider-dim") { $0.dim = 0.55 }
        XCTAssertEqual(bound.finalTheme.dim, 0.55, accuracy: 1e-9)
        XCTAssertEqual(bound.finalTheme.clock, settledClock)
        XCTAssertNotEqual(bound.finalTheme.clock, midDragTheme.clock)
        XCTAssertFalse(
            try XCTUnwrap(StudioGeometry.widget(bound.finalTheme.clock, size: clockSize, in: area, avoiding: [wheel]))
                .intersects(wheel)
        )
        XCTAssertEqual(bound.history.allSnapshots, [appliedTheme, settledTheme])
        XCTAssertFalse(bound.history.allSnapshots.contains(midDragTheme))
        XCTAssertFalse(bound.staleSessionAccepted)

        // Case C: Theme Forge (`forgeNextHue` / `reharmonize`) preserving settled widget coords.
        let forged = try runPartialEdit { base in
            base = StudioThemeForge.forge(hueDegrees: 140, mood: .calm, preserving: base)
        }
        XCTAssertEqual(forged.finalTheme.clock, settledClock)
        XCTAssertNotEqual(forged.finalTheme.clock, midDragTheme.clock)
        XCTAssertNotEqual(forged.finalTheme.color, appliedTheme.color)
        XCTAssertFalse(
            try XCTUnwrap(StudioGeometry.widget(forged.finalTheme.clock, size: clockSize, in: area, avoiding: [wheel]))
                .intersects(wheel)
        )
        XCTAssertEqual(forged.history.allSnapshots, [appliedTheme, settledTheme])
        XCTAssertFalse(forged.history.allSnapshots.contains(midDragTheme))
        XCTAssertFalse(forged.staleSessionAccepted)
    }

    @MainActor
    func testSingleSlotGlassSectorHonorsLengthCircularAspectAndOverflowGuards() throws {
        var theme = StudioTheme()
        theme.shape = .glass

        func assertAllPathPointsFinite(_ path: Path, _ message: String) {
            path.forEach { element in
                let points: [CGPoint]
                switch element {
                case .move(let to), .line(let to):
                    points = [to]
                case .quadCurve(let to, let control):
                    points = [control, to]
                case .curve(let to, let c1, let c2):
                    points = [c1, c2, to]
                case .closeSubpath:
                    points = []
                }
                for pt in points {
                    XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "Non-finite point \(pt): \(message)")
                }
            }
        }

        // 1. Square 380 × 380 rect honors length scaling and collapses at length <= 0.
        let squareRect = CGRect(x: 0, y: 0, width: 380, height: 380)
        for length in [0.84, 1.0, 1.02] {
            let path = StudioSector(index: 0, count: 1, theme: theme, length: length).path(in: squareRect)
            XCTAssertFalse(path.isEmpty, "length=\(length) must produce a non-empty circle")
            assertAllPathPointsFinite(path, "square length=\(length)")

            let expectedDiameter = 380.0 * length
            let expectedRadius = expectedDiameter / 2
            let bounds = path.boundingRect
            XCTAssertEqual(bounds.minX, squareRect.midX - expectedRadius, accuracy: 0.01, "minX length=\(length)")
            XCTAssertEqual(bounds.minY, squareRect.midY - expectedRadius, accuracy: 0.01, "minY length=\(length)")
            XCTAssertEqual(bounds.width, expectedDiameter, accuracy: 0.01, "width length=\(length)")
            XCTAssertEqual(bounds.height, expectedDiameter, accuracy: 0.01, "height length=\(length)")
        }

        for collapsedLength in [0.0, -0.5] {
            let path = StudioSector(index: 0, count: 1, theme: theme, length: collapsedLength).path(in: squareRect)
            XCTAssertTrue(path.isEmpty, "length=\(collapsedLength) must produce an empty path")
        }

        // 2. Non-square 380 × 240 rect produces a centered circle based on min(width, height),
        //    not a stretched 380 × 240 ellipse.
        let wideRect = CGRect(x: 0, y: 0, width: 380, height: 240)
        for length in [0.84, 1.0] {
            let path = StudioSector(index: 0, count: 1, theme: theme, length: length).path(in: wideRect)
            XCTAssertFalse(path.isEmpty, "wide rect length=\(length) must be non-empty")
            assertAllPathPointsFinite(path, "wide length=\(length)")

            let expectedDiameter = 240.0 * length
            let expectedRadius = expectedDiameter / 2
            let bounds = path.boundingRect
            XCTAssertEqual(bounds.width, expectedDiameter, accuracy: 0.01, "wide width length=\(length)")
            XCTAssertEqual(bounds.height, expectedDiameter, accuracy: 0.01, "wide height length=\(length)")
            XCTAssertEqual(bounds.width, bounds.height, accuracy: 0.01, "must stay circular on non-square rect")
            XCTAssertEqual(bounds.midX, wideRect.midX, accuracy: 0.01, "midX length=\(length)")
            XCTAssertEqual(bounds.midY, wideRect.midY, accuracy: 0.01, "midY length=\(length)")
            XCTAssertEqual(bounds.minX, wideRect.midX - expectedRadius, accuracy: 0.01)
            XCTAssertEqual(bounds.minY, wideRect.midY - expectedRadius, accuracy: 0.01)
        }

        // 3. Overflow guard: huge finite length (1e307) returns an empty path with zero non-finite points.
        let overflowPath = StudioSector(index: 0, count: 1, theme: theme, length: 1e307).path(in: squareRect)
        XCTAssertTrue(overflowPath.isEmpty, "huge finite length must return empty path")
        assertAllPathPointsFinite(overflowPath, "overflow length=1e307")

        // 4. StudioSectorFill renders cleanly via ImageRenderer (zero NSPanel) for count == 1 .glass.
        let artwork = StudioArtwork(theme: theme)
        for length in [0.84, 1.0] {
            let sector = StudioSector(index: 0, count: 1, theme: theme, length: length)
            let view = StudioSectorFill(
                sector: sector,
                artwork: artwork,
                color: Color(red: 0.35, green: 0.58, blue: 0.88),
                discDiameter: 380
            )
            .frame(width: 380, height: 380)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cgImage = try XCTUnwrap(
                renderer.cgImage,
                "Expected ImageRenderer CGImage for count == 1 .glass (length=\(length))"
            )
            XCTAssertEqual(cgImage.width, 380)
            XCTAssertEqual(cgImage.height, 380)
        }
    }

    func testSingleRingAndMultiRingGlassClassicDegenerateSpanAndThinBandSafety() {
        let rect380 = CGRect(x: 0, y: 0, width: 380, height: 380)

        var glassTheme = StudioTheme()
        glassTheme.shape = .glass
        var classicTheme = StudioTheme()
        classicTheme.shape = .classic
        var bubbleTheme = StudioTheme()
        bubbleTheme.shape = .bubble

        // 1. Single-ring .glass (count == 1 and count == 6) collapses cleanly at length <= 0; positive lengths stay non-empty.
        for count in [1, 6] {
            for nonPositiveLength in [0.0, -0.5] {
                let collapsed = StudioSector(index: 0, count: count, theme: glassTheme, length: nonPositiveLength).path(in: rect380)
                XCTAssertTrue(collapsed.isEmpty, "Single-ring .glass count=\(count) length=\(nonPositiveLength) must be empty")
            }

            for positiveLength in [0.5, 1.0] {
                let path = StudioSector(index: 0, count: count, theme: glassTheme, length: positiveLength).path(in: rect380)
                XCTAssertFalse(path.isEmpty, "Single-ring .glass count=\(count) length=\(positiveLength) must stay non-empty")
            }
        }

        // 2. Multi-ring .glass, .classic (and .bubble) with inverted or zero-thickness rings return empty paths.
        let degenerateRings: [(label: String, inner: Double, outer: Double)] = [
            ("inverted", 0.7, 0.5),
            ("zero-thickness", 0.6, 0.6),
        ]
        for (shapeName, theme) in [("glass", glassTheme), ("classic", classicTheme), ("bubble", bubbleTheme)] {
            for count in [1, 6] {
                for ring in degenerateRings {
                    let sector = StudioSector(
                        index: 0,
                        count: count,
                        theme: theme,
                        length: 1.0,
                        innerRadiusFraction: ring.inner,
                        outerRadiusFraction: ring.outer
                    )
                    XCTAssertTrue(
                        sector.path(in: rect380).isEmpty,
                        "Multi-ring \(shapeName) count=\(count) \(ring.label) ring must return empty path"
                    )
                }
            }
        }

        // 3. Multi-ring .glass with a valid ring and length <= 0 returns an empty path.
        for count in [1, 6] {
            for nonPositiveLength in [0.0, -0.5] {
                let collapsed = StudioSector(
                    index: 0,
                    count: count,
                    theme: glassTheme,
                    length: nonPositiveLength,
                    innerRadiusFraction: 0.4,
                    outerRadiusFraction: 0.8
                )
                XCTAssertTrue(
                    collapsed.path(in: rect380).isEmpty,
                    "Multi-ring .glass count=\(count) valid ring with length=\(nonPositiveLength) must be empty"
                )
            }

            let positiveLen = StudioSector(
                index: 0,
                count: count,
                theme: glassTheme,
                length: 0.5,
                innerRadiusFraction: 0.4,
                outerRadiusFraction: 0.8
            )
            XCTAssertFalse(
                positiveLen.path(in: rect380).isEmpty,
                "Multi-ring .glass count=\(count) valid ring with length=0.5 must be non-empty"
            )
        }

        // 4. Multi-ring .glass and .classic with a valid thin band (radius: 100, inner: 0.50, outer: 0.503 -> band = 0.3pt)
        //    stay non-empty, keep every path point at radius >= 50 - 1e-3, and keep every endpoint in [50.0, 50.3].
        let thinRect = CGRect(x: 0, y: 0, width: 200, height: 200)
        let thinCenter = CGPoint(x: thinRect.midX, y: thinRect.midY)
        for (shapeName, theme) in [("glass", glassTheme), ("classic", classicTheme)] {
            for count in [1, 6] {
                let thinSector = StudioSector(
                    index: 0,
                    count: count,
                    theme: theme,
                    length: 1.0,
                    innerRadiusFraction: 0.50,
                    outerRadiusFraction: 0.503
                )
                let thinPath = thinSector.path(in: thinRect)
                XCTAssertFalse(thinPath.isEmpty, "Thin-band multi-ring \(shapeName) count=\(count) must remain non-empty")

                var pointCount = 0
                var endpointCount = 0
                thinPath.forEach { element in
                    let allPts: [CGPoint]
                    let endpoint: CGPoint?
                    switch element {
                    case .move(let to), .line(let to):
                        allPts = [to]
                        endpoint = to
                    case .quadCurve(let to, let control):
                        allPts = [control, to]
                        endpoint = to
                    case .curve(let to, let c1, let c2):
                        allPts = [c1, c2, to]
                        endpoint = to
                    case .closeSubpath:
                        allPts = []
                        endpoint = nil
                    }
                    for pt in allPts {
                        pointCount += 1
                        XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
                        let radialDist = hypot(pt.x - thinCenter.x, pt.y - thinCenter.y)
                        XCTAssertGreaterThanOrEqual(
                            radialDist,
                            50.0 - 1e-3,
                            "Thin-band \(shapeName) count=\(count) point \(pt) encroached inside rIn=50 (r=\(radialDist))"
                        )
                    }
                    if let pt = endpoint {
                        endpointCount += 1
                        let radialDist = hypot(pt.x - thinCenter.x, pt.y - thinCenter.y)
                        XCTAssertGreaterThanOrEqual(
                            radialDist,
                            50.0 - 1e-3,
                            "Thin-band \(shapeName) count=\(count) endpoint \(pt) below rIn=50 (r=\(radialDist))"
                        )
                        XCTAssertLessThanOrEqual(
                            radialDist,
                            50.3 + 1e-3,
                            "Thin-band \(shapeName) count=\(count) endpoint \(pt) exceeded rOut=50.3 (r=\(radialDist))"
                        )
                    }
                }
                XCTAssertGreaterThan(pointCount, 0, "Thin-band \(shapeName) path must contain points")
                XCTAssertGreaterThan(endpointCount, 0, "Thin-band \(shapeName) path must contain endpoints")
            }
        }

        // 5. Normal ring width with tiny positive .glass length (radius: 100, inner: 0.4, outer: 0.8, length: 0.005 -> effectiveOut = 40.2)
        //    stays non-empty and keeps every path endpoint within [40.0 - 1e-3, 40.2 + 1e-3] (no bloat to 40.5).
        for count in [1, 6] {
            let tinySector = StudioSector(
                index: 0,
                count: count,
                theme: glassTheme,
                length: 0.005,
                innerRadiusFraction: 0.4,
                outerRadiusFraction: 0.8
            )
            let tinyPath = tinySector.path(in: thinRect)
            XCTAssertFalse(tinyPath.isEmpty, "Tiny-length multi-ring .glass count=\(count) must remain non-empty")

            var endpointCount = 0
            tinyPath.forEach { element in
                let endpoint: CGPoint?
                switch element {
                case .move(let to), .line(let to), .quadCurve(let to, _), .curve(let to, _, _):
                    endpoint = to
                case .closeSubpath:
                    endpoint = nil
                }
                if let pt = endpoint {
                    endpointCount += 1
                    XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
                    let radialDist = hypot(pt.x - thinCenter.x, pt.y - thinCenter.y)
                    XCTAssertGreaterThanOrEqual(
                        radialDist,
                        40.0 - 1e-3,
                        "Tiny-length .glass count=\(count) endpoint \(pt) below rIn=40.0 (r=\(radialDist))"
                    )
                    XCTAssertLessThanOrEqual(
                        radialDist,
                        40.2 + 1e-3,
                        "Tiny-length .glass count=\(count) endpoint \(pt) bloated above effectiveOut=40.2 (r=\(radialDist))"
                    )
                }
            }
            XCTAssertGreaterThan(endpointCount, 0, "Tiny-length .glass path must contain endpoints")
        }
    }
}
