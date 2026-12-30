import AppKit
import XCTest
@testable import HaloUI

@MainActor
final class Wave181OnboardingChipPlacementTests: XCTestCase {
    private let accuracy: CGFloat = 0.001
    private let chipSize = OnboardingOverlay.chipSize
    private let panelSize = OnboardingOverlay.panelSize

    private func chipBounds(
        fromPanelFrame panelFrame: NSRect,
        chipSize: NSSize? = nil
    ) -> NSRect {
        let size = chipSize ?? self.chipSize
        return NSRect(
            x: panelFrame.midX - size.width / 2,
            y: panelFrame.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func assertFiniteRect(_ rect: NSRect, _ message: String = "") {
        XCTAssertFalse(rect.isNull, message)
        XCTAssertFalse(rect.isInfinite, message)
        XCTAssertTrue(rect.origin.x.isFinite, message)
        XCTAssertTrue(rect.origin.y.isFinite, message)
        XCTAssertTrue(rect.size.width.isFinite, message)
        XCTAssertTrue(rect.size.height.isFinite, message)
        XCTAssertGreaterThanOrEqual(rect.size.width, 0, message)
        XCTAssertGreaterThanOrEqual(rect.size.height, 0, message)
    }

    func test_compactScreenHighHalo_staysBelowWithoutOverlappingWheel() {
        let screen = NSRect(x: 0, y: 0, width: 1280, height: 700)
        // belowSpace = 100 - 8 = 92pt (< needed 104pt); aboveSpace = (700 - 8) - 685 = 7pt.
        let highHalo = NSRect(x: 348, y: 100, width: 585, height: 585)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: highHalo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        assertFiniteRect(frame)
        let chip = chipBounds(fromPanelFrame: frame)

        // Must stay below haloFrame (clamped to screen minY + 8) with 0 overlap instead of flipping on top.
        XCTAssertEqual(chip.minY, screen.minY + 8, accuracy: accuracy)
        XCTAssertEqual(chip.maxY, screen.minY + 8 + chipSize.height, accuracy: accuracy)
        XCTAssertLessThan(chip.maxY, highHalo.minY)
        XCTAssertFalse(chip.intersects(highHalo), "Chip must not overlap haloFrame on compact screen")
        XCTAssertGreaterThanOrEqual(chip.minX, screen.minX + 8 - accuracy)
        XCTAssertLessThanOrEqual(chip.maxX, screen.maxX - 8 + accuracy)
    }

    func test_lowHaloWithMoreRoomAbove_flipsCleanlyAboveWithZeroOverlap() {
        let screen = NSRect(x: 0, y: 0, width: 1280, height: 700)
        // belowSpace = 20 - 8 = 12pt (< needed 104pt); aboveSpace = (700 - 8) - 340 = 352pt (> belowSpace).
        let lowHalo = NSRect(x: 480, y: 20, width: 320, height: 320)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: lowHalo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        assertFiniteRect(frame)
        let chip = chipBounds(fromPanelFrame: frame)

        XCTAssertEqual(chip.minY, lowHalo.maxY + 18, accuracy: accuracy)
        XCTAssertEqual(chip.midX, lowHalo.midX, accuracy: accuracy)
        XCTAssertFalse(chip.intersects(lowHalo), "Flipped chip must not overlap haloFrame")
        XCTAssertLessThanOrEqual(chip.maxY, screen.maxY - 8 + accuracy)

        // Also verify tight low halo where neither side meets full `needed` (104pt),
        // but aboveSpace (92pt) > belowSpace (15pt): flips above cleanly with 0 overlap.
        let tightLowHalo = NSRect(x: 390, y: 23, width: 500, height: 577) // minY=23 (below=15), maxY=600 (above=92)
        let tightFrame = OnboardingOverlay.chipFrame(
            forHalo: tightLowHalo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        assertFiniteRect(tightFrame)
        let tightChip = chipBounds(fromPanelFrame: tightFrame)
        XCTAssertEqual(tightChip.maxY, screen.maxY - 8, accuracy: accuracy)
        XCTAssertGreaterThan(tightChip.minY, tightLowHalo.maxY)
        XCTAssertFalse(tightChip.intersects(tightLowHalo))
    }

    func test_exactTieBelowEqualsAboveLessThanNeeded_staysBelow() {
        let screens = [
            NSRect(x: 0, y: 0, width: 1280, height: 700),
            NSRect(x: 120, y: 40, width: 1280, height: 700),
        ]

        for screen in screens {
            // belowSpace = 92pt, aboveSpace = 92pt, needed = 104pt.
            let tiedHalo = NSRect(
                x: screen.midX - 250,
                y: screen.minY + 100,
                width: 500,
                height: 500
            )
            let frame = OnboardingOverlay.chipFrame(
                forHalo: tiedHalo,
                in: screen,
                chipSize: chipSize,
                panelSize: panelSize
            )
            assertFiniteRect(frame)
            let chip = chipBounds(fromPanelFrame: frame)

            XCTAssertEqual(chip.minY, screen.minY + 8, accuracy: accuracy)
            XCTAssertEqual(chip.maxY, screen.minY + 8 + chipSize.height, accuracy: accuracy)
            XCTAssertLessThan(chip.maxY, tiedHalo.minY, "Tie must remain at default below position")
            XCTAssertFalse(chip.intersects(tiedHalo))
        }
    }

    func test_tinyAndDegenerateScreenFrames_handleInvertedClampRangesCleanly() {
        // Ultra-small screen where maxCenterX < minCenterX and maxCenterY < minCenterY.
        let tinyScreen = NSRect(x: 100, y: 50, width: 120, height: 40)
        let halo = NSRect(x: 110, y: 55, width: 100, height: 30)

        let tinyFrame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: tinyScreen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        assertFiniteRect(tinyFrame, "tiny screen")
        XCTAssertEqual(tinyFrame.midX, tinyScreen.midX, accuracy: accuracy)
        XCTAssertEqual(tinyFrame.midY, tinyScreen.midY, accuracy: accuracy)
        XCTAssertEqual(tinyFrame.size, panelSize)

        // Empty or non-positive screen skips screen clamping and anchors cleanly below haloFrame.
        for emptyScreen in [NSRect.zero, NSRect(x: 0, y: 0, width: -200, height: 700), NSRect(x: 0, y: 0, width: 1280, height: 0)] {
            let unClamped = OnboardingOverlay.chipFrame(
                forHalo: halo,
                in: emptyScreen,
                chipSize: chipSize,
                panelSize: panelSize
            )
            assertFiniteRect(unClamped, "empty screen \(emptyScreen)")
            let chip = chipBounds(fromPanelFrame: unClamped)
            XCTAssertEqual(chip.midX, halo.midX, accuracy: accuracy)
            XCTAssertEqual(chip.maxY, halo.minY - 18, accuracy: accuracy)
        }
    }

    func test_nonFiniteAndOverflowInputs_alwaysReturnFiniteBoundedRect() {
        let validScreen = NSRect(x: 0, y: 0, width: 1280, height: 700)
        let validHalo = NSRect(x: 480, y: 240, width: 320, height: 320)
        let hugeHalf = CGFloat.greatestFiniteMagnitude * 0.75

        let badRects: [NSRect] = [
            .null,
            .infinite,
            NSRect(x: CGFloat.nan, y: 100, width: 320, height: 320),
            NSRect(x: 100, y: CGFloat.infinity, width: 320, height: 320),
            NSRect(x: 100, y: -CGFloat.infinity, width: 320, height: 320),
            NSRect(x: 100, y: 100, width: CGFloat.nan, height: 320),
            NSRect(x: 100, y: 100, width: 320, height: CGFloat.infinity),
            NSRect(x: hugeHalf, y: hugeHalf, width: hugeHalf, height: hugeHalf),
        ]

        // 1. Non-finite haloFrame with valid screenFrame -> finite & bounded inside screenFrame.
        for badHalo in badRects {
            let frame = OnboardingOverlay.chipFrame(
                forHalo: badHalo,
                in: validScreen,
                chipSize: chipSize,
                panelSize: panelSize
            )
            assertFiniteRect(frame, "badHalo=\(badHalo)")
            let chip = chipBounds(fromPanelFrame: frame)
            XCTAssertGreaterThanOrEqual(chip.minX, validScreen.minX + 8 - accuracy)
            XCTAssertLessThanOrEqual(chip.maxX, validScreen.maxX - 8 + accuracy)
            XCTAssertGreaterThanOrEqual(chip.minY, validScreen.minY + 8 - accuracy)
            XCTAssertLessThanOrEqual(chip.maxY, validScreen.maxY - 8 + accuracy)
        }

        // 2. Non-finite screenFrame with valid haloFrame -> finite & anchored below haloFrame.
        for badScreen in badRects {
            let frame = OnboardingOverlay.chipFrame(
                forHalo: validHalo,
                in: badScreen,
                chipSize: chipSize,
                panelSize: panelSize
            )
            assertFiniteRect(frame, "badScreen=\(badScreen)")
            let chip = chipBounds(fromPanelFrame: frame)
            XCTAssertEqual(chip.midX, validHalo.midX, accuracy: accuracy)
            XCTAssertEqual(chip.maxY, validHalo.minY - 18, accuracy: accuracy)
        }

        // 3. Both haloFrame and screenFrame non-finite -> finite rect.
        let bothBad = OnboardingOverlay.chipFrame(
            forHalo: .null,
            in: .infinite,
            chipSize: chipSize,
            panelSize: panelSize
        )
        assertFiniteRect(bothBad, "both bad")

        // 4. Non-finite / negative chipSize and panelSize -> finite rect bounded in validScreen.
        let badSizes: [NSSize] = [
            NSSize(width: CGFloat.nan, height: 86),
            NSSize(width: 368, height: CGFloat.nan),
            NSSize(width: CGFloat.infinity, height: CGFloat.infinity),
            NSSize(width: -CGFloat.infinity, height: 86),
            NSSize(width: -50, height: -20),
        ]
        for badSize in badSizes {
            let frame = OnboardingOverlay.chipFrame(
                forHalo: validHalo,
                in: validScreen,
                chipSize: badSize,
                panelSize: badSize
            )
            assertFiniteRect(frame, "badSize=\(badSize)")
            XCTAssertTrue(validScreen.contains(NSPoint(x: frame.midX, y: frame.midY)))
        }

        // 5. Extreme finite halo coordinates that overflow subtraction/addition stay bounded in validScreen.
        let extremeHalos: [NSRect] = [
            NSRect(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude, width: 100, height: 100),
            NSRect(x: CGFloat.greatestFiniteMagnitude - 200, y: CGFloat.greatestFiniteMagnitude - 200, width: 100, height: 100),
        ]
        for extremeHalo in extremeHalos {
            let frame = OnboardingOverlay.chipFrame(
                forHalo: extremeHalo,
                in: validScreen,
                chipSize: chipSize,
                panelSize: panelSize
            )
            assertFiniteRect(frame, "extremeHalo=\(extremeHalo)")
            let chip = chipBounds(fromPanelFrame: frame)
            XCTAssertGreaterThanOrEqual(chip.minX, validScreen.minX + 8 - accuracy)
            XCTAssertLessThanOrEqual(chip.maxX, validScreen.maxX - 8 + accuracy)
            XCTAssertGreaterThanOrEqual(chip.minY, validScreen.minY + 8 - accuracy)
            XCTAssertLessThanOrEqual(chip.maxY, validScreen.maxY - 8 + accuracy)
        }
    }
}
