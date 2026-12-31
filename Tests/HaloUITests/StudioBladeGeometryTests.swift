import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

final class StudioBladeGeometryTests: XCTestCase {
    private func assertFiniteRect(_ rect: CGRect, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(rect.isNull, "\(label): rect should not be null", file: file, line: line)
        XCTAssertFalse(rect.isInfinite, "\(label): rect should not be infinite", file: file, line: line)
        XCTAssertTrue(rect.origin.x.isFinite && rect.origin.y.isFinite, "\(label): origin must be finite", file: file, line: line)
        XCTAssertTrue(rect.size.width.isFinite && rect.size.height.isFinite, "\(label): size must be finite", file: file, line: line)
    }

    private func assertNonEmptyFinitePath(_ path: Path, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(path.isEmpty, "\(label): path should be non-empty", file: file, line: line)
        let bounds = path.boundingRect
        assertFiniteRect(bounds, label, file: file, line: line)
        XCTAssertGreaterThan(bounds.width, 0, "\(label): bounding width should be > 0", file: file, line: line)
        XCTAssertGreaterThan(bounds.height, 0, "\(label): bounding height should be > 0", file: file, line: line)
    }

    private func makeTheme(shape: StudioTheme.Shape, curve: Double = 0.54, shoulder: Double = 0.75) -> StudioTheme {
        var theme = StudioTheme()
        theme.shape = shape
        theme.curve = curve
        theme.shoulder = shoulder
        return theme
    }

    // MARK: - Single-ring and multi-ring outlines & margins

    func test_outlineAndMargin_singleRing_nonEmptyFiniteForLeafAndPetal() {
        let counts = [1, 4, 8, 12]
        let radius: CGFloat = 190

        for shape in [StudioTheme.Shape.leaf, .petal] {
            let theme = makeTheme(shape: shape)
            for count in counts {
                for index in [0, max(0, count - 1)] {
                    let sector = StudioSector(index: index, count: count, theme: theme)
                    let blade = StudioBladeGeometry(sector: sector, radius: radius)
                    let tag = "\(shape) single-ring count=\(count) index=\(index)"

                    XCTAssertTrue(blade.angle.isFinite, tag)
                    XCTAssertEqual(blade.angle, (2 * .pi / Double(count)) * Double(index), accuracy: 1e-9, tag)
                    XCTAssertEqual(blade.base, 0, accuracy: 1e-9, tag)
                    XCTAssertTrue(blade.tip.isFinite && blade.tip > 0 && blade.tip <= radius, tag)

                    for underlapping in [false, true] {
                        assertNonEmptyFinitePath(blade.margin(underlapping: underlapping), "\(tag) margin(underlapping: \(underlapping))")
                        assertNonEmptyFinitePath(blade.outline(underlapping: underlapping), "\(tag) outline(underlapping: \(underlapping))")
                    }

                    // Underlapping petals spread wider than non-underlapping petals when count > 1.
                    if shape == .petal && count > 1 {
                        let normalBounds = blade.outline(underlapping: false).boundingRect
                        let underBounds = blade.outline(underlapping: true).boundingRect
                        XCTAssertGreaterThanOrEqual(underBounds.width, normalBounds.width, tag)
                    }
                }
            }
        }
    }

    func test_outlineAndMargin_multiRing_nonEmptyFiniteForLeafAndPetal() {
        for slotCount in [20, 36] {
            let layout = RadialGeometry.ringLayout(
                slotCount: slotCount,
                baseDiscDiameter: 380,
                baseTotalDiameter: 660,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 114
            )
            XCTAssertTrue(layout.isMultiRing)
            let discRadius = layout.discDiameter / 2

            for shape in [StudioTheme.Shape.leaf, .petal] {
                let theme = makeTheme(shape: shape)
                for ring in layout.rings {
                    let sector = StudioSector(
                        slot: ring.startIndex,
                        ring: ring,
                        layout: layout,
                        theme: theme,
                        length: 1.0
                    )
                    let blade = StudioBladeGeometry(sector: sector, radius: discRadius)
                    let tag = "\(shape) multi-ring slots=\(slotCount) ringCount=\(ring.count)"

                    XCTAssertTrue(blade.angle.isFinite, tag)
                    XCTAssertTrue(blade.base.isFinite && blade.base > 0, tag)
                    XCTAssertTrue(blade.tip.isFinite && blade.tip > blade.base, tag)

                    for underlapping in [false, true] {
                        assertNonEmptyFinitePath(blade.margin(underlapping: underlapping), "\(tag) margin(underlapping: \(underlapping))")
                        assertNonEmptyFinitePath(blade.outline(underlapping: underlapping), "\(tag) outline(underlapping: \(underlapping))")
                    }
                }
            }
        }
    }

    // MARK: - Filaments, veins & point symmetry

    func test_filamentAndVeins_nonEmptyAndFiniteAcrossSides() {
        let sides: [Double] = [-1.0, -0.75, -0.5, -0.25, 0.0, 0.25, 0.5, 0.75, 1.0]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            let theme = makeTheme(shape: shape)
            for count in [1, 4, 8, 12] {
                let sector = StudioSector(index: 0, count: count, theme: theme)
                let blade = StudioBladeGeometry(sector: sector, radius: 190)
                let tag = "\(shape) count=\(count)"

                for side in sides {
                    let filament = blade.filament(side: side)
                    XCTAssertFalse(filament.isEmpty, "\(tag) filament(side: \(side))")
                    let bounds = filament.boundingRect
                    assertFiniteRect(bounds, "\(tag) filament(side: \(side))")
                    XCTAssertGreaterThan(bounds.height, 0, "\(tag) filament(side: \(side))")
                    if abs(side) > 0.001 {
                        XCTAssertGreaterThan(bounds.width, 0, "\(tag) filament(side: \(side))")
                    }
                }

                let (primary, branches) = blade.veins()
                assertNonEmptyFinitePath(primary, "\(tag) veins.primary")
                assertNonEmptyFinitePath(branches, "\(tag) veins.branches")
            }
        }
    }

    func test_point_symmetryCenterlineAndDistanceInvariants() {
        for shape in [StudioTheme.Shape.leaf, .petal] {
            let theme = makeTheme(shape: shape)
            for count in [1, 4, 8, 12] {
                let sector = StudioSector(index: 0, count: count, theme: theme)
                let blade = StudioBladeGeometry(sector: sector, radius: 190)
                let dist: CGFloat = 120

                // side == 0 always points straight up along -y.
                let center = blade.point(0, at: dist)
                XCTAssertEqual(center.x, 0, accuracy: 1e-9)
                XCTAssertEqual(center.y, -dist, accuracy: 1e-9)

                // ±side are mirror-symmetric across the vertical centerline and preserve radial distance.
                for side in [0.15, 0.5, 0.85, 1.0] {
                    let pos = blade.point(side, at: dist)
                    let neg = blade.point(-side, at: dist)
                    XCTAssertTrue(pos.x.isFinite && pos.y.isFinite)
                    XCTAssertTrue(neg.x.isFinite && neg.y.isFinite)
                    XCTAssertEqual(pos.x, -neg.x, accuracy: 1e-9)
                    XCTAssertEqual(pos.y, neg.y, accuracy: 1e-9)
                    XCTAssertEqual(hypot(pos.x, pos.y), dist, accuracy: 1e-6)
                }

                // rim(0) reaches blade.tip straight up along -y.
                let rimTip = blade.rim(0)
                XCTAssertEqual(rimTip.x, 0, accuracy: 1e-9)
                XCTAssertEqual(rimTip.y, -blade.tip, accuracy: 1e-6)
            }
        }
    }

    // MARK: - Degenerate & non-finite guards

    func test_degenerateAndNonFiniteInputs_guardedCleanlyWithoutCrash() {
        // Non-finite sector parameters (length, curve, shoulder, inner/outer fractions, gap, count <= 0)
        // are sanitized by StudioSector so every blade query stays finite and valid.
        for shape in [StudioTheme.Shape.leaf, .petal] {
            var badTheme = StudioTheme()
            badTheme.shape = shape
            badTheme.curve = .nan
            badTheme.shoulder = .infinity

            for rawCount in [-4, 0, 1] {
                let sector = StudioSector(
                    index: 0,
                    count: rawCount,
                    theme: badTheme,
                    length: .nan,
                    iconRadius: .nan,
                    innerRadiusFraction: .nan,
                    outerRadiusFraction: .infinity,
                    gapDegrees: .nan
                )
                let blade = StudioBladeGeometry(sector: sector, radius: 160)
                XCTAssertTrue(blade.angle.isFinite)
                XCTAssertTrue(blade.base.isFinite)
                XCTAssertTrue(blade.tip.isFinite && blade.tip > 0)

                assertNonEmptyFinitePath(blade.margin(underlapping: false), "\(shape) sanitized count=\(rawCount) margin(false)")
                assertNonEmptyFinitePath(blade.margin(underlapping: true), "\(shape) sanitized count=\(rawCount) margin(true)")
                assertNonEmptyFinitePath(blade.outline(underlapping: false), "\(shape) sanitized count=\(rawCount) outline(false)")
                assertNonEmptyFinitePath(blade.outline(underlapping: true), "\(shape) sanitized count=\(rawCount) outline(true)")

                let filament = blade.filament(side: 0.5)
                assertFiniteRect(filament.boundingRect, "\(shape) sanitized filament")
                let (primary, branches) = blade.veins()
                assertNonEmptyFinitePath(primary, "\(shape) sanitized veins.primary")
                assertNonEmptyFinitePath(branches, "\(shape) sanitized veins.branches")
            }
        }

        // Zero and negative finite radii: margin/outline return empty paths; properties stay finite.
        let theme = makeTheme(shape: .petal)
        let sector = StudioSector(index: 1, count: 6, theme: theme, innerRadiusFraction: 0.3, outerRadiusFraction: 0.9)
        for badRadius: CGFloat in [0, -1, -200] {
            let blade = StudioBladeGeometry(sector: sector, radius: badRadius)
            XCTAssertTrue(blade.angle.isFinite)
            XCTAssertTrue(blade.base.isFinite)
            XCTAssertTrue(blade.tip.isFinite)
            XCTAssertTrue(blade.margin(underlapping: false).isEmpty)
            XCTAssertTrue(blade.margin(underlapping: true).isEmpty)
            XCTAssertTrue(blade.outline(underlapping: false).isEmpty)
            XCTAssertTrue(blade.outline(underlapping: true).isEmpty)
            XCTAssertTrue(blade.filament(side: 0.5).isEmpty)
            let (primary, branches) = blade.veins()
            XCTAssertTrue(primary.isEmpty)
            XCTAssertTrue(branches.isEmpty)
        }

        // Non-finite radii (.nan, ±.infinity): angle, base, tip stay finite and all paths return empty Path().
        for nonFiniteRadius: CGFloat in [.nan, .infinity, -.infinity] {
            let blade = StudioBladeGeometry(sector: sector, radius: nonFiniteRadius)
            XCTAssertTrue(blade.angle.isFinite)
            XCTAssertEqual(blade.base, 0)
            XCTAssertEqual(blade.tip, 0)
            XCTAssertTrue(blade.margin(underlapping: false).isEmpty)
            XCTAssertTrue(blade.margin(underlapping: true).isEmpty)
            XCTAssertTrue(blade.outline(underlapping: false).isEmpty)
            XCTAssertTrue(blade.outline(underlapping: true).isEmpty)
            XCTAssertTrue(blade.filament(side: 0.5).isEmpty)
            let (primary, branches) = blade.veins()
            XCTAssertTrue(primary.isEmpty)
            XCTAssertTrue(branches.isEmpty)
        }

        // Non-finite inputs to point(_:at:), rim(_:), and filament(side:) sanitize cleanly to .zero / empty Path().
        let normalBlade = StudioBladeGeometry(sector: StudioSector(index: 0, count: 6, theme: theme), radius: 190)
        for badSide in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(normalBlade.point(badSide, at: 100), .zero)
            XCTAssertEqual(normalBlade.rim(badSide), .zero)
            XCTAssertTrue(normalBlade.filament(side: badSide).isEmpty)
        }
        for badDistance in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertEqual(normalBlade.point(0.5, at: badDistance), .zero)
        }
    }

    // MARK: - 1-slot seamless closure & zero degenerate spoke

    func test_singleSlotBlade_closesSeamlesslyWithoutDegenerateSpokeToOrigin() {
        let radius: CGFloat = 190
        let configs: [(label: String, innerFraction: Double, outerFraction: Double)] = [
            ("single-ring base==0", 0.0, 1.0),
            ("multi-ring outer base>0", 0.56, 1.0),
        ]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            let theme = makeTheme(shape: shape)
            for config in configs {
                let sector = StudioSector(
                    index: 0,
                    count: 1,
                    theme: theme,
                    innerRadiusFraction: config.innerFraction,
                    outerRadiusFraction: config.outerFraction,
                    gapDegrees: 2.0
                )
                let blade = StudioBladeGeometry(sector: sector, radius: radius)

                for underlapping in [false, true] {
                    let tag = "\(shape) \(config.label) underlapping=\(underlapping)"

                    // Margin closes seamlessly at 6 o'clock (x == 0, y > 0) with zero crack.
                    let margin = blade.margin(underlapping: underlapping)
                    assertNonEmptyFinitePath(margin, "\(tag) margin")
                    var marginFirst: CGPoint?
                    var marginLast: CGPoint?
                    margin.forEach { element in
                        switch element {
                        case .move(let pt):
                            if marginFirst == nil { marginFirst = pt }
                            marginLast = pt
                        case .line(let pt):
                            marginLast = pt
                        case .quadCurve(let pt, _):
                            marginLast = pt
                        case .curve(let pt, _, _):
                            marginLast = pt
                        case .closeSubpath:
                            break
                        }
                    }
                    let startPt = try? XCTUnwrap(marginFirst, "\(tag) margin first point")
                    let endPt = try? XCTUnwrap(marginLast, "\(tag) margin last point")
                    if let startPt, let endPt {
                        XCTAssertEqual(startPt.x, 0, accuracy: 1e-6, "\(tag) start x")
                        XCTAssertEqual(endPt.x, 0, accuracy: 1e-6, "\(tag) end x")
                        XCTAssertGreaterThan(startPt.y, 0, "\(tag) start y at 6 o'clock")
                        XCTAssertEqual(startPt.y, endPt.y, accuracy: 1e-6, "\(tag) seamless closure at 6 o'clock")
                    }

                    // Outline is non-empty, closed, and contains zero line/move to .zero.
                    let outline = blade.outline(underlapping: underlapping)
                    assertNonEmptyFinitePath(outline, "\(tag) outline")

                    var closeCount = 0
                    var spokeToOriginCount = 0
                    outline.forEach { element in
                        switch element {
                        case .move(let pt), .line(let pt):
                            if hypot(pt.x, pt.y) < 1e-6 {
                                spokeToOriginCount += 1
                            }
                        case .quadCurve, .curve:
                            break
                        case .closeSubpath:
                            closeCount += 1
                        }
                    }

                    XCTAssertEqual(spokeToOriginCount, 0, "\(tag): must not emit degenerate spoke to .zero")
                    if !underlapping && blade.base > 0 {
                        XCTAssertEqual(closeCount, 2, "\(tag): annular 1-slot outline closes outer rim and inner hole")
                        XCTAssertFalse(outline.contains(.zero, eoFill: false), "\(tag): inner hole excluded (non-zero winding)")
                        XCTAssertFalse(outline.contains(.zero, eoFill: true), "\(tag): inner hole excluded (even-odd)")
                        let midBand = CGPoint(x: 0, y: -(blade.base + blade.tip) / 2)
                        XCTAssertTrue(outline.contains(midBand, eoFill: false), "\(tag): annular band filled")
                    } else {
                        XCTAssertEqual(closeCount, 1, "\(tag): closed 360° outline")
                        XCTAssertTrue(outline.contains(.zero, eoFill: false), "\(tag): full disc contains center")
                    }
                }
            }
        }
    }

    // MARK: - Fold gradient span points (1-slot non-degenerate & multi-slot parity)

    func test_foldSpanPoints_singleSlotIsHorizontalSymmetricAndMultiSlotMatchesBladePoints() {
        let radius: CGFloat = 190
        let distance: CGFloat = 120

        for shape in [StudioTheme.Shape.leaf, .petal] {
            let theme = makeTheme(shape: shape)

            // 1-slot blade: non-degenerate horizontal span (-d, 0) -> (+d, 0).
            let singleSector = StudioSector(index: 0, count: 1, theme: theme)
            let singleBlade = StudioBladeGeometry(sector: singleSector, radius: radius)
            let singleSpan = singleBlade.foldSpanPoints(at: distance)
            XCTAssertTrue(singleSpan.start.x.isFinite && singleSpan.start.y.isFinite)
            XCTAssertTrue(singleSpan.end.x.isFinite && singleSpan.end.y.isFinite)
            XCTAssertNotEqual(singleSpan.start, singleSpan.end, "\(shape) 1-slot span must be non-degenerate")
            XCTAssertEqual(singleSpan.start.x, -distance, accuracy: 1e-9, "\(shape) 1-slot start.x")
            XCTAssertEqual(singleSpan.start.y, 0, accuracy: 1e-9, "\(shape) 1-slot start.y")
            XCTAssertEqual(singleSpan.end.x, distance, accuracy: 1e-9, "\(shape) 1-slot end.x")
            XCTAssertEqual(singleSpan.end.y, 0, accuracy: 1e-9, "\(shape) 1-slot end.y")

            // Multi-slot blades: match (point(-1, at:), point(1, at:)) exactly.
            for count in [2, 4, 8, 12] {
                let sector = StudioSector(index: 0, count: count, theme: theme)
                let blade = StudioBladeGeometry(sector: sector, radius: radius)
                let span = blade.foldSpanPoints(at: distance)
                let expectedStart = blade.point(-1, at: distance)
                let expectedEnd = blade.point(1, at: distance)

                XCTAssertTrue(span.start.x.isFinite && span.start.y.isFinite)
                XCTAssertTrue(span.end.x.isFinite && span.end.y.isFinite)
                XCTAssertNotEqual(span.start, span.end, "\(shape) count=\(count) span must be non-degenerate")
                XCTAssertEqual(span.start.x, expectedStart.x, accuracy: 1e-9, "\(shape) count=\(count) start.x")
                XCTAssertEqual(span.start.y, expectedStart.y, accuracy: 1e-9, "\(shape) count=\(count) start.y")
                XCTAssertEqual(span.end.x, expectedEnd.x, accuracy: 1e-9, "\(shape) count=\(count) end.x")
                XCTAssertEqual(span.end.y, expectedEnd.y, accuracy: 1e-9, "\(shape) count=\(count) end.y")
            }

            // Invalid / non-positive / non-finite distances sanitize cleanly to (.zero, .zero).
            for badDistance: CGFloat in [0, -1, -120, .nan, .infinity, -.infinity] {
                let badSpan = singleBlade.foldSpanPoints(at: badDistance)
                XCTAssertEqual(badSpan.start, .zero, "\(shape) distance=\(badDistance)")
                XCTAssertEqual(badSpan.end, .zero, "\(shape) distance=\(badDistance)")
            }
        }
    }

    // MARK: - Leaf veins & radial gradient start radius (single-ring & multi-ring)

    private func extractQuadSubpaths(from path: Path) -> [(start: CGPoint, control: CGPoint, end: CGPoint)] {
        var result: [(start: CGPoint, control: CGPoint, end: CGPoint)] = []
        var currentStart: CGPoint?
        path.forEach { element in
            switch element {
            case .move(let pt):
                currentStart = pt
            case .quadCurve(let end, let control):
                if let start = currentStart {
                    result.append((start: start, control: control, end: end))
                }
                currentStart = end
            case .line, .curve, .closeSubpath:
                break
            }
        }
        return result
    }

    func test_veins_singleRingBaseZero_preservesExactOriginAndGeometry() {
        let theme = makeTheme(shape: .leaf)
        let radius: CGFloat = 190

        for count in [1, 4, 8, 12] {
            for index in [0, max(0, count - 1)] {
                let sector = StudioSector(index: index, count: count, theme: theme)
                let blade = StudioBladeGeometry(sector: sector, radius: radius)
                let tag = "single-ring leaf count=\(count) index=\(index)"

                XCTAssertEqual(blade.base, 0, accuracy: 1e-12, tag)
                XCTAssertEqual(blade.leafGradientStartRadius, 0, accuracy: 1e-12, tag)

                let (primary, branches) = blade.veins()
                assertNonEmptyFinitePath(primary, "\(tag) primary")
                assertNonEmptyFinitePath(branches, "\(tag) branches")

                let primaryCurves = extractQuadSubpaths(from: primary)
                let branchCurves = extractQuadSubpaths(from: branches)
                XCTAssertEqual(primaryCurves.count, 3, "\(tag) 3 primary ribs")
                XCTAssertEqual(branchCurves.count, 12, "\(tag) 12 branch veins")

                var primaryIndex = 0
                var branchIndex = 0
                for rib in [-0.66, 0.0, 0.66] {
                    let sway = sin(7 * blade.angle + rib * 3 + 0.8)
                    let expectedEnd = blade.rim(rib + 0.08 * sway)
                    let expectedControl = blade.point(rib - 0.14 * sway, at: blade.tip * 0.52)

                    let p = primaryCurves[primaryIndex]
                    primaryIndex += 1
                    XCTAssertEqual(p.start.x, 0, accuracy: 1e-12, "\(tag) rib=\(rib) root.x")
                    XCTAssertEqual(p.start.y, 0, accuracy: 1e-12, "\(tag) rib=\(rib) root.y")
                    // SwiftUI.Path stores element coordinates in Float32 (~1e-5 at r=190).
                    XCTAssertEqual(p.control.x, expectedControl.x, accuracy: 1e-4, "\(tag) rib=\(rib) control.x")
                    XCTAssertEqual(p.control.y, expectedControl.y, accuracy: 1e-4, "\(tag) rib=\(rib) control.y")
                    XCTAssertEqual(p.end.x, expectedEnd.x, accuracy: 1e-4, "\(tag) rib=\(rib) end.x")
                    XCTAssertEqual(p.end.y, expectedEnd.y, accuracy: 1e-4, "\(tag) rib=\(rib) end.y")

                    for direction in [-1.0, 1.0] {
                        for (distance, side) in [(0.49, 0.31), (0.75, 0.16)] {
                            let t = distance + 0.055 * direction * sway
                            let expectedStart = CGPoint(
                                x: 2 * t * (1 - t) * expectedControl.x + t * t * expectedEnd.x,
                                y: 2 * t * (1 - t) * expectedControl.y + t * t * expectedEnd.y
                            )
                            let fork = rib + direction * side
                            let expectedBend = blade.point(fork, at: blade.tip * (t + 0.12))
                            let expectedBranchEnd = blade.rim(fork)

                            let b = branchCurves[branchIndex]
                            branchIndex += 1
                            XCTAssertEqual(b.start.x, expectedStart.x, accuracy: 1e-4, "\(tag) branch start.x")
                            XCTAssertEqual(b.start.y, expectedStart.y, accuracy: 1e-4, "\(tag) branch start.y")
                            XCTAssertEqual(b.control.x, expectedBend.x, accuracy: 1e-4, "\(tag) branch control.x")
                            XCTAssertEqual(b.control.y, expectedBend.y, accuracy: 1e-4, "\(tag) branch control.y")
                            XCTAssertEqual(b.end.x, expectedBranchEnd.x, accuracy: 1e-4, "\(tag) branch end.x")
                            XCTAssertEqual(b.end.y, expectedBranchEnd.y, accuracy: 1e-4, "\(tag) branch end.y")
                        }
                    }
                }
            }
        }
    }

    func test_veins_multiRingAnnularLeaf_anchorsRootControlBranchesAndGradientInsideRingBand() {
        let theme = makeTheme(shape: .leaf)

        for (slotCount, expectedRingCount) in [(18, 2), (36, 3)] {
            let layout = RadialGeometry.ringLayout(
                slotCount: slotCount,
                baseDiscDiameter: 380,
                baseTotalDiameter: 660,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 114
            )
            XCTAssertTrue(layout.isMultiRing, "slots=\(slotCount) must be multi-ring")
            XCTAssertEqual(layout.rings.count, expectedRingCount, "slots=\(slotCount) ring count")
            let discRadius = layout.discDiameter / 2

            for (ringIdx, ring) in layout.rings.enumerated() {
                for offset in [0, ring.count / 2, max(0, ring.count - 1)] {
                    let slotID = ring.startIndex + offset
                    let sector = StudioSector(
                        slot: slotID,
                        ring: ring,
                        layout: layout,
                        theme: theme,
                        length: 1.0
                    )
                    let blade = StudioBladeGeometry(sector: sector, radius: discRadius)
                    let tag = "slots=\(slotCount) ring=\(ringIdx) offset=\(offset)"

                    XCTAssertGreaterThan(blade.base, 0, tag)
                    XCTAssertGreaterThan(blade.tip, blade.base, tag)
                    let expectedStartRadius = min(max(0, blade.base * 0.78), blade.tip)
                    XCTAssertEqual(blade.leafGradientStartRadius, expectedStartRadius, accuracy: 1e-9, tag)
                    XCTAssertGreaterThan(blade.leafGradientStartRadius, 0, tag)
                    XCTAssertLessThan(blade.leafGradientStartRadius, blade.base, tag)

                    let (primary, branches) = blade.veins()
                    assertNonEmptyFinitePath(primary, "\(tag) primary")
                    assertNonEmptyFinitePath(branches, "\(tag) branches")

                    let primaryCurves = extractQuadSubpaths(from: primary)
                    let branchCurves = extractQuadSubpaths(from: branches)
                    XCTAssertEqual(primaryCurves.count, 3, "\(tag) primary count")
                    XCTAssertEqual(branchCurves.count, 12, "\(tag) branch count")

                    for (idx, p) in primaryCurves.enumerated() {
                        XCTAssertTrue(p.start.x.isFinite && p.start.y.isFinite, "\(tag) primary[\(idx)] start finite")
                        XCTAssertTrue(p.control.x.isFinite && p.control.y.isFinite, "\(tag) primary[\(idx)] control finite")
                        XCTAssertTrue(p.end.x.isFinite && p.end.y.isFinite, "\(tag) primary[\(idx)] end finite")

                        let rootRadius = hypot(p.start.x, p.start.y)
                        XCTAssertGreaterThanOrEqual(rootRadius, blade.base * 0.80 - 1e-6, "\(tag) primary[\(idx)] root >= 0.80*base")
                        XCTAssertLessThanOrEqual(rootRadius, blade.base + 1e-6, "\(tag) primary[\(idx)] root <= base")

                        let controlRadius = hypot(p.control.x, p.control.y)
                        XCTAssertGreaterThanOrEqual(controlRadius, blade.base - 1e-6, "\(tag) primary[\(idx)] control >= base")
                        XCTAssertLessThanOrEqual(controlRadius, blade.tip + 1e-6, "\(tag) primary[\(idx)] control <= tip")

                        let endRadius = hypot(p.end.x, p.end.y)
                        XCTAssertGreaterThanOrEqual(endRadius, blade.base - 1e-4, "\(tag) primary[\(idx)] end >= base")
                        XCTAssertLessThanOrEqual(endRadius, ring.outerRadius + 1e-4, "\(tag) primary[\(idx)] end <= ring.outerRadius")
                    }

                    for (idx, b) in branchCurves.enumerated() {
                        XCTAssertTrue(b.start.x.isFinite && b.start.y.isFinite, "\(tag) branch[\(idx)] start finite")
                        XCTAssertTrue(b.control.x.isFinite && b.control.y.isFinite, "\(tag) branch[\(idx)] control finite")
                        XCTAssertTrue(b.end.x.isFinite && b.end.y.isFinite, "\(tag) branch[\(idx)] end finite")

                        let startRadius = hypot(b.start.x, b.start.y)
                        XCTAssertGreaterThanOrEqual(startRadius, blade.base - 1e-4, "\(tag) branch[\(idx)] start >= base")
                        XCTAssertLessThanOrEqual(startRadius, blade.tip + 1e-4, "\(tag) branch[\(idx)] start <= tip")

                        let bendRadius = hypot(b.control.x, b.control.y)
                        XCTAssertGreaterThanOrEqual(bendRadius, blade.base - 1e-4, "\(tag) branch[\(idx)] bend >= base")
                        XCTAssertLessThanOrEqual(bendRadius, blade.tip + 1e-4, "\(tag) branch[\(idx)] bend <= tip")

                        let endRadius = hypot(b.end.x, b.end.y)
                        XCTAssertGreaterThanOrEqual(endRadius, blade.base - 1e-4, "\(tag) branch[\(idx)] end >= base")
                        XCTAssertLessThanOrEqual(endRadius, ring.outerRadius + 1e-4, "\(tag) branch[\(idx)] end <= ring.outerRadius")
                    }
                }
            }
        }

        // Guard edge cases: non-finite / zero / negative radius -> 0, and base > tip clamps to tip.
        let annularSector = StudioSector(index: 0, count: 12, theme: theme, innerRadiusFraction: 0.6, outerRadiusFraction: 1.0)
        for badRadius: CGFloat in [0, -50, .nan, .infinity, -.infinity] {
            let blade = StudioBladeGeometry(sector: annularSector, radius: badRadius)
            XCTAssertEqual(blade.leafGradientStartRadius, 0)
        }
        let invertedSector = StudioSector(index: 0, count: 12, theme: theme, innerRadiusFraction: 0.9, outerRadiusFraction: 0.5)
        let invertedBlade = StudioBladeGeometry(sector: invertedSector, radius: 200)
        XCTAssertLessThanOrEqual(invertedBlade.leafGradientStartRadius, invertedBlade.tip)
        XCTAssertGreaterThanOrEqual(invertedBlade.leafGradientStartRadius, 0)
    }

    // MARK: - Non-positive span (tip <= base) guards across all four path builders

    func test_nonPositiveSpan_returnsEmptyPathsAcrossAllBuildersAndPositiveSpanRemainsValid() {
        let radius: CGFloat = 190

        func assertAllBuildersEmpty(_ blade: StudioBladeGeometry, _ tag: String) {
            XCTAssertTrue(blade.margin(underlapping: false).isEmpty, "\(tag) margin(false)")
            XCTAssertTrue(blade.margin(underlapping: true).isEmpty, "\(tag) margin(true)")
            XCTAssertTrue(blade.outline(underlapping: false).isEmpty, "\(tag) outline(false)")
            XCTAssertTrue(blade.outline(underlapping: true).isEmpty, "\(tag) outline(true)")
            XCTAssertTrue(blade.filament(side: -1).isEmpty, "\(tag) filament(-1)")
            XCTAssertTrue(blade.filament(side: 1).isEmpty, "\(tag) filament(1)")
            let (primary, branches) = blade.veins()
            XCTAssertTrue(primary.isEmpty, "\(tag) veins.primary")
            XCTAssertTrue(branches.isEmpty, "\(tag) veins.branches")
        }

        func assertAllBuildersNonEmpty(_ blade: StudioBladeGeometry, _ tag: String) {
            assertNonEmptyFinitePath(blade.margin(underlapping: false), "\(tag) margin(false)")
            assertNonEmptyFinitePath(blade.margin(underlapping: true), "\(tag) margin(true)")
            assertNonEmptyFinitePath(blade.outline(underlapping: false), "\(tag) outline(false)")
            assertNonEmptyFinitePath(blade.outline(underlapping: true), "\(tag) outline(true)")
            assertNonEmptyFinitePath(blade.filament(side: -1), "\(tag) filament(-1)")
            assertNonEmptyFinitePath(blade.filament(side: 1), "\(tag) filament(1)")
            let (primary, branches) = blade.veins()
            assertNonEmptyFinitePath(primary, "\(tag) veins.primary")
            assertNonEmptyFinitePath(branches, "\(tag) veins.branches")
        }

        let emptyConfigs: [(label: String, inner: Double, outer: Double, length: Double)] = [
            ("multi-ring inverted", 0.75, 0.55, 1.0),
            ("multi-ring zero-thickness", 0.6, 0.6, 1.0),
            ("multi-ring zero-length", 0.45, 0.90, 0.0),
            ("single-ring zero-length", 0.0, 1.0, 0.0),
        ]

        let validConfigs: [(label: String, inner: Double, outer: Double, length: Double)] = [
            ("multi-ring valid", 0.45, 0.90, 0.8),
            ("single-ring valid", 0.0, 1.0, 0.8),
        ]

        for shape in [StudioTheme.Shape.leaf, .petal] {
            let theme = makeTheme(shape: shape)
            for count in [1, 6] {
                for config in emptyConfigs {
                    let sector = StudioSector(
                        index: 0,
                        count: count,
                        theme: theme,
                        length: config.length,
                        innerRadiusFraction: config.inner,
                        outerRadiusFraction: config.outer
                    )
                    let blade = StudioBladeGeometry(sector: sector, radius: radius)
                    assertAllBuildersEmpty(blade, "\(shape) count=\(count) \(config.label)")
                }

                for config in validConfigs {
                    let sector = StudioSector(
                        index: 0,
                        count: count,
                        theme: theme,
                        length: config.length,
                        innerRadiusFraction: config.inner,
                        outerRadiusFraction: config.outer
                    )
                    let blade = StudioBladeGeometry(sector: sector, radius: radius)
                    assertAllBuildersNonEmpty(blade, "\(shape) count=\(count) \(config.label)")
                }
            }
        }
    }
}
