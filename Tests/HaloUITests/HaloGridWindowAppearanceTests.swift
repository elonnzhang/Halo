import AppKit
import XCTest
@testable import HaloCore
@testable import HaloUI

@MainActor
final class HaloGridWindowAppearanceTests: XCTestCase {
    private func ensureHeadlessAppKit() {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }
    }

    func test_haloAppearancePolicy_appearanceName_exhaustive6Combinations() {
        let cases: [(mode: AppearanceMode, highContrast: Bool, expected: NSAppearance.Name?)] = [
            (.system, false, nil),
            (.system, true,  nil),
            (.light,  false, .aqua),
            (.light,  true,  .accessibilityHighContrastAqua),
            (.dark,   false, .darkAqua),
            (.dark,   true,  .accessibilityHighContrastDarkAqua),
        ]

        XCTAssertEqual(cases.count, AppearanceMode.allCases.count * 2)
        for c in cases {
            XCTAssertEqual(
                HaloAppearancePolicy.appearanceName(for: c.mode, highContrast: c.highContrast),
                c.expected,
                "Mismatch for mode=\(c.mode) highContrast=\(c.highContrast)"
            )
        }
    }

    func test_haloAppearancePolicy_appearance_neverDropsExplicitModeToNil() {
        for highContrast in [false, true] {
            XCTAssertNil(HaloAppearancePolicy.appearance(for: .system, highContrast: highContrast))
            XCTAssertNotNil(HaloAppearancePolicy.appearance(for: .light, highContrast: highContrast))
            XCTAssertNotNil(HaloAppearancePolicy.appearance(for: .dark, highContrast: highContrast))
        }
    }

    func test_haloGridWindow_resolvedDarkAppearanceName_honorsHighContrast() {
        XCTAssertEqual(
            HaloGridWindow.resolvedDarkAppearanceName(highContrast: false),
            .darkAqua
        )
        XCTAssertEqual(
            HaloGridWindow.resolvedDarkAppearanceName(highContrast: true),
            .accessibilityHighContrastDarkAqua
        )
    }

    func test_haloGridWindow_applyDarkAppearance_updatesPanelAndContentViewLive() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let gridWindow = HaloGridWindow(state: state)

        let expectedDarkAppearance = NSAppearance(named: .darkAqua)
        let expectedHighContrastDarkAppearance =
            NSAppearance(named: .accessibilityHighContrastDarkAqua) ?? expectedDarkAppearance

        let initialHighContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let initialExpectedName = HaloGridWindow.resolvedDarkAppearanceName(
            highContrast: initialHighContrast
        )
        let initialExpectedAppearance = initialHighContrast
            ? expectedHighContrastDarkAppearance
            : expectedDarkAppearance
        XCTAssertEqual(gridWindow.appliedDarkAppearanceName, initialExpectedName)
        XCTAssertNotNil(gridWindow.panel.appearance)
        XCTAssertEqual(gridWindow.panel.appearance?.name, initialExpectedAppearance?.name)
        XCTAssertEqual(gridWindow.panel.contentView?.appearance?.name, initialExpectedAppearance?.name)

        // Note: on macOS when system Increase Contrast is off, AppKit maps
        // `NSAppearance(named: .accessibilityHighContrastDarkAqua)` to its
        // current dark composite (`.darkAqua`), and on macOS 13–14 it returns
        // `nil` (falling back to `.darkAqua`). Verify both the requested
        // appearance name and that panel + contentView stay in sync with
        // AppKit's resolved appearance object.
        gridWindow.applyDarkAppearance(highContrast: true)
        XCTAssertEqual(gridWindow.appliedDarkAppearanceName, .accessibilityHighContrastDarkAqua)
        XCTAssertNotNil(gridWindow.panel.appearance)
        XCTAssertEqual(gridWindow.panel.appearance?.name, expectedHighContrastDarkAppearance?.name)
        XCTAssertEqual(gridWindow.panel.contentView?.appearance?.name, expectedHighContrastDarkAppearance?.name)

        gridWindow.applyDarkAppearance(highContrast: false)
        XCTAssertEqual(gridWindow.appliedDarkAppearanceName, .darkAqua)
        XCTAssertNotNil(gridWindow.panel.appearance)
        XCTAssertEqual(gridWindow.panel.appearance?.name, expectedDarkAppearance?.name)
        XCTAssertEqual(gridWindow.panel.contentView?.appearance?.name, expectedDarkAppearance?.name)

        gridWindow.applyDarkAppearance(highContrast: true)
        XCTAssertEqual(gridWindow.appliedDarkAppearanceName, .accessibilityHighContrastDarkAqua)
        XCTAssertEqual(gridWindow.panel.appearance?.name, expectedHighContrastDarkAppearance?.name)
        XCTAssertEqual(gridWindow.panel.contentView?.appearance?.name, expectedHighContrastDarkAppearance?.name)
    }
}
