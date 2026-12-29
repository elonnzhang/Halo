import AppKit
import HaloCore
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

    private final class StubHierarchyWindow: NSWindow {
        var stubIsVisible: Bool = true
        weak var stubSheetParent: NSWindow?
        weak var stubParent: NSWindow?

        override var isVisible: Bool { stubIsVisible }
        override var sheetParent: NSWindow? { stubSheetParent }
        override var parent: NSWindow? {
            get { stubParent }
            set { stubParent = newValue }
        }
    }

    @MainActor
    func test_hasVisibleSecondaryWindow_excludesNestedMultiLevelChildAndSheetAncestry() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        // 1. Real 2-level child window chain: grandchild -> child -> closing.
        let closingTitled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let child = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 140),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let grandchild = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 140, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let unrelatedSibling = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 160),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        defer {
            child.removeChildWindow(grandchild)
            closingTitled.removeChildWindow(child)
            grandchild.orderOut(nil)
            child.orderOut(nil)
            closingTitled.orderOut(nil)
            unrelatedSibling.orderOut(nil)
        }

        closingTitled.orderFrontRegardless()
        closingTitled.addChildWindow(child, ordered: .above)
        child.orderFrontRegardless()
        child.addChildWindow(grandchild, ordered: .above)
        grandchild.orderFrontRegardless()

        XCTAssertTrue(child.parent === closingTitled)
        XCTAssertTrue(grandchild.parent === child)
        XCTAssertTrue(SecondaryWindowPlacement.isAttached(grandchild, to: closingTitled))
        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, child, grandchild]
            )
        )

        // An unrelated sibling secondary window still keeps `.regular` alive.
        unrelatedSibling.orderFrontRegardless()
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, child, grandchild, unrelatedSibling]
            )
        )
        // Passing `excluding: nil` recognizes top-level visible secondary windows.
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: nil,
                in: [unrelatedSibling]
            )
        )

        // 2. Mixed 2-level and 3-level sheetParent/parent chains.
        let stubRect = NSRect(x: 0, y: 0, width: 160, height: 120)
        let sheetChild = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        sheetChild.stubSheetParent = closingTitled

        let nestedSheet = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        nestedSheet.stubSheetParent = sheetChild

        let childOfSheet = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        childOfSheet.stubParent = sheetChild

        let sheetOfChild = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        sheetOfChild.stubSheetParent = child

        let greatGrandchild = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        greatGrandchild.stubParent = nestedSheet

        XCTAssertFalse(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, child, grandchild, sheetChild, nestedSheet, childOfSheet, sheetOfChild, greatGrandchild]
            )
        )
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, sheetChild, nestedSheet, greatGrandchild, unrelatedSibling]
            )
        )

        // 3. Guard against parent/sheetParent cycles without hanging.
        let cycleA = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let cycleB = StubHierarchyWindow(
            contentRect: stubRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        cycleA.stubParent = cycleB
        cycleB.stubSheetParent = cycleA
        XCTAssertFalse(SecondaryWindowPlacement.isAttached(cycleA, to: closingTitled))
        XCTAssertTrue(
            SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: closingTitled,
                in: [closingTitled, cycleA, cycleB]
            )
        )
    }

    @MainActor
    func test_hasVisibleSecondaryWindow_miniaturizedWindowDoesNotBlockArcActivationYieldWhenExcluded() {
        let miniaturizedSettings = StubClampWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        miniaturizedSettings.stubIsVisible = false
        miniaturizedSettings.stubIsMiniaturized = true

        // Dock-minimized secondary window still counts under `includeMiniaturized: true` (Dock policy),
        // but must NOT count under `includeMiniaturized: false` (focus yield).
        let hasWhenIncludingMiniaturized = SecondaryWindowPlacement.hasVisibleSecondaryWindow(
            excluding: nil,
            in: [miniaturizedSettings],
            includeMiniaturized: true
        )
        XCTAssertTrue(hasWhenIncludingMiniaturized)

        let hasWhenExcludingMiniaturized = SecondaryWindowPlacement.hasVisibleSecondaryWindow(
            excluding: nil,
            in: [miniaturizedSettings],
            includeMiniaturized: false
        )
        XCTAssertFalse(hasWhenExcludingMiniaturized)

        // Action Arc quit/hide on the summon-origin app must yield Halo activation
        // when the only secondary window is miniaturized in the Dock.
        for chip: ArcChip in [.builtin(.quit), .builtin(.hide)] {
            XCTAssertTrue(
                ArcExecutor.shouldYieldHaloActivation(
                    for: chip,
                    outcome: .executed,
                    restorePreviousFront: false,
                    hasVisibleSecondaryWindow: hasWhenExcludingMiniaturized
                ),
                "Miniaturized secondary window must not block NSApp.hide(nil) yield for \(chip)"
            )
            XCTAssertFalse(
                ArcExecutor.shouldYieldHaloActivation(
                    for: chip,
                    outcome: .executed,
                    restorePreviousFront: false,
                    hasVisibleSecondaryWindow: hasWhenIncludingMiniaturized
                ),
                "Default includeMiniaturized:true would have blocked yield for \(chip)"
            )
        }

        // If another secondary window is genuinely visible on screen alongside the miniaturized one,
        // `includeMiniaturized: false` still detects it and suppresses yielding activation.
        let visibleStudio = StubClampWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        visibleStudio.stubIsVisible = true
        visibleStudio.stubIsMiniaturized = false

        let hasVisibleAlongsideMiniaturized = SecondaryWindowPlacement.hasVisibleSecondaryWindow(
            excluding: nil,
            in: [miniaturizedSettings, visibleStudio],
            includeMiniaturized: false
        )
        XCTAssertTrue(hasVisibleAlongsideMiniaturized)
        XCTAssertFalse(
            ArcExecutor.shouldYieldHaloActivation(
                for: .builtin(.quit),
                outcome: .executed,
                restorePreviousFront: false,
                hasVisibleSecondaryWindow: hasVisibleAlongsideMiniaturized
            )
        )
    }

    // MARK: - clampedContentMinSize

    func test_clampedContentMinSize_preservesShrinksRestoresAndGuardsNonFiniteInputs() {
        let defaultMin = CGSize(width: 900, height: 640)
        let titledChrome = CGSize(width: 0, height: 28)

        // Normal display: clamped frame has plenty of room -> default min preserved.
        let normal = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: defaultMin,
            clampedFrameSize: CGSize(width: 1140, height: 788),
            chromeSize: titledChrome
        )
        XCTAssertEqual(normal, defaultMin)

        // Compact display: shrinks min size to fit inside clamped frame minus chrome.
        let compact = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: defaultMin,
            clampedFrameSize: CGSize(width: 800, height: 600),
            chromeSize: titledChrome
        )
        XCTAssertEqual(compact, CGSize(width: 800, height: 572))

        // Larger display again: restores default min size cleanly.
        let restored = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: defaultMin,
            clampedFrameSize: CGSize(width: 1400, height: 900),
            chromeSize: titledChrome
        )
        XCTAssertEqual(restored, defaultMin)

        // Frame smaller than chrome clamps safely to >= 1pt.
        let tiny = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: defaultMin,
            clampedFrameSize: CGSize(width: 10, height: 12),
            chromeSize: titledChrome
        )
        XCTAssertEqual(tiny, CGSize(width: 10, height: 1))

        // Non-finite and negative inputs always yield finite positive dimensions >= 1pt.
        let nonFiniteCases: [(CGSize, CGSize, CGSize)] = [
            (
                CGSize(width: CGFloat.nan, height: CGFloat.infinity),
                CGSize(width: 960, height: 760),
                CGSize(width: 0, height: 28)
            ),
            (
                CGSize(width: -100, height: 0),
                CGSize(width: 960, height: 760),
                CGSize(width: 0, height: 0)
            ),
            (
                defaultMin,
                CGSize(width: CGFloat.nan, height: -50),
                CGSize(width: -10, height: CGFloat.infinity)
            ),
            (
                defaultMin,
                CGSize(width: 500, height: 400),
                CGSize(width: CGFloat.nan, height: -20)
            ),
        ]
        for (minSize, frameSize, chrome) in nonFiniteCases {
            let result = SecondaryWindowPlacement.clampedContentMinSize(
                defaultMinContentSize: minSize,
                clampedFrameSize: frameSize,
                chromeSize: chrome
            )
            XCTAssertTrue(result.width.isFinite && result.width >= 1, "Invalid width: \(result)")
            XCTAssertTrue(result.height.isFinite && result.height >= 1, "Invalid height: \(result)")
        }
    }

    func test_practiceAndPinPicker_fittedFrameAndClampedContentMinSizeRoundTripAcrossDisplays() {
        let titledChrome = CGSize(width: 0, height: 28)
        let compactVisible = CGRect(x: 0, y: 40, width: 1280, height: 700)
        let tightVisible = CGRect(x: 0, y: 40, width: 380, height: 340)
        let desktopVisible = CGRect(x: 0, y: 60, width: 2560, height: 1355)

        // Practice Arena: preferred 640×780, min 480×360, margin 12
        let practicePreferred = CGSize(width: 640, height: 780)
        let practiceMin = CGSize(width: 480, height: 360)

        let practiceCompact = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: practicePreferred,
            minContentSize: practiceMin,
            chromeSize: titledChrome,
            in: compactVisible,
            margin: 12
        )
        let practiceCompactMin = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: practiceMin,
            clampedFrameSize: practiceCompact.size,
            chromeSize: titledChrome
        )
        assertContained(practiceCompact, in: compactVisible)
        XCTAssertEqual(practiceCompact.size, CGSize(width: 640, height: 676)) // 700 - 24
        XCTAssertEqual(practiceCompactMin, practiceMin)
        XCTAssertLessThanOrEqual(practiceCompactMin.width + titledChrome.width, practiceCompact.width)
        XCTAssertLessThanOrEqual(practiceCompactMin.height + titledChrome.height, practiceCompact.height)

        let practiceTight = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: practicePreferred,
            minContentSize: practiceMin,
            chromeSize: titledChrome,
            in: tightVisible,
            margin: 12
        )
        let practiceTightMin = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: practiceMin,
            clampedFrameSize: practiceTight.size,
            chromeSize: titledChrome
        )
        assertContained(practiceTight, in: tightVisible)
        XCTAssertEqual(practiceTight.size, CGSize(width: 380, height: 340))
        XCTAssertEqual(practiceTightMin, CGSize(width: 380, height: 312))
        XCTAssertLessThanOrEqual(practiceTightMin.width + titledChrome.width, practiceTight.width)
        XCTAssertLessThanOrEqual(practiceTightMin.height + titledChrome.height, practiceTight.height)

        let practiceDesktop = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: practicePreferred,
            minContentSize: practiceMin,
            chromeSize: titledChrome,
            in: desktopVisible,
            margin: 12
        )
        let practiceDesktopMin = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: practiceMin,
            clampedFrameSize: practiceDesktop.size,
            chromeSize: titledChrome
        )
        assertContained(practiceDesktop, in: desktopVisible)
        XCTAssertEqual(practiceDesktop.size, CGSize(width: 640, height: 808)) // 780 + 28
        XCTAssertEqual(practiceDesktopMin, practiceMin)

        // Pin Picker: preferred 560×640, min 420×420, margin 16
        let pinPreferred = CGSize(width: 560, height: 640)
        let pinMin = CGSize(width: 420, height: 420)

        let pinCompact = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: pinPreferred,
            minContentSize: pinMin,
            chromeSize: titledChrome,
            in: compactVisible,
            margin: 16
        )
        let pinCompactMin = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: pinMin,
            clampedFrameSize: pinCompact.size,
            chromeSize: titledChrome
        )
        assertContained(pinCompact, in: compactVisible)
        XCTAssertEqual(pinCompact.size, CGSize(width: 560, height: 668)) // 640 + 28 fits inside 700 - 32
        XCTAssertEqual(pinCompactMin, pinMin)
        XCTAssertLessThanOrEqual(pinCompactMin.width + titledChrome.width, pinCompact.width)
        XCTAssertLessThanOrEqual(pinCompactMin.height + titledChrome.height, pinCompact.height)

        let pinTight = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: pinPreferred,
            minContentSize: pinMin,
            chromeSize: titledChrome,
            in: tightVisible,
            margin: 16
        )
        let pinTightMin = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: pinMin,
            clampedFrameSize: pinTight.size,
            chromeSize: titledChrome
        )
        assertContained(pinTight, in: tightVisible)
        XCTAssertEqual(pinTight.size, CGSize(width: 380, height: 340))
        XCTAssertEqual(pinTightMin, CGSize(width: 380, height: 312))
        XCTAssertLessThanOrEqual(pinTightMin.width + titledChrome.width, pinTight.width)
        XCTAssertLessThanOrEqual(pinTightMin.height + titledChrome.height, pinTight.height)

        let pinDesktop = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: pinPreferred,
            minContentSize: pinMin,
            chromeSize: titledChrome,
            in: desktopVisible,
            margin: 16
        )
        let pinDesktopMin = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: pinMin,
            clampedFrameSize: pinDesktop.size,
            chromeSize: titledChrome
        )
        assertContained(pinDesktop, in: desktopVisible)
        XCTAssertEqual(pinDesktop.size, CGSize(width: 560, height: 668))
        XCTAssertEqual(pinDesktopMin, pinMin)
    }

    // MARK: - clampWindowToVisibleScreen

    private final class StubClampWindow: NSWindow {
        var stubIsVisible: Bool?
        var stubIsMiniaturized: Bool?
        var stubStyleMask: NSWindow.StyleMask?

        override var isVisible: Bool {
            stubIsVisible ?? super.isVisible
        }

        override var isMiniaturized: Bool {
            stubIsMiniaturized ?? super.isMiniaturized
        }

        override var styleMask: NSWindow.StyleMask {
            get { stubStyleMask ?? super.styleMask }
            set {
                stubStyleMask = nil
                super.styleMask = newValue
            }
        }
    }

    @MainActor
    func test_clampWindowToVisibleScreen_skipsHiddenFullscreenAndMiniaturizedAndClampsVisibleWindow() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let offscreenOrigin = NSPoint(x: 50_000, y: 50_000)
        let initialMin = NSSize(width: 900, height: 640)

        // 1. Non-visible window is skipped cleanly.
        let hiddenWindow = StubClampWindow(
            contentRect: NSRect(origin: offscreenOrigin, size: NSSize(width: 600, height: 500)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        hiddenWindow.contentMinSize = initialMin
        let hiddenInitialFrame = hiddenWindow.frame
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            hiddenWindow,
            defaultMinContentSize: CGSize(width: 400, height: 400),
            margin: 12
        )
        XCTAssertEqual(hiddenWindow.frame, hiddenInitialFrame)
        XCTAssertEqual(hiddenWindow.contentMinSize, initialMin)

        // 2. Fullscreen window is skipped cleanly.
        let fullscreenWindow = StubClampWindow(
            contentRect: NSRect(origin: offscreenOrigin, size: NSSize(width: 600, height: 500)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        fullscreenWindow.stubIsVisible = true
        fullscreenWindow.stubStyleMask = [.titled, .closable, .resizable, .fullScreen]
        fullscreenWindow.contentMinSize = initialMin
        let fullscreenInitialFrame = fullscreenWindow.frame
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            fullscreenWindow,
            defaultMinContentSize: CGSize(width: 400, height: 400),
            margin: 12
        )
        XCTAssertEqual(fullscreenWindow.frame, fullscreenInitialFrame)
        XCTAssertEqual(fullscreenWindow.contentMinSize, initialMin)

        // 3. Miniaturized window is skipped cleanly.
        let miniaturizedWindow = StubClampWindow(
            contentRect: NSRect(origin: offscreenOrigin, size: NSSize(width: 600, height: 500)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        miniaturizedWindow.stubIsVisible = true
        miniaturizedWindow.stubIsMiniaturized = true
        miniaturizedWindow.contentMinSize = initialMin
        let miniaturizedInitialFrame = miniaturizedWindow.frame
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            miniaturizedWindow,
            defaultMinContentSize: CGSize(width: 400, height: 400),
            margin: 12
        )
        XCTAssertEqual(miniaturizedWindow.frame, miniaturizedInitialFrame)
        XCTAssertEqual(miniaturizedWindow.contentMinSize, initialMin)

        // 4. Visible offscreen/oversized window is clamped inside its display's visibleFrame.
        guard let fallbackScreen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = fallbackScreen.visibleFrame
        let oversized = NSSize(width: visible.width + 400, height: visible.height + 300)
        let liveWindow = NSWindow(
            contentRect: NSRect(origin: offscreenOrigin, size: oversized),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        liveWindow.contentMinSize = NSSize(width: visible.width + 200, height: visible.height + 200)
        defer { liveWindow.orderOut(nil) }

        liveWindow.orderFrontRegardless()
        XCTAssertTrue(liveWindow.isVisible)

        let defaultMin = CGSize(width: visible.width + 200, height: visible.height + 200)
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            liveWindow,
            defaultMinContentSize: defaultMin
        )

        let targetScreen = liveWindow.screen ?? fallbackScreen
        let targetVisible = targetScreen.visibleFrame
        assertContained(liveWindow.frame, in: targetVisible)
        XCTAssertLessThanOrEqual(liveWindow.contentMinSize.width, targetVisible.width)
        XCTAssertLessThanOrEqual(liveWindow.contentMinSize.height, targetVisible.height)

        // 5. Window snapped to or filling visibleFrame keeps its exact frame unchanged under default margin (0).
        let chrome = SecondaryWindowPlacement.chromeSize(for: liveWindow.styleMask)
        let reasonableMin = CGSize(
            width: min(400, max(1, targetVisible.width - chrome.width)),
            height: min(300, max(1, targetVisible.height - chrome.height))
        )
        liveWindow.contentMinSize = reasonableMin
        let tiledFrame = NSRect(
            x: targetVisible.minX,
            y: targetVisible.minY,
            width: targetVisible.width,
            height: targetVisible.height
        )
        liveWindow.setFrame(tiledFrame, display: false)
        let snappedBefore = liveWindow.frame
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            liveWindow,
            defaultMinContentSize: reasonableMin
        )
        XCTAssertEqual(liveWindow.frame, snappedBefore)
        XCTAssertEqual(liveWindow.contentMinSize, reasonableMin)

        // 6. Previously shrunk window moving to a larger display restores defaultMinContentSize
        // and expands frame to accommodate it without exceeding visibleFrame.
        let restoreMin = CGSize(
            width: min(500, max(1, targetVisible.width - chrome.width)),
            height: min(360, max(1, targetVisible.height - chrome.height))
        )
        if restoreMin.width >= 260 && restoreMin.height >= 200 {
            let shrunkMin = NSSize(width: restoreMin.width - 120, height: restoreMin.height - 100)
            liveWindow.contentMinSize = shrunkMin
            liveWindow.setFrame(
                NSRect(
                    x: targetVisible.maxX - shrunkMin.width,
                    y: targetVisible.maxY - (shrunkMin.height + chrome.height),
                    width: shrunkMin.width,
                    height: shrunkMin.height + chrome.height
                ),
                display: false
            )
            SecondaryWindowPlacement.clampWindowToVisibleScreen(
                liveWindow,
                defaultMinContentSize: restoreMin
            )
            XCTAssertEqual(liveWindow.contentMinSize.width, restoreMin.width, accuracy: 0.5)
            XCTAssertEqual(liveWindow.contentMinSize.height, restoreMin.height, accuracy: 0.5)
            assertContained(liveWindow.frame, in: targetVisible)
            XCTAssertGreaterThanOrEqual(liveWindow.frame.width + 0.5, restoreMin.width + chrome.width)
            XCTAssertGreaterThanOrEqual(liveWindow.frame.height + 0.5, restoreMin.height + chrome.height)
        }
    }

    // MARK: - SettingsFocusTransitionPolicy

    func test_settingsFocusTransitionPolicy_fullTruthTable() {
        for hasPendingSection in [false, true] {
            for hasPendingShowShortcuts in [false, true] {
                for isShowingShortcuts in [false, true] {
                    for canPresentModal in [false, true] {
                        let decision = SettingsFocusTransitionPolicy.resolve(
                            hasPendingSection: hasPendingSection,
                            hasPendingShowShortcuts: hasPendingShowShortcuts,
                            isShowingShortcuts: isShowingShortcuts,
                            canPresentModal: canPresentModal
                        )
                        if hasPendingSection {
                            // External section jump always wins and dismisses shortcuts if open.
                            XCTAssertEqual(decision.shouldDismissShortcuts, isShowingShortcuts)
                            XCTAssertFalse(decision.shouldPresentShortcuts)
                        } else if hasPendingShowShortcuts {
                            XCTAssertFalse(decision.shouldDismissShortcuts)
                            XCTAssertEqual(decision.shouldPresentShortcuts, !isShowingShortcuts && canPresentModal)
                        } else {
                            XCTAssertFalse(decision.shouldDismissShortcuts)
                            XCTAssertFalse(decision.shouldPresentShortcuts)
                        }
                        // Never simultaneously dismiss and present in one transition.
                        XCTAssertFalse(decision.shouldDismissShortcuts && decision.shouldPresentShortcuts)
                    }
                }
            }
        }
    }

    // MARK: - StudioWindowLifecyclePolicy

    func test_studioWindowLifecyclePolicy_allHelpersTruthTables() {
        // shouldRepositionOnShow
        XCTAssertTrue(StudioWindowLifecyclePolicy.shouldRepositionOnShow(isFullScreen: false))
        XCTAssertFalse(StudioWindowLifecyclePolicy.shouldRepositionOnShow(isFullScreen: true))

        // canCloseWindow (default isSaving: false and full 2x2 matrix)
        XCTAssertTrue(StudioWindowLifecyclePolicy.canCloseWindow(isPresentingModalPanel: false))
        XCTAssertFalse(StudioWindowLifecyclePolicy.canCloseWindow(isPresentingModalPanel: true))
        for isSaving in [false, true] {
            for isPresentingModalPanel in [false, true] {
                XCTAssertEqual(
                    StudioWindowLifecyclePolicy.canCloseWindow(
                        isSaving: isSaving,
                        isPresentingModalPanel: isPresentingModalPanel
                    ),
                    !isSaving && !isPresentingModalPanel
                )
            }
        }

        // canCancelGeneration
        XCTAssertFalse(StudioWindowLifecyclePolicy.canCancelGeneration(isGenerating: false))
        XCTAssertTrue(StudioWindowLifecyclePolicy.canCancelGeneration(isGenerating: true))

        // canPresentModalPanel (2x2 truth table)
        for isPresentingModalPanel in [false, true] {
            for hasActiveModalWindow in [false, true] {
                XCTAssertEqual(
                    StudioWindowLifecyclePolicy.canPresentModalPanel(
                        isPresentingModalPanel: isPresentingModalPanel,
                        hasActiveModalWindow: hasActiveModalWindow
                    ),
                    !isPresentingModalPanel && !hasActiveModalWindow
                )
            }
        }

        // shouldDismissColorPanelOnClose (always true even when another secondary window stays open)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnClose(
                hasOtherVisibleSecondaryWindow: false
            )
        )
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnClose(
                hasOtherVisibleSecondaryWindow: true
            )
        )

        // shouldDismissColorPanelOnImmersiveChange
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnImmersiveChange(isImmersive: true)
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnImmersiveChange(isImmersive: false)
        )

        // shouldDismissColorPanelOnGradientEndVisibilityChange
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnGradientEndVisibilityChange(
                usesGradientEndColor: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnGradientEndVisibilityChange(
                usesGradientEndColor: true
            )
        )

        // widgetMoveGestureKey
        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)
        let agentsKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: false)
        XCTAssertEqual(clockKey, "move-widget-clock")
        XCTAssertEqual(agentsKey, "move-widget-agents")
        XCTAssertFalse(clockKey.isEmpty)
        XCTAssertFalse(agentsKey.isEmpty)
        XCTAssertNotEqual(clockKey, agentsKey)

        // shouldRunWidgetClockTimer (default arg + exhaustive 4-combination truth table)
        XCTAssertFalse(StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(isWindowOpen: false))
        XCTAssertTrue(StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(isWindowOpen: true))

        // shouldReleaseDecodedArtworkOnClose
        XCTAssertTrue(StudioWindowLifecyclePolicy.shouldReleaseDecodedArtworkOnClose())
    }

    func test_studioWindowLifecyclePolicy_miniaturizeIdleSuspensionTruthTables() {
        let cases: [(isWindowOpen: Bool, isMiniaturized: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  false),
            (true,  false, true),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isWindowOpen ? 2 : 0) | (c.isMiniaturized ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(
                    isWindowOpen: c.isWindowOpen,
                    isMiniaturized: c.isMiniaturized
                ),
                c.expected,
                "shouldRunWidgetClockTimer mismatch for isWindowOpen=\(c.isWindowOpen) isMiniaturized=\(c.isMiniaturized)"
            )
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                    isWindowOpen: c.isWindowOpen,
                    isMiniaturized: c.isMiniaturized
                ),
                c.expected,
                "shouldProcessLiveRefresh mismatch for isWindowOpen=\(c.isWindowOpen) isMiniaturized=\(c.isMiniaturized)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    func test_studioWindowLifecyclePolicy_systemSuspendZeroWakeupTruthTables() {
        // Default arguments stay backward compatible (isMiniaturized = false, isSystemSuspended = false)
        XCTAssertFalse(StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(isWindowOpen: false))
        XCTAssertTrue(StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(isWindowOpen: true))
        XCTAssertFalse(StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(isWindowOpen: false))
        XCTAssertTrue(StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(isWindowOpen: true))

        // Exhaustive 8-combination truth tables for shouldRunWidgetClockTimer and shouldProcessLiveRefresh
        var seen = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0) | (isMiniaturized ? 2 : 0) | (isSystemSuspended ? 1 : 0)
                    seen.insert(mask)
                    let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    XCTAssertEqual(
                        StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "shouldRunWidgetClockTimer mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                    XCTAssertEqual(
                        StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "shouldProcessLiveRefresh mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_studioWindowLifecyclePolicy_toolSheetAndProfileFilePanelTruthTables() {
        // canDismissToolSheet (2x2 = 4 combinations)
        var dismissCases = 0
        for isGenerating in [false, true] {
            for isPresentingModalPanel in [false, true] {
                dismissCases += 1
                let expected = !isGenerating && !isPresentingModalPanel
                XCTAssertEqual(
                    StudioWindowLifecyclePolicy.canDismissToolSheet(
                        isGenerating: isGenerating,
                        isPresentingModalPanel: isPresentingModalPanel
                    ),
                    expected,
                    "Mismatch for isGenerating=\(isGenerating) isPresentingModalPanel=\(isPresentingModalPanel)"
                )
            }
        }
        XCTAssertEqual(dismissCases, 4)

        // canEditToolSheetControls (2x2 = 4 combinations)
        var editControlsCases = 0
        for isGenerating in [false, true] {
            for isPresentingModalPanel in [false, true] {
                editControlsCases += 1
                let expected = !isGenerating && !isPresentingModalPanel
                XCTAssertEqual(
                    StudioWindowLifecyclePolicy.canEditToolSheetControls(
                        isGenerating: isGenerating,
                        isPresentingModalPanel: isPresentingModalPanel
                    ),
                    expected,
                    "canEditToolSheetControls mismatch for isGenerating=\(isGenerating) isPresentingModalPanel=\(isPresentingModalPanel)"
                )
            }
        }
        XCTAssertEqual(editControlsCases, 4)

        // canHandleToolSheetEscape (2x2 = 4 combinations)
        var escapeCases = 0
        for isGenerating in [false, true] {
            for isPresentingModalPanel in [false, true] {
                escapeCases += 1
                let expected = !isPresentingModalPanel
                XCTAssertEqual(
                    StudioWindowLifecyclePolicy.canHandleToolSheetEscape(
                        isGenerating: isGenerating,
                        isPresentingModalPanel: isPresentingModalPanel
                    ),
                    expected,
                    "canHandleToolSheetEscape mismatch for isGenerating=\(isGenerating) isPresentingModalPanel=\(isPresentingModalPanel)"
                )
            }
        }
        XCTAssertEqual(escapeCases, 4)

        // canRunToolFilePicker (2x2x2 = 8 combinations)
        var pickerStartCases = 0
        for isGenerating in [false, true] {
            for isPresentingModalPanel in [false, true] {
                for hasActiveModalWindow in [false, true] {
                    pickerStartCases += 1
                    let expected = !isGenerating && !isPresentingModalPanel && !hasActiveModalWindow
                    XCTAssertEqual(
                        StudioWindowLifecyclePolicy.canRunToolFilePicker(
                            isGenerating: isGenerating,
                            isPresentingModalPanel: isPresentingModalPanel,
                            hasActiveModalWindow: hasActiveModalWindow
                        ),
                        expected,
                        "Mismatch for isGenerating=\(isGenerating) isPresentingModalPanel=\(isPresentingModalPanel) hasActiveModalWindow=\(hasActiveModalWindow)"
                    )
                }
            }
        }
        XCTAssertEqual(pickerStartCases, 8)

        // shouldApplyToolFilePickerResult (2x2x2 = 8 combinations)
        var pickerApplyCases = 0
        for isWindowOpen in [false, true] {
            for isToolSheetPresented in [false, true] {
                for isGenerating in [false, true] {
                    pickerApplyCases += 1
                    let expected = isWindowOpen && isToolSheetPresented && !isGenerating
                    XCTAssertEqual(
                        StudioWindowLifecyclePolicy.shouldApplyToolFilePickerResult(
                            isWindowOpen: isWindowOpen,
                            isToolSheetPresented: isToolSheetPresented,
                            isGenerating: isGenerating
                        ),
                        expected,
                        "Mismatch for isWindowOpen=\(isWindowOpen) isToolSheetPresented=\(isToolSheetPresented) isGenerating=\(isGenerating)"
                    )
                }
            }
        }
        XCTAssertEqual(pickerApplyCases, 8)

        // shouldContinueAfterProfileFilePanel (2x2x2x2 = 16 combinations)
        var profilePanelCases = 0
        for isWindowOpen in [false, true] {
            for isSameProfile in [false, true] {
                for profileExists in [false, true] {
                    for isSameEpoch in [false, true] {
                        profilePanelCases += 1
                        let expected = isWindowOpen && isSameProfile && profileExists && isSameEpoch
                        XCTAssertEqual(
                            StudioWindowLifecyclePolicy.shouldContinueAfterProfileFilePanel(
                                isWindowOpen: isWindowOpen,
                                isSameProfile: isSameProfile,
                                profileExists: profileExists,
                                isSameEpoch: isSameEpoch
                            ),
                            expected,
                            "Mismatch for isWindowOpen=\(isWindowOpen) isSameProfile=\(isSameProfile) profileExists=\(profileExists) isSameEpoch=\(isSameEpoch)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(profilePanelCases, 16)
    }

    @MainActor
    func test_studioWindowLifecyclePolicy_dismissSharedColorPanelIfVisible_ordersOutWhenVisible() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let panel = NSColorPanel.shared
        defer { panel.orderOut(nil) }

        panel.orderFrontRegardless()
        XCTAssertTrue(NSColorPanel.sharedColorPanelExists)
        XCTAssertTrue(panel.isVisible)

        StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        XCTAssertFalse(panel.isVisible)

        // Calling again while already hidden stays a clean no-op.
        StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        XCTAssertFalse(panel.isVisible)
    }

    // MARK: - ModalAlertPresentationPolicy

    func test_modalAlertPresentationPolicy_allCombinations() {
        for isPresentingSavePanel in [false, true] {
            for hasActiveModalWindow in [false, true] {
                let expected = !isPresentingSavePanel && !hasActiveModalWindow
                XCTAssertEqual(
                    ModalAlertPresentationPolicy.canPresentSavePanel(
                        isPresentingSavePanel: isPresentingSavePanel,
                        hasActiveModalWindow: hasActiveModalWindow
                    ),
                    expected
                )
                XCTAssertEqual(
                    ModalAlertPresentationPolicy.shouldPresentModalAlert(
                        isPresentingSavePanel: isPresentingSavePanel,
                        hasActiveModalWindow: hasActiveModalWindow
                    ),
                    expected
                )
                for isSheetVisible in [false, true] {
                    XCTAssertEqual(
                        ModalAlertPresentationPolicy.shouldPresentModalAlert(
                            isSheetVisible: isSheetVisible,
                            isPresentingSavePanel: isPresentingSavePanel,
                            hasActiveModalWindow: hasActiveModalWindow
                        ),
                        isSheetVisible && expected,
                        "Mismatch for isSheetVisible=\(isSheetVisible) isPresentingSavePanel=\(isPresentingSavePanel) hasActiveModalWindow=\(hasActiveModalWindow)"
                    )
                }
            }
        }
    }

    func test_modalAlertPresentationPolicy_actionEditorSheetHelpersTruthTables() {
        // shouldApplyModalPickerResult (2x2 = 4 combinations)
        var pickerResultCases = 0
        for isSheetVisible in [false, true] {
            for hasFinished in [false, true] {
                pickerResultCases += 1
                let expected = isSheetVisible && !hasFinished
                XCTAssertEqual(
                    ModalAlertPresentationPolicy.shouldApplyModalPickerResult(
                        isSheetVisible: isSheetVisible,
                        hasFinished: hasFinished
                    ),
                    expected,
                    "Mismatch for isSheetVisible=\(isSheetVisible) hasFinished=\(hasFinished)"
                )
            }
        }
        XCTAssertEqual(pickerResultCases, 4)

        // shouldApplyDeferredInitialFocus (2x2x2x2 = 16 combinations)
        var deferredFocusCases = 0
        for isSheetVisible in [false, true] {
            for hasFinished in [false, true] {
                for isPresentingModalPanel in [false, true] {
                    for hasCurrentFocus in [false, true] {
                        deferredFocusCases += 1
                        let expected = isSheetVisible && !hasFinished && !isPresentingModalPanel && !hasCurrentFocus
                        XCTAssertEqual(
                            ModalAlertPresentationPolicy.shouldApplyDeferredInitialFocus(
                                isSheetVisible: isSheetVisible,
                                hasFinished: hasFinished,
                                isPresentingModalPanel: isPresentingModalPanel,
                                hasCurrentFocus: hasCurrentFocus
                            ),
                            expected,
                            "Mismatch for isSheetVisible=\(isSheetVisible) hasFinished=\(hasFinished) isPresentingModalPanel=\(isPresentingModalPanel) hasCurrentFocus=\(hasCurrentFocus)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(deferredFocusCases, 16)

        // canRunSheetAction (2x2x2 = 8 combinations)
        var sheetActionCases = 0
        for hasFinished in [false, true] {
            for isBusy in [false, true] {
                for isPresentingModalPanel in [false, true] {
                    sheetActionCases += 1
                    let expected = !hasFinished && !isBusy && !isPresentingModalPanel
                    XCTAssertEqual(
                        ModalAlertPresentationPolicy.canRunSheetAction(
                            hasFinished: hasFinished,
                            isBusy: isBusy,
                            isPresentingModalPanel: isPresentingModalPanel
                        ),
                        expected,
                        "Mismatch for hasFinished=\(hasFinished) isBusy=\(isBusy) isPresentingModalPanel=\(isPresentingModalPanel)"
                    )
                }
            }
        }
        XCTAssertEqual(sheetActionCases, 8)
    }

    // MARK: - SettingsModalPresentationPolicy

    func test_settingsModalPresentationPolicy_canPresentLocalModal_fullTruthTable() {
        // Default `isBusy: false` parameter path
        XCTAssertTrue(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                canPresentSettingsModal: true
            )
        )
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: true,
                canPresentSettingsModal: true
            )
        )
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                canPresentSettingsModal: false
            )
        )

        // Exhaustive 8-case truth table
        var casesChecked = 0
        for hasLocalModal in [false, true] {
            for isBusy in [false, true] {
                for canPresentSettingsModal in [false, true] {
                    casesChecked += 1
                    let expected = !hasLocalModal && !isBusy && canPresentSettingsModal
                    XCTAssertEqual(
                        SettingsModalPresentationPolicy.canPresentLocalModal(
                            hasLocalModal: hasLocalModal,
                            isBusy: isBusy,
                            canPresentSettingsModal: canPresentSettingsModal
                        ),
                        expected,
                        "Mismatch for hasLocalModal=\(hasLocalModal), isBusy=\(isBusy), canPresentSettingsModal=\(canPresentSettingsModal)"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_settingsModalPresentationPolicy_whitelistTabModalGates() {
        // Gate 1: "Add app…" button (isBusy: false)
        // Allowed when no local or external Settings modal is active.
        XCTAssertTrue(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: false,
                canPresentSettingsModal: true
            )
        )
        // Blocked when another Settings modal (e.g. KeyboardShortcutsSheet / open panel) is active,
        // even though WhitelistTab has no local modal open.
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: false,
                canPresentSettingsModal: false
            )
        )
        // Blocked when a local WhitelistTab modal is already presented.
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: true,
                isBusy: false,
                canPresentSettingsModal: true
            )
        )

        // Gate 2: "Apply recommended" pre-scan start (isBusy: isScanningRecommended)
        // Allowed only when idle and neither local nor external Settings modal is active.
        XCTAssertTrue(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: false,
                canPresentSettingsModal: true
            )
        )
        // Blocked during an in-flight scan.
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: true,
                canPresentSettingsModal: true
            )
        )
        // Blocked when an external Settings modal is active, avoiding a wasted detached scan.
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: false,
                canPresentSettingsModal: false
            )
        )

        // Gate 3: "Apply recommended" post-await confirmation alert (isBusy: false)
        // Allowed if Settings remained modal-free during the detached scan.
        XCTAssertTrue(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: false,
                canPresentSettingsModal: true
            )
        )
        // Blocked if an external Settings modal appeared while awaiting the scan.
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: false,
                isBusy: false,
                canPresentSettingsModal: false
            )
        )
        // Blocked if a local modal opened while awaiting the scan.
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: true,
                isBusy: false,
                canPresentSettingsModal: true
            )
        )
    }

    func test_settingsModalPresentationPolicy_canPresentSlotPicker_fullTruthTable() {
        var casesChecked = 0
        for hasActivePicker in [false, true] {
            for canPinSlot in [false, true] {
                for canPresentSettingsModal in [false, true] {
                    casesChecked += 1
                    let expected = !hasActivePicker && canPinSlot && canPresentSettingsModal
                    XCTAssertEqual(
                        SettingsModalPresentationPolicy.canPresentSlotPicker(
                            hasActivePicker: hasActivePicker,
                            canPinSlot: canPinSlot,
                            canPresentSettingsModal: canPresentSettingsModal
                        ),
                        expected,
                        "Mismatch for hasActivePicker=\(hasActivePicker), canPinSlot=\(canPinSlot), canPresentSettingsModal=\(canPresentSettingsModal)"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_settingsModalPresentationPolicy_canCompletePopoverToSheetHandoff_positiveSingleFlipsAndTruthTable() {
        // Positive baseline: all preconditions satisfied after Task.yield()
        XCTAssertTrue(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: false,
                hasActivePicker: false,
                isSameProfile: true,
                isSlotInBounds: true,
                canPinSlot: true,
                canPresentSettingsModal: true
            )
        )

        // Single-condition negative flips
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: true,
                hasActivePicker: false,
                isSameProfile: true,
                isSlotInBounds: true,
                canPinSlot: true,
                canPresentSettingsModal: true
            )
        )
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: false,
                hasActivePicker: true,
                isSameProfile: true,
                isSlotInBounds: true,
                canPinSlot: true,
                canPresentSettingsModal: true
            )
        )
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: false,
                hasActivePicker: false,
                isSameProfile: false,
                isSlotInBounds: true,
                canPinSlot: true,
                canPresentSettingsModal: true
            )
        )
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: false,
                hasActivePicker: false,
                isSameProfile: true,
                isSlotInBounds: false,
                canPinSlot: true,
                canPresentSettingsModal: true
            )
        )
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: false,
                hasActivePicker: false,
                isSameProfile: true,
                isSlotInBounds: true,
                canPinSlot: false,
                canPresentSettingsModal: true
            )
        )
        // Another sheet/modal appeared on Settings during Task.yield()
        XCTAssertFalse(
            SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                hasActiveEditing: false,
                hasActivePicker: false,
                isSameProfile: true,
                isSlotInBounds: true,
                canPinSlot: true,
                canPresentSettingsModal: false
            )
        )

        // Exhaustive 64-case truth table
        var casesChecked = 0
        for hasActiveEditing in [false, true] {
            for hasActivePicker in [false, true] {
                for isSameProfile in [false, true] {
                    for isSlotInBounds in [false, true] {
                        for canPinSlot in [false, true] {
                            for canPresentSettingsModal in [false, true] {
                                casesChecked += 1
                                let expected = !hasActiveEditing
                                    && !hasActivePicker
                                    && isSameProfile
                                    && isSlotInBounds
                                    && canPinSlot
                                    && canPresentSettingsModal
                                XCTAssertEqual(
                                    SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                                        hasActiveEditing: hasActiveEditing,
                                        hasActivePicker: hasActivePicker,
                                        isSameProfile: isSameProfile,
                                        isSlotInBounds: isSlotInBounds,
                                        canPinSlot: canPinSlot,
                                        canPresentSettingsModal: canPresentSettingsModal
                                    ),
                                    expected
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 64)
    }

    func test_settingsModalPresentationPolicy_canSubmitSheet_exhaustive8CombinationTruthTable() {
        let cases: [(matching: Bool, submitted: Bool, valid: Bool, expected: Bool)] = [
            (false, false, false, false),
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  true),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.matching ? 4 : 0) | (c.submitted ? 2 : 0) | (c.valid ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                SettingsModalPresentationPolicy.canSubmitSheet(
                    isMatchingSheetActive: c.matching,
                    hasSubmitted: c.submitted,
                    isValid: c.valid
                ),
                c.expected,
                "Mismatch for isMatchingSheetActive=\(c.matching) hasSubmitted=\(c.submitted) isValid=\(c.valid)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_settingsModalPresentationPolicy_canFinishSheet_exhaustive4CombinationTruthTable() {
        let cases: [(matching: Bool, finished: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  false),
            (true,  false, true),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.matching ? 2 : 0) | (c.finished ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                SettingsModalPresentationPolicy.canFinishSheet(
                    isMatchingSheetActive: c.matching,
                    hasFinished: c.finished
                ),
                c.expected,
                "Mismatch for isMatchingSheetActive=\(c.matching) hasFinished=\(c.finished)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    // MARK: - SettingsWindowVisibilityPolicy

    func test_settingsWindowVisibilityPolicy_exhaustiveTruthTables() {
        // shouldProcessBackgroundRefresh (2x2 truth table)
        let refreshCases: [(isWindowOpen: Bool, matchesSlotSource: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  false),
            (true,  false, false),
            (true,  true,  true),
        ]
        var seenRefresh = Set<Int>()
        for c in refreshCases {
            let mask = (c.isWindowOpen ? 2 : 0) | (c.matchesSlotSource ? 1 : 0)
            seenRefresh.insert(mask)
            XCTAssertEqual(
                SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                    isWindowOpen: c.isWindowOpen,
                    matchesSlotSource: c.matchesSlotSource
                ),
                c.expected,
                "Mismatch for isWindowOpen=\(c.isWindowOpen) matchesSlotSource=\(c.matchesSlotSource)"
            )
        }
        XCTAssertEqual(seenRefresh.count, 4)

        // shouldRunWarmup (default arg + exhaustive 4-combination truth table)
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldRunWarmup(isWindowOpen: false))
        XCTAssertTrue(SettingsWindowVisibilityPolicy.shouldRunWarmup(isWindowOpen: true))

        var seenMiniaturizedRefresh = Set<Int>()
        var seenMiniaturizedWarmup = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                let mask = (isWindowOpen ? 2 : 0) | (isMiniaturized ? 1 : 0)
                let expected = isWindowOpen && !isMiniaturized
                seenMiniaturizedRefresh.insert(mask)
                seenMiniaturizedWarmup.insert(mask)
                XCTAssertEqual(
                    SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                        isWindowOpen: isWindowOpen,
                        isMiniaturized: isMiniaturized
                    ),
                    expected,
                    "shouldProcessBackgroundRefresh mismatch for isWindowOpen=\(isWindowOpen) isMiniaturized=\(isMiniaturized)"
                )
                XCTAssertEqual(
                    SettingsWindowVisibilityPolicy.shouldRunWarmup(
                        isWindowOpen: isWindowOpen,
                        isMiniaturized: isMiniaturized
                    ),
                    expected,
                    "shouldRunWarmup mismatch for isWindowOpen=\(isWindowOpen) isMiniaturized=\(isMiniaturized)"
                )
            }
        }
        XCTAssertEqual(seenMiniaturizedRefresh.count, 4, "Truth table must cover all 4 combinations")
        XCTAssertEqual(seenMiniaturizedWarmup.count, 4, "Truth table must cover all 4 combinations")

        // shouldProcessBackgroundRefresh(isWindowOpen:isMiniaturized:matchesSlotSource:) 8-combination truth table
        var seenFullRefresh = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for matchesSlotSource in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0) | (isMiniaturized ? 2 : 0) | (matchesSlotSource ? 1 : 0)
                    seenFullRefresh.insert(mask)
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            matchesSlotSource: matchesSlotSource
                        ),
                        isWindowOpen && !isMiniaturized && matchesSlotSource,
                        "Mismatch for isWindowOpen=\(isWindowOpen) isMiniaturized=\(isMiniaturized) matchesSlotSource=\(matchesSlotSource)"
                    )
                }
            }
        }
        XCTAssertEqual(seenFullRefresh.count, 8, "Truth table must cover all 8 combinations")

        // shouldProcessBackgroundRefresh & shouldRunWarmup with isSystemSuspended (exhaustive 8-combination truth tables)
        var seenSuspendRefresh = Set<Int>()
        var seenSuspendWarmup = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0) | (isMiniaturized ? 2 : 0) | (isSystemSuspended ? 1 : 0)
                    let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    seenSuspendRefresh.insert(mask)
                    seenSuspendWarmup.insert(mask)
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "shouldProcessBackgroundRefresh mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldRunWarmup(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "shouldRunWarmup mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seenSuspendRefresh.count, 8, "Truth table must cover all 8 combinations")
        XCTAssertEqual(seenSuspendWarmup.count, 8, "Truth table must cover all 8 combinations")

        // shouldProcessBackgroundRefresh(isWindowOpen:isMiniaturized:isSystemSuspended:matchesSlotSource:) 16-combination truth table
        var seenSuspendSlotRefresh = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for matchesSlotSource in [false, true] {
                        let mask = (isWindowOpen ? 8 : 0)
                            | (isMiniaturized ? 4 : 0)
                            | (isSystemSuspended ? 2 : 0)
                            | (matchesSlotSource ? 1 : 0)
                        seenSuspendSlotRefresh.insert(mask)
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                                isWindowOpen: isWindowOpen,
                                isMiniaturized: isMiniaturized,
                                isSystemSuspended: isSystemSuspended,
                                matchesSlotSource: matchesSlotSource
                            ),
                            isWindowOpen && !isMiniaturized && !isSystemSuspended && matchesSlotSource,
                            "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) matches=\(matchesSlotSource)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seenSuspendSlotRefresh.count, 16, "Truth table must cover all 16 combinations")

        // shouldPresentToast (2-case truth table)
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldPresentToast(isWindowOpen: false))
        XCTAssertTrue(SettingsWindowVisibilityPolicy.shouldPresentToast(isWindowOpen: true))

        // shouldSyncToastHostHidden (2-case truth table)
        XCTAssertTrue(SettingsWindowVisibilityPolicy.shouldSyncToastHostHidden(isWindowOpen: false))
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldSyncToastHostHidden(isWindowOpen: true))

        // shouldTeardownForCloseRevision (including UInt64.max -> 0 wraparound and coalesced close/reopen)
        let closeRevisionCases: [(previous: UInt64, current: UInt64, expected: Bool)] = [
            (0, 0, false),
            (1, 1, false),
            (42, 42, false),
            (UInt64.max, UInt64.max, false),
            (0, 1, true),
            (1, 2, true),
            (3, 5, true),
            (5, 3, true),
            (UInt64.max, 0, true),
            (0, UInt64.max, true),
        ]
        for c in closeRevisionCases {
            XCTAssertEqual(
                SettingsWindowVisibilityPolicy.shouldTeardownForCloseRevision(
                    previousCloseRevision: c.previous,
                    currentCloseRevision: c.current
                ),
                c.expected,
                "shouldTeardownForCloseRevision mismatch for previous=\(c.previous) current=\(c.current)"
            )
        }

        // Scenario: coalesced close/reopen (`isOpen` stayed `true` across `closeRevision` bump):
        // close-revision teardown still triggers, while toast host must NOT be forced hidden.
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldTeardownForCloseRevision(
                previousCloseRevision: 0,
                currentCloseRevision: 1
            )
        )
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldTeardownForCloseRevision(
                previousCloseRevision: UInt64.max,
                currentCloseRevision: 0
            )
        )
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldSyncToastHostHidden(isWindowOpen: true))

        // shouldCancelExportOnSheetDisappear (2-case truth table)
        XCTAssertTrue(SettingsWindowVisibilityPolicy.shouldCancelExportOnSheetDisappear(isWindowOpen: false))
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldCancelExportOnSheetDisappear(isWindowOpen: true))

        // shouldCancelWindowScopedTaskOnTabDisappear (exhaustive 4-case truth table)
        let tabDisappearCases: [(isWindowOpen: Bool, isHostToastVisible: Bool, expected: Bool)] = [
            (false, false, true),
            (false, true,  true),
            (true,  false, true),
            (true,  true,  false),
        ]
        var seenTabDisappear = Set<Int>()
        for c in tabDisappearCases {
            let mask = (c.isWindowOpen ? 2 : 0) | (c.isHostToastVisible ? 1 : 0)
            seenTabDisappear.insert(mask)
            XCTAssertEqual(
                SettingsWindowVisibilityPolicy.shouldCancelWindowScopedTaskOnTabDisappear(
                    isWindowOpen: c.isWindowOpen,
                    isHostToastVisible: c.isHostToastVisible
                ),
                c.expected,
                "Mismatch for isWindowOpen=\(c.isWindowOpen) isHostToastVisible=\(c.isHostToastVisible)"
            )
        }
        XCTAssertEqual(seenTabDisappear.count, 4, "Truth table must cover all 4 combinations")

        // shouldDeliverExportFeedback (exhaustive 8-combination truth table)
        let exportFeedbackCases: [(isTaskCancelled: Bool, isMatchingTaskID: Bool, isWindowOpen: Bool, expected: Bool)] = [
            (false, false, false, false),
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  true),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]
        var seenExportFeedback = Set<Int>()
        for c in exportFeedbackCases {
            let mask = (c.isTaskCancelled ? 4 : 0) | (c.isMatchingTaskID ? 2 : 0) | (c.isWindowOpen ? 1 : 0)
            seenExportFeedback.insert(mask)
            XCTAssertEqual(
                SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: c.isTaskCancelled,
                    isMatchingTaskID: c.isMatchingTaskID,
                    isWindowOpen: c.isWindowOpen
                ),
                c.expected,
                "Mismatch for isTaskCancelled=\(c.isTaskCancelled) isMatchingTaskID=\(c.isMatchingTaskID) isWindowOpen=\(c.isWindowOpen)"
            )
        }
        XCTAssertEqual(seenExportFeedback.count, 8, "Truth table must cover all 8 combinations")

        // shouldTeardownTransientState & shouldRefreshOnOpen (2x2 truth tables + mutual exclusivity)
        let transitionCases: [(wasWindowOpen: Bool, isWindowOpen: Bool, expectTeardown: Bool, expectRefresh: Bool)] = [
            (false, false, false, false),
            (false, true,  false, true),
            (true,  false, true,  false),
            (true,  true,  false, false),
        ]
        var seenTransition = Set<Int>()
        for c in transitionCases {
            let mask = (c.wasWindowOpen ? 2 : 0) | (c.isWindowOpen ? 1 : 0)
            seenTransition.insert(mask)
            let teardown = SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: c.wasWindowOpen,
                isWindowOpen: c.isWindowOpen
            )
            let refresh = SettingsWindowVisibilityPolicy.shouldRefreshOnOpen(
                wasWindowOpen: c.wasWindowOpen,
                isWindowOpen: c.isWindowOpen
            )
            XCTAssertEqual(
                teardown,
                c.expectTeardown,
                "Teardown mismatch for wasWindowOpen=\(c.wasWindowOpen) isWindowOpen=\(c.isWindowOpen)"
            )
            XCTAssertEqual(
                refresh,
                c.expectRefresh,
                "Refresh mismatch for wasWindowOpen=\(c.wasWindowOpen) isWindowOpen=\(c.isWindowOpen)"
            )
            XCTAssertFalse(teardown && refresh)
        }
        XCTAssertEqual(seenTransition.count, 4)
    }

    func test_settingsWindowVisibilityPolicy_epochAwareExportGuards_truthTablesAndCloseReopen() {
        // shouldDeliverExportFeedback(isWindowOpen:startEpoch:currentEpoch:)
        let epochPairs: [(start: UInt64, current: UInt64, matches: Bool)] = [
            (0, 0, true),
            (3, 3, true),
            (3, 4, false),
            (4, 3, false),
            (UInt64.max, UInt64.max, true),
            (UInt64.max, 0, false),
        ]
        for isWindowOpen in [false, true] {
            for pair in epochPairs {
                let expected = isWindowOpen && pair.matches
                XCTAssertEqual(
                    SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                        isWindowOpen: isWindowOpen,
                        startEpoch: pair.start,
                        currentEpoch: pair.current
                    ),
                    expected,
                    "Mismatch for isWindowOpen=\(isWindowOpen) start=\(pair.start) current=\(pair.current)"
                )
            }
        }

        // shouldApplyWindowScopedSideEffect(isWindowOpen:isTaskCancelled:startEpoch:currentEpoch:)
        var sideEffectCases = 0
        for isWindowOpen in [false, true] {
            for isTaskCancelled in [false, true] {
                for sameEpoch in [false, true] {
                    sideEffectCases += 1
                    let startEpoch: UInt64 = 7
                    let currentEpoch: UInt64 = sameEpoch ? 7 : 8
                    let expected = isWindowOpen && !isTaskCancelled && sameEpoch
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                            isWindowOpen: isWindowOpen,
                            isTaskCancelled: isTaskCancelled,
                            startEpoch: startEpoch,
                            currentEpoch: currentEpoch
                        ),
                        expected,
                        "Mismatch for isWindowOpen=\(isWindowOpen) isTaskCancelled=\(isTaskCancelled) sameEpoch=\(sameEpoch)"
                    )
                }
            }
        }
        XCTAssertEqual(sideEffectCases, 8)

        // 5-arg shouldDeliverExportFeedback exhaustive 16-case truth table
        var fullFeedbackCases = 0
        for isTaskCancelled in [false, true] {
            for isMatchingTaskID in [false, true] {
                for isWindowOpen in [false, true] {
                    for sameEpoch in [false, true] {
                        fullFeedbackCases += 1
                        let startEpoch: UInt64 = 12
                        let currentEpoch: UInt64 = sameEpoch ? 12 : 13
                        let expected = !isTaskCancelled && isMatchingTaskID && isWindowOpen && sameEpoch
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                                isTaskCancelled: isTaskCancelled,
                                isMatchingTaskID: isMatchingTaskID,
                                isWindowOpen: isWindowOpen,
                                startEpoch: startEpoch,
                                currentEpoch: currentEpoch
                            ),
                            expected,
                            "Mismatch for cancelled=\(isTaskCancelled) matching=\(isMatchingTaskID) open=\(isWindowOpen) sameEpoch=\(sameEpoch)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(fullFeedbackCases, 16)

        // Scenario: sheet dismissed while Settings stays open -> same session completes cleanly.
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldCancelExportOnSheetDisappear(isWindowOpen: true))
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: true,
                isTaskCancelled: false,
                startEpoch: 5,
                currentEpoch: 5
            )
        )

        // Scenario: Settings closed (epoch 5 -> 6) and immediately reopened (isWindowOpen == true, epoch 6)
        // before a stale detached worker finishes. Even if cancellation were missed, epoch mismatch blocks it.
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: true,
                isTaskCancelled: false,
                startEpoch: 5,
                currentEpoch: 6
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                isTaskCancelled: false,
                isMatchingTaskID: true,
                isWindowOpen: true,
                startEpoch: 5,
                currentEpoch: 6
            )
        )
    }

    func test_settingsWindowVisibilityPolicy_profileTransferDoctorAndSceneGuards_exhaustiveTruthTables() {
        // 1. 5-arg shouldApplyWindowScopedSideEffect (16-case truth table)
        var sideEffectCases = 0
        for isWindowOpen in [false, true] {
            for isTaskCancelled in [false, true] {
                for isMatchingTaskID in [false, true] {
                    for sameEpoch in [false, true] {
                        sideEffectCases += 1
                        let startEpoch: UInt64 = 10
                        let currentEpoch: UInt64 = sameEpoch ? 10 : 11
                        let expected = isWindowOpen && !isTaskCancelled && isMatchingTaskID && sameEpoch
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                                isWindowOpen: isWindowOpen,
                                isTaskCancelled: isTaskCancelled,
                                isMatchingTaskID: isMatchingTaskID,
                                startEpoch: startEpoch,
                                currentEpoch: currentEpoch
                            ),
                            expected,
                            "Mismatch for open=\(isWindowOpen) cancelled=\(isTaskCancelled) match=\(isMatchingTaskID) sameEpoch=\(sameEpoch)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(sideEffectCases, 16)

        // 2. shouldPresentImportPreview (32-case truth table)
        var importPreviewCases = 0
        for isWindowOpen in [false, true] {
            for isTaskCancelled in [false, true] {
                for isMatchingTaskID in [false, true] {
                    for canPresentLocalModal in [false, true] {
                        for sameEpoch in [false, true] {
                            importPreviewCases += 1
                            let startEpoch: UInt64 = 20
                            let currentEpoch: UInt64 = sameEpoch ? 20 : 21
                            let expected = isWindowOpen
                                && !isTaskCancelled
                                && isMatchingTaskID
                                && canPresentLocalModal
                                && sameEpoch
                            XCTAssertEqual(
                                SettingsWindowVisibilityPolicy.shouldPresentImportPreview(
                                    isWindowOpen: isWindowOpen,
                                    isTaskCancelled: isTaskCancelled,
                                    isMatchingTaskID: isMatchingTaskID,
                                    canPresentLocalModal: canPresentLocalModal,
                                    startEpoch: startEpoch,
                                    currentEpoch: currentEpoch
                                ),
                                expected,
                                "Mismatch for open=\(isWindowOpen) cancelled=\(isTaskCancelled) match=\(isMatchingTaskID) modal=\(canPresentLocalModal) sameEpoch=\(sameEpoch)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(importPreviewCases, 32)

        // 3. shouldApplyDoctorCleanup (16-case truth table)
        var doctorCleanupCases = 0
        for isWindowOpen in [false, true] {
            for isTaskCancelled in [false, true] {
                for isMatchingGeneration in [false, true] {
                    for sameEpoch in [false, true] {
                        doctorCleanupCases += 1
                        let startEpoch: UInt64 = 30
                        let currentEpoch: UInt64 = sameEpoch ? 30 : 31
                        let expected = isWindowOpen
                            && !isTaskCancelled
                            && isMatchingGeneration
                            && sameEpoch
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                                isWindowOpen: isWindowOpen,
                                isTaskCancelled: isTaskCancelled,
                                isMatchingGeneration: isMatchingGeneration,
                                startEpoch: startEpoch,
                                currentEpoch: currentEpoch
                            ),
                            expected,
                            "Mismatch for open=\(isWindowOpen) cancelled=\(isTaskCancelled) gen=\(isMatchingGeneration) sameEpoch=\(sameEpoch)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(doctorCleanupCases, 16)

        // 4. shouldDeliverSceneLaunchSummary (16-case truth table)
        var sceneLaunchCases = 0
        for isWindowOpen in [false, true] {
            for isTaskCancelled in [false, true] {
                for isMatchingTaskID in [false, true] {
                    for sameEpoch in [false, true] {
                        sceneLaunchCases += 1
                        let startEpoch: UInt64 = 40
                        let currentEpoch: UInt64 = sameEpoch ? 40 : 41
                        let expected = isWindowOpen
                            && !isTaskCancelled
                            && isMatchingTaskID
                            && sameEpoch
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldDeliverSceneLaunchSummary(
                                isWindowOpen: isWindowOpen,
                                isTaskCancelled: isTaskCancelled,
                                isMatchingTaskID: isMatchingTaskID,
                                startEpoch: startEpoch,
                                currentEpoch: currentEpoch
                            ),
                            expected,
                            "Mismatch for open=\(isWindowOpen) cancelled=\(isTaskCancelled) match=\(isMatchingTaskID) sameEpoch=\(sameEpoch)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(sceneLaunchCases, 16)

        // Rapid close/reopen coalescing scenarios (including UInt64.max -> 0 wrap-around):
        // Settings window appears open again in a new session epoch, so stale import preview,
        // Config Doctor cleanup, scene launch summary, and post-panel export/import work must all be blocked.
        for (start, current) in [(UInt64(5), UInt64(6)), (UInt64.max, UInt64(0))] {
            XCTAssertFalse(
                SettingsWindowVisibilityPolicy.shouldPresentImportPreview(
                    isWindowOpen: true,
                    isTaskCancelled: false,
                    isMatchingTaskID: true,
                    canPresentLocalModal: true,
                    startEpoch: start,
                    currentEpoch: current
                )
            )
            XCTAssertFalse(
                SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                    isWindowOpen: true,
                    isTaskCancelled: false,
                    isMatchingGeneration: true,
                    startEpoch: start,
                    currentEpoch: current
                )
            )
            XCTAssertFalse(
                SettingsWindowVisibilityPolicy.shouldDeliverSceneLaunchSummary(
                    isWindowOpen: true,
                    isTaskCancelled: false,
                    isMatchingTaskID: true,
                    startEpoch: start,
                    currentEpoch: current
                )
            )
            XCTAssertFalse(
                SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                    isWindowOpen: true,
                    isTaskCancelled: false,
                    isMatchingTaskID: true,
                    startEpoch: start,
                    currentEpoch: current
                )
            )
        }
    }

    func test_settingsWindowVisibilityPolicy_shouldRunDoctorScan_exhaustiveTruthTableAndDefaults() {
        // Backward-compatible default arguments (`isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(SettingsWindowVisibilityPolicy.shouldRunDoctorScan(isWindowOpen: true))
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldRunDoctorScan(isWindowOpen: false))
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldRunDoctorScan(isWindowOpen: true, isMiniaturized: true))
        XCTAssertFalse(SettingsWindowVisibilityPolicy.shouldRunDoctorScan(isWindowOpen: true, isSystemSuspended: true))

        // Exhaustive 8-combination truth table
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0) | (isMiniaturized ? 2 : 0) | (isSystemSuspended ? 1 : 0)
                    seenMasks.insert(mask)
                    let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldRunDoctorScan(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "Mismatch for isWindowOpen=\(isWindowOpen) isMiniaturized=\(isMiniaturized) isSystemSuspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldLoadDiagnosticLogs_exhaustiveTruthTableAndDefaults() {
        // Default arguments (`isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                isSheetVisible: true,
                isWindowOpen: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                isSheetVisible: false,
                isWindowOpen: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                isSheetVisible: true,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                isSheetVisible: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                isSheetVisible: true,
                isWindowOpen: true,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                isSheetVisible: true,
                isWindowOpen: true,
                isSystemSuspended: true
            )
        )

        // Exhaustive 16-combination truth table
        var seenMasks = Set<Int>()
        for isSheetVisible in [false, true] {
            for isWindowOpen in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        let mask = (isSheetVisible ? 8 : 0)
                            | (isWindowOpen ? 4 : 0)
                            | (isMiniaturized ? 2 : 0)
                            | (isSystemSuspended ? 1 : 0)
                        seenMasks.insert(mask)
                        let expected = isSheetVisible && isWindowOpen && !isMiniaturized && !isSystemSuspended
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
                                isSheetVisible: isSheetVisible,
                                isWindowOpen: isWindowOpen,
                                isMiniaturized: isMiniaturized,
                                isSystemSuspended: isSystemSuspended
                            ),
                            expected,
                            "Mismatch for sheet=\(isSheetVisible) open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldDeliverInteractiveTabTaskResult_exhaustiveTruthTableAndDefaults() {
        // Default arguments (`isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(isWindowOpen: true)
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(isWindowOpen: false)
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(
                isWindowOpen: true,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(
                isWindowOpen: true,
                isSystemSuspended: true
            )
        )

        // Exhaustive 8-combination truth table
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0) | (isMiniaturized ? 2 : 0) | (isSystemSuspended ? 1 : 0)
                    seenMasks.insert(mask)
                    let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_modalAlertPresentationPolicy_miniaturizedAndSuspendedExhaustive32TruthTable() {
        // Backward-compatible defaults (`isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            ModalAlertPresentationPolicy.shouldPresentModalAlert(
                isSheetVisible: true,
                isPresentingSavePanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            ModalAlertPresentationPolicy.shouldPresentModalAlert(
                isSheetVisible: true,
                isPresentingSavePanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            ModalAlertPresentationPolicy.shouldPresentModalAlert(
                isSheetVisible: true,
                isPresentingSavePanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true
            )
        )

        // Exhaustive 32-combination truth table covering miniaturized & screen-locked suppression
        var seenMasks = Set<Int>()
        for isSheetVisible in [false, true] {
            for isPresentingSavePanel in [false, true] {
                for hasActiveModalWindow in [false, true] {
                    for isMiniaturized in [false, true] {
                        for isSystemSuspended in [false, true] {
                            let mask = (isSheetVisible ? 16 : 0)
                                | (isPresentingSavePanel ? 8 : 0)
                                | (hasActiveModalWindow ? 4 : 0)
                                | (isMiniaturized ? 2 : 0)
                                | (isSystemSuspended ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = isSheetVisible
                                && !isPresentingSavePanel
                                && !hasActiveModalWindow
                                && !isMiniaturized
                                && !isSystemSuspended
                            XCTAssertEqual(
                                ModalAlertPresentationPolicy.shouldPresentModalAlert(
                                    isSheetVisible: isSheetVisible,
                                    isPresentingSavePanel: isPresentingSavePanel,
                                    hasActiveModalWindow: hasActiveModalWindow,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended
                                ),
                                expected,
                                "Mismatch for sheet=\(isSheetVisible) savePanel=\(isPresentingSavePanel) modal=\(hasActiveModalWindow) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    func test_modalAlertPresentationPolicy_canPresentSavePanel_exhaustive32TruthTableAndDefaults() {
        // Backward-compatible default arguments (`isSheetVisible: true`, `isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            ModalAlertPresentationPolicy.canPresentSavePanel(
                isPresentingSavePanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            ModalAlertPresentationPolicy.canPresentSavePanel(
                isPresentingSavePanel: false,
                hasActiveModalWindow: false,
                isSheetVisible: false
            )
        )
        XCTAssertFalse(
            ModalAlertPresentationPolicy.canPresentSavePanel(
                isPresentingSavePanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            ModalAlertPresentationPolicy.canPresentSavePanel(
                isPresentingSavePanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true
            )
        )

        // Exhaustive 32-combination truth table
        var seenMasks = Set<Int>()
        for isPresentingSavePanel in [false, true] {
            for hasActiveModalWindow in [false, true] {
                for isSheetVisible in [false, true] {
                    for isMiniaturized in [false, true] {
                        for isSystemSuspended in [false, true] {
                            let mask = (isPresentingSavePanel ? 16 : 0)
                                | (hasActiveModalWindow ? 8 : 0)
                                | (isSheetVisible ? 4 : 0)
                                | (isMiniaturized ? 2 : 0)
                                | (isSystemSuspended ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = isSheetVisible
                                && !isPresentingSavePanel
                                && !hasActiveModalWindow
                                && !isMiniaturized
                                && !isSystemSuspended
                            XCTAssertEqual(
                                ModalAlertPresentationPolicy.canPresentSavePanel(
                                    isPresentingSavePanel: isPresentingSavePanel,
                                    hasActiveModalWindow: hasActiveModalWindow,
                                    isSheetVisible: isSheetVisible,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended
                                ),
                                expected,
                                "Mismatch for savePanel=\(isPresentingSavePanel) modal=\(hasActiveModalWindow) sheet=\(isSheetVisible) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    func test_modalAlertPresentationPolicy_canPresentDeferredSheet_exhaustive32TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isHostVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasActiveModalWindow in [false, true] {
                            let mask = (isWindowOpen ? 16 : 0)
                                | (isHostVisible ? 8 : 0)
                                | (isMiniaturized ? 4 : 0)
                                | (isSystemSuspended ? 2 : 0)
                                | (hasActiveModalWindow ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = isWindowOpen
                                && isHostVisible
                                && !isMiniaturized
                                && !isSystemSuspended
                                && !hasActiveModalWindow
                            XCTAssertEqual(
                                ModalAlertPresentationPolicy.canPresentDeferredSheet(
                                    isWindowOpen: isWindowOpen,
                                    isHostVisible: isHostVisible,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended,
                                    hasActiveModalWindow: hasActiveModalWindow
                                ),
                                expected,
                                "Mismatch for open=\(isWindowOpen) hostVisible=\(isHostVisible) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) modal=\(hasActiveModalWindow)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    func test_studioWindowLifecyclePolicy_canRunToolFilePicker_exhaustive64TruthTableAndDefaults() {
        // Default arguments (`isWindowOpen: true`, `isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canRunToolFilePicker(
                isGenerating: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canRunToolFilePicker(
                isGenerating: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canRunToolFilePicker(
                isGenerating: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canRunToolFilePicker(
                isGenerating: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true
            )
        )

        var seenMasks = Set<Int>()
        for isGenerating in [false, true] {
            for isPresentingModalPanel in [false, true] {
                for hasActiveModalWindow in [false, true] {
                    for isWindowOpen in [false, true] {
                        for isMiniaturized in [false, true] {
                            for isSystemSuspended in [false, true] {
                                let mask = (isGenerating ? 32 : 0)
                                    | (isPresentingModalPanel ? 16 : 0)
                                    | (hasActiveModalWindow ? 8 : 0)
                                    | (isWindowOpen ? 4 : 0)
                                    | (isMiniaturized ? 2 : 0)
                                    | (isSystemSuspended ? 1 : 0)
                                seenMasks.insert(mask)
                                let expected = isWindowOpen
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                    && !isGenerating
                                    && !isPresentingModalPanel
                                    && !hasActiveModalWindow
                                XCTAssertEqual(
                                    StudioWindowLifecyclePolicy.canRunToolFilePicker(
                                        isGenerating: isGenerating,
                                        isPresentingModalPanel: isPresentingModalPanel,
                                        hasActiveModalWindow: hasActiveModalWindow,
                                        isWindowOpen: isWindowOpen,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended
                                    ),
                                    expected,
                                    "Mismatch for gen=\(isGenerating) panel=\(isPresentingModalPanel) modal=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 64, "Truth table must cover all 64 combinations")
    }

    func test_studioWindowLifecyclePolicy_canPresentModalPanel_exhaustive64TruthTableAndDefaults() {
        // Default arguments (`isWindowOpen: true`, `isMiniaturized: false`,
        // `isSystemSuspended: false`, `isToolSheetPresented: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canPresentModalPanel(
                isPresentingModalPanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canPresentModalPanel(
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canPresentModalPanel(
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canPresentModalPanel(
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canPresentModalPanel(
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isToolSheetPresented: true
            )
        )

        var seenMasks = Set<Int>()
        for isPresentingModalPanel in [false, true] {
            for hasActiveModalWindow in [false, true] {
                for isWindowOpen in [false, true] {
                    for isMiniaturized in [false, true] {
                        for isSystemSuspended in [false, true] {
                            for isToolSheetPresented in [false, true] {
                                let mask = (isPresentingModalPanel ? 32 : 0)
                                    | (hasActiveModalWindow ? 16 : 0)
                                    | (isWindowOpen ? 8 : 0)
                                    | (isMiniaturized ? 4 : 0)
                                    | (isSystemSuspended ? 2 : 0)
                                    | (isToolSheetPresented ? 1 : 0)
                                seenMasks.insert(mask)
                                let expected = !isPresentingModalPanel
                                    && !hasActiveModalWindow
                                    && isWindowOpen
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                    && !isToolSheetPresented
                                XCTAssertEqual(
                                    StudioWindowLifecyclePolicy.canPresentModalPanel(
                                        isPresentingModalPanel: isPresentingModalPanel,
                                        hasActiveModalWindow: hasActiveModalWindow,
                                        isWindowOpen: isWindowOpen,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended,
                                        isToolSheetPresented: isToolSheetPresented
                                    ),
                                    expected,
                                    "Mismatch for panel=\(isPresentingModalPanel) modal=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) sheet=\(isToolSheetPresented)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 64, "Truth table must cover all 64 combinations")
    }

    func test_modalAlertPresentationPolicy_canPresentSettingsModal_exhaustive32TruthTable() {
        var seenMasks = Set<Int>()
        for hasActiveModalWindow in [false, true] {
            for isWindowVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasAttachedSheet in [false, true] {
                            let mask = (hasActiveModalWindow ? 16 : 0)
                                | (isWindowVisible ? 8 : 0)
                                | (isMiniaturized ? 4 : 0)
                                | (isSystemSuspended ? 2 : 0)
                                | (hasAttachedSheet ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = !hasActiveModalWindow
                                && isWindowVisible
                                && !isMiniaturized
                                && !isSystemSuspended
                                && !hasAttachedSheet
                            XCTAssertEqual(
                                ModalAlertPresentationPolicy.canPresentSettingsModal(
                                    hasActiveModalWindow: hasActiveModalWindow,
                                    isWindowVisible: isWindowVisible,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended,
                                    hasAttachedSheet: hasAttachedSheet
                                ),
                                expected,
                                "Mismatch for modal=\(hasActiveModalWindow) visible=\(isWindowVisible) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) sheet=\(hasAttachedSheet)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldRevealExportInFinder_exhaustive16TruthTableAndDefaults() {
        // Default arguments (`isSheetVisible: true`, `isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(isWindowOpen: true)
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(isWindowOpen: false)
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                isWindowOpen: true,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                isWindowOpen: true,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                isWindowOpen: true,
                isSheetVisible: false
            )
        )

        // Exhaustive 16-combination truth table
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        let mask = (isWindowOpen ? 8 : 0)
                            | (isSheetVisible ? 4 : 0)
                            | (isMiniaturized ? 2 : 0)
                            | (isSystemSuspended ? 1 : 0)
                        seenMasks.insert(mask)
                        let expected = isWindowOpen
                            && isSheetVisible
                            && !isMiniaturized
                            && !isSystemSuspended
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                                isWindowOpen: isWindowOpen,
                                isSheetVisible: isSheetVisible,
                                isMiniaturized: isMiniaturized,
                                isSystemSuspended: isSystemSuspended
                            ),
                            expected,
                            "Mismatch for open=\(isWindowOpen) sheet=\(isSheetVisible) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldRunImportPreviewMetadataWarmup_exhaustive16TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for hasHydratedCurrentImport in [false, true] {
                        let mask = (isWindowOpen ? 8 : 0)
                            | (isMiniaturized ? 4 : 0)
                            | (isSystemSuspended ? 2 : 0)
                            | (hasHydratedCurrentImport ? 1 : 0)
                        seenMasks.insert(mask)
                        let expected = isWindowOpen
                            && !isMiniaturized
                            && !isSystemSuspended
                            && !hasHydratedCurrentImport
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldRunImportPreviewMetadataWarmup(
                                isWindowOpen: isWindowOpen,
                                isMiniaturized: isMiniaturized,
                                isSystemSuspended: isSystemSuspended,
                                hasHydratedCurrentImport: hasHydratedCurrentImport
                            ),
                            expected,
                            "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) hydrated=\(hasHydratedCurrentImport)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldDeliverReassignmentToast_exhaustive32TruthTable() {
        var seenMasks = Set<Int>()
        for isTaskCancelled in [false, true] {
            for isMatchingTaskID in [false, true] {
                for isHostInteractive in [false, true] {
                    for isHostVisible in [false, true] {
                        for isMatchingActiveProfile in [false, true] {
                            let mask = (isTaskCancelled ? 16 : 0)
                                | (isMatchingTaskID ? 8 : 0)
                                | (isHostInteractive ? 4 : 0)
                                | (isHostVisible ? 2 : 0)
                                | (isMatchingActiveProfile ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = !isTaskCancelled
                                && isMatchingTaskID
                                && isHostInteractive
                                && isHostVisible
                                && isMatchingActiveProfile
                            XCTAssertEqual(
                                SettingsWindowVisibilityPolicy.shouldDeliverReassignmentToast(
                                    isTaskCancelled: isTaskCancelled,
                                    isMatchingTaskID: isMatchingTaskID,
                                    isHostInteractive: isHostInteractive,
                                    isHostVisible: isHostVisible,
                                    isMatchingActiveProfile: isMatchingActiveProfile
                                ),
                                expected,
                                "Mismatch for cancelled=\(isTaskCancelled) matchID=\(isMatchingTaskID) interactive=\(isHostInteractive) visible=\(isHostVisible) matchProfile=\(isMatchingActiveProfile)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    // MARK: - ActionsFocusTransitionPolicy

    func test_actionsFocusTransitionPolicy_exhaustiveTruthTableAndRevealScenarios() {
        // Exhaustive 8-case truth table without bundle IDs (nil bundle IDs => cancel any active reveal task)
        var baseCases = 0
        for hasActiveSheet in [false, true] {
            for hasPendingEditor in [false, true] {
                for hasActiveRevealTask in [false, true] {
                    baseCases += 1
                    let decision = ActionsFocusTransitionPolicy.resolve(
                        hasActiveSheet: hasActiveSheet,
                        hasPendingEditor: hasPendingEditor,
                        hasActiveRevealTask: hasActiveRevealTask
                    )
                    XCTAssertEqual(
                        decision,
                        ActionsFocusTransitionPolicy.Decision(
                            shouldDismissSheet: hasActiveSheet,
                            shouldClearPendingEditor: hasPendingEditor,
                            shouldCancelRevealTask: hasActiveRevealTask
                        ),
                        "Mismatch for sheet=\(hasActiveSheet) pending=\(hasPendingEditor) reveal=\(hasActiveRevealTask)"
                    )
                }
            }
        }
        XCTAssertEqual(baseCases, 8)

        // Scenario 1: `.editor(AppA)` is open while deep link focuses `AppB` -> dismiss sheet & cancel AppA reveal.
        XCTAssertEqual(
            ActionsFocusTransitionPolicy.resolve(
                hasActiveSheet: true,
                hasPendingEditor: false,
                hasActiveRevealTask: true,
                revealingBundleID: "com.example.AppA",
                targetBundleID: "com.example.AppB"
            ),
            ActionsFocusTransitionPolicy.Decision(
                shouldDismissSheet: true,
                shouldClearPendingEditor: false,
                shouldCancelRevealTask: true
            )
        )

        // Scenario 2: `.picker` open with queued `pendingEditorBundleID` -> clear pending & dismiss picker.
        XCTAssertEqual(
            ActionsFocusTransitionPolicy.resolve(
                hasActiveSheet: true,
                hasPendingEditor: true,
                hasActiveRevealTask: false,
                revealingBundleID: nil,
                targetBundleID: "com.example.AppB"
            ),
            ActionsFocusTransitionPolicy.Decision(
                shouldDismissSheet: true,
                shouldClearPendingEditor: true,
                shouldCancelRevealTask: false
            )
        )

        // Scenario 3: `.editor(AppA)` open while focusing same `AppA` (e.g. Undo toast) -> still dismiss stale editor,
        // while keeping an in-flight Finder reveal for the same `AppA`.
        XCTAssertEqual(
            ActionsFocusTransitionPolicy.resolve(
                hasActiveSheet: true,
                hasPendingEditor: false,
                hasActiveRevealTask: true,
                revealingBundleID: "com.example.AppA",
                targetBundleID: "com.example.AppA"
            ),
            ActionsFocusTransitionPolicy.Decision(
                shouldDismissSheet: true,
                shouldClearPendingEditor: false,
                shouldCancelRevealTask: false
            )
        )

        // Scenario 4: `.picker` already dismissed (`hasActiveSheet == false`) while `pendingEditorBundleID`
        // is still queued waiting for `onDismiss` handoff -> clear pending editor so it doesn't pop over AppB.
        XCTAssertEqual(
            ActionsFocusTransitionPolicy.resolve(
                hasActiveSheet: false,
                hasPendingEditor: true,
                hasActiveRevealTask: false,
                revealingBundleID: nil,
                targetBundleID: "com.example.AppB"
            ),
            ActionsFocusTransitionPolicy.Decision(
                shouldDismissSheet: false,
                shouldClearPendingEditor: true,
                shouldCancelRevealTask: false
            )
        )

        // Scenario 5: Active reveal task with missing revealingBundleID (or targetBundleID) defensively cancels.
        XCTAssertTrue(
            ActionsFocusTransitionPolicy.resolve(
                hasActiveSheet: false,
                hasPendingEditor: false,
                hasActiveRevealTask: true,
                revealingBundleID: nil,
                targetBundleID: "com.example.AppB"
            ).shouldCancelRevealTask
        )
        XCTAssertTrue(
            ActionsFocusTransitionPolicy.resolve(
                hasActiveSheet: false,
                hasPendingEditor: false,
                hasActiveRevealTask: true,
                revealingBundleID: "com.example.AppA",
                targetBundleID: nil
            ).shouldCancelRevealTask
        )
    }

    // MARK: - SettingsHotkeyCapturePolicy

    func test_settingsHotkeyCapturePolicy_exhaustive8TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0)
                        | (isMiniaturized ? 2 : 0)
                        | (isSystemSuspended ? 1 : 0)
                    seenMasks.insert(mask)
                    let expectedCanStart = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    let expectedShouldCancel = !expectedCanStart
                    XCTAssertEqual(
                        SettingsHotkeyCapturePolicy.canStartCapture(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expectedCanStart,
                        "canStartCapture mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                    XCTAssertEqual(
                        SettingsHotkeyCapturePolicy.shouldCancelCapture(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expectedShouldCancel,
                        "shouldCancelCapture mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 8, "Truth table must cover all 8 combinations")
    }

    // MARK: - SettingsWindowVisibilityPolicy.shouldRunDiagnosticInsights

    func test_settingsWindowVisibilityPolicy_shouldRunDiagnosticInsights_exhaustive32TruthTable() {
        // Default arguments (`isMiniaturized: false`, `isSystemSuspended: false`)
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.shouldRunDiagnosticInsights(
                isSheetVisible: true,
                isInsightsTabSelected: true,
                isWindowOpen: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.shouldRunDiagnosticInsights(
                isSheetVisible: true,
                isInsightsTabSelected: false,
                isWindowOpen: true
            )
        )

        // Exhaustive 32-combination truth table
        var seenMasks = Set<Int>()
        for isSheetVisible in [false, true] {
            for isInsightsTabSelected in [false, true] {
                for isWindowOpen in [false, true] {
                    for isMiniaturized in [false, true] {
                        for isSystemSuspended in [false, true] {
                            let mask = (isSheetVisible ? 16 : 0)
                                | (isInsightsTabSelected ? 8 : 0)
                                | (isWindowOpen ? 4 : 0)
                                | (isMiniaturized ? 2 : 0)
                                | (isSystemSuspended ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = isSheetVisible
                                && isInsightsTabSelected
                                && isWindowOpen
                                && !isMiniaturized
                                && !isSystemSuspended
                            XCTAssertEqual(
                                SettingsWindowVisibilityPolicy.shouldRunDiagnosticInsights(
                                    isSheetVisible: isSheetVisible,
                                    isInsightsTabSelected: isInsightsTabSelected,
                                    isWindowOpen: isWindowOpen,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended
                                ),
                                expected,
                                "Mismatch for sheet=\(isSheetVisible) insightsTab=\(isInsightsTabSelected) open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    // MARK: - SettingsWindowVisibilityPolicy ActionEditorSheet warmup & live test guards

    func test_settingsWindowVisibilityPolicy_shouldRunActionEditorMetadataWarmup_exhaustive16TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for hasHydratedCurrentTarget in [false, true] {
                        let mask = (isWindowOpen ? 8 : 0)
                            | (isMiniaturized ? 4 : 0)
                            | (isSystemSuspended ? 2 : 0)
                            | (hasHydratedCurrentTarget ? 1 : 0)
                        seenMasks.insert(mask)
                        let expected = isWindowOpen
                            && !isMiniaturized
                            && !isSystemSuspended
                            && !hasHydratedCurrentTarget
                        XCTAssertEqual(
                            SettingsWindowVisibilityPolicy.shouldRunActionEditorMetadataWarmup(
                                isWindowOpen: isWindowOpen,
                                isMiniaturized: isMiniaturized,
                                isSystemSuspended: isSystemSuspended,
                                hasHydratedCurrentTarget: hasHydratedCurrentTarget
                            ),
                            expected,
                            "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) hydrated=\(hasHydratedCurrentTarget)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_settingsWindowVisibilityPolicy_canRunActionEditorTest_exhaustive8TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0)
                        | (isMiniaturized ? 2 : 0)
                        | (isSystemSuspended ? 1 : 0)
                    seenMasks.insert(mask)
                    let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.canRunActionEditorTest(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_settingsWindowVisibilityPolicy_canInitiateDoctorCleanup_exhaustive32TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for isApplyingCleanup in [false, true] {
                        for isScanning in [false, true] {
                            let mask = (isWindowOpen ? 16 : 0)
                                | (isMiniaturized ? 8 : 0)
                                | (isSystemSuspended ? 4 : 0)
                                | (isApplyingCleanup ? 2 : 0)
                                | (isScanning ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = isWindowOpen
                                && !isMiniaturized
                                && !isSystemSuspended
                                && !isApplyingCleanup
                                && !isScanning
                            XCTAssertEqual(
                                SettingsWindowVisibilityPolicy.canInitiateDoctorCleanup(
                                    isWindowOpen: isWindowOpen,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended,
                                    isApplyingCleanup: isApplyingCleanup,
                                    isScanning: isScanning
                                ),
                                expected,
                                "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) applying=\(isApplyingCleanup) scanning=\(isScanning)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    // MARK: - SettingsWindowVisibilityPolicy Diagnostic Log Export & Foreground Side Effects

    func test_settingsWindowVisibilityPolicy_canInitiateDiagnosticLogExport_exhaustive256TruthTableAndDefaults() {
        // Default arguments (`isSheetVisible: true`, `isPresentingSavePanel: false`,
        // `isExportBusy: false`, `isConfirmingReset: false`)
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: false,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: true,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: true,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isSheetVisible: false,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isExportBusy: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isConfirmingReset: true
            )
        )

        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasActiveModalWindow in [false, true] {
                            for isPresentingSavePanel in [false, true] {
                                for isExportBusy in [false, true] {
                                    for isConfirmingReset in [false, true] {
                                        let mask = (isWindowOpen ? 128 : 0)
                                            | (isSheetVisible ? 64 : 0)
                                            | (isMiniaturized ? 32 : 0)
                                            | (isSystemSuspended ? 16 : 0)
                                            | (hasActiveModalWindow ? 8 : 0)
                                            | (isPresentingSavePanel ? 4 : 0)
                                            | (isExportBusy ? 2 : 0)
                                            | (isConfirmingReset ? 1 : 0)
                                        seenMasks.insert(mask)
                                        let expected = isWindowOpen
                                            && isSheetVisible
                                            && !isMiniaturized
                                            && !isSystemSuspended
                                            && !hasActiveModalWindow
                                            && !isPresentingSavePanel
                                            && !isExportBusy
                                            && !isConfirmingReset
                                        XCTAssertEqual(
                                            SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
                                                isWindowOpen: isWindowOpen,
                                                isSheetVisible: isSheetVisible,
                                                isMiniaturized: isMiniaturized,
                                                isSystemSuspended: isSystemSuspended,
                                                hasActiveModalWindow: hasActiveModalWindow,
                                                isPresentingSavePanel: isPresentingSavePanel,
                                                isExportBusy: isExportBusy,
                                                isConfirmingReset: isConfirmingReset
                                            ),
                                            expected,
                                            "Mismatch for open=\(isWindowOpen) sheet=\(isSheetVisible) min=\(isMiniaturized) susp=\(isSystemSuspended) modal=\(hasActiveModalWindow) savePanel=\(isPresentingSavePanel) busy=\(isExportBusy) reset=\(isConfirmingReset)"
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 256, "Truth table must cover all 256 combinations")
    }

    func test_settingsWindowVisibilityPolicy_canPerformDiagnosticForegroundSideEffect_exhaustive64TruthTableAndDefaults() {
        // Default arguments (`isSheetVisible: true`, `isPresentingSavePanel: false`)
        XCTAssertTrue(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: false,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: true,
                isSheetVisible: false,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: true,
                isMiniaturized: true,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: true,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: true
            )
        )
        XCTAssertFalse(
            SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: true
            )
        )

        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasActiveModalWindow in [false, true] {
                            for isPresentingSavePanel in [false, true] {
                                let mask = (isWindowOpen ? 32 : 0)
                                    | (isSheetVisible ? 16 : 0)
                                    | (isMiniaturized ? 8 : 0)
                                    | (isSystemSuspended ? 4 : 0)
                                    | (hasActiveModalWindow ? 2 : 0)
                                    | (isPresentingSavePanel ? 1 : 0)
                                seenMasks.insert(mask)
                                let expected = isWindowOpen
                                    && isSheetVisible
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                    && !hasActiveModalWindow
                                    && !isPresentingSavePanel
                                XCTAssertEqual(
                                    SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                                        isWindowOpen: isWindowOpen,
                                        isSheetVisible: isSheetVisible,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended,
                                        hasActiveModalWindow: hasActiveModalWindow,
                                        isPresentingSavePanel: isPresentingSavePanel
                                    ),
                                    expected,
                                    "Mismatch for open=\(isWindowOpen) sheet=\(isSheetVisible) min=\(isMiniaturized) susp=\(isSystemSuspended) modal=\(hasActiveModalWindow) savePanel=\(isPresentingSavePanel)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 64, "Truth table must cover all 64 combinations")
    }

    // MARK: - SettingsWindowVisibilityPolicy Import Scan Lifecycle & Scene Launch Initiation

    func test_settingsWindowVisibilityPolicy_shouldCancelImportScanOnLifecycleChange_exhaustive8TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    let mask = (isWindowOpen ? 4 : 0)
                        | (isMiniaturized ? 2 : 0)
                        | (isSystemSuspended ? 1 : 0)
                    seenMasks.insert(mask)
                    let expected = !isWindowOpen || isMiniaturized || isSystemSuspended
                    XCTAssertEqual(
                        SettingsWindowVisibilityPolicy.shouldCancelImportScanOnLifecycleChange(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldDeliverImportScanOutcome_exhaustive32TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for isTaskCancelled in [false, true] {
                        for isSameEpoch in [false, true] {
                            let mask = (isWindowOpen ? 16 : 0)
                                | (isMiniaturized ? 8 : 0)
                                | (isSystemSuspended ? 4 : 0)
                                | (isTaskCancelled ? 2 : 0)
                                | (isSameEpoch ? 1 : 0)
                            seenMasks.insert(mask)
                            let startEpoch: UInt64 = 7
                            let currentEpoch: UInt64 = isSameEpoch ? 7 : 8
                            let expected = isWindowOpen
                                && !isMiniaturized
                                && !isSystemSuspended
                                && !isTaskCancelled
                                && isSameEpoch
                            XCTAssertEqual(
                                SettingsWindowVisibilityPolicy.shouldDeliverImportScanOutcome(
                                    isWindowOpen: isWindowOpen,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended,
                                    isTaskCancelled: isTaskCancelled,
                                    startEpoch: startEpoch,
                                    currentEpoch: currentEpoch
                                ),
                                expected,
                                "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) cancelled=\(isTaskCancelled) sameEpoch=\(isSameEpoch)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    func test_settingsWindowVisibilityPolicy_canInitiateSceneLaunch_exhaustive32TruthTable() {
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for isLaunching in [false, true] {
                        for hasLaunchableApps in [false, true] {
                            let mask = (isWindowOpen ? 16 : 0)
                                | (isMiniaturized ? 8 : 0)
                                | (isSystemSuspended ? 4 : 0)
                                | (isLaunching ? 2 : 0)
                                | (hasLaunchableApps ? 1 : 0)
                            seenMasks.insert(mask)
                            let expected = isWindowOpen
                                && !isMiniaturized
                                && !isSystemSuspended
                                && !isLaunching
                                && hasLaunchableApps
                            XCTAssertEqual(
                                SettingsWindowVisibilityPolicy.canInitiateSceneLaunch(
                                    isWindowOpen: isWindowOpen,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended,
                                    isLaunching: isLaunching,
                                    hasLaunchableApps: hasLaunchableApps
                                ),
                                expected,
                                "Mismatch for open=\(isWindowOpen) miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) launching=\(isLaunching) hasApps=\(hasLaunchableApps)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 32, "Truth table must cover all 32 combinations")
    }

    func test_settingsWindowVisibilityPolicy_shouldApplyDoctorCleanup_exhaustive64PauseTruthTable() {
        // Explicit 4-case pause matrix when foreground window/task/generation/epoch all hold.
        for isMiniaturized in [false, true] {
            for isSystemSuspended in [false, true] {
                let expected = !isMiniaturized && !isSystemSuspended
                XCTAssertEqual(
                    SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                        isWindowOpen: true,
                        isTaskCancelled: false,
                        isMatchingGeneration: true,
                        startEpoch: 42,
                        currentEpoch: 42,
                        isMiniaturized: isMiniaturized,
                        isSystemSuspended: isSystemSuspended
                    ),
                    expected,
                    "Pause matrix mismatch for miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended)"
                )
            }
        }

        // Exhaustive 64-combination truth table covering pause + lifecycle/epoch flags.
        var seenMasks = Set<Int>()
        for isWindowOpen in [false, true] {
            for isTaskCancelled in [false, true] {
                for isMatchingGeneration in [false, true] {
                    for sameEpoch in [false, true] {
                        for isMiniaturized in [false, true] {
                            for isSystemSuspended in [false, true] {
                                let mask = (isWindowOpen ? 32 : 0)
                                    | (isTaskCancelled ? 16 : 0)
                                    | (isMatchingGeneration ? 8 : 0)
                                    | (sameEpoch ? 4 : 0)
                                    | (isMiniaturized ? 2 : 0)
                                    | (isSystemSuspended ? 1 : 0)
                                seenMasks.insert(mask)
                                let startEpoch: UInt64 = 99
                                let currentEpoch: UInt64 = sameEpoch ? 99 : 100
                                let expected = isWindowOpen
                                    && !isTaskCancelled
                                    && isMatchingGeneration
                                    && sameEpoch
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                let actual = SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                                    isWindowOpen: isWindowOpen,
                                    isTaskCancelled: isTaskCancelled,
                                    isMatchingGeneration: isMatchingGeneration,
                                    startEpoch: startEpoch,
                                    currentEpoch: currentEpoch,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended
                                )
                                XCTAssertEqual(
                                    actual,
                                    expected,
                                    "Mismatch for open=\(isWindowOpen) cancelled=\(isTaskCancelled) gen=\(isMatchingGeneration) sameEpoch=\(sameEpoch) min=\(isMiniaturized) susp=\(isSystemSuspended)"
                                )
                                if isMiniaturized || isSystemSuspended {
                                    XCTAssertFalse(
                                        actual,
                                        "Cleanup must never apply while miniaturized or system suspended"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seenMasks.count, 64, "Truth table must cover all 64 combinations")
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
