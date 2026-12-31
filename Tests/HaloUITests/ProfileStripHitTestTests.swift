import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

/// The wheel's profile strip lives inside RadialView's hit-test shape. A wide
/// strip (ALL, ALL-New and several profiles) reaches past the circle inscribed
/// in the panel; every pill, including those outermost ones, must still get
/// its own tap. Positions come from a bare `ProfileTabBar`, so the test needs
/// no knowledge of the strip's layout.
@MainActor
final class ProfileStripHitTestTests: XCTestCase {
    private final class TestPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private final class TapRecorder {
        var last: String?
    }

    /// Points from the panel top: 38pt strip padding plus half of the capsule.
    private let stripRow: CGFloat = 55
    private let names = ["ALL", "Default", "默认", "日常", "开发", "Profile 5", "Profile 6", "Profile 7"]

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func host(_ root: AnyView, side: CGFloat) -> NSPanel {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let panel = TestPanel(contentRect: NSRect(x: 200, y: 200, width: side, height: side),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        let view = NSHostingView(rootView: root)
        view.frame = NSRect(x: 0, y: 0, width: side, height: side)
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        panel.orderFrontRegardless()
        panel.makeKey()
        view.layoutSubtreeIfNeeded()
        spin(0.6)
        addTeardownBlock { panel.orderOut(nil) }
        return panel
    }

    private func click(_ panel: NSPanel, x: CGFloat, side: CGFloat) {
        let point = CGPoint(x: x, y: side - stripRow)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: panel.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseDown ? 1 : 0)!
        }
        panel.sendEvent(event(.mouseMoved)); spin(0.004)
        panel.sendEvent(event(.leftMouseDown)); spin(0.004)
        panel.sendEvent(event(.leftMouseUp)); spin(0.006)
    }

    func test_everyPill_receivesItsTap_insideRadialView() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let side = HaloUI.Geometry.scaledTotalDiameter
        let pills = names.enumerated().map { index, name in
            ProfilePill(id: index == 0 ? GridProfile.id : UUID(), name: name, tint: nil)
        }
        let nameByID = Dictionary(uniqueKeysWithValues: pills.map { ($0.id, $0.name) })
        let recorder = TapRecorder()

        // Positive control: a bare strip taps every pill along the row, which
        // gives each pill's horizontal extent.
        let bare = ProfileTabBar(pills: pills, activeID: pills[6].id,
                                 onSwitch: { recorder.last = nameByID[$0] })
            .padding(.top, 38)
            .frame(width: side, height: side, alignment: .top)
        let barePanel = host(AnyView(bare), side: side)
        var extents: [String: ClosedRange<CGFloat>] = [:]
        for x in stride(from: CGFloat(0), through: side, by: 6) {
            recorder.last = nil
            click(barePanel, x: x, side: side)
            if let name = recorder.last {
                extents[name] = min(extents[name]?.lowerBound ?? x, x)...max(extents[name]?.upperBound ?? x, x)
            }
        }
        barePanel.orderOut(nil)
        XCTAssertEqual(Set(extents.keys), Set(names), "bare strip should tap every pill (harness check)")

        let state = HaloState()
        state.profilePills = pills
        state.activeProfileID = pills[6].id
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0
        state.onSwitchProfile = { recorder.last = nameByID[$0] }
        let wheelPanel = host(AnyView(RadialView(state: state)), side: side)

        var missed: [String] = []
        for name in names {
            guard let extent = extents[name] else { continue }
            recorder.last = nil
            click(wheelPanel, x: (extent.lowerBound + extent.upperBound) / 2, side: side)
            if recorder.last != name { missed.append(name) }
        }
        XCTAssertTrue(missed.isEmpty, "pills that never received a tap inside RadialView: \(missed)")
    }

    // MARK: - Right-click routing (profile pill context menu)

    /// The right-mouse monitor lets a right-click through to the pill overlay
    /// only inside the strip corridor; elsewhere it still toggles the arc.
    func test_rightClickRouting_stripCorridorPerEdgeAnchor() {
        let rim = RadialGeometry.liveRingLayout(slotCount: 8).visibleOuterRadius
        let above = CGPoint(x: 0, y: rim + 20)
        let below = CGPoint(x: 0, y: -(rim + 20))
        let interior = CGPoint(x: rim * 0.4, y: rim * 0.4)

        for anchor in [SummonEdgeAnchor.none, .bottom] {
            XCTAssertTrue(RadialGeometry.isInProfileStripCorridor(
                centeredPoint: above, edgeAnchor: anchor, visibleOuterRadius: rim, profileCount: 3), "\(anchor)")
            XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
                centeredPoint: below, edgeAnchor: anchor, visibleOuterRadius: rim, profileCount: 3), "\(anchor)")
        }
        // Top-edge summon flips the strip below the wheel.
        XCTAssertTrue(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: below, edgeAnchor: .top, visibleOuterRadius: rim, profileCount: 3))
        XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: above, edgeAnchor: .top, visibleOuterRadius: rim, profileCount: 3))

        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
                centeredPoint: interior, edgeAnchor: anchor, visibleOuterRadius: rim, profileCount: 3),
                "wheel interior keeps right-click → Action Arc (\(anchor))")
        }
    }

    /// A single profile hides the strip, so every right-click stays on the arc.
    func test_rightClickRouting_singleProfilePassesThroughToArc() {
        let rim = RadialGeometry.liveRingLayout(slotCount: 8).visibleOuterRadius
        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            for point in [CGPoint(x: 0, y: rim + 20), CGPoint(x: 0, y: -(rim + 20))] {
                XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: point, edgeAnchor: anchor, visibleOuterRadius: rim, profileCount: 1))
            }
        }
    }

    /// The corridor check is done from a screen point through the scaled
    /// panel frame, as the right-mouse monitor does.
    func test_rightClickRouting_screenPointThroughScaledPanel() {
        let rim = RadialGeometry.liveRingLayout(slotCount: 8).visibleOuterRadius
        let scale: CGFloat = 1.25
        let panel = CGRect(x: 400, y: 300, width: 700, height: 700)
        let stripScreen = CGPoint(x: panel.midX, y: panel.midY + (rim + 10) * scale)
        let discScreen = CGPoint(x: panel.midX, y: panel.midY + (rim - 10) * scale)
        func inStrip(_ p: CGPoint) -> Bool {
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: RadialGeometry.centeredPoint(forScreenCursor: p, inPanelFrame: panel, wheelScale: scale),
                edgeAnchor: .none, visibleOuterRadius: rim, profileCount: 2)
        }
        XCTAssertTrue(inStrip(stripScreen))
        XCTAssertFalse(inStrip(discScreen))
    }

    func test_profileMenuState_defaults() {
        let state = HaloState()
        XCTAssertFalse(state.isProfileMenuOpen)
        XCTAssertNil(state.onProfileContextMenu)
        let bar = ProfileTabBar(pills: [], activeID: nil, onSwitch: { _ in })
        XCTAssertNil(bar.onSecondaryClick, "existing callers get no secondary-click overlay")
    }

    func test_secondaryClickCatcher_claimsOnlySecondaryClicks() throws {
        func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags,
                                             timestamp: 0, windowNumber: 0, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1))
        }
        typealias Catcher = ProfilePillSecondaryClickCatcher.CatcherView
        XCTAssertTrue(Catcher.isSecondaryClick(try event(.rightMouseDown)))
        XCTAssertTrue(Catcher.isSecondaryClick(try event(.leftMouseDown, .control)))
        XCTAssertFalse(Catcher.isSecondaryClick(try event(.leftMouseDown, [.control, .option])), "⌃⌥ + left-click must not open context menu")
        XCTAssertFalse(Catcher.isSecondaryClick(try event(.leftMouseDown, [.control, .command])), "⌃⌘ + left-click must not open context menu")
        XCTAssertFalse(Catcher.isSecondaryClick(try event(.leftMouseDown, [.control, .shift])), "⌃⇧ + left-click must not open context menu")
        XCTAssertFalse(Catcher.isSecondaryClick(try event(.leftMouseDown, [.control, .option, .command])))
        XCTAssertFalse(Catcher.isSecondaryClick(try event(.leftMouseDown)), "plain left click must reach the pill Button")
        XCTAssertFalse(Catcher.isSecondaryClick(try event(.leftMouseUp)))
    }

    func test_secondaryClickCatcher_ignoreControlClickPolicy() throws {
        typealias Catcher = ProfilePillSecondaryClickCatcher.CatcherView

        // Defaults keep control-summon hook nil.
        let state = HaloState()
        XCTAssertNil(state.isControlSummonModifierHeld)
        let bar = ProfileTabBar(pills: [], activeID: nil, onSwitch: { _ in })
        XCTAssertNil(bar.isControlSummonModifierHeld)

        // ⌃+left-click: secondary when ignoreControlClick == false, ignored when true.
        XCTAssertTrue(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control], ignoreControlClick: false))
        XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control], ignoreControlClick: true))
        XCTAssertTrue(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control, .capsLock], ignoreControlClick: false))
        XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control, .capsLock], ignoreControlClick: true))

        // Real right-mouse events ALWAYS remain secondary clicks, with or without ⌃, even when ignoreControlClick == true.
        for type: NSEvent.EventType in [.rightMouseDown, .rightMouseUp, .rightMouseDragged] {
            for flags: NSEvent.ModifierFlags in [[], [.control], [.control, .command], [.shift]] {
                XCTAssertTrue(Catcher.isSecondaryClick(type: type, modifierFlags: flags, ignoreControlClick: false))
                XCTAssertTrue(Catcher.isSecondaryClick(type: type, modifierFlags: flags, ignoreControlClick: true))
            }
        }

        // Multi-modifier chords and unmodified left clicks are never secondary clicks in either mode.
        for flags: NSEvent.ModifierFlags in [[], [.control, .command], [.control, .shift], [.control, .option]] {
            XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: flags, ignoreControlClick: false))
            XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: flags, ignoreControlClick: true))
        }

        // NSEvent convenience overload propagates ignoreControlClick.
        let ctrlLeft = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let ctrlRight = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        XCTAssertTrue(Catcher.isSecondaryClick(ctrlLeft, ignoreControlClick: false))
        XCTAssertFalse(Catcher.isSecondaryClick(ctrlLeft, ignoreControlClick: true))
        XCTAssertTrue(Catcher.isSecondaryClick(ctrlRight, ignoreControlClick: true))
    }

    /// RadialView attaches a catcher to every named pill (never ALL), and a
    /// right-click on one forwards that pill's id through
    /// `HaloState.onProfileContextMenu`.
    func test_radialView_wiresNamedPillSecondaryClickToState() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let side = HaloUI.Geometry.scaledTotalDiameter
        let pills = ["ALL", "Default", "开发"].enumerated().map { index, name in
            ProfilePill(id: index == 0 ? GridProfile.id : UUID(), name: name, tint: nil)
        }
        let state = HaloState()
        state.profilePills = pills
        state.activeProfileID = pills[1].id
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0
        var received: [UUID] = []
        state.onProfileContextMenu = { id, _ in received.append(id) }
        let panel = host(AnyView(RadialView(state: state)), side: side)

        func catchers(in view: NSView) -> [ProfilePillSecondaryClickCatcher.CatcherView] {
            view.subviews.flatMap { sub -> [ProfilePillSecondaryClickCatcher.CatcherView] in
                (sub as? ProfilePillSecondaryClickCatcher.CatcherView).map { [$0] } ?? catchers(in: sub)
            }
        }
        let found = catchers(in: try XCTUnwrap(panel.contentView))
        XCTAssertEqual(found.count, 2, "one catcher per named pill, none on ALL")

        let rightDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        for catcher in found { catcher.rightMouseDown(with: rightDown) }
        XCTAssertEqual(Set(received), Set(pills.dropFirst().map(\.id)))
        XCTAssertFalse(received.contains(GridProfile.id))
    }

    func test_envelopeCanvas_keepsPanelFrameAndTabRowFixedAcrossSingleAndDualRing() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main)

        let state = HaloState()
        state.profilePills = [
            ProfilePill(id: UUID(), name: "Dock Apps", tint: nil),
            ProfilePill(id: UUID(), name: "Default", tint: nil),
        ]
        state.activeProfileID = state.profilePills[1].id
        state.slotCount = 8
        state.layoutEnvelopeSlotCount = 18

        let window = HaloWindow(state: state)
        addTeardownBlock { window.dismiss(animated: false) }

        let anchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: anchor)
        spin(0.15)
        let singleRingFrame = window.panel.frame

        // Switch from 8-slot single ring to 18-slot dual ring under the same envelope.
        state.slotCount = 18
        spin(0.15)
        let dualRingFrame = window.panel.frame

        XCTAssertEqual(dualRingFrame.origin.x, singleRingFrame.origin.x, accuracy: 0.5)
        XCTAssertEqual(dualRingFrame.origin.y, singleRingFrame.origin.y, accuracy: 0.5)
        XCTAssertEqual(dualRingFrame.width, singleRingFrame.width, accuracy: 0.5)
        XCTAssertEqual(dualRingFrame.height, singleRingFrame.height, accuracy: 0.5)

        // Gesture hit-test on an 8-slot single ring centred inside an 18-slot envelope
        // canvas must still map dead-centre to nil (deadzone) and 12 o'clock icon to slot 0.
        let singleLayout = RadialGeometry.liveRingLayout(slotCount: 8)
        let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: 18)
        let canvas = envelopeLayout.totalDiameter
        let deadCenter = CGPoint(x: canvas / 2, y: canvas / 2)
        XCTAssertNil(
            singleLayout.sectorIndex(
                forGestureLocation: deadCenter,
                panelScale: 1.0,
                outerReachRadius: singleLayout.reachRadius,
                canvasDiameter: canvas
            )
        )
        let topSlotPoint = CGPoint(x: canvas / 2, y: canvas / 2 - singleLayout.rings[0].iconRadius)
        XCTAssertEqual(
            singleLayout.sectorIndex(
                forGestureLocation: topSlotPoint,
                panelScale: 1.0,
                outerReachRadius: singleLayout.reachRadius,
                canvasDiameter: canvas
            ),
            0
        )
    }

    /// A Dock-apps envelope of 21...36 slots used to stretch even single-ring
    /// profiles to a 952pt canvas, pushing the tab strip off 1280×800 and
    /// 1440×900 displays. The capped envelope keeps the strip row on screen
    /// for every summon height.
    func test_denseEnvelopeCanvas_keepsProfileStripOnSmallDisplays() {
        let prefs = AppPreferences.shared
        let previous = (prefs.haloDiameter, prefs.iconSize, prefs.iconRadius, prefs.panelScale)
        defer {
            prefs.haloDiameter = previous.0
            prefs.iconSize = previous.1
            prefs.iconRadius = previous.2
            prefs.panelScale = previous.3
        }
        prefs.haloDiameter = AppPreferences.defaultHaloDiameter
        prefs.iconSize = AppPreferences.defaultIconSize
        prefs.iconRadius = prefs.defaultIconRadius
        prefs.panelScale = 1.0

        let visibleFrames: [(name: String, visible: CGRect)] = [
            ("1280x800", CGRect(x: 0, y: 75, width: 1280, height: 700)),
            ("1440x900", CGRect(x: 0, y: 75, width: 1440, height: 800)),
        ]
        for envelope in [21, 24, 30, 36] {
            let state = HaloState()
            state.slotCount = 8
            state.layoutEnvelopeSlotCount = envelope
            let layout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
            let panelSize = layout.totalDiameter * state.wheelScale
            XCTAssertLessThanOrEqual(panelSize, RadialGeometry.maxLiveTotalDiameter, "envelope=\(envelope)")

            for screen in visibleFrames {
                let visible = screen.visible
                for anchorY in stride(from: visible.minY, through: visible.maxY, by: 25) {
                    let placement = RadialPanelFrame.placement(
                        forAnchor: CGPoint(x: visible.midX, y: anchorY),
                        in: visible,
                        panelSize: panelSize,
                        discSize: layout.discDiameter * state.wheelScale
                    )
                    let stripTop: CGFloat
                    let stripBottom: CGFloat
                    if placement.edgeAnchor == .top {
                        stripBottom = placement.frame.minY + 38
                        stripTop = stripBottom + 36
                    } else {
                        stripTop = placement.frame.maxY - 38
                        stripBottom = stripTop - 36
                    }
                    let context = "envelope=\(envelope) \(screen.name) anchorY=\(anchorY)"
                    XCTAssertLessThanOrEqual(stripTop, visible.maxY + 0.5, context)
                    XCTAssertGreaterThanOrEqual(stripBottom, visible.minY - 0.5, context)
                }
            }
        }
    }

    // MARK: - Active pill WCAG contrast ink

    func test_activeForegroundIsLight_nilTintPreservesAppearanceDefaults() {
        XCTAssertFalse(
            ProfileTabBar.activeForegroundIsLight(for: nil, isDark: true),
            "Dark Mode neutral pill (white 0.85) keeps dark ink"
        )
        XCTAssertTrue(
            ProfileTabBar.activeForegroundIsLight(for: nil, isDark: false),
            "Light Mode neutral pill (black 0.78) keeps white ink"
        )
    }

    func test_activeForegroundIsLight_darkCustomTintsPickWhiteInkInBothSchemes() {
        let darkTints: [(name: String, color: IdentityColor)] = [
            ("navy #1E3A8A", IdentityColor.fromSRGB(r: 0x1E / 255.0, g: 0x3A / 255.0, b: 0x8A / 255.0)),
            ("indigo #283593", IdentityColor.fromSRGB(r: 0x28 / 255.0, g: 0x35 / 255.0, b: 0x93 / 255.0)),
            ("crimson #B91C1C", IdentityColor.fromSRGB(r: 0xB9 / 255.0, g: 0x1C / 255.0, b: 0x1C / 255.0)),
        ]
        for (name, tint) in darkTints {
            XCTAssertTrue(
                ProfileTabBar.activeForegroundIsLight(for: tint, isDark: false),
                "\(name) should use white ink in Light Mode"
            )
            XCTAssertTrue(
                ProfileTabBar.activeForegroundIsLight(for: tint, isDark: true),
                "\(name) should use white ink in Dark Mode"
            )
        }
    }

    func test_activeForegroundIsLight_lightCustomTintsPickDarkInkInBothSchemes() {
        let lightTints: [(name: String, color: IdentityColor)] = [
            ("yellow #FACC15", IdentityColor.fromSRGB(r: 0xFA / 255.0, g: 0xCC / 255.0, b: 0x15 / 255.0)),
            ("mint #6EE7B7", IdentityColor.fromSRGB(r: 0x6E / 255.0, g: 0xE7 / 255.0, b: 0xB7 / 255.0)),
            ("cyan #22D3EE", IdentityColor.fromSRGB(r: 0x22 / 255.0, g: 0xD3 / 255.0, b: 0xEE / 255.0)),
            ("white #FFFFFF", IdentityColor.fromSRGB(r: 1.0, g: 1.0, b: 1.0)),
        ]
        for (name, tint) in lightTints {
            XCTAssertFalse(
                ProfileTabBar.activeForegroundIsLight(for: tint, isDark: false),
                "\(name) should use dark ink in Light Mode"
            )
            XCTAssertFalse(
                ProfileTabBar.activeForegroundIsLight(for: tint, isDark: true),
                "\(name) should use dark ink in Dark Mode"
            )
        }
    }

    func test_activeForegroundIsLight_thresholdAndPureBlack() {
        let pureBlack = IdentityColor.fromSRGB(r: 0, g: 0, b: 0)
        XCTAssertTrue(ProfileTabBar.activeForegroundIsLight(for: pureBlack, isDark: true))
        XCTAssertTrue(ProfileTabBar.activeForegroundIsLight(for: pureBlack, isDark: false))

        // Mid-grey sRGB 0.45 (L ≈ 0.171 < 0.1904 crossover) picks white ink;
        // sRGB 0.50 (L ≈ 0.214 > 0.1904 crossover) picks dark ink.
        let belowCrossover = IdentityColor.fromSRGB(r: 0.45, g: 0.45, b: 0.45)
        let aboveCrossover = IdentityColor.fromSRGB(r: 0.50, g: 0.50, b: 0.50)
        XCTAssertTrue(ProfileTabBar.activeForegroundIsLight(for: belowCrossover, isDark: true))
        XCTAssertTrue(ProfileTabBar.activeForegroundIsLight(for: belowCrossover, isDark: false))
        XCTAssertFalse(ProfileTabBar.activeForegroundIsLight(for: aboveCrossover, isDark: true))
        XCTAssertFalse(ProfileTabBar.activeForegroundIsLight(for: aboveCrossover, isDark: false))
    }

    // MARK: - Multi-profile / long-name width clamping

    func test_maxPillLabelWidth_clampsFairlyAndFallsBackWhenUnconstrained() {
        XCTAssertEqual(
            ProfileTabBar.maxPillLabelWidth(profileCount: 4, hasAll: true, maxBarWidth: nil),
            140,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ProfileTabBar.maxPillLabelWidth(profileCount: 2, hasAll: false, maxBarWidth: 644),
            140,
            accuracy: 0.001
        )
        let sevenProfilesWidth = ProfileTabBar.maxPillLabelWidth(
            profileCount: 7,
            hasAll: true,
            maxBarWidth: 644
        )
        XCTAssertGreaterThanOrEqual(sevenProfilesWidth, 42)
        XCTAssertLessThanOrEqual(sevenProfilesWidth, 140)

        // Non-finite, non-positive, and extreme counts stay finite and safe.
        XCTAssertEqual(ProfileTabBar.maxPillLabelWidth(profileCount: 4, hasAll: true, maxBarWidth: .nan), 140, accuracy: 0.001)
        XCTAssertEqual(ProfileTabBar.maxPillLabelWidth(profileCount: 4, hasAll: true, maxBarWidth: .infinity), 140, accuracy: 0.001)
        XCTAssertEqual(ProfileTabBar.maxPillLabelWidth(profileCount: 4, hasAll: true, maxBarWidth: -.infinity), 140, accuracy: 0.001)
        XCTAssertEqual(ProfileTabBar.maxPillLabelWidth(profileCount: 4, hasAll: true, maxBarWidth: 0), 140, accuracy: 0.001)
        XCTAssertEqual(ProfileTabBar.maxPillLabelWidth(profileCount: 0, hasAll: true, maxBarWidth: 644), 140, accuracy: 0.001)
        XCTAssertEqual(ProfileTabBar.maxPillLabelWidth(profileCount: -1, hasAll: true, maxBarWidth: 644), 140, accuracy: 0.001)
        let extremeCount = ProfileTabBar.maxPillLabelWidth(profileCount: Int.max, hasAll: true, maxBarWidth: 644)
        XCTAssertTrue(extremeCount.isFinite)
        XCTAssertEqual(extremeCount, 20, accuracy: 0.001)
    }

    func test_profileTabBar_sevenLongProfilesAndAll_fitInsideMaxWidth() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let maxWidth: CGFloat = 644
        let longNames = (1...7).map { String(format: "LongProfileName_%02d_Extra", $0) }
        for name in longNames {
            XCTAssertEqual(name.count, 24)
        }
        let pills = [ProfilePill(id: GridProfile.id, name: "ALL", tint: nil)]
            + longNames.map { ProfilePill(id: UUID(), name: $0, tint: nil) }
        let nameByID = Dictionary(uniqueKeysWithValues: pills.map { ($0.id, $0.name) })
        let recorder = TapRecorder()

        // Measure natural fittingSize under maxWidth constraint and verify zero
        // width shift across active pill changes.
        let hosting = NSHostingView(
            rootView: ProfileTabBar(
                pills: pills,
                activeID: pills[0].id,
                onSwitch: { _ in },
                maxWidth: maxWidth
            )
        )
        hosting.layoutSubtreeIfNeeded()
        let baseline = hosting.fittingSize
        XCTAssertGreaterThan(baseline.width, 0)
        XCTAssertLessThanOrEqual(
            baseline.width,
            maxWidth,
            "7 long-named profiles + ALL (\(baseline.width)pt) must fit inside maxWidth (\(maxWidth)pt)"
        )
        for pill in pills {
            hosting.rootView = ProfileTabBar(
                pills: pills,
                activeID: pill.id,
                onSwitch: { _ in },
                maxWidth: maxWidth
            )
            hosting.layoutSubtreeIfNeeded()
            XCTAssertEqual(
                hosting.fittingSize.width,
                baseline.width,
                accuracy: 0.001,
                "clamped ProfileTabBar width shifted when activating '\(pill.name)'"
            )
        }

        // Verify short names remain compact instead of expanding to maxLabelWidth.
        let shortPills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: UUID(), name: "A", tint: nil),
            ProfilePill(id: UUID(), name: "B", tint: nil),
        ]
        let shortHosting = NSHostingView(
            rootView: ProfileTabBar(
                pills: shortPills,
                activeID: shortPills[1].id,
                onSwitch: { _ in },
                maxWidth: maxWidth
            )
        )
        shortHosting.layoutSubtreeIfNeeded()
        XCTAssertLessThan(
            shortHosting.fittingSize.width,
            200,
            "short profile names should stay compact rather than stretching to maxLabelWidth"
        )

        // Render inside a panel of width `maxWidth` and verify EVERY pill
        // (including ALL) receives taps strictly within [0, maxWidth].
        let bar = ProfileTabBar(
            pills: pills,
            activeID: pills[4].id,
            onSwitch: { recorder.last = nameByID[$0] },
            maxWidth: maxWidth
        )
        .padding(.top, 38)
        .frame(width: maxWidth, height: maxWidth, alignment: .top)
        let panel = host(AnyView(bar), side: maxWidth)

        var extents: [String: ClosedRange<CGFloat>] = [:]
        for x in stride(from: CGFloat(0), through: maxWidth, by: 4) {
            recorder.last = nil
            click(panel, x: x, side: maxWidth)
            if let name = recorder.last {
                extents[name] = min(extents[name]?.lowerBound ?? x, x)...max(extents[name]?.upperBound ?? x, x)
            }
        }
        let expectedNames = Set(["ALL"] + longNames)
        XCTAssertEqual(
            Set(extents.keys),
            expectedNames,
            "every pill including ALL must be clickable inside [0, maxWidth]"
        )
        for (name, range) in extents {
            XCTAssertGreaterThanOrEqual(range.lowerBound, 0, "pill '\(name)' overflowed left edge")
            XCTAssertLessThanOrEqual(range.upperBound, maxWidth, "pill '\(name)' overflowed right edge")
        }
    }

    /// Regression test for finite-width full-canvas containers (like `RadialView`
    /// and `HoneycombGridView`): SwiftUI `.frame(maxWidth: maxLabelWidth)` used
    /// to greedily expand every short profile pill (`"默认"`, `"日常"`, `"开发"`)
    /// to the full 140pt cap inside an 800pt host container. With
    /// `CappedWidthLayout`, short pills hug their natural text width tightly.
    func test_profileTabBar_shortNamesInsideWideFiniteContainer_stayCompactWithoutExpandingToMaxLabelWidth() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let hostWidth: CGFloat = 800
        let pills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: UUID(), name: "Dock Apps", tint: nil),
            ProfilePill(id: UUID(), name: "Default", tint: nil),
            ProfilePill(id: UUID(), name: "默认", tint: nil),
            ProfilePill(id: UUID(), name: "日常", tint: nil),
            ProfilePill(id: UUID(), name: "开发", tint: nil),
        ]
        let nameByID = Dictionary(uniqueKeysWithValues: pills.map { ($0.id, $0.name) })
        let recorder = TapRecorder()

        let bar = ProfileTabBar(
            pills: pills,
            activeID: pills.last?.id,
            onSwitch: { recorder.last = nameByID[$0] },
            maxWidth: hostWidth - 16
        )
        .padding(.top, 38)
        .frame(width: hostWidth, height: hostWidth, alignment: .top)
        let panel = host(AnyView(bar), side: hostWidth)

        var extents: [String: ClosedRange<CGFloat>] = [:]
        for x in stride(from: CGFloat(0), through: hostWidth, by: 2) {
            recorder.last = nil
            click(panel, x: x, side: hostWidth)
            if let name = recorder.last {
                extents[name] = min(extents[name]?.lowerBound ?? x, x)...max(extents[name]?.upperBound ?? x, x)
            }
        }

        XCTAssertEqual(Set(extents.keys), Set(pills.map(\.name)))

        // Each 2-character Chinese pill must hug tightly (~48pt), NOT stretch to ~160pt.
        for shortName in ["默认", "日常", "开发"] {
            let range = try XCTUnwrap(extents[shortName])
            let width = range.upperBound - range.lowerBound
            XCTAssertLessThan(
                width,
                72,
                "short pill '\(shortName)' stretched to \(width)pt inside an \(hostWidth)pt container"
            )
        }

        let minX = try XCTUnwrap(extents.values.map(\.lowerBound).min())
        let maxX = try XCTUnwrap(extents.values.map(\.upperBound).max())
        let totalSpan = maxX - minX
        XCTAssertLessThan(
            totalSpan,
            460,
            "6 compact profile pills should span well under 460pt, got \(totalSpan)pt"
        )
    }

    /// Regression test for `ActionArcView.chipLabel` inside a full-canvas finite
    /// container: short labels like `"退出"` / `"全屏"` must hug tightly (~36pt)
    /// rather than expanding to `chipLabelMaxWidth + 14` (118pt), while long
    /// custom labels still truncate cleanly within the 104pt cap.
    func test_actionArcChipLabel_insideWideFiniteContainer_hugsShortLabelsAndCapsLongLabels() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let dummyArc = ActiveArc(
            slotIndex: 0,
            bundleID: "com.apple.Finder",
            appName: "Finder",
            chips: [.builtin(.quit)],
            appIsFullscreen: false,
            axGranted: true
        )
        let arcView = ActionArcView(arc: dummyArc, hoverChip: nil)
        let chrome = ArcChipChrome(isDark: false, highContrast: false)

        final class Box { var width: CGFloat = 0 }
        func measureWidth(of text: String) -> CGFloat {
            let box = Box()
            let probe = ZStack {
                arcView.chipLabel(text, isHovered: false, accent: .blue, chrome: chrome)
                    .background(
                        GeometryReader { geo in
                            Color.clear.onAppear { box.width = geo.size.width }
                        }
                    )
            }
            .frame(width: 700, height: 120)
            let hosting = NSHostingView(rootView: probe)
            hosting.frame = NSRect(x: 0, y: 0, width: 700, height: 120)
            let win = NSWindow(
                contentRect: hosting.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            win.orderOut(nil)
            return box.width
        }

        let shortWidth = measureWidth(of: "退出")
        XCTAssertGreaterThan(shortWidth, 24)
        XCTAssertLessThan(
            shortWidth,
            64,
            "short Action Arc label '退出' stretched to \(shortWidth)pt instead of hugging text"
        )

        let longWidth = measureWidth(of: "Very Long Custom Action Label That Must Truncate")
        XCTAssertGreaterThan(longWidth, 90)
        XCTAssertLessThanOrEqual(
            longWidth,
            122,
            "long Action Arc label exceeded 104pt + horizontal padding cap (\(longWidth)pt)"
        )
    }
}
