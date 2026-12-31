import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

final class Wave193Batch415StudioRenderTests: XCTestCase {
    private func makeTheme(shape: StudioTheme.Shape, curve: Double = 0.54, shoulder: Double = 0.75) -> StudioTheme {
        var theme = StudioTheme()
        theme.shape = shape
        theme.curve = curve
        theme.shoulder = shoulder
        return theme
    }

    private func assertFinitePath(_ path: Path, nonEmpty: Bool = true, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        if nonEmpty {
            XCTAssertFalse(path.isEmpty, "\(label): path should be non-empty", file: file, line: line)
        }
        let bounds = path.boundingRect
        XCTAssertFalse(bounds.isNull, "\(label): boundingRect must not be null", file: file, line: line)
        XCTAssertFalse(bounds.isInfinite, "\(label): boundingRect must not be infinite", file: file, line: line)
        XCTAssertTrue(bounds.origin.x.isFinite && bounds.origin.y.isFinite, "\(label): origin must be finite", file: file, line: line)
        XCTAssertTrue(bounds.size.width.isFinite && bounds.size.height.isFinite, "\(label): size must be finite", file: file, line: line)

        path.forEach { element in
            let pts: [CGPoint]
            switch element {
            case .move(let p), .line(let p):
                pts = [p]
            case .quadCurve(let p, let c):
                pts = [c, p]
            case .curve(let p, let c1, let c2):
                pts = [c1, c2, p]
            case .closeSubpath:
                pts = []
            }
            for pt in pts {
                XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "\(label): non-finite path point \(pt)", file: file, line: line)
            }
        }
    }

    // MARK: - Task 1: Sanitized StudioSector & StudioBladeGeometry

    func test_sanitizedSector_clampsAllMutableFields() {
        var sector = StudioSector(index: 2, count: 6, theme: makeTheme(shape: .petal))
        sector.count = -3
        sector.curve = .nan
        sector.shoulder = 5.0
        sector.length = -2.5
        sector.iconRadius = -.infinity
        sector.innerRadiusFraction = 1.8
        sector.outerRadiusFraction = -0.4
        sector.gapDegrees = -90

        let s = sector.sanitized
        XCTAssertEqual(s.index, 2)
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.curve, 0.54, accuracy: 1e-12)
        XCTAssertEqual(s.shoulder, 1.0, accuracy: 1e-12)
        XCTAssertEqual(s.length, 0.0, accuracy: 1e-12)
        XCTAssertEqual(s.iconRadius, 0.60, accuracy: 1e-12)
        XCTAssertEqual(s.innerRadiusFraction, 1.0, accuracy: 1e-12)
        XCTAssertEqual(s.outerRadiusFraction, 0.0, accuracy: 1e-12)
        XCTAssertEqual(s.gapDegrees, 0.0)

        var nonFiniteGap = sector
        nonFiniteGap.gapDegrees = .nan
        XCTAssertNil(nonFiniteGap.sanitized.gapDegrees)
        nonFiniteGap.gapDegrees = .infinity
        XCTAssertNil(nonFiniteGap.sanitized.gapDegrees)
        nonFiniteGap.gapDegrees = -.infinity
        XCTAssertNil(nonFiniteGap.sanitized.gapDegrees)

        var nonFiniteBounds = sector
        nonFiniteBounds.innerRadiusFraction = .nan
        nonFiniteBounds.outerRadiusFraction = .infinity
        nonFiniteBounds.shoulder = -.infinity
        nonFiniteBounds.curve = 2.0
        let s2 = nonFiniteBounds.sanitized
        XCTAssertEqual(s2.innerRadiusFraction, 0.0, accuracy: 1e-12)
        XCTAssertEqual(s2.outerRadiusFraction, 1.0, accuracy: 1e-12)
        XCTAssertEqual(s2.shoulder, 0.75, accuracy: 1e-12)
        XCTAssertEqual(s2.curve, 1.0, accuracy: 1e-12)
    }

    func test_bladeGeometry_mutatedInvalidSectorFields_remainFiniteAndNonNegative() {
        let radius: CGFloat = 190
        let badCounts = [0, -3]
        let badInners: [Double] = [-0.4, .nan, -.infinity, .infinity]
        let badShoulders: [Double] = [.nan, -.infinity, 5.0]
        let badGaps: [Double?] = [-90, .nan, .infinity, -.infinity]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            let baseSector = StudioSector(index: 1, count: 6, theme: makeTheme(shape: shape))

            for count in badCounts {
                for inner in badInners {
                    for shoulder in badShoulders {
                        for gap in badGaps {
                            var mutated = baseSector
                            mutated.count = count
                            mutated.innerRadiusFraction = inner
                            mutated.shoulder = shoulder
                            mutated.gapDegrees = gap

                            let blade = StudioBladeGeometry(sector: mutated, radius: radius)
                            let tag = "\(shape) count=\(count) inner=\(inner) shoulder=\(shoulder) gap=\(String(describing: gap))"

                            XCTAssertGreaterThanOrEqual(blade.sector.count, 1, tag)
                            XCTAssertTrue(blade.angle.isFinite, tag)
                            XCTAssertTrue(blade.base.isFinite && blade.base >= 0, tag)
                            XCTAssertTrue(blade.tip.isFinite && blade.tip > 0, tag)
                            XCTAssertGreaterThanOrEqual(blade.tip, blade.base, tag)

                            let pt = blade.point(0.5, at: 100)
                            XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, tag)
                            let rimPt = blade.rim(0.5)
                            XCTAssertTrue(rimPt.x.isFinite && rimPt.y.isFinite, tag)
                            let span = blade.foldSpanPoints(at: 100)
                            XCTAssertTrue(span.start.x.isFinite && span.start.y.isFinite, tag)
                            XCTAssertTrue(span.end.x.isFinite && span.end.y.isFinite, tag)

                            for underlapping in [false, true] {
                                assertFinitePath(blade.margin(underlapping: underlapping), "\(tag) margin(\(underlapping))")
                                assertFinitePath(blade.outline(underlapping: underlapping), "\(tag) outline(\(underlapping))")
                            }
                            assertFinitePath(blade.filament(side: 0.5), "\(tag) filament")
                            let (primary, branches) = blade.veins()
                            assertFinitePath(primary, "\(tag) veins.primary")
                            assertFinitePath(branches, "\(tag) veins.branches")
                        }
                    }
                }
            }
        }
    }

    func test_bladeGeometry_negativeGapDegrees_neverWidensOutlinePastZeroGap() {
        let radius: CGFloat = 190

        for shape in [StudioTheme.Shape.leaf, .petal] {
            for count in [4, 8, 12] {
                for innerFraction in [0.0, 0.45] {
                    let zeroGapSector = StudioSector(
                        index: 0,
                        count: count,
                        theme: makeTheme(shape: shape),
                        innerRadiusFraction: innerFraction,
                        outerRadiusFraction: 1.0,
                        gapDegrees: 0
                    )
                    let zeroBlade = StudioBladeGeometry(sector: zeroGapSector, radius: radius)
                    let zeroOutlineBounds = zeroBlade.outline(underlapping: false).boundingRect
                    let zeroMarginBounds = zeroBlade.margin(underlapping: false).boundingRect

                    for negativeGap in [-0.5, -10.0, -90.0, -720.0] {
                        var mutated = zeroGapSector
                        mutated.gapDegrees = negativeGap
                        let negBlade = StudioBladeGeometry(sector: mutated, radius: radius)
                        let tag = "\(shape) count=\(count) inner=\(innerFraction) gap=\(negativeGap)"

                        XCTAssertEqual(negBlade.sector.gapDegrees, 0, tag)
                        let negOutlineBounds = negBlade.outline(underlapping: false).boundingRect
                        let negMarginBounds = negBlade.margin(underlapping: false).boundingRect

                        assertFinitePath(negBlade.outline(underlapping: false), "\(tag) outline")
                        assertFinitePath(negBlade.margin(underlapping: false), "\(tag) margin")
                        XCTAssertLessThanOrEqual(negOutlineBounds.width, zeroOutlineBounds.width + 1e-6, tag)
                        XCTAssertEqual(negOutlineBounds.width, zeroOutlineBounds.width, accuracy: 1e-6, tag)
                        XCTAssertLessThanOrEqual(negMarginBounds.width, zeroMarginBounds.width + 1e-6, tag)
                    }
                }
            }
        }
    }

    // MARK: - Task 1: Non-Inverting StudioSector.outerFraction(at:)

    func test_invertedAnnularSector_neverInvertsOuterFractionOrBladeTip() {
        let radius: CGFloat = 200
        let fractions: [Double] = stride(from: -1.0, through: 1.0, by: 0.1).map { $0 }

        for shape in [StudioTheme.Shape.leaf, .petal] {
            for count in [1, 6, 12] {
                let sector = StudioSector(
                    index: 0,
                    count: count,
                    theme: makeTheme(shape: shape),
                    innerRadiusFraction: 0.9,
                    outerRadiusFraction: 0.5
                )

                for fraction in fractions {
                    let outer = sector.outerFraction(at: fraction)
                    XCTAssertTrue(outer.isFinite, "\(shape) count=\(count) f=\(fraction)")
                    XCTAssertGreaterThanOrEqual(outer, 0.9, "\(shape) count=\(count) f=\(fraction): must not invert below innerRadiusFraction")
                }

                let blade = StudioBladeGeometry(sector: sector, radius: radius)
                XCTAssertTrue(blade.base.isFinite && blade.base >= 0)
                XCTAssertTrue(blade.tip.isFinite && blade.tip >= 0)
                XCTAssertEqual(blade.base, radius * 0.9, accuracy: 1e-6)
                XCTAssertGreaterThanOrEqual(blade.tip, blade.base, "\(shape) count=\(count): tip must stay >= base")

                XCTAssertTrue(blade.margin(underlapping: false).isEmpty, "\(shape) count=\(count) inverted margin(false) must be empty")
                XCTAssertTrue(blade.margin(underlapping: true).isEmpty, "\(shape) count=\(count) inverted margin(true) must be empty")
                XCTAssertTrue(blade.outline(underlapping: false).isEmpty, "\(shape) count=\(count) inverted outline(false) must be empty")
                XCTAssertTrue(blade.outline(underlapping: true).isEmpty, "\(shape) count=\(count) inverted outline(true) must be empty")
                XCTAssertTrue(blade.filament(side: -1).isEmpty, "\(shape) count=\(count) inverted filament(-1) must be empty")
                XCTAssertTrue(blade.filament(side: 1).isEmpty, "\(shape) count=\(count) inverted filament(1) must be empty")
                let (primary, branches) = blade.veins()
                XCTAssertTrue(primary.isEmpty, "\(shape) count=\(count) inverted veins.primary must be empty")
                XCTAssertTrue(branches.isEmpty, "\(shape) count=\(count) inverted veins.branches must be empty")

                // Also verify post-init mutation into an inverted annular state.
                var mutated = StudioSector(index: 1, count: count, theme: makeTheme(shape: shape))
                mutated.innerRadiusFraction = 0.9
                mutated.outerRadiusFraction = 0.5
                for fraction in fractions {
                    XCTAssertGreaterThanOrEqual(mutated.outerFraction(at: fraction), 0.9)
                }
                let mutatedBlade = StudioBladeGeometry(sector: mutated, radius: radius)
                XCTAssertGreaterThanOrEqual(mutatedBlade.tip, mutatedBlade.base)
                XCTAssertGreaterThanOrEqual(mutatedBlade.base, 0)
            }
        }
    }

    func test_validAnnularAndSingleRingSector_outerFractionPreservesNormalSpan() {
        for shape in [StudioTheme.Shape.leaf, .petal] {
            let annular = StudioSector(
                index: 0,
                count: 8,
                theme: makeTheme(shape: shape),
                innerRadiusFraction: 0.4,
                outerRadiusFraction: 0.95
            )
            let mid = annular.outerFraction(at: 0)
            XCTAssertGreaterThan(mid, 0.4)
            XCTAssertLessThanOrEqual(mid, 0.95 + 1e-12)

            let single = StudioSector(index: 0, count: 8, theme: makeTheme(shape: shape))
            let singleMid = single.outerFraction(at: 0)
            XCTAssertGreaterThan(singleMid, 0.5)
            XCTAssertLessThanOrEqual(singleMid, 0.88 + 1e-12)
        }
    }

    // MARK: - Task 2: Sanitized StudioBackground.effectiveDimOpacity

    func test_effectiveDimOpacity_sanitizesAcrossAllBackdropsAndEdgeInputs() {
        let dimCases: [(raw: Double, expectedClamped: Double)] = [
            (0.0, 0.0),
            (0.25, 0.25),
            (0.85, 0.85),
            (1.0, 0.85),
            (4.2, 0.85),
            (-0.1, 0.0),
            (-5.0, 0.0),
            (.nan, 0.0),
            (.infinity, 0.0),
            (-.infinity, 0.0),
        ]

        let opacityCases: [(raw: Double, expectedClamped: Double)] = [
            (0.0, 0.0),
            (0.5, 0.5),
            (1.0, 1.0),
            (1.75, 1.0),
            (-0.2, 0.0),
            (.nan, 0.0),
            (.infinity, 0.0),
            (-.infinity, 0.0),
        ]

        for backdrop in StudioTheme.Backdrop.allCases {
            for dimCase in dimCases {
                for opacityCase in opacityCases {
                    let actual = StudioBackground.effectiveDimOpacity(
                        for: backdrop,
                        dim: dimCase.raw,
                        effectiveBackdropOpacity: opacityCase.raw
                    )
                    let expected: Double = backdrop == .transparent
                        ? 0.0
                        : dimCase.expectedClamped * opacityCase.expectedClamped
                    let tag = "backdrop=\(backdrop) dim=\(dimCase.raw) opacity=\(opacityCase.raw)"

                    XCTAssertTrue(actual.isFinite, tag)
                    XCTAssertGreaterThanOrEqual(actual, 0.0, tag)
                    XCTAssertLessThanOrEqual(actual, 0.85 + 1e-12, tag)
                    XCTAssertEqual(actual, expected, accuracy: 1e-12, tag)
                }
            }
        }
    }
}
