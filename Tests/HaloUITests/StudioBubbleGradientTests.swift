import CoreGraphics
import SwiftUI
import XCTest
@testable import HaloCore
@testable import HaloUI

final class StudioBubbleGradientTests: XCTestCase {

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

    private static func makeMultiRingSector(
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

    private struct RGBABuffer {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        /// Returns premultiplied sRGB pixel components in `[0, 1]` at SwiftUI point `(x, y)`.
        func premultipliedPixel(at point: CGPoint) -> (r: Double, g: Double, b: Double, a: Double) {
            let x = min(max(0, Int(point.x.rounded())), width - 1)
            let y = min(max(0, Int(point.y.rounded())), height - 1)
            let offset = (y * width + x) * 4
            return (
                Double(bytes[offset]) / 255.0,
                Double(bytes[offset + 1]) / 255.0,
                Double(bytes[offset + 2]) / 255.0,
                Double(bytes[offset + 3]) / 255.0
            )
        }

        /// Relative luminance after compositing the premultiplied pixel over a neutral dark backdrop.
        func compositedLuminance(at point: CGPoint, backdrop: Double = 0.10) -> Double {
            let p = premultipliedPixel(at: point)
            let r = min(1.0, p.r + (1.0 - p.a) * backdrop)
            let g = min(1.0, p.g + (1.0 - p.a) * backdrop)
            let b = min(1.0, p.b + (1.0 - p.a) * backdrop)
            return IdentityColor.relativeLuminance(srgbR: r, srgbG: g, srgbB: b)
        }
    }

    @MainActor
    private func renderRGBA<V: View>(_ view: V, size: CGSize) throws -> RGBABuffer {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1.0
        renderer.proposedSize = ProposedViewSize(size)
        let cgImage = try XCTUnwrap(renderer.cgImage, "ImageRenderer failed to produce CGImage")

        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            XCTFail("Failed to allocate sRGB CGContext")
            return RGBABuffer(width: width, height: height, bytes: bytes)
        }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return RGBABuffer(width: width, height: height, bytes: bytes)
    }

    // MARK: - 1. Single-ring bubbleBaseGradientGeometry

    func test_bubbleBaseGradientGeometry_singleRingMatchesBubbleCenterAndRadius() throws {
        var theme = StudioTheme()
        theme.shape = .bubble

        let rects = [
            CGRect(x: 0, y: 0, width: 380, height: 380),
            CGRect(x: 24, y: 36, width: 380, height: 380),
        ]

        for rect in rects {
            let wheelCenter = CGPoint(x: rect.midX, y: rect.midY)
            for index in 0..<8 {
                let sector = StudioSector(index: index, count: 8, theme: theme)
                let bubble = sector.bubbleGeometry(in: rect)
                let grad = try XCTUnwrap(
                    StudioSectorFill.bubbleBaseGradientGeometry(for: sector, in: rect),
                    "Expected valid gradient geometry for single-ring slot \(index)"
                )

                XCTAssertEqual(grad.center.x, bubble.center.x, accuracy: 1e-6)
                XCTAssertEqual(grad.center.y, bubble.center.y, accuracy: 1e-6)
                XCTAssertEqual(grad.startRadius, 0, accuracy: 1e-6)
                XCTAssertEqual(grad.endRadius, bubble.radius, accuracy: 1e-6)
                XCTAssertGreaterThan(grad.endRadius, 0)

                let offsetFromWheelCenter = hypot(
                    grad.center.x - wheelCenter.x,
                    grad.center.y - wheelCenter.y
                )
                XCTAssertGreaterThan(
                    offsetFromWheelCenter,
                    10,
                    "Bubble gradient center must be distinct from wheel center for slot \(index)"
                )
            }
        }
    }

    // MARK: - 2. Multi-ring (inner + outer rings) bubbleBaseGradientGeometry

    func test_bubbleBaseGradientGeometry_multiRingInnerAndOuterRingsMatchEachBubble() throws {
        var theme = StudioTheme()
        theme.shape = .bubble

        for slotCount in [18, 28] {
            let layout = Self.makeLayout(slotCount: slotCount)
            XCTAssertGreaterThanOrEqual(layout.rings.count, 2, "Expected multi-ring layout for N=\(slotCount)")
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            let wheelCenter = CGPoint(x: rect.midX, y: rect.midY)

            for ring in layout.rings {
                for localIndex in 0..<ring.count {
                    let sector = Self.makeMultiRingSector(
                        ring: ring,
                        localIndex: localIndex,
                        discDiameter: layout.discDiameter,
                        theme: theme
                    )
                    let bubble = sector.bubbleGeometry(in: rect)
                    let grad = try XCTUnwrap(
                        StudioSectorFill.bubbleBaseGradientGeometry(for: sector, in: rect),
                        "Expected gradient geometry for N=\(slotCount) ring=\(ring.ringIndex) slot=\(localIndex)"
                    )

                    XCTAssertEqual(grad.center.x, bubble.center.x, accuracy: 1e-6)
                    XCTAssertEqual(grad.center.y, bubble.center.y, accuracy: 1e-6)
                    XCTAssertEqual(grad.startRadius, 0, accuracy: 1e-6)
                    XCTAssertEqual(grad.endRadius, bubble.radius, accuracy: 1e-6)
                    XCTAssertGreaterThan(grad.endRadius, 4)

                    let offsetFromWheelCenter = hypot(
                        grad.center.x - wheelCenter.x,
                        grad.center.y - wheelCenter.y
                    )
                    XCTAssertGreaterThan(
                        offsetFromWheelCenter,
                        10,
                        "Multi-ring bubble gradient center must not collapse to wheel center (N=\(slotCount) ring=\(ring.ringIndex))"
                    )
                }
            }
        }
    }

    // MARK: - 3. Non-.bubble shapes and invalid rects return nil

    func test_bubbleBaseGradientGeometry_nonBubbleShapesAndInvalidRectsReturnNil() {
        let validRect = CGRect(x: 0, y: 0, width: 380, height: 380)

        for shape in [StudioTheme.Shape.classic, .glass, .leaf, .petal] {
            var theme = StudioTheme()
            theme.shape = shape
            let sector = StudioSector(index: 0, count: 8, theme: theme)
            XCTAssertNil(
                StudioSectorFill.bubbleBaseGradientGeometry(for: sector, in: validRect),
                "Non-.bubble shape \(shape) must return nil"
            )
        }

        var bubbleTheme = StudioTheme()
        bubbleTheme.shape = .bubble
        let bubbleSector = StudioSector(index: 0, count: 8, theme: bubbleTheme)

        let invalidRects: [CGRect] = [
            .zero,
            CGRect(x: 0, y: 0, width: CGFloat(0), height: CGFloat(240)),
            CGRect(x: 0, y: 0, width: CGFloat(240), height: CGFloat(0)),
            CGRect(x: 0, y: 0, width: CGFloat(-120), height: CGFloat(240)),
            CGRect(x: 0, y: 0, width: CGFloat(240), height: CGFloat(-120)),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: CGFloat(240)),
            CGRect(x: 0, y: 0, width: CGFloat(240), height: CGFloat.nan),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: CGFloat(240)),
            CGRect(x: 0, y: 0, width: CGFloat(240), height: -CGFloat.infinity),
            CGRect(x: CGFloat.nan, y: 0, width: CGFloat(240), height: CGFloat(240)),
            CGRect(x: 0, y: CGFloat.infinity, width: CGFloat(240), height: CGFloat(240)),
            .null,
            .infinite,
        ]
        for rect in invalidRects {
            XCTAssertNil(
                StudioSectorFill.bubbleBaseGradientGeometry(for: bubbleSector, in: rect),
                "Invalid rect \(rect) must return nil"
            )
        }

        // Zero-length bubble has radius 0 and must return nil.
        let collapsedBubble = StudioSector(index: 0, count: 8, theme: bubbleTheme, length: 0)
        XCTAssertNil(StudioSectorFill.bubbleBaseGradientGeometry(for: collapsedBubble, in: validRect))
    }

    // MARK: - 4. ImageRenderer pixel verification (standard & RT, single-ring & multi-ring)

    @MainActor
    func test_bubbleBaseFill_imageRenderer_singleAndMultiRingCenterBrighterThanRimAndRTOpaque() throws {
        let fillColor = Color(.sRGB, red: 0.14, green: 0.36, blue: 0.72, opacity: 1.0)

        struct CaseSpec {
            let label: String
            let sector: StudioSector
            let discDiameter: CGFloat
            let innerRadius: CGFloat
            let outerRadius: CGFloat?
        }

        var bubbleTheme = StudioTheme()
        bubbleTheme.shape = .bubble

        let singleRingDiameter: CGFloat = 380
        let multiLayout = Self.makeLayout(slotCount: 18)
        let innerRing = multiLayout.rings[0]
        let outerRing = multiLayout.rings[1]

        let cases: [CaseSpec] = [
            CaseSpec(
                label: "single-ring slot 0",
                sector: StudioSector(index: 0, count: 8, theme: bubbleTheme),
                discDiameter: singleRingDiameter,
                innerRadius: 0,
                outerRadius: nil
            ),
            CaseSpec(
                label: "single-ring slot 3",
                sector: StudioSector(index: 3, count: 8, theme: bubbleTheme),
                discDiameter: singleRingDiameter,
                innerRadius: 0,
                outerRadius: nil
            ),
            CaseSpec(
                label: "multi-ring inner ring slot 0",
                sector: Self.makeMultiRingSector(
                    ring: innerRing,
                    localIndex: 0,
                    discDiameter: multiLayout.discDiameter,
                    theme: bubbleTheme
                ),
                discDiameter: multiLayout.discDiameter,
                innerRadius: innerRing.innerRadius,
                outerRadius: innerRing.outerRadius
            ),
            CaseSpec(
                label: "multi-ring outer ring slot 4",
                sector: Self.makeMultiRingSector(
                    ring: outerRing,
                    localIndex: 4,
                    discDiameter: multiLayout.discDiameter,
                    theme: bubbleTheme
                ),
                discDiameter: multiLayout.discDiameter,
                innerRadius: outerRing.innerRadius,
                outerRadius: outerRing.outerRadius
            ),
        ]

        for spec in cases {
            let size = CGSize(width: spec.discDiameter, height: spec.discDiameter)
            let rect = CGRect(origin: .zero, size: size)
            let bubble = spec.sector.bubbleGeometry(in: rect)
            let wheelCenter = CGPoint(x: rect.midX, y: rect.midY)

            // Unit vector from wheel center through bubble center so we can probe
            // both the wheel-facing inner rim and the outward rim, plus tangential rims.
            let dx = bubble.center.x - wheelCenter.x
            let dy = bubble.center.y - wheelCenter.y
            let dist = max(1, hypot(dx, dy))
            let ux = dx / dist
            let uy = dy / dist
            let rimDist = bubble.radius * 0.80

            let innerFacingRim = CGPoint(x: bubble.center.x - ux * rimDist, y: bubble.center.y - uy * rimDist)
            let outerFacingRim = CGPoint(x: bubble.center.x + ux * rimDist, y: bubble.center.y + uy * rimDist)
            let tangentRimA = CGPoint(x: bubble.center.x - uy * rimDist, y: bubble.center.y + ux * rimDist)
            let tangentRimB = CGPoint(x: bubble.center.x + uy * rimDist, y: bubble.center.y - ux * rimDist)
            let rimSamples = [innerFacingRim, outerFacingRim, tangentRimA, tangentRimB]

            for reduceTransparency in [false, true] {
                var theme = bubbleTheme
                // Use low theme opacity under RT to verify opaque backing + opacity floor.
                theme.opacity = reduceTransparency ? 0.20 : 1.0
                let artwork = StudioArtwork(theme: theme)

                let view = StudioSectorFill(
                    sector: spec.sector,
                    artwork: artwork,
                    color: fillColor,
                    discDiameter: spec.discDiameter,
                    innerRadius: spec.innerRadius,
                    outerRadius: spec.outerRadius,
                    reduceTransparency: reduceTransparency
                )

                let buffer = try renderRGBA(view, size: size)
                let ctx = "\(spec.label) rt=\(reduceTransparency)"

                let centerPixel = buffer.premultipliedPixel(at: bubble.center)
                XCTAssertGreaterThan(centerPixel.a, 0.20, "Expected visible bubble center (\(ctx))")

                if reduceTransparency {
                    XCTAssertGreaterThanOrEqual(
                        centerPixel.a,
                        0.92,
                        "RT bubble center must maintain high opacity even at low theme opacity (\(ctx), alpha=\(centerPixel.a))"
                    )
                }

                let centerLum = buffer.compositedLuminance(at: bubble.center)
                let rimLums = rimSamples.map { buffer.compositedLuminance(at: $0) }
                let meanRimLum = rimLums.reduce(0, +) / Double(rimLums.count)
                let innerRimLum = rimLums[0]
                let outerRimLum = rimLums[1]

                XCTAssertGreaterThan(
                    centerLum,
                    meanRimLum,
                    "Bubble center luminance (\(centerLum)) must exceed mean outer rim luminance (\(meanRimLum)) (\(ctx))"
                )
                XCTAssertGreaterThan(
                    centerLum,
                    innerRimLum,
                    "Bubble center luminance (\(centerLum)) must exceed wheel-facing rim (\(innerRimLum)) so core is centered on bubble (\(ctx))"
                )
                XCTAssertGreaterThan(
                    centerLum,
                    outerRimLum,
                    "Bubble center luminance (\(centerLum)) must exceed outward rim (\(outerRimLum)) (\(ctx))"
                )
            }
        }
    }
}
