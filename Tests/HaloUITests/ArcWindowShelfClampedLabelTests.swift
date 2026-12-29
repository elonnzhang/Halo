import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ArcWindowShelfClampedLabelTests: XCTestCase {
    private var savedHaloDiameter: CGFloat = AppPreferences.defaultHaloDiameter

    override func setUp() async throws {
        try await super.setUp()
        savedHaloDiameter = AppPreferences.shared.haloDiameter
        AppPreferences.shared.haloDiameter = AppPreferences.defaultHaloDiameter
    }

    override func tearDown() async throws {
        AppPreferences.shared.haloDiameter = savedHaloDiameter
        try await super.tearDown()
    }

    private static func rectsOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.intersects(b) && !a.intersection(b).isEmpty
    }

    // MARK: - 1. Edge-clamped exclusion rects & bounding footprint

    func test_leftEdge_chipExclusionRectsAndFootprintCoverInwardShiftedLabelPill() {
        let canvasDiameter: CGFloat = 660
        let visible = CGRect(x: -190, y: -330, width: 520, height: 660) // minX == -190
        let center = CGPoint(x: -160.38, y: 80)

        let expectedShift = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: center.x,
            labelWidth: 118,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        XCTAssertGreaterThan(expectedShift, 30)

        let rects = ArcWindowShelfLayout.chipExclusionRects(
            center: center,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        XCTAssertEqual(rects.count, 2)

        let discAndBadge = rects[0]
        let labelRect = rects[1]

        // Disc + top-left digit badge stay anchored on the chip centre.
        XCTAssertLessThanOrEqual(discAndBadge.minX, center.x - 21.62)
        XCTAssertEqual(discAndBadge.maxX, center.x + 21, accuracy: 1e-6)
        XCTAssertEqual(discAndBadge.minY, center.y - 21, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(discAndBadge.maxY, center.y + 21.62)

        // Shifted 118pt caption pill sits cleanly inside visibleBounds.minX + 8 == -182
        // and extends inward well past the legacy unclamped right edge (center.x + 59).
        XCTAssertEqual(labelRect.width, 118, accuracy: 1e-6)
        XCTAssertEqual(labelRect.height, 18, accuracy: 1e-6)
        XCTAssertEqual(labelRect.minX, -182, accuracy: 1e-6)
        XCTAssertEqual(labelRect.maxX, -64, accuracy: 1e-6)
        XCTAssertEqual(labelRect.minY, center.y - 41, accuracy: 1e-6)
        XCTAssertEqual(labelRect.maxY, center.y - 23, accuracy: 1e-6)
        XCTAssertGreaterThan(labelRect.maxX, ArcWindowShelfLayout.chipFootprint(center: center).maxX + 35)

        let footprint = ArcWindowShelfLayout.chipFootprint(
            center: center,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        XCTAssertEqual(footprint, discAndBadge.union(labelRect))
        XCTAssertTrue(footprint.contains(discAndBadge))
        XCTAssertTrue(footprint.contains(labelRect))
    }

    func test_rightEdge_chipExclusionRectsAndFootprintCoverInwardShiftedLabelPill() {
        let canvasDiameter: CGFloat = 660
        let visible = CGRect(x: -330, y: -330, width: 520, height: 660) // maxX == +190
        let center = CGPoint(x: 161, y: -40)

        let expectedShift = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: center.x,
            labelWidth: 118,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        XCTAssertEqual(expectedShift, -38, accuracy: 1e-6)

        let rects = ArcWindowShelfLayout.chipExclusionRects(
            center: center,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        XCTAssertEqual(rects.count, 2)

        let discAndBadge = rects[0]
        let labelRect = rects[1]

        XCTAssertLessThanOrEqual(discAndBadge.minX, center.x - 21.62)
        XCTAssertEqual(discAndBadge.maxX, center.x + 21, accuracy: 1e-6)
        XCTAssertEqual(discAndBadge.minY, center.y - 21, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(discAndBadge.maxY, center.y + 21.62)

        // Shifted 118pt caption pill sits cleanly inside visibleBounds.maxX - 8 == +182
        // and extends inward by 38pt past the legacy unclamped left edge (161 - 59 == 102).
        XCTAssertEqual(labelRect.width, 118, accuracy: 1e-6)
        XCTAssertEqual(labelRect.height, 18, accuracy: 1e-6)
        XCTAssertEqual(labelRect.minX, 64, accuracy: 1e-6)
        XCTAssertEqual(labelRect.maxX, 182, accuracy: 1e-6)
        XCTAssertEqual(labelRect.minY, center.y - 41, accuracy: 1e-6)
        XCTAssertEqual(labelRect.maxY, center.y - 23, accuracy: 1e-6)
        XCTAssertLessThan(labelRect.minX, ArcWindowShelfLayout.chipFootprint(center: center).minX - 35)

        let footprint = ArcWindowShelfLayout.chipFootprint(
            center: center,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        XCTAssertEqual(footprint, discAndBadge.union(labelRect))
        XCTAssertTrue(footprint.contains(discAndBadge))
        XCTAssertTrue(footprint.contains(labelRect))
    }

    // MARK: - 2. Zero-regression when unclamped or visibleBounds == nil

    func test_unclampedOrNilVisibleBounds_footprintMatchesLegacyChipFootprint() {
        let canvasDiameter: CGFloat = 660
        let fullVisible = CGRect(x: -330, y: -330, width: 660, height: 660)
        let interiorCenters = [
            CGPoint(x: 0, y: 200),
            CGPoint(x: -140, y: -120),
            CGPoint(x: 180, y: 60),
            CGPoint(x: -220, y: 0),
        ]

        for center in interiorCenters {
            let legacy = ArcWindowShelfLayout.chipFootprint(center: center)
            for bounds in [nil, fullVisible] as [CGRect?] {
                let viewportAware = ArcWindowShelfLayout.chipFootprint(
                    center: center,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: bounds
                )
                XCTAssertEqual(viewportAware.minX, legacy.minX, accuracy: 1e-6)
                XCTAssertEqual(viewportAware.minY, legacy.minY, accuracy: 1e-6)
                XCTAssertEqual(viewportAware.width, legacy.width, accuracy: 1e-6)
                XCTAssertEqual(viewportAware.height, legacy.height, accuracy: 1e-6)
            }
        }
    }

    // MARK: - 3. Direct regression: shelf avoids inward-shifted caption pill near screen edge

    func test_resolve_avoidsInwardShiftedChipCaptionThatLegacyFootprintMissed() {
        let canvasDiameter: CGFloat = 660
        // Right screen edge clipped at maxX = +190; top-right corner clipped so
        // bottom-right corner sits directly below a chip clamped at x = +161.
        let visible = CGRect(x: -330, y: -330, width: 520, height: 660)
        // Place a chip near the bottom-right so its shifted caption pill spans x in [64, 182],
        // y in [-291, -273] — directly overlapping the bottom-right corner shelf [−20, 180] × [-320, -268].
        // An unclamped footprint would only reach x = 102, whereas the shifted pill reaches x = 64.
        let clampedChip = CGPoint(x: 161, y: -250)
        let exclusionRects = ArcWindowShelfLayout.chipExclusionRects(
            center: clampedChip,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible
        )
        let shelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi * 0.75, // top-left slot -> bottom-right is the preferred opposite corner
            windowCount: 2,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible,
            discRadius: 160,
            chipCenters: [clampedChip]
        )

        for rect in exclusionRects {
            XCTAssertFalse(
                Self.rectsOverlap(shelf.frame, rect),
                "shelf \(shelf.frame) must not overlap clamped exclusion rect \(rect)"
            )
        }
    }

    // MARK: - 4. Realistic left/right screen-edge summon scenarios (single-ring & multi-ring)

    func test_screenEdgeSummons_shelfClearsDiscAndAllClampedChipExclusionRects_andHitTestsAccurately() {
        let slotCounts = [8, 12, 18, 24]

        for slotCount in slotCounts {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            let canvasDiameter = layout.totalDiameter
            let half = canvasDiameter / 2
            let maxOverhang = (layout.totalDiameter - layout.discDiameter) / 2
            let edgeOverhang = min(maxOverhang, 130)

            // Left-edge summon (panel clipped on left) and right-edge summon (panel clipped on right).
            let edgeBounds: [(name: String, rect: CGRect)] = [
                ("leftEdge", CGRect(x: -half + edgeOverhang, y: -half, width: canvasDiameter - edgeOverhang, height: canvasDiameter)),
                ("rightEdge", CGRect(x: -half, y: -half, width: canvasDiameter - edgeOverhang, height: canvasDiameter)),
            ]

            for (edgeName, visible) in edgeBounds {
                let visibleUp = CGRect(
                    x: visible.minX,
                    y: -visible.maxY,
                    width: visible.width,
                    height: visible.height
                )
                for slot in 0..<slotCount {
                    let slotAngle = layout.bearingRadians(forSlot: slot)
                    for chipCount in 4...6 {
                        let chipCenters = (0..<chipCount).map {
                            ActionArcGeometry.chipCenter(
                                chipIndex: $0,
                                slotIndex: slot,
                                layout: layout,
                                chipCount: chipCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: visible
                            )
                        }
                        for windowCount in 2...WindowSwitcher.maxDisplayedWindows {
                            let shelf = ArcWindowShelfLayout.resolve(
                                slotAngle: slotAngle,
                                windowCount: windowCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: visible,
                                discRadius: layout.visibleOuterRadius,
                                chipCenters: chipCenters
                            )
                            let frame = shelf.frame
                            let context = "slots=\(slotCount) \(edgeName) slot=\(slot) chips=\(chipCount) windows=\(windowCount)"

                            // Shelf stays inside visible display bounds.
                            XCTAssertTrue(
                                visibleUp.insetBy(dx: -0.01, dy: -0.01).contains(frame),
                                "shelf outside visibleBounds: \(context)"
                            )

                            // Shelf clears the visible wheel disc.
                            let nearest = CGPoint(
                                x: min(max(0, frame.minX), frame.maxX),
                                y: min(max(0, frame.minY), frame.maxY)
                            )
                            XCTAssertGreaterThan(
                                hypot(nearest.x, nearest.y),
                                layout.visibleOuterRadius + ArcWindowShelfLayout.discClearance,
                                "shelf encroached on disc: \(context)"
                            )

                            // Shelf clears every chip's disc+badge rect AND horizontally clamped label rect.
                            for (chipIdx, chipCenter) in chipCenters.enumerated() {
                                let exclusions = ArcWindowShelfLayout.chipExclusionRects(
                                    center: chipCenter,
                                    canvasDiameter: canvasDiameter,
                                    visibleBounds: visible
                                )
                                XCTAssertEqual(exclusions.count, 2, context)
                                XCTAssertFalse(
                                    Self.rectsOverlap(frame, exclusions[0]),
                                    "shelf overlapped chip \(chipIdx) disc/badge: \(context)"
                                )
                                XCTAssertFalse(
                                    Self.rectsOverlap(frame, exclusions[1]),
                                    "shelf overlapped chip \(chipIdx) clamped label pill: \(context)"
                                )
                            }

                            // Window capsule hit-testing matches every rendered capsule center cleanly.
                            let rects = ArcWindowShelfLayout.capsuleRects(for: shelf, windowCount: windowCount)
                            XCTAssertEqual(rects.count, windowCount, context)
                            for (idx, capsuleRect) in rects.enumerated() {
                                let hit = ArcWindowShelfLayout.windowIndex(
                                    forCenteredPoint: CGPoint(x: capsuleRect.midX, y: capsuleRect.midY),
                                    slotAngle: slotAngle,
                                    windowCount: windowCount,
                                    canvasDiameter: canvasDiameter,
                                    visibleBounds: visible,
                                    discRadius: layout.visibleOuterRadius,
                                    chipCenters: chipCenters
                                )
                                XCTAssertEqual(hit, idx, "hit-test mismatch for capsule \(idx): \(context)")
                            }
                        }
                    }
                }
            }
        }
    }
}
