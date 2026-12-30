import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

final class Wave186WheelArcGeometryTests: XCTestCase {
    private let accuracy: CGFloat = 0.001

    // MARK: - Task 1: RadialGeometry.ringLayout water-filling excess redistribution

    func test_ringLayout_maxDisc21Slots_deadzone36_maxDisc216_waterFillsWithinOuterCap() {
        let deadzone: CGFloat = 36
        let maxDisc: CGFloat = 216
        let outerCap: CGFloat = (maxDisc / 2) * 0.92 // 99.36
        let minSafetyBand: CGFloat = 18.0

        let layout = RadialGeometry.ringLayout(
            slotCount: 21,
            baseDiscDiameter: 380,
            baseTotalDiameter: 580,
            deadzoneRadius: deadzone,
            baseIconSize: 48,
            baseIconRadius: 114,
            maxDiscDiameter: maxDisc
        )

        XCTAssertEqual(layout.slotCount, 21)
        XCTAssertEqual(layout.rings.count, 3)
        XCTAssertEqual(layout.discDiameter, maxDisc, accuracy: accuracy)
        XCTAssertEqual(layout.rings[0].innerRadius, deadzone, accuracy: 1e-9)

        // Exact cap containment (never exceeds outerCap or maxDisc / 2) and no wasted radial budget.
        XCTAssertLessThanOrEqual(layout.visibleOuterRadius, outerCap)
        XCTAssertLessThanOrEqual(layout.visibleOuterRadius, maxDisc / 2)
        XCTAssertEqual(layout.visibleOuterRadius, outerCap, accuracy: 1e-6)

        // Every ring respects the 18pt safety band and exact ringGap continuity.
        for ring in layout.rings {
            XCTAssertGreaterThanOrEqual(ring.bandWidth, minSafetyBand - 1e-12)
            XCTAssertGreaterThan(ring.iconRadius, ring.innerRadius)
            XCTAssertLessThan(ring.iconRadius, ring.outerRadius)
            XCTAssertTrue(ring.iconSize.isFinite && ring.iconSize > 0)
        }
        for i in 1..<layout.rings.count {
            XCTAssertEqual(
                layout.rings[i].innerRadius - layout.rings[i - 1].outerRadius,
                layout.ringGap,
                accuracy: 1e-9
            )
        }

        // Water-filling preserves outward tapering from the equal-area solution.
        XCTAssertGreaterThan(layout.rings[0].bandWidth, layout.rings[1].bandWidth)
        XCTAssertGreaterThanOrEqual(layout.rings[1].bandWidth, layout.rings[2].bandWidth)
        XCTAssertGreaterThan(layout.rings[0].bandWidth, layout.rings[2].bandWidth)
    }

    func test_ringLayout_maxDisc21Slots_deadzone10_maxDisc150_preventsDiscOverflow() {
        let deadzone: CGFloat = 10
        let maxDisc: CGFloat = 150
        let outerCap: CGFloat = (maxDisc / 2) * 0.92 // 69.0 (minRequiredOuter = 68.0, surplus = 1.0)
        let minSafetyBand: CGFloat = 18.0

        let layout = RadialGeometry.ringLayout(
            slotCount: 21,
            baseDiscDiameter: 380,
            baseTotalDiameter: 580,
            deadzoneRadius: deadzone,
            baseIconSize: 48,
            baseIconRadius: 114,
            maxDiscDiameter: maxDisc
        )

        XCTAssertEqual(layout.rings.count, 3)
        XCTAssertEqual(layout.rings[0].innerRadius, deadzone, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(layout.visibleOuterRadius, outerCap)
        XCTAssertLessThanOrEqual(layout.visibleOuterRadius, maxDisc / 2)
        XCTAssertEqual(layout.visibleOuterRadius, outerCap, accuracy: 1e-9)

        // Only the innermost ring has equal-area excess above 18pt, so it receives
        // the entire 1pt surplus (19pt), while outer rings sit cleanly at 18pt.
        XCTAssertEqual(layout.rings[0].bandWidth, 19.0, accuracy: 1e-6)
        XCTAssertEqual(layout.rings[1].bandWidth, minSafetyBand, accuracy: 1e-6)
        XCTAssertEqual(layout.rings[2].bandWidth, minSafetyBand, accuracy: 1e-6)

        for i in 1..<layout.rings.count {
            XCTAssertEqual(
                layout.rings[i].innerRadius - layout.rings[i - 1].outerRadius,
                layout.ringGap,
                accuracy: 1e-9
            )
        }
    }

    func test_ringLayout_maxDiscSweep_slots13Through36_respectsSafetyBandOuterCapContinuityAndOrdering() {
        let minSafetyBand: CGFloat = 18.0
        let ringGap: CGFloat = 2.0
        let deadzones: [CGFloat] = [10, 24, 36, 56]
        let extraOuters: [CGFloat] = [0.25, 1, 2, 5, 10, 20, 40, 80, 140]

        for slotCount in 13...36 {
            let counts = RadialGeometry.ringCounts(for: slotCount)
            let isThreeRing = counts.count >= 3
            let outerFactor: CGFloat = isThreeRing ? 0.92 : 0.88
            let gapTotal = ringGap * CGFloat(counts.count - 1)

            for deadzone in deadzones {
                let minRequiredOuter = deadzone + gapTotal + CGFloat(counts.count) * minSafetyBand

                for extra in extraOuters {
                    let targetOuterCap = minRequiredOuter + extra
                    let maxDisc = (targetOuterCap / outerFactor) * 2
                    let outerCap = (maxDisc / 2) * outerFactor
                    XCTAssertGreaterThan(outerCap, minRequiredOuter)

                    let layout = RadialGeometry.ringLayout(
                        slotCount: slotCount,
                        baseDiscDiameter: 380,
                        baseTotalDiameter: 580,
                        deadzoneRadius: deadzone,
                        baseIconSize: 48,
                        baseIconRadius: 114,
                        maxDiscDiameter: maxDisc
                    )

                    let ctx = "slots=\(slotCount) dz=\(deadzone) maxDisc=\(maxDisc)"
                    XCTAssertEqual(layout.rings.count, counts.count, ctx)
                    XCTAssertEqual(layout.rings[0].innerRadius, deadzone, accuracy: 1e-9, ctx)
                    XCTAssertLessThanOrEqual(layout.visibleOuterRadius, outerCap + 1e-4, ctx)
                    XCTAssertLessThanOrEqual(layout.visibleOuterRadius, maxDisc / 2, ctx)
                    XCTAssertEqual(layout.visibleOuterRadius, outerCap, accuracy: 1e-3, ctx)

                    for ring in layout.rings {
                        XCTAssertGreaterThanOrEqual(ring.bandWidth, minSafetyBand - 1e-11, ctx)
                        XCTAssertTrue(ring.innerRadius.isFinite && ring.outerRadius.isFinite, ctx)
                        XCTAssertTrue(ring.iconRadius.isFinite && ring.iconSize.isFinite, ctx)
                        XCTAssertGreaterThan(ring.iconSize, 0, ctx)
                    }

                    for i in 1..<layout.rings.count {
                        XCTAssertEqual(
                            layout.rings[i].innerRadius - layout.rings[i - 1].outerRadius,
                            ringGap,
                            accuracy: 1e-9,
                            ctx
                        )
                    }

                    // For small deadzones on 3-ring layouts, equal-area bands strictly taper
                    // outward, and water-filling must preserve non-increasing band widths.
                    if isThreeRing && deadzone <= 24 {
                        XCTAssertGreaterThanOrEqual(
                            layout.rings[0].bandWidth + 1e-9,
                            layout.rings[1].bandWidth,
                            ctx
                        )
                        XCTAssertGreaterThanOrEqual(
                            layout.rings[1].bandWidth + 1e-9,
                            layout.rings[2].bandWidth,
                            ctx
                        )
                    }
                }
            }
        }
    }

    func test_ringLayout_maxDisc_alreadyValidEqualArea_and_belowMinRequiredOuter_unchanged() {
        // 1. Already-valid equal-area layout (all bands >= 18pt): equal area per slot is preserved.
        for slotCount in [18, 24, 30] {
            let maxDisc: CGFloat = 360
            let layout = RadialGeometry.ringLayout(
                slotCount: slotCount,
                baseDiscDiameter: 380,
                baseTotalDiameter: 580,
                deadzoneRadius: 40,
                baseIconSize: 48,
                baseIconRadius: 114,
                maxDiscDiameter: maxDisc
            )
            let outerFactor: CGFloat = layout.rings.count >= 3 ? 0.92 : 0.88
            let outerCap = (maxDisc / 2) * outerFactor
            XCTAssertEqual(layout.visibleOuterRadius, outerCap, accuracy: 1e-3)

            let areasPerSlot = layout.rings.map { ring in
                (ring.outerRadius * ring.outerRadius - ring.innerRadius * ring.innerRadius) / CGFloat(ring.count)
            }
            for ring in layout.rings {
                XCTAssertGreaterThanOrEqual(ring.bandWidth, 18.0)
            }
            for area in areasPerSlot.dropFirst() {
                XCTAssertEqual(area, areasPerSlot[0], accuracy: 1e-3, "slots=\(slotCount)")
            }
        }

        // 2. outerCap <= minRequiredOuter fallback: every ring receives exactly minSafetyBand (18pt).
        let deadzone: CGFloat = 56
        let tinyMaxDisc: CGFloat = 180 // outerCap = 82.8 <= minRequiredOuter = 56 + 4 + 54 = 114
        let fallback = RadialGeometry.ringLayout(
            slotCount: 21,
            baseDiscDiameter: 380,
            baseTotalDiameter: 580,
            deadzoneRadius: deadzone,
            baseIconSize: 48,
            baseIconRadius: 114,
            maxDiscDiameter: tinyMaxDisc
        )
        XCTAssertEqual(fallback.rings.count, 3)
        XCTAssertEqual(fallback.rings[0].innerRadius, deadzone, accuracy: 1e-9)
        for ring in fallback.rings {
            XCTAssertEqual(ring.bandWidth, 18.0, accuracy: 1e-9)
        }
        XCTAssertEqual(fallback.visibleOuterRadius, deadzone + 4 + 54, accuracy: 1e-9)
    }

    // MARK: - Task 2: ArcWindowShelfLayout.resolve per-axis inset on clipped bounds

    func test_windowShelf_wideThinHorizontalStrip_preservesHorizontalSpanAndCentersVertically() {
        let canvasDiameter: CGFloat = 660
        // y-down: [x: -330..330, y: 314..330] -> y-up: [x: -330..330, y: -330..-314], midY = -322.
        let stripBoundsDown = CGRect(x: -330, y: 314, width: 660, height: 16)
        let expectedSafeMinX: CGFloat = -330 + ArcWindowShelfLayout.edgeMargin // -320
        let expectedSafeMaxX: CGFloat = 330 - ArcWindowShelfLayout.edgeMargin  // 320
        let expectedMidY: CGFloat = -322

        for slotAngle in [Double.pi / 2, 0.0, Double.pi, -Double.pi / 2] {
            let shelf = ArcWindowShelfLayout.resolve(
                slotAngle: slotAngle,
                windowCount: 3,
                canvasDiameter: canvasDiameter,
                visibleBounds: stripBoundsDown,
                discRadius: 340
            )
            let ctx = "slotAngle=\(slotAngle)"

            // Full horizontal budget is preserved instead of collapsing safe to .zero.
            XCTAssertEqual(shelf.size.width, ArcWindowShelfLayout.maxCapsuleWidth, accuracy: accuracy, ctx)
            XCTAssertEqual(shelf.size.height, ArcWindowShelfLayout.stackHeight(windowCount: 3), accuracy: accuracy, ctx)
            XCTAssertGreaterThanOrEqual(shelf.frame.minX, expectedSafeMinX - accuracy, ctx)
            XCTAssertLessThanOrEqual(shelf.frame.maxX, expectedSafeMaxX + accuracy, ctx)
            // Thin Y axis collapses to clipped.midY instead of jumping to canvas origin y=0.
            XCTAssertEqual(shelf.center.y, expectedMidY, accuracy: accuracy, ctx)

            // Hit-testing matches rendered capsule rects across every window row.
            let rects = ArcWindowShelfLayout.capsuleRects(for: shelf, windowCount: 3)
            XCTAssertEqual(rects.count, 3, ctx)
            for (index, rect) in rects.enumerated() {
                let hit = ArcWindowShelfLayout.windowIndex(
                    forCenteredPoint: CGPoint(x: rect.midX, y: rect.midY),
                    slotAngle: slotAngle,
                    windowCount: 3,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: stripBoundsDown,
                    discRadius: 340
                )
                XCTAssertEqual(hit, index, "\(ctx) row=\(index)")
            }
            let outsideHit = ArcWindowShelfLayout.windowIndex(
                forCenteredPoint: CGPoint(x: shelf.frame.maxX + 20, y: shelf.center.y),
                slotAngle: slotAngle,
                windowCount: 3,
                canvasDiameter: canvasDiameter,
                visibleBounds: stripBoundsDown,
                discRadius: 340
            )
            XCTAssertNil(outsideHit, ctx)
        }
    }

    func test_windowShelf_tallThinVerticalStrip_preservesVerticalSpanAndCentersHorizontally() {
        let canvasDiameter: CGFloat = 660
        // y-down: [x: 314..330, y: -200..200] -> y-up: [x: 314..330, y: -200..200], midX = 322.
        let stripBoundsDown = CGRect(x: 314, y: -200, width: 16, height: 400)
        let expectedMidX: CGFloat = 322
        let expectedSafeMinY: CGFloat = -200 + ArcWindowShelfLayout.edgeMargin // -190
        let expectedSafeMaxY: CGFloat = 200 - ArcWindowShelfLayout.edgeMargin  // 190

        // Slot at top (+pi/2) -> farthest corner is bottom (cornerY = -1), hugging safe.minY.
        let bottomShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: stripBoundsDown,
            discRadius: 340
        )
        XCTAssertEqual(bottomShelf.size.width, 140, accuracy: accuracy)
        XCTAssertEqual(bottomShelf.size.height, ArcWindowShelfLayout.stackHeight(windowCount: 3), accuracy: accuracy)
        XCTAssertEqual(bottomShelf.center.x, expectedMidX, accuracy: accuracy)
        XCTAssertEqual(bottomShelf.frame.minY, expectedSafeMinY, accuracy: accuracy)
        XCTAssertLessThanOrEqual(bottomShelf.frame.maxY, expectedSafeMaxY + accuracy)

        // Slot at bottom (-pi/2) -> farthest corner is top (cornerY = +1), hugging safe.maxY.
        let topShelf = ArcWindowShelfLayout.resolve(
            slotAngle: -.pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: stripBoundsDown,
            discRadius: 340
        )
        XCTAssertEqual(topShelf.size.width, 140, accuracy: accuracy)
        XCTAssertEqual(topShelf.center.x, expectedMidX, accuracy: accuracy)
        XCTAssertEqual(topShelf.frame.maxY, expectedSafeMaxY, accuracy: accuracy)
        XCTAssertGreaterThanOrEqual(topShelf.frame.minY, expectedSafeMinY - accuracy)

        // Hit-testing every capsule on the thin vertical strip.
        let rects = ArcWindowShelfLayout.capsuleRects(for: bottomShelf, windowCount: 3)
        for (index, rect) in rects.enumerated() {
            let hit = ArcWindowShelfLayout.windowIndex(
                forCenteredPoint: CGPoint(x: rect.midX, y: rect.midY),
                slotAngle: .pi / 2,
                windowCount: 3,
                canvasDiameter: canvasDiameter,
                visibleBounds: stripBoundsDown,
                discRadius: 340
            )
            XCTAssertEqual(hit, index, "vertical strip row=\(index)")
        }
        XCTAssertNil(ArcWindowShelfLayout.windowIndex(
            forCenteredPoint: CGPoint(x: bottomShelf.center.x, y: bottomShelf.frame.maxY + 12),
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: stripBoundsDown,
            discRadius: 340
        ))
    }

    func test_windowShelf_bothAxesThinCorner_centersOnVisibleCornerMidpoint() {
        let canvasDiameter: CGFloat = 660
        // Bottom-right corner in y-down (314..330, 314..330) -> y-up (314..330, -330..-314), mid = (322, -322).
        let bottomRightThin = CGRect(x: 314, y: 314, width: 16, height: 16)
        let brShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: bottomRightThin,
            discRadius: 340
        )
        XCTAssertEqual(brShelf.size.width, 140, accuracy: accuracy)
        XCTAssertEqual(brShelf.size.height, ArcWindowShelfLayout.stackHeight(windowCount: 3), accuracy: accuracy)
        XCTAssertEqual(brShelf.center.x, 322, accuracy: accuracy)
        XCTAssertEqual(brShelf.center.y, -322, accuracy: accuracy)

        // Top-left corner in y-down (-330..-314, -330..-314) -> y-up (-330..-314, 314..330), mid = (-322, 322).
        let topLeftThin = CGRect(x: -330, y: -330, width: 16, height: 16)
        let tlShelf = ArcWindowShelfLayout.resolve(
            slotAngle: -.pi / 4,
            windowCount: 2,
            canvasDiameter: canvasDiameter,
            visibleBounds: topLeftThin,
            discRadius: 340
        )
        XCTAssertEqual(tlShelf.size.width, 140, accuracy: accuracy)
        XCTAssertEqual(tlShelf.center.x, -322, accuracy: accuracy)
        XCTAssertEqual(tlShelf.center.y, 322, accuracy: accuracy)

        // Hit checks on both-axes-thin corner shelf.
        let brRects = ArcWindowShelfLayout.capsuleRects(for: brShelf, windowCount: 3)
        for (index, rect) in brRects.enumerated() {
            XCTAssertEqual(
                ArcWindowShelfLayout.windowIndex(
                    forCenteredPoint: CGPoint(x: rect.midX, y: rect.midY),
                    slotAngle: .pi / 2,
                    windowCount: 3,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: bottomRightThin,
                    discRadius: 340
                ),
                index
            )
        }
        // Single-window shelves never display capsules, so hit-testing returns nil.
        XCTAssertNil(ArcWindowShelfLayout.windowIndex(
            forCenteredPoint: brShelf.center,
            slotAngle: .pi / 2,
            windowCount: 1,
            canvasDiameter: canvasDiameter,
            visibleBounds: bottomRightThin,
            discRadius: 340
        ))
    }

    func test_windowShelf_disjointNonFiniteAndBoundaryVisibleBounds() {
        let canvasDiameter: CGFloat = 660

        // 1. Disjoint visibleBounds -> intersection is null -> falls back to safe = .zero.
        let disjoint = CGRect(x: 500, y: 500, width: 100, height: 100)
        let disjointShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: disjoint,
            discRadius: 340
        )
        XCTAssertEqual(disjointShelf.center.x, 0, accuracy: accuracy)
        XCTAssertEqual(disjointShelf.center.y, 0, accuracy: accuracy)
        XCTAssertEqual(disjointShelf.size.width, 140, accuracy: accuracy)
        XCTAssertEqual(disjointShelf.size.height, ArcWindowShelfLayout.stackHeight(windowCount: 3), accuracy: accuracy)

        // 2. Non-finite visibleBounds are ignored and match visibleBounds == nil.
        let nilShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 4,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: nil,
            discRadius: 150
        )
        let nonFiniteBounds: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: -100, width: 200, height: 200),
            CGRect(x: -100, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: -100, y: -100, width: CGFloat.nan, height: 200),
            CGRect(x: -100, y: -100, width: 200, height: CGFloat.infinity),
        ]
        for bad in nonFiniteBounds {
            let shelf = ArcWindowShelfLayout.resolve(
                slotAngle: .pi / 4,
                windowCount: 3,
                canvasDiameter: canvasDiameter,
                visibleBounds: bad,
                discRadius: 150
            )
            XCTAssertEqual(shelf, nilShelf, "non-finite bounds \(bad) must match nil")
        }

        // 3. Exact 2 * edgeMargin (20pt) width collapses X to midX while keeping Y safe span.
        let exactBoundary = CGRect(x: 310, y: -200, width: 20, height: 400)
        let boundaryShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 2,
            canvasDiameter: canvasDiameter,
            visibleBounds: exactBoundary,
            discRadius: 340
        )
        XCTAssertEqual(boundaryShelf.size.width, 140, accuracy: accuracy)
        XCTAssertEqual(boundaryShelf.center.x, 320, accuracy: accuracy)
        XCTAssertEqual(boundaryShelf.frame.minY, -190, accuracy: accuracy)

        // 4. Narrow horizontal strip (width 100 -> safeWidth 80) with thin Y (height 16 -> safeHeight 0).
        let narrowThin = CGRect(x: 200, y: 314, width: 100, height: 16)
        let narrowThinShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 2,
            canvasDiameter: canvasDiameter,
            visibleBounds: narrowThin,
            discRadius: 340
        )
        XCTAssertEqual(narrowThinShelf.size.width, 80, accuracy: accuracy)
        XCTAssertEqual(narrowThinShelf.frame.minX, 210, accuracy: accuracy)
        XCTAssertEqual(narrowThinShelf.frame.maxX, 290, accuracy: accuracy)
        XCTAssertEqual(narrowThinShelf.center.y, -322, accuracy: accuracy)

        // 5. Non-finite hit points always return nil.
        XCTAssertNil(ArcWindowShelfLayout.windowIndex(
            forCenteredPoint: CGPoint(x: CGFloat.nan, y: 0),
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: disjoint,
            discRadius: 340
        ))
        XCTAssertNil(ArcWindowShelfLayout.windowIndex(
            forCenteredPoint: CGPoint(x: 0, y: CGFloat.infinity),
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: disjoint,
            discRadius: 340
        ))
    }
}
