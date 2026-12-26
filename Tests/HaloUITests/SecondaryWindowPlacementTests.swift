import AppKit
import XCTest
@testable import HaloUI

final class SecondaryWindowPlacementTests: XCTestCase {
    // MARK: - fittedFrame: display size matrix

    func test_fittedFrame_1280x800_fitsSettingsStudioPracticeAndPinPickerWithoutClipping() {
        // Typical 1280×800 MacBook visibleFrame (25pt menu bar + 40pt Dock)
        let visible = CGRect(x: 0, y: 40, width: 1280, height: 735)

        // Settings: 960×760 preferred, 900×640 min, fullSizeContentView (0 chrome)
        let settings = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 960, height: 760),
            minContentSize: CGSize(width: 900, height: 640),
            chromeSize: .zero,
            in: visible,
            margin: 16
        )
        assertContained(settings, in: visible)
        XCTAssertEqual(settings.width, 960)
        XCTAssertEqual(settings.height, 703) // 735 - 32
        XCTAssertEqual(settings.minY, visible.minY + 16)
        XCTAssertEqual(settings.maxY, visible.maxY - 16)

        // Studio: 1140×760 preferred, 900×600 min, 28pt titlebar chrome
        let studio = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 1140, height: 760),
            minContentSize: CGSize(width: 900, height: 600),
            chromeSize: CGSize(width: 0, height: 28),
            in: visible,
            margin: 16
        )
        assertContained(studio, in: visible)
        XCTAssertEqual(studio.width, 1140)
        XCTAssertEqual(studio.height, 703) // content 675 + 28 chrome

        // Practice Arena: 640×780 preferred, 480×360 min, 28pt chrome, 12pt margin
        let practice = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 640, height: 780),
            minContentSize: CGSize(width: 480, height: 360),
            chromeSize: CGSize(width: 0, height: 28),
            in: visible,
            margin: 12
        )
        assertContained(practice, in: visible)
        XCTAssertEqual(practice.width, 640)
        XCTAssertEqual(practice.height, 711) // 735 - 24

        // Pin Picker: 560×640 preferred, 420×420 min, 28pt chrome
        let pinPicker = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 560, height: 640),
            minContentSize: CGSize(width: 420, height: 420),
            chromeSize: CGSize(width: 0, height: 28),
            in: visible,
            margin: 16
        )
        assertContained(pinPicker, in: visible)
        XCTAssertEqual(pinPicker.width, 560)
        XCTAssertEqual(pinPicker.height, 668) // 640 + 28 fits with >16pt margin
    }

    func test_fittedFrame_1440x900_preservesPreferredSizesCentered() {
        let visible = CGRect(x: 0, y: 44, width: 1440, height: 831)

        let settings = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 960, height: 760),
            minContentSize: CGSize(width: 900, height: 640),
            chromeSize: .zero,
            in: visible,
            margin: 16
        )
        assertContained(settings, in: visible)
        XCTAssertEqual(settings.size, CGSize(width: 960, height: 760))
        XCTAssertEqual(settings.midX, visible.midX, accuracy: 1)
        XCTAssertEqual(settings.midY, visible.midY, accuracy: 1)

        let studio = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 1140, height: 760),
            minContentSize: CGSize(width: 900, height: 600),
            chromeSize: CGSize(width: 0, height: 28),
            in: visible,
            margin: 16
        )
        assertContained(studio, in: visible)
        XCTAssertEqual(studio.size, CGSize(width: 1140, height: 788))
        XCTAssertEqual(studio.midX, visible.midX, accuracy: 1)
        XCTAssertEqual(studio.midY, visible.midY, accuracy: 1)
    }

    func test_fittedFrame_ultrawide_centersExactlyWithPreferredSize() {
        let visible = CGRect(x: 0, y: 60, width: 3440, height: 1355)
        let frame = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 1140, height: 760),
            minContentSize: CGSize(width: 900, height: 600),
            chromeSize: CGSize(width: 0, height: 28),
            in: visible,
            margin: 16
        )
        assertContained(frame, in: visible)
        XCTAssertEqual(frame.size, CGSize(width: 1140, height: 788))
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, visible.midY, accuracy: 1)
    }

    func test_fittedFrame_portrait900x1440_relaxesMarginToHonorMinWidthWithoutOverflow() {
        // Portrait 900×1440: width == 900 == minContentSize.width, so margin
        // relaxes horizontally to keep minWidth=900 inside visibleFrame.
        let visible = CGRect(x: 0, y: 50, width: 900, height: 1365)
        let studio = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 1140, height: 760),
            minContentSize: CGSize(width: 900, height: 600),
            chromeSize: CGSize(width: 0, height: 28),
            in: visible,
            margin: 16
        )
        assertContained(studio, in: visible)
        XCTAssertEqual(studio.width, 900)
        XCTAssertEqual(studio.height, 788)

        // Even narrower portrait (720 wide): must clamp to 720, never overflow.
        let narrow = CGRect(x: 0, y: 50, width: 720, height: 1200)
        let narrowStudio = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 1140, height: 760),
            minContentSize: CGSize(width: 900, height: 600),
            chromeSize: CGSize(width: 0, height: 28),
            in: narrow,
            margin: 16
        )
        assertContained(narrowStudio, in: narrow)
        XCTAssertEqual(narrowStudio.width, 720)
        XCTAssertEqual(narrowStudio.height, 788)
    }

    func test_fittedFrame_tinyDisplay_relaxesMarginAndNeverExceedsVisibleBounds() {
        let tiny = CGRect(x: 100, y: 200, width: 20, height: 20)
        let frame = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 960, height: 760),
            minContentSize: CGSize(width: 900, height: 640),
            chromeSize: CGSize(width: 0, height: 28),
            in: tiny,
            margin: 16
        )
        assertContained(frame, in: tiny)
        XCTAssertLessThanOrEqual(frame.width, tiny.width)
        XCTAssertLessThanOrEqual(frame.height, tiny.height)
    }

    func test_fittedFrame_secondaryMonitorNegativeAndPositiveOffsets() {
        let leftDisplay = CGRect(x: -1920, y: 38, width: 1920, height: 1017)
        let leftFrame = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 960, height: 760),
            minContentSize: CGSize(width: 900, height: 640),
            in: leftDisplay,
            margin: 16
        )
        assertContained(leftFrame, in: leftDisplay)
        XCTAssertEqual(leftFrame.midX, leftDisplay.midX, accuracy: 1)

        let rightDisplay = CGRect(x: 1440, y: 0, width: 1280, height: 740)
        let rightFrame = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: 560, height: 640),
            minContentSize: CGSize(width: 420, height: 420),
            chromeSize: CGSize(width: 0, height: 28),
            in: rightDisplay,
            margin: 16
        )
        assertContained(rightFrame, in: rightDisplay)
        XCTAssertEqual(rightFrame.midX, rightDisplay.midX, accuracy: 1)
    }

    func test_fittedFrame_nonFiniteAndDegenerateInputsStayFinite() {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 800)

        let nanInputs = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: CGSize(width: CGFloat.nan, height: CGFloat.infinity),
            minContentSize: CGSize(width: -CGFloat.infinity, height: CGFloat.nan),
            chromeSize: CGSize(width: CGFloat.nan, height: CGFloat.infinity),
            in: visible,
            margin: CGFloat.nan
        )
        assertFinite(nanInputs)
        assertContained(nanInputs, in: visible)

        for badVisible in [
            CGRect.null,
            CGRect.infinite,
            CGRect.zero,
            CGRect(x: CGFloat.nan, y: 0, width: 1000, height: 800),
            CGRect(x: 0, y: 0, width: -100, height: 800),
        ] {
            let result = SecondaryWindowPlacement.fittedFrame(
                preferredContentSize: CGSize(width: 560, height: 640),
                minContentSize: CGSize(width: 400, height: 400),
                chromeSize: CGSize(width: 0, height: 28),
                in: badVisible
            )
            assertFinite(result)
            XCTAssertEqual(result.size, CGSize(width: 560, height: 668))
        }
    }

    // MARK: - clampedFrame: display disconnect / shrink / preservation

    func test_clampedFrame_preservesAlreadyContainedWindowPosition() {
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 835)
        let userDragged = CGRect(x: 112, y: 78, width: 960, height: 760)
        let clamped = SecondaryWindowPlacement.clampedFrame(userDragged, in: visible)
        XCTAssertEqual(clamped, userDragged)
    }

    func test_clampedFrame_displayDisconnectPullsOffscreenWindowBackOnScreen() {
        let primary = CGRect(x: 0, y: 40, width: 1440, height: 835)
        let detachedRight = CGRect(x: 2200, y: 300, width: 960, height: 760)
        let clampedRight = SecondaryWindowPlacement.clampedFrame(detachedRight, in: primary)
        assertContained(clampedRight, in: primary)
        XCTAssertEqual(clampedRight.size, detachedRight.size)
        XCTAssertEqual(clampedRight.maxX, primary.maxX)

        let detachedLeftTop = CGRect(x: -1200, y: 1200, width: 960, height: 760)
        let clampedLeftTop = SecondaryWindowPlacement.clampedFrame(detachedLeftTop, in: primary)
        assertContained(clampedLeftTop, in: primary)
        XCTAssertEqual(clampedLeftTop.minX, primary.minX)
        XCTAssertEqual(clampedLeftTop.maxY, primary.maxY)
    }

    func test_clampedFrame_displayShrinkResizesOversizedWindow() {
        let compact = CGRect(x: 0, y: 40, width: 1280, height: 720)
        let largeFrom4K = CGRect(x: 100, y: 20, width: 1600, height: 900)
        let clamped = SecondaryWindowPlacement.clampedFrame(largeFrom4K, in: compact)
        assertContained(clamped, in: compact)
        XCTAssertEqual(clamped.width, compact.width)
        XCTAssertEqual(clamped.height, compact.height)
        XCTAssertEqual(clamped.origin, compact.origin)
    }

    func test_clampedFrame_marginAndNonFiniteSafety() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let edgeWindow = CGRect(x: 0, y: 0, width: 500, height: 400)
        let withMargin = SecondaryWindowPlacement.clampedFrame(edgeWindow, in: visible, margin: 16)
        XCTAssertEqual(withMargin.minX, 16)
        XCTAssertEqual(withMargin.minY, 16)

        // Tiny display smaller than 2 * margin relaxes margin instead of collapsing to 0.
        let tiny = CGRect(x: 0, y: 0, width: 20, height: 20)
        let tinyClamped = SecondaryWindowPlacement.clampedFrame(edgeWindow, in: tiny, margin: 16)
        assertContained(tinyClamped, in: tiny)
        XCTAssertEqual(tinyClamped.size, CGSize(width: 20, height: 20))

        // Non-finite window frame produces a finite rect inside visible.
        let nanFrame = CGRect(x: CGFloat.nan, y: CGFloat.infinity, width: CGFloat.nan, height: -CGFloat.infinity)
        let sanitized = SecondaryWindowPlacement.clampedFrame(nanFrame, in: visible)
        assertFinite(sanitized)
        assertContained(sanitized, in: visible)

        // Invalid visibleFrame returns valid finite frame unchanged, or .zero if frame is also invalid.
        XCTAssertEqual(SecondaryWindowPlacement.clampedFrame(edgeWindow, in: .null), edgeWindow)
        XCTAssertEqual(SecondaryWindowPlacement.clampedFrame(nanFrame, in: .null), .zero)
    }

    // MARK: - Multi-display outer edges & screen resolution

    func test_multiDisplayOuterEdges_maxXAndMaxYResolveCorrectScreenIndex() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let frames = [left, right]

        // Outer top and right edges (`maxX` / `maxY`) fail CGRect.contains
        // but succeed via SecondaryWindowPlacement's RadialPanelFrame lookup.
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: left.maxY), in: frames), 0)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: right.maxX, y: 540), in: frames), 1)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: right.maxX, y: right.maxY), in: frames), 1)
        // Shared vertical seam at x == 1440 belongs to right display via half-open contains.
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 1440, y: 450), in: frames), 1)
    }

    @MainActor
    func test_screenLookup_handlesEmptyAndLiveScreensIncludingOuterEdges() {
        XCTAssertNil(SecondaryWindowPlacement.screen(containing: CGPoint(x: 100, y: 100), screens: [], fallback: nil))

        let screens = NSScreen.screens
        guard let first = screens.first else { return }
        // Point on outer top-right corner (`maxX`, `maxY`) must still resolve a screen.
        let topRight = CGPoint(x: first.frame.maxX, y: first.frame.maxY)
        let resolved = SecondaryWindowPlacement.screen(containing: topRight, screens: [first], fallback: nil)
        XCTAssertTrue(resolved === first)

        // Non-finite point falls back to `fallback`, then `screens.first`.
        let nanFallback = SecondaryWindowPlacement.screen(
            containing: CGPoint(x: CGFloat.nan, y: CGFloat.nan),
            screens: [first],
            fallback: nil
        )
        XCTAssertTrue(nanFallback === first)
    }

    // MARK: - chromeSize

    @MainActor
    func test_chromeSize_distinguishesFullSizeContentViewAndStandardTitledChrome() {
        let fullSizeChrome = SecondaryWindowPlacement.chromeSize(
            for: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        )
        XCTAssertEqual(fullSizeChrome.width, 0)
        XCTAssertEqual(fullSizeChrome.height, 0)

        let titledChrome = SecondaryWindowPlacement.chromeSize(for: [.titled, .closable])
        XCTAssertGreaterThanOrEqual(titledChrome.width, 0)
        XCTAssertGreaterThan(titledChrome.height, 0)
    }

    // MARK: - hasVisibleSecondaryWindow (including borderless .modalPanel WelcomeOverlayPanel)

    @MainActor
    func test_hasVisibleSecondaryWindow_recognizesBorderlessModalPanelDemotedIdentifierAndExcludesAttachedChildren() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let closingTitled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let otherTitled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        // Mirrors WelcomeOverlayPanel: borderless + fullSizeContentView at .modalPanel level
        // with the explicit secondaryWindowIdentifier.
        let welcomeModalPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        welcomeModalPanel.hidesOnDeactivate = false
        welcomeModalPanel.level = .modalPanel
        welcomeModalPanel.identifier = SecondaryWindowPlacement.secondaryWindowIdentifier

        // Mirrors HaloWindow / HaloGridWindow: borderless .popUpMenu panel.
        let launcherPopup = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        launcherPopup.hidesOnDeactivate = false
        launcherPopup.level = .popUpMenu

        // Mirrors OnboardingOverlay: borderless .floating + 1 panel.
        let onboardingChip = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        onboardingChip.hidesOnDeactivate = false
        onboardingChip.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

        // Child window attached to `closingTitled` (e.g. sheet/popover/auxiliary panel).
        let attachedChild = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        defer {
            closingTitled.removeChildWindow(attachedChild)
            attachedChild.orderOut(nil)
            closingTitled.orderOut(nil)
            otherTitled.orderOut(nil)
            welcomeModalPanel.orderOut(nil)
            launcherPopup.orderOut(nil)
            onboardingChip.orderOut(nil)
        }

        // Empty list returns false.
        XCTAssertFalse(SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: closingTitled, in: []))

        // Only the closing window is visible -> false.
        closingTitled.orderFrontRegardless()
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled]
            )
        )

        // A visible child window attached to `closingTitled` must NOT keep `.regular` alive.
        closingTitled.addChildWindow(attachedChild, ordered: .above)
        attachedChild.orderFrontRegardless()
        XCTAssertTrue(attachedChild.parent === closingTitled)
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, attachedChild]
            )
        )
        closingTitled.removeChildWindow(attachedChild)
        attachedChild.orderOut(nil)

        // Launcher popup + onboarding chip alone do NOT count as secondary windows.
        launcherPopup.orderFrontRegardless()
        onboardingChip.orderFrontRegardless()
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, launcherPopup, onboardingChip]
            )
        )

        // Hidden (ordered out) borderless .modalPanel does NOT count.
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, welcomeModalPanel]
            )
        )

        // Visible borderless .modalPanel (WelcomeOverlayPanel) MUST count!
        welcomeModalPanel.orderFrontRegardless()
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, welcomeModalPanel]
            )
        )

        // Even when WelcomeOverlayPanel is temporarily demoted to `.normal` for
        // System Settings / PermissionFlow, its explicit identifier keeps `.regular` alive.
        welcomeModalPanel.level = .normal
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, welcomeModalPanel]
            )
        )
        welcomeModalPanel.level = .modalPanel

        // Excluding the welcome panel itself when no other secondary window is visible -> false.
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: welcomeModalPanel,
                in: [welcomeModalPanel, launcherPopup]
            )
        )

        // Another visible titled window counts even when welcome is excluded.
        otherTitled.orderFrontRegardless()
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: welcomeModalPanel,
                in: [welcomeModalPanel, otherTitled]
            )
        )
    }

    @MainActor
    func test_hasVisibleSecondaryWindow_excludesUtilityPanelsColorPanelAndFontPanel() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let closingTitled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let otherTitled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let secondaryTagged = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 180),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        secondaryTagged.hidesOnDeactivate = false
        secondaryTagged.identifier = SecondaryWindowPlacement.secondaryWindowIdentifier

        let utilityPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 160),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        utilityPanel.hidesOnDeactivate = false

        let colorPanel = NSColorPanel.shared
        let fontPanel = NSFontPanel.shared

        defer {
            closingTitled.orderOut(nil)
            otherTitled.orderOut(nil)
            secondaryTagged.orderOut(nil)
            utilityPanel.orderOut(nil)
            colorPanel.orderOut(nil)
            fontPanel.orderOut(nil)
        }

        closingTitled.orderFrontRegardless()
        utilityPanel.orderFrontRegardless()
        colorPanel.orderFrontRegardless()
        fontPanel.orderFrontRegardless()

        XCTAssertTrue(utilityPanel.isVisible)
        XCTAssertTrue(colorPanel.isVisible)
        XCTAssertTrue(fontPanel.isVisible)

        // System/utility panels must NOT strand Halo in `.regular` Dock policy.
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, utilityPanel]
            )
        )
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, colorPanel]
            )
        )
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, fontPanel]
            )
        )
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, utilityPanel, colorPanel, fontPanel]
            )
        )

        // Halo's own titled NSWindow and secondaryWindowIdentifier panel still count.
        otherTitled.orderFrontRegardless()
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, utilityPanel, colorPanel, fontPanel, otherTitled]
            )
        )
        otherTitled.orderOut(nil)

        secondaryTagged.orderFrontRegardless()
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, utilityPanel, colorPanel, fontPanel, secondaryTagged]
            )
        )
    }

    // MARK: - Helpers

    private func assertFinite(_ rect: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(rect.isNull, "rect must not be null", file: file, line: line)
        XCTAssertFalse(rect.isInfinite, "rect must not be infinite", file: file, line: line)
        XCTAssertTrue(rect.origin.x.isFinite, file: file, line: line)
        XCTAssertTrue(rect.origin.y.isFinite, file: file, line: line)
        XCTAssertTrue(rect.size.width.isFinite, file: file, line: line)
        XCTAssertTrue(rect.size.height.isFinite, file: file, line: line)
        XCTAssertGreaterThanOrEqual(rect.size.width, 0, file: file, line: line)
        XCTAssertGreaterThanOrEqual(rect.size.height, 0, file: file, line: line)
    }

    private func assertContained(
        _ rect: CGRect,
        in bounds: CGRect,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertFinite(rect, file: file, line: line)
        XCTAssertGreaterThanOrEqual(rect.minX, bounds.minX, "minX clipped", file: file, line: line)
        XCTAssertLessThanOrEqual(rect.maxX, bounds.maxX, "maxX clipped", file: file, line: line)
        XCTAssertGreaterThanOrEqual(rect.minY, bounds.minY, "minY clipped", file: file, line: line)
        XCTAssertLessThanOrEqual(rect.maxY, bounds.maxY, "maxY clipped", file: file, line: line)
    }
}
