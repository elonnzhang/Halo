import XCTest
import SwiftUI
import HaloCore
@testable import HaloUI

final class Wave181StudioHandleAndWidgetDragTests: XCTestCase {

    // MARK: - StudioHandleGeometry: Signed Ray Projection & Anti-Reversal

    func testBotanicalHandlesDraggedAtAndBelowCenterSaturateToExactMinRadiusEndpointWithoutBounce() {
        let handles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let belowAndCenterLocations = [
            handles.center,
            CGPoint(x: handles.center.x, y: handles.center.y + 80),
            CGPoint(x: handles.center.x, y: handles.center.y + 200),
            CGPoint(x: handles.center.x - 120, y: handles.center.y + 180),
            CGPoint(x: handles.center.x + 120, y: handles.center.y + 180),
        ]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            var base = StudioTheme()
            base.shape = shape
            base.curve = 0.37
            base.shoulder = 0.64

            for location in belowAndCenterLocations {
                // Edge handle: larger `curve` shrinks radius, so minimum radius is exact `1.0`.
                let edgeUpdated = handles.update(.edge, location: location, theme: base)
                XCTAssertEqual(
                    edgeUpdated.curve,
                    1.0,
                    "\(shape) .edge dragged to \(location) must saturate to exact 1.0 without bouncing outward"
                )
                XCTAssertEqual(edgeUpdated.shoulder, base.shoulder, "Edge drag must not mutate shoulder")

                // Shoulder handle: smaller `shoulder` shrinks radius, so minimum radius is exact `0.0`.
                let shoulderUpdated = handles.update(.shoulder, location: location, theme: base)
                XCTAssertEqual(
                    shoulderUpdated.shoulder,
                    0.0,
                    "\(shape) .shoulder dragged to \(location) must saturate to exact 0.0 without bouncing outward"
                )
                XCTAssertEqual(shoulderUpdated.curve, base.curve, "Shoulder drag must not mutate curve")
            }
        }
    }

    func testBotanicalHandlesSweepMonotonicallyFromFarOutwardPastCenterDownward() {
        let handles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let offsetsAlongRay: [CGFloat] = [300, 180, 130, 110, 90, 70, 40, 0, -40, -80, -200]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            var base = StudioTheme()
            base.shape = shape
            base.curve = 0.5
            base.shoulder = 0.5

            for handle in [StudioHandleGeometry.Handle.edge, .shoulder] {
                let fraction = handle == .edge ? -1.0 : 0.78
                let angle = (.pi / 5 - 0.008) * fraction
                var previousRadius = CGFloat.infinity

                for signedDistance in offsetsAlongRay {
                    let loc = CGPoint(
                        x: handles.center.x + CGFloat(sin(angle)) * signedDistance,
                        y: handles.center.y - CGFloat(cos(angle)) * signedDistance
                    )
                    let updated = handles.update(handle, location: loc, theme: base)
                    let resolvedPoint = handles.point(handle, theme: updated)
                    let resolvedRadius = hypot(
                        resolvedPoint.x - handles.center.x,
                        resolvedPoint.y - handles.center.y
                    )
                    XCTAssertLessThanOrEqual(
                        resolvedRadius,
                        previousRadius + 1e-6,
                        "\(shape) \(handle) bounced outward at signedDistance=\(signedDistance)"
                    )
                    previousRadius = resolvedRadius
                }
            }
        }
    }

    // MARK: - StudioHandleGeometry: Exact Endpoint Saturation & Round-Trip Accuracy

    func testExactEndpointSaturationHasZeroResidual() {
        let handles = StudioHandleGeometry(size: CGSize(width: 250, height: 166))

        for shape in [StudioTheme.Shape.leaf, .petal] {
            var base = StudioTheme()
            base.shape = shape
            base.curve = 0.5
            base.shoulder = 0.5

            // Exact outward saturation (far along each ray).
            let edgeAngle = (.pi / 5 - 0.008) * -1.0
            let farEdgeLoc = CGPoint(
                x: handles.center.x + CGFloat(sin(edgeAngle)) * 500,
                y: handles.center.y - CGFloat(cos(edgeAngle)) * 500
            )
            let maxEdge = handles.update(.edge, location: farEdgeLoc, theme: base)
            XCTAssertEqual(maxEdge.curve, 0.0, "\(shape) far outward .edge must hit exact 0.0")

            let shoulderAngle = (.pi / 5 - 0.008) * 0.78
            let farShoulderLoc = CGPoint(
                x: handles.center.x + CGFloat(sin(shoulderAngle)) * 500,
                y: handles.center.y - CGFloat(cos(shoulderAngle)) * 500
            )
            let maxShoulder = handles.update(.shoulder, location: farShoulderLoc, theme: base)
            XCTAssertEqual(maxShoulder.shoulder, 1.0, "\(shape) far outward .shoulder must hit exact 1.0")

            // Exact inward saturation at center.
            let minEdge = handles.update(.edge, location: handles.center, theme: base)
            XCTAssertEqual(minEdge.curve, 1.0, "\(shape) center .edge must hit exact 1.0")

            let minShoulder = handles.update(.shoulder, location: handles.center, theme: base)
            XCTAssertEqual(minShoulder.shoulder, 0.0, "\(shape) center .shoulder must hit exact 0.0")
        }
    }

    func testRoundTripAccuracyAcrossGridAndOrthogonalDragInvariance() {
        let handles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let samples = [0.0, 0.25, 0.5, 0.75, 1.0]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            for curve in samples {
                for shoulder in samples {
                    var theme = StudioTheme()
                    theme.shape = shape
                    theme.curve = curve
                    theme.shoulder = shoulder

                    for handle in [StudioHandleGeometry.Handle.edge, .shoulder] {
                        let pt = handles.point(handle, theme: theme)
                        let updated = handles.update(handle, location: pt, theme: theme)
                        XCTAssertEqual(
                            updated.curve,
                            curve,
                            accuracy: 1e-4,
                            "\(shape) \(handle) round-trip curve mismatch at (\(curve), \(shoulder))"
                        )
                        XCTAssertEqual(
                            updated.shoulder,
                            shoulder,
                            accuracy: 1e-4,
                            "\(shape) \(handle) round-trip shoulder mismatch at (\(curve), \(shoulder))"
                        )

                        // Pure orthogonal displacement perpendicular to the handle ray must preserve projection.
                        let fraction = handle == .edge ? -1.0 : 0.78
                        let angle = (.pi / 5 - 0.008) * fraction
                        let perpX = CGFloat(cos(angle)) * 45
                        let perpY = CGFloat(sin(angle)) * 45
                        let shifted = CGPoint(x: pt.x + perpX, y: pt.y + perpY)
                        let orthogonalUpdated = handles.update(handle, location: shifted, theme: theme)
                        XCTAssertEqual(
                            orthogonalUpdated.curve,
                            curve,
                            accuracy: 1e-4,
                            "\(shape) \(handle) orthogonal shift altered curve"
                        )
                        XCTAssertEqual(
                            orthogonalUpdated.shoulder,
                            shoulder,
                            accuracy: 1e-4,
                            "\(shape) \(handle) orthogonal shift altered shoulder"
                        )
                    }
                }
            }
        }
    }

    // MARK: - StudioHandleGeometry: Non-Botanical Shapes & Invalid Input Guards

    func testNonBotanicalShapesLeaveThemeUnchanged() {
        let handles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let testLocations = [
            handles.center,
            CGPoint(x: handles.center.x, y: handles.center.y - 120),
            CGPoint(x: handles.center.x, y: handles.center.y + 120),
            CGPoint(x: -500, y: -500),
            CGPoint(x: 500, y: 500),
        ]

        for shape in [StudioTheme.Shape.classic, .glass, .bubble] {
            var theme = StudioTheme()
            theme.shape = shape
            theme.curve = 0.41
            theme.shoulder = 0.73

            for handle in [StudioHandleGeometry.Handle.edge, .shoulder] {
                for location in testLocations {
                    let result = handles.update(handle, location: location, theme: theme)
                    XCTAssertEqual(
                        result,
                        theme,
                        "Non-botanical shape \(shape) must remain untouched for \(handle) at \(location)"
                    )
                }
            }
        }
    }

    func testNonFiniteCoordinatesAndDegenerateCanvasSizesLeaveThemeUnchanged() {
        var base = StudioTheme()
        base.shape = .petal
        base.curve = 0.33
        base.shoulder = 0.67

        let validHandles = StudioHandleGeometry(size: CGSize(width: 288, height: 152))
        let nonFiniteLocations = [
            CGPoint(x: CGFloat.nan, y: 40),
            CGPoint(x: 40, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 40),
            CGPoint(x: -CGFloat.infinity, y: 40),
            CGPoint(x: 40, y: CGFloat.infinity),
            CGPoint(x: 40, y: -CGFloat.infinity),
            CGPoint(x: CGFloat.nan, y: -CGFloat.infinity),
        ]
        for shape in [StudioTheme.Shape.leaf, .petal] {
            var theme = base
            theme.shape = shape
            for handle in [StudioHandleGeometry.Handle.edge, .shoulder] {
                for location in nonFiniteLocations {
                    XCTAssertEqual(
                        validHandles.update(handle, location: location, theme: theme),
                        theme,
                        "Non-finite location \(location) must leave \(shape) unchanged"
                    )
                }
            }
        }

        let zeroDiameterSizes = [
            CGSize.zero,
            CGSize(width: 0, height: 16),
            CGSize(width: 288, height: 16),
            CGSize(width: 288, height: 0),
            CGSize(width: 288, height: -50),
            CGSize(width: -40, height: -40),
            CGSize(width: 288, height: CGFloat.nan),
            CGSize(width: 288, height: CGFloat.infinity),
            CGSize(width: 288, height: -CGFloat.infinity),
        ]
        for size in zeroDiameterSizes {
            let handles = StudioHandleGeometry(size: size)
            XCTAssertEqual(handles.diameter, 0, "Expected zero diameter for size=\(size)")
            for shape in [StudioTheme.Shape.leaf, .petal] {
                var theme = base
                theme.shape = shape
                for handle in [StudioHandleGeometry.Handle.edge, .shoulder] {
                    XCTAssertEqual(
                        handles.update(handle, location: CGPoint(x: 100, y: 50), theme: theme),
                        theme,
                        "Degenerate canvas \(size) must leave \(shape) unchanged"
                    )
                }
            }
        }
    }

    // MARK: - StudioWidgetDragPolicy: Invalidation Latch

    func testShouldInvalidateActiveGestureExhaustiveEightStateTruthTable() {
        // Verify backwards-compatible 2-argument default (`wasInvalidated = false`).
        XCTAssertFalse(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: false, hasActiveGesture: false))
        XCTAssertTrue(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: true, hasActiveGesture: false))
        XCTAssertTrue(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: false, hasActiveGesture: true))
        XCTAssertTrue(StudioWidgetDragPolicy.shouldInvalidateActiveGesture(isDragging: true, hasActiveGesture: true))

        // Exhaustive 2 x 2 x 2 = 8-state truth table.
        for isDragging in [false, true] {
            for hasActiveGesture in [false, true] {
                for wasInvalidated in [false, true] {
                    let expected = isDragging || hasActiveGesture || wasInvalidated
                    let actual = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                        isDragging: isDragging,
                        hasActiveGesture: hasActiveGesture,
                        wasInvalidated: wasInvalidated
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "Mismatch for isDragging=\(isDragging), hasActiveGesture=\(hasActiveGesture), wasInvalidated=\(wasInvalidated)"
                    )
                }
            }
        }
    }

    func testDragInvalidationLatchSurvivesTokenBumpThenProfileChangeUntilGestureEnds() {
        for activeGestureDuringProfileChange in [true, false] {
            var dragging: StudioWidgets.Kind? = .clock
            var activeDrag: StudioWidgets.Kind? = .clock
            var dragSessionToken: UInt64? = 1
            var dragInvalidationToken: UInt64 = 1
            var isDragInvalidated = false

            func clearDragSession(markInvalidated: Bool) {
                isDragInvalidated = markInvalidated
                dragging = nil
                dragSessionToken = nil
            }

            // 1. Live drag frame before invalidation is accepted.
            XCTAssertFalse(
                StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: isDragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: dragInvalidationToken
                )
            )

            // 2. `dragInvalidationToken` bumps (e.g., mid-drag profile switch starts in StudioModel).
            dragInvalidationToken &+= 1
            let invalidateAfterToken = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                isDragging: dragging != nil,
                hasActiveGesture: activeDrag != nil,
                wasInvalidated: isDragInvalidated
            )
            XCTAssertTrue(invalidateAfterToken)
            clearDragSession(markInvalidated: invalidateAfterToken)
            XCTAssertTrue(isDragInvalidated)
            XCTAssertNil(dragging)
            XCTAssertNil(dragSessionToken)

            // 3. `profileID` changes on the next update; latch must NOT clear `isDragInvalidated`.
            activeDrag = activeGestureDuringProfileChange ? .clock : nil
            let invalidateAfterProfile = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                isDragging: dragging != nil,
                hasActiveGesture: activeDrag != nil,
                wasInvalidated: isDragInvalidated
            )
            XCTAssertTrue(invalidateAfterProfile)
            clearDragSession(markInvalidated: invalidateAfterProfile)
            XCTAssertTrue(isDragInvalidated)

            // 4. Subsequent trailing `.onChanged` drag frame must still be ignored even though
            //    `dragSessionToken` is now `nil` and `dragInvalidationToken` is unchanged.
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: isDragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: dragInvalidationToken
                )
            )

            // 5. Another `dragInvalidationToken` bump also preserves the latch.
            dragInvalidationToken &+= 1
            let invalidateAfterSecondBump = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                isDragging: dragging != nil,
                hasActiveGesture: activeDrag != nil,
                wasInvalidated: isDragInvalidated
            )
            XCTAssertTrue(invalidateAfterSecondBump)
            clearDragSession(markInvalidated: invalidateAfterSecondBump)
            XCTAssertTrue(
                StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: isDragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: dragInvalidationToken
                )
            )

            // 6. Physical gesture finally ends (`.onEnded` / `activeDrag == nil`) -> clears latch.
            activeDrag = nil
            clearDragSession(markInvalidated: false)
            XCTAssertFalse(isDragInvalidated)

            // 7. A brand new drag gesture can now start cleanly.
            XCTAssertFalse(
                StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: isDragInvalidated,
                    sessionToken: nil,
                    currentToken: dragInvalidationToken
                )
            )
        }
    }
}
