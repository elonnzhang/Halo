import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

final class Wave191ActionArcGeometryTests: XCTestCase {
    private static func circularAngularSeparation(_ a: Double, _ b: Double) -> Double {
        let twoPi = 2 * Double.pi
        var diff = abs(a - b).truncatingRemainder(dividingBy: twoPi)
        if diff > Double.pi {
            diff = twoPi - diff
        }
        return diff
    }

    private static func chordDistance(_ a: Double, _ b: Double, radius: CGFloat) -> CGFloat {
        2 * radius * CGFloat(sin(circularAngularSeparation(a, b) / 2))
    }

    /// Reference implementation of the pre-cap span/angle solver used strictly
    /// to verify standard/compact radii (`r = 100, 197.6, 232`) stay bit-for-bit
    /// identical after adding the full-circle non-wrapping cap.
    private static func legacyUncappedGeometry(
        chipCount: Int,
        radius: CGFloat
    ) -> (spanDegrees: Double, offsets: [Double]) {
        let nominal = ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount)
        let r = Double(radius)
        let halfChordRatio = min(1, Double(ActionArcGeometry.minChipSpacing + 0.5) / (2 * r))
        let minStepChord = 2 * asin(halfChordRatio)
        let minStepDegrees = minStepChord * 180 / .pi
        let baseSpan = max(nominal, minStepDegrees * Double(chipCount - 1))
        let baseSpanRad = baseSpan * .pi / 180
        let halfSpan = baseSpanRad / 2
        let uniformStep = baseSpanRad / Double(chipCount - 1)

        func positiveOffsets(baseStep: Double, targetDy: Double) -> [Double] {
            let halfCount = chipCount / 2
            let stepFloor = max(baseStep, minStepChord)
            var result: [Double] = []
            var prevAngle: Double
            var prevY: Double
            let startIndex: Int
            if chipCount.isMultiple(of: 2) {
                let a0 = max(stepFloor / 2, asin(min(1, (targetDy / 2) / r)))
                result.append(a0)
                prevAngle = a0
                prevY = r * sin(min(a0, .pi / 2))
                startIndex = 1
            } else {
                prevAngle = 0
                prevY = 0
                startIndex = 0
            }
            for _ in startIndex..<halfCount {
                let aStep = prevAngle + stepFloor
                let ratio = (prevY + targetDy) / r
                let aVert = ratio < 1 ? asin(ratio) : .pi / 2
                let angle = max(aStep, aVert)
                result.append(angle)
                prevAngle = angle
                prevY = r * sin(min(angle, .pi / 2))
            }
            return result
        }

        if chipCount < 4 {
            let offsets = (0..<chipCount).map { halfSpan - uniformStep * Double($0) }
            return (baseSpan, offsets)
        }

        let targetDy = Double(ActionArcGeometry.minVerticalChipSpacing) + 0.1
        let tightPos = positiveOffsets(baseStep: minStepChord, targetDy: targetDy)
        let tightOuter = tightPos.last ?? 0
        let targetHalfSpan = baseSpan * .pi / 360
        let spanDeg = (tightOuter.isFinite && tightOuter > targetHalfSpan)
            ? (2 * tightOuter * 180 / .pi)
            : baseSpan

        var uniformMinDy = Double.infinity
        var prevAngle = halfSpan - uniformStep * 0
        for i in 1..<chipCount {
            let angle = halfSpan - uniformStep * Double(i)
            uniformMinDy = min(uniformMinDy, r * (sin(prevAngle) - sin(angle)))
            prevAngle = angle
        }
        if uniformMinDy >= targetDy {
            let offsets = (0..<chipCount).map { halfSpan - uniformStep * Double($0) }
            return (spanDeg, offsets)
        }

        let chosenBaseStep: Double
        if tightOuter >= halfSpan {
            chosenBaseStep = minStepChord
        } else {
            var lo = minStepChord
            var hi = uniformStep
            for _ in 0..<40 {
                let mid = (lo + hi) / 2
                let outer = positiveOffsets(baseStep: mid, targetDy: targetDy).last ?? 0
                if outer <= halfSpan {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            chosenBaseStep = lo
        }

        let pos = positiveOffsets(baseStep: chosenBaseStep, targetDy: targetDy)
        var offsets = Array(repeating: 0.0, count: chipCount)
        let halfCount = chipCount / 2
        let isEven = chipCount.isMultiple(of: 2)
        let negStart = isEven ? halfCount : halfCount + 1
        if !isEven {
            offsets[halfCount] = 0
        }
        for (k, angle) in pos.enumerated() {
            offsets[halfCount - 1 - k] = angle
            offsets[negStart + k] = -angle
        }
        return (spanDeg, offsets)
    }

    // MARK: - 1. Max span helpers

    func test_maxSpanHelpers_valuesAcrossChipCounts() {
        for degenerate in [-2, 0, 1] {
            XCTAssertEqual(ActionArcGeometry.maxSpanDegrees(forChipCount: degenerate), 0)
            XCTAssertEqual(ActionArcGeometry.maxHalfSpanRadians(forChipCount: degenerate), 0)
        }

        for n in 2...8 {
            XCTAssertEqual(
                ActionArcGeometry.maxSpanDegrees(forChipCount: n),
                360.0 * Double(n - 1) / Double(n),
                accuracy: 1e-12,
                "maxSpanDegrees n=\(n)"
            )
            XCTAssertEqual(
                ActionArcGeometry.maxHalfSpanRadians(forChipCount: n),
                Double.pi * Double(n - 1) / Double(n),
                accuracy: 1e-12,
                "maxHalfSpanRadians n=\(n)"
            )
        }
    }

    // MARK: - 2. Full-circle non-wrapping cap across small radii

    func test_smallRadiiSweep_capsSpanPreventsWrapAroundAndHitsEveryChipCenter() {
        let smallRadii: [CGFloat] = [10, 20, 30, 50]
        let slotAngles: [Double] = [0, .pi / 2, .pi / 4, -.pi * 0.75]

        for radius in smallRadii {
            let halfChordRatio = min(1, Double(ActionArcGeometry.minChipSpacing + 0.5) / (2 * Double(radius)))
            let minStepChord = 2 * asin(halfChordRatio)

            for chipCount in 2...8 {
                let context = "r=\(radius) n=\(chipCount)"
                let maxSpanDeg = ActionArcGeometry.maxSpanDegrees(forChipCount: chipCount)
                let maxHalfSpan = ActionArcGeometry.maxHalfSpanRadians(forChipCount: chipCount)
                let expectedUniformStep = 2 * Double.pi / Double(chipCount)

                let spanDeg = ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount, radius: radius)
                XCTAssertTrue(spanDeg.isFinite, context)
                XCTAssertLessThanOrEqual(spanDeg, maxSpanDeg, "\(context): span exceeded full-circle cap")

                var offsetsByIndex: [Int: Double] = [:]
                ActionArcGeometry.forEachChipAngleOffset(forChipCount: chipCount, radius: radius) { idx, offset in
                    XCTAssertNil(offsetsByIndex[idx], "\(context): duplicate idx \(idx)")
                    offsetsByIndex[idx] = offset
                }
                XCTAssertEqual(offsetsByIndex.count, chipCount, context)

                let offsets = (0..<chipCount).map { offsetsByIndex[$0]! }
                for (idx, offset) in offsets.enumerated() {
                    XCTAssertTrue(offset.isFinite, "\(context) idx=\(idx)")
                    XCTAssertGreaterThanOrEqual(offset, -maxHalfSpan - 1e-12, "\(context) idx=\(idx) below -maxHalfSpan")
                    XCTAssertLessThanOrEqual(offset, maxHalfSpan + 1e-12, "\(context) idx=\(idx) above +maxHalfSpan")
                    XCTAssertEqual(
                        offset + offsets[chipCount - 1 - idx],
                        0,
                        accuracy: 1e-12,
                        "\(context) idx=\(idx) asymmetry"
                    )
                }

                // Strictly decreasing order across 0..<chipCount.
                for i in 1..<chipCount {
                    XCTAssertLessThan(offsets[i], offsets[i - 1], "\(context) non-decreasing at \(i)")
                }

                // `arcSpanDegrees` matches the outer chip angle difference cleanly.
                let outerSpanDeg = (offsets.first! - offsets.last!) * 180 / .pi
                XCTAssertEqual(outerSpanDeg, spanDeg, accuracy: 1e-9, "\(context) span vs outer delta mismatch")

                // Outermost wrap-around separation is always >= 2π/n (zero antipodal wrap/overlap).
                let wrapGap = 2 * Double.pi - (offsets.first! - offsets.last!)
                XCTAssertGreaterThanOrEqual(wrapGap, expectedUniformStep - 1e-6, "\(context) wrap-around gap collapsed")

                // Pairwise circular angular separation across all chip pairs.
                let isFullCircleCapped = spanDeg >= maxSpanDeg - 1e-6
                let minAllowedPairSep = isFullCircleCapped
                    ? expectedUniformStep
                    : min(expectedUniformStep, minStepChord)

                for i in 0..<chipCount {
                    for j in (i + 1)..<chipCount {
                        let sep = Self.circularAngularSeparation(offsets[i], offsets[j])
                        XCTAssertGreaterThanOrEqual(
                            sep,
                            minAllowedPairSep - 1e-6,
                            "\(context) pair (\(i), \(j)) circular separation collapsed"
                        )
                        if !isFullCircleCapped {
                            let chord = Self.chordDistance(offsets[i], offsets[j], radius: radius)
                            XCTAssertGreaterThanOrEqual(
                                chord,
                                ActionArcGeometry.minChipSpacing,
                                "\(context) uncapped pair (\(i), \(j)) chord below minChipSpacing"
                            )
                        }
                    }
                }

                // At r <= 30 (all n = 2...8) and r == 50 (n = 5...8), the full-circle cap
                // engages so every pair has separation >= 2π/n - 1e-6.
                if radius <= 30 || chipCount >= 5 {
                    XCTAssertEqual(spanDeg, maxSpanDeg, accuracy: 1e-9, "\(context) expected cap")
                    for i in 0..<chipCount {
                        for j in (i + 1)..<chipCount {
                            let sep = Self.circularAngularSeparation(offsets[i], offsets[j])
                            XCTAssertGreaterThanOrEqual(
                                sep,
                                expectedUniformStep - 1e-6,
                                "\(context) capped pair (\(i), \(j)) below 2π/n"
                            )
                        }
                    }
                }

                // Hit-testing hits every chip center accurately across multiple slot bearings.
                for slotAngle in slotAngles {
                    for idx in 0..<chipCount {
                        let angle = ActionArcGeometry.chipAngle(
                            chipIndex: idx,
                            chipCount: chipCount,
                            slotAngle: slotAngle,
                            radius: radius
                        )
                        XCTAssertEqual(angle, slotAngle + offsets[idx], accuracy: 1e-12, "\(context) chipAngle")
                        let center = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
                        let hit = ActionArcGeometry.closestChipIndex(
                            forCenteredPoint: center,
                            slotAngle: slotAngle,
                            radius: radius,
                            chipCount: chipCount
                        )
                        XCTAssertEqual(
                            hit,
                            idx,
                            "\(context) slotAngle=\(slotAngle) failed to hit chip \(idx)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 3. Bit-identical regression on standard & compact radii

    func test_standardAndCompactRadii_remainBitForBitIdentical() {
        let standardRadii: [CGFloat] = [100, 197.6, 232]

        for radius in standardRadii {
            for chipCount in 2...8 {
                let context = "r=\(radius) n=\(chipCount)"
                let legacy = Self.legacyUncappedGeometry(chipCount: chipCount, radius: radius)
                let actualSpan = ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount, radius: radius)
                XCTAssertEqual(
                    actualSpan.bitPattern,
                    legacy.spanDegrees.bitPattern,
                    "\(context): arcSpanDegrees drifted from legacy value"
                )

                for idx in 0..<chipCount {
                    let actualAngle = ActionArcGeometry.chipAngle(
                        chipIndex: idx,
                        chipCount: chipCount,
                        slotAngle: 0,
                        radius: radius
                    )
                    XCTAssertEqual(
                        actualAngle.bitPattern,
                        legacy.offsets[idx].bitPattern,
                        "\(context) idx=\(idx): chipAngle drifted from legacy value"
                    )
                }
            }
        }
    }

    @MainActor
    func test_publicChipIndex_hitsAllChipsOnCompactAndDefaultWheel() {
        let prefs = AppPreferences.shared
        let savedDiameter = prefs.haloDiameter
        defer { prefs.haloDiameter = savedDiameter }

        for diameter in [CGFloat(280), AppPreferences.defaultHaloDiameter] {
            prefs.haloDiameter = diameter
            for chipCount in 2...6 {
                for slot in [0, 2, 4, 6] {
                    for idx in 0..<chipCount {
                        let center = ActionArcGeometry.chipCenter(
                            chipIndex: idx,
                            slotIndex: slot,
                            sectorCount: 8,
                            chipCount: chipCount
                        )
                        let hit = ActionArcGeometry.chipIndex(
                            forCenteredPoint: center,
                            slotIndex: slot,
                            sectorCount: 8,
                            chipCount: chipCount
                        )
                        XCTAssertEqual(
                            hit,
                            idx,
                            "diameter=\(diameter) chips=\(chipCount) slot=\(slot) idx=\(idx)"
                        )
                    }
                }
            }
        }
    }
}
