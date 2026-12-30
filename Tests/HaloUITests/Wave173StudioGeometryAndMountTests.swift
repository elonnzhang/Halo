import CoreGraphics
import SwiftUI
import XCTest
import HaloCore
import HaloUI

final class Wave173StudioGeometryAndMountTests: XCTestCase {
    // MARK: - Task 375.1: StudioGeometry zero/negative span movement & nudging

    func test_studioGeometry_moved_zeroAndNegativeSpanKeepsAxisUnchangedWhileAllowingOrthogonalMovement() {
        let widgetSize = CGSize(width: 120, height: 48)
        let start = StudioTheme.Widget(x: 0.42, y: 0.35)

        // Zero and negative X span (area.width <= widgetSize.width + 20) with positive Y span (spanY = 200).
        let xCollapsedAreas = [
            CGSize(width: widgetSize.width + 20, height: widgetSize.height + 220), // spanX == 0
            CGSize(width: widgetSize.width + 5, height: widgetSize.height + 220),  // spanX == -15
            CGSize(width: 40, height: widgetSize.height + 220),                    // spanX < 0
        ]

        for area in xCollapsedAreas {
            for dx in [CGFloat(10), CGFloat(-10), CGFloat(250), CGFloat(-250)] {
                let onlyX = StudioGeometry.moved(start, by: CGSize(width: dx, height: 0), size: widgetSize, area: area)
                XCTAssertEqual(onlyX.x, start.x, accuracy: 1e-9, "spanX <= 0 must keep x unchanged for dx=\(dx), area=\(area)")
                XCTAssertEqual(onlyX.y, start.y, accuracy: 1e-9)

                let withOrthogonalY = StudioGeometry.moved(start, by: CGSize(width: dx, height: 40), size: widgetSize, area: area)
                XCTAssertEqual(withOrthogonalY.x, start.x, accuracy: 1e-9, "spanX <= 0 must keep x unchanged while y moves")
                XCTAssertEqual(withOrthogonalY.y, start.y + 40.0 / 200.0, accuracy: 1e-6)
            }
        }

        // Symmetric zero and negative Y span (area.height <= widgetSize.height + 20) with positive X span (spanX = 400).
        let yCollapsedAreas = [
            CGSize(width: widgetSize.width + 420, height: widgetSize.height + 20), // spanY == 0
            CGSize(width: widgetSize.width + 420, height: widgetSize.height + 4),  // spanY == -16
            CGSize(width: widgetSize.width + 420, height: 20),                     // spanY < 0
        ]

        for area in yCollapsedAreas {
            for dy in [CGFloat(10), CGFloat(-10), CGFloat(180), CGFloat(-180)] {
                let onlyY = StudioGeometry.moved(start, by: CGSize(width: 0, height: dy), size: widgetSize, area: area)
                XCTAssertEqual(onlyY.y, start.y, accuracy: 1e-9, "spanY <= 0 must keep y unchanged for dy=\(dy), area=\(area)")
                XCTAssertEqual(onlyY.x, start.x, accuracy: 1e-9)

                let withOrthogonalX = StudioGeometry.moved(start, by: CGSize(width: -80, height: dy), size: widgetSize, area: area)
                XCTAssertEqual(withOrthogonalX.y, start.y, accuracy: 1e-9, "spanY <= 0 must keep y unchanged while x moves")
                XCTAssertEqual(withOrthogonalX.x, start.x - 80.0 / 400.0, accuracy: 1e-6)
            }
        }

        // Non-finite start coordinates still sanitize to 0.5 without edge-slamming on a zero-span axis.
        let nanStart = StudioTheme.Widget(x: .nan, y: 0.6)
        let zeroSpanArea = CGSize(width: widgetSize.width + 20, height: widgetSize.height + 200)
        let sanitized = StudioGeometry.moved(nanStart, by: CGSize(width: 50, height: 0), size: widgetSize, area: zeroSpanArea)
        XCTAssertEqual(sanitized.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(sanitized.y, 0.6, accuracy: 1e-9)
    }

    func test_studioGeometry_nudgedWidget_zeroSpanAxisReturnsStartUnchanged() {
        let widgetSize = CGSize(width: 120, height: 48)
        let start = StudioTheme.Widget(x: 0.42, y: 0.35)

        // Exact zero X span (bounds.width == widgetSize.width) with positive Y span.
        let zeroSpanXArea = CGRect(x: 0, y: 0, width: widgetSize.width + 20, height: 300)
        for dx in [CGFloat(10), CGFloat(-10), CGFloat(100), CGFloat(-100)] {
            let nudged = StudioGeometry.nudgedWidget(
                start,
                by: CGSize(width: dx, height: 0),
                size: widgetSize,
                in: zeroSpanXArea,
                avoiding: []
            )
            XCTAssertEqual(nudged, start, "Nudging along zero-span X axis must return start unchanged")
        }

        // Orthogonal Y nudge still moves normally when X span is zero.
        let nudgedY = StudioGeometry.nudgedWidget(
            start,
            by: CGSize(width: 0, height: 10),
            size: widgetSize,
            in: zeroSpanXArea,
            avoiding: []
        )
        XCTAssertEqual(nudgedY.x, start.x, accuracy: 1e-9)
        XCTAssertGreaterThan(nudgedY.y, start.y)

        // Exact zero Y span (bounds.height == widgetSize.height) with positive X span.
        let zeroSpanYArea = CGRect(x: 0, y: 0, width: 400, height: widgetSize.height + 20)
        for dy in [CGFloat(10), CGFloat(-10), CGFloat(100), CGFloat(-100)] {
            let nudged = StudioGeometry.nudgedWidget(
                start,
                by: CGSize(width: 0, height: dy),
                size: widgetSize,
                in: zeroSpanYArea,
                avoiding: []
            )
            XCTAssertEqual(nudged, start, "Nudging along zero-span Y axis must return start unchanged")
        }

        // Negative-span axis also returns start unchanged.
        let negativeSpanXArea = CGRect(x: 0, y: 0, width: widgetSize.width + 10, height: 300)
        let nudgedNegX = StudioGeometry.nudgedWidget(
            start,
            by: CGSize(width: 10, height: 0),
            size: widgetSize,
            in: negativeSpanXArea,
            avoiding: []
        )
        XCTAssertEqual(nudgedNegX, start)
    }

    // MARK: - Task 375.2: StudioMount chromeStyle, cornerRadius & ImageRenderer checks

    func test_studioMount_chromeStyle_exhaustive8CaseMatrix() {
        // 1. Standard dark/colored petal: exact legacy parity.
        let darkStd = StudioMount.chromeStyle(isLightClassicSurface: false, highContrast: false, reduceTransparency: false)
        XCTAssertEqual(darkStd.topFill, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.42))
        XCTAssertEqual(darkStd.bottomFill, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.08))
        XCTAssertEqual(darkStd.stroke, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.52))
        XCTAssertEqual(darkStd.strokeWidth, 0.7, accuracy: 1e-6)
        XCTAssertFalse(darkStd.usesOpaquePlate)

        // 2. Standard light classic: cool dark-tinted frosted mount (black ink).
        let lightStd = StudioMount.chromeStyle(isLightClassicSurface: true, highContrast: false, reduceTransparency: false)
        XCTAssertEqual(lightStd.topFill, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.14))
        XCTAssertEqual(lightStd.bottomFill, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.05))
        XCTAssertEqual(lightStd.stroke, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.24))
        XCTAssertEqual(lightStd.strokeWidth, 0.8, accuracy: 1e-6)
        XCTAssertFalse(lightStd.usesOpaquePlate)

        // 3. High Contrast dark/colored petal.
        let darkHC = StudioMount.chromeStyle(isLightClassicSurface: false, highContrast: true, reduceTransparency: false)
        XCTAssertEqual(darkHC.topFill, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.50))
        XCTAssertEqual(darkHC.bottomFill, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.16))
        XCTAssertEqual(darkHC.stroke, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.78))
        XCTAssertEqual(darkHC.strokeWidth, 1.25, accuracy: 1e-6)
        XCTAssertFalse(darkHC.usesOpaquePlate)

        // 4. High Contrast light classic.
        let lightHC = StudioMount.chromeStyle(isLightClassicSurface: true, highContrast: true, reduceTransparency: false)
        XCTAssertEqual(lightHC.topFill, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.22))
        XCTAssertEqual(lightHC.bottomFill, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.10))
        XCTAssertEqual(lightHC.stroke, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.52))
        XCTAssertEqual(lightHC.strokeWidth, 1.25, accuracy: 1e-6)
        XCTAssertFalse(lightHC.usesOpaquePlate)

        // 5. Reduce Transparency dark/colored petal.
        let darkRT = StudioMount.chromeStyle(isLightClassicSurface: false, highContrast: false, reduceTransparency: true)
        XCTAssertTrue(darkRT.usesOpaquePlate)
        XCTAssertEqual(darkRT.topFill, darkRT.bottomFill)
        XCTAssertGreaterThanOrEqual(darkRT.topFill.a, 0.94)
        XCTAssertEqual(darkRT.topFill, StudioMount.RGBA(r: 0.122, g: 0.129, b: 0.149, a: 0.96))
        XCTAssertEqual(darkRT.stroke, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.62))
        XCTAssertEqual(darkRT.strokeWidth, 1.0, accuracy: 1e-6)

        // 6. Reduce Transparency + High Contrast dark/colored petal.
        let darkRTHC = StudioMount.chromeStyle(isLightClassicSurface: false, highContrast: true, reduceTransparency: true)
        XCTAssertTrue(darkRTHC.usesOpaquePlate)
        XCTAssertEqual(darkRTHC.topFill, darkRTHC.bottomFill)
        XCTAssertGreaterThanOrEqual(darkRTHC.topFill.a, 0.94)
        XCTAssertEqual(darkRTHC.topFill, StudioMount.RGBA(r: 0.122, g: 0.129, b: 0.149, a: 1.0))
        XCTAssertEqual(darkRTHC.stroke, StudioMount.RGBA(r: 1, g: 1, b: 1, a: 0.88))
        XCTAssertEqual(darkRTHC.strokeWidth, 1.5, accuracy: 1e-6)

        // 7. Reduce Transparency light classic.
        let lightRT = StudioMount.chromeStyle(isLightClassicSurface: true, highContrast: false, reduceTransparency: true)
        XCTAssertTrue(lightRT.usesOpaquePlate)
        XCTAssertEqual(lightRT.topFill, lightRT.bottomFill)
        XCTAssertGreaterThanOrEqual(lightRT.topFill.a, 0.94)
        XCTAssertEqual(lightRT.topFill, StudioMount.RGBA(r: 0.937, g: 0.945, b: 0.961, a: 0.96))
        XCTAssertEqual(lightRT.stroke, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.36))
        XCTAssertEqual(lightRT.strokeWidth, 1.0, accuracy: 1e-6)

        // 8. Reduce Transparency + High Contrast light classic.
        let lightRTHC = StudioMount.chromeStyle(isLightClassicSurface: true, highContrast: true, reduceTransparency: true)
        XCTAssertTrue(lightRTHC.usesOpaquePlate)
        XCTAssertEqual(lightRTHC.topFill, lightRTHC.bottomFill)
        XCTAssertGreaterThanOrEqual(lightRTHC.topFill.a, 0.94)
        XCTAssertEqual(lightRTHC.topFill, StudioMount.RGBA(r: 0.937, g: 0.945, b: 0.961, a: 1.0))
        XCTAssertEqual(lightRTHC.stroke, StudioMount.RGBA(r: 0, g: 0, b: 0, a: 0.62))
        XCTAssertEqual(lightRTHC.strokeWidth, 1.5, accuracy: 1e-6)

        // Exhaustive monotonicity & surface-polarity invariants across all 8 cases.
        for isLight in [false, true] {
            for rt in [false, true] {
                let normal = StudioMount.chromeStyle(isLightClassicSurface: isLight, highContrast: false, reduceTransparency: rt)
                let hc = StudioMount.chromeStyle(isLightClassicSurface: isLight, highContrast: true, reduceTransparency: rt)

                XCTAssertEqual(normal.usesOpaquePlate, rt)
                XCTAssertEqual(hc.usesOpaquePlate, rt)
                XCTAssertGreaterThan(hc.strokeWidth, normal.strokeWidth)
                XCTAssertGreaterThan(hc.stroke.a, normal.stroke.a)
                XCTAssertGreaterThan(hc.topFill.a, normal.topFill.a)
                XCTAssertGreaterThan(hc.bottomFill.a, normal.bottomFill.a)

                let expectedStrokeInk = isLight ? 0.0 : 1.0
                XCTAssertEqual(normal.stroke.r, expectedStrokeInk, accuracy: 1e-9)
                XCTAssertEqual(normal.stroke.g, expectedStrokeInk, accuracy: 1e-9)
                XCTAssertEqual(normal.stroke.b, expectedStrokeInk, accuracy: 1e-9)
                XCTAssertEqual(hc.stroke.r, expectedStrokeInk, accuracy: 1e-9)
                XCTAssertEqual(hc.stroke.g, expectedStrokeInk, accuracy: 1e-9)
                XCTAssertEqual(hc.stroke.b, expectedStrokeInk, accuracy: 1e-9)

                if rt {
                    XCTAssertGreaterThanOrEqual(normal.topFill.a, 0.94)
                    XCTAssertGreaterThanOrEqual(hc.topFill.a, 0.94)
                }
            }
        }
    }

    func test_studioMount_cornerRadius_handlesDropTileNoneAndNonFiniteInputs() {
        // .drop returns exact half-size, including sizes > 200 (no legacy 100pt cap).
        XCTAssertEqual(StudioMount.cornerRadius(for: .drop, iconSize: 52), 26, accuracy: 1e-6)
        XCTAssertEqual(StudioMount.cornerRadius(for: .drop, iconSize: 260), 130, accuracy: 1e-6)

        // .tile matches existing rounded-tile formula (max(5, round(size * 0.24)), clamped to size / 2).
        XCTAssertEqual(StudioMount.cornerRadius(for: .tile, iconSize: 52), 12, accuracy: 1e-6)
        XCTAssertEqual(StudioMount.cornerRadius(for: .tile, iconSize: 48), 12, accuracy: 1e-6)
        XCTAssertEqual(StudioMount.cornerRadius(for: .tile, iconSize: 20), 5, accuracy: 1e-6)
        XCTAssertEqual(StudioMount.cornerRadius(for: .tile, iconSize: 6), 3, accuracy: 1e-6)

        // .none always returns 0.
        XCTAssertEqual(StudioMount.cornerRadius(for: .none, iconSize: 52), 0, accuracy: 1e-6)
        XCTAssertEqual(StudioMount.cornerRadius(for: .none, iconSize: 260), 0, accuracy: 1e-6)

        // Zero, negative, and non-finite inputs all sanitize to 0 across every mount kind.
        let invalidSizes: [CGFloat] = [0, -10, .nan, .infinity, -.infinity]
        for kind in [StudioTheme.Mount.none, .drop, .tile] {
            for size in invalidSizes {
                let radius = StudioMount.cornerRadius(for: kind, iconSize: size)
                XCTAssertTrue(radius.isFinite, "cornerRadius must be finite for kind=\(kind), size=\(size)")
                XCTAssertEqual(radius, 0, accuracy: 1e-9, "Invalid size=\(size) must produce 0 for kind=\(kind)")
            }
        }
    }

    @MainActor
    func test_studioMount_imageRenderer_visibleOnLightClassicAndOpaqueUnderReduceTransparency() throws {
        // 1. Light classic `.tile` mount composited over `#F2F5FA` must be clearly darker than the background.
        let bgR = Double(0xF2) / 255.0
        let bgG = Double(0xF5) / 255.0
        let bgB = Double(0xFA) / 255.0
        let lightClassicView = ZStack {
            Color(.sRGB, red: bgR, green: bgG, blue: bgB, opacity: 1.0)
            StudioMount(
                mount: .tile,
                iconSize: 48,
                isLightClassicSurface: true,
                highContrast: false,
                reduceTransparency: false
            )
            .frame(width: 48, height: 48)
        }
        .frame(width: 80, height: 80)

        let lightRenderer = ImageRenderer(content: lightClassicView)
        lightRenderer.scale = 1
        let lightImage = try XCTUnwrap(lightRenderer.cgImage)

        let bgPixel = try sampleRGBA(from: lightImage, x: 4, y: 4)
        let centerPixel = try sampleRGBA(from: lightImage, x: 40, y: 40)

        let bgLuminance = 0.2126 * bgPixel.r + 0.7152 * bgPixel.g + 0.0722 * bgPixel.b
        let centerLuminance = 0.2126 * centerPixel.r + 0.7152 * centerPixel.g + 0.0722 * centerPixel.b
        XCTAssertLessThan(
            centerLuminance,
            bgLuminance - 0.04,
            "Light classic mount must render visibly darker than #F2F5FA background (bg=\(bgLuminance), center=\(centerLuminance))"
        )

        // 2. Reduce Transparency mounts (dark and light classic) rendered over clear background must have alpha >= 0.92 at center.
        for isLight in [false, true] {
            let rtMount = StudioMount(
                mount: .tile,
                iconSize: 48,
                isLightClassicSurface: isLight,
                highContrast: false,
                reduceTransparency: true
            )
            .frame(width: 48, height: 48)

            let rtRenderer = ImageRenderer(content: rtMount)
            rtRenderer.scale = 1
            let rtImage = try XCTUnwrap(rtRenderer.cgImage)
            let rtCenter = try sampleRGBA(from: rtImage, x: 24, y: 24)
            XCTAssertGreaterThanOrEqual(
                rtCenter.a,
                0.92,
                "Reduce Transparency mount (isLight=\(isLight)) center pixel must be opaque (alpha=\(rtCenter.a))"
            )
        }
    }

    // MARK: - Pixel Sampling Helper

    private func sampleRGBA(from image: CGImage, x: Int, y: Int) throws -> (r: Double, g: Double, b: Double, a: Double) {
        let width = image.width
        let height = image.height
        guard x >= 0, x < width, y >= 0, y < height else {
            throw XCTSkip("Sample coordinate (\(x), \(y)) out of bounds \(width)x\(height)")
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            XCTFail("Failed to allocate 1x1 CGContext for pixel sampling")
            return (0, 0, 0, 0)
        }
        // Flip to top-left origin so (x, y) matches SwiftUI coordinates.
        ctx.draw(image, in: CGRect(x: -x, y: -(height - 1 - y), width: width, height: height))
        let a = Double(pixel[3]) / 255.0
        guard a > 0 else { return (0, 0, 0, 0) }
        return (
            r: min(1.0, Double(pixel[0]) / 255.0 / a),
            g: min(1.0, Double(pixel[1]) / 255.0 / a),
            b: min(1.0, Double(pixel[2]) / 255.0 / a),
            a: a
        )
    }
}
