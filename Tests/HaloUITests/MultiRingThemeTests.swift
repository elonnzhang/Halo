import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import HaloCore
@testable import HaloUI

final class MultiRingThemeTests: XCTestCase {

    // MARK: - Helpers

    private static func makeLayout(slotCount: Int) -> RadialRingLayout {
        RadialGeometry.ringLayout(
            slotCount: slotCount,
            baseDiscDiameter: 380,
            baseTotalDiameter: 660,
            deadzoneRadius: 56,
            baseIconSize: 48,
            baseIconRadius: 114,
            visibleOuterFactor: 0.84,
            softEdgeStart: 0.80,
            baseGapDegrees: 1.0
        )
    }

    private static func extractPoints(from path: Path) -> [CGPoint] {
        var points: [CGPoint] = []
        path.forEach { element in
            switch element {
            case .move(let to):
                points.append(to)
            case .line(let to):
                points.append(to)
            case .quadCurve(let to, let control):
                points.append(control)
                points.append(to)
            case .curve(let to, let c1, let c2):
                points.append(c1)
                points.append(c2)
                points.append(to)
            case .closeSubpath:
                break
            }
        }
        return points
    }

    private static func makeSector(
        ring: RadialRing,
        localIndex: Int,
        discDiameter: CGFloat,
        theme: StudioTheme,
        length: Double = 1.0
    ) -> StudioSector {
        let discRadius = discDiameter / 2
        return StudioSector(
            index: localIndex,
            count: ring.count,
            theme: theme,
            length: length,
            iconRadius: Double(ring.iconRadius / discRadius),
            innerRadiusFraction: Double(ring.innerRadius / discRadius),
            outerRadiusFraction: Double(ring.outerRadius / discRadius),
            gapDegrees: ring.gapDegrees
        )
    }

    // MARK: - 1. All shapes across 1-ring, 2-ring, and 3-ring layouts

    func testAllStudioShapesAreValidAndBoundedAcrossSingleAndMultiRingLayouts() {
        let slotCounts = [8, 18, 28, 36]
        for slotCount in slotCounts {
            let layout = Self.makeLayout(slotCount: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let discRadius = layout.discDiameter / 2

            for shape in StudioTheme.Shape.allCases {
                var theme = StudioTheme()
                theme.shape = shape

                for ring in layout.rings {
                    for localIndex in 0..<ring.count {
                        let sector: StudioSector
                        if layout.isMultiRing {
                            sector = Self.makeSector(
                                ring: ring,
                                localIndex: localIndex,
                                discDiameter: layout.discDiameter,
                                theme: theme
                            )
                        } else {
                            sector = StudioSector(
                                index: localIndex,
                                count: ring.count,
                                theme: theme,
                                length: 1.0,
                                iconRadius: Double(ring.iconRadius / discRadius)
                            )
                        }

                        let path = sector.path(in: rect)
                        XCTAssertFalse(path.isEmpty, "Empty path for \(shape) N=\(slotCount) ring=\(ring.ringIndex) slot=\(localIndex)")

                        let bbox = path.boundingRect
                        XCTAssertTrue(bbox.width > 1 && bbox.height > 1, "Degenerate bbox for \(shape) N=\(slotCount)")
                        XCTAssertGreaterThanOrEqual(bbox.minX, rect.minX - 1.5, "\(shape) bbox minX below rect")
                        XCTAssertLessThanOrEqual(bbox.maxX, rect.maxX + 1.5, "\(shape) bbox maxX above rect")
                        XCTAssertGreaterThanOrEqual(bbox.minY, rect.minY - 1.5, "\(shape) bbox minY below rect")
                        XCTAssertLessThanOrEqual(bbox.maxY, rect.maxY + 1.5, "\(shape) bbox maxY above rect")

                        let points = Self.extractPoints(from: path)
                        XCTAssertFalse(points.isEmpty)
                        for pt in points {
                            XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "NaN/inf point in \(shape) N=\(slotCount)")
                        }
                        path.forEach { element in
                            let vertex: CGPoint?
                            switch element {
                            case .move(let p), .line(let p), .quadCurve(let p, _), .curve(let p, _, _):
                                vertex = p
                            case .closeSubpath:
                                vertex = nil
                            }
                            if let pt = vertex {
                                XCTAssertGreaterThanOrEqual(pt.x, rect.minX - 1.5, "\(shape) x below rect")
                                XCTAssertLessThanOrEqual(pt.x, rect.maxX + 1.5, "\(shape) x above rect")
                                XCTAssertGreaterThanOrEqual(pt.y, rect.minY - 1.5, "\(shape) y below rect")
                                XCTAssertLessThanOrEqual(pt.y, rect.maxY + 1.5, "\(shape) y above rect")
                            }
                        }

                        // Every sector must contain its own icon center.
                        let iconOffset = RadialGeometry.center(
                            of: localIndex,
                            sectorCount: ring.count,
                            radius: ring.iconRadius
                        )
                        let iconPoint = CGPoint(x: rect.midX + iconOffset.x, y: rect.midY - iconOffset.y)
                        XCTAssertTrue(
                            path.contains(iconPoint),
                            "Icon center outside sector for \(shape) N=\(slotCount) ring=\(ring.ringIndex) slot=\(localIndex)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 2. Single-ring backward compatibility

    func testSingleRingBoundingBoxesMatchLegacyBehavior() {
        let rect = CGRect(x: 0, y: 0, width: 380, height: 380)
        for shape in StudioTheme.Shape.allCases {
            var theme = StudioTheme()
            theme.shape = shape
            let legacy = StudioSector(index: 0, count: 8, theme: theme, length: 1.0, iconRadius: 0.60)
            let explicitDefault = StudioSector(
                index: 0,
                count: 8,
                theme: theme,
                length: 1.0,
                iconRadius: 0.60,
                innerRadiusFraction: 0,
                outerRadiusFraction: 1,
                gapDegrees: nil
            )
            XCTAssertFalse(legacy.isAnnular)
            XCTAssertEqual(legacy.path(in: rect).boundingRect, explicitDefault.path(in: rect).boundingRect)

            // Verify expected legacy outer reach for `.leaf` and `.petal` (0.88R from center).
            if shape == .leaf || shape == .petal {
                let bbox = legacy.path(in: rect).boundingRect
                let expectedTop = 190 - 190 * 0.88
                XCTAssertEqual(bbox.minY, expectedTop, accuracy: 0.5, "\(shape) single-ring top rim drifted")
                XCTAssertEqual(bbox.maxY, 190, accuracy: 0.5, "\(shape) single-ring origin drifted")
            }
        }
    }

    // MARK: - 3. Multi-ring `.classic` & `.glass` match `AnnularSectorShape`

    func testMultiRingClassicAndGlassMatchAnnularSectorShape() {
        for slotCount in [18, 28, 36] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)

            for shape in [StudioTheme.Shape.classic, .glass] {
                var theme = StudioTheme()
                theme.shape = shape

                for ring in layout.rings {
                    for localIndex in 0..<ring.count {
                        let studioPath = Self.makeSector(
                            ring: ring,
                            localIndex: localIndex,
                            discDiameter: layout.discDiameter,
                            theme: theme
                        ).path(in: rect)

                        let annularPath = AnnularSectorShape(
                            index: localIndex,
                            sectorCount: ring.count,
                            innerRadius: ring.innerRadius,
                            outerRadius: ring.outerRadius,
                            gapDegrees: ring.gapDegrees
                        ).path(in: rect)

                        let sb = studioPath.boundingRect
                        let ab = annularPath.boundingRect
                        XCTAssertEqual(sb.minX, ab.minX, accuracy: 0.25)
                        XCTAssertEqual(sb.minY, ab.minY, accuracy: 0.25)
                        XCTAssertEqual(sb.width, ab.width, accuracy: 0.25)
                        XCTAssertEqual(sb.height, ab.height, accuracy: 0.25)
                    }
                }
            }
        }
    }

    func testMultiRingGlassRespectsRimLengthAndPreservesClassic() {
        for slotCount in [18, 28, 36] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let center = CGPoint(x: rect.midX, y: rect.midY)

            var glassTheme = StudioTheme()
            glassTheme.shape = .glass
            var classicTheme = StudioTheme()
            classicTheme.shape = .classic

            for ring in layout.rings {
                let band = ring.outerRadius - ring.innerRadius
                let expectedOut84 = max(ring.innerRadius + 0.5, ring.innerRadius + band * 0.84)

                for localIndex in 0..<ring.count {
                    let glass84 = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: glassTheme, length: 0.84
                    ).path(in: rect)
                    let glass100 = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: glassTheme, length: 1.0
                    ).path(in: rect)
                    let glass102 = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: glassTheme, length: 1.02
                    ).path(in: rect)
                    let glassNaN = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: glassTheme, length: .nan
                    ).path(in: rect)

                    // Every vertex of `.glass` at length 0.84 stays within [rIn, expectedOut84].
                    var maxRadius84: CGFloat = 0
                    glass84.forEach { element in
                        let endpoint: CGPoint?
                        switch element {
                        case .move(let p), .line(let p), .quadCurve(let p, _), .curve(let p, _, _):
                            endpoint = p
                        case .closeSubpath:
                            endpoint = nil
                        }
                        if let pt = endpoint {
                            let r = hypot(pt.x - center.x, pt.y - center.y)
                            maxRadius84 = max(maxRadius84, r)
                            XCTAssertGreaterThanOrEqual(r, ring.innerRadius - 0.25)
                            XCTAssertLessThanOrEqual(r, expectedOut84 + 0.25)
                        }
                    }
                    XCTAssertEqual(maxRadius84, expectedOut84, accuracy: 0.5)

                    // Mid-ray probe inside the trimmed outer strip is excluded from length 0.84 but inside 1.0.
                    let angle = 2 * .pi / Double(ring.count) * Double(localIndex)
                    let trimmedStripR = (expectedOut84 + ring.outerRadius) / 2
                    let trimmedProbe = CGPoint(
                        x: center.x + sin(angle) * trimmedStripR,
                        y: center.y - cos(angle) * trimmedStripR
                    )
                    XCTAssertFalse(glass84.contains(trimmedProbe))
                    XCTAssertTrue(glass100.contains(trimmedProbe))

                    // length = 1.02 and non-finite fallback match length = 1.0 and never cross rOut.
                    XCTAssertEqual(glass102.boundingRect, glass100.boundingRect)
                    XCTAssertEqual(glassNaN.boundingRect, glass100.boundingRect)
                    let outsideProbe = CGPoint(
                        x: center.x + sin(angle) * (ring.outerRadius + 1.0),
                        y: center.y - cos(angle) * (ring.outerRadius + 1.0)
                    )
                    XCTAssertFalse(glass102.contains(outsideProbe))

                    // `.classic` ignores rim length and remains unchanged.
                    let classic84 = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: classicTheme, length: 0.84
                    ).path(in: rect)
                    let classic100 = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: classicTheme, length: 1.0
                    ).path(in: rect)
                    let classic102 = Self.makeSector(
                        ring: ring, localIndex: localIndex, discDiameter: layout.discDiameter,
                        theme: classicTheme, length: 1.02
                    ).path(in: rect)
                    XCTAssertEqual(classic84.boundingRect, classic100.boundingRect)
                    XCTAssertEqual(classic102.boundingRect, classic100.boundingRect)
                }
            }
        }
    }

    // MARK: - 4. Multi-ring `.bubble` non-overlap (radially & circumferentially)

    func testMultiRingBubblesNeverOverlapRadiallyOrCircumferentially() {
        for slotCount in [18, 28, 36] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let center = CGPoint(x: rect.midX, y: rect.midY)

            var theme = StudioTheme()
            theme.shape = .bubble

            for length in [0.84, 1.0, 1.02] {
                var allBubbles: [(ring: Int, slot: Int, center: CGPoint, radius: CGFloat)] = []

                for ring in layout.rings {
                    for localIndex in 0..<ring.count {
                        let sector = Self.makeSector(
                            ring: ring,
                            localIndex: localIndex,
                            discDiameter: layout.discDiameter,
                            theme: theme,
                            length: length
                        )
                        let bubble = sector.bubbleGeometry(in: rect)
                        XCTAssertGreaterThan(bubble.radius, 4, "Bubble too small for N=\(slotCount) ring=\(ring.ringIndex)")

                        // Stay strictly inside [ring.innerRadius, ring.outerRadius].
                        let radialDist = hypot(bubble.center.x - center.x, bubble.center.y - center.y)
                        XCTAssertGreaterThanOrEqual(
                            radialDist - bubble.radius,
                            ring.innerRadius - 0.01,
                            "Bubble invaded inner ring for N=\(slotCount) ring=\(ring.ringIndex) length=\(length)"
                        )
                        XCTAssertLessThanOrEqual(
                            radialDist + bubble.radius,
                            ring.outerRadius + 0.01,
                            "Bubble invaded outer ring for N=\(slotCount) ring=\(ring.ringIndex) length=\(length)"
                        )

                        allBubbles.append((ring.ringIndex, localIndex, bubble.center, bubble.radius))
                    }
                }

                // Pairwise non-overlap across ALL rings and within EVERY ring.
                for i in 0..<allBubbles.count {
                    for j in (i + 1)..<allBubbles.count {
                        let a = allBubbles[i]
                        let b = allBubbles[j]
                        let dist = hypot(a.center.x - b.center.x, a.center.y - b.center.y)
                        XCTAssertGreaterThan(
                            dist,
                            a.radius + b.radius,
                            "Bubbles collided: ring \(a.ring)#\(a.slot) vs ring \(b.ring)#\(b.slot) at N=\(slotCount) length=\(length)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 5. Multi-ring `.leaf` & `.petal` strict radial envelope

    func testMultiRingLeafAndPetalStayStrictlyWithinRingRadialEnvelope() {
        for slotCount in [18, 28, 36] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let center = CGPoint(x: rect.midX, y: rect.midY)

            for shape in [StudioTheme.Shape.leaf, .petal] {
                var theme = StudioTheme()
                theme.shape = shape

                for length in [0.84, 1.0, 1.02] {
                    for ring in layout.rings {
                        for localIndex in 0..<ring.count {
                            let sector = Self.makeSector(
                                ring: ring,
                                localIndex: localIndex,
                                discDiameter: layout.discDiameter,
                                theme: theme,
                                length: length
                            )
                            let path = sector.path(in: rect)

                            // Check every vertex lies within [ring.innerRadius, ring.outerRadius].
                            // Note: cubic control points of an arc can bow slightly outward from the
                            // arc radius by ~0.5% — verify endpoints directly via `move` and `line`
                            // and verify curve endpoints too, plus sample interior radial clearance.
                            path.forEach { element in
                                let endpoint: CGPoint?
                                switch element {
                                case .move(let p), .line(let p), .quadCurve(let p, _), .curve(let p, _, _):
                                    endpoint = p
                                case .closeSubpath:
                                    endpoint = nil
                                }
                                if let pt = endpoint {
                                    let r = hypot(pt.x - center.x, pt.y - center.y)
                                    XCTAssertGreaterThanOrEqual(
                                        r, ring.innerRadius - 0.25,
                                        "\(shape) vertex invaded inner ring at N=\(slotCount) ring=\(ring.ringIndex)"
                                    )
                                    XCTAssertLessThanOrEqual(
                                        r, ring.outerRadius + 0.25,
                                        "\(shape) vertex invaded outer ring at N=\(slotCount) ring=\(ring.ringIndex)"
                                    )
                                }
                            }

                            // Verify points strictly inside inner/outer neighboring rings are NOT contained.
                            // Probe slightly off the blade centerline (±0.02 rad, well inside every
                            // sector's ±15°..±22.5° wedge) so macOS 26 CoreGraphics's horizontal
                            // scanline ray-cast on 3/9 o'clock sectors does not hit the exact
                            // `sample == 0` polyline tip vertex degeneracy.
                            let angle = 2 * .pi / Double(ring.count) * Double(localIndex)
                            let tooInnerR = ring.innerRadius - 1.5
                            let tooOuterR = ring.outerRadius + 1.5
                            for offset in [-0.02, 0.02] {
                                let probeAngle = angle + offset
                                let innerProbe = CGPoint(
                                    x: center.x + sin(probeAngle) * tooInnerR,
                                    y: center.y - cos(probeAngle) * tooInnerR
                                )
                                let outerProbe = CGPoint(
                                    x: center.x + sin(probeAngle) * tooOuterR,
                                    y: center.y - cos(probeAngle) * tooOuterR
                                )
                                XCTAssertFalse(path.contains(innerProbe), "\(shape) spilled past innerRadius")
                                XCTAssertFalse(path.contains(outerProbe), "\(shape) spilled past outerRadius")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 6. Multi-ring lotus leaf dewdrops stay inside ring and clear of icons

    func testMultiRingLeafDewdropsStayInsideRingAndClearOfIconAndHint() {
        for slotCount in [18, 28, 36] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let wheelRadius = layout.discDiameter / 2

            for ring in layout.rings {
                let outerBandHint = ring.outerRadius - 6
                let iconOuterHint = ring.iconRadius + ring.iconSize / 2 + 6
                let hintRadius = min(outerBandHint, max(iconOuterHint, outerBandHint - 2))

                for localIndex in 0..<ring.count {
                    let drops = StudioGeometry.leafDewdrops(
                        sectorIndex: localIndex,
                        sectorCount: ring.count,
                        wheelRadius: wheelRadius,
                        iconRadius: ring.iconRadius,
                        iconSize: ring.iconSize,
                        hintRadius: hintRadius,
                        length: 1.0,
                        innerRadius: ring.innerRadius,
                        outerRadius: ring.outerRadius
                    )
                    for drop in drops {
                        let radial = hypot(drop.center.x, drop.center.y)
                        XCTAssertGreaterThanOrEqual(radial - drop.radius, ring.innerRadius)
                        XCTAssertLessThanOrEqual(radial + drop.radius, ring.outerRadius)

                        let dIcon = hypot(drop.center.x, drop.center.y - (-ring.iconRadius))
                        XCTAssertGreaterThanOrEqual(dIcon, ring.iconSize / 2 + 6 + drop.radius)

                        let dHint = hypot(drop.center.x, drop.center.y - (-hintRadius))
                        XCTAssertGreaterThanOrEqual(dHint, 11 + drop.radius)
                    }
                }
            }
        }
    }

    // MARK: - 7. Theme-aware idle soft-mist glow color resolution

    @MainActor
    func testResolvedHaloGlowColorPrioritizesHoverThenProfileTintThenStudioTheme() {
        let hoverColor = IdentityColor.fromSRGB(r: 0.95, g: 0.30, b: 0.25)
        let profileTint = IdentityColor.fromSRGB(r: 0.16, g: 0.68, b: 0.95)

        var pondTheme = StudioTheme()
        pondTheme.shape = .leaf
        pondTheme.color = "#50964D"

        var classicTheme = StudioTheme()
        classicTheme.shape = .classic
        classicTheme.color = "#50964D"

        // Hovered slot always wins.
        XCTAssertEqual(
            RadialView.resolvedHaloGlowColor(hoveredSlotColor: hoverColor, profileTint: profileTint, theme: pondTheme),
            hoverColor
        )

        // Explicit profile tint wins over theme when idle.
        XCTAssertEqual(
            RadialView.resolvedHaloGlowColor(hoveredSlotColor: nil, profileTint: profileTint, theme: pondTheme),
            profileTint
        )

        // Non-classic Studio themes derive an OKLCH color matching `theme.color`.
        let derived = RadialView.resolvedHaloGlowColor(hoveredSlotColor: nil, profileTint: nil, theme: pondTheme)
        XCTAssertNotNil(derived)
        if let derived {
            XCTAssertGreaterThan(derived.chroma, 0.05, "Pond green should carry visible OKLCH chroma")
            let expected = IdentityColor.fromSRGB(r: 0x50 / 255.0, g: 0x96 / 255.0, b: 0x4D / 255.0)
            XCTAssertEqual(derived.hue, expected.hue, accuracy: 0.5)
        }

        // Classic theme idle without profileTint stays nil (neutral cool-mist).
        XCTAssertNil(
            RadialView.resolvedHaloGlowColor(hoveredSlotColor: nil, profileTint: nil, theme: classicTheme)
        )
    }

    @MainActor
    func testHoveredGlowColorIgnoresEmptySlotsAndPreservesProfileTintAndStudioThemeGlow() {
        let appColor = IdentityColor.fromSRGB(r: 0.95, g: 0.30, b: 0.25)
        let profileTint = IdentityColor.fromSRGB(r: 0.16, g: 0.68, b: 0.95)
        let sampleApp = AppRef(bundleID: "com.example.demo", name: "Demo")

        let emptySlot = HaloSlot(
            id: 0,
            app: nil,
            identityColor: IdentityConflictResolver.neutral,
            runState: .empty,
            isPinned: false
        )
        let populatedSlot = HaloSlot(
            id: 1,
            app: sampleApp,
            identityColor: appColor,
            runState: .running,
            isPinned: true
        )

        var pondTheme = StudioTheme()
        pondTheme.shape = .leaf
        pondTheme.color = "#50964D"

        var classicTheme = StudioTheme()
        classicTheme.shape = .classic

        // Nil and empty slots return nil instead of IdentityConflictResolver.neutral.
        XCTAssertNil(RadialView.hoveredGlowColor(for: nil))
        XCTAssertNil(RadialView.hoveredGlowColor(for: emptySlot))
        XCTAssertEqual(RadialView.hoveredGlowColor(for: populatedSlot), appColor)

        // Hovering an empty slot preserves profileTint and Studio theme glow.
        let emptyHoverColor = RadialView.hoveredGlowColor(for: emptySlot)
        XCTAssertEqual(
            RadialView.resolvedHaloGlowColor(
                hoveredSlotColor: emptyHoverColor,
                profileTint: profileTint,
                theme: pondTheme
            ),
            profileTint
        )
        XCTAssertEqual(
            RadialView.resolvedHaloGlowColor(
                hoveredSlotColor: emptyHoverColor,
                profileTint: nil,
                theme: pondTheme
            ),
            IdentityColor.fromStudioHex(pondTheme.color)
        )
        XCTAssertNil(
            RadialView.resolvedHaloGlowColor(
                hoveredSlotColor: emptyHoverColor,
                profileTint: nil,
                theme: classicTheme
            )
        )

        // Hovering a populated slot overrides both profileTint and Studio theme glow.
        XCTAssertEqual(
            RadialView.resolvedHaloGlowColor(
                hoveredSlotColor: RadialView.hoveredGlowColor(for: populatedSlot),
                profileTint: profileTint,
                theme: pondTheme
            ),
            appColor
        )
    }

    // MARK: - 7b. Soft-edge sector mask parity across single- and multi-ring themes

    @MainActor
    func testUsesSoftEdgeSectorMaskMatchesThemeShapes() {
        XCTAssertTrue(RadialView.usesSoftEdgeSectorMask(for: .classic))
        XCTAssertTrue(RadialView.usesSoftEdgeSectorMask(for: .glass))
        XCTAssertFalse(RadialView.usesSoftEdgeSectorMask(for: .leaf))
        XCTAssertFalse(RadialView.usesSoftEdgeSectorMask(for: .petal))
        XCTAssertFalse(RadialView.usesSoftEdgeSectorMask(for: .bubble))
    }

    @MainActor
    func testShouldPaintStudioSectorFillExhaustiveMatrix() {
        for shape in StudioTheme.Shape.allCases {
            for isHiddenIdentity in [false, true] {
                for hasCustomPetalColor in [false, true] {
                    for hasTexture in [false, true] {
                        let actual = RadialView.shouldPaintStudioSectorFill(
                            shape: shape,
                            isHiddenIdentity: isHiddenIdentity,
                            hasCustomPetalColor: hasCustomPetalColor,
                            hasTexture: hasTexture
                        )
                        let expected: Bool
                        if shape.isBotanical {
                            expected = false
                        } else if isHiddenIdentity {
                            expected = (shape == .bubble)
                        } else {
                            expected = (shape != .classic) || hasCustomPetalColor || hasTexture
                        }
                        XCTAssertEqual(
                            actual,
                            expected,
                            "shape=\(shape) hidden=\(isHiddenIdentity) customColor=\(hasCustomPetalColor) texture=\(hasTexture)"
                        )
                    }
                }
            }
        }

        // Verify per-app overrides are completely redacted on hidden `.bubble` slots.
        var bubbleTheme = StudioTheme()
        bubbleTheme.shape = .bubble
        bubbleTheme.color = "#78A7E4"
        var customPetal = StudioTheme.Petal()
        customPetal.color = "#F6B45B"
        customPetal.length = 0.86
        customPetal.mount = .tile
        customPetal.iconScale = 1.15
        let app = AppRef(bundleID: "com.halo.bubble.secret", name: "Secret")
        bubbleTheme.petals[app.bundleID] = customPetal
        let slot = HaloSlot(
            id: 0,
            app: app,
            identityColor: IdentityColor.fromSRGB(r: 0.9, g: 0.2, b: 0.2),
            runState: .running
        )
        XCTAssertNil(
            RadialView.effectivePetalStyle(for: slot, in: bubbleTheme, hideIdentity: true),
            "Hidden identity `.bubble` slots must redact per-app color/length/mount overrides"
        )
        XCTAssertEqual(
            RadialView.effectivePetalStyle(for: slot, in: bubbleTheme, hideIdentity: false),
            customPetal
        )
    }

    @MainActor
    func testStudioSectorFillOpacityExhaustiveMatrix() {
        for shape in StudioTheme.Shape.allCases {
            for isHiddenIdentity in [false, true] {
                for reduceTransparency in [false, true] {
                    let actual = RadialView.studioSectorFillOpacity(
                        shape: shape,
                        isHiddenIdentity: isHiddenIdentity,
                        reduceTransparency: reduceTransparency
                    )
                    let expected: Double
                    if shape == .glass {
                        expected = 0.45
                    } else if isHiddenIdentity && shape == .bubble && !reduceTransparency {
                        expected = 0.45
                    } else {
                        expected = 1.0
                    }
                    XCTAssertEqual(
                        actual,
                        expected,
                        accuracy: 1e-9,
                        "shape=\(shape) hidden=\(isHiddenIdentity) reduceTransparency=\(reduceTransparency)"
                    )
                }
            }
        }
    }

    @MainActor
    func testPracticePulseSectorMatchesSectorViewAcrossAllShapesSingleAndMultiRing() {
        for slotCount in [8, 18, 28] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let slots = makeMockSlots(count: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let discRadius = layout.discDiameter / 2
            let targetSlots = layout.rings.flatMap { [$0.startIndex, $0.startIndex + $0.count / 2] }

            for shape in StudioTheme.Shape.allCases {
                var theme = StudioTheme()
                theme.shape = shape
                theme.curve = 0.68
                theme.shoulder = 0.62

                // Configure a custom per-app petal length on one slot per layout.
                let customSlot = targetSlots[1]
                let customBundleID = slots[customSlot].app!.bundleID
                var customPetal = StudioTheme.Petal()
                customPetal.length = 0.86
                theme.petals[customBundleID] = customPetal

                for slotIndex in targetSlots {
                    let pulseSector = RadialView.practicePulseSector(
                        for: slotIndex,
                        layout: layout,
                        theme: theme,
                        slots: slots
                    )
                    let ring = layout.ring(forSlot: slotIndex)!
                    let expectedLength = slotIndex == customSlot ? 0.86 : 1.0
                    let expectedSector: StudioSector
                    if layout.isMultiRing {
                        expectedSector = StudioSector(
                            slot: slotIndex,
                            ring: ring,
                            layout: layout,
                            theme: theme,
                            length: expectedLength
                        )
                    } else {
                        expectedSector = StudioSector(
                            index: slotIndex,
                            count: slotCount,
                            theme: theme,
                            length: expectedLength,
                            iconRadius: Double(ring.iconRadius / discRadius)
                        )
                    }

                    XCTAssertEqual(pulseSector.index, expectedSector.index)
                    XCTAssertEqual(pulseSector.count, expectedSector.count)
                    XCTAssertEqual(pulseSector.shape, shape)
                    XCTAssertEqual(pulseSector.curve, theme.curve, accuracy: 1e-6)
                    XCTAssertEqual(pulseSector.shoulder, theme.shoulder, accuracy: 1e-6)
                    XCTAssertEqual(pulseSector.length, expectedLength, accuracy: 1e-6)
                    XCTAssertEqual(pulseSector.iconRadius, expectedSector.iconRadius, accuracy: 1e-6)
                    XCTAssertEqual(pulseSector.innerRadiusFraction, expectedSector.innerRadiusFraction, accuracy: 1e-6)
                    XCTAssertEqual(pulseSector.outerRadiusFraction, expectedSector.outerRadiusFraction, accuracy: 1e-6)
                    XCTAssertEqual(pulseSector.gapDegrees, expectedSector.gapDegrees)
                    XCTAssertEqual(pulseSector.isAnnular, layout.isMultiRing)

                    let pulseBox = pulseSector.path(in: rect).boundingRect
                    let expectedBox = expectedSector.path(in: rect).boundingRect
                    XCTAssertEqual(pulseBox.minX, expectedBox.minX, accuracy: 0.01)
                    XCTAssertEqual(pulseBox.minY, expectedBox.minY, accuracy: 0.01)
                    XCTAssertEqual(pulseBox.width, expectedBox.width, accuracy: 0.01)
                    XCTAssertEqual(pulseBox.height, expectedBox.height, accuracy: 0.01)
                }
            }
        }
    }

    @MainActor
    func testSingleRingBotanicalAndBubbleRadialViewHostsCleanly() throws {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }

        let prefs = AppPreferences.shared
        let prevDiameter = prefs.haloDiameter
        let prevIconSize = prefs.iconSize
        let prevIconRadius = prefs.iconRadius
        let prevScale = prefs.panelScale
        let prevSlotCount = prefs.slotCount
        let prevHighContrast = prefs.highContrastWheel
        let prevNumberHints = prefs.numberKeyCommit
        let prevAlwaysLabels = prefs.alwaysShowSlotLabels
        defer {
            prefs.haloDiameter = prevDiameter
            prefs.iconSize = prevIconSize
            prefs.iconRadius = prevIconRadius
            prefs.panelScale = prevScale
            prefs.slotCount = prevSlotCount
            prefs.highContrastWheel = prevHighContrast
            prefs.numberKeyCommit = prevNumberHints
            prefs.alwaysShowSlotLabels = prevAlwaysLabels
        }

        prefs.haloDiameter = AppPreferences.defaultHaloDiameter
        prefs.iconSize = AppPreferences.defaultIconSize
        prefs.iconRadius = prefs.defaultIconRadius
        prefs.panelScale = 1.0
        prefs.highContrastWheel = false
        prefs.numberKeyCommit = true
        prefs.alwaysShowSlotLabels = false

        let cases: [(StudioTheme.Shape, String)] = [
            (.leaf, "#50964D"),
            (.petal, "#F392B4"),
            (.bubble, "#78A7E4"),
        ]
        for (shape, hex) in cases {
            var theme = StudioTheme()
            theme.shape = shape
            theme.color = hex
            let spec = ThemeTileSpec(
                title: "Single-ring \(shape)",
                subtitle: "8 apps · 1 ring",
                slotCount: 8,
                theme: theme,
                hoverSlot: 0
            )
            let img = try renderThemeTile(spec, renderScale: 1.0)
            XCTAssertGreaterThan(img.width, 100, "\(shape) single-ring render width")
            XCTAssertGreaterThan(img.height, 100, "\(shape) single-ring render height")
            XCTAssertGreaterThan(pixelVariance(of: img), 8.0, "\(shape) single-ring render appears blank")
        }
    }

    // MARK: - 8. Live multi-ring theme visual verification sheet

    private static let sheetEnvKey = "HALO_MULTI_RING_THEME_SHEET"

    private struct ThemeTileSpec {
        let title: String
        let subtitle: String
        let slotCount: Int
        let theme: StudioTheme
        let hoverSlot: Int?
    }

    @MainActor
    func testMultiRingThemeVisualSheet() throws {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }

        let prefs = AppPreferences.shared
        let prevDiameter = prefs.haloDiameter
        let prevIconSize = prefs.iconSize
        let prevIconRadius = prefs.iconRadius
        let prevScale = prefs.panelScale
        let prevSlotCount = prefs.slotCount
        let prevHighContrast = prefs.highContrastWheel
        let prevNumberHints = prefs.numberKeyCommit
        let prevAlwaysLabels = prefs.alwaysShowSlotLabels
        defer {
            prefs.haloDiameter = prevDiameter
            prefs.iconSize = prevIconSize
            prefs.iconRadius = prevIconRadius
            prefs.panelScale = prevScale
            prefs.slotCount = prevSlotCount
            prefs.highContrastWheel = prevHighContrast
            prefs.numberKeyCommit = prevNumberHints
            prefs.alwaysShowSlotLabels = prevAlwaysLabels
        }

        prefs.haloDiameter = AppPreferences.defaultHaloDiameter
        prefs.iconSize = AppPreferences.defaultIconSize
        prefs.iconRadius = prefs.defaultIconRadius
        prefs.panelScale = 1.0
        prefs.highContrastWheel = false
        prefs.numberKeyCommit = true
        prefs.alwaysShowSlotLabels = false

        let envPath = ProcessInfo.processInfo.environment[Self.sheetEnvKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let pondTheme: StudioTheme = {
            var t = StudioTheme()
            t.shape = .leaf
            t.color = "#50964D"
            return t
        }()

        // Fast in-memory smoke render when env var is unset (writes 0 files).
        guard let outputPath = envPath, !outputPath.isEmpty else {
            let smokeTile = ThemeTileSpec(
                title: "Pond (.leaf)",
                subtitle: "18 apps · 2 rings",
                slotCount: 18,
                theme: pondTheme,
                hoverSlot: nil
            )
            let img = try renderThemeTile(smokeTile, renderScale: 1.0)
            XCTAssertGreaterThan(img.width, 100)
            XCTAssertGreaterThan(img.height, 100)
            XCTAssertGreaterThan(pixelVariance(of: img), 8.0, "Smoke render appears blank")
            return
        }

        // Full 6-tile contact sheet covering all 5 Studio themes on an 18-app 2-ring wheel,
        // plus a 6th tile showcasing per-petal mounts, custom petal colors & hover glow.
        var classicTheme = StudioTheme()
        classicTheme.shape = .classic

        var springTheme = StudioTheme()
        springTheme.shape = .petal
        springTheme.color = "#F392B4"

        var bubbleTheme = StudioTheme()
        bubbleTheme.shape = .bubble
        bubbleTheme.color = "#78A7E4"

        var glassTheme = StudioTheme()
        glassTheme.shape = .glass
        glassTheme.color = "#78A7E4"

        var customTheme = StudioTheme()
        customTheme.shape = .petal
        customTheme.color = "#A78BFA"
        var goldPetal = StudioTheme.Petal()
        goldPetal.color = "#F6B45B"
        goldPetal.mount = .tile
        goldPetal.length = 0.96
        customTheme.petals["com.halo.multiring.mock.0"] = goldPetal
        var mintPetal = StudioTheme.Petal()
        mintPetal.color = "#4DD4AC"
        mintPetal.mount = .drop
        mintPetal.length = 0.92
        customTheme.petals["com.halo.multiring.mock.9"] = mintPetal

        let specs: [ThemeTileSpec] = [
            ThemeTileSpec(title: "1. Classic (.classic)", subtitle: "18 apps · 2 rings · Liquid Glass", slotCount: 18, theme: classicTheme, hoverSlot: nil),
            ThemeTileSpec(title: "2. Pond (.leaf)", subtitle: "18 apps · 2 rings · #50964D", slotCount: 18, theme: pondTheme, hoverSlot: nil),
            ThemeTileSpec(title: "3. Spring (.petal)", subtitle: "18 apps · 2 rings · #F392B4", slotCount: 18, theme: springTheme, hoverSlot: nil),
            ThemeTileSpec(title: "4. Starry Sky (.bubble)", subtitle: "18 apps · 2 rings · #78A7E4", slotCount: 18, theme: bubbleTheme, hoverSlot: nil),
            ThemeTileSpec(title: "5. Starry Sky (.glass)", subtitle: "18 apps · 2 rings · #78A7E4", slotCount: 18, theme: glassTheme, hoverSlot: nil),
            ThemeTileSpec(title: "6. Custom Petals + Hover", subtitle: "28 apps · 3 rings · Tile/Drop Mounts", slotCount: 28, theme: customTheme, hoverSlot: 10),
        ]

        var tiles: [(ThemeTileSpec, CGImage)] = []
        for spec in specs {
            let img = try renderThemeTile(spec, renderScale: 2.0)
            XCTAssertGreaterThan(pixelVariance(of: img), 8.0, "Tile '\(spec.title)' rendered blank")
            tiles.append((spec, img))
        }

        let sheet = try composeContactSheet(tiles: tiles, columns: 3)
        let outURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try writePNG(sheet, to: outURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
    }

    // MARK: - Visual rendering helpers

    @MainActor
    private func makeMockSlots(count: Int) -> [HaloSlot] {
        let names = [
            "Safari", "Mail", "Notes", "Finder", "Code", "Term", "Music", "Slack",
            "Figma", "Linear", "Arc", "Photos", "Books", "Maps", "Clock", "Docs",
            "Studio", "Craft", "Obsidian", "Notion", "Zoom", "Meet", "Calendar", "Git",
            "Docker", "Xcode", "Ghostty", "Preview", "Weather", "News", "Podcast", "TV",
            "Pages", "Keynote", "Numbers", "Sketch",
        ]
        return (0..<count).map { idx in
            let hue = Double((idx * 37) % 360)
            let color = IdentityColor(lightness: 0.72, chroma: 0.16, hue: hue)
            let name = names[idx % names.count]
            return HaloSlot(
                id: idx,
                app: AppRef(bundleID: "com.halo.multiring.mock.\(idx)", name: name),
                identityColor: color,
                runState: idx.isMultiple(of: 3) ? .launchable : .running
            )
        }
    }

    @MainActor
    private func renderThemeTile(_ spec: ThemeTileSpec, renderScale: CGFloat) throws -> CGImage {
        let state = HaloState()
        state.slotCount = spec.slotCount
        state.slots = makeMockSlots(count: spec.slotCount)
        state.artwork = StudioArtwork(theme: spec.theme)
        state.summonProgress = 1.0
        state.dismissProgress = 0.0
        state.edgeAnchor = .none
        if let hover = spec.hoverSlot {
            state.phase = .hovering(hover)
        } else {
            state.phase = .idle
        }

        let layout = RadialGeometry.liveRingLayout(slotCount: spec.slotCount)
        let canvasSide = layout.totalDiameter
        let appearance = NSAppearance(named: .darkAqua)
        let previousAppAppearance = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previousAppAppearance }

        let rootView = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.09, blue: 0.14),
                    Color(red: 0.11, green: 0.12, blue: 0.19),
                    Color(red: 0.06, green: 0.08, blue: 0.13),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialView(state: state)
        }
        .frame(width: canvasSide, height: canvasSide)
        .environment(\.colorScheme, .dark)

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(x: 0, y: 0, width: canvasSide, height: canvasSide)
        hostingView.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(x: -16000, y: -16000, width: canvasSide, height: canvasSide),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.contentView = hostingView

        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        window.orderBack(nil)
        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()

        let pixelSide = Int((canvasSide * renderScale).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSide,
            pixelsHigh: pixelSide,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw XCTSkip("Failed to allocate NSBitmapImageRep")
        }
        rep.size = NSSize(width: canvasSide, height: canvasSide)
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)

        guard let cgImage = rep.cgImage else {
            throw XCTSkip("Failed to materialize CGImage from bitmap rep")
        }
        return cgImage
    }

    private func composeContactSheet(
        tiles: [(ThemeTileSpec, CGImage)],
        columns: Int
    ) throws -> CGImage {
        let rows = (tiles.count + columns - 1) / columns
        let tilePx = 560
        let headerPx = 52
        let sheetHeaderPx = 68
        let gutter = 20
        let cellHeight = tilePx + headerPx
        let width = gutter + columns * (tilePx + gutter)
        let height = sheetHeaderPx + gutter + rows * (cellHeight + gutter)

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw XCTSkip("Failed to allocate contact-sheet CGContext")
        }

        // Background
        ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Sheet title
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.94),
        ]
        ("Halo Multi-Ring Studio Themes — Concentric Wheel Verification" as NSString)
            .draw(at: NSPoint(x: gutter, y: height - 46), withAttributes: titleAttrs)

        let tileTitleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92),
        ]
        let tileSubAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.62),
        ]

        for (idx, item) in tiles.enumerated() {
            let col = idx % columns
            let row = idx / columns
            let x = gutter + col * (tilePx + gutter)
            let topY = height - sheetHeaderPx - gutter - row * (cellHeight + gutter)
            let tileBottomY = topY - cellHeight

            // Card container
            ctx.setFillColor(CGColor(red: 0.09, green: 0.10, blue: 0.14, alpha: 1.0))
            ctx.fill(CGRect(x: x, y: tileBottomY, width: tilePx, height: cellHeight))

            // Draw tile image
            ctx.draw(item.1, in: CGRect(x: x, y: tileBottomY, width: tilePx, height: tilePx))

            // Tile header text
            (item.0.title as NSString).draw(
                at: NSPoint(x: x + 12, y: tileBottomY + tilePx + 24),
                withAttributes: tileTitleAttrs
            )
            (item.0.subtitle as NSString).draw(
                at: NSPoint(x: x + 12, y: tileBottomY + tilePx + 6),
                withAttributes: tileSubAttrs
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let result = ctx.makeImage() else {
            throw XCTSkip("Failed to create composed contact sheet CGImage")
        }
        return result
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw XCTSkip("Failed to create PNG destination")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw XCTSkip("Failed to finalize PNG write")
        }
    }

    private func pixelVariance(of image: CGImage) -> Double {
        let w = 64
        let h = 64
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        var sumSq = 0.0
        let count = Double(w * h)
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let luma = 0.299 * Double(buffer[i]) + 0.587 * Double(buffer[i + 1]) + 0.114 * Double(buffer[i + 2])
            sum += luma
            sumSq += luma * luma
        }
        let mean = sum / count
        return sqrt(max(0, sumSq / count - mean * mean))
    }

    // MARK: - 9. Normalized petal lookup across RadialView helpers and StudioBotanicalWheel

    @MainActor
    func testEffectivePetalStyleAndPracticePulseSectorNormalizePaddedBundleIDs() {
        let canonicalID = "com.halo.petal.sample"
        let paddedID = "  com.halo.petal.sample\n\t"
        let blankID = "   \n"
        let oversizedID = String(repeating: "a", count: 256)

        var customPetal = StudioTheme.Petal()
        customPetal.color = "#F6B45B"
        customPetal.length = 0.86
        customPetal.iconScale = 0.90
        customPetal.mount = .tile

        var theme = StudioTheme()
        theme.shape = .petal
        theme.color = "#50964D"
        theme.setPetal(customPetal, for: canonicalID)

        let accent = IdentityColor.fromSRGB(r: 0.4, g: 0.7, b: 0.9)
        let canonicalSlot = HaloSlot(
            id: 0,
            app: AppRef(bundleID: canonicalID, name: "Sample"),
            identityColor: accent,
            runState: .running
        )
        let paddedSlot = HaloSlot(
            id: 0,
            app: AppRef(bundleID: paddedID, name: "Sample"),
            identityColor: accent,
            runState: .running
        )
        let blankSlot = HaloSlot(
            id: 0,
            app: AppRef(bundleID: blankID, name: "Blank"),
            identityColor: accent,
            runState: .running
        )
        let oversizedSlot = HaloSlot(
            id: 0,
            app: AppRef(bundleID: oversizedID, name: "Oversized"),
            identityColor: accent,
            runState: .running
        )

        // effectivePetalStyle resolves identically for canonical and whitespace-padded bundleIDs.
        let canonicalStyle = RadialView.effectivePetalStyle(for: canonicalSlot, in: theme, hideIdentity: false)
        let paddedStyle = RadialView.effectivePetalStyle(for: paddedSlot, in: theme, hideIdentity: false)
        XCTAssertEqual(canonicalStyle, customPetal)
        XCTAssertEqual(paddedStyle, canonicalStyle)

        // hideIdentity: true still redacts both canonical and padded bundleIDs to nil.
        XCTAssertNil(RadialView.effectivePetalStyle(for: canonicalSlot, in: theme, hideIdentity: true))
        XCTAssertNil(RadialView.effectivePetalStyle(for: paddedSlot, in: theme, hideIdentity: true))

        // Invalid bundleIDs resolve to nil.
        XCTAssertNil(RadialView.effectivePetalStyle(for: blankSlot, in: theme, hideIdentity: false))
        XCTAssertNil(RadialView.effectivePetalStyle(for: oversizedSlot, in: theme, hideIdentity: false))

        // practicePulseSector matches length and geometry across single-ring and multi-ring layouts.
        for slotCount in [8, 18] {
            let layout = Self.makeLayout(slotCount: slotCount)
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)

            var canonicalSlots = makeMockSlots(count: slotCount)
            canonicalSlots[0] = canonicalSlot
            var paddedSlots = makeMockSlots(count: slotCount)
            paddedSlots[0] = paddedSlot
            var blankSlots = makeMockSlots(count: slotCount)
            blankSlots[0] = blankSlot
            var oversizedSlots = makeMockSlots(count: slotCount)
            oversizedSlots[0] = oversizedSlot

            let canonicalSector = RadialView.practicePulseSector(
                for: 0,
                layout: layout,
                theme: theme,
                slots: canonicalSlots
            )
            let paddedSector = RadialView.practicePulseSector(
                for: 0,
                layout: layout,
                theme: theme,
                slots: paddedSlots
            )
            let blankSector = RadialView.practicePulseSector(
                for: 0,
                layout: layout,
                theme: theme,
                slots: blankSlots
            )
            let oversizedSector = RadialView.practicePulseSector(
                for: 0,
                layout: layout,
                theme: theme,
                slots: oversizedSlots
            )

            XCTAssertEqual(canonicalSector.length, 0.86, accuracy: 1e-9)
            XCTAssertEqual(paddedSector.length, canonicalSector.length, accuracy: 1e-9)
            XCTAssertEqual(
                paddedSector.path(in: rect).boundingRect,
                canonicalSector.path(in: rect).boundingRect
            )
            XCTAssertEqual(blankSector.length, 1.0, accuracy: 1e-9)
            XCTAssertEqual(oversizedSector.length, 1.0, accuracy: 1e-9)
        }
    }

    @MainActor
    func testStudioBotanicalWheelImageRendererMatchesCanonicalAndPaddedBundleIDs() throws {
        let canonicalID = "com.halo.wheel.sample"
        let paddedID = "  com.halo.wheel.sample\n\t"
        let unmatchedID = "com.halo.wheel.other"

        let layout = Self.makeLayout(slotCount: 8)
        let accent = IdentityColor.fromSRGB(r: 0.4, g: 0.7, b: 0.9)

        var canonicalSlots = makeMockSlots(count: 8)
        canonicalSlots[0] = HaloSlot(
            id: 0,
            app: AppRef(bundleID: canonicalID, name: "Sample"),
            identityColor: accent,
            runState: .running
        )
        var paddedSlots = canonicalSlots
        paddedSlots[0] = HaloSlot(
            id: 0,
            app: AppRef(bundleID: paddedID, name: "Sample"),
            identityColor: accent,
            runState: .running
        )
        var unmatchedSlots = canonicalSlots
        unmatchedSlots[0] = HaloSlot(
            id: 0,
            app: AppRef(bundleID: unmatchedID, name: "Other"),
            identityColor: accent,
            runState: .running
        )

        var customPetal = StudioTheme.Petal()
        customPetal.color = "#EFC154"
        customPetal.length = 0.86
        customPetal.iconScale = 0.80

        for shape in [StudioTheme.Shape.petal, .leaf] {
            var theme = StudioTheme()
            theme.shape = shape
            theme.color = "#50964D"
            theme.setPetal(customPetal, for: canonicalID)
            let artwork = StudioArtwork(theme: theme)

            let canonicalImage = try XCTUnwrap(
                renderBotanicalWheelImage(artwork: artwork, layout: layout, slots: canonicalSlots),
                "Canonical StudioBotanicalWheel render returned nil for \(shape)"
            )
            let paddedImage = try XCTUnwrap(
                renderBotanicalWheelImage(artwork: artwork, layout: layout, slots: paddedSlots),
                "Padded StudioBotanicalWheel render returned nil for \(shape)"
            )
            let unmatchedImage = try XCTUnwrap(
                renderBotanicalWheelImage(artwork: artwork, layout: layout, slots: unmatchedSlots),
                "Unmatched StudioBotanicalWheel render returned nil for \(shape)"
            )

            XCTAssertEqual(canonicalImage.width, paddedImage.width)
            XCTAssertEqual(canonicalImage.height, paddedImage.height)
            XCTAssertGreaterThan(canonicalImage.width, 0)
            XCTAssertGreaterThan(canonicalImage.height, 0)

            let canonicalBytes = try XCTUnwrap(rgbaBytes(of: canonicalImage))
            let paddedBytes = try XCTUnwrap(rgbaBytes(of: paddedImage))
            let unmatchedBytes = try XCTUnwrap(rgbaBytes(of: unmatchedImage))

            XCTAssertEqual(
                paddedBytes,
                canonicalBytes,
                "StudioBotanicalWheel pixel output differed for padded vs canonical bundleID (\(shape))"
            )
            XCTAssertNotEqual(
                canonicalBytes,
                unmatchedBytes,
                "Expected custom petal to produce visibly distinct pixels for \(shape)"
            )
        }
    }

    @MainActor
    private func renderBotanicalWheelImage(
        artwork: StudioArtwork,
        layout: RadialRingLayout,
        slots: [HaloSlot]
    ) -> CGImage? {
        let view = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: slots)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        return renderer.cgImage
    }

    private func rgbaBytes(of image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
