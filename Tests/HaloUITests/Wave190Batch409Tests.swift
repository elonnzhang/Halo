import XCTest
import CoreGraphics
import SwiftUI
@testable import HaloUI

final class Wave190Batch409Tests: XCTestCase {

    // MARK: - Helpers

    private func assertAllFieldsFinite(_ geo: StudioBackdropGeometry, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(geo.center.x.isFinite && geo.center.y.isFinite, "center must be finite", file: file, line: line)
        XCTAssertTrue(
            !geo.reserved.isNull && !geo.reserved.isInfinite
                && geo.reserved.origin.x.isFinite && geo.reserved.origin.y.isFinite
                && geo.reserved.size.width.isFinite && geo.reserved.size.height.isFinite
                && geo.reserved.maxX.isFinite && geo.reserved.maxY.isFinite,
            "reserved must be finite",
            file: file,
            line: line
        )
        for rect in geo.reservedRects {
            XCTAssertTrue(
                !rect.isNull && !rect.isInfinite
                    && rect.origin.x.isFinite && rect.origin.y.isFinite
                    && rect.size.width.isFinite && rect.size.height.isFinite
                    && rect.size.width > 0 && rect.size.height > 0
                    && rect.minX.isFinite && rect.minY.isFinite
                    && rect.midX.isFinite && rect.midY.isFinite
                    && rect.maxX.isFinite && rect.maxY.isFinite,
                "every reservedRect must be valid and finite",
                file: file,
                line: line
            )
        }
        XCTAssertTrue(geo.frameSize.width.isFinite && geo.frameSize.height.isFinite, "frameSize must be finite", file: file, line: line)
        XCTAssertTrue(geo.visibleSize.width.isFinite && geo.visibleSize.height.isFinite, "visibleSize must be finite", file: file, line: line)
        XCTAssertTrue(geo.visibleOffset.x.isFinite && geo.visibleOffset.y.isFinite, "visibleOffset must be finite", file: file, line: line)
    }

    private var degenerateRects: [(label: String, rect: CGRect)] {
        [
            ("zero", .zero),
            ("null", .null),
            ("infinite", .infinite),
            ("nan-origin", CGRect(x: CGFloat.nan, y: 0, width: 1440, height: 900)),
            ("nan-size", CGRect(x: 0, y: 0, width: CGFloat.nan, height: 900)),
            ("negative-width", CGRect(x: 100, y: 100, width: -1440, height: 900)),
            ("negative-height", CGRect(x: 100, y: 100, width: 1440, height: -900)),
            ("zero-width", CGRect(x: 0, y: 0, width: 0, height: 900)),
            ("maxX-overflow", CGRect(x: 1e308, y: 0, width: 1e308, height: 900)),
            ("maxY-overflow", CGRect(x: 0, y: 1e308, width: 1440, height: 1e308)),
        ]
    }

    // MARK: - Task 1: HaloGridWindow.resolveTargetScreenIndex fallback validation

    func test_resolveTargetScreenIndex_degenerateFirstScreenSkipsToFirstValidIndex() {
        let validDisplay = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let offScreenCursor = CGPoint(x: -9999, y: -9999)

        for entry in degenerateRects {
            let screens = [entry.rect, validDisplay]
            let resolved = HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: offScreenCursor,
                screenFrames: screens,
                mainScreenFrame: nil
            )
            XCTAssertEqual(
                resolved,
                1,
                "degenerate first screen (\(entry.label)) must skip to valid index 1"
            )
        }

        // Multiple leading degenerate screens skip to the first valid finite screen.
        let leadingBad = [
            CGRect.zero,
            CGRect.null,
            CGRect.infinite,
            CGRect(x: 1e308, y: 0, width: 1e308, height: 900),
            validDisplay,
        ]
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: CGFloat.nan, y: 0),
                screenFrames: leadingBad,
                mainScreenFrame: CGRect(x: 9999, y: 9999, width: 800, height: 600)
            ),
            4
        )
    }

    func test_resolveTargetScreenIndex_allDegenerateScreensReturnsNil() {
        let allBad = degenerateRects.map(\.rect)
        XCTAssertNil(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: -9999, y: -9999),
                screenFrames: allBad,
                mainScreenFrame: nil
            )
        )
        XCTAssertNil(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                cursor: CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
                screenFrames: allBad,
                mainScreenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
            )
        )
        // Single degenerate rect also returns nil.
        for entry in degenerateRects {
            XCTAssertNil(
                HaloGridWindow.resolveTargetScreenIndex(
                    preferredScreenFrame: nil,
                    cursor: CGPoint(x: CGFloat.nan, y: 0),
                    screenFrames: [entry.rect],
                    mainScreenFrame: nil
                ),
                "single degenerate screen (\(entry.label)) must return nil"
            )
        }
    }

    func test_resolveTargetScreenIndex_multiScreenPriorityRegression() {
        let bad = CGRect.null
        let displayA = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let displayB = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let displayC = CGRect(x: 3360, y: 0, width: 2560, height: 1440)
        let screens = [bad, displayA, displayB, displayC]

        // 1. preferred > cursor > main > firstValid
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: displayC,
                cursor: CGPoint(x: 1600, y: 400),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            3
        )

        // 2. cursor > main > firstValid (when preferred is unmatched/nil)
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: CGRect(x: -5000, y: 0, width: 800, height: 600),
                cursor: CGPoint(x: 1600, y: 400),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            2
        )

        // 3. main > firstValid (when cursor is off-screen)
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: -500, y: -500),
                screenFrames: screens,
                mainScreenFrame: displayB
            ),
            2
        )

        // 4. firstValid (when preferred, cursor, main all fail)
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: -500, y: -500),
                screenFrames: screens,
                mainScreenFrame: nil
            ),
            1
        )
    }

    // MARK: - Task 2: StudioBackdropGeometry.init hardening

    func test_backdropGeometry_degenerateScreenFrameFallsBackCleanly() {
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 820)
        let wheel = CGRect(x: 420, y: 150, width: 600, height: 600)
        let reserve = CGRect(x: 530, y: 260, width: 380, height: 380)
        let strip = CGRect(x: 460, y: 650, width: 520, height: 36)

        for entry in degenerateRects {
            let geo = StudioBackdropGeometry(
                wheelFrame: wheel,
                reservedFrame: reserve,
                profileStripReservedFrame: strip,
                screenFrame: entry.rect,
                visibleFrame: visible
            )
            XCTAssertEqual(geo.center, .center, "degenerate screenFrame (\(entry.label)) must fall back center to .center")
            XCTAssertEqual(geo.frameSize, .zero, "degenerate screenFrame (\(entry.label)) must fall back frameSize to .zero")
            XCTAssertEqual(geo.visibleOffset, .zero, "degenerate screenFrame (\(entry.label)) must fall back visibleOffset to .zero")
            XCTAssertEqual(geo.visibleSize, visible.size, "valid visibleFrame size must be preserved (\(entry.label))")
            XCTAssertEqual(geo.reservedRects.count, 2, "valid visible + reserve + strip must still be preserved (\(entry.label))")
            assertAllFieldsFinite(geo)
        }
    }

    func test_backdropGeometry_degenerateVisibleFrameClearsReservedAndStrip() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let wheel = CGRect(x: 420, y: 150, width: 600, height: 600)
        let reserve = CGRect(x: 530, y: 260, width: 380, height: 380)
        let strip = CGRect(x: 460, y: 650, width: 520, height: 36)

        for entry in degenerateRects {
            let geo = StudioBackdropGeometry(
                wheelFrame: wheel,
                reservedFrame: reserve,
                profileStripReservedFrame: strip,
                screenFrame: screen,
                visibleFrame: entry.rect
            )
            XCTAssertEqual(geo.visibleSize, .zero, "degenerate visibleFrame (\(entry.label)) must yield .zero visibleSize")
            XCTAssertEqual(geo.visibleOffset, .zero, "degenerate visibleFrame (\(entry.label)) must yield .zero visibleOffset")
            XCTAssertEqual(geo.reserved, .zero, "degenerate visibleFrame (\(entry.label)) must yield .zero reserved")
            XCTAssertEqual(geo.reservedRects, [], "degenerate visibleFrame (\(entry.label)) must drop even valid profileStripReservedFrame")
            XCTAssertEqual(geo.frameSize, screen.size, "valid screenFrame size must be preserved (\(entry.label))")
            assertAllFieldsFinite(geo)
        }
    }

    func test_backdropGeometry_degenerateWheelOrReservedPreservesValidStrip() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 820)
        let validWheel = CGRect(x: 420, y: 150, width: 600, height: 600)
        let strip = CGRect(x: 460, y: 650, width: 520, height: 36)
        let expectedStrip = CGRect(
            x: strip.minX - visible.minX,
            y: visible.maxY - strip.maxY,
            width: strip.width,
            height: strip.height
        )

        // Degenerate wheelFrame with reservedFrame == nil -> center == .center, reserved == .zero, strip preserved.
        for entry in degenerateRects {
            let geo = StudioBackdropGeometry(
                wheelFrame: entry.rect,
                reservedFrame: nil,
                profileStripReservedFrame: strip,
                screenFrame: screen,
                visibleFrame: visible
            )
            XCTAssertEqual(geo.center, .center, "degenerate wheelFrame (\(entry.label)) must yield .center")
            XCTAssertEqual(geo.reserved, .zero, "degenerate wheelFrame fallback reserve (\(entry.label)) must yield .zero")
            XCTAssertEqual(geo.reservedRects, [expectedStrip], "valid strip must be preserved when primary reserve is degenerate (\(entry.label))")
            assertAllFieldsFinite(geo)
        }

        // Valid wheelFrame with explicit degenerate reservedFrame -> center stays valid, reserved == .zero, strip preserved.
        let expectedCenter = UnitPoint(
            x: (validWheel.midX - screen.minX) / screen.width,
            y: (screen.maxY - validWheel.midY) / screen.height
        )
        for entry in degenerateRects {
            let geo = StudioBackdropGeometry(
                wheelFrame: validWheel,
                reservedFrame: entry.rect,
                profileStripReservedFrame: strip,
                screenFrame: screen,
                visibleFrame: visible
            )
            XCTAssertEqual(geo.center, expectedCenter, "valid wheelFrame center must survive degenerate reservedFrame (\(entry.label))")
            XCTAssertEqual(geo.reserved, .zero, "degenerate reservedFrame (\(entry.label)) must yield .zero")
            XCTAssertEqual(geo.reservedRects, [expectedStrip], "valid strip must remain in reservedRects (\(entry.label))")
            assertAllFieldsFinite(geo)
        }
    }

    func test_backdropGeometry_extremeSubtractionOverflowRemainsFiniteAndPreservesValidStrip() {
        // Both rects individually satisfy isValidFiniteRect (1e308 + 1e307 = 1.1e308 < greatestFiniteMagnitude),
        // while cross-rect subtractions (1e308 - (-1e308) = +infinity) overflow!
        let extremeNegVisible = CGRect(x: -1e308, y: -1e308, width: 1e307, height: 1e307)
        let extremePosScreen = CGRect(x: 1e308, y: 1e308, width: 1e307, height: 1e307)
        let extremePosReserve = CGRect(x: 1e308, y: 1e308, width: 1e307, height: 1e307)
        let extremeNegWheel = CGRect(x: -1e308, y: -1e308, width: 1e307, height: 1e307)
        let nearVisibleStrip = CGRect(x: -1e308, y: -1e308, width: 400, height: 36)

        // 1. visibleOffset, center, and primaryReserved all overflow, while nearVisibleStrip converts cleanly!
        let geo = StudioBackdropGeometry(
            wheelFrame: extremeNegWheel,
            reservedFrame: extremePosReserve,
            profileStripReservedFrame: nearVisibleStrip,
            screenFrame: extremePosScreen,
            visibleFrame: extremeNegVisible
        )
        assertAllFieldsFinite(geo)
        XCTAssertEqual(geo.visibleOffset, .zero, "overflowing visibleOffset subtraction must fall back to .zero")
        XCTAssertEqual(geo.center, .center, "overflowing center subtraction must fall back to .center")
        XCTAssertEqual(geo.reserved, .zero, "overflowing primaryReserved subtraction must fall back to .zero")
        XCTAssertEqual(geo.reservedRects.count, 1, "valid convertedStrip must still be preserved")
        XCTAssertEqual(geo.reservedRects[0].width, 400)
        XCTAssertEqual(geo.reservedRects[0].height, 36)

        // 2. Strip subtraction overflow is also dropped safely.
        let geoStripOverflow = StudioBackdropGeometry(
            wheelFrame: extremeNegWheel,
            reservedFrame: extremePosReserve,
            profileStripReservedFrame: extremePosReserve,
            screenFrame: extremePosScreen,
            visibleFrame: extremeNegVisible
        )
        assertAllFieldsFinite(geoStripOverflow)
        XCTAssertEqual(geoStripOverflow.reserved, .zero)
        XCTAssertEqual(geoStripOverflow.reservedRects, [])
    }

    func test_backdropGeometry_validMultiMonitorInputBitExactRegression() {
        // Secondary display offset to the left & vertically shifted with Dock on left + menu bar at top.
        let screen = CGRect(x: -1920, y: -180, width: 1920, height: 1080)
        let visible = CGRect(x: -1856, y: -180, width: 1856, height: 1055)
        let wheel = CGRect(x: -1280, y: 120, width: 640, height: 640)
        let reserve = CGRect(x: -1150, y: 250, width: 380, height: 380)
        let strip = CGRect(x: -1210, y: 690, width: 500, height: 36)

        let geo = StudioBackdropGeometry(
            wheelFrame: wheel,
            reservedFrame: reserve,
            profileStripReservedFrame: strip,
            screenFrame: screen,
            visibleFrame: visible
        )

        let expectedReserved = CGRect(
            x: reserve.minX - visible.minX,
            y: visible.maxY - reserve.maxY,
            width: reserve.width,
            height: reserve.height
        )
        let expectedStrip = CGRect(
            x: strip.minX - visible.minX,
            y: visible.maxY - strip.maxY,
            width: strip.width,
            height: strip.height
        )
        let expectedCenter = UnitPoint(
            x: (wheel.midX - screen.minX) / screen.width,
            y: (screen.maxY - wheel.midY) / screen.height
        )
        let expectedOffset = CGPoint(
            x: visible.minX - screen.minX,
            y: screen.maxY - visible.maxY
        )

        XCTAssertEqual(geo.reserved.origin.x.bitPattern, expectedReserved.origin.x.bitPattern)
        XCTAssertEqual(geo.reserved.origin.y.bitPattern, expectedReserved.origin.y.bitPattern)
        XCTAssertEqual(geo.reserved.size.width.bitPattern, expectedReserved.size.width.bitPattern)
        XCTAssertEqual(geo.reserved.size.height.bitPattern, expectedReserved.size.height.bitPattern)

        XCTAssertEqual(geo.reservedRects.count, 2)
        XCTAssertEqual(geo.reservedRects[0], expectedReserved)
        XCTAssertEqual(geo.reservedRects[1].origin.x.bitPattern, expectedStrip.origin.x.bitPattern)
        XCTAssertEqual(geo.reservedRects[1].origin.y.bitPattern, expectedStrip.origin.y.bitPattern)
        XCTAssertEqual(geo.reservedRects[1].size.width.bitPattern, expectedStrip.size.width.bitPattern)
        XCTAssertEqual(geo.reservedRects[1].size.height.bitPattern, expectedStrip.size.height.bitPattern)

        XCTAssertEqual(geo.center.x.bitPattern, expectedCenter.x.bitPattern)
        XCTAssertEqual(geo.center.y.bitPattern, expectedCenter.y.bitPattern)

        XCTAssertEqual(geo.frameSize.width.bitPattern, screen.size.width.bitPattern)
        XCTAssertEqual(geo.frameSize.height.bitPattern, screen.size.height.bitPattern)
        XCTAssertEqual(geo.visibleSize.width.bitPattern, visible.size.width.bitPattern)
        XCTAssertEqual(geo.visibleSize.height.bitPattern, visible.size.height.bitPattern)
        XCTAssertEqual(geo.visibleOffset.x.bitPattern, expectedOffset.x.bitPattern)
        XCTAssertEqual(geo.visibleOffset.y.bitPattern, expectedOffset.y.bitPattern)
    }
}
